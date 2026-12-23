/*
 **  iTermDropDownFindViewController.m
 **
 **  Copyright (c) 2011
 **
 **  Author: George Nachman
 **
 **  Project: iTerm2
 **
 **  Description: View controller for find view. Controls the UI layer of
 **    searching a session.
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */

#import "iTermDropDownFindViewController.h"

#import "DebugLogging.h"
#import "FindView.h"
#import "iTerm.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermApplication.h"
#import "iTermFindDriver.h"
#import "iTermFindDriver+Internal.h"
#import "iTermFocusReportingTextField.h"
#import "iTermPreferences.h"
#import "iTermProgressIndicator.h"
#import "iTermSearchFieldCell.h"
#import "NSEvent+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSTextField+iTerm.h"

// This used to be absurdly fast (.075) for reasons neither I nor revision
// history can recall. This looks nicer to my eyes.
static const float kAnimationDuration = 0.2;
static const CGFloat kFilterHeight = 30;

@interface iTermDropDownFindViewController()<iTermFocusReportingSearchFieldDelegate, MinimalFindViewDelegate>
@end

@implementation iTermDropDownFindViewController {
    iTermFocusReportingSearchField *findBarTextField_;
    NSSearchField *_filterField;
    NSView *_filterWrapper;
    NSView *_searchWrapper;

    // Fades out the progress indicator.
    NSTimer *_animationTimer;
    NSTimer *_filterAnimationTimer;

    NSRect fullFrame_;
    BOOL _classicStyle;
    NSSize _offset;
}

@synthesize driver;

- (instancetype)initWithClassicStyle:(BOOL)classicStyle {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _classicStyle = classicStyle;
    }
    return self;
}

- (NSMenuItem *)itemWithTitle:(NSString *)title tag:(NSInteger)tag action:(SEL)action {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    item.tag = tag;
    return item;
}

- (NSMenu *)menuForFilter:(BOOL)filter {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    SEL action = filter ? @selector(changeFilterMode:) : @selector(changeMode:);
    if (!filter && !_classicStyle) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Filter", @"Find bar") tag:6 action:@selector(toggleFilter:)]];
        [menu addItem:NSMenuItem.separatorItem];
    }
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Smart Case Substring", @"Find mode")
                    tag:iTermFindModeSmartCaseSensitivity action:action]];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *sensitive = [self itemWithTitle:NSLocalizedString(@"Case-Sensitive Substring", @"Find mode")
                                            tag:iTermFindModeCaseSensitiveSubstring action:action];
    NSMenuItem *insensitive = [self itemWithTitle:NSLocalizedString(@"Case-Insensitive Substring", @"Find mode")
                                              tag:iTermFindModeCaseInsensitiveSubstring action:action];
    [menu addItem:filter ? insensitive : sensitive];
    [menu addItem:filter ? sensitive : insensitive];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Case-Sensitive Regex", @"Find mode")
                    tag:iTermFindModeCaseSensitiveRegex action:action]];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Case-Insensitive Regex", @"Find mode")
                    tag:iTermFindModeCaseInsensitiveRegex action:action]];
    if (!filter) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Erase Search History", @"Find bar")
                        tag:5 action:@selector(eraseSearchHistory:)]];
    }
    return menu;
}

- (void)configureField:(NSSearchField *)field cell:(iTermSearchFieldCell *)cell filter:(BOOL)filter {
    field.cell = cell;
    field.delegate = self;
    field.focusRingType = NSFocusRingTypeNone;
    field.wantsLayer = YES;
    field.automaticTextCompletionEnabled = NO;
    field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    field.controlSize = _classicStyle ? NSControlSizeSmall : NSControlSizeRegular;
    field.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:field.controlSize]];
    field.editable = YES;
    field.selectable = YES;
    // AppKit uses the search text rect for the field editor in a bezeled cell.
    cell.bezeled = YES;
    cell.scrollable = YES;
    cell.usesSingleLineMode = YES;
    field.searchMenuTemplate = [self menuForFilter:filter];
    field.accessibilityLabel = filter ? NSLocalizedString(@"Filter", @"Find bar") : NSLocalizedString(@"Search", @"Find bar");
}

- (NSButton *)buttonWithImage:(NSImage *)image label:(NSString *)label action:(SEL)action frame:(NSRect)frame {
    NSButton *button = [NSButton buttonWithImage:image target:self action:action];
    button.frame = frame;
    button.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.accessibilityLabel = label;
    return button;
}

- (void)loadView {
    NSView *root;
    NSRect fieldFrame;
    NSString *previous = NSLocalizedString(@"Find Previous", @"Find bar");
    NSString *next = NSLocalizedString(@"Find Next", @"Find bar");
    NSImage *left = [NSImage imageNamed:NSImageNameGoLeftTemplate];
    NSImage *right = [NSImage imageNamed:NSImageNameGoRightTemplate];
    if (_classicStyle) {
        root = [[FindView alloc] initWithFrame:NSMakeRect(0, 0, 288, 28)];
        NSSegmentedControl *arrows = [NSSegmentedControl segmentedControlWithImages:@[ left, right ]
                                                                        trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                              target:self action:@selector(searchNextPrev:)];
        arrows.segmentStyle = NSSegmentStyleRounded;
        arrows.controlSize = NSControlSizeSmall;
        arrows.frame = NSMakeRect(219, 4, 44, 20);
        arrows.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
        [arrows setWidth:19 forSegment:0];
        [arrows setWidth:18 forSegment:1];
        [arrows setToolTip:previous forSegment:0];
        [arrows setToolTip:next forSegment:1];
        [root addSubview:arrows];
        fieldFrame = NSMakeRect(8, 4, 206, 19);
    } else {
        root = [[MinimalFindView alloc] initWithFrame:NSMakeRect(0, 0, 380, 71)];
        _searchWrapper = [[NSView alloc] initWithFrame:NSMakeRect(16, 39, 328, 22)];
        _filterWrapper = [[NSView alloc] initWithFrame:NSMakeRect(16, 10, 328, 22)];
        _searchWrapper.autoresizingMask = _filterWrapper.autoresizingMask = NSViewWidthSizable;
        [root addSubview:_searchWrapper];
        [root addSubview:_filterWrapper];
        [_searchWrapper addSubview:[self buttonWithImage:left label:previous action:@selector(searchPrevious:)
                                                   frame:NSMakeRect(286, 0, 21, 21)]];
        [_searchWrapper addSubview:[self buttonWithImage:right label:next action:@selector(searchNext:)
                                                   frame:NSMakeRect(307, 0, 21, 21)]];
        fieldFrame = NSMakeRect(0, 0, 278, 22);
        _filterField = [[iTermFilterTextField alloc] initWithFrame:fieldFrame];
        [self configureField:_filterField cell:[[iTermMinimalFilterFieldCell alloc] initTextCell:@""] filter:YES];
        _filterField.placeholderString = NSLocalizedString(@"Filter", @"Find bar");
        [_filterWrapper addSubview:_filterField];
    }
    root.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    findBarTextField_ = [[iTermFocusReportingSearchField alloc] initWithFrame:fieldFrame];
    Class cellClass = _classicStyle ? iTermSearchFieldCell.class : iTermMinimalSearchFieldCell.class;
    [self configureField:findBarTextField_ cell:[[cellClass alloc] initTextCell:@""] filter:NO];
    [(_searchWrapper ?: root) addSubview:findBarTextField_];

    NSRect closeFrame = _classicStyle ? NSMakeRect(261, 3, 24, 23) : NSMakeRect(343, 38, 24, 23);
    NSButton *close = [self buttonWithImage:[NSImage imageNamed:@"TabClose_Front"] label:NSLocalizedString(@"Close", @"Find bar")
                                     action:@selector(closeFindView:) frame:closeFrame];
    close.alternateImage = [NSImage imageNamed:@"TabClose_Front_Pressed"];
    close.keyEquivalent = @"\e";
    [root addSubview:close];
    if (!_classicStyle) {
        close.image = [close.image copy];
        close.alternateImage = [close.alternateImage copy];
        close.image.template = YES;
        close.alternateImage.template = YES;
        ((MinimalFindView *)root).closeButton = close;
    }
    self.view = root;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_classicStyle) {
        return;
    }

    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowOffset = NSMakeSize(2, -2);
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
    shadow.shadowBlurRadius = 2;

    self.view.wantsLayer = YES;
    [self.view makeBackingLayer];
    self.view.shadow = shadow;
    [self setFilterHidden:YES];
    [self.minimalFindView setDelegate:self];
}

#pragma mark - iTermFindViewController

- (BOOL)filterIsVisible {
    [self view];
    return _filterWrapper && !_filterWrapper.isHidden;
}

- (void)setFilterHidden:(BOOL)filterHidden {
    if (_filterWrapper.isHidden != filterHidden) {
        _filterWrapper.hidden = filterHidden;
        [self.driver invalidateFrame];
        [self.driver filterVisibilityDidChange];
    }
    if (filterHidden) {
        [self setFilterProgress:0];
    } else {
        [_filterField.window makeFirstResponder:_filterField];
    }
}

- (NSSize)desiredSize {
    [self view];
    CGFloat height = _classicStyle ? 46 : 59;
    if (self.filterIsVisible) {
        height += kFilterHeight;
    }
    return NSMakeSize(NSWidth(self.view.bounds), height);
}

- (void)layoutSubviews {
    if (_classicStyle) {
        return;
    }
    CGFloat y = 19;
    if (!_filterWrapper.isHidden) {
        NSRect rect = _filterWrapper.frame;
        rect.origin.y = y;
        _filterWrapper.frame = rect;
        y += 29;
    }
    NSRect frame = _searchWrapper.frame;
    frame.origin.y = y;
    _searchWrapper.frame = frame;

    frame = self.minimalFindView.closeButton.frame;
    frame.origin.y = y;
    self.minimalFindView.closeButton.frame = frame;
}

- (MinimalFindView *)minimalFindView {
    return [MinimalFindView castFrom:self.view];
}

- (void)toggleFilter {
    [self setFilterHidden:!_filterWrapper.isHidden];
}

- (void)countDidChange {
    [findBarTextField_ setNeedsDisplay:YES];
}

- (BOOL)searchBarIsFirstResponder {
    return [findBarTextField_ textFieldIsFirstResponder];
}

- (void)close {
    RLog(@"Closing find view %@", self.view);
    [NSAnimationContext beginGrouping];
    [[NSAnimationContext currentContext] setCompletionHandler:^{
        [[self view] setHidden:YES];
        [[[[self view] window] contentView] setNeedsDisplay:YES];
        [self.driver setVisible:NO];
    }];
    [[NSAnimationContext currentContext] setDuration:kAnimationDuration];
    self.view.animator.alphaValue = 0;
    [NSAnimationContext endGrouping];
}

- (void)open {
    [[self view] setFrame:[self collapsedFrame]];
    [[self view] setHidden:NO];
    [[NSAnimationContext currentContext] setDuration:kAnimationDuration];
    RLog(@"Animate find view %@ to full size frame: %@",
         self.view, NSStringFromRect([self fullSizeFrame]));
    
    [NSAnimationContext beginGrouping];
    
    [[NSAnimationContext currentContext] setCompletionHandler:^{
        [[[[self view] window] contentView] setNeedsDisplay:YES];
    }];

    self.view.frame = self.fullSizeFrame;
    self.view.animator.alphaValue = 1.0;

    [NSAnimationContext endGrouping];
    
    DLog(@"Grab focus for find view %@", self.view);
    [[[self view] window] makeFirstResponder:findBarTextField_];
}

- (void)setProgress:(double)progress {
    iTermSearchFieldCell *cell = (iTermSearchFieldCell *)findBarTextField_.cell;
    if (round(progress * 100) != round(cell.fraction * 100)) {
        [findBarTextField_ setNeedsDisplay:YES];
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

- (NSString *)findString {
    return findBarTextField_.stringValue;
}

- (void)setFindString:(NSString *)string {
    [findBarTextField_ setStringValue:string];
}

- (NSString *)filter {
    return _filterField.stringValue;
}

- (BOOL)searchIsVisible {
    return self.viewLoaded && !self.view.isHidden;
}

- (BOOL)shouldSearchAutomatically {
    return YES;
}

- (void)setFilter:(NSString *)filter {
    const BOOL shouldBeHidden = filter.length == 0;
    if (shouldBeHidden != _filterWrapper.isHidden) {
        [self toggleFilter];
    }
    _filterField.stringValue = filter;
    if (!shouldBeHidden) {
        [_filterField.window makeFirstResponder:_filterField];
        _filterField.currentEditor.selectedRange = NSMakeRange(filter.length, 0);
    }
}

- (void)setFilterProgress:(double)progress {
    iTermSearchFieldCell *cell = [iTermMinimalFilterFieldCell castFrom:_filterField.cell];
    if (round(progress * 100) != round(cell.fraction * 100)) {
        [_filterField setNeedsDisplay:YES];
    }

    [cell setFraction:progress];
    if (cell.needsAnimation && !_filterAnimationTimer) {
        _filterAnimationTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60.0
                                                                 target:self
                                                               selector:@selector(redrawFilterField:)
                                                               userInfo:nil
                                                                repeats:YES];
    }
}

#pragma mark - Actions

- (IBAction)closeFindView:(id)sender {
    [self.driver close];
}

- (IBAction)searchPrevious:(id)sender {
    [self.driver searchPrevious];
}

- (IBAction)searchNext:(id)sender {
    [self.driver searchNext];
}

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

- (IBAction)changeFilterMode:(id)sender {
    self.driver.filterMode = (iTermFindMode)([sender tag]);
    [self.driver userDidEditFilter:_filterField.stringValue];
}

- (IBAction)eraseSearchHistory:(id)sender {
    [self.driver eraseSearchHistory];
}

- (IBAction)toggleFilter:(id)sender {
    [self.driver toggleFilter];
}

#pragma mark - NSViewController

- (BOOL)validateUserInterfaceItem:(NSMenuItem *)item {
    if (item.action == @selector(toggleFilter:)) {
        item.state = self.filterIsVisible ? NSControlStateValueOn : NSControlStateValueOff;
    } else if (item.action == @selector(changeMode:)) {
        item.state = (item.tag == self.driver.mode) ? NSControlStateValueOn : NSControlStateValueOff;
    } else if (item.action == @selector(changeFilterMode:)) {
        item.state = (item.tag == self.driver.filterMode) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return YES;
}

#pragma mark - NSControl

- (void)controlTextDidChange:(NSNotification *)aNotification {
    NSTextField *field = [aNotification object];
    NSTextView *fieldEditor = aNotification.userInfo[@"NSFieldEditor"];
    if (field == findBarTextField_) {
        [self.driver userDidEditSearchQuery:findBarTextField_.stringValue
                                fieldEditor:fieldEditor];
        return;
    }
    if (field == _filterField) {
        [self.driver userDidEditFilter:_filterField.stringValue];
        return;
    }
}

- (NSArray *)control:(NSControl *)control
            textView:(NSTextView *)textView
         completions:(NSArray *)words  // Dictionary words
 forPartialWordRange:(NSRange)charRange
 indexOfSelectedItem:(NSInteger *)index {
    if (control == findBarTextField_) {
        DLog(@"completions:forPartialWordRange: existing string is %@, range is %@\n%@",
             textView.string, NSStringFromRange(charRange), [NSThread callStackSymbols]);

        *index = -1;
        return [self.driver completionsForText:[textView string]
                                         range:charRange];
    }
    return @[];
}

- (BOOL)control:(NSControl *)control
       textView:(NSTextView *)textView
    doCommandBySelector:(SEL)commandSelector {
    DLog(@"doCommandBySelector: %@\n%@", NSStringFromSelector(commandSelector), [NSThread callStackSymbols]);
    if (control != findBarTextField_) {
        DLog(@"Wrong control. I'm %@ but was sent by %@", findBarTextField_, control);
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
    DLog(@"controlTextDidEndEditing: %@\n%@", aNotification.userInfo, [NSThread callStackSymbols]);
    NSControl *postingObject = [aNotification object];
    if (postingObject != findBarTextField_) {
        DLog(@"Wrong object. I'm %@, but posting object is %@", self, postingObject);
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

#pragma mark - Private

- (NSRect)superframe {
    return [[[self view] superview] frame];
}

- (void)setOffsetFromTopRightOfSuperview:(NSSize)offset {
    _offset = offset;
    self.view.frame = [self fullSizeFrame];
}

- (NSRect)collapsedFrame {
    const CGFloat height = 0;
    const NSRect myFrame = self.view.frame;
    return NSMakeRect(NSMinX(myFrame) - _offset.width,
                      NSMaxY(self.superframe) - height - _offset.height,
                      NSWidth(myFrame),
                      height);
}

- (NSRect)fullSizeFrame {
    const CGFloat height = self.desiredSize.height;
    const NSRect myFrame = self.view.frame;
    return NSMakeRect(NSWidth(self.superframe) - NSWidth(myFrame) - _offset.width,
                      NSHeight(self.superframe) - height - _offset.height,
                      NSWidth(myFrame),
                      height);
}

- (void)makeVisible {
    BOOL wasHidden = [[self view] isHidden];
    if (!wasHidden && [findBarTextField_ textFieldIsFirstResponder]) {
        // The bar was already visible but didn't have focus. Just set the focus.
        [[[self view] window] makeFirstResponder:findBarTextField_];
        return;
    }
    if (wasHidden) {
        [self.driver open];
    } else {
        [findBarTextField_ selectText:nil];
    }
}

- (void)redrawSearchField:(NSTimer *)timer {
    iTermSearchFieldCell *cell = findBarTextField_.cell;
    [cell willAnimate];
    if (!cell.needsAnimation) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    [findBarTextField_ setNeedsDisplay:YES];
}

- (void)redrawFilterField:(NSTimer *)timer {
    iTermSearchFieldCell *cell = _filterField.cell;
    [cell willAnimate];
    if (!cell.needsAnimation) {
        [_filterAnimationTimer invalidate];
        _filterAnimationTimer = nil;
    }
    [_filterField setNeedsDisplay:YES];
}

- (void)deselectFindBarTextField {
    NSText *fieldEditor = [[[self view] window] fieldEditor:YES
                                                  forObject:findBarTextField_];
    [fieldEditor setSelectedRange:NSMakeRange([[fieldEditor string] length], 0)];
    [fieldEditor setNeedsDisplay:YES];
}

#pragma mark - NSCoding

- (void)encodeWithCoder:(nonnull NSCoder *)aCoder {
}

#pragma mark - iTermFocusReportingSearchField

- (void)focusReportingSearchFieldWillBecomeFirstResponder:(iTermFocusReportingSearchField *)sender {
    [self.driver searchFieldWillBecomeFirstResponder:findBarTextField_];
}

- (NSInteger)focusReportingSearchFieldNumberOfResults:(iTermFocusReportingSearchField *)sender {
    return [self.driver numberOfResults];
}

- (NSInteger)focusReportingSearchFieldCurrentIndex:(iTermFocusReportingSearchField *)sender {
    return [self.driver currentIndex];
}

#pragma mark - MinimalFindViewDelegate

- (void)minimalFindViewDidLayout {
    [self layoutSubviews];
}

@end
