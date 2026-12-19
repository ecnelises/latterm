//
//  PasswordManagerWindowTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "iTermPasswordManagerWindowController.h"

@interface TestPasswordManagerWindowController : iTermPasswordManagerWindowController
@end

@implementation TestPasswordManagerWindowController

- (void)authenticate {
    // Avoid interactive TouchID/Keychain prompts in unit tests.
}

- (void)reloadAccounts:(void (^)(void))completion {
    if (completion) {
        completion();
    }
}

@end

@interface PasswordManagerWindowTests : XCTestCase
@end

@implementation PasswordManagerWindowTests

- (void)testBuildsPanelAndSheetsProgrammatically {
    TestPasswordManagerWindowController *wc = [[TestPasswordManagerWindowController alloc] init];
    NSWindow *window = wc.window;
    XCTAssertTrue([window isKindOfClass:[iTermPasswordManagerPanel class]]);
    XCTAssertEqualObjects(window.title, @"Password Manager");
    XCTAssertEqualWithAccuracy(window.minSize.width, 860, 0.5);
    XCTAssertEqualWithAccuracy(window.minSize.height, 360, 0.5);

    NSTextField *searchField = [wc valueForKey:@"_searchField"];
    XCTAssertNotNil(searchField);
    XCTAssertEqual(window.initialFirstResponder, searchField);

    NSTableView *tableView = [wc valueForKey:@"_tableView"];
    XCTAssertNotNil(tableView);
    XCTAssertEqual(tableView.tableColumns.count, 3U);
    XCTAssertEqual(tableView.menu.itemArray.count, 7U);

    NSPopUpButton *settingsButton = [wc valueForKey:@"_settingsButton"];
    XCTAssertNotNil(settingsButton);
    XCTAssertTrue(settingsButton.pullsDown);
    XCTAssertGreaterThanOrEqual(settingsButton.menu.itemArray.count, 18);
    XCTAssertNotNil([wc valueForKey:@"_probeMenuItem"]);
    XCTAssertNotNil([wc valueForKey:@"_sendReturnMenuItem"]);
    XCTAssertNotNil([wc valueForKey:@"_separatorMenuItem"]);
#if ITERM_DEBUG
    XCTAssertGreaterThanOrEqual(settingsButton.menu.itemArray.count, 19);
    XCTAssertNotNil([settingsButton.menu itemWithTitle:@"Test Adapter (Dev)"]);
#endif

    NSView *scrim = [wc valueForKey:@"_scrim"];
    XCTAssertNotNil(scrim);
    XCTAssertEqualWithAccuracy(scrim.alphaValue, 0.0, 0.001);
    XCTAssertNotNil([wc valueForKey:@"_progressIndicator"]);

    NSPanel *newAccountPanel = [wc valueForKey:@"_newAccountPanel"];
    XCTAssertNotNil(newAccountPanel);
    XCTAssertEqualObjects(newAccountPanel.title, @"New Account");
    NSTextField *newPassword = [wc valueForKey:@"_newPassword"];
    NSSecureTextField *newAccountPassword = [wc valueForKey:@"_newAccountPassword"];
    XCTAssertNotNil(newPassword);
    XCTAssertEqual(newPassword, newAccountPassword);
    XCTAssertNotNil([wc valueForKey:@"_newAccount"]);
    XCTAssertNotNil([wc valueForKey:@"_newUserName"]);
    XCTAssertNotNil([wc valueForKey:@"_newAccountOkButton"]);

    NSButton *defaultButton = [wc valueForKey:@"_defaultButton"];
    NSButton *secondaryButton = [wc valueForKey:@"_secondaryButton"];
    wc.sendUserByDefault = YES;
    XCTAssertEqualObjects(defaultButton.title, @"Enter User Name");
    XCTAssertTrue(secondaryButton.hidden);

    wc.sendUserByDefault = NO;
    XCTAssertEqualObjects(defaultButton.title, @"Enter Password");
    XCTAssertFalse(secondaryButton.hidden);
}

@end
