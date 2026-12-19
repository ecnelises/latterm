//
//  TriggerPanelWindowTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "TriggerController.h"

@interface TriggerPanelWindowTests : XCTestCase
@end

@implementation TriggerPanelWindowTests

- (void)testTriggersPanelLoadsProgrammatically {
    TriggerController *controller = [[TriggerController alloc] init];
    NSWindow *window = controller.window;
    XCTAssertNotNil(window);
    XCTAssertTrue([window isKindOfClass:[NSPanel class]]);
    XCTAssertEqualObjects(window.accessibilityIdentifier, @"triggersPanel");
    XCTAssertEqualWithAccuracy(window.minSize.width, 804, 0.5);
    XCTAssertEqualWithAccuracy(window.minSize.height, 356, 0.5);
    XCTAssertEqualObjects(window.title, NSLocalizedString(@"Triggers", @"Triggers panel title"));

    NSTableView *tableView = [controller valueForKey:@"_tableView"];
    XCTAssertNotNil(tableView);
    XCTAssertEqual(tableView.tableColumns.count, 1U);
    XCTAssertGreaterThan(tableView.registeredDraggedTypes.count, 0U);

    NSButton *removeButton = [controller valueForKey:@"_removeTriggerButton"];
    XCTAssertNotNil(removeButton);
    XCTAssertFalse(removeButton.enabled);
    XCTAssertNotNil([controller valueForKey:@"_detailViewContainer"]);
    XCTAssertNotNil([controller valueForKey:@"_noTriggerSelected"]);
    [controller close];
}

@end
