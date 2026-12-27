//
//  TmuxFilteredPaneLayoutTests.m
//  ModernTests
//
//  With Find > Filter open on a tmux -CC pane, the tab shows a synthetic stand-in session in place
//  of the tmux pane. The stand-in is not a tmux client, so its own tmux pane id reads as 0. A
//  layout change from tmux used that id to decide which pane was active, so focus went to pane %0
//  instead of the filtered pane, and to decide whether the filtered pane was becoming a float.
//

#import <XCTest/XCTest.h>
#import <Cocoa/Cocoa.h>

#import "PTYSession.h"
#import "PTYSplitView.h"
#import "PTYTab.h"
#import "iTermArrangementKeys.h"
#import "SessionView.h"
#import "TaskNotifier.h"
#import "iTerm2SharedARC-Swift.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGateway.h"
#import "TmuxGatewayTestFakes.h"
#import "TmuxLayoutParser.h"

@interface PTYTab (TmuxFilteredPaneLayoutTesting)
- (void)setTmuxWindow:(int)window;
@end

@interface TmuxFilteredPaneLayoutTests : XCTestCase
@end

@implementation TmuxFilteredPaneLayoutTests {
    NSMutableArray<PTYSession *> *_tmuxSessions;
    TmuxFakeGatewayDelegate *_gatewayDelegate;
    TmuxRecordingGateway *_gateway;
    TmuxController *_controller;
}

- (void)setUp {
    [super setUp];
    _tmuxSessions = [NSMutableArray array];
}

- (void)tearDown {
    // -setTmuxPane: registers the session's task with the shared notifier.
    for (PTYSession *session in _tmuxSessions) {
        id<iTermTask> task = (id<iTermTask>)session.shell;
        if (task) {
            [[TaskNotifier sharedInstance] deregisterTask:task];
        }
    }
    _tmuxSessions = nil;
    if (_controller) {
        [[TmuxControllerRegistry sharedInstance] setController:nil forClient:_controller.clientName];
        _controller = nil;
    }
    [super tearDown];
}

- (PTYSession *)tmuxSessionForPane:(int)pane {
    PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
    session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
    [session setTmuxPane:pane];
    [_tmuxSessions addObject:session];
    XCTAssertTrue(session.isTmuxClient);
    return session;
}

- (PTYSession *)nativeSession {
    PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
    session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
    XCTAssertFalse(session.isTmuxClient);
    return session;
}

- (PTYSession *)standInForSession:(PTYSession *)live {
    PTYSession *standIn = [[PTYSession alloc] initSynthetic:YES];
    standIn.view = [[SessionView alloc] initWithFrame:live.view.frame];
    standIn.liveSession = live;
    return standIn;
}

#pragma mark - The pane a session stands for in a tmux layout

- (void)testTmuxSessionUsesItsOwnPane {
    PTYSession *pane2 = [self tmuxSessionForPane:2];
    XCTAssertEqual([PTYTab tmuxLayoutPaneForSession:pane2], 2);
}

- (void)testTmuxPaneZeroIsPaneZero {
    PTYSession *pane0 = [self tmuxSessionForPane:0];
    XCTAssertEqual([PTYTab tmuxLayoutPaneForSession:pane0], 0);
}

- (void)testStandInUsesItsLiveSessionsPane {
    PTYSession *pane2 = [self tmuxSessionForPane:2];
    PTYSession *standIn = [self standInForSession:pane2];
    XCTAssertEqual(standIn.tmuxPane, 0, @"the stand-in's own id reads as 0");
    XCTAssertEqual([PTYTab tmuxLayoutPaneForSession:standIn], 2);
}

- (void)testNativeSessionHasNoPane {
    PTYSession *native = [self nativeSession];
    XCTAssertEqual(native.tmuxPane, 0);
    XCTAssertEqual([PTYTab tmuxLayoutPaneForSession:native], -1);
}

- (void)testStandInForNativeSessionHasNoPane {
    PTYSession *native = [self nativeSession];
    PTYSession *standIn = [self standInForSession:native];
    XCTAssertEqual([PTYTab tmuxLayoutPaneForSession:standIn], -1);
}

- (void)testNilSessionHasNoPane {
    XCTAssertEqual([PTYTab tmuxLayoutPaneForSession:nil], -1);
}

#pragma mark - A layout change with a filtered pane

// Three side-by-side tmux panes %0 %1 %2 with a filter open on %2, which is active.
- (PTYTab *)tabWithFilteredPaneTwo:(PTYSession **)standInOut
                             panes:(NSArray<PTYSession *> **)panesOut {
    PTYSplitView *root = [[PTYSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 300)];
    root.vertical = YES;
    NSMapTable<SessionView *, PTYSession *> *map = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableArray<PTYSession *> *panes = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        PTYSession *session = [self tmuxSessionForPane:i];
        [root addSubview:session.view];
        [map setObject:session forKey:session.view];
        [panes addObject:session];
    }
    PTYTab *tab = [[PTYTab alloc] initWithRoot:root sessions:map];
    _gatewayDelegate = [[TmuxFakeGatewayDelegate alloc] init];
    _gateway = [[TmuxRecordingGateway alloc] initWithDelegate:_gatewayDelegate dcsID:@"dcs"];
    _controller = [[TmuxController alloc] initWithGateway:_gateway
                                               clientName:@"filtered-pane-layout-test"
                                                  profile:@{}
                                             profileModel:nil];
    // A tmux tab gets its controller when it is opened from a tmux layout.
    [tab setTmuxController:_controller];
    [tab setTmuxWindow:1];
    for (PTYSession *session in panes) {
        session.delegate = tab;
    }
    [tab setActiveSession:panes[2]];
    XCTAssertEqual(tab.activeSession, panes[2]);

    PTYSession *standIn = [[PTYSession alloc] initSynthetic:YES];
    standIn.view = [[SessionView alloc] initWithFrame:panes[2].view.frame];
    standIn.delegate = tab;
    XCTAssertTrue([tab installSyntheticSession:standIn replacing:panes[2]]);
    XCTAssertEqual(tab.activeSession, standIn);
    XCTAssertEqual(standIn.liveSession, panes[2]);

    *standInOut = standIn;
    *panesOut = panes;
    return tab;
}

- (NSMutableDictionary *)parseTreeForLayout:(NSString *)layout {
    NSMutableDictionary *tree = [[TmuxLayoutParser sharedInstance] parsedLayoutFromString:layout];
    XCTAssertNotNil(tree);
    return tree;
}

// tmux rearranges the same three panes (e.g. select-layout even-vertical).
- (void)testLayoutChangeKeepsFocusOnFilteredPane {
    PTYSession *standIn = nil;
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFilteredPaneTwo:&standIn panes:&panes];

    [tab setTmuxLayout:[self parseTreeForLayout:@"abcd,80x24,0,0[80x8,0,0,0,80x7,0,9,1,80x7,0,17,2]"]
         visibleLayout:nil tmuxController:_controller zoomed:@NO];

    XCTAssertEqual(tab.activeSession, standIn, @"focus must stay on the filtered pane, not jump to %%0");
    NSArray<PTYSession *> *tiled = tab.sessions;
    XCTAssertEqual(tiled.count, 3u);
    XCTAssertEqual(tiled[0], panes[0], @"pane %%0 keeps its slot");
    XCTAssertEqual(tiled[1], panes[1]);
    XCTAssertEqual(tiled[2], standIn, @"the stand-in stays in %%2's slot");
}

- (TmuxPaneLayout *)measureTree:(NSMutableDictionary *)tree filling:(NSSize)target {
    return [[TmuxPaneLayout alloc] initWithTree:tree
                                      cellSize:NSMakeSize(7.5, 16)
                              dividerThickness:1
                                       filling:target
                                       measure:^NSSize(int pane, NSSize grid) {
        return NSMakeSize(grid.width * 7.5, grid.height * 16 + (pane == 2 ? 20 : 0));
    }];
}

- (void)testNestedFramesUseLocalOriginsAndKeepPaneMetadata {
    NSMutableDictionary *tree = [self parseTreeForLayout:@"abcd,81x25,0,0{39x25,0,0,0,41x25,40,0[41x12,40,0,1,41x12,40,13,2]}"];
    NSMutableDictionary *leaf = [[TmuxLayoutParser sharedInstance] windowPane:2 inParseTree:tree];
    leaf[kLayoutDictHotkeyKey] = @{ @"key": @"test" };
    NSData *before = [NSPropertyListSerialization dataWithPropertyList:tree format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    TmuxPaneLayout *layout = [self measureTree:tree filling:NSZeroSize];
    XCTAssertTrue(NSEqualSizes(layout.size, NSMakeSize(601, 405)));
    NSMutableArray *order = [NSMutableArray array];
    NSDictionary *arrangement = [layout arrangementWithActivePane:2 session:^NSDictionary *(NSDictionary *raw) {
        [order addObject:raw[kLayoutDictWindowPaneKey]];
        return raw;
    }];
    XCTAssertEqualObjects(order, (@[ @0, @1, @2 ]));
    NSDictionary *root = arrangement[TAB_ARRANGEMENT_ROOT];
    NSDictionary *column = root[SUBVIEWS][1];
    NSDictionary *bottom = column[SUBVIEWS][1];
    XCTAssertEqualObjects(column[TAB_ARRANGEMENT_SPLITTER_FRAME][TAB_X], @293.5);
    XCTAssertEqualObjects(bottom[TAB_ARRANGEMENT_SESSIONVIEW_FRAME][TAB_X], @0);
    XCTAssertEqualObjects(bottom[TAB_ARRANGEMENT_SESSIONVIEW_FRAME][TAB_Y], @193);
    XCTAssertEqualObjects(bottom[TAB_ARRANGEMENT_IS_ACTIVE], @YES);
    XCTAssertNil(column[SUBVIEWS][0][TAB_ARRANGEMENT_IS_ACTIVE]);
    XCTAssertEqualObjects(bottom[TAB_ARRANGEMENT_SESSION][kLayoutDictHotkeyKey], leaf[kLayoutDictHotkeyKey]);
    XCTAssertEqualObjects(tree, [NSPropertyListSerialization propertyListWithData:before options:0 format:nil error:nil]);
}

- (void)testGrowthIsBoundedPerCellAndDoesNotAccumulate {
    NSMutableDictionary *tree = [self parseTreeForLayout:@"abcd,81x24,0,0{40x24,0,0,0,40x24,41,0,1}"];
    TmuxPaneLayout *layout = [self measureTree:tree filling:NSMakeSize(611, 900)];
    XCTAssertTrue(NSEqualSizes(layout.size, NSMakeSize(611, 400)));
    NSDictionary *arrangement = [layout arrangementWithActivePane:0 session:^NSDictionary *(NSDictionary *raw) {
        return raw;
    }];
    NSArray *children = arrangement[TAB_ARRANGEMENT_ROOT][SUBVIEWS];
    XCTAssertEqualObjects(children[0][TAB_ARRANGEMENT_SESSIONVIEW_FRAME][TAB_WIDTH], @307.5);
    XCTAssertEqualObjects(children[1][TAB_ARRANGEMENT_SESSIONVIEW_FRAME][TAB_WIDTH], @302.5);
    XCTAssertEqualObjects(children[1][TAB_ARRANGEMENT_SESSIONVIEW_FRAME][TAB_X], @308.5);
    XCTAssertTrue(NSEqualSizes([self measureTree:tree filling:NSMakeSize(1, 1)].size, NSMakeSize(601, 384)));
    XCTAssertTrue(NSEqualSizes([self measureTree:tree filling:NSMakeSize(900, 1)].size, NSMakeSize(616, 384)));
}

- (void)testBareLeafAndBorderAdjustedHeight {
    TmuxLayoutParser *parser = [TmuxLayoutParser sharedInstance];
    NSMutableDictionary *tree = [self parseTreeForLayout:@"abcd,80x24,0,0,0"];
    [parser parseTree:tree adjustedForPaneBorderStatus:iTermTmuxPaneBorderStatusTop];
    TmuxPaneLayout *layout = [self measureTree:[parser windowPane:0 inParseTree:tree] filling:NSZeroSize];
    XCTAssertTrue(NSEqualSizes(layout.size, NSMakeSize(600, 368)));
    NSDictionary *arrangement = [layout arrangementWithActivePane:0 session:^NSDictionary *(NSDictionary *raw) {
        return raw;
    }];
    XCTAssertEqualObjects(arrangement[TAB_ARRANGEMENT_ROOT][SPLITTER_IS_VERTICAL], @YES);
    XCTAssertEqualObjects(arrangement[TAB_ARRANGEMENT_ROOT][SUBVIEWS][0][TAB_ARRANGEMENT_IS_ACTIVE], @YES);
}

- (void)testCustomDividersApplyOnBothAxes {
    NSMutableDictionary *tree = [self parseTreeForLayout:@"abcd,81x25,0,0{39x25,0,0,0,41x25,40,0[41x12,40,0,1,41x12,40,13,2]}"];
    TmuxPaneLayout *layout = [[TmuxPaneLayout alloc] initWithTree:tree
                                                       cellSize:NSMakeSize(1, 1)
                                               dividerThickness:2.5
                                                        filling:NSZeroSize
                                                        measure:^NSSize(int pane, NSSize grid) {
        return grid;
    }];
    XCTAssertTrue(NSEqualSizes(layout.size, NSMakeSize(82.5, 26.5)));
}

- (void)testZoomReloadAndRestoreWithPaneBorder {
    PTYSession *standIn = nil;
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFilteredPaneTwo:&standIn panes:&panes];
    [tab setActiveSession:panes[1]];
    NSMutableDictionary *tree = [self parseTreeForLayout:@"abcd,92x20,0,0{30x20,0,0,0,30x20,31,0,1,30x20,62,0,2}"];
    [_controller setPaneBorderStatus:iTermTmuxPaneBorderStatusTop forWindow:1];
    [[TmuxLayoutParser sharedInstance] parseTree:tree adjustedForPaneBorderStatus:iTermTmuxPaneBorderStatusTop];
    [tab setTmuxLayout:tree visibleLayout:nil tmuxController:_controller zoomed:@YES];
    XCTAssertTrue(tab.isMaximized);
    XCTAssertEqual(tab.rootView.subviews.count, 1u);
    XCTAssertEqual(panes[1].savedGridSize.width, 92);
    XCTAssertEqual(panes[1].savedGridSize.height, 19);
    [tab reloadTmuxLayout];
    XCTAssertTrue(tab.isMaximized);
    XCTAssertEqual(panes[1].savedGridSize.height, 19);
    [tab setTmuxLayout:tree visibleLayout:nil tmuxController:_controller zoomed:@NO];
    XCTAssertFalse(tab.isMaximized);
    XCTAssertEqualObjects(tab.sessions, (@[panes[0], panes[1], standIn]));
    XCTAssertEqual(panes[1].savedGridSize.width, 30);
    XCTAssertEqual(panes[1].savedGridSize.height, 19);
}

- (void)testInvalidLayoutsDoNotDisplacePanes {
    PTYSession *standIn = nil;
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFilteredPaneTwo:&standIn panes:&panes];
    NSView *root = tab.rootView;
    NSMutableDictionary *duplicate = [self parseTreeForLayout:@"abcd,81x24,0,0{40x24,0,0,0,40x24,41,0,0}"];
    XCTAssertNil([self measureTree:duplicate filling:NSZeroSize]);
    [tab setTmuxLayout:duplicate visibleLayout:nil tmuxController:_controller zoomed:@NO];
    XCTAssertEqual(tab.rootView, root);
    XCTAssertEqual(tab.activeSession, standIn);
    XCTAssertEqualObjects(tab.sessions, (@[panes[0], panes[1], standIn]));
}

- (void)testResizeValidatesLastPaneBeforeTouchingEarlierPanes {
    PTYSession *standIn = nil;
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFilteredPaneTwo:&standIn panes:&panes];
    NSRect original = panes[0].view.frame;
    NSMutableDictionary *tree = [self parseTreeForLayout:@"abcd,92x20,0,0{30x20,0,0,0,30x20,31,0,1,30x20,62,0,3}"];
    TmuxPaneLayout *layout = [self measureTree:tree filling:NSZeroSize];
    XCTAssertNotNil(layout);
    XCTAssertNil([layout resizePlanForRoot:tab.rootView tab:tab]);
    XCTAssertTrue(NSEqualRects(original, panes[0].view.frame));
    tree = [self parseTreeForLayout:@"abcd,92x20,0,0{30x20,0,0,0,30x20,31,0,1,30x20,62,0,2}"];
    layout = [self measureTree:tree filling:NSZeroSize];
    TmuxPaneResizePlan *plan = [layout resizePlanForRoot:tab.rootView tab:tab];
    XCTAssertNotNil(plan);
    [plan apply];
    XCTAssertEqual(tab.activeSession, standIn);
    XCTAssertEqual(NSMinX(standIn.view.frame), 452);
    XCTAssertEqual(NSHeight(standIn.view.frame), 340);
    XCTAssertEqual(NSWidth(panes[0].view.frame), 225);
}

@end
