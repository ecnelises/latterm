//
//  TaskNotifier.m
//  iTerm
//
//  Created by George Nachman on 12/27/13.
//
//

#import "TaskNotifier.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>

NSString *const kCoprocessStatusChangeNotification = @"kCoprocessStatusChangeNotification";

static volatile sig_atomic_t wakeupWriter = -1;

static void HandleSigChld(int signo) {
    UnblockTaskNotifier();
}

int TaskNotifierCreateWakeupPipe(void) {
    int fds[2];
    if (pipe(fds) != 0) { return -1; }
    for (int i = 0; i < 2; i++) {
        if (fcntl(fds[i], F_SETFD, FD_CLOEXEC) < 0 || fcntl(fds[i], F_SETFL, O_NONBLOCK) < 0) {
            close(fds[0]);
            close(fds[1]);
            return -1;
        }
    }
    // A restored or tmux-only session can launch a coprocess before
    // any new PTY is created. Install this once with the notifier.
    struct sigaction action = { 0 };
    action.sa_handler = HandleSigChld;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART | SA_NOCLDSTOP;
    if (sigaction(SIGCHLD, &action, NULL) != 0) {
        close(fds[0]);
        close(fds[1]);
        return -1;
    }
    wakeupWriter = fds[1];
    return fds[0];
}

// May be called inside SIGCHLD. Do not enter Swift or Objective-C here.
void UnblockTaskNotifier(void) {
    const int saved = errno;
    const int fd = wakeupWriter;
    if (fd >= 0) {
        const char byte = 0;
        while (write(fd, &byte, 1) < 0 && errno == EINTR) {}
    }
    errno = saved;
}
