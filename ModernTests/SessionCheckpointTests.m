#import <XCTest/XCTest.h>
#import "iTermEncoderAdapter.h"
#import "iTermEncoderGraphRecord.h"
#import "iTermRestorableStateController.h"
#import "iTermRestorableStateSQLite.h"
#import "iTermArrangementKeys.h"

@interface iTermRestorableStateController (CheckpointTests)
- (instancetype)initWithSavedStateDirectory:(NSString *)directory useSQLite:(BOOL)useSQLite;
- (void)applicationWillTerminate:(NSNotification *)notification;
@end

// Exercise the normal startup and shutdown paths without changing the
// user's window preference or opening their saved state directory.
@interface ClosingWindowsStateController : iTermRestorableStateController
@end
@implementation ClosingWindowsStateController
+ (BOOL)stateRestorationEnabled { return NO; }
@end

@interface SessionCheckpointTests : XCTestCase<NSWindowDelegate, iTermGraphCodable, iTermUniquelyIdentifiable,
                                               iTermRestorableStateControllerDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) NSArray<NSWindow *> *windows;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic) int pid;
@property (nonatomic) NSInteger restoredWindows;
@end

@implementation SessionCheckpointTests

- (void)setUp {
    [super setUp];
    NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    XCTAssertTrue([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO
                                                        attributes:nil error:nil]);
    self.url = [folder URLByAppendingPathComponent:@"restorable-state.sqlite"];
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                            styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered defer:YES];
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    self.pid = 41;
}

- (void)tearDown {
    self.windows = nil;
    self.window.delegate = nil;
    [self.window close];
    self.window = nil;
    [NSFileManager.defaultManager removeItemAtURL:self.url.URLByDeletingLastPathComponent error:nil];
    [super tearDown];
}

- (NSArray<NSWindow *> *)restorableStateWindows { return self.windows ?: @[ self.window ]; }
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
                              completion:(void (^)(NSWindow *, NSError *))completion {
    XCTAssertEqualObjects(identifier, self.stringUniqueIdentifier);
    XCTAssertEqualObjects(record.pod[SESSION_ARRANGEMENT_SERVER_DICT][@"Child PID"], @(self.pid));
    self.restoredWindows += 1;
    completion(self.window, nil);
}
- (void)restorableStateDidFinishRequestingRestorations:(iTermRestorableStateController *)sender {}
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

- (ClosingWindowsStateController *)start {
    ClosingWindowsStateController *controller = [[ClosingWindowsStateController alloc]
        initWithSavedStateDirectory:self.url.URLByDeletingLastPathComponent.path useSQLite:YES];
    controller.delegate = self;
    XCTAssertFalse(controller.canSaveQuitCheckpoint);
    XCTestExpectation *ready = [self expectationWithDescription:@"Finish restoring before taking a checkpoint"];
    [controller restoreWindowsWithCompletion:^{ [ready fulfill]; }];
    [self waitForExpectations:@[ready] timeout:15];
    XCTAssertTrue(controller.canSaveQuitCheckpoint);
    return controller;
}

- (void)testOneExplicitQuitRestoresEvenWhenAutomaticRestorationIsOff {
    @autoreleasepool {
        ClosingWindowsStateController *controller = [self start];
        XCTAssertEqual(self.restoredWindows, 0);
        [controller saveRestorableState];
        XCTestExpectation *saved = [self expectationWithDescription:@"Commit just this quit"];
        [controller saveQuitCheckpoint:^(iTermEncoderGraphRecord *record) {
            [self checkRecord:record];
            XCTAssertTrue([controller acceptQuitCheckpoint:record]);
            XCTAssertFalse([controller acceptQuitCheckpoint:record]);
            [controller applicationWillTerminate:nil];
            [saved fulfill];
        }];
        [self waitForExpectations:@[saved] timeout:15];
        XCTAssertFalse(controller.canSaveQuitCheckpoint);
    }
    ClosingWindowsStateController *next = [self start];
    XCTAssertEqual(self.restoredWindows, 1);
    XCTAssertEqual(next.numberOfWindowsRestored, 1);
    XCTAssertFalse(ClosingWindowsStateController.stateRestorationEnabled);
}

- (void)testRejectedOneTimeSaveCannotAuthorizeALaterQuit {
    ClosingWindowsStateController *controller = [self start];
    __block iTermEncoderGraphRecord *rejected;
    XCTestExpectation *first = [self expectationWithDescription:@"Decline a saved checkpoint"];
    [controller saveQuitCheckpoint:^(iTermEncoderGraphRecord *record) {
        [self checkRecord:record];
        rejected = record;
        XCTAssertFalse(controller.canSaveQuitCheckpoint);
        [controller saveRestorableState];
        [first fulfill];
    }];
    [self waitForExpectations:@[first] timeout:15];
    XCTAssertFalse([controller acceptQuitCheckpoint:rejected]);
    XCTAssertTrue(controller.canSaveQuitCheckpoint);
    self.pid = 73;
    XCTestExpectation *retry = [self expectationWithDescription:@"Retry after discarding the first save"];
    [controller saveQuitCheckpoint:^(iTermEncoderGraphRecord *record) {
        [self checkRecord:record];
        XCTAssertFalse([controller acceptQuitCheckpoint:rejected]);
        XCTAssertTrue([controller acceptQuitCheckpoint:record]);
        [retry fulfill];
    }];
    [self waitForExpectations:@[retry] timeout:15];
}

- (void)testOrdinaryQuitAfterDecliningACheckpointDoesNotRestoreIt {
    ClosingWindowsStateController *controller = [self start];
    XCTestExpectation *saved = [self expectationWithDescription:@"Decline the snapshot after writing it"];
    [controller saveQuitCheckpoint:^(iTermEncoderGraphRecord *record) {
        [self checkRecord:record];
        [saved fulfill];
    }];
    [self waitForExpectations:@[saved] timeout:15];
    [controller applicationWillTerminate:nil];
    iTermRestorableStateSQLite *next = [self open];
    XCTestExpectation *loaded = [self expectationWithDescription:@"Reopen an empty, unlocked database"];
    [next loadRestorableStateIndexWithCompletion:^(id<iTermRestorableStateIndex> index) {
        XCTAssertNotNil(index);
        XCTAssertEqual(index.restorableStateIndexNumberOfWindows, 0);
        [loaded fulfill];
    }];
    [self waitForExpectations:@[loaded] timeout:15];
    [next eraseStateRestorationDataSynchronously:YES];
}

- (void)testReopeningAClosedStoreNeverReplacesAnInterveningSave {
    iTermRestorableStateSQLite *original = [self open];
    [original eraseStateRestorationDataSynchronously:YES];
    @autoreleasepool {
        iTermRestorableStateSQLite *other = [self open];
        XCTestExpectation *saved = [self expectationWithDescription:@"Another instance saves and quits"];
        [other saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
            [self checkRecord:record];
            [saved fulfill];
        }];
        [self waitForExpectations:@[saved] timeout:15];
    }
    self.pid = 78;
    XCTestExpectation *refused = [self expectationWithDescription:@"Refuse to replace the newer workspace"];
    [original saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
        XCTAssertNil(record);
        [refused fulfill];
    }];
    [self waitForExpectations:@[refused] timeout:15];
    [original eraseStateRestorationDataSynchronously:YES];
    self.pid = 41;
    XCTAssertEqual([self start].numberOfWindowsRestored, 1);
    XCTAssertEqual(self.restoredWindows, 1);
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

- (void)testClosingWindowCannotShiftAnotherWindowsIdentity {
    NSWindow *closing = [[NSWindow alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    closing.releasedWhenClosed = NO;
    self.windows = @[ closing, self.window ];
    iTermRestorableStateSQLite *store = [self open];
    XCTestExpectation *saved = [self expectationWithDescription:@"Skip a window without a delegate"];
    [store saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
        [self checkRecord:record];
        [saved fulfill];
    }];
    [self waitForExpectations:@[saved] timeout:15];
    [closing close];
    self.windows = @[ self.window, self.window ];
    XCTestExpectation *rejected = [self expectationWithDescription:@"Reject duplicate window identities"];
    [store saveCheckpointWithCompletion:^(iTermEncoderGraphRecord *record) {
        XCTAssertNil(record);
        [rejected fulfill];
    }];
    [self waitForExpectations:@[rejected] timeout:15];
    [store restoreApplicationState];
    [store eraseStateRestorationDataSynchronously:YES];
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
