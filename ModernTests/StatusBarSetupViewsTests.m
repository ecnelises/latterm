//
//  StatusBarSetupViewsTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "iTermFocusablePanel.h"
#import "iTermStatusBarSetupCollectionViewItem.h"
#import "iTermStatusBarSetupConfigureComponentWindowController.h"

@interface StatusBarSetupViewsTests : XCTestCase
@end

@implementation StatusBarSetupViewsTests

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

- (void)testCollectionViewItemLoadsSizesAndTogglesSelection {
    iTermStatusBarSetupCollectionViewItem *item = [[iTermStatusBarSetupCollectionViewItem alloc] init];
    NSView *view = item.view;
    XCTAssertNotNil(view);
    XCTAssertNotNil(item.textField);

    item.textField.stringValue = @"Clock";
    item.detailText = @"Shows the current time";
    item.hideDetail = NO;
    [item sizeToFit];
    const CGFloat heightWithDetail = view.frame.size.height;

    item.hideDetail = YES;
    [item sizeToFit];
    const CGFloat heightWithoutDetail = view.frame.size.height;
    XCTAssertLessThan(heightWithoutDetail, heightWithDetail);

    NSVisualEffectView *selectionView = [self findVisualEffectViewInView:view];
    XCTAssertNotNil(selectionView);
    XCTAssertTrue(selectionView.hidden);

    item.selected = YES;
    XCTAssertFalse(selectionView.hidden);

    item.selected = NO;
    XCTAssertTrue(selectionView.hidden);
}

- (void)testConfigureComponentWindowControllerLoadsAndEmbedsKnobsVC {
    iTermStatusBarSetupConfigureComponentWindowController *wc =
        [[iTermStatusBarSetupConfigureComponentWindowController alloc] init];
    XCTAssertTrue([wc.window isKindOfClass:[iTermFocusablePanel class]]);

    NSViewController *knobsVC = [[NSViewController alloc] init];
    knobsVC.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 520, 220)];
    [wc setKnobsViewController:knobsVC];

    XCTAssertNotNil(knobsVC.view.superview);
    const NSSize contentSize = wc.window.contentView.bounds.size;
    XCTAssertGreaterThanOrEqual(contentSize.width, 560.0);
    XCTAssertEqualWithAccuracy(contentSize.height, 220.0 + 84.0, 0.5);

    iTermStatusBarSetupConfigureComponentWindowController *wcFromNibName =
        [[iTermStatusBarSetupConfigureComponentWindowController alloc] initWithWindowNibName:@"iTermStatusBarSetupConfigureComponentWindowController"];
    XCTAssertTrue([wcFromNibName.window isKindOfClass:[iTermFocusablePanel class]]);
}

@end
