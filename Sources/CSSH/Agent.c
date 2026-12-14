#include "AGM.h"
#include <fcntl.h>
#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <errno.h>

// One bounded OpenSSH agent request per socket. Never pass the socket to child processes.
static int transfer(int fd, void *buffer, size_t count, int sending) {
    unsigned char *cursor = buffer;
    while (count) {
        ssize_t n = sending ? write(fd, cursor, count) : read(fd, cursor, count);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        cursor += n;
        count -= n;
    }
    return 0;
}

int agm_agent_request(const unsigned char *request, size_t count, unsigned char **reply, size_t *length) {
    const char *path = getenv("SSH_AUTH_SOCK");
    struct sockaddr_un addr = {.sun_family = AF_UNIX, .sun_len = sizeof(addr)};
    if (!count || !path || *path != '/' || strlen(path) >= sizeof(addr.sun_path) || count > 262144) return -1;
    strlcpy(addr.sun_path, path, sizeof(addr.sun_path));

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int rc = -1, yes = 1;
    struct timeval timeout = {.tv_sec = request[0] == 11 ? 5 : 60};
    uint32_t size = htonl((uint32_t)count);
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) ||
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)) ||
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) ||
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) ||
        connect(fd, (struct sockaddr *)&addr, sizeof(addr)) ||
        transfer(fd, &size, sizeof(size), 1) || transfer(fd, (void *)request, count, 1) ||
        transfer(fd, &size, sizeof(size), 0)) goto done;

    size = ntohl(size);
    if (!size || size > 262144) goto done;
    unsigned char *bytes = malloc(size);
    if (!bytes) goto done;
    if (transfer(fd, bytes, size, 0)) {
        free(bytes);
        goto done;
    }
    *reply = bytes;
    *length = size;
    rc = 0;
done:
    close(fd);
    return rc;
}
