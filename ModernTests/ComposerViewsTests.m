//
//  ComposerViewsTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "iTermMinimalComposerViewController.h"
#import "iTermStatusBarLargeComposerViewController.h"
#import "iTermsStatusBarComposerViewController.h"
#import "iTerm2SharedARC-Swift.h"

@interface FakeStatusBarComposerDelegate : NSObject<iTermsStatusBarComposerViewControllerDelegate>
@property (nonatomic, copy) NSArray<NSString *> *suggestions;
@property (nonatomic, copy) NSString *lastSentCommand;
@property (nonatomic) NSInteger revealCount;
@property (nonatomic) NSInteger endEditingCount;
@end

@implementation FakeStatusBarComposerDelegate

- (void)statusBarComposer:(iTermsStatusBarComposerViewController *)composer
              sendCommand:(NSString *)command {
    self.lastSentCommand = command;
}

- (NSArray<NSString *> *)statusBarComposerSuggestions:(iTermsStatusBarComposerViewController *)composer {
    return self.suggestions ?: @[];
}

- (NSFont *)statusBarComposerFont:(iTermsStatusBarComposerViewController *)composer {
    return [NSFont systemFontOfSize:12];
}

- (BOOL)statusBarComposerShouldForceDarkAppearance:(iTermsStatusBarComposerViewController *)composer {
    return NO;
}

- (void)statusBarComposerDidEndEditing:(iTermsStatusBarComposerViewController *)composer {
    self.endEditingCount += 1;
}

- (void)statusBarComposerRevealComposer:(iTermsStatusBarComposerViewController *)composer {
    self.revealCount += 1;
}

@end

@interface FakeMinimalComposerDelegate : NSObject<iTermMinimalComposerViewControllerDelegate>
@property (nonatomic) NSInteger dismissCount;
@property (nonatomic, copy) NSString *lastSentCommand;
@end

@implementation FakeMinimalComposerDelegate

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
            sendCommand:(NSString *)command
             addNewline:(BOOL)addNewlin
                dismiss:(BOOL)dismiss {
    self.lastSentCommand = command;
    if (dismiss) {
        self.dismissCount += 1;
    }
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
         enqueueCommand:(NSString *)command
                dismiss:(BOOL)dismiss {
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
            sendControl:(NSString *)control {
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
    sendToAdvancedPaste:(NSString *)content {
}

- (NSRect)minimalComposer:(iTermMinimalComposerViewController *)composer
           frameForHeight:(CGFloat)desiredHeight {
    return NSMakeRect(0, 0, 400, desiredHeight);
}

- (CGFloat)minimalComposerMaximumHeight:(iTermMinimalComposerViewController *)composer {
    return 400;
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
       frameDidChangeTo:(NSRect)newFrame {
}

- (CGFloat)minimalComposerLineHeight:(iTermMinimalComposerViewController *)composer {
    return 16;
}

- (void)minimalComposerOpenHistory:(iTermMinimalComposerViewController *)composer
                            prefix:(NSString *)prefix
                         forSearch:(BOOL)forSearch {
}

- (void)minimalComposerShowCompletions:(NSArray<NSString *> *)completions {
}

- (BOOL)minimalComposer:(iTermMinimalComposerViewController *)composer wantsKeyEquivalent:(NSEvent *)event {
    return NO;
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer performFindPanelAction:(id)sender {
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
 desiredHeightDidChange:(CGFloat)desiredHeight {
}

- (void)minimalComposerAutoComposerTextDidChange:(iTermMinimalComposerViewController *)composer {
}

- (void)minimalComposerClear:(iTermMinimalComposerViewController *)composer {
}

- (id<iTermSyntaxHighlighting>)minimalComposer:(iTermMinimalComposerViewController *)composer
          syntaxHighlighterForAttributedString:(NSMutableAttributedString *)attributedString {
    return nil;
}

- (void)minimalComposerDidBecomeFirstResponder:(iTermMinimalComposerViewController *)composer {
}

- (BOOL)minimalComposerShouldFetchSuggestions:(iTermMinimalComposerViewController *)composer
                                      forHost:(id<VT100RemoteHostReading>)remoteHost
                               tmuxController:(TmuxController *)tmuxController {
    return NO;
}

- (void)minimalComposer:(iTermMinimalComposerViewController *)composer
       fetchSuggestions:(iTermSuggestionRequest *)request
          byUserRequest:(BOOL)byUserRequest {
}

- (BOOL)minimalComposerHandleKeyDown:(NSEvent *)event {
    return NO;
}

- (NSResponder *)minimalComposerNextResponder {
    return nil;
}

- (BOOL)minimalComposerShouldForwardCopy:(iTermMinimalComposerViewController *)composer {
    return YES;
}

- (void)minimalComposerForwardMenuItem:(NSMenuItem *)menuItem {
}

- (NSString * _Nullable)minimalComposer:(iTermMinimalComposerViewController *)composer
             valueOfEnvironmentVariable:(NSString *)name {
    return nil;
}

- (void)minimalComposerPreferredOffsetFromTopDidChange:(iTermMinimalComposerViewController *)composer {
}

@end

@interface ComposerViewsTests : XCTestCase
@end

@implementation ComposerViewsTests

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

- (NSButton *)findButtonInView:(NSView *)view {
    if ([view isKindOfClass:[NSButton class]]) {
        return (NSButton *)view;
    }
    for (NSView *subview in view.subviews) {
        NSButton *found = [self findButtonInView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (void)testStatusBarComposerViewControllerLoadsProgrammatically {
    iTermsStatusBarComposerViewController *vc = [[iTermsStatusBarComposerViewController alloc] init];
    FakeStatusBarComposerDelegate *delegate = [[FakeStatusBarComposerDelegate alloc] init];
    delegate.suggestions = @[@"ls -la", @"git status"];

    NSView *view = vc.view;
    XCTAssertNotNil(view);

    vc.delegate = delegate;
    NSComboBox *comboBox = [self findComboBoxInView:view];
    XCTAssertNotNil(comboBox);
    XCTAssertEqual(comboBox.numberOfItems, 2);
    XCTAssertEqualObjects([comboBox itemObjectValueAtIndex:0], @"ls -la");
    XCTAssertEqualObjects([comboBox itemObjectValueAtIndex:1], @"git status");

    vc.stringValue = @"echo hi";
    XCTAssertEqualObjects(vc.stringValue, @"echo hi");

    NSButton *expandButton = [self findButtonInView:view];
    XCTAssertNotNil(expandButton);
    [expandButton performClick:nil];
    XCTAssertEqual(delegate.revealCount, 1);
}

- (void)testLargeComposerViewControllerLoadsAndTogglesAccessories {
    iTermStatusBarLargeComposerViewController *vc = [[iTermStatusBarLargeComposerViewController alloc] init];
    NSView *view = vc.view;
    XCTAssertNotNil(view);
    XCTAssertNotNil(vc.textView);
    XCTAssertEqualObjects(vc.textView.font.familyName, @"Menlo");
    XCTAssertEqualWithAccuracy(vc.textView.font.pointSize, 11.0, 0.01);

    NSScrollView *scrollView = vc.textView.enclosingScrollView;
    XCTAssertNotNil(scrollView);
    XCTAssertFalse(vc.textView.autoMode);

    NSRect defaultScrollFrame = scrollView.frame;
    vc.hideAccessories = YES;
    XCTAssertTrue(vc.textView.autoMode);
    XCTAssertTrue(NSEqualRects(scrollView.frame, view.bounds));

    vc.hideAccessories = NO;
    XCTAssertFalse(vc.textView.autoMode);
    XCTAssertEqualWithAccuracy(scrollView.frame.origin.x, defaultScrollFrame.origin.x, 0.01);
    XCTAssertEqualWithAccuracy(scrollView.frame.origin.y, defaultScrollFrame.origin.y, 0.01);

    // Verify iTermComposerView forwards menu validation to its text view.
    NSMenuItem *copyItem = [[NSMenuItem alloc] initWithTitle:@"Copy"
                                                      action:@selector(copy:)
                                               keyEquivalent:@""];
    XCTAssertNoThrow([(id<NSMenuItemValidation>)view validateMenuItem:copyItem]);
}

- (void)testMinimalComposerViewControllerLoadsAndTogglesModes {
    iTermMinimalComposerViewController *vc = [[iTermMinimalComposerViewController alloc] init];
    FakeMinimalComposerDelegate *delegate = [[FakeMinimalComposerDelegate alloc] init];
    vc.delegate = delegate;

    NSView *view = vc.view;
    XCTAssertNotNil(view);
    XCTAssertEqual(view.subviews.count, 5U);
    XCTAssertTrue([view.subviews.lastObject isKindOfClass:[NSButton class]]);

    [vc setString:@"pwd" includingPrefix:NO];
    XCTAssertEqualObjects(vc.stringValue, @"pwd");

    // Auto composer hides drag handles (removing them from superview), close button, and visual effect view.
    vc.isAutoComposer = YES;
    XCTAssertEqual(view.subviews.count, 3U);
    NSButton *closeButton = (NSButton *)view.subviews.lastObject;
    XCTAssertTrue(closeButton.hidden);

    // Returning to manual mode re-inserts both drag handles prior to the close button.
    vc.isAutoComposer = NO;
    XCTAssertEqual(view.subviews.count, 5U);
    XCTAssertTrue([view.subviews.lastObject isKindOfClass:[NSButton class]]);
    XCTAssertFalse(((NSButton *)view.subviews.lastObject).hidden);

    vc.isSeparatorVisible = YES;
    vc.separatorColor = [NSColor redColor];
    XCTAssertTrue(vc.isSeparatorVisible);
    XCTAssertEqualObjects(vc.separatorColor, [NSColor redColor]);

    [(NSButton *)view.subviews.lastObject performClick:nil];
    XCTAssertEqual(delegate.dismissCount, 1);
}

@end
