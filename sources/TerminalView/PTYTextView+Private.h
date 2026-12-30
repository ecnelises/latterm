//
//  PTYTextView+Private.h
//  iTerm2
//
//  Created by George Nachman on 4/15/19.
//

#import "PTYTextView.h"

#import "iTermCursorSlideAnimator.h"
#import "PTYNoteViewController.h"
#import "iTermTextViewContextMenuHelper.h"
#import "iTermSelection.h"
#import "iTermSemanticHistoryController.h"
#import "iTermFindCursorView.h"
#import "iTermBadgeLabel.h"
#import "iTermTextViewAccessibilityHelper.h"
#import "iTermFindCursorView.h"
#import "iTermFindOnPageHelper.h"
#import "iTermKeyboardHandler.h"
#import "iTermSelection.h"
#import "iTermSelectionScrollHelper.h"
#import "iTermTextPopoverViewController.h"

@protocol iTermCancelable;
@class iTermContentNavigationShortcut;
@class iTermIdempotentOperationJoiner;
@class iTermLocatedString;
@class iTermURLActionHelper;
@protocol Porthole;
@class PTYMouseHandler;
@protocol PTYTrackingChildWindow;

@interface PTYTextView () <
PTYNoteViewControllerDelegate,
iTermBadgeLabelDelegate,
iTermCursorSlideAnimatorDelegate,
iTermTextViewAccessibilityHelperDelegate,
iTermFindCursorViewDelegate,
iTermFindOnPageHelperDelegate,
iTermKeyboardHandlerDelegate,
iTermSelectionDelegate,
iTermSelectionScrollHelperDelegate,
NSDraggingSource,
NSFontChanging,
NSMenuItemValidation> {
    NSCursor *cursor_;
    PTYMouseHandler *_mouseHandler;
    iTermURLActionHelper *_urlActionHelper;
    iTermTextViewContextMenuHelper *_contextMenuHelper;
    iTermTextPopoverViewController* _indicatorMessagePopoverViewController;
    // Child windows that need to have their frames adjusted as you scroll.
    NSMutableArray<id<PTYTrackingChildWindow>> *_trackingChildWindows;
    CGFloat _lastVirtualOffset;
}

@property(nonatomic, strong) iTermSelection *selection;
// Installed only while this pane has a visible glyph hover panel.
@property(nonatomic, copy) void (^glyphHoverRefresh)(void);
@property(nonatomic, strong) iTermSemanticHistoryController *semanticHistoryController;
@property(nonatomic, strong) iTermFindCursorView *findCursorView;
@property(nonatomic, strong) NSWindow *findCursorWindow;  // For find-cursor animation
@property(nonatomic, strong) iTermQuickLookController *quickLookController;
@property(strong, readwrite) NSTouchBar *touchBar;
@property(nonatomic, readonly) BOOL hasUnderline;
@property(nonatomic, readonly) NSColor *defaultBackgroundColor;
@property(nonatomic, strong) id<iTermCancelable> lastUrlActionCanceler;
@property(nonatomic, readonly, strong) NSMutableArray<id<Porthole>> *portholes;
@property(nonatomic, strong) iTermIdempotentOperationJoiner *portholesNeedUpdatesJoiner;
@property(nonatomic) int lastPortholeWidth;  // in cells
// The IME composition's footprint at the previous -invalidateInputMethodEditorRect
// call, in PTYTextView coordinates and before the halo expansion. Used to detect
// shrinkage and cursor moves: if the new rect does not fully contain this one,
// the old composition could have left pixels outside the new footprint, so we
// fall back to a full redraw.
//
// Note: these coordinates shift as scrollback grows. That's harmless here:
// -updateDirtyRects: forces a full redraw whenever the grid scrolls, so any
// staleness is reconciled before the next IME invalidation runs. The only
// effect of a stale priorRect is that we may issue an unnecessary full redraw.
@property(nonatomic) NSRect lastInvalidatedIMERect;
@property(nonatomic, strong) NSMutableArray<iTermContentNavigationShortcut *> *contentNavigationShortcuts;

- (void)updateAlphaValue;
- (NSString *)selectedTextCappedAtSize:(int)maxBytes NS_SWIFT_NAME(selectionText(limit:));
- (BOOL)_haveShortSelection;
- (BOOL)haveReasonableSelection;
- (BOOL)withRelativeCoord:(VT100GridAbsCoord)coord
                    block:(void (^ NS_NOESCAPE)(VT100GridCoord coord))block;
- (BOOL)withRelativeCoordRange:(VT100GridAbsCoordRange)range
                         block:(void (^ NS_NOESCAPE)(VT100GridCoordRange))block;
- (NSRect)adjustedDocumentVisibleRect;
- (void)updateFileDropTargetsAtWindowPoint:(NSPoint)point visible:(BOOL)visible;

// exposed for tests
+ (NSArray<NSString *> *)accessibilityAnnouncementLinesForTrimmedLines:(NSArray<NSString *> *)trimmedLines
                                                     firstAbsoluteLine:(long long)firstAbsoluteLine
                                                       oldAbsoluteCursorY:(long long)oldAbsoluteCursorY
                                                     oldCursorLineString:(NSString *)oldCursorLineString;
- (void)setDrawingHelperIsRetina:(BOOL)isRetina;
- (void)copySelectionWithControlSequences:(iTermSelection *)selection;
- (void)copySelectionWithStyles:(iTermSelection *)selection;
- (void)copySelection:(iTermSelection *)selection;
- (void)scrollToCenterLine:(int)line;

- (BOOL)showCommandInfoForEvent:(NSEvent *)event;
- (BOOL)showCommandInfoForMark:(id<VT100ScreenMarkReading>)mark at:(NSPoint)locationInWindow;
- (IBAction)performFindPanelAction:(id)sender;
- (BOOL)mouseIsOverButtonInEvent:(NSEvent *)event;
- (BOOL)hasAnyAnnotations;
- (NSRange)visibleAbsoluteRange;
- (VT100GridAbsCoordRange)absCoordRangeForNSRange:(NSRange)range;
- (iTermTerminalButton *)buttonInPillContainerAtPoint:(NSPoint)point;
- (BOOL)updateSuppressedTopRightIndicatorsForMouseAt:(NSPoint)point overButton:(BOOL)overButton;
- (NSAttributedString *)inputCompositionText;
- (NSString *)accessibilityTrimmedStringForLineAtIndex:(int)lineIndex;
- (void)accessibilityClearPendingOutputState;
- (void)accessibilityPostSettleContentRefresh;
- (iTermRenegablePromise<NSAttributedString *> *)promisedAttributedStringForCommandAndOutputOfMark:(id<VT100ScreenMarkReading>)mark;
- (void)addViewForNote:(id<PTYAnnotationReading>)annotation focus:(BOOL)focus visible:(BOOL)visible;

// Creates a new drawing helper configured for offscreen rendering (screenshots, etc.).
// Interactive features (cursor, selection, marks) are disabled.
- (iTermTextDrawingHelper *)newDrawingHelperForOffscreenRendering;

// Converts a visual grid coordinate to the logical one the selection model
// uses. A no-op unless the line is bidi-reordered.
- (VT100GridCoord)logicalCoordForVisualCoord:(VT100GridCoord)visualCoord;

#pragma mark - Wave 23 Bridges

@property(nonatomic, readonly) iTermCursorSlideAnimator *cursorSlideAnimator;
@property(nonatomic, assign) NSRect previousCursorFrame;
@property(nonatomic, readonly) NSMutableData *marginColorWidthBuffer;
@property(nonatomic, readonly) NSMutableData *marginColorTwiceHeightBuffer;
@property(nonatomic, assign) BOOL haveVisibleBlockState;
@property(nonatomic, readonly) iTermSelection *oldSelectionState;
@property(nonatomic, assign) int lastAccessibilityCursorX;
@property(nonatomic, assign) long long lastAccessibilityAbsoluteCursorY;
@property(nonatomic, strong) iTermLocatedString *lastAccessibilityCursorLineLocatedString;
@property(nonatomic, assign) long long accessibilityPreviousRefreshAbsY;
@property(nonatomic, strong) NSNumber *accessibilityPendingOutputStartAbsY;
@property(nonatomic, copy) NSString *accessibilityPendingOutputCursorLineString;
- (NSRect)adjustedDocumentVisibleRectIncludingTopMargin:(BOOL)includeTopMargin;
- (BOOL)shouldSmoothSlideFrom:(NSRect)from to:(NSRect)to;
- (BOOL)smearGateIsOpen;
- (NSRange)visibleRelativeRange;
- (void)accessibilityAnnounceDeletedText:(NSString *)text;
- (void)accessibilityAnnounceNewOutputAfterSettle;
- (void)accessibilityUpdateUAZoomFocusForCurrentCursor;
- (NSString *)selectedTextInSelection:(iTermSelection *)selection;
- (id)contentInRange:(VT100GridCoordRange)theRange attributes:(BOOL)attributes timestamps:(BOOL)timestamps;
- (id)contentWithAttributes:(BOOL)attributes timestamps:(BOOL)timestamps;
- (NSView *)makeHighlightRowViewWithFrame:(NSRect)frame;
- (iTermHighlightedRow *)makeAndAddHighlightedRowWithAbsoluteLineNumber:(long long)absoluteLineNumber
                                                               success:(BOOL)success;
- (void)removeHighlightedRow:(iTermHighlightedRow *)row;
- (BOOL)confirmUploadOfFiles:(NSArray *)files toPath:(SCPPath *)path;
- (void)maybeUpload:(NSArray *)tuple;
- (void)printContent:(id)content;

#pragma mark - Wave 27 Bridges

@property(nonatomic, assign) CGFloat charWidthWithoutSpacingValue;
@property(nonatomic, assign) CGFloat charHeightWithoutSpacingValue;
@property(nonatomic, assign) CGFloat horizontalSpacingValue;
@property(nonatomic, assign) CGFloat verticalSpacingValue;
@property(nonatomic, assign) BOOL cursorVisibleFlag;
@property(nonatomic, assign) BOOL hasAccessibilitySelectedRangeFlag;
@property(nonatomic, assign) VT100GridAbsCoordRange accessibilitySelectedRangeValue;
@property(nonatomic, readonly) BOOL mouseHandlerWantsMovementEvents;
@property(nonatomic, readonly) BOOL hasTerminalButtonsFlag;
@property(nonatomic, readonly) BOOL liveSelectionRespectsSoftBoundariesFlag;
- (void)setBackingFontTable:(iTermFontTable *)fontTable;
- (void)setCharWidthValue:(CGFloat)value;
- (void)setLineHeightValue:(CGFloat)value;
- (CGFloat)characterWidthScaleValue;
- (NSRect)rectWithHalo:(NSRect)rect;
- (void)didUpdateFont;
- (void)updateMarkedTextAttributes;
- (void)scrollBy:(CGFloat)dy;
- (void)scrollLineToTop:(int)line;
- (void)cancelMomentumScroll;
- (NSRect)gridCoordFrameForCoord:(VT100GridCoord)coord NS_SWIFT_NAME(gridCoordFrame(for:));
- (iTermTextExtractor *)bidiExtractor;
- (int)accessibilityHelperLineNumberForAccessibilityLineNumber:(int)accessibilityLineNumber;
- (int)accessibilityHelperAccessibilityLineNumberForLineNumber:(int)lineNumber;
- (VT100GridCoordRange)accessibilityRangeOfCursor;
- (void)notifyAppDelegateUserDidInteractOnce;
- (BOOL)appDelegateToggleFullScreenHasCmdEnterShortcut;
- (void)clearInputCompositionState;
- (void)callSuperInsertText:(id)string;
- (NSString *)screenTextInNSRange:(NSRange)range;
- (NSRange)nsRangeForAbsCoordRange:(VT100GridAbsCoordRange)absRange;
- (NSRange)nsrangeOfCursor;
- (void)removeNote:(PTYNoteViewController *)note;
- (NSArray<NSString *> *)blockIDsOnLine:(int)line;
- (BOOL)copyTextInRange:(VT100GridCoordRange)range;
- (void)removePortholeSelections;
- (void)updatePortholeFrames;
- (void)beginFlashWithIdentifier:(NSString *)identifier;

#pragma mark - Wave 31 Bridges

@property(nonatomic, assign) BOOL ignoreMomentumScrollFlag;
@property(nonatomic, assign) BOOL inRefreshFlag;
@property(nonatomic, assign) BOOL needsUpdateSubviewFramesFlag;
@property(nonatomic, assign) NSTimeInterval timeOfLastBlinkValue;
@property(nonatomic, strong) id hoverBlockCopyButtonObject;
@property(nonatomic, strong) id hoverBlockFoldButtonObject;
@property(nonatomic, strong) id inputCompositionObject;
@property(nonatomic, strong) id fileDropOverlayObject;
@property(nonatomic, strong) NSTimer *singleClickTimerObject;
@property(nonatomic, readonly) iTermTextDrawingHelper *drawingHelperObject;
@property(nonatomic, readonly) iTermIndicatorsHelper *indicatorsHelperObject;
@property(nonatomic, readonly) iTermBadgeLabel *badgeLabelObject;
@property(nonatomic, readonly) iTermFindOnPageHelper *findOnPageHelperObject;
@property(nonatomic, readonly) iTermTextViewContextMenuHelper *contextMenuHelperObject;
@property(nonatomic, readonly) NSMutableArray<PTYNoteViewController *> *notesArray;
@property(nonatomic, readonly) double excessValue;
@property(nonatomic, readonly) int numberOfIMELinesValue;
- (NSDictionary *)markedTextAttributes;
- (CGFloat)verticalScrollAccumulatorDeltaForEvent:(NSEvent *)event increment:(CGFloat)increment;
- (CGFloat)horizontalScrollAccumulatorDeltaForEvent:(NSEvent *)event increment:(CGFloat)increment modern:(BOOL)modern;
- (void)openPathMarkAction:(id<iTermPathMarkReading>)pathMark;
- (void)invalidateInputMethodEditorRect;
- (NSString *)foldableBlockIDOnLine:(int)line;
- (NSString *)updateHoverButtonsForLine:(int)line changed:(out BOOL *)changedPtr;
- (void)copyBlock:(NSString *)block absLine:(long long)absLine screenCoordinate:(NSPoint)screenCoordinate;
- (void)updateButtonHover:(NSPoint)locationInWindow pressed:(BOOL)pressed;
- (NSDragOperation)dragOperationForSender:(id<NSDraggingInfo>)sender numberOfValidItems:(int *)numberOfValidItemsPtr;
- (NSPoint)locationInTextViewFromEvent:(NSEvent *)event;
- (NSPoint)pointForEvent:(NSEvent *)event;
- (NSRect)liveRect;
- (BOOL)moveSelectionEndpointToX:(int)x Y:(int)y locationInTextView:(NSPoint)locationInTextView;
- (void)placeCursorOnCurrentLineWithEvent:(NSEvent *)event verticalOk:(BOOL)verticalOk;
- (void)openContextMenuAtCoord:(VT100GridCoord)coord event:(NSEvent *)event;
- (void)setFileDropOverlayVisible:(BOOL)visible windowPoint:(NSPoint)point;
- (void)showIndicatorMessageAtEnclosingPoint:(NSPoint)point message:(NSString *)message;
- (VT100GridCoord)gridCoordForWindowPoint:(NSPoint)point;

#pragma mark - Wave 34 Bridges

@property(nonatomic, assign) BOOL haveTooltipsFlag;
- (NSRect)bottommostRectExcludingTopMargin:(BOOL)excludeTopMargin;
- (NSRect)visibleRectExcludingTopMargin:(BOOL)excludeTopMargin startingAtRow:(int)row;
- (NSRect)textDrawingHelperVisibleRectExcludingTopMargin;
- (NSColor *)defaultTextColor;
- (void)setMarkedTextAttributes:(NSDictionary *)attributes;
- (NSString *)stringForPortholeInRange:(VT100GridCoordRange)range;
- (void)updatePortholeColorsWithUseSelectedTextColor:(BOOL)useSelectedTextColor deferUpdate:(BOOL)deferUpdate;
- (void)updateScrollerForBackgroundColor;
- (void)recomputeBadgeLabel;
- (VT100MarginColor)desiredMarginColor;
- (BOOL)isNoteView:(NSView *)view;
- (void)assignSelfAsNoteDelegate:(PTYNoteViewController *)note;

@end

@interface PTYTextView (Wave23CategoryBridges)
- (BOOL)selectionIsBig:(iTermSelection *)selection;
- (void)asynchronouslyVendSelectedTextWithStyle:(iTermCopyTextStyle)style
                                   cappedAtSize:(int)maxBytes
                              minimumLineNumber:(int)minimumLineNumber
                                      selection:(iTermSelection *)selection;
- (NSAttributedString *)selectedAttributedTextWithPad:(BOOL)pad selection:(iTermSelection *)selection;
- (id)selectedTextWithStyle:(iTermCopyTextStyle)style
               cappedAtSize:(int)maxBytes
          minimumLineNumber:(int)minimumLineNumber
                 timestamps:(BOOL)timestamps
                  selection:(iTermSelection *)selection;
- (NSPoint)clickPoint:(NSEvent *)event allowRightMarginOverflow:(BOOL)allowRightMarginOverflow;
- (iTermPromise<NSString *> *)recordSelection:(iTermSelection *)selection;
@end
