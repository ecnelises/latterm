#ifndef __ITERM_FILE_DESCRIPTOR_SERVER_H
#define __ITERM_FILE_DESCRIPTOR_SERVER_H

#include "iTermFileDescriptorServerShared.h"

// The initial connection is inherited from the parent via socketpair.
int iTermFileDescriptorServerRun(char *path, pid_t childPid, int connectionFd);

#endif  // __ITERM_FILE_DESCRIPTOR_SERVER_H
