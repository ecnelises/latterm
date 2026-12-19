//
//  PasteViewController.m
//  iTerm
//
//  Created by George Nachman on 3/12/13.
//
//

#import "PasteViewController.h"

#import "iTermAdvancedSettingsModel.h"
#import "NSColor+iTerm.h"
#import "PasteContext.h"
#import "PasteView.h"
#import "PseudoTerminal.h"
#import "PreferencePanel.h"
#import "SFSymbolEnum.h"

static float kAnimationDuration = 0.25;

static NSTextField *iTermMakePasteLabel(NSRect frame,
                                        NSString *title,
                                        NSControlSize controlSize,
                                        NSFont *font,
                                        NSColor *textColor) {
    NSTextField *label = [[NSTextField alloc] initWithFrame:frame];
    label.editable = NO;
    label.selectable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.focusRingType = NSFocusRingTypeNone;
    label.alignment = NSTextAlignmentCenter;
    label.controlSize = controlSize;
    label.font = font;
    label.textColor = textColor;
    label.backgroundColor = [NSColor controlColor];
    label.lineBreakMode = NSLineBreakByClipping;
    label.usesSingleLineMode = YES;
    label.stringValue = title;
    label.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    return label;
}

@implementation PasteViewController {
    NSTextField *_label;
    NSProgressIndicator *progressIndicator_;
    int totalLength_;
    PasteContext *pasteContext_;
}

@synthesize delegate = delegate_;
@synthesize remainingLength = remainingLength_;

- (instancetype)initWithContext:(PasteContext *)pasteContext
                         length:(int)length
                           mini:(BOOL)mini {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _mini = mini;
        pasteContext_ = pasteContext;
        totalLength_ = remainingLength_ = length;
        [self view];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:kRefreshTerminalNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)loadView {
    NSString *title = pasteContext_.isUpload
        ? NSLocalizedString(@"Sending…", @"Paste progress label")
        : NSLocalizedString(@"Pasting…", @"Paste progress label");

    if (_mini) {
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 334, 18)];
        container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

        NSTextField *label = iTermMakePasteLabel(
            NSMakeRect(-2, 3, 48, 11),
            title,
            NSControlSizeMini,
            [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeMini]],
            [NSColor labelColor]);

        NSProgressIndicator *progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(52, 3, 248, 12)];
        progress.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
        progress.wantsLayer = YES;
        progress.minValue = 0;
        progress.maxValue = 1;
        progress.indeterminate = NO;
        progress.controlSize = NSControlSizeSmall;
        progress.style = NSProgressIndicatorStyleBar;

        NSButton *cancelButton = [[NSButton alloc] initWithFrame:NSMakeRect(308, 1, 27, 16)];
        cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
        cancelButton.bezelStyle = NSBezelStyleRounded;
        cancelButton.image = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolXmarkCircle)
                                       accessibilityDescription:NSLocalizedString(@"Cancel", @"Cancel button")];
        cancelButton.imagePosition = NSImageOnly;
        cancelButton.controlSize = NSControlSizeMini;
        cancelButton.keyEquivalent = @"\x1b";
        cancelButton.target = self;
        cancelButton.action = @selector(cancel:);

        [container addSubview:label];
        [container addSubview:progress];
        [container addSubview:cancelButton];
        _label = label;
        progressIndicator_ = progress;
        self.view = container;
        return;
    }

    if ([iTermAdvancedSettingsModel useOldStyleDropDownViews]) {
        PasteView *container = [[PasteView alloc] initWithFrame:NSMakeRect(0, 0, 334, 29)];
        container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

        // PasteView is flipped; place subviews at their final flipped y coordinates.
        NSTextField *label = iTermMakePasteLabel(
            NSMakeRect(9, 8, 56, 14),
            title,
            NSControlSizeSmall,
            [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
            [NSColor controlTextColor]);

        NSProgressIndicator *progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(68, 4, 178, 20)];
        progress.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
        progress.minValue = 0;
        progress.maxValue = 1;
        progress.indeterminate = NO;
        progress.style = NSProgressIndicatorStyleBar;

        NSButton *cancelButton = [[NSButton alloc] initWithFrame:NSMakeRect(249, 2, 82, 28)];
        cancelButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
        cancelButton.title = NSLocalizedString(@"Cancel", @"Cancel button");
        cancelButton.bezelStyle = NSBezelStyleRounded;
        cancelButton.controlSize = NSControlSizeSmall;
        cancelButton.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        cancelButton.keyEquivalent = @"\x1b";
        cancelButton.target = self;
        cancelButton.action = @selector(cancel:);

        [container addSubview:label];
        [container addSubview:progress];
        [container addSubview:cancelButton];
        _label = label;
        progressIndicator_ = progress;
        self.view = container;
        return;
    }

    MinimalPasteView *container = [[MinimalPasteView alloc] initWithFrame:NSMakeRect(0, 0, 323, 60)];
    container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    NSTextField *label = iTermMakePasteLabel(
        NSMakeRect(26, 22, 64, 17),
        title,
        NSControlSizeRegular,
        [NSFont systemFontOfSize:[NSFont systemFontSize]],
        [NSColor textColor]);

    NSProgressIndicator *progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(96, 19, 164, 20)];
    progress.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
    progress.wantsLayer = YES;
    progress.minValue = 0;
    progress.maxValue = 1;
    progress.indeterminate = NO;
    progress.style = NSProgressIndicatorStyleBar;

    NSButton *cancelButton = [[NSButton alloc] initWithFrame:NSMakeRect(268, 13, 28, 32)];
    cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    cancelButton.bezelStyle = NSBezelStyleRounded;
    cancelButton.image = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolXmarkCircle)
                                   accessibilityDescription:NSLocalizedString(@"Cancel", @"Cancel button")];
    cancelButton.imagePosition = NSImageOnly;
    cancelButton.keyEquivalent = @"\x1b";
    cancelButton.target = self;
    cancelButton.action = @selector(cancel:);

    [container addSubview:label];
    [container addSubview:progress];
    [container addSubview:cancelButton];
    _label = label;
    progressIndicator_ = progress;
    self.view = container;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    if (_mini) {
        return;
    }
    if ([iTermAdvancedSettingsModel useOldStyleDropDownViews]) {
        return;
    }

    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowOffset = NSMakeSize(2, -2);
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
    shadow.shadowBlurRadius = 2;

    self.view.wantsLayer = YES;
    [self.view makeBackingLayer];
    self.view.shadow = shadow;
}

- (void)viewDidAppear {
    [self updateLabelColor];
}

- (void)updateLabelColor {
    PseudoTerminal* term = [[self.view window] windowController];
    if ([term isKindOfClass:[PseudoTerminal class]]) {
        _label.textColor = [term accessoryTextColorForMini:self.mini];
    }
    if (!self.mini) {
        return;
    }
    if (_label.textColor.perceivedBrightness > 0.5) {
        progressIndicator_.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    } else {
        progressIndicator_.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    }
}

- (IBAction)cancel:(id)sender {
    [delegate_ pasteViewControllerDidCancel];
}

- (void)setRemainingLength:(int)remainingLength {
    remainingLength_ = remainingLength;
    double ratio = totalLength_ > 0 ? (double)remainingLength / (double)totalLength_ : 0.0;
    [progressIndicator_ setDoubleValue:1.0 - ratio];
    [progressIndicator_ displayIfNeeded];
}

- (void)updateFrame {
    NSRect newFrame = self.view.frame;
    newFrame.origin.y = self.view.superview.frame.size.height;
    self.view.frame = newFrame;

    newFrame.origin.y += self.view.frame.size.height;
    newFrame = NSMakeRect(self.view.frame.origin.x,
                          self.view.superview.frame.size.height - self.view.frame.size.height,
                          self.view.frame.size.width,
                          self.view.frame.size.height);
    [[NSAnimationContext currentContext] setDuration:kAnimationDuration];
    self.view.frame = newFrame;
    self.view.animator.alphaValue = 1;
}

- (void)closeWithCompletion:(void (^)(void))completion {
    NSRect newFrame = self.view.frame;
    newFrame.origin.y = self.view.superview.frame.size.height;
    [[NSAnimationContext currentContext] setDuration:kAnimationDuration];
    self.view.animator.alphaValue = 0;
    [self.view performSelector:@selector(removeFromSuperview) withObject:nil afterDelay:kAnimationDuration];
    [[NSAnimationContext currentContext] setCompletionHandler:^{
        completion();
    }];
}

- (void)themeDidChange:(id)sender {
    [self updateLabelColor];
}

@end
