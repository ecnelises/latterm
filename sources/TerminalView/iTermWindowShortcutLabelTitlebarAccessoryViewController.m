//
//  iTermWindowShortcutLabelTitlebarAccessoryViewController.m
//  iTerm2
//
//  Created by George Nachman on 12/11/14.
//
//

#import "iTermWindowShortcutLabelTitlebarAccessoryViewController.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermPreferences.h"
#import "ITAddressBookMgr.h"
#import "NSStringITerm.h"
#import "TerminalTabBarView.h"

@interface iTermWindowShortcutLabelTitlebarAccessoryViewController()<iTermTitleBarAccessoryViewController>
@end

@implementation iTermWindowShortcutLabelTitlebarAccessoryViewController {
    NSTextField *_label;
}

- (instancetype)init {
    return [self initWithNibName:nil bundle:nil];
}

- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        self.layoutAttribute = NSLayoutAttributeRight;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(modifiersDidChange:)
                                                     name:kPSMModifierChangedNotification
                                                   object:nil];
    }
    return self;
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 65, 22)];
    container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 7, 56, 17)];
    label.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    label.editable = NO;
    label.selectable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.cell.scrollable = YES;
    label.lineBreakMode = NSLineBreakByClipping;
    label.alignment = NSTextAlignmentRight;
    label.font = [NSFont titleBarFontOfSize:[NSFont systemFontSize]];
    label.textColor = [NSColor windowFrameTextColor];
    label.backgroundColor = [NSColor controlColor];
    label.stringValue = @"";

    [container addSubview:label];
    _label = label;
    self.view = container;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setOrdinal:(int)ordinal {
    _ordinal = ordinal;
    [self updateLabel];
}

- (void)viewDidLayout {
    // The accessory height changes when the tab bar moves in or out of the
    // title bar. Keep the label aligned with the title baseline.
    const CGFloat containerHeight = self.view.frame.size.height;
    NSRect frame = _label.frame;
    CGFloat yOffset = 21;

    // On macOS 26, adjust position to align with title baseline
    if (@available(macOS 26, *)) {
        switch (self.titlebarStyle) {
            case iTermTitlebarStyleRegular:
                yOffset += 3;  // Move down by 3 points for regular theme
                break;
            case iTermTitlebarStyleMinimal:
                // Minimal theme doesn't use titlebar accessory - handled in iTermRootTerminalView
            case iTermTitlebarStyleCompact:
            case iTermTitlebarStyleNone:
                break;
        }
    }

    frame.origin.y = containerHeight - yOffset;
    _label.frame = frame;
}
- (void)updateLabel {
    [self view];  // Ensure the label exists.
    BOOL deemphasized;
    NSString *string = [self.class stringForOrdinal:_ordinal deemphasized:&deemphasized];
    if (!deemphasized) {
        _label.stringValue = string;
    } else {
        NSMutableParagraphStyle *paragraphStyle = [[NSMutableParagraphStyle alloc] init];
        paragraphStyle.alignment = NSTextAlignmentRight;
        NSDictionary *attributes = @{ NSFontAttributeName: _label.font,
                                      NSForegroundColorAttributeName: [NSColor lightGrayColor],
                                      NSParagraphStyleAttributeName: paragraphStyle };
        _label.attributedStringValue = [[NSAttributedString alloc] initWithString:string
                                                                        attributes:attributes];
    }
}

+ (NSString *)stringForOrdinal:(int)ordinal deemphasized:(out BOOL *)deemphasized {
    NSString *mods = [self.class modifiersString];
    if (ordinal == 0) {
        *deemphasized = NO;
        return @"";
    } else if (ordinal >= 10 || !mods) {
        *deemphasized = YES;
        return [@(ordinal) stringValue];
    } else {
        *deemphasized = NO;
        return [NSString stringWithFormat:@"%@%d", mods, ordinal];
    }
}

+ (NSString *)modifiersString {
    switch ([iTermPreferences intForKey:kPreferenceKeySwitchWindowModifier]) {
        case kPreferenceModifierTagNone:
            return nil;

        case kPreferencesModifierTagEitherCommand:
            return [NSString stringForModifiersWithMask:NSEventModifierFlagCommand];

        case kPreferencesModifierTagEitherOption:
            return [NSString stringForModifiersWithMask:NSEventModifierFlagOption];

        case kPreferencesModifierTagCommandAndOption:
            return [NSString stringForModifiersWithMask:(NSEventModifierFlagCommand | NSEventModifierFlagOption)];

        case kPreferencesModifierTagLegacyRightControl:
            return [NSString stringForModifiersWithMask:NSEventModifierFlagControl];
    }

    return @"";
}

+ (iTermTitlebarStyle)titlebarStyleForWindowType:(int)windowType {
    switch (windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
            return iTermTitlebarStyleRegular;

        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return iTermTitlebarStyleCompact;

        default:
            return iTermTitlebarStyleNone;
    }
}

- (void)setIsMain:(BOOL)value {
    _isMain = value;
    [self updateTextColor];
}

- (void)updateTextColor {
    if (!_label) {
        [self loadViewIfNeeded];
    }
    NSString *closest = [_label.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameDarkAqua, NSAppearanceNameAqua]];
    _label.textColor = [NSColor windowFrameTextColor];
    if ([closest isEqualToString:NSAppearanceNameDarkAqua]) {
        self.view.alphaValue = 0.5;
    } else {
        self.view.alphaValue = 1.0;
    }
}

- (void)modifiersDidChange:(NSNotification *)notification {
    [self updateLabel];
}

- (BOOL)needsFullScreenMinHeight {
    return NO;
}

@end
