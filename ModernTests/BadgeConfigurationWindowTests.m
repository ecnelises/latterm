//
//  BadgeConfigurationWindowTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "ITAddressBookMgr.h"
#import "iTermBadgeConfigurationWindowController.h"

@interface iTermBadgeConfigurationWindowController (TestAccess)
- (IBAction)ok:(id)sender;
@end

@interface BadgeConfigurationWindowTests : XCTestCase
@end

@implementation BadgeConfigurationWindowTests

- (void)testBadgeConfigurationWindowLoadsProgrammatically {
    NSDictionary *profile = @{
        KEY_BADGE_MAX_WIDTH: @0.5,
        KEY_BADGE_MAX_HEIGHT: @0.25,
        KEY_BADGE_RIGHT_MARGIN: @12.0,
        KEY_BADGE_TOP_MARGIN: @8.0,
        KEY_BADGE_FONT: @"Helvetica"
    };
    iTermBadgeConfigurationWindowController *controller =
        [[iTermBadgeConfigurationWindowController alloc] initWithProfile:profile];
    NSWindow *window = controller.window;
    XCTAssertNotNil(window);
    XCTAssertEqualWithAccuracy(window.minSize.width, 480, 0.5);
    XCTAssertEqualWithAccuracy(window.minSize.height, 383, 0.5);

    NSDictionary *mutations = controller.profileMutations;
    XCTAssertEqualWithAccuracy([mutations[KEY_BADGE_MAX_WIDTH] doubleValue], 0.5, 0.001);
    XCTAssertEqualWithAccuracy([mutations[KEY_BADGE_MAX_HEIGHT] doubleValue], 0.25, 0.001);
    XCTAssertEqualWithAccuracy([mutations[KEY_BADGE_RIGHT_MARGIN] doubleValue], 12.0, 0.001);
    XCTAssertEqualWithAccuracy([mutations[KEY_BADGE_TOP_MARGIN] doubleValue], 8.0, 0.001);
    XCTAssertEqualObjects(mutations[KEY_BADGE_FONT], @"Helvetica");

    [controller ok:controller];
    XCTAssertTrue(controller.ok);
    [controller close];
}

@end
