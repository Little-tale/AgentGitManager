import AGMDomain
import Foundation

/// 셸을 거치지 않고 제한된 환경에서 로컬 Git을 실행합니다.
struct Git: Sendable {
  let path: String

  /// Git 프로세스의 작업 디렉터리를 지정합니다.
  init(_ path: String) { self.path = path }

  /// 표준 출력만 반환하며 허용된 실패는 빈 문자열로 처리합니다.
  func call(
    _ arguments: [String], allowFailure: Bool = false, input: Data? = nil, hooks: Bool = false
  ) throws -> String {
    let task = Process()
    let pipe = Pipe()
    task.currentDirectoryURL = URL(fileURLWithPath: path)
    task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    task.environment = [
      "HOME": "/var/empty", "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1",
      "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "GIT_EDITOR": "/usr/bin/true",
      "GIT_SEQUENCE_EDITOR": "/usr/bin/true", "GIT_ALLOW_PROTOCOL": "file", "LC_ALL": "C",
    ]

    if hooks {
      task.environment?["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
    }

    let policy = hooks ? [] : ["-c", "core.hooksPath=/dev/null"]
    task.arguments =
      policy + [
        "--no-pager", "-c", "core.fsmonitor=false", "-c",
        "credential.helper=", "-c", "commit.gpgSign=false", "-c", "merge.gpgSign=false", "-c",
        "rebase.updateRefs=false", "-c", "submodule.recurse=false", "-c", "gc.auto=0",
      ] + arguments

    if let verb = arguments.first, ["merge", "rebase"].contains(verb) {
      let global = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".gitconfig"
      ).path

      for key in ["user.name", "user.email"] {
        let local = try call(
          ["config", "--local", "--no-includes", "--get", key], allowFailure: true)

        if local.isEmpty {
          let value = try call(
            ["config", "--file", global, "--no-includes", "--get", key], allowFailure: true)

          if !value.isEmpty {
            task.arguments?.insert(contentsOf: ["-c", key + "=" + value], at: 0)
          }
        }
      }
    }

    let stdin = input.map { _ in Pipe() }

    if let stdin {
      task.standardInput = stdin
    } else {
      task.standardInput = FileHandle.nullDevice
    }

    task.standardError = FileHandle.nullDevice
    task.standardOutput = hooks ? FileHandle.nullDevice : pipe
    try task.run()

    // 전송 협상 도중 멈춘 pre-push가 다음 요청까지 계속 막지 않도록 합니다.
    if hooks && arguments.first == "hook" {
      DispatchQueue.global().asyncAfter(deadline: .now() + 120) { [weak task] in
        if let task, task.isRunning {
          task.terminate()
        }
      }
    }

    // update-ref가 입력 도중 종료돼도 앱은 SIGPIPE 대신 쓰기 실패를 처리합니다.
    if let stdin, let input {
      let writer = stdin.fileHandleForWriting
      _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)

      do {
        try writer.write(contentsOf: input)
        try writer.close()
      } catch {
        try? writer.close()
        task.waitUntilExit()

        throw Failure.gitFailed
      }
    }

    let data = hooks ? Data() : pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()

    guard task.terminationStatus == 0 else {
      if allowFailure {
        return ""
      }

      throw Failure.gitFailed
    }

    var text = String(decoding: data, as: UTF8.self)

    if text.last == "\n" {
      text.removeLast()
    }

    return text
  }

  /// Git 출력에서 빈 줄을 제외한 각 행을 반환합니다.
  func lines(_ args: [String]) throws -> [String] {
    try call(args).split(separator: "\n").map(String.init)
  }
}
