//
//  JobTreeViewControllerTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "iTermJobTreeViewController.h"
#import "iTermProcessCache.h"
#import "iTerm2SharedARC-Swift.h"

@interface iTermJobTreeViewController (TestActions)
- (IBAction)copyJobName:(id)sender;
- (IBAction)copyProcessID:(id)sender;
- (IBAction)toggleNotifyOnTermination:(id)sender;
- (IBAction)forceQuit:(id)sender;
- (IBAction)inspect:(id)sender;
@end

@interface FakeJobTreeDataSource : NSObject<iTermProcessDataSource>
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *names;
@end

@implementation FakeJobTreeDataSource

- (NSString *)nameOfProcessWithPid:(pid_t)thePid isForeground:(BOOL *)isForeground {
    if (isForeground) {
        *isForeground = (thePid == 200);
    }
    return self.names[@(thePid)];
}

- (NSArray<NSString *> *)commandLineArgumentsForProcess:(pid_t)pid execName:(NSString **)execName {
    NSString *name = self.names[@(pid)];
    if (!name) {
        return nil;
    }
    if (execName) {
        *execName = name;
    }
    return @[name];
}

- (NSDate *)startTimeForProcess:(pid_t)pid {
    return nil;
}

- (dev_t)ttyRdevForFileDescriptor:(int)fd ofProcess:(pid_t)pid {
    return 0;
}

@end

@interface FakeJobTreeProcessInfoProvider : NSObject<ProcessInfoProvider>
@property (nonatomic, strong) id<ProcessCollectionProvider> collection;
@property (nonatomic, strong) FakeJobTreeDataSource *dataSource;
@property (nonatomic) pid_t rootPID;
@end

@implementation FakeJobTreeProcessInfoProvider

- (instancetype)init {
    self = [super init];
    if (self) {
        _dataSource = [[FakeJobTreeDataSource alloc] init];
        _dataSource.names = @{
            @100: @"zsh",
            @200: @"vim",
        };
        _collection = [[iTermProcessCollection alloc] initWithDataSource:_dataSource];
        [_collection addProcessWithProcessID:100 parentProcessID:1];
        [_collection addProcessWithProcessID:200 parentProcessID:100];
        [_collection commit];
        _rootPID = 100;
    }
    return self;
}

- (iTermProcessInfo *)processInfoForPid:(pid_t)pid {
    return [self.collection infoForProcessID:pid];
}

- (void)setNeedsUpdate:(BOOL)needsUpdate {
}

- (void)requestImmediateUpdateWithCompletionBlock:(void (^)(void))completion {
    if (completion) {
        completion();
    }
}

- (void)updateSynchronously {
}

- (iTermProcessInfo *)deepestForegroundJobForPid:(pid_t)pid {
    return [self.collection infoForProcessID:200];
}

- (iTermProcessInfo *)displayForegroundJobForPid:(pid_t)pid {
    return [self.collection infoForProcessID:200];
}

- (void)registerTrackedPID:(pid_t)pid {
}

- (void)unregisterTrackedPID:(pid_t)pid {
}

- (BOOL)processIsDirty:(pid_t)pid {
    return NO;
}

- (void)sendSignal:(int)signal toPID:(int)pid {
}

@end

@interface JobTreeViewControllerTests : XCTestCase
@end

@implementation JobTreeViewControllerTests

- (NSOutlineView *)findOutlineViewInView:(NSView *)view {
    if ([view isKindOfClass:[NSOutlineView class]]) {
        return (NSOutlineView *)view;
    }
    for (NSView *subview in view.subviews) {
        NSOutlineView *found = [self findOutlineViewInView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (NSVisualEffectView *)findVisualEffectViewInView:(NSView *)view {
    if ([view isKindOfClass:[NSVisualEffectView class]]) {
        return (NSVisualEffectView *)view;
    }
    for (NSView *subview in view.subviews) {
        NSVisualEffectView *found = [self findVisualEffectViewInView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (NSComboBox *)findComboBoxInView:(NSView *)view {
    if ([view isKindOfClass:[NSComboBox class]]) {
        return (NSComboBox *)view;
    }
    for (NSView *subview in view.subviews) {
        NSComboBox *found = [self findComboBoxInView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (NSButton *)findButtonWithAction:(SEL)action inView:(NSView *)view {
    if ([view isKindOfClass:[NSButton class]] && ((NSButton *)view).action == action) {
        return (NSButton *)view;
    }
    for (NSView *subview in view.subviews) {
        NSButton *found = [self findButtonWithAction:action inView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (void)testLoadsProgrammaticallyWithVisualEffectViewAndColumns {
    FakeJobTreeProcessInfoProvider *provider = [[FakeJobTreeProcessInfoProvider alloc] init];
    iTermJobTreeViewController *vc = [[iTermJobTreeViewController alloc] initWithProcessID:100
                                                                       processInfoProvider:provider];
    NSView *view = vc.view;
    XCTAssertNotNil(view);
    XCTAssertNotNil([self findVisualEffectViewInView:view]);

    NSOutlineView *outlineView = [self findOutlineViewInView:view];
    XCTAssertNotNil(outlineView);
    XCTAssertEqual(outlineView.tableColumns.count, 2U);
    XCTAssertEqualObjects(outlineView.tableColumns[0].identifier, @"job");
    XCTAssertEqualObjects(outlineView.tableColumns[1].identifier, @"pid");
    XCTAssertEqual(outlineView.outlineTableColumn, outlineView.tableColumns[0]);
    XCTAssertEqual(outlineView.menu.numberOfItems, 3);
    XCTAssertEqual(outlineView.menu.itemArray[0].action, @selector(copyJobName:));
    XCTAssertEqual(outlineView.menu.itemArray[1].action, @selector(copyProcessID:));
    XCTAssertEqual(outlineView.menu.itemArray[2].action, @selector(toggleNotifyOnTermination:));

    NSComboBox *signalPicker = [self findComboBoxInView:view];
    NSButton *killButton = [self findButtonWithAction:@selector(forceQuit:) inView:view];
    NSButton *inspectButton = [self findButtonWithAction:@selector(inspect:) inView:view];
    XCTAssertNotNil(signalPicker);
    XCTAssertNotNil(killButton);
    XCTAssertNotNil(inspectButton);
    XCTAssertFalse(signalPicker.enabled);
    XCTAssertFalse(killButton.enabled);
    XCTAssertFalse(inspectButton.enabled);

    [vc sizeOutlineViewToFit];
    XCTAssertEqualWithAccuracy(outlineView.enclosingScrollView.frame.origin.y, vc.toolbarHeight, 0.01);

    // Populate the outline view without starting the repeating refresh timer from viewDidAppear.
    vc.processInfoProvider = provider;
    XCTAssertGreaterThanOrEqual(outlineView.numberOfRows, 2);

    // Selecting a row enables signal, kill, and inspect controls.
    [outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    XCTAssertTrue(signalPicker.enabled);
    XCTAssertTrue(killButton.enabled);
    XCTAssertTrue(inspectButton.enabled);
}

- (void)testOmitsVisualEffectViewAndRespectsCustomToolbarMargins {
    FakeJobTreeProcessInfoProvider *provider = [[FakeJobTreeProcessInfoProvider alloc] init];
    iTermJobTreeViewController *vc = [[iTermJobTreeViewController alloc] initWithProcessID:100
                                                                       processInfoProvider:provider];
    vc.useVisualEffectView = NO;
    vc.toolbarHeight = 28;
    vc.controlsBottomMargin = 0;

    NSView *view = vc.view;
    XCTAssertNotNil(view);
    XCTAssertNil([self findVisualEffectViewInView:view]);

    NSOutlineView *outlineView = [self findOutlineViewInView:view];
    XCTAssertNotNil(outlineView);
    XCTAssertEqualWithAccuracy(outlineView.enclosingScrollView.frame.origin.y, 28.0, 0.01);
    XCTAssertEqualWithAccuracy(outlineView.enclosingScrollView.frame.size.height,
                               view.bounds.size.height - 28.0,
                               0.01);
}

@end
