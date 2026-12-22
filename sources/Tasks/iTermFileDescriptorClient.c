#include "iTermFileDescriptorClient.h"
#include "iTermFileDescriptorSocketPath.h"
#include "iTermFileDescriptorServer.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <time.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <unistd.h>


// A descriptor is attached to the first byte of the PID. The remaining
// bytes are an ordinary stream write and may not be readable yet. Keep
// ownership of the descriptor until we have all bytes or reject the reply.
static int ReceiveChild(int fd, int death, pid_t *pid) {
    const uint64_t deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC) + UINT64_C(10000000000);
    struct pollfd events[2] = {
        { .fd = fd, .events = POLLIN },
        { .fd = death, .events = POLLIN }
    };
    unsigned char bytes[sizeof(pid_t)];
    int master = -1;
    size_t offset = 0;
    while (offset < sizeof(bytes)) {
        const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
        if (now >= deadline) { break; }
        const int timeout = (int)((deadline - now) / 1000000) + 1;
        const int ready = poll(events, death >= 0 ? 2 : 1, timeout);
        if (ready < 0 && errno == EINTR) { continue; }
        // When both are ready, process the last message before EOF.
        if (ready <= 0 || !events[0].revents) { break; }

        iTermFileDescriptorControlMessage control = { 0 };
        struct iovec vector = { .iov_base = bytes + offset, .iov_len = sizeof(bytes) - offset };
        struct msghdr message = {
            .msg_iov = &vector, .msg_iovlen = 1,
            .msg_control = control.control, .msg_controllen = sizeof(control.control)
        };
        const ssize_t n = recvmsg(fd, &message, MSG_DONTWAIT);
        if (n < 0 && (errno == EINTR || errno == EAGAIN)) { continue; }
        if (n <= 0) { break; }
        int invalid = message.msg_flags & (MSG_TRUNC | MSG_CTRUNC);
        for (struct cmsghdr *c = CMSG_FIRSTHDR(&message); c; c = CMSG_NXTHDR(&message, c)) {
            if (c->cmsg_level != SOL_SOCKET || c->cmsg_type != SCM_RIGHTS ||
                c->cmsg_len < CMSG_LEN(sizeof(int))) {
                invalid = 1;
                continue;
            }
            const size_t count = (c->cmsg_len - CMSG_LEN(0)) / sizeof(int);
            for (size_t i = 0; i < count; ++i) {
                int received;
                memcpy(&received, CMSG_DATA(c) + i * sizeof(int), sizeof(received));
                if (master < 0) {
                    master = received;
                } else {
                    close(received);
                    invalid = 1;
                }
            }
        }
        if (invalid) { break; }
        if (master < 0) { continue; }  // Loader diagnostics on the old stderr socket.
        offset += (size_t)n;
        if (offset == sizeof(bytes)) {
            memcpy(pid, bytes, sizeof(*pid));
            if (*pid > 0 && fcntl(master, F_SETFD, FD_CLOEXEC) == 0) { return master; }
            break;
        }
    }
    if (master >= 0) { close(master); }
    return -1;
}

int iTermFileDescriptorClientConnect(const char *path) {
    int interrupted = 0;
    int socketFd;
    int flags;

    FDLog(LOG_DEBUG, "Trying to connect to %s", path);

    // The mono-server rendezvous lives in a world-writable, sticky shared directory with a
    // predictable name. This is only an early reject; getpeereid() below is the authoritative,
    // race-free check on the established connection.
    struct stat sb;
    if (lstat(path, &sb) != 0) {
        FDLog(LOG_NOTICE, "lstat(%s) failed: %s\n", path, strerror(errno));
        return -1;
    }
    if (!S_ISSOCK(sb.st_mode)) {
        FDLog(LOG_NOTICE, "Refusing to connect: %s is not a socket (mode %o)\n", path, sb.st_mode);
        errno = ENOTSOCK;
        return -1;
    }
    if (sb.st_uid != geteuid()) {
        FDLog(LOG_NOTICE, "Refusing to connect: %s is owned by uid %d, not %d\n",
              path, (int)sb.st_uid, (int)geteuid());
        errno = EPERM;
        return -1;
    }

    do {
        FDLog(LOG_DEBUG, "Calling socket()");
        socketFd = socket(AF_UNIX, SOCK_STREAM, 0);
        if (socketFd == -1) {
            FDLog(LOG_NOTICE, "Failed to create socket: %s\n", strerror(errno));
            return -1;
        }

        struct sockaddr_un remote = { .sun_family = AF_UNIX };
        if (strlen(path) >= sizeof(remote.sun_path)) {
            close(socketFd);
            errno = ENAMETOOLONG;
            return -1;
        }
        strlcpy(remote.sun_path, path, sizeof(remote.sun_path));
        int len = strlen(remote.sun_path) + sizeof(remote.sun_family) + 1;
        FDLog(LOG_DEBUG, "Calling fcntl() 1");
        flags = fcntl(socketFd, F_GETFL, 0);

        // Put the socket in nonblocking mode so connect can fail fast if another iTerm2 is connected
        // to this server.
        FDLog(LOG_DEBUG, "Calling fcntl() 2");
        fcntl(socketFd, F_SETFL, flags | O_NONBLOCK);

        FDLog(LOG_DEBUG, "Calling connect()");
        int rc = connect(socketFd, (struct sockaddr *)&remote, len);
        if (rc == -1) {
            interrupted = (errno == EINTR);
            FDLog(LOG_DEBUG, "Connect failed: %s\n", strerror(errno));
            close(socketFd);
            if (!interrupted) {
                return -1;
            }
            FDLog(LOG_DEBUG, "Trying again because connect returned EINTR.");
        } else {
            uid_t euid = 0;
            gid_t egid = 0;
            if (getpeereid(socketFd, &euid, &egid) != 0) {
                FDLog(LOG_NOTICE, "Refusing to connect: getpeereid failed: %s\n", strerror(errno));
                close(socketFd);
                return -1;
            }
            if (euid != geteuid()) {
                FDLog(LOG_NOTICE, "Refusing to connect: peer euid %d != %d\n",
                      (int)euid, (int)geteuid());
                close(socketFd);
                errno = EPERM;
                return -1;
            }
            // Make socket block again.
            interrupted = 0;
            FDLog(LOG_DEBUG, "Connected. Calling fcntl() 3");
            fcntl(socketFd, F_SETFL, flags & ~O_NONBLOCK);
            fcntl(socketFd, F_SETFD, FD_CLOEXEC);
        }
    } while (interrupted);

    return socketFd;
}

static int FileDescriptorClientConnectPid(pid_t pid) {
    struct sockaddr_un sun;
    char path[sizeof(sun.sun_path)];
    iTermFileDescriptorSocketPath(path, sizeof(path), pid);

    FDLog(LOG_DEBUG, "Connect to path %s\n", path);
    return iTermFileDescriptorClientConnect(path);
}

iTermFileDescriptorServerConnection iTermFileDescriptorClientRun(pid_t pid) {
    int socketFd = FileDescriptorClientConnectPid(pid);
    if (socketFd < 0) {
        iTermFileDescriptorServerConnection result = { 0 };
        result.error = strerror(errno);
        return result;
    }

    iTermFileDescriptorServerConnection result = iTermFileDescriptorClientRead(socketFd, -1);
    result.serverPid = pid;
    FDLog(LOG_DEBUG, "Success: process id is %d, pty master fd is %d\n\n",
           (int)pid, result.ptyMasterFd);

    return result;
}

iTermFileDescriptorServerConnection iTermFileDescriptorClientRead(int socketFd, int deadMansPipeReadEnd) {
    iTermFileDescriptorServerConnection result = { 0 };
    result.ptyMasterFd = ReceiveChild(socketFd, deadMansPipeReadEnd, &result.childPid);
    if (result.ptyMasterFd < 0) {
        result.childPid = -1;
        result.socketFd = -1;
        result.error = "Failed to read message from server";
        close(socketFd);
        return result;
    }

    result.ok = 1;
    result.socketFd = socketFd;
    return result;
}
