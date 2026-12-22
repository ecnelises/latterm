//
//  iTermMultiServerProtocol.c
//  iTerm2
//
//  Created by George Nachman on 7/25/19.
//

#import "iTermMultiServerProtocol.h"

#include "DebugLogging.h"

#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <unistd.h>

typedef enum iTermMultiServerProtocolError {
    iTermMultiServerProtocolErrorEncodingFailed = -1,

    iTermMultiServerProtocolErrorMissingType = 1,
    iTermMultiServerProtocolErrorUnknownType = 2,
    iTermMultiServerProtocolErrorUnexpectedType = 3,
    iTermMultiServerProtocolErrorMissingFileDescriptor = 4,
    iTermMultiServerProtocolErrorInvalidHandoff = 5,
    iTermMultiServerProtocolErrorInvalidJobID = 6,

    iTermMultiServerProtocolErrorHandshakeRequestMissingVersion = 100,

    iTermMultiServerProtocolErrorHandshakeResponseMissingVersion = 200,
    iTermMultiServerProtocolErrorHandshakeResponseMissingNumChildren = 201,
    iTermMultiServerProtocolErrorHandshakeResponseMissingProcessID = 202,
    iTermMultiServerProtocolErrorHandshakeResponseInvalidNumberOfChildren = 203,

    iTermMultiServerProtocolErrorLaunchRequestMissingPath = 300,
    iTermMultiServerProtocolErrorLaunchRequestMissingArgv = 301,
    iTermMultiServerProtocolErrorLaunchRequestMissingEnviron = 302,
    iTermMultiServerProtocolErrorLaunchRequestMissingColumns = 303,
    iTermMultiServerProtocolErrorLaunchRequestMissingRows = 304,
    iTermMultiServerProtocolErrorLaunchRequestMissingPixelWidth = 305,
    iTermMultiServerProtocolErrorLaunchRequestMissingPixelHeight = 306,
    iTermMultiServerProtocolErrorLaunchRequestMissingUTF8 = 307,
    iTermMultiServerProtocolErrorLaunchRequestMissingPWD = 308,
    iTermMultiServerProtocolErrorLaunchRequestMissingUniqueID = 309,

    iTermMultiServerProtocolErrorLaunchResponseMissingStatus = 400,
    iTermMultiServerProtocolErrorLaunchResponseMissingPID = 401,
    iTermMultiServerProtocolErrorLaunchResponseMissingUniqueID = 402,
    iTermMultiServerProtocolErrorLaunchResponseMissingTTY = 403,

    iTermMultiServerProtocolErrorWaitRequestMissingPID = 500,
    iTermMultiServerProtocolErrorWaitRequestMissingRemovePreemptively = 501,

    iTermMultiServerProtocolErrorWaitResponseMissingPID = 600,
    iTermMultiServerProtocolErrorWaitResponseMissingStatus = 601,
    iTermMultiServerProtocolErrorWaitResponseMissingErrno = 602,

    iTermMultiServerProtocolErrorReportChildMissingIsLast = 700,
    iTermMultiServerProtocolErrorReportChildMissingPID = 701,
    iTermMultiServerProtocolErrorReportChildMissingPath = 702,
    iTermMultiServerProtocolErrorReportChildMissingArgs = 703,
    iTermMultiServerProtocolErrorReportChildMissingEnviron = 704,
    iTermMultiServerProtocolErrorReportChildMissingIsUTF8 = 705,
    iTermMultiServerProtocolErrorReportChildMissingPWD = 706,
    iTermMultiServerProtocolErrorReportChildMissingTerminated = 707,
    iTermMultiServerProtocolErrorReportChildMissingTTY = 708,

    iTermMultiServerProtocolErrorTerminationMissingPID = 800,
} iTermMultiServerProtocolError;

static int ParseHandshakeRequest(iTermClientServerProtocolMessageParser *parser,
                                 iTermMultiServerRequestHandshake *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->maximumProtocolVersion, sizeof(out->maximumProtocolVersion), iTermMultiServerTagHandshakeRequestClientMaximumProtocolVersion)) {
        return iTermMultiServerProtocolErrorHandshakeRequestMissingVersion;
    }
    return 0;
}

static int ParseHandshakeResponse(iTermClientServerProtocolMessageParser *parser,
                                  iTermMultiServerResponseHandshake *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->protocolVersion, sizeof(out->protocolVersion), iTermMultiServerTagHandshakeResponseProtocolVersion)) {
        return iTermMultiServerProtocolErrorHandshakeResponseMissingVersion;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->numChildren, sizeof(out->numChildren), iTermMultiServerTagHandshakeResponseChildReportsNumChildren)) {
        return iTermMultiServerProtocolErrorHandshakeResponseMissingNumChildren;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagHandshakeResponseProcessID)) {
        return iTermMultiServerProtocolErrorHandshakeResponseMissingProcessID;
    }
    if (out->numChildren < 0 || out->numChildren > 1024) {
        return iTermMultiServerProtocolErrorHandshakeResponseInvalidNumberOfChildren;
    }
    return 0;
}

static int EncodeHandshakeResponse(iTermClientServerProtocolMessageEncoder *encoder,
                                   iTermMultiServerResponseHandshake *handshake) {
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &handshake->protocolVersion, sizeof(handshake->protocolVersion), iTermMultiServerTagHandshakeResponseProtocolVersion)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &handshake->numChildren, sizeof(handshake->numChildren), iTermMultiServerTagHandshakeResponseChildReportsNumChildren)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &handshake->pid, sizeof(handshake->pid), iTermMultiServerTagHandshakeResponseProcessID)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return 0;
}

static int ParseLaunchRequest(iTermClientServerProtocolMessageParser *parser,
                             iTermMultiServerRequestLaunch *out) {
    if (iTermClientServerProtocolParseTaggedString(parser, (char **)&out->path, iTermMultiServerTagLaunchRequestPath)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingPath;
    }
    if (iTermClientServerProtocolParseTaggedStringArray(parser, (char ***)&out->argv, &out->argc, iTermMultiServerTagLaunchRequestArgv)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingArgv;
    }
    if (iTermClientServerProtocolParseTaggedStringArray(parser, (char ***)&out->envp, &out->envc, iTermMultiServerTagLaunchRequestEnvironment)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingEnviron;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->columns, sizeof(out->columns), iTermMultiServerTagLaunchRequestColumns)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingColumns;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->rows, sizeof(out->rows), iTermMultiServerTagLaunchRequestRows)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingRows;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pixel_width, sizeof(out->pixel_width), iTermMultiServerTagLaunchRequestPixelWidth)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingPixelWidth;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pixel_height, sizeof(out->pixel_height), iTermMultiServerTagLaunchRequestPixelHeight)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingPixelHeight;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->isUTF8, sizeof(out->isUTF8), iTermMultiServerTagLaunchRequestIsUTF8)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingUTF8;
    }
    if (iTermClientServerProtocolParseTaggedString(parser, (char **)&out->pwd, iTermMultiServerTagLaunchRequestPwd)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingPWD;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->uniqueId, sizeof(out->uniqueId), iTermMultiServerTagLaunchRequestUniqueId)) {
        return iTermMultiServerProtocolErrorLaunchRequestMissingUniqueID;
    }
    return 0;
}

static int ParseLaunchResponse(iTermClientServerProtocolMessageParser *parser,
                               iTermMultiServerResponseLaunch *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->status, sizeof(out->status), iTermMultiServerTagLaunchResponseStatus)) {
        return iTermMultiServerProtocolErrorLaunchResponseMissingStatus;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagLaunchResponsePid)) {
        return iTermMultiServerProtocolErrorLaunchResponseMissingPID;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->uniqueId, sizeof(out->uniqueId), iTermMultiServerTagLaunchResponseUniqueID)) {
        return iTermMultiServerProtocolErrorLaunchResponseMissingUniqueID;
    }
    if (iTermClientServerProtocolParseTaggedString(parser, (char **)&out->tty, iTermMultiServerTagLaunchResponseTty)) {
        return iTermMultiServerProtocolErrorLaunchResponseMissingTTY;
    }
    return 0;
}

static int EncodeLaunchResponse(iTermClientServerProtocolMessageEncoder *encoder,
                                iTermMultiServerResponseLaunch *launch) {
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &launch->status, sizeof(launch->status), iTermMultiServerTagLaunchResponseStatus)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &launch->pid, sizeof(launch->pid), iTermMultiServerTagLaunchResponsePid)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &launch->uniqueId, sizeof(launch->uniqueId), iTermMultiServerTagLaunchResponseUniqueID)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedString(encoder, launch->tty, iTermMultiServerTagLaunchResponseTty)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return 0;
}

// Versions 2 and 3 end their wait and termination frames before this
// field. Version 4 requires it at both endpoints after negotiation.
static int ParseOptionalJobID(iTermClientServerProtocolMessageParser *parser, unsigned long long *jobID) {
    const size_t end = parser->message->ioVectors[0].iov_len;
    if ((size_t)parser->offset == end) { return 0; }
    if (iTermClientServerProtocolParseTaggedInt(parser, jobID, sizeof(*jobID), iTermMultiServerTagJobID) ||
        !*jobID || (size_t)parser->offset != end) {
        return iTermMultiServerProtocolErrorInvalidJobID;
    }
    return 0;
}

static int EncodeOptionalJobID(iTermClientServerProtocolMessageEncoder *encoder, unsigned long long jobID) {
    if (jobID && iTermClientServerProtocolEncodeTaggedInt(encoder, &jobID, sizeof(jobID), iTermMultiServerTagJobID)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return 0;
}

static int ParseWaitRequest(iTermClientServerProtocolMessageParser *parser,
                            iTermMultiServerRequestWait *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagWaitRequestPid)) {
        return iTermMultiServerProtocolErrorWaitRequestMissingPID;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->removePreemptively, sizeof(out->removePreemptively), iTermMultiServerTagWaitRequestRemovePreemptively)) {
        return iTermMultiServerProtocolErrorWaitRequestMissingRemovePreemptively;
    }
    return ParseOptionalJobID(parser, &out->uniqueId);
}

static int ParseWaitResponse(iTermClientServerProtocolMessageParser *parser,
                             iTermMultiServerResponseWait *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagWaitResponsePid)) {
        return iTermMultiServerProtocolErrorWaitResponseMissingPID;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->status, sizeof(out->status), iTermMultiServerTagWaitResponseStatus)) {
        return iTermMultiServerProtocolErrorWaitResponseMissingStatus;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->resultType, sizeof(out->resultType), iTermMultiServerTagWaitResponseResultType)) {
        return iTermMultiServerProtocolErrorWaitResponseMissingErrno;
    }
    return ParseOptionalJobID(parser, &out->uniqueId);
}

static int EncodeWaitResponse(iTermClientServerProtocolMessageEncoder *encoder,
                              iTermMultiServerResponseWait *wait) {
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &wait->pid, sizeof(wait->pid), iTermMultiServerTagWaitResponsePid)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &wait->status, sizeof(wait->status), iTermMultiServerTagWaitResponseStatus)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &wait->resultType, sizeof(wait->resultType), iTermMultiServerTagWaitResponseResultType)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return EncodeOptionalJobID(encoder, wait->uniqueId);
}

static int ParseReportChild(iTermClientServerProtocolMessageParser *parser,
                            iTermMultiServerReportChild *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->isLast, sizeof(out->isLast), iTermMultiServerTagReportChildIsLast)) {
        return iTermMultiServerProtocolErrorReportChildMissingIsLast;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagReportChildPid)) {
        return iTermMultiServerProtocolErrorReportChildMissingPID;
    }
    if (iTermClientServerProtocolParseTaggedString(parser, NULL, iTermMultiServerTagReportChildPath)) {
        return iTermMultiServerProtocolErrorReportChildMissingPath;
    }
    if (iTermClientServerProtocolParseTaggedStringArray(parser, NULL, NULL, iTermMultiServerTagReportChildArgs)) {
        return iTermMultiServerProtocolErrorReportChildMissingArgs;
    }
    if (iTermClientServerProtocolParseTaggedStringArray(parser, NULL, NULL, iTermMultiServerTagReportChildEnv)) {
        return iTermMultiServerProtocolErrorReportChildMissingEnviron;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->isUTF8, sizeof(out->isUTF8), iTermMultiServerTagReportChildIsUTF8)) {
        return iTermMultiServerProtocolErrorReportChildMissingIsUTF8;
    }
    if (iTermClientServerProtocolParseTaggedString(parser, NULL, iTermMultiServerTagReportChildPwd)) {
        return iTermMultiServerProtocolErrorReportChildMissingPWD;
    }
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->terminated, sizeof(out->terminated), iTermMultiServerTagReportChildTerminated)) {
        return iTermMultiServerProtocolErrorReportChildMissingTerminated;
    }
    if (iTermClientServerProtocolParseTaggedString(parser, (char **)&out->tty, iTermMultiServerTagReportChildTTY)) {
        return iTermMultiServerProtocolErrorReportChildMissingTTY;
    }
    // Old daemons end the report after tty.
    const size_t end = parser->message->ioVectors[0].iov_len;
    if ((size_t)parser->offset < end) {
        if (iTermClientServerProtocolParseTaggedInt(parser, &out->uniqueId, sizeof(out->uniqueId), iTermMultiServerTagJobID) ||
            iTermClientServerProtocolParseTaggedInt(parser, &out->outputLength, sizeof(out->outputLength), iTermMultiServerTagOutputLength) ||
            !out->uniqueId || out->outputLength < 0 || out->outputLength > iTermMultiServerMaximumOutputPerJob ||
            (size_t)parser->offset != end) {
            return iTermMultiServerProtocolErrorInvalidHandoff;
        }
    }
    return 0;
}

static int EncodeReportChild(iTermClientServerProtocolMessageEncoder *encoder,
                             iTermMultiServerReportChild *obj) {
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->isLast, sizeof(obj->isLast), iTermMultiServerTagReportChildIsLast)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->pid, sizeof(obj->pid), iTermMultiServerTagReportChildPid)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedString(encoder, "", iTermMultiServerTagReportChildPath)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedStringArray(encoder, NULL, 0, iTermMultiServerTagReportChildArgs)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedStringArray(encoder, NULL, 0, iTermMultiServerTagReportChildEnv)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->isUTF8, sizeof(obj->isUTF8), iTermMultiServerTagReportChildIsUTF8)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedString(encoder, "", iTermMultiServerTagReportChildPwd)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->terminated, sizeof(obj->terminated), iTermMultiServerTagReportChildTerminated)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (iTermClientServerProtocolEncodeTaggedString(encoder, obj->tty, iTermMultiServerTagReportChildTTY)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    if (obj->uniqueId &&
        (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->uniqueId, sizeof(obj->uniqueId), iTermMultiServerTagJobID) ||
         iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->outputLength, sizeof(obj->outputLength), iTermMultiServerTagOutputLength))) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return 0;
}

static int ParseHandoff(iTermClientServerProtocolMessageParser *parser, iTermMultiServerRequestHandoff *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagHandoffPID) ||
        iTermClientServerProtocolParseTaggedInt(parser, &out->uniqueId, sizeof(out->uniqueId), iTermMultiServerTagJobID) ||
        iTermClientServerProtocolParseTaggedInt(parser, &out->consumed, sizeof(out->consumed), iTermMultiServerTagHandoffConsumed) ||
        iTermClientServerProtocolParseTaggedInt(parser, &out->keepReading, sizeof(out->keepReading), iTermMultiServerTagHandoffKeepReading) ||
        out->pid <= 0 || !out->uniqueId || out->consumed < 0 || out->consumed > iTermMultiServerMaximumOutputPerJob ||
        (out->keepReading != 0 && out->keepReading != 1)) {
        return iTermMultiServerProtocolErrorInvalidHandoff;
    }
    return 0;
}

static int ParseHandoffResponse(iTermClientServerProtocolMessageParser *parser, iTermMultiServerResponseHandoff *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagHandoffPID) ||
        iTermClientServerProtocolParseTaggedInt(parser, &out->uniqueId, sizeof(out->uniqueId), iTermMultiServerTagJobID) ||
        iTermClientServerProtocolParseTaggedInt(parser, &out->accepted, sizeof(out->accepted), iTermMultiServerTagHandoffAccepted) ||
        out->pid <= 0 || !out->uniqueId || (out->accepted != 0 && out->accepted != 1) ||
        (size_t)parser->offset != parser->message->ioVectors[0].iov_len) {
        return iTermMultiServerProtocolErrorInvalidHandoff;
    }
    return 0;
}

static int EncodeHandoffResponse(iTermClientServerProtocolMessageEncoder *encoder, iTermMultiServerResponseHandoff *obj) {
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->pid, sizeof(obj->pid), iTermMultiServerTagHandoffPID) ||
        iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->uniqueId, sizeof(obj->uniqueId), iTermMultiServerTagJobID) ||
        iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->accepted, sizeof(obj->accepted), iTermMultiServerTagHandoffAccepted)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return 0;
}

static int ParseTermination(iTermClientServerProtocolMessageParser *parser,
                            iTermMultiServerReportTermination *out) {
    if (iTermClientServerProtocolParseTaggedInt(parser, &out->pid, sizeof(out->pid), iTermMultiServerTagTerminationPid)) {
        return iTermMultiServerProtocolErrorTerminationMissingPID;
    }
    return ParseOptionalJobID(parser, &out->uniqueId);
}

static int EncodeTermination(iTermClientServerProtocolMessageEncoder *encoder,
                             iTermMultiServerReportTermination *obj) {
    if (iTermClientServerProtocolEncodeTaggedInt(encoder, &obj->pid, sizeof(obj->pid), iTermMultiServerTagTerminationPid)) {
        return iTermMultiServerProtocolErrorEncodingFailed;
    }
    return EncodeOptionalJobID(encoder, obj->uniqueId);
}

static int EncodeHello(iTermClientServerProtocolMessageEncoder *encoder,
                       iTermMultiServerHello *obj) {
    return 0;
}

static int ParseHello(iTermClientServerProtocolMessageParser *parser,
                      iTermMultiServerHello *out) {
    return 0;
}

#pragma mark - APIs

int iTermMultiServerProtocolParseMessageFromClient(iTermClientServerProtocolMessage *message,
                                                   iTermMultiServerClientOriginatedMessage *out) {
    memset(out, 0, sizeof(*out));
    iTermClientServerProtocolMessageParser parser = {
        .offset = 0,
        .message = message
    };

    if (iTermClientServerProtocolParseTaggedInt(&parser, &out->type, sizeof(out->type), iTermMultiServerTagType)) {
        return iTermMultiServerProtocolErrorMissingType;
    }
    switch (out->type) {
        case iTermMultiServerRPCTypeHandshake:
            return ParseHandshakeRequest(&parser, &out->payload.handshake);
        case iTermMultiServerRPCTypeLaunch:
            return ParseLaunchRequest(&parser, &out->payload.launch);
        case iTermMultiServerRPCTypeWait:
            return ParseWaitRequest(&parser, &out->payload.wait);
        case iTermMultiServerRPCTypeHandoff:
            return ParseHandoff(&parser, &out->payload.handoff);

        case iTermMultiServerRPCTypeReportChild:  // Server-originated, no response.
        case iTermMultiServerRPCTypeTermination: // Server-originated, no response.
        case iTermMultiServerRPCTypeHello: // Server-originated, no response.
            return iTermMultiServerProtocolErrorUnexpectedType;
    }
    FDLog(LOG_DEBUG, "Parsed message with unknown type %d", (int)out->type);
    return iTermMultiServerProtocolErrorUnknownType;
}

int iTermMultiServerProtocolParseMessageFromServer(const void *bytes, size_t length, int descriptor,
                                               iTermMultiServerServerOriginatedMessage *out) {
    memset(out, 0, sizeof(*out));
    iTermClientServerProtocolMessage temp = { 0 };
    temp.ioVectors[0].iov_base = (void *)bytes;
    temp.ioVectors[0].iov_len = length;
    temp.message.msg_iov = temp.ioVectors;
    iTermClientServerProtocolMessageParser parser = {
        .offset = 0,
        .message = &temp
    };

    if (iTermClientServerProtocolParseTaggedInt(&parser, &out->type, sizeof(out->type), iTermMultiServerTagType)) {
        return iTermMultiServerProtocolErrorMissingType;
    }
    switch (out->type) {
        case iTermMultiServerRPCTypeHandshake:
            return ParseHandshakeResponse(&parser, &out->payload.handshake);

        case iTermMultiServerRPCTypeLaunch: { // Server-originated response to client-originated request
            int rc = ParseLaunchResponse(&parser, &out->payload.launch);
            if (rc) {
                return rc;
            }
            out->payload.launch.fd = descriptor;
            if (out->payload.launch.status != 0) {
                return descriptor < 0 ? 0 : iTermMultiServerProtocolErrorUnexpectedType;
            }
            return descriptor >= 0 ? 0 : iTermMultiServerProtocolErrorMissingFileDescriptor;
        }
        case iTermMultiServerRPCTypeReportChild: {  // Server-originated, no response.
            int rc = ParseReportChild(&parser, &out->payload.reportChild);
            if (rc) {
                return rc;
            }
            out->payload.reportChild.fd = descriptor;
            return descriptor >= 0 ? 0 : iTermMultiServerProtocolErrorMissingFileDescriptor;
        }
        case iTermMultiServerRPCTypeWait:
            return ParseWaitResponse(&parser, &out->payload.wait);

        case iTermMultiServerRPCTypeTermination: // Server-originated, no response.
            return ParseTermination(&parser, &out->payload.termination);

        case iTermMultiServerRPCTypeHello:  // Server-originated, no response.
            if (descriptor < 0) {
                return iTermMultiServerProtocolErrorMissingFileDescriptor;
            }
            return ParseHello(&parser, &out->payload.hello);
        case iTermMultiServerRPCTypeHandoff:
            if (descriptor >= 0) { return iTermMultiServerProtocolErrorUnexpectedType; }
            return ParseHandoffResponse(&parser, &out->payload.handoff);
    }
    return iTermMultiServerProtocolErrorUnknownType;
}

int iTermMultiServerProtocolEncodeMessageFromServer(iTermMultiServerServerOriginatedMessage *obj,
                                                    iTermClientServerProtocolMessage *message) {
    iTermClientServerProtocolMessageEncoder encoder = {
        .offset = 0,
        .message = message
    };
    int status = iTermClientServerProtocolEncodeTaggedInt(&encoder, &obj->type, sizeof(obj->type), iTermMultiServerTagType);
    if (status) {
        return status;
    }
    switch (obj->type) {
        case iTermMultiServerRPCTypeHandshake:
            status = EncodeHandshakeResponse(&encoder, &obj->payload.handshake);
            break;
        case iTermMultiServerRPCTypeLaunch:
            status = EncodeLaunchResponse(&encoder, &obj->payload.launch);
            break;
        case iTermMultiServerRPCTypeWait:
            status = EncodeWaitResponse(&encoder, &obj->payload.wait);
            break;
        case iTermMultiServerRPCTypeReportChild:
            status = EncodeReportChild(&encoder, &obj->payload.reportChild);
            break;
        case iTermMultiServerRPCTypeTermination:
            status = EncodeTermination(&encoder, &obj->payload.termination);
            break;
        case iTermMultiServerRPCTypeHello:
            status = EncodeHello(&encoder, &obj->payload.hello);
            break;
        case iTermMultiServerRPCTypeHandoff:
            status = EncodeHandoffResponse(&encoder, &obj->payload.handoff);
            break;
    }
    if (status) {
        FDLog(LOG_ERR, "Failed to encode job server message type %d", (int)obj->type);
    } else {
        iTermEncoderCommit(&encoder);
        FDLog(LOG_DEBUG, "Encoded job server message type %d in %zu bytes", (int)obj->type, message->ioVectors[0].iov_len);
    }
    return status;
}

static void FreeLaunchRequest(iTermMultiServerRequestLaunch *obj) {
    free((void *)obj->path);
    for (int i = 0; i < obj->argc; i++) {
        free((void *)obj->argv[i]);
    }
    free((void *)obj->argv);
    for (int i = 0; i < obj->envc; i++) {
        free((void *)obj->envp[i]);
    }
    free((void *)obj->envp);
    free((void *)obj->pwd);
    memset(obj, 0xab, sizeof(*obj));
}

static void FreeReportChild(iTermMultiServerReportChild *obj) {
    free((void *)obj->tty);
}

static void FreeHello(iTermMultiServerHello *obj) {
}

static void FreeWaitRequest(iTermMultiServerRequestWait *wait) {
}

static void FreeWaitResponse(iTermMultiServerResponseWait *wait) {
}

static void FreeHandshakeRequest(iTermMultiServerRequestHandshake *handshake) {
}

static void FreeHandshakeResponse(iTermMultiServerResponseHandshake *handshake) {
}

static void FreeLaunchResponse(iTermMultiServerResponseLaunch *launch) {
    free((void *)launch->tty);
}

void iTermMultiServerClientOriginatedMessageFree(iTermMultiServerClientOriginatedMessage *obj) {
    switch (obj->type) {
        case iTermMultiServerRPCTypeHandshake:
            FreeHandshakeRequest(&obj->payload.handshake);
            break;
        case iTermMultiServerRPCTypeLaunch:
            FreeLaunchRequest(&obj->payload.launch);
            break;
        case iTermMultiServerRPCTypeWait:
            FreeWaitRequest(&obj->payload.wait);
            break;
        case iTermMultiServerRPCTypeHandoff:
        case iTermMultiServerRPCTypeReportChild:
        case iTermMultiServerRPCTypeTermination:
        case iTermMultiServerRPCTypeHello:
            break;
    }
    memset(obj, 0xAB, sizeof(*obj));
}

void iTermMultiServerServerOriginatedMessageFree(iTermMultiServerServerOriginatedMessage *obj) {
    switch (obj->type) {
        case iTermMultiServerRPCTypeHandshake:
            FreeHandshakeResponse(&obj->payload.handshake);
            break;
        case iTermMultiServerRPCTypeLaunch:
            FreeLaunchResponse(&obj->payload.launch);
            break;
        case iTermMultiServerRPCTypeWait:
            FreeWaitResponse(&obj->payload.wait);
            break;
        case iTermMultiServerRPCTypeReportChild:
            FreeReportChild(&obj->payload.reportChild);
            break;
        case iTermMultiServerRPCTypeHandoff:
            break;
        case iTermMultiServerRPCTypeHello:
            FreeHello(&obj->payload.hello);
            break;
        case iTermMultiServerRPCTypeTermination:
            break;
    }
    memset(obj, 0xCD, sizeof(*obj));
}

ssize_t iTermMultiServerReceive(int socket, void *bytes, size_t length, int *descriptor) {
    *descriptor = -1;
    iTermFileDescriptorControlMessage control = { 0 };
    struct iovec vector = { .iov_base = bytes, .iov_len = length };
    struct msghdr message = {
        .msg_iov = &vector,
        .msg_iovlen = 1,
        .msg_control = control.control,
        .msg_controllen = sizeof(control.control)
    };

    ssize_t n;
    do {
        n = recvmsg(socket, &message, MSG_DONTWAIT);
    } while (n < 0 && errno == EINTR);
    if (n < 0) {
        return -1;
    }
    int invalid = message.msg_flags & MSG_CTRUNC;
    for (struct cmsghdr *header = CMSG_FIRSTHDR(&message); header; header = CMSG_NXTHDR(&message, header)) {
        if (header->cmsg_level != SOL_SOCKET || header->cmsg_type != SCM_RIGHTS ||
            header->cmsg_len < CMSG_LEN(sizeof(int))) {
            invalid = 1;
            continue;
        }
        const size_t count = (header->cmsg_len - CMSG_LEN(0)) / sizeof(int);
        for (size_t i = 0; i < count; i++) {
            const int received = ((int *)CMSG_DATA(header))[i];
            if (*descriptor >= 0 || fcntl(received, F_SETFD, FD_CLOEXEC) < 0) {
                close(received);
                invalid = 1;
            } else {
                *descriptor = received;
            }
        }
    }
    if (invalid) {
        if (*descriptor >= 0) {
            close(*descriptor);
            *descriptor = -1;
        }
        errno = EINVAL;
        return -1;
    }
    return n;
}

static ssize_t Read(int fd,
                    char *buffer,
                    size_t length) {
    assert(length > 0);
    ssize_t n = -1;
    ssize_t offset = 0;
    while (offset < length) {
        do {
            n = read(fd, buffer + offset, length - offset);
        } while (n < 0 && errno == EINTR);
        if (n <= 0) {
            FDLog(LOG_DEBUG, "read returned %d: %s", n, errno ? strerror(errno) : "EOF");
            return n;
        }
        offset += n;
        FDLog(LOG_DEBUG, "read returned %d. Have read %d/%d", n, (int)offset, (int)length);
    }

    return offset;
}

int iTermMultiServerRead(int fd, iTermClientServerProtocolMessage *message) {
    iTermClientServerProtocolMessageInitialize(message);

    size_t length = 0;
    int status = 1;
    FDLog(LOG_DEBUG, "Want to read header (%d bytes)", (int)sizeof(length));
    ssize_t actuallyRead = Read(fd, (char *)&length, sizeof(length));
    if (actuallyRead != (ssize_t)sizeof(length)) {
        FDLog(LOG_DEBUG, "While reading length: short read %d/%d", (int)actuallyRead, (int)length);
        goto done;
    }

    if (length == 0 || length > iTermMultiServerMaximumMessageSize) {
        FDLog(LOG_DEBUG, "While reading length: Negative or oversize read of %d (%s)", (int)length, strerror(errno));
        goto done;
    }
    iTermClientServerProtocolMessageEnsureSpace(message, length);

    FDLog(LOG_DEBUG, "Want to read payload (%d bytes)", (int)length);
    actuallyRead = Read(fd, message->ioVectors[0].iov_base, length);
    if (actuallyRead != (ssize_t)length) {
        FDLog(LOG_DEBUG, "While reading payload: actuallyRead=%d (%s)", (int)actuallyRead, strerror(errno));
        goto done;
    }
    FDLog(LOG_DEBUG, "Finished reading rc=%d %s", (int)actuallyRead, strerror(errno));

    status = 0;

done:
    if (status) {
        iTermClientServerProtocolMessageFree(message);
    }

    return status;
}
