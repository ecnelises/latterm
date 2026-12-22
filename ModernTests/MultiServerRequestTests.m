#import <XCTest/XCTest.h>

#import "iTermMultiServerProtocol.h"
#import "iTermTTYState.h"
#import "iTerm2SharedARC-Swift.h"

@interface MultiServerRequestTests: XCTestCase
@end

@implementation MultiServerRequestTests

- (void)decode:(NSData *)data check:(void (^)(iTermMultiServerClientOriginatedMessage *message))check {
    size_t length = 0;
    XCTAssertGreaterThan(data.length, sizeof(length));
    if (data.length <= sizeof(length)) { return; }
    [data getBytes:&length length:sizeof(length)];
    XCTAssertEqual(length, data.length - sizeof(length));
    if (length != data.length - sizeof(length)) { return; }
    iTermClientServerProtocolMessage wire = { 0 };
    wire.ioVectors[0].iov_base = (char *)data.bytes + sizeof(length);
    wire.ioVectors[0].iov_len = length;
    wire.message.msg_iov = wire.ioVectors;
    wire.message.msg_iovlen = 1;
    iTermMultiServerClientOriginatedMessage result = { 0 };
    const int status = iTermMultiServerProtocolParseMessageFromClient(&wire, &result);
    XCTAssertEqual(status, 0);
    if (!status) { check(&result); }
    iTermMultiServerClientOriginatedMessageFree(&result);
}

- (MultiServerLaunch *)launchWithArgs:(NSArray<NSString *> *)args environment:(NSArray<NSString *> *)env {
    iTermTTYState tty = { 0 };
    iTermTTYStateInit(&tty, iTermTTYCellSizeMake(128, 45), iTermTTYPixelSizeMake(912, 740), YES);
    return [[MultiServerLaunch alloc] initWithExecutable:@"/bin/sh"
                                              arguments:args
                                            environment:env
                                              directory:@"/tmp/路径 with spaces"
                                               ttyState:tty];
}

- (void)testLaunchSnapshotsEachStringAndPreservesNativeTTYFields {
    NSMutableString *arg = [@"a=b π" mutableCopy];
    NSMutableArray *env = [NSMutableArray arrayWithArray:@[ @"X=1=2", @"Y=" ]];
    MultiServerLaunch *launch = [self launchWithArgs:@[ @"-sh", @"", arg ] environment:env];
    [arg setString:@"changed"];
    [env removeAllObjects];
    XCTAssertNotEqual(launch.launchID, 0ull);
    [self decode:launch.data check:^(iTermMultiServerClientOriginatedMessage *message) {
        XCTAssertEqual(message->type, iTermMultiServerRPCTypeLaunch);
        iTermMultiServerRequestLaunch request = message->payload.launch;
        XCTAssertEqual(request.uniqueId, launch.launchID);
        XCTAssertEqualObjects(@(request.path), @"/bin/sh");
        XCTAssertEqualObjects(@(request.pwd), @"/tmp/路径 with spaces");
        XCTAssertEqual(request.columns, 128);
        XCTAssertEqual(request.rows, 45);
        XCTAssertEqual(request.pixel_width, 912);
        XCTAssertEqual(request.pixel_height, 740);
        XCTAssertTrue(request.isUTF8);
        XCTAssertEqual(request.argc, 3);
        XCTAssertEqual(request.envc, 2);
        if (request.argc != 3 || request.envc != 2) { return; }
        XCTAssertEqualObjects(@(request.argv[0]), @"-sh");
        XCTAssertEqualObjects(@(request.argv[1]), @"");
        XCTAssertEqualObjects(@(request.argv[2]), @"a=b π");
        XCTAssertEqualObjects(@(request.envp[0]), @"X=1=2");
        XCTAssertEqualObjects(@(request.envp[1]), @"Y=");
        XCTAssertEqual(request.argv[3], NULL);
        XCTAssertEqual(request.envp[2], NULL);
    }];
}

- (void)testLaunchLimitsIncludeTheTagOverheadAndKeepAnEmptyEnvironment {
    MultiServerLaunch *base = [self launchWithArgs:@[ @"sh", @"" ] environment:@[]];
    const NSUInteger count = iTermMultiServerMaximumMessageSize + sizeof(size_t) - base.data.length;
    NSString *value = [@"" stringByPaddingToLength:count withString:@"z" startingAtIndex:0];
    MultiServerLaunch *exact = [self launchWithArgs:@[ @"sh", value ] environment:@[]];
    XCTAssertEqual(exact.data.length, iTermMultiServerMaximumMessageSize + sizeof(size_t));
    [self decode:exact.data check:^(iTermMultiServerClientOriginatedMessage *message) {
        XCTAssertEqual(message->payload.launch.envc, 0);
        XCTAssertEqual(message->payload.launch.argc, 2);
        XCTAssertEqual(strlen(message->payload.launch.argv[1]), count);
    }];
    XCTAssertNil(([self launchWithArgs:@[ @"sh", [value stringByAppendingString:@"z"] ] environment:@[]]));
    XCTAssertNil(([self launchWithArgs:@[] environment:@[]]));
    NSString *nul = [NSString stringWithCharacters:(unichar[]){'1', 0, '2'} length:3];
    XCTAssertNil(([self launchWithArgs:@[ @"sh", nul ] environment:@[]]));
    XCTAssertNil(([self launchWithArgs:@[ @"sh" ] environment:@[ nul ]]));
}

- (void)testLegacyReportWithArgumentsAndEnvironmentCanBeReattachedWithoutResendingThem {
    iTermClientServerProtocolMessage legacy;
    iTermClientServerProtocolMessageInitialize(&legacy);
    iTermClientServerProtocolMessageEncoder encoder = { .message = &legacy };
    iTermMultiServerRPCType type = iTermMultiServerRPCTypeReportChild;
    int one = 1;
    int zero = 0;
    int pid = 981;
    char *argv[] = { "job", "arg-value" };
    char *env[] = { "NAME=test-value", "OTHER=" };
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedInt(&encoder, &type, sizeof(type), iTermMultiServerTagType), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedInt(&encoder, &one, sizeof(one), iTermMultiServerTagReportChildIsLast), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedInt(&encoder, &pid, sizeof(pid), iTermMultiServerTagReportChildPid), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedString(&encoder, "/bin/job", iTermMultiServerTagReportChildPath), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedStringArray(&encoder, argv, 2, iTermMultiServerTagReportChildArgs), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedStringArray(&encoder, env, 2, iTermMultiServerTagReportChildEnv), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedInt(&encoder, &one, sizeof(one), iTermMultiServerTagReportChildIsUTF8), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedString(&encoder, "/tmp/old-launch", iTermMultiServerTagReportChildPwd), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedInt(&encoder, &zero, sizeof(zero), iTermMultiServerTagReportChildTerminated), 0);
    XCTAssertEqual(iTermClientServerProtocolEncodeTaggedString(&encoder, "/dev/test", iTermMultiServerTagReportChildTTY), 0);
    iTermEncoderCommit(&encoder);

    iTermMultiServerServerOriginatedMessage report = { 0 };
    struct iovec bytes = legacy.ioVectors[0];
    const int status = iTermMultiServerProtocolParseMessageFromServer(bytes.iov_base, bytes.iov_len, STDIN_FILENO, &report);
    XCTAssertEqual(status, 0);
    if (!status) {
        XCTAssertEqual(report.payload.reportChild.pid, pid);
        XCTAssertEqual(report.payload.reportChild.uniqueId, 0ull);
        XCTAssertTrue(report.payload.reportChild.isUTF8);
        XCTAssertEqualObjects(@(report.payload.reportChild.tty), @"/dev/test");
        iTermClientServerProtocolMessage fresh;
        iTermClientServerProtocolMessageInitialize(&fresh);
        XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(&report, &fresh), 0);
        NSData *payload = [NSData dataWithBytes:fresh.ioVectors[0].iov_base length:fresh.ioVectors[0].iov_len];
        for (NSString *field in @[ @"/bin/job", @"arg-value", @"test-value", @"/tmp/old-launch" ]) {
            NSData *pattern = [field dataUsingEncoding:NSUTF8StringEncoding];
            NSRange found = [payload rangeOfData:pattern options:0 range:NSMakeRange(0, payload.length)];
            XCTAssertEqual(found.location, NSNotFound);
        }
        iTermClientServerProtocolMessageFree(&fresh);
    }
    iTermMultiServerServerOriginatedMessageFree(&report);
    iTermClientServerProtocolMessageFree(&legacy);
}

- (void)testJobIdentitiesAndHandoffReceiptsSurviveResponseFraming {
    iTermMultiServerServerOriginatedMessage replies[] = {
        { .type = iTermMultiServerRPCTypeWait, .payload.wait = { .pid = 7, .status = 256, .uniqueId = UINT64_MAX } },
        { .type = iTermMultiServerRPCTypeTermination, .payload.termination = { .pid = 7, .uniqueId = 41 } },
        { .type = iTermMultiServerRPCTypeHandoff, .payload.handoff = { .pid = 7, .uniqueId = 42, .accepted = 1 } },
    };
    for (size_t i = 0; i < sizeof(replies) / sizeof(replies[0]); ++i) {
        iTermClientServerProtocolMessage frame;
        iTermClientServerProtocolMessageInitialize(&frame);
        XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(&replies[i], &frame), 0);
        struct iovec bytes = frame.ioVectors[0];
        iTermMultiServerServerOriginatedMessage decoded;
        XCTAssertEqual(iTermMultiServerProtocolParseMessageFromServer(bytes.iov_base, bytes.iov_len, -1, &decoded), 0);
        XCTAssertEqual(decoded.type, replies[i].type);
        if (i == 0) {
            XCTAssertEqual(decoded.payload.wait.uniqueId, UINT64_MAX);
            XCTAssertEqual(decoded.payload.wait.status, 256);
        } else if (i == 1) {
            XCTAssertEqual(decoded.payload.termination.uniqueId, 41u);
        } else {
            XCTAssertEqual(decoded.payload.handoff.uniqueId, 42u);
            XCTAssertTrue(decoded.payload.handoff.accepted);
        }
        iTermMultiServerServerOriginatedMessageFree(&decoded);
        XCTAssertNotEqual(iTermMultiServerProtocolParseMessageFromServer(bytes.iov_base, bytes.iov_len - 1, -1, &decoded), 0);
        iTermMultiServerServerOriginatedMessageFree(&decoded);
        iTermClientServerProtocolMessageFree(&frame);
    }
}

- (void)testControlRequestsRoundTripThroughTheHelperParser {
    [self decode:[MultiServerRequest handshakeWithMaximumVersion:3] check:^(iTermMultiServerClientOriginatedMessage *m) {
        XCTAssertEqual(m->type, iTermMultiServerRPCTypeHandshake);
        XCTAssertEqual(m->payload.handshake.maximumProtocolVersion, 3);
    }];
    [self decode:[MultiServerRequest waitForProcess:43 launchID:0 removePreemptively:YES]
           check:^(iTermMultiServerClientOriginatedMessage *m) {
        XCTAssertEqual(m->type, iTermMultiServerRPCTypeWait);
        XCTAssertEqual(m->payload.wait.pid, 43);
        XCTAssertTrue(m->payload.wait.removePreemptively);
        XCTAssertEqual(m->payload.wait.uniqueId, 0u);
    }];
    [self decode:[MultiServerRequest waitForProcess:43 launchID:UINT64_MAX removePreemptively:NO]
           check:^(iTermMultiServerClientOriginatedMessage *m) {
        XCTAssertEqual(m->payload.wait.pid, 43);
        XCTAssertFalse(m->payload.wait.removePreemptively);
        XCTAssertEqual(m->payload.wait.uniqueId, UINT64_MAX);
    }];
    [self decode:[MultiServerRequest handoffProcess:44 launchID:UINT64_MAX consumed:8193 keepReading:YES]
           check:^(iTermMultiServerClientOriginatedMessage *m) {
        XCTAssertEqual(m->type, iTermMultiServerRPCTypeHandoff);
        XCTAssertEqual(m->payload.handoff.pid, 44);
        XCTAssertEqual(m->payload.handoff.uniqueId, UINT64_MAX);
        XCTAssertEqual(m->payload.handoff.consumed, 8193);
        XCTAssertTrue(m->payload.handoff.keepReading);
    }];
    XCTAssertNil([MultiServerRequest handoffProcess:44 launchID:0 consumed:0 keepReading:YES]);
    XCTAssertNil([MultiServerRequest handoffProcess:44 launchID:5 consumed:-1 keepReading:YES]);
    XCTAssertNil([MultiServerRequest handoffProcess:44 launchID:5
                                          consumed:iTermMultiServerMaximumOutputPerJob + 1 keepReading:YES]);
}

@end
