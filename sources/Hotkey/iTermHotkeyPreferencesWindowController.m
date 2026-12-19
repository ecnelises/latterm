#import "iTermHotkeyPreferencesWindowController.h"
#import "iTerm2SharedARC-Swift.h"

#import "iTermCarbonHotKeyController.h"
#import "iTermShortcutInputView.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSStringITerm.h"

@interface iTermHotkeyPreferencesWindowController()<iTermShortcutInputViewDelegate, NSTableViewDelegate, NSTableViewDataSource>
@property(nonatomic, copy) NSString *pendingExplanation;
@end

@implementation iTermHotkeyPreferencesWindowController {
    IBOutlet iTermShortcutInputView *_hotKey;
    IBOutlet NSButton *_ok;
    IBOutlet NSTextField *_explanation;
    IBOutlet NSTextField *_duplicateWarning;
    IBOutlet NSTextField *_duplicateWarningForModifierActivation;

    IBOutlet NSButton *_activateWithModifier;
    IBOutlet NSPopUpButton *_modifierActivation;

    // Check boxes
    IBOutlet NSButton *_pinned;
    IBOutlet NSButton *_showAutoHiddenWindowOnAppActivation;
    IBOutlet NSButton *_animate;
    IBOutlet NSButton *_floats;

    // Radio buttons
    IBOutlet NSButton *_doNotShowOnDockClick;
    IBOutlet NSButton *_alwaysShowOnDockClick;
    IBOutlet NSButton *_showIfNoWindowsOpenOnDockClick;

    IBOutlet NSButton *_editAdditionalButton;
    IBOutlet NSButton *_removeAdditional;
    IBOutlet NSPanel *_editAdditionalWindow;
    IBOutlet NSTableView *_tableView;
    NSMutableArray<iTermShortcut *> *_mutableShortcuts;  // Model for _tableView. Only nonnil while additional shortcuts sheet is open.
}

- (instancetype)init {
    return [super initWithWindow:nil];
}

- (NSNibName)windowNibName {
    return NSStringFromClass([self class]);
}

- (void)loadWindow {
    NSWindowStyleMask mainStyle = (NSWindowStyleMaskTitled |
                                   NSWindowStyleMaskClosable |
                                   NSWindowStyleMaskMiniaturizable |
                                   NSWindowStyleMaskUtilityWindow |
                                   NSWindowStyleMaskDocModalWindow);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(272, 172, 578, 399)
                                                styleMask:mainStyle
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.title = @"HotKey Window Preferences";
    panel.restorable = NO;
    panel.hidesOnDeactivate = YES;
    panel.titlebarAppearsTransparent = YES;
    panel.releasedWhenClosed = NO;

    NSView *content = panel.contentView;

    _explanation = [NSTextField wrappingLabelWithString:@"When you press the hotkey bound to this profile a dedicated window will show or hide. Each profile with a hotkey controls its own Hotkey Window."];
    _explanation.frame = NSMakeRect(18, 351, 525, 28);
    _explanation.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _explanation.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    _explanation.controlSize = NSControlSizeSmall;
    _explanation.focusRingType = NSFocusRingTypeNone;
    [content addSubview:_explanation];

    NSTextField *hotkeyLabel = [NSTextField labelWithString:@"Hotkey:"];
    hotkeyLabel.frame = NSMakeRect(18, 323, 122, 17);
    hotkeyLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    hotkeyLabel.alignment = NSTextAlignmentRight;
    hotkeyLabel.focusRingType = NSFocusRingTypeNone;
    [content addSubview:hotkeyLabel];

    _hotKey = [[iTermShortcutInputView alloc] initWithFrame:NSMakeRect(146, 321, 137, 22)];
    _hotKey.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _hotKey.focusRingType = NSFocusRingTypeNone;
    _hotKey.leaderAllowed = NO;
    _hotKey.purpose = @"as a hotkey";
    _hotKey.shortcutDelegate = self;
    [content addSubview:_hotKey];

    _duplicateWarning = [NSTextField labelWithString:@"⚠️ Another profile uses this shortcut"];
    _duplicateWarning.frame = NSMakeRect(289, 324, 254, 17);
    _duplicateWarning.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _duplicateWarning.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    _duplicateWarning.focusRingType = NSFocusRingTypeNone;
    [content addSubview:_duplicateWarning];

    _activateWithModifier = [NSButton checkboxWithTitle:@"Double-tap key:" target:self action:@selector(settingChanged:)];
    _activateWithModifier.frame = NSMakeRect(21, 291, 119, 18);
    _activateWithModifier.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _activateWithModifier.alignment = NSTextAlignmentRight;
    [content addSubview:_activateWithModifier];

    _modifierActivation = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(144, 287, 142, 26) pullsDown:NO];
    _modifierActivation.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _modifierActivation.target = self;
    _modifierActivation.action = @selector(settingChanged:);
    NSArray<NSDictionary *> *modifierItems = @[
        @{ @"title": @"^ Control", @"tag": @0 },
        @{ @"title": @"⇧ Shift", @"tag": @1 },
        @{ @"title": @"⌥ Option", @"tag": @2 },
        @{ @"title": @"⌘ Command", @"tag": @3 }
    ];
    for (NSDictionary *entry in modifierItems) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:entry[@"title"] action:nil keyEquivalent:@""];
        item.tag = [entry[@"tag"] integerValue];
        [_modifierActivation.menu addItem:item];
    }
    [content addSubview:_modifierActivation];

    _duplicateWarningForModifierActivation = [NSTextField labelWithString:@"⚠️ Another profile uses this double-tap"];
    _duplicateWarningForModifierActivation.frame = NSMakeRect(289, 292, 259, 17);
    _duplicateWarningForModifierActivation.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _duplicateWarningForModifierActivation.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    _duplicateWarningForModifierActivation.focusRingType = NSFocusRingTypeNone;
    [content addSubview:_duplicateWarningForModifierActivation];

    _pinned = [NSButton checkboxWithTitle:@"Pin hotkey window (stays open on loss of keyboard focus)" target:self action:@selector(settingChanged:)];
    _pinned.frame = NSMakeRect(144, 261, 413, 18);
    _pinned.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [content addSubview:_pinned];

    _showAutoHiddenWindowOnAppActivation = [NSButton checkboxWithTitle:@"Automatically reopen on app reactivation" target:self action:@selector(settingChanged:)];
    _showAutoHiddenWindowOnAppActivation.frame = NSMakeRect(144, 235, 270, 18);
    _showAutoHiddenWindowOnAppActivation.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _showAutoHiddenWindowOnAppActivation.toolTip = @"Note: the window is reopened only if it was closed because another app became active.";
    [content addSubview:_showAutoHiddenWindowOnAppActivation];

    _animate = [NSButton checkboxWithTitle:@"Animate showing and hiding" target:self action:@selector(settingChanged:)];
    _animate.frame = NSMakeRect(144, 209, 193, 18);
    _animate.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [content addSubview:_animate];

    _floats = [NSButton checkboxWithTitle:@"Floating window" target:self action:@selector(settingChanged:)];
    _floats.frame = NSMakeRect(144, 183, 120, 18);
    _floats.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [content addSubview:_floats];

    NSTextField *floatingNote = [NSTextField wrappingLabelWithString:@"Floating windows overlap other windows and the dock, and other apps’ Full Screen windows (if the Hotkey Window’s Space is set to All Spaces)."];
    floatingNote.frame = NSMakeRect(163, 149, 397, 28);
    floatingNote.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    floatingNote.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    floatingNote.controlSize = NSControlSizeSmall;
    floatingNote.focusRingType = NSFocusRingTypeNone;
    [content addSubview:floatingNote];

    NSTextField *dockLabel = [NSTextField labelWithString:@"On Dock icon click:"];
    dockLabel.frame = NSMakeRect(19, 124, 121, 17);
    dockLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    dockLabel.focusRingType = NSFocusRingTypeNone;
    [content addSubview:dockLabel];

    _doNotShowOnDockClick = [NSButton radioButtonWithTitle:@"Don’t do anything special" target:self action:@selector(settingChanged:)];
    _doNotShowOnDockClick.frame = NSMakeRect(145, 123, 176, 18);
    _doNotShowOnDockClick.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [content addSubview:_doNotShowOnDockClick];

    _alwaysShowOnDockClick = [NSButton radioButtonWithTitle:@"Show this Hotkey Window" target:self action:@selector(settingChanged:)];
    _alwaysShowOnDockClick.frame = NSMakeRect(145, 98, 180, 18);
    _alwaysShowOnDockClick.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [content addSubview:_alwaysShowOnDockClick];

    _showIfNoWindowsOpenOnDockClick = [NSButton radioButtonWithTitle:@"Show this Hotkey Window if no other window is open" target:self action:@selector(settingChanged:)];
    _showIfNoWindowsOpenOnDockClick.frame = NSMakeRect(145, 72, 342, 18);
    _showIfNoWindowsOpenOnDockClick.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [content addSubview:_showIfNoWindowsOpenOnDockClick];

    _editAdditionalButton = [NSButton buttonWithTitle:@"Additional Hotkeys…" target:self action:@selector(editAdditionalHotKeys:)];
    _editAdditionalButton.frame = NSMakeRect(14, 20, 164, 32);
    _editAdditionalButton.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _editAdditionalButton.bezelStyle = NSBezelStyleRounded;
    _editAdditionalButton.keyEquivalent = @"\x1b";
    [content addSubview:_editAdditionalButton];

    NSButton *cancelButton = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
    cancelButton.frame = NSMakeRect(411, 20, 82, 32);
    cancelButton.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    cancelButton.bezelStyle = NSBezelStyleRounded;
    cancelButton.keyEquivalent = @"\x1b";
    [content addSubview:cancelButton];

    _ok = [NSButton buttonWithTitle:@"OK" target:self action:@selector(ok:)];
    _ok.frame = NSMakeRect(505, 20, 59, 32);
    _ok.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _ok.bezelStyle = NSBezelStyleRounded;
    _ok.keyEquivalent = @"\r";
    [content addSubview:_ok];

    // Secondary sheet for additional hotkeys.
    NSWindowStyleMask additionalStyle = (mainStyle | NSWindowStyleMaskResizable);
    _editAdditionalWindow = [[NSPanel alloc] initWithContentRect:NSMakeRect(283, 305, 306, 229)
                                                       styleMask:additionalStyle
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
    _editAdditionalWindow.title = @"Additional Hotkeys";
    _editAdditionalWindow.minSize = NSMakeSize(306, 229);
    _editAdditionalWindow.maxSize = NSMakeSize(534, 99999);
    _editAdditionalWindow.restorable = NO;
    _editAdditionalWindow.hidesOnDeactivate = YES;
    _editAdditionalWindow.titlebarAppearsTransparent = YES;
    _editAdditionalWindow.releasedWhenClosed = NO;

    NSView *additionalContent = _editAdditionalWindow.contentView;
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 52, 266, 157)];
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSBezelBorder;

    _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 264, 155)];
    _tableView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _tableView.rowHeight = 31;
    _tableView.intercellSpacing = NSMakeSize(3, 2);
    _tableView.gridStyleMask = NSTableViewSolidHorizontalGridLineMask;
    _tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _tableView.allowsColumnReordering = NO;
    _tableView.allowsColumnResizing = NO;
    _tableView.allowsTypeSelect = NO;
    _tableView.headerView = nil;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"shortcut"];
    column.width = 223;
    column.minWidth = 40;
    column.maxWidth = 1000;
    column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    [_tableView addTableColumn:column];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    scrollView.documentView = _tableView;
    [additionalContent addSubview:scrollView];

    NSButton *addButton = [[NSButton alloc] initWithFrame:NSMakeRect(20, 19, 23, 23)];
    addButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    addButton.bezelStyle = NSBezelStyleSmallSquare;
    addButton.buttonType = NSButtonTypeMomentaryPushIn;
    addButton.image = [NSImage imageNamed:NSImageNameAddTemplate];
    addButton.target = self;
    addButton.action = @selector(addAdditionalShortcut:);
    [additionalContent addSubview:addButton];

    _removeAdditional = [[NSButton alloc] initWithFrame:NSMakeRect(42, 19, 23, 23)];
    _removeAdditional.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _removeAdditional.bezelStyle = NSBezelStyleSmallSquare;
    _removeAdditional.buttonType = NSButtonTypeMomentaryPushIn;
    _removeAdditional.image = [NSImage imageNamed:NSImageNameRemoveTemplate];
    _removeAdditional.target = self;
    _removeAdditional.action = @selector(removeAdditionalShortcut:);
    [additionalContent addSubview:_removeAdditional];

    NSButton *additionalOK = [NSButton buttonWithTitle:@"OK" target:self action:@selector(ok:)];
    additionalOK.frame = NSMakeRect(233, 13, 59, 32);
    additionalOK.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    additionalOK.bezelStyle = NSBezelStyleRounded;
    additionalOK.keyEquivalent = @"\r";
    [additionalContent addSubview:additionalOK];

    if (_pendingExplanation) {
        _explanation.stringValue = _pendingExplanation;
        self.pendingExplanation = nil;
    }
    self.window = panel;
}

- (void)awakeFromNib {
    _hotKey.leaderAllowed = NO;
    _hotKey.purpose = @"as a hotkey";
    if (_pendingExplanation) {
        _explanation.stringValue = _pendingExplanation;
        self.pendingExplanation = nil;
    }
}

#pragma mark - APIs

- (void)setModel:(iTermHotkeyPreferencesModel *)model {
    [self window];
    _model = model;
    [self modelDidChange];
    [self updateViewsEnabled];
}

- (void)setExplanation:(NSString *)explanation {
    if (_explanation) {
        _explanation.stringValue = explanation;
    } else {
        self.pendingExplanation = explanation;
    }
}

#pragma mark - Private

- (void)updateViewsEnabled {
    NSArray<NSView *> *buttons =
        @[ _pinned, _showAutoHiddenWindowOnAppActivation, _animate, _floats, _doNotShowOnDockClick,
           _alwaysShowOnDockClick, _showIfNoWindowsOpenOnDockClick ];
    for (NSButton *button in buttons) {
        button.enabled = self.model.hotKeyAssigned;
    }
    _duplicateWarning.hidden = ![self.descriptorsInUseByOtherProfiles containsObject:self.model.primaryShortcut.descriptor];
    _duplicateWarningForModifierActivation.hidden = ![self.descriptorsInUseByOtherProfiles containsObject:self.modifierActivationDescriptor];
    _showAutoHiddenWindowOnAppActivation.enabled = (self.model.hotKeyAssigned && _pinned.state == NSControlStateValueOff);
    _modifierActivation.enabled = (_activateWithModifier.state == NSControlStateValueOn);
    _editAdditionalButton.enabled = self.model.primaryShortcut.isAssigned;
}

- (iTermHotKeyDescriptor *)modifierActivationDescriptor {
    if (self.model.hasModifierActivation) {
        return [iTermHotKeyDescriptor descriptorWithModifierActivation:self.model.modifierActivation];
    } else {
        return nil;
    }
}

- (void)modelDidChange {
    _activateWithModifier.state = _model.hasModifierActivation ? NSControlStateValueOn : NSControlStateValueOff;
    [_modifierActivation selectItemWithTag:_model.modifierActivation];
    [_hotKey setShortcut:_model.primaryShortcut];

    _pinned.state = _model.autoHide ? NSControlStateValueOff : NSControlStateValueOn;
    _showAutoHiddenWindowOnAppActivation.enabled = _model.autoHide;
    _showAutoHiddenWindowOnAppActivation.state = _model.showAutoHiddenWindowOnAppActivation ? NSControlStateValueOn : NSControlStateValueOff;
    _animate.state = _model.animate ? NSControlStateValueOn : NSControlStateValueOff;
    _floats.state = _model.floats ? NSControlStateValueOn : NSControlStateValueOff;

    switch (_model.dockPreference) {
        case iTermHotKeyDockPreferenceDoNotShow:
            _doNotShowOnDockClick.state = NSControlStateValueOn;
            break;

        case iTermHotKeyDockPreferenceAlwaysShow:
            _alwaysShowOnDockClick.state = NSControlStateValueOn;
            break;

        case iTermHotKeyDockPreferenceShowIfNoOtherWindowsOpen:
            _showIfNoWindowsOpenOnDockClick.state = NSControlStateValueOn;
            break;
    }
    [self updateViewsEnabled];
}

- (void)updateAdditionalHotKeysViews {
    _removeAdditional.enabled = _tableView.numberOfSelectedRows > 0;
}

#pragma mark - Actions

- (IBAction)settingChanged:(id)sender {
    _model.hasModifierActivation = _activateWithModifier.state == NSControlStateValueOn;
    _model.modifierActivation = [_modifierActivation selectedTag];

    _model.autoHide = _pinned.state == NSControlStateValueOff;
    _model.showAutoHiddenWindowOnAppActivation = _showAutoHiddenWindowOnAppActivation.state == NSControlStateValueOn;
    _model.animate = _animate.state == NSControlStateValueOn;
    _model.floats = _floats.state == NSControlStateValueOn;

    if (_showIfNoWindowsOpenOnDockClick.state == NSControlStateValueOn) {
        _model.dockPreference = iTermHotKeyDockPreferenceShowIfNoOtherWindowsOpen;
    } else if (_alwaysShowOnDockClick.state == NSControlStateValueOn) {
        _model.dockPreference = iTermHotKeyDockPreferenceAlwaysShow;
    } else {
        _model.dockPreference = iTermHotKeyDockPreferenceDoNotShow;
    }

    [self modelDidChange];
}

- (IBAction)ok:(id)sender {
    [[sender window].sheetParent endSheet:[sender window] returnCode:NSModalResponseOK];
}

- (IBAction)cancel:(id)sender {
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseCancel];
}

- (IBAction)editAdditionalHotKeys:(id)sender {
    _mutableShortcuts = [self.model.alternateShortcuts mutableCopy];
    [_tableView reloadData];
    __weak __typeof(self) weakSelf = self;
    [self.window beginSheet:_editAdditionalWindow completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        self.model.alternateShortcuts = [strongSelf->_mutableShortcuts filteredArrayUsingBlock:^BOOL(iTermShortcut *shortcut) {
            return shortcut.charactersIgnoringModifiers.length > 0;
        }];
        strongSelf->_mutableShortcuts = nil;
    }];
    [self updateAdditionalHotKeysViews];
}

- (IBAction)addAdditionalShortcut:(id)sender {
    [_mutableShortcuts addObject:[[iTermShortcut alloc] init]];
    [_tableView reloadData];
    [self updateAdditionalHotKeysViews];
}

- (IBAction)removeAdditionalShortcut:(id)sender {
    [_mutableShortcuts removeObjectsAtIndexes:_tableView.selectedRowIndexes];
    [_tableView reloadData];
    [self updateAdditionalHotKeysViews];
}

#pragma mark - iTermShortcutInputViewDelegate

- (void)shortcutInputView:(iTermShortcutInputView *)view didReceiveKeyPressEvent:(NSEvent *)event {
    if (!event && _model.alternateShortcuts.count) {
        _model.primaryShortcut = _model.alternateShortcuts.firstObject;
        [view setStringValue:_model.primaryShortcut.stringValue];
        _model.alternateShortcuts = [_model.alternateShortcuts arrayByRemovingFirstObject];
        [self modelDidChange];
    } else {
        _model.primaryShortcut = event ? [iTermShortcut shortcutWithEvent:event] : nil;
        [self modelDidChange];
    }
    [self updateViewsEnabled];
}

#pragma mark - NSTableViewDelegate

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    _removeAdditional.enabled = _tableView.selectedRow != -1;
    [self updateAdditionalHotKeysViews];
}

- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    static NSString *const identifier = @"iTermAdditionalHotKeyTableCellView";
    iTermAdditionalHotKeyTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (!cell) {
        cell = [[iTermAdditionalHotKeyTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, tableView.rowHeight)];
        cell.identifier = identifier;
    }
    cell.objectValue = [self tableView:tableView objectValueForTableColumn:tableColumn row:row];
    return cell;
}

#pragma mark - NSTableViewDatasource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _mutableShortcuts.count;
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    return [iTermAdditionalHotKeyObjectValue objectValueWithShortcut:_mutableShortcuts[row]
                                                    inUseDescriptors:self.descriptorsInUseByOtherProfiles];
}

@end

