//
//  ProfileSheetControllersTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "AdvancedWorkingDirectoryWindowController.h"
#import "BulkCopyProfilePreferencesWindowController.h"
#import "ITAddressBookMgr.h"
#import "ProfileListView.h"
#import "iTermProfilePreferences.h"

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

- (NSArray<NSMatrix *> *)findMatricesInView:(NSView *)view {
    NSMutableArray<NSMatrix *> *result = [NSMutableArray array];
    if ([view isKindOfClass:[NSMatrix class]]) {
        [result addObject:(NSMatrix *)view];
    }
    for (NSView *subview in view.subviews) {
        [result addObjectsFromArray:[self findMatricesInView:subview]];
    }
    return result;
}

- (NSArray<NSTextField *> *)findEditableTextFieldsInView:(NSView *)view {
    NSMutableArray<NSTextField *> *result = [NSMutableArray array];
    if ([view isKindOfClass:[NSTextField class]] && ((NSTextField *)view).isEditable) {
        [result addObject:(NSTextField *)view];
    }
    for (NSView *subview in view.subviews) {
        [result addObjectsFromArray:[self findEditableTextFieldsInView:subview]];
    }
    return result;
}

- (void)testAdvancedWorkingDirectoryWindowControllerLoadsAndUpdatesProfile {
    AdvancedWorkingDirectoryWindowController *wc = [[AdvancedWorkingDirectoryWindowController alloc] init];
    XCTAssertTrue([wc.window isKindOfClass:[NSPanel class]]);

    NSDictionary *initial = @{
        KEY_AWDS_WIN_OPTION: kProfilePreferenceInitialDirectoryHomeValue,
        KEY_AWDS_WIN_DIRECTORY: @"/win",
        KEY_AWDS_TAB_OPTION: kProfilePreferenceInitialDirectoryRecycleValue,
        KEY_AWDS_TAB_DIRECTORY: @"/tab",
        KEY_AWDS_PANE_OPTION: kProfilePreferenceInitialDirectoryCustomValue,
        KEY_AWDS_PANE_DIRECTORY: @"/pane",
    };
    wc.profile = initial;

    NSArray<NSMatrix *> *matrices = [self findMatricesInView:wc.window.contentView];
    NSArray<NSTextField *> *fields = [self findEditableTextFieldsInView:wc.window.contentView];
    XCTAssertEqual(matrices.count, 3U);
    XCTAssertEqual(fields.count, 3U);

    // Order in content view: window, tab, pane.
    XCTAssertEqual(matrices[0].selectedTag, 1);  // Home
    XCTAssertEqual(matrices[1].selectedTag, 2);  // Recycle
    XCTAssertEqual(matrices[2].selectedTag, 0);  // Custom
    XCTAssertEqualObjects(fields[0].stringValue, @"/win");
    XCTAssertEqualObjects(fields[1].stringValue, @"/tab");
    XCTAssertEqualObjects(fields[2].stringValue, @"/pane");

    [matrices[0] selectCellWithTag:0];  // Custom
    fields[0].stringValue = @"/new-win";
    NSButton *okButton = [self findButtonWithTitle:NSLocalizedString(@"OK", @"Button title") inView:wc.window.contentView];
    XCTAssertNotNil(okButton);
    XCTAssertEqual(okButton.action, @selector(ok:));
    [okButton performClick:nil];

    XCTAssertEqualObjects(wc.profile[KEY_AWDS_WIN_OPTION], kProfilePreferenceInitialDirectoryCustomValue);
    XCTAssertEqualObjects(wc.profile[KEY_AWDS_WIN_DIRECTORY], @"/new-win");
    XCTAssertEqualObjects(wc.profile[KEY_AWDS_TAB_OPTION], kProfilePreferenceInitialDirectoryRecycleValue);
    XCTAssertEqualObjects(wc.profile[KEY_AWDS_TAB_DIRECTORY], @"/tab");
    XCTAssertEqualObjects(wc.profile[KEY_AWDS_PANE_OPTION], kProfilePreferenceInitialDirectoryCustomValue);
    XCTAssertEqualObjects(wc.profile[KEY_AWDS_PANE_DIRECTORY], @"/pane");
}

@end
