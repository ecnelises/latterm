//
//  iTermMultiServerProtocol.h
//  iTerm2
//
//  Created by George Nachman on 7/25/19.
//

#import "iTermClientServerProtocol.h"

enum {
    iTermMultiServerProtocolVersionRejected = -1,
    iTermMultiServerProtocolVersion1 = 1,
    iTermMultiServerProtocolVersion2 = 2,
    iTermMultiServerProtocolVersion3 = 3,
    iTermMultiServerProtocolVersion4 = 4,
    iTermMultiServerMaximumMessageSize = 1024 * 1024,
    iTermMultiServerMaximumOutputPerJob = 8 * 1024 * 1024,
    iTermMultiServerMaximumOutputPerServer = 64 * 1024 * 1024
};

typedef enum {
    iTermMultiServerTagType,

    iTermMultiServerTagHandshakeRequestClientMaximumProtocolVersion,

    iTermMultiServerTagHandshakeResponseProtocolVersion,
    iTermMultiServerTagHandshakeResponseChildReportsNumChildren,
    iTermMultiServerTagHandshakeResponseProcessID,

    iTermMultiServerTagLaunchRequestPath,
    iTermMultiServerTagLaunchRequestArgv,
    iTermMultiServerTagLaunchRequestEnvironment,
    iTermMultiServerTagLaunchRequestColumns,
    iTermMultiServerTagLaunchRequestRows,
    iTermMultiServerTagLaunchRequestPixelWidth,
    iTermMultiServerTagLaunchRequestPixelHeight,
    iTermMultiServerTagLaunchRequestIsUTF8,
    iTermMultiServerTagLaunchRequestPwd,
    iTermMultiServerTagLaunchRequestUniqueId,

    iTermMultiServerTagWaitRequestPid,
    iTermMultiServerTagWaitRequestRemovePreemptively,

    iTermMultiServerTagWaitResponsePid,
    iTermMultiServerTagWaitResponseStatus,
    iTermMultiServerTagWaitResponseResultType,

    iTermMultiServerTagLaunchResponseStatus,
    iTermMultiServerTagLaunchResponsePid,
    iTermMultiServerTagLaunchResponseUniqueID,
    iTermMultiServerTagLaunchResponseTty,

    iTermMultiServerTagReportChildIsLast,
    iTermMultiServerTagReportChildPid,
    iTermMultiServerTagReportChildPath,
    iTermMultiServerTagReportChildArgs,
    iTermMultiServerTagReportChildEnv,
    iTermMultiServerTagReportChildPwd,
    iTermMultiServerTagReportChildIsUTF8,
    iTermMultiServerTagReportChildTerminated,
    iTermMultiServerTagReportChildTTY,

    iTermMultiServerTagTerminationPid,
    iTermMultiServerTagTerminationStatus,

    // Appended to preserve all version 2 tag values.
    iTermMultiServerTagJobID,
    iTermMultiServerTagOutputLength,
    iTermMultiServerTagHandoffPID,
    iTermMultiServerTagHandoffConsumed,
    iTermMultiServerTagHandoffKeepReading,
    iTermMultiServerTagHandoffAccepted,
} iTermMultiServerTagLaunch;

typedef struct {
    // iTermMultiServerTagHandshakeRequestClientMaximumProtocolVersion
    int maximumProtocolVersion;
} iTermMultiServerRequestHandshake;

typedef struct {
    // iTermMultiServerTagHandshakeResponseProtocolVersion
    int protocolVersion;

    // iTermMultiServerTagHandshakeResponseChildReportsNumChildren
    int numChildren;

    // iTermMultiServerTagHandshakeResponseProcessID
    int pid;
} iTermMultiServerResponseHandshake;

typedef struct {
    // iTermMultiServerTagLaunchRequestPath
    const char *path;

    // iTermMultiServerTagLaunchRequestArgv
    char **argv;
    int argc;

    // iTermMultiServerTagLaunchRequestEnvironment
    char **envp;
    int envc;

    // iTermMultiServerTagLaunchRequestColumns
    int columns;

    // iTermMultiServerTagLaunchRequestRows
    int rows;

    // iTermMultiServerTagLaunchRequestPixelWidth
    int pixel_width;

    // iTermMultiServerTagLaunchRequestPixelHeight
    int pixel_height;

    // iTermMultiServerTagLaunchRequestIsUTF8
    int isUTF8;

    // iTermMultiServerTagLaunchRequestPwd
    const char *pwd;

    // iTermMultiServerTagLaunchRequestUniqueId
    unsigned long long uniqueId;
} iTermMultiServerRequestLaunch;

// NOTE: The PTY master file descriptor is also passed with this message.
typedef struct {
    // 0 means success. Otherwise, gives errno from fork or execve.
    // iTermMultiServerTagLaunchResponseStatus
    int status;

    // Only defined if status is 0.
    // iTermMultiServerTagLaunchResponsePid
    pid_t pid;

    // File descriptor. Passed out of band.
    int fd;

    // iTermMultiServerTagLaunchResponseUniqueID
    unsigned long long uniqueId;

    // iTermMultiServerTagLaunchResponseTty
    const char *tty;
} iTermMultiServerResponseLaunch;

typedef struct {
    // iTermMultiServerTagWaitRequestPid
    pid_t pid;

    // iTermMultiServerTagWaitRequestRemovePreemptively
    int removePreemptively;
    unsigned long long uniqueId;  // Version 4 and later.
} iTermMultiServerRequestWait;

// A note on preemptive wait: we use this when we kill the child with a signal.
// The server doesn't remove its reference to the child immediately, but the
// client does. That's because the client is unilaterally breaking ties with
// this child. If for some reason it does not die, the server is responsible
// for wait()ing on it eventually. So it is possible that they will get out of
// sync. This will be resolved on the next attach, when that child will come
// back as an orphan.
typedef int iTermMultiServerResponseWaitResultType;
enum iTermMultiServerResponseWaitResultType {
    iTermMultiServerResponseWaitResultTypePreemptive = 1,  // Child marked as future termination for preemptive wait.
    iTermMultiServerResponseWaitResultTypeStatusIsValid = 0,  // No error. Status is valid. Child has been removed.
    iTermMultiServerResponseWaitResultTypeNoSuchChild = -1,  // No such child
    iTermMultiServerResponseWaitResultTypeNotTerminated = -2,  // Child not terminated
};

typedef struct {
    // iTermMultiServerTagWaitResponsePid
    pid_t pid;

    // iTermMultiServerTagWaitResponseStatus
    // Meaningful only if resultType is .statusIsValid. Gives exit status from waitpid().
    int status;

    // iTermMultiServerTagWaitResponseResultType
    iTermMultiServerResponseWaitResultType resultType;
    unsigned long long uniqueId;  // Version 4 and later.
} iTermMultiServerResponseWait;

typedef struct iTermMultiServerReportChild {
    // iTermMultiServerTagReportChildIsLast
    int isLast;

    // iTermMultiServerTagReportChildPid
    pid_t pid;

    // Old reports include the executable, arguments and environment here.
    // Clients skip those fields. Helpers preserve the tags with empty values.

    // iTermMultiServerTagReportChildIsUTF8
    int isUTF8;

    // iTermMultiServerTagReportChildTerminated
    int terminated;  // you should send iTermMultiServerResponseWait

    // iTermMultiServerTagReportChildTTY
    const char *tty;

    // Version 3 and later. The control message is followed by exactly
    // outputLength bytes of raw PTY data before the next length prefix.
    unsigned long long uniqueId;
    int outputLength;

    // Sent out-of-band
    int fd;
} iTermMultiServerReportChild;

// Version 3. The client acknowledges bytes after delivery to its task.
// A deliberate quit also asks the daemon to read after the client leaves.
typedef struct {
    pid_t pid;
    unsigned long long uniqueId;
    int consumed;
    int keepReading;
} iTermMultiServerRequestHandoff;

// Version 4. A clean quit can wait for a positive reply from the daemon
// instead of relying on a write to the kernel's control pipe.
typedef struct {
    pid_t pid;
    unsigned long long uniqueId;
    int accepted;
} iTermMultiServerResponseHandoff;

typedef enum {
    iTermMultiServerRPCTypeHandshake,  // Client-originated, has response
    iTermMultiServerRPCTypeLaunch,  // Client-originated, has response
    iTermMultiServerRPCTypeWait,  // Client-originated, has response
    iTermMultiServerRPCTypeReportChild,  // Server-originated, no response.
    iTermMultiServerRPCTypeTermination,  // Server-originated, no response.
    iTermMultiServerRPCTypeHello,  // Server-originated, no response.
    iTermMultiServerRPCTypeHandoff,  // Version 4 replies to keep-reading requests.
} iTermMultiServerRPCType;

// You should send iTermMultiServerResponseWait after getting this.
typedef struct {
    // iTermMultiServerTagTerminationPid
    pid_t pid;
    unsigned long long uniqueId;  // Version 4 and later.
} iTermMultiServerReportTermination;

typedef struct {
    iTermMultiServerRPCType type;
    union {
        iTermMultiServerRequestHandshake handshake;
        iTermMultiServerRequestLaunch launch;
        iTermMultiServerRequestWait wait;
        iTermMultiServerRequestHandoff handoff;
    } payload;
} iTermMultiServerClientOriginatedMessage;

typedef struct {
} iTermMultiServerHello;

typedef struct iTermMultiServerServerOriginatedMessage {
    iTermMultiServerRPCType type;
    union {
        iTermMultiServerResponseHandshake handshake;
        iTermMultiServerResponseLaunch launch;
        iTermMultiServerResponseWait wait;
        iTermMultiServerResponseHandoff handoff;
        iTermMultiServerReportTermination termination;
        iTermMultiServerReportChild reportChild;
        iTermMultiServerHello hello;
    } payload;
} iTermMultiServerServerOriginatedMessage;

int __attribute__((warn_unused_result))
iTermMultiServerProtocolParseMessageFromClient(iTermClientServerProtocolMessage *message,
                                               iTermMultiServerClientOriginatedMessage *out);

int __attribute__((warn_unused_result))
iTermMultiServerProtocolParseMessageFromServer(const void *bytes, size_t length, int descriptor,
                                               iTermMultiServerServerOriginatedMessage *out);

int __attribute__((warn_unused_result))
iTermMultiServerProtocolEncodeMessageFromServer(iTermMultiServerServerOriginatedMessage *obj,
                                                iTermClientServerProtocolMessage *message);

void iTermMultiServerClientOriginatedMessageFree(iTermMultiServerClientOriginatedMessage *obj);
void iTermMultiServerServerOriginatedMessageFree(iTermMultiServerServerOriginatedMessage *obj);

// Receive at most length bytes into caller-owned storage. On success the
// caller owns *descriptor if it is nonnegative. Zero means EOF.
ssize_t __attribute__((warn_unused_result))
iTermMultiServerReceive(int socket, void *bytes, size_t length, int *descriptor);

// Read one length-prefixed request from a control pipe.
int __attribute__((warn_unused_result))
iTermMultiServerRead(int fd, iTermClientServerProtocolMessage *message);
