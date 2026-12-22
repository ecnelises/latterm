#import <XCTest/XCTest.h>
#import "iTermFileDescriptorMultiServer.h"
#import "iTermMultiServerProtocol.h"

@interface DetachedOutputTests : XCTestCase
@end

@implementation DetachedOutputTests

- (void)testOneBusyJobYieldsAndSharedCapacityReturnsOnAcknowledgement {
    const int source = open("/dev/zero", O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (source < 0) { XCTFail(@"Could not open byte source"); return; }
    enum { fullJobs = iTermMultiServerMaximumOutputPerServer / iTermMultiServerMaximumOutputPerJob };
    iTermDetachedOutput jobs[fullJobs + 1] = { 0 };
    for (int i = 0; i <= fullJobs; i++) {
        jobs[i].keepReading = 1;
    }
    const size_t turn = 64 * 1024;
    for (int i = 0; i < fullJobs; i++) {
        iTermDetachedOutputDrain(&jobs[i], source);
        XCTAssertEqual(jobs[i].length, turn);
        for (size_t j = turn; j < iTermMultiServerMaximumOutputPerJob; j += turn) {
            iTermDetachedOutputDrain(&jobs[i], source);
        }
        XCTAssertEqual(jobs[i].length, (size_t)iTermMultiServerMaximumOutputPerJob);
        XCTAssertFalse(iTermDetachedOutputCanRead(&jobs[i]));
    }
    iTermDetachedOutput *next = &jobs[fullJobs];
    XCTAssertFalse(iTermDetachedOutputCanRead(next));
    iTermDetachedOutputDrain(next, source);
    XCTAssertEqual(next->length, 0u);
    iTermDetachedOutputConsume(jobs, jobs[0].length + 1);
    XCTAssertFalse(iTermDetachedOutputCanRead(next));
    iTermDetachedOutputConsume(jobs, jobs[0].length);
    XCTAssertTrue(iTermDetachedOutputCanRead(next));
    iTermDetachedOutputDrain(next, source);
    XCTAssertEqual(next->length, turn);
    for (int i = 0; i <= fullJobs; i++) {
        iTermDetachedOutputRelease(&jobs[i]);
    }
    close(source);
}

- (void)testOnlyOptedInJobsDrainAndEOFDoesNotPollAgain {
    int fds[2];
    if (pipe(fds)) { XCTFail(@"Could not create pipe"); return; }
    iTermDetachedOutput output = { 0 };
    XCTAssertEqual(write(fds[1], "a\0bcd", 5), 5);
    close(fds[1]);
    iTermDetachedOutputDrain(&output, fds[0]);
    XCTAssertEqual(output.capacity, 0u);
    output.keepReading = 1;
    iTermDetachedOutputDrain(&output, fds[0]);
    XCTAssertEqual(output.length, 5u);
    XCTAssertFalse(iTermDetachedOutputCanRead(&output));
    iTermDetachedOutputConsume(&output, 1);
    XCTAssertEqual(output.length, 4u);
    if (output.length == 4) { XCTAssertEqual(memcmp(output.bytes, "\0bcd", 4), 0); }
    iTermDetachedOutputRelease(&output);
    close(fds[0]);
}

@end
