//
//  ProfileSheetControllersTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "BulkCopyProfilePreferencesWindowController.h"
#import "ProfileListView.h"

@interface ProfileSheetControllersTests : XCTestCase
@end

@implementation ProfileSheetControllersTests

- (NSButton *)findButtonWithTitle:(NSString *)title inView:(NSView *)view {
    if ([view isKindOfClass:[NSButton class]] && [((NSButton *)view).title isEqualToString:title]) {
        return (NSButton *)view;
    }
    for (NSView *subview in view.subviews) {
        NSButton *found = [self findButtonWithTitle:title inView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (ProfileListView *)findProfileListViewInView:(NSView *)view {
    if ([view isKindOfClass:[ProfileListView class]]) {
        return (ProfileListView *)view;
    }
    for (NSView *subview in view.subviews) {
        ProfileListView *found = [self findProfileListViewInView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (void)testBulkCopyWindowControllerLoadsAndPacksVisibleCheckboxes {
    BulkCopyProfilePreferencesWindowController *wc =
        [[BulkCopyProfilePreferencesWindowController alloc] initWithIdentifiers:@[
            iTermBulkCopyIdentifierColors,
            iTermBulkCopyIdentifierSession
        ]];
    XCTAssertTrue([wc.window isKindOfClass:[NSPanel class]]);
    NSView *contentView = wc.window.contentView;

    NSButton *colors = [self findButtonWithTitle:NSLocalizedString(@"Colors", @"Profile settings section") inView:contentView];
    NSButton *text = [self findButtonWithTitle:NSLocalizedString(@"Text", @"Profile settings section") inView:contentView];
    NSButton *session = [self findButtonWithTitle:NSLocalizedString(@"Session", @"Profile settings section") inView:contentView];
    NSButton *advanced = [self findButtonWithTitle:NSLocalizedString(@"Advanced", @"Profile settings section") inView:contentView];
    XCTAssertNotNil(colors);
    XCTAssertNotNil(text);
    XCTAssertNotNil(session);
    XCTAssertNotNil(advanced);

    XCTAssertFalse(colors.hidden);
    XCTAssertTrue(text.hidden);
    XCTAssertFalse(session.hidden);
    XCTAssertTrue(advanced.hidden);

    // Session is originally far right (x=439), and should be packed leftward next to Colors.
    XCTAssertLessThan(session.frame.origin.x, 200.0);
    XCTAssertGreaterThan(session.frame.origin.x, colors.frame.origin.x);

    XCTAssertNotNil([self findProfileListViewInView:contentView]);

    NSButton *copyButton = [self findButtonWithTitle:NSLocalizedString(@"Copy", @"Button title") inView:contentView];
    NSButton *cancelButton = [self findButtonWithTitle:NSLocalizedString(@"Cancel", @"Button title") inView:contentView];
    XCTAssertEqual(copyButton.action, @selector(performBulkCopy:));
    XCTAssertEqual(cancelButton.action, @selector(cancelBulkCopy:));
}

@end
