#import <XCTest/XCTest.h>
#import "iTermEncoderAdapter.h"
#import "iTermEncoderGraphRecord.h"
#import "iTermRestorableStateSQLite.h"
#import "iTermArrangementKeys.h"

@interface SessionCheckpointTests : XCTestCase<NSWindowDelegate, iTermGraphCodable, iTermUniquelyIdentifiable,
                                               iTermRestorableStateSaving, iTermRestorableStateRestoring>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic) int pid;
@end

@implementation SessionCheckpointTests

- (void)setUp {
    [super setUp];
    NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO
                                                        attributes:nil error:nil]);
    self.url = [folder URLByAppendingPathComponent:@"checkpoint.sqlite"];
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                            styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered defer:YES];
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    self.pid = 41;
}

- (void)tearDown {
    self.window.delegate = nil;
    [self.window close];
    self.window = nil;
    [NSFileManager.defaultManager removeItemAtURL:self.url.URLByDeletingLastPathComponent error:nil];
    [super tearDown];
}

- (NSArray<NSWindow *> *)restorableStateWindows { return @[ self.window ]; }
- (BOOL)restorableStateWindowNeedsRestoration:(NSWindow *)window { return YES; }
- (NSString *)stringUniqueIdentifier { return @"test-window"; }

- (BOOL)encodeGraphWithEncoder:(iTermGraphEncoder *)encoder {
    [encoder encodeString:@"test-pane" forKey:SESSION_ARRANGEMENT_GUID];
    return [encoder encodeObject:@{ @"Type": @"multiserver", @"Version": @1, @"Socket": @2, @"Child PID": @(self.pid) }
                            key:SESSION_ARRANGEMENT_SERVER_DICT];
}

- (void)restorableStateEncodeWithCoder:(NSCoder *)coder window:(NSWindow *)window { XCTFail(@"Unexpected legacy save"); }
- (void)restorableStateRestoreWithCoder:(NSCoder *)coder identifier:(NSString *)identifier
                             completion:(void (^)(NSWindow *, NSError *))completion { XCTFail(@"Unexpected legacy read"); }
- (void)restorableStateRestoreWithRecord:(iTermEncoderGraphRecord *)record identifier:(NSString *)identifier
                              completion:(void (^)(NSWindow *, NSError *))completion { XCTFail(@"Unexpected window restore"); }
- (void)restorableStateRestoreApplicationStateWithRecord:(iTermEncoderGraphRecord *)record {
    [self checkRecord:record];
}

- (void)checkRecord:(iTermEncoderGraphRecord *)record {
    XCTAssertNotNil(record.rowid);
    NSArray<iTermEncoderGraphRecord *> *windows = [record recordArrayWithKey:@"windows"];
    XCTAssertEqual(windows.count, 1);
    iTermEncoderGraphRecord *pane = windows.firstObject;
    XCTAssertNotNil(pane.rowid);
    XCTAssertEqualObjects(pane.identifier, self.stringUniqueIdentifier);
    XCTAssertEqualObjects(pane.pod[SESSION_ARRANGEMENT_GUID], @"test-pane");
    XCTAssertEqualObjects(pane.pod[SESSION_ARRANGEMENT_SERVER_DICT][@"Child PID"], @(self.pid));
}

- (iTermRestorableStateSQLite *)open {
    iTermRestorableStateSQLite *store = [[iTermRestorableStateSQLite alloc] initWithURL:self.url erase:NO];
    store.delegate = self;
    return store;
}

- (void)testCheckpointFollowsAnAutosaveAndSurvivesReopeningTheDatabase {
    @autoreleasepool {
        iTermRestorableStateSQLite *store = [self open];
        XCTestExpectation *first = [self expectationWithDescription:@"Autosave"];
        XCTAssertTrue([store saveSynchronously:NO withCompletion:^{ [first fulfill]; }]);
        self.pid = 72;
        XCTestExpectation *saved = [self expectationWithDescription:@"Checkpoint"];
        [store saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
            [self checkRecord:record];
            [saved fulfill];
        }];
        [self waitForExpectations:@[first, saved] timeout:15 enforceOrder:YES];
    }
    iTermRestorableStateSQLite *reopened = [self open];
    XCTestExpectation *loaded = [self expectationWithDescription:@"Read committed state from disk"];
    [reopened loadRestorableStateIndexWithCompletion:^(id<iTermRestorableStateIndex> index) {
        XCTAssertEqual(index.restorableStateIndexNumberOfWindows, 1);
        [reopened restoreApplicationState];
        [loaded fulfill];
    }];
    [self waitForExpectations:@[loaded] timeout:15];
    [reopened eraseStateRestorationDataSynchronously:YES];
}

- (void)testUnavailableAndInvalidatedStoresCannotAuthorizeQuit {
    iTermRestorableStateSQLite *owner = [self open];
    iTermRestorableStateSQLite *contender = [self open];
    XCTestExpectation *locked = [self expectationWithDescription:@"Conflicting database owner"];
    [contender saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
        XCTAssertNil(record);
        [locked fulfill];
    }];
    [self waitForExpectations:@[locked] timeout:15];
    XCTestExpectation *removed = [self expectationWithDescription:@"Store invalidated before write"];
    [owner saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
        XCTAssertNil(record);
        [removed fulfill];
    }];
    [owner eraseStateRestorationDataSynchronously:YES];
    [self waitForExpectations:@[removed] timeout:15];
}

@end
