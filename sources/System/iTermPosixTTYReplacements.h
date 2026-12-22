//
//  iTermPosixTTYReplacements.h
//  iTerm2
//
//  Created by George Nachman on 7/25/19.
//

#import "iTermTTYState.h"

#include <limits.h>
#include <termios.h>

// Call this in the child after fork. This never returns, even if it can't exec the target.
void iTermExec(const char *argpath,
               char **argv,
               int closeFileDescriptors,
               const char *initialPwd,
               char **newEnviron,
               int errorFd) __attribute__((noreturn));

void iTermSignalSafeWrite(int fd, const char *message);
void iTermSignalSafeWriteInt(int fd, int n);

// Replace the current PTY child with posix_spawn and POSIX_SPAWN_SETEXEC.
// If `disclaim` is nonzero it calls responsibility_spawnattrs_setdisclaim so TCC
// attributes the child's use of protected resources to the child rather than to
// iTerm2 (issue 10360). Disclaiming requires posix_spawn, but using posix_spawn
// does not require disclaiming, so the two are independent.
// Unlike execvp, posix_spawn does not search $PATH; iTermSpawn resolves a bare
// executable name against PATH from newEnviron itself (issue 12770).
void iTermSpawn(const char *argpath,
                char *const *argv,
                const char *initialPwd,
                char **newEnviron,
                int disclaim) __attribute__((noreturn));
