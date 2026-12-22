#import <XCTest/XCTest.h>
#import "iTermMultiServerProtocol.h"
#import "iTerm2SharedARC-Swift.h"

@interface MultiServerFrameTests : XCTestCase
@end

@implementation MultiServerFrameTests {
    int _sender;
    int _receiver;
}

- (void)setUp {
    [super setUp];
    _sender = _receiver = -1;
    int sockets[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, sockets) < 0) {
        XCTFail(@"Could not create local socket pair");
        return;
    }
    _sender = sockets[0];
    _receiver = sockets[1];
}

- (void)tearDown {
    if (_sender >= 0) { close(_sender); }
    if (_receiver >= 0) { close(_receiver); }
    [super tearDown];
}

- (NSData *)payload:(iTermMultiServerServerOriginatedMessage)response {
    iTermClientServerProtocolMessage message;
    iTermClientServerProtocolMessageInitialize(&message);
    XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(&response, &message), 0);
    NSData *data = [NSData dataWithBytes:message.ioVectors[0].iov_base length:message.ioVectors[0].iov_len];
    iTermClientServerProtocolMessageFree(&message);
    return data;
}

- (void)sendLength:(size_t)length {
    XCTAssertEqual(write(_sender, &length, sizeof(length)), (ssize_t)sizeof(length));
}

- (void)testFragmentedHeaderAndPayloadLeaveNextResponseUntouched {
    NSData *payload = [self payload:(iTermMultiServerServerOriginatedMessage){
        .type = iTermMultiServerRPCTypeTermination, .payload.termination.pid = 487
    }];
    const size_t length = payload.length;
    NSMutableData *frame = [NSMutableData dataWithBytes:&length length:sizeof(length)];
    [frame appendData:payload];
    MultiServerFrame *reader = [[MultiServerFrame alloc] init];
    for (NSUInteger i = 0; i < frame.length; i++) {
        XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusPending);
        XCTAssertEqual(reader.decoded, NULL);
        XCTAssertEqual(write(_sender, (const char *)frame.bytes + i, 1), 1);
    }
    XCTAssertEqual(write(_sender, frame.bytes, frame.length), (ssize_t)frame.length);
    XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusComplete);
    XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusComplete);
    if (reader.decoded) { XCTAssertEqual(reader.decoded->payload.termination.pid, 487); }
    XCTAssertEqual([reader takeFileDescriptor], -1);
    MultiServerFrame *next = [[MultiServerFrame alloc] init];
    XCTAssertEqual([next receiveFrom:_receiver], MultiServerReadStatusComplete);
    XCTAssertNotEqual(next.decoded, NULL);
}

- (void)testIncompleteFrameReleasesItsUnclaimedDescriptor {
    int fds[2];
    if (pipe(fds)) { XCTFail(@"Could not create pipe"); return; }
    XCTAssertEqual(fcntl(fds[0], F_SETFL, O_NONBLOCK), 0);
    char byte = 'a';
    @autoreleasepool {
        [self sendLength:100];
        XCTAssertEqual(iTermFileDescriptorServerSendMessageAndFileDescriptor(_sender, &byte, 1, fds[1]), 1);
        close(fds[1]);
        MultiServerFrame *reader = [[MultiServerFrame alloc] init];
        XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusPending);
        XCTAssertEqual([reader takeFileDescriptor], -1);
        shutdown(_sender, SHUT_WR);
        XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusClosed);
    }
    XCTAssertEqual(read(fds[0], &byte, 1), 0);
    close(fds[0]);
}

- (void)testSuccessfulTransferHasOneOwner {
    int fds[2];
    if (pipe(fds)) { XCTFail(@"Could not create pipe"); return; }
    XCTAssertEqual(fcntl(fds[0], F_SETFL, O_NONBLOCK), 0);
    int owned = -1;
    @autoreleasepool {
        NSData *hello = [self payload:(iTermMultiServerServerOriginatedMessage){ .type = iTermMultiServerRPCTypeHello }];
        [self sendLength:hello.length];
        XCTAssertEqual(iTermFileDescriptorServerSendMessageAndFileDescriptor(_sender, (void *)hello.bytes,
                                                                            hello.length, fds[1]), (ssize_t)hello.length);
        close(fds[1]);
        MultiServerFrame *reader = [[MultiServerFrame alloc] init];
        XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusComplete);
        owned = [reader takeFileDescriptor];
        XCTAssertGreaterThanOrEqual(owned, 0);
        XCTAssertEqual([reader takeFileDescriptor], -1);
    }
    XCTAssertEqual(fcntl(owned, F_GETFD), FD_CLOEXEC);
    XCTAssertEqual(write(owned, "k", 1), 1);
    close(owned);
    char byte = 0;
    XCTAssertEqual(read(fds[0], &byte, 1), 1);
    XCTAssertEqual(byte, 'k');
    XCTAssertEqual(read(fds[0], &byte, 1), 0);
    close(fds[0]);
}

- (void)testFailedLaunchDoesNotRequireAMasterDescriptor {
    NSData *payload = [self payload:(iTermMultiServerServerOriginatedMessage){
        .type = iTermMultiServerRPCTypeLaunch, .payload.launch = { .status = -1, .tty = "", .uniqueId = 17 }
    }];
    [self sendLength:payload.length];
    XCTAssertEqual(write(_sender, payload.bytes, payload.length), (ssize_t)payload.length);
    MultiServerFrame *reader = [[MultiServerFrame alloc] init];
    XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusComplete);
    if (reader.decoded) {
        XCTAssertEqual(reader.decoded->payload.launch.fd, -1);
        XCTAssertEqual(reader.decoded->payload.launch.uniqueId, 17u);
    }
}

- (void)testInvalidLengthsAndMissingDescriptorsEndTheFrame {
    for (NSNumber *n in @[ @0, @(1024 * 1024 + 1), @(SIZE_MAX) ]) {
        [self sendLength:n.unsignedLongLongValue];
        MultiServerFrame *reader = [[MultiServerFrame alloc] init];
        XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusInvalid);
        XCTAssertEqual(reader.decoded, NULL);
    }
    NSData *hello = [self payload:(iTermMultiServerServerOriginatedMessage){ .type = iTermMultiServerRPCTypeHello }];
    [self sendLength:hello.length];
    XCTAssertEqual(write(_sender, hello.bytes, hello.length), (ssize_t)hello.length);
    MultiServerFrame *reader = [[MultiServerFrame alloc] init];
    XCTAssertEqual([reader receiveFrom:_receiver], MultiServerReadStatusInvalid);
}

@end
