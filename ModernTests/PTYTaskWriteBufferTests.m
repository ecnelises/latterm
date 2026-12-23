#import <XCTest/XCTest.h>
#import "PTYSession.h"
#import "PTYTask+Private.h"
#import "VT100Screen.h"
#import "VT100ScreenMutableState.h"
#import "VT100Terminal.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermPasteHelper.h"

#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

// Use a real nonblocking descriptor without registering it for background I/O.
// Each call to processWrite represents one writable turn in TaskNotifier.
@interface PTYTaskWriteBufferTests : XCTestCase
@end

@implementation PTYTaskWriteBufferTests {
    PTYTask *_task;
    int _reader;
}

- (void)setUp {
    [super setUp];
    self.continueAfterFailure = NO;
    _reader = -1;
    int fds[2];
    if (pipe(fds) != 0) {
        XCTFail(@"Could not create test pipe");
        return;
    }
    _reader = fds[0];
    _task = [[PTYTask alloc] init];
    _task.jobManager = [[iTermChannelJobManager alloc] initWithQueue:dispatch_get_main_queue()
                                                takingFileDescriptor:fds[1]
                                                             readOnly:NO];
    XCTAssertEqual(fcntl(_reader, F_SETFL, O_NONBLOCK), 0);
    XCTAssertEqual(fcntl(_task.fd, F_SETFL, O_NONBLOCK), 0);
}

- (void)tearDown {
    [_task.jobManager closeFileDescriptor];
    _task = nil;
    if (_reader >= 0) {
        close(_reader);
    }
    [super tearDown];
}

- (NSData *)readAvailableBytes {
    NSMutableData *result = [NSMutableData data];
    uint8_t bytes[4096];
    while (YES) {
        const ssize_t length = read(_reader, bytes, sizeof(bytes));
        if (length > 0) {
            [result appendBytes:bytes length:(NSUInteger)length];
        } else if (length >= 0 || errno != EINTR) {
            const BOOL drained = length == -1 && errno == EAGAIN;
            XCTAssertTrue(drained);
            return result;
        }
    }
}

- (void)testTimedUnicodePasteThroughSessionAndNonblockingPipe {
    PTYSession *session = [[PTYSession alloc] initSynthetic:YES];
    session.shell = _task;
    [session.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                                    VT100ScreenMutableState *state,
                                                    id<VT100ScreenDelegate> delegate) {
        // A synthetic session starts without a terminal.
        state.terminalEnabled = YES;
        state.terminal.encoding = NSUTF8StringEncoding;
    }];
    [session sync];
    XCTAssertEqual(session.screen.terminalEncoding, NSUTF8StringEncoding);

    // A 40 KiB chunk boundary falls inside a surrogate pair. Use upload
    // mode to exercise the real run-loop timer without saving clipboard history.
    NSString *text = [@"Z" stringByPaddingToLength:100001 withString:@"中文a🧪" startingAtIndex:0];
    const NSInteger textLength = (NSInteger)text.length;
    NSData *expected = [text dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertNotNil(expected);
    XCTestExpectation *done = [self expectationWithDescription:@"All paste chunks reached the task"];
    __block NSInteger previous = 0;
    __block NSUInteger chunks = 0;
    PasteEvent *event = [session.pasteHelper pasteEventWithString:text
                                                         slowly:NO
                                               escapeShellChars:NO
                                                       isUpload:YES
                                                allowBracketing:NO
                                                   tabTransform:kTabTransformNone
                                                   spacesPerTab:0
                                                       progress:^(NSInteger count) {
        XCTAssertGreaterThan(count, previous);
        previous = count;
        chunks++;
        if (count == textLength) {
            [done fulfill];
        }
    }];
    event.chunkKey = nil;
    event.delayKey = nil;
    event.defaultChunkSize = 4096;
    event.defaultDelay = 0;
    [session.pasteHelper tryToPasteEvent:event];
    [self waitForExpectations:@[ done ] timeout:10];
    XCTAssertGreaterThan(chunks, 1u);
    XCTAssertFalse(session.pasteHelper.isPasting);
    NSMutableData *result = [NSMutableData data];
    for (NSUInteger offset = 0; offset < expected.length; offset += 1024) {
        [_task processWrite];
        [result appendData:[self readAvailableBytes]];
    }
    XCTAssertFalse(_task.wantsWrite);
    XCTAssertEqual(result.length, expected.length);
    XCTAssertTrue([result isEqualToData:expected]);
}

- (void)testMutablePasteIsSnapshottedBeforeItsCallerReusesTheStorage {
    NSMutableData *source = [NSMutableData dataWithLength:8192];
    memset(source.mutableBytes, 0x5a, source.length);
    NSData *original = [source copy];
    [_task writeTask:source];
    memset(source.mutableBytes, 0, source.length);
    source.length = 0;
    NSMutableData *output = [NSMutableData data];
    for (int turn = 0; turn < 8; ++turn) {
        [_task processWrite];
        [output appendData:[self readAvailableBytes]];
    }
    XCTAssertEqualObjects(output, original);
    XCTAssertFalse(_task.wantsWrite);
}

- (void)testConcurrentInputPreservesEachAppendAsOneContiguousRecord {
    const size_t count = 48;
    const size_t length = 173;
    dispatch_apply(count, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
        NSMutableData *record = [NSMutableData dataWithLength:length];
        memset(record.mutableBytes, (int)index, length);
        [self->_task writeTask:record];
    });
    NSMutableData *output = [NSMutableData data];
    for (size_t turn = 0; turn < (count * length + 1023) / 1024; ++turn) {
        [_task processWrite];
        [output appendData:[self readAvailableBytes]];
    }
    XCTAssertFalse(_task.wantsWrite);
    XCTAssertEqual(output.length, count * length);
    NSMutableIndexSet *records = [NSMutableIndexSet indexSet];
    const uint8_t *bytes = output.bytes;
    for (size_t i = 0; i < count; ++i) {
        const uint8_t *record = bytes + i * length;
        XCTAssertLessThan(record[0], count);
        [records addIndex:record[0]];
        XCTAssertEqual(memcmp(record, record + 1, length - 1), 0);
    }
    XCTAssertEqual(records.count, count);
}

- (void)testBackpressureCountsOnlyPendingBytes {
    [_task writeTask:[NSMutableData dataWithLength:11 * 1024]];
    XCTAssertTrue(_task.wantsWrite);
    _task.paused = YES;
    XCTAssertFalse(_task.wantsWrite);
    _task.paused = NO;
    [_task processWrite];
    XCTAssertEqual([self readAvailableBytes].length, 1024u);
    XCTAssertFalse(_task.writeBufferHasRoom);
    [_task processWrite];
    XCTAssertEqual([self readAvailableBytes].length, 1024u);
    XCTAssertTrue(_task.writeBufferHasRoom);
    [_task writeTask:[NSMutableData dataWithLength:1024]];
    XCTAssertFalse(_task.writeBufferHasRoom);
}

- (void)testContinuousAppendsAndShortTailPreserveByteOrder {
    const NSUInteger chunkSize = 1024;
    NSMutableData *input = [NSMutableData dataWithLength:256 * chunkSize + 13];
    uint8_t *bytes = input.mutableBytes;
    for (NSUInteger i = 0; i < input.length; i++) {
        bytes[i] = (uint8_t)(i + i / chunkSize);
    }
    // Keep a backlog across multiple compactions, then drain the short tail.
    NSUInteger submitted = 64 * chunkSize + 13;
    [_task writeTask:[input subdataWithRange:NSMakeRange(0, submitted)]];
    NSMutableData *output = [NSMutableData data];
    for (NSUInteger offset = 0; offset < input.length; offset += chunkSize) {
        [_task processWrite];
        NSData *chunk = [self readAvailableBytes];
        XCTAssertEqual(chunk.length, MIN(chunkSize, input.length - offset));
        [output appendData:chunk];
        if (submitted < input.length) {
            [_task writeTask:[input subdataWithRange:NSMakeRange(submitted, chunkSize)]];
            submitted += chunkSize;
        }
    }
    XCTAssertEqualObjects(output, input);
    XCTAssertFalse(_task.wantsWrite);
    [_task writeTask:[NSData data]];
    [_task processWrite];
    XCTAssertEqual([self readAvailableBytes].length, 0u);
    NSData *next = [@"next" dataUsingEncoding:NSUTF8StringEncoding];
    [_task writeTask:next];
    [_task processWrite];
    XCTAssertEqualObjects([self readAvailableBytes], next);
    XCTAssertFalse(_task.wantsWrite);
}

- (void)testWouldBlockPreservesUnwrittenSuffix {
    NSMutableData *input = [NSMutableData dataWithLength:1024];
    NSData *suffix = [@"pending" dataUsingEncoding:NSUTF8StringEncoding];
    [input appendData:suffix];
    [_task writeTask:input];
    [_task processWrite];
    XCTAssertEqual([self readAvailableBytes].length, 1024u);

    uint8_t filler[1024] = { 0 };
    const int fd = _task.fd;
    while (write(fd, filler, sizeof(filler)) > 0 || errno == EINTR) {}
    while (write(fd, filler, 1) > 0 || errno == EINTR) {}
    const int error = errno;
    XCTAssertEqual(error, EAGAIN);
    [_task processWrite];
    XCTAssertFalse(_task.hasBrokenPipe);
    XCTAssertTrue(_task.wantsWrite);
    XCTAssertGreaterThan([self readAvailableBytes].length, 0u);
    [_task processWrite];
    XCTAssertEqualObjects([self readAvailableBytes], suffix);
    XCTAssertFalse(_task.wantsWrite);
}

- (void)testClosedDescriptorReportsFailureOnlyWhenInputIsPending {
    [_task.jobManager closeFileDescriptor];
    [_task processWrite];
    XCTAssertFalse(_task.hasBrokenPipe);
    [_task writeTask:[@"x" dataUsingEncoding:NSUTF8StringEncoding]];
    [_task processWrite];
    XCTAssertTrue(_task.hasBrokenPipe);
}

@end
