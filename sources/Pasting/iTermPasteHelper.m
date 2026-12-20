//
//  iTermPasteHelper.m
//  iTerm
//
//  Created by George Nachman on 3/29/14.
//
//

#import "DebugLogging.h"
#import "NSData+iTerm.h"
#import "NSStringITerm.h"
#import "PasteContext.h"
#import "PasteEvent.h"
#import "NSString+CommonAdditions.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermNumberOfSpacesAccessoryViewController.h"
#import "iTermPasteHelper.h"
#import "iTermPasteSpecialViewController.h"
#import "iTermPasteSpecialWindowController.h"
#import "iTermPasteViewManager.h"
#import "iTermPreferences.h"
#import "iTermVariableScope+Session.h"
#import "iTermWarning.h"
#import "iTerm2SharedARC-Swift.h"

const int kNumberOfSpacesPerTabCancel = -2;
const int kNumberOfSpacesPerTabNoConversion = -1;
const int kNumberOfSpacesPerTabOpenAdvancedPaste = -3;

// Was 1024, but this seemed to cause a lot of problems. Let's try this.
const NSInteger iTermQuickPasteBytesPerCallDefaultValue = 768;

@interface iTermPasteHelper () <iTermPasteViewManagerDelegate>
@end

@implementation iTermPasteHelper {
    PasteScheduler *_scheduler;
    iTermPasteViewManager *_pasteViewManager;
}

+ (NSMutableCharacterSet *)unsafeControlCodeSet {
    NSMutableCharacterSet *controlSet = [[NSMutableCharacterSet alloc] init];
    [controlSet addCharactersInRange:NSMakeRange(0, 32)];
    [controlSet removeCharactersInRange:NSMakeRange(9, 2)];  // Tab and line feed
    [controlSet removeCharactersInRange:NSMakeRange(12, 2)];  // Form feed and carriage return
    return controlSet;
}

+ (BOOL)promptToConvertTabsToSpacesWhenPasting {
    return ![iTermWarning identifierIsSilenced:@"AboutToPasteTabsWithCancel"];
}

+ (void)togglePromptToConvertTabsToSpacesWhenPasting {
    if (![self promptToConvertTabsToSpacesWhenPasting]) {
        [iTermWarning unsilenceIdentifier:@"AboutToPasteTabsWithCancel"];
    } else {
        [iTermWarning setIdentifier:@"AboutToPasteTabsWithCancel" permanentSelection:kiTermWarningSelection0];
    }
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _pasteViewManager = [[iTermPasteViewManager alloc] init];
        _pasteViewManager.delegate = self;
        _scheduler = [[PasteScheduler alloc] initWithHelper:self viewManager:_pasteViewManager];
    }
    return self;
}

- (void)showPasteOptionsInWindow:(NSWindow *)window bracketingEnabled:(BOOL)bracketingEnabled {
    int chunkSize = [iTermPreferences intForKey:kPreferenceKeyPasteSpecialChunkSize];
    NSTimeInterval chunkDelay = [iTermPreferences floatForKey:kPreferenceKeyPasteSpecialChunkDelay];
    const NSUInteger generation = _scheduler.generation;
    [iTermPasteSpecialWindowController showAsPanelInWindow:window
                                                 chunkSize:chunkSize
                                        delayBetweenChunks:chunkDelay
                                         bracketingEnabled:bracketingEnabled
                                                  encoding:[_delegate pasteHelperEncoding]
                                          canWaitForPrompt:[_delegate pasteHelperCanWaitForPrompt]
                                           isAtShellPrompt:![_delegate pasteHelperShouldWaitForPrompt]
                                        forceEscapeSymbols:NO
                                                     shell:[[_delegate pasteHelperScope] shell]
                                                completion:^(PasteEvent *event) {
                                                    if (generation != self->_scheduler.generation) {
                                                        return;
                                                    }
                                                    event.suppressMultilinePasteWarning = YES;
                                                    [self tryToPasteEvent:event];
                                                    [iTermPreferences setInt:event.defaultChunkSize
                                                                      forKey:kPreferenceKeyPasteSpecialChunkSize];
                                                    [iTermPreferences setFloat:event.defaultDelay
                                                                        forKey:kPreferenceKeyPasteSpecialChunkDelay];
                                                }];
}

- (void)dealloc {
    _pasteViewManager.delegate = nil;
    [_scheduler abort];
}

- (void)abort {
    [_scheduler abort];
}

- (BOOL)isPasting {
    return _scheduler.isPasting;
}

- (PasteContext *)pasteContext {
    return _scheduler.pasteContext;
}

+ (void)sanitizePasteEvent:(PasteEvent *)pasteEvent encoding:(NSStringEncoding)encoding {
    NSUInteger flags = pasteEvent.flags;
    NSString *theString = pasteEvent.string;

    if (flags & kPasteFlagsRemovingNewlines) {
        theString = [[theString stringByReplacingOccurrencesOfString:@"\r" withString:@""]
                     stringByReplacingOccurrencesOfString:@"\n" withString:@""];
    } else if (flags & kPasteFlagsSanitizingNewlines) {
        // Convert DOS (\r\n) CRLF newlines and linefeeds (\n) into carriage returns (\r==13).
        theString = [theString stringWithLinefeedNewlines];
    }

    if (flags & kPasteFlagsConvertUnicodePunctuation) {
        theString = [theString stringByReplacingOccurrencesOfString:kPasteSpecialViewControllerUnicodeDoubleQuotesRegularExpression
                                                         withString:@"\""
                                                            options:NSRegularExpressionSearch
                                                              range:NSMakeRange(0, theString.length)];
        theString = [theString stringByReplacingOccurrencesOfString:kPasteSpecialViewControllerUnicodeSingleQuotesRegularExpression
                                                         withString:@"'"
                                                            options:NSRegularExpressionSearch
                                                              range:NSMakeRange(0, theString.length)];
        theString = [theString stringByReplacingOccurrencesOfString:kPasteSpecialViewControllerUnicodeDashesRegularExpression
                                                         withString:@"-"
                                                            options:NSRegularExpressionSearch
                                                              range:NSMakeRange(0, theString.length)];
    }

    if (flags & kPasteFlagsRemovingUnsafeControlCodes) {
        // All control codes except tab (9), newline (10), form feed (12), carriage return (13),
        // and shell escape (22) are removed. This must be done before transforming tabs since
        // that transformation might add ^Vs.
        theString =
        [[theString componentsSeparatedByCharactersInSet:[iTermPasteHelper unsafeControlCodeSet]]
         componentsJoinedByString:@""];
    }

    switch (pasteEvent.tabTransform) {
        case kTabTransformNone:
            break;

        case kTabTransformConvertToSpaces: {
            NSString *spaces = [@" " stringRepeatedTimes:pasteEvent.spacesPerTab];
            theString = [theString stringByReplacingOccurrencesOfString:@"\t"
                                                             withString:spaces];
            break;
        }

        case kTabTransformEscapeWithCtrlV:
            theString = [theString stringWithShellEscapedTabs];
            break;
    }

    if (flags & kPasteFlagsEscapeSpecialCharacters) {
        // Escape/quote anything the shell might interpret..
        if (pasteEvent.tabTransform != kTabTransformEscapeWithCtrlV) {
            theString = [theString stringWithEscapedShellCharactersIncludingNewlines:NO];
        } else {
            // Avoid double-escaping tabs with both ^V and backslash.
            theString = [theString stringWithEscapedShellCharactersExceptTabAndNewline];
        }
    }

    if (pasteEvent.flags & kPasteFlagsUseRegexSubstitution && pasteEvent.regex.length > 0) {
        NSString *replacement = nil;
        @try {
            replacement = [theString stringByReplacingOccurrencesOfRegex:pasteEvent.regex ?: @""
                                                              withString:[pasteEvent.substitution stringByExpandingVimSpecialCharacters] ?: @""] ?: @"";
            if (replacement) {
                theString = replacement;
            }
        } @catch (NSException *exception) {
            NSLog(@"Exception with s/%@/%@/g: %@", pasteEvent.regex ?: @"", pasteEvent.substitution ?: @"", exception);
        }
    }
    if (pasteEvent.flags & kPasteFlagsBase64Encode) {
        NSData *temp = [theString dataUsingEncoding:encoding];
        theString = [temp stringWithBase64EncodingWithLineBreak:@"\r"];
    }

    [pasteEvent setModifiedString:theString];
}

- (void)pasteString:(NSString *)theString stringConfig:(NSString *)jsonConfig {
    PasteEvent *pasteEvent = [iTermPasteSpecialViewController pasteEventForConfig:jsonConfig
                                                                           string:theString];
    [self tryToPasteEvent:pasteEvent];
}

- (void)pasteString:(NSString *)theString
             slowly:(BOOL)slowly
   escapeShellChars:(BOOL)escapeShellChars
           isUpload:(BOOL)isUpload
    allowBracketing:(BOOL)allowBracketing
       tabTransform:(iTermTabTransformTags)tabTransform
       spacesPerTab:(int)spacesPerTab {
    [self pasteString:theString
               slowly:slowly
     escapeShellChars:escapeShellChars
             isUpload:isUpload
      allowBracketing:allowBracketing
         tabTransform:tabTransform
         spacesPerTab:spacesPerTab
             progress:nil];
}

- (PasteEvent *)pasteEventWithString:(NSString *)theString
                              slowly:(BOOL)slowly
                    escapeShellChars:(BOOL)escapeShellChars
                            isUpload:(BOOL)isUpload
                     allowBracketing:(BOOL)allowBracketing
                        tabTransform:(iTermTabTransformTags)tabTransform
                        spacesPerTab:(int)spacesPerTab
                            progress:(void (^)(NSInteger))progress {
    NSUInteger bracketFlag = (allowBracketing && [_delegate pasteHelperShouldBracket]) ? kPasteFlagsBracket : 0;
    NSUInteger flags = (kPasteFlagsSanitizingNewlines |
                        kPasteFlagsRemovingUnsafeControlCodes |
                        bracketFlag);
    if (escapeShellChars) {
        flags |= kPasteFlagsEscapeSpecialCharacters;
    }
    int defaultChunkSize;
    NSTimeInterval defaultDelay;
    NSString *chunkKey;
    NSString *delayKey;
    if (slowly) {
        defaultChunkSize = 16;
        defaultDelay = 0.125;
        chunkKey = @"SlowPasteBytesPerCall";
        delayKey = @"SlowPasteDelayBetweenCalls";
    } else {
        defaultChunkSize = iTermQuickPasteBytesPerCallDefaultValue;
        defaultDelay = 0.01;
        chunkKey = @"QuickPasteBytesPerCall";
        delayKey = @"QuickPasteDelayBetweenCalls";
    }
    PasteEvent *event = [PasteEvent pasteEventWithString:theString
                                                   flags:flags
                                        defaultChunkSize:defaultChunkSize
                                                chunkKey:chunkKey
                                            defaultDelay:defaultDelay
                                                delayKey:delayKey
                                            tabTransform:tabTransform
                                            spacesPerTab:spacesPerTab
                                                   regex:nil
                                            substitution:nil
                      shouldPasteNewlinesOutsideBrackets:NO];
    event.slow = slowly;
    event.progress = progress;
    event.isUpload = isUpload;
    if (isUpload) {
        event.flags |= kPasteFlagsDisableWarnings;
    }
    return event;
}

- (void)pasteString:(NSString *)theString
             slowly:(BOOL)slowly
   escapeShellChars:(BOOL)escapeShellChars
           isUpload:(BOOL)isUpload
    allowBracketing:(BOOL)allowBracketing
       tabTransform:(iTermTabTransformTags)tabTransform
       spacesPerTab:(int)spacesPerTab
           progress:(void (^)(NSInteger))progress {
    PasteEvent *event = [self pasteEventWithString:theString
                                            slowly:slowly
                                  escapeShellChars:escapeShellChars
                                          isUpload:isUpload
                                   allowBracketing:allowBracketing
                                      tabTransform:tabTransform
                                      spacesPerTab:spacesPerTab
                                          progress:progress];
    [self tryToPasteEvent:event];
}

- (void)pasteLiteralString:(NSString *)string afterDelay:(NSTimeInterval)delay {
    PasteEvent *event = [self pasteEventWithString:string
                                            slowly:NO
                                  escapeShellChars:NO
                                          isUpload:NO
                                   allowBracketing:NO
                                      tabTransform:kTabTransformNone
                                      spacesPerTab:0
                                          progress:nil];
    // Never interrupt an unattended submit key with a multi-line paste warning.
    event.flags |= kPasteFlagsDisableWarnings;
    event.initialDelay = delay;
    RLog(@"pasteLiteralString length=%@ afterDelay=%@", @(string.length), @(delay));
    [self tryToPasteEvent:event];
}

- (void)tryToPasteEvent:(PasteEvent *)pasteEvent {
    DLog(@"-[iTermPasteHelper pasteString:flags:");
    DLog(@"length=%@, flags=%@", @(pasteEvent.string.length), @(pasteEvent.flags));
    if ([pasteEvent.string length] == 0) {
        RLog(@"Beep: Tried to paste 0-byte string. Beep.");
        NSBeep();
        return;
    }
    // A modal warning can outlive the job that requested the paste.
    const NSUInteger generation = _scheduler.generation;
    if (!(pasteEvent.flags & (kPasteFlagsCommands | kPasteFlagsDisableWarnings))) {
        if (![self maybeWarnAboutMultiLinePaste:pasteEvent]) {
            RLog(@"Multiline paste declined.");
            return;
        }
    }
    if (generation == _scheduler.generation) {
        [_scheduler submit:pasteEvent];
    }
}

- (void)enqueueEvent:(NSEvent *)event {
    [_scheduler enqueue:event];
}

- (void)enqueueOperation:(id<iTermPasteOperation>)operation {
    [_scheduler enqueueOperation:operation];
}

- (void)unblock {
    [_scheduler unblock];
}

- (void)temporaryRightStatusBarComponentDidBecomeAvailable {
    [_pasteViewManager temporaryRightStatusBarComponentDidBecomeAvailable];
}

- (BOOL)isWaitingForPrompt {
    return self.pasteContext.isBlocked;
}

// This may modify pasteEvent.string.
- (BOOL)maybeWarnAboutMultiLinePaste:(PasteEvent *)pasteEvent {
    DLog(@"Begin");
    const int limit = [iTermAdvancedSettingsModel alwaysWarnBeforePastingOverSize];
    DLog(@"limit=%@, length=%@", @(limit), @(pasteEvent.string.length));
    if (limit >= 0) {
        if (pasteEvent.string.length > limit) {
            NSNumberFormatter *numberFormatter = [[NSNumberFormatter alloc] init];
            numberFormatter.numberStyle = NSNumberFormatterDecimalStyle;
            const iTermWarningSelection selection =
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:@"OK to paste %@ characters?", [numberFormatter stringFromNumber:@(pasteEvent.string.length)]]
                                       actions:@[ @"OK", @"Cancel", @"Advanced…" ]
                                     accessory:nil
                                    identifier:@"NoSyncPasteOverCharacterLimitWarning"
                                   silenceable:kiTermWarningTypePersistent
                                       heading:@"Paste Limit Exceeded"
                                        window:self.delegate.pasteHelperViewForIndicator.window];
            switch (selection) {
                case kiTermWarningSelection0:
                    break;
                case kiTermWarningSelection1:
                    RLog(@"canceled 'ok to paste N characters': return NO");
                    return NO;
                case kiTermWarningSelection2:
                    DLog(@"chose Advanced for 'ok to paste N characters': return NO");
                    [self showAdvancedPasteWithFlags:0];
                    return NO;
                default:
                    break;
            }
        }
    }
    if (pasteEvent.flags & kPasteFlagsRemovingNewlines) {
        DLog(@"removing newlines: return YES");
        return YES;
    }

    NSCharacterSet *newlineCharacterSet =
        [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    NSRange rangeOfFirstNewline = [pasteEvent.string rangeOfCharacterFromSet:newlineCharacterSet];
    if (rangeOfFirstNewline.length == 0) {
        DLog(@"No first newline: return YES");
        return YES;
    }
    if ([iTermAdvancedSettingsModel suppressMultilinePasteWarningWhenPastingOneLineWithTerminalNewline] &&
        rangeOfFirstNewline.location == pasteEvent.string.length - 1) {
        DLog(@"suppressing multiline paste warning for one line plus newline and that condition is met: return YES");
        return YES;
    }
    BOOL atShellPrompt = [_delegate pasteHelperIsAtShellPrompt];
    if ([iTermAdvancedSettingsModel suppressMultilinePasteWarningWhenNotAtShellPrompt] &&
        !atShellPrompt) {
        DLog(@"suppress multiline paste warning when not at shell prompt and that condition is met: return YES");
        return YES;
    }
    if (pasteEvent.suppressMultilinePasteWarning) {
        DLog(@"suppress multiline paste warning is on: return YES");
        return YES;
    }
    NSArray *lines = [pasteEvent.string componentsSeparatedByRegex:@"(?:\r\n)|(?:\r)|(?:\n)"];
    NSString *theTitle;
    NSMutableArray<iTermWarningAction *> *actions = [NSMutableArray array];

    __block BOOL result = YES;
    iTermWarningAction *cancel = [iTermWarningAction warningActionWithLabel:@"Cancel"
                                                                      block:^(iTermWarningSelection selection) { result = NO; }];
    iTermWarningAction *paste = [iTermWarningAction warningActionWithLabel:@"Paste"
                                                                     block:^(iTermWarningSelection selection) { result = YES; }];
    iTermWarningAction *pasteWithoutNewline =
        [iTermWarningAction warningActionWithLabel:@"Paste Without Newline"
                                             block:^(iTermWarningSelection selection) {
            [pasteEvent trimNewlines];
            RLog(@"paste without newline selected: set result to YES");
            result = YES;
        }];

    [actions addObject:paste];
    [actions addObject:cancel];
    NSString *identifier = [iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePasteUserDefaultsKey];
    BOOL prompt = YES;
    if (lines.count > 1) {
        if (atShellPrompt) {
            theTitle = [NSString stringWithFormat:@"OK to paste %d lines at shell prompt?",
                        (int)[lines count]];
        } else {
            prompt = [iTermAdvancedSettingsModel promptForPasteWhenNotAtPrompt];
            DLog(@"set prompt to %@: there are multiple lines and we are not at the shell prompt", @(prompt));
            theTitle = [NSString stringWithFormat:@"OK to paste %d lines?",
                        (int)[lines count]];
        }
    } else {
        [actions insertObject:pasteWithoutNewline atIndex:1];
        if (atShellPrompt) {
            identifier = [iTermAdvancedSettingsModel noSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPromptUserDefaultsKey];
            theTitle = @"OK to paste one line ending in a newline at shell prompt?";
        } else {
            prompt = [iTermAdvancedSettingsModel promptForPasteWhenNotAtPrompt];
            DLog(@"set prompt to %@: pasting 0 or 1 lines and not at shell prompt", @(prompt));
            theTitle = @"OK to paste one line ending in a newline?";
        }
    }

    if (!prompt) {
        DLog(@"prompt is NO: return YES");
        return YES;
    }
    // Issue 5115
    [iTermWarning unsilenceIdentifier:identifier ifSelectionEquals:[actions indexOfObjectIdenticalTo:cancel]];
    [actions addObject:[iTermWarningAction warningActionWithLabel:@"Advanced…" block:^(iTermWarningSelection selection) {
        PTYSessionPasteFlags flags = 0;
        if (pasteEvent.slow) {
            flags |= kPTYSessionPasteSlowly;
            // The other two flags do not appear to be used
        }
        RLog(@"Advanced chosen: set result to NO");
        [self showAdvancedPasteWithFlags:flags];
        result = NO;
    }]];
    iTermWarning *warning = [[iTermWarning alloc] init];
    warning.heading = @"Confirm Multi-Line Paste";
    warning.title = theTitle;
    warning.warningActions = actions;
    warning.identifier = identifier;
    warning.warningType = kiTermWarningTypePermanentlySilenceable;
    warning.cancelLabel = @"Cancel";
    warning.window = [[self.delegate pasteHelperViewForIndicator] window];
    [warning runModal];
    DLog(@"Return result of %@", @(result));
    return result;
}

- (void)showAdvancedPasteWithFlags:(PTYSessionPasteFlags)flags {
    DLog(@"show advanced paste\n%@", [NSThread callStackSymbols]);
    PasteEvent *temporaryEvent = [self pasteEventWithString:@""
                                                     slowly:!!(flags & kPTYSessionPasteSlowly)
                                           escapeShellChars:!!(flags & kPTYSessionPasteEscapingSpecialCharacters)
                                                   isUpload:NO
                                            allowBracketing:YES
                                               tabTransform:kTabTransformNone
                                               spacesPerTab:4
                                                   progress:nil];
    PasteContext *temporaryContext = [[PasteContext alloc] initWithPasteEvent:temporaryEvent];
    const NSUInteger generation = _scheduler.generation;
    [iTermPasteSpecialWindowController showAsPanelInWindow:self.delegate.pasteHelperViewForIndicator.window
                                                 chunkSize:temporaryContext.bytesPerCall
                                        delayBetweenChunks:temporaryContext.delayBetweenCalls
                                         bracketingEnabled:[self.delegate pasteHelperShouldBracket]
                                                  encoding:[_delegate pasteHelperEncoding]
                                          canWaitForPrompt:[_delegate pasteHelperCanWaitForPrompt]
                                           isAtShellPrompt:![_delegate pasteHelperShouldWaitForPrompt]
                                        forceEscapeSymbols:!!(flags & kPTYSessionPasteEscapingSpecialCharacters)
                                                     shell:[[_delegate pasteHelperScope] shell]
                                                completion:^(PasteEvent *event) {
                                                    if (generation != self->_scheduler.generation) {
                                                        return;
                                                    }
                                                    event.suppressMultilinePasteWarning = YES;
                                                    [self tryToPasteEvent:event];
                                                }];
}

- (int)numberOfSpacesToConvertTabsTo:(NSString *)source {
    if ([source rangeOfString:@"\t"].location != NSNotFound) {
        iTermNumberOfSpacesAccessoryViewController *accessoryController =
            [[iTermNumberOfSpacesAccessoryViewController alloc] init];

        iTermWarningSelection selection =
            [iTermWarning showWarningWithTitle:@"You're about to paste a string with tabs."
                                       actions:@[ @"OK", @"Cancel", @"Convert tabs to spaces", @"Advanced…" ]
                                     accessory:accessoryController.view
                                    identifier:@"AboutToPasteTabsWithCancel"
                                   silenceable:kiTermWarningTypePermanentlySilenceable
                                        window:self.delegate.pasteHelperViewForIndicator.window];
        switch (selection) {
            case kiTermWarningSelection0:  // Paste with tabs
                return kNumberOfSpacesPerTabNoConversion;
            case kiTermWarningSelection1:  // Cancel
                return kNumberOfSpacesPerTabCancel;
            case kiTermWarningSelection2:  // Convert to spaces
                [accessoryController saveToUserDefaults];
                return accessoryController.numberOfSpaces;
            case kiTermWarningSelection3:  // Advanced
                DLog(@"You chose to use advanced paste when there are tabs");
                return kNumberOfSpacesPerTabOpenAdvancedPaste;
            default:
                return kNumberOfSpacesPerTabNoConversion;
        }
    }
    return kNumberOfSpacesPerTabNoConversion;
}

- (BOOL)dropDownPasteViewIsVisible {
    return _pasteViewManager.dropDownPasteViewIsVisible;
}

#pragma mark - iTermPasteViewManagerDelegate

- (void)pasteViewManagerDropDownPasteViewVisibilityDidChange {
    [self.delegate pasteHelperPasteViewVisibilityDidChange];
}

- (void)pasteViewManagerUserDidCancel {
    [_scheduler cancelCurrentPaste];
}

- (iTermVariableScope *)pasteViewManagerScope {
    return [self.delegate pasteHelperScope];
}

#pragma mark - Testing

- (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)aTarget
                                   selector:(SEL)aSelector
                                   userInfo:(id)userInfo
                                    repeats:(BOOL)yesOrNo {
    return [NSTimer scheduledTimerWithTimeInterval:ti
                                            target:aTarget
                                          selector:aSelector
                                          userInfo:userInfo
                                           repeats:yesOrNo];
}

@end
