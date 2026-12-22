// Entry points for the bundled helper, always in a fresh process image.
#include "iTermFileDescriptorMultiServer.h"
#include "iTermFileDescriptorSocketPath.h"
#include "iTermPosixTTYReplacements.h"
#include "iTermResourceLimitsHelper.h"
#include "legacy_server.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>

static int RunPTY(int singleServer, int argc, char **argv, char **environment) {
    // Spawn already gave us a session and mapped the descriptors. On
    // Darwin, setsid + dup2 alone does not establish a controlling terminal.
    const int slave = singleServer ? STDOUT_FILENO : STDIN_FILENO;
    if (ioctl(slave, TIOCSCTTY, 0) < 0) {
        dprintf(STDOUT_FILENO, "Could not acquire the terminal: %s\r\n", strerror(errno));
        return 1;
    }
    iTermResourceLimitsHelperApplySpawnLimits(argv[2]);
    const char *directory = argv[3];
    if (*directory) {
        // Keep the existing best-effort behavior for a deleted working directory.
        (void)chdir(directory);
    }
    if (singleServer) {
        if (strchr(argv[4], '/')) { return 1; }
        iTermFileDescriptorSetSocketNamePrefix(argv[4]);
        return iterm2_server(argc - 5, argv + 5);
    }
    iTermExec(argv[4], argv + 5, 0, NULL, environment, STDERR_FILENO);
}

int main(int argc, char **argv, char **environment) {
    if (argc == 2) {
        return iTermFileDescriptorMultiServerRun(argv[1]);
    }
    if (argc < 6) { return 1; }
    if (strcmp(argv[1], "--exec-pty") == 0) { return RunPTY(0, argc, argv, environment); }
    if (strcmp(argv[1], "--single-pty") == 0) { return RunPTY(1, argc, argv, environment); }
    return 1;
}
