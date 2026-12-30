#import "PTYTextView+MouseHandler.h"
#import "PTYTextView.h"

#import "FileTransferManager.h"
#import "FontSizeEstimator.h"
#import "FutureMethods.h"
#import "FutureMethods.h"
#import "ITAddressBookMgr.h"
#import "MovingAverage.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSCharacterSet+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSFileManager+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSPasteboard+iTerm.h"
#import "NSResponder+iTerm.h"
#import "NSSavePanel+iTerm.h"
#import "NSStringITerm.h"
#import "NSURL+iTerm.h"
#import "PTYMouseHandler.h"
#import "PTYNoteView.h"
#import "PTYNoteViewController.h"
#import "PTYScrollView.h"
#import "PTYTab.h"
#import "PTYTask.h"
#import "PTYTextView+ARC.h"
#import "PTYTextView+Private.h"
#import "PTYWindow.h"
#import "PasteboardHistory.h"
#import "PointerController.h"
#import "PointerPrefsController.h"
#import "PreferencePanel.h"
#import "NSString+CommonAdditions.h"
#import "SCPPath.h"
#import "SearchResult.h"
#import "SmartMatch.h"
#import "SmartSelectionController.h"
#import "SolidColorView.h"
#import "ThreeFingerTapGestureRecognizer.h"
#import "ToastWindowController.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenMark.h"
#import "WindowControllerInterface.h"
#import "charmaps.h"
#import "iTerm.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplicationDelegate.h"
#import "iTermBadgeLabel.h"
#import "iTermCPS.h"
#import "iTermColorMap.h"
#import "iTermCursorSlideAnimator.h"
#import "iTermController.h"
#import "iTermFindCursorView.h"
#import "iTermFindOnPageHelper.h"
#import "iTermFindPasteboard.h"
#import "iTermImageInfo.h"
#import "iTermKeyboardHandler.h"
#import "iTermLaunchServices.h"
#import "iTermMalloc.h"
#import "iTermMetalClipView.h"
#import "iTermMetalDisabling.h"
#import "iTermMouseCursor.h"
#import "iTermPreferences.h"
#import "iTermScrollAccumulator.h"
#import "iTermSecureKeyboardEntryController.h"
#import "iTermSelection.h"
#import "iTermSelectionScrollHelper.h"
#import "iTermSetFindStringNotification.h"
#import "iTermTextDrawingHelper.h"
#import "iTermLocatedString.h"
#import "iTermTextExtractor.h"
#import "iTermTextViewAccessibilityHelper.h"
#import "iTermURLActionHelper.h"
#import "iTermURLStore.h"
#import "iTermUserDefaults.h"
#import "iTermVirtualOffset.h"
#import "iTermWarning.h"

#import <CoreServices/CoreServices.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>
#include <sys/time.h>

NSTimeInterval PTYTextViewHighlightLineAnimationDuration = 0.75;

NSNotificationName iTermPortholesDidChange = @"iTermPortholesDidChange";
NSNotificationName PTYTextViewWillChangeFontNotification = @"PTYTextViewWillChangeFontNotification";
NSNotificationName PTYTextViewSelectionDidChangeNotification = @"PTYTextViewSelectionDidChangeNotification";
const CGFloat PTYTextViewMarginClickGraceWidth = 2.0;

@interface iTermHighlightRowView: NSView<iTermMetalDisabling>
@end

@implementation iTermHighlightRowView
- (BOOL)viewDisablesMetal {
    return YES;
}
@end

@implementation iTermHighlightedRow

- (instancetype)initWithAbsoluteLineNumber:(long long)row success:(BOOL)success {
    self = [super init];
    if (self) {
        _absoluteLineNumber = row;
        _creationDate = [NSDate timeIntervalSinceReferenceDate];
        _success = success;
    }
    return self;
}

@end

@interface PTYTextView(PointerDelegate)<PointerControllerDelegate>
@end

@implementation PTYTextView {
    // The selection most recently set by an accessibility client, such as Voice Control selecting
    // a word to correct. Forgotten on the next keypress or insertion.
    BOOL _hasAccessibilitySelectedRange;
    VT100GridAbsCoordRange _accessibilitySelectedRange;

    // -refresh does not want to be reentrant.
    BOOL _inRefresh;

    // geometry
    double _lineHeight;
    double _charWidth;

    // NSTextInputClient support

    NSDictionary *_markedTextAttributes;
    TerminalInputComposition *_inputComposition;

    // blinking cursor
    NSTimeInterval _timeOfLastBlink;

    // Helps with "selection scroll"
    iTermSelectionScrollHelper *_selectionScrollHelper;

    // Helps drawing text and background.
    iTermTextDrawingHelper *_drawingHelper;
    TerminalFileDropOverlay *_fileDropOverlay;

    // Last position that accessibility was read up to.
    int _lastAccessibilityCursorX;
    long long _lastAccessibiltyAbsoluteCursorY;

    // Stored cursor line for accessibility deletion detection.
    iTermLocatedString *_lastAccessibilityCursorLineLocatedString;

    // Tracks cursor Y from the previous refresh cycle (updated every cycle)
    // for detecting cursor-down movement that indicates new output.
    long long _accessibilityPreviousRefreshAbsY;
    // The absolute Y where output started (the cursor position before
    // the first downward move). nil means no output is pending.
    NSNumber *_accessibilityPendingOutputStartAbsY;
    // The cursor line string at the time output was first detected,
    // used to filter the command line from the announcement.
    NSString *_accessibilityPendingOutputCursorLineString;

    // Detects three finger taps (as opposed to clicks).
    ThreeFingerTapGestureRecognizer *threeFingerTapGestureRecognizer_;

    // Position of cursor last time we looked. Since the cursor might move around a lot between
    // calls to -updateDirtyRects without making any changes, we only redraw the old and new cursor
    // positions.
    VT100GridAbsCoord _previousCursorCoord;

    iTermSelection *_oldSelection;

    // Size of the documentVisibleRect when the badge was set.
    NSSize _badgeDocumentVisibleRectSize;

    // Show a background indicator when in broadcast input mode
    BOOL _showStripesWhenBroadcastingInput;

    iTermTextViewAccessibilityHelper *_accessibilityHelper;
    iTermBadgeLabel *_badgeLabel;

    NSMutableArray<iTermHighlightedRow *> *_highlightedRows;

    // Used to report scroll wheel mouse events.
    iTermScrollAccumulator *_scrollAccumulator;

    NSMutableArray<PTYNoteViewController *> *_notes;
    iTermScrollAccumulator *_horizontalScrollAccumulator;
    BOOL _cursorVisible;
    BOOL _haveVisibleBlock;

    NSTimer *_singleClickTimer;

    iTermTerminalCopyButton *_hoverBlockCopyButton;
    iTermTerminalFoldBlockButton *_hoverBlockFoldButton;
    NSMutableArray<iTermTerminalButton *> *_buttons;

    NSRect _previousCursorFrame;
    BOOL _ignoreMomentumScroll;
    BOOL _haveTooltips;

    NSMutableData *_marginColorWidthBuffer;
    NSMutableData *_marginColorTwiceHeightBuffer;

    // Cursor slide animation (handles both legacy and Metal paths)
    iTermCursorSlideAnimator *_cursorSlideAnimator;
}


static CGFloat iTermEffectiveCharacterWidthScale(CGFloat scale) {
    if (scale <= 0) {
        scale = [NSScreen mainScreen].backingScaleFactor;
    }
    return (scale >= 2.0) ? 2.0 : 1.0;
}

static CGFloat iTermQuantizeCharacterWidth(CGFloat width, CGFloat scale) {
    const CGFloat effectiveScale = iTermEffectiveCharacterWidthScale(scale);
    return MAX(1.0, round(width * effectiveScale) / effectiveScale);
}

+ (NSSize)charSizeForFont:(NSFont *)aFont
        horizontalSpacing:(CGFloat)hspace
          verticalSpacing:(CGFloat)vspace {
    return [self charSizeForFont:aFont
               horizontalSpacing:hspace
                 verticalSpacing:vspace
                           scale:0];
}

+ (NSSize)charSizeForFont:(NSFont *)aFont
        horizontalSpacing:(CGFloat)hspace
          verticalSpacing:(CGFloat)vspace
                    scale:(CGFloat)scale {
    FontSizeEstimator* fse = [FontSizeEstimator fontSizeEstimatorForFont:aFont];
    NSSize size = [fse size];
    size.width = iTermQuantizeCharacterWidth(size.width * hspace, scale);
    size.height = ceil(size.height + [aFont leading]);
    size.height = ceil(size.height * vspace);
    return size;
}

- (instancetype)initWithFrame:(NSRect)aRect {
    self = [super initWithFrame:aRect];
    if (self) {
        // This class has a complicated role.
        //
        // In the old days, it was responsible for drawing and input handling, like a normal view.
        // Then the Metal renderer was added. Input handling logic is complex. This class was made
        // alpha=0 when the Metal view was visible so that it could still receive mouse and keyboard and
        // first responder etc. calls but leave drawing to Metal in a view behind the scrollview.
        //
        // Then it became clear that drawing in this view is fundamentally flawed. That's because
        // almost everything is drawn in here. In particular, top and bottom margins. macOS really
        // wants to cleverly draw a bit above and below the view to optimize scrolling by a small
        // amount, but this is just impossible when you have margins like this view does. We can't
        // overlay views on top of it to hide text that should be obscured by the margins because
        // then transparent backgrounds would not work. The solution is akin to what we do with the
        // Metal view: create a new view that actually draws terminal contents and put it behind the
        // scrollview. Therefore, this view must never draw anything. The glue logic stays put
        // though since this has all the right state for drawing. When the "legacy view" (which
        // actually draws terminal contents when Metal is off) needs to draw it calls in to this
        // view, which performs a draw. Because this is a super-tall view (since it is the
        // scrollview's document view) the coordinate space in this view is different than in the
        // legacy view. The "virtual offset" concept was introduced: this is the difference in
        // coordinate space on the y axis. So the legacy view asks PTYTextView to be drawn in some
        // rect; PTYTextView asks iTermTextDrawingHelper to draw, and provides a virtual offset that
        // shifts all the draws down the Y axis until they will appear in the right place in the
        // legacy view.
        //
        // Virtual offsets are plumbed down to a very low level because I do not trust graphics
        // contexts to do translations. It might work; who knows? But I've been burned enough times
        // to know I want to keep control over this because debugging it will be horrible. So every
        // draw call (NSRectFill, etc.) does a last-second translation by the virtual offset.
        [super setAlphaValue:0];
        _drawingHelper = [[iTermTextDrawingHelper alloc] init];
        _drawingHelper.delegate = self;

        _cursorSlideAnimator = [[iTermCursorSlideAnimator alloc] init];
        _cursorSlideAnimator.delegate = self;

        [self updateMarkedTextAttributes];
        _cursorVisible = YES;
        _selection = [[iTermSelection alloc] init];
        _selection.delegate = self;
        _oldSelection = [_selection copy];
        _drawingHelper.underlinedRange =
            VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, -1, -1, -1), 0, 0);
        _timeOfLastBlink = [NSDate timeIntervalSinceReferenceDate];

        // Register for drag and drop.
        [self registerForDraggedTypes: @[
            NSPasteboardTypeFileURL,
            NSPasteboardTypeString ]];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(useBackgroundIndicatorChanged:)
                                                     name:kUseBackgroundPatternIndicatorChangedNotification
                                                   object:nil];
        [self useBackgroundIndicatorChanged:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(refreshTerminal:)
                                                     name:kRefreshTerminalNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidResignActive:)
                                                     name:NSApplicationDidResignActiveNotification
                                                   object:nil];

        _semanticHistoryController = [[iTermSemanticHistoryController alloc] init];
        _semanticHistoryController.delegate = self;

        _urlActionHelper = [[iTermURLActionHelper alloc] initWithSemanticHistoryController:_semanticHistoryController];
        _urlActionHelper.delegate = self;
        _contextMenuHelper = [[iTermTextViewContextMenuHelper alloc] initWithURLActionHelper:_urlActionHelper];
        _urlActionHelper.smartSelectionActionTarget = _contextMenuHelper;

        _fontTable = [[iTermFontTable alloc] init];

        DLog(@"Begin tracking touches in view %@", self);
        self.allowedTouchTypes = NSTouchTypeMaskIndirect;
        [self setWantsRestingTouches:YES];
        threeFingerTapGestureRecognizer_ =
            [[ThreeFingerTapGestureRecognizer alloc] initWithTarget:self
                                                           selector:@selector(threeFingerTap:)];

        [self viewDidChangeBackingProperties];
        _indicatorsHelper = [[iTermIndicatorsHelper alloc] init];
        _indicatorsHelper.delegate = self;

        _selectionScrollHelper = [[iTermSelectionScrollHelper alloc] init];
        _selectionScrollHelper.delegate = self;

        _findOnPageHelper = [[iTermFindOnPageHelper alloc] init];
        _findOnPageHelper.delegate = self;

        _accessibilityHelper = [[iTermTextViewAccessibilityHelper alloc] init];
        _accessibilityHelper.delegate = self;

        _badgeLabel = [[iTermBadgeLabel alloc] init];
        _badgeLabel.delegate = self;

        // A new view under a still pointer must not take focus from the pane that has it.
        [[iTermPaneFocusFollowsMouse shared] freeze];

        _scrollAccumulator = [[iTermScrollAccumulator alloc] init];

        _horizontalScrollAccumulator = [[iTermScrollAccumulator alloc] init];
        _horizontalScrollAccumulator.sensitivity = [iTermAdvancedSettingsModel horizontalScrollingSensitivity];
        _horizontalScrollAccumulator.isVertical = NO;

        _keyboardHandler = [[iTermKeyboardHandler alloc] init];
        _keyboardHandler.delegate = self;

        _mouseHandler =
        [[PTYMouseHandler alloc] initWithSelectionScrollHelper:_selectionScrollHelper
                               threeFingerTapGestureRecognizer:threeFingerTapGestureRecognizer_
                                     pointerControllerDelegate:self
                     mouseReportingFrustrationDetectorDelegate:self];
        _mouseHandler.mouseDelegate = self;
        _notes = [[NSMutableArray alloc] init];
        _portholes = [[NSMutableArray alloc] init];
        _trackingChildWindows = [[NSMutableArray alloc] init];
        _buttons = [[NSMutableArray alloc] init];
        [self initARC];
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(accessibilityAnnounceNewOutputAfterSettle)
                                               object:nil];
    _mouseHandler = nil;
    _selection = nil;
    _oldSelection = nil;
    _smartSelectionRules = nil;

    [self removeAllTrackingAreas];
    if ([self isFindingCursor]) {
        [self.findCursorWindow close];
    }
    _findCursorWindow = nil;

    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _colorMap = nil;

    _fontTable = nil;

    _markedTextAttributes = nil;

    _semanticHistoryController = nil;

    cursor_ = nil;
    [threeFingerTapGestureRecognizer_ disconnectTarget];
    threeFingerTapGestureRecognizer_ = nil;

    _indicatorsHelper.delegate = nil;
    _indicatorsHelper = nil;
    _selectionScrollHelper.delegate = nil;
    _selectionScrollHelper = nil;
    _findOnPageHelper.delegate = nil;
    _findOnPageHelper = nil;
    _drawingHook = nil;
    _drawingHelper.delegate = nil;
    _drawingHelper = nil;
    _accessibilityHelper = nil;
    _lastAccessibilityCursorLineLocatedString = nil;
    _accessibilityPendingOutputStartAbsY = nil;
    _accessibilityPendingOutputCursorLineString = nil;
    _badgeLabel = nil;
    [_quickLookController close];
    _quickLookController = nil;
    _contextMenuHelper = nil;
    _highlightedRows = nil;
    _scrollAccumulator = nil;
    _horizontalScrollAccumulator = nil;
    _keyboardHandler.delegate = nil;
    _keyboardHandler = nil;
    _urlActionHelper.delegate = nil;
    _urlActionHelper = nil;
    _indicatorMessagePopoverViewController = nil;
    _notes = nil;
    _lastUrlActionCanceler = nil;
    _portholes = nil;
    _portholesNeedUpdatesJoiner = nil;
    _trackingChildWindows = nil;
    _hoverBlockCopyButton = nil;
    _hoverBlockFoldButton = nil;
    _buttons = nil;
    [_singleClickTimer invalidate];
    _singleClickTimer = nil;
    _marginColorWidthBuffer = nil;
    _marginColorTwiceHeightBuffer = nil;
    _cursorSlideAnimator.delegate = nil;
    _cursorSlideAnimator = nil;

}

- (void)setDataSource:(id<PTYTextViewDataSource>)dataSource {
    _dataSource = dataSource;
    if (dataSource) {
        _colorMap = _dataSource.colorMap;
    }
}

#pragma mark - NSObject

- (NSString *)description {
    return [NSString stringWithFormat:@"<PTYTextView: %p frame=%@ visibleRect=%@ dataSource=%@ delegate=%@ window=%@>",
            self,
            [NSValue valueWithRect:self.frame],
            [NSValue valueWithRect:[self visibleRect]],
            _dataSource,
            _delegate,
            self.window];
}

- (void)changeFont:(id)fontManager {
    if ([[[PreferencePanel sharedInstance] windowIfLoaded] isVisible]) {
        [[PreferencePanel sharedInstance] changeFont:fontManager];
    } else if ([[[PreferencePanel sessionsInstance] windowIfLoaded] isVisible]) {
        [[PreferencePanel sessionsInstance] changeFont:fontManager];
    }
}

#pragma mark - NSResponder

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return [self swiftValidateAllMenuItem:item];
}

- (BOOL)it_isTerminalResponder {
    return YES;
}

- (BOOL)resignFirstResponder {
    DLog(@"resign first responder: reset numTouches to 0");
    _mouseHandler.numTouches = 0;
    [_mouseHandler didResignFirstResponder];
    [self removeUnderline];
    [self placeFindCursorOnAutoHide];
    [_delegate textViewDidResignFirstResponder];
    DLog(@"resignFirstResponder %@", self);
    DLog(@"%@", [NSThread callStackSymbols]);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[iTermSecureKeyboardEntryController sharedInstance] update];
    });
    return YES;
}

- (BOOL)becomeFirstResponder {
    DLog(@"%@", [NSThread callStackSymbols]);
    [_mouseHandler didBecomeFirstResponder];
    [_delegate textViewDidBecomeFirstResponder];
    DLog(@"becomeFirstResponder %@", self);
    DLog(@"%@", [NSThread callStackSymbols]);
    [[iTermSecureKeyboardEntryController sharedInstance] update];
    return YES;
}

- (BOOL)scrolledToBottom {
    return [self swiftScrolledToBottom];
}

- (void)scrollLineUp:(id)sender {
    [self scrollBy:-[self.enclosingScrollView verticalLineScroll]];
}

- (void)scrollLineDown:(id)sender {
    [self scrollBy:[self.enclosingScrollView verticalLineScroll]];
}

- (void)scrollPageUp:(id)sender {
    [self scrollBy:-self.pageScrollHeight];
}

- (void)scrollPageDown:(id)sender {
    [self scrollBy:self.pageScrollHeight];
}

- (void)scrollHome {
    [self swiftScrollHome];
}

- (void)scrollEnd {
    [self swiftScrollEnd];
}

- (void)flagsChanged:(NSEvent *)theEvent {
    DLog(@"flagsChanged: cmd=%d opt=%d shift=%d ctrl=%d",
          !!(theEvent.it_modifierFlags & NSEventModifierFlagCommand),
          !!(theEvent.it_modifierFlags & NSEventModifierFlagOption),
          !!(theEvent.it_modifierFlags & NSEventModifierFlagShift),
          !!(theEvent.it_modifierFlags & NSEventModifierFlagControl));
    [_delegate textViewDidReceiveFlagsChangedEvent:theEvent];
    [self updateUnderlinedURLs:theEvent];
    if (self.window.isKeyWindow) {
        [[LattermGlyphInspector shared] updateWithEvent:theEvent inView:self];
    }
    NSString *string = [_keyboardHandler.keyMapper keyMapperStringForPreCocoaEvent:theEvent];
    if (string) {
        [_delegate insertText:string];
    }
    [super flagsChanged:theEvent];
}

#pragma mark - NSResponder Keyboard Input and Helpers

- (BOOL)performKeyEquivalent:(NSEvent *)theEvent {
    DLog(@"performKeyEquivalent self=%@ theEvent=%@", self, theEvent);
    if ([super performKeyEquivalent:theEvent]) {
        DLog(@"super performed it");
        return YES;
    }
    return [self swiftPerformKeyEquivalent:theEvent];
}

- (void)keyDown:(NSEvent *)event {
    _hasAccessibilitySelectedRange = NO;
    [_mouseHandler keyDown:event];
    [_keyboardHandler keyDown:event inputContext:self.inputContext];
}

- (void)keyUp:(NSEvent *)event {
    [self.delegate keyUp:event];
    [super keyUp:event];
}

- (BOOL)keyIsARepeat {
    return _keyboardHandler.keyIsARepeat;
}

- (TerminalCompositionLayout *)inputMethodLayout {
    if (!_inputComposition) {
        return nil;
    }
    return [_inputComposition layoutAtColumn:_dataSource.cursorX - 1
                                       width:_dataSource.width
                           ambiguousIsDouble:[_delegate textViewAmbiguousWidthCharsAreDoubleWidth]
                               normalization:[_delegate textViewUnicodeNormalizationForm]
                              unicodeVersion:[_delegate textViewUnicodeVersion]
                         softAlternateScreen:_dataSource.terminalSoftAlternateScreenMode];
}

- (int)numberOfIMELines {
    if (!_inputComposition) {
        return 0;
    }
    return MAX(0, _dataSource.cursorY - 1 + self.inputMethodLayout.occupiedRows - _dataSource.height);
}

#pragma mark - Scrolling Helpers

- (void)scrollBy:(CGFloat)deltaY {
    [self swiftScrollBy:deltaY];
}

- (CGFloat)pageScrollHeight {
    return [self swiftPageScrollHeight];
}

- (long long)absoluteScrollPosition {
    return [self swiftAbsoluteScrollPosition];
}

- (void)scrollToAbsoluteOffset:(long long)absOff height:(int)height {
    [self swiftScrollToAbsoluteOffset:absOff height:height];
}

- (BOOL)withRelativeCoord:(VT100GridAbsCoord)coord
                    block:(void (^ NS_NOESCAPE)(VT100GridCoord coord))block {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    if (coord.y < overflow) {
        return NO;
    }
    if (coord.y - overflow > INT_MAX) {
        return NO;
    }
    VT100GridCoord relative = VT100GridCoordMake(coord.x, coord.y - overflow);
    block(relative);
    return YES;
}

- (BOOL)withRelativeCoordRange:(VT100GridAbsCoordRange)range
                         block:(void (^ NS_NOESCAPE)(VT100GridCoordRange))block {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    VT100GridCoordRange relative = VT100GridCoordRangeFromAbsCoordRange(range, overflow);
    if (relative.start.x < 0) {
        return NO;
    }
    block(relative);
    return YES;
}

- (BOOL)withRelativeWindowedRange:(VT100GridAbsWindowedRange)range
                            block:(void (^ NS_NOESCAPE)(VT100GridWindowedRange))block {
    const long long overflow = _dataSource.totalScrollbackOverflow;
    if (range.coordRange.start.y < overflow || range.coordRange.start.y - overflow > INT_MAX) {
        return NO;
    }
    if (range.coordRange.end.y < overflow || range.coordRange.end.y - overflow > INT_MAX){
        return NO;
    }
    VT100GridWindowedRange relative = VT100GridWindowedRangeFromAbsWindowedRange(range, overflow);
    block(relative);
    return YES;
}

- (void)scrollToSelection {
    [self swiftScrollToSelection];
}

- (void)cancelMomentumScroll {
    _ignoreMomentumScroll = YES;
}

- (void)lockScroll {
    [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) setUserScroll:YES];
}

- (void)_scrollToLine:(int)line {
    [self swiftScrollToLine:line];
}

- (void)scrollToCenterLine:(int)line {
    [self swiftScrollToCenterLine:line];
}

- (void)scrollLineToTop:(int)line {
    [self swiftScrollLineToTop:line];
}

- (NSRange)visibleRelativeRange {
    return [self swiftVisibleRelativeRange];
}

- (NSRange)visibleAbsoluteRange {
    return [self swiftVisibleAbsoluteRange];
}

- (void)scrollLineNumberRangeIntoView:(VT100GridRange)range {
    [self swiftScrollLineNumberRangeIntoView:range];
}

- (void)scrollLineNumberRangeToTop:(VT100GridRange)range {
    [self swiftScrollLineNumberRangeToTop:range];
}

#pragma mark - NSView

// Overrides an NSView method.
- (NSRect)adjustScroll:(NSRect)proposedVisibleRect {
    proposedVisibleRect.origin.y = (int)(proposedVisibleRect.origin.y / _lineHeight + 0.5) * _lineHeight;
    return proposedVisibleRect;
}

// For Metal
- (void)requestDelegateRedraw {
    // An empty rect is a sentinel telling the delegate to invalidate the entire renderer view.
    [_delegate textViewNeedsDisplayInRect:NSZeroRect];
}

- (void)requestDelegateRedrawInRect:(NSRect)rect {
    DLog(@"-[PTYTextView requestDelegateRedrawInRect:%@]", NSStringFromRect(rect));
    if (NSIsEmptyRect(rect)) {
        [self requestDelegateRedraw];
        return;
    }
    // Translate from PTYTextView coordinates to the legacy renderer view's coordinates.
    rect.origin.y -= [self virtualOffset];
    [_delegate textViewNeedsDisplayInRect:rect];
}

- (void)removeAllTrackingAreas {
    while (self.trackingAreas.count) {
        [self removeTrackingArea:self.trackingAreas[0]];
    }
}

- (CGFloat)characterWidthScale {
    const CGFloat windowScale = self.window.screen.backingScaleFactor ?: self.window.backingScaleFactor;
    return iTermEffectiveCharacterWidthScale(windowScale);
}

- (void)updateCharacterWidthForBackingScaleIfNeeded {
    [self swiftUpdateCharacterWidthForBackingScaleIfNeeded];
}

- (void)viewDidChangeBackingProperties {
    CGFloat scale = [[[self window] screen] backingScaleFactor] ?: self.window.backingScaleFactor;
    BOOL isRetina = scale > 1;
    [self setDrawingHelperIsRetina:isRetina];
    [self updateCharacterWidthForBackingScaleIfNeeded];
}

- (void)setDrawingHelperIsRetina:(BOOL)isRetina {
    _drawingHelper.antiAliasedShift = isRetina ? 0.5 : 0;
    _drawingHelper.isRetina = isRetina;
}

- (void)viewWillMoveToWindow:(NSWindow *)win {
    if (win != self.window) {
        [[LattermGlyphInspector shared] hideInView:self];
    }
    if (!win && [self window]) {
        [self updateFileDropTargetsAtWindowPoint:NSZeroPoint visible:NO];
        [self removeAllTrackingAreas];
    }
    [super viewWillMoveToWindow:win];
}

// TODO: Not sure if this is used.
- (BOOL)shouldDrawInsertionPoint {
    return NO;
}

- (BOOL)isFlipped {
    return YES;
}

- (BOOL)isOpaque {
    return NO;
}

- (void)setFrameSize:(NSSize)newSize {
    DLog(@"Set frame size to %@ from\n%@",
          NSStringFromSize(newSize),
          [NSThread callStackSymbols]);
    [super setFrameSize:newSize];
    [self recomputeBadgeLabel];
    [self updatePortholeFrames];
}

#pragma mark Set Needs Display Helpers

- (void)setNeedsDisplayOnLine:(int)line {
    // The halo extends the dirty rect by one line on each side so that descenders spilling out
    // of line N into N+1 (and ascenders spilling out of line N into N-1) are not clipped away,
    // and so any leftover spill from the previous frame's glyph in those regions is repainted.
    const NSRect rect = NSMakeRect(0,
                                   line * _lineHeight,
                                   self.frame.size.width,
                                   _lineHeight);
    [self requestDelegateRedrawInRect:[self rectWithHalo:rect]];
}

- (void)setNeedsDisplayOnLine:(int)y inRange:(VT100GridRange)range {
    // Dirty tracking is per-line; the range is ignored. The drawing helper widens its draw
    // region for ligatures and oversize glyphs, so a tight one-row dirty rect is correct.
    [self setNeedsDisplayOnLine:y];
}

- (void)invalidateInputMethodEditorRect {
    [self swiftInvalidateInputMethodEditorRect];
}

- (void)viewDidMoveToWindow {
    DLog(@"View %@ did move to window %@\n%@", self, self.window, [NSThread callStackSymbols]);
    // If you change tabs while dragging you never get a mouseUp. Issue 8350.
    [_selection endLiveSelection];
    [super viewDidMoveToWindow];
    if (self.window) {
        [self updateCharacterWidthForBackingScaleIfNeeded];
    }
}

#pragma mark - NSView Mouse-Related Overrides

- (BOOL)wantsScrollEventsForSwipeTrackingOnAxis:(NSEventGestureAxis)axis {
    return (axis == NSEventGestureAxisHorizontal) ? YES : NO;
}

- (void)scrollWheel:(NSEvent *)event {
    if ([self swiftShouldIgnoreMomentumScrollForEvent:event]) {
        return;
    }
    const NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    if ([_mouseHandler scrollWheel:event pointInView:point]) {
        [super scrollWheel:event];
    }
}

- (void)mouseDown:(NSEvent *)event {
    [_singleClickTimer invalidate];
    _singleClickTimer = nil;
    
    [self.delegate textViewWillHandleMouseDown:event];
    [_mouseHandler mouseDown:event superCaller:^{ [super mouseDown:event]; }];
}

- (BOOL)mouseDownImpl:(NSEvent *)event {
    return [_mouseHandler mouseDownImpl:event];
}

- (void)mouseUp:(NSEvent *)event {
    [_mouseHandler mouseUp:event];
}

- (BOOL)wantsMouseMovementEvents {
    return [self swiftWantsMouseMovementEvents];
}

- (BOOL)hasTerminalButtons {
    return _buttons.count > 0 || _hoverBlockCopyButton != nil || _hoverBlockFoldButton != nil;
}

- (BOOL)mouseIsOverButtonInEvent:(NSEvent *)event {
    return [self swiftMouseIsOverButtonInEvent:event];
}

// Find the button that should handle a click at the given point if it's within a pill container
- (iTermTerminalButton *)buttonInPillContainerAtPoint:(NSPoint)point {
    return [self swiftButtonInPillContainerAtPoint:point];
}

// If this changes also update -wantsMouseMovementEvents.
- (void)mouseMoved:(NSEvent *)event {
    DLog(@"mouseMoved:%@", event);
    if ((event.modifierFlags & NSEventModifierFlagCommand) && self.window.isKeyWindow) {
        [[LattermGlyphInspector shared] updateWithEvent:event inView:self];
    }
    [self updateUnderlinedURLs:event];
    [self updateButtonHover:event.locationInWindow pressed:!!([NSEvent pressedMouseButtons] & 1)];
    [self updateCursor:event];
    [_mouseHandler mouseMoved:event];
}

- (void)mouseDragged:(NSEvent *)event {
    [self updateButtonHover:event.locationInWindow pressed:YES];
    [_mouseHandler mouseDragged:event];
}

- (void)rightMouseDown:(NSEvent *)event {
    [_mouseHandler rightMouseDown:event
                      superCaller:^{ [super rightMouseDown:event]; }];
}

- (void)rightMouseUp:(NSEvent *)event {
    [_mouseHandler rightMouseUp:event superCaller:^{ [super rightMouseUp:event]; } reportable:[_mouseHandler mouseEventIsReportable:event]];
}

- (void)rightMouseDragged:(NSEvent *)event {
    [_mouseHandler rightMouseDragged:event
                         superCaller:^{ [super rightMouseDragged:event]; }];
}

- (void)otherMouseDown:(NSEvent *)event {
    [_mouseHandler otherMouseDown:event];
}

- (void)otherMouseUp:(NSEvent *)event {
    [_mouseHandler otherMouseUp:event
                    superCaller:^{ [super otherMouseUp:event]; }
                     reportable:[_mouseHandler mouseEventIsReportable:event]];
}

- (void)otherMouseDragged:(NSEvent *)event {
    [_mouseHandler otherMouseDragged:event
                         superCaller:^{ [super otherMouseDragged:event]; }];
}

- (void)touchesBeganWithEvent:(NSEvent *)ev {
    _mouseHandler.numTouches = [[ev touchesMatchingPhase:NSTouchPhaseBegan | NSTouchPhaseStationary
                                                  inView:self] count];
    DLog(@"%@ Begin touch. numTouches_ -> %d", self, _mouseHandler.numTouches);
    [threeFingerTapGestureRecognizer_ touchesBeganWithEvent:ev];
}

- (void)touchesEndedWithEvent:(NSEvent *)ev {
    _mouseHandler.numTouches = [[ev touchesMatchingPhase:NSTouchPhaseStationary
                                                  inView:self] count];
    DLog(@"%@ End touch. numTouches_ -> %d", self, _mouseHandler.numTouches);
    [threeFingerTapGestureRecognizer_ touchesEndedWithEvent:ev];
}

- (void)touchesMovedWithEvent:(NSEvent *)event {
    DLog(@"%@ Move touch.", self);
    [threeFingerTapGestureRecognizer_ touchesMovedWithEvent:event];
}
- (void)touchesCancelledWithEvent:(NSEvent *)event {
    _mouseHandler.numTouches = 0;
    DLog(@"%@ Cancel touch. numTouches_ -> %d", self, _mouseHandler.numTouches);
    [threeFingerTapGestureRecognizer_ touchesCancelledWithEvent:event];
}

- (void)swipeWithEvent:(NSEvent *)event {
    [_mouseHandler swipeWithEvent:event];
}

- (void)pressureChangeWithEvent:(NSEvent *)event {
    [_mouseHandler pressureChangeWithEvent:event];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent {
    return [_mouseHandler acceptsFirstMouse:theEvent];
}

- (void)mouseExited:(NSEvent *)event {
    [[LattermGlyphInspector shared] hideInView:self];
    [self swiftMouseExited:event];
}

- (void)mouseEntered:(NSEvent *)event {
    DLog(@"Mouse entered %@", self);
    [_mouseHandler mouseEntered:event];
    [self updateUnderlinedURLs:event];
}

#pragma mark - NSView Mouse Helpers

- (void)sendFakeThreeFingerClickDown:(BOOL)isDown basedOnEvent:(NSEvent *)event {
    NSEvent *fakeEvent = isDown ? [event mouseDownEventFromGesture] : [event mouseUpEventFromGesture];

    [_mouseHandler performBlockWithThreeTouches:^{
        if (isDown) {
            DLog(@"Emulate three finger click down");
            [self mouseDown:fakeEvent];
            DLog(@"Returned from mouseDown");
        } else {
            DLog(@"Emulate three finger click up");
            [self mouseUp:fakeEvent];
            DLog(@"Returned from mouseDown");
        }
    }];
}

- (void)threeFingerTap:(NSEvent *)ev {
    if (![_mouseHandler threeFingerTap:ev]) {
        [self sendFakeThreeFingerClickDown:YES basedOnEvent:ev];
        [self sendFakeThreeFingerClickDown:NO basedOnEvent:ev];
    }
}

- (BOOL)it_wantsScrollWheelMomentumEvents {
    return [_mouseHandler wantsScrollWheelMomentumEvents];
}

- (void)it_scrollWheelMomentum:(NSEvent *)event {
    DLog(@"Scroll wheel momentum event!");
    [self scrollWheel:event];
}

#pragma mark - NSView Drawing

// We don't draw exactly the document visible rect because there could be scrollback overflow
// accumulated between the last call to -refresh and when it's time to draw. If `userScroll` is
// on then we want to draw the rect you have scrolled to in order to keep it from bouncing around.
// Note also that this excludes the top margin.
- (NSRect)adjustedDocumentVisibleRect {
    return [self adjustedDocumentVisibleRectIncludingTopMargin:NO];
}

- (NSRect)adjustedDocumentVisibleRectIncludingTopMargin:(BOOL)includeTopMargin {
    return [self swiftAdjustedDocumentVisibleRectIncludingTopMargin:includeTopMargin];
}

- (CGFloat)virtualOffset {
    return [self swiftVirtualOffset];
}

- (BOOL)shouldSmoothSlideFrom:(NSRect)from to:(NSRect)to {
    return [self swiftShouldSmoothSlideFrom:from to:to];
}

- (BOOL)smearGateIsOpen {
    return [self swiftSmearGateIsOpen];
}

- (void)smearCursorIfNeededWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper {
    [self smearCursorIfNeededWithDrawingHelper:drawingHelper
                                    legacyView:nil
                        startedLegacyAnimation:NULL];
}

// Returns YES via startedLegacyAnimation if a legacy slide animation was started.
// The caller should then draw the animated cursor and return early.
- (void)smearCursorIfNeededWithDrawingHelper:(iTermTextDrawingHelper *)drawingHelper
                                  legacyView:(NSView *)legacyView
                      startedLegacyAnimation:(BOOL *)startedLegacyAnimation {
    [self swiftSmearCursorIfNeededWithDrawingHelper:drawingHelper
                                         legacyView:legacyView
                             startedLegacyAnimation:startedLegacyAnimation];
}

#pragma mark - iTermCursorSlideAnimatorDelegate

- (void)cursorSlideAnimatorNeedsRedrawInRect:(NSRect)rect inView:(NSView *)view {
    [view setNeedsDisplayInRect:rect];
}

- (void)cursorSlideAnimatorSetAnimated:(BOOL)animated {
    _drawingHelper.animated = animated;
}

- (void)cursorSlideAnimatorRequestDelegateRedraw {
    [self requestDelegateRedraw];
}

#pragma mark - Cursor Animation Accessors

- (CGPoint)metalCursorAnimationPixelOffset {
    return [_cursorSlideAnimator cursorPixelOffset];
}

- (BOOL)slideAnimationInProgress {
    return _cursorSlideAnimator.animationInProgress;
}

// Draw in to another view which exactly coincides with the clip view, except it's inset on the top
// and bottom by the margin heights.
- (void)drawRect:(NSRect)rect inView:(NSView *)view {
    if (![_delegate textViewShouldDrawRect]) {
        // Metal code path in use
        [super drawRect:rect];
        return;
    }

    // Fast path for cursor slide animation: if we're animating and this is a redraw
    // of just the animation region, use the cached screenshot + interpolated cursor.
    if ([_cursorSlideAnimator drawAnimatedCursorInRect:rect]) {
        return;
    }

    if (_dataSource.width <= 0) {
        ITCriticalError(_dataSource.width < 0, @"Negative datasource width of %@", @(_dataSource.width));
        return;
    }
    DLog(@"drawing document visible rect %@ for %@", NSStringFromRect(self.textDrawingHelperVisibleRectExcludingTopMargin), self);
    DLog(@"numberOfLines=%@", @(self.dataSource.numberOfLines));

    const CGFloat virtualOffset = [self virtualOffset];

    const NSRect *constRectArray;
    NSInteger rectCount;
    [view getRectsBeingDrawn:&constRectArray count:&rectCount];
    NSMutableData *storage = [NSMutableData dataWithLength:sizeof(NSRect) * rectCount];
    NSRect *rectArray = (NSRect *)[storage mutableBytes];
    for (NSInteger i = 0; i < rectCount; i++) {
        rectArray[i] = constRectArray[i];
        rectArray[i].origin.y += virtualOffset;
        DLog(@"rectArray[%@]=%@", @(i), NSStringFromRect(rectArray[i]));
    }

    __block BOOL startedLegacyAnimation = NO;
    [self performBlockWithFlickerFixerGrid:^{
        // Initialize drawing helper
        [self drawingHelper];
        DLog(@"draw: minY=%@, absLine=%@",
             @(self.textDrawingHelperVisibleRectExcludingTopMargin.origin.y),
             @([_drawingHelper coordRangeForRect:self.textDrawingHelperVisibleRectExcludingTopMargin].start.y + _dataSource.totalScrollbackOverflow));

        if (_drawingHook) {
            // This is used by tests to customize the draw helper.
            _drawingHook(_drawingHelper);
        }

        // This must come BEFORE drawing so that the animator's animationInProgress is set
        // before cursor visibility is determined.
        // Pass the legacy view so the legacy animation approach is used instead of overlay.
        [self smearCursorIfNeededWithDrawingHelper:_drawingHelper
                                        legacyView:view
                            startedLegacyAnimation:&startedLegacyAnimation];

        NSRect virtualRect = rect;
        virtualRect.origin.y += virtualOffset;

        if (gDebugLogging) {
            DLog(@"DRAW vrect=%@ voff=%@ time=%@ session=%@", NSStringFromRect(virtualRect), @(virtualOffset), @([NSDate timeIntervalSinceReferenceDate]), self.delegate);
        }


        [NSGraphicsContext saveGraphicsState];
        [_drawingHelper drawTextViewContentInRect:virtualRect rectsPtr:rectArray rectCount:rectCount virtualOffset:virtualOffset];

        [NSGraphicsContext restoreGraphicsState];

        // Optional debug overlay: highlight each visible prompt mark's command
        // range (green) and excluded subranges (red). Gated by an advanced
        // setting and runs only on the legacy renderer (this method is only
        // reached when textViewShouldDrawRect returns YES).
        if ([iTermAdvancedSettingsModel debugShowPromptMarkRangesInLegacyRenderer]) {
            [NSGraphicsContext saveGraphicsState];
            [self drawDebugPromptMarkOverlayInRect:virtualRect virtualOffset:virtualOffset];
            [NSGraphicsContext restoreGraphicsState];
        }

        const NSRect indicatorsRect = NSRectSubtractingVirtualOffset(_drawingHelper.indicatorFrame, MAX(0, virtualOffset));

        // Draw indicators under timestamps since they take precedence.
        [_indicatorsHelper drawInFrame:indicatorsRect];
        [_drawingHelper drawTimestampsWithVirtualOffset:virtualOffset];

        // Not sure why this is needed, but for some reason this view draws over its subviews.
        // Don't do this during screenshot capture for animation - it causes unnecessary redraws.
        if (!_cursorSlideAnimator.capturingScreenshot) {
            for (NSView *subview in [self subviews]) {
                [subview setNeedsDisplay:YES];
            }
        }

        if (_drawingHelper.blinkingFound && _blinkAllowed) {
            // The user might have used the scroll wheel to cause blinking text to become
            // visible. Make sure the timer is running if anything onscreen is
            // blinking.
            [self.delegate textViewWillNeedUpdateForBlink];
        }

        // Handle cursor drawing during animation.
        // The normal draw above didn't draw the cursor because animationInProgress was YES.
        // Don't draw cursor during screenshot capture - we want the screenshot to be cursor-free.
        [_cursorSlideAnimator drawCursorAfterNormalDrawInView:view
                                             startedThisFrame:startedLegacyAnimation];
    }];
    [self shiftTrackingChildWindows];

    if (_drawingHelper.cursorBlinkFadeWantsRedraw) {
        // Keep the smooth-blink cycle going by scheduling another cursor redraw.
        // This is a self-sustaining loop that runs at the display refresh rate
        // (like the cursor slide animator) rather than relying on the session's
        // update cadence, which can be slow when idle. The delay is 0 mid-fade
        // and the remaining dwell time while holding at an extreme, so we don't
        // burn frames while the cursor is just sitting fully on or fully off.
        const NSTimeInterval delay = MAX(0, _drawingHelper.cursorBlinkFadeTimeUntilNextFrame);
        __weak __typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf setCursorNeedsDisplay];
        });
    }
}

#pragma mark - Debug overlay for prompt-mark ranges

// Walks every visible line, finds the unique prompt marks intersecting the
// viewport, and outlines each one's promptRange (blue), commandRange (green),
// and excludedSubranges (red). Cell coordinates are converted to view coords
// via the same rectForCoordRange helper the rest of the legacy draw path uses,
// so the outlines line up with cells exactly.
- (void)drawDebugPromptMarkOverlayInRect:(NSRect)rect virtualOffset:(CGFloat)virtualOffset {
    [self swiftDrawDebugPromptMarkOverlayInRect:rect virtualOffset:virtualOffset];
}

- (void)drawDebugRectsForAbsCoordRange:(VT100GridAbsCoordRange)absRange
                                 color:(NSColor *)color
                              overflow:(long long)overflow
                         virtualOffset:(CGFloat)virtualOffset {
    [self swiftDrawDebugRectsForAbsCoordRange:absRange
                                        color:color
                                     overflow:overflow
                                virtualOffset:virtualOffset];
}

// This view is visible only when annotations are revealed. They are subviews, and while macOS does
// sometimes decide to draw subviews of alpha=0 views, it doesn't always! So we make ourselves
// alpha=1 but clear when an annotation is visible.
- (void)drawRect:(NSRect)rect {
    DLog(@"-[PTYTextView drawRect:]");
    rect = NSIntersectionRect(rect, self.bounds);
    [[NSColor clearColor] set];
    NSRectFillUsingOperation(rect, NSCompositingOperationCopy);
}

// Note that this isn't actually the visible rect because it starts below the top margin.
- (NSRect)textDrawingHelperVisibleRectExcludingTopMargin {
    return [self adjustedDocumentVisibleRectIncludingTopMargin:NO];
}

- (NSRect)textDrawingHelperVisibleRectIncludingTopMargin {
    return [self adjustedDocumentVisibleRectIncludingTopMargin:YES];
}

- (NSRect)bottommostRectExcludingTopMargin:(BOOL)excludeTopMargin {
    const int height = _dataSource.height;
    return [self visibleRectExcludingTopMargin:excludeTopMargin
                                 startingAtRow:_dataSource.numberOfLines - height + self.numberOfIMELines];
}

- (NSRect)visibleRectExcludingTopMargin:(BOOL)excludeTopMargin
                          startingAtRow:(int)row {
    return [self swiftVisibleRectExcludingTopMargin:excludeTopMargin startingAtRow:row];
}

- (void)performBlockWithFlickerFixerGrid:(void (NS_NOESCAPE ^)(void))block {
    __block PTYTextViewSynchronousUpdateState *originalState = nil;
    [_dataSource performBlockWithSavedGrid:^(id<PTYTextViewSynchronousUpdateStateReading>  _Nullable savedState) {
        if (savedState) {
            originalState = [self syncUpdateState];
            DLog(@"PTYTextView.performBlockWithFlickerFixerGrid: set cursorVisible=%@", self->_cursorVisible ? @"true": @"false");
            [self loadSyncUpdateState:savedState];
        } else {
            DLog(@"PTYTextView.performBlockWithFlickerFixerGrid: (no saved grid) cursorVisible=%@", self->_cursorVisible ? @"true": @"false");
        }

        block();
    }];
    if (originalState) {
        [self loadSyncUpdateState:originalState];
    }
}

- (void)loadSyncUpdateState:(id<PTYTextViewSynchronousUpdateStateReading>)savedState {
    _cursorVisible = savedState.cursorVisible;
    _drawingHelper.colorMap = savedState.colorMap;
    _colorMap = savedState.colorMap;
}

- (PTYTextViewSynchronousUpdateState *)syncUpdateState {
    PTYTextViewSynchronousUpdateState *originalState = [[PTYTextViewSynchronousUpdateState alloc] init];
    originalState.colorMap = _colorMap;
    originalState.cursorVisible = _cursorVisible;
    return originalState;
}


- (void)setSuppressDrawing:(BOOL)suppressDrawing {
    if (suppressDrawing == _suppressDrawing) {
        return;
    }
    DLog(@"Set suppressDrawing to %@ from %@", @(suppressDrawing), [NSThread callStackSymbols]);
    _suppressDrawing = suppressDrawing;
    [self swiftDidChangeSuppressDrawing:suppressDrawing];
}

- (BOOL)drawingHelperIsValid {
    return _drawingHelper.delegate != nil;
}

// Configures a drawing helper with all necessary properties.
// If forOffscreen is YES, interactive features (cursor, selection, etc.) are disabled.
// This is the single source of truth for drawing helper configuration.
- (void)configureDrawingHelper:(iTermTextDrawingHelper *)helper forOffscreen:(BOOL)forOffscreen {
    // Rendering settings that apply to both onscreen and offscreen
    helper.cellSize = NSMakeSize(_charWidth, _lineHeight);
    helper.cellSizeWithoutSpacing = NSMakeSize(_charWidthWithoutSpacing, _charHeightWithoutSpacing);
    helper.ambiguousIsDoubleWidth = [_delegate textViewAmbiguousWidthCharsAreDoubleWidth];
    helper.normalization = [_delegate textViewUnicodeNormalizationForm];
    helper.hasBackgroundImage = [_delegate textViewHasBackgroundImage];
    helper.gridSize = VT100GridSizeMake(_dataSource.width, _dataSource.height);
    helper.numberOfLines = _dataSource.numberOfLines;
    helper.totalScrollbackOverflow = [_dataSource totalScrollbackOverflow];
    helper.numberOfScrollbackLines = [_dataSource numberOfScrollbackLines];
    helper.reverseVideo = _dataSource.terminalReverseVideo;
    helper.transparencyAlpha = [self transparencyAlpha];
    helper.now = [NSDate timeIntervalSinceReferenceDate];
    helper.thinStrokes = _thinStrokes;
    helper.baselineOffset = [self minimumBaselineOffset];
    helper.underlineOffset = [self minimumUnderlineOffset];
    helper.boldAllowed = _useBoldFont;
    helper.italicAllowed = _useItalicFont;
    helper.fontProvider = _fontTable.fontProvider;
    helper.unicodeVersion = [_delegate textViewUnicodeVersion];
    helper.asciiLigatures = _fontTable.anyASCIIDefaultLigatures || _asciiLigatures;
    helper.nonAsciiLigatures = _fontTable.anyNonASCIIDefaultLigatures || _nonAsciiLigatures;
    helper.useNativePowerlineGlyphs = self.useNativePowerlineGlyphs;
    helper.forceAntialiasingOnRetina = [iTermAdvancedSettingsModel forceAntialiasingOnRetina];
    helper.blend = MIN(MAX(0.05, [_delegate textViewBlend]), 1);
    helper.colorMap = _colorMap;
    helper.fontTable = self.fontTable;
    helper.kittyImageDraws = [self.dataSource kittyImageDraws];
    helper.marginColor = _marginColor;
    helper.extraMargins = forOffscreen ? NSEdgeInsetsZero : self.delegate.textViewExtraMargins;

    // Properties set by setters that affect rendering
    BOOL isRetina = self.window.backingScaleFactor > 1;
    helper.isRetina = isRetina;
    helper.antiAliasedShift = isRetina ? 0.5 : 0;
    helper.useNonAsciiFont = _useNonAsciiFont;
    helper.useCustomBoldColor = _useCustomBoldColor;
    // These properties are only stored in _drawingHelper (no backing ivars), so copy from there
    helper.asciiAntiAlias = _drawingHelper.asciiAntiAlias;
    helper.nonAsciiAntiAlias = _drawingHelper.nonAsciiAntiAlias;
    helper.minimumContrast = _drawingHelper.minimumContrast;
    helper.transparencyAffectsOnlyDefaultBackgroundColor = _drawingHelper.transparencyAffectsOnlyDefaultBackgroundColor;
    helper.useSmartCursorColor = _drawingHelper.useSmartCursorColor;

    if (forOffscreen) {
        // Offscreen rendering: disable all interactive features
        helper.showStripes = NO;
        helper.cursorBlinking = NO;
        helper.excess = 0;
        helper.selection = nil;
        helper.cursorGuideColor = nil;
        helper.cursorCoord = VT100GridCoordMake(-1, -1);
        helper.textViewIsActiveSession = NO;
        helper.textViewIsFirstResponder = NO;
        helper.isInKeyWindow = NO;
        helper.shouldDrawFilledInCursor = NO;
        helper.isFrontTextView = NO;
        helper.showSearchingCursor = NO;
        helper.copyMode = NO;
        helper.copyModeSelecting = NO;
        helper.copyModeCursorCoord = VT100GridCoordMake(-1, -1);
        helper.badgeTopMargin = 0;
        helper.badgeRightMargin = 0;
        helper.shouldShowTimestamps = NO;
        helper.softAlternateScreenMode = NO;
        helper.useSelectedTextColor = NO;
        helper.isCursorVisible = NO;
        helper.linesToSuppress = VT100GridRangeMake(-1, 0);
        helper.pointsOnBottomToSuppressDrawing = 0;
        helper.forceRegularBottomMargin = NO;
        helper.folds = nil;
        helper.rightExtra = 0;
        helper.panelReservation = 0;
        helper.highlightedBlockLineRange = NSMakeRange(NSNotFound, 0);
        helper.timestampBaseline = 0;
        helper.highlightCursorLine = NO;
        helper.blinkAllowed = NO;
        helper.blinkingItemsVisible = YES;
    } else {
        helper.inputMethodLayout = self.inputMethodLayout;
        helper.numberOfIMELines = self.numberOfIMELines;
        // Onscreen rendering: use actual values
        helper.showStripes = (_showStripesWhenBroadcastingInput &&
                              [_delegate textViewSessionIsBroadcastingInput:YES]);
        helper.cursorBlinking = [self isCursorBlinking];
        helper.excess = [self excess];
        helper.selection = _selection;
        helper.cursorGuideColor = [_delegate textViewCursorGuideColor];
        helper.cursorCoord = VT100GridCoordMake(_dataSource.cursorX - 1,
                                                _dataSource.cursorY - 1);
        helper.textViewIsActiveSession = [self.delegate textViewIsActiveSession];
        helper.textViewIsFirstResponder = self.window.firstResponder == self;
        helper.isInKeyWindow = [self isInKeyWindow];
        helper.shouldDrawFilledInCursor = [[iTermPaneFocusFollowsMouse shared] hasStolenKeyFocusForView:self];
        helper.isFrontTextView = (self == [[iTermController sharedInstance] frontTextView]);
        helper.showSearchingCursor = _showSearchingCursor;
        helper.copyMode = _delegate.textViewCopyMode;
        helper.copyModeSelecting = _delegate.textViewCopyModeSelecting;
        helper.copyModeCursorCoord = _delegate.textViewCopyModeCursorCoord;
        helper.badgeTopMargin = [_delegate textViewBadgeTopMargin];
        helper.badgeRightMargin = [_delegate textViewBadgeRightMargin];
        helper.shouldShowTimestamps = self.showTimestamps;
        helper.softAlternateScreenMode = self.dataSource.terminalSoftAlternateScreenMode;
        helper.useSelectedTextColor = self.delegate.textViewShouldUseSelectedTextColor;
        const BOOL autoComposerOpen = [self.delegate textViewIsAutoComposerOpen];
        helper.isCursorVisible = _cursorVisible && !autoComposerOpen;
        helper.linesToSuppress = self.delegate.textViewLinesToSuppressDrawing;
        helper.pointsOnBottomToSuppressDrawing = self.delegate.textViewPointsOnBottomToSuppressDrawing;
        helper.forceRegularBottomMargin = autoComposerOpen;
        const VT100GridRange range = [self rangeOfVisibleLines];
        helper.folds = [self.dataSource foldsInRange:range];
        helper.rightExtra = self.delegate.textViewRightExtra;
        helper.panelReservation = self.delegate.textViewPanelReservation;
        helper.highlightedBlockLineRange = _hoverBlockFoldButton ? [self relativeRangeFromAbsLineRange:_hoverBlockFoldButton.absLineRange] : NSMakeRange(NSNotFound, 0);
        helper.timestampBaseline = _timestampBaseline;
    }
}

- (iTermTextDrawingHelper *)drawingHelper {
    [self configureDrawingHelper:_drawingHelper forOffscreen:NO];

    DLog(@"PTYTextView: setting kittyImageDraws on drawingHelper, count=%lu", (unsigned long)_drawingHelper.kittyImageDraws.count);
    if (gDebugLogging) {
        for (NSUInteger i = 0; i < _drawingHelper.kittyImageDraws.count; i++) {
            iTermKittyImageDraw *draw = _drawingHelper.kittyImageDraws[i];
            DLog(@"  draw[%lu]: imageID=%u (0x%x) placementID=%u virtual=%@ placementSize=%dx%d",
                 (unsigned long)i, draw.imageID, draw.imageID, draw.placementID,
                 draw.virtual ? @"YES" : @"NO",
                 draw.placementSize.width, draw.placementSize.height);
        }
    }

    [_drawingHelper updateCachedMetrics];
    [self updateTooltipsForButtons:[_drawingHelper updateButtonFrames]];

    CGFloat rightMargin = 0;
    if (self.showTimestamps) {
        [_drawingHelper createTimestampDrawingHelperWithFontInfo:_fontTable.asciiFont];
        rightMargin = _drawingHelper.timestampDrawHelper.maximumWidth + 8;
    }
    // Indicators must also clear the right-gutter panels, which sit outboard
    // of where timestamps draw.
    rightMargin += self.delegate.textViewPanelReservation;
    _drawingHelper.indicatorFrame = [self configureIndicatorsHelperWithRightMargin:rightMargin];
    [_drawingHelper didFinishSetup];

    return _drawingHelper;
}

// Creates a new drawing helper configured for offscreen rendering.
// This helper is independent of _drawingHelper and can be used without affecting screen rendering.
- (iTermTextDrawingHelper *)newDrawingHelperForOffscreenRendering {
    iTermTextDrawingHelper *helper = [[iTermTextDrawingHelper alloc] init];
    helper.delegate = (id<iTermTextDrawingHelperDelegate>)self;
    [self configureDrawingHelper:helper forOffscreen:YES];
    [helper didFinishSetup];
    return helper;
}

- (void)updateTooltipsForButtons:(NSArray<iTermTerminalButton *> *)buttons {
    [self swiftUpdateTooltipsForButtons:buttons];
}

- (NSRange)relativeRangeFromAbsLineRange:(NSRange)absRange {
    return [self swiftRelativeRangeFromAbsLineRange:absRange];
}

- (NSPoint)currentMouseCursorCoordinate:(out BOOL *)validPtr {
    return [self swiftCurrentMouseCursorCoordinate:validPtr];
}

- (NSColor *)defaultBackgroundColor {
    CGFloat alpha = [self useTransparency] ? 1 - _transparency : 1;
    return [[_colorMap processedBackgroundColorForBackgroundColor:[_colorMap colorForKey:kColorMapBackground]] colorWithAlphaComponent:alpha];
}

- (NSColor *)defaultTextColor {
    return [_colorMap processedTextColorForTextColor:[_colorMap colorForKey:kColorMapForeground]
                                 overBackgroundColor:[self defaultBackgroundColor]
                              disableMinimumContrast:NO];
}

- (void)updateMarkedTextAttributes {
    [self swiftUpdateMarkedTextAttributes];
}

- (void)updateScrollerForBackgroundColor {
    [self swiftUpdateScrollerForBackgroundColor];
}

// Number of extra lines below the last line of text that are always the background color.
// This is 2 except for just after the frame has changed and things are resizing.
- (double)excess {
    return [self swiftExcess];
}

- (void)markFrameAnimated {
    // Updating cadence must not reconfigure the complete drawing helper between Metal frames.
    _drawingHelper.animated = YES;
}

- (BOOL)getAndResetDrawingAnimatedImageFlag {
    // Also return YES if cursor slide animation is in progress, to ensure
    // Metal keeps rendering at high cadence during the animation
    BOOL animatorInProgress = _cursorSlideAnimator.animationInProgress;
    BOOL result = _drawingHelper.animated || animatorInProgress;
    _drawingHelper.animated = NO;
    return result;
}

- (BOOL)hasUnderline {
    return _drawingHelper.underlinedRange.coordRange.start.x >= 0;
}

// Reset underlined chars indicating cmd-clickable url.
- (BOOL)removeUnderline {
    return [self swiftRemoveUnderline];
}

#pragma mark - Indicators

- (NSRect)configureIndicatorsHelperWithRightMargin:(CGFloat)rightMargin {
    NSColor *backgroundColor = [_colorMap colorForKey:kColorMapBackground];
    return [self swiftConfigureIndicatorsHelper:_indicatorsHelper
                                    rightMargin:rightMargin
                                         isDark:[backgroundColor isDark]
                                   debugLogging:gDebugLogging
                           showRememberedAlerts:gShowRememberedAlerts];
}

- (void)useBackgroundIndicatorChanged:(NSNotification *)notification {
    _showStripesWhenBroadcastingInput = [iTermApplication.sharedApplication delegate].useBackgroundPatternIndicator;
    [self requestDelegateRedraw];
}

#pragma mark - Geometry

- (NSRect)scrollViewContentSize {
    NSRect r = NSMakeRect(0, 0, 0, 0);
    r.size = [[self enclosingScrollView] contentSize];
    return r;
}

- (CGFloat)desiredHeight {
    // Force the height to always be correct
    return ([_dataSource numberOfLines] * _lineHeight +
            [self excess] +
            self.numberOfIMELines * _lineHeight);
}

- (NSPoint)locationInTextViewFromEvent:(NSEvent *)event {
    NSPoint locationInWindow = [event locationInWindow];
    NSPoint locationInTextView = [self convertPoint:locationInWindow fromView:nil];
    locationInTextView.x = ceil(locationInTextView.x);
    locationInTextView.y = ceil(locationInTextView.y);
    // Clamp the y position to be within the view. Sometimes we get events we probably shouldn't.
    locationInTextView.y = MIN(self.frame.size.height - 1,
                               MAX(0, locationInTextView.y));
    return locationInTextView;
}

- (BOOL)coordinateIsInMutableArea:(VT100GridCoord)coord {
    return coord.y >= self.dataSource.numberOfScrollbackLines;
}

- (NSRect)visibleContentRect {
    NSRect visibleRect = [[self enclosingScrollView] documentVisibleRect];
    visibleRect.size.height -= [self excess];
    visibleRect.size.height -= [iTermPreferences topBottomMargins];
    return visibleRect;
}

- (VT100GridRange)rangeOfVisibleLines {
    NSRect visibleRect = [self visibleContentRect];
    int start = [self coordForPoint:visibleRect.origin allowRightMarginOverflow:NO].y;
    int end = [self coordForPoint:NSMakePoint(0, NSMaxY(visibleRect) - 1) allowRightMarginOverflow:NO].y;
    return VT100GridRangeMake(start, MAX(0, end - start + 1));
}

- (long long)firstVisibleAbsoluteLineNumber {
    NSRect visibleRect = [[self enclosingScrollView] documentVisibleRect];
    long long firstVisibleLine = visibleRect.origin.y / _lineHeight;
    return firstVisibleLine + _dataSource.totalScrollbackOverflow;
}

- (NSRect)gridRect {
    NSRect visibleRect = [self visibleRect];
    int lineStart = [_dataSource numberOfLines] - [_dataSource height];
    int lineEnd = [_dataSource numberOfLines];
    return NSMakeRect(visibleRect.origin.x,
                      lineStart * _lineHeight,
                      visibleRect.origin.x + visibleRect.size.width,
                      (lineEnd - lineStart + 1) * _lineHeight);
}

- (NSRect)rectWithHalo:(NSRect)rect {
    const int kHaloWidth = 4;
    rect.origin.x = rect.origin.x - _charWidth * kHaloWidth;
    rect.origin.y -= _lineHeight;
    rect.size.width = self.frame.size.width + _charWidth * 2 * kHaloWidth;
    rect.size.height += _lineHeight * 2;

    return rect;
}

#pragma mark - Accessors

- (void)setHighlightCursorLine:(BOOL)highlightCursorLine {
    _drawingHelper.highlightCursorLine = highlightCursorLine;
}

- (BOOL)highlightCursorLine {
    return _drawingHelper.highlightCursorLine;
}

- (void)setUseNonAsciiFont:(BOOL)useNonAsciiFont {
    _drawingHelper.useNonAsciiFont = useNonAsciiFont;
    _useNonAsciiFont = useNonAsciiFont;
    [self requestDelegateRedraw];
    [self updateMarkedTextAttributes];
}

- (void)setAntiAlias:(BOOL)asciiAntiAlias nonAscii:(BOOL)nonAsciiAntiAlias {
    _drawingHelper.asciiAntiAlias = asciiAntiAlias;
    _drawingHelper.nonAsciiAntiAlias = nonAsciiAntiAlias;
    [self requestDelegateRedraw];
}

- (void)setUseBoldFont:(BOOL)boldFlag {
    _useBoldFont = boldFlag;
    [self requestDelegateRedraw];
}

- (void)setThinStrokes:(iTermThinStrokesSetting)thinStrokes {
    _thinStrokes = thinStrokes;
    [self requestDelegateRedraw];
}

- (void)setAsciiLigatures:(BOOL)asciiLigatures {
    _asciiLigatures = asciiLigatures;
    [self requestDelegateRedraw];
}

- (void)setNonAsciiLigatures:(BOOL)nonAsciiLigatures {
    _nonAsciiLigatures = nonAsciiLigatures;
    [self requestDelegateRedraw];
}

- (void)setUseItalicFont:(BOOL)italicFlag {
    _useItalicFont = italicFlag;
    [self requestDelegateRedraw];
}


- (void)setUseBoldColor:(BOOL)flag brighten:(BOOL)brighten {
    _useCustomBoldColor = flag;
    _brightenBold = brighten;
    _drawingHelper.useCustomBoldColor = flag;
    [self requestDelegateRedraw];
}

- (void)setBlinkAllowed:(BOOL)value {
    _drawingHelper.blinkAllowed = value;
    _blinkAllowed = value;
    [self requestDelegateRedraw];
}

- (void)setCursorNeedsDisplay {
    [self requestDelegateRedrawInRect:[self rectWithHalo:[self cursorFrame]]];
}

- (void)setCursorType:(ITermCursorType)value {
    _drawingHelper.cursorType = value;
    [self markCursorDirty];
}

- (NSDictionary *)markedTextAttributes {
    return _markedTextAttributes;
}

- (void)setMarkedTextAttributes:(NSDictionary *)attr {
    _markedTextAttributes = attr;
}

- (void)setFontTable:(iTermFontTable *)fontTable
   horizontalSpacing:(CGFloat)horizontalSpacing
     verticalSpacing:(CGFloat)verticalSpacing {
    [self swiftSetFontTable:fontTable
          horizontalSpacing:horizontalSpacing
            verticalSpacing:verticalSpacing];
}

- (void)didUpdateFont {
    [self swiftDidUpdateFont];
}

- (void)setLineHeight:(double)aLineHeight {
    _lineHeight = ceil(aLineHeight);
    _drawingHelper.cellSize = NSMakeSize(_charWidth, _lineHeight);
    _drawingHelper.cellSizeWithoutSpacing = NSMakeSize(_charWidthWithoutSpacing, _charHeightWithoutSpacing);
}

- (void)setCharWidth:(double)width {
    _charWidth = iTermQuantizeCharacterWidth(width, [self characterWidthScale]);
    _drawingHelper.cellSize = NSMakeSize(_charWidth, _lineHeight);
    _drawingHelper.cellSizeWithoutSpacing = NSMakeSize(_charWidthWithoutSpacing, _charHeightWithoutSpacing);
}

- (void)toggleShowTimestamps:(id)sender {
    [self.delegate textviewToggleTimestampsMode];
}

- (BOOL)mouseIsOverScroller {
    if (!self.window || !self.enclosingScrollView) {
        return NO;
    }
    const NSPoint screenLocation = [NSEvent mouseLocation];
    const NSPoint windowLocation = [self.window convertPointFromScreen:screenLocation];
    const NSPoint location = [self convertPoint:windowLocation fromView:nil];
    const CGFloat hotWidth = 22;  // A strip of this width on the right of the scrollview will be considered over the scroller.
    const NSRect scrollerRectInScrollview = NSMakeRect(NSWidth(self.enclosingScrollView.bounds) - hotWidth, 0, hotWidth, NSHeight(self.enclosingScrollView.bounds));
    const NSRect scrollerRect = [self convertRect:scrollerRectInScrollview fromView:self.enclosingScrollView];
    return NSPointInRect(location, scrollerRect);
}

- (BOOL)showTimestamps {
    switch ([self.delegate textviewTimestampsMode]) {
        case iTermTimestampsModeOverlap:
        case iTermTimestampsModeAdjacent:
            return YES;
        case iTermTimestampsModeOff:
            return NO;
        case iTermTimestampsModeHover:
            return [self mouseIsOverScroller];
    }
    return NO;
}

- (iTermTimestampsMode)timestampsMode {
    return [self.delegate textviewTimestampsMode];
}

- (void)setCursorVisible:(BOOL)cursorVisible {
    DLog(@"setCursorVisible:%@", cursorVisible ? @"true" : @"false");
    [self markCursorDirty];
    _cursorVisible = cursorVisible;
}

- (BOOL)cursorVisible {
    return _cursorVisible;
}

- (CGFloat)minimumBaselineOffset {
    return _fontTable.baselineOffset;
}

- (CGFloat)minimumUnderlineOffset {
    return _fontTable.underlineOffset;
}

- (void)setTransparency:(double)fVal {
    if (_transparency == fVal) {
        return;
    }
    _transparency = fVal;
    [self requestDelegateRedraw];
    [_delegate textViewTransparencyDidChange];
}

- (void)setTransparencyAffectsOnlyDefaultBackgroundColor:(BOOL)value {
    _drawingHelper.transparencyAffectsOnlyDefaultBackgroundColor = value;
    [self requestDelegateRedraw];
}

- (float)blend {
    return _drawingHelper.blend;
}

- (void)setBlend:(float)fVal {
    _drawingHelper.blend = MIN(MAX(0.05, fVal), 1);
    [self requestDelegateRedraw];
}

- (void)setUseSmartCursorColor:(BOOL)value {
    _drawingHelper.useSmartCursorColor = value;
}

- (BOOL)useSmartCursorColor {
    return _drawingHelper.useSmartCursorColor;
}

- (void)setMinimumContrast:(double)value {
    DLog(@"Text view's min contrast for delegate %p is %f", self.delegate, value);
    _drawingHelper.minimumContrast = value;
}

- (BOOL)useTransparency {
    return [_delegate textViewWindowUsesTransparency];
}

- (double)transparencyAlpha {
    if (self.window.isKeyWindow && [iTermPreferences boolForKey:kPreferenceKeyDisableTransparencyForKeyWindow]) {
        return 1;
    }
    return [self useTransparency] ? 1.0 - _transparency : 1.0;
}

#pragma mark - Focus

// This exists to work around an apparent OS bug described in issue 2690. Under some circumstances
// (which I cannot reproduce) the key window will be an NSToolbarFullScreenWindow and the iTermTerminalWindow
// will be one of the main windows. NSToolbarFullScreenWindow doesn't appear to handle keystrokes,
// so they fall through to the main window. We'd like the cursor to blink and have other key-
// window behaviors in this case.
- (BOOL)isInKeyWindow {
    return [self swiftIsInKeyWindow];
}

#pragma mark - Blinking

- (BOOL)isCursorBlinking {
    if (_blinkingCursor &&
        [self isInKeyWindow] &&
        [_delegate textViewIsActiveSession]) {
        return YES;
    } else {
        return NO;
    }
}

#pragma mark - Refresh

// WARNING: Do not call this function directly. Call
// -[refresh] instead, as it ensures scrollback overflow
// is dealt with so that this function can dereference
// [_dataSource dirty] correctly.
- (BOOL)updateDirtyRects:(BOOL *)foundDirtyPtr haveScrolled:(BOOL)haveScrolled {
    BOOL anythingIsBlinking = NO;
    BOOL foundDirty = NO;

    // Flip blink bit if enough time has passed. Mark blinking cursor dirty
    // when it blinks.
    BOOL redrawBlink = [self shouldRedrawBlinkingObjects];
    if (redrawBlink) {
        DebugLog(@"Time to redraw blinking objects");
        if (_blinkingCursor && [self isInKeyWindow]) {
            // Blink flag flipped and there is a blinking cursor. Make it redraw.
            [self setCursorNeedsDisplay];
        }
    }
    const int width = [_dataSource width];

    // Any characters that changed selection status since the last update or
    // are blinking should be set dirty.
    anythingIsBlinking = [self _markChangedSelectionAndBlinkDirty:redrawBlink];

    // Copy selection position to detect change in selected chars next call.
    _oldSelection = [_selection copy];

    // Redraw lines with dirty characters
    // IMPORTANT NOTE: This only checks the mutable section of the grid, not the visible area!
    const int numberOfLines = _dataSource.numberOfLines;
    int lineStart = numberOfLines - [_dataSource height];
    int lineEnd = [_dataSource numberOfLines];
    // lineStart to lineEnd is the region that is the screen when the scrollbar
    // is at the bottom of the frame.

    long long totalScrollbackOverflow = [_dataSource totalScrollbackOverflow];
    int allDirty = [_dataSource isAllDirty] ? 1 : 0;

    VT100GridCoord cursorPosition = VT100GridCoordMake([_dataSource cursorX] - 1,
                                                       [_dataSource cursorY] - 1);
    int cursorLines[2] = { -1, -1 };
    if (_previousCursorCoord.x != cursorPosition.x ||
        _previousCursorCoord.y - totalScrollbackOverflow != cursorPosition.y) {
        DLog(@"Redraw previous cursor line (%d) and current cursor line (%d)",
             (int)(_previousCursorCoord.y - totalScrollbackOverflow),
             cursorPosition.y);
        const int previous = totalScrollbackOverflow - totalScrollbackOverflow;
        if (previous >= 0 && previous < numberOfLines) {
            cursorLines[0] = lineStart + _previousCursorCoord.y - totalScrollbackOverflow;
        } else {
            cursorLines[0] = lineStart + cursorPosition.y;
        }
        cursorLines[1] = lineStart + cursorPosition.y;

        // Set _previousCursorCoord to new cursor position
        _previousCursorCoord = VT100GridAbsCoordMake(cursorPosition.x,
                                                     cursorPosition.y + totalScrollbackOverflow);
    }

    // Remove results from dirty lines and mark parts of the view as needing display.
    NSMutableIndexSet *cleanLines = [NSMutableIndexSet indexSet];

    // We must update the margin color, which in minimal can cause the window chrome color to change.
    // That can trigger a layout pass, which is not safe to do here because it runs in a
    // side effect. So check if it would change, which is rare, and then actually modify it in the
    // next spin.
    const BOOL marginColorShouldChange = [self updateMarginColorState];
    if (marginColorShouldChange) {
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf updateMarginColorState];
            [weakSelf.delegate textViewMarginColorDidChange];
            [weakSelf requestDelegateRedraw];
        });
    }
    if (allDirty) {
        foundDirty = YES;
        DLog(@"allDirty=YES");
        const NSRange range = NSMakeRange(lineStart + totalScrollbackOverflow,
                                          lineEnd - lineStart);
        [_findOnPageHelper removeHighlightsInRange:range];
        [_findOnPageHelper removeSearchResultsInRange:range];
        [self requestDelegateRedraw];
    } else {
        // A screen scroll shifts -virtualOffset, which is the translation we
        // use to convert between PTYTextView coordinates (used by per-line
        // invalidation) and the legacy view's coordinate space (used by AppKit's
        // dirty tracking). Any pending small dirty rect that was enqueued before
        // the scroll is still sitting in the legacy view at its pre-scroll
        // legacy-coord y, but -drawRect: would translate it back using the new
        // virtualOffset and ask the helper to repaint a different PTYTextView
        // row. Lines that scrolled into a new screen position aren't marked
        // dirty by VT100Grid either. Force a full redraw so AppKit unions it
        // with anything already pending and the visible area is reconciled.
        //
        // The highlight/search-result bookkeeping stays per-line: a scroll
        // shifts pixels but absolute-line keys in iTermFindOnPageHelper are
        // unaffected, so wiping the whole grid range here would drop matches
        // on lines that merely moved up the screen.
        if (haveScrolled) {
            DLog(@"haveScrolled=YES");
            [self requestDelegateRedraw];
        }
        for (int y = lineStart; y < lineEnd; y++) {
            VT100GridRange range = [_dataSource dirtyRangeForLine:y - lineStart];
            if (y == cursorLines[0] || y == cursorLines[1]) {
                range = VT100GridRangeMake(0, width);
            }
            if (range.length > 0) {
                DLog(@"Line %d is dirty", y);
                foundDirty = YES;
                // TODO: It would be more correct to remove all search results from this point down and reset the cursor location to the start of the first dirty line. VT100Screen.savedFindContextAbsPos can be after some of the dirty cells causing them not to be searched.
                [_findOnPageHelper removeHighlightsInRange:NSMakeRange(y + totalScrollbackOverflow, 1)];
                [_findOnPageHelper removeSearchResultsInRange:NSMakeRange(y + totalScrollbackOverflow, 1)];
                // No per-line invalidation needed if we already requested a
                // full redraw above; AppKit's dirty rect is the full bounds.
                if (!haveScrolled) {
                    [self setNeedsDisplayOnLine:y];
                }
            } else if (!haveScrolled) {
                [cleanLines addIndex:y - lineStart];
            }
        }
    }

    // Always mark the IME as needing to be drawn to keep things simple.
    if ([self hasMarkedText]) {
        [self invalidateInputMethodEditorRect];
    }

    if (foundDirty) {
        // Dump the screen contents
        DLog(@"Found dirty with delegate %@", _delegate);
        DLog(@"\n%@", [_dataSource debugString]);
    } else {
        DLog(@"Nothing dirty found, delegate=%@", _delegate);
    }

    // Unset the dirty bit for all chars.
    DebugLog(@"updateDirtyRects resetDirty");
    [_dataSource resetDirty];

    if (foundDirty) {
        DLog(@"updateDirtyRects found dirty characters");
        [_dataSource saveToDvr:cleanLines];
        [_delegate textViewInvalidateRestorableState];
        [_delegate textViewDidFindDirtyRects];
    }

    if (foundDirty && [_dataSource shouldSendContentsChangedNotification]) {
        [_delegate textViewPostTabContentsChangedNotification];
    }

    // If you're viewing the scrollback area and it contains an animated gif it will need
    // to be redrawn periodically. The set of animated lines is added to while drawing and then
    // reset here.
    NSIndexSet *animatedLines = [_dataSource animatedLines];
    [animatedLines enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        [self setNeedsDisplayOnLine:idx];
    }];
    [_dataSource resetAnimatedLines];

    if (foundDirtyPtr) {
        *foundDirtyPtr = foundDirty;
    }
    return _blinkAllowed && anythingIsBlinking;
}

- (NSColor *)colorForMargins {
    return [self swiftColorForMargins];
}

- (BOOL)updateMarginColorState {
    return [self swiftUpdateMarginColorState];
}

- (BOOL)updateMarginColor {
    if ([self updateMarginColorState]) {
        [self.delegate textViewMarginColorDidChange];
        return YES;
    } else {
        return NO;
    }
}

// Unconditionally set _marginColor to the currently correct value.
- (VT100MarginColor)desiredMarginColor {
    return [self swiftDesiredMarginColor];
}

- (BOOL)findDominantBackgroundColorInCharacters:(const screen_char_t *)values
                                          count:(int)numValues
                                      threshold:(double)minFraction
                                  dominantColor:(out screen_char_t *)dominantColor {
    return [self swiftFindDominantBackgroundColorInCharacters:values
                                                        count:numValues
                                                    threshold:minFraction
                                                dominantColor:dominantColor];
}

- (void)searchForVisibleBlocks {
    [self swiftSearchForVisibleBlocks];
}

// NOTE: May return a negative Y origin.
- (NSRect)rect:(NSRect)rect minusRows:(long long)rows {
    NSScrollView *scrollView = [self enclosingScrollView];
    const CGFloat amount = [scrollView verticalLineScroll] * rows;
    NSRect scrollRect = rect;
    scrollRect.origin.y -= amount;
    return scrollRect;
}

- (void)handleScrollbackOverflow:(int)scrollbackOverflow userScroll:(BOOL)userScroll {
    [self swiftHandleScrollbackOverflow:scrollbackOverflow userScroll:userScroll];
}

// Posts a VoiceOver announcement with HIGH priority.
// target controls whether VoiceOver associates the announcement with the text
// view's cursor (self) or the application (NSApp). Deletion uses self; output
// uses NSApp to avoid cursor-position interference.
- (void)accessibilityAnnounce:(NSString *)text target:(id)target {
    [PTYTextView swiftAccessibilityAnnounce:text target:target];
}

- (void)accessibilityAnnounceDeletedText:(NSString *)text {
    [self accessibilityAnnounce:text target:self];
}

// Builds a string from a screen line where index i = cell i.
// Complex chars use their first codepoint; nulls and private chars become spaces.
- (NSString *)accessibilityStringForScreenLine:(const screen_char_t *)line
                                        length:(int)length {
    return [PTYTextView swiftAccessibilityStringForScreenLine:line length:length];
}

// Returns a trimmed string for the line at getLineAtIndex: index, or nil if out of bounds.
- (NSString *)accessibilityTrimmedStringForLineAtIndex:(int)lineIndex {
    if (lineIndex < 0 || lineIndex >= [_dataSource numberOfLines]) {
        return nil;
    }
    ScreenCharArray *sca = [_dataSource screenCharArrayForLine:lineIndex];
    NSString *result = [self accessibilityStringForScreenLine:sca.line length:sca.length];
    return [result stringByTrimmingCharactersInSet:
        [NSCharacterSet it_accessibilityTrimCharacterSet]];
}

- (void)accessibilityClearPendingOutputState {
    _accessibilityPendingOutputStartAbsY = nil;
    _accessibilityPendingOutputCursorLineString = nil;
}

+ (NSArray<NSString *> *)accessibilityAnnouncementLinesForTrimmedLines:(NSArray<NSString *> *)trimmedLines
                                                     firstAbsoluteLine:(long long)firstAbsoluteLine
                                                       oldAbsoluteCursorY:(long long)oldAbsoluteCursorY
                                                     oldCursorLineString:(NSString *)oldCursorLineString {
    return [PTYTextView swiftAccessibilityAnnouncementLinesForTrimmedLines:trimmedLines
                                                         firstAbsoluteLine:firstAbsoluteLine
                                                        oldAbsoluteCursorY:oldAbsoluteCursorY
                                                       oldCursorLineString:oldCursorLineString];
}

- (void)accessibilityAnnounceNewOutputAfterSettle {
    [self swiftAccessibilityAnnounceNewOutputAfterSettleWithPendingStartAbsY:_accessibilityPendingOutputStartAbsY
                                                     pendingCursorLineString:_accessibilityPendingOutputCursorLineString];
}

// Refresh VoiceOver's cached content after an output burst settles so an active
// QuickNav interaction can reach the new text. Value-changed alone updates the cached
// text but VoiceOver does not extend its navigable model until the accompanying
// selected-text-changed arrives (the same pair -refreshAccessibility posts when not
// suppressed). Do not post NSAccessibilityLayoutChangedNotification here: with
// NSAccessibilityUIElementsKey it directs VoiceOver to move its cursor to the listed
// element, relocating the user's review cursor to the top of the terminal.
- (void)accessibilityPostSettleContentRefresh {
    AccLog(@"Post notification: value changed + selected text changed (post-settle)");
    NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
    NSAccessibilityPostNotification(self, NSAccessibilitySelectedTextChangedNotification);
}

// Update accessibility, to be called periodically.
- (void)refreshAccessibility {
    [self swiftRefreshAccessibility];
}

// This is called periodically. It updates the frame size, scrolls if needed, ensures selections
// and subviews are positioned correctly in case things scrolled
//
// Returns YES if blinking text or cursor was found.
- (BOOL)refresh {
    DLog(@"PTYTextView refresh called with delegate %@", _delegate);
    if (_dataSource == nil || _delegate == nil || _inRefresh) {
        return YES;
    }
    // Get the number of lines that have disappeared if scrollback buffer is full.
    _inRefresh = YES;
    const VT100SyncResult syncResult = [self.delegate textViewWillRefresh];
    _inRefresh = NO;

    return [self refreshAfterSync:syncResult];
}

- (BOOL)refreshAfterSync:(VT100SyncResult)syncResult {
    DLog(@"PTYTextView refreshAfterSync called with delegate %@", _delegate);
    if (_dataSource == nil || _delegate == nil || _inRefresh) {
        return YES;
    }

    const int scrollbackOverflow = syncResult.overflow;
    const BOOL frameDidChange = [_delegate textViewResizeFrameIfNeeded];

    assert(_delegate != nil);

    // Perform adjustments if lines were lost from the head of the buffer.
    BOOL userScroll = [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) userScroll];
    if (scrollbackOverflow > 0) {
        // -selectionDidChange might get called here, which calls -refresh.
        // Keeping this function safely reentrant is just too difficult.
        _inRefresh = YES;
        [self handleScrollbackOverflow:scrollbackOverflow userScroll:userScroll];
        _inRefresh = NO;
    }

    // Scroll to the bottom if needed.
    if (!userScroll) {
        iTermMetalClipView *clipView = [iTermMetalClipView castFrom:self.enclosingScrollView.contentView];
        [clipView performBlockWithoutShowingOverlayScrollers:^{
            [self scrollEnd];
        }];
    }

    if ([[self subviews] count]) {
        // TODO: Why update notes not in this textview?
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYNoteViewControllerShouldUpdatePosition
                                                            object:nil];
        // Not sure why this is needed, but for some reason this view draws over its subviews.
        for (NSView *subview in [self subviews]) {
            [subview setNeedsDisplay:YES];
        }
    }

    [_delegate textViewDidRefresh];

    // See if any characters are dirty and mark them as needing to be redrawn.
    // Return if anything was found to be blinking.
    __block BOOL foundBlink = NO;
    [self.dataSource performBlockWithSavedGrid:^(id<PTYTextViewSynchronousUpdateStateReading>  _Nullable state) {
        BOOL foundDirty = NO;
        foundBlink = [self updateDirtyRects:&foundDirty haveScrolled:syncResult.haveScrolled] || [self isCursorBlinking];
        // Update accessibility.
        if (foundDirty) {
            [self refreshAccessibility];
            if (self->_glyphHoverRefresh) {
                self->_glyphHoverRefresh();
            }
        }
        [self searchForVisibleBlocks];
    }];
    if (scrollbackOverflow > 0 || frameDidChange) {
        // Need to redraw locations of search results.
        [self.delegate textViewFindOnPageLocationsDidChange];
    }

    if (_needsUpdateSubviewFrames) {
        [self updateSubviewFrames];
    }
    [self reloadHoverButtons];
    DLog(@"Refresh returning. Frame is now %@", NSStringFromRect(self.frame));
    return foundBlink;
}

- (void)reloadHoverButtons {
    [self swiftReloadHoverButtons];
}

- (NSString *)foldableBlockIDOnLine:(int)line {
    return [self swiftFoldableBlockIDOnLine:line];
}

- (NSString *)updateHoverButtonsForLine:(int)line changed:(out BOOL *)changedPtr {
    return [self swiftUpdateHoverButtonsForLine:line changed:changedPtr];
}

- (void)updateHoverButtonsForBlockID:(NSString *)block
                              onLine:(int)line
                        absLineRange:(NSRange)absLineRange
                             changed:(out BOOL *)changedPtr {
    [self swiftUpdateHoverButtonsForBlockID:block onLine:line absLineRange:absLineRange changed:changedPtr];
}

- (void)makeBlockCopyButtonForLine:(int)line block:(NSString *)block {
    [self swiftMakeBlockCopyButtonForLine:line block:block];
}

- (void)makeOrUpdateBlockFoldButtonForLine:(int)line
                                     block:(NSString *)block
                              absLineRange:(NSRange)absLineRange
                                   changed:(out BOOL *)changedPtr {
    [self swiftMakeOrUpdateBlockFoldButtonForLine:line block:block absLineRange:absLineRange changed:changedPtr];
}

- (BOOL)updateHoverBlockFoldButtonWithBlock:(NSString *)block
                                       absY:(long long)absY
                                     folded:(BOOL)folded
                               absLineRange:(NSRange)absLineRange
                                    changed:(out BOOL *)changedPtr {
    return [self swiftUpdateHoverBlockFoldButtonWithBlock:block absY:absY folded:folded absLineRange:absLineRange changed:changedPtr];
}

- (void)updateSubviewFrames {
    [self swiftUpdateSubviewFrames];
}

- (void)markCursorDirty {
    DLog(@"Cursor marked dirty. Schedule redraw.");
    [self requestDelegateRedraw];
}

- (BOOL)shouldRedrawBlinkingObjects {
    return [self swiftShouldRedrawBlinkingObjects];
}

- (BOOL)_markChangedSelectionAndBlinkDirty:(BOOL)redrawBlink {
    const NSRect visible = self.visibleRect;
    const int lineStart = MAX(0, (int)((NSMinY(visible) + [iTermPreferences topBottomMargins]) / _lineHeight));
    const int lineEnd = MIN([_dataSource numberOfLines], (int)ceil((NSMaxY(visible) - [self excess]) / _lineHeight));
    if (lineStart >= lineEnd) {
        return NO;
    }

    __block BOOL anyBlinkers = NO;
    if (_blinkAllowed) {
        [_dataSource enumerateLinesInRange:NSMakeRange(lineStart, lineEnd - lineStart)
                                     block:^(int y, ScreenCharArray *row, iTermImmutableMetadata metadata, BOOL *stop) {
            const screen_char_t *cells = row.line;
            const int length = row.length;
            for (int x = 0; x < length; x++) {
                if (cells[x].blink) {
                    anyBlinkers = YES;
                    if (redrawBlink) {
                        DLog(@"Found blinking char on line %d", y);
                        [self setNeedsDisplayOnLine:y];
                    } else {
                        *stop = YES;
                    }
                    break;
                }
            }
        }];
    }

    DLog(@"Visible lines are [%d,%d)", lineStart, lineEnd);
    const long long overflow = _dataSource.totalScrollbackOverflow;
    for (int y = lineStart; y < lineEnd; y++) {
        NSIndexSet *areSelected = [_selection selectedIndexesOnAbsoluteLine:y + overflow];
        NSIndexSet *wereSelected = [_oldSelection selectedIndexesOnAbsoluteLine:y + overflow];
        if (![areSelected isEqualToIndexSet:wereSelected]) {
            // Just redraw the whole line for simplicity.
            if (gDebugLogging) {
                DLog(@"found selection change on line %d", y);
            }
            [self setNeedsDisplayOnLine:y];
        }
    }
    return anyBlinkers;
}

#pragma mark - Selection

- (SmartMatch *)smartSelectAtX:(int)x
                             y:(int)y
                            to:(VT100GridWindowedRange *)range
              ignoringNewlines:(BOOL)ignoringNewlines
                actionRequired:(BOOL)actionRequired
               respectDividers:(BOOL)respectDividers {
    VT100GridAbsWindowedRange absRange;
    const long long overflow = _dataSource.totalScrollbackOverflow;
    SmartMatch *match = [_urlActionHelper smartSelectAtAbsoluteCoord:VT100GridAbsCoordMake(x, y + overflow)
                                                                  to:&absRange
                                                    ignoringNewlines:ignoringNewlines
                                                      actionRequired:actionRequired
                                                     respectDividers:respectDividers];
    if (range) {
        *range = VT100GridWindowedRangeFromAbsWindowedRange(absRange, overflow);
    }
    return match;
}

- (VT100GridCoordRange)rangeByTrimmingNullsFromRange:(VT100GridCoordRange)range
                                          trimSpaces:(BOOL)trimSpaces {
    return [self swiftRangeByTrimmingNullsFromRange:range trimSpaces:trimSpaces];
}

- (IBAction)revealContentNavigationShortcuts:(id)sender {
    [self convertVisibleSearchResultsToContentNavigationShortcutsWithAction:iTermContentNavigationActionOpen
                                                                 clearOnEnd:NO];
}

- (IBAction)selectAll:(id)sender {
    [self swiftSelectAll];
}

- (IBAction)selectCurrentCommand:(id)sender {
    [self swiftSelectCurrentCommand];
}

- (IBAction)selectOutputOfLastCommand:(id)sender {
    DLog(@"selectOutputOfLastCommand:");
    [self selectRange:[_delegate textViewRangeOfLastCommandOutput]];
}

- (IBAction)nextWorkgroupPeer:(id)sender {
    [_delegate textViewActivateNextWorkgroupPeer];
}

- (IBAction)previousWorkgroupPeer:(id)sender {
    [_delegate textViewActivatePreviousWorkgroupPeer];
}

- (void)selectRange:(VT100GridAbsCoordRange)range {
    [self swiftSelectRange:range];
}

- (void)deselect {
    [_selection endLiveSelection];
    [_selection clearSelection];
}

- (NSString *)selectedText {
    return [self selectedTextInSelection:self.selection];
}

- (NSString *)selectedTextInSelection:(iTermSelection *)selection {
    if (selection == self.selection && _contextMenuHelper.savedSelectedText) {
        DLog(@"Returning saved selected text");
        return _contextMenuHelper.savedSelectedText;
    }
    return [self selectedTextCappedAtSize:0 inSelection:selection];
}

- (NSString *)selectedTextCappedAtSize:(int)maxBytes {
    return [self selectedTextCappedAtSize:maxBytes inSelection:self.selection];
}

- (NSString *)selectedTextCappedAtSize:(int)maxBytes inSelection:(iTermSelection *)selection {
    return [self selectedTextWithStyle:iTermCopyTextStylePlainText
                          cappedAtSize:maxBytes
                     minimumLineNumber:0
                            timestamps:NO
                             selection:selection];
}

- (BOOL)_haveShortSelection {
    int width = [_dataSource width];
    return [_selection hasSelection] && [_selection length] <= MAX(80, width);
}

- (BOOL)haveReasonableSelection {
    return [_selection hasSelection] && [_selection length] <= 1000000;
}

- (iTermLogicalMovementHelper *)logicalMovementHelperForCursorCoordinate:(VT100GridCoord)relativeCursorCoord {
    return [self swiftLogicalMovementHelperForCursorCoordinate:relativeCursorCoord];
}

- (void)moveSelectionEndpoint:(PTYTextViewSelectionEndpoint)endpoint
                  inDirection:(PTYTextViewSelectionExtensionDirection)direction
                           by:(PTYTextViewSelectionExtensionUnit)unit {
    return [self moveSelectionEndpoint:endpoint
                           inDirection:direction
                                    by:unit
                           cursorCoord:[self cursorCoord]];
}

- (void)moveSelectionEndpoint:(PTYTextViewSelectionEndpoint)endpoint
                  inDirection:(PTYTextViewSelectionExtensionDirection)direction
                           by:(PTYTextViewSelectionExtensionUnit)unit
                  cursorCoord:(VT100GridCoord)cursorCoord {
    [self swiftMoveSelectionEndpoint:endpoint inDirection:direction by:unit cursorCoord:cursorCoord];
}

- (BOOL)selectionScrollAllowed {
    return [self.delegate textViewSelectionScrollAllowed];
}

// Returns YES if the selection changed.
// The mouse reports the column it physically points at (visual). On a
// bidi-reordered line that differs from the logical cell the selection model
// stores, which is why a right-to-left selection used to highlight the wrong
// cells. Returns the input unchanged when bidi is off or the line has no
// reordering, so left-to-right text is untouched.
- (VT100GridCoord)logicalCoordForVisualCoord:(VT100GridCoord)visualCoord {
    return [self swiftLogicalCoordForVisualCoord:visualCoord];
}

- (BOOL)moveSelectionEndpointToX:(int)x Y:(int)y locationInTextView:(NSPoint)locationInTextView {
    return [self swiftMoveSelectionEndpointToX:x Y:y locationInTextView:locationInTextView];
}

- (BOOL)growSelectionLeft {
    return [self swiftGrowSelectionLeft];
}

- (void)growSelectionRight {
    [self swiftGrowSelectionRight];
}

- (BOOL)isAnyCharSelected {
    return [_selection hasSelection];
}

- (NSString *)getWordForX:(int)x
                        y:(int)y
                    range:(VT100GridWindowedRange *)rangePtr
          respectDividers:(BOOL)respectDividers {
    return [self swiftGetWordForX:x y:y range:rangePtr respectDividers:respectDividers];
}

- (BOOL)liveSelectionRespectsSoftBoundaries {
    if (_selection.haveClearedColumnWindow) {
        return NO;
    }
    return [[iTermController sharedInstance] selectionRespectsSoftBoundaries];
}

#pragma mark - Copy/Paste

- (void)copySelectionAccordingToUserPreferences {
    [self swiftCopySelectionAccordingToUserPreferences];
}

- (BOOL)canCopy {
    return [_selection hasSelection] || [self anyPortholeHasSelection];
}

- (void)copy:(id)sender {
    if ([self anyPortholeHasSelection]) {
        [self copyFromPortholeAsPlainText];
        return;
    }
    [self copySelection:self.selection];
}

- (void)copySelection:(iTermSelection *)selection {
    [self swiftCopySelection:selection];
}

- (BOOL)copyString:(NSString *)copyString {
    return [self swiftCopyString:copyString];
}

- (BOOL)copyData:(NSData *)data {
    return [self swiftCopyData:data];
}

- (IBAction)copyWithStyles:(id)sender {
    if ([self anyPortholeHasSelection]) {
        [self copyFromPortholeAsAttributedString];
        return;
    }
    [self copySelectionWithStyles:self.selection];
}

- (void)copySelectionWithStyles:(iTermSelection *)selection {
    [self swiftCopySelectionWithStyles:selection];
}

- (IBAction)copyWithControlSequences:(id)sender {
    if ([self anyPortholeHasSelection]) {
        [self copyFromPortholeWithControlSequences];
        return;
    }
    [self copySelectionWithControlSequences:_selection];
}

- (void)copySelectionWithControlSequences:(iTermSelection *)selection {
    [self swiftCopySelectionWithControlSequences:selection];
}

- (void)paste:(id)sender {
    [self swiftPaste:sender];
}

- (void)pasteOptions:(id)sender {
    [_delegate pasteOptions:sender];
}

- (void)pasteSelection:(id)sender {
    [_delegate textViewPasteFromSessionWithMostRecentSelection:[sender tag]];
}

- (IBAction)pasteBase64Encoded:(id)sender {
    NSData *data = [[NSPasteboard generalPasteboard] dataForFirstFile];
    if (data) {
        [_delegate pasteString:[data stringWithBase64EncodingWithLineBreak:@"\r"]];
    }
}

- (BOOL)pasteValuesOnPasteboard:(NSPasteboard *)pasteboard cdToDirectory:(BOOL)cdToDirectory {
    return [self swiftPasteValuesOnPasteboard:pasteboard cdToDirectory:cdToDirectory];
}

#pragma mark - Content

- (NSString *)content {
    return [self contentWithAttributes:NO timestamps:NO];
}

- (NSDictionary *(^)(screen_char_t, iTermExternalAttribute *, const iTermImmutableMetadata *))attributeProviderUsingProcessedColors:(BOOL)processed
                                                                        elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor {
    return [^NSDictionary *(screen_char_t theChar, iTermExternalAttribute *ea, const iTermImmutableMetadata *metadata) {
        return [self charAttributes:theChar externalAttributes:ea metadata:metadata processed:processed elideDefaultBackgroundColor:elideDefaultBackgroundColor];
    } copy];
}

- (id)contentWithAttributes:(BOOL)attributes timestamps:(BOOL)timestamps {
    const VT100GridCoordRange range = VT100GridCoordRangeMake(0, 0, [_dataSource width], [_dataSource numberOfLines] - 1);
    return [self contentInRange:range attributes:attributes timestamps:timestamps];
}

- (id)contentInRange:(VT100GridCoordRange)theRange attributes:(BOOL)attributes timestamps:(BOOL)timestamps {
    return [self swiftContentInRange:theRange attributes:attributes timestamps:timestamps];
}

- (void)saveDocumentAs:(id)sender {
    [TerminalTextSaver saveDocumentInWindow:self.window dataProvider:^NSData *(BOOL timestamps) {
        return [self dataToSaveWithTimestamps:timestamps];
    }];
}

- (NSData *)dataToSaveWithTimestamps:(BOOL)timestamps {
    return [self swiftDataToSaveWithTimestamps:timestamps];
}

#pragma mark - Miscellaneous Actions

- (IBAction)terminalStateSetEmulationLevel:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalStateToggleLiteralMode:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalStateToggleAlternateScreen:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleFocusReporting:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleMouseReporting:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateTogglePasteBracketing:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleApplicationCursor:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}
- (IBAction)terminalStateToggleApplicationKeypad:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalToggleKeyboardMode:(id)sender {
    [self contextMenu:_contextMenuHelper toggleTerminalStateForMenuItem:sender];
}

- (IBAction)terminalStateReset:(id)sender {
    [self.delegate textViewResetTerminal];
}

- (IBAction)movePane:(id)sender {
    [_delegate textViewMovePane];
}

- (IBAction)bury:(id)sender {
    [_delegate textViewBurySession];
}

#pragma mark - Marks

- (void)beginFlash:(NSString *)flashIdentifier {
    [self swiftBeginFlash:flashIdentifier];
}

- (void)highlightMarkOnLine:(int)line hasErrorCode:(BOOL)hasErrorCode {
    [self swiftHighlightMarkOnLine:line hasErrorCode:hasErrorCode];
}

- (void)removeHighlightedRow:(iTermHighlightedRow *)row {
    [_highlightedRows removeObject:row];
}

#pragma mark - Annotations

- (void)addViewForNote:(id<PTYAnnotationReading>)annotation focus:(BOOL)focus visible:(BOOL)visible {
    [self swiftAddViewForNote:annotation focus:focus visible:visible];
}

- (void)addNote {
    [self swiftAddNote];
}

- (void)showNotes:(id)sender {
}

- (void)updateNoteViewFrames {
    [self swiftUpdateNoteViewFrames];
}

- (BOOL)hasAnyAnnotations {
    return [self swiftHasAnyAnnotations];
}

- (BOOL)anyAnnotationsAreVisible {
    return [self swiftAnyAnnotationsAreVisible];
}

- (void)showHideNotes:(id)sender {
    [_delegate textViewToggleAnnotations];
}

#pragma mark - Cursor

- (void)updateCursor:(NSEvent *)event {
    [self updateCursorAndUnderlinedRange:event];
}

- (VT100GridCoord)moveCursorHorizontallyTo:(VT100GridCoord)target from:(VT100GridCoord)cursor {
    return [self swiftMoveCursorHorizontallyTo:target from:cursor];
}

- (void)placeCursorOnCurrentLineWithEvent:(NSEvent *)event
                               verticalOk:(BOOL)verticalOk {
    [self swiftPlaceCursorOnCurrentLineWithEvent:event verticalOk:verticalOk];
}

- (VT100GridCoord)cursorCoord {
    return VT100GridCoordMake(_dataSource.cursorX - 1,
                              _dataSource.numberOfScrollbackLines + _dataSource.cursorY - 1);
}

#pragma mark - Badge

- (void)setBadgeLabel:(NSString *)badgeLabel {
    _badgeLabel.stringValue = badgeLabel;
    [self recomputeBadgeLabel];
}

- (void)recomputeBadgeLabel {
    [self swiftRecomputeBadgeLabel];
}

#pragma mark - Semantic History

- (void)setSemanticHistoryPrefs:(NSDictionary *)prefs {
    self.semanticHistoryController.prefs = prefs;
}

- (void)openSemanticHistoryPath:(NSString *)path
                  orRawFilename:(NSString *)rawFileName
                       fragment:(NSString *)fragment
               workingDirectory:(NSString *)workingDirectory
                     lineNumber:(NSString *)lineNumber
                   columnNumber:(NSString *)columnNumber
                         prefix:(NSString *)prefix
                         suffix:(NSString *)suffix
                     completion:(void (^)(BOOL))completion {
    [_urlActionHelper openSemanticHistoryPath:path
                                orRawFilename:rawFileName
                                     fragment:fragment
                             workingDirectory:workingDirectory
                                   lineNumber:lineNumber
                                 columnNumber:columnNumber
                                       prefix:prefix
                                       suffix:suffix
                                   completion:completion];
}

- (BOOL)showCommandInfoForEvent:(NSEvent *)event {
    id<VT100ScreenMarkReading> mark = [_contextMenuHelper markForClick:event requireMargin:event.buttonNumber == 1];
    return [self showCommandInfoForMark:mark at:event.locationInWindow];
}

- (BOOL)showCommandInfoForMark:(id<VT100ScreenMarkReading>)mark at:(NSPoint)locationInWindow {
    return [self swiftShowCommandInfoForMark:mark at:locationInWindow];
}

- (NSMenu *)titleBarMenu {
    return [_contextMenuHelper titleBarMenu];
}

#pragma mark - Drag and Drop

//
// Called when our drop area is entered
//
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return [self swiftDraggingEntered:sender];
}

- (void)updateFileDropTargetsAtWindowPoint:(NSPoint)point visible:(BOOL)visible {
    [self swiftUpdateFileDropTargetsAtWindowPoint:point visible:visible];
}

- (void)draggingExited:(nullable id <NSDraggingInfo>)sender {
    [self updateFileDropTargetsAtWindowPoint:NSZeroPoint visible:NO];
}

- (NSDragOperation)draggingUpdated:(id <NSDraggingInfo>)sender {
    return [self draggingEntered:sender];
}

//
// Called when the dragged item is about to be released in our drop area.
//
- (BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender {
    BOOL result;

    // Check if parent NSTextView knows how to handle this.
    result = [super prepareForDragOperation: sender];

    // If parent class does not know how to deal with this drag type, check if we do.
    if (result != YES &&
        [self dragOperationForSender:sender] != NSDragOperationNone) {
        result = YES;
    }

    return result;
}

// Returns the drag operation to use. It is determined from the type of thing
// being dragged, the modifiers pressed, and where it's being dropped.
- (NSDragOperation)dragOperationForSender:(id<NSDraggingInfo>)sender
                       numberOfValidItems:(int *)numberOfValidItemsPtr {
    return [self swiftDragOperationForSender:sender numberOfValidItems:numberOfValidItemsPtr];
}

- (void)_dragImage:(id<iTermImageInfoReading>)imageInfo forEvent:(NSEvent *)theEvent {
    [self swiftDragImage:imageInfo forEvent:theEvent];
}

- (void)_dragText:(NSString *)aString forEvent:(NSEvent *)theEvent {
    [self swiftDragText:aString forEvent:theEvent];
}

- (NSDragOperation)dragOperationForSender:(id<NSDraggingInfo>)sender {
    return [self dragOperationForSender:sender numberOfValidItems:NULL];
}

#pragma mark NSDraggingSource

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return NSDragOperationEvery;
}

#pragma mark - File Transfer

- (BOOL)confirmUploadOfFiles:(NSArray *)files toPath:(SCPPath *)path {
    return [self swiftConfirmUploadOfFiles:files toPath:path];
}

- (void)maybeUpload:(NSArray *)tuple {
    [self swiftMaybeUpload:tuple];
}

- (BOOL)uploadFilenamesOnPasteboard:(NSPasteboard *)pasteboard location:(NSPoint)windowDropPoint {
    return [self swiftUploadFilenamesOnPasteboard:pasteboard location:windowDropPoint];
}

//
// Called when the dragged item is released in our drop area.
//
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    return [self swiftPerformDragOperation:sender];
}

#pragma mark - Printing

- (void)print:(id)sender {
    [self swiftPrintSender:sender];
}

- (void)printContent:(id)content {
    if (content) {
        [TerminalPrintJob runWithContent:content
                                   frame:self.enclosingScrollView.documentVisibleRect
                                    font:_fontTable.asciiFont.font];
    }
}

#pragma mark - NSTextInputClient

- (void)doCommandBySelector:(SEL)aSelector {
    [_keyboardHandler doCommandBySelector:aSelector];
}

- (void)insertText:(id)aString replacementRange:(NSRange)replacementRange {
    [_keyboardHandler insertText:aString replacementRange:replacementRange];
}

// Legacy NSTextInput method, probably not used by the system but used internally.
- (void)insertText:(id)aString {
    // TODO: The replacement range is wrong
    [self insertText:aString replacementRange:NSMakeRange(0, [_inputComposition.text length])];
}

// TODO: Respect replacementRange
- (void)setMarkedText:(id)aString
        selectedRange:(NSRange)selRange
     replacementRange:(NSRange)replacementRange {
    [self swiftSetMarkedText:aString selectedRange:selRange replacementRange:replacementRange];
}

- (void)setMarkedText:(id)aString selectedRange:(NSRange)selRange {
    [self setMarkedText:aString selectedRange:selRange replacementRange:NSMakeRange(0, 0)];
}

- (void)unmarkText {
    [self swiftUnmarkText];
}

- (BOOL)hasMarkedText {
    return [_keyboardHandler hasMarkedText];
}

- (NSRange)markedRange {
    return [self swiftMarkedRange];
}

- (NSRange)selectedRange {
    return [self swiftSelectedRange];
}

- (NSRange)nsrangeOfCursor {
    return [self swiftNSRangeOfCursor];
}

- (NSRange)nsRangeForAbsCoordRange:(VT100GridAbsCoordRange)range {
    return [self swiftNSRangeForAbsCoordRange:range];
}

- (VT100GridAbsCoordRange)absCoordRangeForNSRange:(NSRange)range {
    return [self swiftAbsCoordRangeForNSRange:range];
}

- (NSArray *)validAttributesForMarkedText {
    return @[ NSForegroundColorAttributeName,
              NSBackgroundColorAttributeName,
              NSUnderlineStyleAttributeName,
              NSFontAttributeName ];
}

- (NSAttributedString *)attributedSubstringFromRange:(NSRange)theRange {
    return [self attributedSubstringForProposedRange:theRange actualRange:NULL];
}

// Returns the screen text in `range`, a range in the NSTextInputClient coordinate space (a flat grid
// of cells). The result isn't clamped to range.length: a cell can hold more than one UTF-16 code
// unit, as with a combining mark.
- (NSAttributedString *)inputCompositionText {
    return _inputComposition.text;
}

- (NSString *)screenTextInNSRange:(NSRange)range {
    return [self swiftScreenTextInNSRange:range];
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)proposedRange
                                                actualRange:(NSRangePointer)actualRange {
    return [self swiftAttributedSubstringForProposedRange:proposedRange actualRange:actualRange];
}

- (NSUInteger)characterIndexForPoint:(NSPoint)thePoint {
    return [self swiftCharacterIndexForPoint:thePoint];
}

- (long)conversationIdentifier {
    return (long)self; // not sure about this
}

- (NSRect)firstRectForCharacterRange:(NSRange)theRange actualRange:(NSRangePointer)actualRange {
    return [self swiftFirstRectForCharacterRange:theRange actualRange:actualRange];
}

- (NSRect)firstRectForCharacterRange:(NSRange)theRange {
    return [self firstRectForCharacterRange:theRange actualRange:NULL];
}

// Returns the rect covering the selected text in screen coordinates.
// Required for dictation support on macOS 14+. Issue 5715.
- (NSRect)unionRectInVisibleSelectedRange {
    NSRange range = [self selectedRange];
    return [self firstRectForCharacterRange:range actualRange:NULL];
}

// Returns the visible document rect in screen coordinates.
// Required for dictation support on macOS 14+. Issue 5715.
- (NSRect)documentVisibleRect {
    return [self swiftDocumentVisibleRect];
}

#pragma mark - Find on page

- (IBAction)performFindPanelAction:(id)sender {
    [self swiftPerformFindPanelAction:sender];
}

- (BOOL)findInProgress {
    return _findOnPageHelper.findInProgress;
}

- (void)removeSearchResultsInRange:(VT100GridAbsCoordRange)range {
    [_findOnPageHelper removeSearchResultsWithAbsCoordRange:range];
}

- (void)addSearchResult:(SearchResult *)searchResult {
    [_findOnPageHelper addSearchResult:searchResult width:[_dataSource width]];
}

- (BOOL)continueFind:(double *)progress range:(NSRange *)rangePtr {
    return [_findOnPageHelper continueFind:progress
                                  rangeOut:rangePtr
                                     width:[_dataSource width]
                             numberOfLines:[_dataSource numberOfLines]
                        overflowAdjustment:[_dataSource totalScrollbackOverflow] - [_dataSource scrollbackOverflow]];
}

- (void)findOnPageHelperSearchExternallyFor:(NSString *)query mode:(iTermFindMode)mode {
    [_findOnPageHelper addExternalResults:[self searchPortholesFor:query mode:mode]
                                    width:self.dataSource.width ?: 1];
}

- (void)findOnPageHelperRequestRedraw {
    [self requestDelegateRedraw];
}

- (void)findOnPageHelperRemoveExternalHighlights {
    [self removePortholeHighlights];
}

- (void)findOnPageHelperRemoveExternalHighlightsFrom:(iTermExternalSearchResult *)externalSearchResult {
    [self removePortholeHighlightsFrom:externalSearchResult];
}

- (void)selectCoordRange:(VT100GridCoordRange)range {
    [self swiftSelectCoordRange:range];
}

- (void)selectAbsWindowedCoordRange:(VT100GridAbsWindowedRange)windowedRange {
    [self swiftSelectAbsWindowedCoordRange:windowedRange];
}

- (NSRect)frameForCoord:(VT100GridCoord)coord {
    return [self swiftFrameForCoord:coord];
}

- (iTermTextExtractor *)bidiExtractor {
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:_dataSource];
    extractor.supportBidi = [iTermPreferences bidiEnabled];
    return extractor;
}

+ (VT100GridCoordRange)findOnPageSelectionRangeForLogicalMatch:(VT100GridCoordRange)logicalMatch
                                                   visualMatch:(VT100GridCoordRange)visualMatch {
    return logicalMatch;
}

- (void)findOnPageSelectRange:(VT100GridCoordRange)logicalRange
                logicalWindow:(VT100GridRange)logicalWindow
                      wrapped:(BOOL)wrapped {
    [self swiftFindOnPageSelectRange:logicalRange logicalWindow:logicalWindow wrapped:wrapped];
}

- (VT100GridCoordRange)findOnPageSelectExternalResult:(iTermExternalSearchResult *)result {
    return [self selectExternalSearchResult:result multiple:NO scroll:YES];
}

- (void)findOnPageDidWrapForwards:(BOOL)directionIsForwards {
    [self swiftFindOnPageDidWrapForwards:directionIsForwards];
}

- (void)findOnPageRevealRange:(VT100GridCoordRange)range {
    [self swiftFindOnPageRevealRange:range];
}

- (void)findOnPageFailed {
    [_selection clearSelection];
    [self requestDelegateRedraw];
}

- (long long)findOnPageOverflowAdjustment {
    return [_dataSource totalScrollbackOverflow] - [_dataSource scrollbackOverflow];
}

- (void)resetFindCursor {
    [_findOnPageHelper resetFindCursor];
}

- (void)findString:(NSString *)aString
  forwardDirection:(BOOL)direction
              mode:(iTermFindMode)mode
        withOffset:(int)offset
scrollToFirstResult:(BOOL)scrollToFirstResult
             force:(BOOL)force
extendResultsAcrossSoftBoundaries:(BOOL)extendResultsAcrossSoftBoundaries {
    DLog(@"begin self=%@ aString=%@", self, aString);
    [_findOnPageHelper findString:aString
                 forwardDirection:direction
                             mode:mode
                       withOffset:offset
                     searchEngine:_dataSource.searchEngine
                    numberOfLines:_dataSource.numberOfLines
          totalScrollbackOverflow:_dataSource.totalScrollbackOverflow
              scrollToFirstResult:scrollToFirstResult
                            force:force
  extendResultsAcrossSoftBoundaries:extendResultsAcrossSoftBoundaries];
}

- (void)clearHighlights:(BOOL)resetContext {
    [self swiftClearHighlights:resetContext];
}

- (NSRange)findOnPageRangeOfVisibleLines {
    return NSMakeRange(_dataSource.totalScrollbackOverflow, _dataSource.numberOfLines);
}

- (void)findOnPageLocationsDidChange {
    [_delegate textViewFindOnPageLocationsDidChange];
}

- (void)findOnPageSelectedResultDidChange {
    [_delegate textViewFindOnPageSelectedResultDidChange];
}

#pragma mark - Services

- (id)validRequestorForSendType:(NSString *)sendType returnType:(NSString *)returnType {
    return [self swiftValidRequestorForSendType:sendType returnType:returnType];
}

#pragma mark - Miscellaneous APIs

// This textview is about to be hidden behind another tab.
- (void)aboutToHide {
    [_selectionScrollHelper mouseUp];
}

#pragma mark - Find Cursor

- (NSRect)rectForCoord:(VT100GridCoord)coord {
    return NSMakeRect([iTermPreferences sideMargins] + coord.x * _charWidth,
                      coord.y * _lineHeight,
                      _charWidth,
                      _lineHeight);
}

- (NSRect)rectForGridCoord:(VT100GridCoord)coord {
    const int firstGridLine = [_dataSource numberOfLines] - [_dataSource height];
    return [self rectForCoord:VT100GridCoordMake(coord.x, firstGridLine + coord.y)];
}

- (NSRect)cursorFrame {
    return [self rectForGridCoord:VT100GridCoordMake(_dataSource.cursorX - 1,
                                                     _dataSource.cursorY - 1)];
}

- (CGFloat)verticalOffset {
    return self.frame.size.height - NSMaxY(self.enclosingScrollView.documentVisibleRect);
}

- (NSPoint)cursorCenterInScreenCoords {
    return [self swiftCursorCenterInScreenCoords];
}

// Returns the location of the cursor relative to the origin of self.findCursorWindow.
- (NSPoint)cursorCenterInFindCursorWindowCoords {
    NSPoint centerInScreenCoords = [self cursorCenterInScreenCoords];
    return [_findCursorWindow convertPointFromScreen:centerInScreenCoords];
}

// Returns the proper frame for self.findCursorWindow, including every screen that the
// "hole" will be in.
- (NSRect)cursorScreenFrame {
    return [self swiftCursorScreenFrame];
}

- (void)createFindCursorWindowWithFireworks:(BOOL)forceFireworks {
    [self swiftCreateFindCursorWindowWithFireworks:forceFireworks];
}

- (void)beginFindCursor:(BOOL)hold {
    [self beginFindCursor:hold forceFireworks:NO];
}

- (void)beginFindCursor:(BOOL)hold forceFireworks:(BOOL)forceFireworks {
    [self swiftBeginFindCursor:hold forceFireworks:forceFireworks];
}

- (void)placeFindCursorOnAutoHide {
    _findCursorView.autohide = YES;
}

- (BOOL)isFindingCursor {
    return _findCursorView != nil;
}

- (void)findCursorViewDismiss {
    [self endFindCursor];
}

- (void)endFindCursor {
    [self swiftEndFindCursor];
}

- (void)setFindCursorView:(iTermFindCursorView *)view {
    _findCursorView = view;
}

- (void)showFireworks {
    [self beginFindCursor:YES forceFireworks:YES];
    [self placeFindCursorOnAutoHide];
}

#pragma mark - Semantic History Delegate

- (void)semanticHistoryLaunchCoprocessWithCommand:(NSString *)command {
    [_delegate launchCoprocessWithCommand:command];
}

- (void)semanticHistorySendText:(NSString *)text {
    [_delegate sendText:text escaping:iTermSendTextEscapingVim];
}

- (PTYFontInfo *)getFontForChar:(UniChar)ch
                      isComplex:(BOOL)isComplex
                     renderBold:(BOOL *)renderBold
                   renderItalic:(BOOL *)renderItalic
                       remapped:(UTF32Char *)remapped {
    return [_fontTable fontForCharacter:isComplex ? [CharToStr(ch, isComplex) longCharacterAtIndex:0] : ch
                            useBoldFont:_useBoldFont
                          useItalicFont:_useItalicFont
                             renderBold:renderBold
                           renderItalic:renderItalic
                               remapped:remapped];
}

#pragma mark - Miscellaneous Notifications

- (void)applicationDidResignActive:(NSNotification *)notification {
    DLog(@"applicationDidResignActive: reset _numTouches to 0");
    _mouseHandler.numTouches = 0;
}

- (void)redrawTerminalsNotification:(NSNotification *)notification {
    [self requestDelegateRedraw];
}

- (void)refreshTerminal:(NSNotification *)notification {
    [self requestDelegateRedraw];
}

#pragma mark - iTermSelectionDelegate

- (void)selectionDidChange:(iTermSelection *)selection {
    [self swiftSelectionDidChange:selection];
}

- (void)liveSelectionDidEnd {
    [self swiftLiveSelectionDidEnd];
}

- (NSIndexSet *)selectionLogicalIndexesForVisualRange:(NSRange)visualRange
                                       onAbsoluteLine:(long long)absLine {
    return [self swiftSelectionLogicalIndexesForVisualRange:visualRange onAbsoluteLine:absLine];
}

- (BOOL)selectionParagraphIsRTLOnAbsoluteLine:(long long)absLine {
    return [self swiftSelectionParagraphIsRTLOnAbsoluteLine:absLine];
}

- (VT100GridRange)selectionRangeOfTerminalNullsOnAbsoluteLine:(long long)absLineNumber {
    return [self swiftSelectionRangeOfTerminalNullsOnAbsoluteLine:absLineNumber];
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForParentheticalAt:(VT100GridAbsCoord)absCoord {
    return [self swiftSelectionAbsRangeForParentheticalAt:absCoord];
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForWordAt:(VT100GridAbsCoord)absCoord {
    return [self swiftSelectionAbsRangeForWordAt:absCoord];
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForSmartSelectionAt:(VT100GridAbsCoord)absCoord {
    VT100GridAbsWindowedRange absRange;
    [_urlActionHelper smartSelectAtAbsoluteCoord:absCoord
                                              to:&absRange
                                ignoringNewlines:NO
                                  actionRequired:NO
                                 respectDividers:[self liveSelectionRespectsSoftBoundaries]];
    return absRange;
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForWrappedLineAt:(VT100GridAbsCoord)absCoord {
    return [self swiftSelectionAbsRangeForWrappedLineAt:absCoord];
}

- (int)selectionViewportWidth {
    return [_dataSource width];
}

- (VT100GridAbsWindowedRange)selectionAbsRangeForLineAt:(VT100GridAbsCoord)absCoord {
    return [self swiftSelectionAbsRangeForLineAt:absCoord];
}

- (VT100GridAbsCoord)selectionPredecessorOfAbsCoord:(VT100GridAbsCoord)absCoord {
    return [self swiftSelectionPredecessorOfAbsCoord:absCoord];
}

- (long long)selectionTotalScrollbackOverflow {
    return _dataSource.totalScrollbackOverflow;
}

- (NSIndexSet *)selectionIndexesOnAbsoluteLine:(long long)absLine
                           containingCharacter:(unichar)c
                                       inRange:(NSRange)range {
    return [self swiftSelectionIndexesOnAbsoluteLine:absLine containingCharacter:c inRange:range];
}

#pragma mark - iTermColorMapDelegate

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap didChangeColorForKey:(iTermColorMapKey)theKey from:(NSColor *)before to:(NSColor *)after {
    [self swiftImmutableColorMap:colorMap didChangeColorForKey:theKey from:before to:after];
}

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap
    dimmingAmountDidChangeTo:(double)dimmingAmount {
    [_delegate textViewProcessedBackgroundColorDidChange];
    [self requestDelegateRedraw];
    [self setNeedsDisplay:YES];
}

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap
    mutingAmountDidChangeTo:(double)mutingAmount {
    [_delegate textViewProcessedBackgroundColorDidChange];
    [self requestDelegateRedraw];
    [self setNeedsDisplay:YES];
}

#pragma mark - iTermIndicatorsHelperDelegate

- (NSColor *)indicatorFullScreenFlashColor {
    return [self defaultTextColor];
}

- (void)indicatorNeedsDisplay {
    [self requestDelegateRedraw];
}

#pragma mark - Mouse reporting

- (NSRect)liveRect {
    return [self swiftLiveRect];
}

- (NSPoint)pointForEvent:(NSEvent *)event {
    return [self convertPoint:[event locationInWindow] fromView:nil];
}

#pragma mark - Selection Scroll

- (void)selectionScrollWillStart {
    PTYScroller *scroller = (PTYScroller *)self.enclosingScrollView.verticalScroller;
    scroller.userScroll = YES;
    [_mouseHandler selectionScrollWillStart];
}

#pragma mark - Color

- (NSColor*)colorForCode:(int)theIndex
                   green:(int)green
                    blue:(int)blue
               colorMode:(ColorMode)theMode
                    bold:(BOOL)isBold
                   faint:(BOOL)isFaint
            isBackground:(BOOL)isBackground {
    iTermColorMapKey key = [self colorMapKeyForCode:theIndex
                                              green:green
                                               blue:blue
                                          colorMode:theMode
                                               bold:isBold
                                       isBackground:isBackground];
    NSColor *color;
    iTermColorMap *colorMap = self.colorMap;
    if (isBackground) {
        color = [colorMap colorForKey:key];
    } else {
        color = [self.colorMap colorForKey:key];
        if (isFaint) {
            color = [color colorWithAlphaComponent:self.colorMap.faintTextAlpha];
        }
    }
    return color;
}

- (iTermColorMapKey)colorMapKeyForCode:(int)code
                                 green:(int)green
                                  blue:(int)blue
                             colorMode:(ColorMode)mode
                                  bold:(BOOL)isBold
                          isBackground:(BOOL)isBackground {
    return [_colorMap keyForColor:code
                            green:green
                             blue:blue
                        colorMode:mode
                             bold:isBold
                     isBackground:isBackground
               useCustomBoldColor:self.useCustomBoldColor
                     brightenBold:self.brightenBold];
}

#pragma mark - iTermTextDrawingHelperDelegate

- (void)drawingHelperDrawBackgroundImageInRect:(NSRect)rect
                        blendDefaultBackground:(BOOL)blend
                                 virtualOffset:(CGFloat)virtualOffset {
    [_delegate textViewDrawBackgroundImageInView:self
                                        viewRect:rect
                          blendDefaultBackground:blend
                                   virtualOffset:virtualOffset];
}

- (id<iTermMark>)drawingHelperMarkOnLine:(int)line {
    return [_dataSource drawableMarkOnLine:line];
}

- (const screen_char_t *)drawingHelperLineAtIndex:(int)line {
    return [_dataSource screenCharArrayForLine:line].line;
}

- (id<iTermExternalAttributeIndexReading>)drawingHelperExternalAttributesOnLine:(int)lineNumber {
    return [_dataSource externalAttributeIndexForLine:lineNumber];
}

- (iTermImmutableMetadata)drawingHelperMetadataOnLine:(int)lineNumber {
    return [_dataSource metadataOnLine:lineNumber];
}

- (const screen_char_t *)drawingHelperLineAtScreenIndex:(int)line {
    return [_dataSource screenCharArrayAtScreenIndex:line].line;
}

- (NSArray *)drawingHelperCharactersWithNotesOnLine:(int)line {
    return [_dataSource charactersWithNotesOnLine:line];
}

- (void)drawingHelperUpdateFindCursorView {
    if ([self isFindingCursor]) {
        NSPoint cp = [self cursorCenterInFindCursorWindowCoords];
        if (!NSEqualPoints(_findCursorView.cursorPosition, cp)) {
            _findCursorView.cursorPosition = cp;
            [_findCursorView setNeedsDisplay:YES];
        }
    }
}

- (NSDate *)drawingHelperTimestampForLine:(int)line {
    return [self.dataSource timestampForLine:line];
}

- (NSColor *)drawingHelperColorForCode:(int)theIndex
                                 green:(int)green
                                  blue:(int)blue
                             colorMode:(ColorMode)theMode
                                  bold:(BOOL)isBold
                                 faint:(BOOL)isFaint
                          isBackground:(BOOL)isBackground {
    return [self colorForCode:theIndex
                        green:green
                         blue:blue
                    colorMode:theMode
                         bold:isBold
                        faint:isFaint
                 isBackground:isBackground];
}

- (PTYFontInfo *)drawingHelperFontForChar:(UniChar)ch
                                isComplex:(BOOL)isComplex
                               renderBold:(BOOL *)renderBold
                             renderItalic:(BOOL *)renderItalic
                                 remapped:(UTF32Char *)remapped {
    return [self getFontForChar:ch
                      isComplex:isComplex
                     renderBold:renderBold
                   renderItalic:renderItalic
                       remapped:remapped];
}

- (NSData *)drawingHelperMatchesOnLine:(int)line {
    return _findOnPageHelper.highlightMap[@(line + _dataSource.totalScrollbackOverflow)];
}

- (void)drawingHelperDidFindRunOfAnimatedCellsStartingAt:(VT100GridCoord)coord
                                                ofLength:(int)length {
    [_dataSource setRangeOfCharsAnimated:NSMakeRange(coord.x, length) onLine:coord.y];
}

- (BOOL)drawingHelperShouldPadBackgrounds:(out NSSize *)padding {
    return NO;
}

- (NSArray<iTermTerminalButton *> *)drawingHelperTerminalButtons {
    return [self terminalButtons];
}

- (iTermBidiDisplayInfo * _Nullable)drawingHelperBidiInfoForLine:(int)line {
    return [self.dataSource bidiInfoForLine:line];
}

- (BOOL)drawingHelperIsFirstLineOfBlock:(int)line {
    return [self.dataSource isFirstLineOfBlock:line];
}

- (BOOL)drawingHelperSlideAnimationInProgress {
    return _cursorSlideAnimator.animationInProgress;
}

- (VT100GridAbsCoord)absCoordForButton:(iTermTerminalButton *)button {
    return [self swiftAbsCoordForButton:button];
}

// Does not include hover buttons.
- (NSArray<iTermTerminalButton *> *)terminalButtons {
    _buttons = [[self swiftTerminalButtonsWithExisting:_buttons ?: @[]
                                       hoverFoldButton:_hoverBlockFoldButton
                                       hoverCopyButton:_hoverBlockCopyButton] mutableCopy];
    return _buttons;
}

- (void)revealChannelWithUID:(NSString *)uid {
    [self.delegate textViewRevealChannelWithUID:uid];
}

- (NSArray<iTermTerminalButton *> *)commandButtonsForMark:(id<VT100ScreenMarkReading>)mark
                                                     line:(int)markLine
                                              shouldFloat:(BOOL)shouldFloat
                                                 offByOne:(BOOL)offByOne
{
    return [self swiftCommandButtonsForMark:mark
                                       line:markLine
                                shouldFloat:shouldFloat
                                   offByOne:offByOne
                                   existing:_buttons ?: @[]];
}

- (void)popCommandCopyMenuAt:(NSPoint)locationInWindow for:(id<VT100ScreenMarkReading>)mark {
    [self swiftPopCommandCopyMenuAt:locationInWindow forMark:mark];
}

- (iTermSelection *)selectionForCommandAndOutputOfMark:(id<VT100ScreenMarkReading>)mark {
    return [self swiftSelectionForCommandAndOutputOfMark:mark];
}

- (iTermRenegablePromise<NSAttributedString *> *)promisedAttributedStringForCommandAndOutputOfMark:(id<VT100ScreenMarkReading>)mark {
    iTermRenegablePromise<NSAttributedString *> *promise =
        [self promisedAttributedStringForSelectedTextCappedAtSize:INT_MAX
                                                minimumLineNumber:0
                                                       timestamps:NO
                                                        selection:[self selectionForCommandAndOutputOfMark:mark]];
    return promise;
}

- (NSURL *)commandURLForMark:(id<VT100ScreenMarkReading>)mark 
                     absLine:(long long)absLine {
    return [iTermCommandURLBuilder urlWithMark:mark absLine:absLine dataSource:self.dataSource];
}

- (void)popShareMenuAt:(NSPoint)locationInWindow
               absLine:(long long)absLine
               forMark:(id<VT100ScreenMarkReading>)mark {
    [self swiftPopShareMenuAt:locationInWindow absLine:absLine forMark:mark];
}

- (void)toggleBookmarkForMark:(id<VT100ScreenMarkReading>)mark {
    [self swiftToggleBookmarkForMark:mark];
}

- (iTermTerminalMarkButton *)cachedTerminalButtonForMark:(id<VT100ScreenMarkReading>)mark
                                                 ofClass:(Class)desiredClass {
    return [PTYTextView swiftCachedTerminalButtonIn:_buttons ?: @[]
                                            forMark:mark
                                            ofClass:desiredClass];
}

- (void)copyBlock:(NSString *)block absLine:(long long)absLine screenCoordinate:(NSPoint)screenCoordinate {
    [self swiftCopyBlock:block absLine:absLine screenCoordinate:screenCoordinate];
}

- (void)unfoldBlock:(NSString *)blockID {
    [self swiftUnfoldBlock:blockID];
}

- (void)foldBlock:(NSString *)blockID {
    [self swiftFoldBlock:blockID];
}

- (void)didFoldOrUnfold {
    [self.selection clearSelection];
}

- (void)updateButtonHover:(NSPoint)locationInWindow pressed:(BOOL)pressed {
    [self swiftUpdateButtonHover:locationInWindow pressed:pressed];
}

- (BOOL)updateSuppressedTopRightIndicatorsForMouseAt:(NSPoint)point overButton:(BOOL)overButton {
    return [self swiftUpdateSuppressedTopRightIndicatorsForMouseAt:point overButton:overButton];
}

#pragma mark - Accessibility

// See WebCore's FrameSelectionMac.mm for the inspiration.
- (CGRect)accessibilityConvertScreenRect:(CGRect)bounds {
    return [self swiftAccessibilityConvertScreenRect:bounds];
}

// These two are needed to make "Enable Full Keyboard Access" able to send spaces. Issue 10023.
- (void)setAccessibilityContents:(NSArray *)accessibilityContents {
    AccLog(@"setAccessibilityContents::%@", accessibilityContents);
}

- (void)setAccessibilityValue:(id)accessibilityValue {
    AccLog(@"setAccessibilityValue:%@", accessibilityValue);
}

- (BOOL)isAccessibilityElement {
    return YES;
}

// Match Terminal.app's text-area accessibility surface while VoiceOver runs: Terminal
// exposes neither AXDocument nor a settable AXValue. Advertising them (AXValue is
// settable only because of the no-op setter kept for Full Keyboard Access, Issue
// 10023) makes VoiceOver treat the terminal as more than a plain text area and wedges
// QuickNav when the user interacts with it. The gate keeps Full Keyboard Access
// working while VoiceOver is off; when both run at once, hiding AXValue wins because
// QuickNav breaks otherwise. The sibling setAccessibilityContents: needs no gate:
// AXContents is not advertised at all (it has no getter).
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
    // Check the selector first: this method runs for every accessibility attribute
    // operation, and isVoiceOverEnabled is a preferences lookup, not an ivar read.
    if ((selector == @selector(accessibilityDocument) ||
         selector == @selector(setAccessibilityValue:)) &&
        [[NSWorkspace sharedWorkspace] isVoiceOverEnabled]) {
        return NO;
    }
    return [super isAccessibilitySelectorAllowed:selector];
}

- (NSInteger)accessibilityLineForIndex:(NSInteger)index {
    const NSInteger line = [_accessibilityHelper lineForIndex:index];
    AccLog(@"accessibilityLineForIndex:%@ -> %@", @(index), @(line));
    return line;
}

static NSString *iTermStringFromRange(NSRange range) {
    if (range.location == NSNotFound) {
        return [NSString stringWithFormat:@"[NSNotFound, length %@]", @(range.length)];
    }
    if (range.length == 0) {
        return [NSString stringWithFormat:@"[Empty range at %@]", @(range.location)];
    }
    return [NSString stringWithFormat:@"[%@…%@]", @(range.location), @(NSMaxRange(range) - 1)];
}

- (NSRange)accessibilityRangeForLine:(NSInteger)line {
    const NSRange range = [_accessibilityHelper rangeForLine:line];
    AccLog(@"accessibilityRangeForLine:%@ -> %@", @(line), iTermStringFromRange(range));
    return range;
}

- (NSString *)accessibilityStringForRange:(NSRange)range {
    NSString *const string = [_accessibilityHelper stringForRange:range];
    AccLog(@"accessibilityStringForRange:%@ -> “%@”", iTermStringFromRange(range), [string it_sanitized]);
    return string;
}

- (NSRange)accessibilityRangeForPosition:(NSPoint)point {
    const NSRange range = [_accessibilityHelper rangeForPosition:point];
    AccLog(@"accessibilityRangeForPosition:%@ -> %@", NSStringFromPoint(point), iTermStringFromRange(range));
    return range;
}

- (NSRange)accessibilityRangeForIndex:(NSInteger)index {
    const NSRange range = [_accessibilityHelper rangeOfIndex:index];
    AccLog(@"accessibilityRangeForIndex:%@ -> %@", @(index), iTermStringFromRange(range));
    return range;
}

- (NSRect)accessibilityFrameForRange:(NSRange)range {
    const NSRect frame = [_accessibilityHelper boundsForRange:range];
    AccLog(@"accessibilityFrameForRange:%@ -> %@", iTermStringFromRange(range), NSStringFromRect(frame));
    return frame;
}

- (NSAttributedString *)accessibilityAttributedStringForRange:(NSRange)range {
    NSAttributedString *string = [_accessibilityHelper attributedStringForRange:range];
    AccLog(@"accessibilityAttributedStringForRange:%@ -> “%@”", iTermStringFromRange(range), string.string.it_sanitized);
    return string;
}

- (NSAccessibilityRole)accessibilityRole {
    const NSAccessibilityRole role = [_accessibilityHelper role];
    AccLog(@"accessibilityRole -> %@", role);
    return role;
}

- (NSString *)accessibilityRoleDescription {
    NSString *const description = [_accessibilityHelper roleDescription];
    AccLog(@"accessibilityRoleDescription -> %@", description);
    return description;
}

- (NSString *)accessibilityHelp {
    NSString *help = [_accessibilityHelper help];
    AccLog(@"accessibilityHelp -> %@", help);
    return help;
}

- (BOOL)isAccessibilityFocused {
    const BOOL focused = [_accessibilityHelper focused];
    AccLog(@"isAccessibilityFocused -> %@", @(focused));
    return focused;
}

- (NSString *)accessibilityLabel {
    NSString *const label = [_accessibilityHelper label];
    AccLog(@"accessibilityLabel -> %@", label);
    return label;
}

- (id)accessibilityValue {
    NSString *value = [_accessibilityHelper allText];
    AccLog(@"accessibilityValue -> %@", value.it_sanitized);
    return value;
}

- (NSInteger)accessibilityNumberOfCharacters {
    const NSInteger number = [_accessibilityHelper numberOfCharacters];
    AccLog(@"accessibilityNumberOfCharacters -> %@", @(number));
    return number;
}

- (NSString *)accessibilitySelectedText {
    NSString *selected = [_accessibilityHelper selectedText];
    AccLog(@"accessibilitySelectedText -> %@", selected.it_sanitized);
    return selected;
}

- (NSRange)accessibilitySelectedTextRange {
    const NSRange range = [_accessibilityHelper selectedTextRange];
    AccLog(@"accessibilitySelectedTextRange -> %@", iTermStringFromRange(range));
    return range;
}

- (NSArray<NSValue *> *)accessibilitySelectedTextRanges {
    NSArray<NSValue *> *ranges = [_accessibilityHelper selectedTextRanges];
    AccLog(@"accessibilitySelectedTextRanges -> %@", [[ranges mapWithBlock:^id(NSValue *anObject) {
        return iTermStringFromRange([anObject rangeValue]);
    }] componentsJoinedByString:@", "]);
    return ranges;
}

- (NSInteger)accessibilityInsertionPointLineNumber {
    const NSInteger line = [_accessibilityHelper insertionPointLineNumber];
    AccLog(@"accessibilityInsertionPointLineNumber -> %@", @(line));
    return line;
}

- (NSRange)accessibilityVisibleCharacterRange {
    const NSRange range = [_accessibilityHelper visibleCharacterRange];
    AccLog(@"accessibilityVisibleCharacterRange -> %@", iTermStringFromRange(range));
    return range;
}

- (NSString *)accessibilityDocument {
    NSString *const doc = [[_accessibilityHelper currentDocumentURL] absoluteString];
    AccLog(@"accessibilityDocument -> %@", doc);
    return doc;
}

- (void)setAccessibilitySelectedTextRange:(NSRange)accessibilitySelectedTextRange {
    AccLog(@"setAccessibilitySelectedTextRange:%@", iTermStringFromRange(accessibilitySelectedTextRange));
    [_accessibilityHelper setSelectedTextRange:accessibilitySelectedTextRange];
}

#pragma mark - Accessibility Helper Delegate

- (int)accessibilityHelperAccessibilityLineNumberForLineNumber:(int)actualLineNumber {
    int numberOfLines = [_dataSource numberOfLines];
    int offset = MAX(0, numberOfLines - [iTermAdvancedSettingsModel numberOfLinesForAccessibility]);
    return actualLineNumber - offset;
}

- (int)accessibilityHelperLineNumberForAccessibilityLineNumber:(int)accessibilityLineNumber {
    int numberOfLines = [_dataSource numberOfLines];
    int offset = MAX(0, numberOfLines - [iTermAdvancedSettingsModel numberOfLinesForAccessibility]);
    return accessibilityLineNumber + offset;
}

+ (int)accessibilityLogicalXForVisualX:(int)visualX
                              bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    return [iTermBidiDisplayInfo logicalColumnForVisualColumn:visualX info:bidiInfo];
}

// WARNING! accessibilityScreenPosition is idiotic: y=0 is the top of the main screen and it increases going down.
- (VT100GridCoord)accessibilityHelperCoordForPoint:(NSPoint)accessibilityScreenPosition {
    return [self swiftAccessibilityHelperCoordForPoint:accessibilityScreenPosition];
}

+ (VT100GridRange)accessibilityVisualColumnSpanForLogicalStartX:(int)startX
                                                           endX:(int)endX
                                                       bidiInfo:(iTermBidiDisplayInfo *)bidiInfo {
    return [iTermBidiDisplayInfo visualColumnSpanForLogicalStartX:startX endX:endX info:bidiInfo];
}

- (NSRect)accessibilityHelperFrameForCoordRange:(VT100GridCoordRange)coordRange {
    return [self swiftAccessibilityHelperFrameForCoordRange:coordRange];
}

- (VT100GridCoord)accessibilityHelperCursorCoord {
    int y = [_dataSource numberOfLines] - [_dataSource height] + [_dataSource cursorY] - 1;
    return VT100GridCoordMake([_dataSource cursorX] - 1,
                              [self accessibilityHelperAccessibilityLineNumberForLineNumber:y]);
}

- (void)accessibilityHelperSetSelectedRange:(VT100GridCoordRange)coordRange {
    [self swiftAccessibilityHelperSetSelectedRange:coordRange];
}

- (VT100GridCoordRange)accessibilityRangeOfCursor {
    VT100GridCoord coord = [self accessibilityHelperCursorCoord];
    return VT100GridCoordRangeMake(coord.x, coord.y, coord.x, coord.y);
}

- (VT100GridCoordRange)accessibilityHelperSelectedRange {
    return [self swiftAccessibilityHelperSelectedRange];
}

- (NSString *)accessibilityHelperSelectedText {
    return [self selectedTextWithStyle:iTermCopyTextStylePlainText
                          cappedAtSize:0
                     minimumLineNumber:[self accessibilityHelperLineNumberForAccessibilityLineNumber:0]
                            timestamps:NO
                             selection:self.selection];
}

- (NSURL *)accessibilityHelperCurrentDocumentURL {
    return [_delegate textViewCurrentLocation];
}

- (const screen_char_t *)accessibilityHelperLineAtIndex:(int)accessibilityIndex continuation:(screen_char_t *)continuation {
    ScreenCharArray *sca = [_dataSource screenCharArrayForLine:[self accessibilityHelperLineNumberForAccessibilityLineNumber:accessibilityIndex]];
    if (continuation) {
        *continuation = sca.continuation;
    }
    return sca.line;
}

- (int)accessibilityHelperWidth {
    return [_dataSource width];
}

- (int)accessibilityHelperNumberOfLines {
    return MIN([iTermAdvancedSettingsModel numberOfLinesForAccessibility],
               [_dataSource numberOfLines]);
}

#pragma mark - iTermKeyboardHandlerDelegate

- (BOOL)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    shouldHandleKeyDown:(NSEvent *)event {
    return [self swiftKeyboardHandlerShouldHandleKeyDown:event];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
            loadContext:(iTermKeyboardHandlerContext *)context
               forEvent:(NSEvent *)event {
    context->hasActionableKeyMapping = [_delegate hasActionableKeyMappingForEvent:event];
    context->hasBypassKeyMapping = [_delegate keyMapsToBypassActionForEvent:event];
    context->leftOptionKey = [_delegate optionKey];
    context->rightOptionKey = [_delegate rightOptionKey];
    context->autorepeatMode = [_dataSource terminalAutorepeatMode];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
     interpretKeyEvents:(NSArray<NSEvent *> *)events {
    [self interpretKeyEvents:events];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
  sendEventToController:(NSEvent *)event {
    [self.delegate keyDown:event];
}

- (NSRange)keyboardHandlerMarkedTextRange:(iTermKeyboardHandler *)keyboardhandler {
    return NSMakeRange(0, _inputComposition.text.length);
}

- (BOOL)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    sendTmuxControlModeKeyEvent:(NSEvent *)event {
    return [self.delegate textViewSendTmuxControlModeKeyEvent:event];
}

- (void)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
             insertText:(NSString *)aString {
    [self swiftKeyboardHandler:keyboardhandler insertText:aString];
}

- (NSInteger)keyboardHandlerWindowNumber:(iTermKeyboardHandler *)keyboardhandler {
    return self.window.windowNumber;
}

- (BOOL)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    shouldInsertTextReplacingSelectedCharacters:(NSInteger *)count {
    return [self swiftKeyboardHandlerShouldInsertTextReplacingSelectedCharacters:count];
}

- (NSInteger)keyboardHandler:(iTermKeyboardHandler *)keyboardhandler
    numberOfCharactersToReplaceInRange:(NSRange)range {
    return [self swiftKeyboardHandlerNumberOfCharactersToReplaceInRange:range];
}

#pragma mark - iTermBadgeLabelDelegate

- (NSSize)badgeLabelSizeFraction {
    return [self.delegate badgeLabelSizeFraction];
}

- (NSFont *)badgeLabelFontOfSize:(CGFloat)pointSize {
    return [self.delegate badgeLabelFontOfSize:pointSize];
}

#pragma mark - iTermSpecialHandlerForAPIKeyDownNotifications

- (void)handleSpecialKeyDown:(NSEvent *)event {
    [self.delegate textViewhandleSpecialKeyDown:event];
}

- (void)setBlinkingCursor:(BOOL)blinkingCursor {
    _blinkingCursor = blinkingCursor;
    DLog(@"%@", [NSThread callStackSymbols]);
}

- (void)setCursorShadow:(BOOL)cursorShadow {
    _drawingHelper.cursorShadow = cursorShadow;
}

- (void)setCursorSmoothBlink:(BOOL)cursorSmoothBlink {
    _drawingHelper.cursorSmoothBlink = cursorSmoothBlink;
}

- (BOOL)cursorSmoothBlink {
    return _drawingHelper.cursorSmoothBlink;
}

- (void)setCursorBlinkFadeInDuration:(NSTimeInterval)duration {
    _drawingHelper.cursorBlinkFadeInDuration = duration;
}

- (NSTimeInterval)cursorBlinkFadeInDuration {
    return _drawingHelper.cursorBlinkFadeInDuration;
}

- (void)setCursorBlinkFadeOutDuration:(NSTimeInterval)duration {
    _drawingHelper.cursorBlinkFadeOutDuration = duration;
}

- (NSTimeInterval)cursorBlinkFadeOutDuration {
    return _drawingHelper.cursorBlinkFadeOutDuration;
}

- (void)setCursorBlinkFadeInCurve:(NSInteger)curve {
    _drawingHelper.cursorBlinkFadeInCurve = curve;
}

- (NSInteger)cursorBlinkFadeInCurve {
    return _drawingHelper.cursorBlinkFadeInCurve;
}

- (void)setCursorBlinkFadeOutCurve:(NSInteger)curve {
    _drawingHelper.cursorBlinkFadeOutCurve = curve;
}

- (NSInteger)cursorBlinkFadeOutCurve {
    return _drawingHelper.cursorBlinkFadeOutCurve;
}

- (void)setCursorBlinkVisibleDwell:(NSTimeInterval)dwell {
    _drawingHelper.cursorBlinkVisibleDwell = dwell;
}

- (NSTimeInterval)cursorBlinkVisibleDwell {
    return _drawingHelper.cursorBlinkVisibleDwell;
}

- (void)setCursorBlinkHiddenDwell:(NSTimeInterval)dwell {
    _drawingHelper.cursorBlinkHiddenDwell = dwell;
}

- (NSTimeInterval)cursorBlinkHiddenDwell {
    return _drawingHelper.cursorBlinkHiddenDwell;
}

- (void)setHideCursorWhenUnfocused:(BOOL)hideCursorWhenUnfocused {
    _drawingHelper.hideCursorWhenUnfocused = hideCursorWhenUnfocused;
}

- (BOOL)hideCursorWhenUnfocused {
    return _drawingHelper.hideCursorWhenUnfocused;
}

- (BOOL)cursorShadow {
    return _drawingHelper.cursorShadow;
}

#pragma mark - PTYNoteViewControllerDelegate

- (void)noteDidRequestRemoval:(PTYNoteViewController *)note {
    [self swiftNoteDidRequestRemoval:note];
}

// This removes the view controller and view. It assumes the PTYAnnotation was already removed from the datasource.
- (void)removeNote:(PTYNoteViewController *)note {
    [note.view removeFromSuperview];
    [_notes removeObject:note];
    [self updateAlphaValue];
}

- (void)noteDidEndEditing:(PTYNoteViewController *)note {
    [self.window makeFirstResponder:self];
}

- (void)noteVisibilityDidChange:(PTYNoteViewController *)note {
    if (!note.isNoteHidden) {
        [self setAlphaValue:1];
        return;
    }
    [self updateAlphaValue];
}

- (void)noteWillBeRemoved:(PTYNoteViewController *)note {
    [self removeNote:note];
}

- (void)note:(PTYNoteViewController *)note setAnnotation:(id<PTYAnnotationReading>)annotation stringValue:(NSString *)stringValue {
    [_dataSource setStringValueOfAnnotation:annotation to:stringValue];
}

- (BOOL)shouldBeAlphaedOut {
    return ([self allAnnotationsAreHidden] &&
            !self.hasPortholes &&
            self.contentNavigationShortcuts.count == 0);
}
- (void)updateAlphaValue {
    if ([self shouldBeAlphaedOut]) {
        [self setAlphaValue:0.0];
    } else {
        [self setAlphaValue:1.0];
    }
}

- (BOOL)allAnnotationsAreHidden {
    return [_notes allWithBlock:^BOOL(PTYNoteViewController *note) {
        return note.isNoteHidden;
    }];
}

- (VT100GridCoordRange)rangeOfBlockIncludingLine:(long long)absLine
                          blockID:(NSString *)block {
    return [self swiftRangeOfBlockIncludingLine:absLine blockID:block];
}

- (BOOL)copyBlock:(NSString *)block includingAbsLine:(long long)absLine {
    return [self swiftCopyBlock:block includingAbsLine:absLine];
}

- (BOOL)copyTextInRange:(VT100GridCoordRange)range {
    return [self swiftCopyTextInRange:range];
}

- (NSArray<NSString *> *)blockIDsOnLine:(int)line {
    return [[self blockIDListForLine:line] componentsSeparatedByString:iTermExternalAttributeBlockIDDelimiter];
}

- (NSString *)blockIDListForLine:(int)line {
    id<iTermExternalAttributeIndexReading> eaIndex = [_dataSource externalAttributeIndexForLine:line];
    if (!eaIndex) {
        return nil;
    }
    NSString *blockIDList = eaIndex[0].blockIDList;
    return blockIDList;
}

#pragma mark - Wave 23 Bridges

- (iTermCursorSlideAnimator *)cursorSlideAnimator {
    return _cursorSlideAnimator;
}

- (NSRect)previousCursorFrame {
    return _previousCursorFrame;
}

- (void)setPreviousCursorFrame:(NSRect)previousCursorFrame {
    _previousCursorFrame = previousCursorFrame;
}

- (NSMutableData *)marginColorWidthBuffer {
    if (!_marginColorWidthBuffer) {
        _marginColorWidthBuffer = [[NSMutableData alloc] init];
    }
    return _marginColorWidthBuffer;
}

- (NSMutableData *)marginColorTwiceHeightBuffer {
    if (!_marginColorTwiceHeightBuffer) {
        _marginColorTwiceHeightBuffer = [[NSMutableData alloc] init];
    }
    return _marginColorTwiceHeightBuffer;
}

- (BOOL)haveVisibleBlockState {
    return _haveVisibleBlock;
}

- (void)setHaveVisibleBlockState:(BOOL)haveVisibleBlockState {
    _haveVisibleBlock = haveVisibleBlockState;
}

- (iTermSelection *)oldSelectionState {
    return _oldSelection;
}

- (int)lastAccessibilityCursorX {
    return _lastAccessibilityCursorX;
}

- (void)setLastAccessibilityCursorX:(int)lastAccessibilityCursorX {
    _lastAccessibilityCursorX = lastAccessibilityCursorX;
}

- (long long)lastAccessibilityAbsoluteCursorY {
    return _lastAccessibiltyAbsoluteCursorY;
}

- (void)setLastAccessibilityAbsoluteCursorY:(long long)lastAccessibilityAbsoluteCursorY {
    _lastAccessibiltyAbsoluteCursorY = lastAccessibilityAbsoluteCursorY;
}

- (iTermLocatedString *)lastAccessibilityCursorLineLocatedString {
    return _lastAccessibilityCursorLineLocatedString;
}

- (void)setLastAccessibilityCursorLineLocatedString:(iTermLocatedString *)lastAccessibilityCursorLineLocatedString {
    _lastAccessibilityCursorLineLocatedString = lastAccessibilityCursorLineLocatedString;
}

- (long long)accessibilityPreviousRefreshAbsY {
    return _accessibilityPreviousRefreshAbsY;
}

- (void)setAccessibilityPreviousRefreshAbsY:(long long)accessibilityPreviousRefreshAbsY {
    _accessibilityPreviousRefreshAbsY = accessibilityPreviousRefreshAbsY;
}

- (NSNumber *)accessibilityPendingOutputStartAbsY {
    return _accessibilityPendingOutputStartAbsY;
}

- (void)setAccessibilityPendingOutputStartAbsY:(NSNumber *)accessibilityPendingOutputStartAbsY {
    _accessibilityPendingOutputStartAbsY = accessibilityPendingOutputStartAbsY;
}

- (NSString *)accessibilityPendingOutputCursorLineString {
    return _accessibilityPendingOutputCursorLineString;
}

- (void)setAccessibilityPendingOutputCursorLineString:(NSString *)accessibilityPendingOutputCursorLineString {
    _accessibilityPendingOutputCursorLineString = [accessibilityPendingOutputCursorLineString copy];
}

- (void)accessibilityUpdateUAZoomFocusForCurrentCursor {
    if (UAZoomEnabled()) {
        CGRect selectionRect = NSRectToCGRect(
            [self.window convertRectToScreen:[self convertRect:[self cursorFrame] toView:nil]]);
        selectionRect = [self accessibilityConvertScreenRect:selectionRect];
        UAZoomChangeFocus(&selectionRect, &selectionRect, kUAZoomFocusTypeInsertionPoint);
    }
}

- (NSView *)makeHighlightRowViewWithFrame:(NSRect)frame {
    return [[iTermHighlightRowView alloc] initWithFrame:frame];
}

- (iTermHighlightedRow *)makeAndAddHighlightedRowWithAbsoluteLineNumber:(long long)absoluteLineNumber
                                                               success:(BOOL)success {
    if (!_highlightedRows) {
        _highlightedRows = [[NSMutableArray alloc] init];
    }
    iTermHighlightedRow *entry = [[iTermHighlightedRow alloc] initWithAbsoluteLineNumber:absoluteLineNumber
                                                                                 success:success];
    [_highlightedRows addObject:entry];
    return entry;
}

#pragma mark - Wave 27 Bridges

- (CGFloat)charWidthWithoutSpacingValue {
    return _charWidthWithoutSpacing;
}

- (void)setCharWidthWithoutSpacingValue:(CGFloat)charWidthWithoutSpacingValue {
    _charWidthWithoutSpacing = charWidthWithoutSpacingValue;
}

- (CGFloat)charHeightWithoutSpacingValue {
    return _charHeightWithoutSpacing;
}

- (void)setCharHeightWithoutSpacingValue:(CGFloat)charHeightWithoutSpacingValue {
    _charHeightWithoutSpacing = charHeightWithoutSpacingValue;
}

- (CGFloat)horizontalSpacingValue {
    return _horizontalSpacing;
}

- (void)setHorizontalSpacingValue:(CGFloat)horizontalSpacingValue {
    _horizontalSpacing = horizontalSpacingValue;
}

- (CGFloat)verticalSpacingValue {
    return _verticalSpacing;
}

- (void)setVerticalSpacingValue:(CGFloat)verticalSpacingValue {
    _verticalSpacing = verticalSpacingValue;
}

- (BOOL)cursorVisibleFlag {
    return _cursorVisible;
}

- (void)setCursorVisibleFlag:(BOOL)cursorVisibleFlag {
    _cursorVisible = cursorVisibleFlag;
}

- (BOOL)hasAccessibilitySelectedRangeFlag {
    return _hasAccessibilitySelectedRange;
}

- (void)setHasAccessibilitySelectedRangeFlag:(BOOL)hasAccessibilitySelectedRangeFlag {
    _hasAccessibilitySelectedRange = hasAccessibilitySelectedRangeFlag;
}

- (VT100GridAbsCoordRange)accessibilitySelectedRangeValue {
    return _accessibilitySelectedRange;
}

- (void)setAccessibilitySelectedRangeValue:(VT100GridAbsCoordRange)accessibilitySelectedRangeValue {
    _accessibilitySelectedRange = accessibilitySelectedRangeValue;
}

- (BOOL)mouseHandlerWantsMovementEvents {
    return [_mouseHandler wantsMouseMovementEvents];
}

- (BOOL)hasTerminalButtonsFlag {
    return [self hasTerminalButtons];
}

- (BOOL)liveSelectionRespectsSoftBoundariesFlag {
    return [self liveSelectionRespectsSoftBoundaries];
}

- (void)setBackingFontTable:(iTermFontTable *)fontTable {
    _fontTable = fontTable;
}

- (void)setCharWidthValue:(CGFloat)value {
    self.charWidth = value;
}

- (void)setLineHeightValue:(CGFloat)value {
    self.lineHeight = value;
}

- (NSRect)gridCoordFrameForCoord:(VT100GridCoord)coord {
    return [self rectForGridCoord:coord];
}

- (CGFloat)characterWidthScaleValue {
    return [self characterWidthScale];
}

- (void)notifyAppDelegateUserDidInteractOnce {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        iTermApplicationDelegate *appDelegate = [iTermApplication.sharedApplication delegate];
        [appDelegate userDidInteractWithASession];
    });
}

- (BOOL)appDelegateToggleFullScreenHasCmdEnterShortcut {
    return [[[iTermApplication sharedApplication] delegate] toggleFullScreenHasCmdEnterShortcut];
}

- (void)clearInputCompositionState {
    _inputComposition = nil;
    _lastInvalidatedIMERect = NSZeroRect;
}

- (void)callSuperInsertText:(id)string {
    [super insertText:string];
}

- (void)beginFlashWithIdentifier:(NSString *)identifier {
    [self beginFlash:identifier];
}

#pragma mark - Wave 31 Bridges

- (BOOL)ignoreMomentumScrollFlag {
    return _ignoreMomentumScroll;
}

- (void)setIgnoreMomentumScrollFlag:(BOOL)ignoreMomentumScrollFlag {
    _ignoreMomentumScroll = ignoreMomentumScrollFlag;
}

- (BOOL)inRefreshFlag {
    return _inRefresh;
}

- (void)setInRefreshFlag:(BOOL)inRefreshFlag {
    _inRefresh = inRefreshFlag;
}

- (BOOL)needsUpdateSubviewFramesFlag {
    return _needsUpdateSubviewFrames;
}

- (void)setNeedsUpdateSubviewFramesFlag:(BOOL)needsUpdateSubviewFramesFlag {
    _needsUpdateSubviewFrames = needsUpdateSubviewFramesFlag;
}

- (NSTimeInterval)timeOfLastBlinkValue {
    return _timeOfLastBlink;
}

- (void)setTimeOfLastBlinkValue:(NSTimeInterval)timeOfLastBlinkValue {
    _timeOfLastBlink = timeOfLastBlinkValue;
}

- (id)hoverBlockCopyButtonObject {
    return _hoverBlockCopyButton;
}

- (void)setHoverBlockCopyButtonObject:(id)hoverBlockCopyButtonObject {
    _hoverBlockCopyButton = hoverBlockCopyButtonObject;
}

- (id)hoverBlockFoldButtonObject {
    return _hoverBlockFoldButton;
}

- (void)setHoverBlockFoldButtonObject:(id)hoverBlockFoldButtonObject {
    _hoverBlockFoldButton = hoverBlockFoldButtonObject;
}

- (id)inputCompositionObject {
    return _inputComposition;
}

- (void)setInputCompositionObject:(id)inputCompositionObject {
    _inputComposition = inputCompositionObject;
}

- (id)fileDropOverlayObject {
    return _fileDropOverlay;
}

- (void)setFileDropOverlayObject:(id)fileDropOverlayObject {
    _fileDropOverlay = fileDropOverlayObject;
}

- (NSTimer *)singleClickTimerObject {
    return _singleClickTimer;
}

- (void)setSingleClickTimerObject:(NSTimer *)singleClickTimerObject {
    _singleClickTimer = singleClickTimerObject;
}

- (iTermTextDrawingHelper *)drawingHelperObject {
    return _drawingHelper;
}

- (iTermIndicatorsHelper *)indicatorsHelperObject {
    return _indicatorsHelper;
}

- (iTermBadgeLabel *)badgeLabelObject {
    return _badgeLabel;
}

- (iTermFindOnPageHelper *)findOnPageHelperObject {
    return _findOnPageHelper;
}

- (iTermTextViewContextMenuHelper *)contextMenuHelperObject {
    return _contextMenuHelper;
}

- (NSMutableArray<PTYNoteViewController *> *)notesArray {
    return _notes;
}

- (double)excessValue {
    return [self excess];
}

- (int)numberOfIMELinesValue {
    return [self numberOfIMELines];
}

- (CGFloat)verticalScrollAccumulatorDeltaForEvent:(NSEvent *)event increment:(CGFloat)increment {
    return [_scrollAccumulator deltaForEvent:event increment:increment];
}

- (CGFloat)horizontalScrollAccumulatorDeltaForEvent:(NSEvent *)event increment:(CGFloat)increment modern:(BOOL)modern {
    if (modern) {
        return [_horizontalScrollAccumulator deltaForEvent:event increment:increment];
    }
    return [_horizontalScrollAccumulator legacyDeltaForEvent:event increment:increment];
}

- (void)openPathMarkAction:(id<iTermPathMarkReading>)pathMark {
    _singleClickTimer = nil;
    [self.delegate textViewUserDidClickPathMark:pathMark];
}

- (void)setFileDropOverlayVisible:(BOOL)visible windowPoint:(NSPoint)point {
    [self updateFileDropTargetsAtWindowPoint:point visible:visible];
}

- (void)showIndicatorMessageAtEnclosingPoint:(NSPoint)point message:(NSString *)message {
    [self showIndicatorMessage:message at:point];
}

- (VT100GridCoord)gridCoordForWindowPoint:(NSPoint)point {
    return [self coordForPointInWindow:point];
}

- (void)openContextMenuAtCoord:(VT100GridCoord)coord event:(NSEvent *)event {
    [_contextMenuHelper openContextMenuAt:coord event:event];
}

#pragma mark - Wave 34 Bridges

- (BOOL)haveTooltipsFlag {
    return _haveTooltips;
}

- (void)setHaveTooltipsFlag:(BOOL)haveTooltipsFlag {
    _haveTooltips = haveTooltipsFlag;
}

- (BOOL)isNoteView:(NSView *)view {
    return [view isKindOfClass:[PTYNoteView class]];
}

- (void)assignSelfAsNoteDelegate:(PTYNoteViewController *)note {
    note.delegate = self;
}

@end

@implementation PTYTextView(MouseHandler)

- (BOOL)mouseHandlerViewHasFocus:(PTYMouseHandler *)handler {
    return [[iTermController sharedInstance] frontTextView] == self;
}

- (void)mouseHandlerMakeKeyAndOrderFrontAndMakeFirstResponderAndActivateApp:(PTYMouseHandler *)sender {
    [[self window] makeKeyAndOrderFront:nil];
    [[self window] makeFirstResponder:self];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)mouseHandlerMakeFirstResponder:(PTYMouseHandler *)handler {
    [_delegate textViewDidReceiveSingleClick];
    [[self window] makeFirstResponder:self];
}

- (void)mouseHandlerWillBeginDragPane:(PTYMouseHandler *)handler {
    [_delegate textViewBeginDrag];
}

- (BOOL)mouseHandlerSessionIsLocked:(PTYMouseHandler *)handler {
    return [_delegate textViewIsLocked];
}

- (BOOL)mouseHandlerIsInKeyWindow:(PTYMouseHandler *)handler {
    return ([NSApp keyWindow] == [self window]);
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
                    clickPoint:(NSEvent *)event
                 allowOverflow:(BOOL)allowRightMarginOverflow
                    firstMouse:(BOOL)firstMouse {
    return [self swiftMouseHandlerClickPoint:event allowOverflow:allowRightMarginOverflow firstMouse:firstMouse];
}

- (void)openPathMark:(id<iTermPathMarkReading>)pathMark {
    _singleClickTimer = nil;
    [self.delegate textViewUserDidClickPathMark:pathMark];
}

- (void)mouseHandlerCancelSingleClick:(PTYMouseHandler *)sender {
    _singleClickTimer = nil;
    [self.delegate textViewCancelSingleClick];
}

- (void)mouseHandler:(PTYMouseHandler *)sender handleCommandShiftClickAtCoord:(VT100GridCoord)coord {
    [self swiftMouseHandlerCommandShiftClickAtCoord:coord];
}

- (BOOL)mouseHandlerInUnderlinedRangeForEvent:(NSEvent *)event {
    const VT100GridCoord coord = [self coordForEvent:event];
    return [self isInUnderlinedRangeAtCoord:coord];
}

- (BOOL)isInUnderlinedRangeAtCoord:(VT100GridCoord)coord {
    return [self swiftIsInUnderlinedRangeAtCoord:coord];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
      coordIsMutable:(VT100GridCoord)coord {
    return [self coordinateIsInMutableArea:coord];
}

- (MouseMode)mouseHandlerMouseMode:(PTYMouseHandler *)handler {
    return _dataSource.terminalMouseMode;
}

- (void)mouseHandlerDidSingleClick:(PTYMouseHandler *)handler event:(NSEvent *)event {
    [self swiftMouseHandlerDidSingleClick:event];
}

- (iTermSelection *)mouseHandlerCurrentSelection:(PTYMouseHandler *)handler {
    return _selection;
}

- (id<iTermImageInfoReading>)mouseHandler:(PTYMouseHandler *)handler imageAt:(VT100GridCoord)coord {
    return [self imageInfoAtCoord:coord];
}

- (BOOL)mouseHandlerReportingAllowed:(PTYMouseHandler *)handler {
    return [self.delegate xtermMouseReporting];
}

- (void)mouseHandlerLockScrolling:(PTYMouseHandler *)handler {
    // Lock auto scrolling while the user is selecting text, but not for a first-mouse event
    // because drags are ignored for those.
    [self lockScroll];
}

- (void)mouseHandlerDidMutateState:(PTYMouseHandler *)handler {
    // Make changes to selection appear right away.
    [self requestDelegateRedraw];
}

- (void)mouseHandlerDidInferScrollingIntent:(PTYMouseHandler *)handler trying:(BOOL)trying {
    [_delegate textViewThinksUserIsTryingToSendArrowKeysWithScrollWheel:trying];
}

- (void)mouseHandlerOpenTargetWithEvent:(NSEvent *)event
                           inBackground:(BOOL)inBackground
               smartSelectionActionsOnly:(BOOL)smartSelectionActionsOnly {
    [_urlActionHelper openTargetWithEvent:event
                             inBackground:inBackground
                 smartSelectionActionsOnly:smartSelectionActionsOnly];
}

- (BOOL)mouseHandlerIsScrolledToBottom:(PTYMouseHandler *)handler {
    return [self scrolledToBottom];
}

- (void)mouseHandlerUnlockScrolling:(PTYMouseHandler *)handler {
    [(PTYScroller*)([[self enclosingScrollView] verticalScroller]) setUserScroll:NO];
}

- (VT100GridCoord)mouseHandlerCoordForPointInWindow:(NSPoint)point {
    return [self coordForPointInWindow:point];
}

- (VT100GridCoord)mouseHandlerCoordForPointInView:(NSPoint)point {
    return [self swiftMouseHandlerCoordForPointInView:point];
}

- (NSPoint)mouseHandlerReportablePointForPointInView:(NSPoint)point {
    return [self swiftMouseHandlerReportablePointForPointInView:point];
}

- (BOOL)mouseHandlerCanWriteToTTY:(PTYMouseHandler *)handler {
    return [self.delegate textViewCanWriteToTTY];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler viewCoordIsReportable:(NSPoint)point {
    const NSRect liveRect = [self liveRect];
    DLog(@"Point in view is %@, live rect is %@", NSStringFromPoint(point), NSStringFromRect(liveRect));
    return NSPointInRect(point, liveRect);
}

- (void)mouseHandlerMoveCursorToCoord:(VT100GridCoord)coord
                             forEvent:(NSEvent *)event {
    [self swiftMouseHandlerMoveCursorToCoord:coord forEvent:event];
}

- (void)mouseHandlerSetFindOnPageCursorCoord:(VT100GridCoord)clickPoint {
    [self swiftMouseHandlerSetFindOnPageCursorCoord:clickPoint];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
 getFindOnPageCursor:(VT100GridCoord *)coord {
    return [self swiftMouseHandlerGetFindOnPageCursor:coord];
}

- (void)mouseHandlerResetFindOnPageCursor:(PTYMouseHandler *)handler {
    [_findOnPageHelper resetFindCursor];
}

- (BOOL)mouseHandlerIsValid:(PTYMouseHandler *)handler {
    return _delegate != nil;
}

- (void)mouseHandlerCopy:(PTYMouseHandler *)handler {
    [self copySelectionAccordingToUserPreferences];
}

- (BOOL)mouseHandlerAnyReportingModeEnabled:(PTYMouseHandler *)handler {
    return [_delegate textViewAnyMouseReportingModeIsEnabled];
}

- (NSPoint)mouseHandler:(PTYMouseHandler *)handler
      viewCoordForEvent:(NSEvent *)event
                clipped:(BOOL)clipped {
    if (!clipped) {
        return [self pointForEvent:event];
    }
    return [self locationInTextViewFromEvent:event];
}

- (void)mouseHandler:(PTYMouseHandler *)handler sendFakeOtherMouseUp:(NSEvent *)event {
    [self otherMouseUp:event];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)handler
    reportMouseEvent:(NSEventType)eventType
           modifiers:(NSUInteger)modifiers
              button:(MouseButtonNumber)button
          coordinate:(VT100GridCoord)coord
               point:(NSPoint)point
              event:(NSEvent *)event
               delta:(CGSize)delta
allowDragBeforeMouseDown:(BOOL)allowDragBeforeMouseDown
            testOnly:(BOOL)testOnly {
    return [_delegate textViewReportMouseEvent:eventType
                                     modifiers:modifiers
                                        button:button
                                    coordinate:coord
                                         point:point
                                         delta:delta
                      allowDragBeforeMouseDown:allowDragBeforeMouseDown
                                      testOnly:testOnly];
}

- (BOOL)mouseHandlerViewIsFirstResponder:(PTYMouseHandler *)mouseHandler {
    return [_delegate textViewOrComposerIsFirstResponder];
}

- (BOOL)mouseHandlerShouldReportClicksAndDrags:(PTYMouseHandler *)mouseHandler {
    return [[self delegate] xtermMouseReportingAllowClicksAndDrags];
}

- (BOOL)mouseHandlerShouldReportScroll:(PTYMouseHandler *)mouseHandler {
    return [[self delegate] xtermMouseReportingAllowMouseWheel];
}

- (void)mouseHandlerJiggle:(PTYMouseHandler *)mouseHandler {
    [self scrollLineUp:nil];
    [self scrollLineDown:nil];
}

- (CGFloat)mouseHandler:(PTYMouseHandler *)mouseHandler accumulateScrollFromEvent:(NSEvent *)event {
    return [self swiftMouseHandlerAccumulateScrollFromEvent:event];
}

- (void)mouseHandler:(PTYMouseHandler *)handler
          sendString:(NSString *)stringToSend
              latin1:(BOOL)forceLatin1 {
    if (forceLatin1) {
        [_delegate writeStringWithLatin1Encoding:stringToSend];
    } else {
        [_delegate writeTask:stringToSend];
    }
}

- (void)mouseHandlerRemoveSelection:(PTYMouseHandler *)mouseHandler {
    [self deselect];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)mouseHandler moveSelectionToPointInEvent:(NSEvent *)event {
    return [self swiftMouseHandlerMoveSelectionToPointInEvent:event];
}

- (BOOL)mouseHandler:(PTYMouseHandler *)mouseHandler moveSelectionToGridCoord:(VT100GridCoord)coord
           viewCoord:(NSPoint)locationInTextView {
    return [self moveSelectionEndpointToX:coord.x
                                        Y:coord.y
                       locationInTextView:locationInTextView];
}

- (VT100GridCoord)mouseHandler:(PTYMouseHandler *)handler
    logicalCoordForVisualCoord:(VT100GridCoord)visualCoord {
    return [self logicalCoordForVisualCoord:visualCoord];
}


- (NSString *)mouseHandler:(PTYMouseHandler *)mouseHandler
        stringForUpOrRight:(BOOL)upOrRight  // if NO, then down/left
                  vertical:(BOOL)vertical
                     flags:(NSEventModifierFlags)flags
                    latin1:(out BOOL *)forceLatin1 {
    return [self swiftMouseHandlerStringForUpOrRight:upOrRight vertical:vertical flags:flags latin1:forceLatin1];
}

- (BOOL)mouseHandlerAlternateScrollModeIsEnabled:(PTYMouseHandler *)handler
                                    verticalOnly:(out BOOL *)verticalOnly {
    return [self swiftMouseHandlerAlternateScrollModeIsEnabledWithVerticalOnly:verticalOnly];
}

- (BOOL)mouseHandlerShowingAlternateScreen:(PTYMouseHandler *)mouseHandler {
    return self.dataSource.terminalSoftAlternateScreenMode;
}

- (void)mouseHandlerWillDrag:(PTYMouseHandler *)mouseHandler {
    [self removeUnderline];
}

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
           dragImage:(id<iTermImageInfoReading>)image
            forEvent:(NSEvent *)event {
    [self _dragImage:image forEvent:event];
}

- (NSString *)mouseHandlerSelectedText:(PTYMouseHandler *)mouseHandler {
    return [self selectedText];
}

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
            dragText:(NSString *)text
            forEvent:(NSEvent *)event {
    [self _dragText:text forEvent:event];
}

- (void)mouseHandler:(PTYMouseHandler *)mouseHandler
dragSemanticHistoryWithEvent:(NSEvent *)event
               coord:(VT100GridCoord)coord {
    [self handleSemanticHistoryItemDragWithEvent:event coord:coord];
}

- (id<iTermSwipeHandler>)mouseHandlerSwipeHandler:(PTYMouseHandler *)sender {
    return [self.delegate textViewSwipeHandler];
}

- (CGSize)scrollDeltaAdjustedForMouseReporting:(CGSize)delta {
    return [self swiftScrollDeltaAdjustedForMouseReporting:delta];
}

- (CGFloat)scrollDeltaYAdjustedForMouseReporting:(CGFloat)deltaY {
    return [self scrollDeltaWithUnit:self.enclosingScrollView.verticalLineScroll
                               delta:deltaY];
}

- (CGFloat)scrollDeltaXAdjustedForMouseReporting:(CGFloat)deltaX {
    return [self scrollDeltaWithUnit:self.charWidth delta:deltaX];
}

- (CGFloat)scrollDeltaWithUnit:(CGFloat)unit delta:(CGFloat)delta {
    return [self swiftScrollDeltaWithUnit:unit delta:delta];
}

- (CGSize)mouseHandlerAccumulatedDelta:(PTYMouseHandler *)sender
                              forEvent:(NSEvent *)event {
    return [self swiftMouseHandlerAccumulatedDeltaForEvent:event];
}

- (long long)mouseHandlerTotalScrollbackOverflow:(nonnull PTYMouseHandler *)sender {
    return _dataSource.totalScrollbackOverflow;
}

- (void)mouseHandlerSetClickCoord:(VT100GridCoord)coord
                           button:(NSInteger)button
                            count:(NSInteger)count
                        modifiers:(NSEventModifierFlags)modifiers
                      sideEffects:(iTermClickSideEffects)sideEffects
                            state:(iTermMouseState)state {
    [self swiftMouseHandlerSetClickCoord:coord button:button count:count modifiers:modifiers sideEffects:sideEffects state:state];
}

- (void)mouseHandlerRedraw:(PTYMouseHandler *)mouseHandler {
    [self requestDelegateRedraw];
}

- (NSString *)mouseHandler:(PTYMouseHandler *)mouseHandler
             blockIDOnLine:(int)line {
    return [self swiftMouseHandlerBlockIDOnLine:line];
}

- (BOOL)mouseHandlerMouseDownAt:(NSPoint)locationInWindow {
    return [self swiftMouseHandlerMouseDownAt:locationInWindow];
}

- (BOOL)mouseHandlerMouseUp:(NSEvent *)event {
    return [self swiftMouseHandlerMouseUp:event];
}

#pragma mark - iTermSecureInputRequesting

- (BOOL)isRequestingSecureInput {
    return [self.delegate textViewPasswordInput];
}

@end

@implementation PTYTextView(PointerDelegate)
- (void)pasteFromClipboardWithEvent:(NSEvent *)event {
    [self paste:nil];
}

- (void)pasteFromSelectionWithEvent:(NSEvent *)event {
    [self pasteSelection:nil];
}

- (void)openTargetWithEvent:(NSEvent *)event {
    [_urlActionHelper openTargetWithEvent:event inBackground:NO smartSelectionActionsOnly:NO];
}

- (void)openTargetInBackgroundWithEvent:(NSEvent *)event {
    [_urlActionHelper openTargetWithEvent:event inBackground:YES smartSelectionActionsOnly:NO];
}

- (void)smartSelectAndMaybeCopyWithEvent:(NSEvent *)event
                        ignoringNewlines:(BOOL)ignoringNewlines {
    [_selection endLiveSelection];
    [_urlActionHelper smartSelectAndMaybeCopyWithEvent:event
                                      ignoringNewlines:ignoringNewlines];
}

// Called for a right click that isn't control+click (e.g., two fingers on trackpad).
- (void)openContextMenuWithEvent:(NSEvent *)event {
    [self swiftOpenContextMenuWithEvent:event];
}

- (void)extendSelectionWithEvent:(NSEvent *)event {
    [self swiftExtendSelectionWithEvent:event];
}

- (void)quickLookWithEvent:(NSEvent *)event {
    [self handleQuickLookWithEvent:event];
}

- (void)copyLinkAddressWithEvent:(NSEvent *)event {
    [self swiftCopyLinkAddressWithEvent:event];
}

- (void)copyOrPasteWithEvent:(NSEvent *)event {
    [self swiftCopyOrPasteWithEvent:event];
}

- (void)nextTabWithEvent:(NSEvent *)event {
    [_delegate textViewSelectNextTab];
}

- (void)previousTabWithEvent:(NSEvent *)event {
    [_delegate textViewSelectPreviousTab];
}

- (void)nextWindowWithEvent:(NSEvent *)event {
    [_delegate textViewSelectNextWindow];
}

- (void)previousWindowWithEvent:(NSEvent *)event {
    [_delegate textViewSelectPreviousWindow];
}

- (void)movePaneWithEvent:(NSEvent *)event {
    [self movePane:nil];
}

- (void)sendEscapeSequence:(NSString *)text withEvent:(NSEvent *)event {
    [_delegate sendEscapeSequence:text];
}

- (void)sendHexCode:(NSString *)codes withEvent:(NSEvent *)event {
    [_delegate sendHexCode:codes];
}

- (void)sendText:(NSString *)text withEvent:(NSEvent *)event escaping:(iTermSendTextEscaping)escaping {
    [_delegate sendText:text escaping:escaping];
}

- (void)selectPaneLeftWithEvent:(NSEvent *)event {
    [_delegate selectPaneLeftInCurrentTerminal];
}

- (void)selectPaneRightWithEvent:(NSEvent *)event {
    [_delegate selectPaneRightInCurrentTerminal];
}

- (void)selectPaneAboveWithEvent:(NSEvent *)event {
    [_delegate selectPaneAboveInCurrentTerminal];
}

- (void)selectPaneBelowWithEvent:(NSEvent *)event {
    [_delegate selectPaneBelowInCurrentTerminal];
}

- (void)newWindowWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewCreateWindowWithProfileGuid:guid];
}

- (void)newTabWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewCreateTabWithProfileGuid:guid];
}

- (void)newVerticalSplitWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewSplitVertically:YES withProfileGuid:guid];
}

- (void)newHorizontalSplitWithProfile:(NSString *)guid withEvent:(NSEvent *)event {
    [_delegate textViewSplitVertically:NO withProfileGuid:guid];
}

- (void)selectNextPaneWithEvent:(NSEvent *)event {
    [_delegate textViewSelectNextPane];
}

- (void)selectPreviousPaneWithEvent:(NSEvent *)event {
    [_delegate textViewSelectPreviousPane];
}

- (void)selectMenuItemWithIdentifier:(NSString *)identifier
                               title:(NSString *)title
                               event:(NSEvent *)event {
    [_delegate textViewSelectMenuItemWithIdentifier:identifier title:title];
}

- (void)advancedPasteWithConfiguration:(NSString *)configuration
                             fromSelection:(BOOL)fromSelection
                             withEvent:(NSEvent *)event {
    [self.delegate textViewPasteSpecialWithStringConfiguration:configuration
                                                 fromSelection:fromSelection];
}

- (void)invokeScriptFunction:(NSString *)function withEvent:(NSEvent *)event {
    [self.delegate textViewInvokeScriptFunction:function];
}

@end
