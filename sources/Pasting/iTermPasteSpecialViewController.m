//
//  iTermPasteSpecialViewController.m
//  iTerm2
//
//  Created by George Nachman on 11/30/14.
//
//

#import "iTermPasteSpecialViewController.h"
#import "iTerm2SharedARC-Swift.h"
#import "NSTextField+iTerm.h"
#import "PasteEvent.h"

typedef struct {
    double min;
    double max;
    double visualCenter;
} iTermFloatingRange;

#define DASHES @"\u2010-\u2015\u207b\u208b\u2212\u2e3a\u2e3b\ufe58\ufe63\uff0d\u00ad"
#define DOUBLE_QUOTES @"\u201c-\u201f\u301d-\u301f\uff02"
#define SINGLE_QUOTES @"\u2018-\u201b\uff07"

NSString *const kPasteSpecialViewControllerUnicodePunctuationRegularExpression =
    @"[" DASHES DOUBLE_QUOTES SINGLE_QUOTES @"]";
NSString *const kPasteSpecialViewControllerUnicodeDashesRegularExpression =
    @"[" DASHES @"]";
NSString *const kPasteSpecialViewControllerUnicodeDoubleQuotesRegularExpression =
    @"[" DOUBLE_QUOTES @"]";
NSString *const kPasteSpecialViewControllerUnicodeSingleQuotesRegularExpression =
    @"[" SINGLE_QUOTES @"]";


static iTermFloatingRange kChunkSizeRange = { 1, 1024 * 1024, 1024 };
static iTermFloatingRange kDelayRange = { 0.001, 10, .01 };

// Keys for string encoding
static NSString *const kChunkSize = @"ChunkSize";
static NSString *const kDelayBetweenChunks = @"Delay";
static NSString *const kNumberOfSpacesPerTab = @"TabStopSize";
static NSString *const kSelectedTabTransform = @"TabTransform";
static NSString *const kShouldConvertNewlines = @"ConvertNewlines";
static NSString *const kShouldRemoveNewlines = @"RemoveNewlines";
static NSString *const kShouldEscapeShellCharsWithBackslash = @"EscapeForShell";
static NSString *const kShouldRemoveControlCodes = @"RemoveControls";
static NSString *const kShouldUseBracketedPasteMode = @"BracketAllowed";
static NSString *const kShouldBase64Encode = @"Base64";
static NSString *const kShouldConvertUnicodePunctuation = @"ConvertUnicodePunctuation";
static NSString *const kShouldWaitForPrompts = @"WaitForPrompts";
static NSString *const kShouldUseRegexSubstitution = @"UseRegexSubstitution";
static NSString *const kRegularExpression = @"Regex";
static NSString *const kSubstitution = @"Substitution";

@interface iTermPasteSpecialViewController()<NSTextFieldDelegate>
@end

@implementation iTermPasteSpecialViewController {
    BOOL _didApplyTerminalLayout;
    IBOutlet NSTextField *_spacesPerTab;
    IBOutlet NSButton *_escapeShellCharsWithBackslash;
    IBOutlet NSButton *_removeControlCodes;
    IBOutlet NSButton *_bracketedPasteMode;
    IBOutlet NSMatrix *_tabTransform;
    IBOutlet NSButton *_convertNewlines;
    IBOutlet NSButton *_removeNewlines;
    IBOutlet NSButton *_base64Encode;
    IBOutlet NSButton *_useRegexSubstitution;
    IBOutlet NSTextField *_regex;
    IBOutlet NSTextField *_substitution;
    IBOutlet NSButton *_waitForPrompts;
    IBOutlet NSButton *_convertUnicodePunctuation;
    IBOutlet NSSlider *_chunkSizeSlider;
    IBOutlet NSSlider *_delayBetweenChunksSlider;
    IBOutlet NSTextField *_chunkSizeLabel;
    IBOutlet NSTextField *_delayBetweenChunksLabel;
    IBOutlet NSStepper *_stepper;
    IBOutlet NSTextField *_icuRegexHelpLabel;  // Warning: this gets removed from superview in awakeFromNib.
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    return self;
}

- (NSButton *)makeCheckboxWithTitle:(NSString *)title
                              frame:(NSRect)frame
                            toolTip:(NSString *)toolTip
                              state:(NSControlStateValue)state {
    NSButton *button = [NSButton checkboxWithTitle:title
                                            target:self
                                            action:@selector(settingChanged:)];
    button.frame = frame;
    button.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    button.state = state;
    if (toolTip) {
        button.toolTip = toolTip;
    }
    return button;
}

- (NSTextField *)makeLabelWithTitle:(NSString *)title
                              frame:(NSRect)frame
                               font:(NSFont *)font
                        controlSize:(NSControlSize)controlSize {
    NSTextField *label = [NSTextField labelWithString:title];
    label.frame = frame;
    label.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    label.lineBreakMode = NSLineBreakByClipping;
    label.font = font;
    label.controlSize = controlSize;
    return label;
}

- (NSSlider *)makeSliderWithFrame:(NSRect)frame action:(SEL)action {
    NSSlider *slider = [[NSSlider alloc] initWithFrame:frame];
    slider.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    slider.sliderType = NSSliderTypeLinear;
    slider.continuous = YES;
    slider.minValue = 0;
    slider.maxValue = 1;
    slider.doubleValue = 1;
    slider.tickMarkPosition = NSTickMarkPositionBelow;
    slider.numberOfTickMarks = 11;
    slider.allowsTickMarkValuesOnly = YES;
    slider.target = self;
    slider.action = action;
    return slider;
}

- (void)loadView {
    NSView *rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 444, 383)];
    rootView.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    NSFont *systemFont = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    NSFont *boldFont = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    NSFont *miniFont = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeMini]];

    // Top enclosure: Transforms
    iTermTerminalModeEnclosure *transformsEnclosure =
        [[iTermTerminalModeEnclosure alloc] initWithFrame:NSMakeRect(0, 300, 246, 83)];
    transformsEnclosure.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [transformsEnclosure addSubview:[self makeLabelWithTitle:@"Transforms"
                                                       frame:NSMakeRect(-2, 66, 78, 17)
                                                        font:boldFont
                                                 controlSize:NSControlSizeRegular]];

    NSButtonCell *radioPrototype = [[NSButtonCell alloc] init];
    [radioPrototype setButtonType:NSButtonTypeRadio];
    radioPrototype.alignment = NSTextAlignmentLeft;
    radioPrototype.font = systemFont;
    _tabTransform = [[NSMatrix alloc] initWithFrame:NSMakeRect(0, 0, 171, 58)
                                               mode:NSRadioModeMatrix
                                          prototype:radioPrototype
                                       numberOfRows:3
                                    numberOfColumns:1];
    _tabTransform.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _tabTransform.allowsEmptySelection = NO;
    _tabTransform.cellSize = NSMakeSize(171, 18);
    _tabTransform.intercellSpacing = NSMakeSize(4, 2);
    _tabTransform.backgroundColor = [NSColor controlColor];
    NSArray<NSString *> *tabTitles = @[ @"Paste with tabs",
                                        @"Convert tabs to spaces:",
                                        @"Escape tabs with ^V" ];
    for (NSInteger row = 0; row < 3; row++) {
        NSButtonCell *cell = [_tabTransform cellAtRow:row column:0];
        cell.title = tabTitles[row];
        cell.tag = row;
        cell.state = (row == 0) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    _tabTransform.target = self;
    _tabTransform.action = @selector(settingChanged:);
    [transformsEnclosure addSubview:_tabTransform];

    _spacesPerTab = [[NSTextField alloc] initWithFrame:NSMakeRect(174, 18, 31, 22)];
    _spacesPerTab.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _spacesPerTab.editable = YES;
    _spacesPerTab.selectable = YES;
    _spacesPerTab.bordered = YES;
    _spacesPerTab.bezeled = YES;
    _spacesPerTab.bezelStyle = NSTextFieldSquareBezel;
    _spacesPerTab.drawsBackground = YES;
    _spacesPerTab.font = systemFont;
    _spacesPerTab.stringValue = @"100";
    _spacesPerTab.cell.sendsActionOnEndEditing = YES;
    _spacesPerTab.delegate = self;
    [transformsEnclosure addSubview:_spacesPerTab];

    _stepper = [[NSStepper alloc] initWithFrame:NSMakeRect(209, 15, 19, 27)];
    _stepper.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _stepper.minValue = 0;
    _stepper.maxValue = 100;
    _stepper.continuous = YES;
    _stepper.target = self;
    _stepper.action = @selector(stepperDidChange:);
    [transformsEnclosure addSubview:_stepper];
    [rootView addSubview:transformsEnclosure];

    // Standalone transform checkboxes
    _convertNewlines = [self makeCheckboxWithTitle:@"Convert CRLF and LF to CR"
                                             frame:NSMakeRect(-2, 274, 195, 18)
                                           toolTip:@"Both DOS and UNIX newlines are generally not used as input. CR is standard."
                                             state:NSControlStateValueOn];
    [rootView addSubview:_convertNewlines];

    _escapeShellCharsWithBackslash = [self makeCheckboxWithTitle:@"Escape shell characters with \\"
                                                           frame:NSMakeRect(235, 274, 207, 18)
                                                         toolTip:nil
                                                           state:NSControlStateValueOn];
    [rootView addSubview:_escapeShellCharsWithBackslash];

    _removeNewlines = [self makeCheckboxWithTitle:@"Remove newlines"
                                            frame:NSMakeRect(-2, 248, 130, 18)
                                          toolTip:@"Both DOS and UNIX newlines are generally not used as input. CR is standard."
                                            state:NSControlStateValueOn];
    [rootView addSubview:_removeNewlines];

    _convertUnicodePunctuation = [self makeCheckboxWithTitle:@"Convert Unicode punctuation"
                                                       frame:NSMakeRect(235, 248, 203, 18)
                                                     toolTip:@"Converts various forms of quotation marks and dashes to their ASCII equivalents."
                                                       state:NSControlStateValueOn];
    [rootView addSubview:_convertUnicodePunctuation];

    _base64Encode = [self makeCheckboxWithTitle:@"Base-64 encode"
                                          frame:NSMakeRect(-2, 222, 124, 18)
                                        toolTip:nil
                                          state:NSControlStateValueOn];
    [rootView addSubview:_base64Encode];

    // Middle enclosure: Bracketed paste mode & Remove unsafe control codes
    iTermTerminalModeEnclosure *safetyEnclosure =
        [[iTermTerminalModeEnclosure alloc] initWithFrame:NSMakeRect(0, 178, 441, 36)];
    safetyEnclosure.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _bracketedPasteMode = [self makeCheckboxWithTitle:@"Bracketed paste mode"
                                                frame:NSMakeRect(-2, 19, 162, 18)
                                              toolTip:@"This is enabled when the running app has sent an escape code to turn on “bracketed paste mode.” The pasted string will be “bracketed” by escape codes indicating the text within is from a paste operation."
                                                state:NSControlStateValueOn];
    [safetyEnclosure addSubview:_bracketedPasteMode];

    _removeControlCodes = [self makeCheckboxWithTitle:@"Remove unsafe control codes"
                                                frame:NSMakeRect(235, 19, 206, 18)
                                              toolTip:@"Tab, line feed, form feed, and carriage return are the only “safe” control codes."
                                                state:NSControlStateValueOn];
    [safetyEnclosure addSubview:_removeControlCodes];
    [rootView addSubview:safetyEnclosure];

    // Regex substitution row
    _useRegexSubstitution = [self makeCheckboxWithTitle:@"Replace"
                                                  frame:NSMakeRect(-2, 158, 71, 18)
                                                toolTip:nil
                                                  state:NSControlStateValueOff];
    [rootView addSubview:_useRegexSubstitution];

    _regex = [[NSTextField alloc] initWithFrame:NSMakeRect(77, 156, 149, 22)];
    _regex.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _regex.editable = YES;
    _regex.selectable = YES;
    _regex.bordered = YES;
    _regex.bezeled = YES;
    _regex.bezelStyle = NSTextFieldSquareBezel;
    _regex.drawsBackground = YES;
    _regex.font = systemFont;
    _regex.placeholderString = @"Regular Expression";
    _regex.cell.sendsActionOnEndEditing = YES;
    _regex.delegate = self;
    [rootView addSubview:_regex];

    [rootView addSubview:[self makeLabelWithTitle:@"with"
                                            frame:NSMakeRect(227, 158, 30, 17)
                                             font:systemFont
                                      controlSize:NSControlSizeRegular]];

    _substitution = [[NSTextField alloc] initWithFrame:NSMakeRect(258, 156, 178, 22)];
    _substitution.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _substitution.editable = YES;
    _substitution.selectable = YES;
    _substitution.bordered = YES;
    _substitution.bezeled = YES;
    _substitution.bezelStyle = NSTextFieldSquareBezel;
    _substitution.drawsBackground = YES;
    _substitution.font = systemFont;
    _substitution.placeholderString = @"Substitution";
    _substitution.cell.sendsActionOnEndEditing = YES;
    _substitution.delegate = self;
    [rootView addSubview:_substitution];

    _icuRegexHelpLabel = [self makeLabelWithTitle:@"ICU regular expression syntax"
                                            frame:NSMakeRect(66, 142, 182, 12)
                                             font:miniFont
                                      controlSize:NSControlSizeMini];
    [rootView addSubview:_icuRegexHelpLabel];

    [rootView addSubview:[self makeLabelWithTitle:@"Use $1, $2, etc. for capture groups"
                                            frame:NSMakeRect(256, 143, 182, 11)
                                             font:miniFont
                                      controlSize:NSControlSizeMini]];
    [rootView addSubview:[self makeLabelWithTitle:@"Respects vim escape sequences"
                                            frame:NSMakeRect(256, 131, 182, 11)
                                             font:miniFont
                                      controlSize:NSControlSizeMini]];

    // Bottom enclosure: Speed
    iTermTerminalModeEnclosure *speedEnclosure =
        [[iTermTerminalModeEnclosure alloc] initWithFrame:NSMakeRect(0, 0, 444, 123)];
    speedEnclosure.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    [speedEnclosure addSubview:[self makeLabelWithTitle:@"Speed"
                                                  frame:NSMakeRect(-2, 106, 46, 17)
                                                   font:boldFont
                                            controlSize:NSControlSizeRegular]];

    [speedEnclosure addSubview:[self makeLabelWithTitle:@"Chunk Size:"
                                                  frame:NSMakeRect(-2, 81, 78, 17)
                                                   font:systemFont
                                            controlSize:NSControlSizeRegular]];
    _chunkSizeLabel = [self makeLabelWithTitle:@"1.2 kB"
                                         frame:NSMakeRect(76, 81, 128, 17)
                                          font:systemFont
                                   controlSize:NSControlSizeRegular];
    [speedEnclosure addSubview:_chunkSizeLabel];

    _chunkSizeSlider = [self makeSliderWithFrame:NSMakeRect(-2, 51, 206, 25)
                                          action:@selector(chunkSizeDidChange:)];
    [speedEnclosure addSubview:_chunkSizeSlider];

    [speedEnclosure addSubview:[self makeLabelWithTitle:@"1 byte"
                                                  frame:NSMakeRect(-2, 38, 38, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];
    [speedEnclosure addSubview:[self makeLabelWithTitle:@"1 kB"
                                                  frame:NSMakeRect(88, 38, 25, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];
    [speedEnclosure addSubview:[self makeLabelWithTitle:@"1 MB"
                                                  frame:NSMakeRect(176, 38, 28, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];

    [speedEnclosure addSubview:[self makeLabelWithTitle:@"Interchunk Delay:"
                                                  frame:NSMakeRect(235, 81, 112, 17)
                                                   font:systemFont
                                            controlSize:NSControlSizeRegular]];
    _delayBetweenChunksLabel = [self makeLabelWithTitle:@"150 ms"
                                                  frame:NSMakeRect(351, 81, 95, 17)
                                                   font:systemFont
                                            controlSize:NSControlSizeRegular];
    [speedEnclosure addSubview:_delayBetweenChunksLabel];

    _delayBetweenChunksSlider = [self makeSliderWithFrame:NSMakeRect(235, 51, 206, 25)
                                                   action:@selector(delayBetweenChunksDidChange:)];
    [speedEnclosure addSubview:_delayBetweenChunksSlider];

    [speedEnclosure addSubview:[self makeLabelWithTitle:@"1 ms"
                                                  frame:NSMakeRect(235, 38, 38, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];
    [speedEnclosure addSubview:[self makeLabelWithTitle:@"100 ms"
                                                  frame:NSMakeRect(319, 38, 38, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];
    [speedEnclosure addSubview:[self makeLabelWithTitle:@"10 sec"
                                                  frame:NSMakeRect(408, 38, 34, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];

    _waitForPrompts = [self makeCheckboxWithTitle:@"Wait for shell prompt before pasting each line"
                                            frame:NSMakeRect(0, 12, 302, 18)
                                          toolTip:nil
                                            state:NSControlStateValueOff];
    [speedEnclosure addSubview:_waitForPrompts];

    [speedEnclosure addSubview:[self makeLabelWithTitle:@"Requires terminal-reported prompt metadata"
                                                  frame:NSMakeRect(20, 0, 213, 11)
                                                   font:miniFont
                                            controlSize:NSControlSizeMini]];
    [rootView addSubview:speedEnclosure];

    self.view = rootView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _delayBetweenChunksSlider.minValue = log(kDelayRange.min);
    _delayBetweenChunksSlider.maxValue = log(kDelayRange.max);

    _chunkSizeSlider.minValue = log(kChunkSizeRange.min);
    _chunkSizeSlider.maxValue = log(kChunkSizeRange.max);

    self.delayBetweenChunks = kDelayRange.visualCenter;
    self.chunkSize = kChunkSizeRange.visualCenter;

    [_icuRegexHelpLabel replaceWithHyperlinkTo:[NSURL URLWithString:@"https://iterm2.com/regex"]];
    _icuRegexHelpLabel = nil;
}

- (void)applyTerminalLayout {
    if (_didApplyTerminalLayout) {
        return;
    }
    _didApplyTerminalLayout = YES;
    NSSize shrinkage;
    (void)[self.view setVisibilityForHiddenModeEnclosures:NO
                               sharedProfilesEnclosures:false
                                           stateStorage:[NSMutableDictionary dictionary]
                                              shrinkage:&shrinkage];
    NSRect frame = self.view.frame;
    frame.size.height -= shrinkage.height;
    frame.size.width -= shrinkage.width;
    self.view.frame = frame;
}

// TODO: When 10.7 support is dropped use NSByteCountFormatter
- (NSString *)descriptionForByteSize:(double)chunkSize {
    NSArray *units = @[ @"", @"k", @"M", @"G", @"T" , @"P", @"E", @"Z", @"Y" ];
    int multiplier = 1024;
    int exponent = 0;

    while (chunkSize >= multiplier && exponent < units.count) {
        chunkSize /= multiplier;
        exponent++;
    }
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    [formatter setMaximumFractionDigits:2];
    [formatter setNumberStyle:NSNumberFormatterDecimalStyle];
    NSString *description = [NSString stringWithFormat:@"%@ %@B",
                             [formatter stringFromNumber:@(chunkSize)],
                             units[exponent]];
    return description;
}

- (NSString *)descriptionForDuration:(NSTimeInterval)duration {
    NSString *units;
    double multiplier;
    if (duration < 0.00001) {
        units = @"µs";
        multiplier = 0.00001;
    } else if (duration < 1) {
        units = @"ms";
        multiplier = 0.001;
    } else if (duration < 60) {
        units = @"sec";
        multiplier = 1;
    } else {
        units = @"min";
        multiplier = 60;
    }

    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    [formatter setMaximumFractionDigits:2];
    [formatter setNumberStyle:NSNumberFormatterDecimalStyle];
    NSString *description = [NSString stringWithFormat:@"%@ %@",
                             [formatter stringFromNumber:@(duration / multiplier)],
                             units];
    return description;
}

- (float)floatValueForChunkSize {
    return log(_chunkSize);
}

- (float)floatValueForDelayBetweenChunks {
    return log(_delayBetweenChunks);
}

#pragma mark - Actions

- (IBAction)chunkSizeDidChange:(id)sender {
    _chunkSize = exp([sender floatValue]);
    _chunkSizeLabel.stringValue = [self descriptionForByteSize:_chunkSize];
    [_delegate pasteSpecialViewSpeedDidChange];
}

- (IBAction)delayBetweenChunksDidChange:(id)sender {
    _delayBetweenChunks = exp([sender floatValue]);
    _delayBetweenChunksLabel.stringValue = [self descriptionForDuration:_delayBetweenChunks];
    [_delegate pasteSpecialViewSpeedDidChange];
}

- (BOOL)controlIsTransform:(NSControl *)control {
    return (control != _bracketedPasteMode &&
            control != _waitForPrompts &&
            control != _chunkSizeSlider &&
            control != _delayBetweenChunksSlider);
}

- (IBAction)settingChanged:(id)sender {
    _spacesPerTab.enabled = (_tabTransform.enabled &&
                             _tabTransform.selectedTag == kTabTransformConvertToSpaces);
    _convertNewlines.enabled = (_removeNewlines.state != NSControlStateValueOn);
    _regex.enabled = self.shouldUseRegexSubstitution;
    _substitution.enabled = self.shouldUseRegexSubstitution;
    if ([self controlIsTransform:sender]) {
        [_delegate pasteSpecialTransformDidChange];
    }
}

- (IBAction)stepperDidChange:(id)sender {
    NSStepper *stepper = sender;
    _spacesPerTab.integerValue = stepper.integerValue;
    [_delegate pasteSpecialTransformDidChange];
}

#pragma mark - NSTextField Delegate

- (void)controlTextDidChange:(NSNotification *)notification {
    if ([notification object] == _regex || [notification object] == _substitution) {
        [_delegate pasteSpecialTransformDidChange];
    } else {
        _spacesPerTab.integerValue = MAX(0, MIN(100, _spacesPerTab.integerValue));
        _stepper.integerValue = _spacesPerTab.integerValue;
    }
}

#pragma mark - Properties

- (int)numberOfSpacesPerTab {
    return _spacesPerTab.integerValue;
}

- (void)setNumberOfSpacesPerTab:(int)numberOfSpacesPerTab {
    _spacesPerTab.integerValue = numberOfSpacesPerTab;
    _stepper.integerValue = numberOfSpacesPerTab;
}

- (void)setEnableTabTransforms:(BOOL)enableTabTransforms {
    _tabTransform.enabled = enableTabTransforms;
    _spacesPerTab.enabled = enableTabTransforms;
    _stepper.enabled = enableTabTransforms;
}

- (BOOL)areTabTransformsEnabled {
    return _tabTransform.enabled;
}

- (void)setSelectedTabTransform:(NSInteger)selectedTabTransform {
    [_tabTransform selectCellWithTag:selectedTabTransform];
}

- (NSInteger)selectedTabTransform {
    return _tabTransform.selectedTag;
}

- (void)setEnableConvertNewlines:(BOOL)enableConvertNewlines {
    _convertNewlines.enabled = enableConvertNewlines;
}

- (BOOL)isConvertNewlinesEnabled {
    return _convertNewlines.enabled;
}

- (void)setEnableRemoveNewlines:(BOOL)enableRemoveNewlines {
    _removeNewlines.enabled = enableRemoveNewlines;
}

- (BOOL)isRemoveNewlinesEnabled {
    return _removeNewlines.enabled;
}

- (void)setEnableConvertUnicodePunctuation:(BOOL)enableConvertUnicodePunctuation {
    _convertUnicodePunctuation.enabled = enableConvertUnicodePunctuation;
}

- (BOOL)isConvertUnicodePunctuationEnabled {
    return _convertUnicodePunctuation.enabled;
}

- (void)setShouldConvertUnicodePunctuation:(BOOL)shouldConvertUnicodePunctuation {
    _convertUnicodePunctuation.state = shouldConvertUnicodePunctuation ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldConvertUnicodePunctuation {
    return _convertUnicodePunctuation.state == NSControlStateValueOn;
}

- (void)setShouldConvertNewlines:(BOOL)shouldConvertNewlines {
    _convertNewlines.state = shouldConvertNewlines ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldConvertNewlines {
    return _convertNewlines.state == NSControlStateValueOn;
}

- (void)setShouldRemoveNewlines:(BOOL)shouldRemoveNewlines {
    _removeNewlines.state = shouldRemoveNewlines ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldRemoveNewlines {
    return _removeNewlines.state == NSControlStateValueOn;
}

- (void)setEnableEscapeShellCharsWithBackslash:(BOOL)enableEscapeShellCharsWithBackslash {
    _escapeShellCharsWithBackslash.enabled = enableEscapeShellCharsWithBackslash;
}

- (BOOL)isEscapeShellCharsWithBackslashEnabled {
    return _escapeShellCharsWithBackslash.enabled;
}

- (void)setShouldEscapeShellCharsWithBackslash:(BOOL)shouldEscapeShellCharsWithBackslash {
    _escapeShellCharsWithBackslash.state = shouldEscapeShellCharsWithBackslash ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldEscapeShellCharsWithBackslash {
    return _escapeShellCharsWithBackslash.state == NSControlStateValueOn;
}

- (void)setDelayBetweenChunks:(NSTimeInterval)delayBetweenChunks {
    _delayBetweenChunks = delayBetweenChunks;
    _delayBetweenChunksLabel.stringValue = [self descriptionForDuration:_delayBetweenChunks];
    _delayBetweenChunksSlider.floatValue = log(_delayBetweenChunks);
}

- (void)setChunkSize:(int)chunkSize {
    _chunkSize = chunkSize;
    _chunkSizeLabel.stringValue = [self descriptionForByteSize:_chunkSize];
    _chunkSizeSlider.floatValue = log(_chunkSize);
}

- (void)setEnableRemoveControlCodes:(BOOL)enableRemoveControlCodes {
    _removeControlCodes.enabled = enableRemoveControlCodes;
}

- (BOOL)isRemoveControlCodesEnabled {
    return _removeControlCodes.enabled;
}

- (void)setShouldRemoveControlCodes:(BOOL)shouldRemoveControlCodes {
    _removeControlCodes.state = shouldRemoveControlCodes ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldRemoveControlCodes {
    return _removeControlCodes.state == NSControlStateValueOn;
}

- (void)setEnableBracketedPaste:(BOOL)enableBracketedPaste {
    _bracketedPasteMode.enabled = enableBracketedPaste;
}

- (BOOL)isBracketedPasteEnabled {
    return _bracketedPasteMode.enabled;
}

- (void)setShouldUseBracketedPasteMode:(BOOL)shouldUseBracketedPasteMode {
    _bracketedPasteMode.state = shouldUseBracketedPasteMode ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldUseBracketedPasteMode {
    return _bracketedPasteMode.state == NSControlStateValueOn;
}

- (void)setEnableBase64:(BOOL)enableBase64 {
    _base64Encode.enabled = enableBase64;
}

- (BOOL)isBase64Enabled {
    return _base64Encode.enabled;
}

- (void)setShouldBase64Encode:(BOOL)shouldBase64Encode {
    _base64Encode.state = shouldBase64Encode ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)shouldBase64Encode {
    return _base64Encode.state == NSControlStateValueOn;
}

- (void)setEnableUseRegexSubstitution:(BOOL)enableRegexSubstitution {
    _useRegexSubstitution.enabled = enableRegexSubstitution;
}

- (BOOL)isUseRegexSubstitutionEnabled {
    return _useRegexSubstitution.enabled;
}

- (void)setShouldUseRegexSubstitution:(BOOL)shouldUseRegexSubstitution {
    _useRegexSubstitution.state = shouldUseRegexSubstitution ? NSControlStateValueOn : NSControlStateValueOff;
    _regex.enabled = shouldUseRegexSubstitution;
    _substitution.enabled = shouldUseRegexSubstitution;
}

- (BOOL)shouldUseRegexSubstitution {
    return _useRegexSubstitution.state == NSControlStateValueOn;
}

- (void)setEnableWaitForPrompt:(BOOL)enableWaitForPrompt {
    _waitForPrompts.enabled = enableWaitForPrompt;
}

- (BOOL)isWaitForPromptEnabled {
    return _waitForPrompts.enabled;
}

- (BOOL)shouldWaitForPrompt {
    return _waitForPrompts.state == NSControlStateValueOn;
}

- (void)setShouldWaitForPrompt:(BOOL)shouldWaitForPrompt {
    _waitForPrompts.state = shouldWaitForPrompt ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)setSubstitutionString:(NSString *)substitutionString {
    _substitution.stringValue = substitutionString;
}

- (NSString *)substitutionString {
    return _substitution.stringValue;
}

- (void)setRegexString:(NSString *)regexString {
    _regex.stringValue = regexString;
}

- (NSString *)regexString {
    return _regex.stringValue;
}

- (NSString *)stringEncodedSettings {
    NSDictionary *dict =
        @{ kChunkSize: @(self.chunkSize),
           kDelayBetweenChunks: @(self.delayBetweenChunks),
           kNumberOfSpacesPerTab: @(self.numberOfSpacesPerTab),
           kSelectedTabTransform: @(self.selectedTabTransform),
           kShouldConvertNewlines: @(self.shouldConvertNewlines),
           kShouldRemoveNewlines: @(self.shouldRemoveNewlines),
           kShouldConvertUnicodePunctuation: @(self.shouldConvertUnicodePunctuation),
           kShouldEscapeShellCharsWithBackslash: @(self.shouldEscapeShellCharsWithBackslash),
           kShouldRemoveControlCodes: @(self.shouldRemoveControlCodes),
           kShouldUseBracketedPasteMode: @(self.shouldUseBracketedPasteMode),
           kShouldBase64Encode: @(self.shouldBase64Encode),
           kShouldUseRegexSubstitution: @(self.shouldUseRegexSubstitution),
           kRegularExpression: self.regexString ?: @"",
           kSubstitution: self.substitutionString ?: @"",
           kShouldWaitForPrompts: @(self.shouldWaitForPrompt)
         };
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:dict
                                                       options:0
                                                         error:nil];
    return [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
}

+ (NSString *)descriptionForCodedSettings:(NSString *)jsonString {
    NSData *jsonData = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL];
    iTermTabTransformTags tabTransform = [dict[kSelectedTabTransform] integerValue];
    NSMutableArray *components = [NSMutableArray array];

    if ([dict[kShouldBase64Encode] boolValue]) {
        [components addObject:@"Base64"];
    }
    if ([dict[kShouldWaitForPrompts] boolValue]) {
        [components addObject:@"WaitForPrompts"];
    }

    if (tabTransform == kTabTransformConvertToSpaces) {
        [components addObject:[NSString stringWithFormat:@"Tabs->%@ spcs", dict[kNumberOfSpacesPerTab]]];
    } else if (tabTransform == kTabTransformEscapeWithCtrlV) {
        [components addObject:@"^V+Tab"];
    }

    double delay = [dict[kDelayBetweenChunks] doubleValue];
    if (delay > 1) {
        [components addObject:@"V.Slow"];
    } else if (delay > 0.25) {
        [components addObject:@"Slow"];
    } else if ([dict[kChunkSize] integerValue] > 100000) {
        [components addObject:@"HugeChunks"];
    }

    if ([dict[kShouldEscapeShellCharsWithBackslash] boolValue]) {
        [components addObject:@"\\Escape"];
    }

    if (![dict[kShouldRemoveControlCodes] boolValue]) {
        [components addObject:@"UnsafeControls"];
    }

    if (![dict[kShouldUseBracketedPasteMode] boolValue]) {
        [components addObject:@"BracketingOff"];
    }

    if (![dict[kShouldConvertNewlines] boolValue]) {
        [components addObject:@"NoCRLFConversion"];
    }

    if ([dict[kShouldRemoveNewlines] boolValue]) {
        [components addObject:@"RemoveNewlines"];
    }

    if ([dict[kShouldConvertUnicodePunctuation] boolValue]) {
        [components addObject:@"ConvertPunctuation"];
    }

    if ([dict[kShouldUseRegexSubstitution] boolValue]) {
        [components addObject:[NSString stringWithFormat:@"s/%@/%@/g",
                               dict[kRegularExpression] ?: @"",
                               dict[kSubstitution] ?: @""]];
    }
    return [components componentsJoinedByString:@", "];
}

- (void)loadSettingsFromString:(NSString *)jsonString {
    NSData *jsonData = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL];
    self.chunkSize = [dict[kChunkSize] integerValue];
    self.delayBetweenChunks = [dict[kDelayBetweenChunks] doubleValue];
    self.numberOfSpacesPerTab = [dict[kNumberOfSpacesPerTab] integerValue];
    self.selectedTabTransform = [dict[kSelectedTabTransform] integerValue];
    self.shouldConvertNewlines = [dict[kShouldConvertNewlines] boolValue];
    self.shouldRemoveNewlines = [dict[kShouldRemoveNewlines] boolValue];
    self.shouldConvertUnicodePunctuation = [dict[kShouldConvertUnicodePunctuation] boolValue];
    self.shouldEscapeShellCharsWithBackslash = [dict[kShouldEscapeShellCharsWithBackslash] boolValue];
    self.shouldRemoveControlCodes = [dict[kShouldRemoveControlCodes] boolValue];
    self.shouldUseBracketedPasteMode = [dict[kShouldUseBracketedPasteMode] boolValue];
    self.shouldBase64Encode = [dict[kShouldBase64Encode] boolValue];
    self.shouldUseRegexSubstitution = [dict[kShouldUseRegexSubstitution] boolValue];
    if (self.shouldUseRegexSubstitution) {
        self.regexString = dict[kRegularExpression] ?: @"";
        self.substitutionString = dict[kSubstitution] ?: @"";
    }
    self.shouldWaitForPrompt = [dict[kShouldWaitForPrompts] boolValue];
}

+ (PasteEvent *)pasteEventForConfig:(NSString *)jsonConfig string:(NSString *)string {
    NSData *jsonData = [jsonConfig dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *dict = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL];

    int chunkSize = [dict[kChunkSize] integerValue];
    NSTimeInterval delayBetweenChunks = [dict[kDelayBetweenChunks] doubleValue];
    int numberOfSpacesPerTab = [dict[kNumberOfSpacesPerTab] integerValue];
    iTermTabTransformTags selectedTabTransform = [dict[kSelectedTabTransform] integerValue];
    BOOL shouldConvertNewlines = [dict[kShouldConvertNewlines] boolValue];
    BOOL shouldRemoveNewlines = [dict[kShouldRemoveNewlines] boolValue];
    BOOL shouldEscapeShellCharsWithBackslash = [dict[kShouldEscapeShellCharsWithBackslash] boolValue];
    BOOL shouldRemoveControlCodes = [dict[kShouldRemoveControlCodes] boolValue];
    BOOL shouldUseBracketedPasteMode = [dict[kShouldUseBracketedPasteMode] boolValue];
    BOOL shouldBase64Encode = [dict[kShouldBase64Encode] boolValue];
    BOOL shouldUseRegexSubstitution = [dict[kShouldUseRegexSubstitution] boolValue];
    BOOL shouldWaitForPrompt = [dict[kShouldWaitForPrompts] boolValue];
    BOOL shouldConvertUnicodePunctuation = [dict[kShouldConvertUnicodePunctuation] boolValue];

    NSUInteger flags = 0;
    if (shouldConvertNewlines) {
        flags |= kPasteFlagsSanitizingNewlines;
    }
    if (shouldRemoveNewlines) {
        flags |= kPasteFlagsRemovingNewlines;
    }
    if (shouldEscapeShellCharsWithBackslash) {
        flags |= kPasteFlagsEscapeSpecialCharacters;
    }
    if (shouldRemoveControlCodes) {
        flags |= kPasteFlagsRemovingUnsafeControlCodes;
    }
    if (shouldUseBracketedPasteMode) {
        flags |= kPasteFlagsBracket;
    }
    if (shouldBase64Encode) {
        flags |= kPasteFlagsBase64Encode;
    }
    if (shouldWaitForPrompt) {
        flags |= kPasteFlagsCommands;
    }
    if (shouldConvertUnicodePunctuation) {
        flags |= kPasteFlagsConvertUnicodePunctuation;
    }
    if (shouldUseRegexSubstitution) {
        flags |= kPasteFlagsUseRegexSubstitution;
    }
    PasteEvent *pasteEvent = [PasteEvent pasteEventWithString:string
                                                        flags:flags
                                             defaultChunkSize:chunkSize
                                                     chunkKey:nil
                                                 defaultDelay:delayBetweenChunks
                                                     delayKey:nil
                                                 tabTransform:selectedTabTransform
                                                 spacesPerTab:numberOfSpacesPerTab
                                                        regex:dict[kRegularExpression] ?: @""
                                                 substitution:dict[kSubstitution] ?: @""
                           shouldPasteNewlinesOutsideBrackets:NO];
    return pasteEvent;
}

- (iTermPasteFlags)flags {
    NSUInteger flags = 0;
    if (self.shouldConvertNewlines) {
        flags |= kPasteFlagsSanitizingNewlines;
    }
    if (self.shouldRemoveNewlines) {
        flags |= kPasteFlagsRemovingNewlines;
    }
    if (self.shouldEscapeShellCharsWithBackslash) {
        flags |= kPasteFlagsEscapeSpecialCharacters;
    }
    if (self.shouldRemoveControlCodes) {
        flags |= kPasteFlagsRemovingUnsafeControlCodes;
    }
    if (self.shouldUseBracketedPasteMode) {
        flags |= kPasteFlagsBracket;
    }
    if (self.shouldBase64Encode) {
        flags |= kPasteFlagsBase64Encode;
    }
    if (self.shouldWaitForPrompt) {
        flags |= kPasteFlagsCommands;
    }
    if (self.shouldConvertUnicodePunctuation) {
        flags |= kPasteFlagsConvertUnicodePunctuation;
    }
    if (self.shouldUseRegexSubstitution) {
        flags |= kPasteFlagsUseRegexSubstitution;
    }
    return flags;
}

@end
