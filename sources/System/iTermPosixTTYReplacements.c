//
//  iTermPosixTTYReplacements.c
//  iTerm2
//
//  Created by George Nachman on 7/25/19.
//

#import "iTermPosixTTYReplacements.h"
#import "iTermCLogging.h"

#include <assert.h>
#include <fcntl.h>
#include <os/availability.h>
#include <paths.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/errno.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <util.h>

// https://gitlab.com/gnachman/iterm2/-/issues/10360
// https://web.archive.org/web/20240208193541/https://www.qt.io/blog/the-curious-case-of-the-responsible-process
int responsibility_spawnattrs_setdisclaim(posix_spawnattr_t attrs, int disclaim);

static void MakeBlocking(int fd) {
    int flags = fcntl(fd, F_GETFL);
    int rc = 0;
    do {
        rc = fcntl(fd, F_SETFL, flags & (~O_NONBLOCK));
    } while (rc == -1 && errno == EINTR);
}

// Like strerror but it's signal-safe.
const char *iTermStrerror(int err) {
    switch (err) {
        case EPERM:           return "Operation not permitted";
        case ENOENT:          return "No such file or directory";
        case ESRCH:           return "No such process";
        case EINTR:           return "Interrupted system call";
        case EIO:             return "Input/output error";
        case ENXIO:           return "Device not configured";
        case E2BIG:           return "Argument list too long";
        case ENOEXEC:         return "Exec format error";
        case EBADF:           return "Bad file descriptor";
        case ECHILD:          return "No child processes";
        case EDEADLK:         return "Resource deadlock avoided";
        case ENOMEM:          return "Cannot allocate memory";
        case EACCES:          return "Permission denied";
        case EFAULT:          return "Bad address";
        case EBUSY:           return "Device or resource busy";
        case EEXIST:          return "File exists";
        case EXDEV:           return "Cross-device link";
        case ENODEV:          return "Operation not supported by device";
        case ENOTDIR:         return "Not a directory";
        case EISDIR:          return "Is a directory";
        case EINVAL:          return "Invalid argument";
        case ENFILE:          return "Too many open files in system";
        case EMFILE:          return "Too many open files";
        case ENOTTY:          return "Inappropriate ioctl for device";
        case EFBIG:           return "File too large";
        case ENOSPC:          return "No space left on device";
        case ESPIPE:          return "Illegal seek";
        case EROFS:           return "Read-only file system";
        case EMLINK:          return "Too many links";
        case EPIPE:           return "Broken pipe";
        case EDOM:            return "Numerical argument out of domain";
        case ERANGE:          return "Result too large";
        case EAGAIN:          return "Resource temporarily unavailable";
        case EINPROGRESS:     return "Operation now in progress";
        case EALREADY:        return "Operation already in progress";
        case ENOTSOCK:        return "Socket operation on non-socket";
        case EDESTADDRREQ:    return "Destination address required";
        case EMSGSIZE:        return "Message too long";
        case EPROTOTYPE:      return "Protocol wrong type for socket";
        case ENOPROTOOPT:     return "Protocol not available";
        case EPROTONOSUPPORT: return "Protocol not supported";
        case ENOTSUP:         return "Operation not supported";
        case EAFNOSUPPORT:    return "Address family not supported";
        case EADDRINUSE:      return "Address already in use";
        case EADDRNOTAVAIL:   return "Can't assign requested address";
        case ENETDOWN:        return "Network is down";
        case ENETUNREACH:     return "Network unreachable";
        case ENETRESET:       return "Network dropped connection on reset";
        case ECONNABORTED:    return "Software caused connection abort";
        case ECONNRESET:      return "Connection reset by peer";
        case ENOBUFS:         return "No buffer space available";
        case EISCONN:         return "Socket is already connected";
        case ENOTCONN:        return "Socket is not connected";
        case ETIMEDOUT:       return "Operation timed out";
        case ECONNREFUSED:    return "Connection refused";
        case ELOOP:           return "Too many levels of symbolic links";
        case ENAMETOOLONG:    return "File name too long";
        case EHOSTUNREACH:    return "No route to host";
        case ENOTEMPTY:       return "Directory not empty";
        case EDQUOT:          return "Disc quota exceeded";
        case ESTALE:          return "Stale NFS file handle";
        case ENOLCK:          return "No locks available";
        case ENOSYS:          return "Function not implemented";
        case EOVERFLOW:       return "Value too large for data type";
        case ECANCELED:       return "Operation canceled";
        case EIDRM:           return "Identifier removed";
        case ENOMSG:          return "No message of desired type";
        case EILSEQ:          return "Illegal byte sequence";
        case EBADMSG:         return "Bad message";
        case EPROTO:          return "Protocol error";
        case ETIME:           return "STREAM ioctl timeout";
        case ENOPOLICY:       return "No such policy registered";
        case ENOTRECOVERABLE: return "State not recoverable";
        case EOWNERDEAD:      return "Previous owner died";
        case ENOTCAPABLE:     return "Capabilities insufficient";
        default:              return NULL;
    }
}

void iTermExec(const char *argpath,
               char **argv,
               int closeFileDescriptors,
               const char *initialPwd,
               char **newEnviron,
               int errorFd) {
    // BE CAREFUL WHAT YOU DO HERE!
    // See man sigaction for the list of legal function calls to make between fork and exec.

    // Do not start the new process with a signal handler.
    for (int i = 1; i < 32; i++) {
        signal(i, SIG_DFL);
    }

    // Unblock all signals.
    sigset_t signals;
    sigemptyset(&signals);
    sigprocmask(SIG_SETMASK, &signals, NULL);

    // Apple opens files without the close-on-exec flag (e.g., Extras2.rsrc).
    // See issue 2662.
    if (closeFileDescriptors) {
        // If running jobs in servers close file descriptors after exec when it's safe to
        // enumerate files in /dev/fd. This is the potentially very slow path (issue 5391).
        const int dtableSize = getdtablesize();
        for (int j = 3; j < dtableSize; j++) {
            close(j);
        }
    }

    if (initialPwd) {
        chdir(initialPwd);
    }

    // Sub in our environ for the existing one. Since Mac OS doesn't have execvpe, this hack
    // does the job.
    extern char **environ;
    environ = newEnviron;
    execvp(argpath, (char* const*)argv);

    if (errorFd >= 0) {
        const int e = errno;

        MakeBlocking(errorFd);
        iTermSignalSafeWrite(errorFd, "\n\n\n\n");
        iTermSignalSafeWrite(errorFd, "\033[97;41mThe program could not be run (execvp failed)\033[m\n\n");
        iTermSignalSafeWrite(errorFd, "The failing command was:\n");
        iTermSignalSafeWrite(errorFd, argpath);
        // Skip 0 because argv[0] is not informative to the user.
        for (int i = 1; argv[i]; i++) {
            iTermSignalSafeWrite(errorFd, " ");
            iTermSignalSafeWrite(errorFd, argv[i]);
        }
        iTermSignalSafeWrite(errorFd, "\n\n");
        iTermSignalSafeWrite(errorFd, "The reason for the failure was: ");
        const char *str = iTermStrerror(e);
        if (str) {
            iTermSignalSafeWrite(errorFd, str);
            iTermSignalSafeWrite(errorFd, " (errno ");
            iTermSignalSafeWriteInt(errorFd, e);
            iTermSignalSafeWrite(errorFd, ")");
        } else {
            iTermSignalSafeWrite(errorFd, "error number ");
            iTermSignalSafeWriteInt(errorFd, e);
        }
        iTermSignalSafeWrite(errorFd, "\n");
        iTermSignalSafeWrite(errorFd, "\n");
        switch (e) {
            case ENOENT:
                iTermSignalSafeWrite(errorFd, "The command specified in this profile is probably incorrect. Ensure you have provided the full path to the command in Settings > Profiles > General and that you have spelled it correctly. Your $PATH is not searched, so you must provide an absolute path.\n");

                break;
            case E2BIG: {
                iTermSignalSafeWrite(errorFd, "The number of bytes in the new process's argument list is larger than the system-imposed limit.  This limit is specified by the sysctl(3) MIB variable KERN_ARGMAX. The environment is:\n");
                for (int i = 0; environ[i]; i++) {
                    iTermSignalSafeWrite(errorFd, environ[i]);
                    iTermSignalSafeWrite(errorFd, "\n");
                }
                break;
            }
            case EACCES:
                iTermSignalSafeWrite(errorFd, "This error can occur for any of the following reasons:\n");
                iTermSignalSafeWrite(errorFd, "  * Search permission is denied for a component of the path prefix.\n");
                iTermSignalSafeWrite(errorFd, "  * The new process file is not an ordinary file.\n");
                iTermSignalSafeWrite(errorFd, "  * The new process file mode denies execute permission.\n");
                iTermSignalSafeWrite(errorFd, "  * The new process file is on a filesystem mounted with execution disabled (MNT_NOEXEC in ⟨sys/mount.h⟩).\n");
                break;
            case EINVAL:
            case EFAULT:
                iTermSignalSafeWrite(errorFd, "This appears to be a bug in iTerm2. Please report it at https://iterm2.com/bugs.");
                break;
            case EIO:
                iTermSignalSafeWrite(errorFd, "An I/O error occurred while reading from the file system.");
                break;
            case ELOOP:
                iTermSignalSafeWrite(errorFd, "Too many symbolic links were encountered in translating the pathname. This is probably a looping symbolic link.");
                break;
            case ENAMETOOLONG:
                iTermSignalSafeWrite(errorFd, "A component of a pathname exceeded ");
                iTermSignalSafeWriteInt(errorFd, NAME_MAX);
                iTermSignalSafeWrite(errorFd, " characters, or an entire path name exceeded ");
                iTermSignalSafeWriteInt(errorFd, PATH_MAX);
                iTermSignalSafeWrite(errorFd, " characters.");
                break;
            case ENOEXEC:
                iTermSignalSafeWrite(errorFd, "The new process file has the appropriate access permission, but has an unrecognized format (e.g., an invalid magic number in its header).");
                break;
            case ENOMEM:
                iTermSignalSafeWrite(errorFd, "The new process requires more virtual memory than is allowed by the imposed maximum (getrlimit(2)). Check if your system is low on memory using Activity Monitor.");
                break;
            case ENOTDIR:
                iTermSignalSafeWrite(errorFd, "A component of the path prefix is not a directory.");
                break;
            case ETXTBSY:
                iTermSignalSafeWrite(errorFd, "The new process file is a pure procedure (shared text) file that is currently open for writing or reading by some process.");
                break;
            default:
                iTermSignalSafeWrite(errorFd, "This error code is unexpected. Please report the value of Errno at https://iterm2.com/bugs.");
        }
    }
    iTermSignalSafeWrite(errorFd, "\e]1337;ExecFailed\e\\");

    sleep(1);
    _exit(1);
}

void iTermSignalSafeWrite(int fd, const char *message) {
    int len = 0;
    for (int i = 0; message[i]; i++) {
        len++;
    }
    ssize_t rc;
    do {
        rc = write(fd, message, len);
    } while (rc < 0 && (errno == EAGAIN || errno == EINTR));
}

void iTermSignalSafeWriteInt(int fd, int n) {
    if (n == INT_MIN) {
        iTermSignalSafeWrite(fd, "int_min");
        return;
    }
    if (n < 0) {
        iTermSignalSafeWrite(fd, "-");
        n = -n;
    }
    if (n < 10) {
        char str[2] = { n + '0', 0 };
        iTermSignalSafeWrite(fd, str);
        return;
    }
    iTermSignalSafeWriteInt(fd, n / 10);
    iTermSignalSafeWriteInt(fd, n % 10);
}


#pragma mark - Spawn

static _Noreturn void iTermSpawnFailed(const char *argpath, int errorFd, const char *where, int rc) {
    FDLog(LOG_ERR, "## spawn failed ## Program: %s Location: %s Error: %d (%s)",
          argpath, where, rc, strerror(rc));

    iTermSignalSafeWrite(errorFd, "## spawn failed ##\n");
    iTermSignalSafeWrite(errorFd, "Program: ");
    iTermSignalSafeWrite(errorFd, argpath);
    iTermSignalSafeWrite(errorFd, "\n");
    iTermSignalSafeWrite(errorFd, "Location: ");
    iTermSignalSafeWrite(errorFd, where);
    iTermSignalSafeWrite(errorFd, "\n");
    iTermSignalSafeWrite(errorFd, "Error: ");
    iTermSignalSafeWriteInt(errorFd, rc);
    iTermSignalSafeWrite(errorFd, " (");
    iTermSignalSafeWrite(errorFd, strerror(rc));
    iTermSignalSafeWrite(errorFd, ")\n");

    sleep(1);
    _exit(1);
}

static void iTermSpawnInitializeAttrs(const char *argpath, int errorFd,
                                      posix_spawnattr_t *attrsPtr, int disclaim) {
    const short flags = POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK |
                        POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETEXEC;

    int rc = posix_spawnattr_init(attrsPtr);
    if (rc != 0) {
        iTermSpawnFailed(argpath, errorFd, "posix_spawnattr_init", rc);
    }
    rc = posix_spawnattr_setflags(attrsPtr, flags);
    if (rc != 0) {
        iTermSpawnFailed(argpath, errorFd, "posix_spawnattr_setflags", rc);
    }
    if (disclaim) {
        rc = responsibility_spawnattrs_setdisclaim(attrsPtr, 1);
        if (rc != 0) {
            iTermSpawnFailed(argpath, errorFd, "responsibility_spawnattrs_setdisclaim", rc);
        }
    }

    // Reset every signal to its default disposition in the child, matching the
    // iTermExec path, which does signal(i, SIG_DFL) for all signals. A full set is
    // required: POSIX_SPAWN_SETSIGDEF forces the listed signals to SIG_DFL, and
    // without them a signal the parent had ignored (SIG_IGN) would be inherited as
    // ignored. The previous code filled the set and then removed every signal,
    // leaving it empty, so ignored signals were not reset.
    sigset_t default_signals;
    sigfillset(&default_signals);
    posix_spawnattr_setsigdefault(attrsPtr, &default_signals);

    // Unblock all signals.
    sigset_t signals;
    sigemptyset(&signals);
    posix_spawnattr_setsigmask(attrsPtr, &signals);

}

static void iTermSpawnInitializeActions(const char *argpath,
                                        int errorFd,
                                        posix_spawn_file_actions_t *actionsPtr,
                                        const char *initialPwd) {
    int rc = posix_spawn_file_actions_init(actionsPtr);
    if (rc != 0) {
        iTermSpawnFailed(argpath, errorFd, "posix_spawn_file_actions_init", rc);
    }
    for (int fd = STDIN_FILENO; fd <= STDERR_FILENO; ++fd) {
        rc = posix_spawn_file_actions_addinherit_np(actionsPtr, fd);
        if (rc != 0) {
            iTermSpawnFailed(argpath, errorFd, "posix_spawn_file_actions_addinherit_np", rc);
        }
    }
    if (initialPwd) {
        // This function runs after fork(), so stat() is safe here. Match the fork-and-exec path's
        // best-effort working-directory behavior instead of failing the launch when a restored
        // directory disappears between arrangement loading and process creation.
        struct stat sb;
        if (stat(initialPwd, &sb) == 0 && S_ISDIR(sb.st_mode)) {
            rc = posix_spawn_file_actions_addchdir_np(actionsPtr, initialPwd);
            if (rc != 0) {
                iTermSpawnFailed(argpath, errorFd, "posix_spawn_file_actions_addchdir_np", rc);
            }
        }
    }
}

// Resolve a bare executable name against $PATH, mirroring execvp. posix_spawn does
// not search PATH and requires an absolute path (issue 12770), so callers can pass
// either an absolute/relative path (containing a slash, used verbatim) or a bare
// name, which is resolved here. On success the resolved path is written into
// `buffer` (of size `bufsize`) and returned; otherwise argpath is returned
// unchanged so posix_spawn reports the failure.
//
// This runs after fork() in the SETEXEC path, so it must be async-signal-safe: no
// malloc and no getenv. PATH is read directly from the child's environment (envp),
// which is the same environment posix_spawn hands the child, and access() is
// async-signal-safe.
static const char *iTermResolveExecutable(const char *argpath,
                                          char *const *envp,
                                          char *buffer,
                                          size_t bufsize) {
    if (argpath == NULL || argpath[0] == '\0') {
        return argpath;
    }
    // A name containing a slash is used verbatim, exactly like execvp.
    if (strchr(argpath, '/') != NULL) {
        return argpath;
    }

    const char *path = NULL;
    for (int i = 0; envp && envp[i]; i++) {
        if (strncmp(envp[i], "PATH=", 5) == 0) {
            path = envp[i] + 5;
            break;
        }
    }
    if (path == NULL) {
        // The default search path execvp falls back to when PATH is unset. This is
        // exactly what Libc's _execvpe uses (_PATH_DEFPATH), which is narrower than
        // _PATH_STDPATH.
        path = _PATH_DEFPATH;
    }

    const size_t namelen = strlen(argpath);
    const char *dir = path;
    for (;;) {
        const char *colon = strchr(dir, ':');
        const size_t rawlen = colon ? (size_t)(colon - dir) : strlen(dir);
        // An empty element stands for the current directory, like execvp.
        const char *element = rawlen ? dir : ".";
        const size_t elementLen = rawlen ? rawlen : 1;
        if (elementLen + 1 + namelen + 1 <= bufsize) {
            char *w = buffer;
            memcpy(w, element, elementLen);
            w += elementLen;
            *w++ = '/';
            memcpy(w, argpath, namelen);
            w += namelen;
            *w = '\0';
            // Match execvp's candidate selection. execvp does not use access(); it
            // tries execve on each element and skips the ones that fail with ENOENT,
            // ENOTDIR, or EACCES-on-a-stattable-path. A directory is exactly that last
            // case (execve on a directory returns EACCES), so execvp skips it. But
            // access(X_OK) returns 0 for a directory (its search bit) and for a
            // non-executable-format file, so access alone would stop here and hand a
            // directory to posix_spawn, which then fails and kills the session. Require
            // a regular file in addition to X_OK: access(X_OK) is the right proxy for
            // execve's permission check (it honors euid/egid and ACLs) and S_ISREG
            // reproduces the skip-directories behavior. stat() is async-signal-safe, so
            // it is safe on this post-fork path. Note we still do not reproduce execvp's
            // ENOEXEC -> /bin/sh fallback, so a bare-name shebang-less script that is
            // marked executable will fail here where execvp would run it under sh; that
            // is a rare enough case to leave unsupported.
            struct stat sb;
            if (access(buffer, X_OK) == 0 &&
                stat(buffer, &sb) == 0 &&
                S_ISREG(sb.st_mode)) {
                return buffer;
            }
        }
        if (colon == NULL) {
            break;
        }
        dir = colon + 1;
    }
    // Not found; let posix_spawn report ENOENT against the original name.
    return argpath;
}

// An alternative to iTermExec. See issue 10360. When `disclaim` is set it disclaims
// ownership to improve TCC behavior, which requires posix_spawn; using posix_spawn
// without disclaiming is also supported.
void iTermSpawn(const char *argpath,
                char *const *argv,
                const char *initialPwd,
                char **newEnviron,
                int disclaim) {
    posix_spawnattr_t attrs;
    iTermSpawnInitializeAttrs(argpath, STDERR_FILENO, &attrs, disclaim);
    posix_spawn_file_actions_t actions;
    iTermSpawnInitializeActions(argpath, STDERR_FILENO, &actions, initialPwd);

    char resolvedPath[PATH_MAX];
    const char *execPath = iTermResolveExecutable(argpath, newEnviron, resolvedPath, sizeof(resolvedPath));
    const int rc = posix_spawn(NULL, execPath, &actions, &attrs, argv, newEnviron);
    // SETEXEC never returns on success. Do not spin on process limits.
    iTermSpawnFailed(argpath, STDERR_FILENO, "posix_spawn", rc);
}
