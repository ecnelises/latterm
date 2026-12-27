#import "PseudoTerminal+Private.h"
#import "PseudoTerminal+TouchBar.h"
#import "PseudoTerminal+WindowStyle.h"
#import "PseudoTerminal.h"

#import "ColorsMenuItemView.h"
#import "FakeWindow.h"
#import "FutureMethods.h"
#import "ITAddressBookMgr.h"
#import "NSAlert+iTerm.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDate+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSResponder+iTerm.h"
#import "NSScreen+iTerm.h"
#import "NSScroller+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+RecursiveDescription.h"
#import "NSView+iTerm.h"
#import "NSWindow+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PSMCachedTitle.h"
#import "PSMDarkTabStyle.h"
#import "PSMMinimalTabStyle.h"
#import "PSMTabStyle.h"
#import "PSMYosemiteTabStyle.h"
#import "PTYScrollView.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PTYTabView.h"
#import "PTYTask.h"
#import "PTYTextView+ARC.h"
#import "PTYTextView.h"
#import "PTYWindow.h"
#import "PasteboardHistory.h"
#import "PopupModel.h"
#import "PopupWindow.h"
#import "PreferencePanel.h"
#import "SessionView.h"
#import "TmuxControllerRegistry.h"
#import "TmuxDashboardController.h"
#import "TmuxLayoutParser.h"
#import "ToolJobs.h"
#import "VT100RemoteHost.h"
#import "VT100Screen.h"
#import "VT100ScreenMutableState.h"
#import "VT100ScreenMutableState+Resizing.h"
#import "VT100Terminal.h"
#import "iTerm.h"
#import "iTermAdjustFontSizeHelper.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermBuiltInFunctions.h"
#import "iTermColorPresets.h"
#import "iTermController.h"
#import "iTermEncoderAdapter.h"
#import "iTermFindCursorView.h"
#import "iTermFindDriver.h"
#import "iTermFindPasteboard.h"
#import "iTermFontPanel.h"
#import "iTermFunctionCallTextFieldDelegate.h"
#import "iTermGraphEncoder.h"
#import "iTermHotKeyController.h"
#import "iTermHotKeyMigrationHelper.h"
#import "iTermImageView.h"
#import "iTermKeyMappings.h"
#import "iTermMenuBarObserver.h"
#import "iTermMetalDriver.h"
#import "iTermNotificationCenter.h"
#import "iTermNotificationController.h"
#import "iTermObject.h"
#import "iTermOpenQuicklyWindow.h"
#import "iTermPreferences.h"
#import "iTermProfilePreferences.h"
#import "iTermProfilesWindowController.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermRestorableStateController.h"
#import "iTermRootTerminalView.h"
#import "iTermScriptFunctionCall.h"
#import "iTermSecureKeyboardEntryController.h"
#import "iTermSelection.h"
#import "iTermSessionLauncher.h"
#import "iTermSessionTitleBuiltInFunction.h"
#import "iTermSquash.h"
#import "iTermSwiftyString.h"
#import "iTermSwiftyStringGraph.h"
#import "iTermTabBarAccessoryViewController.h"
#import "iTermTabBarControlView.h"
#import "iTermTheme.h"
#import "iTermToolSnippets.h"
#import "iTermToolbeltView.h"
#import "iTermTouchBarButton.h"
#import "iTermUserDefaults.h"
#import "iTermVariableReference.h"
#import "iTermVariableScope+Global.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope+Tab.h"
#import "iTermVariableScope+Window.h"
#import "iTermVariableScope.h"
#import "iTermWarning.h"
#import "iTermWindowHacks.h"
#import "iTermWindowOcclusionChangeMonitor.h"
#import "iTermWindowShortcutLabelTitlebarAccessoryViewController.h"
#include "iTermFileDescriptorClient.h"
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>

#import "iTerm2SharedARC-Swift.h"

@class QLPreviewPanel;

NSString *const iTermBroadcastDomainsDidChangeNotification = @"iTermBroadcastDomainsDidChangeNotification";
NSString *const kCurrentSessionDidChange = @"kCurrentSessionDidChange";
NSString *const kTerminalWindowControllerWasCreatedNotification = @"kTerminalWindowControllerWasCreatedNotification";
NSString *const iTermDidDecodeWindowRestorableStateNotification = @"iTermDidDecodeWindowRestorableStateNotification";
NSString *const iTermTabDidChangePositionInWindowNotification = @"iTermTabDidChangePositionInWindowNotification";
NSString *const iTermSelectedTabDidChange = @"iTermSelectedTabDidChange";
NSString *const iTermWindowDidCloseNotification = @"iTermWindowDidClose";
NSString *const iTermTabDidCloseNotification = @"iTermTabDidClose";
NSString *const iTermDidCreateTerminalWindowNotification = @"iTermDidCreateTerminalWindowNotification";

#define PtyLog DLog

// Constants for saved window arrangement key names.
NSString *const TERMINAL_ARRANGEMENT_OLD_X_ORIGIN = @"Old X Origin";
NSString *const TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN = @"Old Y Origin";
NSString *const TERMINAL_ARRANGEMENT_OLD_WIDTH = @"Old Width";
NSString *const TERMINAL_ARRANGEMENT_OLD_HEIGHT = @"Old Height";
NSString *const TERMINAL_ARRANGEMENT_X_ORIGIN = @"X Origin";
NSString *const TERMINAL_ARRANGEMENT_Y_ORIGIN = @"Y Origin";
NSString *const TERMINAL_ARRANGEMENT_WIDTH = @"Width";
NSString *const TERMINAL_ARRANGEMENT_HEIGHT = @"Height";
NSString *const TERMINAL_ARRANGEMENT_EDGE_SPANNING_OFF = @"Edge Spanning Off";  // Deprecated. Included in window type now.
NSString *const TERMINAL_ARRANGEMENT_TABS = @"Tabs";
NSString *const TERMINAL_ARRANGEMENT_FULLSCREEN = @"Fullscreen";
NSString *const TERMINAL_ARRANGEMENT_LION_FULLSCREEN = @"LionFullscreen";
NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE = @"Window Type";
NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE = @"Window Type Percentage";
NSString *const TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE = @"Saved Window Type";  // Only relevant for fullscreen
NSString *const TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX = @"Selected Tab Index";
NSString *const TERMINAL_ARRANGEMENT_SCREEN_INDEX = @"Screen";
NSString *const TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING = @"Hide After Opening";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_COLUMNS = @"Desired Columns";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_ROWS = @"Desired Rows";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_HEIGHT_PERCENTAGE = @"Desired Screen Height Percentage";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_WIDTH_PERCENTAGE = @"Desired Screen Width Percentage";
NSString *const TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW = @"Is Hotkey Window";
NSString *const TERMINAL_ARRANGEMENT_INITIAL_PROFILE = @"Initial Profile";  // Optional
NSString *const TERMINAL_GUID = @"TerminalGuid";
NSString *const TERMINAL_ARRANGEMENT_HAS_TOOLBELT = @"Has Toolbelt";
NSString *const TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW = @"Hiding Toolbelt Should Resize Window";
NSString *const TERMINAL_ARRANGEMENT_USE_TRANSPARENCY = @"Use Transparency";
NSString *const TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS = @"Toolbelt Proportions";
NSString *const TERMINAL_ARRANGEMENT_TITLE_OVERRIDE = @"Title Override";
NSString *const TERMINAL_ARRANGEMENT_TOOLBELT = @"Toolbelt";
NSString *const TERMINAL_ARRANGEMENT_ARCHIVE = @"Archive";

// This is used to adjust the window's size to preserve rows x cols when the scroller style changes.
// If the window was maximized to the screen's visible frame, it will be unset to disable this behavior.
NSString *const TERMINAL_ARRANGEMENT_SCROLLER_WIDTH = @"Scroller Width";

// Only present in arrangements created by the window restoration system, not (for example) saved arrangements in the UI.
// Boolean NSNumber.
NSString *const TERMINAL_ARRANGEMENT_MINIATURIZED = @"miniaturized";
NSString *const TERMINAL_ARRANGEMENT_SIZE_LOCKED = @"Size Locked";
NSString *const TERMINAL_ARRANGEMENT_LAYOUT_LOCKED = @"Layout Locked";

typedef NS_OPTIONS(NSUInteger, iTermSuppressMakeCurrentTerminal) {
    // Allow adding a tab to make this window current, revealing it.
    iTermSuppressMakeCurrentTerminalNone = 0,

    // This is a hotkey window and restoration should not reveal it.
    iTermSuppressMakeCurrentTerminalHotkey = 1 << 0,

    // This window is being restored miniaturized and restoration should not reveal it.
    iTermSuppressMakeCurrentTerminalMiniaturized = 1 << 1
};

@interface PseudoTerminal () <
    iTermGraphCodable,
    iTermObject,
    iTermRestorableWindowController,
    iTermTabBarControlViewDelegate,
    iTermUniquelyIdentifiable,
    iTermWindowInitialPositionerDelegate,
    PTYTabDelegate,
    iTermRootTerminalViewDelegate,
    NSFontChanging,
    NSMenuItemValidation,
    PSMMinimalTabStyleDelegate>

@property(nonatomic, assign) BOOL windowInitialized;

@property(nonatomic, readonly) iTermVariables *variables;
@property(nonatomic, readonly) iTermSwiftyString *windowTitleOverrideSwiftyString;
@end

@implementation PseudoTerminal {
    ////////////////////////////////////////////////////////////////////////////
    TerminalInstantReplay *_instantReplay;

    // This is either 0 or 1. If 1, then a tab item is in the process of being
    // added and the tabBarControl will be shown if it is added successfully
    // if it's not currently shown.
    int tabViewItemsBeingAdded;

    ////////////////////////////////////////////////////////////////////////////
    // Miscellaneous

    TerminalWindowBorderAndChromeCoordinator *_borderAndChromeCoordinator;
    TerminalWindowMenuValidationCoordinator *_menuValidationCoordinator;
    TerminalWindowTabContextMenuCoordinator *_tabContextMenuCoordinator;

    // This prevents recursive resizing.
    BOOL _resizeInProgressFlag;

    TerminalWindowPopupAndGestureCoordinator *_popupAndGestureCoordinator;

    // Window number, used for keyboard shortcut to select a window.
    // This value is 0-based while the UI is 1-based.
    int number_;

    // True if this window was created by dragging a tab from another window.
    // Affects how its size is set when the number of tabview items changes.
    BOOL wasDraggedFromAnotherWindow_;

    // Time since 1970 of last window resize
    double lastResizeTime_;

    TerminalWindowBroadcast *_inputBroadcast;

    TerminalCoprocessSheet *_coprocessSheet;

    TerminalWindowRestorationCoordinator *_restorationCoordinator;

    TerminalWindowTmuxCoordinator *_tmuxCoordinator;

    BOOL liveResize_;

    // Recalls if this was a hide-after-opening window.
    BOOL hideAfterOpening_;

    TerminalWindowToolbeltCoordinator *_toolbeltCoordinator;

    iTermTabBarAccessoryViewController *_titleBarAccessoryTabBarViewController;

    // Number of tabs since last change.
    NSInteger _previousNumberOfTabs;

    TerminalWindowScreenAndMoveCoordinator *_screenAndMoveCoordinator;

    TerminalPasswordSheet *_passwordSheet;

    BOOL _windowWasJustCreated;

    iTermSessionFactory *_sessionFactory;

    TerminalWindowTitleCoordinator *_titleCoordinator;

    BOOL _windowNeedsInitialSize;

    iTermVariables *_userVariables;

    TerminalWindowAppearanceCoordinator *_appearanceCoordinator;
    BOOL _windowDidResize;
    iTermSuppressMakeCurrentTerminal _suppressMakeCurrentTerminal;
    BOOL _deallocing;
    TerminalWindowTabChromeCoordinator *_tabChromeCoordinator;
    TerminalWindowSwipeCoordinator *_swipeCoordinator;

    TerminalWindowDisplayLayout *_displayLayout;

    NSTimeInterval _creationTime;

    TerminalWindowRightExtraCoordinator *_rightExtraCoordinator;
    BOOL _excursionPrevented;

}

@synthesize scope = _scope;
@synthesize variables = _variables;
@synthesize windowTitleOverrideSwiftyString = _windowTitleOverrideSwiftyString;
@synthesize tabViewItemForColorPicker = _tabViewItemForColorPicker;

+ (void)registerSessionsInArrangement:(NSDictionary *)arrangement {
    [TerminalWindowRestorationCoordinator registerSessionsInArrangement:arrangement];
}

+ (Profile *)expurgatedInitialProfile:(Profile *)profile {
    return [TerminalWindowRestorationCoordinator expurgatedInitialProfile:profile];
}

- (instancetype)initWithWindow:(NSWindow *)window {
    self = [super initWithWindow:window];
    if (self) {
        _automaticallySelectNewTabs = YES;
        _automaticallyOrderFrontNewTabs = YES;
        _instantReplay = [[TerminalInstantReplay alloc] initWithTerminal:self];
        _displayLayout = [[TerminalWindowDisplayLayout alloc] initWithTerminal:self];
        _passwordSheet = [[TerminalPasswordSheet alloc] initWithTerminal:self];
        _coprocessSheet = [[TerminalCoprocessSheet alloc] initWithTerminal:self];
        _swipeCoordinator = [[TerminalWindowSwipeCoordinator alloc] initWithTerminal:self];
        _toolbeltCoordinator = [[TerminalWindowToolbeltCoordinator alloc] initWithTerminal:self];
        _tmuxCoordinator = [[TerminalWindowTmuxCoordinator alloc] initWithTerminal:self];
        _titleCoordinator = [[TerminalWindowTitleCoordinator alloc] initWithTerminal:self];
        _rightExtraCoordinator = [[TerminalWindowRightExtraCoordinator alloc] initWithTerminal:self];
        _appearanceCoordinator = [[TerminalWindowAppearanceCoordinator alloc] initWithTerminal:self];
        _popupAndGestureCoordinator = [[TerminalWindowPopupAndGestureCoordinator alloc] initWithTerminal:self];
        _restorationCoordinator = [[TerminalWindowRestorationCoordinator alloc] initWithTerminal:self];
        _tabChromeCoordinator = [[TerminalWindowTabChromeCoordinator alloc] initWithTerminal:self];
        _screenAndMoveCoordinator = [[TerminalWindowScreenAndMoveCoordinator alloc] initWithTerminal:self];
        _borderAndChromeCoordinator = [[TerminalWindowBorderAndChromeCoordinator alloc] initWithTerminal:self];
        _menuValidationCoordinator = [[TerminalWindowMenuValidationCoordinator alloc] initWithTerminal:self];
        _tabContextMenuCoordinator = [[TerminalWindowTabContextMenuCoordinator alloc] initWithTerminal:self];
    }
    return self;
}

- (instancetype)initWithSmartLayout:(BOOL)smartLayout
                         windowType:(iTermWindowType)windowType
                    savedWindowType:(iTermWindowType)savedWindowType
                         percentage:(iTermPercentage)percentage
                             screen:(int)screenNumber
                            profile:(Profile *)profile {
    return [self initWithSmartLayout:smartLayout
                          windowType:windowType
                     savedWindowType:savedWindowType
                          percentage:percentage
                              screen:screenNumber
                    hotkeyWindowType:iTermHotkeyWindowTypeNone
                             profile:profile];
}

- (instancetype)initWithSmartLayout:(BOOL)smartLayout
                         windowType:(iTermWindowType)windowType
                    savedWindowType:(iTermWindowType)savedWindowType
                         percentage:(iTermPercentage)percentage
                             screen:(int)screenNumber
                   hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                            profile:(Profile *)profile {
    self = [self initWithWindow:nil];
    ITAssertWithMessage(self, @"initWithWindow returned nil");
    if (self) {
        [self finishInitializationWithSmartLayout:smartLayout
                                       windowType:windowType
                                  savedWindowType:savedWindowType
                                       percentage:percentage
                                           screen:screenNumber
                                 hotkeyWindowType:hotkeyWindowType
                                          profile:profile];
    }
    return self;
}

+ (int)screenNumberForPreferredScreenNumber:(int)screenNumber
                                 windowType:(iTermWindowType)windowType
                              defaultScreen:(NSScreen *)defaultScreen {
    return [self screenNumberForPreferredScreenNumberImpl:screenNumber
                                               windowType:windowType
                                            defaultScreen:defaultScreen];
}

- (NSScreen *)anchorToScreenNumber:(int)screenNumber {
    return [self anchorToScreenNumberImpl:screenNumber];
}

- (void)finishInitializationWithSmartLayout:(BOOL)smartLayout
                                 windowType:(iTermWindowType)unsafeWindowType
                            savedWindowType:(iTermWindowType)unsafeSavedWindowType
                                 percentage:(iTermPercentage)percentage
                                     screen:(int)screenNumber
                           hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                                    profile:(Profile *)profile {
    _initialProfile = [PseudoTerminal expurgatedInitialProfile:profile];
    const BOOL disableAutoFrame = [_initialProfile[KEY_DISABLE_AUTO_FRAME] boolValue];
    _windowPositioner = [[iTermWindowInitialPositioner alloc] initWithScreenNumberFromFirstProfile:screenNumber
                                                                                  disableAutoFrame:disableAutoFrame
                                                                                       profileGUID:profile[KEY_GUID]
                                                                                          delegate:self];
    _titlebarAccessoryNanny = [[iTermTitlebarAccessoryNanny alloc] init];
    _titlebarAccessoryNanny.windowController = self;
    _titlebarAccessoryNanny.defaultHeight = [self desiredTabBarHeight];
    _automaticallySelectNewTabs = YES;
    _automaticallyOrderFrontNewTabs = YES;
    _creationTime = [NSDate it_timeSinceBoot];
    const iTermWindowType windowType = iTermThemedWindowType(unsafeWindowType);
    iTermWindowType savedWindowType = iTermThemedWindowType(unsafeSavedWindowType);
    RLog(@"-[%p finishInitializationWithSmartLayout:%@ windowType:%d screen:%d hotkeyWindowType:%@ ",
         self,
         smartLayout ? @"YES" : @"NO",
         windowType,
         screenNumber,
         @(hotkeyWindowType));

    _variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextWindow
                                                   owner:self];
    _variables.primaryKey = iTermVariableKeyWindowID;
    _scope = [iTermVariableScope newWindowScopeWithVariables:self.variables
                                                tabVariables:[[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                                                               owner:self]];
    _userVariables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                       owner:self];
    _userVariables.isUserWritable = YES;
    [_scope setValue:_userVariables forVariableNamed:@"user"];
    _toggleFullScreenModeCompletionBlocks = [[NSMutableArray alloc] init];
    _windowWasJustCreated = YES;
    _appearanceCoordinator.deferSetAppearance = YES;
    _sizeLocked = [iTermProfilePreferences boolForKey:KEY_LOCK_WINDOW_SIZE_AUTOMATICALLY inProfile:profile];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf disableDeferSetAppearance];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (strongSelf != nil) {
            strongSelf->_windowWasJustCreated = NO;
        }
    });

    NSScreen *defaultScreen = [NSScreen mainScreen] ?: [[NSScreen screens] firstObject];
    screenNumber = [PseudoTerminal screenNumberForPreferredScreenNumber:screenNumber
                                                             windowType:windowType
                                                          defaultScreen:defaultScreen];
    percentage = [WindowArrangementGeometry sanitized:percentage];
    _percentage = percentage;
    if (windowType == WINDOW_TYPE_NORMAL) {
        // If you create a window with a minimize button and the menu bar is hidden then the
        // minimize button is disabled. Currently the only window type with a miniaturize button
        // is NORMAL.
        [[iTermPresentationController sharedInstance] forceShowMenuBarAndDock];
    }
    self.windowType = windowType;
    _inputBroadcast = [[TerminalWindowBroadcast alloc] initWithTerminal:self];

    NSScreen *screen = [self anchorToScreenNumber:screenNumber];

    _windowSizeHelper = [[iTermTerminalWindowSizeHelper alloc] init];
    const NSRect defaultFrame = [NSWindow frameRectForContentRect:NSMakeRect(131, 73, 400, 400)
                                                        styleMask:(NSWindowStyleMaskTitled |
                                                                   NSWindowStyleMaskClosable |
                                                                   NSWindowStyleMaskMiniaturizable |
                                                                   NSWindowStyleMaskResizable)];
    NSScreen *baseScreen = [[NSScreen screens] firstObject] ?: defaultScreen;
    TerminalWindowInitialFrameResolution *resolution =
        [TerminalWindowScreenAndMoveCoordinator resolveInitialFrameForWindowType:windowType
                                                                    defaultFrame:defaultFrame
                                                  visibleFrameIgnoringHiddenDock:[screen visibleFrameIgnoringHiddenDock]
                                                      traditionalFullScreenFrame:[self traditionalFullScreenFrameForScreen:screen]
                                                              isAnchoredToScreen:_windowPositioner.isAnchoredToScreen
                                                                baseVisibleFrame:[baseScreen visibleFrame]
                                                         destinationVisibleFrame:[screen visibleFrame]];
    if (resolution.unknownWindowType) {
        PtyLog(@"Unknown window type: %d", (int)windowType);
        NSLog(@"Unknown window type: %d", (int)windowType);
    }
    if (resolution.setOldFrameToDefault) {
        oldFrame_ = defaultFrame;
    }
    if (resolution.oldFrameSizeIsBogus) {
        // The default frame size is arbitrary. By setting this flag, we'll use the
        // window size necessary to hold the current session's rows/columns setting
        // when exiting fullscreen.
        oldFrameSizeIsBogus_ = YES;
    }
    const NSRect initialFrame = resolution.initialFrame;
    _windowPositioner.preferredOrigin = initialFrame.origin;

    const iTermWindowType sanitizedSavedWindowType =
        [TerminalWindowScreenAndMoveCoordinator sanitizedSavedWindowTypeForSavedWindowType:savedWindowType
                                                                               windowType:windowType
                                                                        defaultWindowType:iTermWindowDefaultType()];
    if (sanitizedSavedWindowType != savedWindowType) {
        savedWindowType = sanitizedSavedWindowType;
        PtyLog(@"Downgraded saved window type from fullscreen to %@", @(savedWindowType));
    }
    PtyLog(@"finishInitializationWithSmartLayout - initWithContentRect");
    // create the window programmatically with appropriate style mask
    NSUInteger styleMask;
    if (windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        // We want to set the style mask to the window's non-fullscreen appearance so we're prepared
        // to exit fullscreen with the right style.
        styleMask = [PseudoTerminal styleMaskForWindowType:savedWindowType
                                           savedWindowType:savedWindowType
                                          hotkeyWindowType:hotkeyWindowType];
    } else {
        styleMask = [PseudoTerminal styleMaskForWindowType:windowType
                                           savedWindowType:savedWindowType
                                          hotkeyWindowType:hotkeyWindowType];
    }
    RLog(@"Initialize saved window type to %@", @(savedWindowType));
    _savedWindowType = savedWindowType;

    RLog(@"initWithContentRect:%@ styleMask:%d", [NSValue valueWithRect:initialFrame], (int)styleMask);
    // This is necessary to do here because the collection behavior is computed in setWindowWithWindowType,
    // and the window may become full screen thereafter. That's no good for a hotkey window.to
    _hotkeyWindowType = hotkeyWindowType;
    [self setWindowWithWindowType:windowType
                  savedWindowType:savedWindowType
           windowTypeForStyleMask:(windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) ? windowType : savedWindowType
                 hotkeyWindowType:hotkeyWindowType
                     initialFrame:initialFrame];
    _screenAndMoveCoordinator.backingScaleFactor = self.window.backingScaleFactor;
    _fullScreen = (windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN);
    iTermRootTerminalView *rootView =
        [[iTermRootTerminalView alloc] initWithFrame:[self.window.contentView frame]
                                                color:[NSColor windowBackgroundColor]
                                       tabBarDelegate:self
                                             delegate:self];
    self.window.contentView = rootView;
    _contentView = rootView;
    if (hotkeyWindowType == iTermHotkeyWindowTypeNone) {
        self.window.alphaValue = 1;
    } else {
        self.window.alphaValue = 0;
    }
    self.window.opaque = NO;

    _borderAndChromeCoordinator.normalBackgroundColor = [_contentView color];

    _resizeInProgressFlag = NO;

    // hidingToolbeltShouldResizeWindow_ can only be set to the right value after the window's frame
    // has been established. The window is always fiddled with (e.g., adding tabs) after this call
    // returns, so we'll do it on the next spin of the runloop.
    [self performSelector:@selector(finishToolbeltInitialization) withObject:nil afterDelay:0];

    if (!smartLayout || windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
        PtyLog(@"no smart layout or is full screen, so set layout done");
        [self.ptyWindow setLayoutDone];
    }

    [self updateTabBarStyle];
    self.window.delegate = self;

    [self registerWindowNotificationsImplWithToolbeltShouldHide:kToolbeltShouldHide
                                       windowOcclusionDidChange:iTermWindowOcclusionDidChange
                                                  tabDragDidEnd:PSMTabDragDidEndNotification
                                                tabDragDidBegin:PSMTabDragDidBeginNotification];
    PtyLog(@"set window inited");
    self.windowInitialized = YES;
    useTransparency_ = [iTermProfilePreferences boolForKey:KEY_INITIAL_USE_TRANSPARENCY inProfile:profile];
    number_ = [[iTermController sharedInstance] allocateWindowNumber];
    [_scope setValue:@(number_ + 1) forVariableNamed:iTermVariableKeyWindowNumber];

    // Update the collection behavior.
    self.hotkeyWindowType = hotkeyWindowType;

    _wellFormed = YES;
    [[self window] setRestorable:YES];
    [[self window] setRestorationClass:[PseudoTerminalRestorer class]];
    self.terminalGuid = [NSString stringWithFormat:@"pty-%@", [NSString uuid]];

    if ([iTermAdvancedSettingsModel useShortcutAccessoryViewController]) {
        _shortcutAccessoryViewController =
            [[iTermWindowShortcutLabelTitlebarAccessoryViewController alloc] init];
    }
    [self addShortcutAccessorViewControllerToTitleBarIfNeeded];
    _shortcutAccessoryViewController.ordinal = number_ + 1;
    _shortcutAccessoryViewController.titlebarStyle = [iTermWindowShortcutLabelTitlebarAccessoryViewController titlebarStyleForWindowType:self.windowType];

    RLog(@"Creating window with profile:%@", profile);
    DLog(@"%@\n%@", self, [NSThread callStackSymbols]);
    if ([iTermProfilePreferences boolForKey:KEY_USE_CUSTOM_WINDOW_TITLE inProfile:profile]) {
        NSString *override = [iTermProfilePreferences stringForKey:KEY_CUSTOM_WINDOW_TITLE inProfile:profile];
        [self.scope setValue:override.length ? override : @" " forVariableNamed:iTermVariableKeyWindowTitleOverrideFormat];
    }

    [[NSNotificationCenter defaultCenter] postNotificationName:kTerminalWindowControllerWasCreatedNotification object:self];

    _windowTitleOverrideSwiftyString =
        [[iTermSwiftyString alloc] initWithScope:self.scope
                                      sourcePath:iTermVariableKeyWindowTitleOverrideFormat
                                 destinationPath:iTermVariableKeyWindowTitleOverride
                              sideEffectsAllowed:NO];
    _windowTitleOverrideSwiftyString.observer = ^NSString *(NSString * _Nonnull newValue, NSError *error) {
        if (error) {
            return [NSString stringWithFormat:@"🐞 %@", error.localizedDescription];
        }
        [weakSelf setWindowTitle];
        return newValue;
    };
    [self updateVariables];
    _windowNeedsInitialSize = YES;
    RLog(@"Done initializing PseudoTerminal %@", self);
}

- (void)updateVariables {
    [self updateVariablesImpl];
}

- (void)setTerminalGuid:(NSString *)terminalGuid {
    assert(_scope);
    _scope.windowID = terminalGuid;
}

- (NSString *)terminalGuid {
    return _scope.windowID;
}

- (BOOL)isHotKeyWindow {
    return self.hotkeyWindowType != iTermHotkeyWindowTypeNone;
}

- (BOOL)isFloatingHotKeyWindow {
    return self.isHotKeyWindow && [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] floats];
}

- (NSWindowCollectionBehavior)desiredWindowCollectionBehavior {
    BOOL isHotKeyWindowOpen = NO;
    if (_hotkeyWindowType != iTermHotkeyWindowTypeNone) {
        iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
        isHotKeyWindowOpen = profileHotKey.isHotKeyWindowOpen;
    }
    return [TerminalWindowScreenAndMoveCoordinator
            desiredWindowCollectionBehaviorWithCurrent:self.window.collectionBehavior
                                            windowType:self.windowType
                                          spaceSetting:_spaceSetting
                                      hotkeyWindowType:_hotkeyWindowType
                      hotkeyWindowsExcludedFromCycling:[iTermAdvancedSettingsModel hotkeyWindowsExcludedFromCycling]
                                    isHotKeyWindowOpen:isHotKeyWindowOpen];
}

- (void)setHotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType {
    _hotkeyWindowType = hotkeyWindowType;
    self.window.collectionBehavior = self.desiredWindowCollectionBehavior;
    [_scope setValue:@(hotkeyWindowType != iTermHotkeyWindowTypeNone)
    forVariableNamed:iTermVariableKeyWindowIsHotkeyWindow];
}

- (void)finishToolbeltInitialization {
    [_toolbeltCoordinator finishToolbeltInitialization];
}

ITERM_WEAKLY_REFERENCEABLE

- (void)dealloc {
    _deallocing = YES;
    [_contentView shutdown];

    [_instantReplay close];
    _restorationCoordinator.doNotSetRestorableState = YES;
    _wellFormed = NO;

    // Do not assume that [self window] is valid here. It may have been freed.
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];

    // Release all our sessions.
    NSTabViewItem *aTabViewItem;
    while ([_contentView.tabView numberOfTabViewItems])  {
        aTabViewItem = [_contentView.tabView tabViewItemAtIndex:0];
        [[aTabViewItem identifier] terminateAllSessions];
        PTYTab* theTab = [aTabViewItem identifier];
        [theTab setParentWindow:nil];
        theTab.delegate = nil;
        [_contentView.tabView removeTabViewItem:aTabViewItem];
    }

    if ([[iTermController sharedInstance] currentTerminal] == self) {
        NSLog(@"Red alert! Current terminal is being freed!");
        [[iTermController sharedInstance] setCurrentTerminal:nil];
    }
    [self cleanUpTabColorPicker];
    _inputBroadcast = nil;
    _windowPositioner = nil;
    [_popupAndGestureCoordinator invalidate];
    _popupAndGestureCoordinator = nil;
    [_restorationCoordinator invalidate];
    _restorationCoordinator = nil;
    _shortcutAccessoryViewController = nil;
    _titleBarAccessoryTabBarViewController = nil;
    _didEnterLionFullscreen = nil;
    _tabsTouchBarItem = nil;
    _passwordSheet = nil;
    _sessionFactory = nil;
    _variables = nil;
    _scope = nil;
    _userVariables = nil;
    _windowTitleOverrideSwiftyString = nil;
    _initialProfile = nil;
    _toggleFullScreenModeCompletionBlocks = nil;
    _screenConfigurationAtTimeOfForceFrame = nil;
    [_tabChromeCoordinator invalidate];
    _tabChromeCoordinator = nil;
    _screenAndMoveCoordinator = nil;
    [_borderAndChromeCoordinator clearFieldEditor];
    _borderAndChromeCoordinator = nil;
    _menuValidationCoordinator = nil;
    _tabContextMenuCoordinator = nil;
    [_swipeCoordinator invalidate];
    _swipeCoordinator = nil;
    _toolbeltCoordinator = nil;
    [_tmuxCoordinator invalidate];
    _tmuxCoordinator = nil;
    [_titleCoordinator invalidate];
    _titleCoordinator = nil;
    [_rightExtraCoordinator invalidate];
    _rightExtraCoordinator = nil;
    _appearanceCoordinator = nil;
    [_fullScreenEnteredSeal rejectWithDefaultError];
    _fullScreenPromise = nil;
    _fullScreenEnteredSeal = nil;
    _windowSizeHelper = nil;
    _titlebarAccessoryNanny = nil;

}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p tabs=%d window=%@>",
            [self class], self, (int)[self numberOfTabs], self.isWindowLoaded ? [self window] : nil];
}

- (BOOL)tabBarVisibleOnTopEvenWhenOnLoan {
    return ([self tabBarShouldBeVisibleEvenWhenOnLoan] &&
            [iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab);
}

- (BOOL)tabBarVisibleOnTop {
    return ([self tabBarShouldBeVisible] &&
            [iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab);
}

- (BOOL)divisionViewShouldBeVisible {
    return [_borderAndChromeCoordinator divisionViewShouldBeVisible];
}

- (BOOL)rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar {
    return [_borderAndChromeCoordinator rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar];
}

- (void)rootTerminalViewDidResizeContentArea {
    // Fixes an analog of issue 4323 that happens with left-side tabs. More
    // details in -toolbeltDidFinishGrowing.
    [self fitTabsToWindow];
}

- (void)toggleBroadcastingToCurrentSession:(id)sender {
    [_inputBroadcast toggleSession:self.currentSession];
}

- (void)notifyTmuxOfWindowResize {
    DLog(@"notifyTmuxOfWindowResize from:\n%@", [NSThread callStackSymbols]);
    [_tmuxCoordinator notifyTmuxOfWindowResize];
}

- (BOOL)shouldShowToolbelt {
    return [_toolbeltCoordinator shouldShowToolbelt];
}

- (BOOL)windowIsAnimatingSize {
    return togglingFullScreen_ || togglingLionFullScreen_ || exitingLionFullscreen_ || zooming_;
}

- (void)hideToolbelt {
    [_toolbeltCoordinator hideToolbelt];
}

- (IBAction)setDefaultToolbeltWidth:(id)sender {
    [_toolbeltCoordinator setDefaultToolbeltWidth];
}

- (BOOL)showToolbeltNotFullScreen {
    return [_toolbeltCoordinator showToolbeltNotFullScreen];
}

- (IBAction)toggleToolbeltVisibility:(id)sender {
    [self toggleToolbeltVisibilityWithSideEffects:YES];
}

- (void)toggleToolbeltVisibilityWithSideEffects:(BOOL)sideEffects {
    [_toolbeltCoordinator toggleToolbeltVisibilityWithSideEffects:sideEffects];
}

- (IBAction)toggleNotifyOnStatusChange:(id)sender {
    // Armed state is centralized so this works whether or not the Status
    // toolbelt tool is visible.
    [[iTermNotifyOnStatusChangeController instance] toggleWindowArmedForGuid:self.terminalGuid];
}

- (void)popupWillClose:(iTermPopupWindowController *)popup {
    [_popupAndGestureCoordinator popupWillClose:popup];
}

- (void)draggingDidBeginOrEnd:(NSNotification *)notification {
    [self draggingDidBeginOrEndImpl:notification beginNotificationName:PSMTabDragDidBeginNotification];
}

- (void)rightExtraDidChange {
    [_rightExtraCoordinator rightExtraDidChange];
}

- (void)rightExtraDidChangeImpl {
    [_rightExtraCoordinator rightExtraDidChangeImpl];
}

- (BOOL)rightExtraChangeRequiresWindowGrow {
    return [_rightExtraCoordinator requiresWindowGrow];
}

- (void)tmuxFontDidChange:(NSNotification *)notification {
    [self tmuxFontDidChangeImpl:notification];
}

- (NSWindowController<iTermWindowController> *)terminalDraggedFromAnotherWindowAtPoint:(NSPoint)point {
    return [_screenAndMoveCoordinator terminalDraggedFromAnotherWindowAtPoint:point];
}

- (int)number {
    return number_;
}

- (void)ensureSaneFrame {
    [_screenAndMoveCoordinator ensureSaneFrame];
}

- (void)setFrameValue:(NSValue *)value
{
    [[self window] setFrame:[value rectValue] display:YES];
}

- (__kindof iTermTerminalWindow *)ptyWindow {
    return (iTermTerminalWindow *)[self window];
}

- (NSWindow<PTYWindow> *)windowForPositioner {
    return (NSWindow<PTYWindow> *)[self window];
}

- (PTYTab *)tabWithUniqueId:(int)uniqueId {
    return [self tabWithUniqueIdImpl:uniqueId];
}

- (NSScreen *)screen {
    return [_screenAndMoveCoordinator resolvedScreen];
}

- (void)magnifyWithEvent:(NSEvent *)event
{
    [_popupAndGestureCoordinator magnifyWithEvent:event];
}

- (void)swipeWithEvent:(NSEvent *)event
{
    [[[self currentSession] textview] swipeWithEvent:event];
}

- (void)selectSessionAtIndexAction:(id)sender
{
    [_contentView.tabView selectTabViewItemAtIndex:[sender tag]];
}

- (NSInteger)indexOfTab:(PTYTab*)aTab {
    return [self indexOfTabImpl:aTab];
}

- (void)closeSession:(PTYSession *)aSession soft:(BOOL)soft {
    [self closeSessionImpl:aSession soft:soft];
}

- (PTYTab *)tabForSession:(PTYSession *)session {
    // This is kind of cheating; we shouldn't assume that a session's delegate
    // is a tab. But it always is, and it would be slow to search.
    return (PTYTab *)session.delegate;
}

- (void)tabTitleDidChange:(PTYTab *)tab {
    [self updateTouchBarIfNeeded:NO];
}

- (void)tabAddSwiftyStringsToGraph:(iTermSwiftyStringGraph *)graph {
    [graph addSwiftyString:_windowTitleOverrideSwiftyString
            withFormatPath:iTermVariableKeyWindowTitleOverrideFormat
            evaluationPath:iTermVariableKeyWindowTitleOverride
                     scope:self.scope];
}

- (void)tabSessionDidChangeTransparency:(PTYTab *)tab {
    // In case the last pane just becamse opaque, we can drop the visual effect view in the fake window title bar.
    [_contentView invalidateAutomaticTabBarBackingHiding];
    if (tab == self.currentTab) {
        [self haveTransparentPaneDidChange];
    }
}

- (BOOL)miniaturizedWindowShouldPreserveFrameUntilDeminiaturized {
    return [_screenAndMoveCoordinator shouldPreserveMiniaturizedFrame];
}

// Allow frame to go off-screen while hotkey window is sliding in or out.
- (BOOL)terminalWindowShouldConstrainFrameToScreen {
    if ([self miniaturizedWindowShouldPreserveFrameUntilDeminiaturized]) {
        [_screenAndMoveCoordinator markConstrainFrameAfterDeminiaturization];
        return NO;
    }
    iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
    return !([profileHotKey rollingIn] || [profileHotKey rollingOut]);
}

- (NSColor *)terminalWindowDecorationBackgroundColor {
    return [_appearanceCoordinator decorationBackgroundColor];
}

- (NSColor *)terminalWindowDecorationControlColor {
    return [_appearanceCoordinator decorationControlColor];
}

- (id<PSMTabStyle>)terminalWindowTabStyle {
    return _contentView.tabBarControl.style;
}

- (NSColor *)terminalWindowDecorationTextColorForBackgroundColor:(NSColor *)backgroundColor {
    return [[iTermTheme sharedInstance] terminalWindowDecorationTextColorForBackgroundColor:backgroundColor
                                                                        effectiveAppearance:self.window.effectiveAppearance
                                                                                   tabStyle:_contentView.tabBarControl.style
                                                                              mainAndActive:(self.window.isMainWindow && NSApp.isActive)];
}

- (BOOL)shouldUseMinimalStyle {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    return (preferredStyle == TAB_STYLE_MINIMAL);
}

- (BOOL)terminalWindowUseMinimalStyle {
    return self.shouldUseMinimalStyle;
}

- (BOOL)terminalWindowShouldHaveTitlebarSeparator {
    return [_borderAndChromeCoordinator shouldHaveTitlebarSeparator];
}

- (void)terminalWindowWillMoveToScreen:(NSScreen *)screen {
    [_screenAndMoveCoordinator terminalWindowWillMoveToScreen:screen];
}

- (void)moveToScreen:(NSScreen *)screen {
    [_screenAndMoveCoordinator moveToScreen:screen];
}

- (void)terminalWindowDidMoveToScreen:(NSScreen *)screen {
    if (self.window &&
        ![self.window.screen.it_uniqueKey isEqualToString:screen.it_uniqueKey] &&
        !self.window.isFullScreen) {
        RLog(@"Hit the backstop");
        [self moveToScreen:screen];
    }
    [_screenAndMoveCoordinator canonicalizeIfNeeded];
}

- (PTYWindowTitleBarFlavor)ptyWindowTitleBarFlavor {
    return [_borderAndChromeCoordinator ptyWindowTitleBarFlavor];
}

- (void)ptyWindowDidMakeKeyAndOrderFront:(id<PTYWindow>)window {
    RLog(@"%@", self);
    [[self currentTab] recheckBlur];
}

- (BOOL)ptyWindowIsDraggable:(id<PTYWindow>)window {
    return [_borderAndChromeCoordinator ptyWindowIsDraggable];
}

- (void)closeSession:(PTYSession *)aSession {
    [self closeSession:aSession soft:NO];
}

- (void)softCloseSession:(PTYSession *)aSession
{
    [self closeSession:aSession soft:YES];
}

- (BOOL)confirmCloseForSessions:(NSArray *)sessions
                     identifier:(NSString*)identifier
                    genericName:(NSString *)genericName {
    return [self confirmCloseForSessionsImpl:sessions identifier:identifier genericName:genericName];
}

- (BOOL)confirmCloseTab:(PTYTab *)aTab suppressConfirmation:(BOOL)suppressConfirmation {
    return [self confirmCloseTabImpl:aTab suppressConfirmation:suppressConfirmation];
}

- (IBAction)closeTerminalWindow:(id)sender {
    if ([self windowShouldClose:self.window]) {
        [self close];
    }
}

- (void)close {
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    [super close];
}

- (void)performClose:(id)sender {
    [self close];
}

- (BOOL)tabIsAttachedTmuxTabWithSessions:(PTYTab *)aTab {
    return [_tmuxCoordinator tabIsAttachedTmuxTabWithSessions:aTab];
}

- (BOOL)willShowTmuxWarningWhenClosingTab:(PTYTab *)aTab {
    return [_tmuxCoordinator willShowTmuxWarningWhenClosingTab:aTab];
}

- (void)closeTab:(PTYTab *)aTab soft:(BOOL)soft {
    [self closeTabImpl:aTab soft:soft];
}

- (void)tab:(PTYTab *)tab closeSession:(PTYSession *)session {
    [self closeSessionWithoutConfirmation:session];
}

- (void)tabProcessInfoProviderDidChange:(PTYTab *)tab {
    [self refreshTools];
}

- (void)tab:(PTYTab *)tab progressDidChange:(VT100ScreenProgress)progress {
    [_contentView.tabBarControl setProgress:progress
                       forTabWithIdentifier:tab];
}

- (BOOL)tabBelongsToHotkeyWindow:(PTYTab *)tab {
    return [self isHotKeyWindow];
}

- (NSUInteger)numberOfTabsWithTmuxController:(TmuxController *)tmuxController {
    return [_tmuxCoordinator numberOfTabsWithTmuxController:tmuxController];
}

- (void)killOrHideTmuxTab:(PTYTab *)aTab {
    [_tmuxCoordinator killOrHideTmuxTab:aTab];
}

- (void)closeTab:(PTYTab *)aTab {
    [self closeTab:aTab soft:NO];
}

- (iTermRestorableSession *)restorableSessionForSession:(PTYSession *)session {
    return [self restorableSessionForSessionImpl:session];
}

- (void)storeWindowStateInRestorableSession:(iTermRestorableSession *)restorableSession {
    [self storeWindowStateInRestorableSessionImpl:restorableSession];
}

- (iTermRestorableSession *)restorableSessionForTab:(PTYTab *)aTab {
    return [self restorableSessionForTabImpl:aTab];
}

// Just like closeTab but skips the tmux code. Terminates sessions, removes the
// tab, and closes the window if there are no tabs left.
- (void)removeTab:(PTYTab *)aTab {
    [_tabChromeCoordinator removeTab:aTab];
}

- (IBAction)findCursor:(id)sender
{
    [_popupAndGestureCoordinator beginFindCursorWithCommandKeyDown:(GetCurrentKeyModifiers() & cmdKey) != 0];
}

- (IBAction)toggleCursorGuide:(id)sender {
  PTYSession *session = [self currentSession];
  session.highlightCursorLine = !session.highlightCursorLine;
}

- (IBAction)toggleShowClippings:(id)sender {
    PTYSession *session = [self currentSession];
    if (!session) {
        return;
    }
    session.clippingsVisible = !session.clippingsVisible;
}

- (IBAction)toggleSelectionRespectsSoftBoundaries:(id)sender {
    iTermController *controller = [iTermController sharedInstance];
    controller.selectionRespectsSoftBoundaries = !controller.selectionRespectsSoftBoundaries;
}

// Save the current scroll position
- (IBAction)saveScrollPosition:(id)sender {
    [[self currentSession] screenSaveScrollPosition];
}

// Jump to the saved scroll position
- (IBAction)jumpToSavedScrollPosition:(id)sender {
    [[self currentSession] jumpToSavedScrollPosition];
}

// Is there a saved scroll position?
- (BOOL)hasSavedScrollPosition
{
    return [[self currentSession] hasSavedScrollPosition];
}

- (void)updateFullScreenTabBar:(NSNotification *)notification {
    [self updateFullScreenTabBarImpl];
}

- (void)activeSpaceDidChange:(NSNotification *)notification {
    [self activeSpaceDidChangeImpl];
}

- (void)keyBindingsDidChange:(NSNotification *)notification {
    [self updateTouchBarIfNeeded:NO];
}

- (void)colorPresetsDidChange:(NSNotification *)notification {
    [self updateColorPresets];
}

- (IBAction)closeCurrentTab:(id)sender {
    PTYTab *tab = self.currentTab;
    [self closeTabIfConfirmed:tab];
}

- (BOOL)closeTabIfConfirmed:(PTYTab *)tab {
    return [self closeTabIfConfirmedImpl:tab];
}

- (IBAction)closeCurrentSession:(id)sender {
    [self closeCurrentSessionImpl];
}

- (BOOL)closeSessionWithConfirmation:(PTYSession *)aSession {
    return [self closeSessionWithConfirmationImpl:aSession];
}

- (void)closeSessionWithoutConfirmation:(PTYSession *)aSession {
    // Just in case IR is open, close it first.
    [self closeInstantReplay:self orTerminateSession:NO];
    [self closeSession:aSession];
}

- (IBAction)restartSession:(id)sender {
    RLog(@"restartSession");
    [self restartSessionWithConfirmation:self.currentSession];
}

- (IBAction)duplicateSession:(id)sender {
    RLog(@"duplicateSession");
    [_restorationCoordinator duplicateCurrentSession];
}

- (void)restartSessionWithConfirmation:(PTYSession *)aSession {
    [self restartSessionWithConfirmationImpl:aSession];
}

// For a million years macOS did not have tabs. So I made my own half-assed tabs.
// Then they finally got around to adding tabs and, even though this app opts out of their
// tabs (because they can't do half of what I need), they still add garbage disabled menu items to
// the window menu that conflict with longstanding shortcuts.
// I can't seem to prevent "Show Next/Previous Tab" from being added to the menu, and I already have
// the previously-standard shortcuts to switch tabs in the menu (as cmd-shift [ and ]) which I cannot
// change. So rather than have dead menu items I implement these methods to do what the default shortcut
// has always done. Of course this is different than the standard for macOS apps but I can't very
// well remove the existing menu items since people are used to their shortcuts; I don't want to
// remove them from the menu because people may have "perform menu item" keyboard shortcuts; and
// I certainly don't want dead menu items in my window menu. (╯°□°)╯︵ ┻━┻
- (IBAction)selectNextTab:(nullable id)sender {
    [[self tabView] cycleForwards:YES];
}

- (IBAction)selectPreviousTab:(nullable id)sender {
    [[self tabView] cycleForwards:NO];
}

// More magic cocoa poop.
- (IBAction)moveTabToNewWindow:(nullable id)sender {
    PTYTab *tab = [self currentTab];
    if (tab) {
        [self it_moveTabToNewWindow:tab];
    }
}

- (IBAction)previousTab:(id)sender {
    [_contentView.tabView previousTab:sender];
}

- (IBAction)nextTab:(id)sender {
    [_contentView.tabView nextTab:sender];
}

- (IBAction)previousPane:(id)sender {
    [[self currentTab] previousSession];
}

- (IBAction)nextPane:(id)sender {
    [[self currentTab] nextSession];
}

- (int)numberOfTabs
{
    return [_contentView.tabView numberOfTabViewItems];
}

- (PTYTab*)currentTab
{
    return [[_contentView.tabView selectedTabViewItem] identifier];
}

- (PTYTextView *)checkFirstResponder {
    return [self checkFirstResponderImpl];
}

- (PTYSession *)currentSession {
    return [[[_contentView.tabView selectedTabViewItem] identifier] activeSession];
}

- (BOOL)isDeallocing {
    return _deallocing;
}

- (BOOL)windowWasJustCreated {
    return _windowWasJustCreated;
}

- (BOOL)hasShortcutAccessoryViewController {
    return _shortcutAccessoryViewController != nil;
}

- (NSTimeInterval)windowAge {
    return [self age];
}

- (iTermVariableScope *)windowGenericScope {
    return _scope;
}

- (NSString *)currentTabTitleOverrideFormat {
    return self.currentTab.variablesScope.tabTitleOverrideFormat;
}

- (void)setWindowTitle {
    [_titleCoordinator setWindowTitle];
}

- (BOOL)canShowSubtitleInTitlebar {
    return [_titleCoordinator canShowSubtitleInTitlebar];
}

- (NSString *)titleForWindowMenu {
    return [_titleCoordinator titleForWindowMenu];
}

- (void)setWindowTitle:(NSString *)title subtitle:(NSString *)subtitle {
    DLog(@"setWindowTitle:%@ for %@", title, self);
    [_titleCoordinator setWindowTitle:title subtitle:subtitle];
}

- (NSArray<PTYSession *> *)broadcastSessions {
    return _inputBroadcast.currentGroup;
}

- (BOOL)broadcastInput:(NSString *)string
           fromSession:(PTYSession *)session
              encoding:(NSStringEncoding)optionalEncoding
         forceEncoding:(BOOL)forceEncoding {
    return [self broadcastInputImpl:string fromSession:session encoding:optionalEncoding forceEncoding:forceEncoding];
}

- (NSArray<PTYSession *> *)broadcastRecipientsForSession:(PTYSession *)sender {
    return [_inputBroadcast recipientsFor:sender] ?: @[];
}

- (void)broadcastScrollToEnd:(PTYSession *)sender {
    [self broadcastScrollToEndImpl:sender];
}

- (BOOL)broadcastInputToSession:(PTYSession *)session fromSessionWithGUID:(NSString *)sender {
    return [_inputBroadcast includes:session from:sender];
}

- (BOOL)sessionIsBroadcastSource:(PTYSession *)session {
    return [_inputBroadcast isSource:session];
}

+ (void)drawArrangementPreview:(NSDictionary*)terminalArrangement
                  screenFrames:(NSArray *)frames
                          dark:(BOOL)dark {
    [WindowArrangementGeometry drawArrangementPreview:terminalArrangement
                                         screenFrames:frames
                                                 dark:dark];
}

// Indicates if a newly created window will automatically enter Lion full screen.
+ (BOOL)willAutoFullScreenNewWindow {
    PseudoTerminal *keyWindow = [[iTermController sharedInstance] keyTerminalWindow];
    return [keyWindow lionFullScreen] || (keyWindow && keyWindow->togglingLionFullScreen_);
}

+ (BOOL)anyWindowIsEnteringLionFullScreen {
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if (term->togglingLionFullScreen_ || term->_haveDelayedEnterFullScreenMode) {
            return YES;
        }
    }
    return NO;
}

+ (void)performWhenWindowCreationIsSafeForLionFullScreen:(BOOL)lionFullScreen
                                                   block:(void (^)(void))block {
    [TerminalWindowTabChromeCoordinator performWhenWindowCreationIsSafeForLionFullScreen:lionFullScreen
                                                                                   block:block];
}

+ (BOOL)arrangementIsLionFullScreen:(NSDictionary *)arrangement {
    return [WindowArrangementGeometry windowTypeInArrangement:arrangement] == WINDOW_TYPE_LION_FULL_SCREEN;
}

+ (BOOL)shouldRestoreHotKeyWindowWithGUID:(NSString *)guid {
    if (!guid) {
        // Something went wrong and we don't know the GUID. Or you just upgraded and a GUID wasn't
        // saved because it's new.
        if ([[iTermHotKeyMigrationHelper sharedInstance] didMigration] && [[[iTermHotKeyController sharedInstance] profileHotKeys] count] == 1) {
            iTermProfileHotKey *profileHotKey = [[[iTermHotKeyController sharedInstance] profileHotKeys] firstObject];
            guid = profileHotKey.profile[KEY_GUID];
            RLog(@"Restoring an arrangement with a hotkey window but its profile's GUID is missing. Guessing that it's the profile named %@ because there is only one hotkey profile", profileHotKey.profile[KEY_NAME]);
        } else {
            RLog(@"Restoring an arrangement with a hotkey window but its profile's GUID is missing. There is more than one hotkey profile so I give up.");
            return NO;
        }
    }
    BOOL foundHotKey = NO;
    for (iTermProfileHotKey *hotKey in [[iTermHotKeyController sharedInstance] profileHotKeys]) {
        if ([[iTermProfilePreferences stringForKey:KEY_GUID inProfile:hotKey.profile] isEqualToString:guid]) {
            foundHotKey = YES;
            if (hotKey.windowController.weaklyReferencedObject) {
                // Already have a window for this profile hotkey
                return NO;
            }
        }
    }
    if (!foundHotKey) {
        // Do not have a hotkey defined for this profile
        return NO;
    }

    return YES;
}

+ (PseudoTerminal*)bareTerminalWithArrangement:(NSDictionary *)arrangement
                      forceOpeningHotKeyWindow:(BOOL)force
                                     restoring:(BOOL)restoring {
    BOOL isHotkeyWindow = [arrangement[TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW] boolValue];
    NSString *guid = arrangement[TERMINAL_ARRANGEMENT_PROFILE_GUID];
    if (isHotkeyWindow && !force) {
        if (![self shouldRestoreHotKeyWindowWithGUID:guid]) {
            return nil;
        }
    }

    WindowArrangementGeometry *geometry = [[WindowArrangementGeometry alloc] initWithArrangement:arrangement];
    iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForGUID:guid];
    iTermHotkeyWindowType hotkeyWindowType = iTermHotkeyWindowTypeNone;
    if (isHotkeyWindow) {
        if (!profileHotKey) {
            return nil;
        }
        hotkeyWindowType = profileHotKey.hotkeyWindowType;
    }
    PseudoTerminal *term = [[PseudoTerminal alloc] initWithSmartLayout:NO
                                                            windowType:geometry.windowType
                                                       savedWindowType:geometry.savedWindowType
                                                            percentage:geometry.percentage
                                                                screen:geometry.screenIndex
                                                      hotkeyWindowType:hotkeyWindowType
                                                               profile:arrangement[TERMINAL_ARRANGEMENT_INITIAL_PROFILE]];
    if (!term) {
        return nil;
    }
    if (geometry.windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
        term->oldFrame_ = geometry.oldFrame;
        term->useTransparency_ =
            ![iTermPreferences boolForKey:kPreferenceKeyDisableFullscreenTransparencyByDefault];
        term->oldUseTransparency_ = YES;
        term->restoreUseTransparency_ = YES;
    } else if (geometry.windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        if (!restoring) {
            [term delayedEnterFullscreen];
        }
    } else {
        if ([arrangement[TERMINAL_ARRANGEMENT_MINIATURIZED] boolValue]) {
            term->_suppressMakeCurrentTerminal |= iTermSuppressMakeCurrentTerminalMiniaturized;
            [term.window miniaturize:nil];
        }
        NSRect rect = [geometry frameWithFallbackSize:term.window.frame.size];
        RLog(@"Initialize nonfullscreen window to saved frame %@", NSStringFromRect(rect));
        rect = [WindowArrangementGeometry sanitizedWindowFrame:rect];
        [[term window] setFrame:rect display:NO];
    }

    if ([[arrangement objectForKey:TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING] boolValue]) {
        [term hideAfterOpening];
    }
    if (isHotkeyWindow) {
        BOOL ok = [[iTermHotKeyController sharedInstance] addRevivedHotkeyWindowController:term
                                                                        forProfileWithGUID:guid];
        if (ok) {
            term.window.alphaValue = 0;
            [[term window] orderOut:nil];
        }
    }
    return term;
}

+ (instancetype)terminalWithArrangement:(NSDictionary *)arrangement
                                  named:(NSString *)arrangementName
                               sessions:(NSArray *)sessions
               forceOpeningHotKeyWindow:(BOOL)force {
    return [TerminalWindowRestorationCoordinator windowWithArrangement:arrangement
                                                                 named:arrangementName
                                                              sessions:sessions
                                              forceOpeningHotKeyWindow:force];
}

+ (PseudoTerminal *)terminalWithArrangement:(NSDictionary *)arrangement
                                      named:(NSString *)arrangementName
                   forceOpeningHotKeyWindow:(BOOL)force {
    return [self terminalWithArrangement:arrangement
                                   named:arrangementName
                                sessions:nil
                forceOpeningHotKeyWindow:force];
}

- (iTermVariables *)variables {
    return _variables;
}

- (iTermVariableScope<iTermWindowScope> *)scope {
    return _scope;
}

- (IBAction)editWindowTitle:(id)sender {
    [_titleCoordinator editWindowTitle];
}

- (IBAction)filter:(id)sender {
    RLog(@"begin");
    [self.currentSession showFilter];
}

- (IBAction)browseCommandOutput:(id)sender {
    [self.currentSession showCommandOutputBrowser];
}

- (IBAction)findUrls:(id)sender {
    [self findUrlsImpl];
}

- (IBAction)smartSelectAllVisible:(id)sender {
    [self.currentSession smartSelectAllVisible];
    [self makeCurrentSessionFirstResponder];
}

- (IBAction)detachTmux:(id)sender {
    [_tmuxCoordinator detachTmux];
}

- (IBAction)forceDetachTmux:(id)sender {
    [_tmuxCoordinator forceDetachTmux];
}

- (TmuxController *)currentTmuxController {
    return [_tmuxCoordinator currentTmuxController];
}

- (IBAction)newTmuxWindow:(id)sender {
    [_tmuxCoordinator newTmuxWindow];
}

- (IBAction)newTmuxTab:(id)sender {
    [self newTmuxTabAtIndex:nil];
}

- (void)newTmuxTabAtIndex:(NSNumber *)index {
    [_tmuxCoordinator newTmuxTabAtIndex:index];
}

- (NSSize)tmuxCompatibleSize {
    return [_tmuxCoordinator tmuxCompatibleSize];
}

- (void)loadTmuxLayout:(NSMutableDictionary *)parseTree
         visibleLayout:(NSMutableDictionary *)visibleParseTree
                window:(int)window
        tmuxController:(TmuxController *)tmuxController
                  name:(NSString *)name
      openInBackground:(BOOL)openInBackground {
    [_tmuxCoordinator loadTmuxLayout:parseTree
                       visibleLayout:visibleParseTree
                              window:window
                      tmuxController:tmuxController
                                name:name
                    openInBackground:openInBackground];
}

- (void)beginTmuxOriginatedResize
{
    [_tmuxCoordinator beginTmuxOriginatedResize];
}

- (void)endTmuxOriginatedResize
{
    [_tmuxCoordinator endTmuxOriginatedResize];
}

- (BOOL)isLiveResizing {
    return liveResize_;
}

- (int)windowNumberIndex {
    return number_;
}

- (void)fitFixedSizeTmuxWindowToTabs {
    [self fitFixedSizeTmuxWindowToTabsImpl];
}

- (void)hideAfterOpening
{
    hideAfterOpening_ = YES;
    [[self window] performSelector:@selector(miniaturize:)
                                            withObject:nil
                                            afterDelay:0];
}

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure {
    return [TerminalWindowRestorationCoordinator arrangement:arrangement passesTest:closure];
}

+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator {
    return [TerminalWindowRestorationCoordinator modifiedArrangement:arrangement mutator:mutator];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement replacingProfileWithGUID:(NSString *)badGuid withProfile:(Profile *)goodProfile {
    return [TerminalWindowRestorationCoordinator repairedArrangement:arrangement
                                            replacingProfileWithGUID:badGuid
                                                         withProfile:goodProfile];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
     replacingOldCWDOfSessionWithGUID:(NSString *)guid
                           withOldCWD:(NSString *)replacementOldCWD {
    return [TerminalWindowRestorationCoordinator repairedArrangement:arrangement
                                    replacingOldCWDOfSessionWithGUID:guid
                                                          withOldCWD:replacementOldCWD];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                       profileMutator:(Profile *(^)(Profile *))profileMutator {
    return [TerminalWindowRestorationCoordinator repairedArrangement:arrangement
                                                      profileMutator:profileMutator];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                  settingCustomLocale:(NSString *)lang {
    return [TerminalWindowRestorationCoordinator repairedArrangement:arrangement
                                                 settingCustomLocale:lang];
}

+ (NSDictionary *)arrangementForSessionWithGUID:(NSString *)sessionGUID
                            inWindowArrangement:(NSDictionary *)arrangement {
    return [TerminalWindowRestorationCoordinator arrangementForSessionWithGUID:sessionGUID
                                                           inWindowArrangement:arrangement];
}

- (BOOL)loadArrangement:(NSDictionary *)arrangement named:(NSString *)arrangementName {
    return [self loadArrangement:arrangement
                           named:arrangementName
                        sessions:nil
              partialAttachments:nil
            largeContentProvider:nil];
}

- (BOOL)loadArrangement:(NSDictionary *)arrangement
                  named:(NSString *)arrangementName
               sessions:(NSArray *)sessions
     partialAttachments:(NSDictionary *)partialAttachments
   largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    return [self loadArrangementImpl:arrangement
                               named:arrangementName
                            sessions:sessions
                  partialAttachments:partialAttachments
                largeContentProvider:largeContentProvider];
}

- (BOOL)restoreTabsFromArrangement:(NSDictionary *)arrangement
                             named:(NSString *)arrangementName
                          sessions:(NSArray<PTYSession *> *)sessions
                partialAttachments:(NSDictionary *)partialAttachments
              largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    return [self restoreSavedTabs:arrangement
                            named:arrangementName
                         sessions:sessions
               partialAttachments:partialAttachments
             largeContentProvider:largeContentProvider];
}

- (NSArray<PTYTab *> *)tabsToEncodeExcludingTmux:(BOOL)excludeTmux {
    return [self tabsToEncodeExcludingTmuxImpl:excludeTmux];
}

- (NSDictionary *)arrangementExcludingTmuxTabs:(BOOL)excludeTmux
                             includingContents:(BOOL)includeContents {
    NSArray<PTYTab *> *tabs = [self tabsToEncodeExcludingTmux:excludeTmux];
    return [self arrangementWithTabs:tabs includingContents:includeContents];
}

- (NSDictionary *)arrangementWithTabs:(NSArray<PTYTab *> *)tabs
                    includingContents:(BOOL)includeContents {
    iTermMutableDictionaryEncoderAdapter *adapter = [iTermMutableDictionaryEncoderAdapter encoder];
    if (![self populateArrangementWithTabs:tabs includingContents:includeContents encoder:adapter]) {
        return nil;
    }
    return adapter.mutableDictionary;
}

- (NSDictionary *)arrangementWithSession:(PTYSession *)session {
    iTermMutableDictionaryEncoderAdapter *adapter = [iTermMutableDictionaryEncoderAdapter encoder];
    if (![WindowArrangementEncoder encodeArchiveOf:session inEncoder:adapter]) {
        return nil;
    }
    [self encodeWindowMetadata:adapter];
    return adapter.mutableDictionary;
}

+ (NSDictionary *)arrangementWithSession:(PTYSession *)session {
    return [WindowArrangementEncoder standaloneArchiveOf:session scrollerWidth:iTermScrollbarWidth()];
}

- (BOOL)populateArrangementWithTabs:(NSArray<PTYTab *> *)tabs
                  includingContents:(BOOL)includeContents
                            encoder:(id<iTermEncoderAdapter>)result {
    return [self populateArrangementWithTabsImpl:tabs includingContents:includeContents encoder:result];
}

- (void)encodeWindowMetadata:(id<iTermEncoderAdapter>)result {
    [self encodeWindowMetadataImpl:result];
}

- (BOOL)isMaximized {
    return [_screenAndMoveCoordinator isWindowMaximized];
}

- (NSDictionary*)arrangement {
    return [self arrangementExcludingTmuxTabs:YES includingContents:NO];
}

// NSWindow delegate methods
- (void)windowDidDeminiaturize:(NSNotification *)aNotification {
    [self windowDidDeminiaturizeImpl];
}

// TODO: Kill this
- (iTermToolbeltView *)toolbelt {
    return _contentView.toolbelt;
}

- (void)refreshTools {
    [_contentView.toolbelt refreshTools];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSnippetsTagsDidChange object:nil];
}

- (void)refreshNamedMarks {
    [[_contentView.toolbelt namedMarksView] setNamedMarks:self.currentSession.namedMarks];
}

- (int)numRunningSessions {
    return [self numRunningSessionsImpl];
}

- (BOOL)windowShouldClose:(NSNotification *)aNotification {
    return [self windowShouldCloseImpl:aNotification];
}

// If controller is nil, then do all of them.
// Returns YES if the close should proceed, NO if the user canceled.
- (BOOL)killOrHideTmuxWindowForController:(TmuxController *)controller {
    return [_tmuxCoordinator killOrHideTmuxWindowForController:controller];
}

- (id)windowWillReturnFieldEditor:(NSWindow *)sender toObject:(id)client {
    return [_borderAndChromeCoordinator fieldEditorUsingFactory:^NSTextView *{
        return [[iTermTextView alloc] init];
    }];
}

- (void)windowWillClose:(NSNotification *)aNotification {
    [self windowWillCloseImpl:aNotification];
}

- (void)windowWillMiniaturize:(NSNotification *)aNotification {
    RLog(@"windowWillMiniaturize: %@", self);
    [self disableBlur];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowWillMiniaturize"
                                                        object:self
                                                      userInfo:nil];
}

- (void)windowDidBecomeKey:(NSNotification *)aNotification {
    [self windowDidBecomeKeyImpl:aNotification];
}

- (void)makeCurrentSessionFirstResponderIfNoPreferred {
    if (!self.window.firstResponder.it_preferredFirstResponder) {
        [self makeCurrentSessionFirstResponder];
    }
}

- (void)makeCurrentSessionFirstResponder {
    [self makeCurrentSessionFirstResponderWithRetry:YES];
}
- (void)makeCurrentSessionFirstResponderWithRetry:(BOOL)canRetry {
    [self makeCurrentSessionFirstResponderWithRetryImpl:canRetry];
}

// Forbid FFM from changing key window when the key window is an auto-hiding hotkey window.
- (BOOL)disableFocusFollowsMouse {
    if (!self.isHotKeyWindow) {
        return NO;
    }
    return [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] autoHides];
}

- (BOOL)implementsDisableFocusFollowsMouse {
    return YES;
}

- (CGFloat)growToolbeltBy:(CGFloat)diff {
    return [_toolbeltCoordinator growToolbeltBy:diff];
}

- (void)toolbeltDidFinishGrowing {
    [_toolbeltCoordinator toolbeltDidFinishGrowing];
}

- (void)canonicalize {
    [self canonicalizeWindowFrame];
}

- (void)canonicalizeWindowFrame {
    PtyLog(@"canonicalizeWindowFrame %@\n%@", self, [NSThread callStackSymbols]);
    __weak __typeof(self) weakSelf = self;
    [_screenAndMoveCoordinator canonicalizeWindowFrameWithFallbackScreen:^NSScreen * _Nullable {
        return weakSelf.screen;
    } updateScrollbars:^BOOL {
        return [weakSelf updateSessionScrollbars];
    } notifyTmuxScrollbarChange:^{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) {
            [strongSelf->_tmuxCoordinator notifyTmuxOfScrollbarStyleChangeIfNeeded];
        }
    } updateToolbeltFrame:^(NSWindow *window) {
        [weakSelf.contentView updateToolbeltFrameForWindow:window];
    }];
}

- (NSRect)canonicalFrameForScreen:(NSScreen *)screen {
    return [self canonicalFrameForScreen:screen windowFrame:self.window.frame preserveSize:NO];
}

- (BOOL)hotKeyFloats {
    return [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] floats];
}

- (NSRect)screenFrame {
    return [_screenAndMoveCoordinator screenFrameWithFloats:[self hotKeyFloats]];
}

- (NSRect)screenFrameForEdgeSpanningWindows:(NSScreen *)screen {
    return [_screenAndMoveCoordinator screenFrameForEdgeSpanningWindowsOnScreen:screen
                                                                           floats:[self hotKeyFloats]];
}

- (NSRect)visibleFrameForScreen:(NSScreen *)screen {
    return [_screenAndMoveCoordinator visibleFrameForScreen:screen
                                                     floats:[self hotKeyFloats]];
}

- (NSRect)canonicalFrameForScreen:(NSScreen *)screen
                      windowFrame:(NSRect)frame
                     preserveSize:(BOOL)preserveSize {
    return [self canonicalFrameForScreen:screen
                             windowFrame:frame
                            preserveSize:preserveSize
                              percentage:_percentage
                              windowType:self.windowType];
}

- (NSRect)canonicalFrameForScreen:(NSScreen *)screen
                      windowFrame:(NSRect)frame
                     preserveSize:(BOOL)preserveSize
                       percentage:(iTermPercentage)percentage
                       windowType:(iTermWindowType)windowType {
    return [_screenAndMoveCoordinator canonicalFrameForScreen:screen
                                                  windowFrame:frame
                                                 preserveSize:preserveSize
                                                   percentage:percentage
                                                   windowType:windowType
                                             windowSizeHelper:_windowSizeHelper
                                               scrollbarWidth:iTermScrollbarWidth()
                                                       floats:[self hotKeyFloats]];
}

- (void)screenParametersDidChange {
    PtyLog(@"Screen parameters changed.");
    [_screenAndMoveCoordinator screenParametersDidChange];
}

- (void)windowOcclusionDidChange:(NSNotification *)notification {
    [self updateUseMetalInAllTabs];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    _hasBeenKeySinceActivation = [self.window isKeyWindow];
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
}

- (void)windowDidResignKey:(NSNotification *)aNotification {
    [self windowDidResignKeyImpl:aNotification];
}

- (void)windowDidBecomeMain:(NSNotification *)notification {
    _shortcutAccessoryViewController.isMain = YES;
    [_contentView updateDivisionViewAndWindowNumberLabel];
}

- (void)windowDidResignMain:(NSNotification *)aNotification {
    [self windowDidResignMainImpl:aNotification];
}

- (BOOL)isEdgeWindow {
    return [TerminalWindowScreenAndMoveCoordinator isEdgeWindowType:self.windowType];
}

- (BOOL)movesWhenDraggedOntoSelf {
    return [TerminalWindowScreenAndMoveCoordinator movesWhenDraggedOntoSelfForWindowType:self.windowType];
}

- (BOOL)enableStoplightHotbox {
    return [_borderAndChromeCoordinator enableStoplightHotbox];
}

- (BOOL)rootTerminalViewClickableSessionDecorationIntersectsRect:(NSRect)rect {
    return [self.currentTab.sessions anyWithBlock:^BOOL(PTYSession *session) {
        return [session.view clickableDecorationIntersectsWindowRect:rect];
    }];
}

- (NSEdgeInsets)tabBarInsets {
    return [_borderAndChromeCoordinator tabBarInsetsWithTraditionalFullScreen:_fullScreen
                                                        showWindowNumberLabel:[self rootTerminalViewWindowNumberLabelShouldBeVisible]];
}

- (NSEdgeInsets)tabBarInsetsForCompactWindow {
    return [_borderAndChromeCoordinator tabBarInsetsForCompactWindowShowingWindowNumberLabel:[self rootTerminalViewWindowNumberLabelShouldBeVisible]];
}

- (BOOL)tabBarAlwaysVisible {
    return ![iTermPreferences boolForKey:kPreferenceKeyHideTabBar];
}

- (BOOL)anyFullScreen {
    return _fullScreen || lionFullScreen_;
}

- (BOOL)windowTypeSupportsSizeLock {
    return [TerminalWindowBorderAndChromeCoordinator windowTypeSupportsSizeLock:self.windowType];
}

- (BOOL)lionFullScreen {
    return lionFullScreen_;
}

- (BOOL)terminalWindowIsEnteringLionFullScreen {
    return togglingLionFullScreen_;
}

- (void)ptyWindowMakeCurrentSessionFirstResponder {
    [self.window makeFirstResponder:self.currentSession.mainResponder];
}

- (BOOL)toggleFullScreenShouldUseLionFullScreen {
    return [TerminalWindowBorderAndChromeCoordinator toggleFullScreenShouldUseLionFullScreen:self.lionFullScreen
                                                                                  windowType:self.windowType
                                                                              isHotKeyWindow:self.isHotKeyWindow
                                                               lionStyleFullscreenPreference:[iTermPreferences boolForKey:kPreferenceKeyLionStyleFullscreen]];
}

- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)proposedFrameSize {
    return [self windowWillResizeImpl:sender toSize:proposedFrameSize];
}

- (void)invalidateRestorableState {
    [_restorationCoordinator invalidateRestorableState];
}

- (BOOL)getAndResetRestorableState {
    return [_restorationCoordinator getAndResetRestorableState];
}

- (BOOL)isWellFormed {
    return _wellFormed;
}

- (void)clearMiniaturizedSuppressMakeCurrentTerminal {
    _suppressMakeCurrentTerminal &= ~iTermSuppressMakeCurrentTerminalMiniaturized;
}

- (void)saveHotKeyWindowState {
    [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] saveHotKeyWindowState];
}

- (NSArray *)uniqueTmuxControllers
{
    return [_tmuxCoordinator uniqueTmuxControllers];
}

- (void)tmuxTabLayoutDidChange:(BOOL)nontrivialChange
                           tab:(PTYTab *)tab
            variableWindowSize:(BOOL)variableWindowSize {
    DLog(@"%@", [NSThread callStackSymbols]);
    [_tmuxCoordinator tmuxTabLayoutDidChange:nontrivialChange
                                         tab:tab
                          variableWindowSize:variableWindowSize];
}

- (NSString *)tmuxPerWindowSetting {
    return [_tmuxCoordinator tmuxPerWindowSetting];
}

- (void)setTmuxPerWindowSetting:(NSString *)setting 
                 tmuxController:(TmuxController *)tmuxController {
    [_tmuxCoordinator setTmuxPerWindowSetting:setting tmuxController:tmuxController];
}

- (void)saveTmuxWindowOrigins
{
    [_tmuxCoordinator saveTmuxWindowOrigins];
}

- (void)windowDidChangeScreen:(NSNotification *)notification {
    [self windowDidChangeScreenImpl:notification];
}

- (void)recordCurrentScreenMetrics {
    [_displayLayout recordCurrentDisplay];
}

- (BOOL)changingFullscreenLayout {
    return togglingLionFullScreen_ || exitingLionFullscreen_ || togglingFullScreen_;
}

- (BOOL)hasLoanedTabBar {
    return self.contentView.tabBarControlOnLoan;
}

- (void)refreshContentLayoutInNativeFullscreen:(BOOL)native {
    [self refreshContentLayoutImpl:native];
}

- (NSArray *)screenConfiguration {
    return [_screenAndMoveCoordinator screenConfiguration];
}

- (void)windowWillMove:(NSNotification *)notification {
    // AFAICT this is only called when you move the window by dragging it or double-click the title bar.
    RLog(@"Looks like the user started dragging the window.");
    [_screenAndMoveCoordinator windowWillMove];
}

- (void)windowDidMove:(NSNotification *)notification {
    RLog(@"%@: Window %@ moved", self, self.window);
    DLog(@"Called from %@", [NSThread callStackSymbols]);
    [_screenAndMoveCoordinator windowDidMove];
}

- (void)windowDidResize:(NSNotification *)aNotification {
    [self windowDidResizeImpl:aNotification];
}

- (void)clearTransientTitle {
    [_titleCoordinator clearTransientTitle];
}

- (BOOL)isShowingTransientTitle {
    return [_titleCoordinator isShowingTransientTitle];
}

- (NSTimeInterval)age {
    return [NSDate it_timeSinceBoot] - _creationTime;
}

- (BOOL)isExitingLionFullscreen {
    return exitingLionFullscreen_;
}

- (BOOL)rawUseTransparency {
    return useTransparency_;
}

- (void)setRawUseTransparency:(BOOL)rawUseTransparency {
    useTransparency_ = rawUseTransparency;
}

- (void)clearRestoreUseTransparency {
    restoreUseTransparency_ = NO;
}

// This takes care of updating the metal state
- (void)updateUseTransparency {
    [_appearanceCoordinator updateUseTransparency];
}

- (void)haveTransparentPaneDidChange {
    [_appearanceCoordinator haveTransparentPaneDidChange];
}

- (IBAction)toggleUseTransparency:(id)sender
{
    [_appearanceCoordinator toggleUseTransparency];
}

- (BOOL)useTransparency
{
    return [_appearanceCoordinator useTransparency];
}

// Returns YES if a change was made.
- (BOOL)updateSessionScrollbars {
    return [self updateSessionScrollbarsImpl];
}

// This is a hack to fix the problem of exiting a fullscreen window that was never not-fullscreen.
// We need to have some size to go to. This method computes the size based on the current session's
// profile's rows and columns setting plus the window decoration size. It's sort of arbitrary
// because split panes will have to share that space, but there's no perfect solution to this issue.
- (NSSize)preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfiguration {
    return [self preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfigurationImpl];
}

- (void)addShortcutAccessorViewControllerToTitleBarIfNeeded {
    [_borderAndChromeCoordinator addShortcutAccessorViewControllerToTitleBarIfNeeded];
}

- (BOOL)shouldHaveShortcutAccessory {
    return [_borderAndChromeCoordinator shouldHaveShortcutAccessory];
}

- (void)toggleTraditionalFullScreenMode {
    [self toggleTraditionalFullScreenModeImpl];
}

- (BOOL)togglingLionFullScreen {
    return [self togglingLionFullScreenImpl];
}

- (BOOL)fullScreen {
    return [self fullScreenImpl];
}

- (iTermWindowType)windowType {
    return [self windowTypeImpl];
}

- (IBAction)setWindowStyle:(id)sender {
    [self setWindowStyleImpl:sender];
}

- (IBAction)toggleFullScreenMode:(id)sender {
    [self toggleFullScreenModeImpl:sender];
}

- (void)toggleFullScreenMode:(id)sender
                  completion:(void (^)(BOOL))completion {
    [self toggleFullScreenModeImpl:sender completion:completion];
}

- (void)delayedEnterFullscreen {
    [self delayedEnterFullscreenImpl];
}

- (void)updateWindowMenu {
    [_borderAndChromeCoordinator updateWindowMenu];
}

- (void)updateForTransparency:(NSWindow<PTYWindow> *)window {
    [_appearanceCoordinator updateForTransparency:window];
}

- (BOOL)tabBarShouldBeVisibleEvenWhenOnLoan {
    return [self tabBarShouldBeVisibleEvenWhenOnLoanImpl];
}

- (BOOL)tabBarShouldBeVisible {
    return [self tabBarShouldBeVisibleImpl];
}

- (BOOL)tabBarShouldBeVisibleWithAdditionalTabs:(int)n {
    return [_contentView tabBarShouldBeVisibleWithAdditionalTabs:n];
}

- (NSScrollerStyle)scrollerStyle {
    return [self scrollerStyleImpl];
}

- (BOOL)scrollbarShouldBeVisible {
    return _contentView.scrollbarShouldBeVisible;
}

- (BOOL)windowTitleIsVisible {
    return [_borderAndChromeCoordinator windowTitleIsVisible];
}
- (void)windowWillStartLiveResize:(NSNotification *)notification {
    [self windowWillStartLiveResizeImpl:notification];
}

- (void)windowDidEndLiveResize:(NSNotification *)notification {
    [self windowDidEndLiveResizeImpl:notification];
}

- (NSTitlebarAccessoryViewController *)titleBarAccessoryTabBarViewController {
    if (!_titleBarAccessoryTabBarViewController) {
        _titleBarAccessoryTabBarViewController = [[iTermTabBarAccessoryViewController alloc] initWithView:[_contentView borrowTabBarControl]];
        _titleBarAccessoryTabBarViewController.layoutAttribute = NSLayoutAttributeBottom;
    }
    return _titleBarAccessoryTabBarViewController;
}

- (BOOL)shouldMoveTabBarToTitlebarAccessoryInLionFullScreen {
    return [_borderAndChromeCoordinator shouldMoveTabBarToTitlebarAccessoryInLionFullScreen];
}

// Returns whether a permanent (i.e., not flashing) tabbar ought to be drawn while in full screen.
// It does not check if you're already in full screen.
- (BOOL)shouldShowPermanentFullScreenTabBar {
    return [_borderAndChromeCoordinator shouldShowPermanentFullScreenTabBar];
}

- (BOOL)tabBarShouldBeAccessory {
    return [_borderAndChromeCoordinator tabBarShouldBeAccessoryWithVisibleEvenWhenOnLoan:self.tabBarShouldBeVisibleEvenWhenOnLoan];
}

//  Commit 2067c5e19 (Nov 2019) - Issue 8257:
//  "Remove and re-add the tabbar titlebar accessory view when changing its height
//  from 0 (one tab, hidden, minimal theme) to 38 (two tabs, visible tabbar, minimal
//  theme) because otherwise the OS gets confused about how high it should be."
//  This added the remove/re-add logic when the index was already present.
//
//  Commit c486f1a8e (Jan 2020) - Issue 8603:
//  "Fix bug introduced by commit 2067c5e19 that caused the tab bar not to be visible
//  when revealing the menu bar in native full screen. A gray bar does appear when
//  switching from regular to minimal theme, but that's a better bug to live with."
//  This reverted the remove/re-add approach because it broke the tab bar visibility when revealing the
//  menu bar.
- (void)updateTabBarControlIsTitlebarAccessory {
    [_tabChromeCoordinator updateTabBarControlIsTitlebarAccessory];
}

- (void)returnTabBarToContentView {
    [_tabChromeCoordinator returnTabBarToContentView];
}

- (void)windowWillEnterFullScreen:(NSNotification *)notification {
    RLog(@"windowWillEnterFullScreen window=%d", (int)self.window.windowNumber);
    _titlebarAccessoryNanny.enteringFullScreen = YES;
    [iTermWindowCornerRadiusDetector windowWillTransitionFullScreen:self.window];
    [self windowWillEnterFullScreenImpl:notification];
}

- (void)windowDidEnterFullScreen:(NSNotification *)notification {
    RLog(@"windowDidEnterFullScreen window=%d", (int)self.window.windowNumber);
    _titlebarAccessoryNanny.enteringFullScreen = NO;
    [iTermWindowCornerRadiusDetector windowDidTransitionFullScreen:self.window];
    [self windowDidEnterFullScreenImpl:notification];
    [self updateActivePaneBordersAfterFullScreenTransition];
}

- (void)windowDidFailToEnterFullScreen:(NSWindow *)window {
    RLog(@"windowDidFailToEnterFullScreen window=%d", (int)self.window.windowNumber);
    _titlebarAccessoryNanny.enteringFullScreen = NO;
    [iTermWindowCornerRadiusDetector windowDidTransitionFullScreen:self.window];
    [self windowDidFailToEnterFullScreenImpl:window];
}

- (void)hideStandardWindowButtonsAndTitlebarAccessories {
    [self hideStandardWindowButtonsAndTitlebarAccessoriesImpl];
}

- (void)windowWillExitFullScreen:(NSNotification *)notification {
    RLog(@"windowWillExitFullScreen window=%d", (int)self.window.windowNumber);
    [iTermWindowCornerRadiusDetector windowWillTransitionFullScreen:self.window];
    [self windowWillExitFullScreenImpl:notification];
}

- (void)windowDidExitFullScreen:(NSNotification *)notification {
    RLog(@"windowDidExitFullScreen window=%d", (int)self.window.windowNumber);
    [iTermWindowCornerRadiusDetector windowDidTransitionFullScreen:self.window];
    [self windowDidExitFullScreenImpl:notification];
    [self updateActivePaneBordersAfterFullScreenTransition];
}

- (void)updateActivePaneBordersAfterFullScreenTransition {
    [self updateActivePaneBordersAfterFullScreenTransitionImpl];
}

- (void)windowWillBeginSheet:(NSNotification *)notification {
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
}

- (NSRect)windowWillUseStandardFrame:(NSWindow *)sender defaultFrame:(NSRect)defaultFrame {
    return [self windowWillUseStandardFrameImpl:sender defaultFrame:defaultFrame];
}

- (void)resetZoomIfNotLiveResizing {
    if (liveResize_) {
        RLog(@"Not resetting zoom");
        return;
    }
    zooming_ = NO;
    [self updateUseMetalInAllTabs];
}

- (void)windowWillShowInitial {
    [_windowPositioner windowWillShowInitial];
}

- (BOOL)sessionInitiatedResize:(PTYSession *)session width:(int)width height:(int)height {
    return [self sessionInitiatedResizeImpl:session width:width height:height];
}

// Contextual menu
- (void)editSession:(NSMenuItem *)item {
    NSTabViewItem *tabViewItem = item.representedObject;
    PTYTab *tab = tabViewItem.identifier;
    PTYSession *session = tab.activeSession;
    if (session) {
        [self editSession:session makeKey:NO];
    }
}

- (void)editCurrentSession:(id)sender
{
    PTYSession* session = [self currentSession];
    if (!session) {
        return;
    }
    [self editSession:session makeKey:YES];
}

- (IBAction)editSessionNote:(id)sender {
    [[self currentSession] textViewEditSessionNote];
}

- (void)editSession:(PTYSession *)session makeKey:(BOOL)makeKey {
    [SessionEditorCoordinator open:session makeKey:makeKey];
}

- (void)menuForEvent:(NSEvent *)theEvent menu:(NSMenu *)theMenu {
    [_tabContextMenuCoordinator populateTerminalContextMenu:theMenu];
}

// NSTabView
- (void)tabView:(NSTabView *)tabView closeTab:(id)identifier button:(int)button {
    if (button != 2 || [iTermAdvancedSettingsModel middleClickClosesTab]) {
        [self closeTab:identifier];
    }
}

- (void)tabView:(NSTabView *)tabView willSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    [_tabChromeCoordinator tabViewWillSelect];
}

- (void)enableBlur:(double)radius
{
    id window = [self window];
    if (nil != window &&
        [window respondsToSelector:@selector(enableBlur:)]) {
        [window enableBlur:radius];
    }
}

- (void)disableBlur
{
    [self disableBlurImpl];
}

- (void)reallyDisableBlurIfNeeded {
    if (!self.currentTab.blur) {
        [self.ptyWindow disableBlur];
    }
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    [_tabChromeCoordinator tabView:tabView didSelectTabViewItem:tabViewItem];
}

- (void)updateUseMetalInAllTabs {
    for (PTYTab *aTab in self.tabs) {
        [aTab updateUseMetal];
    }
}

- (BOOL)proxyIconIsAllowed {
    return [_tabChromeCoordinator proxyIconIsAllowed];
}

- (BOOL)proxyIconShouldBeVisible {
    return [_tabChromeCoordinator proxyIconShouldBeVisible];
}

- (void)updateProxyIcon {
    [_tabChromeCoordinator updateProxyIcon];
}

- (void)notifyTmuxOfTabChange {
    [_tmuxCoordinator notifyTmuxOfTabChange];
}

- (void)showOrHideInstantReplayBar {
    [_instantReplay synchronizeVisibility];
}

- (void)saveAffinitiesAndOriginsForController:(TmuxController *)tmuxController
{
    [_tmuxCoordinator saveAffinitiesAndOriginsForController:tmuxController];
}

- (void)saveAffinitiesLater:(PTYTab *)theTab {
    [_tmuxCoordinator saveAffinitiesLater:theTab];
}

- (void)tabView:(NSTabView *)tabView willRemoveTabViewItem:(NSTabViewItem *)tabViewItem {
    [self saveAffinitiesLater:[tabViewItem identifier]];
}

- (void)tabView:(NSTabView *)tabView willAddTabViewItem:(NSTabViewItem *)tabViewItem {

    [self tabView:tabView willInsertTabViewItem:tabViewItem atIndex:[tabView numberOfTabViewItems]];
    [self saveAffinitiesLater:[tabViewItem identifier]];
}

- (void)tabView:(NSTabView *)tabView
    willInsertTabViewItem:(NSTabViewItem *)tabViewItem
        atIndex:(int)anIndex {
    [self tabViewWillInsertTabViewItemImpl:tabViewItem atIndex:anIndex];
}

- (void)sanityCheckTabGUIDs {
    [self sanityCheckTabGUIDsImpl];
}

- (BOOL)tabView:(NSTabView*)tabView shouldCloseTabViewItem:(NSTabViewItem *)tabViewItem {
    return [self tabView:tabView shouldCloseTabViewItem:tabViewItem suppressConfirmation:NO];
}

// This isn't a delegate method, but I need the functionality with the added suppressConfirmation
// flag to avoid showing two warnings in tmux integration mode.
- (BOOL)tabView:(NSTabView*)tabView shouldCloseTabViewItem:(NSTabViewItem *)tabViewItem suppressConfirmation:(BOOL)suppressConfirmation {
    return [self tabViewShouldCloseTabViewItemImpl:tabViewItem suppressConfirmation:suppressConfirmation];
}

- (BOOL)tabView:(NSTabView*)aTabView
    shouldDragTabViewItem:(NSTabViewItem *)tabViewItem
               fromTabBar:(TerminalTabBarView *)tabBarControl
{
    if (_layoutLocked) {
        return NO;
    }
    return YES;
}

- (BOOL)droppingTabOutsideWindowMovesWindow {
    return [_tabChromeCoordinator droppingTabOutsideWindowMovesWindow];
}

- (BOOL)tabView:(NSTabView*)aTabView
    shouldDropTabViewItem:(NSTabViewItem *)tabViewItem
                 inTabBar:(TerminalTabBarView *)aTabBarControl
         moveSourceWindow:(BOOL *)moveSourceWindow {
    return [_tabChromeCoordinator tabView:aTabView
                    shouldDropTabViewItem:tabViewItem
                                 inTabBar:aTabBarControl
                         moveSourceWindow:moveSourceWindow];
}

- (void)tabView:(NSTabView*)aTabView
    willDropTabViewItem:(NSTabViewItem *)tabViewItem
               inTabBar:(TerminalTabBarView *)aTabBarControl {
    PTYTab *aTab = [tabViewItem identifier];
    for (PTYSession* aSession in [aTab sessions]) {
        [aSession setIgnoreResizeNotifications:YES];
    }
}

- (void)setNeedsUpdateTabObjectCounts:(BOOL)needsUpdate {
    [_tabChromeCoordinator setNeedsUpdateTabObjectCounts:needsUpdate];
}

- (void)updateTabObjectCounts {
    [_tabChromeCoordinator updateTabObjectCounts];
}

- (void)tabView:(NSTabView*)aTabView
    didDropTabViewItem:(NSTabViewItem *)tabViewItem
              inTabBar:(TerminalTabBarView *)aTabBarControl {
    PTYTab *aTab = [tabViewItem identifier];
    PseudoTerminal *term = (PseudoTerminal *)[aTabBarControl delegate];
    [self didDonateTab:aTab toWindowController:term];
}

- (void)didDonateTab:(PTYTab *)aTab toWindowController:(PseudoTerminal *)term {
    [_tabChromeCoordinator didDonateTab:aTab toWindowController:term];
}

- (void)tabView:(NSTabView *)aTabView closeWindowForLastTabViewItem:(NSTabViewItem *)tabViewItem
{
    //NSLog(@"closeWindowForLastTabViewItem: %@", [tabViewItem label]);
    [[self window] close];
}

- (BOOL)useSeparateStatusbarsPerPane {
    return [self useSeparateStatusbarsPerPaneImpl];
}

- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabView {
    [_tabChromeCoordinator tabViewDidChangeNumberOfTabViewItems:tabView];
}

- (BOOL)fittingWindowToTabsWouldCauseExcursion {
    const NSRect proposedFrame = [self frameFittingWindowToTabs];
    return [iTermTerminalWindowSizeHelper wouldFrameCauseExcursion:proposedFrame
                                                      currentFrame:self.window.frame
                                                screenVisibleFrame:self.window.screen.visibleFrame];
}

- (NSMenu *)tabView:(NSTabView *)tabView menuForTabViewItem:(NSTabViewItem *)tabViewItem {
    return [_tabContextMenuCoordinator menuForTabViewItem:tabViewItem];
}

- (TerminalTabBarView *)tabView:(NSTabView *)aTabView
    newTabBarForDraggedTabViewItem:(NSTabViewItem *)tabViewItem
                           atPoint:(NSPoint)point
{
    return [_tabChromeCoordinator newTabBarForDraggedTabViewItem:tabViewItem atPoint:point];
}

- (NSArray *)allowedDraggedTypesForTabView:(NSTabView *)aTabView {
    return @[ iTermMovePaneDragType ];
}

- (NSDragOperation)tabView:(NSTabView *)destinationTabView
    draggingEnteredTabBarForSender:(id<NSDraggingInfo>)draggingInfo {
    return NSDragOperationMove;
}

- (NSTabViewItem *)tabView:(NSTabView *)tabs unknownObjectWasDropped:(id<NSDraggingInfo>)sender {
    return [self tabItemForPaneDropFrom:sender.draggingSource inTabView:tabs];
}

- (BOOL)tabView:(NSTabView *)tabs shouldAcceptDragFromSender:(id<NSDraggingInfo>)sender {
    return [self acceptsPaneDragFrom:sender.draggingSource];
}

- (NSString *)tabView:(NSTabView *)aTabView toolTipForTabViewItem:(NSTabViewItem *)aTabViewItem {
    return [_tabChromeCoordinator toolTipForTabViewItem:aTabViewItem];
}

- (void)tabView:(NSTabView *)tabView doubleClickTabViewItem:(NSTabViewItem *)tabViewItem {
    [self tabViewDoubleClickTabViewItemImpl:tabViewItem tabView:tabView];
}

- (IBAction)editTabTitle:(id)sender {
    [_titleCoordinator editTabTitle];
}

- (void)openEditTabTitleWindow {
    [_titleCoordinator openEditTabTitleWindow];
}

- (void)setCurrentTabTitle:(NSString *)title {
    [_titleCoordinator setCurrentTabTitle:title];
}

- (void)tabViewDoubleClickTabBar:(NSTabView *)tabView {
    iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
    // Note: this assume that self is the front window (it should be!). It is smart enough to create
    // a tmux tab if the user wants one (or ask if needed).
    [itad newSession:nil];
}

- (BOOL)tabViewShouldShowActivityIndicators:(NSTabView *)tabView {
    return ![iTermPreferences hideTabActivityIndicator];
}

- (void)tabView:(NSTabView *)tabView updateStateForTabViewItem:(NSTabViewItem *)tabViewItem {
    [self tabViewUpdateStateForTabViewItemImpl:tabViewItem];
}

// This updates the window's background color and title text color as well as the tab bar's color.
- (void)updateTabColors {
    [_borderAndChromeCoordinator updateTabColors];
}

- (void)updateSessionProgressBarVisibility {
    [self updateSessionProgressBarVisibilityImpl];
}

- (void)setBackgroundColor:(nullable NSColor *)backgroundColor {
    [_appearanceCoordinator setBackgroundColor:backgroundColor];
}

- (BOOL)anyPaneIsTransparent {
    return [_appearanceCoordinator anyPaneIsTransparent];
}

- (void)disableDeferSetAppearance {
    [_appearanceCoordinator disableDeferSetAppearance];
}

- (void)safeSetAppearance:(NSAppearance *)appearance {
    [_appearanceCoordinator safeSetAppearance:appearance];
}

- (void)setMojaveBackgroundColor:(nullable NSColor *)backgroundColor {
    [_appearanceCoordinator setMojaveBackgroundColor:backgroundColor];
}

- (BOOL)titleBarShouldAppearTransparent {
    return [_appearanceCoordinator titleBarShouldAppearTransparent];
}

+ (BOOL)titleBarShouldAppearTransparentForWindowType:(iTermWindowType)windowType {
    return [TerminalWindowAppearanceCoordinator titleBarShouldAppearTransparentForWindowType:windowType];
}


- (void)tabsDidReorder {
    [self tabsDidReorderImpl];
}

- (PTYTabView *)tabView
{
    return _contentView.tabView;
}

- (void)tabViewDidClickAddTabButton:(TerminalTabBarView *)tabView {
    [self tabViewDidClickAddTabButtonImpl];
}

- (BOOL)tabViewShouldDragWindow:(NSTabView *)tabView event:(NSEvent *)event {
    const BOOL option = ([[iTermApplication sharedApplication] it_modifierFlags] & NSEventModifierFlagOption) != 0;
    return [self shouldDragWindowFromTabBar:_contentView.tabBarControl event:event optionPressed:option];
}

- (BOOL)tabViewShouldAllowDragOnAddTabButton:(NSTabView *)tabView {
    return [iTermAdvancedSettingsModel allowDragOnAddTabButton];
}

- (CGFloat)tabViewDesiredTabBarHeight:(NSTabView *)tabView {
    return [self desiredTabBarHeight];
}

- (BOOL)isInitialized
{
    return _contentView.tabView != nil;
}

- (void)fillPath:(NSBezierPath*)path {
    [self fillPathImpl:path];
}

- (NSColor *)accessoryTextColorForMini:(BOOL)mini {
    return [self accessoryTextColorForMiniImpl:mini];
}

- (void)openPasswordManagerToAccountName:(NSString *)name
                               inSession:(PTYSession *)session {
    [self openPasswordManagerToAccountName:name
                                 inSession:session
                                   forUser:NO
                           didSendUserName:nil];
}

- (void)openPasswordManagerToAccountName:(NSString *)name
                               inSession:(PTYSession *)session
                                 forUser:(BOOL)forUser
                         didSendUserName:(void (^)(void))didSendUserName {
    [_passwordSheet openAccount:name session:session forUser:forUser didSendUsername:didSendUserName];
}

- (BOOL)tabPasswordManagerWindowIsOpen {
    return _passwordSheet.isOpen;
}

// You can drag the window by the pane title bar if it's the only pane in the only tab and the
// window has no titlebar. Note that in this situation the only way the pane title bar would exist
// is if there's a status bar on top.
- (BOOL)tabCanDragByPaneTitleBar {
    return [_borderAndChromeCoordinator tabCanDragByPaneTitleBar];
}

- (void)tabDidClearScrollbackBufferInSession:(PTYSession *)session {
    [self refreshTools];
}

- (void)tab:(PTYTab *)tab sessionDidRestart:(PTYSession *)session {
    [self refreshTools];
}

- (void)genericCloseSheet:(NSWindow *)sheet
               returnCode:(int)returnCode
              contextInfo:(id)contextInfo {
    [sheet close];
}

- (void)openPopupWindow:(iTermPopupWindowController *)popupWindowController {
    [_popupAndGestureCoordinator openPopupWindow:popupWindowController];
}

#pragma mark - Instant replay and synthetic sessions

- (void)replaceSyntheticActiveSessionWithLiveSessionIfNeeded {
    [self replaceSyntheticSessionWithLiveSessionIfNeeded:self.currentSession];
}

- (void)replaceSyntheticSessionWithLiveSessionIfNeeded:(PTYSession *)syntheticSession {
    [_instantReplay restoreIfNeeded:syntheticSession];
}

- (void)irAdvance:(int)direction {
    [_instantReplay advance:direction];
}

- (BOOL)inInstantReplay {
    return _instantReplay.isVisible;
}

- (void)showHideInstantReplay {
    [_instantReplay setVisible:!_instantReplay.isVisible];
}

- (BOOL)closeInstantReplay:(id)sender orTerminateSession:(BOOL)orTerminateSession {
    return [self closeInstantReplayImpl:sender orTerminateSession:orTerminateSession];
}

- (void)fitWindowToTab:(PTYTab*)tab
{
    [self fitWindowToTabSize:[tab size]];
}

- (PTYSession *)syntheticSessionForSession:(PTYSession *)oldSession {
    return [_instantReplay makeSyntheticSessionFor:oldSession];
}

- (void)replaySession:(PTYSession *)session {
    [_instantReplay begin:session];
}

- (void)turnOnMetalCaptureInInfoPlist {
    [self turnOnMetalCaptureInInfoPlistImpl];
}

- (BOOL)isMetalCaptureEnabled {
    return [self isMetalCaptureEnabledImpl];
}

- (IBAction)captureNextMetalFrame:(id)sender {
    if (!self.isMetalCaptureEnabled) {
        [self turnOnMetalCaptureInInfoPlist];
        return;
    }
    [self captureMetalFrameInSession:self.currentSession];
}

- (void)captureMetalFrameInSession:(PTYSession *)session {
    // An idle pane may need a driver before it can accept the capture request.
    const BOOL wasOverridingIdleSetting = session.overrideGlobalDisableMetalWhenIdleSetting;
    session.overrideGlobalDisableMetalWhenIdleSetting = YES;
    [[self tabForSession:session] updateUseMetal];
    session.view.driver.captureDebugInfoForNextFrame = YES;
    session.overrideGlobalDisableMetalWhenIdleSetting = wasOverridingIdleSetting;
    [session.textview requestDelegateRedraw];
}

- (IBAction)zoomOut:(id)sender {
    RLog(@"zoomOut:");
    if (self.currentSession.filter.length) {
        [self.currentSession stopFiltering];
    } else {
        [self replaceSyntheticActiveSessionWithLiveSessionIfNeeded];
    }
}

- (IBAction)zoomOnSelection:(id)sender {
    [_instantReplay zoomOnSelection];
}

- (IBAction)toggleCopyMode:(id)sender {
    PTYSession *session = self.currentSession;
    session.copyMode = !session.copyMode;
}

- (IBAction)copyModeShortcuts:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/documentation-copymode.html"]];
}

- (void)showLiveSession:(PTYSession *)liveSession inPlaceOf:(PTYSession *)syntheticSession {
    [_instantReplay restoreLiveSession:liveSession replacing:syntheticSession];
}

- (void)windowSetFrameTopLeftPoint:(NSPoint)point
{
    [[self window] setFrameTopLeftPoint:point];
}

- (void)windowPerformMiniaturize:(id)sender {
    RLog(@"windowPerformMiniaturize: %@", self);
    [[self window] performMiniaturize:sender];
}

- (void)windowDeminiaturize:(id)sender {
    RLog(@"windowDeminiaturize: %@", self);
    [[self window] deminiaturize:sender];
}

- (void)windowOrderFront:(id)sender
{
    [[self window] orderFront:sender];
}

- (void)windowOrderBack:(id)sender
{
    [[self window] orderBack:sender];
}

- (BOOL)windowIsMiniaturized {
    const BOOL result = [[self window] isMiniaturized];
    DLog(@"windowIsMiniaturized returning %@", @(result));
    return result;
}

- (NSRect)windowFrame
{
    return [[self window] frame];
}

- (NSScreen*)windowScreen
{
    return [[self window] screen];
}

- (IBAction)irPrev:(id)sender {
    [_instantReplay step:-1];
    [_instantReplay refresh];
}

- (IBAction)irNext:(id)sender {
    [_instantReplay step:1];
    [_instantReplay refresh];
}

- (IBAction)stopCoprocess:(id)sender {
    [[self currentSession] stopCoprocess];
}

- (IBAction)runCoprocess:(id)sender {
    [_coprocessSheet present];
}

- (IBAction)addTrigger:(id)sender {
    [self.currentSession textViewAddTrigger:self.currentSession.selectedText ?: @""];
}

- (IBAction)editTriggers:(id)sender {
    [self.currentSession textViewEditTriggers];
}

- (IBAction)enableAllTriggers:(id)sender {
    [self.currentSession setAllTriggersEnabled:YES];
}

- (IBAction)disableAllTriggers:(id)sender {
    [self.currentSession setAllTriggersEnabled:NO];
}

- (void)toggleTriggerEnabled:(id)sender {
    [self.currentSession toggleTriggerEnabledAtIndex:[[sender representedObject] integerValue]];
}

- (IBAction)openPasteHistory:(id)sender {
    [_popupAndGestureCoordinator openPasteHistory];
}

- (IBAction)openAutocomplete:(id)sender {
    [_popupAndGestureCoordinator openAutocomplete];
}

- (void)toggleMaximizeActivePane {
    [self.currentTab toggleMaximizeSession:self.currentTab.activeSession];
}

- (void)newWindowWithBookmarkGuid:(NSString*)guid
{
    [self newWindowWithBookmarkGuidImpl:guid];
}

- (void)newTabWithBookmarkGuid:(NSString *)guid {
    [self newTabWithBookmarkGuidImpl:guid];
}


- (void)recreateTab:(PTYTab *)tab
    withArrangement:(NSDictionary *)arrangement
           sessions:(NSArray *)sessions
             revive:(BOOL)revive {
    [self restorePanesInTab:tab arrangement:arrangement sessions:sessions revive:revive];
}

- (void)addTabWithArrangement:(NSDictionary *)arrangement
                     uniqueId:(int)tabUniqueId
                     sessions:(NSArray *)sessions
                 predecessors:(NSArray *)predecessors {
    [self restoreClosedTab:arrangement uniqueId:tabUniqueId sessions:sessions predecessors:predecessors];
}

// newSession is either a newly created session (if performSetup is YES) or an existing session that is joining a new split pane.
- (BOOL)splitVertically:(BOOL)isVertical
                 before:(BOOL)before
          addingSession:(PTYSession *)newSession
          targetSession:(PTYSession *)targetSession
           performSetup:(BOOL)performSetup {
    return [self splitVerticallyImpl:isVertical
                                before:before
                         addingSession:newSession
                         targetSession:targetSession
                          performSetup:performSetup];
}

- (void)willSplitTmuxPane {
    [self willSplitTmuxPaneImpl];
}

- (void)didFailToSplitTmuxPane {
    [self didFailToSplitTmuxPaneImpl];
}

- (iTermSessionFactory *)sessionFactory {
    if (!_sessionFactory) {
        _sessionFactory = [[iTermSessionFactory alloc] init];
    }
    return _sessionFactory;
}

- (void)asyncSplitVertically:(BOOL)isVertical
                      before:(BOOL)before
                     profile:(Profile *)theBookmark
               targetSession:(PTYSession *)targetSession
                  completion:(void (^)(PTYSession *, BOOL ok))completion
                       ready:(void (^)(PTYSession *, BOOL ok))ready {
    [self asyncSplitVerticallyImpl:isVertical
                            before:before
                           profile:theBookmark
                     targetSession:targetSession
                        completion:completion
                             ready:ready];
}

- (void)tabActiveSessionDidChange {
    [_tabChromeCoordinator tabActiveSessionDidChange];
}

- (NSRect)frameFittingWindowToTabs {
    return [self frameFittingWindowToTabsExcludingTmuxTabs:NO preservingHeight:NO];
}
- (void)fitWindowToTabs {
    [self fitWindowToTabsExcludingTmuxTabs:NO preservingHeight:NO];
}

- (NSRect)frameFittingWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux {
    return [self frameFittingWindowToTabsExcludingTmuxTabs:excludeTmux preservingHeight:NO];
}

- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux {
    [self fitWindowToTabsExcludingTmuxTabs:excludeTmux preservingHeight:NO];
}

typedef NS_ENUM(NSUInteger, PseudoTerminalTabSizeExclusion) {
    PseudoTerminalTabSizeExclusionNone,
    PseudoTerminalTabSizeExclusionTmux,
    PseudoTerminalTabSizeExclusionRegular  // exclude non-tmux
};

- (NSSize)sizeOfLargestTabWithExclusion:(PseudoTerminalTabSizeExclusion)exclusion {
    return [iTermTerminalWindowSizeHelper largestTabSizeInTabs:self.tabs exclusion:exclusion];
}

- (NSRect)frameFittingWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux preservingHeight:(BOOL)preserveHeight {
    return [self frameFittingWindowToTabsExcludingTmuxTabs:excludeTmux
                                          preservingHeight:preserveHeight
                                          sizeOfLargestTab:[self sizeOfLargestTabWithExclusion:excludeTmux ? PseudoTerminalTabSizeExclusionTmux : PseudoTerminalTabSizeExclusionNone]];
}

- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux preservingHeight:(BOOL)preserveHeight {
    [self fitWindowToTabsExcludingTmuxTabs:excludeTmux
                          preservingHeight:preserveHeight
                          sizeOfLargestTab:[self sizeOfLargestTabWithExclusion:excludeTmux ? PseudoTerminalTabSizeExclusionTmux : PseudoTerminalTabSizeExclusionNone]];
}

- (NSRect)frameFittingWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux
                                   preservingHeight:(BOOL)preserveHeight
                                   sizeOfLargestTab:(NSSize)maxTabSize {
    return [self frameFittingWindowToTabsImplExcludingTmuxTabs:excludeTmux
                                              preservingHeight:preserveHeight
                                              sizeOfLargestTab:maxTabSize];
}

- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux
                        preservingHeight:(BOOL)preserveHeight
                        sizeOfLargestTab:(NSSize)maxTabSize {
    [self fitWindowToTabsExcludingTmuxTabsImpl:excludeTmux
                              preservingHeight:preserveHeight
                              sizeOfLargestTab:maxTabSize];
}

- (NSRect)frameFittingWindowToTabSize:(NSSize)tabSize {
    return [self frameFittingWindowToTabSize:tabSize preferredHeight:nil];
}

- (BOOL)fitWindowToTabSize:(NSSize)tabSize {
    return [self fitWindowToTabSize:tabSize preferredHeight:nil];
}

// This is like fitWindowToTabSize but it avoids shrinking the window by less than one cell.
- (void)lazyFitWindowToTabSize:(NSSize)tabSize cellSize:(NSSize)cellSize {
    [self lazyFitWindowToTabSizeImpl:tabSize cellSize:cellSize];
}

// Like fitWindowToTabs but avoids shrinking the window by less than one cell for tmux tabs.
- (void)lazyFitWindowToTabs {
    [self lazyFitWindowToTabsImpl];
}

- (NSRect)frameFittingWindowToTabSize:(NSSize)tabSize preferredHeight:(NSNumber *)preferredHeight {
    return [self frameFittingWindowToTabSizeImpl:tabSize preferredHeight:preferredHeight];
}

// NOTE: The preferred height is respected only if it would be larger than the height the window would
// otherwise be set to and is less than the max height (self.maxFrame.size.height).
- (BOOL)fitWindowToTabSize:(NSSize)tabSize preferredHeight:(NSNumber *)preferredHeight {
    return [self fitWindowToTabSizeImpl:tabSize preferredHeight:preferredHeight];
}

- (IBAction)selectPaneLeft:(id)sender {
    [[self currentTab] selectPaneTowardEdge:NSRectEdgeMinX];
}

- (IBAction)selectPaneRight:(id)sender {
    [[self currentTab] selectPaneTowardEdge:NSRectEdgeMaxX];
}

- (IBAction)selectPaneUp:(id)sender {
    [[self currentTab] selectPaneTowardEdge:NSRectEdgeMinY];
}

- (IBAction)selectPaneDown:(id)sender {
    [[self currentTab] selectPaneTowardEdge:NSRectEdgeMaxY];
}

- (IBAction)movePaneDividerRight:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:1
                                      horizontally:YES];
}

- (IBAction)movePaneDividerLeft:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:-1
                                      horizontally:YES];
}

- (IBAction)movePaneDividerDown:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:1
                                      horizontally:NO];
}

- (IBAction)movePaneDividerUp:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:-1
                                      horizontally:NO];
}

- (void)swapPaneLeft {
    [[self currentTab] swapPaneTowardEdge:NSRectEdgeMinX];
}

- (void)swapPaneRight {
    [[self currentTab] swapPaneTowardEdge:NSRectEdgeMaxX];
}

- (void)swapPaneUp {
    [[self currentTab] swapPaneTowardEdge:NSRectEdgeMinY];
}

- (void)swapPaneDown {
    [[self currentTab] swapPaneTowardEdge:NSRectEdgeMaxY];
}

- (IBAction)addNoteAtCursor:(id)sender {
    [[self currentSession] addNoteAtCursor];
}

- (IBAction)annotateSelection:(id)sender {
    [[self currentSession] addNoteToSelection];
}

- (IBAction)nextMark:(id)sender {
    [[self currentSession] nextMark];
}

- (IBAction)previousMark:(id)sender {
    [[self currentSession] previousMark];
}

- (IBAction)nextAnnotation:(id)sender {
    [[self currentSession] nextAnnotation];
}

- (IBAction)previousAnnotation:(id)sender {
    [[self currentSession] previousAnnotation];
}

- (IBAction)toggleAlertOnNextMark:(id)sender {
    PTYSession *currentSession = [self currentSession];
    currentSession.alertOnNextMark = !currentSession.alertOnNextMark;
}

- (void)sessionWasRemoved
{
    // This works around an apparent bug in NSSplitView that causes dividers'
    // cursor rects to survive after the divider is gone.
    [[self window] resetCursorRects];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermNumberOfSessionsDidChange" object: self userInfo: nil];
}

- (float)minWidth {
    return [self minWidthImpl];
}

- (void)appendTab:(PTYTab*)aTab {
    [self appendTab:aTab openInBackground:NO];
}

- (void)appendTab:(PTYTab*)aTab openInBackground:(BOOL)openInBackground {
    [self insertTab:aTab
            atIndex:[_contentView.tabView numberOfTabViewItems]
   openInBackground:openInBackground];
}

- (void)addTabAtAutomaticallyDeterminedLocation:(PTYTab *)tab {
    [self addTabAtAutomaticallyDeterminedLocation:tab openInBackground:NO];
}

- (void)addTabAtAutomaticallyDeterminedLocation:(PTYTab *)tab
                               openInBackground:(BOOL)openInBackground {
    [self addTabAtAutomaticallyDeterminedLocationImpl:tab openInBackground:openInBackground];
}

- (NSArray<PTYTab *> *)tabs {
    return [self tabsImpl];
}

- (NSDate *)lastResizeTime
{
    return [NSDate dateWithTimeIntervalSince1970:lastResizeTime_];
}

- (BroadcastMode)broadcastMode {
    return _inputBroadcast.broadcastMode;
}

- (void)setBroadcastingSessions:(NSArray<NSArray<PTYSession *> *> *)domains {
    [_inputBroadcast setGroups:domains];
}

- (void)setBroadcastMode:(BroadcastMode)mode {
    RLog(@"setBroadcastMode:%@ self=%@", @(mode), self);
    _inputBroadcast.broadcastMode = mode;
}

- (void)toggleBroadcastingInputToSession:(PTYSession *)session {
    [_inputBroadcast toggleSession:session];
}

- (void)setSplitSelectionMode:(BOOL)mode excludingSession:(PTYSession *)session move:(BOOL)move {
    [self setSplitSelectionModeImpl:mode excludingSession:session move:move];
}

- (IBAction)moveTabLeft:(id)sender {
    NSInteger selectedIndex = [_contentView.tabView indexOfTabViewItem:[_contentView.tabView selectedTabViewItem]];
    NSInteger destinationIndex = selectedIndex - 1;
    [self moveTabAtIndex:selectedIndex toIndex:destinationIndex];
}

- (void)moveTabAtIndex:(NSInteger)selectedIndex toIndex:(NSInteger)destinationIndex {
    [self moveTabAtIndexImpl:selectedIndex toIndex:destinationIndex];
}

- (IBAction)moveTabRight:(id)sender {
    [self moveTabRightImpl];
}

- (IBAction)increaseHeight:(id)sender {
    [self increaseHeightOfSession:self.currentSession];
}

- (IBAction)decreaseHeight:(id)sender {
    [self decreaseHeightOfSession:self.currentSession];
}

- (IBAction)increaseWidth:(id)sender {
    [self increaseWidthOfSession:self.currentSession];
}

- (IBAction)decreaseWidth:(id)sender {
    [self decreaseWidthOfSession:self.currentSession];
}


- (IBAction)increaseHeightOfSession:(PTYSession *)session {
    [self sessionInitiatedResize:session
                           width:session.columns
                          height:session.rows+1];
}

- (IBAction)decreaseHeightOfSession:(PTYSession *)session {
    [self sessionInitiatedResize:session
                           width:session.columns
                          height:session.rows-1];
}

- (IBAction)increaseWidthOfSession:(PTYSession *)session {
    [self sessionInitiatedResize:session
                           width:session.columns+1
                          height:session.rows];
}

- (IBAction)decreaseWidthOfSession:(PTYSession *)session {
    [self sessionInitiatedResize:session
                           width:session.columns-1
                          height:session.rows];

}

// This adjusts the window size to fit tabs by requesting tabs to compute their "ideal" size. The
// ideal size is the smallest size that fits all panes without requiring any to shrink, although some
// may need to grow. For tmux tabs, their existing sizes are preserved exactly and the window grows
// as needed (probably leaving "holes" if there are split panes present).
- (void)fitWindowToIdealizedTabsPreservingHeight:(BOOL)preserveHeight {
    [self fitWindowToIdealizedTabsImpl:preserveHeight];
}

- (void)setDimmingForSession:(PTYSession *)aSession {
    [self setDimmingForSessionImpl:aSession];
}

- (void)setDimmingForSessions
{
    for (PTYSession *aSession in [self allSessions]) {
        [self setDimmingForSession:aSession];
    }
}

- (int)_screenAtPoint:(NSPoint)p {
    return [_screenAndMoveCoordinator screenIndexForPoint:p];
}

- (void)updateWindowNumberVisibility:(NSNotification *)aNotification {
    [self updateWindowNumberVisibilityImpl];
}

- (void)scrollerStyleDidChange:(NSNotification *)notification {
    RLog(@"scrollerStyleDidChange %@", @([NSScroller preferredScrollerStyle]));
    [self scrollerStyleOrRightExtraDidChange];
}

- (void)setWindow:(NSWindow *)window {
    DLog(@"self=%@ %@", self, [NSThread callStackSymbols]);
    [super setWindow:window];
}

- (void)scrollerStyleOrRightExtraDidChange {
    [self scrollerStyleOrRightExtraDidChangeImpl];
}

- (void)refreshTerminal:(NSNotification *)aNotification {
    [self refreshTerminalImpl:aNotification];
}

- (BOOL)rootTerminalViewWindowNumberLabelShouldBeVisible {
    return [_borderAndChromeCoordinator windowNumberLabelShouldBeVisible];
}

- (NSColor *)rootTerminalViewTabBarBackgroundColorIgnoringTabColor:(BOOL)ignoreTabColor {
    // This is for the fake title bar and for the status bar background color.
    return [[iTermTheme sharedInstance] tabBarBackgroundColorForTabColor:ignoreTabColor ? nil : self.currentSession.tabColor
                                                                   style:_contentView.tabBarControl.style
                                                       transparencyAlpha:self.currentSession.textview.transparencyAlpha];
}

- (NSColor *)windowDecorationColor {
    return [_borderAndChromeCoordinator windowDecorationColor];
}

- (NSColor *)rootTerminalViewTabBarTextColorForWindowNumber {
    return [self windowDecorationColor];
}

- (NSColor *)rootTerminalViewTabBarTextColorForTitle {
    return [self windowDecorationColor];
}

- (void)rootTerminalViewDidChangeEffectiveAppearance {
    [self refreshTerminal:nil];
}

- (BOOL)shouldHaveTallTabBar {
    return [_borderAndChromeCoordinator shouldHaveTallTabBar];
}

- (CGFloat)desiredTabBarHeight {
    const CGFloat value = [_borderAndChromeCoordinator desiredTabBarHeight];
    _titlebarAccessoryNanny.defaultHeight = value;
    return value;
}

- (CGFloat)rootTerminalViewHeightOfTabBar:(iTermRootTerminalView *)sender {
    return [self desiredTabBarHeight];
}

- (CGFloat)rootTerminalViewStoplightButtonsOffset:(iTermRootTerminalView *)sender {
    return [_borderAndChromeCoordinator stoplightButtonsOffset];
}

- (NSImage *)rootTerminalViewCurrentTabIcon {
    return self.currentSession.shouldShowTabGraphic ? self.currentSession.tabGraphic : nil;
}

- (NSString *)rootTerminalViewCurrentTabSubtitle {
    return [_borderAndChromeCoordinator tabSubtitleShouldBeVisible] ? self.currentSession.subtitle : nil;
}

- (id<PSMPUAFontProvider>)rootTerminalViewPUAFontProvider {
    return self;
}

#pragma mark - PSMPUAFontProvider

- (NSFont *)fontForPUACodePoint:(UTF32Char)codePoint {
    return [self.currentSession.textview.fontTable fontForPUACodePoint:codePoint];
}

- (BOOL)rootTerminalViewShouldRevealStandardWindowButtons {
    return [self shouldRevealStandardWindowButtons];
}

- (BOOL)shouldRevealStandardWindowButtons {
    return [_borderAndChromeCoordinator shouldRevealStandardWindowButtons];
}

- (void)updateProxyIconVisibility {
    [_tabChromeCoordinator updateProxyIconVisibility];
}

- (BOOL)rootTerminalViewShouldDrawStoplightButtons {
    return [_borderAndChromeCoordinator rootTerminalViewShouldDrawStoplightButtons];
}

- (iTermStatusBarViewController *)rootTerminalViewSharedStatusBarViewController {
    return [self rootTerminalViewSharedStatusBarViewControllerImpl];
}

// Returns YES when the tab bar accessory in fullscreen overlaps the content area.
// This happens when the window uses NSWindowStyleMaskFullSizeContentView, which
// causes the content view to extend under the title bar area.
//
// This is used by tabViewFrameByShrinkingForFullScreenTabBar to determine if
// frame shrinking is needed. It is mutually exclusive with
// rootTerminalViewShouldLeaveEmptyAreaAtTop, which handles the transitional state.
- (BOOL)rootTerminalViewFullScreenTabBarAccessoryOverlapsContent {
    return [self rootTerminalViewFullScreenTabBarAccessoryOverlapsContentImpl];
}

// Returns YES when empty space should be reserved at the top of the content area
// for a tab bar that is "on loan" to the titlebar accessory system but is not
// yet positioned as an accessory.
//
// This handles the transitional state during fullscreen entry/exit when:
// 1. The tab bar control has been borrowed (tabBarControlOnLoan == YES)
// 2. But it's not yet (or no longer) being shown as a titlebar accessory
//
// This is mutually exclusive with tabViewFrameByShrinkingForFullScreenTabBar,
// which handles the case when the tab bar IS a functioning accessory.
- (BOOL)rootTerminalViewShouldLeaveEmptyAreaAtTop {
    return [_borderAndChromeCoordinator rootTerminalViewShouldLeaveEmptyAreaAtTop];
}

// Generally yes, but not when a fake titlebar is shown *and* the window has transparency.
// Fake titlebars need a background because transparent windows won't give you one for free.
- (BOOL)rootTerminalViewShouldHideTabBarBackingWhenTabBarIsHidden {
    return [_borderAndChromeCoordinator rootTerminalViewShouldHideTabBarBackingWhenTabBarIsHidden];
}

- (void)rootTerminalViewWillLayoutSubviews {
    [_borderAndChromeCoordinator rootTerminalViewWillLayoutSubviews];
}

- (void)rootTerminalViewDidLayoutSubviews {
    [self rootTerminalViewDidLayoutSubviewsImpl];
}

- (void)forceUpdateTitlebarSeparator {
    [_borderAndChromeCoordinator forceUpdateTitlebarSeparator];
}

- (VT100GridSize)rootTerminalViewCurrentSessionSize {
    PTYSession *session = self.currentSession;
    VT100GridSize size = VT100GridSizeMake(session.columns, session.rows);
    return size;
}

- (NSString *)rootTerminalViewWindowSizeViewDetailString {
    return [_borderAndChromeCoordinator rootTerminalViewWindowSizeViewDetailString];
}
- (void)updateTabBarStyle {
    [self updateTabBarStyleImpl];
}

- (void)setFrameSize:(NSSize)newSize
{
    [self setFrameSizeImpl:newSize];
}

- (BOOL)enteringLionFullscreen {
    return togglingLionFullScreen_;
}

- (BOOL)exitingLionFullscreen {
    return exitingLionFullscreen_;
}

- (BOOL)isDark {
    return [_borderAndChromeCoordinator isDark];
}

- (BOOL)shouldShowBorder {
    return [_borderAndChromeCoordinator shouldShowBorder];
}

- (BOOL)haveLeftBorder {
    return [_borderAndChromeCoordinator haveLeftBorder];
}

- (BOOL)haveBottomBorder {
    return [_borderAndChromeCoordinator haveBottomBorder];
}

- (BOOL)haveTopBorder {
    return [_borderAndChromeCoordinator haveTopBorder];
}

- (BOOL)haveRightBorderRegardlessOfScrollBar {
    return [_borderAndChromeCoordinator haveRightBorderRegardlessOfScrollBar];
}

- (BOOL)haveRightBorder {
    return [_borderAndChromeCoordinator haveRightBorder];
}

- (BOOL)shouldPlaceStatusBarOutsideTabview {
    return [self shouldPlaceStatusBarOutsideTabviewImpl];
}

- (BOOL)tabBarIsVisibleInTitleBarAccessory {
    return _contentView.tabBarControlOnLoan;
}

// Returns YES during the transitional state when the tab bar is about to stop
// being a titlebar accessory.
//
// This happens when:
// 1. tabBarShouldBeAccessory returns NO (tab bar should NOT be an accessory)
// 2. BUT tabBarControlOnLoan is YES (tab bar IS currently loaned to accessory system)
//
// This transitional state occurs when:
// - Going from 2+ tabs to 1 tab in fullscreen (tab bar will hide)
// - Exiting fullscreen (tab bar will return to normal position)
//
// During this state, we need to compensate in window size calculations because
// the tab bar is still physically present as an accessory but should not be
// counted in the window's decoration size.
//
// See also: rootTerminalViewShouldLeaveEmptyAreaAtTop (handles layout during transition)
// See also: windowDecorationSize (uses this to adjust decoration height)
- (BOOL)shouldCompensateForDisappearingTabBarAccessory {
    return [self shouldCompensateForDisappearingTabBarAccessoryImpl];
}

// Returns the size of the stuff outside the tabview.
- (NSSize)windowDecorationSize {
    return [self windowDecorationSizeImpl];
}

- (void)flagsChanged:(NSEvent *)theEvent
{
    [self flagsChangedImpl:theEvent];
}

// Change position of window widgets.
- (void)repositionWidgets {
    [_contentView layoutSubviews];
}

// Copy state from 'other' to this terminal.
- (void)copySettingsFrom:(PseudoTerminal *)other {
    [self copySettingsFromImpl:other];
}

// Set the session's profile dictionary and initialize its screen and name. Sets the
// window title to the session's name. If size is not nil then the session is initialized to fit
// a view of that size; otherwise the size is derived from the existing window if there is already
// an open tab, or its bookmark's preference if it's the first session in the window.
- (void)setupSession:(PTYSession *)aSession
            withSize:(NSSize *)size {
    [self setupSessionImpl:aSession
                screenSize:[self screenFrame].size
                  withSize:size];
}

- (IBAction)toggleSizeLocked:(id)sender {
    _sizeLocked = !_sizeLocked;
    if (_sizeLocked) {
        // Lock Size and Lock Layout are alternatives; only one applies at a time.
        _layoutLocked = NO;
    }
}

- (BOOL)layoutLocked {
    return _layoutLocked;
}

- (IBAction)toggleLayoutLocked:(id)sender {
    _layoutLocked = !_layoutLocked;
    if (_layoutLocked) {
        // Lock Size and Lock Layout are alternatives; only one applies at a time.
        _sizeLocked = NO;
    }
}

- (IBAction)moveSessionToWindow:(id)sender {
    [[MovePaneController sharedInstance] moveSessionToNewWindow:[self currentSession]
                                                        atPoint:[[self window] convertPointToScreen:NSMakePoint(10, -10)]];

}

- (IBAction)moveSessionToTab:(id)sender {
    NSString *sessionID = [NSString castFrom:[[NSMenuItem castFrom:sender] representedObject]];
    PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:sessionID] ?: self.currentSession;
    [[MovePaneController sharedInstance] moveSessionToTab:session];

}

// Max window frame size that fits on screens.
- (NSRect)maxFrame
{
    return [self maxFrameImpl];
}

// Push a size change to a session (and on to its shell) but clamps the size to
// reasonable minimum and maximum limits.
- (void)safelySetSessionSize:(PTYSession*)aSession rows:(int)rows columns:(int)columns {
    [self safelySetSessionSizeImpl:aSession rows:rows columns:columns];
}

// Adjust the tab's size for a new window size.
- (void)fitTabToWindow:(PTYTab *)aTab {
    NSSize size = [_contentView.tabView contentRect].size;
    PtyLog(@"fitTabToWindow calling setSize for content size of %@", [NSValue valueWithSize:size]);
    [aTab setSize:size];
}

// Add a tab to the tabview.
- (void)insertTab:(PTYTab*)aTab atIndex:(int)anIndex {
    [self insertTab:aTab atIndex:anIndex openInBackground:NO];
}

- (void)insertTab:(PTYTab*)aTab
          atIndex:(int)anIndex
 openInBackground:(BOOL)openInBackground {
    [_tabChromeCoordinator insertTab:aTab atIndex:anIndex openInBackground:openInBackground];
}

- (void)setRestoringWindow:(BOOL)restoringWindow {
    RLog(@"%@ -> %@", @(_restoringWindow), @(restoringWindow));
    DLog(@"%@", [NSThread callStackSymbols]);
    if (_restoringWindow != restoringWindow) {
        _restoringWindow = restoringWindow;
        if (restoringWindow) {
            self.restorableStateDecodePending = YES;
        }
    }
}
// Add a session to the tab view.
- (PTYTab *)insertSession:(PTYSession *)aSession atIndex:(int)anIndex {
    return [self insertSessionImpl:aSession atIndex:anIndex];
}

- (NSString *)undecoratedWindowTitle {
    return [self undecoratedWindowTitleImpl];
}

- (void)setName:(NSString *)theSessionName forSession:(PTYSession *)aSession {
    [aSession didInitializeSessionWithName:theSessionName];
    [aSession setSessionSpecificProfileValues:@{ KEY_NAME: theSessionName }];
}

// Reset all state associated with the terminal.
- (void)reset:(id)sender {
    for (PTYSession *session in [self sessionsToSendBroadcastCommand:TerminalWindowBroadcastCommandReset]) {
        [session userInitiatedReset];
    }
}

- (IBAction)resetCharset:(id)sender {
    [self.currentSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [terminal resetCharset];
    }];
}

// Clear the buffer of the current session (Edit>Clear Buffer).
- (void)clearBuffer:(id)sender {
    for (PTYSession *session in [self sessionsToSendBroadcastCommand:TerminalWindowBroadcastCommandClear]) {
        [session clearBuffer];
    }
}

// Erase the scrollback buffer of the current session.
- (void)clearScrollbackBuffer:(id)sender {
    [[self currentSession] clearScrollbackBuffer];
}

- (IBAction)clearToStartOfSelection:(id)sender {
    [self clearToStartOfSelectionImpl];
}

- (IBAction)clearInstantReplay:(id)sender {
    [self.currentSession clearInstantReplay];
}

- (IBAction)clearToLastMark:(id)sender {
    [self.currentSession.screen clearToLastMark];
}

- (IBAction)saveContents:(id)sender {
    [TerminalTextSaver saveContentsOfTerminal:self];
}

- (IBAction)exportRecording:(id)sender {
    [iTermRecordingCodec exportRecording:self.currentSession window:self.window];
}

- (IBAction)startStopLogging:(id)sender {
    [self startStopLoggingImpl];
}

- (void)addRevivedSession:(PTYSession *)session {
    [self insertSession:session atIndex:[self numberOfTabs]];
    [[self currentTab] numberOfSessionsDidChange];
}


// Returns true if the given menu item is selectable.
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return [_menuValidationCoordinator validateMenuItem:item];
}

- (IBAction)mergeAllWindows:(id)sender {
    [self mergeAllWindowsImpl];
}

- (IBAction)toggleSizeChangesAffectProfile:(id)sender {
    [iTermAdjustFontSizeHelper toggleSizeChangesAffectProfile];
}
- (IBAction)biggerFont:(id)sender {
    [iTermAdjustFontSizeHelper biggerFont:self.currentSession];
}
- (IBAction)smallerFont:(id)sender {
    [iTermAdjustFontSizeHelper smallerFont:self.currentSession];
}
- (IBAction)returnToDefaultSize:(id)sender {
    [iTermAdjustFontSizeHelper returnToDefaultSize:self.currentSession
                                     resetRowsCols:[sender isAlternate]];
}

- (IBAction)toggleAutoComposer:(id)sender {
    [iTermPreferences setBool:![iTermPreferences boolForKey:kPreferenceAutoComposer]
                       forKey:kPreferenceAutoComposer];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermAutoComposerDidChangeNotification
                                                        object:nil];
}

- (IBAction)enableSendInputToAllPanes:(id)sender {
    [self setBroadcastMode:self.broadcastMode == BROADCAST_TO_ALL_PANES ? BROADCAST_OFF : BROADCAST_TO_ALL_PANES];
}

- (IBAction)toggleBroadcastSource:(id)sender {
    [_inputBroadcast toggleSource];
}

- (IBAction)disableBroadcasting:(id)sender {
    [self setBroadcastMode:BROADCAST_OFF];
}

- (IBAction)enableSendInputToAllTabs:(id)sender {
    [self setBroadcastMode:self.broadcastMode == BROADCAST_TO_ALL_TABS ? BROADCAST_OFF : BROADCAST_TO_ALL_TABS];
}

// Push size changes to all sessions so they are all as large as possible while
// still fitting in the window.
- (void)fitTabsToWindow {
    [self fitTabsToWindowImpl];
}

- (void)fitNonTmuxTabsToWindow {
    [self fitNonTmuxTabsToWindowImpl];
}

// Show a dialog confirming close. Returns YES if the window should be closed.
- (BOOL)showCloseWindow {
    return [self showCloseWindowImpl];
}

- (TerminalTabBarView*)tabBarControl
{
    return _contentView.tabBarControl;
}

// Called when the "Close tab" contextual menu item is clicked.
- (void)closeTabContextualMenuAction:(id)sender {
    PTYTab *tabToClose = (PTYTab *)[(NSTabViewItem *)[sender representedObject] identifier];
    if ([self tabView:_contentView.tabView shouldCloseTabViewItem:tabToClose.tabViewItem]) {
        [self closeTab:tabToClose];
    }
}

// togglePinTab: is in PseudoTerminal.swift

- (IBAction)newTabToTheRight:(id)sender {
    [self newTabToTheRightImpl:sender];
}

- (NSUInteger)indexForNewTab {
    return [self indexForNewTabImpl];
}

- (IBAction)duplicateTab:(id)sender {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to duplicate tab");
        return;
    }
    [self createDuplicateOfTab:(PTYTab *)[(NSTabViewItem *)[sender representedObject] identifier]];
}

- (IBAction)duplicateWindow:(id)sender {
    const BOOL lionFullScreen = self.lionFullScreen;
    __weak __typeof(self) weakSelf = self;
    [PseudoTerminal performWhenWindowCreationIsSafeForLionFullScreen:lionFullScreen
                                                               block:^{
        [weakSelf reallyDuplicateWindow];
    }];
}

- (void)reallyDuplicateWindow {
    NSDictionary *arrangement = [self arrangementExcludingTmuxTabs:NO includingContents:NO];
    [[iTermController sharedInstance] tryOpenArrangement:arrangement named:nil asTabsInWindow:nil];
}

- (void)createDuplicateOfTab:(PTYTab *)theTab {
    [self createDuplicateOfTabImpl:theTab];
}

- (void)createDuplicateOfTab:(PTYTab *)theTab inTerminal:(PseudoTerminal *)destinationTerminal {
    [_restorationCoordinator createDuplicateOfTab:theTab inTerminal:destinationTerminal];
}

- (void)saveTabAsWindowArrangement:(id)sender {
    [self saveTabAsWindowArrangementImpl:sender];
}

// These two methods are delicate because -closeTab: won't remove the tab from
// the -tabs array immediately for tmux tabs.
- (void)closeOtherTabs:(id)sender {
    [self closeOtherTabsImpl:sender];
}

- (void)closeTabsToTheRight:(id)sender {
    [self closeTabsToTheRightImpl:sender];
}

- (IBAction)exitWorkgroup:(id)sender {
    [iTermWorkgroupController.instance exitOn:self.currentSession];
}

// Move a tab to a new window due to a context menu selection.
- (void)moveTabToNewWindowContextualMenuAction:(id)sender {
    NSTabViewItem *aTabViewItem = [sender representedObject];
    PTYTab *aTab = [aTabViewItem identifier];
    [self it_moveTabToNewWindow:aTab];
}

- (PseudoTerminal *)it_moveTabToNewWindow:(PTYTab *)aTab {
    return [self moveTabToDetachedWindow:aTab];
}

// Change the tab color to the selected menu color
- (IBAction)changeTabColorToMenuAction:(id)sender {
    [self changeTabColorToMenuActionImpl:sender];
}

- (IBAction)compose:(id)sender {
    [self.currentSession compose];
}

// Close this window.
- (IBAction)closeWindow:(id)sender {
    [[self window] performClose:sender];
}

- (void)reloadBookmarks {
    [_restorationCoordinator reloadBookmarks];
}

- (void)finishReloadBookmarksHotKeyAndToolbelt {
    if (self.isHotKeyWindow) {
        iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
        Profile *profile = profileHotKey.profile;
        if (profile) {
            int screenNumber = [iTermProfilePreferences intForKey:KEY_SCREEN inProfile:profile];
            _windowPositioner.screenNumberFromFirstProfile = screenNumber;
            screenNumber = [PseudoTerminal screenNumberForPreferredScreenNumber:screenNumber
                                                                     windowType:self.windowType
                                                                  defaultScreen:[[self window] screen]];
            [self anchorToScreenNumber:screenNumber];
            RLog(@"Change hotkey window's anchored screen to %@ (isAnchored=%@) for %@",
                 @([_windowPositioner getAnchoredScreenNumber]), @(_windowPositioner.isAnchoredToScreen), self);
        }
    }
    [self updateTouchBarIfNeeded:NO];
    [[_contentView.toolbelt snippetsView] currentSessionDidChange];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSnippetsTagsDidChange object:nil];
}

- (NSArray<PTYSession *> *)allSessions {
    return [self allSessionsImpl];
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wpartial-availability"
- (NSFontPanelModeMask)validModesForFontPanel:(NSFontPanel *)fontPanel
{
    return kValidModesForFontPanel;
}
#pragma clang diagnostic pop

- (BOOL)incrementBadge {
    return [[iTermDockBadgeController sharedInstance] incrementBellCount];
}

- (void)sessionHostDidChange:(PTYSession *)session to:(id<VT100RemoteHostReading>)host {
    if ([self currentSession] == session) {
        [self refreshTools];
    }
}

#pragma mark - iTermTabBarControlViewDelegate

- (BOOL)eligibleForFullScreenTabBarToFlash {
    return [_tabChromeCoordinator eligibleForFullScreenTabBarToFlash];
}

- (BOOL)iTermTabBarShouldFlashAutomatically {
    return [_tabChromeCoordinator tabBarShouldFlashAutomatically];
}

- (void)iTermTabBarWillBeginFlash {
    [_tabChromeCoordinator tabBarWillBeginFlash];
}

- (void)iTermTabBarDidFinishFlash {
    [_tabChromeCoordinator tabBarDidFinishFlash];
}

- (BOOL)iTermTabBarWindowIsFullScreen {
    return self.anyFullScreen;
}

- (BOOL)iTermTabBarCanDragWindow {
    return iTermWindowTypeIsCompact(self.windowType);
}

- (BOOL)iTermTabBarShouldHideBacking {
    return [_tabChromeCoordinator tabBarShouldHideBacking];
}

- (void)iTermTabBarDidUpdateProgressBars {
    [self updateSessionProgressBarVisibility];
}

- (PTYSession *)sessionForDirectoryRecycling {
    return [_restorationCoordinator sessionForDirectoryRecycling];
}

- (void)asyncCreateTabWithProfile:(Profile *)profile
                      withCommand:(NSString *)command
                      environment:(NSDictionary *)environment
                         tabIndex:(NSNumber *)tabIndex
                   didMakeSession:(void (^)(PTYSession *session))didMakeSession
                       completion:(void (^)(PTYSession *, BOOL ok))completion {
    [_restorationCoordinator asyncCreateTabWithProfile:profile
                                           withCommand:command
                                           environment:environment
                                              tabIndex:tabIndex
                                        didMakeSession:didMakeSession
                                            completion:completion];
}

- (PTYSession *)createTabWithProfile:(Profile *)profile
                         withCommand:(NSString *)command
                         environment:(NSDictionary *)environment
                            tabIndex:(NSNumber *)tabIndex
                   previousDirectory:(NSString *)previousDirectory
                              parent:(PTYSession *)parent
                          completion:(void (^)(PTYSession *, BOOL ok))completion {
    return [_restorationCoordinator createTabWithProfile:profile
                                             withCommand:command
                                             environment:environment
                                                tabIndex:tabIndex
                                       previousDirectory:previousDirectory
                                                  parent:parent
                                              completion:completion];
}

- (void)customizeCollectionBehaviorForProfile:(Profile *)profile {
    [self customizeCollectionBehaviorForProfileImpl:profile];
}

- (void)restoreState:(PseudoTerminalState *)state {
    [self restoreArrangement:state.arrangement];
}

- (void)asyncRestoreState:(PseudoTerminalState *)state
                  timeout:(void (^)(NSArray *))timeout
               completion:(void (^)(void))completion {
    [self asyncRestoreArrangement:state.arrangement
                          timeout:timeout
             largeContentProvider:state.largeContentProvider
                       completion:completion];
}

- (void)restoreArrangement:(NSDictionary *)arrangement {
    [_restorationCoordinator restoreArrangement:arrangement];
}

- (void)asyncRestoreArrangement:(NSDictionary *)arrangement
                        timeout:(void (^)(NSArray *))timeout
           largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider
                     completion:(void (^)(void))completion {
    [_restorationCoordinator asyncRestoreArrangement:arrangement
                                             timeout:timeout
                                largeContentProvider:largeContentProvider
                                          completion:completion];
}

- (void)window:(NSWindow *)window didDecodeRestorableState:(NSCoder *)state {
    [_restorationCoordinator didDecodeRestorableState:state];
}

- (void)setRestorableStateDecodePending:(BOOL)restorableStateDecodePending {
    RLog(@"%@ -> %@", @(restorableStateDecodePending), @(restorableStateDecodePending));
    DLog(@"%@", [NSThread callStackSymbols]);
    if (_restorableStateDecodePending != restorableStateDecodePending) {
        _restorableStateDecodePending = restorableStateDecodePending;
        if (!restorableStateDecodePending) {
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermDidDecodeWindowRestorableStateNotification object:self];
        }
    }
}

- (BOOL)allTabsAreTmuxTabs
{
    return [_restorationCoordinator allTabsAreTmuxTabs];
}

- (BOOL)windowRestorationEnabled {
    return [_restorationCoordinator windowRestorationEnabled];
}

- (BOOL)shouldSaveRestorableStateLegacy:(BOOL)legacy {
    return [_restorationCoordinator shouldSaveRestorableStateLegacy:legacy];
}

- (void)window:(NSWindow *)window willEncodeRestorableState:(NSCoder *)state {
    [_restorationCoordinator willEncodeRestorableState:state];
}

- (NSApplicationPresentationOptions)window:(NSWindow *)window
      willUseFullScreenPresentationOptions:(NSApplicationPresentationOptions)proposedOptions {
    return proposedOptions;
}

- (void)addSessionInNewTab:(PTYSession *)session {
    [self addSession:session inTabAtIndex:nil];
}

- (void)addSession:(PTYSession *)session inTabAtIndex:(NSNumber *)tabIndex {
    [self addSessionImpl:session inTabAtIndex:tabIndex];
}

- (void)sessionDidTerminate:(PTYSession *)session {
    [_popupAndGestureCoordinator clearPopupDelegatesForSession:session];
    [[NSNotificationCenter defaultCenter] postNotificationName:kCurrentSessionDidChange object:nil];
    [SessionEditorCoordinator didTerminate:session replacement:self.currentSession];
}

- (IBAction)openSelection:(id)sender {
    [[self currentSession] openSelection];
}

- (void)moveToPreferredScreen {
    [_screenAndMoveCoordinator moveToPreferredScreen];
}

- (IBAction)toggleTmuxPausePane:(id)sender {
    [self.currentSession toggleTmuxPausePane];
}

#pragma mark - Find

// findNext and findPrevious are reversed here because in the search UI next
// goes backwards and previous goes forwards.
// Internally, next=forward and prev=backwards.
- (IBAction)findPrevious:(id)sender {
    [_tabChromeCoordinator findPrevious];
}

- (IBAction)findNext:(id)sender {
    [_tabChromeCoordinator findNext];
}

- (IBAction)jumpToSelection:(id)sender {
    [_tabChromeCoordinator jumpToSelection];
}

#pragma mark - PTYTabDelegate

- (void)tab:(PTYTab *)tab didChangeProcessingStatus:(BOOL)isProcessing {
    [_contentView.tabBarControl setIsProcessing:isProcessing forTabWithIdentifier:tab];
}

- (void)tab:(PTYTab *)tab didChangeIcon:(NSImage *)icon {
    [_contentView.tabBarControl setIcon:icon forTabWithIdentifier:tab];
}

- (void)tab:(PTYTab *)tab didChangeObjectCount:(NSInteger)objectCount {
    [_contentView.tabBarControl setObjectCount:objectCount forTabWithIdentifier:tab];
}

- (void)tabInvalidateProxyIcon:(PTYTab *)tab {
    if (tab == self.currentTab) {
        [self updateProxyIcon];
    }
}

- (void)tabDidChangeGraphic:(PTYTab *)tab shouldShow:(BOOL)shouldShow image:(NSImage *)image {
    [_contentView.tabBarControl graphicDidChangeForTabWithIdentifier:tab];
    [_contentView setWindowTitleIcon:shouldShow ? image : nil];
}

- (void)tabDidChangeTmuxLayout:(PTYTab *)tab {
    [self setWindowTitle];
}

- (void)tabRemoveTab:(PTYTab *)tab {
    [_tabChromeCoordinator tabRemoveTab:tab];
}

- (void)tabKeyLabelsDidChangeForSession:(PTYSession *)session {
    [self updateTouchBarFunctionKeyLabels];
    [self invalidateRestorableState];
}

- (void)tabSessionDidChangeBackgroundColor:(PTYTab *)tab {
    [_tabChromeCoordinator tabSessionDidChangeBackgroundColor:tab];
}

- (void)tab:(PTYTab *)tab didChangeToState:(PTYTabState)newState {
    [_tabChromeCoordinator tab:tab didChangeToState:newState];
}

- (void)tabDidChangeTabStatus:(PTYTab *)tab {
    [_contentView.tabBarControl setNeedsDisplay:YES];
}

- (void)tab:(PTYTab *)tab didSetMetalEnabled:(BOOL)useMetal {
    [self updateContentViewExpectsMetal];
}

- (BOOL)tabCanUseMetal:(PTYTab *)tab reason:(out iTermMetalUnavailableReason *)reason {
    return [_tabChromeCoordinator tabCanUseMetal:tab reason:reason];
}

- (void)tabDidChangeMetalViewVisibility:(PTYTab *)tab {
    [self updateContentViewExpectsMetal];
}

- (void)updateContentViewExpectsMetal {
    [_tabChromeCoordinator updateContentViewExpectsMetal];
}

- (BOOL)tabShouldUseTransparency:(PTYTab *)tab {
    return self.useTransparency;
}

- (BOOL)tabAnyDragInProgress:(PTYTab *)tab {
    return [TerminalTabBarView isAnyDragInProgress];
}

- (void)currentSessionWordAtCursorDidBecome:(NSString *)word {
    [_popupAndGestureCoordinator currentSessionWordAtCursorDidBecome:word];
}

- (void)numberOfSessionsDidChangeInTab:(PTYTab *)tab {
    [self updateSessionProgressBarVisibility];
    if (tab == self.currentTab) {
        [self updateUseTransparency];
    }
}

- (void)tabDidInvalidateStatusBar:(PTYTab *)tab {
    [_contentView layoutSubviews];
}

- (iTermVariables *)tabWindowVariables:(PTYTab *)tab {
    return self.variables;
}

- (void)tabDidSetWindowTitle:(PTYTab *)tab to:(NSString *)title {
    [_tabChromeCoordinator tabDidSetWindowTitle:tab to:title];
}

- (void)tabHasNontrivialJobDidChange:(PTYTab *)tab {
    if (tab == self.currentTab) {
        [self updateDocumentEdited];
    }
}

- (void)updateDocumentEdited {
    [_tabChromeCoordinator updateDocumentEdited];
}

- (NSSize)tabExpectedSize {
    return [_tabChromeCoordinator tabExpectedSize];
}

#pragma mark - Toolbelt

- (void)updateToolbeltAppearance {
    [_toolbeltCoordinator updateToolbeltAppearance];
}

- (void)toolbeltApplyActionToCurrentSession:(iTermAction *)action {
    [self.currentSession applyAction:action];
}

- (pid_t)toolbeltCurrentShellProcessId {
    return [_toolbeltCoordinator currentShellProcessId];
}

- (id<ProcessInfoProvider>)toolbeltCurrentShellProcessInfoProvider {
    return [_toolbeltCoordinator currentShellProcessInfoProvider];
}

- (iTermSessionNoteModel *)toolbeltCurrentSessionNoteModel {
    return [_toolbeltCoordinator currentSessionNoteModel];
}

- (iTermSessionNoteModel *)toolbeltEnsureCurrentSessionNoteModel {
    return [_toolbeltCoordinator ensureCurrentSessionNoteModel];
}

- (NSArray<NSString *> *)currentSnippetTags {
    return [_toolbeltCoordinator currentSnippetTags];
}

#pragma mark - Quick Look panel support

- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel {
    return self.currentSession.quickLookController != nil;
}

- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel {
    [self.currentSession.quickLookController attachToPanel:panel owner:self];
}

- (void)endPreviewPanelControl:(QLPreviewPanel *)panel {
    [iTermQuickLookController endControlOfPanel:panel owner:self];
}

- (void)tabEditActions:(PTYTab *)tab {
    [[PreferencePanel sharedInstance] openToPreferenceWithKey:kPreferenceKeyActions];
}

- (void)tabEditSnippets:(PTYTab *)tab {
    [[PreferencePanel sharedInstance] openToPreferenceWithKey:kPreferenceKeySnippets];
}

- (void)updateBackgroundImage {
    [_appearanceCoordinator updateBackgroundImage];
}

- (void)tab:(PTYTab *)tab
setBackgroundImage:(iTermImageWrapper *)image
       mode:(iTermBackgroundImageMode)imageMode
backgroundColor:(NSColor *)backgroundColor {
    [_appearanceCoordinator tab:tab
             setBackgroundImage:image
                           mode:imageMode
                backgroundColor:backgroundColor];
}

- (void)setSharedBackgroundImage:(iTermImageWrapper *)image
                            mode:(iTermBackgroundImageMode)imageMode
                 backgroundColor:(NSColor *)backgroundColor {
    [_appearanceCoordinator setSharedBackgroundImage:image
                                                mode:imageMode
                                     backgroundColor:backgroundColor];
}

- (iTermImageWrapper *)tabBackgroundImage {
    return [_appearanceCoordinator tabBackgroundImage];
}

- (iTermBackgroundImageMode)tabBackgroundImageMode {
    return [_appearanceCoordinator tabBackgroundImageMode];
}

- (CGFloat)tabBlend {
    return [_appearanceCoordinator tabBlend];
}

- (void)tabActiveSessionDidUpdatePreferencesFromProfile:(PTYTab *)tab {
    [_appearanceCoordinator tabActiveSessionDidUpdatePreferencesFromProfile:tab];
}

- (BOOL)tabIsSwiping {
    return _swipeCoordinator.isSwiping;
}

- (void)tabActiveSessionDidResize:(PTYTab *)tab {
    if (tab == self.currentTab) {
        [_contentView windowDidResize];
    }
}

- (void)tabEndSyntheticSession:(PTYSession *)syntheticSession {
    [self replaceSyntheticSessionWithLiveSessionIfNeeded:syntheticSession];
}

- (void)tab:(PTYTab *)tab didChangePinnedState:(BOOL)pinned { 
    [self _tab:tab didChangePinnedState:pinned];
}


#pragma mark - PSMMinimalTabStyleDelegate

- (NSColor *)minimalTabStyleBackgroundColor {
    DLog(@"Getting bg color for session %@, colormap %@", self.currentSession, self.currentSession.screen.colorMap);
    return self.currentSession.effectiveUnprocessedBackgroundColor;
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    return [_titleCoordinator objectMethodRegistry];
}

- (iTermVariableScope *)objectScope {
    return self.scope;
}

#pragma mark - iTermPresentationControllerManagedWindowController

- (BOOL)presentationControllerManagedWindowControllerIsFullScreen:(out BOOL *)lionFullScreen {
    if (![self anyFullScreen]) {
        *lionFullScreen = NO;
        return NO;
    }
    *lionFullScreen = [self lionFullScreen];
    return YES;
}

- (NSWindow *)presentationControllerManagedWindowControllerWindow {
    return self.window;
}

#pragma mark - iTermSwipeHandler

- (NSString *)swipeIdentifier {
    return _swipeCoordinator.swipeIdentifier;
}

- (BOOL)swipeHandlerShouldBeginNewSwipe {
    return [_swipeCoordinator shouldBeginNewSwipe];
}

- (id)swipeHandlerBeginSessionAtOffset:(CGFloat)offset identifier:(nonnull id)identifier {
    RLog(@"swipeHandlerBeginSessionAtOffset:%@ identifier:%@", @(offset), identifier);
    return [_swipeCoordinator beginSessionAtOffset:offset identifier:identifier];
}

- (iTermSwipeHandlerParameters)swipeHandlerParameters {
    return [_swipeCoordinator parameters];
}

- (void)swipeHandlerSetOffset:(CGFloat)rawOffset forSession:(id)session {
    RLog(@"setOffset:%@ forSession:%@", @(rawOffset), session);
    [_swipeCoordinator setOffset:rawOffset forSession:session];
    DLog(@"After setting frame:\n%@", [self.window.contentView iterm_recursiveDescription]);
}

- (void)swipeHandlerEndSession:(id)session atIndex:(NSInteger)index {
    RLog(@"swipeHandlerEndSession:%@ atIndex:%@", session, @(index));
    [_swipeCoordinator endSession:session atIndex:index];
}

#pragma mark - iTermGraphCodable

- (BOOL)encodeGraphWithEncoder:(iTermGraphEncoder *)encoder {
    // NOTE: The well-formedness check is not in -shouldSaveRestorableState because I'm afraid of
    // breaking something in the legacy code. Once it is gone, it can move in.
    if (![self shouldSaveRestorableStateLegacy:NO] || !_wellFormed) {
        return NO;
    }
    NSArray<PTYTab *> *tabs = [self tabsToEncodeExcludingTmux:YES];
    const BOOL includeContents = [iTermAdvancedSettingsModel restoreWindowContents];
    iTermGraphEncoderAdapter *adapter = [[iTermGraphEncoderAdapter alloc] initWithGraphEncoder:encoder];
    const BOOL commit = [self populateArrangementWithTabs:tabs
                                        includingContents:includeContents
                                                  encoder:adapter];
    [encoder encodeNumber:@(self.window.miniaturized) forKey:TERMINAL_ARRANGEMENT_MINIATURIZED];
    [encoder encodeNumber:@(_sizeLocked) forKey:TERMINAL_ARRANGEMENT_SIZE_LOCKED];
    [encoder encodeNumber:@(_layoutLocked) forKey:TERMINAL_ARRANGEMENT_LAYOUT_LOCKED];
    return commit;
}

#pragma mark - iTermUniquelyIdentifiable

- (NSString *)stringUniqueIdentifier {
    return self.terminalGuid;
}

- (BOOL)applyForceFrameIfNeeded {
    return [self applyForceFrameIfNeededImpl];
}

- (BOOL)shouldPreserveMiniaturizedFrame {
    return [self miniaturizedWindowShouldPreserveFrameUntilDeminiaturized];
}

- (BOOL)displayLayoutWindowChangedDisplay {
    return [_displayLayout windowChangedDisplay];
}

- (void)displayLayoutParametersChanged {
    [_displayLayout displayParametersChanged];
}

- (void)notifyViewsWindowDidMoveToScreen:(NSScreen *)screen {
    [self notifyViewsWindowDidMoveToScreenImpl:screen];
}

- (BOOL)windowPositionerIsAnchoredToScreen {
    return _windowPositioner.isAnchoredToScreen;
}

- (void)clearWindowScreenAnchor {
    [_windowPositioner clearScreenAnchor];
}

- (BOOL)isSizeLocked {
    return _sizeLocked;
}

- (BOOL)currentSessionUsesLegacyScroller {
    return self.currentSession.view.scrollview.isLegacyScroller;
}

- (BOOL)isLayoutLocked {
    return _layoutLocked;
}

- (double)windowPercentageWidth {
    return _percentage.width;
}

- (double)windowPercentageHeight {
    return _percentage.height;
}

- (TerminalWindowBroadcast *)windowInputBroadcast {
    return _inputBroadcast;
}

- (BOOL)validateTabColorMenuItem:(NSMenuItem *)item {
    iTermTabColorMenuItem *colorMenuItem = [iTermTabColorMenuItem castFrom:item];
    colorMenuItem.colorsView.currentColor = self.currentSession.tabColor;
    return self.currentSession != nil;
}

- (NSAppearance *)preferredTabContextMenuAppearance {
    if (self.window.ptyWindow.it_terminalWindowUseMinimalStyle) {
        NSColor *bgColor = [self.window.ptyWindow it_terminalWindowDecorationBackgroundColor];
        NSAppearanceName appearanceName = [TerminalWindowTabContextMenuCoordinator minimalMenuAppearanceNameForPerceivedBrightness:bgColor.perceivedBrightness];
        return [NSAppearance appearanceNamed:appearanceName];
    }
    return self.window.appearance;
}

- (void)setWindowBackgroundColor:(NSColor *)color {
    [self setBackgroundColor:color];
}

- (void)chaseAnchoredScreenIfNeeded {
    [self chaseAnchoredScreenIfNeededImpl];
}

#pragma mark - iTermRestorableWindowController

- (void)didFinishRestoringWindow {
    RLog(@"%@ widthAdjustment=%@", self, @(_screenAndMoveCoordinator.widthAdjustment));
    [_screenAndMoveCoordinator didFinishRestoringWindow];
}

- (NSRect)rectByAdjustingWidth:(NSRect)rect {
    RLog(@"%@: Computing width adjustment for window type %@ rect %@ widthAdjustment %@",
         self, @(self.windowType), NSStringFromRect(rect), @(_screenAndMoveCoordinator.widthAdjustment));
    return [_screenAndMoveCoordinator rectByAdjustingWidth:rect];
}

#pragma mark - Wave 22 Coordinator Bridges

- (BOOL)wasDraggedFromAnotherWindow {
    return wasDraggedFromAnotherWindow_;
}

- (void)setWasDraggedFromAnotherWindow:(BOOL)wasDraggedFromAnotherWindow {
    wasDraggedFromAnotherWindow_ = wasDraggedFromAnotherWindow;
}

- (BOOL)windowNeedsInitialSize {
    return _windowNeedsInitialSize;
}

- (BOOL)excursionPrevented {
    return _excursionPrevented;
}

- (void)setExcursionPrevented:(BOOL)excursionPrevented {
    _excursionPrevented = excursionPrevented;
}

- (NSInteger)previousNumberOfTabs {
    return _previousNumberOfTabs;
}

- (void)setPreviousNumberOfTabs:(NSInteger)previousNumberOfTabs {
    _previousNumberOfTabs = previousNumberOfTabs;
}

- (BOOL)liveResizeState {
    return liveResize_;
}

- (void)setLiveResizeState:(BOOL)liveResizeState {
    liveResize_ = liveResizeState;
}

- (BOOL)zoomingState {
    return zooming_;
}

- (void)setZoomingState:(BOOL)zoomingState {
    zooming_ = zoomingState;
}

- (BOOL)windowDidResizeFlag {
    return _windowDidResize;
}

- (void)setWindowDidResizeFlag:(BOOL)windowDidResizeFlag {
    _windowDidResize = windowDidResizeFlag;
}

- (double)lastResizeTimestamp {
    return lastResizeTime_;
}

- (void)setLastResizeTimestamp:(double)lastResizeTimestamp {
    lastResizeTime_ = lastResizeTimestamp;
}

- (iTermPercentage)windowPercentage {
    return _percentage;
}

- (void)setWindowPercentage:(iTermPercentage)windowPercentage {
    _percentage = windowPercentage;
}

- (BOOL)isTraditionalFullScreen {
    return _fullScreen;
}

- (BOOL)isTogglingFullScreen {
    return togglingFullScreen_;
}

- (BOOL)isSuppressMakeCurrentTerminalNone {
    return _suppressMakeCurrentTerminal == iTermSuppressMakeCurrentTerminalNone;
}

- (int)screenIndexAtPoint:(NSPoint)point {
    return [self _screenAtPoint:point];
}

- (void)copySettingsFromTerminal:(PseudoTerminal *)other {
    [self copySettingsFrom:other];
}

- (void)refreshInstantReplay {
    [_instantReplay refresh];
}

- (void)restorePanesBeforeClosingTab:(PTYTab *)tab {
    [_instantReplay restorePanesBeforeClosingTab:tab];
}

- (void)showHiddenHotKeyWindowIfNeeded {
    iTermProfileHotKey *profileHotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
    if (!profileHotkey.rollingIn && profileHotkey.windowController.weaklyReferencedObject == self) {
        RLog(@"not already rolling in. show it");
        [profileHotkey showHotKeyWindow];
    } else {
        RLog(@"already rolling in or still being created - no need to do anything");
    }
}

- (void)resetTitleCoordinatorPreviousGridSize {
    [_titleCoordinator resetPreviousGridSize];
}

- (void)flushTmuxPostponedTabLayoutChangeIfNeeded {
    [_tmuxCoordinator flushPostponedTabLayoutChangeIfNeeded];
}

#pragma mark - Wave 26 Coordinator Bridges

- (BOOL)closingFlag {
    return _closing;
}

- (void)setClosingFlag:(BOOL)closingFlag {
    _closing = closingFlag;
}

- (BOOL)willCloseFlag {
    return _willClose;
}

- (void)setWillCloseFlag:(BOOL)willCloseFlag {
    _willClose = willCloseFlag;
}

- (BOOL)hasBeenKeySinceActivationFlag {
    return _hasBeenKeySinceActivation;
}

- (void)setHasBeenKeySinceActivationFlag:(BOOL)hasBeenKeySinceActivationFlag {
    _hasBeenKeySinceActivation = hasBeenKeySinceActivationFlag;
}

- (BOOL)windowNeedsInitialSizeFlag {
    return _windowNeedsInitialSize;
}

- (void)setWindowNeedsInitialSizeFlag:(BOOL)windowNeedsInitialSizeFlag {
    _windowNeedsInitialSize = windowNeedsInitialSizeFlag;
}

- (BOOL)isSettingStyleMask {
    return _settingStyleMask;
}

- (iTermWindowType)rawWindowType {
    return _windowType;
}

- (NSInteger)tabViewItemsBeingAddedCount {
    return tabViewItemsBeingAdded;
}

- (BOOL)hasVisiblePopup {
    return [_popupAndGestureCoordinator hasVisiblePopup];
}

- (BOOL)isOpeningPopupWindow {
    return _popupAndGestureCoordinator.isOpeningPopupWindow;
}

- (NSRect)maxFrameRect {
    return self.maxFrame;
}

- (NSWindowStyleMask)computedStyleMask {
    return self.styleMask;
}

- (NSScrollerStyle)scrollerStyleValue {
    return self.scrollerStyle;
}

- (iTermTitlebarAccessoryNanny *)titlebarAccessoryNanny {
    return _titlebarAccessoryNanny;
}

- (iTermWindowShortcutLabelTitlebarAccessoryViewController *)shortcutAccessoryViewController {
    return _shortcutAccessoryViewController;
}

- (NSTitlebarAccessoryViewController *)titleBarAccessoryTabBarViewControllerIfNeeded {
    return [self titleBarAccessoryTabBarViewController];
}

- (NSTitlebarAccessoryViewController *)existingTitleBarAccessoryTabBarViewController {
    return _titleBarAccessoryTabBarViewController;
}

- (void)clearTitleBarAccessoryTabBarViewController {
    _titleBarAccessoryTabBarViewController = nil;
}

- (void)closeAllPopups {
    [_popupAndGestureCoordinator closeAllPopups];
}

- (void)closeInstantReplayIfVisible {
    if (_instantReplay.isVisible) {
        [_instantReplay close];
    }
}

- (void)saveWindowPositionerState {
    [_windowPositioner saveFrame];
    [_windowPositioner saveWindowPosition];
}

- (void)notifyHotKeyWindowWillCloseIfEmpty {
    if (self.isHotKeyWindow && [[self allSessions] count] == 0) {
        iTermProfileHotKey *hotKey =
            [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
        [hotKey windowWillClose];
        [[self window] invalidateRestorableState];
    }
}

- (void)notifyHotKeyControllerOnBecomeKey {
    if (!self.isHotKeyWindow) {
        [[iTermHotKeyController sharedInstance] nonHotKeyWindowDidBecomeKey];
    }
    [[iTermHotKeyController sharedInstance] autoHideHotKeyWindowsExcept:[[iTermHotKeyController sharedInstance] siblingWindowControllersOf:self]];
}

- (BOOL)shouldUpdatePresentationForFullscreenBecomeKey {
    return (![self isHotKeyWindow] ||
            [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] rollingIn] ||
            [[self window] alphaValue] > 0);
}

- (void)autoHideHotKeyWindowsExcludingSiblingsIfNotKeyWindow:(NSWindow *)newKeyWindow {
    NSArray<NSWindowController *> *siblings = [[iTermHotKeyController sharedInstance] siblingWindowControllersOf:self];
    NSWindowController *newKeyWindowController = [newKeyWindow windowController];
    if (![siblings containsObject:newKeyWindowController]) {
        [[iTermHotKeyController sharedInstance] autoHideHotKeyWindows:siblings];
    }
}

- (void)autoHideHotKeyWindowsExcludingSiblingsIfNotMainWindow:(NSWindow *)newMainWindow {
    NSArray<NSWindowController *> *siblings = [[iTermHotKeyController sharedInstance] siblingWindowControllersOf:self];
    NSWindowController *newMainWindowController = [newMainWindow windowController];
    if (![siblings containsObject:newMainWindowController]) {
        [[iTermHotKeyController sharedInstance] autoHideHotKeyWindows:siblings];
    }
}

- (void)notifyControllerWindowWillClose {
    CFAutorelease(CFBridgingRetain(self));
    [[iTermController sharedInstance] terminalWillClose:self];
}

- (void)updateApplicationDelegateMenuItemsOnBecomeKey {
    iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
    [itad updateMaximizePaneMenuItem];
    [itad updateUseTransparencyMenuItem];
}

- (void)scheduleMakeCurrentSessionFirstResponderIfNoPreferred {
    [self performSelector:@selector(makeCurrentSessionFirstResponderIfNoPreferred)
               withObject:nil
               afterDelay:0];
}

- (void)updateWindowNumberVisibilityForAccessory {
    [self updateWindowNumberVisibility:nil];
}

- (void)updateWindowTypeIfNeeded {
    if (self.windowType != _windowType) {
        [self updateWindowType];
    }
}

- (void)safelySetStyleMaskValue:(NSWindowStyleMask)styleMask {
    [self safelySetStyleMask:styleMask];
}

- (void)updateProxyIconForRefresh {
    [self updateProxyIcon];
}

- (void)updateTouchBarForActiveSessionChange {
    [self updateTouchBarIfNeeded:NO];
}

- (CGFloat)heightOfTabBarInRootTerminalView {
    return [self rootTerminalViewHeightOfTabBar:_contentView];
}

- (void)didFinishFullScreenTransitionFailed {
    [self didFinishFullScreenTransitionSuccessfully:NO];
}

- (NSSize)sizeOfLargestTabWithExclusionRaw:(NSUInteger)exclusion {
    return [self sizeOfLargestTabWithExclusion:(PseudoTerminalTabSizeExclusion)exclusion];
}

- (void)returnTabBarControlViewFromAccessory:(NSTitlebarAccessoryViewController *)viewController {
    iTermTabBarAccessoryViewController *accessory = (iTermTabBarAccessoryViewController *)viewController;
    [_contentView returnTabBarControlView:(iTermTabBarControlView *)accessory.realView];
}

#pragma mark - Wave 30 Coordinator Bridges

- (BOOL)restoringWindowFlag {
    return _restoringWindow;
}

- (void)setRestoringWindowFlag:(BOOL)restoringWindowFlag {
    _restoringWindow = restoringWindowFlag;
}

- (BOOL)sizeLockedFlag {
    return _sizeLocked;
}

- (void)setSizeLockedFlag:(BOOL)sizeLockedFlag {
    _sizeLocked = sizeLockedFlag;
}

- (BOOL)layoutLockedFlag {
    return _layoutLocked;
}

- (void)setLayoutLockedFlag:(BOOL)layoutLockedFlag {
    _layoutLocked = layoutLockedFlag;
}

- (BOOL)hideAfterOpeningFlag {
    return hideAfterOpening_;
}

- (void)setHideAfterOpeningFlag:(BOOL)hideAfterOpeningFlag {
    hideAfterOpening_ = hideAfterOpeningFlag;
}

- (BOOL)suppressMakeCurrentTerminalHotkey {
    return (_suppressMakeCurrentTerminal & iTermSuppressMakeCurrentTerminalHotkey) != 0;
}

- (void)setSuppressMakeCurrentTerminalHotkey:(BOOL)flag {
    if (flag) {
        _suppressMakeCurrentTerminal |= iTermSuppressMakeCurrentTerminalHotkey;
    } else {
        _suppressMakeCurrentTerminal &= ~iTermSuppressMakeCurrentTerminalHotkey;
    }
}

- (int)spaceSettingValue {
    return _spaceSetting;
}

- (void)setSpaceSettingValue:(int)spaceSettingValue {
    _spaceSetting = spaceSettingValue;
}

- (NSInteger)tabViewItemsBeingAddedCountMutable {
    return tabViewItemsBeingAdded;
}

- (void)setTabViewItemsBeingAddedCountMutable:(NSInteger)count {
    tabViewItemsBeingAdded = count;
}

- (int)anchoredScreenNumberValue {
    return [_windowPositioner getAnchoredScreenNumber];
}

- (void)setAnchoredScreenNumberValue:(int)screenNumber {
    [_windowPositioner setAnchoredScreenNumber:screenNumber];
}

- (int)screenNumberFromFirstProfileValue {
    return _windowPositioner.screenNumberFromFirstProfile;
}

- (NSRect)oldWindowFrame {
    return oldFrame_;
}

- (CGFloat)currentScrollbarWidth {
    return iTermScrollbarWidth();
}

- (BOOL)isHotkeyWindowTypeNone {
    return _hotkeyWindowType == iTermHotkeyWindowTypeNone;
}

- (BOOL)isWindowMaximizedValue {
    return self.isMaximized;
}

- (int)windowDisplayNumber {
    return number_;
}

- (void)closeAutocompleteIfVisible {
    [_popupAndGestureCoordinator closeAutocompleteIfVisible];
}

- (void)closeInstantReplayWithoutTerminating {
    [self closeInstantReplay:nil orTerminateSession:NO];
}

- (void)closeInstantReplayCoordinator {
    [_instantReplay close];
}

- (void)willLoadArrangementInSizeHelper:(NSDictionary *)arrangement {
    [_windowSizeHelper willLoadArrangement:arrangement];
}

- (void)populateSizeHelperInArrangement:(id)encoder {
    [_windowSizeHelper populateInArrangement:encoder];
}

- (void)restoreToolbeltHidingResizesWindow:(BOOL)flag {
    [_toolbeltCoordinator restoreArrangementStateWithHidingToolbeltShouldResizeWindow:flag];
}

- (BOOL)hidingToolbeltShouldResizeWindowValue {
    return _toolbeltCoordinator.hidingToolbeltShouldResizeWindow;
}

- (void)restoreArrangementFrame:(NSRect)rect windowType:(iTermWindowType)windowType arrangement:(NSDictionary *)arrangement {
    [_restorationCoordinator restoreFrame:rect
                                 windowType:windowType
                                arrangement:arrangement
                                     screen:_screenAndMoveCoordinator
                     preferredScrollerWidth:iTermScrollbarWidth()];
}

- (void)restoreArrangementTabSelection:(NSDictionary *)arrangement {
    [_restorationCoordinator selectTabFromArrangement:arrangement];
}

- (void)restoreArrangementIdentityAndContents:(NSDictionary *)arrangement {
    [_restorationCoordinator restoreIdentityAndContents:arrangement];
}

- (void)setArrangementProfileGUIDInEncoder:(id)encoder {
    iTermProfileHotKey *hotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
    encoder[TERMINAL_ARRANGEMENT_PROFILE_GUID] = hotkey.profile[KEY_GUID];
}

- (void)setArrangementInitialProfileInEncoder:(id)encoder {
    encoder[TERMINAL_ARRANGEMENT_INITIAL_PROFILE] = _initialProfile;
}

- (void)createDuplicateOfTabInDestination:(PTYTab *)tab destination:(PseudoTerminal *)destination {
    [self createDuplicateOfTab:tab inTerminal:destination];
}

- (void)saveAffinitiesLaterForTab:(PTYTab *)tab {
    [self saveAffinitiesLater:tab];
}

- (void)updateTabBarControlStyleFromTheme {
    id<PSMTabStyle> style = [[iTermTheme sharedInstance] tabStyleWithDelegate:self
                                                          effectiveAppearance:self.window.effectiveAppearance];
    [_contentView.tabBarControl setStyle:style];
}

- (void)constrainFrameAfterDeminiaturizationIfNeeded {
    [_screenAndMoveCoordinator constrainFrameAfterDeminiaturizationIfNeeded];
}

- (BOOL)sessionHasScreen:(PTYSession *)session {
    return [session screen] != nil;
}

- (void)fitWindowToTabsExcludingTmux:(BOOL)excludeTmux preservingHeight:(BOOL)preserveHeight {
    [self fitWindowToTabsExcludingTmuxTabs:excludeTmux preservingHeight:preserveHeight];
}

#pragma mark - Wave 35 Coordinator Bridges

- (iTermPercentage)windowPercentageValue {
    return _percentage;
}

- (void)setWindowPercentageValue:(iTermPercentage)windowPercentageValue {
    _percentage = windowPercentageValue;
}

- (NSRect)forceFrameValue {
    return _forceFrame;
}

- (NSTimeInterval)forceFrameUntilValue {
    return _forceFrameUntil;
}

- (BOOL)forceFrameMatchesCurrentScreenConfiguration {
    return [[self screenConfiguration] isEqual:_screenConfigurationAtTimeOfForceFrame];
}

- (BOOL)togglingFullScreenFlag {
    return togglingFullScreen_;
}

- (BOOL)togglingLionFullScreenFlag {
    return togglingLionFullScreen_;
}

- (void)handleFindCursorFlagsChangedWithModifierFlags:(NSUInteger)modifierFlags {
    [_popupAndGestureCoordinator handleFindCursorFlagsChangedWithModifierFlags:modifierFlags];
}

- (void)saveTabAsWindowArrangementForTab:(PTYTab *)tab {
    [_restorationCoordinator saveTabAsWindowArrangement:^NSDictionary * _Nonnull {
        return [self arrangementWithTabs:@[ tab ] includingContents:NO];
    }];
}

- (NSDictionary *)newProfileBasedOnProfile:(NSDictionary *)originalBookmark {
    return [ProfileModel profileForCreatingNewSessionBasedOn:originalBookmark];
}

#pragma mark - Wave 36 Coordinator Bridges

- (void)notifyScreenAndMoveCoordinatorWindowDidChangeScreen {
    [_screenAndMoveCoordinator windowDidChangeScreen];
}

- (NSString *)screenConfigurationAtTimeOfForceFrameDescription {
    return [_screenConfigurationAtTimeOfForceFrame description];
}

@end
