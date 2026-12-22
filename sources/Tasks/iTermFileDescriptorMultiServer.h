//
//  iTermFileDescriptorMultiServer.h
//  iTerm2
//
//  Created by George Nachman on 7/22/19.
//

#include <stdio.h>
#include <unistd.h>

int iTermFileDescriptorMultiServerRun(char *path);

// Owned by the daemon's event loop. Memory is allocated lazily and never
// spilled to disk. Exhausting either budget returns flow control to the PTY.
typedef struct {
    unsigned char *bytes;
    size_t length;
    size_t capacity;
    int keepReading;
    int finished;
} iTermDetachedOutput;

int iTermDetachedOutputCanRead(const iTermDetachedOutput *output);
void iTermDetachedOutputDrain(iTermDetachedOutput *output, int fd);
void iTermDetachedOutputConsume(iTermDetachedOutput *output, size_t count);
void iTermDetachedOutputRelease(iTermDetachedOutput *output);

