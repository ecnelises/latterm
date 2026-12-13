#import <XCTest/XCTest.h>
#import "iTermRootTerminalView.h"
#import "iTermTabBarControlView.h"
#import "ITAddressBookMgr.h"
#import "ProfileModel.h"
#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "SessionView.h"
#import "PSMTabBarCell.h"
#import "PSMTabStyle.h"
#import "PSMMinimalTabStyle.h"
#import "PTYTabView.h"
#import "PTYWindow.h"
#import "iTermPreferences.h"
#import "iTermUserDefaults.h"
#import "iTerm2SharedARC-Swift.h"

/// Drive the source and destination callbacks without taking control of the system pointer.
@interface TabDragProbe : NSObject
@property(nonatomic) BOOL animatesToStartingPositionsOnCancelOrFail;
@property(nonatomic, strong) NSPasteboard *draggingPasteboard;
@property(nonatomic, weak) id draggingSource;
@property(nonatomic) NSPoint draggingLocation;
@end
@implementation TabDragProbe
@end

@interface TrackingTabBar : TerminalTabBarView
@property(nonatomic, strong) TabDragProbe *probe;
@end
@implementation TrackingTabBar
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                              event:(NSEvent *)event
                                             source:(id<NSDraggingSource>)source {
    self.probe = [[TabDragProbe alloc] init];
    self.probe.draggingSource = source;
    self.probe.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [self.probe.draggingPasteboard writeObjects:@[items.firstObject.item]];
    return (NSDraggingSession *)(id)self.probe;
}
@end

@interface DetachingPaneDelegate : NSObject<PSMTabBarControlDelegate>
@property(nonatomic, strong) NSTabViewItem *replacement;
@end
@implementation DetachingPaneDelegate
- (void)tabView:(NSTabView *)tabs updateStateForTabViewItem:(NSTabViewItem *)item {}
- (BOOL)tabViewShouldAllowDragOnAddTabButton:(NSTabView *)tabs { return NO; }
- (BOOL)tabView:(NSTabView *)tabs shouldAcceptDragFromSender:(id<NSDraggingInfo>)sender { return YES; }
- (NSDragOperation)tabView:(NSTabView *)tabs draggingEnteredTabBarForSender:(id<NSDraggingInfo>)sender {
    return NSDragOperationMove;
}
- (id)tabView:(TerminalTabBarView *)bar valueOfOption:(PSMTabBarControlOptionKey)option { return nil; }
- (NSTabViewItem *)tabView:(NSTabView *)tabs unknownObjectWasDropped:(id<NSDraggingInfo>)sender {
    [tabs removeTabViewItem:tabs.tabViewItems.firstObject];
    self.replacement = [[NSTabViewItem alloc] initWithIdentifier:nil];
    return self.replacement;
}
@end

@interface ProgressTestTab : PTYTab
@property(nonatomic) VT100ScreenProgress testProgress;
@end
@implementation ProgressTestTab
- (VT100ScreenProgress)progress { return _testProgress; }
@end

@interface ProgressTestBar : iTermTabBarControlView
@property(nonatomic) NSInteger syncCount;
@end
@implementation ProgressTestBar
- (void)syncTabProgressBars {
    self.syncCount++;
    [super syncTabProgressBars];
}
@end

@interface TerminalTabWindowTests : XCTestCase
@end
@implementation TerminalTabWindowTests

- (void)testInlineProgressIsCreatedOnDemandAndRestoresTheCurrentValue {
    SessionView *view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 640, 400)];
    iTermProgressBarView *(^indicator)(void) = ^{
        for (NSView *child in view.subviews) {
            if ([child isKindOfClass:iTermProgressBarView.class]) {
                return (iTermProgressBarView *)child;
            }
        }
        return (iTermProgressBarView *)nil;
    };
    view.enableProgressBars = YES;
    view.progressBarHeight = 3;
    view.showInlineProgressBar = YES;
    XCTAssertNil(indicator());
    view.showInlineProgressBar = NO;
    view.progress = VT100ScreenProgressIndeterminate;
    XCTAssertNil(indicator());
    view.showInlineProgressBar = YES;
    iTermProgressBarView *bar = indicator();
    XCTAssertNotNil(bar);
    XCTAssertFalse(bar.hidden);
    XCTAssertEqual(bar.heightValue, 3);
    XCTAssertEqual(bar.state, VT100ScreenProgressIndeterminate);
    view.enableProgressBars = NO;
    XCTAssertTrue(bar.hidden);
    XCTAssertEqual(bar.state, VT100ScreenProgressStopped);
    view.progress = VT100ScreenProgressSuccessBase + 42;
    view.progressBarColorScheme = nil;
    view.enableProgressBars = YES;
    XCTAssertEqual(bar, indicator());
    XCTAssertFalse(bar.hidden);
    XCTAssertEqual(bar.state, VT100ScreenProgressSuccessBase + 42);
    XCTAssertEqualObjects(bar.colorScheme, iTermProgressBarColorSchemeDefault);
    view.progress = VT100ScreenProgressStopped;
    XCTAssertTrue(bar.hidden);
}

- (void)testProgressPercentageRangesAreInclusiveAndDistinct {
    for (NSNumber *number in @[ @(VT100ScreenProgressSuccessBase), @(VT100ScreenProgressErrorBase),
                                @(VT100ScreenProgressWarningBase) ]) {
        const VT100ScreenProgress base = (VT100ScreenProgress)number.integerValue;
        for (NSInteger offset = -1; offset <= 101; offset++) {
            const VT100ScreenProgress state = (VT100ScreenProgress)(base + offset);
            const BOOL valid = offset >= 0 && offset <= 100;
            XCTAssertEqual(VT100ScreenProgressIsVisible(state), valid);
            XCTAssertEqual(VT100ScreenProgressPercentageBase(state), valid ? base : VT100ScreenProgressStopped);
        }
    }
    XCTAssertTrue(VT100ScreenProgressIsVisible(VT100ScreenProgressIndeterminate));
    XCTAssertTrue(VT100ScreenProgressIsVisible(VT100ScreenProgressError));
    XCTAssertFalse(VT100ScreenProgressIsVisible(VT100ScreenProgressStopped));
}

- (void)testTabSelectionAndResizeOnlyAnimateVisibleSpinners {
    TerminalTabBarView *bar = [[TerminalTabBarView alloc] initWithFrame:NSMakeRect(0, 0, 640, 32)];
    bar.tabView = [[NSTabView alloc] initWithFrame:bar.bounds];
    bar.tabView.delegate = bar;
    NSTabViewItem *first = [[NSTabViewItem alloc] initWithIdentifier:nil];
    NSTabViewItem *second = [[NSTabViewItem alloc] initWithIdentifier:nil];
    [bar.tabView addTabViewItem:first];
    [bar.tabView addTabViewItem:second];
    [bar.tabView selectTabViewItem:first];
    PSMTabBarCell *cell = bar.cells.lastObject;
    cell.progress = VT100ScreenProgressWarningBase + 60;
    [bar update:NO];
    XCTAssertFalse(cell.indicator.hidden);
    XCTAssertFalse(cell.indicator.animate);
    XCTAssertEqual(cell.indicator.status, PSMStatusWarning);
    XCTAssertEqualWithAccuracy(cell.indicator.fraction, 0.6, 0.001);
    [bar.tabView selectTabViewItem:second];
    XCTAssertTrue(cell.indicator.hidden);
    [bar.tabView selectTabViewItem:first];
    XCTAssertFalse(cell.indicator.hidden);
    cell.progress = VT100ScreenProgressIndeterminate;
    [bar update:NO];
    XCTAssertTrue(cell.indicator.animate);
    [bar setFrameSize:NSMakeSize(10, 32)];
    [bar update:NO];
    XCTAssertTrue(cell.isInOverflowMenu);
    XCTAssertFalse(cell.indicator.animate);
    [bar setFrameSize:NSMakeSize(640, 32)];
    [bar update:NO];
    XCTAssertTrue(cell.indicator.animate);
    cell.progress = VT100ScreenProgressStopped;
    [bar viewDidEndLiveResize];
    XCTAssertTrue(cell.indicator.hidden);
    XCTAssertFalse(cell.indicator.animate);
}

- (void)testBulkProgressRefreshPreservesPercentagesWithOneSync {
    NSRect frame = NSMakeRect(0, 0, 640, 32);
    ProgressTestBar *bar = [[ProgressTestBar alloc] initWithFrame:frame];
    bar.tabView = [[NSTabView alloc] initWithFrame:frame];
    bar.tabView.delegate = bar;
    NSArray<NSNumber *> *values = @[ @(VT100ScreenProgressSuccessBase + 37),
                                     @(VT100ScreenProgressWarningBase + 65),
                                     @(VT100ScreenProgressError) ];
    for (NSNumber *value in values) {
        PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
        session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 640, 400)];
        ProgressTestTab *tab = [[ProgressTestTab alloc] initWithSession:session parentWindow:nil];
        tab.testProgress = (VT100ScreenProgress)value.integerValue;
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:tab];
        tab.tabViewItem = item;
        [bar.tabView addTabViewItem:item];
    }
    bar.syncCount = 0;
    [bar refreshTabProgress];
    XCTAssertEqual(bar.syncCount, 1);
    XCTAssertEqualObjects([bar.cells valueForKey:@"progress"], values);
}

- (void)testTitlebarHostsTheSameContainerAndReturnsItToTheRoot {
    NSRect rect = NSMakeRect(0, 0, 640, 400);
    iTermRootTerminalView *root = [[iTermRootTerminalView alloc] initWithFrame:rect
                                                                        color:NSColor.windowBackgroundColor
                                                               tabBarDelegate:nil
                                                                     delegate:nil];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.contentView = root;
    iTermTabBarControlView *container = root.tabBarControl;
    XCTAssertTrue([container isKindOfClass:TerminalTabContainerView.class]);
    NSTitlebarAccessoryViewController *accessory = [[NSTitlebarAccessoryViewController alloc] init];
    accessory.view = [root borrowTabBarControl];
    [window addTitlebarAccessoryViewController:accessory];
    XCTAssertEqual(accessory.view, container);
    XCTAssertEqual(container.window, window);
    [window removeTitlebarAccessoryViewControllerAtIndex:0];
    [root returnTabBarControlView:container];
    XCTAssertTrue([container isDescendantOf:root]);
    XCTAssertEqual(container.tabView.delegate, container);
}

- (void)testPaneDropKeepsItsPositionWhenTheSourceTabDisappears {
    NSRect frame = NSMakeRect(0, 0, 600, 32);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    TerminalTabBarView *bar = [[TerminalTabBarView alloc] initWithFrame:frame];
    window.contentView = bar;
    bar.tabView = [[NSTabView alloc] initWithFrame:frame];
    bar.tabView.delegate = bar;
    DetachingPaneDelegate *delegate = [[DetachingPaneDelegate alloc] init];
    bar.delegate = delegate;
    for (NSUInteger i = 0; i < 3; i++) {
        [bar.tabView addTabViewItem:[[NSTabViewItem alloc] initWithIdentifier:nil]];
    }
    [bar update:NO];
    NSTabViewItem *second = bar.tabView.tabViewItems[1];
    NSTabViewItem *third = bar.tabView.tabViewItems[2];
    NSRect last = [(PSMTabBarCell *)bar.cells[2] frame];
    TabDragProbe *probe = [[TabDragProbe alloc] init];
    probe.draggingSource = window;
    probe.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [probe.draggingPasteboard setString:@"" forType:iTermMovePaneDragType];
    probe.draggingLocation = [bar convertPoint:NSMakePoint(NSMinX(last) + 1, NSMidY(last)) toView:nil];
    XCTAssertTrue([bar performDragOperation:(id<NSDraggingInfo>)probe]);
    XCTAssertEqualObjects(bar.tabView.tabViewItems, (@[second, delegate.replacement, third]));
    XCTAssertEqual(bar.tabView.selectedTabViewItem, delegate.replacement);
    [probe.draggingPasteboard releaseGlobally];
}

- (void)testDroppingPinnedSinglePaneAtFarEndKeepsItsTabInPinnedSection {
    Profile *profile = [[ProfileModel sharedInstance] defaultBookmark];
    PseudoTerminal *term = [[PseudoTerminal alloc] initWithSmartLayout:NO
                                                            windowType:WINDOW_TYPE_NORMAL
                                                       savedWindowType:WINDOW_TYPE_NORMAL
                                                            percentage:(iTermPercentage){0, 0}
                                                                screen:-1
                                                               profile:profile];
    for (int i = 0; i < 3; i++) {
        PTYSession *pane = [[PTYSession alloc] initSynthetic:NO];
        pane.profile = profile;
        [term setupSession:pane withSize:NULL];
        [term insertSession:pane atIndex:i];
    }
    PTYTab *pinned = term.tabs.firstObject;
    pinned.pinned = YES;
    TerminalTabBarView *bar = term.tabBarControl;
    [bar update:NO];
    MovePaneController *controller = [MovePaneController sharedInstance];
    [controller movePane:pinned.activeSession];
    TabDragProbe *probe = [[TabDragProbe alloc] init];
    probe.draggingSource = pinned.activeSession.view;
    probe.draggingLocation = [bar convertPoint:NSMakePoint(NSMaxX(bar.bounds), NSMaxY(bar.bounds)) toView:nil];
    probe.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [probe.draggingPasteboard setString:@"" forType:iTermMovePaneDragType];
    XCTAssertTrue([bar performDragOperation:(id<NSDraggingInfo>)probe]);
    XCTAssertEqualObjects(term.tabs.firstObject, pinned);
    XCTAssertTrue([bar isPinnedForTabViewItem:pinned.tabViewItem]);
    XCTAssertEqual(term.tabs.count, 3u);
    [probe.draggingPasteboard releaseGlobally];
    [controller exitMovePaneMode];
    [term.window close];
}

- (void)testDraggingUsesLocalItemIdentityAndRespectsPinnedBoundary {
    NSRect frame = NSMakeRect(0, 0, 600, 32);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    TrackingTabBar *bar = [[TrackingTabBar alloc] initWithFrame:frame];
    window.contentView = bar;
    bar.tabView = [[NSTabView alloc] initWithFrame:frame];
    bar.tabView.delegate = bar;
    for (NSString *label in @[@"Pinned", @"First", @"Second"]) {
        NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:nil];
        item.label = label;
        [bar.tabView addTabViewItem:item];
    }
    NSTabViewItem *pinned = bar.tabView.tabViewItems[0];
    NSTabViewItem *moved = bar.tabView.tabViewItems[2];
    [bar setIsPinned:YES forTabViewItem:pinned];
    [bar update:NO];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(300, 10)
                                   modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                                         context:nil eventNumber:0 clickCount:1 pressure:1];
    TerminalTabDrag *drag = TerminalTabDrag.shared;
    [drag beginFrom:bar cell:bar.cells[2] event:event];
    XCTAssertTrue(drag.isDragging);
    XCTAssertTrue(bar.probe.animatesToStartingPositionsOnCancelOrFail);
    XCTAssertEqual(drag.item, moved);
    bar.probe.draggingLocation = [bar convertPoint:NSMakePoint(1, 8) toView:nil];
    id<NSDraggingInfo> info = (id)bar.probe;
    bar.probe.draggingSource = window;
    XCTAssertEqual([bar draggingEntered:info], NSDragOperationNone);
    bar.probe.draggingSource = bar;
    XCTAssertEqual([bar draggingEntered:info], NSDragOperationMove);
    XCTAssertTrue([bar performDragOperation:info]);
    [drag endAt:NSZeroPoint operation:NSDragOperationMove];
    XCTAssertFalse(drag.isDragging);
    XCTAssertEqual(bar.tabView.tabViewItems[0], pinned);
    XCTAssertEqual(bar.tabView.tabViewItems[1], moved);
    XCTAssertEqual(bar.tabView.selectedTabViewItem, moved);
    [bar.probe.draggingPasteboard releaseGlobally];
}
- (void)testTabStyleChangeIsDeliveredOnceRegardlessOfSessionCount {
    NSNotificationName name = iTermPreferences.tabStyleDidChangeNotification;
    id original = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyTabStyle];
    const int current = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    const int other = current == TAB_STYLE_MINIMAL ? TAB_STYLE_COMPACT : TAB_STYLE_MINIMAL;
    NSMutableArray<PTYSession *> *sessions = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        [sessions addObject:[[PTYSession alloc] initSynthetic:YES]];
    }
    void (^drain)(void) = ^{
        XCTestExpectation *drained = [self expectationWithDescription:@"Queued defaults notifications"];
        dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
        [self waitForExpectations:@[drained] timeout:30];
    };
    drain();
    __block int deliveries = 0;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id observer = [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
        XCTAssertTrue(NSThread.isMainThread);
        deliveries++;
    }];
    @try {
        [iTermPreferences setInt:other forKey:kPreferenceKeyTabStyle];
        [iTermPreferences setInt:other forKey:kPreferenceKeyTabStyle];
        XCTAssertEqual(deliveries, 0);
        drain();
        XCTAssertEqual(deliveries, 1);
        XCTAssertEqual(sessions.count, 4u);
    } @finally {
        [center removeObserver:observer];
        [iTermPreferences setObject:original forKey:kPreferenceKeyTabStyle];
        drain();
    }
}

- (void)testCompactAndMinimalKeepTheSameTabItemsAcrossHorizontalAndVerticalLayouts {
    id previousStyle = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyTabStyle];
    id previousPosition = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyTabPosition];
    Profile *profile = [[ProfileModel sharedInstance] defaultBookmark];
    @try {
        for (NSNumber *style in @[ @(TAB_STYLE_MINIMAL), @(TAB_STYLE_COMPACT) ]) {
            [iTermPreferences setInt:style.intValue forKey:kPreferenceKeyTabStyle];
            for (NSNumber *position in @[ @(PSMTab_TopTab), @(PSMTab_BottomTab), @(PSMTab_LeftTab), @(PSMTab_RightTab) ]) {
                [iTermPreferences setInt:position.intValue forKey:kPreferenceKeyTabPosition];
                PseudoTerminal *term = [[PseudoTerminal alloc] initWithSmartLayout:NO
                                                                        windowType:WINDOW_TYPE_NORMAL
                                                                   savedWindowType:WINDOW_TYPE_NORMAL
                                                                        percentage:(iTermPercentage){0, 0}
                                                                            screen:-1
                                                                           profile:profile];
                @try {
                    for (int i = 0; i < 2; i++) {
                        PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
                        session.profile = profile;
                        [term setupSession:session withSize:NULL];
                        [term insertSession:session atIndex:i];
                    }
                    TerminalTabBarView *bar = term.tabBarControl;
                    [bar update:NO];
                    const BOOL vertical = position.intValue == PSMTab_LeftTab || position.intValue == PSMTab_RightTab;
                    id<PSMTabBarControlDelegate> delegate = term;
                    const BOOL attached = style.intValue != TAB_STYLE_COMPACT || position.intValue != PSMTab_TopTab;
                    XCTAssertEqualObjects([delegate tabView:bar valueOfOption:PSMTabBarControlOptionAttachedToTitleBar], @(attached));
                    XCTAssertEqual([delegate tabView:bar valueOfOption:PSMTabBarControlOptionPUAFontProvider], term);
                    XCTAssertNil([delegate tabView:bar valueOfOption:@"UnknownTabOption"]);
                    XCTAssertEqualObjects([delegate tabView:bar valueOfOption:PSMTabBarControlOptionTextColor],
                                          term.currentSession.minimalThemeTextColor);
                    XCTAssertTrue([(id<PTYWindow>)term.window isCompact]);
                    XCTAssertEqual([(id)bar.style isKindOfClass:PSMMinimalTabStyle.class], style.intValue == TAB_STYLE_MINIMAL);
                    XCTAssertEqual(bar.orientation, vertical ? PSMTabBarVerticalOrientation : PSMTabBarHorizontalOrientation);
                    XCTAssertEqual(bar.tabView, term.tabView);
                    XCTAssertEqual(bar.cells.count, 2u);
                    bar.smartTruncation = YES;
                    [bar.tabView tabViewItemAtIndex:0].label = @"⠂ project alpha";
                    [bar.tabView tabViewItemAtIndex:1].label = @"✳️ project bravo";
                    [bar update:NO];
                    for (PSMTabBarCell *cell in bar.cells) {
                        XCTAssertEqual(cell.style, bar.style);
                        XCTAssertNotNil(cell.cachedTitle);
                        XCTAssertEqual(cell.cachedTitle.inputs.truncationStyle, NSLineBreakByTruncatingHead);
                        XCTAssertEqual(cell.cachedTitle.inputs.orientation, bar.orientation);
                    }
                    bar.smartTruncation = NO;
                    [bar update:NO];
                    for (PSMTabBarCell *cell in bar.cells) {
                        XCTAssertEqual(cell.cachedTitle.inputs.truncationStyle, NSLineBreakByTruncatingTail);
                    }
                    for (PTYTab *tab in term.tabs) {
                        [term.tabView selectTabViewItem:tab.tabViewItem];
                        XCTAssertEqual(term.currentTab, tab);
                        XCTAssertEqual(term.currentSession, tab.activeSession);
                    }
                } @finally {
                    [term.window close];
                }
            }
        }
    } @finally {
        [iTermPreferences setObject:previousPosition forKey:kPreferenceKeyTabPosition];
        [iTermPreferences setObject:previousStyle forKey:kPreferenceKeyTabStyle];
    }
}

@end
