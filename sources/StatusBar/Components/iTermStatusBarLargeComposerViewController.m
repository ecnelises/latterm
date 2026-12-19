//
//  iTermStatusBarLargeComposerViewController.m
//  iTerm2
//
//  Created by George Nachman on 8/12/18.
//

#import "iTermStatusBarLargeComposerViewController.h"

#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSResponder+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+iTerm.h"
#import "PasteboardHistory.h"
#import "SolidColorView.h"
#import "VT100RemoteHost.h"
#import "WindowControllerInterface.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermSlowOperationGateway.h"
#import "iTermTextPopoverViewController.h"

@interface iTermComposerView : NSView<NSMenuItemValidation>
@property (nonatomic, weak) NSTextView *textView;
@end
@implementation iTermComposerView {
    NSView *_backgroundView;
}

// I have no idea at all why I have to do this, but I tried everything and it's the only way for
// Select Matches to be enabled. See also -performFindPanelAction: below. It has to be in this
// class and only this class. Can't go in the text view or even in a custom field editor for
// the search field.
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    return [_textView validateMenuItem:menuItem];
}

- (IBAction)performFindPanelAction:(id)sender {
    [_textView performFindPanelAction:sender];
}

- (NSView *)newBackgroundViewWithFrame:(NSRect)frame {
    NSVisualEffectView *myView = [[NSVisualEffectView alloc] initWithFrame:frame];
    myView.appearance = self.appearance;
    return myView;
}

- (void )viewDidMoveToWindow {
    [self updateBackgroundView];
    [super viewDidMoveToWindow];
}

- (void)updateBackgroundView {
    if ([NSStringFromClass(self.window.class) containsString:@"Popover"]) {
        NSView *privateView = [[self.window contentView] superview];
        [_backgroundView removeFromSuperview];
        _backgroundView = [self newBackgroundViewWithFrame:privateView.bounds];
        _backgroundView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [privateView addSubview:_backgroundView positioned:NSWindowBelow relativeTo:privateView];
    }
}

- (void)setAppearance:(NSAppearance *)appearance {
    if (appearance != self.appearance) {
        [super setAppearance:appearance];
        [self updateBackgroundView];
    }
}

@end

@interface iTermStatusBarLargeComposerViewController ()<NSTextViewDelegate>

@end

@interface iTermSearchPathsCacheEntry: NSObject
@property (nonatomic, copy) NSArray<NSString *> *paths;
@property (nonatomic) NSTimeInterval timestamp;
@property (nonatomic) BOOL ready;
@end

@implementation iTermSearchPathsCacheEntry
@end

@implementation iTermStatusBarLargeComposerViewController {
    IBOutlet NSButton *_help;
    IBOutlet NSView *_accessories;
    IBOutlet NSScrollView *_scrollView;
    IBOutlet NSTextField *_sendTip;

    NSInteger _completionGeneration;
    iTermTextPopoverViewController *_popoverVC;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nil bundle:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    iTermComposerView *rootView = [[iTermComposerView alloc] initWithFrame:NSMakeRect(0, 0, 620, 272)];
    rootView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    _scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(5, 19, 610, 242)];
    _scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = NO;
    _scrollView.contentView.drawsBackground = NO;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.hasVerticalScroller = NO;
    _scrollView.horizontalLineScroll = 10;
    _scrollView.horizontalPageScroll = 10;
    _scrollView.verticalLineScroll = 10;
    _scrollView.verticalPageScroll = 10;

    NSTextStorage *textStorage = [[NSTextStorage alloc] init];
    NSLayoutManager *layoutManager = [[NSLayoutManager alloc] init];
    NSTextContainer *textContainer = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(610, FLT_MAX)];
    textContainer.widthTracksTextView = YES;
    [layoutManager addTextContainer:textContainer];
    [textStorage addLayoutManager:layoutManager];

    iTermComposerTextView *textView = [[iTermComposerTextView alloc] initWithFrame:NSMakeRect(0, 0, 610, 242)
                                                                     textContainer:textContainer];
    textView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    textView.drawsBackground = NO;
    textView.backgroundColor = [NSColor clearColor];
    textView.importsGraphics = NO;
    textView.richText = NO;
    textView.verticallyResizable = YES;
    textView.horizontallyResizable = NO;
    textView.minSize = NSMakeSize(0, 242);
    textView.maxSize = NSMakeSize(FLT_MAX, FLT_MAX);
    textView.allowsUndo = YES;
    textView.automaticTextCompletionEnabled = NO;
    textView.delegate = self;

    _scrollView.documentView = textView;
    self.textView = textView;
    rootView.textView = textView;
    [rootView addSubview:_scrollView];

    _accessories = [[NSView alloc] initWithFrame:NSMakeRect(5, -1, 605, 27)];
    _accessories.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;

    _help = [[NSButton alloc] initWithFrame:NSMakeRect(-1, 5, 16, 17)];
    _help.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _help.bezelStyle = NSBezelStyleHelpButton;
    _help.title = @"";
    _help.controlSize = NSControlSizeMini;
    _help.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeMini]];
    _help.toolTip = NSLocalizedString(@"Describes how to use the composer.", @"Composer help button tooltip");
    _help.keyEquivalent = @"/";
    _help.keyEquivalentModifierMask = NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagCommand;
    _help.target = self;
    _help.action = @selector(help:);
    [_accessories addSubview:_help];

    _sendTip = [NSTextField labelWithString:NSLocalizedString(@"Press ⇧↩\u00a0to send.", @"Composer send tip")];
    _sendTip.frame = NSMakeRect(446, 6, 159, 14);
    _sendTip.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    _sendTip.alignment = NSTextAlignmentRight;
    _sendTip.lineBreakMode = NSLineBreakByTruncatingTail;
    _sendTip.font = [NSFont controlContentFontOfSize:11];
    _sendTip.textColor = [NSColor labelColor];
    _sendTip.drawsBackground = NO;
    _sendTip.focusRingType = NSFocusRingTypeNone;
    [_accessories addSubview:_sendTip];

    [rootView addSubview:_accessories];
    self.view = rootView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.textView.textColor = [NSColor textColor];
    self.textView.insertionPointColor = [NSColor textColor];
    self.textView.font = [NSFont fontWithName:@"Menlo" size:11];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(commandValidityDidChange:)
                                                 name:iTermLocalFileChecker.commandValidityDidChange
                                               object:nil];
}

- (void)commandValidityDidChange:(NSNotification *)notification {
    if ([self.textView.string containsString:notification.object]) {
        [self.textView doSyntaxHighlighting];
    }
}

- (NSMutableDictionary<NSString *, iTermSearchPathsCacheEntry *> *)cache {
    static NSMutableDictionary<NSString *, iTermSearchPathsCacheEntry *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    return cache;
}

- (IBAction)pasteOptions:(id)sender {
    NSString *content = self.textView.string;
    if (!content) {
        return;
    }
    [self.textView.composerDelegate composerTextViewSendToAdvancedPaste:content];
}

- (void)viewDidLayout {
    [self reconcileScrollPositionAfterResize];
    // Avoid overlapping text
    if (self.view.bounds.size.width < 180) {
        _sendTip.hidden = YES;
    } else {
        _sendTip.hidden = NO;
    }
}

// When the whole document fits inside the composer, the view must never be
// scrolled: the top would be clipped for no reason. But editing (and resizing)
// makes NSTextView scroll to keep the caret visible against a momentarily shorter
// clip, and NSClipView doesn’t re-clamp that offset back to zero afterward, so a
// small stale offset survives and truncates the top. Since a document that fits
// isn’t user-scrollable anyway, unconditionally pin it to the top whenever it
// fits. When it overflows (a value taller than the composer’s maximum height)
// leave the caret-driven and user scroll position alone.
- (void)reconcileScrollPositionAfterResize {
    const CGFloat clipHeight = NSHeight(_scrollView.contentView.bounds);
    const CGFloat documentHeight = NSHeight([(NSView *)_scrollView.documentView frame]);
    if (documentHeight <= clipHeight && _scrollView.contentView.bounds.origin.y != 0) {
        [self.textView scrollPoint:NSZeroPoint];
    }
}

- (void)setScope:(iTermVariableScope *)scope {
    _scope = scope;

    NSString *shell = [iTermOpenDirectory userShell];
    iTermSearchPathsCacheEntry *entry = self.cache[shell];
    if (entry) {
        if ([NSDate it_timeSinceBoot] - entry.timestamp < 60) {
            return;
        }
    } else {
        entry = [[iTermSearchPathsCacheEntry alloc] init];
        entry.timestamp = [NSDate it_timeSinceBoot];
        self.cache[shell] = entry;
    }
    [[iTermSlowOperationGateway sharedInstance] exfiltrateEnvironmentVariableNamed:@"PATH"
                                                                             shell:shell
                                                                        completion:^(NSString * _Nullable value) {
        NSArray<NSString *> *paths = [value componentsSeparatedByString:@":"];
        if (paths && !entry.ready) {
            entry.paths = paths;
            entry.ready = YES;
        }
    }];
}

- (NSString *)lineBeforeCursor {
    NSString *content = self.textView.stringExcludingPrefix;
    const NSRange selectedRange = [self.textView selectedRangeExcludingPrefix];
    if (selectedRange.location > content.length) {
        return @"";
    }

    NSInteger lowerBound = [content rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]
                                                       options:NSBackwardsSearch
                                                         range:NSMakeRange(0, selectedRange.location)].location;
    if (lowerBound == NSNotFound) {
        lowerBound = 0;
    } else {
        lowerBound += 1;
    }
    const NSInteger upperBound = selectedRange.location;
    return [content substringWithRange:NSMakeRange(lowerBound, upperBound - lowerBound)];
}

- (NSString *)textAfterCursor {
    NSString *content = self.textView.string;
    const NSRange selectedRange = [self.textView selectedRange];
    if (selectedRange.location > content.length) {
        return @"";
    }

    return [content substringFromIndex:self.textView.selectedRange.location];
}

- (NSString *)textBeforeCursor {
    NSString *content = self.textView.stringExcludingPrefix;
    const NSRange selectedRange = [self.textView selectedRangeExcludingPrefix];
    if (selectedRange.location > content.length) {
        return @"";
    }

    return [content substringToIndex:self.textView.selectedRangeExcludingPrefix.location];
}


- (NSString *)lineAtCursor {
    NSString *content = self.textView.string;
    const NSRange selectedRange = [self.textView selectedRange];
    if (selectedRange.location > content.length) {
        return @"";
    }

    NSInteger lowerBound = [content rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]
                                                       options:NSBackwardsSearch
                                                         range:NSMakeRange(0, selectedRange.location)].location;
    if (lowerBound == NSNotFound) {
        lowerBound = 0;
    } else {
        lowerBound += 1;
    }
    NSInteger upperBound = [content rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]
                                                    options:0
                                                      range:NSMakeRange(lowerBound, content.length - lowerBound)].location;
    if (upperBound == NSNotFound) {
        upperBound = content.length;
    }
    return [content substringWithRange:NSMakeRange(lowerBound, upperBound - lowerBound)];
}

- (IBAction)help:(id)sender {
    [_popoverVC.popover close];
    _popoverVC = [[iTermTextPopoverViewController alloc] init];
    _popoverVC.popover.behavior = NSPopoverBehaviorTransient;
    [_popoverVC view];
    _popoverVC.textView.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    _popoverVC.textView.drawsBackground = NO;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    const CGFloat tabStop = 75;
    style.tabStops = @[ [[NSTextTab alloc] initWithType:NSLeftTabStopType location:tabStop],
                        [[NSTextTab alloc] initWithType:NSLeftTabStopType location:tabStop * 2] ];
    style.defaultTabInterval = tabStop;
    _popoverVC.textView.defaultParagraphStyle = style;

    NSArray<NSString*> *lines = @[
        @"^⇧↑\tAdd cursor above",
        @"^⇧↓\tAdd cursor below",
        @"^⇧-click\tAdd cursor",
        @"⌥-drag\tAdd cursors"
    ];
    lines = [lines arrayByAddingObjectsFromArray:@[
        @"⌘F\tOpen Find bar",
        @"⌥⌘V\tOpen in Advanced Paste",
        @"⌘-click\tOpen in explainshell.com",
        @"⇧↩\tSend contents or selection",
        @"⌥⇧↩\tSend command at cursor",
        @"⌥↩\tEnqueue command at cursor"
    ]];
    [_popoverVC appendString:[lines componentsJoinedByString:@"\n"]];
    [_popoverVC.textView.textStorage addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0, _popoverVC.textView.textStorage.string.length)];
    [_popoverVC sizeToFit];
    [_popoverVC.popover showRelativeToRect:_help.bounds
                                    ofView:_help
                             preferredEdge:NSRectEdgeMaxY];
}

#pragma mark - NSTextViewDelegate

- (void)textViewDidChangeSelection:(NSNotification *)notification {
    if (self.textView.isSettingSuggestion) {
        return;
    }
    _completionGeneration += 1;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.textView setSuggestion:nil];
    });
}

// NOTE: This must not change the suggestion directly. It has to do it in dispatch_async because
// otherwise NSTextView throws exceptions.
- (void)textDidChange:(NSNotification *)notification {
    DLog(@"textDidChange - pre");
    [_delegate largeComposerViewControllerTextDidChange:self];
    DLog(@"textDidChange - post");
    _completionGeneration += 1;
    if (self.textView.isSettingSuggestion) {
        return;
    }
    [self.textView setSuggestion:nil];
    [self.textView setCompletions:@[] prefix:@""];
    if (!self.textView.isDoingSyntaxHighlighting) {
        [self.textView doSyntaxHighlighting];
    }

    NSString *command = [self lineBeforeCursor];
    if (command.length == 0) {
        return;
    }
    NSString *textAfterCursor = [self textAfterCursor];
    if (command.length > 0 &&
        ![command endsWithWhitespace] &&
        textAfterCursor.length > 0 &&
        ![textAfterCursor beginsWithWhitespace]) {
        return;
    }

    __weak __typeof(self) weakSelf = self;
    __block NSInteger generation = 0;
    generation = [self fetchCompletionsForCommand:command
                                       fullPrefix:[self textBeforeCursor]
                                       fullSuffix:[self textAfterCursor]
                                         explicit:NO
                                      earlyResult:^iTermCompletionItem *(NSArray<iTermCompletionItem *> *early) {
        return [weakSelf setEarlyResult:early prefix:command];
    }
                                       completion:^(BOOL suggestionOnly,
                                                    NSArray<iTermCompletionItem *> *completions) {
        [weakSelf didFetchCompletions:completions
                           generation:generation
                       suggestionOnly:suggestionOnly
                               prefix:command];
    }];
}

- (void)fetchCompletions {
    // This is the explicitly requested by user code path
    NSString *command = [self lineBeforeCursor];

    __weak __typeof(self) weakSelf = self;
    __block NSInteger generation = 0;
    generation = [self fetchCompletionsForCommand:command
                                       fullPrefix:[self textBeforeCursor]
                                       fullSuffix:[self textAfterCursor]
                                         explicit:YES
                                      earlyResult:^iTermCompletionItem *(NSArray<iTermCompletionItem *> *early) {
        return [weakSelf setEarlyResult:early prefix:command];
    }
                                    completion:^(BOOL _suggestionOnly,
                                                 NSArray<iTermCompletionItem *> *completions) {
        [weakSelf didFetchCompletions:completions
                           generation:generation
                       suggestionOnly:NO
                               prefix:command];
    }];
}

- (void)didFetchCompletions:(NSArray<iTermCompletionItem *> *)completions
                 generation:(NSInteger)generation
             suggestionOnly:(BOOL)suggestionOnly
                     prefix:(NSString *)prefix {
    DLog(@"didFetchCompletion with suggestionOnly=%@", @(suggestionOnly));
    if (!completions) {
        DLog(@"No completions so set suggestion to nil");
        [self.textView setCompletions:@[] prefix:@""];
        [self.textView setSuggestion:nil];
        return;
    }
    [self didFindCompletions:completions
               forGeneration:generation
              suggestionOnly:suggestionOnly
                      prefix:prefix];
}

// If completions is nil then autocomplete is not supported.
- (NSInteger)fetchCompletionsForCommand:(NSString *)command
                             fullPrefix:(NSString *)fullPrefix
                             fullSuffix:(NSString *)fullSuffix
                               explicit:(BOOL)explicit
                            earlyResult:(iTermCompletionItem * (^)(NSArray<iTermCompletionItem *> *))earlyResult
                             completion:(void (^)(BOOL suggestionOnly,
                                                  NSArray<iTermCompletionItem *> *))completionBlock {
    const BOOL autocompleteSupported = [self.delegate largeComposerViewControllerShouldFetchSuggestions:self forHost:self.host tmuxController:self.tmuxController];
    if (!autocompleteSupported) {
        DLog(@"Autocomplete not supported");
        completionBlock(YES, nil);
        return 0;
    }

    DLog(@"Autocomplete is supported");
    NSArray<NSString *> *words = [command componentsInShellCommand];
    // If the command ends with whitespace then we're not in the first word but words will have one element because it ignores trailing whitespce, so append a placeholder character and then count words.
    const BOOL onFirstWord = [[[command stringByAppendingString:@"X"] componentsInShellCommand] count] < 2;
    NSString *const prefix = [command hasSuffix:@" "] ? @"" : words.lastObject;
    const NSInteger generation = ++_completionGeneration;
    NSArray<NSString *> *directories;
    if (onFirstWord) {
        DLog(@"On first word");
        if (self.host.isLocalhost) {
            DLog(@"On localhost");
            NSString *shell = [iTermOpenDirectory userShell];
            iTermSearchPathsCacheEntry *entry = self.cache[shell];
            NSArray<NSString *> *paths = nil;
            if (entry.ready) {
                paths = entry.paths;
            }
            directories = paths ?: @[NSHomeDirectory()];
        } else {
            DLog(@"On remote host %@", self.host);
            directories = [[self.delegate largeComposerViewController:self
                                           valueOfEnvironmentVariable:@"PATH"] componentsSeparatedByString:@":"];
        }
        if ([command containsString:@"/"] && directories.count > 0) {
            directories = [@[self.workingDirectory] arrayByAddingObjectsFromArray:directories];
        }
    } else {
        directories = @[self.workingDirectory ?: NSHomeDirectory()];
    }

    __weak __typeof(self) weakSelf = self;
    iTermSuggestionRequest *request = [[iTermSuggestionRequest alloc] initWithPrefix:prefix
                                                                          fullPrefix:fullPrefix
                                                                          fullSuffix:fullSuffix
                                                                         directories:directories
                                                                    workingDirectory:self.workingDirectory
                                                                          executable:onFirstWord
                                                                               limit:explicit ? 256 : 64
                                                              startActivityIndicator:^{
        if (explicit) {
            [weakSelf.textView startActivityIndicator];
        }
    }
                                                                         earlyResult:^iTermCompletionItem *(NSArray<iTermCompletionItem *> *early) {
        return earlyResult(early);
    }

                                                                          completion:^(BOOL suggestionOnly,
                                                                                       NSArray<iTermCompletionItem *> *items) {
        DLog(@"iTermStatusBarLargeComposerViewController got suggestions");
        completionBlock(suggestionOnly, items ?: @[]);
    }];
    [self.delegate largeComposerViewController:self
                              fetchSuggestions:request
                                 byUserRequest:explicit];
    return generation;
}

- (iTermCompletionItem *)setEarlyResult:(NSArray<iTermCompletionItem *> *)files
                                 prefix:(NSString *)prefix {
    NSArray<iTermCompletionItem *> *completions =
    [files mapWithBlock:^id _Nullable(iTermCompletionItem *item) {
            NSString *escaped = [item.value stringWithBackslashEscapedShellCharactersIncludingNewlines:YES];
            return [[iTermCompletionItem alloc] initWithValue:escaped
                                                       detail:item.detail
                                                         kind:item.kind];
        }];
    if (completions.count == 0) {
        DLog(@"No completions");
        return nil;
    }
    // Pick the shortest suggestion because otherwise it's hard to traverse a deep path since the
    // suggestion will make it easy to skip over intermediate folders.
    NSString *suggestion = [[completions mapWithBlock:^id _Nullable(iTermCompletionItem *item) {
        return item.value;
    }] longestCommonStringPrefix];
    if (suggestion.length > 0) {
        self.textView.suggestion = suggestion;
        return [[iTermCompletionItem alloc] initWithValue:suggestion
                                                   detail:[prefix stringByAppendingString:suggestion]
                                                     kind:iTermCompletionItemKindFile];
    }
    return nil;
}

- (void)didFindCompletions:(NSArray<iTermCompletionItem *> *)filenameCompletions
             forGeneration:(NSInteger)generation
            suggestionOnly:(BOOL)suggestionOnly
                    prefix:(NSString *)prefix {
    DLog(@"didFindCompletions");
    // Escape filename completions.
    NSArray<iTermCompletionItem *> *completions =
    [filenameCompletions mapWithBlock:^id _Nullable(iTermCompletionItem *item) {
        return [item mapValue:^NSString * _Nonnull(NSString *filename) {
            return [filename stringWithBackslashEscapedShellCharactersIncludingNewlines:YES];
        }];
    }];

    if (generation != _completionGeneration) {
        DLog(@"Generation is out of date");
        return;
    }
    if (completions.count == 0) {
        DLog(@"No completions");
        [self.textView setCompletions:@[] prefix:@""];
        return;
    }
    // Pick the shortest suggestion because otherwise it's hard to traverse a deep path since the
    // suggestion will make it easy to skip over intermediate folders.
    NSString *suggestion = [[completions mapWithBlock:^id _Nullable(iTermCompletionItem *item) {
        return item.value;
    }] longestCommonStringPrefix];
    if (!suggestionOnly) {
        if (suggestion.length == 0) {
            suggestion = completions.firstObject.value;
        }
        if (filenameCompletions.count > 0) {
            suggestion = filenameCompletions[0].value;
        }
    }
    self.textView.suggestion = suggestion;
    if (suggestionOnly) {
        [self.textView setCompletions:@[] prefix:@""];
    } else {
        [self.textView setCompletions:completions prefix:prefix];
    }
}

- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (self.textView.hasSuggestion &&
        commandSelector == @selector(insertTab:)) {
        [self.textView acceptSuggestion];
        return YES;
    }

    if (commandSelector == @selector(deleteForward:) ||
        commandSelector == @selector(deleteBackward:) ||
        commandSelector == @selector(deleteBackwardByDecomposingPreviousCharacter:) ||
        commandSelector == @selector(deleteWordForward:) ||
        commandSelector == @selector(deleteWordBackward:) ||
        commandSelector == @selector(deleteToBeginningOfLine:) ||
        commandSelector == @selector(deleteToEndOfLine:) ||
        commandSelector == @selector(deleteToBeginningOfParagraph:) ||
        commandSelector == @selector(deleteToEndOfParagraph:) ||
        commandSelector == @selector(deleteToMark:)) {
        [self.textView setSuggestion:nil];
        [self.textView doSyntaxHighlighting];
    }

    return NO;
}

- (void)setHideAccessories:(BOOL)hideAccessories {
    _hideAccessories = hideAccessories;
    _accessories.hidden = hideAccessories;
    _textView.autoMode = hideAccessories;

    if (hideAccessories) {
        const CGFloat sideMargin = 0;
        const CGFloat topMargin = 0;
        _scrollView.frame = NSMakeRect(sideMargin,
                                       topMargin,
                                       self.view.frame.size.width - sideMargin * 2,
                                       self.view.frame.size.height - topMargin * 2);
    } else {
        const CGFloat sideMargin = 5;
        const CGFloat topMargin = 11;
        const CGFloat bottomMargin = 19;
        _scrollView.frame = NSMakeRect(sideMargin,
                                       bottomMargin,
                                       self.view.frame.size.width - sideMargin * 2,
                                       self.view.frame.size.height - topMargin - bottomMargin);
    }
}

@end
