"""Loopback-only disposable Git fixture. No shell, host files or real credentials."""
import os
import pathlib
import time
import socket
import subprocess
import tempfile
import threading
import paramiko

key = paramiko.RSAKey.generate(2048)
class Server(paramiko.ServerInterface):
    def get_allowed_auths(self, username):
        return "publickey" if username == "git" else "password"

    def check_auth_publickey(self, username, key):
        return paramiko.AUTH_SUCCESSFUL if username == "git" and key.get_base64() in allowed else paramiko.AUTH_FAILED

    def check_auth_password(self, username, password):
        return paramiko.AUTH_SUCCESSFUL if (username, password) == ("fixture", "test-only") else paramiko.AUTH_FAILED

    def check_channel_request(self, kind, chanid):
        return paramiko.OPEN_SUCCEEDED if kind == "session" else paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED

    def check_channel_exec_request(self, channel, command):
        for cmd in ("git-upload-pack", "git-receive-pack"):
            if command == (cmd+" '/repo.git'").encode():
                thread(pipe, channel, cmd)
                return True
        return False

def thread(fn, *args):
    threading.Thread(target=fn, args=args, daemon=True).start()

def pipe(channel, cmd):
    with subprocess.Popen(["/usr/bin/git", cmd[4:], repo], env=environment,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0) as git:
        # Count payload sizes only, without persisting Git objects or credentials.
        def record(direction, data):
            with open(metrics, "a", encoding="ascii") as stream:
                print(direction, len(data), file=stream)

        def write():
            try:
                while data := channel.recv(32768):
                    if cmd == "git-receive-pack":
                        record("push", data)
                    while data:
                        data = data[git.stdin.write(data):]
                git.stdin.close()
            except (OSError, ValueError):
                pass
        thread(write)
        while data := git.stdout.read(32768):
            if cmd == "git-upload-pack":
                record("fetch", data)
            channel.sendall(data)
        status = git.wait()
        try:
            channel.send_exit_status(status)
            channel.close()
        except (EOFError, OSError):
            # A read-only probe can disconnect after receiving the refs.
            if channel.get_transport().is_active() and not channel.closed:
                raise

def serve(listener):
    while True:
        try:
            client, _ = listener.accept()
        except OSError:
            return
        transport = paramiko.Transport(client)
        transport.add_server_key(key)
        transport.start_server(event=threading.Event(), server=Server())

with tempfile.TemporaryDirectory() as repo, socket.socket() as listener:
    environment = dict(HOME=repo, GIT_CONFIG_NOSYSTEM="1", PATH="/usr/bin:/bin")
    subprocess.run(["/usr/bin/git", "init", "--bare", "-b", "main", repo], check=True, env=environment)
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    thread(serve, listener)
    # Keep the fixture independent of the login agent and the user's keys.
    with tempfile.TemporaryDirectory(dir="/tmp") as keys:
        metrics = keys + "/transfer-sizes"
        pathlib.Path(metrics).touch()
        sock = keys + "/agent"
        env = dict(os.environ, SSH_AUTH_SOCK=sock, AGM_FIXTURE_PORT=str(listener.getsockname()[1]))
        env["AGM_FIXTURE_METRICS"] = metrics
        allowed = set()
        agent = subprocess.Popen(["/usr/bin/ssh-agent", "-D", "-a", sock], env=environment,
                                 stdout=subprocess.DEVNULL)
        try:
            for _ in range(100):
                if os.path.exists(sock):
                    break
                time.sleep(0.02)
            for name in ("rejected", "ed25519", "rsa", "ecdsa"):
                path = keys + "/" + name
                kind = "ed25519" if name == "rejected" else name
                subprocess.run(["/usr/bin/ssh-keygen", "-q", "-t", kind, "-N", "", "-f", path],
                               env=environment, check=True)
                subprocess.run(["/usr/bin/ssh-add", "-q", path], env=env, check=True)
                if name != "rejected":
                    allowed.add(pathlib.Path(path + ".pub").read_text().split()[1])
                env["AGM_KEY_" + name] = subprocess.check_output(
                    ["/usr/bin/ssh-keygen", "-lf", path + ".pub"], env=environment, text=True).split()[1]
            result = subprocess.run(["swift", "test"], env=env, timeout=180)
        finally:
            agent.terminate()
            agent.wait()
    raise SystemExit(result.returncode)
