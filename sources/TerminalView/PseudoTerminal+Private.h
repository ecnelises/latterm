//
//  PseudoTerminal+Private.h
//  iTerm2
//
//  Created by George Nachman on 2/20/17.
//
//

#import "PseudoTerminal.h"
#import "iTermToolWrapper.h"

@class iTermRootTerminalView;
@class iTermWindowShortcutLabelTitlebarAccessoryViewController;
@class iTermTitlebarAccessoryNanny;
@class iTermWindowInitialPositioner;
@class TerminalWindowBroadcast;

// Constants for saved window arrangement key names.
extern NSString *const TERMINAL_ARRANGEMENT_OLD_X_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_OLD_WIDTH;
extern NSString *const TERMINAL_ARRANGEMENT_OLD_HEIGHT;
extern NSString *const TERMINAL_ARRANGEMENT_X_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_Y_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_WIDTH;
extern NSString *const TERMINAL_ARRANGEMENT_HEIGHT;
extern NSString *const TERMINAL_ARRANGEMENT_EDGE_SPANNING_OFF;
extern NSString *const TERMINAL_ARRANGEMENT_TABS;
extern NSString *const TERMINAL_ARRANGEMENT_ARCHIVE;
extern NSString *const TERMINAL_ARRANGEMENT_FULLSCREEN;
extern NSString *const TERMINAL_ARRANGEMENT_LION_FULLSCREEN;
extern NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE;
extern NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE;
extern NSString *const TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE;
extern NSString *const TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX;
extern NSString *const TERMINAL_ARRANGEMENT_SCREEN_INDEX;
extern NSString *const TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_COLUMNS;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_ROWS;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_HEIGHT_PERCENTAGE;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_WIDTH_PERCENTAGE;
extern NSString *const TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW;
extern NSString *const TERMINAL_ARRANGEMENT_INITIAL_PROFILE;
extern NSString *const TERMINAL_GUID;
extern NSString *const TERMINAL_ARRANGEMENT_HAS_TOOLBELT;
extern NSString *const TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW;
extern NSString *const TERMINAL_ARRANGEMENT_USE_TRANSPARENCY;
extern NSString *const TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS;
extern NSString *const TERMINAL_ARRANGEMENT_TITLE_OVERRIDE;
extern NSString *const TERMINAL_ARRANGEMENT_TOOLBELT;
extern NSString *const TERMINAL_ARRANGEMENT_SCROLLER_WIDTH;
extern NSString *const TERMINAL_ARRANGEMENT_MINIATURIZED;
extern NSString *const TERMINAL_ARRANGEMENT_SIZE_LOCKED;
extern NSString *const TERMINAL_ARRANGEMENT_LAYOUT_LOCKED;

@interface PseudoTerminal() <iTermToolbeltWindowDelegate> {
    // Is this a full screen window?
    BOOL _fullScreen;

    // This is set while toggling full screen. It prevents windowDidResignMain
    // from trying to exit fullscreen mode in the midst of toggling it.
    BOOL togglingFullScreen_;

    // True while entering lion fullscreen (the animation is going on)
    BOOL togglingLionFullScreen_;

    // In 10.7 style full screen mode
    BOOL lionFullScreen_;

    BOOL exitingLionFullscreen_;

    NSInteger _fullScreenRetryCount;

    NSMutableArray<void (^)(BOOL)> *_toggleFullScreenModeCompletionBlocks;

    // Is there a pending delayed-perform of enterFullScreen:? Used to figure
    // out if it's safe to toggle Lion full screen since only one can go at a time.
    BOOL _haveDelayedEnterFullScreenMode;

    // In the process of zooming in Lion or later.
    BOOL zooming_;

    // When you enter full-screen mode the old frame size is saved here. When
    // full-screen mode is exited that frame is restored.
    NSRect oldFrame_;
    BOOL oldFrameSizeIsBogus_;  // If set, the size in oldFrame_ shouldn't be used.
    NSRect _forceFrame;
    NSTimeInterval _forceFrameUntil;
    NSArray *_screenConfigurationAtTimeOfForceFrame;

    BOOL _willClose;

    // DO NOT ACCESS DIRECTLY - USE ACCESSORS INSTEAD
    iTermWindowType _windowType;
    iTermPercentage _percentage;
    
    // DO NOT ACCESS DIRECTLY - USE ACCESSORS INSTEAD
    // Window type before entering fullscreen. Only relevant if in/entering fullscreen.
    iTermWindowType _savedWindowType;
    BOOL _updatingWindowType;  // updateWindowType is not reentrant

    iTermWindowShortcutLabelTitlebarAccessoryViewController *_shortcutAccessoryViewController;

    // When you enter fullscreen mode, the old use transparency setting is
    // saved, and then restored when you exit FS unless it was changed
    // by the user.
    BOOL oldUseTransparency_;
    BOOL restoreUseTransparency_;
    // Is the transparency setting respected?
    BOOL useTransparency_;

    BOOL _settingStyleMask;
    iTermTitlebarAccessoryNanny *_titlebarAccessoryNanny;
    iTermWindowInitialPositioner *_windowPositioner;

    // When YES, the window cannot be resized by the user.
    BOOL _sizeLocked;

    // When YES, the window’s layout is frozen: tabs and panes can’t be added,
    // closed, reordered, dragged, or moved between windows. Mutually exclusive
    // with _sizeLocked.
    BOOL _layoutLocked;
}

@property (nonatomic, retain) NSCustomTouchBarItem *tabsTouchBarItem;
@property(nonatomic, readonly) BOOL wellFormed;
@property(nonatomic, readwrite) BOOL isReplacingWindow;
@property(nonatomic, readonly, copy) NSString *swipeIdentifier;

// Called when entering fullscreen has finished.
// Used to make restoring fullscreen windows work on 10.11.
@property(nonatomic, copy) void (^didEnterLionFullscreen)(PseudoTerminal *);

// This is a reference to the window's content view, here for convenience because it has
// the right type.
@property (nonatomic, weak, readonly) iTermRootTerminalView *contentView;

- (void)returnTabBarToContentView;
- (void)updateForTransparency:(NSWindow<PTYWindow> *)window;
- (void)updateVariables;
- (NSSize)preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfiguration;
- (void)addShortcutAccessorViewControllerToTitleBarIfNeeded;
- (void)updateTabBarControlIsTitlebarAccessory;
- (NSSize)windowDecorationSize;
- (void)fitTabsToWindow;
- (void)refreshTerminal:(NSNotification *)notification;
- (void)updateUseTransparency;
- (BOOL)updateSessionScrollbars;
- (void)saveTmuxWindowOrigins;
- (void)updateUseMetalInAllTabs;
- (void)updateWindowMenu;
- (void)notifyTmuxOfWindowResize;
- (void)recordCurrentScreenMetrics;
@property(nonatomic, readonly) BOOL changingFullscreenLayout;
@property(nonatomic, readonly) BOOL hasLoanedTabBar;
- (void)refreshContentLayoutInNativeFullscreen:(BOOL)native NS_SWIFT_NAME(refreshContentLayout(inNativeFullscreen:));
- (BOOL)shouldRevealStandardWindowButtons;
- (void)hideStandardWindowButtonsAndTitlebarAccessories;
- (NSArray *)screenConfiguration;
- (void)safelySetSessionSize:(PTYSession*)aSession rows:(int)rows columns:(int)columns;
- (void)repositionWidgets;
- (NSColor *)minimalTabStyleBackgroundColor;
- (NSArray<TmuxController *> *)uniqueTmuxControllers;
- (BOOL)useSeparateStatusbarsPerPane;
@property(nonatomic, readonly) BOOL isLiveResizing;
@property(nonatomic, readonly) int windowNumberIndex;
- (void)lazyFitWindowToTabs;
- (void)setDimmingForSession:(PTYSession *)session;
- (void)fitWindowToTab:(PTYTab *)tab;
- (void)fitWindowToTabs;
- (void)fitFixedSizeTmuxWindowToTabs;
- (void)toggleToolbeltVisibilityWithSideEffects:(BOOL)sideEffects;
@property(nonatomic, readonly) BOOL isDeallocing;
@property(nonatomic, readonly) BOOL windowWasJustCreated;
@property(nonatomic, readonly) BOOL hasShortcutAccessoryViewController;
@property(nonatomic, readonly) NSTimeInterval windowAge;
@property(nonatomic, assign) NSTimeInterval timeOfLastResize;
- (NSString *)undecoratedWindowTitle;
- (NSString *)rootTerminalViewWindowSizeViewDetailString;
- (BOOL)tabBarShouldBeVisible;
- (iTermVariableScope *)windowGenericScope;
- (NSString *)currentTabTitleOverrideFormat;
- (void)fitWindowToIdealizedTabsPreservingHeight:(BOOL)preserveHeight;
@property(nonatomic, readonly) BOOL isExitingLionFullscreen;
@property(nonatomic, assign) BOOL rawUseTransparency;
- (void)clearRestoreUseTransparency;
@property(nonatomic, readonly) BOOL isWellFormed;
- (void)clearMiniaturizedSuppressMakeCurrentTerminal;
- (void)saveHotKeyWindowState;
@property(nonatomic, readonly) BOOL shouldCompensateForDisappearingTabBarAccessory;
- (void)updateSessionProgressBarVisibility;
- (void)updateToolbeltAppearance;
- (BOOL)loadArrangement:(NSDictionary *)arrangement
                  named:(NSString *)arrangementName
               sessions:(NSArray *)sessions
     partialAttachments:(NSDictionary *)partialAttachments
   largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider;
- (void)openPartialAttachmentsForArrangement:(NSDictionary *)arrangement
                                     timeout:(void (^)(NSArray *))timeout
                                  completion:(void (^)(NSDictionary *))completion;
- (BOOL)applyForceFrameIfNeeded;
- (BOOL)shouldPreserveMiniaturizedFrame;
- (BOOL)displayLayoutWindowChangedDisplay;
- (void)displayLayoutParametersChanged;
- (void)notifyViewsWindowDidMoveToScreen:(NSScreen *)screen;
- (BOOL)windowPositionerIsAnchoredToScreen;
- (void)clearWindowScreenAnchor;
- (void)chaseAnchoredScreenIfNeeded;
- (BOOL)enteringLionFullscreen;
- (BOOL)isSizeLocked;
- (BOOL)windowTypeSupportsSizeLock;
- (BOOL)terminalWindowShouldHaveTitlebarSeparator;
- (BOOL)rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar;
- (BOOL)tabBarShouldBeAccessory;
- (BOOL)anyPaneIsTransparent;
- (BOOL)scrollbarShouldBeVisible;
- (BOOL)currentSessionUsesLegacyScroller;
- (void)updateProxyIconVisibility;
- (void)setWindowBackgroundColor:(NSColor *)color;
- (BOOL)isLayoutLocked;
- (BOOL)isMetalCaptureEnabled;
- (double)windowPercentageWidth;
- (double)windowPercentageHeight;
- (TerminalWindowBroadcast *)windowInputBroadcast;
- (PTYTab *)tabForSession:(PTYSession *)session;
- (BOOL)validateTabColorMenuItem:(NSMenuItem *)item;
- (NSAppearance *)preferredTabContextMenuAppearance;

#pragma mark - Wave 22 Coordinator Bridges

@property(nonatomic, assign) BOOL wasDraggedFromAnotherWindow;
@property(nonatomic, readonly) BOOL windowNeedsInitialSize;
@property(nonatomic, assign) BOOL excursionPrevented;
@property(nonatomic, assign) NSInteger previousNumberOfTabs;
@property(nonatomic, assign) BOOL liveResizeState;
@property(nonatomic, assign) BOOL zoomingState;
@property(nonatomic, assign) BOOL windowDidResizeFlag;
@property(nonatomic, assign) double lastResizeTimestamp;
@property(nonatomic, assign) iTermPercentage windowPercentage;
@property(nonatomic, readonly) BOOL isTraditionalFullScreen;
@property(nonatomic, readonly) BOOL isTogglingFullScreen;
@property(nonatomic, readonly) BOOL isSuppressMakeCurrentTerminalNone;
- (int)screenIndexAtPoint:(NSPoint)point;
- (void)copySettingsFromTerminal:(PseudoTerminal *)other;
- (void)refreshInstantReplay;
- (void)restorePanesBeforeClosingTab:(PTYTab *)tab;
- (void)storeWindowStateInRestorableSession:(iTermRestorableSession *)restorableSession;
- (void)enableBlur:(double)radius;
- (void)disableBlur;
- (void)updateBackgroundImage;
- (void)updateTabBarStyle;
- (void)tabsDidReorder;
- (void)notifyTmuxOfTabChange;
- (BOOL)rootTerminalViewShouldLeaveEmptyAreaAtTop;
- (BOOL)fittingWindowToTabsWouldCauseExcursion;
- (void)showHiddenHotKeyWindowIfNeeded;
- (BOOL)showCloseWindow;
- (int)numRunningSessions;
- (BOOL)killOrHideTmuxWindowForController:(TmuxController *)controller;
- (BOOL)windowTitleIsVisible;
- (void)forceUpdateTitlebarSeparator;
- (void)resetTitleCoordinatorPreviousGridSize;
- (void)flushTmuxPostponedTabLayoutChangeIfNeeded;
- (NSRect)canonicalFrameForScreen:(NSScreen *)screen windowFrame:(NSRect)frame preserveSize:(BOOL)preserveSize;
- (NSRect)screenFrameForEdgeSpanningWindows:(NSScreen *)screen;

#pragma mark - Wave 26 Coordinator Bridges

@property(nonatomic, assign) BOOL closingFlag;
@property(nonatomic, assign) BOOL willCloseFlag;
@property(nonatomic, assign) BOOL hasBeenKeySinceActivationFlag;
@property(nonatomic, assign) BOOL windowNeedsInitialSizeFlag;
@property(nonatomic, readonly) BOOL isSettingStyleMask;
@property(nonatomic, readonly) iTermWindowType rawWindowType;
@property(nonatomic, readonly) NSInteger tabViewItemsBeingAddedCount;
@property(nonatomic, readonly) BOOL hasVisiblePopup;
@property(nonatomic, readonly) BOOL isOpeningPopupWindow;
@property(nonatomic, readonly) BOOL tabBarIsVisibleInTitleBarAccessory;
@property(nonatomic, readonly) BOOL divisionViewShouldBeVisible;
@property(nonatomic, readonly) BOOL shouldPlaceStatusBarOutsideTabview;
@property(nonatomic, readonly) CGFloat desiredTabBarHeight;
@property(nonatomic, readonly) NSRect traditionalFullScreenFrame;
@property(nonatomic, readonly) NSRect maxFrameRect;
@property(nonatomic, readonly) NSWindowStyleMask computedStyleMask;
@property(nonatomic, readonly) NSString *titleForWindowMenu;
@property(nonatomic, readonly) NSScrollerStyle scrollerStyleValue;
@property(nonatomic, readonly) iTermTitlebarAccessoryNanny *titlebarAccessoryNanny;
@property(nonatomic, readonly) iTermWindowShortcutLabelTitlebarAccessoryViewController *shortcutAccessoryViewController;

- (NSTitlebarAccessoryViewController *)titleBarAccessoryTabBarViewControllerIfNeeded;
- (NSTitlebarAccessoryViewController *)existingTitleBarAccessoryTabBarViewController;
- (void)clearTitleBarAccessoryTabBarViewController;
- (void)closeAllPopups;
- (void)closeInstantReplayIfVisible;
- (void)saveWindowPositionerState;
- (void)notifyHotKeyWindowWillCloseIfEmpty;
- (void)notifyHotKeyControllerOnBecomeKey;
- (BOOL)shouldUpdatePresentationForFullscreenBecomeKey;
- (void)autoHideHotKeyWindowsExcludingSiblingsIfNotKeyWindow:(NSWindow *)newKeyWindow;
- (void)autoHideHotKeyWindowsExcludingSiblingsIfNotMainWindow:(NSWindow *)newMainWindow;
- (void)notifyControllerWindowWillClose;
- (void)updateApplicationDelegateMenuItemsOnBecomeKey;
- (void)scheduleMakeCurrentSessionFirstResponderIfNoPreferred;
- (void)updateWindowNumberVisibilityForAccessory;
- (void)resetZoomIfNotLiveResizing;
- (void)updateWindowTypeIfNeeded;
- (void)safelySetStyleMaskValue:(NSWindowStyleMask)styleMask;
- (void)updateProxyIconForRefresh;
- (void)updateTouchBarForActiveSessionChange;
- (CGFloat)heightOfTabBarInRootTerminalView;
- (void)didFinishFullScreenTransitionFailed;
- (NSSize)sizeOfLargestTabWithExclusionRaw:(NSUInteger)exclusion;
- (BOOL)shouldShowPermanentFullScreenTabBar;
- (void)returnTabBarControlViewFromAccessory:(NSTitlebarAccessoryViewController *)viewController;

#pragma mark - Wave 30 Coordinator Bridges

@property(nonatomic, assign) BOOL restoringWindowFlag;
@property(nonatomic, assign) BOOL sizeLockedFlag;
@property(nonatomic, assign) BOOL layoutLockedFlag;
@property(nonatomic, assign) BOOL hideAfterOpeningFlag;
@property(nonatomic, assign) BOOL suppressMakeCurrentTerminalHotkey;
@property(nonatomic, assign) int spaceSettingValue;
@property(nonatomic, assign) NSInteger tabViewItemsBeingAddedCountMutable;
@property(nonatomic, readonly) BOOL titleBarShouldAppearTransparent;
@property(nonatomic, readonly) BOOL tabBarVisibleOnTopEvenWhenOnLoan;
@property(nonatomic, readonly) BOOL tabBarAlwaysVisible;
@property(nonatomic, readonly) int anchoredScreenNumberValue;
@property(nonatomic, readonly) int screenNumberFromFirstProfileValue;
@property(nonatomic, readonly) NSRect oldWindowFrame;
@property(nonatomic, readonly) CGFloat currentScrollbarWidth;
@property(nonatomic, readonly) BOOL isHotkeyWindowTypeNone;
@property(nonatomic, readonly) BOOL isWindowMaximizedValue;
@property(nonatomic, readonly) int windowDisplayNumber;

- (void)setAnchoredScreenNumberValue:(int)screenNumber;
- (void)constrainFrameAfterDeminiaturizationIfNeeded;
- (BOOL)sessionHasScreen:(PTYSession *)session;
- (void)closeAutocompleteIfVisible;
- (void)closeInstantReplayWithoutTerminating;
- (void)closeInstantReplayCoordinator;
- (void)willLoadArrangementInSizeHelper:(NSDictionary *)arrangement;
- (void)populateSizeHelperInArrangement:(id)encoder;
- (void)restoreToolbeltHidingResizesWindow:(BOOL)flag;
- (BOOL)hidingToolbeltShouldResizeWindowValue;
- (void)restoreArrangementFrame:(NSRect)rect windowType:(iTermWindowType)windowType arrangement:(NSDictionary *)arrangement;
- (void)restoreArrangementTabSelection:(NSDictionary *)arrangement;
- (void)restoreArrangementIdentityAndContents:(NSDictionary *)arrangement;
- (void)setArrangementProfileGUIDInEncoder:(id)encoder;
- (void)setArrangementInitialProfileInEncoder:(id)encoder;
- (void)createDuplicateOfTabInDestination:(PTYTab *)tab destination:(PseudoTerminal *)destination;
- (void)saveAffinitiesLaterForTab:(PTYTab *)tab;
- (void)updateTabBarControlStyleFromTheme;
- (void)fitWindowToTabsExcludingTmux:(BOOL)excludeTmux preservingHeight:(BOOL)preserveHeight NS_SWIFT_NAME(fitWindowToTabs(excludingTmux:preservingHeight:));
- (void)removeTab:(PTYTab *)tab;
- (void)setNeedsUpdateTabObjectCounts:(BOOL)needsUpdate;
- (NSEdgeInsets)tabBarInsets;
- (NSUInteger)indexForNewTab;
- (BOOL)broadcastInputToSession:(PTYSession *)session fromSessionWithGUID:(NSString *)guid;
- (BOOL)willShowTmuxWarningWhenClosingTab:(PTYTab *)tab;
- (BOOL)tabIsAttachedTmuxTabWithSessions:(PTYTab *)tab;
- (NSUInteger)numberOfTabsWithTmuxController:(TmuxController *)controller;
- (void)killOrHideTmuxTab:(PTYTab *)tab;
- (BOOL)restoreTabsFromArrangement:(NSDictionary *)arrangement
                             named:(NSString *)arrangementName
                          sessions:(NSArray<PTYSession *> *)sessions
                partialAttachments:(NSDictionary *)partialAttachments
              largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider;

#pragma mark - Wave 35 Coordinator Bridges

@property(nonatomic, assign) iTermPercentage windowPercentageValue;
@property(nonatomic, readonly) NSRect forceFrameValue;
@property(nonatomic, readonly) NSTimeInterval forceFrameUntilValue;
@property(nonatomic, readonly) BOOL forceFrameMatchesCurrentScreenConfiguration;
@property(nonatomic, readonly) BOOL togglingFullScreenFlag;
@property(nonatomic, readonly) BOOL togglingLionFullScreenFlag;
@property(nonatomic, readonly) BOOL tabBarShouldBeVisibleEvenWhenOnLoan;
- (BOOL)confirmCloseForSessions:(NSArray<PTYSession *> *)sessions identifier:(NSString *)identifier genericName:(NSString *)genericName;
- (void)handleFindCursorFlagsChangedWithModifierFlags:(NSUInteger)modifierFlags;
- (void)saveTabAsWindowArrangementForTab:(PTYTab *)tab;
- (NSDictionary *)newProfileBasedOnProfile:(NSDictionary *)originalBookmark;
- (BOOL)confirmCloseTab:(PTYTab *)tab suppressConfirmation:(BOOL)suppressConfirmation;
- (void)reallyDisableBlurIfNeeded;
- (NSRect)frameFittingWindowToTabSize:(NSSize)tabSize preferredHeight:(NSNumber *)preferredHeight;
- (void)makeCurrentSessionFirstResponder;
- (void)openEditTabTitleWindow;

#pragma mark - Wave 36 Coordinator Bridges

- (void)refreshNamedMarks;
- (void)showHideInstantReplay;
- (void)fitNonTmuxTabsToWindow;
- (void)notifyScreenAndMoveCoordinatorWindowDidChangeScreen;
- (NSString *)screenConfigurationAtTimeOfForceFrameDescription;

@end

