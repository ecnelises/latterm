//
//  iTermPasteHelperTest.m
//  iTerm2
//
//  Created by George Nachman on 12/3/14.
//
//

#import "iTermApplicationDelegate.h"

#import "iTermAdvancedSettingsModel.h"
#import "iTermFakeUserDefaults.h"
#import "iTermPasteHelper.h"
#import "iTermSelectorSwizzler.h"
#import "iTermWarning.h"
#import "NSData+iTerm.h"
#import "NSStringITerm.h"
#import "PasteContext.h"
#import "PasteEvent.h"
#import "PasteboardHistory.h"
#import <XCTest/XCTest.h>

typedef NSModalResponse (^WarningBlockType)(NSAlert *alert, NSString *identifier);

static NSString *const kTestString = @"a (\t\r\r\n" @"\x16" @"“”‘’–—b";
static NSString *const kHelloWorld = @"Hello World";
static const double kFloatingPointTolerance = 0.00001;

@interface iTermPasteHelperTest : XCTestCase
@end

@interface iTermPasteHelper (TestCancellation)
- (void)pasteViewManagerUserDidCancel;
@end

@interface iTermInstrumentedPasteHelper : iTermPasteHelper
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, assign) NSTimeInterval duration;
- (void)fireTimer;
@end

@implementation iTermInstrumentedPasteHelper

- (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)aTarget
                                   selector:(SEL)aSelector
                                   userInfo:(id)userInfo
                                    repeats:(BOOL)yesOrNo {
    _duration += ti;
    // Only fireTimer should advance the paste, even during a nested run loop.
    NSTimer *timer = [NSTimer timerWithTimeInterval:ti
                                            target:aTarget
                                          selector:aSelector
                                          userInfo:userInfo
                                           repeats:yesOrNo];
    self.timer = timer;
    return timer;
}

- (void)fireTimer {
    NSTimer *timer = _timer;
    self.timer = nil;
    [timer fire];
}

@end

@interface iTermPasteHelperTest()<iTermPasteHelperDelegate, iTermWarningHandler>
@end

@implementation iTermPasteHelperTest {
    NSMutableString *_writeBuffer;
    BOOL _shouldBracket;
    BOOL _isAtShellPrompt;
    iTermInstrumentedPasteHelper *_helper;
    WarningBlockType _warningBlock;
    NSMutableArray<NSNumber *> *_writeOffsets;
    void (^_onNextKeyDown)(iTermPasteHelper *);
    void (^_onNextWrite)(iTermPasteHelper *);
}

- (void)setUp {
    _writeBuffer = [[NSMutableString alloc] init];
    _shouldBracket = NO;
    _isAtShellPrompt = NO;
    _helper = [[iTermInstrumentedPasteHelper alloc] init];
    _helper.delegate = self;
    [iTermWarning setWarningHandler:self];
    [[PasteboardHistory sharedInstance] clear];
    _warningBlock = [^NSModalResponse(NSAlert *alert, NSString *identifier) {
        if ([identifier isEqualToString:[iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePasteUserDefaultsKey]]) {
            return 1;  /* deprecated NSAlertDefaultReturn; */
        }
        XCTAssert(false);
        return 0;
    } copy];
}

- (void)tearDown {
    [_helper abort];
    _helper.timer = nil;
    [iTermWarning setWarningHandler:nil];
}

- (void)runTimer {
    for (int turn = 0; turn < 100 && _helper.timer.isValid; turn++) {
        [_helper fireTimer];
    }
    XCTAssertFalse(_helper.timer.isValid, @"Paste did not finish within 100 timer firings");
}

- (PasteEvent *)eventWithString:(NSString *)string chunkSize:(int)chunkSize {
    PasteEvent *event = [_helper pasteEventWithString:string
                                              slowly:NO
                                    escapeShellChars:NO
                                            isUpload:NO
                                     allowBracketing:YES
                                        tabTransform:kTabTransformNone
                                        spacesPerTab:0
                                            progress:nil];
    event.chunkKey = nil;
    event.delayKey = nil;
    event.defaultChunkSize = chunkSize;
    return event;
}

- (void)enqueueKey:(NSString *)characters {
    [_helper enqueueEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                           location:NSZeroPoint
                                      modifierFlags:0
                                          timestamp:0
                                       windowNumber:0
                                            context:nil
                                         characters:characters
                        charactersIgnoringModifiers:characters
                                          isARepeat:NO
                                            keyCode:0]];
}

- (void)sanitizeString:(NSString *)string
                expect:(NSString *)expected
                 flags:(iTermPasteFlags)flags
          tabTransform:(iTermTabTransformTags)tabTransform
          spacesPerTab:(int)spacesPerTab {
  [self sanitizeString:string
                expect:expected
                 flags:flags
          tabTransform:tabTransform
          spacesPerTab:spacesPerTab
                 regex:nil
          substitution:nil];
}

- (void)sanitizeString:(NSString *)string
                expect:(NSString *)expected
                 flags:(iTermPasteFlags)flags
          tabTransform:(iTermTabTransformTags)tabTransform
          spacesPerTab:(int)spacesPerTab
                 regex:(NSString *)regex
          substitution:(NSString *)substitution {
    PasteEvent *event = [PasteEvent pasteEventWithString:string
                                                   flags:flags
                                        defaultChunkSize:1
                                                chunkKey:nil
                                            defaultDelay:1
                                                delayKey:nil
                                            tabTransform:tabTransform
                                            spacesPerTab:spacesPerTab
                                                   regex:regex
                                            substitution:substitution
                      shouldPasteNewlinesOutsideBrackets:NO];
    [iTermPasteHelper sanitizePasteEvent:event encoding:NSUTF8StringEncoding];
    XCTAssertEqualObjects(expected, event.string);
}

- (void)testSanitizeIdentity {
    [self sanitizeString:kTestString
                  expect:kTestString
                   flags:0
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeEscapeSpecialCharacters {
    [self sanitizeString:kTestString
                  expect:@"a\\ \\(\\\t\r\r\n" @"\x16" @"“”‘’–—b"
                   flags:kPasteFlagsEscapeSpecialCharacters
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeSanitizingNewlines {
    [self sanitizeString:kTestString
                  expect:@"a (\t\r\r" @"\x16" @"“”‘’–—b"
                   flags:kPasteFlagsSanitizingNewlines
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeRemovingUnsafeControlCodes {
    [self sanitizeString:kTestString
                  expect:@"a (\t\r\r\n“”‘’–—b"
                   flags:kPasteFlagsRemovingUnsafeControlCodes
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeBracket {
    [self sanitizeString:kTestString
                  expect:kTestString
                   flags:0
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeBase64Encode {
    [self sanitizeString:@"Hello"
                  expect:@"SGVsbG8=\r"
                   flags:kPasteFlagsBase64Encode
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeQuotes {
    [self sanitizeString:@"a“”‘’–—b"
                  expect:@"a\"\"''--b"
                   flags:kPasteFlagsConvertUnicodePunctuation
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeAllFlagsOn {
    NSString *expectedString = @"a\\ \\(\\\t\r\r\\\"\\\"\\'\\'--b";
    NSData *data = [expectedString dataUsingEncoding:NSUTF8StringEncoding];
    NSString *expected = [data stringWithBase64EncodingWithLineBreak:@"\r"];
    [self sanitizeString:kTestString
                  expect:expected
                   flags:(kPasteFlagsEscapeSpecialCharacters |
                          kPasteFlagsSanitizingNewlines |
                          kPasteFlagsRemovingUnsafeControlCodes |
                          kPasteFlagsBracket |
                          kPasteFlagsBase64Encode |
                          kPasteFlagsConvertUnicodePunctuation)
            tabTransform:kTabTransformNone
            spacesPerTab:0];
}

- (void)testSanitizeTabsToSpaces {
    [self sanitizeString:@"a\tb"
                  expect:@"a    b"
                   flags:0
            tabTransform:kTabTransformConvertToSpaces
            spacesPerTab:4];
}

- (void)testSanitizeEscapeTabsCtrlV {
    [self sanitizeString:@"a\tb"
                  expect:@"a" @"\x16" @"\tb"
                   flags:0
            tabTransform:kTabTransformEscapeWithCtrlV
            spacesPerTab:4];
}

- (void)testBasicPasteString {
    [iTermSelectorSwizzler swizzleSelector:@selector(saveToPasteHistoryWhenSecureInputEnabled)
                                 fromClass:iTermAdvancedSettingsModel.class
                                 withBlock:^BOOL { return YES; }
                                  forBlock:^{
            [self->_helper pasteString:kHelloWorld
                          slowly:NO
                escapeShellChars:NO
                        isUpload:NO
                 allowBracketing:YES
                    tabTransform:kTabTransformNone
                    spacesPerTab:0];
            [self runTimer];
            XCTAssert([self->_writeBuffer isEqualToString:kHelloWorld]);
            XCTAssert(self->_helper.duration == 0);
            XCTAssert([[[[PasteboardHistory sharedInstance] entries][0] mainValue] isEqualToString:kHelloWorld]);
    }];
}

- (void)testDefaultFlagsOnPasteString {
    [_helper pasteString:kTestString
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    [self runTimer];
    NSString *expected = @"a (\t\r\r“”‘’–—b";
    XCTAssert([_writeBuffer isEqualToString:expected]);
}

- (void)testExpandTabsBeforeEscaping {
    [_helper pasteString:@"\t"
                  slowly:NO
        escapeShellChars:YES
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformConvertToSpaces
            spacesPerTab:4];
    [self runTimer];
    NSString *expected = @"\\ \\ \\ \\ ";
    XCTAssertEqualObjects(_writeBuffer, expected);
}

- (void)testEscapeDoesNotEscapeCarriageReturn {
    [_helper pasteString:@"\r"
                  slowly:NO
        escapeShellChars:YES
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformConvertToSpaces
            spacesPerTab:4];
    [self runTimer];
    NSString *expected = @"\r";
    XCTAssert([_writeBuffer isEqualToString:expected]);
}

- (void)testPasteStringWithFlagsAndConvertToSpacesTabTransform {
    [_helper pasteString:kTestString
                  slowly:NO
        escapeShellChars:YES
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformConvertToSpaces
            spacesPerTab:4];
    [self runTimer];
    NSString *expected = @"a\\ \\(\\ \\ \\ \\ \r\r“”‘’–—b";
    XCTAssertEqualObjects(_writeBuffer, expected);
}

- (void)testDoNotEscapeNonAscii {
    [_helper pasteString:@"“"
                  slowly:NO
        escapeShellChars:YES
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformEscapeWithCtrlV
            spacesPerTab:0];
    [self runTimer];
    NSString *expected = @"“";
    XCTAssert([_writeBuffer isEqualToString:expected]);
}

- (void)testStripControlV {
    [_helper pasteString:@"\x16"
                  slowly:NO
        escapeShellChars:YES
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformEscapeWithCtrlV
            spacesPerTab:0];
    [self runTimer];
    NSString *expected = @"";
    XCTAssert([_writeBuffer isEqualToString:expected]);
}

- (void)testPasteStringWithFlagsAndCtrlVTabTransform {
    [_helper pasteString:kTestString
                  slowly:NO
        escapeShellChars:YES
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformEscapeWithCtrlV
            spacesPerTab:0];
    [self runTimer];
    NSString *expected = @"a\\ \\(\x16\t\r\r“”‘’–—b";
    XCTAssert([_writeBuffer isEqualToString:expected]);
}

- (void)testMultilineWarningWithOverride {
    [iTermSelectorSwizzler swizzleSelector:@selector(promptForPasteWhenNotAtPrompt)
                                 fromClass:[iTermAdvancedSettingsModel class]
                                 withBlock:^ BOOL { return YES; }
                                  forBlock:^{
                                      [iTermAdvancedSettingsModel loadAdvancedSettingsFromUserDefaults];
                                      [self doMultilineWarningTestWithOverride:YES];
                                  }];
}

- (void)testMultilineWarningNoOverride {
    [self doMultilineWarningTestWithOverride:NO];
}

- (void)testSingleLinePasteGivesNoWarning {
    __block BOOL warned = NO;
    _warningBlock = [^NSModalResponse(NSAlert *alert, NSString *identifier) {
        XCTAssert([identifier isEqualToString:[iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePasteUserDefaultsKey]]);
        warned = YES;
        return 1;  /* deprecated NSAlertDefaultReturn; */
    } copy];

    // Check no newline gives no warning.
    warned = NO;
    [_helper pasteString:@"line 1"
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    XCTAssert(!warned);

}

- (void)doMultilineWarningTestWithOverride:(BOOL)override {
    __block BOOL warned = NO;
    _warningBlock = [^NSModalResponse(NSAlert *alert, NSString *identifier) {
        XCTAssert([identifier isEqualToString:[iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePasteUserDefaultsKey]]);
        warned = YES;
        return 1;  /* deprecated NSAlertDefaultReturn; */
    } copy];

    // Check cr newline.
    [_helper pasteString:@"line 1\rline 2"
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    if (override) {
        XCTAssert(warned);
    } else {
        XCTAssert(!warned);
    }

    // Check lf newline.
    warned = NO;
    [_helper pasteString:@"line 1\nline 2"
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    if (override) {
        XCTAssert(warned);
    } else {
        XCTAssert(!warned);
    }

    // Check crlf newline.
    warned = NO;
    [_helper pasteString:@"line 1\r\nline 2"
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    if (override) {
        XCTAssert(warned);
    } else {
        XCTAssert(!warned);
    }
}

- (void)testBracketingOnPasteString {
    [iTermSelectorSwizzler swizzleSelector:@selector(saveToPasteHistoryWhenSecureInputEnabled)
                                 fromClass:iTermAdvancedSettingsModel.class
                                 withBlock:^BOOL { return YES; }
                                  forBlock:^{
            self->_shouldBracket = YES;
            [self->_helper pasteString:kHelloWorld
                          slowly:NO
                escapeShellChars:NO
                        isUpload:NO
                 allowBracketing:YES
                    tabTransform:kTabTransformNone
                    spacesPerTab:0];
            [self runTimer];
            NSString *expected = @"\x1b[200~Hello World\x1b[201~";
            XCTAssert([self->_writeBuffer isEqualToString:expected]);
            XCTAssert([[[[PasteboardHistory sharedInstance] entries][0] mainValue] isEqualToString:kHelloWorld]);
    }];
}

// You still get a close bracket even if you change your mind about wanting it unless the whole paste
// is queued.
- (void)testDelegateChangesItsMindAboutBracketingNoQueue {
    NSString *test = [@" " stringRepeatedTimes:2000];
    _shouldBracket = YES;
    [_helper pasteString:test
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    _shouldBracket = NO;
    [self runTimer];
    NSString *expected = [[@"\x1b[200~" stringByAppendingString:test] stringByAppendingString:@"\x1b[201~"];
    XCTAssert([_writeBuffer isEqualToString:expected]);
    XCTAssert(fabs(_helper.duration - 0.02) < kFloatingPointTolerance);
}

- (void)testDelegateChangesItsMindAboutBracketingWithQueue {
    NSString *test1 = [@"1" stringRepeatedTimes:2000];
    _shouldBracket = YES;
    [_helper pasteString:test1
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    _shouldBracket = NO;

    NSString *test2 = [@"2" stringRepeatedTimes:2000];
    [_helper pasteString:test2
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];

    [self runTimer];
    NSString *expected = [[[@"\x1b[200~" stringByAppendingString:test1] stringByAppendingString:@"\x1b[201~"] stringByAppendingString:test2];
    XCTAssert([_writeBuffer isEqualToString:expected]);
}

- (void)testTwoChunkPasteString {
    NSString *test = [@" " stringRepeatedTimes:2000];
    [_helper pasteString:test
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    [self runTimer];
    XCTAssert([_writeBuffer isEqualToString:test]);
    XCTAssert(fabs(_helper.duration - 0.02) < kFloatingPointTolerance);
}

- (void)testSlowTwoChunkPasteString {
    NSString *test = [@" " stringRepeatedTimes:20];
    [_helper pasteString:test
                  slowly:YES
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    [self runTimer];
    XCTAssert([_writeBuffer isEqualToString:test]);
    XCTAssert(fabs(_helper.duration - 0.125) < kFloatingPointTolerance);
}

- (void)testPasteQueued {
    [iTermSelectorSwizzler swizzleSelector:@selector(saveToPasteHistoryWhenSecureInputEnabled)
                                 fromClass:iTermAdvancedSettingsModel.class
                                 withBlock:^BOOL { return YES; }
                                  forBlock:^{
            NSString *test1 = [@"1" stringRepeatedTimes:2000];
            [self->_helper pasteString:test1
                          slowly:NO
                escapeShellChars:NO
                        isUpload:NO
                 allowBracketing:YES
                    tabTransform:kTabTransformNone
                    spacesPerTab:0];
            NSString *test2 = [@"2" stringRepeatedTimes:2000];
            [self->_helper pasteString:test2
                          slowly:NO
                escapeShellChars:NO
                        isUpload:NO
                 allowBracketing:YES
                    tabTransform:kTabTransformNone
                    spacesPerTab:0];
            [self runTimer];
            XCTAssert([self->_writeBuffer isEqualToString:[test1 stringByAppendingString:test2]]);
            NSTimeInterval expectedDuration = 4 * 0.01;
            XCTAssert(fabs(self->_helper.duration - expectedDuration) < kFloatingPointTolerance);
            XCTAssert([[[[PasteboardHistory sharedInstance] entries][0] mainValue] isEqualToString:test1]);
            XCTAssert([[[[PasteboardHistory sharedInstance] entries][1] mainValue] isEqualToString:test2]);
    }];
}

- (void)testQueuedKeystrokeAndPaste {
    NSString *test1 = [@"1" stringRepeatedTimes:2000];
    [_helper pasteString:test1
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    [self enqueueKey:@"x"];
    NSString *test2 = [@"2" stringRepeatedTimes:2000];
    [_helper pasteString:test2
                  slowly:NO
        escapeShellChars:NO
                isUpload:NO
         allowBracketing:YES
            tabTransform:kTabTransformNone
            spacesPerTab:0];
    [self runTimer];
    XCTAssert([_writeBuffer isEqualToString:[[test1 stringByAppendingString:@"x"] stringByAppendingString:test2]]);
    NSTimeInterval expectedDuration = 4 * 0.01;
    XCTAssert(fabs(_helper.duration - expectedDuration) < kFloatingPointTolerance);
}

- (void)testManySynchronousPastesDrainInOrderWithoutNestedCallbacks {
    [_helper pasteLiteralString:@"start" afterDelay:0.25];
    NSMutableString *expected = [NSMutableString stringWithString:@"start"];
    for (int i = 0; i < 4096; i++) {
        NSString *text = [NSString stringWithFormat:@"%d,", i];
        [expected appendString:text];
        PasteEvent *event = [self eventWithString:text chunkSize:16];
        // Avoid growing the clipboard history during this queue stress test.
        event.isUpload = YES;
        [_helper tryToPasteEvent:event];
    }
    [self enqueueKey:@"!"];
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, [expected stringByAppendingString:@"!"]);
    XCTAssertFalse(_helper.isPasting);
}

- (void)testWaitingForFirstPromptCanBeCancelledWithoutSendingBrackets {
    _shouldBracket = YES;
    PasteEvent *event = [self eventWithString:@"line" chunkSize:1];
    event.flags |= kPasteFlagsCommands;
    [_helper tryToPasteEvent:event];
    XCTAssertTrue(_helper.isWaitingForPrompt);
    [self enqueueKey:@"x"];
    [_helper pasteViewManagerUserDidCancel];
    [_helper unblock];
    XCTAssertEqualObjects(_writeBuffer, @"x");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testAbortWhileWaitingForPromptDropsQueuedPastesAndKeys {
    _isAtShellPrompt = YES;
    PasteEvent *commands = [self eventWithString:@"A\rB" chunkSize:10];
    commands.flags |= kPasteFlagsCommands;
    [_helper tryToPasteEvent:commands];
    XCTAssertTrue(_helper.isWaitingForPrompt);
    XCTAssertFalse(_helper.timer.isValid);
    [_helper pasteLiteralString:@"C" afterDelay:0];
    [self enqueueKey:@"x"];
    [_helper abort];
    [_helper unblock];
    [_helper pasteLiteralString:@"D" afterDelay:0];
    XCTAssertEqualObjects(_writeBuffer, @"A\rD");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testAbortDuringMultilineWarningDiscardsLateConfirmation {
    _isAtShellPrompt = YES;
    __block BOOL warned = NO;
    __weak iTermPasteHelper *helper = _helper;
    _warningBlock = ^NSModalResponse(NSAlert *alert, NSString *identifier) {
        warned = YES;
        [helper abort];
        return NSAlertFirstButtonReturn;
    };
    [_helper tryToPasteEvent:[self eventWithString:@"old\ncommand" chunkSize:20]];
    XCTAssertTrue(warned);
    [_helper pasteLiteralString:@"new" afterDelay:0];
    XCTAssertEqualObjects(_writeBuffer, @"new");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testQueuedPasteFilteredToEmptyDoesNotStrandFollowingEvents {
    [_helper pasteLiteralString:@"A" afterDelay:0.1];
    [_helper tryToPasteEvent:[self eventWithString:@"\x01" chunkSize:1]];
    [self enqueueKey:@"x"];
    [_helper pasteLiteralString:@"B" afterDelay:0];
    XCTAssertEqualObjects(_writeBuffer, @"");
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, @"AxB");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testProgressCanEnqueueAnotherPasteWithoutDuplicatingChunks {
    _writeOffsets = [NSMutableArray array];
    NSMutableArray<NSNumber *> *progress = [NSMutableArray array];
    PasteEvent *event = [self eventWithString:@"abcde" chunkSize:2];
    __weak iTermPasteHelper *helper = _helper;
    event.progress = ^(NSInteger count) {
        [progress addObject:@(count)];
        if (progress.count == 1) {
            [helper pasteLiteralString:@"!" afterDelay:0];
        }
    };
    [_helper tryToPasteEvent:event];
    XCTAssertEqualObjects(_writeBuffer, @"ab");
    [self runTimer];
    XCTAssertEqualObjects(_writeBuffer, @"abcde!");
    XCTAssertEqualObjects(progress, (@[ @2, @4, @5 ]));
    // The session detects the first bracketed chunk from the pre-write offset.
    XCTAssertEqualObjects(_writeOffsets, (@[ @0, @2, @4, @0 ]));
    XCTAssertFalse(_helper.isPasting);
}

- (void)testAbortFromFirstProgressCallbackDoesNotScheduleAnotherChunk {
    NSMutableArray<NSNumber *> *progress = [NSMutableArray array];
    PasteEvent *event = [self eventWithString:@"abc" chunkSize:1];
    __weak iTermPasteHelper *helper = _helper;
    event.progress = ^(NSInteger count) {
        [progress addObject:@(count)];
        [helper abort];
    };
    [_helper tryToPasteEvent:event];
    XCTAssertEqualObjects(_writeBuffer, @"a");
    XCTAssertEqualObjects(progress, (@[ @1 ]));
    XCTAssertFalse(_helper.isPasting);
    XCTAssertFalse(_helper.timer.isValid);
    XCTAssertNil(_helper.pasteContext);
}

- (void)testAbortDuringWriteDoesNotConsumeDelayedReplacement {
    _onNextWrite = ^(iTermPasteHelper *helper) {
        [helper abort];
        [helper pasteLiteralString:@"next" afterDelay:0.25];
    };
    [_helper tryToPasteEvent:[self eventWithString:@"abc" chunkSize:1]];
    XCTAssertEqualObjects(_writeBuffer, @"a");
    XCTAssertEqualWithAccuracy(_helper.duration, 0.25, kFloatingPointTolerance);
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, @"anext");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testReplayedKeyStartingDelayedPastePausesRemainingKeys {
    _onNextKeyDown = ^(iTermPasteHelper *helper) {
        [helper pasteLiteralString:@"B" afterDelay:0.25];
    };
    [_helper pasteLiteralString:@"A" afterDelay:0.5];
    [self enqueueKey:@"x"];
    [self enqueueKey:@"y"];
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, @"Ax");
    XCTAssertTrue(_helper.isPasting);
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, @"AxBy");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testDelayedSubmitWaitsForPreviousPasteAndPrecedesQueuedKeys {
    PasteEvent *event = [self eventWithString:@"abc" chunkSize:2];
    event.defaultDelay = 0.125;
    [_helper tryToPasteEvent:event];
    [_helper pasteLiteralString:@"\r" afterDelay:0.25];
    [self enqueueKey:@"x"];
    XCTAssertEqualObjects(_writeBuffer, @"ab");
    XCTAssertEqualWithAccuracy(_helper.duration, 0.125, kFloatingPointTolerance);
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, @"abc");
    XCTAssertEqualWithAccuracy(_helper.duration, 0.375, kFloatingPointTolerance);
    [_helper fireTimer];
    XCTAssertEqualObjects(_writeBuffer, @"abc\rx");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testAbortDoesNotSendBracketOrSubmitToReplacementJob {
    _shouldBracket = YES;
    [_helper tryToPasteEvent:[self eventWithString:@"abcdef" chunkSize:8]];
    [_helper pasteLiteralString:@"\r" afterDelay:0.25];
    NSTimer *oldTimer = _helper.timer;
    XCTAssertTrue(oldTimer.isValid);
    [_helper abort];
    XCTAssertFalse(oldTimer.isValid);
    [_helper pasteLiteralString:@"new" afterDelay:0.5];
    [oldTimer fire];
    XCTAssertEqualObjects(_writeBuffer, @"\x1b[200~ab");
    [self runTimer];
    XCTAssertEqualObjects(_writeBuffer, @"\x1b[200~abnew");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testUserCancelClosesOpenBracketBeforeQueuedKey {
    _shouldBracket = YES;
    PasteEvent *event = [self eventWithString:@"abcdef" chunkSize:8];
    event.defaultDelay = 5;
    [_helper tryToPasteEvent:event];
    XCTAssertEqualObjects(_writeBuffer, @"\x1b[200~ab");
    NSTimer *timer = _helper.timer;
    XCTAssertTrue(timer.isValid);
    [self enqueueKey:@"x"];
    [_helper pasteViewManagerUserDidCancel];
    XCTAssertFalse(timer.isValid);
    [timer fire];
    XCTAssertEqualObjects(_writeBuffer, @"\x1b[200~ab\x1b[201~x");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testBracketedCommandConfigWaitsOncePerCRLFAcrossChunks {
    _shouldBracket = YES;
    _isAtShellPrompt = YES;
    // The first chunk would end between CR and LF. A prompt can only arrive
    // after the command has been unbracketed and its newline sent.
    [_helper pasteString:@"A\r\nB"
            stringConfig:@"{\"ChunkSize\":14,\"WaitForPrompts\":true,\"BracketAllowed\":true}"];
    [self runTimer];
    XCTAssertEqualObjects(_writeBuffer, @"\x1b[200~A\x1b[201~\r\n");
    XCTAssertTrue(_helper.isWaitingForPrompt);
    [_helper unblock];
    [self runTimer];
    XCTAssertEqualObjects(_writeBuffer, @"\x1b[200~A\x1b[201~\r\n\x1b[200~B\x1b[201~");
    XCTAssertFalse(_helper.isPasting);
}

- (void)testZeroChunkSizeStillMakesProgress {
    [_helper pasteString:@"abc" stringConfig:@"{\"ChunkSize\":0}"];
    XCTAssertEqualObjects(_writeBuffer, @"abc");
    XCTAssertFalse(_helper.timer.isValid);
    XCTAssertFalse(_helper.isPasting);
}

#pragma mark - iTermPasteHelperDelegate

- (void)pasteHelperWriteString:(NSString *)string {
    [_writeOffsets addObject:@(_helper.pasteContext.bytesWritten)];
    [_writeBuffer appendString:string];
    if (_onNextWrite) {
        void (^action)(iTermPasteHelper *) = _onNextWrite;
        _onNextWrite = nil;
        action(_helper);
    }
}

- (void)pasteHelperKeyDown:(NSEvent *)event {
    [_writeBuffer appendString:[event characters]];
    if (_onNextKeyDown) {
        void (^action)(iTermPasteHelper *) = _onNextKeyDown;
        _onNextKeyDown = nil;
        action(_helper);
    }
}

- (BOOL)pasteHelperShouldBracket {
    return _shouldBracket;
}

- (NSStringEncoding)pasteHelperEncoding {
    return NSUTF8StringEncoding;
}

- (NSView *)pasteHelperViewForIndicator {
    return nil;
}

- (BOOL)pasteHelperShouldWaitForPrompt {
    return !_isAtShellPrompt;
}

- (BOOL)pasteHelperIsAtShellPrompt {
    return _isAtShellPrompt;
}

- (BOOL)pasteHelperCanWaitForPrompt {
    return NO;
}

- (void)pasteHelperPasteViewVisibilityDidChange {
}

- (iTermVariableScope *)pasteHelperScope {
    return nil;
}


- (iTermStatusBarViewController *)pasteHelperStatusBarViewController {
    return nil;
}


#pragma mark - iTermWarningHandler

- (NSModalResponse)warningWouldShowAlert:(NSAlert *)alert identifier:(NSString *)identifier {
    return _warningBlock(alert, identifier);
}

@end
