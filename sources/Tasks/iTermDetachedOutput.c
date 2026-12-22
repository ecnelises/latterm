// Bounded, lossless storage for deliberately detached PTYs. The server
// runs a single event loop, so all jobs share one allocation budget.
#include "iTermFileDescriptorMultiServer.h"
#include "iTermMultiServerProtocol.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

static size_t allocatedBytes;

int iTermDetachedOutputCanRead(const iTermDetachedOutput *output) {
    if (!output->keepReading || output->finished) {
        return 0;
    }
    return output->length < output->capacity ||
        (output->capacity < iTermMultiServerMaximumOutputPerJob &&
         allocatedBytes < iTermMultiServerMaximumOutputPerServer);
}

static int ReserveForRead(iTermDetachedOutput *output) {
    if (output->length < output->capacity) {
        return 1;
    }
    const size_t remaining = iTermMultiServerMaximumOutputPerServer - allocatedBytes;
    const size_t room = iTermMultiServerMaximumOutputPerJob - output->capacity;
    const size_t limit = remaining < room ? remaining : room;
    const size_t increment = output->capacity ? output->capacity : 16384;
    const size_t extra = increment < limit ? increment : limit;
    if (!extra) {
        return 0;
    }
    unsigned char *bytes = realloc(output->bytes, output->capacity + extra);
    if (!bytes) {
        // Do not consume a single byte that we cannot keep. Avoid a busy
        // loop under memory pressure and let the next client read the PTY.
        output->keepReading = 0;
        return 0;
    }
    output->bytes = bytes;
    output->capacity += extra;
    allocatedBytes += extra;
    return 1;
}

void iTermDetachedOutputDrain(iTermDetachedOutput *output, int fd) {
    // A busy producer must yield to other panes, SIGCHLD and reconnects.
    // Never read speculatively past a full buffer.
    size_t budget = 64 * 1024;
    while (budget && iTermDetachedOutputCanRead(output) && ReserveForRead(output)) {
        const size_t room = output->capacity - output->length;
        const ssize_t n = read(fd, output->bytes + output->length, room < budget ? room : budget);
        if (n > 0) {
            output->length += n;
            budget -= n;
            continue;
        }
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n == 0 || errno != EAGAIN) {
            output->finished = 1;
        }
        return;
    }
}

void iTermDetachedOutputConsume(iTermDetachedOutput *output, size_t count) {
    if (!count || count > output->length) {
        return;
    }
    if (count == output->length) {
        iTermDetachedOutputRelease(output);
        return;
    }
    output->length -= count;
    memmove(output->bytes, output->bytes + count, output->length);
}

void iTermDetachedOutputRelease(iTermDetachedOutput *output) {
    allocatedBytes -= output->capacity;
    free(output->bytes);
    *output = (iTermDetachedOutput){ 0 };
}
