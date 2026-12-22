#import <XCTest/XCTest.h>
#import "iTermFileDescriptorMultiClient.h"
#import "iTermMultiServerJobManager.h"
#import "iTermProcessCache.h"
#import "PTYTask+Private.h"
#import "iTerm2SharedARC-Swift.h"
#import <sys/stat.h>

@interface iTermMultiServerJobManager (HandoffTests)
+ (void)signalChild:(MultiServerChild *)child forMode:(iTermJobManagerKillingMode)mode;
- (void)replaceChild:(MultiServerChild *)child;
- (void)didAttachToProcess:(pid_t)pid task:(id<iTermTask>)task state:(iTermMainThreadState *)state;
@end

// Exercise the C/Objective-C client protocol using a private socket and the
// helper built for the tests. Never install a daemon or open a user's socket.
@interface HandoffTestClient : iTermFileDescriptorMultiClient
@property(nonatomic) BOOL usePosixSpawnForChildren;
@end

@implementation HandoffTestClient
- (NSString *)serverPathCopyingIfNeeded {
    NSBundle *bundle = [NSBundle bundleForClass:iTermFileDescriptorMultiClient.class];
    return [bundle pathForAuxiliaryExecutable:@"iTermServer"];
}
@end

@interface ReplayHandoffClient : HandoffTestClient
@end

@implementation ReplayHandoffClient
- (int)maximumProtocolVersion { return iTermMultiServerProtocolVersion3; }
@end

@interface LegacyHandoffClient : HandoffTestClient
@end

@implementation LegacyHandoffClient
- (int)maximumProtocolVersion { return iTermMultiServerProtocolVersion2; }
@end

// Consume actual TaskNotifier deliveries, including the EOF that must
// follow the last byte of a job that exited without a client.
@interface HandoffReadSink : NSObject<PTYTaskDelegate>
@property (nonatomic, strong) NSMutableData *bytes;
@property (nonatomic, strong) PTYInputGate *taskInputGate;
@property (nonatomic, copy) void (^onRead)(PTYInputPermit *);
@property (nonatomic, strong) XCTestExpectation *ended;
@property (nonatomic, strong) XCTestExpectation *registered;
@end

@implementation HandoffReadSink
- (void)threadedReadTask:(char *)buffer length:(int)length permit:(PTYInputPermit *)permit {
    @synchronized (self) { [self.bytes appendBytes:buffer length:length]; }
    if (self.onRead) { self.onRead(permit); }
}
- (void)threadedTaskBrokenPipe { [self.ended fulfill]; }
- (void)taskDidRegister:(PTYTask *)task { [self.registered fulfill]; }
- (void)brokenPipe {}
- (void)tmuxClientWrite:(NSData *)data {}
- (void)taskDiedImmediately {}
- (void)taskDiedWithError:(NSString *)error {}
- (void)taskDidChangeTTY:(PTYTask *)task {}
- (void)taskDidChangePaused:(PTYTask *)task paused:(BOOL)paused {}
- (void)taskMuteCoprocessDidChange:(PTYTask *)task hasMuteCoprocess:(BOOL)hasMuteCoprocess {}
- (void)taskDidResizeToGridSize:(VT100GridSize)gridSize pixelSize:(NSSize)pixelSize {}
- (void)taskDidReadFromCoprocessWhileSSHIntegrationInUse:(NSData *)data {}
@end

@interface MultiServerHandoffTests : XCTestCase<iTermFileDescriptorMultiClientDelegate>
@property (atomic, strong) MultiServerChild *recovered;
@property (atomic) NSUInteger discoveryCount;
@property (atomic, strong) XCTestExpectation *closed;
@property (atomic, strong) XCTestExpectation *terminated;
@property (nonatomic, copy) NSString *directory;
@property (nonatomic, copy) NSString *socketPath;
@property (nonatomic) int gate;
@end

@implementation MultiServerHandoffTests

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
                didDiscoverChild:(MultiServerChild *)child {
    self.discoveryCount += 1;
    self.recovered = child;
}

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
               childDidTerminate:(MultiServerChild *)child {
    [self.terminated fulfill];
}

- (void)fileDescriptorMultiClientDidClose:(iTermFileDescriptorMultiClient *)client {
    [self.closed fulfill];
}

- (BOOL)connect:(HandoffTestClient *)client launch:(BOOL)launch {
    BOOL ok = [self tryConnecting:client launch:launch];
    XCTAssertTrue(ok);
    return ok;
}

- (BOOL)tryConnecting:(HandoffTestClient *)client launch:(BOOL)launch {
    client.delegate = self;
    XCTestExpectation *ready = [self expectationWithDescription:@"Client handshake"];
    __block BOOL ok = NO;
    iTermCallback *callback = [iTermThread.main newCallbackWithBlock:^(id state, NSNumber *result) {
        ok = result.boolValue;
        [ready fulfill];
    }];
    if (launch) {
        [client attachToOrLaunchNewDaemonWithCallback:callback];
    } else {
        [client attachWithCallback:callback];
    }
    [self waitForExpectations:@[ ready ] timeout:15];
    return ok;
}

- (void)waitForHandoffs:(HandoffTestClient *)client {
    if (client.protocolVersion >= iTermMultiServerProtocolVersion4) {
        XCTestExpectation *received = [[XCTestExpectation alloc] initWithDescription:@"Server confirmed handoff"];
        if ([SessionHandoffWrites.shared waitIfNeeded:^(BOOL finished) {
            XCTAssertTrue(finished);
            [received fulfill];
        }]) {
            [self waitForExpectations:@[ received ] timeout:5];
        }
    }
}

- (void)disconnect:(HandoffTestClient *)client {
    [self waitForHandoffs:client];
    self.closed = [self expectationWithDescription:@"Client disconnected"];
    [client disconnect];
    [self waitForExpectations:@[ self.closed ] timeout:15];
    self.closed = nil;
}

- (MultiServerChild *)launchShell:(HandoffTestClient *)client
                                          directory:(NSString *)directory
                                             closed:(BOOL)closed {
    // Both reads have a time limit so a failed test cannot leave a running shell.
    char *command = closed ? "echo undo-ready-$$; read -rt 60 discard" :
        "read -rt 60 -u 3 token 3<>gate || exit 10; echo offline-$token-$$; "
        ": > written; read -rt 60 reply && test \"$reply\" = resumed || exit 11; echo accepted-$$; exit 7";
    return [self launchShell:client directory:directory command:command];
}

- (MultiServerChild *)launchShell:(HandoffTestClient *)client
                                          directory:(NSString *)directory
                                            command:(char *)command {
    NSArray *args = @[ @"/bin/bash", @"--noprofile", @"--norc", @"-c", @(command) ];
    NSArray *env = @[ @"PATH=/usr/bin:/bin", @"BASH_ENV=/dev/null", @"TERM=xterm" ];
    iTermTTYState tty = { 0 };
    iTermTTYStateInit(&tty, iTermTTYCellSizeMake(80, 24), iTermTTYPixelSizeMake(640, 480), YES);
    XCTestExpectation *launched = [self expectationWithDescription:@"Child launched"];
    __block MultiServerChild *child;
    MultiServerLaunch *launch = [[MultiServerLaunch alloc] initWithExecutable:args[0]
                                                                  arguments:args
                                                                environment:env
                                                                  directory:directory
                                                                   ttyState:tty];
    XCTAssertNotNil(launch);
    [client launchChild:launch callback:[iTermThread.main newCallbackWithBlock:^(id state, iTermResult *result) {
        [result handleObject:^(id value) { child = value; } error:^(NSError *error) { XCTFail(@"%@", error); }];
        [launched fulfill];
    }]];
    [self waitForExpectations:@[ launched ] timeout:15];
    XCTAssertNotNil(child);
    return child;
}

- (void)readFromChild:(MultiServerChild *)child untilMarker:(NSString *)prefix {
    // Match the regular PTY reader. A child closing its terminal may have
    // to drain pending output, including the line discipline's own echo.
    NSString *marker = [NSString stringWithFormat:@"%@-%d", prefix, child.pid];
    NSMutableData *data = [NSMutableData data];
    if (child.replay) {
        char bytes[4096];
        char *buffer = bytes;
        while (![child.replay deliverInto:buffer capacity:sizeof(bytes) handler:^(int n) {
            [data appendBytes:buffer length:n];
        }]) {}
    }
    NSPredicate *received = [NSPredicate predicateWithBlock:^BOOL(id unused, NSDictionary *bindings) {
        char buffer[256];
        while (data.length < 4096) {
            const ssize_t n = read(child.fd, buffer, sizeof(buffer));
            if (n == -1 && errno == EINTR) { continue; }
            if (n <= 0) { break; }
            [data appendBytes:buffer length:n];
        }
        return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] containsString:marker];
    }];
    XCTestExpectation *read = [self expectationForPredicate:received evaluatedWithObject:child handler:nil];
    [self waitForExpectations:@[ read ] timeout:15];
}

- (void)discardUndoJob:(MultiServerChild *)job client:(HandoffTestClient *)client {
    [self readFromChild:job untilMarker:@"undo-ready"];
    [iTermMultiServerJobManager signalChild:job forMode:iTermJobManagerKillingModeForceUnrestorable];
    XCTestExpectation *removed = [self expectationWithDescription:@"Only the closed pane is forgotten"];
    [client waitForChild:job removePreemptively:YES callback:[iTermThread.main newCallbackWithBlock:^(id state, iTermResult *result) {
        [result handleObject:^(id status) {
            // The daemon may have already reaped the job before the request.
            XCTAssertNotNil(status);
        } error:^(NSError *error) {
            XCTAssertEqualObjects(error.domain, iTermFileDescriptorMultiClientErrorDomain);
            XCTAssertEqual(error.code, iTermFileDescriptorMultiClientErrorCodePreemptiveWaitResponse);
        }];
        [removed fulfill];
    }]];
    [self waitForExpectations:@[ removed ] timeout:15];
    [job closeFileDescriptor];
}

- (void)setUp {
    [super setUp];
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"latterm.XXXXXX"];
    char path[PATH_MAX];
    if (![pattern getFileSystemRepresentation:path maxLength:sizeof(path)]) { XCTFail(@"Invalid path"); return; }
    if (!mkdtemp(path)) { XCTFail(@"Could not create temporary directory"); return; }
    NSString *directory = [NSString stringWithUTF8String:path];
    [self addTeardownBlock:^{ [[NSFileManager defaultManager] removeItemAtPath:directory error:nil]; }];
    NSString *gate = [directory stringByAppendingPathComponent:@"gate"];
    if (mkfifo(gate.fileSystemRepresentation, 0600)) { XCTFail(@"Could not create gate"); return; }
    const int control = open(gate.fileSystemRepresentation, O_RDWR | O_CLOEXEC | O_NONBLOCK);
    if (control < 0) { XCTFail(@"Could not open gate"); return; }
    [self addTeardownBlock:^{ close(control); }];

    self.directory = directory;
    self.gate = control;
    self.socketPath = [directory stringByAppendingPathComponent:@"job.socket"];
}

- (void)testFullPaneDoesNotBlockAPeerOrLoseItsOwnTail {
    int a[2], b[2];
    if (pipe(a) != 0) { XCTFail(@"First pipe failed"); return; }
    if (pipe(b) != 0) { close(a[0]); close(a[1]); XCTFail(@"Second pipe failed"); return; }
    XCTAssertEqual(fcntl(a[0], F_SETFL, O_NONBLOCK), 0);
    XCTAssertEqual(fcntl(b[0], F_SETFL, O_NONBLOCK), 0);
    HandoffReadSink *slow = [[HandoffReadSink alloc] init];
    HandoffReadSink *fast = [[HandoffReadSink alloc] init];
    for (HandoffReadSink *sink in @[ slow, fast ]) {
        sink.taskInputGate = [[PTYInputGate alloc] initWithDepth:1];
        sink.bytes = [NSMutableData data];
        sink.ended = [self expectationWithDescription:@"Drained pipe"];
    }
    XCTestExpectation *filled = [self expectationWithDescription:@"First pane at capacity"];
    __block PTYInputPermit *held = nil;
    __block BOOL first = YES;
    slow.onRead = ^(PTYInputPermit *permit) {
        XCTAssertNotNil(permit);
        if (first) {
            first = NO;
            held = permit;
            [filled fulfill];
        }
    };
    PTYTask *paused = [[PTYTask alloc] init];
    PTYTask *peer = [[PTYTask alloc] init];
    paused.delegate = slow;
    peer.delegate = fast;
    paused.readOnlyFileDescriptor = a[0];
    peer.readOnlyFileDescriptor = b[0];
    [self addTeardownBlock:^{ [paused stop]; [peer stop]; }];
    XCTAssertEqual(write(a[1], "abc", 3), 3);
    [self waitForExpectations:@[ filled ] timeout:5];
    XCTAssertFalse(paused.wantsRead);
    XCTAssertEqual(write(a[1], "def", 3), 3);
    close(a[1]);
    XCTAssertEqual(write(b[1], "live", 4), 4);
    close(b[1]);
    [self waitForExpectations:@[ fast.ended ] timeout:5];
    XCTAssertEqualObjects(fast.bytes, [@"live" dataUsingEncoding:NSUTF8StringEncoding]);
    XCTAssertFalse(paused.hasBrokenPipe);
    @synchronized (slow) {
        XCTAssertEqualObjects(slow.bytes, [@"abc" dataUsingEncoding:NSUTF8StringEncoding]);
    }
    XCTAssertNotNil(held);
    held = nil;
    [self waitForExpectations:@[ slow.ended ] timeout:5];
    XCTAssertEqualObjects(slow.bytes, [@"abcdef" dataUsingEncoding:NSUTF8StringEncoding]);
}

- (void)testServerKeepsAJobAndUnreadTerminalBytesBetweenClients {
    NSString *directory = self.directory;
    NSString *socket = self.socketPath;
    const int control = self.gate;
    HandoffTestClient *first = [[HandoffTestClient alloc] initWithPath:socket];
    if (![self connect:first launch:YES]) { return; }
    XCTAssertTrue(first.didLaunchDaemon);
    XCTAssertEqual(first.protocolVersion, iTermMultiServerProtocolVersion4);
    const pid_t server = first.serverPID;
    MultiServerChild *original = [self launchShell:first directory:directory closed:NO];
    if (!original) { [self disconnect:first]; return; }
    const pid_t pid = original.pid;
    XCTAssertGreaterThan(pid, 0);
    MultiServerChild *closed = [self launchShell:first directory:directory closed:YES];
    if (closed) {
        XCTAssertNotEqual(pid, closed.pid);
        [self discardUndoJob:closed client:first];
    }
    @autoreleasepool {
        dispatch_queue_t queue = dispatch_queue_create("latterm.tests.handoff", DISPATCH_QUEUE_SERIAL);
        iTermMultiServerJobManager *manager = [[iTermMultiServerJobManager alloc] initWithQueue:queue];
        [manager replaceChild:original];
        PTYTask *task = [[PTYTask alloc] init];
        task.jobManager = manager;
        XCTAssertEqual(task.pid, pid);
        XCTAssertEqual(task.fd, original.fd);
        [task relinquishMultiserverJobForQuit];
        [task relinquishMultiserverJobForQuit];
        XCTAssertEqual(task.fd, -1);
        XCTAssertEqual(task.pid, 0);
        XCTAssertFalse(task.isSessionRestorationPossible);
        // Window deallocation can still call stop. This must neither hang up
        // the original child nor ask the daemon to forget it.
        [task stop];
    }
    [self disconnect:first];

    // Only after the first client has dropped both connections can the
    // child produce output. Wait for its acknowledgement before reconnecting.
    XCTAssertEqual(write(control, "job\n", 4), 4);
    NSString *written = [directory stringByAppendingPathComponent:@"written"];
    NSPredicate *ack = [NSPredicate predicateWithBlock:^BOOL(id unused, NSDictionary *bindings) {
        return [[NSFileManager defaultManager] fileExistsAtPath:written];
    }];
    XCTestExpectation *output = [self expectationForPredicate:ack evaluatedWithObject:nil handler:nil];
    [self waitForExpectations:@[ output ] timeout:15];

    HandoffTestClient *second = [[HandoffTestClient alloc] initWithPath:socket];
    if (![self connect:second launch:NO]) { return; }
    XCTAssertFalse(second.didLaunchDaemon);
    XCTAssertEqual(second.serverPID, server);
    XCTAssertEqual(self.discoveryCount, 1);
    MultiServerChild *child = self.recovered;
    XCTAssertNotNil(child);
    if (!child) { [self disconnect:second]; return; }
    XCTAssertEqual(child.pid, pid);
    XCTAssertEqualObjects(child.tty, original.tty);
    [self readFromChild:child untilMarker:@"offline-job"];
    self.terminated = [self expectationWithDescription:@"Restored child exited"];
    XCTAssertEqual(write(child.fd, "resumed\n", 8), 8);
    [self readFromChild:child untilMarker:@"accepted"];
    [self waitForExpectations:@[ self.terminated ] timeout:15];
    [self verifyWait:child client:second];
    [child closeFileDescriptor];
    [self disconnect:second];
}

- (void)verifyWait:(MultiServerChild *)child client:(HandoffTestClient *)client {
    XCTestExpectation *reaped = [self expectationWithDescription:@"Exit status delivered"];
    [client waitForChild:child removePreemptively:NO callback:[iTermThread.main newCallbackWithBlock:^(id state, iTermResult *result) {
        [result handleObject:^(NSNumber *status) {
            const int value = status.intValue;
            XCTAssertEqualObjects(child.terminationStatus, status);
            XCTAssertTrue(WIFEXITED(value));
            XCTAssertEqual(WEXITSTATUS(value), 7);
        } error:^(NSError *error) { XCTFail(@"%@", error); }];
        [reaped fulfill];
    }]];
    [self waitForExpectations:@[ reaped ] timeout:15];
}


- (void)waitForFile:(NSString *)name {
    NSString *path = [self.directory stringByAppendingPathComponent:name];
    NSPredicate *exists = [NSPredicate predicateWithBlock:^BOOL(id unused, NSDictionary *bindings) {
        return [NSFileManager.defaultManager fileExistsAtPath:path];
    }];
    XCTestExpectation *written = [self expectationForPredicate:exists evaluatedWithObject:nil handler:nil];
    [self waitForExpectations:@[ written ] timeout:20];
}

- (NSData *)startDetachedProducerWithLength:(NSUInteger)length finishWhileDetached:(BOOL)finish {
    NSMutableData *payload = [NSMutableData dataWithLength:length];
    uint8_t *bytes = payload.mutableBytes;
    for (NSUInteger i = 0; i < length; i++) {
        bytes[i] = (uint8_t)(i * 37 + (i >> 8) + (i >> 16));
    }
    NSString *path = [self.directory stringByAppendingPathComponent:@"payload"];
    XCTAssertTrue([payload writeToFile:path atomically:NO]);
    HandoffTestClient *first = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:first launch:YES]) { return nil; }
    char *command = finish ?
        "read -rt 60 -u 3 gate 3<>gate || exit 10; stty -opost -echo; cat payload; : > written; exit 7" :
        "read -rt 60 -u 3 gate 3<>gate || exit 10; stty -opost -echo; cat payload; : > written; "
        "if test -f tail; then cat tail; : > finished; fi; "
        "read -rt 60 reply && test \"$reply\" = resumed || exit 11; printf '\\033[0mLIVE'; exit 7";
    MultiServerChild *child = [self launchShell:first directory:self.directory command:command];
    if (!child) { [self disconnect:first]; return nil; }
    XCTAssertNotEqual(child.launchID, 0u);
    [child prepareForHandoff];
    [child closeFileDescriptor];
    [self disconnect:first];
    XCTAssertEqual(write(self.gate, "go\n", 3), 3);
    [self waitForFile:@"written"];
    if (finish) {
        NSPredicate *reaped = [NSPredicate predicateWithBlock:^BOOL(id unused, NSDictionary *bindings) {
            return kill(child.pid, 0) < 0 && errno == ESRCH;
        }];
        XCTestExpectation *done = [self expectationForPredicate:reaped evaluatedWithObject:nil handler:nil];
        [self waitForExpectations:@[ done ] timeout:15];
    } else {
        [payload appendData:[@"\033[0mLIVE" dataUsingEncoding:NSUTF8StringEncoding]];
    }
    return payload;
}

- (void)verifyTaskDelivery:(NSData *)expected client:(HandoffTestClient *)client live:(BOOL)live {
    MultiServerChild *child = self.recovered;
    XCTAssertNotNil(child);
    if (!child) { [self disconnect:client]; return; }
    XCTAssertEqual(child.hasTerminated, !live);
    XCTAssertGreaterThan(child.replay.length, 0);
    HandoffReadSink *sink = [[HandoffReadSink alloc] init];
    sink.bytes = [NSMutableData data];
    sink.taskInputGate = [[PTYInputGate alloc] initWithDepth:1];
    sink.ended = [self expectationWithDescription:@"Task notifier reached EOF"];
    sink.registered = [self expectationWithDescription:@"Task registered while paused"];
    dispatch_queue_t queue = dispatch_queue_create("latterm.tests.replay", DISPATCH_QUEUE_SERIAL);
    iTermMultiServerJobManager *manager = [[iTermMultiServerJobManager alloc] initWithQueue:queue];
    [manager replaceChild:child];
    PTYTask *task = [[PTYTask alloc] init];
    task.delegate = sink;
    task.jobManager = manager;
    task.paused = YES;
    if (live) {
        self.terminated = [self expectationWithDescription:@"Child completed after reattachment"];
        XCTAssertEqual(write(child.fd, "resumed\n", 8), 8);
    }
    [manager didAttachToProcess:child.pid task:task state:iTermMainThreadState.sharedInstance];
    [self waitForExpectations:@[ sink.registered ] timeout:10];
    XCTAssertEqual(child.replay.consumed, 0);
    task.paused = NO;
    NSArray *expectations = live ? @[ self.terminated, sink.ended ] : @[ sink.ended ];
    [self waitForExpectations:expectations timeout:25];
    @synchronized (sink) {
        XCTAssertEqual(sink.bytes.length, expected.length);
        XCTAssertTrue([sink.bytes isEqualToData:expected]);
    }
    XCTAssertEqual(child.replay.consumed, child.replay.length);
    XCTAssertTrue(task.hasBrokenPipe);
    [self verifyWait:child client:client];
    [[iTermProcessCache sharedInstance] unregisterTrackedPID:child.pid];
    [task stop];
    [self disconnect:client];
}

- (void)testDetachedBinaryPrefixSurvivesUnclaimedReconnectAndPrecedesLiveOutput {
    NSData *expected = [self startDetachedProducerWithLength:512 * 1024 + 17 finishWhileDetached:NO];
    if (!expected) { return; }
    LegacyHandoffClient *legacy = [[LegacyHandoffClient alloc] initWithPath:self.socketPath];
    XCTAssertFalse([self tryConnecting:legacy launch:NO]);
    XCTAssertEqual(self.discoveryCount, 0u);

    ReplayHandoffClient *probe = [[ReplayHandoffClient alloc] initWithPath:self.socketPath];
    if (![self connect:probe launch:NO]) { return; }
    XCTAssertEqual(probe.protocolVersion, iTermMultiServerProtocolVersion3);
    MultiServerChild *unclaimed = self.recovered;
    XCTAssertGreaterThan(unclaimed.replay.length, 256 * 1024);
    XCTAssertEqual(unclaimed.replay.consumed, 0);
    [unclaimed closeFileDescriptor];
    [self disconnect:probe];

    HandoffTestClient *last = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:last launch:NO]) { return; }
    XCTAssertEqual(self.recovered.launchID, unclaimed.launchID);
    XCTAssertEqual(self.recovered.pid, unclaimed.pid);
    MultiServerChildInventory *inventory = [[MultiServerChildInventory alloc] init];
    [inventory discover:self.recovered];
    const uint64_t otherLaunch = unclaimed.launchID == 1 ? 2 : 1;
    XCTAssertNil([inventory claimProcessID:unclaimed.pid launchID:otherLaunch]);
    XCTAssertEqual(inventory.children.count, 1u);
    XCTAssertEqual([inventory claimProcessID:unclaimed.pid launchID:unclaimed.launchID], self.recovered);
    XCTAssertNil([inventory claimProcessID:unclaimed.pid launchID:unclaimed.launchID]);
    XCTAssertGreaterThanOrEqual(self.recovered.replay.length, unclaimed.replay.length);
    [self verifyTaskDelivery:expected client:last live:YES];
}

- (void)testDetachedExitReplaysBeforeEOFAndRetainsExitStatus {
    NSData *expected = [self startDetachedProducerWithLength:256 * 1024 finishWhileDetached:YES];
    if (!expected) { return; }
    HandoffTestClient *second = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:second launch:NO]) { return; }
    [self verifyTaskDelivery:expected client:second live:NO];
}

- (void)testSecondHandoffKeepsOnlyTheUndeliveredSuffix {
    NSData *expected = [self startDetachedProducerWithLength:512 * 1024 finishWhileDetached:NO];
    if (!expected) { return; }
    HandoffTestClient *second = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:second launch:NO]) { return; }
    MultiServerChild *child = self.recovered;
    uint8_t prefix[4096];
    XCTAssertFalse([child.replay deliverInto:prefix capacity:sizeof(prefix) handler:^(int count) {
        XCTAssertEqual(count, 4096);
        XCTAssertEqual(child.replay.consumed, 0);
    }]);
    XCTAssertEqual(memcmp(prefix, expected.bytes, sizeof(prefix)), 0);
    [child prepareForHandoff];
    [child closeFileDescriptor];
    [self disconnect:second];

    HandoffTestClient *third = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:third launch:NO]) { return; }
    NSData *suffix = [expected subdataWithRange:NSMakeRange(sizeof(prefix), expected.length - sizeof(prefix))];
    [self verifyTaskDelivery:suffix client:third live:YES];
}

- (void)testFullBufferLeavesExcessOnPTYUntilReconnection {
    NSMutableData *tail = [NSMutableData dataWithLength:512 * 1024];
    memset(tail.mutableBytes, 0xA5, tail.length);
    XCTAssertTrue([tail writeToFile:[self.directory stringByAppendingPathComponent:@"tail"] atomically:NO]);
    const NSInteger limit = iTermMultiServerMaximumOutputPerJob;
    NSMutableData *expected = [[self startDetachedProducerWithLength:limit finishWhileDetached:NO] mutableCopy];
    if (!expected) { return; }
    [expected replaceBytesInRange:NSMakeRange(limit, 0) withBytes:tail.bytes length:tail.length];
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:[self.directory stringByAppendingPathComponent:@"finished"]]);
    HandoffTestClient *last = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:last launch:NO]) { return; }
    XCTAssertLessThanOrEqual(self.recovered.replay.length, limit);
    XCTAssertGreaterThan(self.recovered.replay.length, limit / 2);
    [self verifyTaskDelivery:expected client:last live:YES];
    XCTAssertTrue([NSFileManager.defaultManager fileExistsAtPath:[self.directory stringByAppendingPathComponent:@"finished"]]);
}

- (void)testSpawnModePreservesDirectoryAndInteractiveJob {
    HandoffTestClient *client = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    client.usePosixSpawnForChildren = YES;
    if (![self connect:client launch:YES]) { return; }
    MultiServerChild *job = [self launchShell:client directory:self.directory closed:NO];
    if (job) {
        XCTAssertEqual(write(self.gate, "job\n", 4), 4);
        [self readFromChild:job untilMarker:@"offline-job"];
        self.terminated = [self expectationWithDescription:@"Spawned shell exited"];
        XCTAssertEqual(write(job.fd, "resumed\n", 8), 8);
        [self readFromChild:job untilMarker:@"accepted"];
        [self waitForExpectations:@[ self.terminated ] timeout:15];
        [self verifyWait:job client:client];
        [job closeFileDescriptor];
    }
    [self disconnect:client];
}

- (void)testLateWaitCannotRemoveAConfirmedHandoffEvenWhenTheJobExitsBeforeDisconnect {
    HandoffTestClient *first = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:first launch:YES]) { return; }
    MultiServerChild *original = [self launchShell:first directory:self.directory
                                          command:"read -rt 60 -u 3 go 3<>gate || exit 10; exit 7"];
    if (!original) { [self disconnect:first]; return; }
    self.terminated = [self expectationWithDescription:@"Process exited during application teardown"];
    [original prepareForHandoff];
    [original closeFileDescriptor];
    [self waitForHandoffs:first];
    XCTAssertEqual(write(self.gate, "go\n", 3), 3);
    [self waitForExpectations:@[ self.terminated ] timeout:15];
    XCTAssertTrue(original.hasTerminated);

    // A delayed notification from the previous owner may still poll wait.
    // The next owner must be the one to retrieve the real exit status.
    XCTestExpectation *ignored = [self expectationWithDescription:@"Late wait ignored"];
    [first waitForChild:original removePreemptively:NO
               callback:[iTermThread.main newCallbackWithBlock:^(id state, iTermResult *result) {
        [result handleObject:^(NSNumber *value) {
            XCTFail(@"Previous client took exit status %@", value);
        } error:^(NSError *error) {
            XCTAssertEqual(error.code, iTermFileDescriptorMultiClientErrorCodeNoSuchChild);
        }];
        [ignored fulfill];
    }]];
    [self waitForExpectations:@[ ignored ] timeout:15];
    [self disconnect:first];
    HandoffTestClient *second = [[HandoffTestClient alloc] initWithPath:self.socketPath];
    if (![self connect:second launch:NO]) { return; }
    XCTAssertTrue(self.recovered.hasTerminated);
    XCTAssertEqual(self.recovered.launchID, original.launchID);
    if (self.recovered) {
        [self verifyWait:self.recovered client:second];
        [self.recovered closeFileDescriptor];
    }
    [self disconnect:second];
}

- (void)testVersionTwoReconnectLeavesBytesOnThePTY {
    LegacyHandoffClient *first = [[LegacyHandoffClient alloc] initWithPath:self.socketPath];
    if (![self connect:first launch:YES]) { return; }
    XCTAssertEqual(first.protocolVersion, iTermMultiServerProtocolVersion2);
    MultiServerChild *original = [self launchShell:first directory:self.directory closed:NO];
    if (!original) { [self disconnect:first]; return; }
    XCTAssertEqual(original.launchID, 0u);
    [original prepareForHandoff];
    [original closeFileDescriptor];
    [self disconnect:first];
    XCTAssertEqual(write(self.gate, "job\n", 4), 4);
    [self waitForFile:@"written"];
    LegacyHandoffClient *second = [[LegacyHandoffClient alloc] initWithPath:self.socketPath];
    if (![self connect:second launch:NO]) { return; }
    MultiServerChild *child = self.recovered;
    XCTAssertEqual(child.pid, original.pid);
    XCTAssertNil(child.replay);
    [self readFromChild:child untilMarker:@"offline-job"];
    self.terminated = [self expectationWithDescription:@"Legacy session exited"];
    XCTAssertEqual(write(child.fd, "resumed\n", 8), 8);
    [self readFromChild:child untilMarker:@"accepted"];
    [self waitForExpectations:@[ self.terminated ] timeout:15];
    [self verifyWait:child client:second];
    [child closeFileDescriptor];
    [self disconnect:second];
}

@end
