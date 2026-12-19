//
//  iTermMiniSearchFieldViewController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/7/18.
//

#import "iTermMiniSearchFieldViewController.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTermFindDriver+Internal.h"
#import "iTermFocusReportingTextField.h"
#import "iTermSearchFieldCell.h"
#import "iTermStoplightHotbox.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSTextField+iTerm.h"
#import "TerminalTabBarView.h"

@interface iTermMiniSearchFieldViewController ()<NSMenuItemValidation, iTermFocusReportingSearchFieldDelegate, iTermLayoutReportingViewDelegate>

@end

@implementation iTermMiniSearchField

- (BOOL)it_preferredFirstResponder {
    return YES;
}

- (BOOL)becomeFirstResponder {
    [self.window.contentView setNeedsDisplay:YES];
    return [super becomeFirstResponder];
}

#pragma mark -- iTermHotboxSuppressing

- (BOOL)supressesHotbox {
    return YES;
}

@end

@interface iTermMiniSearchFieldView : NSSearchField
@end

@implementation iTermMiniSearchFieldView

- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
}
@end

@implementation iTermMiniSearchFieldViewController {
    NSSearchField *_searchField;
    iTermMiniSearchFieldCell *_searchFieldCell;
    NSSegmentedControl *_arrowsControl;
    NSButton *_closeButton;
    NSTimer *_animationTimer;
}

@synthesize driver;

- (instancetype)init {
    return [self initWithNibName:nil bundle:nil];
}

- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    iTermLayoutReportingView *container = [[iTermLayoutReportingView alloc] initWithFrame:NSMakeRect(0, 0, 213, 18)];
    container.autoresizesSubviews = NO;
    container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    container.layoutReportingDelegate = self;

    iTermMiniSearchField *searchField = [[iTermMiniSearchField alloc] initWithFrame:NSMakeRect(0, 0, 149, 19)];
    searchField.wantsLayer = YES;
    searchField.focusRingType = NSFocusRingTypeNone;
    searchField.automaticTextCompletionEnabled = NO;
    searchField.autoresizingMask = NSViewWidthSizable | NSViewMaxXMargin | NSViewMaxYMargin;

    iTermMiniSearchFieldCell *cell = [[iTermMiniSearchFieldCell alloc] initTextCell:@""];
    cell.controlSize = NSControlSizeSmall;
    cell.scrollable = YES;
    cell.lineBreakMode = NSLineBreakByClipping;
    cell.selectable = YES;
    cell.editable = YES;
    cell.continuous = YES;
    cell.bordered = YES;
    cell.bezeled = YES;
    cell.bezelStyle = NSTextFieldRoundedBezel;
    cell.focusRingType = NSFocusRingTypeNone;
    cell.placeholderString = NSLocalizedString(@"Search", @"Status bar search placeholder");
    cell.usesSingleLineMode = YES;
    cell.sendsSearchStringImmediately = YES;
    cell.sendsWholeSearchString = YES;
    cell.maximumRecents = 10;
    cell.font = [NSFont systemFontOfSize:11];
    cell.textColor = [NSColor controlTextColor];
    cell.backgroundColor = [NSColor textBackgroundColor];
    searchField.cell = cell;
    searchField.delegate = self;
    searchField.searchMenuTemplate = [self buildSearchMenu];

    NSSegmentedControl *arrows = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(154, 0, 34, 18)];
    arrows.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    arrows.segmentCount = 2;
    arrows.controlSize = NSControlSizeSmall;
    arrows.segmentStyle = NSSegmentStyleRoundRect;
    arrows.trackingMode = NSSegmentSwitchTrackingMomentary;
    [arrows setImage:[NSImage imageNamed:@"GoBack"] forSegment:0];
    [arrows setWidth:14 forSegment:0];
    [arrows setTag:0 forSegment:0];
    [arrows setImage:[NSImage imageNamed:@"GoForward"] forSegment:1];
    [arrows setWidth:14 forSegment:1];
    [arrows setTag:1 forSegment:1];
    arrows.target = self;
    arrows.action = @selector(searchNextPrev:);

    NSButton *closeButton = [[NSButton alloc] initWithFrame:NSMakeRect(188, -3, 24, 23)];
    closeButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    closeButton.bordered = NO;
    closeButton.bezelStyle = NSBezelStyleShadowlessSquare;
    closeButton.image = [NSImage imageNamed:@"TabClose_Front"];
    closeButton.alternateImage = [NSImage imageNamed:@"TabClose_Front_Pressed"];
    closeButton.imagePosition = NSImageOnly;
    closeButton.keyEquivalent = @"\x1b";
    closeButton.target = self;
    closeButton.action = @selector(closeButton:);
    ((NSButtonCell *)closeButton.cell).highlightsBy = NSContentsCellMask;

    [container addSubview:searchField];
    [container addSubview:arrows];
    [container addSubview:closeButton];

    _searchField = searchField;
    _searchFieldCell = cell;
    _arrowsControl = arrows;
    _closeButton = closeButton;
    self.view = container;
}

- (NSMenu *)buildSearchMenu {
    NSMenu *menu = [[NSMenu alloc] init];
    NSArray<NSDictionary *> *modeItems = @[
        @{ @"title": NSLocalizedString(@"Smart Case Substring", @"Find mode"), @"tag": @0, @"sep": @YES },
        @{ @"title": NSLocalizedString(@"Case-Sensitive Substring", @"Find mode"), @"tag": @1, @"sep": @NO },
        @{ @"title": NSLocalizedString(@"Case-Insensitive Substring", @"Find mode"), @"tag": @2, @"sep": @YES },
        @{ @"title": NSLocalizedString(@"Case-Sensitive Regex", @"Find mode"), @"tag": @3, @"sep": @NO },
        @{ @"title": NSLocalizedString(@"Case-Insensitive Regex", @"Find mode"), @"tag": @4, @"sep": @YES },
    ];
    for (NSDictionary *entry in modeItems) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:entry[@"title"]
                                                      action:@selector(changeMode:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = [entry[@"tag"] integerValue];
        item.state = NSControlStateValueOn;
        [menu addItem:item];
        if ([entry[@"sep"] boolValue]) {
            [menu addItem:[NSMenuItem separatorItem]];
        }
    }
    NSMenuItem *eraseItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Erase Search History", @"Find menu item")
                                                       action:@selector(eraseSearchHistory:)
                                                keyEquivalent:@""];
    eraseItem.target = self;
    eraseItem.tag = 5;
    [menu addItem:eraseItem];
    return menu;
}

- (void)setTintColor:(NSColor *)tintColor {
    [self loadViewIfNeeded];
    _tintColor = tintColor;
    NSColor *effectiveColor = tintColor ?: [NSColor controlTextColor];
    _searchFieldCell.loupeColor = effectiveColor;
    _searchField.textColor = effectiveColor;

    NSString *placeholderText = _searchField.placeholderString ?: _searchField.placeholderAttributedString.string;
    if (placeholderText) {
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        attributes[NSForegroundColorAttributeName] = [effectiveColor colorWithAlphaComponent:0.75];
        if (_searchField.font) {
            attributes[NSFontAttributeName] = _searchField.font;
        }
        _searchField.placeholderAttributedString = [[NSAttributedString alloc] initWithString:placeholderText
                                                                                    attributes:attributes];
    }
}

- (void)sizeToFitSize:(NSSize)size {
    [self loadViewIfNeeded];
    NSSize searchFieldSize = [_searchField sizeThatFits:NSMakeSize(size.width, self.view.frame.size.height)];

    size.height = MAX(searchFieldSize.height, _arrowsControl.frame.size.height);
    NSRect rect = self.view.frame;
    rect.size = size;
    self.view.frame = rect;
    
    [self updateSubviews];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self updateSubviews];
}

- (BOOL)shouldUseLargeControls {
    return (iTermAdvancedSettingsModel.statusBarHeight >= 32);
}

- (void)updateSubviews {
    NSSize size = self.view.frame.size;
    NSSize searchFieldSize = _searchField.frame.size;
    [_searchField sizeToFit];
    searchFieldSize.height = _searchField.frame.size.height;

    // Shift everything down by this amount.
    const CGFloat globalOffset = PSMShouldExtendTransparencyIntoMinimalTabBar() ? -0.5 : 0;

    // This makes the arrows and close buttons line up visually.
    CGFloat verticalOffset = 1 + globalOffset;

    if ([self shouldUseLargeControls]) {
        verticalOffset = (searchFieldSize.height - _arrowsControl.frame.size.height) / 2.0;
    }

    CGFloat closeWidth = 0;
    if (self.canClose) {
        _closeButton.hidden = NO;
        _closeButton.frame = NSMakeRect(size.width - _closeButton.frame.size.width,
                                        verticalOffset,
                                        _closeButton.frame.size.width,
                                        searchFieldSize.height);
        closeWidth = _closeButton.frame.size.width;
    } else {
        _closeButton.hidden = YES;
    }
    _arrowsControl.frame = NSMakeRect(size.width - _arrowsControl.frame.size.width - closeWidth,
                                      verticalOffset,
                                      _arrowsControl.frame.size.width,
                                      _arrowsControl.frame.size.height);
    const CGFloat margin = 3;
    const CGFloat leftMargin = 2;
    const CGFloat used = leftMargin + _arrowsControl.frame.size.width + closeWidth + margin;
    if (PSMShouldExtendTransparencyIntoMinimalTabBar()) {
        _searchField.frame = NSMakeRect(leftMargin, 1 + globalOffset, self.view.frame.size.width - used, searchFieldSize.height);
    } else {
        _searchField.frame = NSMakeRect(leftMargin, globalOffset, self.view.frame.size.width - used, searchFieldSize.height);
    }
}

- (void)setFont:(NSFont *)font {
    [self loadViewIfNeeded];
    _searchField.font = font;
    if ([self shouldUseLargeControls]) {
        _searchField.controlSize = NSControlSizeLarge;
        _arrowsControl.controlSize = NSControlSizeLarge;
        _closeButton.controlSize = NSControlSizeLarge;
    }
    [self fixSearchMenuTemplateFonts];
    [self setTintColor:_tintColor];
    [self updateSubviews];
}

- (void)fixSearchMenuTemplateFonts {
    NSFont *menuFont = [NSFont menuFontOfSize:0];
    for (NSMenuItem *item in _searchField.searchMenuTemplate.itemArray) {
        if (!item.isSeparatorItem) {
            item.attributedTitle = [[NSAttributedString alloc]
                initWithString:item.title
                    attributes:@{NSFontAttributeName: menuFont}];
        }
    }
}

- (void)performFindPanelAction:(id)sender {
    [self.driver bottomUpPerformFindPanelAction:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(searchNextPrev:) ||
        menuItem.action == @selector(changeMode:) ||
        menuItem.action == @selector(closeButton:) ||
        menuItem.action == @selector(eraseSearchHistory:)) {
        menuItem.state = (menuItem.tag == self.driver.mode) ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    if ([self.driver bottomUpValidateMenuItem:menuItem]) {
        return YES;
    }

    return NO;
}

#pragma mark - iTermFindViewController

- (void)countDidChange {
    [_searchField setNeedsDisplay:YES];
}

- (BOOL)searchBarIsFirstResponder {
    return [_searchField textFieldIsFirstResponder];
}

- (void)close {
    if (self.canClose) {
        [self.driver setVisible:NO];
    } else {
        [self.driver ceaseToBeMandatory];
    }
}

- (void)open {
    [[[self view] window] makeFirstResponder:_searchField];
}

- (void)setProgress:(double)progress {
    iTermSearchFieldCell *cell = (iTermSearchFieldCell *)_searchField.cell;
    if (round(progress * 100) != round(cell.fraction * 100)) {
        [_searchField setNeedsDisplay:YES];
    }
    
    [cell setFraction:progress];
    if (cell.needsAnimation && !_animationTimer) {
        _animationTimer = [NSTimer scheduledTimerWithTimeInterval:1/60.0
                                                           target:self
                                                         selector:@selector(redrawSearchField:)
                                                         userInfo:nil
                                                          repeats:YES];
        _animationTimer.tolerance = 1.0 / 600.0;
    }
}

- (void)deselectFindBarTextField {
    NSText *fieldEditor = [self.view.window fieldEditor:YES
                                              forObject:_searchField];
    [fieldEditor setSelectedRange:NSMakeRange(fieldEditor.string.length, 0)];
    [fieldEditor setNeedsDisplay:YES];
}

- (void)makeVisible {
    [self.view.window makeFirstResponder:_searchField];
    [_searchField selectText:nil];
}

- (void)setFilterHidden:(BOOL)filterHidden {
}

- (void)setFilterProgress:(double)progress {
}

- (void)setOffsetFromTopRightOfSuperview:(NSSize)offset {
}

- (void)toggleFilter {
}

- (BOOL)filterIsVisible {
    return NO;
}

- (BOOL)searchIsVisible {
    return YES;
}

- (BOOL)shouldSearchAutomatically {
    return YES;
}

- (NSString *)filter {
    return nil;
}

- (void)setFilter:(NSString *)filter {
}

- (void)setFrameOrigin:(NSPoint)p {
}

- (void)redrawSearchField:(NSTimer *)timer {
    iTermSearchFieldCell *cell = _searchField.cell;
    [cell willAnimate];
    if (!cell.needsAnimation) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    [_searchField setNeedsDisplay:YES];
}

- (NSString *)findString {
    [self loadViewIfNeeded];
    return _searchField.stringValue;
}

- (void)setFindString:(NSString *)string {
    [self loadViewIfNeeded];
    [_searchField setStringValue:string];
}

- (void)setCanClose:(BOOL)canClose {
    _canClose = canClose;
    [self loadViewIfNeeded];
    [self updateSubviews];
}

#pragma mark - Actions

- (IBAction)searchNextPrev:(id)sender {
    if ([sender selectedSegment] == 0) {
        [self.driver searchPrevious];
    } else {
        [self.driver searchNext];
    }
    [sender setSelected:NO
             forSegment:[sender selectedSegment]];
}

- (IBAction)changeMode:(id)sender {
    self.driver.mode = (iTermFindMode)[sender tag];
}

- (IBAction)closeButton:(id)sender {
    [self.driver close];
}

- (IBAction)eraseSearchHistory:(id)sender {
    [self.driver eraseSearchHistory];
}

#pragma mark - NSViewController

- (BOOL)validateUserInterfaceItem:(NSMenuItem *)item {
    item.state = (item.tag == self.driver.mode) ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}

#pragma mark - iTermFocusReportingSearchField

- (void)focusReportingSearchFieldWillBecomeFirstResponder:(iTermFocusReportingSearchField *)sender {
    [self.driver searchFieldWillBecomeFirstResponder:sender];
}

- (NSInteger)focusReportingSearchFieldNumberOfResults:(iTermFocusReportingSearchField *)sender {
    return [self.driver numberOfResults];
}

- (NSInteger)focusReportingSearchFieldCurrentIndex:(iTermFocusReportingSearchField *)sender {
    return [self.driver currentIndex];
}

#pragma mark - NSControlTextEditingDelegate

- (void)controlTextDidChange:(NSNotification *)aNotification {
    NSTextField *field = [aNotification object];
    if (field != _searchField) {
        return;
    }

    [self.driver userDidEditSearchQuery:_searchField.stringValue
                            fieldEditor:aNotification.userInfo[@"NSFieldEditor"]];
}

- (NSArray *)control:(NSControl *)control
            textView:(NSTextView *)textView
         completions:(NSArray *)words  // Dictionary words
 forPartialWordRange:(NSRange)charRange
 indexOfSelectedItem:(NSInteger *)index {
    *index = -1;
    return [self.driver completionsForText:[textView string]
                                     range:charRange];
}

- (BOOL)becomeFirstResponder {
    [self.driver searchFieldWillBecomeFirstResponder:_searchField];
    return [super becomeFirstResponder];
}

- (BOOL)control:(NSControl *)control
       textView:(NSTextView *)textView
doCommandBySelector:(SEL)commandSelector {
    if (control != _searchField) {
        return NO;
    }

    if (NSApp.currentEvent.type == NSEventTypeKeyDown &&
        [NSApp.currentEvent.charactersIgnoringModifiers isEqualToString:@"["] &&
        (NSApp.currentEvent.it_modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagShift | NSEventModifierFlagControl)) == NSEventModifierFlagControl) {
        // Control-[
        [self.driver close];
        return YES;
    } else if (commandSelector == @selector(cancelOperation:)) {
        // Have the esc key close the find bar instead of erasing its contents.
        [self.driver close];
        return YES;
    } else if (commandSelector == @selector(insertBacktab:)) {
        [self.driver backTab];
        return YES;
    } else if (commandSelector == @selector(insertTab:)) {
        [self.driver forwardTab];
        return YES;
    } else if (commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        // Alt-enter
        [self.driver copyPasteSelection];
        return YES;
    } else {
        [self.driver doCommandBySelector:commandSelector];
        return NO;
    }
}

- (void)controlTextDidEndEditing:(NSNotification *)aNotification {
    NSControl *postingObject = [aNotification object];
    if (postingObject != _searchField) {
        return;
    }

    int move = [[[aNotification userInfo] objectForKey:@"NSTextMovement"] intValue];
    switch (move) {
        case NSOtherTextMovement:
            // Focus lost
            [self.driver didLoseFocus];
            break;
        case NSReturnTextMovement: {
            // Return key
            const BOOL shiftPressed = !!([[iTermApplication sharedApplication] it_modifierFlags] & NSEventModifierFlagShift);
            [self.driver enterPressedWithShift:shiftPressed];
            break;
        }
    }
    return;
}

- (void)encodeWithCoder:(nonnull NSCoder *)aCoder {
}

#pragma mark - iTermLayoutReportingViewDelegate

- (void)layoutReportingViewDidLayout:(iTermLayoutReportingView *)view oldSize:(NSSize)oldSize {
    [self updateSubviews];
}

@end
