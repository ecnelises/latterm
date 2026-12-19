//
//  AdvancedWorkingDirectoryWindowController.m
//  iTerm
//
//  Created by George Nachman on 4/14/14.
//
//

#import "AdvancedWorkingDirectoryWindowController.h"
#import "ITAddressBookMgr.h"
#import "iTermProfilePreferences.h"

static const NSInteger kCustomDirectoryTag = 0;
static const NSInteger kHomeDirectoryTag = 1;
static const NSInteger kRecycleDirectoryTag = 2;

@implementation AdvancedWorkingDirectoryWindowController {
    // Advanced working dir sheet
    IBOutlet NSMatrix* _windowDirectoryType;
    IBOutlet NSTextField* _windowDirectory;
    IBOutlet NSMatrix* _tabDirectoryType;
    IBOutlet NSTextField* _tabDirectory;
    IBOutlet NSMatrix* _paneDirectoryType;
    IBOutlet NSTextField* _paneDirectory;
}

- (instancetype)init {
    const NSRect contentRect = NSMakeRect(230, 120, 485, 421);
    const NSWindowStyleMask styleMask = (NSWindowStyleMaskTitled |
                                         NSWindowStyleMaskClosable |
                                         NSWindowStyleMaskDocModalWindow);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:contentRect
                                                styleMask:styleMask
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    self = [super initWithWindow:panel];
    if (self) {
        panel.title = NSLocalizedString(@"Advanced Working Directory Settings", @"Advanced working directory sheet title");
        panel.releasedWhenClosed = NO;

        NSView *contentView = panel.contentView;

        [contentView addSubview:[self makeSectionLabelWithTitle:NSLocalizedString(@"Working Directory for New Windows", @"Advanced working directory section")
                                                          frame:NSMakeRect(17, 384, 248, 17)]];
        _windowDirectoryType = [self makeDirectoryMatrixWithFrame:NSMakeRect(20, 318, 240, 58)];
        _windowDirectory = [self makeDirectoryFieldWithFrame:NSMakeRect(108, 317, 357, 22)];
        _windowDirectoryType.nextKeyView = _windowDirectory;
        [contentView addSubview:_windowDirectoryType];
        [contentView addSubview:_windowDirectory];

        [contentView addSubview:[self makeSeparatorWithFrame:NSMakeRect(12, 296, 453, 5)]];

        [contentView addSubview:[self makeSectionLabelWithTitle:NSLocalizedString(@"Working Directory for New Tabs", @"Advanced working directory section")
                                                          frame:NSMakeRect(17, 263, 220, 17)]];
        _tabDirectoryType = [self makeDirectoryMatrixWithFrame:NSMakeRect(20, 197, 240, 58)];
        _tabDirectory = [self makeDirectoryFieldWithFrame:NSMakeRect(108, 196, 357, 22)];
        _tabDirectoryType.nextKeyView = _tabDirectory;
        [contentView addSubview:_tabDirectoryType];
        [contentView addSubview:_tabDirectory];

        [contentView addSubview:[self makeSeparatorWithFrame:NSMakeRect(12, 170, 453, 5)]];

        [contentView addSubview:[self makeSectionLabelWithTitle:NSLocalizedString(@"Working Directory for New Split Panes", @"Advanced working directory section")
                                                          frame:NSMakeRect(17, 137, 270, 17)]];
        _paneDirectoryType = [self makeDirectoryMatrixWithFrame:NSMakeRect(20, 71, 240, 58)];
        _paneDirectory = [self makeDirectoryFieldWithFrame:NSMakeRect(108, 70, 357, 22)];
        _paneDirectoryType.nextKeyView = _paneDirectory;
        [contentView addSubview:_paneDirectoryType];
        [contentView addSubview:_paneDirectory];

        NSButton *okButton = [NSButton buttonWithTitle:NSLocalizedString(@"OK", @"Button title")
                                                target:self
                                                action:@selector(ok:)];
        okButton.frame = NSMakeRect(369, 12, 96, 32);
        okButton.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
        okButton.keyEquivalent = @"\r";
        [contentView addSubview:okButton];
    }
    return self;
}

- (NSTextField *)makeSectionLabelWithTitle:(NSString *)title frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:title];
    label.frame = frame;
    label.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    label.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    label.lineBreakMode = NSLineBreakByClipping;
    return label;
}

- (NSMatrix *)makeDirectoryMatrixWithFrame:(NSRect)frame {
    NSButtonCell *prototype = [[NSButtonCell alloc] init];
    [prototype setButtonType:NSButtonTypeRadio];
    prototype.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    prototype.alignment = NSTextAlignmentLeft;
    prototype.imagePosition = NSImageLeft;

    NSMatrix *matrix = [[NSMatrix alloc] initWithFrame:frame
                                                  mode:NSRadioModeMatrix
                                             prototype:prototype
                                          numberOfRows:3
                                       numberOfColumns:1];
    matrix.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    matrix.allowsEmptySelection = NO;
    matrix.cellSize = NSMakeSize(240, 18);
    matrix.intercellSpacing = NSMakeSize(4, 2);

    NSButtonCell *homeCell = [matrix cellAtRow:0 column:0];
    homeCell.title = NSLocalizedString(@"Home directory", @"Working directory option");
    homeCell.tag = kHomeDirectoryTag;

    NSButtonCell *recycleCell = [matrix cellAtRow:1 column:0];
    recycleCell.title = NSLocalizedString(@"Reuse previous session’s directory", @"Working directory option");
    recycleCell.tag = kRecycleDirectoryTag;

    NSButtonCell *customCell = [matrix cellAtRow:2 column:0];
    customCell.title = NSLocalizedString(@"Directory:", @"Working directory option");
    customCell.tag = kCustomDirectoryTag;

    [matrix selectCellWithTag:kHomeDirectoryTag];
    return matrix;
}

- (NSTextField *)makeDirectoryFieldWithFrame:(NSRect)frame {
    NSTextField *field = [[NSTextField alloc] initWithFrame:frame];
    field.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    field.bezeled = YES;
    field.bezelStyle = NSTextFieldSquareBezel;
    field.editable = YES;
    field.selectable = YES;
    field.drawsBackground = YES;
    field.focusRingType = NSFocusRingTypeNone;
    field.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    field.textColor = [NSColor controlTextColor];
    field.backgroundColor = [NSColor textBackgroundColor];
    field.cell.scrollable = YES;
    field.cell.sendsActionOnEndEditing = YES;
    field.lineBreakMode = NSLineBreakByClipping;
    return field;
}

- (NSBox *)makeSeparatorWithFrame:(NSRect)frame {
    NSBox *box = [[NSBox alloc] initWithFrame:frame];
    box.boxType = NSBoxSeparator;
    box.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    return box;
}

- (NSArray<NSString *> *)allKeys {
    return @[ KEY_AWDS_WIN_OPTION,
              KEY_AWDS_WIN_DIRECTORY,
              KEY_AWDS_TAB_OPTION,
              KEY_AWDS_TAB_DIRECTORY,
              KEY_AWDS_PANE_OPTION,
              KEY_AWDS_PANE_DIRECTORY ];
}

#pragma mark - Actions

- (IBAction)ok:(id)sender {
    NSMutableDictionary *dict = [_profile mutableCopy];

    dict[KEY_AWDS_WIN_OPTION] = [self valueForTag:_windowDirectoryType.selectedTag];
    dict[KEY_AWDS_TAB_OPTION] = [self valueForTag:_tabDirectoryType.selectedTag];
    dict[KEY_AWDS_PANE_OPTION] = [self valueForTag:_paneDirectoryType.selectedTag];

    dict[KEY_AWDS_WIN_DIRECTORY] = [_windowDirectory stringValue];
    dict[KEY_AWDS_TAB_DIRECTORY] = [_tabDirectory stringValue];
    dict[KEY_AWDS_PANE_DIRECTORY] = [_paneDirectory stringValue];

    self.profile = dict;
    [self.window.sheetParent endSheet:self.window];
}

#pragma mark - Private

- (void)setAdvancedBookmarkMatrix:(NSMatrix *)matrix withValue:(NSString *)value {
    if ([value isEqualToString:kProfilePreferenceInitialDirectoryCustomValue]) {
        [matrix selectCellWithTag:kCustomDirectoryTag];
    } else if ([value isEqualToString:kProfilePreferenceInitialDirectoryRecycleValue]) {
        [matrix selectCellWithTag:kRecycleDirectoryTag];
    } else {
        [matrix selectCellWithTag:kHomeDirectoryTag];
    }
}

- (void)safelySetStringValue:(NSString *)value in:(NSTextField *)field {
    [field setStringValue:value ?: @""];
}

- (NSString *)valueForTag:(NSInteger)tag {
    switch (tag) {
        case kCustomDirectoryTag:
            return kProfilePreferenceInitialDirectoryCustomValue;

        case kRecycleDirectoryTag:
            return kProfilePreferenceInitialDirectoryRecycleValue;

        case kHomeDirectoryTag:
        default:
            return kProfilePreferenceInitialDirectoryHomeValue;

   }
}

- (void)setProfile:(NSDictionary *)profile {
    _profile = [profile copy];
    [self setAdvancedBookmarkMatrix:_windowDirectoryType
                          withValue:[_profile objectForKey:KEY_AWDS_WIN_OPTION]];
    [self safelySetStringValue:[_profile objectForKey:KEY_AWDS_WIN_DIRECTORY]
                            in:_windowDirectory];

    [self setAdvancedBookmarkMatrix:_tabDirectoryType
                          withValue:[_profile objectForKey:KEY_AWDS_TAB_OPTION]];
    [self safelySetStringValue:[_profile objectForKey:KEY_AWDS_TAB_DIRECTORY]
                            in:_tabDirectory];

    [self setAdvancedBookmarkMatrix:_paneDirectoryType
                          withValue:[_profile objectForKey:KEY_AWDS_PANE_OPTION]];
    [self safelySetStringValue:[_profile objectForKey:KEY_AWDS_PANE_DIRECTORY]
                            in:_paneDirectory];
}

@end
