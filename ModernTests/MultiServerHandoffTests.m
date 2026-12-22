#import <XCTest/XCTest.h>
#import "iTermFileDescriptorMultiClient.h"
#import "iTermMultiServerJobManager.h"
#import "PTYTask+Private.h"
#import <sys/stat.h>

@interface iTermMultiServerJobManager (HandoffTests)
+ (void)signalChild:(iTermFileDescriptorMultiClientChild *)child forMode:(iTermJobManagerKillingMode)mode;
- (void)replaceChild:(iTermFileDescriptorMultiClientChild *)child;
@end

// Exercise the C/Objective-C client protocol using a private socket and the
// helper built for the tests. Never install a daemon or open a user's socket.
@interface HandoffTestClient : iTermFileDescriptorMultiClient
@end

@implementation HandoffTestClient
- (NSString *)serverPathCopyingIfNeeded {
    NSBundle *bundle = [NSBundle bundleForClass:iTermFileDescriptorMultiClient.class];
    return [bundle pathForAuxiliaryExecutable:@"iTermServer"];
}
@end

@interface MultiServerHandoffTests : XCTestCase<iTermFileDescriptorMultiClientDelegate>
@property (atomic, strong) iTermFileDescriptorMultiClientChild *recovered;
@property (atomic) NSUInteger discoveryCount;
@property (atomic, strong) XCTestExpectation *closed;
@property (atomic, strong) XCTestExpectation *terminated;
@end

@implementation MultiServerHandoffTests

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
                didDiscoverChild:(iTermFileDescriptorMultiClientChild *)child {
    self.discoveryCount += 1;
    self.recovered = child;
}

- (void)fileDescriptorMultiClient:(iTermFileDescriptorMultiClient *)client
               childDidTerminate:(iTermFileDescriptorMultiClientChild *)child {
    [self.terminated fulfill];
}

- (void)fileDescriptorMultiClientDidClose:(iTermFileDescriptorMultiClient *)client {
    [self.closed fulfill];
}

- (BOOL)connect:(HandoffTestClient *)client launch:(BOOL)launch {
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
    XCTAssertTrue(ok);
    return ok;
}

- (void)disconnect:(HandoffTestClient *)client {
    self.closed = [self expectationWithDescription:@"Client disconnected"];
    [client disconnect];
    [self waitForExpectations:@[ self.closed ] timeout:15];
    self.closed = nil;
}

- (iTermFileDescriptorMultiClientChild *)launchShell:(HandoffTestClient *)client
                                          directory:(NSString *)directory
                                             closed:(BOOL)closed {
    // Both reads have a time limit so a failed test cannot leave a running shell.
    char *command = closed ? "echo undo-ready-$$; read -rt 60 discard" :
        "read -rt 60 -u 3 token 3<>gate || exit 10; echo offline-$token-$$; "
        ": > written; read -rt 60 reply && test \"$reply\" = resumed || exit 11; echo accepted-$$; exit 7";
    char *args[] = { "/bin/bash", "--noprofile", "--norc", "-c", command, NULL };
    char *env[] = { "PATH=/usr/bin:/bin", "BASH_ENV=/dev/null", "TERM=xterm", NULL };
    iTermTTYState tty = { 0 };
    iTermTTYStateInit(&tty, iTermTTYCellSizeMake(80, 24), iTermTTYPixelSizeMake(640, 480), YES);
    XCTestExpectation *launched = [self expectationWithDescription:@"Child launched"];
    __block iTermFileDescriptorMultiClientChild *child;
    [client launchChildWithExecutablePath:args[0] argv:args environment:env pwd:directory.fileSystemRepresentation
                                ttyState:tty callback:[iTermThread.main newCallbackWithBlock:^(id state, iTermResult *result) {
        [result handleObject:^(id value) { child = value; } error:^(NSError *error) { XCTFail(@"%@", error); }];
        [launched fulfill];
    }]];
    [self waitForExpectations:@[ launched ] timeout:15];
    XCTAssertNotNil(child);
    return child;
}

- (void)readFromChild:(iTermFileDescriptorMultiClientChild *)child untilMarker:(NSString *)prefix {
    // Match the regular PTY reader. A child closing its terminal may have
    // to drain pending output, including the line discipline's own echo.
    NSString *marker = [NSString stringWithFormat:@"%@-%d", prefix, child.pid];
    NSMutableData *data = [NSMutableData data];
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

- (void)discardUndoJob:(iTermFileDescriptorMultiClientChild *)job client:(HandoffTestClient *)client {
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

- (void)testServerKeepsAJobAndUnreadTerminalBytesBetweenClients {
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

    NSString *socket = [directory stringByAppendingPathComponent:@"job.socket"];
    HandoffTestClient *first = [[HandoffTestClient alloc] initWithPath:socket];
    if (![self connect:first launch:YES]) { return; }
    XCTAssertTrue(first.didLaunchDaemon);
    const pid_t server = first.serverPID;
    iTermFileDescriptorMultiClientChild *original = [self launchShell:first directory:directory closed:NO];
    if (!original) { [self disconnect:first]; return; }
    const pid_t pid = original.pid;
    XCTAssertGreaterThan(pid, 0);
    iTermFileDescriptorMultiClientChild *closed = [self launchShell:first directory:directory closed:YES];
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
    iTermFileDescriptorMultiClientChild *child = self.recovered;
    XCTAssertNotNil(child);
    if (!child) { [self disconnect:second]; return; }
    XCTAssertEqual(child.pid, pid);
    XCTAssertEqualObjects(child.tty, original.tty);
    [self readFromChild:child untilMarker:@"offline-job"];
    self.terminated = [self expectationWithDescription:@"Restored child exited"];
    XCTAssertEqual(write(child.fd, "resumed\n", 8), 8);
    [self readFromChild:child untilMarker:@"accepted"];
    [self waitForExpectations:@[ self.terminated ] timeout:15];
    XCTestExpectation *reaped = [self expectationWithDescription:@"Exit status delivered"];
    [second waitForChild:child removePreemptively:NO callback:[iTermThread.main newCallbackWithBlock:^(id state, iTermResult *result) {
        [result handleObject:^(NSNumber *status) {
            const int value = status.intValue;
            XCTAssertTrue(WIFEXITED(value));
            XCTAssertEqual(WEXITSTATUS(value), 7);
        } error:^(NSError *error) { XCTFail(@"%@", error); }];
        [reaped fulfill];
    }]];
    [self waitForExpectations:@[ reaped ] timeout:15];
    [child closeFileDescriptor];
    [self disconnect:second];
}

@end
