//
//  PasteSpecialViewsTests.m
//  ModernTests
//

#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>

#import "iTermPasteSpecialViewController.h"
#import "iTermPasteSpecialWindowController.h"

@interface iTermPasteSpecialViewController (TestAccess)
- (IBAction)settingChanged:(id)sender;
@end

@interface iTermPasteSpecialWindowController (TestAccess)
- (instancetype)initWithChunkSize:(NSInteger)chunkSize
               delayBetweenChunks:(NSTimeInterval)delayBetweenChunks
                bracketingEnabled:(BOOL)bracketingEnabled
                 canWaitForPrompt:(BOOL)canWaitForPrompt
                  isAtShellPrompt:(BOOL)isAtShellPrompt
               forceEscapeSymbols:(BOOL)forceEscapeSymbols
                            shell:(NSString *)shell
                         encoding:(NSStringEncoding)encoding;
- (IBAction)ok:(id)sender;
- (IBAction)cancel:(id)sender;
- (BOOL)shouldPaste;
@end

@interface PasteSpecialViewsTests : XCTestCase
@end

@implementation PasteSpecialViewsTests

- (void)testViewControllerLoadsProgrammaticallyAndRoundTripsSettings {
    iTermPasteSpecialViewController *vc = [[iTermPasteSpecialViewController alloc] init];
    NSView *view = vc.view;
    XCTAssertNotNil(view);
    XCTAssertEqualWithAccuracy(view.frame.size.width, 444, 0.5);
    XCTAssertEqualWithAccuracy(view.frame.size.height, 383, 0.5);

    NSSlider *chunkSlider = [vc valueForKey:@"_chunkSizeSlider"];
    NSSlider *delaySlider = [vc valueForKey:@"_delayBetweenChunksSlider"];
    XCTAssertNotNil(chunkSlider);
    XCTAssertNotNil(delaySlider);
    XCTAssertEqualWithAccuracy(chunkSlider.minValue, log(1.0), 0.001);
    XCTAssertEqualWithAccuracy(chunkSlider.maxValue, log(1024.0 * 1024.0), 0.001);
    XCTAssertEqualWithAccuracy(delaySlider.minValue, log(0.001), 0.001);
    XCTAssertEqualWithAccuracy(delaySlider.maxValue, log(10.0), 0.001);
    XCTAssertEqual(vc.chunkSize, 1024);
    XCTAssertEqualWithAccuracy(vc.delayBetweenChunks, 0.01, 0.0001);
    XCTAssertNil([vc valueForKey:@"_icuRegexHelpLabel"]);

    // Dependent control enablement via settingChanged:
    vc.enableTabTransforms = YES;
    vc.selectedTabTransform = kTabTransformNone;
    vc.shouldRemoveNewlines = YES;
    vc.shouldUseRegexSubstitution = NO;
    [vc settingChanged:nil];

    NSTextField *spacesPerTab = [vc valueForKey:@"_spacesPerTab"];
    NSButton *convertNewlines = [vc valueForKey:@"_convertNewlines"];
    NSTextField *regex = [vc valueForKey:@"_regex"];
    NSTextField *substitution = [vc valueForKey:@"_substitution"];
    XCTAssertFalse(spacesPerTab.enabled);
    XCTAssertFalse(convertNewlines.enabled);
    XCTAssertFalse(regex.enabled);
    XCTAssertFalse(substitution.enabled);

    vc.selectedTabTransform = kTabTransformConvertToSpaces;
    vc.shouldRemoveNewlines = NO;
    vc.shouldUseRegexSubstitution = YES;
    [vc settingChanged:nil];
    XCTAssertTrue(spacesPerTab.enabled);
    XCTAssertTrue(convertNewlines.enabled);
    XCTAssertTrue(regex.enabled);
    XCTAssertTrue(substitution.enabled);

    // Settings JSON round-trip
    vc.chunkSize = 4096;
    vc.delayBetweenChunks = 0.25;
    vc.numberOfSpacesPerTab = 4;
    vc.shouldEscapeShellCharsWithBackslash = YES;
    vc.shouldRemoveControlCodes = YES;
    vc.shouldUseBracketedPasteMode = NO;
    vc.shouldBase64Encode = NO;
    vc.shouldConvertUnicodePunctuation = YES;
    vc.shouldWaitForPrompt = YES;
    vc.regexString = @"foo";
    vc.substitutionString = @"bar";

    NSString *encoded = vc.stringEncodedSettings;
    XCTAssertNotNil(encoded);

    iTermPasteSpecialViewController *restored = [[iTermPasteSpecialViewController alloc] init];
    (void)restored.view;
    [restored loadSettingsFromString:encoded];
    XCTAssertEqual(restored.chunkSize, 4096);
    XCTAssertEqualWithAccuracy(restored.delayBetweenChunks, 0.25, 0.0001);
    XCTAssertEqual(restored.numberOfSpacesPerTab, 4);
    XCTAssertEqual(restored.selectedTabTransform, kTabTransformConvertToSpaces);
    XCTAssertTrue(restored.shouldEscapeShellCharsWithBackslash);
    XCTAssertTrue(restored.shouldRemoveControlCodes);
    XCTAssertFalse(restored.shouldUseBracketedPasteMode);
    XCTAssertFalse(restored.shouldBase64Encode);
    XCTAssertTrue(restored.shouldConvertUnicodePunctuation);
    XCTAssertTrue(restored.shouldWaitForPrompt);
    XCTAssertTrue(restored.shouldUseRegexSubstitution);
    XCTAssertEqualObjects(restored.regexString, @"foo");
    XCTAssertEqualObjects(restored.substitutionString, @"bar");
}

- (void)testWindowControllerBuildsWindowProgrammatically {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    NSString *previousString = [pasteboard stringForType:NSPasteboardTypeString];
    [pasteboard clearContents];
    [pasteboard setString:@"hello\tworld\nline two" forType:NSPasteboardTypeString];
    @try {
        iTermPasteSpecialWindowController *wc =
            [[iTermPasteSpecialWindowController alloc] initWithChunkSize:1024
                                                      delayBetweenChunks:0.01
                                                       bracketingEnabled:YES
                                                        canWaitForPrompt:YES
                                                         isAtShellPrompt:NO
                                                      forceEscapeSymbols:NO
                                                                   shell:@"/bin/zsh"
                                                                encoding:NSUTF8StringEncoding];
        NSWindow *window = wc.window;
        XCTAssertNotNil(window);
        XCTAssertEqualWithAccuracy(window.minSize.width, 501, 0.5);
        XCTAssertEqualWithAccuracy(window.minSize.height, 567, 0.5);
        XCTAssertTrue(window.hidesOnDeactivate);

        iTermPasteSpecialViewController *embedded = [wc valueForKey:@"_pasteSpecialViewController"];
        NSView *container = [wc valueForKey:@"_pasteSpecialViewContainer"];
        XCTAssertNotNil(embedded);
        XCTAssertNotNil(container);
        XCTAssertEqual(embedded.view.superview, container);

        NSTextView *preview = [wc valueForKey:@"_preview"];
        NSTextField *statsLabel = [wc valueForKey:@"_statsLabel"];
        NSTextField *durationLabel = [wc valueForKey:@"_estimatedDuration"];
        XCTAssertNotNil(preview);
        XCTAssertTrue([preview.string containsString:@"hello"]);
        XCTAssertTrue(statsLabel.stringValue.length > 0);
        XCTAssertTrue(durationLabel.stringValue.length > 0);

        [wc cancel:nil];
        XCTAssertFalse(wc.shouldPaste);
        [wc ok:nil];
        XCTAssertTrue(wc.shouldPaste);
    } @finally {
        [pasteboard clearContents];
        if (previousString) {
            [pasteboard setString:previousString forType:NSPasteboardTypeString];
        }
    }
}

@end
