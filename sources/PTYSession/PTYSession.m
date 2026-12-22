#import "PTYSession+Private.h"
#import "PTYSession.h"

#import "CVector.h"
#import "Coprocess.h"
#import "FakeWindow.h"
#import "FutureMethods.h"
#import "ITAddressBookMgr.h"
#import "NSAlert+iTerm.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDate+iTerm.h"
#import "NSDictionary+Profile.h"
#import "NSDictionary+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSHost+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSMenu+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSPasteboard+iTerm.h"
#import "NSScreen+iTerm.h"
#import "NSStringITerm.h"
#import "NSTextField+iTerm.h"
#import "NSThread+iTerm.h"
#import "NSURL+iTerm.h"
#import "NSView+RecursiveDescription.h"
#import "NSView+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PSMMinimalTabStyle.h"
#import "PTYTask+ProcessInfo.h"
#import "PTYTask.h"
#import "PTYTextView+ARC.h"
#import "PTYTextView+MouseHandler.h"
#import "PTYTextView.h"
#import "PTYWindow.h"
#import "PasteContext.h"
#import "PasteEvent.h"
#import "PreferencePanel.h"
#import "ProfilePreferencesViewController.h"
#import "ProfilesColorsPreferencesViewController.h"
#import "ProfilesGeneralPreferencesViewController.h"
#import "NSString+CommonAdditions.h"
#import "SCPFile.h"
#import "SCPPath.h"
#import "SFSymbolEnum.h"
#import "SearchResult.h"
#import "SessionView.h"
#import "TaskNotifier.h"
#import "TerminalFile.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGateway.h"
#import "TmuxLayoutParser.h"
#import "TmuxStateParser.h"
#import "TmuxWindowOpener.h"
#import "Trigger.h"
#import "VT100DCSParser.h"
#import "VT100RemoteHost.h"
#import "VT100Screen+Search.h"
#import "VT100Screen.h"
#import "VT100ScreenConfiguration.h"
#import "VT100ScreenMark.h"
#import "VT100ScreenMutableState+Resizing.h"
#import "VT100ScreenMutableState.h"
#import "VT100Terminal.h"
#import "VT100Token.h"
#import "WindowArrangements.h"
#import "WindowControllerInterface.h"
#import "iTerm.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermActionsModel.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermArrangementKeys.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermBackgroundDrawingHelper.h"
#import "iTermBadgeLabel.h"
#import "iTermBuiltInFunctions.h"
#import "iTermBuriedSessions.h"
#import "iTermCacheableImage.h"
#import "iTermCarbonHotKeyController.h"
#import "iTermCharacterSource.h"
#import "iTermColorMap.h"
#import "iTermColorPresets.h"
#import "iTermCommandRunnerPool.h"
#import "iTermComposerManager.h"
#import "iTermController.h"
#import "iTermDisclosableView.h"
#import "iTermEchoProbe.h"
#import "iTermExpect.h"
#import "iTermExpressionEvaluator.h"
#import "iTermExpressionParser.h"
#import "iTermFindDriver.h"
#import "iTermFindOnPageHelper.h"
#import "iTermFindPasteboard.h"
#import "iTermGCD.h"
#import "iTermGraphicSource.h"
#import "iTermHistogram.h"
#import "iTermHotKeyController.h"
#import "iTermInitialDirectory.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermKeyBindingAction.h"
#import "iTermMalloc.h"
#import "iTermMetalClipView.h"
#import "iTermMetalDriver.h"
#import "iTermMetalGlue.h"
#import "iTermMigrationHelper.h"
#import "iTermMouseCursor.h"
#import "iTermMultiServerJobManager.h"
#import "iTermNaggingController.h"
#import "iTermNotificationCenter.h"
#import "iTermNotificationController.h"
#import "iTermObject.h"
#import "iTermOpenDirectory+MainApp.h"
#import "iTermPasteHelper.h"
#import "iTermPreferences.h"
#import "iTermPowerManager.h"
#import "iTermProcessCache.h"
#import "iTermProfilePreferences.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermRestorableSession.h"
#import "iTermRightGutterPanelRegistry.h"
#import "iTermScriptFunctionCall.h"
#import "iTermSecureKeyboardEntryController.h"
#import "iTermSelection.h"
#import "iTermSemanticHistoryController.h"
#import "iTermSessionFactory.h"
#import "iTermSessionHotkeyController.h"
#import "iTermSessionLauncher.h"
#import "iTermSessionNameController.h"
#import "iTermSessionTitleBuiltInFunction.h"
#import "iTermSetFindStringNotification.h"
#import "iTermSharedImageStore.h"
#import "iTermShortcut.h"
#import "iTermShortcutInputView.h"
#import "iTermSlowOperationGateway.h"
#import "iTermSnippetsModel.h"
#import "iTermStatusBarLayout+tmux.h"
#import "iTermStatusBarLayout.h"
#import "iTermStatusBarUnreadCountController.h"
#import "iTermStatusBarViewController.h"
#import "iTermSwiftyString.h"
#import "iTermSwiftyStringGraph.h"
#import "iTermSwipeTracker.h"
#import "iTermTextExtractor.h"
#import "iTermTheme.h"
#import "iTermThroughputEstimator.h"
#import "iTermTmuxControlModeKeyName.h"
#import "iTermTmuxOptionMonitor.h"
#import "iTermTmuxStatusBarMonitor.h"
#import "iTermURLStore.h"
#import "iTermUpdateCadenceController.h"
#import "iTermUserDefaults.h"
#import "iTermUserDefaultsObserver.h"
#import "iTermVariableReference.h"
#import "iTermVariableScope+Global.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope.h"
#import "iTermWarning.h"
#import "iTermWorkingDirectoryPoller.h"
#import <apr-1/apr_base64.h>
#include <stdlib.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>
#import <CoreFoundation/CoreFoundation.h>

NSString *const PTYSessionDidRepairSavedArrangement = @"PTYSessionDidRepairSavedArrangement";

NSString *const PTYSessionCreatedNotification = @"PTYSessionCreatedNotification";
NSString *const PTYSessionTerminatedNotification = @"PTYSessionTerminatedNotification";
NSString *const PTYSessionRevivedNotification = @"PTYSessionRevivedNotification";
NSString *const iTermSessionWillTerminateNotification = @"iTermSessionDidTerminate";
NSString *const PTYSessionDidResizeNotification = @"PTYSessionDidResizeNotification";
NSString *const PTYSessionDidDealloc = @"PTYSessionDidDealloc";
NSNotificationName const PTYCommandDidExitNotification = @"PTYCommandDidExitNotification";
NSNotificationName const PTYSessionPresentationNameDidChangeNotification = @"PTYSessionPresentationNameDidChangeNotification";


NSString *const PTYCommandDidExitUserInfoKeyCommand = @"Command";
NSString *const PTYCommandDidExitUserInfoKeyExitCode = @"Code";
NSString *const PTYCommandDidExitUserInfoKeyRemoteHost = @"Host";
NSString *const PTYCommandDidExitUserInfoKeyDirectory = @"Directory";
NSString *const PTYCommandDidExitUserInfoKeyDataSource = @"Data Source";
NSString *const PTYCommandDidExitUserInfoKeyStartLine = @"Line";
NSString *const PTYCommandDidExitUserInfoKeyLineCount = @"Count";
NSString *const PTYCommandDidExitUserInfoKeyURL = @"URL";

NSString *const kPTYSessionTmuxFontDidChange = @"kPTYSessionTmuxFontDidChange";

static NSString *PWD_ENVNAME = @"PWD";

// Constants for saved window arrangement keys.
static NSString *const SESSION_ARRANGEMENT_COLUMNS = @"Columns";
static NSString *const SESSION_ARRANGEMENT_ROWS = @"Rows";
NSString *const SESSION_ARRANGEMENT_BOOKMARK = @"Bookmark";
static NSString *const __attribute__((unused)) SESSION_ARRANGEMENT_BOOKMARK_NAME_DEPRECATED = @"Bookmark Name";
NSString *const SESSION_ARRANGEMENT_WORKING_DIRECTORY = @"Working Directory";
NSString *const SESSION_ARRANGEMENT_CONTENTS = @"Contents";
NSString *const SESSION_ARRANGEMENT_TMUX_PANE = @"Tmux Pane";
static NSString *const SESSION_ARRANGEMENT_TMUX_HISTORY = @"Tmux History";
static NSString *const SESSION_ARRANGEMENT_TMUX_ALT_HISTORY = @"Tmux AltHistory";
static NSString *const SESSION_ARRANGEMENT_TMUX_STATE = @"Tmux State";
NSString *const SESSION_ARRANGEMENT_TMUX_TAB_COLOR = @"Tmux Tab Color";
NSString *const SESSION_ARRANGEMENT_IS_TMUX_GATEWAY = @"Is Tmux Gateway";
NSString *const SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME = @"Tmux Gateway Session Name";
NSString *const SESSION_ARRANGEMENT_TMUX_DCS_ID = @"Tmux DCS ID";
static NSString *const SESSION_ARRANGEMENT_CONDUCTOR_DCS_ID = @"Conductor DCS ID";
static NSString *const SESSION_ARRANGEMENT_CONDUCTOR_TREE = @"Conductor Parser Tree";
NSString *const SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID = @"Tmux Gateway Session ID";
static NSString *const __attribute__((unused)) DEPRECATED_SESSION_ARRANGEMENT_DEFAULT_NAME_DEPRECATED = @"Session Default Name";  // manually set name
static NSString *const __attribute__((unused)) DEPRECATED_SESSION_ARRANGEMENT_WINDOW_TITLE_DEPRECATED = @"Session Window Title";  // server-set window name
static NSString *const __attribute__((unused)) DEPRECATED_SESSION_ARRANGEMENT_NAME_DEPRECATED = @"Session Name";  // server-set "icon" (tab) name
NSString *const SESSION_ARRANGEMENT_GUID = @"Session GUID";  // A truly unique ID.
NSString *const SESSION_ARRANGEMENT_STABLE_ID = @"Session Stable ID";  // Reload/restore-durable identity, see iTermStableSessionID.
NSString *const SESSION_ARRANGEMENT_LIVE_SESSION = @"Live Session";  // If zoomed, this gives the "live" session's arrangement.
NSString *const SESSION_ARRANGEMENT_SUBSTITUTIONS = @"Substitutions";  // Dictionary for $$VAR$$ substitutions
NSString *const SESSION_UNIQUE_ID = @"Session Unique ID";  // DEPRECATED. A string used for restoring soft-terminated sessions for arrangements that predate the introduction of the GUID.
NSString *const SESSION_ARRANGEMENT_SERVER_PID = @"Server PID";  // PID for server process for restoration. Only for monoserver.
NSString *const SESSION_ARRANGEMENT_SERVER_DICT = @"Server Dict";  // NSDictionary. Describes server connection. Only for multiserver.
// TODO: Make server report the TTY to us since orphans will end up with a nil tty.
NSString *const SESSION_ARRANGEMENT_TTY = @"TTY";  // TTY name. Used when using restoration to connect to a restored server.
// static NSString *const SESSION_ARRANGEMENT_COMMAND_RANGE_DEPRECATED = @"Command Range";  // VT100GridCoordRange
// Deprecated in favor of SESSION_ARRANGEMENT_SHOULD_EXPECT_PROMPT_MARKS and SESSION_ARRANGEMENT_SHOULD_EXPECT_CURRENT_DIR_UPDATES
static NSString *const SESSION_ARRANGEMENT_SHELL_INTEGRATION_EVER_USED_DEPRECATED = @"Shell Integration Ever Used";  // BOOL

// This really belongs in VT100Screen but it's here for historical reasons.
static NSString *const SESSION_ARRANGEMENT_SHOULD_EXPECT_PROMPT_MARKS = @"Should Expect Prompt Marks";  // BOOL
static NSString *const SESSION_ARRANGEMENT_ALERT_ON_NEXT_MARK = @"Alert on Next Mark";  // BOOL
static NSString *const SESSION_ARRANGEMENT_LOCKED = @"Locked";  // BOOL
static NSString *const SESSION_ARRANGEMENT_COMMANDS = @"Commands";  // Array of strings
static NSString *const SESSION_ARRANGEMENT_CURSOR_GUIDE = @"Cursor Guide";  // BOOL
static NSString *const SESSION_ARRANGEMENT_SELECTION = @"Selection";  // Dictionary for iTermSelection.
static NSString *const SESSION_ARRANGEMENT_APS = @"Automatic Profile Switching";  // Dictionary of APS state.

NSString *const SESSION_ARRANGEMENT_PROGRAM = @"Program";  // Dictionary. See kProgram constants below.
NSString *const SESSION_ARRANGEMENT_ENVIRONMENT = @"Environment";  // Dictionary of environment vars program was run in
NSString *const SESSION_ARRANGEMENT_IS_UTF_8 = @"Is UTF-8";  // TTY is in utf-8 mode
static NSString *const SESSION_ARRANGEMENT_HOTKEY = @"Session Hotkey";  // NSDictionary iTermShortcut dictionaryValue
NSString *const SESSION_ARRANGEMENT_FONT_OVERRIDES = @"Font Overrides";  // Not saved; just used internally when creating a new tmux session.
NSString *const SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES = @"Keyboard Map Overrides";  // Not saved; just used internally when creating a new tmux session.
static NSString *const SESSION_ARRANGEMENT_SHORT_LIVED_SINGLE_USE = @"Short Lived Single Use";  // BOOL
static NSString *const SESSION_ARRANGEMENT_HOSTNAME_TO_SHELL = @"Hostname to Shell";  // NSString -> NSString (example: example.com -> fish)
static NSString *const SESSION_ARRANGEMENT_CURSOR_TYPE_OVERRIDE = @"Cursor Type Override";  // NSNumber wrapping ITermCursorType
NSString *const SESSION_ARRANGEMENT_AUTOLOG_FILENAME = @"AutoLog File Name";  // NSString. New as of 12/4/19
static NSString *const SESSION_ARRANGEMENT_REUSABLE_COOKIE = @"Reusable Cookie";  // NSString.
NSString *const SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS = @"Overridden Fields";  // NSArray<NSString *>
static NSString *const SESSION_ARRANGEMENT_FILTER = @"Filter";  // NSString
static NSString *const SESSION_ARRANGEMENT_SSH_STATE = @"SSH State";  // NSNumber
NSString *const SESSION_ARRANGEMENT_CONDUCTOR = @"Conductor";  // NSString (json)
static NSString *const SESSION_ARRANGEMENT_PENDING_JUMPS = @"Pending Jumps";  // NSArray<NSString *>, optional.
static NSString *const SESSION_ARRANGEMENT_CHANNEL_ID = @"Channel ID";  // NSString
static NSString *const SESSION_ARRANGEMENT_TIMESTAMP_BASELINE = @"Timestamp Baseline"; // NSNumber
static NSString *const SESSION_ARRANGEMENT_TAB_STATUS = @"Tab Status";  // NSDictionary
static NSString *const SESSION_ARRANGEMENT_SESSION_NOTE = @"Session Note";  // NSDictionary (graph-encoded)
NSString *const SESSION_ARRANGEMENT_WORKGROUP = @"Workgroup";  // NSDictionary, opaque to PTYSession. Owned by iTermWorkgroupRestoration. Present on the visible/anchor member of a peer group; embeds the other (buried) members' arrangements so the workgroup can be rebuilt on relaunch.

// Keys for dictionary in SESSION_ARRANGEMENT_PROGRAM
NSString *const kProgramType = @"Type";  // Value will be one of the kProgramTypeXxx constants.
NSString *const kProgramCommand = @"Command";  // For kProgramTypeCommand: value is command to run.
NSString *const kCustomShell = @"Custom Shell";

// Values for kProgramType
NSString *const kProgramTypeShellLauncher = @"Shell Launcher";  // Use ShellLauncher --launch_shell
NSString *const kProgramTypeCommand = @"Command";  // Use command in kProgramCommand
NSString *const kProgramTypeCustomShell = @"Custom Shell";

static NSString *kTmuxFontChanged = @"kTmuxFontChanged";

// Value for SESSION_ARRANGEMENT_TMUX_TAB_COLOR that means "don't use the
// default color from the tmux profile; this tab should have no color."
NSString *const iTermTmuxTabColorNone = @"none";

// Grace period to avoid failing to write anti-idle code when timer runs just before when the code
// should be sent.
static const NSTimeInterval kAntiIdleGracePeriod = 0.1;


NSString *const PTYSessionArrangementOptionsForDuplication = @"PTYSessionArrangementOptionsForDuplication";
NSString *const PTYSessionArrangementOptionsUnlimitedHistory = @"PTYSessionArrangementOptionsUnlimitedHistory";
NSString *const PTYSessionArrangementOptionsArchive = @"PTYSessionArrangementOptionsArchive";
NSString *const PTYSessionArrangementOptionsLargeContentProvider = @"PTYSessionArrangementOptionsLargeContentProvider";
NSString *const PTYSessionArrangementOptionsInhibitRelaunch = @"PTYSessionArrangementOptionsInhibitRelaunch";

static char iTermEffectiveAppearanceKey;

typedef NS_ENUM(NSUInteger, iTermSSHState) {
    // Normal state.
    iTermSSHStateNone,

    // Waiting for conductor just after creating the session with ssh as the command.
    iTermSSHStateProfile,
};


// Background-drawing delegate used when rendering a screenshot. It forwards to the
// session but forces transparency off, so the saved/preview background image is opaque
// (a screenshot has nothing behind it). This matches the tile branch, which also draws
// at full alpha. See -screenshotBackgroundSliceForRect:ofTotalSize:.
@interface iTermScreenshotBackgroundDrawingDelegate : NSObject <iTermBackgroundDrawingHelperDelegate>
@property (nonatomic, weak) PTYSession *session;
@end

@implementation iTermScreenshotBackgroundDrawingDelegate
- (SessionView *)backgroundDrawingHelperView {
    return [self.session.swiftState.displayCoordinator backgroundDrawingHelperView];
}
- (iTermImageWrapper *)backgroundDrawingHelperImage {
    return [self.session.swiftState.displayCoordinator backgroundDrawingHelperImage];
}
- (BOOL)backgroundDrawingHelperUseTransparency {
    return NO;
}
- (CGFloat)backgroundDrawingHelperTransparency {
    return 0;
}
- (iTermBackgroundImageMode)backgroundDrawingHelperBackgroundImageMode {
    return [self.session.swiftState.displayCoordinator backgroundDrawingHelperBackgroundImageMode];
}
- (NSColor *)backgroundDrawingHelperDefaultBackgroundColor {
    return [self.session.swiftState.displayCoordinator backgroundDrawingHelperDefaultBackgroundColor];
}
- (CGFloat)backgroundDrawingHelperBlending {
    return [self.session.swiftState.displayCoordinator backgroundDrawingHelperBlending];
}
@end

@implementation PTYSession {

    NSString *_termVariable;

    // Has the underlying connection been closed?
    BOOL _exited;

    // A view that wraps the textview. It is the scrollview's document. This exists to provide a
    // top margin above the textview.
    TextViewWrapper *_wrapper;

    // Anti-idle timer that sends a character every so often to the host.
    __weak NSTimer *_antiIdleTimer;

    PTYSessionProfileOverrides *_profileOverrides;

    PTYSessionColorOverrides *_colorOverrides;

    // A digital video recorder for this session that implements the instant replay feature. These
    // are non-null while showing instant replay.
    PTYSessionReplay *_replay;

    // Set only if this is not a live session (we are showing instant replay). Is a pointer to the
    // hidden live session while looking at the past.
    PTYSession *_liveSession;

    iTermPasswordInputDebouncer *_passwordInputDebouncer;

    // If not nil, we're aggregating text to append to a pasteboard. The pasteboard will be
    // updated when this is set to nil.
    TerminalClipboardCapture *_terminalClipboard;

    iTermTailFindController *_tailFindController;


    PTYSessionCommandSelection *_commandSelection;

    // Decides whether a command left the kitty keyboard protocol enabled behind it. See 13032.
    PTYSessionShellCommands *_shellCommands;

    // In order to correctly draw a tiled background image, we must first draw
    // it into an image the size of the session view, and then blit from it
    // onto the background of whichever view needs a background. This ensures
    // the tessellation is consistent.
    NSImage *_patternedImage;

    PTYSessionMouseReporting *_mouseReporting;

    // Has the user or an escape code change the cursor guide setting?
    // If so, then the profile setting will be disregarded.
    BOOL _cursorGuideSettingHasChanged;

    // Moving average of time between bell rings
    PTYSessionBell *_bellMonitor;

    // Session should auto-restart after the pipe breaks.
    PTYSessionLifecycle *_taskLifecycle;

    // Synthetic sessions are used for "zoom in" and DVR, and their closing cannot be undone.
    BOOL _synthetic;

    // Touch bar labels for function keys.
    PTYSessionKeyLabels *_keyLabelState;

    PTYSessionHostCoordinator *_hostCoordinator;

    uint32_t _autoLogId;

    iTermSessionModeHandler *_modeHandler;

    // Absolute line number where touchbar status changed.

    iTermUpdateCadenceController *_cadenceController;

    iTermMetalGlue *_metalGlue;

    iTermVariables *_userVariables;
    PTYSessionProfileApplication *_profileApplication;
    iTermSwiftyString *_autoNameSwiftyString;
    PTYSessionBackgroundImageSource *_backgroundImageSource;

    iTermSessionTabStatus *_tabStatus;

    iTermBackgroundDrawingHelper *_backgroundDrawingHelper;
    // Used to render the background behind a screenshot with transparency forced off.
    // Held strongly because iTermBackgroundDrawingHelper's delegate is weak.
    iTermBackgroundDrawingHelper *_screenshotBackgroundDrawingHelper;
    iTermScreenshotBackgroundDrawingDelegate *_screenshotBackgroundDrawingDelegate;

    iTermVariableReference *_jobPidRef;


    iTermVariableScope *_variablesScope;


    TerminalSessionPrinter *_printer;

    BOOL _titleDirty;
    // May be stale, but allows us to update titles fast after an OSC 0/1/2
    iTermProcessInfo *_lastProcessInfo;
    iTermNaggingController *_naggingController;
    // If nonnil, gives the GUID of the session from the arrangement that created it. Often this
    // will differ from its real GUID. It only serves to find the session in the arrangement to
    // make repairs.
    NSString *_arrangementGUID;

    iTermEventTriggerEvaluator *_eventTriggerEvaluator;

    BOOL _initializationFinished;

    // Have we finished loading the address book and color map initially?
    BOOL _profileInitialized;
    iTermUserDefaultsObserver *_disableTransparencyInKeyWindowObserver;
    VT100MutableScreenConfiguration *_config;

    iTermSSHState _sshState;
    NSMutableArray<iTermSSHReconnectionInfo *> *_pendingJumps;

    BOOL _promptStateAllowsAutoComposer;
    NSArray<ScreenCharArray *> *_desiredComposerPrompt;

    PTYSessionReportRecovery *_reportRecovery;

}

+ (NSMapTable<NSString *, PTYSession *> *)sessionMap {
    static NSMapTable *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSPointerFunctionsOptions weakWeak = (NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPersonality);
        map = [[NSMapTable alloc] initWithKeyOptions:weakWeak
                                        valueOptions:weakWeak
                                            capacity:1];
    });
    return map;
}

+ (void)registerBuiltInFunctions {
    [iTermSessionTitleBuiltInFunction registerBuiltInFunction];
    [iTermSessionNameBuiltInFunction registerBuiltInFunction];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    assert(NO);
    return [self initSynthetic:NO];
}

- (instancetype)initSynthetic:(BOOL)synthetic {
    self = [super init];
    if (self) {
        DLog(@"Begin initialization of new PTYsession %p", self);
        _autoLogId = arc4random();

        // The new session won't have the move-pane overlay, so just exit move pane
        // mode.
        [[MovePaneController sharedInstance] exitMovePaneMode];
        _swiftState = [[PTYSessionSwiftState alloc] initWithSession:self];
        _terminalClipboard = [[TerminalClipboardCapture alloc] initWithOwner:self];
        _printer = [[TerminalSessionPrinter alloc] initWithSession:self];
        _mouseReporting = [[PTYSessionMouseReporting alloc] initWithDestination:self];
        _bellMonitor = [[PTYSessionBell alloc] initWithOutput:self announcements:_swiftState.announcementCoordinator];
        _backgroundImageSource = [[PTYSessionBackgroundImageSource alloc] initWithTarget:self];
        _colorOverrides = [[PTYSessionColorOverrides alloc] initWithSession:self];
        _modeHandler = [[iTermSessionModeHandler alloc] init];
        _modeHandler.delegate = _swiftState.inputModeCoordinator;

        _passwordInputDebouncer = [[iTermPasswordInputDebouncer alloc] init];

        _lastOutputIgnoringOutputAfterResizing = _swiftState.activityAndCadenceCoordinator.lastInput;
        _pasteHelper = [[iTermPasteHelper alloc] init];
        _pasteHelper.delegate = _swiftState.pasteCoordinator;

        // Allocate screen, shell, and terminal objects
        _shell = [[PTYTask alloc] init];
        // Allocate a guid. If we end up restoring from a session during startup this will be replaced.
        _guid = [NSString uuid];
        [[PTYSession sessionMap] setObject:self forKey:_guid];
        // Allocate the durable stable identifier. Unlike guid it is not rotated
        // by replaceTerminatedShellWithNewInstance (so it is durable across shell
        // restarts); when restoring from an arrangement it is replaced by the
        // saved value (see sessionFromArrangement:), so it is durable across app
        // restarts too.
        _stableID = [[iTermStableSessionID generate] copy];

        _screen = [[VT100Screen alloc] init];
        _commandSelection = [[PTYSessionCommandSelection alloc] initWithScreen:_screen];
        NSParameterAssert(_shell != nil && _screen != nil);

        _profileOverrides = [[PTYSessionProfileOverrides alloc] init];
        _profileApplication = [[PTYSessionProfileApplication alloc] init];

        _variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextSession
                                                       owner:self];
        // Alias for legacy paths
        [self.variablesScope setValue:_variables forVariableNamed:@"session" weak:YES];
        _userVariables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                           owner:self];
        _userVariables.isUserWritable = YES;
        [self.variablesScope setValue:_userVariables forVariableNamed:@"user"];

        NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
        dateFormatter.dateFormat = @"yyyyMMdd_HHmmss";
        [self.variablesScope setValue:[dateFormatter stringFromDate:_swiftState.activityAndCadenceCoordinator.creationDate]
                     forVariableNamed:iTermVariableKeySessionCreationTimeString];
        [self.variablesScope setValue:[@(_autoLogId) stringValue] forVariableNamed:iTermVariableKeySessionAutoLogID];
        [self.variablesScope setValue:_guid forVariableNamed:iTermVariableKeySessionID];
        [self.variablesScope setValue:@"" forVariableNamed:iTermVariableKeySessionSelection];
        [self.variablesScope setValue:@0 forVariableNamed:iTermVariableKeySessionSelectionLength];
        [self.variablesScope setValue:@NO forVariableNamed:iTermVariableKeySessionShowingAlternateScreen];
        [self.variablesScope setValue:NSHomeDirectory() forVariableNamed:iTermVariableKeySessionHomeDirectory];
        [self.variablesScope setValue:@0 forVariableNamed:iTermVariableKeySSHIntegrationLevel];
        self.variablesScope.shell = [self bestGuessAtUserShellWithPath:NO];
        self.variablesScope.uname = [self bestGuessAtUName];
        self.variablesScope.isBroadcastSource = NO;

        _variables.primaryKey = iTermVariableKeySessionID;
        _jobPidRef = [[iTermVariableReference alloc] initWithPath:iTermVariableKeySessionJobPid
                                                           vendor:self.variablesScope];
        __weak __typeof(self) weakSelf = self;
        _jobPidRef.onChangeBlock = ^{
            [weakSelf jobPidDidChange];
        };
        _passwordInputDebouncer.onRecheck = ^{
            [weakSelf updateDisplayBecause:@"password input debounce expired"];
        };

        [_autoNameSwiftyString invalidate];
        _autoNameSwiftyString = [[iTermSwiftyString alloc] initWithScope:self.variablesScope
                                                              sourcePath:iTermVariableKeySessionAutoNameFormat
                                                         destinationPath:iTermVariableKeySessionAutoName
                                                      sideEffectsAllowed:NO];
        _autoNameSwiftyString.observer = ^NSString *(NSString * _Nonnull newValue, NSError *error) {
            if ([weakSelf checkForCyclesInSwiftyStrings]) {
                weakSelf.variablesScope.autoNameFormat = @"[Cycle detected]";
            }
            return newValue;
        };

        assert(_screen.syncDistributor != nil);
        _activityCounter = @0;
        _directoryTracker = [[iTermSessionDirectoryTracker alloc] initWithVariablesScope:self.variablesScope];
        _directoryTracker.delegate = _swiftState.profileAndLoggingCoordinator;
        _hostnameToShell = [[NSMutableDictionary alloc] init];
        _automaticProfileSwitcher = [[iTermAutomaticProfileSwitcher alloc] initWithDelegate:_swiftState.profileAndLoggingCoordinator];
        _cadenceController = [[iTermUpdateCadenceController alloc] init];
        _cadenceController.delegate = _swiftState.displayCoordinator;

        _keyLabelState = [[PTYSessionKeyLabels alloc] init];
        _nameController = [[iTermSessionNameController alloc] init];
        _nameController.delegate = _swiftState.profileAndLoggingCoordinator;
        _metalGlue = [[iTermMetalGlue alloc] init];
        _metalGlue.delegate = _swiftState.metalCoordinator;
        _metalGlue.screen = _screen;
        _disableTransparencyInKeyWindowObserver = [[iTermUserDefaultsObserver alloc] init];
        [_disableTransparencyInKeyWindowObserver observeKey:kPreferenceKeyDisableTransparencyForKeyWindow block:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf useTransparencyDidChange];
            });
        }];
        _expect = [[iTermExpect alloc] initDry:YES];
        _reportRecovery = [[PTYSessionReportRecovery alloc] initWithScreen:_screen
                                                                   expect:_expect
                                                            announcements:_swiftState.announcementCoordinator];
        _taskLifecycle = [[PTYSessionLifecycle alloc] initWithSession:self recovery:_reportRecovery];
        _eventTriggerEvaluator = [[iTermEventTriggerEvaluator alloc] initWithSessionDescription:_guid];
        __weak VT100Screen *weakScreen = _screen;
        _eventTriggerEvaluator.fireTriggerHandler = ^(Trigger *trigger, NSArray<NSString *> *capturedStrings, BOOL useInterpolation) {
            [weakScreen fireEventTrigger:trigger capturedStrings:capturedStrings useInterpolation:useInterpolation];
        };
        // Lets the variable-changed match type observe session variables.
        _eventTriggerEvaluator.variableScope = self.genericScope;
        _hostCoordinator = [[PTYSessionHostCoordinator alloc] initWithSession:self
                                                                    triggers:_eventTriggerEvaluator
                                                            directoryTracker:_directoryTracker
                                                                    recovery:_reportRecovery];
        _shellCommands = [[PTYSessionShellCommands alloc] initWithSession:self
                                                                selection:_commandSelection
                                                                 triggers:_eventTriggerEvaluator
                                                              interaction:_swiftState.interactionCoordinator];
        _sshState = iTermSSHStateNone;
        [iTermCPUUtilization instanceForSessionID:_guid];
        _channelClients = [[NSMutableArray alloc] init];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(coprocessChanged)
                                                     name:kCoprocessStatusChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(foregroundJobAncestorsDidChange:)
                                                     name:iTermProcessCacheForegroundJobAncestorsDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(sessionContentsChanged:)
                                                     name:@"iTermTabContentsChanged"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(synchronizeTmuxFonts:)
                                                     name:kTmuxFontChanged
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(terminalFileShouldStop:)
                                                     name:kTerminalFileShouldStopNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(profileSessionNameDidEndEditing:)
                                                     name:kProfileSessionNameDidEndEditing
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(sessionHotkeyDidChange:)
                                                     name:kProfileSessionHotkeyDidChange
                                                   object:nil];
        // Detach before windows get closed. That's why we have to use the
        // iTermApplicationWillTerminate notification instead of
        // NSApplicationWillTerminate, since this gets run before the windows
        // are released.
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationWillTerminate:)
                                                     name:iTermApplicationWillTerminate
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(savedArrangementWasRepaired:)
                                                     name:PTYSessionDidRepairSavedArrangement
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowWillStartLiveResize:)
                                                     name:NSWindowWillStartLiveResizeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowDidEndLiveResize:)
                                                     name:NSWindowDidEndLiveResizeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(tmuxWillKillWindow:)
                                                     name:iTermTmuxControllerWillKillWindow
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidResignActive:)
                                                     name:NSApplicationDidResignActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(refreshTerminal:)
                                                     name:kRefreshTerminalNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(metalClipViewWillScroll:)
                                                     name:iTermMetalClipViewWillScroll
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(alertOnMarksinOffscreenSessionsDidChange:)
                                                     name:iTermDidToggleAlertOnMarksInOffscreenSessionsNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowDidMiniaturize:)
                                                     name:@"iTermWindowWillMiniaturize"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(autoComposerDidChange:)
                                                     name:iTermAutoComposerDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(broadcastDomainsDidChange:)
                                                     name:iTermBroadcastDomainsDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(graphicSourceDidReload:)
                                                     name:iTermGraphicSourceDidReloadNotification
                                                   object:nil];
        [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                               selector:@selector(activeSpaceDidChange:)
                                                                   name:NSWorkspaceActiveSpaceDidChangeNotification
                                                                 object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:iTermPreferences.tabStyleDidChangeNotification
                                                   object:nil];
        [NSApp addObserver:self
                forKeyPath:@"effectiveAppearance"
                   options:NSKeyValueObservingOptionNew
                   context:&iTermEffectiveAppearanceKey];

        [_swiftState.findCoordinator observeFindPasteboard];

        if (!synthetic) {
            [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionCreatedNotification object:self];
        }
        _swiftState.alertCoordinator.profileDidChange = YES;
        _config = [[VT100MutableScreenConfiguration alloc] init];
        [self sync];
        DLog(@"Done initializing new PTYSession %@", self);
    }
    return self;
}

ITERM_WEAKLY_REFERENCEABLE

- (void)dealloc {
    [NSApp removeObserver:self forKeyPath:@"effectiveAppearance"];
    NSString *guid = [_guid copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionDidDealloc object:guid];
    });
    if (_textview.delegate == self) {
        _textview.delegate = nil;
    }
    [_swiftState.logging stop];
    [_tailFindController stopTailFind];  // This frees the substring in the tail find context, if needed.
    _shell.delegate = nil;
    _pasteHelper.delegate = nil;
    _metalGlue.delegate = nil;
    [_swiftState.pasteCoordinator detach];
    [_antiIdleTimer invalidate];
    TerminalFileDownload *download = _download;
    _download = nil;
    [download stop];
    [download endOfData];
    [_pasteHelper abort];
    [_swiftState.terminalUpload discard];
    [iTermCPUUtilization setInstance:nil forSessionID:_guid];
    _passwordInputDebouncer.onRecheck = nil;
    [_swiftState.tmuxMonitorCoordinator invalidateAll];
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    [_swiftState.findCoordinator cancelAsyncFilter];
}

- (NSString *)description {
    NSString *synthetic = _synthetic ? @" Synthetic" : @"";
    return [NSString stringWithFormat:@"<%@: %p %dx%d metal=%@ id=%@%@>",
            [self class], self, [_screen width], [_screen height], @(self.useMetal), _guid, synthetic];
}

- (void)didFinishInitialization {
    DLog(@"didFinishInitialization");
    [_directoryTracker poll];
    _initializationFinished = YES;
    if ([self.variablesScope valueForVariableName:iTermVariableKeySessionUsername] == nil) {
        [self.variablesScope setValue:NSUserName() forVariableNamed:iTermVariableKeySessionUsername];
    }
    if ([self.variablesScope valueForVariableName:iTermVariableKeySessionHostname] == nil) {
        NSString *const name = [NSHost fullyQualifiedDomainName];
        if ([self.variablesScope valueForVariableName:iTermVariableKeySessionHostname] == nil) {
            [self.variablesScope setValue:name forVariableNamed:iTermVariableKeySessionHostname];
        }
    }
    if (_desiredComposerPrompt) {
        DLog(@"Delayed reveal of prompt");
        NSArray<ScreenCharArray *> *prompt = _desiredComposerPrompt;
        _desiredComposerPrompt = nil;
        [self screenRevealComposerWithPrompt:prompt];
    }
}

- (void)setGuid:(NSString *)guid {
    if ([NSObject object:guid isEqualToObject:_guid]) {
        return;
    }
    if (_guid) {
        [[PTYSession sessionMap] removeObjectForKey:_guid];
    }
    iTermPublisher<NSNumber *> *previousPublisher = [[iTermCPUUtilization instanceForSessionID:_guid] publisher];
    _guid = [guid copy];
    [[iTermCPUUtilization instanceForSessionID:_guid] setPublisher:previousPublisher];
    [self sync];
    [[PTYSession sessionMap] setObject:self forKey:_guid];
    [self.variablesScope setValue:_guid forVariableNamed:iTermVariableKeySessionID];
}

- (void)takeStatusBarViewControllerFrom:(PTYSession *)donorSession {
    [_swiftState.statusBarCoordinator takeViewControllerFrom:donorSession.swiftState.statusBarCoordinator];
}

- (void)willRetireSyntheticSession:(PTYSession *)syntheticSession {
    [self takeStatusBarViewControllerFrom:syntheticSession];
}

- (void)setLiveSession:(PTYSession *)liveSession {
    assert(liveSession != self);
    if (liveSession) {
        assert(!_liveSession);
        _synthetic = YES;
        [self takeStatusBarViewControllerFrom:liveSession];
    } else if (_liveSession) {
        CFAutorelease(CFBridgingRetain(_liveSession));
    }
    _liveSession = liveSession;
}

- (DVR *)dvr {
    return _replay.recording;
}

- (DVRDecoder *)dvrDecoder {
    return _replay.decoder;
}

- (void)setDvr:(DVR *)dvr liveSession:(PTYSession *)liveSession {
    _screen.dvr = nil;
    _replay = [[PTYSessionReplay alloc] initWithRecording:dvr];
    const long long last = dvr.lastTimeStamp;
    if (last) {
        (void)[_replay seek:last inSession:self];
    }
}

- (void)setNeedsDisplay:(BOOL)needsDisplay {
    [_wrapper setNeedsDisplay:needsDisplay];
}

- (id<ExternalSearchResultsController>)externalSearchResultsController {
    return _textview;
}

- (void)clearInstantReplay {
    _replay = nil;
    [_screen.dvr clear];
}

- (void)irAdvance:(int)direction {
    [PTYSessionReplay advance:direction inSession:self];
}

- (long long)irSeekToAtLeast:(long long)timestamp {
    return [_replay seek:timestamp inSession:self];
}

- (void)appendLinesInRange:(NSRange)rangeOfLines fromSession:(PTYSession *)source {
    assert(source != self);
    _modeHandler.mode = iTermSessionModeDefault;

    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [source.screen enumerateLinesInRange:rangeOfLines
                                       block:^(int i,
                                               ScreenCharArray *sca,
                                               iTermImmutableMetadata metadata,
                                               BOOL *stopPtr) {
            screen_char_t continuation = sca.continuation;
            if (i + 1 == NSMaxRange(rangeOfLines)) {
                continuation = (screen_char_t){ 0 };
                continuation.code = EOL_SOFT;
            }
            [mutableState appendScreenChars:sca.line
                                     length:sca.length
                     externalAttributeIndex:iTermImmutableMetadataGetExternalAttributesIndex(metadata)
                               continuation:continuation
                                   rtlFound:metadata.rtlFound
                              lineAttribute:metadata.lineAttribute];
        }];
    }];
}

- (void)setCopyMode:(BOOL)copyMode {
    [_textview removePortholeSelections];
    _modeHandler.mode = copyMode ? iTermSessionModeCopy : iTermSessionModeDefault;
}

- (BOOL)copyMode {
    return _modeHandler.mode == iTermSessionModeCopy;
}

- (void)moveToolbarTo:(PTYSession *)destination {
    // The toolbar items and poller are owned by the shared workgroup
    // peer port, so the only thing that needs to happen is reparenting
    // the physical toolbar view onto the destination's SessionView.
    [self.view moveToolbarTo:destination.view];
}

- (NSArray<iTermSessionToolbarItem *> *)desiredToolbarItems {
    if (self.workgroupInstance) {
        return [self.workgroupInstance toolbarItemsFor:self];
    }
    return nil;
}

- (BOOL)sessionModeConsumesEvent:(NSEvent *)event {
    return [_modeHandler wouldHandleEvent:event];
}

- (void)coprocessChanged {
    [_textview requestDelegateRedraw];
}

+ (void)drawArrangementPreview:(NSDictionary *)arrangement frame:(NSRect)frame dark:(BOOL)dark {
    Profile *theBookmark =
    [[ProfileModel sharedInstance] bookmarkWithGuid:arrangement[SESSION_ARRANGEMENT_BOOKMARK][KEY_GUID]];
    if (!theBookmark) {
        theBookmark = [arrangement objectForKey:SESSION_ARRANGEMENT_BOOKMARK];
    }
    NSColor *color = [iTermProfilePreferences colorForKey:KEY_BACKGROUND_COLOR
                                                     dark:dark
                                                  profile:theBookmark];
    [color set];
    NSRectFill(frame);
}

- (void)setSizeFromArrangement:(NSDictionary*)arrangement {
    [self setSize:VT100GridSizeMake([[arrangement objectForKey:SESSION_ARRANGEMENT_COLUMNS] intValue],
                                    [[arrangement objectForKey:SESSION_ARRANGEMENT_ROWS] intValue])];
}

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure {
    return closure(arrangement);
}

+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator {
    return mutator(arrangement);
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                  settingCustomLocale:(NSString *)lang {
    return [PTYSessionArrangementProfile repairArrangement:arrangement customLocale:lang];
}

+ (void)finishInitializingArrangementOriginatedSession:(PTYSession *)aSession
                                           arrangement:(NSDictionary *)arrangement
                                       arrangementName:(NSString *)arrangementName
                                      attachedToServer:(BOOL)attachedToServer
                                    partialAttachments:(NSDictionary *)partialAttachments
                                              delegate:(id<PTYSessionDelegate>)delegate
                                    didRestoreContents:(BOOL)didRestoreContents
                                           needDivorce:(BOOL)needDivorce
                                            objectType:(iTermObjectType)objectType
                                           sessionView:(SessionView *)sessionView
                                   shouldEnterTmuxMode:(BOOL)shouldEnterTmuxMode
                                                 state:(NSDictionary *)state
                                     tmuxDCSIdentifier:(NSString *)tmuxDCSIdentifier
                                        missingProfile:(BOOL)missingProfile {
    if (needDivorce) {
        [aSession divorceAddressBookEntryFromPreferences];
        [aSession sessionProfileDidChange];
    }

    // This is done after divorce out of paranoia, since it will modify the profile.
    NSDictionary *shortcutDictionary = arrangement[SESSION_ARRANGEMENT_HOTKEY];
    if (shortcutDictionary) {
        [[iTermSessionHotkeyController sharedInstance] setShortcut:[iTermShortcut shortcutWithDictionary:shortcutDictionary]
                                                        forSession:aSession];
        [aSession setSessionSpecificProfileValues:@{ KEY_SESSION_HOTKEY: shortcutDictionary }];
    }

    [aSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        TmuxHistory *history = [arrangement objectForKey:SESSION_ARRANGEMENT_TMUX_HISTORY];
        if (history) {
            [mutableState setHistory:history];
        }
        history = [arrangement objectForKey:SESSION_ARRANGEMENT_TMUX_ALT_HISTORY];
        if (history) {
            [mutableState setAltScreen:history.data];
        }
    }];
    [PTYSessionArrangementState restorePresentation:arrangement session:aSession attached:attachedToServer];

    if (didRestoreContents && attachedToServer) {
        [aSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
            if (arrangement[SESSION_ARRANGEMENT_SHELL_INTEGRATION_EVER_USED_DEPRECATED]) {
                // Legacy migration path
                const BOOL shellIntegrationEverUsed = [arrangement[SESSION_ARRANGEMENT_SHELL_INTEGRATION_EVER_USED_DEPRECATED] boolValue];
                mutableState.shouldExpectPromptMarks = shellIntegrationEverUsed;
            } else {
                mutableState.shouldExpectPromptMarks = [arrangement[SESSION_ARRANGEMENT_SHOULD_EXPECT_PROMPT_MARKS] boolValue];
            }
        }];
    }

    aSession->_textview.timestampBaseline = [arrangement[SESSION_ARRANGEMENT_TIMESTAMP_BASELINE] doubleValue];
    aSession->_channelUID = [arrangement[SESSION_ARRANGEMENT_CHANNEL_ID] copy];
    NSArray *commands = [NSArray castFrom:arrangement[SESSION_ARRANGEMENT_COMMANDS]];
    if (commands) {
        [aSession->_shellCommands restoreHistory:commands];
    }
    [PTYSessionArrangementState restoreClippings:arrangement session:aSession];
    [aSession.directoryTracker restoreFromArrangement:arrangement];

    if (arrangement[SESSION_ARRANGEMENT_APS]) {
        aSession.automaticProfileSwitcher =
        [[iTermAutomaticProfileSwitcher alloc] initWithDelegate:aSession.swiftState.profileAndLoggingCoordinator
                                                     savedState:arrangement[SESSION_ARRANGEMENT_APS]];
    }
    if (didRestoreContents) {
        aSession->_sshState = [arrangement[SESSION_ARRANGEMENT_SSH_STATE] unsignedIntegerValue];
    }
    aSession.cursorTypeOverride = arrangement[SESSION_ARRANGEMENT_CURSOR_TYPE_OVERRIDE];
    NSDictionary *tabStatusDict = arrangement[SESSION_ARRANGEMENT_TAB_STATUS];
    if (tabStatusDict) {
        aSession->_tabStatus = [iTermSessionTabStatus fromArrangementDictionary:tabStatusDict
                                                                       sessionID:aSession.guid];
        if (aSession->_tabStatus) {
            [[iTermSessionStatusController instance] tabStatusDidChange:aSession->_tabStatus];
        }
    }
    NSDictionary *sessionNoteDict = [NSDictionary castFrom:arrangement[SESSION_ARRANGEMENT_SESSION_NOTE]];
    if (sessionNoteDict) {
        aSession.sessionNoteModel = [iTermSessionNoteModel fromArrangement:sessionNoteDict];
    }
    if (didRestoreContents && attachedToServer) {
        if (arrangement[SESSION_ARRANGEMENT_ALERT_ON_NEXT_MARK]) {
            aSession->_alertOnNextMark = [arrangement[SESSION_ARRANGEMENT_ALERT_ON_NEXT_MARK] boolValue];
        }
        if (arrangement[SESSION_ARRANGEMENT_LOCKED]) {
            aSession->_locked = [arrangement[SESSION_ARRANGEMENT_LOCKED] boolValue];
        }
        if (arrangement[SESSION_ARRANGEMENT_CURSOR_GUIDE]) {
            aSession.textview.highlightCursorLine = [arrangement[SESSION_ARRANGEMENT_CURSOR_GUIDE] boolValue];
        }
        [aSession.directoryTracker recordLastRemoteHost:aSession.screen.lastRemoteHost];
    }

    // Clear any stale send-modifier state from the arrangement before applying
    // tmux state, so that setTmuxState: (which may set sendModifiers[4] from
    // pane_key_mode) is not subsequently wiped out by the reset.
    if (!attachedToServer) {
        [aSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                                         VT100ScreenMutableState *mutableState,
                                                         id<VT100ScreenDelegate> delegate) {
            [terminal resetKeyReportingModeLocally];
        }];
    }
    if (state) {
        [aSession setTmuxState:state];
    }
    NSDictionary *liveArrangement = [NSDictionary castFrom:arrangement[SESSION_ARRANGEMENT_LIVE_SESSION]];
    if (liveArrangement) {
        SessionView *liveView = [[SessionView alloc] initWithFrame:sessionView.frame];
        liveView.driver.dataSource = aSession->_metalGlue;
        aSession.textview.cursorVisible = NO;
        [delegate session:aSession setLiveSession:[self sessionFromArrangement:liveArrangement
                                                                         named:nil
                                                                        inView:liveView
                                                                  withDelegate:delegate
                                                                 forObjectType:objectType
                                                            partialAttachments:partialAttachments
                                                                       options:aSession.isArchive ? @{ PTYSessionArrangementOptionsArchive: @YES } : nil]];
    }
    if (shouldEnterTmuxMode) {
        // Restored a tmux gateway session.
        [aSession startTmuxMode:tmuxDCSIdentifier];
        [aSession.tmuxController sessionChangedTo:arrangement[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME]
                                        sessionId:[arrangement[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID] intValue]];
        [aSession kickOffTmuxForRestoration:YES];
    }
    if (missingProfile) {
        NSDictionary *arrangementProfile = arrangement[SESSION_ARRANGEMENT_BOOKMARK];
        if (arrangementProfile) {
            if (arrangementProfile[KEY_NAME] == nil ||
                arrangementProfile[KEY_GUID] == nil) {
                [aSession.naggingController offerToFixSessionWithBrokenArrangementProfileIn:arrangementName
                                                                                       guid:arrangement[SESSION_ARRANGEMENT_GUID]];
            }
        }
    }
    NSString *path = [aSession.screen workingDirectoryOnLine:aSession.screen.numberOfScrollbackLines + aSession.screen.cursorY - 1];
    [aSession.variablesScope setValue:path forVariableNamed:iTermVariableKeySessionPath];

    [aSession.nameController setNeedsUpdate];
    [aSession.nameController updateIfNeeded];
    [aSession->_swiftState.naggingCoordinator setOriginatingArrangement:[arrangement copy]
                                                                   name:[arrangementName copy]];
}

- (void)didFinishRestoration {
    if ([_foundingArrangement[SESSION_ARRANGEMENT_FILTER] length] > 0) {
        [self.delegate session:self setFilter:_foundingArrangement[SESSION_ARRANGEMENT_FILTER]];
    }
    if (_sessionNoteModel.hasContent) {
        [_view restoreSessionNoteWithModel:_sessionNoteModel];
    }
}

- (PTYSession *)newSessionForChannelID:(NSString *)channelID command:(NSString *)command {
    NSDictionary *arrangement = [PTYSession arrangementForChannelID:channelID
                                                            profile:self.profile
                                                   workingDirectory:self.variablesScope.path
                                                               size:self.screen.size];
    PTYSession *session = [PTYSession sessionFromArrangement:arrangement
                                                       named:command
                                                      inView:[[SessionView alloc] initWithFrame:self.view.frame]
                                                withDelegate:nil
                                               forObjectType:iTermPaneObject
                                          partialAttachments:nil
                                                     options:nil];
    return session;
}

+ (PTYSession *)sessionFromArrangement:(NSDictionary *)arrangement
                                 named:(NSString *)arrangementName
                                inView:(SessionView *)sessionView
                          withDelegate:(id<PTYSessionDelegate>)delegate
                         forObjectType:(iTermObjectType)objectType
                    partialAttachments:(NSDictionary *)partialAttachments
                               options:(NSDictionary *)options {
    RLog(@"Restoring session from arrangement");

    PTYSessionArrangementProfile *restoredProfile = [[PTYSessionArrangementProfile alloc] initWithArrangement:arrangement];
    Profile *theBookmark = restoredProfile.profile;
    PTYSession *aSession = [[PTYSession alloc] initSynthetic:NO];
    aSession.foundingArrangement = [arrangement dictionaryByRemovingObjectForKey:SESSION_ARRANGEMENT_CONTENTS];
    aSession.view = sessionView;
    aSession.swiftState.geometryAndBindingsCoordinator.savedGridSize = VT100GridSizeMake(MAX(1, [arrangement[SESSION_ARRANGEMENT_COLUMNS] intValue]),
                                                                                         MAX(1, [arrangement[SESSION_ARRANGEMENT_ROWS] intValue]));
    [sessionView setFindDriverDelegate:aSession];
    // set our preferences
    [aSession setProfile:theBookmark];

    [aSession setScreenSize:[sessionView frame].size parent:[delegate realParentWindow]];

    // Note: tmux panes are deliberately not seeded with focus reporting here. Each pane's
    // emulator enables focus reporting only when its foreground app emits DECSET 1004 (which
    // tmux forwards in %output), matching non-tmux sessions. Previously we force-enabled focus
    // reporting on every pane whenever the tmux server had focus-events on, which injected stray
    // focus reports into panes whose apps never asked for them (issue 12933).

    NSDictionary *state = [arrangement objectForKey:SESSION_ARRANGEMENT_TMUX_STATE];
    if (state) {
        // For tmux tabs, get the size from the arrangement instead of the containing view because
        // it helps things to line up correctly.
        [aSession setSizeFromArrangement:arrangement];
    }
    [aSession setPreferencesFromAddressBookEntry:theBookmark];
    [aSession loadInitialColorTableAndResetCursorGuide];
    aSession.delegate = delegate;

    PTYSessionArrangementProgram *savedProgram = [[PTYSessionArrangementProgram alloc] initWithArrangement:arrangement];
    aSession.swiftState.launchProgram = savedProgram;
    if (arrangement[SESSION_ARRANGEMENT_PENDING_JUMPS]) {
        aSession->_pendingJumps = [[[NSArray castFrom:arrangement[SESSION_ARRANGEMENT_PENDING_JUMPS]] mapWithBlock:^id _Nullable(id  _Nonnull data) {
            return [[iTermSSHReconnectionInfo alloc] initWithData: data];
        }] mutableCopy];
    }

    aSession.shortLivedSingleUse = [arrangement[SESSION_ARRANGEMENT_SHORT_LIVED_SINGLE_USE] boolValue];
    aSession.hostnameToShell = [arrangement[SESSION_ARRANGEMENT_HOSTNAME_TO_SHELL] mutableCopy];
    [aSession.variablesScope setValue:[aSession bestGuessAtUserShellWithPath:NO] forVariableNamed:iTermVariableKeyShell];
    const BOOL isArchive = options[PTYSessionArrangementOptionsArchive] != nil;
    aSession->_isArchive = isArchive;

    PTYSessionRestoration *restoration =
    [[PTYSessionRestoration alloc] initWithSession:aSession
                                       arrangement:arrangement
                                        startingUp:[iTermController sharedInstance].startingUp];
    aSession->_arrangementGUID = restoration.guid;
    if (restoration.adoptIdentity) {
        aSession.guid = restoration.guid;
        NSString *stableID = [PTYSession stableIDInArrangement:arrangement];
        if (stableID) {
            aSession.stableID = stableID;
        }
    }
    __weak id<PTYSessionDelegate> weakDelegate = delegate;
    [restoration resolveSession:aSession arrangement:arrangement options:options attachments:partialAttachments
                     completion:^(PTYSession *current) {
        [self restoreSession:current
                    fromPlan:restoration
                 arrangement:arrangement
                       named:arrangementName
                  objectType:objectType
                    delegate:current.delegate ?: weakDelegate
                     profile:restoredProfile
                     options:options
          partialAttachments:partialAttachments];
    }];
    return aSession;
}

+ (void)restoreSession:(PTYSession *)aSession
              fromPlan:(PTYSessionRestoration *)restoration
           arrangement:(NSDictionary *)arrangement
                 named:(NSString *)arrangementName
            objectType:(iTermObjectType)objectType
              delegate:(id<PTYSessionDelegate>)delegate
               profile:(PTYSessionArrangementProfile *)restoredProfile
               options:(NSDictionary *)options
    partialAttachments:(NSDictionary *)partialAttachments {
    aSession->_abortBury = restoration.abortBury;
    SessionView *sessionView = aSession.view;
    NSDictionary *state = arrangement[SESSION_ARRANGEMENT_TMUX_STATE];
    if (restoration.restoreContents) {
        [aSession setContentsFromLineBufferDictionary:restoration.contents
                             includeRestorationBanner:restoration.needsLaunch
                                           reattached:restoration.attached
                                            isArchive:aSession.isArchive
                                 largeContentProvider:options[PTYSessionArrangementOptionsLargeContentProvider]];
    }
    if (!arrangement[SESSION_ARRANGEMENT_TMUX_PANE]) {
        [aSession->_keyLabelState restoreFrom:arrangement updateStatusLine:restoration.restoreContents cursorLine:^int64_t {
            return [aSession keyLabelCursorLine];
        }];
    }
    if (restoration.needsLaunch) {
        [aSession resetForRelaunch];
    }

    if (arrangement[SESSION_ARRANGEMENT_SELECTION]) {
        [aSession.textview.selection setFromDictionaryValue:arrangement[SESSION_ARRANGEMENT_SELECTION]
                                                      width:aSession.screen.width
                                    totalScrollbackOverflow:aSession.screen.totalScrollbackOverflow];
    }
    [aSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState restoreInitialSizeWithDelegate:delegate];
    }];
    [aSession.swiftState.displayCoordinator updateMarksMinimapRangeOfVisibleLines];

    [PTYSessionArrangementState restoreLastPrompt:arrangement session:aSession];

    // If this session was the visible/anchor member of a workgroup peer
    // group, hand the opaque descriptor to the restoration coordinator;
    // it rebuilds the peer group (adopting the embedded buried members)
    // once the window/tab finishes restoring.
    NSDictionary *workgroupState = arrangement[SESSION_ARRANGEMENT_WORKGROUP];
    if (workgroupState && !aSession.isArchive) {
        [iTermWorkgroupRestoration registerForRestorationWithSession:aSession
                                                              state:workgroupState];
    }

    [restoration resumeSession:aSession arrangement:arrangement named:arrangementName type:objectType completion:^{
        [self finishInitializingArrangementOriginatedSession:aSession
                                                 arrangement:arrangement
                                             arrangementName:arrangementName
                                            attachedToServer:restoration.attached
                                          partialAttachments:partialAttachments
                                                    delegate:delegate
                                          didRestoreContents:restoration.restoreContents
                                                 needDivorce:restoredProfile.needsDivorce
                                                  objectType:objectType
                                                 sessionView:sessionView
                                         shouldEnterTmuxMode:restoration.shouldEnterTmuxMode
                                                       state:state
                                           tmuxDCSIdentifier:arrangement[SESSION_ARRANGEMENT_TMUX_DCS_ID]
                                              missingProfile:restoredProfile.missingProfile];
        [aSession didFinishInitialization];
    }];
}

// WARNING: This leaves the screen with the wrong size! Call -restoreInitialSize afterwards.
- (void)setContentsFromLineBufferDictionary:(NSDictionary *)dict
                   includeRestorationBanner:(BOOL)includeRestorationBanner
                                 reattached:(BOOL)reattached
                                  isArchive:(BOOL)isArchive
                       largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    [_screen restoreFromDictionary:dict
          includeRestorationBanner:includeRestorationBanner
                        reattached:reattached
                         isArchive:isArchive
              largeContentProvider:largeContentProvider];
    [_screen enumeratePortholes:^(id<PortholeMarkReading> immutableMark) {
        [[PortholeRegistry instance] registerKey:immutableMark.uniqueIdentifier
                                         forMark:immutableMark];
        id<Porthole> porthole = [_textview hydratePorthole:immutableMark];
        if (!porthole) {
            [_screen mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
                [mutableState.mutableIntervalTree removeObject:immutableMark.progenitor];
            }];
        } else {
            [self.textview addPorthole:porthole];
        }
    }];
    id<VT100RemoteHostReading> lastRemoteHost = _screen.lastRemoteHost;
    if (lastRemoteHost) {
        NSString *pwd = [_screen workingDirectoryOnLine:_screen.numberOfLines];
        [self screenCurrentHostDidChange:lastRemoteHost
                                     pwd:pwd
                       viaSSHIntegration:NO];
    }

    const BOOL enabled = _screen.terminalSoftAlternateScreenMode;
    const BOOL showing = _screen.showingAlternateScreen;
    [self screenSoftAlternateScreenModeDidChangeTo:enabled showingAltScreen:showing];
    // Do this to force the hostname variable to be updated.
    [self currentHost];
}

- (void)showOrphanAnnouncement {
    // Jiggle in case this is an ssh session that needs to be recovered, and also to force a redraw
    // if possible since there won't be any content. We aren't typically attached yet so set
    // jiggleUponAttach to force it to happen eventually.
    [self jiggle];
    _swiftState.geometryAndBindingsCoordinator.jiggleUponAttach = YES;
    [self.naggingController didRestoreOrphan];
}

// Session specific methods
- (BOOL)setScreenSize:(NSSize)size parent:(id<WindowControllerInterface>)parent {
    _modeHandler.mode = iTermSessionModeDefault;
    _screen.delegate = self;
    if ([iTermAdvancedSettingsModel showLocationsInScrollbar] && [iTermAdvancedSettingsModel showMarksInScrollbar]) {
        _screen.intervalTreeObserver = _swiftState.displayCoordinator;
    }

    // Allocate the root per-session view.
    if (!_view) {
        self.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        self.view.driver.dataSource = _metalGlue;
        [_swiftState.displayCoordinator initializeMarksMinimap];
        [_view setFindDriverDelegate:self];
    }

    _view.scrollview.hasVerticalRuler = [parent scrollbarShouldBeVisible];

    // Allocate a text view
    NSSize aSize = [_view.scrollview contentSize];
    _wrapper = [[TextViewWrapper alloc] initWithFrame:NSMakeRect(0, 0, aSize.width, aSize.height)];

    _textview = [[PTYTextView alloc] initWithFrame:NSMakeRect(0,
                                                              [iTermPreferences topBottomMargins],
                                                              aSize.width,
                                                              aSize.height)];
    _textview.colorMap = _screen.colorMap;
    _textview.keyboardHandler.keyMapper = _swiftState.inputModeCoordinator.keyMapper;
    _view.mainResponder = _textview;
    _view.searchResultsMinimapViewDelegate = _textview.findOnPageHelper;
    _metalGlue.textView = _textview;
    [_textview setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
    [_textview setFontTable:[iTermFontTable fontTableForProfile:_profile]
          horizontalSpacing:[iTermProfilePreferences doubleForKey:KEY_HORIZONTAL_SPACING inProfile:_profile]
            verticalSpacing:[iTermProfilePreferences doubleForKey:KEY_VERTICAL_SPACING inProfile:_profile]];
    [self setTransparency:[[_profile objectForKey:KEY_TRANSPARENCY] floatValue]];
    [self setTransparencyAffectsOnlyDefaultBackgroundColor:[[_profile objectForKey:KEY_TRANSPARENCY_AFFECTS_ONLY_DEFAULT_BACKGROUND_COLOR] boolValue]];

    [_wrapper addSubview:_textview];
    const int vmargin = [iTermPreferences topBottomMargins];
    [_textview setFrame:NSMakeRect(0, vmargin, aSize.width, aSize.height - vmargin)];

    // assign terminal and task objects
    // Pause token execution in case the caller needs to modify terminal state before it starts running.
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        iTermTokenExecutorUnpauser *unpauser = [mutableState pauseTokenExecution];
        dispatch_async(dispatch_get_main_queue(), ^{
            DLog(@"unpause %@", terminal);
            [unpauser unpause];
        });
        [_screen setTerminalEnabled:YES];
        _shell.delegate = _taskLifecycle;
        [self.variablesScope setValue:_shell.tty forVariableNamed:iTermVariableKeySessionTTY];
        [self.variablesScope setValue:@(_screen.terminalMouseMode) forVariableNamed:iTermVariableKeySessionMouseReportingMode];

        // initialize the screen
        // TODO: Shouldn't this take the scrollbar into account?
        NSSize contentSize = [PTYScrollView contentSizeForFrameSize:aSize
                                            horizontalScrollerClass:nil
                                              verticalScrollerClass:parent.scrollbarShouldBeVisible ? [[_view.scrollview verticalScroller] class] : nil
                                                         borderType:_view.scrollview.borderType
                                                        controlSize:NSControlSizeRegular
                                                      scrollerStyle:_view.scrollview.scrollerStyle
                                                         rightExtra:self.desiredRightExtra];

        int width = (contentSize.width - [iTermPreferences sideMargins]*2) / [_textview charWidth];
        int height = (contentSize.height - [iTermPreferences topBottomMargins]*2) / [_textview lineHeight];
        [_screen destructivelySetScreenWidth:width
                                      height:height
                                mutableState:mutableState];
        [self.variablesScope setValuesFromDictionary:@{ iTermVariableKeySessionColumns: @(width),
                                                        iTermVariableKeySessionRows: @(height) }];
    }];

    [_textview setDataSource:_screen];
    [_textview setDelegate:self];
    // useTransparency may have just changed.
    [self invalidateBlend];
    [_view.scrollview setDocumentView:_wrapper];
    [_view.scrollview setDocumentCursor:[iTermMouseCursor mouseCursorOfType:iTermMouseCursorTypeIBeam]];
    [_view.scrollview setLineScroll:[_textview lineHeight]];
    [_view.scrollview setPageScroll:2 * [_textview lineHeight]];
    [_view.scrollview setHasVerticalScroller:[parent scrollbarShouldBeVisible]];

    _antiIdleCode = 0;
    [_antiIdleTimer invalidate];
    _antiIdleTimer = nil;
    _newOutput = NO;
    [_view updateScrollViewFrame];
    [self useTransparencyDidChange];

    [self updateMetalDriver];

    return YES;
}

- (void)prepareParserForRestoration:(NSDictionary *)arrangement gateway:(BOOL)gateway {
    NSString *json = [NSString castFrom:arrangement[SESSION_ARRANGEMENT_CONDUCTOR]];
    if (json) {
        iTermConductor *conductor = [iTermConductor newConductorWithJSON:json delegate:_swiftState.sshCoordinator];
        [self replaceSSHConductorWith:conductor removeChannelClients:NO];
        if (conductor) {
            [_swiftState.sshCoordinator updateVariablesFromConductor];
        }
    }
    NSData *data = _conductor ? [NSData castFrom:arrangement[SESSION_ARRANGEMENT_CONDUCTOR_TREE]] : nil;
    NSDictionary *tree = data ? [NSDictionary it_fromKeyValueCodedData:data] : nil;
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *state, id<VT100ScreenDelegate> delegate) {
        if (gateway) {
            [terminal.parser startTmuxRecoveryModeWithID:arrangement[SESSION_ARRANGEMENT_TMUX_DCS_ID]];
        }
        if (tree) {
            [terminal.parser startConductorRecoveryModeWithID:arrangement[SESSION_ARRANGEMENT_CONDUCTOR_DCS_ID]
                                                        tree:tree];
        }
    }];
}

// Orphan adoption completes asynchronously.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
            completion:(void (^)(BOOL))completion {
    [_taskLifecycle attachToServer:serverConnection completion:completion];
}

- (void)updateSizeAfterAttach {
    [_shell.winSizeController setGridSize:_screen.size
                                viewSize:_screen.viewSize
                             scaleFactor:self.backingScaleFactor];
    if (_swiftState.geometryAndBindingsCoordinator.jiggleUponAttach) {
        [_shell.winSizeController forceJiggle];
    }
}

- (void)didChangeScreen:(CGFloat)scaleFactor {
    [self->_shell.winSizeController setGridSize:_screen.currentGrid.size
                                       viewSize:_screen.viewSize
                                    scaleFactor:scaleFactor];
}

- (void)setSize:(VT100GridSize)size {
    ITBetaAssert(size.width > 0, @"Nonpositive width %d", size.width);
    ITBetaAssert(size.height > 0, @"Nonpositive height %d", size.height);
    if (size.width <= 0) {
        size.width = 1;
    }
    if (size.height <= 0) {
        size.height = 1;
    }
    _swiftState.geometryAndBindingsCoordinator.savedGridSize = size;
    self.lastResize = [NSDate timeIntervalSinceReferenceDate];
    DLog(@"Set session %@ to %@", self, VT100GridSizeDescription(size));
    DLog(@"Before, range of visible lines is %@", VT100GridRangeDescription(_textview.rangeOfVisibleLines));

    [_screen setSize:size];
    // Sync so that we'll have an updated model as we go forward so that, for example, tail find
    // will be sane.
    [self sync];
    if (!self.delegate || [self.delegate sessionShouldSendWindowSizeIOCTL:self]) {
        [_shell.winSizeController setGridSize:size
                                     viewSize:_screen.viewSize
                                  scaleFactor:self.backingScaleFactor];
    }
    [_textview clearHighlights:NO];
    [_textview updatePortholeFrames];
    [[_delegate realParentWindow] invalidateRestorableState];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf startTailFindIfVisible];
    });
    [self updateMetalDriver];
    [self.variablesScope setValuesFromDictionary:@{ iTermVariableKeySessionColumns: @(_screen.width),
                                                    iTermVariableKeySessionRows: @(_screen.height) }];

    // For non-live resizes (zoom, programmatic, etc.), refresh search immediately.
    // For live resizes, windowDidEndLiveResize: will handle it.
    if (!self.textview.window.inLiveResize) {
        [_swiftState.findCoordinator refreshSearchAfterResize];
    }
}

- (void)startTailFindIfVisible {
    [_tailFindController startTailFindIfVisible];
}

- (Profile *)profileForSplit {
    if ([iTermAdvancedSettingsModel useDivorcedProfileToSplit]) {
        if (self.isDivorced) {
            // NOTE: This counts on splitVertically:before:profile:targetSession: rewriting the GUID.
            return self.profile;
        }
    }

    // Get the profile this session was originally created with. But look it up from its GUID because
    // it might have changed since it was copied into originalProfile when the profile was
    // first created.
    Profile *result = nil;
    Profile *originalProfile = [self originalProfile];
    if (originalProfile && originalProfile[KEY_GUID]) {
        result = [[ProfileModel sharedInstance] bookmarkWithGuid:originalProfile[KEY_GUID]];
    }

    // If that fails, use the current profile.
    if (!result) {
        result = self.profile;
    }

    // I don't think that'll ever fail, but to be safe try using the original profile.
    if (!result) {
        result = originalProfile;
    }

    // I really don't think this'll ever happen, but there's always a default profile to fall back
    // on.
    if (!result) {
        result = [[ProfileModel sharedInstance] defaultBookmark];
    }

    if (_conductor) {
        result = [result dictionaryByMergingDictionary:@{
            KEY_SSH_CONFIG: @{},
            KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeSSHValue,
            KEY_COMMAND_LINE: _conductor.sshIdentity.commandLine }];
    }
    return result;
}

- (SSHIdentity *)sshIdentity {
    return _conductor.sshIdentity;
}

- (NSArray<iTermSSHReconnectionInfo *> *)sshCommandLineSequence {
    assert(_conductor);
    NSMutableArray<iTermSSHReconnectionInfo *> *sequence = [NSMutableArray array];
    iTermConductor *current = _conductor;
    [sequence insertObject:current.reconnectionInfo atIndex:0];
    while (current.parent) {
        current = current.parent;
        [sequence insertObject:current.reconnectionInfo atIndex:0];
    }
    return sequence;
}

- (void)setSplitSelectionMode:(SplitSelectionMode)mode move:(BOOL)move {
    // TODO: It would be nice not to have to pass the session into the view. I
    // can (kind of) live with it because the view just passes it through
    // without knowing anything about it.
    [[self view] setSplitSelectionMode:mode move:move session:self];
}

- (int)overUnder:(int)proposedSize inVerticalDimension:(BOOL)vertically {
    int result = proposedSize;
    if (vertically) {
        if ([_view showTitle]) {
            result -= [SessionView titleHeight];
        }
        if (_view.showBottomStatusBar) {
            result -= iTermGetStatusBarHeight();
        }
        result -= [iTermPreferences topBottomMargins] * 2;
        int iLineHeight = [_textview lineHeight];
        if (iLineHeight == 0) {
            return 0;
        }
        result %= iLineHeight;
        if (result > iLineHeight / 2) {
            result -= iLineHeight;
        }
        return result;
    } else {
        const CGFloat remaining = result - [iTermPreferences sideMargins] * 2;
        const CGFloat charWidth = [_textview charWidth];
        if (charWidth <= 0) {
            return 0;
        }
        CGFloat remainder = fmod(remaining, charWidth);
        if (remainder > charWidth / 2.0) {
            remainder -= charWidth;
        }
        return round(remainder);
    }
    return result;
}

- (id<ProcessInfoProvider>)processInfoProvider {
    PTYSession *tmuxGatewaySession = self.tmuxGatewaySession;
    if (tmuxGatewaySession && self.isTmuxClient && !_conductor) {
        return [tmuxGatewaySession processInfoProvider];
    }
    if (!_conductor.framing) {
        return [iTermProcessCache sharedInstance];
    }
    return _conductor.processInfoProvider;
}

- (id<SessionProcessInfoProvider>)sessionProcessInfoProvider {
    PTYSession *tmuxGatewaySession = self.tmuxGatewaySession;
    if (tmuxGatewaySession && self.isTmuxClient && !_conductor && !_tmuxController.serverIsLocal) {
        return [tmuxGatewaySession sessionProcessInfoProvider];
    }
    if (!_conductor.framing) {
        return _shell;
    }
    return _conductor.processInfoProvider;
}

- (NSArray<iTermProcessInfo *> *)processInfoForShellAndDescendants {
    NSMutableArray<iTermProcessInfo *> *result = [NSMutableArray array];
    if (_conductor) {
        [result addObjectsFromArray:_conductor.transitiveProcesses];
    }
    pid_t thePid = [_shell pid];

    [[iTermProcessCache sharedInstance] updateSynchronously];
    iTermProcessInfo *info = [[iTermProcessCache sharedInstance] processInfoForPid:thePid];
    if (!info) {
        return result;
    }

    NSInteger levelsToSkip = 0;
    if ([info.name isEqualToString:@"login"]) {
        levelsToSkip++;
    }

    NSArray<iTermProcessInfo *> *allInfos = [info descendantsSkippingLevels:levelsToSkip];
    [result addObjectsFromArray:allInfos];
    return result;
}

- (NSArray<iTermTuple<NSString *, NSString *> *> *)childJobNameTuples {
    NSArray<iTermProcessInfo *> *allInfos = [self processInfoForShellAndDescendants];
    return [allInfos mapWithBlock:^id(iTermProcessInfo *info) {
        if (!info.name) {
            return nil;
        }
        return [iTermTuple tupleWithObject:info.name
                                 andObject:info.argv0 ?: info.name];
    }];
}

- (NSSet<NSString *> *)jobsToIgnore {
    NSArray<NSString *> *builtInJobsToIgnore = @[ @"login", @"iTerm2", @"ShellLauncher" ];
    return [NSSet setWithArray:[[_profile objectForKey:KEY_JOBS] ?: @[] arrayByAddingObjectsFromArray:builtInJobsToIgnore]];
}

// A trivial process is one that's always running, like the user's shell. This
// is used to decide if there should be a "document edited" indicator in the
// window's close button.
- (BOOL)processIsTrivial:(iTermProcessInfo *)info {
    NSSet<NSString *> *ignoredNames = [self jobsToIgnore];
    if ([ignoredNames containsObject:info.name]) {
        return YES;
    }
    if ([info.commandLine hasPrefix:@"-"]) {
        return YES;
    }
    if (!_swiftState.launchProgram.command) {
        return NO;
    }
    if ([PTYSessionArrangementProgram usesShellLauncher:_swiftState.launchProgram.command customShell:_swiftState.launchProgram.customShell]) {
        return info.parentProcessID == _shell.pid;
    }
    return info.processID == _shell.pid;
}

- (BOOL)hasNontrivialJob {
    DLog(@"Checking for a nontrivial job...");
    pid_t thePid = [_shell pid];
    iTermProcessInfo *rootInfo = [self.processInfoProvider processInfoForPid:thePid];
    if (!rootInfo) {
        return NO;
    }
    // ShellLauncher --launch_shell could be a child job temporarily.
    NSSet<NSString *> *jobToIgnore = [self jobsToIgnore];
    DLog(@"Ignoring %@", jobToIgnore);
    __block BOOL result = NO;
    [rootInfo enumerateTree:^(iTermProcessInfo *info, BOOL *stop) {
        if ([self processIsTrivial:info]) {
            return;
        }
        if ([jobToIgnore containsObject:info.name]) {
            return;
        }
        DLog(@"Process with name %@ and command line %@ is nontrivial", info.name, info.commandLine);
        result = YES;
        *stop = YES;
    }];
    DLog(@"Result is %@", @(result));
    return result;
}

- (BOOL)shouldSetCtype {
    return ![iTermAdvancedSettingsModel doNotSetCtype];
}

- (NSString *)sessionId {
    return [NSString stringWithFormat:@"w%dt%dp%lu:%@",
            [[_delegate realParentWindow] number],
            _delegate.tabNumberForItermSessionId,
            [_delegate sessionPaneNumber:self],
            self.guid];
}

- (void)didMoveSession {
    // TODO: Is it really desirable to update this? It'll get out of sync with the environment variable & autolog filename.
    [self setTermIDIfPossible];
}

- (void)didInitializeSessionWithName:(NSString *)name {
    [self.variablesScope setValue:name forVariableNamed:iTermVariableKeySessionAutoNameFormat];
}

- (void)profileNameDidChangeTo:(NSString *)name {
    NSString *autoNameFormat = [self.variablesScope valueForVariableName:iTermVariableKeySessionAutoNameFormat] ?: name;
    const BOOL isChangeToLocalName = (self.isDivorced &&
                                      [_profileOverrides contains:KEY_NAME]);
    const BOOL haveAutoNameFormatOverride = ([self.variablesScope valueForVariableName:iTermVariableKeySessionIconName] != nil ||
                                             [self.variablesScope valueForVariableName:iTermVariableKeySessionTriggerName] != nil);
    if (isChangeToLocalName || !haveAutoNameFormatOverride) {
        // Profile name changed, local name not overridden, and no icon/trigger name to take precedence.
        autoNameFormat = name;
    }

    NSString *profileName = nil;
    if (![_profileOverrides contains:KEY_NAME]) {
        profileName = self.originalProfile[KEY_NAME];
    } else {
        profileName = [[ProfileModel sharedInstance] bookmarkWithGuid:_profile[KEY_ORIGINAL_GUID]][KEY_NAME];
        if (!profileName) {
            // Not sure how this would happen
            profileName = [self.variablesScope valueForVariableName:iTermVariableKeySessionProfileName];
        }
    }
    [self.variablesScope setValuesFromDictionary:@{ iTermVariableKeySessionAutoNameFormat: autoNameFormat ?: [NSNull null],
                                                    iTermVariableKeySessionProfileName: profileName ?: [NSNull null] }];
}

- (void)profileDidChangeToProfileWithName:(NSString *)name {
    [self profileNameDidChangeTo:name];
}

- (NSDictionary *)environment {
    return _swiftState.launchProgram.environment;
}

- (NSDictionary *)environmentForNewJobFromEnvironment:(NSDictionary *)environment
                                        substitutions:(NSDictionary *)substitutions
                                          arrangement:(NSString *)arrangementName
                                      fromArrangement:(BOOL)fromArrangement
                                     sshConfiguration:(NSDictionary *)sshConfiguration {
    return [PTYSessionLaunchEnvironment environment:environment
                                            context:self
                                      substitutions:substitutions
                                        arrangement:arrangementName
                                    fromArrangement:fromArrangement
                                   sshConfiguration:sshConfiguration
                                              local:_sshState == iTermSSHStateNone];
}

// Return YES to accept it.
- (BOOL)checkForSusLocale:(NSString *)lang guid:(NSString *)guid {
    if (lang && self.encoding == NSUTF8StringEncoding && ![lang containsString:@"UTF-8"]) {
        NSWindow *sheetParent = [iTermLocalePrompt sheetParentForWindow:self.view.window];
        if (!sheetParent) {
            [NSApp activateIgnoringOtherApps:YES];
        }
        const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:@"Warning! This profile uses a custom locale that doesn't use UTF-8 as its character encoding, but your profile *is* using UTF-8. This can cause error messages and non-ASCII text to appear wrong."
                                   actions:@[ @"Change Locale", @"Keep This Locale"]
                                 accessory:nil
                                identifier:[@"NoSyncUTF8Mismatch_" stringByAppendingString:guid ?: @""]
                               silenceable:kiTermWarningTypePermanentlySilenceable
                                   heading:@"Wrong Encoding Detected"
                                    window:sheetParent];
        if (selection == kiTermWarningSelection1) {
            return YES;
        }
    } else {
        return YES;
    }
    return NO;
}


- (NSDictionary *)promptForLocaleForArrangement:(NSString *)arrangementName
                                fromArrangement:(BOOL)fromArrangement {
    NSDictionary *localeVars = nil;
    // Failed to guess.
    iTermLocalePrompt *prompt = [[iTermLocalePrompt alloc] initWithEncoding:self.encoding];
    if (fromArrangement && arrangementName) {
        prompt.arrangementName = arrangementName;
    }
    if (self.originalProfile.profileIsDynamic || (arrangementName == nil && fromArrangement)) {
        DLog(@"Disable remember");
        prompt.allowRemember = NO;
    }
    while (YES) {
        localeVars = [prompt requestLocaleFromUserForProfile:self.originalProfile[KEY_NAME] ?: @"(Unnamed profile)"
                                                    inWindow:self.view.window
                                                 cancelUsesC:YES];
        NSString *lang = localeVars[@"LANG"];
        if ([self checkForSusLocale:lang guid:self.originalProfile[KEY_GUID]]) {
            break;
        }
    }
    DLog(@"updated localeVars=%@", localeVars);
    NSString *lang = localeVars[@"LANG"];
    if (prompt.remember && localeVars != nil && lang != nil) {
        DLog(@"Save");
        // User chose a locale and wants us to keep using it.
        if (fromArrangement) {
            NSMutableArray *repairedArrangements = [NSMutableArray array];
            NSArray *terminalArrangements = [WindowArrangements arrangementWithName:arrangementName];
            for (NSDictionary *terminalArrangement in terminalArrangements) {
                [repairedArrangements addObject:[PseudoTerminal repairedArrangement:terminalArrangement
                                                                settingCustomLocale:lang]];
            }
            [WindowArrangements setArrangement:repairedArrangements withName:arrangementName];
            [[NSNotificationCenter defaultCenter] postNotificationName:kSessionProfileDidChange
                                                                object:self.originalProfile[KEY_GUID]];
        } else {
            [PTYSessionArrangementProfile setCustomLocale:lang inProfile:self.originalProfile model:self.profileModel];
        }
    } else if (prompt.remember && localeVars == nil && lang == nil) {
        DLog(@"Minimal");
        if (fromArrangement) {
            NSMutableArray *repairedArrangements = [NSMutableArray array];
            NSArray *terminalArrangements = [WindowArrangements arrangementWithName:arrangementName];
            for (NSDictionary *terminalArrangement in terminalArrangements) {
                [repairedArrangements addObject:[PseudoTerminal repairedArrangement:terminalArrangement
                                                                settingCustomLocale:lang]];
            }
            [WindowArrangements setArrangement:repairedArrangements withName:arrangementName];
            [[NSNotificationCenter defaultCenter] postNotificationName:kSessionProfileDidChange
                                                                object:self.originalProfile[KEY_GUID]];
        } else {
            [iTermProfilePreferences setObjectsFromDictionary:@{ KEY_SET_LOCALE_VARS: @(iTermSetLocalVarsModeMinimal) } inProfile:self.originalProfile
                                                        model:self.profileModel];
            [[NSNotificationCenter defaultCenter] postNotificationName:kSessionProfileDidChange
                                                                object:self.originalProfile[KEY_GUID]];
        }
    }
    return localeVars;
}

- (void)arrangementWithName:(NSString *)arrangementName hasBadPWD:(NSString *)pwd {
    if (![[iTermController sharedInstance] arrangementWithName:arrangementName
                                            hasSessionWithGUID:_arrangementGUID
                                                           pwd:pwd]) {
        return;
    }

    [self.naggingController arrangementWithName:arrangementName
                                  hasInvalidPWD:pwd
                             forSessionWithGuid:_arrangementGUID];
}

- (void)startProgram:(NSString *)command
                 ssh:(BOOL)ssh
         environment:(nullable NSDictionary *)environment
         customShell:(nullable NSString *)customShell
              isUTF8:(BOOL)isUTF8
       substitutions:(nullable NSDictionary *)substitutions
         arrangement:(nullable NSString *)arrangementName
     fromArrangement:(BOOL)fromArrangement
          completion:(nullable void (^)(BOOL))completion {
    PTYSessionArrangementProgram *program =
    [[PTYSessionArrangementProgram alloc] initWithCommand:command
                                             customShell:customShell
                                             environment:environment
                                                  isUTF8:isUTF8
                                           substitutions:substitutions];
    [_taskLifecycle startProgram:program
                         context:self
                             ssh:ssh
                     arrangement:arrangementName
                 fromArrangement:fromArrangement
                      completion:completion];
}

- (void)checkRestoredDirectory:(NSString *)path arrangement:(NSString *)arrangement {
    if (!_arrangementGUID) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    PTYSessionLifecycle *lifecycle = _taskLifecycle;
    [[iTermSlowOperationGateway sharedInstance] checkIfDirectoryExists:path completion:^(BOOL exists) {
        PTYSession *session = weakSelf;
        if (!exists && session && !session.exited && session->_taskLifecycle == lifecycle) {
            [session arrangementWithName:arrangement hasBadPWD:path];
        }
    }];
}

- (void)showUnavailableWorkingDirectoryNoticeIfNeeded {
    NSString *unavailable = self.unavailableWorkingDirectory;
    if (!unavailable.length) {
        return;
    }
    // Format before clearing unavailableWorkingDirectory.
    NSString *message =
        [NSString stringWithFormat:@"The directory “%@” is unavailable. Started in home directory instead.",
                                   unavailable];
    self.unavailableWorkingDirectory = nil;
    [_screen mutateAsynchronously:^(VT100Terminal *terminal,
                                    VT100ScreenMutableState *mutableState,
                                    id<VT100ScreenDelegate> delegate) {
        [mutableState appendBannerMessage:message];
    }];
}

- (void)setParentScope:(iTermVariableScope *)parentScope {
    iTermVariableScope *scope = self.variablesScope;
    assert(parentScope != scope);  // I'm almost sure this is impossible because how could you be your own parent?

    // Remove existing variable (this is just paranoia! it shouldn't do anything)
    [self.variablesScope setValue:nil forVariableNamed:iTermVariableKeySessionParent];

    // Remove existing frame
    [scope removeFrameWithName:iTermVariableKeySessionParent];
    __block iTermVariables *variables = nil;
    // Find root frame in parent and add it it as a frame to my scope
    [parentScope.frames enumerateObjectsUsingBlock:^(iTermTuple<NSString *,iTermVariables *> * _Nonnull tuple, NSUInteger idx, BOOL * _Nonnull stop) {
        if (tuple.firstObject) {
            return;
        }
        variables = tuple.secondObject;
        [scope addVariables:tuple.secondObject toScopeNamed:iTermVariableKeySessionParent];
        *stop = YES;
    }];

    // Find non-root frames (e.g., tab) and add their variables as nonterminals to parentSession (becoming, e.g., parentSession.tab)
    [parentScope.frames enumerateObjectsUsingBlock:^(iTermTuple<NSString *,iTermVariables *> * _Nonnull tuple, NSUInteger idx, BOOL * _Nonnull stop) {
        if (!tuple.firstObject) {
            return;
        }
        [variables setValue:tuple.secondObject forVariableNamed:tuple.firstObject];
    }];
}

- (void)launchProfileInCurrentTerminal:(Profile *)profile
                               withURL:(NSString *)url {
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    [iTermSessionLauncher launchBookmark:profile
                              inTerminal:term
                                   style:iTermOpenStyleTab
                                 withURL:url
                        hotkeyWindowType:iTermHotkeyWindowTypeNone
                                 makeKey:NO
                             canActivate:NO
                      respectTabbingMode:NO
                                   index:nil
                                 command:nil
                             makeSession:nil
                          didMakeSession:nil
                              completion:nil];
}

- (void)selectPaneLeftInCurrentTerminal {
    [[[iTermController sharedInstance] currentTerminal] selectPaneLeft:nil];
}

- (void)selectPaneRightInCurrentTerminal {
    [[[iTermController sharedInstance] currentTerminal] selectPaneRight:nil];
}

- (void)selectPaneAboveInCurrentTerminal {
    [[[iTermController sharedInstance] currentTerminal] selectPaneUp:nil];
}

- (void)selectPaneBelowInCurrentTerminal {
    [[[iTermController sharedInstance] currentTerminal] selectPaneDown:nil];
}

- (iTermRestorableSession *)restorableSession {
    iTermRestorableSession *restorableSession = [[iTermRestorableSession alloc] init];
    [_delegate addSession:self toRestorableSession:restorableSession];
    return restorableSession;
}

- (void)restartSessionWithCommand:(NSString *)command {
    // Mirror the Swift callers' isRestartable() guard. -restartSession
    // asserts(self.isRestartable) at the top, so an ObjC caller (or
    // any future path) that forgets the gate would abort instead of
    // failing gracefully. A non-restartable session has nothing to
    // restart — including reassigning `program` would only flip the
    // session into an inconsistent restartable-but-never-launched
    // state, so the early return covers both halves.
    if (!self.isRestartable) {
        DLog(@"restartSessionWithCommand: session %@ is not restartable, ignoring", self);
        return;
    }
    if (command.length > 0) {
        // Update the stored program so that
        // replaceTerminatedShellWithNewInstance (called after the
        // shell dies) launches the new command rather than the
        // original one.
        _swiftState.launchProgram.command = command;
    }
    [self restartSession];
}

- (void)restartSession {
    DLog(@"Restart session %@", self);
    assert(self.isRestartable);
    _isArchive = NO;
    [_naggingController willRecycleSession];
    [_swiftState.terminalUpload discard];

    if (_conductor) {
        [self removeChannelClientsForConductor:_conductor];
        _conductor.delegate = nil;
        _conductor = nil;
    }
    _shell.sshIntegrationActive = NO;

    if (_taskLifecycle.awaitingRestoration) {
        // The lookup owns a separate job manager. There is no local child to kill.
        [self setExitedSilently:YES];
    }
    if (_exited) {
        [self replaceTerminatedShellWithNewInstance];
    } else {
        _taskLifecycle.restarting = YES;
        // We don't use a regular (SIGHUP) kill here because we must ensure
        // servers get killed on user-initiated quit. If we just HUP the shell
        // then the server won't notice until it becomes attached as an orphan
        // on the next launch. See issue 6369.
        [_shell killWithMode:iTermJobManagerKillingModeForce];
    }
}

// Terminate a replay session but not the live session
- (void)softTerminate {
    _liveSession = nil;
    [self terminate];
}

- (void)close {
    [self.delegate sessionClose:self];
}

// Request that the session close. It may or may not be undoable. Only undoable terminations support
// "restart", which is done by first calling revive and then replaceTerminatedShellWithNewInstance.
- (void)terminate {
    RLog(@"terminate called from %@", [NSThread callStackSymbols]);
    if ([[self textview] isFindingCursor]) {
        [[self textview] endFindCursor];
    }
    [_taskLifecycle warnIfShortLived];
    if (self.tmuxMode == TMUX_CLIENT) {
        assert([_delegate tmuxWindow] >= 0);
        [_tmuxController deregisterWindow:[_delegate tmuxWindow]
                               windowPane:self.tmuxPane
                                  session:self];
        // This call to fitLayoutToWindows is necessary to handle the case where
        // a small window closes and leaves behind a larger (e.g., fullscreen)
        // window. We want to set the client size to that of the smallest
        // remaining window.
        int n = [[_delegate sessions] count];
        if ([[_delegate sessions] indexOfObjectIdenticalTo:self] != NSNotFound) {
            n--;
        }
        if (n == 0) {
            // The last session in this tab closed so check if the client has
            // changed size
            RLog(@"Last session in tab closed. Check if the client has changed size");
            [_tmuxController fitLayoutToWindows];
        }
        [_swiftState.tmuxMonitorCoordinator invalidateAll];
    } else if (self.tmuxMode == TMUX_GATEWAY) {
        [_tmuxController detach];
        _swiftState.tmuxState.gateway = nil;
    }
    BOOL undoable = (![self isTmuxClient] &&
                     !_taskLifecycle.restarting &&
                     !_synthetic &&
                     ![[iTermController sharedInstance] applicationIsQuitting]);
    self.tmuxMode = TMUX_NONE;
    _swiftState.tmuxState.hideAfterTmuxWindowOpens = NO;
    _tmuxController = nil;
    [self.variablesScope setValue:nil forVariableNamed:iTermVariableKeySessionTmuxClientName];
    [self.variablesScope setValue:nil forVariableNamed:iTermVariableKeySessionTmuxPaneTitle];
    // No -formattingDescriptorDidChange here: this session is going away, and
    // republishing its undecorated title would rewrite the tab title, re-render
    // the touch bar, and rebuild the session menu for a pane that is being torn
    // down. The surviving pane's title is recomputed by -[PTYTab setActiveSession:].

    // The source pane may have just exited. Dogs and cats living together!
    // Mass hysteria!
    [[MovePaneController sharedInstance] exitMovePaneMode];

    // deregister from the notification center
    [_backgroundImageSource stopObservingRotation];
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    if (_liveSession) {
        [_liveSession terminate];
    }

    RLog(@"  terminate: exited = YES");
    [self setExited:YES];
    [self closeTaskWithUndoable:undoable];
    [[iTermSessionHotkeyController sharedInstance] removeSession:self];

    // final update of display. Do it async to avoid a join from a side effect.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateDisplayBecause:@"terminate session"];
    });

    [self clearTabStatus];

    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionWillTerminateNotification
                                                        object:self];
    [_delegate removeSession:self];

    _screen.delegate = nil;
    _screen.intervalTreeObserver = nil;

    _screen.terminalEnabled = NO;
    if (_view.findDriverDelegate == self) {
        _view.findDriverDelegate = nil;
    }

    [[_delegate realParentWindow] sessionDidTerminate:self];

    _delegate = nil;
}

- (void)setExited:(BOOL)exited {
    if (exited && !_exited) {
        if (_eventTriggerEvaluator.hasSessionEndedTrigger) {
            [_eventTriggerEvaluator sessionEnded];
        }
    }
    [self setExitedSilently:exited];
}

- (void)discardTaskInput {
    [_swiftState discardTaskInput];
    _shell.pendingHighSurrogate = 0;
    [_pasteHelper abort];
    [_swiftState.terminalUpload discard];
    [self screenFileReceiptEndedUnexpectedly];
}

// Set the exited state without firing Session Ended triggers. Used when
// restoring a session that is already in the exited state (its program
// ended before the app quit): the Session Ended event already fired then,
// so re-firing it on every launch would spuriously repeat the trigger's
// action.
- (void)setExitedSilently:(BOOL)exited {
    const BOOL changed = _exited != exited;
    _exited = exited;
    if (changed) {
        [_shellCommands taskVisibilityChanged];
    }
    [_screen mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        mutableState.exited = exited;
    }];
    if (exited) {
        [self discardTaskInput];
    }
}

- (void)releaseClosedTextView {
    [_textview setDataSource:nil];
    [_textview setDelegate:nil];
    [_textview removeFromSuperview];
    if (_view.searchResultsMinimapViewDelegate == _textview.findOnPageHelper) {
        _view.searchResultsMinimapViewDelegate = nil;
    }
    self.textview = nil;
    _metalGlue.textView = nil;
}

- (void)jumpToLocationWhereCurrentStatusChanged {
    if (_keyLabelState.statusChangedAbsLine >= _screen.totalScrollbackOverflow) {
        int line = _keyLabelState.statusChangedAbsLine - _screen.totalScrollbackOverflow;
        [_textview scrollLineNumberRangeIntoView:VT100GridRangeMake(line, 1)];
        [_textview highlightMarkOnLine:line hasErrorCode:NO];
    }
}

- (void)disinter {
    _textview.dataSource = _screen;
    _textview.delegate = self;
}

- (void)restoreAfterUndo {
    if (!_shell.hasBrokenPipe) {
        [self setExited:NO];
    } else if (self.isRestartable) {
        [_taskLifecycle offerRestart];
    }
    [self disinter];
    _screen.terminalEnabled = YES;
    _screen.delegate = self;
    if ([iTermAdvancedSettingsModel showLocationsInScrollbar] && [iTermAdvancedSettingsModel showMarksInScrollbar]) {
        _screen.intervalTreeObserver = _swiftState.displayCoordinator;
    }
    _shell.paused = NO;
    [_view setFindDriverDelegate:self];
    [self updateSessionHotkeyForProfile:self.profile];
}

- (void)updateSessionHotkeyForProfile:(Profile *)profile {
    NSDictionary *shortcutDictionary = [iTermProfilePreferences objectForKey:KEY_SESSION_HOTKEY inProfile:profile];
    iTermShortcut *shortcut = [iTermShortcut shortcutWithDictionary:shortcutDictionary];
    [[iTermSessionHotkeyController sharedInstance] setShortcut:shortcut forSession:self];
}

- (void)broadcastDomainsDidChange:(NSNotification *)notification {
    self.variablesScope.isBroadcastSource = [[_delegate realParentWindow] sessionIsBroadcastSource:self];
}

- (NSDate *)lastNonFocusReportingWrite {
    return _swiftState.inputQueueCoordinator.lastNonFocusReportingWrite;
}

- (void)enterUsername:(NSString *)username {
    [self performBlockWithoutFocusReporting:^{
        [self writeTask:[username stringByAppendingString:@"\n"]];
    }];
}

- (void)writeTaskNoBroadcast:(NSString *)string {
    [self writeTaskNoBroadcast:string encoding:_screen.terminalEncoding forceEncoding:NO reporting:NO];
}

- (void)writeTaskNoBroadcast:(NSString *)string
                    encoding:(NSStringEncoding)encoding
               forceEncoding:(BOOL)forceEncoding
                   reporting:(BOOL)reporting {
    [self writeDirectInput:string encoding:encoding forceEncoding:forceEncoding reporting:reporting];
}

- (void)setTmuxController:(TmuxController *)tmuxController {
    _tmuxController = tmuxController;
    NSDictionary<NSString *, NSString *> *dict = [tmuxController userVarsForPane:self.tmuxPane];
    for (NSString *key in dict) {
        if (![key hasPrefix:@"user."]) {
            continue;
        }
        [self.variablesScope setValue:dict[key] forVariableNamed:key];
    }
    // -sessionNameControllerFormattingDescriptor keys off _tmuxController, and the
    // name controller applies that formatting when it evaluates rather than when it
    // is read. Without this the presentation name keeps the undecorated title until
    // something unrelated changes the base name. Issue 13072.
    [_nameController formattingDescriptorDidChange];
}

- (void)writeLatin1EncodedData:(NSData *)data broadcastAllowed:(BOOL)broadcast reporting:(BOOL)reporting {
    // `data` contains raw bytes we want to pass through. I believe Latin-1 is the only encoding that
    // won't perform any transformation when converting from data to string. This is needed because
    // sometimes the user wants to send particular bytes regardless of the encoding (e.g., the
    // "send hex codes" keybinding action, or certain mouse reporting modes that abuse encodings).
    // This won't work for non-UTF-8 data with tmux.
    NSString *string = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    if (broadcast) {
        [self writeTask:string encoding:NSISOLatin1StringEncoding forceEncoding:YES canBroadcast:YES reporting:reporting];
    } else {
        [self writeTaskNoBroadcast:string encoding:NSISOLatin1StringEncoding forceEncoding:YES reporting:reporting];
    }
}

- (void)writeStringWithLatin1Encoding:(NSString *)string {
    [self writeTask:string encoding:NSISOLatin1StringEncoding forceEncoding:YES canBroadcast:YES reporting:NO];
}

- (void)writeTask:(NSString *)string {
    [self writeTask:string encoding:_screen.terminalEncoding forceEncoding:NO canBroadcast:YES reporting:NO];
}

- (BOOL)haveResizedRecently {
    const NSTimeInterval kGracePeriodAfterResize = 0.25;
    return [NSDate timeIntervalSinceReferenceDate] < _lastResize + kGracePeriodAfterResize;
}

- (id)tmuxFormat:(NSString *)tmuxFormat
       reference:(iTermVariableReference *)ref
           error:(out NSError **)errorPtr {
    if (!self.tmuxController.gateway) {
        DLog(@"No gateway for %@", tmuxFormat);
        *errorPtr = [NSError errorWithDomain:@"com.iterm2.bind-tmux-format"
                                        code:0
                                    userInfo:@{ NSLocalizedDescriptionKey: @"Session is not a tmux client" }];
        return nil;
    }
    NSString *value = [_swiftState.tmuxMonitorCoordinator valueForTmuxFormat:tmuxFormat
                                                                      vendor:ref.vendor
                                                                variableName:ref.path
                                                                       error:errorPtr];
    DLog(@"Value for %@ is %@", tmuxFormat, value);
    return value;
}


- (void)tmuxDidDisconnect {
    [_taskLifecycle tmuxDidDisconnect];
}

- (void)cleanUpAfterBrokenPipe {
    [self setExited:YES];
    [_swiftState.logging stop];
    [self clearTabStatus];
    // Drop the cached tab-status instance so that if the session restarts and
    // gets a new guid, the next status update creates a fresh instance keyed by
    // the current guid instead of the stale one captured here at init time.
    _tabStatus = nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionTerminatedNotification object:self];
    [[NSNotificationCenter defaultCenter] postNotificationName:kCurrentSessionDidChange object:nil];
    [_delegate updateLabelAttributes];
}

- (iTermSessionEndAction)endAction {
    // Workgroup-spawned members force the default end action so a profile
    // sync can't flip them to Close and have them auto-close on program
    // exit, which would tear the whole workgroup down. See
    // PTYSession.forceDefaultEndAction.
    if (self.forceDefaultEndAction) {
        return iTermSessionEndActionDefault;
    }
    return _endAction;
}

- (void)setShell:(PTYTask *)task {
    if (_shell == task) {
        return;
    }
    if (_shell) {
        [self discardTaskInput];
        [_taskLifecycle finishDeferredRestorationWithRevived:NO];
    }
    _shell.delegate = nil;
    _shell = task;
    _taskLifecycle = [[PTYSessionLifecycle alloc] initWithSession:self recovery:_reportRecovery];
    _shell.delegate = _taskLifecycle;
}

- (BOOL)isRestartable {
    return _swiftState.launchProgram.command != nil;
}

// NOTE: Not safe to call this after -terminate, unless you first call -revive. It *is* safe
// to call this after -brokenPipe, provided -terminate wasn't already called.
- (void)replaceTerminatedShellWithNewInstance {
    assert(self.isRestartable);
    assert(_exited);
    RLog(@"  replaceTerminatedShellWithNewInstance: exited <- NO");
    [self setExited:NO];
    [_swiftState.logging stop];

    self.guid = [NSString uuid];
    self.shell = [[PTYTask alloc] init];
    [_shell.winSizeController setGridSize:_screen.size
                                 viewSize:_screen.viewSize
                              scaleFactor:self.backingScaleFactor];
    [self resetForRelaunch];
    __weak __typeof(self) weakSelf = self;
    PTYSessionArrangementProgram *program = _swiftState.launchProgram;
    [self startProgram:program.command
                   ssh:_sshState == iTermSSHStateProfile
           environment:program.environment
           customShell:program.customShell
                isUTF8:program.utf8.boolValue
         substitutions:program.substitutions
           arrangement:nil
       fromArrangement:NO
            completion:^(BOOL ok) {
        if (ok) {
            [weakSelf.delegate sessionDidRestart:weakSelf];
        }
    }];
    [_naggingController willRecycleSession];
    DLog(@"  replaceTerminatedShellWithNewInstance: return with terminalEnabled=%@", @(_screen.terminalEnabled));
}

- (void)lockScroll {
    PTYScroller *scroller = [PTYScroller castFrom:self.view.scrollview.verticalScroller];
    scroller.userScroll = YES;
}

- (NSSize)idealScrollViewSizeWithStyle:(NSScrollerStyle)scrollerStyle {
    NSSize innerSize = NSMakeSize(ceil([_screen width] * [_textview charWidth]) + [iTermPreferences sideMargins] * 2,
                                  [_screen height] * [_textview lineHeight] + [iTermPreferences topBottomMargins] * 2);
    BOOL hasScrollbar = [[_delegate realParentWindow] scrollbarShouldBeVisible];
    NSSize outerSize =
    [PTYScrollView frameSizeForContentSize:innerSize
                   horizontalScrollerClass:nil
                     verticalScrollerClass:hasScrollbar ? [PTYScroller class] : nil
                                borderType:NSNoBorder
                               controlSize:NSControlSizeRegular
                             scrollerStyle:scrollerStyle
                                rightExtra:self.desiredRightExtra];
    return outerSize;
}

- (CGFloat)desiredRightExtra {
    return [PTYSession desiredRightExtraForProfile:self.profile session:self];
}

+ (iTermTimestampsMode)desiredTimestampsModeForProfile:(Profile *)profile {
    if (![iTermProfilePreferences boolForKey:KEY_TIMESTAMPS_VISIBLE inProfile:profile]) {
        return iTermTimestampsModeOff;
    }
    return (iTermTimestampsMode)[iTermProfilePreferences unsignedIntegerForKey:KEY_TIMESTAMPS_STYLE
                                                                     inProfile:profile];
}

- (iTermTimestampsMode)desiredTimestampMode {
    return [PTYSession desiredTimestampsModeForProfile:self.profile];
}

+ (CGFloat)desiredRightExtraForProfile:(Profile *)profile
                               session:(PTYSession *)session {
    CGFloat extra = 0;
    if ([self desiredTimestampsModeForProfile:profile] == iTermTimestampsModeAdjacent) {
        extra += 100.0;
    }
    extra += [self desiredPanelReservationForProfile:profile session:session];
    return extra;
}

+ (CGFloat)desiredPanelReservationForProfile:(Profile *)profile
                                     session:(PTYSession *)session {
    return [[iTermRightGutterPanelRegistry sharedInstance] totalWidthForProfile:profile
                                                                        session:session];
}

- (CGFloat)desiredPanelReservation {
    return [PTYSession desiredPanelReservationForProfile:self.profile session:self];
}

- (BOOL)setScrollBarVisible:(BOOL)visible style:(NSScrollerStyle)style {
    BOOL changed = NO;
    if (self.view.scrollview.hasVerticalScroller != visible) {
        changed = YES;
    }
    [[self.view scrollview] setHasVerticalScroller:visible];

    if (self.view.scrollview.scrollerStyle != style) {
        changed = YES;
    }
    [[self.view scrollview] setScrollerStyle:style];
    [[self textview] updateScrollerForBackgroundColor];
    if (self.view.actualRightExtra != self.desiredRightExtra) {
        self.view.actualRightExtra = self.desiredRightExtra;
        self.view.actualPanelReservation = self.desiredPanelReservation;
        [self updateMetalDriver];
        changed = YES;
    } else if (self.view.actualPanelReservation != self.desiredPanelReservation) {
        // Panel reservation can change without the total rightExtra changing
        // (e.g., a panel's width grows by N while the timestamps slot
        // disappears). Keep the two in lockstep so timestamps reposition.
        self.view.actualPanelReservation = self.desiredPanelReservation;
        [self updateMetalDriver];
        changed = YES;
    }
    if (changed) {
        [self.view updateLayout];
    }

    return changed;
}

- (BOOL)hasTextSendingKeyMappingForEvent:(NSEvent *)event {
    return [_swiftState.inputModeCoordinator hasTextSendingKeyMapping:event];
}

+ (BOOL)handleShortcutWithoutTerminal:(NSEvent *)event {
    return [PTYSessionKeyBindings handleShortcutWithoutTerminal:event];
}

+ (void)selectMenuItem:(NSString*)theName {
    NSArray *parts = [theName componentsSeparatedByString:@"\n"];
    NSString *title = parts.firstObject;
    NSString *identifier = nil;
    if (parts.count > 1) {
        identifier = parts[1];
    }
    if (![NSApp.mainMenu it_selectMenuItemWithTitle:title identifier:identifier]) {
        DLog(@"Beep: failed to find menu item with title %@ and identifier %@", title, identifier);
        NSBeep();
    }
}

- (void)insertNewline:(id)sender {
    [self insertText:@"\n"];
}

- (void)insertTab:(id)sender {
    [self insertText:@"\t"];
}

- (void)moveUp:(id)sender {
    [self writeLatin1EncodedData:[_screen.terminalOutput keyArrowUp:0] broadcastAllowed:YES reporting:NO];
}

- (void)moveDown:(id)sender {
    [self writeLatin1EncodedData:[_screen.terminalOutput keyArrowDown:0] broadcastAllowed:YES reporting:NO];
}

- (void)moveLeft:(id)sender {
    [self writeLatin1EncodedData:[_screen.terminalOutput keyArrowLeft:0] broadcastAllowed:YES reporting:NO];
}

- (void)moveRight:(id)sender {
    [self writeLatin1EncodedData:[_screen.terminalOutput keyArrowRight:0] broadcastAllowed:YES reporting:NO];
}

- (void)pageUp:(id)sender {
    [self writeLatin1EncodedData:[_screen.terminalOutput keyPageUp:0] broadcastAllowed:YES reporting:NO];
}

- (void)pageDown:(id)sender {
    [self writeLatin1EncodedData:[_screen.terminalOutput keyPageDown:0] broadcastAllowed:YES reporting:NO];
}

- (void)insertText:(NSString *)string {
    if (_exited) {
        return;
    }

    // Note: there used to be a weird special case where 0xa5 got converted to
    // backslash. I think it was based on a misunderstanding of how encodings
    // work and it should've been removed like 10 years ago.
    if (string != nil) {
        if (gDebugLogging) {
            DebugLog([NSString stringWithFormat:@"writeTask:%@", string]);
        }
        [[iTermTextReplacementManager shared] didInsert:string];
        [self writeTask:string];
    }
}

- (void)runCommand:(NSString *)command
       inDirectory:(NSString *)directory
            onHost:(NSString *)hostname
            asUser:(NSString *)username {
    if (hostname) {
        NSString *hostSpec;
        if (username) {
            hostSpec = [NSString stringWithFormat:@"%@@%@", username, hostname];
        } else {
            hostSpec = hostname;
        }
        NSString *escapedDirectory = [directory stringWithEscapedShellCharactersIncludingNewlines:YES];
        NSString *remoteCommand;
        if (escapedDirectory.length > 0) {
            remoteCommand = [NSString stringWithFormat:@"cd %@ && %@", escapedDirectory, command];
        } else {
            remoteCommand = command;
        }
        NSString *ssh = [NSString stringWithFormat:@"ssh %@ %@\n",
                         [hostSpec stringWithEscapedShellCharactersIncludingNewlines:YES],
                         [remoteCommand stringWithEscapedShellCharactersIncludingNewlines:YES]];
        [_swiftState.pasteCoordinator pasteCommand:ssh];
    } else {
        NSString *escapedDirectory = [directory stringWithEscapedShellCharactersIncludingNewlines:YES];
        NSString *text;
        if (escapedDirectory.length > 0) {
            text = [NSString stringWithFormat:@"cd %@ && %@\n", escapedDirectory, command];
        } else {
            text = [NSString stringWithFormat:@"%@\n", command];
        }
        [_swiftState.pasteCoordinator pasteCommand:text];
    }
}

- (void)pasteString:(NSString *)aString {
    [self pasteString:aString flags:0];
}

- (void)pasteStringWithoutBracketing:(NSString *)theString {
    [self pasteString:theString flags:kPTYSessionPasteBracketingDisabled];
}

- (void)deleteBackward:(id)sender {
    unsigned char p = 0x08; // Ctrl+H

    [self writeLatin1EncodedData:[NSData dataWithBytes:&p length:1] broadcastAllowed:YES reporting:NO];
}

- (void)deleteForward:(id)sender {
    unsigned char p = 0x7F; // DEL

    [self writeLatin1EncodedData:[NSData dataWithBytes:&p length:1] broadcastAllowed:YES reporting:NO];
}

- (NSView *)mainResponder {
    // Route focus to the Code Review prompt overlay while it's on
    // screen. Without this, PTYTab.setActiveSession's first-responder
    // assignment after a peer swap would steal focus from the prompt's
    // text view back to the (deferred, not-yet-running) terminal.
    iTermCodeReviewPromptView *promptOverlay = _view.codeReviewPromptOverlay;
    if (promptOverlay != nil && promptOverlay.window != nil && !promptOverlay.isHidden) {
        return promptOverlay.promptResponder;
    }
    // Same rationale for the Diff-waiting overlay: a buried .diff peer
    // being activated should land focus on Run Anyway, not on the
    // never-launched terminal underneath.
    iTermDiffWaitingPromptView *diffOverlay = _view.diffWaitingPromptOverlay;
    if (diffOverlay != nil && diffOverlay.window != nil && !diffOverlay.isHidden) {
        return diffOverlay.promptResponder;
    }
    return _textview;
}

- (PTYScroller *)textViewVerticalScroller {
    return (PTYScroller *)[_view.scrollview verticalScroller];
}

- (BOOL)textViewHasCoprocess {
    return [_shell hasCoprocess];
}

- (void)textViewStopCoprocess {
    [_shell stopCoprocess];
}

- (BOOL)shouldPostUserNotification {
    return [self shouldPostBackgroundSessionNotification];
}

- (BOOL)hasSelection {
    return [_textview.selection hasSelection];
}

- (void)openSelection {
    long long absLineNumber;
    NSArray *subSelections = _textview.selection.allSubSelections;
    if ([subSelections count]) {
        iTermSubSelection *firstSub = subSelections[0];
        absLineNumber = firstSub.absRange.coordRange.start.y;
    } else {
        absLineNumber = _textview.selection.liveRange.coordRange.start.y;
    }
    const long long overflow = _screen.totalScrollbackOverflow;
    if (absLineNumber < overflow || absLineNumber - overflow > INT_MAX) {
        return;
    }
    const int lineNumber = absLineNumber - overflow;

    // TODO: Figure out if this is a remote host and download/open if that's the case.
    NSString *workingDirectory = [_screen workingDirectoryOnLine:lineNumber];
    NSString *selection = [_textview selectedText];
    if (!selection.length) {
        DLog(@"Beep: no selection");
        NSBeep();
        return;
    }

    [self open:selection workingDirectory:workingDirectory];
}

- (void)open:(NSString *)selection workingDirectory:(NSString *)workingDirectory {
    iTermSemanticHistoryController *semanticHistoryController = _textview.semanticHistoryController;

    // NOTE: The synchronous API is used here because this is a user-initiated action. We don't want
    // things to change out from under us. It's ok to block the UI while waiting for disk access
    // to complete.
    NSString *rawFilename =
    [semanticHistoryController pathOfExistingFileFoundWithPrefix:selection
                                                          suffix:@""
                                                workingDirectory:workingDirectory
                                            charsTakenFromPrefix:nil
                                            charsTakenFromSuffix:nil
                                                  trimWhitespace:YES];
    if (rawFilename &&
        ![[rawFilename stringByReplacingOccurrencesOfString:@"//" withString:@"/"] isEqualToString:@"/"]) {
        NSString *lineNumber = nil;
        NSString *columnNumber = nil;
        NSString *cleanedup = [semanticHistoryController cleanedUpPathFromPath:rawFilename
                                                                        suffix:nil
                                                              workingDirectory:workingDirectory
                                                           extractedLineNumber:&lineNumber
                                                                  columnNumber:&columnNumber];
        __weak __typeof(self) weakSelf = self;
        [_textview openSemanticHistoryPath:cleanedup
                             orRawFilename:rawFilename
                                  fragment:nil
                          workingDirectory:workingDirectory
                                lineNumber:lineNumber
                              columnNumber:columnNumber
                                    prefix:selection
                                    suffix:@""
                                completion:^(BOOL ok) {
            if (!ok) {
                [weakSelf tryOpenStringAsURL:selection];
            }
        }];
        return;
    }

    [self tryOpenStringAsURL:selection];
}

- (void)textViewOpen:(NSString *)string
    workingDirectory:(NSString *)folder
          remoteHost:(id<VT100RemoteHostReading>)remoteHost {
    // TODO: Open files on remote hosts when using ssh integration
    if (remoteHost.isLocalhost) {
        [self open:string workingDirectory:folder];
    } else {
        [self tryOpenStringAsURL:string];
    }
}

- (void)tryOpenStringAsURL:(NSString *)selection {
    // Try to open it as a URL.
    NSURL *url =
    [NSURL URLWithUserSuppliedString:[selection stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
    if (url) {
        [self openURL:url];
        return;
    }

    DLog(@"Beep: bad url %@", selection);
    NSBeep();
}

- (void)openURL:(NSURL *)url {
    [[NSWorkspace sharedWorkspace] it_openURL:url];
}

- (void)setBell:(BOOL)flag {
    if (flag != _bell) {
        _bell = flag;
        [_delegate setBell:flag];
        if (_bell) {
            if ([_textview keyIsARepeat] == NO &&
                [self shouldPostUserNotification] &&
                [iTermProfilePreferences boolForKey:KEY_SEND_BELL_ALERT inProfile:self.profile]) {
                [[iTermNotificationController sharedInstance] notify:NSLocalizedString(@"Bell", @"User notification")
                                                     withDescription:[NSString stringWithFormat:NSLocalizedString(@"Session “%@” in tab #%d rang the bell.", @"User notification"),
                                                                      [[self name] removingHTMLFromTabTitleIfNeeded],
                                                                      [_delegate tabNumber]]
                                                         windowIndex:[self screenWindowIndex]
                                                            tabIndex:[self screenTabIndex]
                                                           viewIndex:[self screenViewIndex]];
            }
        }
    }
}

- (void)loadInitialColorTableAndResetCursorGuide {
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState loadInitialColorTable];
    }];
    [self resetCursorGuide];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf markProfileInitialized];
    });
}

- (void)resetCursorGuide {
    _textview.highlightCursorLine = [iTermProfilePreferences boolForColorKey:KEY_USE_CURSOR_GUIDE
                                                                        dark:[NSApp effectiveAppearance].it_isDark
                                                                     profile:_profile];
}

- (void)markProfileInitialized {
    DLog(@"Mark profile initialized %@", self);
    _profileInitialized = YES;
}

- (NSColor *)tabColorInProfile:(NSDictionary *)profile {
    const BOOL dark = _screen.colorMap.darkMode;
    if ([iTermProfilePreferences boolForTabColorKey:KEY_USE_TAB_COLOR dark:dark profile:profile]) {
        return [iTermProfilePreferences colorForTabColorKey:KEY_TAB_COLOR dark:dark profile:profile];
    }
    return nil;
}

- (void)setColorsFromPresetNamed:(NSString *)presetName {
    iTermColorPreset *settings = [iTermColorPresets presetWithName:presetName];
    if (!settings) {
        return;
    }
    const BOOL presetUsesModes = settings[KEY_FOREGROUND_COLOR COLORS_LIGHT_MODE_SUFFIX] != nil;
    for (NSString *colorName in [ProfileModel colorKeysWithModes:presetUsesModes]) {
        iTermColorDictionary *colorDict = [settings iterm_presetColorWithName:colorName];
        if (colorDict) {
            [self setSessionSpecificProfileValues:@{ colorName: colorDict }];
        }
    }
    [self setSessionSpecificProfileValues:@{ KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: @(presetUsesModes) }];
}

- (void)sessionProfileDidChange {
    [_profileOverrides refreshSession:self];
}

- (BOOL)reloadProfile {
    const BOOL changed = [_profileOverrides reloadSession:self];
    [self profileNameDidChangeTo:_profile[KEY_NAME]];
    return changed;
}

- (NSString *)amendedColorKey:(NSString *)baseKey {
    return iTermAmendedColorKey(baseKey, self.profile, NSApp.effectiveAppearance.it_isDark);
}

- (void)loadColorsFromProfile:(Profile *)aDict {
    const BOOL dark = [NSApp effectiveAppearance].it_isDark;
    NSDictionary *colorTable = [PTYSessionProfilePalette tableForProfile:aDict dark:dark];
    const BOOL didUseSelectedTextColor = [iTermProfilePreferences boolForKey:iTermAmendedColorKey(KEY_USE_SELECTED_TEXT_COLOR, self.profile, dark) inProfile:self.profile];
    const BOOL willUseSelectedTextColor = [iTermProfilePreferences boolForKey:iTermAmendedColorKey(KEY_USE_SELECTED_TEXT_COLOR, aDict, dark) inProfile:aDict];

    [_screen setColorsFromDictionary:colorTable harmonize:[iTermProfilePreferences boolForKey:iTermAmendedColorKey(KEY_HARMONIZE_256_COLORS, aDict, dark)
                                                                                    inProfile:aDict]];

    if (didUseSelectedTextColor != willUseSelectedTextColor) {
        [_textview updatePortholeColorsWithUseSelectedTextColor:willUseSelectedTextColor
                                                    deferUpdate:YES];
    }
    self.cursorGuideColor = [[iTermProfilePreferences objectForKey:iTermAmendedColorKey(KEY_CURSOR_GUIDE_COLOR, aDict, dark)
                                                         inProfile:aDict] colorValueForKey:iTermAmendedColorKey(KEY_CURSOR_GUIDE_COLOR, aDict, dark)];
    if (!_cursorGuideSettingHasChanged) {
        _textview.highlightCursorLine = [iTermProfilePreferences boolForKey:iTermAmendedColorKey(KEY_USE_CURSOR_GUIDE, aDict, dark)
                                                                  inProfile:aDict];
    }

    self.useActivePaneBorder = [iTermProfilePreferences boolForKey:iTermAmendedColorKey(KEY_USE_ACTIVE_PANE_BORDER, aDict, dark)
                                                         inProfile:aDict];
    self.activePaneBorderColor = [[iTermProfilePreferences objectForKey:iTermAmendedColorKey(KEY_ACTIVE_PANE_BORDER_COLOR, aDict, dark)
                                                              inProfile:aDict] colorValueForKey:iTermAmendedColorKey(KEY_ACTIVE_PANE_BORDER_COLOR, aDict, dark)];

    [self setSmartCursorColor:[iTermProfilePreferences boolForKey:iTermAmendedColorKey(KEY_SMART_CURSOR_COLOR, aDict, dark)
                                                        inProfile:aDict]];

    DLog(@"set min contrast to %f using key %@", [iTermProfilePreferences floatForKey:iTermAmendedColorKey(KEY_MINIMUM_CONTRAST, aDict, dark)
                                                                            inProfile:aDict], iTermAmendedColorKey(KEY_MINIMUM_CONTRAST, aDict, dark));
    [self setMinimumContrast:[iTermProfilePreferences floatForKey:iTermAmendedColorKey(KEY_MINIMUM_CONTRAST, aDict, dark)
                                                        inProfile:aDict]];
}

- (NSColor *)effectiveUnprocessedBackgroundColor {
    NSColor *color = _textview.colorForMargins;
    if (color) {
        return color;
    }
    return [self.screen.colorMap colorForKey:kColorMapBackground];
}

- (NSColor *)effectiveProcessedBackgroundColor {
    NSColor *unprocessed = self.effectiveUnprocessedBackgroundColor;
    return [_screen.colorMap processedBackgroundColorForBackgroundColor:unprocessed];
}

// Restore a color to the value in `profile`.
- (NSDictionary<NSNumber *, id> *)resetColorWithKey:(int)colorKey
                                        fromProfile:(Profile *)profile
                                         profileKey:(NSString *)profileKey
                                               dark:(BOOL)dark {
    DLog(@"resetColorWithKey:%d fromProfile:%@", colorKey, profile[KEY_GUID]);
    if (!profile) {
        DLog(@"No original profile");
        return @{};
    }

    NSColor *color = [iTermProfilePreferences colorForKey:profileKey
                                                     dark:dark
                                                  profile:profile];
    if (!color) {
        return @{};
    }
    if (profileKey) {
        [self setSessionSpecificProfileValues:@{ profileKey: [color dictionaryValue] }];
        return @{};
    }
    return @{ @(colorKey): color };
}

- (void)setPreferencesFromAddressBookEntry:(NSDictionary *)aePrefs {
    _modeHandler.mode = iTermSessionModeDefault;
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [self reallySetPreferencesFromAddressBookEntry:aePrefs terminal:terminal];
    }];
}

- (void)reallySetPreferencesFromAddressBookEntry:(NSDictionary *)aePrefs
                                        terminal:(VT100Terminal *)terminal {
    NSDictionary *aDict = aePrefs;

    if (aDict == nil) {
        DLog(@"nil dict, use default");
        aDict = [[ProfileModel sharedInstance] defaultBookmark];
    }
    if (aDict == nil) {
        DLog(@"uh oh! no default dict!");
        return;
    }
    DLog(@"%@: set prefs to address book entry:\n%@", self, aDict);

    if ([self isTmuxClient] && ![_profile[KEY_NAME] isEqualToString:aePrefs[KEY_NAME]]) {
        _swiftState.tmuxMonitorCoordinator.tmuxTitleOutOfSync = YES;
    }

    [self loadColorsFromProfile:aDict];

    [_backgroundImageSource applyProfile:aDict];
    [self setBackgroundImageMode:[iTermProfilePreferences unsignedIntegerForKey:KEY_BACKGROUND_IMAGE_MODE
                                                                      inProfile:aDict]];

    [self setColorFgBgVariable:[PTYSessionProfilePalette colorFgBgForProfile:aDict
                                                                   keyProfile:self.profile
                                                                         dark:NSApp.effectiveAppearance.it_isDark]];

    // transparency
    [self setTransparency:[iTermProfilePreferences floatForKey:KEY_TRANSPARENCY inProfile:aDict]];
    [self setTransparencyAffectsOnlyDefaultBackgroundColor:[iTermProfilePreferences floatForKey:KEY_TRANSPARENCY_AFFECTS_ONLY_DEFAULT_BACKGROUND_COLOR inProfile:aDict]];

    [self applyProfileTypography:aDict];

    PTYTab* currentTab = [[_delegate parentWindow] currentTab];
    if (currentTab == nil || [_delegate sessionBelongsToVisibleTab]) {
        [_delegate recheckBlur];
    }

    [_textview applySelectionAndGlyphProfile:aDict];
    [self setEncoding:[iTermProfilePreferences unsignedIntegerForKey:KEY_CHARACTER_ENCODING inProfile:aDict]
             terminal:terminal];
    [self setTermVariable:[iTermProfilePreferences stringForKey:KEY_TERMINAL_TYPE inProfile:aDict]
                 terminal:terminal];
    [terminal setAnswerBackString:[iTermProfilePreferences stringForKey:KEY_ANSWERBACK_STRING inProfile:aDict]];
    [_profileApplication applyBehavior:aDict toSession:self];
    [self setUnicodeVersion:[iTermProfilePreferences integerForKey:KEY_UNICODE_VERSION
                                                         inProfile:aDict]];
    [self applyTerminalModesFromProfile:aDict terminal:terminal];
    [self applyProfileDecorations:aDict];

    [_profileApplication applyLabels:aDict toSession:self];

    if (!_apsContext) {
        _apsContext = [[iTermAutomaticProfileSwitchingSession alloc] initWithScope:self.variablesScope];
        _apsContext.delegate = self;
    }

    [_profileApplication refreshBadgeInSession:self];
    [self setFontTable:[iTermFontTable fontTableForProfile:aDict]
     horizontalSpacing:[iTermProfilePreferences floatForKey:KEY_HORIZONTAL_SPACING inProfile:aDict]
       verticalSpacing:[iTermProfilePreferences floatForKey:KEY_VERTICAL_SPACING inProfile:aDict]];

    [self updateSessionHotkeyForProfile:aDict];
    [[_delegate realParentWindow] invalidateRestorableState];

    const int modifyOtherKeysTerminalSetting = _screen.terminalSendModifiers[4].intValue;
    if (modifyOtherKeysTerminalSetting == -1) {
        const BOOL profileWantsTickit = [iTermProfilePreferences boolForKey:KEY_USE_LIBTICKIT_PROTOCOL
                                                                  inProfile:aDict];
        if (profileWantsTickit) {
            [self setKeyMappingMode:iTermKeyMappingModeCSIu];
        }
    }

    if (self.isTmuxClient) {
        NSDictionary *tabColorDict = [iTermProfilePreferences objectForTabColorKey:KEY_TAB_COLOR dark:_screen.colorMap.darkMode profile:aDict];
        if (![iTermProfilePreferences boolForTabColorKey:KEY_USE_TAB_COLOR dark:_screen.colorMap.darkMode profile:aDict]) {
            tabColorDict = nil;
        }
        NSColor *tabColor = [ITAddressBookMgr decodeColor:tabColorDict];
        [self.tmuxController setTabColorString:tabColor ? [tabColor hexString] : iTermTmuxTabColorNone
                                 forWindowPane:self.tmuxPane];
    }

    [_swiftState.geometryAndBindingsCoordinator updateBindingsFromProfile:aDict];
    [self.delegate sessionDidChangeGraphic:self
                                shouldShow:[self shouldShowTabGraphicForProfile:aDict]
                                     image:[self tabGraphicForProfile:aDict]];
    [self.delegate sessionUpdateMetalAllowed];
    [self profileNameDidChangeTo:self.profile[KEY_NAME]];
    [_view.title updateLockButton];
}

- (void)removeBindings {
    [_swiftState.geometryAndBindingsCoordinator removeBindings];
}

- (void)makeBindings:(NSDictionary *)bindings {
    [_swiftState.geometryAndBindingsCoordinator makeBindings:bindings];
}

- (iTermStatusBarViewController *)statusBarViewController {
    return _swiftState.statusBarCoordinator.viewController;
}

- (NSNumber *)cursorTypeOverride {
    return _swiftState.terminalCursor.typeOverride;
}

- (void)setCursorTypeOverride:(NSNumber *)cursorTypeOverride {
    _swiftState.terminalCursor.typeOverride = cursorTypeOverride;
    [self.textview setCursorType:self.cursorType];
}

- (ITermCursorType)cursorType {
    NSNumber *const override = self.cursorTypeOverride;
    if (override) {
        return override.integerValue;
    }
    return [iTermProfilePreferences intForKey:KEY_CURSOR_TYPE inProfile:_profile];
}

- (void)invalidateStatusBar {
    [_view invalidateStatusBar];
    [_delegate sessionDidInvalidateStatusBar:self];
}

- (void)setKeyMappingMode:(iTermKeyMappingMode)mode {
    _swiftState.inputModeCoordinator.keyMappingMode = mode;
}

- (void)updateKeyMapper {
    [_swiftState.inputModeCoordinator updateKeyMapper];
}

- (NSString *)subtitle {
    return _profileApplication.subtitle;
}

- (BOOL)checkForCyclesInSwiftyStrings {
    iTermSwiftyStringGraph *graph = [[iTermSwiftyStringGraph alloc] init];
    [graph addSwiftyString:_autoNameSwiftyString
            withFormatPath:iTermVariableKeySessionAutoNameFormat
            evaluationPath:iTermVariableKeySessionAutoName
                     scope:self.variablesScope];
    iTermSwiftyString *badge = _profileApplication.badge;
    if (badge) {
        [graph addSwiftyString:badge
                withFormatPath:nil
                evaluationPath:iTermVariableKeySessionBadge
                         scope:self.variablesScope];
    }
    [self.delegate sessionAddSwiftyStringsToGraph:graph];
    [graph addEdgeFromPath:iTermVariableKeySessionAutoNameFormat
                    toPath:iTermVariableKeySessionName
                     scope:self.variablesScope];
    return graph.containsCycle;
}

- (NSString *)badgeLabel {
    return _profileApplication.badge.evaluatedString;
}

- (BOOL)isAtShellPrompt {
    return _commandSelection.isAtShellPrompt;
}

// You're processing if data was read off the socket in the last "idleTimeSeconds".
- (BOOL)isProcessing {
    return [_swiftState.activityAndCadenceCoordinator isProcessingWithLastOutput:_lastOutputIgnoringOutputAfterResizing];
}

// You're idle if it's been one second since isProcessing was true.
- (BOOL)isIdle {
    return [_swiftState.activityAndCadenceCoordinator isIdleWithLastOutput:_lastOutputIgnoringOutputAfterResizing];
}

- (void)setDelegate:(id<PTYSessionDelegate>)delegate {
    if ([self isTmuxClient]) {
        [_tmuxController deregisterWindow:[_delegate tmuxWindow]
                               windowPane:self.tmuxPane
                                  session:self];
    }
    BOOL needsTermID = (_delegate == nil);
    _delegate = delegate;
    if ([self isTmuxClient]) {
        [_tmuxController registerSession:self
                                withPane:self.tmuxPane
                                inWindow:[_delegate tmuxWindow]];
    }
    DLog(@"Fit layout to window on session delegate change");
    [_tmuxController fitLayoutToWindows];
    [self useTransparencyDidChange];
    [self.variablesScope setValue:[delegate sessionTabVariables]
                 forVariableNamed:iTermVariableKeySessionTab
                             weak:YES];
    if (needsTermID) {
        [self setTermIDIfPossible];
    }
    // useTransparency may have just changed.
    [self invalidateBlend];
    if (delegate) {
        [self didAssignDelegate];
    }
}

- (NSString *)name {
    return [self.variablesScope valueForVariableName:iTermVariableKeySessionName] ?: [self.variablesScope valueForVariableName:iTermVariableKeySessionProfileName] ?: @"Untitled";
}

- (void)setIconName:(NSString *)theName {
    DLog(@"Assign to autoNameFormat <- %@", theName);
    [self.variablesScope setValuesFromDictionary:@{ iTermVariableKeySessionAutoNameFormat: theName ?: [NSNull null],
                                                    iTermVariableKeySessionIconName: theName ?: [NSNull null] }];
    [_swiftState.tmuxMonitorCoordinator updateTitleMonitorOnce];
    [[_swiftState.tmuxMonitorCoordinator tmuxForegroundJobMonitor] updateOnce];
    _titleDirty = YES;
}

- (void)resetIconName {
    DLog(@"Reset icon name");
    [self.variablesScope setValue:nil forVariableNamed:iTermVariableKeySessionIconName];
    [self profileNameDidChangeTo:self.profile[KEY_NAME]];
    [self resetSessionNameTitleComponents];
}

- (void)setWindowTitle:(NSString *)title {
    [self.variablesScope setValue:title forVariableNamed:iTermVariableKeySessionWindowName];
    _titleDirty = YES;
    [_swiftState.tmuxMonitorCoordinator updateTitleMonitorOnce];
    [[_swiftState.tmuxMonitorCoordinator tmuxForegroundJobMonitor] updateOnce];
}

- (BOOL)shouldShowTabGraphic {
    return [_swiftState.focusAndGraphicCoordinator shouldShowTabGraphic];
}

- (BOOL)shouldShowTabGraphicForProfile:(Profile *)profile {
    return [_swiftState.focusAndGraphicCoordinator shouldShowTabGraphicForProfile:profile];
}

- (NSImage *)tabGraphic {
    return [_swiftState.focusAndGraphicCoordinator tabGraphic];
}

- (NSImage *)tabGraphicForProfile:(Profile *)profile {
    return [_swiftState.focusAndGraphicCoordinator tabGraphicForProfile:profile];
}

- (NSImage *)customIconImage {
    return [_swiftState.focusAndGraphicCoordinator customIconImage];
}

- (NSImage *)customIconImageForProfile:(Profile *)profile {
    return [_swiftState.focusAndGraphicCoordinator customIconImageForProfile:profile];
}

- (NSString *)windowTitle {
    return _nameController.presentationWindowTitle;
}

- (void)pushWindowTitle {
    [_nameController pushWindowTitle];
}

- (void)popWindowTitle {
    NSString *title = [_nameController popWindowTitle];
    [self setWindowTitle:title];
}

- (void)pushIconTitle {
    [_nameController pushIconTitle];
}

- (void)popIconTitle {
    NSString *theName = [_nameController popIconTitle];
    if (!theName) {
        [self resetIconName];
    } else {
        [self setIconName:theName];
    }
}

- (void)userInitiatedReset {
    _modeHandler.mode = iTermSessionModeDefault;
    [_swiftState.hostHistory removeAll];
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [terminal resetForReason:VT100TerminalResetReasonUserRequest];
    }];
    [self updateDisplayBecause:@"reset terminal"];
}

- (void)resetForRelaunch {
    _taskLifecycle.execDidFail = NO;
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        [terminal resetForRelaunch];
    }];
}

- (void)setTermVariable:(NSString *)termVariable terminal:(VT100Terminal *)terminal {
    if (self.isTmuxClient) {
        return;
    }
    _termVariable = [termVariable copy];
    [terminal setTermType:_termVariable];
}

- (void)setView:(SessionView *)newView {
    if (_view.searchResultsMinimapViewDelegate == _textview.findOnPageHelper) {
        _view.searchResultsMinimapViewDelegate = nil;
    }
    _view = newView;
    newView.delegate = self;
    newView.searchResultsMinimapViewDelegate = _textview.findOnPageHelper;
    newView.driver.dataSource = _metalGlue;
    [newView updateTitleFrame];
    [_view setFindDriverDelegate:self];
    [self updateViewBackgroundImage];
    [newView.title updateLockButton];
}

- (NSStringEncoding)encoding {
    return _screen.terminalEncoding;
}

- (void)setEncoding:(NSStringEncoding)encoding terminal:(VT100Terminal *)terminal {
    [terminal setEncoding:encoding];
}

- (NSString *)tty {
    return [_shell tty];
}

- (void)setBackgroundImageMode:(iTermBackgroundImageMode)mode {
    _backgroundImageMode = mode;
    [_backgroundDrawingHelper invalidate];
    [self setBackgroundImagePath:_backgroundImageSource.path];
    if ([iTermPreferences perPaneBackgroundImage]) {
        self.view.imageMode = mode;
    }
}

- (NSString *)backgroundImagePath {
    return _backgroundImageSource.path;
}

// This intentionally does all the work when the path gets set to the same value because that's how
// we reload when the image mode changes.
- (void)setBackgroundImagePath:(NSString *)interpolatedString {
    _backgroundImageSource.path = interpolatedString;
}

- (void)reallySetBackgroundImagePath:(NSString *)imageFilePath {
    DLog(@"reallySetBackgroundImagePath:%@", imageFilePath);
    if ([imageFilePath length]) {
        if ([imageFilePath isAbsolutePath] == NO) {
            NSBundle *myBundle = [NSBundle bundleForClass:[self class]];
            imageFilePath = [myBundle pathForResource:imageFilePath ofType:@""];
            DLog(@"Not an absolute path. Use bundle-relative path of %@", imageFilePath);
        }
        self.backgroundImage = [[iTermSharedImageStore sharedInstance] imageWithContentsOfFile:[imageFilePath stringByExpandingTildeInPath]];
    } else {
        DLog(@"Clearing abackground image");
        self.backgroundImage = nil;
    }

    _patternedImage = nil;

    [_textview requestDelegateRedraw];
    [self invalidateBlend];
}

- (CGFloat)effectiveBlend {
    if (!self.effectiveBackgroundImage) {
        return 0;
    }
    if ([iTermPreferences perPaneBackgroundImage]) {
        return self.desiredBlend;
    } else {
        if (self.backgroundImage) {
            return self.desiredBlend;
        }
        // I don't have a background image so inherit the blend setting of the active session.
        return [self.delegate sessionBlend];
    }
}

- (CGFloat)desiredBlend {
    return [iTermProfilePreferences floatForKey:KEY_BLEND inProfile:self.profile];
}

- (iTermImageWrapper *)effectiveBackgroundImage {
    if ([iTermPreferences perPaneBackgroundImage]) {
        return _backgroundImage;
    } else {
        return [self.delegate sessionBackgroundImage];
    }
}

- (iTermBackgroundImageMode)effectiveBackgroundImageMode {
    if ([iTermPreferences perPaneBackgroundImage]) {
        return _backgroundImageMode;
    } else {
        return [self.delegate sessionBackgroundImageMode];
    }
}

- (BOOL)shouldDrawBackgroundImageManually {
    return [NSView iterm_takingSnapshot];
}

- (void)updateViewBackgroundImage {
    if ([iTermPreferences perPaneBackgroundImage]) {
        DLog(@"Update per-pane background image");
        self.view.image = _backgroundImage;
        [self.view setImageMode:_backgroundImageMode];
        [self.view setTerminalBackgroundColor:[self effectiveProcessedBackgroundColor]];
        return;
    }
    self.view.image = nil;
    [self.view setTerminalBackgroundColor:[self processedBackgroundColor]];
    [self invalidateBlend];
    [self.delegate session:self
        setBackgroundImage:_backgroundImage
                      mode:_backgroundImageMode
           backgroundColor:[self processedBackgroundColor]];
}

- (void)setBackgroundImage:(iTermImageWrapper *)backgroundImage {
    DLog(@"setBackgroundImage:%@", backgroundImage);
    _backgroundImage = backgroundImage;
    [self updateViewBackgroundImage];
}

- (void)setSmartCursorColor:(BOOL)value {
    [[self textview] setUseSmartCursorColor:value];
}

- (void)setMinimumContrast:(float)value {
    [[self textview] setMinimumContrast:value];
}

- (void)useTransparencyDidChange {
    if (_view.window && _delegate.realParentWindow && _textview) {
        if (_view.window && _delegate.realParentWindow && _textview) {
            [_delegate sessionTransparencyDidChange];
            [self invalidateBlend];
        }
    }
}

- (float)transparency
{
    return [_textview transparency];
}

- (void)setTransparency:(float)transparency {
    // Limit transparency because fully transparent windows can't be clicked on.
    if (transparency > 0.9) {
        transparency = 0.9;
    }
    [_textview setTransparency:transparency];
    [self useTransparencyDidChange];
    [self invalidateBlend];
}

- (void)invalidateBlend {
    [_textview requestDelegateRedraw];
    [self.view setNeedsDisplay:YES];
    [self.view setTransparencyAlpha:_textview.transparencyAlpha
                              blend:self.effectiveBlend];
}

- (void)setTransparencyAffectsOnlyDefaultBackgroundColor:(BOOL)value {
    [_textview setTransparencyAffectsOnlyDefaultBackgroundColor:value];
}

- (BOOL)antiIdle {
    return _antiIdleTimer ? YES : NO;
}

- (void)setAntiIdle:(BOOL)set {
    [_antiIdleTimer invalidate];
    _antiIdleTimer = nil;

    _antiIdlePeriod = MAX(_antiIdlePeriod, kMinimumAntiIdlePeriod);

    if (set) {
        _antiIdleTimer = [NSTimer scheduledTimerWithTimeInterval:_antiIdlePeriod
                                                          target:self.weakSelf
                                                        selector:@selector(doAntiIdle)
                                                        userInfo:nil
                                                         repeats:YES];
    }
}

- (BOOL)useBoldFont {
    return [_textview useBoldFont];
}

- (void)setUseBoldFont:(BOOL)boldFlag
{
    [_textview setUseBoldFont:boldFlag];
}

- (iTermThinStrokesSetting)thinStrokes {
    return _textview.thinStrokes;
}

- (void)setThinStrokes:(iTermThinStrokesSetting)thinStrokes {
    _textview.thinStrokes = thinStrokes;
}

- (void)setAsciiLigatures:(BOOL)asciiLigatures {
    _textview.asciiLigatures = asciiLigatures;
}

- (BOOL)asciiLigatures {
    return _textview.asciiLigatures;
}

- (void)setNonAsciiLigatures:(BOOL)nonAsciiLigatures {
    _textview.nonAsciiLigatures = nonAsciiLigatures;
}

- (BOOL)nonAsciiLigatures {
    return _textview.nonAsciiLigatures;
}

- (BOOL)useItalicFont
{
    return [_textview useItalicFont];
}

- (void)setUseItalicFont:(BOOL)italicFlag
{
    [_textview setUseItalicFont:italicFlag];
}

- (void)setTreatAmbiguousWidthAsDoubleWidth:(BOOL)set {
    _treatAmbiguousWidthAsDoubleWidth = set;
    _tmuxController.ambiguousIsDoubleWidth = set;
}

- (void)setUnicodeVersion:(NSInteger)version {
    _swiftState.terminalPolicyCoordinator.unicodeVersion = version;
    _tmuxController.unicodeVersion = version;
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermUnicodeVersionDidChangeNotification
                                                        object:nil];
}

- (BOOL)xtermMouseReporting {
    if (!_reportRecovery.mouseReportingAllowed) {
        return NO;
    }
    if (!_screen.terminalSoftAlternateScreenMode) {
        return ![iTermProfilePreferences boolForKey:KEY_RESTRICT_MOUSE_REPORTING_TO_ALTERNATE_SCREEN_MODE inProfile:self.profile];
    }
    return YES;
}

- (void)setXtermMouseReportingEverAllowed:(BOOL)set
{
    _reportRecovery.mouseReportingAllowed = set;
    [_textview updateCursor:[NSApp currentEvent]];
}

- (BOOL)logging {
    return _swiftState.logging.enabled;
}

- (void)logStart {
    __weak __typeof(self) weakSelf = self;
    [iTermSavePanel showLogInWindow:self.delegate.realParentWindow.window
                          completion:^(NSString *filename, BOOL append, iTermLoggingStyle style) {
        PTYSession *session = weakSelf;
        if (filename) {
            [session.swiftState.logging startAt:filename style:style append:@(append) program:session.swiftState.launchProgram.command];
        }
    }];
}

- (void)logStop {
    [_swiftState.logging stop];
}

- (void)clearBuffer {
    _modeHandler.mode = iTermSessionModeDefault;
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState clearBufferWithoutTriggersSavingPrompt:YES];
        if (self.isTmuxClient) {
            [_tmuxController clearHistoryForWindowPane:self.tmuxPane];
        }
        if ([iTermAdvancedSettingsModel jiggleTTYSizeOnClearBuffer]) {
            [self jiggle];
        }
        _view.scrollview.ptyVerticalScroller.userScroll = NO;
    }];
}

- (void)jiggle {
    DLog(@"%@", [NSThread callStackSymbols]);
    [self.shell.winSizeController jiggle];
}

- (void)clearScrollbackBuffer {
    _modeHandler.mode = iTermSessionModeDefault;
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState clearScrollbackBuffer];
    }];
    if (self.isTmuxClient) {
        [_tmuxController clearHistoryForWindowPane:self.tmuxPane];
    }
}

- (BOOL)shouldSendEscPrefixForModifier:(unsigned int)modmask {
    if ([self optionKey] == OPT_ESC) {
        if ((modmask == NSEventModifierFlagOption) ||
            (modmask & NSLeftAlternateKeyMask) == NSLeftAlternateKeyMask) {
            return YES;
        }
    }
    if ([self rightOptionKey] == OPT_ESC) {
        if ((modmask & NSRightAlternateKeyMask) == NSRightAlternateKeyMask) {
            return YES;
        }
    }
    return NO;
}

- (void)setScrollViewDocumentView {
    const BOOL shouldUpdateLayout = (_view.scrollview.documentView == nil && _wrapper != nil);
    [_view.scrollview setDocumentView:_wrapper];
    NSRect rect = {
        .origin = NSZeroPoint,
        .size = _view.scrollview.contentSize
    };
    _wrapper.frame = rect;
    [_textview refresh];
    if (shouldUpdateLayout) {
        DLog(@"Document view went from nil to %@ so update layout", _wrapper);
        [_view updateLayout];
    }
}

- (Profile *)justProfile {
    return _profile ?: @{};
}

- (Profile *)originalProfile {
    return _profileOverrides.original;
}

- (void)setProfile:(Profile *)newProfile {
    ITAssertWithMessage(newProfile != nil, @"A session profile is required");
    NSMutableDictionary *mutableProfile = [newProfile mutableCopy];
    [ProfileModel migratePromptOnCloseInMutableBookmark:mutableProfile];
    [_profileOverrides willInstallProfile:mutableProfile];

    const CGFloat previousRightExtra = [self desiredRightExtra];
    _profile = mutableProfile;
    if (previousRightExtra != self.desiredRightExtra) {
        [self.delegate.realParentWindow rightExtraDidChange];
    }
    [self profileNameDidChangeTo:self.profile[KEY_NAME]];
    [self invalidateBlend];
    [[_delegate realParentWindow] invalidateRestorableState];
    [[_delegate realParentWindow] updateTabColors];
    [_delegate sessionDidUpdatePreferencesFromProfile:self];
    [_nameController setNeedsUpdate];
    _swiftState.alertCoordinator.profileDidChange = YES;
    [self sync];
}

- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)result {
    return [self encodeArrangementWithContents:includeContents
                                       encoder:result
                            replacementProfile:nil
                                   saveProgram:YES
                                  pendingJumps:nil
                                       options:nil];
}

- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)result
                   replacementProfile:(Profile *)replacementProfile
                          saveProgram:(BOOL)saveProgram
                         pendingJumps:(NSArray<iTermSSHReconnectionInfo *> *)pendingJumps
                              options:(NSDictionary *)options {
    DLog(@"Construct arrangement for session %@ with includeContents=%@", self, @(includeContents));
    NSString *activeFilter = _swiftState.findCoordinator.currentFilter;
    if (activeFilter.length && _liveSession != nil) {
        DLog(@"Encode live session because this one is filtered.");
        const BOOL ok = [_liveSession encodeArrangementWithContents:includeContents encoder:result];
        if (ok && includeContents) {
            result[SESSION_ARRANGEMENT_FILTER] = activeFilter;
        }
        return ok;
    }
    result[SESSION_ARRANGEMENT_COLUMNS] = @(_screen.width);
    result[SESSION_ARRANGEMENT_ROWS] = @(_screen.height);
    result[SESSION_ARRANGEMENT_BOOKMARK] = replacementProfile ?: _profile;

    if (_swiftState.launchProgram.substitutions) {
        result[SESSION_ARRANGEMENT_SUBSTITUTIONS] = _swiftState.launchProgram.substitutions;
    }

    if (saveProgram) {
        NSDictionary *descriptor = [PTYSessionArrangementProgram encodeCommand:_swiftState.launchProgram.command customShell:_swiftState.launchProgram.customShell];
        if (descriptor) {
            result[SESSION_ARRANGEMENT_PROGRAM] = descriptor;
        }
    }
    if (pendingJumps) {
        result[SESSION_ARRANGEMENT_PENDING_JUMPS] = [pendingJumps mapWithBlock:^id _Nullable(iTermSSHReconnectionInfo * _Nonnull info) {
            return [info serialized];
        }];
    }
    if (includeContents) {
        [_keyLabelState encodeInto:result];
        result[SESSION_ARRANGEMENT_ENVIRONMENT] = self.environment ?: @{};
    }
    result[SESSION_ARRANGEMENT_IS_UTF_8] = @(_swiftState.launchProgram.utf8.boolValue);
    result[SESSION_ARRANGEMENT_SHORT_LIVED_SINGLE_USE] = @(self.shortLivedSingleUse);
    if (self.hostnameToShell && includeContents) {
        result[SESSION_ARRANGEMENT_HOSTNAME_TO_SHELL] = [self.hostnameToShell copy];
    }

    NSDictionary *shortcutDictionary = [[[iTermSessionHotkeyController sharedInstance] shortcutForSession:self] dictionaryValue];
    if (shortcutDictionary) {
        result[SESSION_ARRANGEMENT_HOTKEY] = shortcutDictionary;
    }

    [PTYSessionArrangementState encodeNameOfSession:self with:result];
    if (includeContents) {
        __block int numberOfLinesDropped = 0;
        const BOOL unlimited = [options[PTYSessionArrangementOptionsUnlimitedHistory] boolValue];
        [result encodeDictionaryWithKey:SESSION_ARRANGEMENT_CONTENTS
                             generation:iTermGenerationAlwaysEncode
                                  block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
            return [_screen encodeContents:encoder
                              linesDropped:&numberOfLinesDropped
                                 unlimited:unlimited];
        }];
        [PTYSessionArrangementState encodeVariables:_variables with:result];
        result[SESSION_ARRANGEMENT_ALERT_ON_NEXT_MARK] = @(_alertOnNextMark);
        result[SESSION_ARRANGEMENT_LOCKED] = @(_locked);
        result[SESSION_ARRANGEMENT_CURSOR_GUIDE] = @(_textview.highlightCursorLine);
        result[SESSION_ARRANGEMENT_CURSOR_TYPE_OVERRIDE] = self.cursorTypeOverride;
        result[SESSION_ARRANGEMENT_SELECTION] =
        [self.textview.selection dictionaryValueWithYOffset:-numberOfLinesDropped
                                    totalScrollbackOverflow:_screen.totalScrollbackOverflow];
        result[SESSION_ARRANGEMENT_APS] = [_automaticProfileSwitcher savedState];
        result[SESSION_ARRANGEMENT_SSH_STATE] = @(_sshState);
        if (_conductor) {
            NSString *json = _conductor.jsonValue;
            if (json) {
                result[SESSION_ARRANGEMENT_CONDUCTOR] = json;
            }
        }
        result[SESSION_ARRANGEMENT_TIMESTAMP_BASELINE] = @(_textview.timestampBaseline);
    } else {
        if (_conductor &&
            [self.profile[KEY_CUSTOM_COMMAND] isEqualTo:kProfilePreferenceCommandTypeSSHValue]) {
            result[SESSION_ARRANGEMENT_PENDING_JUMPS] = [self.sshCommandLineSequence mapWithBlock:^id _Nullable(iTermSSHReconnectionInfo * _Nonnull anObject) {
                return anObject.serialized;
            }];
        }
    }

    if (includeContents || [options[PTYSessionArrangementOptionsForDuplication] boolValue]) {
        // Reserved for future use
    }

    result[SESSION_ARRANGEMENT_GUID] = _guid;
    result[SESSION_ARRANGEMENT_STABLE_ID] = _stableID;
    [PTYSessionArrangementState encodeActivityOfSession:self with:result];
    if (_liveSession && includeContents && !_replay) {
        [result encodeDictionaryWithKey:SESSION_ARRANGEMENT_LIVE_SESSION
                             generation:iTermGenerationAlwaysEncode
                                  block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
            return [_liveSession encodeArrangementWithContents:includeContents
                                                       encoder:encoder];
        }];
    }
    DLog(@"self.isTmuxClient=%@", @(self.isTmuxClient));
    if (includeContents && !self.isTmuxClient) {
        DLog(@"Can include restoration info. runJobsInServers=%@ isSessionRestorationPossible=%@",
             @([iTermAdvancedSettingsModel runJobsInServers]),
             @(_shell.isSessionRestorationPossible));
        // These values are used for restoring sessions after a crash. It's only saved when contents
        // are included since saved window arrangements have no business knowing the process id.
        if ([iTermAdvancedSettingsModel runJobsInServers] && _shell.isSessionRestorationPossible) {
            NSObject *restorationIdentifier = _shell.sessionRestorationIdentifier;
            DLog(@"Can save restoration id. restorationIdentifier=%@", restorationIdentifier);
            if ([restorationIdentifier isKindOfClass:[NSNumber class]]) {
                result[SESSION_ARRANGEMENT_SERVER_PID] = restorationIdentifier;
            } else if ([restorationIdentifier isKindOfClass:[NSDictionary class]]) {
                result[SESSION_ARRANGEMENT_SERVER_DICT] = restorationIdentifier;
            }
            if (self.tty) {
                result[SESSION_ARRANGEMENT_TTY] = self.tty;
            }
        }
    }
    if (includeContents) {
        result[SESSION_ARRANGEMENT_AUTOLOG_FILENAME] = _swiftState.logging.activePath;
    }
    if (_cookie && includeContents) {
        result[SESSION_ARRANGEMENT_REUSABLE_COOKIE] = _cookie;
    }
    NSArray *overrides = [_profileOverrides arrangementFieldsForProfile:_profile replacement:replacementProfile];
    if (overrides) {
        result[SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS] = overrides;
    }
    if (self.tmuxMode == TMUX_GATEWAY && self.tmuxController.sessionName && includeContents) {
        result[SESSION_ARRANGEMENT_IS_TMUX_GATEWAY] = @YES;
        result[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID] = @(self.tmuxController.sessionId);
        result[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME] = self.tmuxController.sessionName;
        NSString *dcsID = [self.tmuxController.gateway.dcsID copy];
        if (dcsID) {
            result[SESSION_ARRANGEMENT_TMUX_DCS_ID] = dcsID;
        }
    }
    if (_conductor && includeContents) {
        result[SESSION_ARRANGEMENT_CONDUCTOR_DCS_ID] = _conductor.dcsID;
        result[SESSION_ARRANGEMENT_CONDUCTOR_TREE] = _conductor.tree.it_keyValueCodedData;
    }

    result[SESSION_ARRANGEMENT_SHOULD_EXPECT_PROMPT_MARKS] = @(_screen.shouldExpectPromptMarks);
    if (includeContents) {
        result[SESSION_ARRANGEMENT_COMMANDS] = self.commands;
        [_directoryTracker encodeArrangementWith:result];
    }
    [PTYSessionArrangementState encodeClippingsOfSession:self with:result];

    // Workgroup peer-group membership. The descriptor is opaque here:
    // iTermWorkgroupRestoration owns its schema and embeds the other
    // (buried) peers' arrangements so the group can be rebuilt on
    // relaunch. Returns nil unless self is the visible/anchor member of
    // a peer group.
    NSDictionary *workgroupState = [iTermWorkgroupRestoration encodeStateForSession:self
                                                                   includeContents:includeContents];
    if (workgroupState) {
        result[SESSION_ARRANGEMENT_WORKGROUP] = workgroupState;
    }

    NSString *pwd = [self currentLocalWorkingDirectory];
    result[SESSION_ARRANGEMENT_WORKING_DIRECTORY] = pwd ? pwd : @"";

    if (includeContents) {
        NSDictionary *tabStatusDict = [_tabStatus arrangementDictionary];
        if (tabStatusDict) {
            result[SESSION_ARRANGEMENT_TAB_STATUS] = tabStatusDict;
        }
        if (_sessionNoteModel.hasContent) {
            [result encodeChildWithKey:SESSION_ARRANGEMENT_SESSION_NOTE
                            identifier:@"note"
                            generation:_sessionNoteModel.generation
                                 block:^BOOL(id<iTermEncoderAdapter> encoder) {
                [_sessionNoteModel encodeWithAdapter:encoder];
                return YES;
            }];
        }
    }
    return YES;
}

+ (NSDictionary *)arrangementForChannelID:(NSString *)channelID
                                  profile:(Profile *)profile
                         workingDirectory:(NSString *)workingDirectory
                                     size:(VT100GridSize)size {
    return [@{
        SESSION_ARRANGEMENT_COLUMNS: @(size.width),
        SESSION_ARRANGEMENT_ROWS: @(size.height),
        SESSION_ARRANGEMENT_BOOKMARK: profile,
        SESSION_ARRANGEMENT_WORKING_DIRECTORY: workingDirectory ?: [NSNull null],
        SESSION_ARRANGEMENT_CHANNEL_ID: channelID
    } dictionaryByRemovingNullValues];
}

+ (NSDictionary *)arrangementFromTmuxParsedLayout:(NSDictionary *)parseNode
                                         bookmark:(Profile *)bookmark
                                   tmuxController:(TmuxController *)tmuxController
                                           window:(int)window {
    NSMutableDictionary* result = [NSMutableDictionary dictionaryWithCapacity:3];
    [result setObject:[parseNode objectForKey:kLayoutDictWidthKey] forKey:SESSION_ARRANGEMENT_COLUMNS];
    [result setObject:[parseNode objectForKey:kLayoutDictHeightKey] forKey:SESSION_ARRANGEMENT_ROWS];
    [result setObject:bookmark forKey:SESSION_ARRANGEMENT_BOOKMARK];
    [result setObject:@"" forKey:SESSION_ARRANGEMENT_WORKING_DIRECTORY];
    [result setObject:[parseNode objectForKey:kLayoutDictWindowPaneKey] forKey:SESSION_ARRANGEMENT_TMUX_PANE];
    NSDictionary *hotkey = parseNode[kLayoutDictHotkeyKey];
    if (hotkey) {
        [result setObject:hotkey forKey:SESSION_ARRANGEMENT_HOTKEY];
    }
    NSObject *value = [parseNode objectForKey:kLayoutDictHistoryKey];
    if (value) {
        [result setObject:value forKey:SESSION_ARRANGEMENT_TMUX_HISTORY];
    }
    value = [parseNode objectForKey:kLayoutDictAltHistoryKey];
    if (value) {
        [result setObject:value forKey:SESSION_ARRANGEMENT_TMUX_ALT_HISTORY];
    }
    value = [parseNode objectForKey:kLayoutDictStateKey];
    if (value) {
        [result setObject:value forKey:SESSION_ARRANGEMENT_TMUX_STATE];
    }
    value = parseNode[kLayoutDictTabColorKey];
    if (value) {
        result[SESSION_ARRANGEMENT_TMUX_TAB_COLOR] = value;
    }
    NSDictionary *fontOverrides = [tmuxController fontOverridesForWindow:window];
    if (fontOverrides) {
        result[SESSION_ARRANGEMENT_FONT_OVERRIDES] = fontOverrides;
    }
    NSDictionary *keyboardMapOverrides = tmuxController.sharedKeyMappingOverrides;
    if (keyboardMapOverrides) {
        result[SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES] = [keyboardMapOverrides copy];
    }
    return result;
}

- (BOOL)shouldUpdateTitles:(NSTimeInterval)now {
    // Update window info for the active tab.
    if (!self.jobName) {
        return YES;
    }
    if ([self.processInfoProvider processIsDirty:_shell.pid]) {
        DLog(@"Update title immediately because process %@ is dirty", @(_shell.pid));
        return YES;
    }

    static const NSTimeInterval dirtyTitlePeriod = 0.02;
    static const NSTimeInterval pollingTitlePeriod = 0.7;
    const NSTimeInterval elapsedTime = now - _swiftState.activityAndCadenceCoordinator.lastUpdate;
    const NSTimeInterval deadline = _titleDirty ? dirtyTitlePeriod : pollingTitlePeriod;
    if (elapsedTime >= deadline) {
        return YES;
    }

    return NO;
}

- (void)maybeUpdateTitles {
    const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if ([self shouldUpdateTitles:now]) {
        [self updateTitles];
        _swiftState.activityAndCadenceCoordinator.lastUpdate = now;
        _titleDirty = NO;
    }
}

- (void)updateDisplayBecause:(NSString *)reason {
    DLog(@"updateDisplayBecause:%@ %@", reason, _cadenceController);
    if ([_swiftState.activityAndCadenceCoordinator recordUpdateAndShouldRefreshMetal:self.useMetal]) {
        iTermPreciseTimerSaveLog([NSString stringWithFormat:@"%@: updateDisplay interval", _view.driver.identifier],
                                 _cadenceController.histogram.stringValue);
    }
    _swiftState.activityAndCadenceCoordinator.timerRunning = YES;

    // This syncs with the mutation thread.
    DLog(@"Session %@ calling refresh", self);
    const BOOL somethingIsBlinking = [_textview refresh];

    // Set attributes of tab to indicate idle, processing, etc.
    if (![self isTmuxGateway]) {
        [_delegate updateLabelAttributes];
    }

    if ([_delegate sessionIsActiveInTab:self]) {
        [self maybeUpdateTitles];
    } else {
        [self setCurrentForegroundJobProcessInfo:[self.sessionProcessInfoProvider cachedProcessInfoIfAvailable]];
        [self.view setTitle:_nameController.presentationSessionTitle];
    }

    const BOOL transientTitle = _delegate.realParentWindow.isShowingTransientTitle;
    const BOOL animationPlaying = _textview.getAndResetDrawingAnimatedImageFlag;

    // Even if "active" isn't changing we need the side effect of setActive: that updates the
    // cadence since we might have just become idle.
    self.active = (somethingIsBlinking || transientTitle || animationPlaying);

    if (_view.findViewIsHidden) {
        [_tailFindController stopContinuousTailFind];
    }

    const BOOL passwordInput =
        [_passwordInputDebouncer debouncedStateWithTtyPasswordInput:_shell.passwordInput
                                             conductorPasswordInput:_conductor.atPasswordPrompt];
    DLog(@"passwordInput=%@", @(passwordInput));
    if (passwordInput != _passwordInput) {
        _passwordInput = passwordInput;
        [_shellCommands taskVisibilityChanged];
        [[iTermSecureKeyboardEntryController sharedInstance] update];
        if (passwordInput) {
            [self didBeginPasswordInput];
        }
    }
    _swiftState.activityAndCadenceCoordinator.timerRunning = NO;
}

- (BOOL)shouldShowPasswordManagerAutomatically {
    return [iTermProfilePreferences boolForKey:KEY_OPEN_PASSWORD_MANAGER_AUTOMATICALLY
                                     inProfile:self.profile];
}

- (void)didBeginPasswordInput {
    if ([self shouldShowPasswordManagerAutomatically]) {
        iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
        [itad openPasswordManagerToAccountName:nil inSession:self];
    }
    [self checkForSudoPasswordPromptToOfferTouchID];
}

- (void)checkForSudoPasswordPromptToOfferTouchID {
    if (!_passwordInput) {
        return;
    }
    if (![self.jobName isEqualToString:@"sudo"]) {
        return;
    }
    // Single-use sessions are launched for focused tasks (e.g. our own Run In
    // New Window install path); don’t nag the user there.
    if (self.isSingleUseSession) {
        return;
    }
    // Don’t offer when the user is in the middle of running our install script.
    // processInfo.commandLine is nil for sudo, so check lastCommand from shell
    // integration as well.
    NSString *commandLine = [self.variablesScope valueForVariableName:iTermVariableKeySessionCommandLine];
    NSString *lastCommand = [self.variablesScope valueForVariableName:iTermVariableKeySessionLastCommand];
    if ([commandLine containsString:@"install-touchid-sudo.sh"] ||
        [lastCommand containsString:@"install-touchid-sudo.sh"]) {
        return;
    }
    if (self.tmuxMode != TMUX_NONE) {
        return;
    }
    if (_conductor != nil) {
        return;
    }
    id<VT100RemoteHostReading> host = [self currentHost];
    if (host != nil && !host.isLocalhost) {
        return;
    }
    if (![iTermTouchIDHelper isBiometricAuthenticationAvailable]) {
        return;
    }
    [_naggingController offerToEnableTouchIDForSudo];
}

// Update the tab, session view, and window title.
- (void)updateTitles {
    DLog(@"updateTitles");
    iTermProcessInfo *processInfo = [self.sessionProcessInfoProvider cachedProcessInfoIfAvailable];
    iTermProcessInfo *effectiveProcessInfo = processInfo;
    if (!processInfo && _titleDirty) {
        // It's an emergency. Use whatever is lying around.
        DLog(@"Performing emergency title update");
        effectiveProcessInfo = _lastProcessInfo;
    }
    if (effectiveProcessInfo) {
        _lastProcessInfo = effectiveProcessInfo;
        [self updateTitleWithProcessInfo:effectiveProcessInfo];

        if (processInfo) {
            return;
        }
    }
    __weak __typeof(self) weakSelf = self;
    [self.sessionProcessInfoProvider fetchProcessInfoForCurrentJobWithCompletion:^(iTermProcessInfo *processInfo) {
        [weakSelf updateTitleWithProcessInfo:processInfo];
    }];
}

- (void)updateTitleWithProcessInfo:(iTermProcessInfo *)processInfo {
    DLog(@"%@ Job for pid %@ is %@, pid=%@", self, @(_shell.pid), processInfo.name, @(processInfo.processID));
    [self setCurrentForegroundJobProcessInfo:processInfo];

    if ([_delegate sessionBelongsToVisibleTab]) {
        // Revert to the permanent tab title.
        DLog(@"Session asking to set window title. Parent window is %@", [_delegate parentWindow]);
        [[_delegate parentWindow] setWindowTitle];
    }
}

- (NSString *)jobName {
    return [self.variablesScope valueForVariableName:iTermVariableKeySessionJob];
}

- (void)setCurrentForegroundJobProcessInfo:(iTermProcessInfo *)processInfo {
    // processInfo is the deepest foreground job. It may be a helper that runs in
    // the foreground process group but isn't actually attached to the terminal
    // (e.g. an MCP server spawned by claude and piped to it, or caffeinate with
    // its stdio sent to /dev/null). Prefer the deepest foreground job whose stdin
    // or stdout is the session tty for the user-facing job name, the session icon,
    // and auto profile switching, while still exposing the raw deepest job as
    // iTermVariableKeySessionDeepestJob. The process cache derives the session's
    // tty from the root pid and falls back to the raw deepest job (so this equals
    // processInfo) when nothing is attached or the tty is unknown, e.g. remote
    // sessions.
    // For a tmux integration pane the pid tracked in the process cache is the tmux
    // client process id, not _shell.pid, so use the same effective pid the icon
    // path and the foreground-job ancestry use. Otherwise the cache lookup misses
    // and the display job silently degrades to the raw deepest job for tmux panes.
    const pid_t effectivePid = _shell.tmuxClientProcessID ? _shell.tmuxClientProcessID.intValue : _shell.pid;
    iTermProcessInfo *displayInfo = [self.processInfoProvider displayForegroundJobForPid:effectivePid] ?: processInfo;
    DLog(@"%p set jobName to %@ (pid %@); raw deepest/deepestJob is %@ (pid %@); root pid %@",
         self, displayInfo.name, @(displayInfo.processID), processInfo.name, @(processInfo.processID), @(effectivePid));
    NSString *name = displayInfo.name;
    NSString *processTitle = displayInfo.argv0 ?: name;

    // This is a gross hack but I haven't found a nicer way to do it yet. When exec fails (or takes
    // enough time that we happen to poll it before exec finishes) then the job name is
    // "iTermServer" as inherited from the parent. This avoids showing it in the UI.
    if ([name isEqualToString:@"iTermServer"] && ![[_swiftState.launchProgram.command lastPathComponent] isEqualToString:name]) {
        name = _swiftState.launchProgram.command.lastPathComponent;
        processTitle = name;
    }
    [self.variablesScope setValue:name forVariableNamed:iTermVariableKeySessionJob];
    [self.variablesScope setValue:processTitle forVariableNamed:iTermVariableKeySessionProcessTitle];
    [self.variablesScope setValue:displayInfo.commandLine forVariableNamed:iTermVariableKeySessionCommandLine];
    [self.variablesScope setValue:@(displayInfo.processID) forVariableNamed:iTermVariableKeySessionJobPid];

    // Expose the raw deepest foreground job (which may be a non-interactive helper
    // like an MCP server) for scripting. Apply the same iTermServer hack so it
    // matches the historical jobName value during the exec window.
    NSString *deepestName = processInfo.name;
    if ([deepestName isEqualToString:@"iTermServer"] && ![[_swiftState.launchProgram.command lastPathComponent] isEqualToString:deepestName]) {
        deepestName = _swiftState.launchProgram.command.lastPathComponent;
    }
    [self.variablesScope setValue:deepestName forVariableNamed:iTermVariableKeySessionDeepestJob];

    // Collect argv0 values from the foreground process up through its ancestors (deepest first),
    // stopping before the login shell. This intentionally uses the raw deepest job so the full
    // chain (including helpers like caffeinate) remains available to triggers and monitors.
    NSArray<NSString *> *ancestorNames = processInfo.foregroundJobAncestorNames;
    DLog(@"setCurrentForegroundJobProcessInfo: setting foreground job ancestors to %@ for trigger filtering", ancestorNames);
    [self applyForegroundJobAncestors:ancestorNames];

    if ([name isEqualToString:@"sudo"]) {
        [self checkForSudoPasswordPromptToOfferTouchID];
    } else {
        [_naggingController removeTouchIDForSudoOffer];
    }

    NSNumber *effectiveShellPID = @(effectivePid);
    if (!_exited) {
        if (effectiveShellPID.intValue > 0) {
            [self.variablesScope setValue:effectiveShellPID
                         forVariableNamed:iTermVariableKeySessionChildPid];
        }
        id oldValue = [self.variablesScope valueForVariableName:iTermVariableKeySessionEffectiveSessionRootPid];
        if (_conductor.framing) {
            [self.variablesScope setValue:_conductor.framedPID
                         forVariableNamed:iTermVariableKeySessionEffectiveSessionRootPid];
        } else if (effectiveShellPID.intValue > 0) {
            [self.variablesScope setValue:effectiveShellPID
                         forVariableNamed:iTermVariableKeySessionEffectiveSessionRootPid];
        }
        id newValue = [self.variablesScope valueForVariableName:iTermVariableKeySessionEffectiveSessionRootPid];
        const BOOL changed = ![NSObject object:oldValue isEqualToObject:newValue];
        if (changed) {
            [self.delegate sessionProcessInfoProviderDidChange:self];
        }
    }
    // Avoid join from side-effect. Auto profile switching matches on the
    // tty-attached job (the same value as iTermVariableKeySessionJob), so a
    // foreground-group helper that isn't facing the terminal can't trigger a
    // surprising profile switch.
    NSString *displayJobName = name;
    NSString *displayCommandLine = displayInfo.commandLine;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf tryAutoProfileSwitchWithHostname:weakSelf.variablesScope.hostname
                                          username:weakSelf.variablesScope.username
                                              path:weakSelf.variablesScope.path
                                               job:displayJobName
                                       commandLine:displayCommandLine];
    });
}

// Single funnel for pushing the foreground-job ancestry to the variable, the
// screen (trigger filtering), and the event trigger evaluator. Fed by both the
// periodic title poll (setCurrentForegroundJobProcessInfo:) and the
// event-driven process-cache notification (foregroundJobAncestorsDidChange:).
- (void)applyForegroundJobAncestors:(NSArray<NSString *> *)ancestorNames {
    [iTermGCD assertMainQueueSafe];
    [self.variablesScope setValue:[(ancestorNames ?: @[]) componentsJoinedByString:@"\n"]
                 forVariableNamed:iTermVariableKeySessionForegroundJobAncestors];
    [_screen setForegroundJobAncestorsForTriggerFiltering:ancestorNames];
    _eventTriggerEvaluator.foregroundJobAncestors = ancestorNames;
}

// Event-driven foreground-job ancestry change from iTermProcessCache. This is
// what makes job started/ended fire reliably even when the program dies with
// the session (the title poll freezes once the session has exited, so the
// final "job gone" transition would otherwise never be observed).
- (void)foregroundJobAncestorsDidChange:(NSNotification *)notification {
    const pid_t pid = [notification.userInfo[iTermProcessCacheForegroundJobAncestorsPidKey] intValue];
    // Match the cache's tracked root pid, which is the tmux client pid for a
    // tmux integration session (PTYTask registers tmuxClientProcessID) and the
    // shell pid otherwise. This mirrors the effective pid the title poll uses
    // in setCurrentForegroundJobProcessInfo:; without it the event-driven path
    // would never match a tmux session and silently fall back to poll-only.
    const pid_t effectivePid = _shell.tmuxClientProcessID ? _shell.tmuxClientProcessID.intValue : _shell.pid;
    if (pid != effectivePid) {
        return;
    }
    NSArray<NSString *> *ancestors = notification.userInfo[iTermProcessCacheForegroundJobAncestorsKey];
    [self applyForegroundJobAncestors:ancestors];
}

- (void)refresh {
    DLog(@"Session %@ calling refresh", self);
    if ([_textview refresh]) {
        self.active = YES;
    }
}

- (void)setActive:(BOOL)active {
    DLog(@"setActive:%@ timerRunning=%@ updateTimer.isValue=%@ session=%@",
         @(active), @(_swiftState.activityAndCadenceCoordinator.timerRunning), @(_cadenceController.updateTimerIsValid), self);
    _active = active;
    [_swiftState.activityAndCadenceCoordinator recordActivity];
    [_cadenceController changeCadenceIfNeeded];
}

- (void)doAntiIdle {
    if ([_swiftState.activityAndCadenceCoordinator shouldSendAntiIdleWithIsTmuxGateway:[self isTmuxGateway]
                                                                        antiIdlePeriod:_antiIdlePeriod
                                                                           gracePeriod:kAntiIdleGracePeriod]) {
        // This feature is hopeless for tmux gateways. Issue 5231.
        [self writeLatin1EncodedData:[NSData dataWithBytes:&_antiIdleCode length:1] broadcastAllowed:NO reporting:NO];
        _swiftState.activityAndCadenceCoordinator.lastInput = [NSDate timeIntervalSinceReferenceDate];
    }
}

- (BOOL)canInstantReplayPrev {
    return !_replay || _replay.decoder.timestamp != _replay.recording.firstTimeStamp;
}

- (BOOL)canInstantReplayNext {
    return _replay != nil;
}

- (int)rows
{
    return [_screen height];
}

- (int)columns
{
    return [_screen width];
}

- (NSFont *)fontWithRelativeSize:(int)dir from:(NSFont*)font {
    return [font it_fontByAddingToPointSize:dir];
}

- (void)setFontTable:(iTermFontTable *)newFontTable
   horizontalSpacing:(CGFloat)horizontalSpacing
     verticalSpacing:(CGFloat)verticalSpacing {
    [self applyFontTable:newFontTable horizontalSpacing:horizontalSpacing verticalSpacing:verticalSpacing];
}

- (BOOL)shouldShowAutoComposer {
    if (![iTermPreferences boolForKey:kPreferenceAutoComposer]) {
        DLog(@"wantAutoComposer: Disabled by setting");
        return NO;
    }
    return _promptStateAllowsAutoComposer;
}

- (void)dismissComposerIfEmpty {
    DLog(@"dismissComposerIfEmpty called on %@", [NSThread currentThread]);
    if (self.composerManager.isEmpty) {
        DLog(@"dismissComposerifEmpty calling dismissAnimated");
        [self.composerManager dismissAnimated:NO];
    }
    DLog(@"dismissComposerIfEmpty returning");
}

- (void)autoComposerDidChange:(NSNotification *)notification {
    [self sync];
}

NSString *const PTYSessionComposerPrefixUserDataKeyPrompt = @"prompt";
NSString *const PTYSessionComposerPrefixUserDataKeyDetectedByTrigger = @"detected by trigger";

- (NSMutableAttributedString *)kernedAttributedStringForScreenChars:(NSArray<ScreenCharArray *> *)promptText
                                        elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor {
    NSMutableAttributedString *prompt = [self attributedStringForScreenChars:promptText
                                                 elideDefaultBackgroundColor:elideDefaultBackgroundColor];
    const CGFloat kern = [NSMutableAttributedString kernForString:@"W"
                                                      toHaveWidth:_textview.charWidth
                                                         withFont:_textview.fontTable.asciiFont.font];
    [prompt addAttributes:@{ NSKernAttributeName: @(kern) }
                    range:NSMakeRange(0, prompt.length)];
    return prompt;
}

- (void)revealAutoComposerWithPrompt:(NSArray<ScreenCharArray *> *)promptText {
    assert(_initializationFinished);
    DLog(@"Reveal auto composer. isAutoComposer <- YES");
    self.composerManager.isAutoComposer = YES;
    NSMutableAttributedString *prompt = [self kernedAttributedStringForScreenChars:promptText
                                                       elideDefaultBackgroundColor:YES];
    [self.composerManager revealMakingFirstResponder:[self textViewOrComposerIsFirstResponder]];
    NSDictionary *userData = nil;
    DLog(@"revealing auto composer");
    if (_screen.lastPromptMark.promptText) {
        DLog(@"Set prefix to %@", prompt.string);
        userData = @{
            PTYSessionComposerPrefixUserDataKeyPrompt: [_screen.lastPromptMark.promptText copy],
            PTYSessionComposerPrefixUserDataKeyDetectedByTrigger: @(_screen.lastPromptMark.promptDetectedByTrigger)
        };
    }
    [self.composerManager setPrefix:prompt
                           userData:userData];
}

- (NSMutableAttributedString *)attributedStringForScreenChars:(NSArray<ScreenCharArray *> *)promptText
                                  elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor {
    if (!_textview) {
        return nil;
    }
    NSDictionary *defaultAttributes = [_textview attributeProviderUsingProcessedColors:YES
                                                           elideDefaultBackgroundColor:elideDefaultBackgroundColor]((screen_char_t){}, nil, NULL);
    NSAttributedString *space = [NSAttributedString attributedStringWithString:@" "
                                                                    attributes:defaultAttributes];

    NSAttributedString *newline = [NSAttributedString attributedStringWithString:@"\n"
                                                                      attributes:defaultAttributes];

    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    NSAttributedString *body = [[promptText mapWithBlock:^id _Nullable(ScreenCharArray *sca) {
        return [sca attributedStringValueWithAttributeProvider:[_textview attributeProviderUsingProcessedColors:YES
                                                                                    elideDefaultBackgroundColor:elideDefaultBackgroundColor]];
    }] attributedComponentsJoinedByAttributedString:newline];
    [result appendAttributedString:body];
    [result trimTrailingWhitespace];
    [result appendAttributedString:space];
    return result;
}

- (void)terminalFileShouldStop:(NSNotification *)notification {
    if (_download && notification.object == _download) {
        [self abortFileDownload];
    } else {
        [_swiftState.terminalUpload stopIfCurrent:notification.object];
    }
}

- (void)profileSessionNameDidEndEditing:(NSNotification *)notification {
    NSString *theGuid = [notification object];
    if (theGuid) {
        [_swiftState.tmuxMonitorCoordinator profileSessionNameDidEndEditingWithGuid:theGuid];
    }
}

- (void)sessionHotkeyDidChange:(NSNotification *)notification {
    NSString *theGuid = [notification object];
    if ([self isTmuxClient] &&
        [theGuid isEqualToString:_profile[KEY_GUID]]) {
        Profile *profile = [[ProfileModel sessionsInstance] bookmarkWithGuid:theGuid];
        NSDictionary *dict = [iTermProfilePreferences objectForKey:KEY_SESSION_HOTKEY inProfile:profile];
        [_tmuxController setHotkeyForWindowPane:self.tmuxPane to:dict];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    // See comment where we observe this notification for why this is done.
    [self tmuxDetach];
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    DLog(@"%@", self);
    // Avoid posting a notification after switching to another app for output received just
    // before the switch. This is tricky! self.newOutput can't be reset unconditionally because
    // doing so breaks idle notifications when new output eventually stops being received.
    // If you have new output and you haven't already posted a new-output notification then
    // you can be confident that an idle notification is not forthcoming and then you can
    // safely reset newOutput.
    if (self.newOutput && [self.delegate sessionIsInSelectedTab:self] && !self.havePostedNewOutputNotification) {
        DLog(@"self.newOutput = NO");
        self.newOutput = NO;
    }
}

- (void)refreshTerminal:(NSNotification *)notification {
    [self sync];
}

- (void)metalClipViewWillScroll:(NSNotification *)notification {
    if (self.useMetal && notification.object == _textview.enclosingScrollView.contentView) {
        [_textview shiftTrackingChildWindows];
    }
}

- (BOOL)alertOnMarksinOffscreenSessions {
    return _swiftState.alertCoordinator.alertOnMarksInOffscreenSessions;
}

- (void)alertOnMarksinOffscreenSessionsDidChange:(NSNotification *)notification {
    DLog(@"alertOnMarksinOffscreenSessionsDidChange for %@", self);
    [_swiftState.alertCoordinator alertOnMarksInOffscreenSessionsDidChange];
}

- (void)windowDidMiniaturize:(NSNotification *)notification {
    DLog(@"windowDidMiniaturize for %@", self);
    [_swiftState.alertCoordinator syncIfAlertingOnOffscreenMarks];
}

- (void)activeSpaceDidChange:(NSNotification *)notification {
    DLog(@"activeSpaceDidChange for %@", self);
    [_swiftState.alertCoordinator syncIfAlertingOnOffscreenMarks];
}

- (void)savedArrangementWasRepaired:(NSNotification *)notification {
    if ([notification.object isEqual:_naggingController.missingSavedArrangementProfileGUID]) {
        Profile *newProfile = notification.userInfo[@"new profile"];
        [_profileOverrides remarryWithOriginal:nil];
        self.profile = newProfile;
        [self setPreferencesFromAddressBookEntry:newProfile];
        [_naggingController didRepairSavedArrangement];
    }
}

- (void)windowWillStartLiveResize:(NSNotification *)notification {
    if (notification.object == self.textview.window) {
        [_swiftState.activityAndCadenceCoordinator willStartLiveResize];
    }
}

- (void)windowDidEndLiveResize:(NSNotification *)notification {
    DLog(@"windowDidEndLiveResize: notification.object=%@ self.textview.window=%@ match=%d",
         notification.object, self.textview.window, notification.object == self.textview.window);
    if (notification.object == self.textview.window) {
        [_swiftState.activityAndCadenceCoordinator didEndLiveResize];
    }
}

- (void)synchronizeTmuxFonts:(NSNotification *)notification {
    if (!_exited && [self isTmuxClient]) {
        NSArray *args = [notification object];
        iTermFontTable *fontTable = args[0];
        NSNumber *hSpacing = args[1];
        NSNumber *vSpacing = args[2];
        TmuxController *controller = args[3];
        NSNumber *tmuxWindow = args[4];
        if (controller == _tmuxController &&
            (!controller.variableWindowSize || tmuxWindow.intValue == self.delegate.tmuxWindow)) {
            [_textview setFontTable:fontTable
                  horizontalSpacing:[hSpacing doubleValue]
                    verticalSpacing:[vSpacing doubleValue]];
        }
    }
}

- (void)notifyTmuxFontChange
{
    static BOOL fontChangeNotificationInProgress;
    if (!fontChangeNotificationInProgress) {
        fontChangeNotificationInProgress = YES;
        [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxFontChanged
                                                            object:@[ _textview.fontTable,
                                                                      @(_textview.horizontalSpacing),
                                                                      @(_textview.verticalSpacing),
                                                                      _tmuxController ?: [NSNull null],
                                                                      @(self.delegate.tmuxWindow)]];
        fontChangeNotificationInProgress = NO;
        [_delegate setTmuxFontTable:_textview.fontTable
                           hSpacing:_textview.horizontalSpacing
                           vSpacing:_textview.verticalSpacing];
        [[NSNotificationCenter defaultCenter] postNotificationName:kPTYSessionTmuxFontDidChange
                                                            object:self];
    }
}

- (void)changeFontSizeDirection:(int)dir {
    [self applyFontSizeDirection:dir];
}


- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues {
    [self setSessionSpecificProfileValues:newValues reload:YES];
}

- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues reload:(BOOL)reload {
    [_profileOverrides applyModifications:newValues toSession:self reload:reload colors:_colorOverrides];
}

- (void)remarry {
    [_profileOverrides remarry];
}

- (BOOL)isDivorced {
    return _profileOverrides.isDivorced;
}

- (void)inheritDivorceFrom:(PTYSession *)parent decree:(NSString *)decree {
    [_profileOverrides inheritFrom:parent->_profileOverrides decree:decree];
}

- (NSString *)divorceAddressBookEntryFromPreferences {
    return [_profileOverrides divorceSession:self];
}

- (void)refreshOverriddenFields {
    [_profileOverrides refreshSession:self];
}

- (void)setCurrentMarkOrNotePosition:(Interval *)currentMarkOrNotePosition {
    _currentMarkOrNotePosition = currentMarkOrNotePosition;
    ITBetaAssert(currentMarkOrNotePosition.limit >= 0, @"Negative limit in current mark or note %@", currentMarkOrNotePosition);
}

- (void)findWithSelection {
    [_swiftState.findCoordinator findWithSelection];
}

- (void)showFindPanel {
    [_view showFindUI];
}

- (void)showFilter {
    [_view showFilter];
}

- (iTermComposerManager *)composerManager {
    if (!_composerManager) {
        _composerManager = [[iTermComposerManager alloc] init];
        _composerManager.delegate = _swiftState.composerCoordinator;
        [_composerManager setPreferredOffsetFromTop:[iTermProfilePreferences doubleForKey:KEY_COMPOSER_TOP_OFFSET
                                                                                inProfile:self.profile]];
    }
    return _composerManager;
}

- (void)compose {
    [_swiftState.composerCoordinator compose];
}

- (void)setOrAppendComposerString:(NSString *)string {
    NSString *command = [(self.composerManager.contents ?: @"") stringByAppendingString:string ?: @""];
    [_swiftState.composerCoordinator setCommand:command forceLarge:NO];
}

- (BOOL)closeComposer {
    if (_composerManager.isAutoComposer) {
        // We don't want cmd-W to close the auto composer because it'll just open back up immediately.
        return NO;
    }
    return [_composerManager dismiss];
}

- (void)convertVisibleSearchResultsToContentNavigationShortcutsWithAction:(iTermContentNavigationAction)action
                                                               clearOnEnd:(BOOL)clearOnEnd {
    [self.textview convertVisibleSearchResultsToContentNavigationShortcutsWithAction:action clearOnEnd:clearOnEnd];
}

// Note that the caller is responsible for respecting swapFindNextPrevious
- (void)searchNext {
    [_swiftState.findCoordinator searchNext];
}

// Note that the caller is responsible for respecting swapFindNextPrevious
- (void)searchPrevious {
    [_swiftState.findCoordinator searchPrevious];
}

- (void)resetFindCursor {
    [_swiftState.findCoordinator resetFindCursor];
}

- (BOOL)findInProgress {
    return [_swiftState.findCoordinator findInProgress];
}

- (BOOL)continueFind:(double *)progress range:(NSRange *)rangePtr {
    return [_swiftState.findCoordinator continueFind:progress range:rangePtr];
}

- (BOOL)growSelectionLeft {
    return [_swiftState.findCoordinator growSelectionLeft];
}

- (void)growSelectionRight {
    [_swiftState.findCoordinator growSelectionRight];
}

- (NSString *)selectedText {
    return [_swiftState.findCoordinator selectedText];
}

- (BOOL)canSearch {
    return [_swiftState.findCoordinator canSearch];
}

- (void)findString:(NSString *)aString
  forwardDirection:(BOOL)direction
              mode:(iTermFindMode)mode
        withOffset:(int)offset
scrollToFirstResult:(BOOL)scrollToFirstResult
             force:(BOOL)force
extendResultsAcrossSoftBoundaries:(BOOL)extendResultsAcrossSoftBoundaries {
    [_swiftState.findCoordinator findString:aString
                           forwardDirection:direction
                                       mode:mode
                                 withOffset:offset
                        scrollToFirstResult:scrollToFirstResult
                                      force:force
          extendResultsAcrossSoftBoundaries:extendResultsAcrossSoftBoundaries];
}

- (NSString *)unpaddedSelectedText {
    return [_swiftState.findCoordinator unpaddedSelectedText];
}

- (void)copySelection {
    [_swiftState.findCoordinator copySelection];
}

- (void)takeFocus {
    [_swiftState.findCoordinator findViewControllerMakeDocumentFirstResponder];
}

- (void)findViewControllerMakeDocumentFirstResponder {
    [_swiftState.findCoordinator findViewControllerMakeDocumentFirstResponder];
}

- (void)findViewControllerClearSearch {
    [_swiftState.findCoordinator findViewControllerClearSearch];
}

- (void)findViewControllerVisibilityDidChange:(id<iTermFindViewController>)sender {
    [_swiftState.findCoordinator findViewControllerVisibilityDidChange:sender];
}

- (NSString *)filter {
    return _swiftState.findCoordinator.currentFilter;
}

- (iTermAsyncFilter *)asyncFilter {
    return _swiftState.findCoordinator.asyncFilter;
}

- (void)setFilter:(NSString *)filter {
    [_swiftState.findCoordinator setFilter:filter];
}

- (void)setFilterProgress:(double)progress {
    [_swiftState.findCoordinator setFilterProgress:progress];
}

- (void)findDriverBottomUpPerformFindPanelAction:(id)sender {
    [_swiftState.findCoordinator findDriverBottomUpPerformFindPanelAction:sender];
}

- (BOOL)findDriverBottomUpValidateMenuItem:(NSMenuItem *)menuItem {
    return [_swiftState.findCoordinator findDriverBottomUpValidateMenuItem:menuItem];
}

- (iTermSearchEngine *)findDriverSearchEngine {
    return [_swiftState.findCoordinator findDriverSearchEngine];
}

- (void)findDriverFilterVisibilityDidChange:(BOOL)visible {
    [_swiftState.findCoordinator findDriverFilterVisibilityDidChange:visible];
}

- (void)findDriverSetFilter:(NSString *)filter withSideEffects:(BOOL)withSideEffects {
    [_swiftState.findCoordinator findDriverSetFilter:filter withSideEffects:withSideEffects];
}

- (void)findViewControllerDidCeaseToBeMandatory:(id<iTermFindViewController>)sender {
    [_swiftState.findCoordinator findViewControllerDidCeaseToBeMandatory:sender];
}

- (void)findDriverInvalidateFrame {
    [_swiftState.findCoordinator findDriverInvalidateFrame];
}

- (NSImage *)snapshot {
    DLog(@"Session %@ calling refresh", self);
    [_textview refresh];
    return [_view snapshot];
}

- (NSImage *)terminalContentSnapshot {
    // Intentionally skip [_textview refresh] here. refresh runs the full
    // textViewWillRefresh -> refreshAfterSync: cycle (frame resize, scrollback
    // overflow handling, scrollEnd), which is more side-effecting than a
    // snapshot helper should be. We render against whatever state the
    // timer-driven refresh has already produced; the resulting preview may be a
    // few tens of milliseconds stale but never wrong.
    const VT100GridRange range = [_textview rangeOfVisibleLines];
    if (range.length > 0) {
        NSColor *bg = [_textview.colorMap colorForKey:kColorMapBackground];
        NSImage *rendered = [_textview renderImageWithLines:NSMakeRange(range.location, range.length)
                                             includeMargins:YES
                                            backgroundColor:bg
                                                 showCursor:YES];
        if (rendered) {
            return rendered;
        }
    }
    if (_view.useMetal) {
        NSImage *metalImage = [_view drawMetalFrameToImage];
        if (metalImage) {
            return metalImage;
        }
    }
    return [_view snapshot];
}

- (NSImage *)screenshotBackgroundSliceForRect:(NSRect)sliceRect ofTotalSize:(NSSize)totalSize {
    if (sliceRect.size.width <= 0 || sliceRect.size.height <= 0 ||
        totalSize.width <= 0 || totalSize.height <= 0) {
        return nil;
    }
    // Force the fill opaque: a screenshot has nothing behind it, so transparency
    // settings shouldn't leak into the saved file.
    NSColor *backgroundColor = [[self processedBackgroundColor] colorWithAlphaComponent:1] ?: [NSColor blackColor];
    // The slice image's coordinate space is local (origin at 0,0); sliceRect is expressed
    // in the full screenshot's space (origin at bottom-left). localRect is the whole slice.
    const NSRect localRect = NSMakeRect(0, 0, sliceRect.size.width, sliceRect.size.height);
    NSImage *result = [[NSImage alloc] initWithSize:sliceRect.size];
    [result lockFocus];
    [backgroundColor set];
    NSRectFillUsingOperation(localRect, NSCompositingOperationCopy);

    iTermImageWrapper *backgroundImage = [self effectiveBackgroundImage];
    if (backgroundImage) {
        const iTermBackgroundImageMode mode = [self effectiveBackgroundImageMode];
        if (mode == iTermBackgroundImageModeTile) {
            // Tiling is independent of the window/screenshot size, so we draw it directly
            // rather than via the helper (whose patterned-image cache would allocate a
            // full-screenshot-size bitmap). The pattern phase keeps tiles continuous
            // across slices/batches.
            NSGraphicsContext *context = [NSGraphicsContext currentContext];
            [context saveGraphicsState];
            context.patternPhase = NSMakePoint(-sliceRect.origin.x, -sliceRect.origin.y);
            [[NSColor colorWithPatternImage:backgroundImage.image] set];
            NSRectFillUsingOperation(localRect, NSCompositingOperationSourceOver);
            [context restoreGraphicsState];
            // Blend the default background over the image, matching the live path.
            [[backgroundColor colorWithAlphaComponent:1.0 - self.effectiveBlend] set];
            NSRectFillUsingOperation(localRect, NSCompositingOperationSourceOver);
        } else {
            // Stretch / scale-aspect-fit / scale-aspect-fill: reuse the live drawing so the
            // mode and blend match on screen. The image is laid out as though the pane were
            // the full screenshot size; we translate so this slice lands at the origin. The
            // helper draws the source image scaled into the slice, so memory stays bounded.
            // A dedicated delegate forces transparency off so the image is opaque, matching
            // the tile branch (the live _backgroundDrawingHelper would apply window
            // transparency, washing the image toward the background color).
            if (!_screenshotBackgroundDrawingHelper) {
                _screenshotBackgroundDrawingDelegate = [[iTermScreenshotBackgroundDrawingDelegate alloc] init];
                _screenshotBackgroundDrawingDelegate.session = self;
                _screenshotBackgroundDrawingHelper = [[iTermBackgroundDrawingHelper alloc] init];
                _screenshotBackgroundDrawingHelper.delegate = _screenshotBackgroundDrawingDelegate;
            }
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform translateXBy:-sliceRect.origin.x yBy:-sliceRect.origin.y];
            [transform concat];
            const NSRect totalRect = NSMakeRect(0, 0, totalSize.width, totalSize.height);
            NSView *scratch = [[NSView alloc] initWithFrame:totalRect];
            [_screenshotBackgroundDrawingHelper drawBackgroundImageInView:scratch
                                                                container:scratch
                                                                dirtyRect:sliceRect
                                                   visibleRectInContainer:totalRect
                                                   blendDefaultBackground:YES
                                                                     flip:NO
                                                            virtualOffset:0];
        }
    }
    [result unlockFocus];
    return result;
}

- (NSData *)screenshotPNGData {
    NSImage *image = [self terminalContentSnapshot];
    if (!image) {
        return nil;
    }
    return [iTermAnnotatedScreenshot pngDataFrom:image];
}

- (NSImage *)snapshotCenteredOn:(VT100GridAbsCoord)coord size:(NSSize)size {
    if (_screen.totalScrollbackOverflow > coord.y) {
        return nil;
    }
    VT100GridCoord relativeCoord = VT100GridCoordMake(coord.x,
                                                      coord.y - _screen.totalScrollbackOverflow);
    NSPoint centerPoint = [_textview pointForCoord:relativeCoord];
    NSRect rect = NSMakeRect(MIN(MAX(0, centerPoint.x - size.width / 2), NSWidth(_textview.bounds)),
                             MIN(MAX(0, centerPoint.y - size.height / 2), NSHeight(_textview.bounds)),
                             MIN(NSWidth(_textview.bounds), size.width),
                             MIN(NSHeight(_textview.bounds), size.height));
    CGFloat overage = NSMaxX(rect) - NSWidth(_textview.bounds);
    if (overage > 0) {
        rect.origin.x -= overage;
    }

    overage = NSMaxY(rect) - NSHeight(_textview.bounds);
    if (overage > 0) {
        rect.origin.y -= overage;
    }

    return [_textview snapshotOfRect:rect];
}

- (NSInteger)findDriverNumberOfSearchResults {
    return [_swiftState.findCoordinator findDriverNumberOfSearchResults];
}

- (NSInteger)findDriverCurrentIndex {
    return [_swiftState.findCoordinator findDriverCurrentIndex];
}

- (void)copyTextFromBlockWithID:(NSString *)blockID {
    const long long absLine = [_screen startAbsLineForBlock:blockID];
    if (absLine < 0) {
        return;
    }
    [_textview copyBlock:blockID includingAbsLine:absLine];
}

#pragma mark - Metal Support

- (iTermUpdateCadenceController *)cadenceController {
    return _cadenceController;
}

- (BOOL)textViewWrapperUseMetal {
    return _wrapper.useMetal;
}

- (void)setTextViewWrapperUseMetal:(BOOL)textViewWrapperUseMetal {
    _wrapper.useMetal = textViewWrapperUseMetal;
}

- (BOOL)metalDriverCapturingDebugInfo {
    return _view.driver.captureDebugInfoForNextFrame;
}

- (void)applyMetalEnabledToView:(BOOL)useMetal {
    [_view setUseMetal:useMetal dataSource:_metalGlue];
    if (!useMetal) {
        _textview.suppressDrawing = NO;
        [_view setSuppressLegacyDrawing:NO];
        [self updateWrapperAlphaForMetalEnabled:NO];
    }
}

- (void)updateWrapperAlphaForMetalEnabled:(BOOL)useMetal {
    if (useMetal) {
        _view.scrollview.contentView.alphaValue = _textview.shouldBeAlphaedOut ? 0.0 : 1.0;
    } else {
        _view.scrollview.contentView.alphaValue = 1;
    }
}

- (void)drawMetalFrameAsynchronouslyWithCompletion:(void (^)(BOOL ok))completion {
    [_view.driver drawAsynchronouslyInView:_view.metalView completion:completion];
}

- (NSRect)asciiBoundingRectForScale:(CGFloat)scale
                            context:(CGContextRef)context {
    return [iTermCharacterSource boundingRectForCharactersInRange:NSMakeRange(32, 127 - 32)
                                                        fontTable:_textview.fontTable
                                                            scale:scale
                                                      useBoldFont:_textview.useBoldFont
                                                    useItalicFont:_textview.useItalicFont
                                                 usesNonAsciiFont:_textview.useNonAsciiFont
                                                          context:context];
}

- (void)configureMetalDriverWithCellSize:(CGSize)cellSize
                  cellSizeWithoutSpacing:(CGSize)cellSizeWithoutSpacing
                               glyphSize:(CGSize)glyphSize
                                gridSize:(VT100GridSize)gridSize
                             asciiOffset:(CGSize)asciiOffset
                                   scale:(CGFloat)scale
                                 context:(CGContextRef)context
                    legacyScrollbarWidth:(unsigned int)legacyScrollbarWidth
                        rightExtraPoints:(CGFloat)rightExtraPoints
                  panelReservationPoints:(CGFloat)panelReservationPoints {
    [_view.driver setCellSize:cellSize
       cellSizeWithoutSpacing:cellSizeWithoutSpacing
                    glyphSize:glyphSize
                     gridSize:gridSize
                  asciiOffset:asciiOffset
                        scale:scale
                      context:context
         legacyScrollbarWidth:legacyScrollbarWidth
             rightExtraPoints:rightExtraPoints
       panelReservationPoints:panelReservationPoints];
}

// Exposed for test compatibility (MetalLigaturePerFrameTests.m).
- (CGContextRef)metalGlueContext {
    return [_swiftState.metalCoordinator metalGlueContext];
}

- (CGContextRef)metalGlueContextDoubleWidth {
    return [_swiftState.metalCoordinator metalGlueContextDoubleWidth];
}

- (iTermImageWrapper *)metalGlueBackgroundImage {
    return [_swiftState.metalCoordinator metalGlueBackgroundImage];
}

- (iTermBackgroundImageMode)metalGlueBackgroundImageMode {
    return [_swiftState.metalCoordinator metalGlueBackgroundImageMode];
}

- (CGFloat)metalGlueBackgroundImageBlend {
    return [_swiftState.metalCoordinator metalGlueBackgroundImageBlend];
}

- (void)metalGlueDidDrawFrameAndNeedsRedraw:(BOOL)redrawAsap {
    [_swiftState.metalCoordinator metalGlueDidDrawFrameAndNeedsRedraw:redrawAsap];
}

- (BOOL)metalAllowed {
    return [self metalAllowed:nil];
}

- (BOOL)metalAllowed:(out iTermMetalUnavailableReason *)reason {
    return [_swiftState.metalCoordinator metalAllowed:reason];
}

- (BOOL)canProduceMetalFramecap {
    return [_swiftState.metalCoordinator canProduceMetalFramecap];
}

- (BOOL)idleForMetal {
    return [_swiftState.metalCoordinator idleForMetal];
}

- (BOOL)willEnableMetal {
    return [_swiftState.metalCoordinator willEnableMetal];
}

- (BOOL)useMetal {
    return _swiftState.metalCoordinator.useMetal;
}

- (void)setUseMetal:(BOOL)useMetal {
    [_swiftState.metalCoordinator setUseMetal:useMetal];
}

- (void)updateMetalDriver {
    [_swiftState.metalCoordinator updateMetalDriver];
}

#pragma mark - Password Management

- (BOOL)canOpenPasswordManager {
    [self sync];
    return !_screen.echoProbeIsActive;
}

- (void)enterPassword:(NSString *)password {
    [self incrementDisableFocusReporting:1];
    [_screen beginEchoProbeWithBackspace:[self backspaceData]
                                password:password
                                delegate:_swiftState.echoProbeCoordinator];
}

- (NSImage *)dragImage
{
    NSImage *image = [self snapshot];
    // Dial the alpha down to 50%
    NSImage *dragImage = [[NSImage alloc] initWithSize:[image size]];
    [dragImage lockFocus];
    [image drawAtPoint:NSZeroPoint
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:0.5];
    [dragImage unlockFocus];
    return dragImage;
}

- (void)stopCoprocess
{
    [_shell stopCoprocess];
}

- (BOOL)hasCoprocess {
    return [_shell hasCoprocess];
}

- (void)launchCoprocessWithCommand:(NSString *)command mute:(BOOL)mute {
    // The coprocess command line can carry arguments/credentials; keep it out of the ring.
    RLog(@"Launch coprocess with command %@. Mute=%@", RLogRedact(command, @(command.length)), @(mute));
    NSDictionary *env = [self environmentForNewJobFromEnvironment:self.environment
                                                    substitutions:_swiftState.launchProgram.substitutions
                                                      arrangement:nil
                                                  fromArrangement:NO
                                                 sshConfiguration:nil];

    Coprocess *coprocess = [Coprocess launchedCoprocessWithCommand:command
                                                       environment:env];
    coprocess.delegate = (id<iTermCoprocessDelegate, iTermWeakReference>)[_swiftState.profileAndLoggingCoordinator weakSelf];
    coprocess.mute = mute;
    [_shell setCoprocess:coprocess];
    [_textview requestDelegateRedraw];
}

- (void)launchSilentCoprocessWithCommand:(NSString *)command
{
    [self launchCoprocessWithCommand:command mute:YES];
}

- (void)performBlockWithoutFocusReporting:(void (^NS_NOESCAPE)(void))block {
    [_swiftState.focusAndGraphicCoordinator performBlockWithoutFocusReporting:block];
}

- (void)incrementDisableFocusReporting:(NSInteger)delta {
    [_swiftState.focusAndGraphicCoordinator incrementDisableFocusReporting:delta];
}

- (void)setFocused:(BOOL)focused {
    [_swiftState.focusAndGraphicCoordinator updateFocused:focused];
}

- (BOOL)wantsContentChangedNotification {
    // We want a content change notification if it's worth doing a tail find.
    // That means the find window is open, we're not already doing a tail find,
    // and a search was performed in the find window (vs select+cmd-e+cmd-f).
    return (!_tailFindController.isPerformingContinuousTailFind &&
            !_view.findViewIsHidden &&
            _screen.searchEngine.hasRequest);
}

- (void)hideSession {
    [self bury];
}

- (void)setTmuxMode:(PTYSessionTmuxMode)tmuxMode {
    [_swiftState.tmuxState transitionToMode:tmuxMode session:self directoryTracker:_directoryTracker];
}

- (PTYSessionTmuxMode)tmuxMode {
    return _swiftState.tmuxState.mode;
}

- (BOOL)tmuxPaused {
    return _swiftState.tmuxState.paused;
}

- (void)startTmuxMode:(NSString *)dcsID {
    if (self.tmuxMode != TMUX_NONE) {
        return;
    }
    // Gateway controllers must not import user variables from a client pane.
    _tmuxController = [self openTmuxGateway:dcsID];
    [_nameController formattingDescriptorDidChange];
}

- (BOOL)isTmuxClient {
    return self.tmuxMode == TMUX_CLIENT;
}

- (BOOL)isTmuxGateway {
    return self.tmuxMode == TMUX_GATEWAY;
}

- (void)setTmuxPane:(int)windowPane {
    [self.variablesScope setValue:@(windowPane) forVariableNamed:iTermVariableKeySessionTmuxWindowPane];
    self.tmuxMode = TMUX_CLIENT;
    [_shell registerTmuxTask];
}

- (int)tmuxPane {
    return [[self.variablesScope valueForVariableName:iTermVariableKeySessionTmuxWindowPane] intValue];
}

- (PTYSession *)tmuxGatewaySession {
    if (self.isTmuxGateway) {
        return self;
    }
    if (!self.isTmuxClient) {
        return nil;
    }
    return (PTYSession *)self.tmuxController.gateway.delegate;
}

- (void)toggleTmuxZoom {
    [_tmuxController toggleZoomForPane:self.tmuxPane];
}

- (void)resizeFromArrangement:(NSDictionary *)arrangement {
    [self setSize:VT100GridSizeMake([[arrangement objectForKey:SESSION_ARRANGEMENT_COLUMNS] intValue],
                                    [[arrangement objectForKey:SESSION_ARRANGEMENT_ROWS] intValue])];
}

- (BOOL)newOutput {
    return _newOutput;
}
- (BOOL)isCompatibleWith:(PTYSession *)otherSession
{
    if (self.tmuxMode != TMUX_CLIENT && otherSession.tmuxMode != TMUX_CLIENT) {
        // Non-clients are always compatible
        return YES;
    } else if (self.tmuxMode == TMUX_CLIENT && otherSession.tmuxMode == TMUX_CLIENT) {
        // Clients are compatible with other clients from the same controller.
        return (_tmuxController == otherSession.tmuxController);
    } else {
        // Clients are never compatible with non-clients.
        return NO;
    }
}

- (void)addNoteAtCursor {
    [self addAnnotationAtCursor];
}

- (void)addNoteToSelection {
    [_textview addNote];
}

- (void)textViewToggleAnnotations {
    [self toggleAnnotationVisibility];
}

- (void)textViewDidAddOrRemovePorthole {
    [self updateMetalForOverlays];
}

- (NSString *)textViewCurrentSSHSessionName {
    if (!_conductor) {
        return nil;
    }
    return _conductor.sshIdentity.description;
}

- (void)textViewDisconnectSSH {
    if (!_conductor.framing) {
        NSString *title = [NSString stringWithFormat:@"Advanced SSH features are unavailable because Python %@ or later was not found on %@", [iTermConductor minimumPythonVersionForFramer], _conductor.sshIdentity.hostname ?: @"remote host"];
        [iTermWarning showWarningWithTitle:title
                                   actions:@[ @"OK" ]
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:@"Can’t Disconnect"
                                    window:self.view.window];
        return;
    }
    [_conductor quit];
}

- (void)setCurrentHost:(id<VT100RemoteHostReading>)remoteHost {
    _hostCoordinator.currentHost = remoteHost;
}

- (id<VT100RemoteHostReading>)currentHost {
    return _hostCoordinator.currentHost;
}

- (VT100GridSize)savedGridSize {
    return _swiftState.geometryAndBindingsCoordinator.savedGridSize;
}

- (void)setSessionTmuxMode:(PTYSessionTmuxMode)tmuxMode {
    self.tmuxMode = tmuxMode;
}

- (void)tearDownTmuxGatewayConnection {
    // The gateway can be the caller, so keep it alive until the pool drains.
    TmuxGateway *gateway = _swiftState.tmuxState.gateway;
    if (gateway) {
        CFAutorelease(CFBridgingRetain(gateway));
    }
    _swiftState.tmuxState.gateway = nil;
    _tmuxController = nil;
}

#pragma mark PTYTextViewDelegate

- (BOOL)isPasting {
    return _pasteHelper.isPasting;
}

- (void)queueKeyDown:(NSEvent *)event {
    [_pasteHelper enqueueEvent:event];
}

- (VT100SyncResult)textViewWillRefresh {
    return [self syncCheckingTriggers:VT100ScreenTriggerCheckTypePartialLines
                        resetOverflow:YES];
}

- (VT100ScreenState *)screenSwitchToSharedState {
    return [_screen switchToSharedState];
}

- (void)screenRestoreState:(VT100ScreenState *)state {
    [_screen restoreState:state];
    _textview.colorMap = state.colorMap;
}

- (VT100MutableScreenConfiguration *)screenConfiguration {
    [self updateConfigurationFields];
    return _config;
}

- (void)screenSync:(VT100ScreenMutableState *)mutableState {
    DLog(@"Will do screen-initiated sync");
    const VT100SyncResult result = [self syncCheckingTriggers:VT100ScreenTriggerCheckTypeNone
                                                resetOverflow:YES
                                                 mutableState:mutableState];
    if (result.namedMarksChanged) {
        [[[iTermNamedMarksDidChangeNotification alloc] initWithSessionGuid:self.guid] post];
    }
    // It's important to refresh after sync so that, for example, PTYTextView
    // can convert click coordinates to model values correctly. I added this
    // late in the game so it might cause problems.
    [_textview refreshAfterSync:result];
}

- (void)screenSyncExpect:(VT100ScreenMutableState *)mutableState {
    const BOOL expectWasDirty = _expect.dirty;
    [_expect resetDirty];
    if (expectWasDirty) {
        [mutableState updateExpectFrom:_expect];
    }
}

- (void)sync {
    DLog(@"sync\n%@", [NSThread callStackSymbols]);
    const VT100SyncResult result = [self syncCheckingTriggers:VT100ScreenTriggerCheckTypeNone
                                                resetOverflow:NO];
    DLog(@"Sync done");
    // See comment in screenSync:
    [_textview refreshAfterSync:result];
}

- (void)syncCheckingTriggers:(VT100ScreenTriggerCheckType)checkTriggers {
    DLog(@"syncCheckingTriggers:%@", @(checkTriggers));
    const VT100SyncResult result = [self syncCheckingTriggers:checkTriggers resetOverflow:NO];
    DLog(@"Sync done");
    // See comment in screenSync:
    [_textview refreshAfterSync:result];
}

// Only main-thread-initiated syncs take this route.
- (VT100SyncResult)syncCheckingTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                          resetOverflow:(BOOL)resetOverflow {
    DLog(@"syncCheckingTriggers:%@ resetOverflow:%@ %@", @(checkTriggers), @(resetOverflow), self);
    __block VT100SyncResult result = { 0 };
    [_screen performLightweightBlockWithJoinedThreads:^(VT100ScreenMutableState *mutableState) {
        DLog(@"lightweight block running for %@", self);
        result = [self syncCheckingTriggers:checkTriggers
                              resetOverflow:resetOverflow
                               mutableState:mutableState];
    }];
    if (result.namedMarksChanged) {
        [[[iTermNamedMarksDidChangeNotification alloc] initWithSessionGuid:self.guid] post];
    }
    return result;
}

// This is a funnel that all syncs go through.
- (VT100SyncResult)syncCheckingTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                          resetOverflow:(BOOL)resetOverflow
                           mutableState:(VT100ScreenMutableState *)mutableState {
    DLog(@"syncCheckingTriggers:%@ resetOverflow:%@ mutableState:%@ self:%@",
         @(checkTriggers), @(resetOverflow), mutableState, self);
    [self updateConfigurationFields];
    const BOOL expectWasDirty = _expect.dirty;
    [_expect resetDirty];
    const VT100SyncResult syncResult = [_screen synchronizeWithConfig:_config
                                                               expect:expectWasDirty ? _expect : nil
                                                        checkTriggers:checkTriggers
                                                        resetOverflow:resetOverflow
                                                         mutableState:mutableState];
    _textview.colorMap = _screen.colorMap;
    DLog(@"END syncCheckingTriggers");
    return syncResult;
}

- (void)enableOffscreenMarkAlertsIfNeeded {
    DLog(@"enableOffscreenMarkAlertsIfNeeded %@", self);
    [_swiftState.alertCoordinator enableOffscreenMarkAlertsIfNeeded];
}

- (BOOL)textViewShouldAcceptKeyDownEvent:(NSEvent *)event {
    return [_swiftState.inputModeCoordinator acceptKeyDown:event
                                                 uploading:_swiftState.terminalUpload.isUploading
                                          directoryTracker:_directoryTracker];
}

- (BOOL)textViewSendTmuxControlModeKeyEvent:(NSEvent *)event {
    return [_swiftState.inputModeCoordinator sendTmuxControlModeKeyEvent:event beforeInputMethod:YES];
}

- (void)textViewDidReceiveFlagsChangedEvent:(NSEvent *)event {
    // Change of cmd modifier means we need mouseMoved events to highlight/unhighlight URLs.
    [self.view updateTrackingAreas];
}

- (void)textViewHaveVisibleBlocksDidChange {
    [self.view updateTrackingAreas];
}

+ (void)reportFunctionCallError:(NSError *)error forInvocation:(NSString *)invocation origin:(NSString *)origin window:(NSWindow *)window {
    [iTermScriptFunctionCall reportFunctionCallError:error forInvocation:invocation origin:origin window:window];
}

- (void)applyAction:(iTermAction *)action {
    iTermKeyBindingAction *keyBindingAction = [iTermKeyBindingAction withAction:action.action
                                                                      parameter:action.parameter
                                                                       escaping:action.escaping
                                                                      applyMode:action.applyMode];
    [self.textview.window makeFirstResponder:self.mainResponder];
    [self performKeyBindingAction:keyBindingAction
                            event:nil];
}

- (void)performKeyBindingAction:(iTermKeyBindingAction *)action event:(NSEvent *)event {
    [PTYSessionKeyBindings dispatchAction:action focusedSession:self event:event];
}

- (void)toggleSettingWithKey:(nullable NSString *)key
                   isProfile:(BOOL)isProfile {
    if (isProfile) {
        PreferencePanel *panel = [PreferencePanel sessionsInstance];
        NSString *newGuid = [self divorceAddressBookEntryFromPreferences];
        [self willOpenEditSessionSettings];
        [panel openToProfileWithGuid:newGuid
                    selectGeneralTab:NO
                                tmux:self.isTmuxClient
                               scope:self.variablesScope
                          showWindow:NO];
        [panel toggleProfileSetting:key];
    } else {
        [PreferencePanel.sharedInstance toggleSetting:key];
    }
}

#pragma mark - Key Handling

- (BOOL)handleEventWithBuckyBits:(NSEvent *)event {
    NSString *encoded = [PTYSessionKeyboardInput buckyStringForEvent:event mapper:_swiftState.inputModeCoordinator.keyMapper profile:self.profile];
    if (!encoded) {
        return NO;
    }
    [self writeStringWithLatin1Encoding:encoded];
    return YES;
}

- (void)textViewSelectionDidChangeToTruncatedString:(NSString *)maybeSelection {
    // Assign a maximum of maximumBytesToProvideToPythonAPI characters to the "selection"
    // iTerm Variable
    //
    // The "selectionLength" iTerm variable contains the full length of the original
    // selection; not the restricted length assigned to the "selection" iTerm Variable
    DLog(@"textViewSelectionDidChangeToTruncatedString: %@", maybeSelection);

    NSString *selection = maybeSelection ?: @"";
    const int maxLength = [iTermAdvancedSettingsModel maximumBytesToProvideToPythonAPI];
    [self.variablesScope setValue:[selection substringToIndex:MIN(maxLength, selection.length)] forVariableNamed:iTermVariableKeySessionSelection];
    [self.variablesScope setValue:@(selection.length) forVariableNamed:iTermVariableKeySessionSelectionLength];
}

- (void)keyDown:(NSEvent *)event {
    [_swiftState.inputModeCoordinator keyDown:event cursorType:self.cursorType];
}

- (void)keyUp:(NSEvent *)event {
    [_swiftState.inputModeCoordinator keyUp:event];
}

- (BOOL)unzoomIfPossible {
    return [_swiftState.inputModeCoordinator unzoomIfPossible];
}

- (NSData *)backspaceData {
    return [PTYSessionKeyboardInput backspaceForMapping:self.profile[KEY_KEYBOARD_MAP] encoding:self.encoding];
}

- (BOOL)hasActionableKeyMappingForEvent:(NSEvent *)event {
    return [_swiftState.inputModeCoordinator hasActionableKeyMapping:event];
}

- (BOOL)keyMapsToBypassActionForEvent:(NSEvent *)event {
    return [_swiftState.inputModeCoordinator keyMapsToBypassAction:event];
}

- (iTermOptionKeyBehavior)optionKey {
    return [_swiftState.inputModeCoordinator optionKeyForRight:NO];
}

- (iTermOptionKeyBehavior)rightOptionKey {
    return [_swiftState.inputModeCoordinator optionKeyForRight:YES];
}

// Contextual menu
- (void)menuForEvent:(NSEvent *)theEvent menu:(NSMenu *)theMenu
{
    // Ask the parent if it has anything to add
    if ([_delegate realParentWindow] &&
        [[_delegate realParentWindow] respondsToSelector:@selector(menuForEvent:menu:)]) {
        [[_delegate realParentWindow] menuForEvent:theEvent menu:theMenu];
    }
}

// All pastes except "Advanced" go through this method.
- (void)pasteString:(NSString *)theString flags:(PTYSessionPasteFlags)flags {
    [_swiftState.pasteCoordinator pasteString:theString flags:flags];
}

// See -[iTermPasteHelper pasteLiteralString:afterDelay:].
- (void)pasteLiteralString:(NSString *)string afterDelay:(NSTimeInterval)delay {
    [_pasteHelper pasteLiteralString:string afterDelay:delay];
}

- (void)paste:(id)sender {
    [_swiftState.pasteCoordinator paste:sender];
}

// Show advanced paste window.
- (IBAction)pasteOptions:(id)sender {
    [_pasteHelper showPasteOptionsInWindow:_delegate.realParentWindow.window
                         bracketingEnabled:_screen.terminalBracketedPasteMode];
}

- (void)textViewFontDidChange
{
    if ([self isTmuxClient]) {
        [self notifyTmuxFontChange];
    }
    [_view updateScrollViewFrame];
    [self updateMetalDriver];
    [_view.driver expireNonASCIIGlyphs];
}

- (BOOL)textViewHasBackgroundImage {
    return self.effectiveBackgroundImage != nil;
}

// Lots of different views need to draw the background image.
// - Obviously, PTYTextView uses it for the area where text appears.
// - SessionView will draw it for an area below the scroll view when the cell size doesn't evenly
// divide its size.
// - TextViewWrapper will draw it for a few pixels above the scrollview in the VMARGIN.
// This combines drawing into these different views in a consistent way.
// It also draws the dotted border when there is a maximized pane.
//
// view: the view whose -drawRect is currently running and is being drawn into.
// rect: the rectangle in the coordinate system of |view|.
// blendDefaultBackground: If set, the default background color will be blended over the background
// image. If there is no image and this flag is set then the background color is drawn instead. This
// way SessionView and TextViewWrapper don't have to worry about whether a background image is
// present.
//
// The only reason this still exists is because when subpixel antialiasing is enabled we can't
// draw text on a clear background over a background image. The background image needs to be drawn
// to the same view and then the text can be properly composited over it.
- (BOOL)textViewDrawBackgroundImageInView:(NSView *)view
                                 viewRect:(NSRect)dirtyRect
                   blendDefaultBackground:(BOOL)blendDefaultBackground
                            virtualOffset:(CGFloat)virtualOffset NS_DEPRECATED_MAC(10_0, 10_16) {
    if (!!self.shouldDrawBackgroundImageManually) {
        return NO;
    }
    if (!_backgroundDrawingHelper) {
        _backgroundDrawingHelper = [[iTermBackgroundDrawingHelper alloc] init];
        _backgroundDrawingHelper.delegate = _swiftState.displayCoordinator;
    }
    if ([iTermPreferences perPaneBackgroundImage]) {
        NSRect contentRect = self.view.contentRect;
        if (contentRect.size.width == 0 ||
            contentRect.size.height == 0) {
            return NO;
        }
        [_backgroundDrawingHelper drawBackgroundImageInView:view
                                                  container:self.view
                                                  dirtyRect:dirtyRect
                                     visibleRectInContainer:NSMakeRect(0, 0, contentRect.size.width, contentRect.size.height)
                                     blendDefaultBackground:blendDefaultBackground
                                                       flip:NO
                                              virtualOffset:virtualOffset];
    } else {
        NSView *container = [self.delegate sessionContainerView:self];
        NSRect visibleRect = view.enclosingScrollView.documentVisibleRect;
        const CGFloat marginHeight = [iTermPreferences topBottomMargins];
        visibleRect.origin.y -= marginHeight;
        NSRect clippedDirtyRect = NSIntersectionRect(dirtyRect, visibleRect);
        NSRect windowVisibleRect = [self.view insetRect:container.bounds
                                                flipped:YES
                                 includeBottomStatusBar:![iTermPreferences boolForKey:kPreferenceKeySeparateStatusBarsPerPane]];
        [_backgroundDrawingHelper drawBackgroundImageInView:view
                                                  container:container
                                                  dirtyRect:clippedDirtyRect
                                     visibleRectInContainer:windowVisibleRect
                                     blendDefaultBackground:blendDefaultBackground
                                                       flip:YES
                                              virtualOffset:virtualOffset];
    }
    return YES;
}

- (CGRect)textViewRelativeFrame {
    if ([iTermPreferences perPaneBackgroundImage]) {
        return CGRectMake(0, 0, 1, 1);
    }
    NSRect viewRect;
    NSRect containerBounds;
    NSView *container = self.view.window.contentView;
    viewRect = [self.view.metalView.superview convertRect:self.view.metalView.frame
                                                   toView:container];
    containerBounds = container.bounds;
    // Flip it
    viewRect.origin.y = containerBounds.size.height - viewRect.origin.y - viewRect.size.height;
    return CGRectMake(viewRect.origin.x / containerBounds.size.width,
                      viewRect.origin.y / containerBounds.size.height,
                      viewRect.size.width / containerBounds.size.width,
                      viewRect.size.height / containerBounds.size.height);
}

- (CGRect)textViewContainerRect {
    if ([iTermPreferences perPaneBackgroundImage]) {
        return self.view.frame;
    }
    NSView *container = [self.delegate sessionContainerView:self];
    return [self.view insetRect:container.bounds
                        flipped:YES
         includeBottomStatusBar:![iTermPreferences boolForKey:kPreferenceKeySeparateStatusBarsPerPane]];
}

// This includes the portion of the metal view that is obscured by the status bar or per-pane title bar.
- (NSEdgeInsets)textViewExtraMargins {
    NSEdgeInsets margins = self.view.extraMargins;
    // This is here because of tmux panes. They cause some extra bottom
    // margins, and the regular -extraMargins code only includes stuff like
    // the status bar on the bottom. The top margin it produces is still
    // useful, so we keep that.
    margins.bottom = _view.scrollview.frame.origin.y;
    return margins;
}

- (iTermImageWrapper *)textViewBackgroundImage {
    return _backgroundImage;
}

- (NSColor *)processedBackgroundColor {
    NSColor *unprocessedColor = [_screen.colorMap colorForKey:kColorMapBackground];
    return [_screen.colorMap processedBackgroundColorForBackgroundColor:unprocessedColor];
}

- (void)textViewPostTabContentsChangedNotification
{
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermTabContentsChanged"
                                                        object:self
                                                      userInfo:nil];
}

- (void)textViewInvalidateRestorableState {
    if ([iTermAdvancedSettingsModel restoreWindowContents]) {
        [_delegate.realParentWindow invalidateRestorableState];
    }
}

- (NSTimeInterval)timeSinceScreenContentsLastChanged {
    return [_swiftState.activityAndCadenceCoordinator timeSinceLastScreenContentsChange];
}

- (NSTimeInterval)screenContentsLastChangedAt {
    return _swiftState.activityAndCadenceCoordinator.lastScreenContentsChangeTime;
}

- (void)textViewDidFindDirtyRects {
    [_swiftState.activityAndCadenceCoordinator markScreenContentsChanged];
    _screenContentsHaveEverChanged = YES;

    // Commit 86477b98076802412a9a02c4b88ca1ee4b5b4d66 wrongly removed code to restart
    // tail find. Because of its removal tail find didn't really work. This isn't terribly
    // performant but at least it's correct.
    [_tailFindController reset];
}

- (void)textViewBeginDrag
{
    [[MovePaneController sharedInstance] beginDrag:self event:NSApp.currentEvent];
}

- (void)textViewMovePane {
    [[MovePaneController sharedInstance] movePane:self];
}

- (void)textViewSwapPane {
    [[MovePaneController sharedInstance] swapPane:self];
}

- (NSStringEncoding)textViewEncoding {
    return [self encoding];
}

// This uses the local directory because it is the last desperate gasp of URL action file finding.
- (void)textViewGetCurrentWorkingDirectoryWithCompletion:(void (^)(NSString *workingDirectory))completion {
    [self asyncCurrentLocalWorkingDirectory:completion];
}

// NOTE: This will not fetch the current directory if it's not already known to avoid blocking
// the main thread. Don't use this unless you have to be synchronous.
// Use asyncGetCurrentLocatioNWithCompletion instead.
- (NSURL *)textViewCurrentLocation {
    id<VT100RemoteHostReading>host = [self currentHost];
    NSString *path = _directoryTracker.lastDirectory;
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.host = host.hostname;
    components.user = host.username;
    components.path = path;
    components.scheme = @"file";
    return [components URL];
}

- (void)asyncGetCurrentLocationWithCompletion:(void (^)(NSURL *url))completion {
    // NOTE: Use local directory here because this becomes the proxy icon, and it's basically
    // useless when given a remote directory.
    __weak __typeof(self) weakSelf = self;
    [self asyncCurrentLocalWorkingDirectory:^(NSString *pwd) {
        DLog(@"Finished with %@ for %@", pwd, weakSelf);
        completion([weakSelf urlForHost:weakSelf.currentHost path:pwd]);
    }];
}

- (NSURL *)urlForHost:(id<VT100RemoteHostReading>)host path:(NSString *)path {
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.host = host.hostname;
    components.user = host.username;
    components.path = path;
    components.scheme = @"file";
    return [components URL];
}

- (BOOL)textViewShouldPlaceCursorAt:(VT100GridCoord)coord verticalOk:(BOOL *)verticalOk {
    return [_commandSelection shouldPlaceCursorAt:coord verticalOk:verticalOk];
}

- (void)textViewWillNeedUpdateForBlink {
    self.active = YES;
}

- (void)textViewSplitVertically:(BOOL)vertically withProfileGuid:(NSString *)guid {
    Profile *profile;
    if (guid) {
        profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    } else {
        profile = [self profileForSplit];
    }
    [[_delegate realParentWindow] asyncSplitVertically:vertically
                                                before:NO
                                               profile:profile
                                         targetSession:self
                                            completion:nil
                                                 ready:nil];
}

- (void)textViewSelectNextTab
{
    [[_delegate realParentWindow] nextTab:nil];
}

- (void)textViewSelectPreviousTab
{
    [[_delegate realParentWindow] previousTab:nil];
}

- (void)textViewSelectNextWindow {
    [[iTermController sharedInstance] nextTerminal];
}

- (void)textViewSelectPreviousWindow {
    [[iTermController sharedInstance] previousTerminal];
}

- (BOOL)textViewCanCycleWorkgroupPeer {
    iTermWorkgroupInstance *wg = self.workgroupInstance;
    return wg != nil && wg.peerPort.peerCount > 1;
}

- (void)textViewActivateNextWorkgroupPeer {
    [self.workgroupInstance.peerPort activateNextPeer];
}

- (void)textViewActivatePreviousWorkgroupPeer {
    [self.workgroupInstance.peerPort activatePreviousPeer];
}

- (void)textViewSelectNextPane
{
    [_delegate nextSession];
}

- (void)textViewSelectPreviousPane
{
    [_delegate previousSession];
}

- (void)textViewSelectMenuItemWithIdentifier:(NSString *)identifier title:(NSString *)title {
    [[NSApp mainMenu] it_selectMenuItemWithTitle:title
                                      identifier:identifier];
}

- (void)textViewPasteSpecialWithStringConfiguration:(NSString *)configuration
                                      fromSelection:(BOOL)fromSelection {
    NSString *string = fromSelection ? [[iTermController sharedInstance] lastSelectionPromise].wait.maybeFirst : [NSString stringFromPasteboard];
    if (string) {
        [_pasteHelper pasteString:string
                     stringConfig:configuration];
    }
}

- (void)textViewInvokeScriptFunction:(NSString *)function {
    [self invokeFunctionCall:function scope:self.variablesScope origin:@"Pointer action"];
}

- (void)textViewEditSession {
    [[_delegate realParentWindow] editSession:self makeKey:YES];
}

- (void)textViewToggleBroadcastingInput
{
    [[_delegate realParentWindow] toggleBroadcastingInputToSession:self];
}

- (void)textViewCloseWithConfirmation {
    [[_delegate realParentWindow] closeSessionWithConfirmation:self];
}

- (void)textViewRestartWithConfirmation {
    [[_delegate realParentWindow] restartSessionWithConfirmation:self];
}

- (void)textViewPasteFromSessionWithMostRecentSelection:(PTYSessionPasteFlags)flags {
    NSString *string = [[iTermController sharedInstance] lastSelectionPromise].wait.maybeFirst;
    if (string) {
        [self pasteString:string flags:flags];
    }
}

- (BOOL)textViewWindowUsesTransparency {
    return [[_delegate realParentWindow] useTransparency];
}

- (BOOL)textViewAmbiguousWidthCharsAreDoubleWidth
{
    return [self treatAmbiguousWidthAsDoubleWidth];
}

- (void)textViewCreateWindowWithProfileGuid:(NSString *)guid
{
    [[_delegate realParentWindow] newWindowWithBookmarkGuid:guid];
}

- (void)textViewCreateTabWithProfileGuid:(NSString *)guid
{
    [[_delegate realParentWindow] newTabWithBookmarkGuid:guid];
}

// Called when a key is pressed.
- (BOOL)textViewDelegateHandlesAllKeystrokes
{
    [self resumeOutputIfNeeded];
    return [[_delegate realParentWindow] inInstantReplay];
}

- (BOOL)textViewIsActiveSession {
    return [_delegate sessionIsActiveInTab:self];
}

- (BOOL)textViewSessionIsBroadcastingInput:(BOOL)asReceiver {
    return [self isBroadcastingAsReceiver:asReceiver];
}

- (BOOL)isBroadcastingAsReceiver:(BOOL)asReceiver {
    return [[_delegate realParentWindow] broadcastInputToSession:self
                                            fromSessionWithGUID:asReceiver ? nil : self.guid];
}

- (BOOL)textViewIsMaximized {
    return [_delegate hasMaximizedPane];
}

- (BOOL)textViewIsLocked {
    return _locked;
}

- (BOOL)textViewWindowIsLayoutLocked {
    return [[_delegate realParentWindow] layoutLocked];
}

- (void)setLocked:(BOOL)locked {
    if (_locked == locked) {
        return;
    }
    _locked = locked;
    [_view.title updateLockButton];
    [_textview requestDelegateRedraw];
}

- (void)textViewToggleLock {
    self.locked = !_locked;
}

- (void)textViewLockAllInTab {
    [_delegate lockAllSessionsInTab];
}

- (void)textViewUnlockAllInTab {
    [_delegate unlockAllSessionsInTab];
}

- (BOOL)textViewAreAllPanesInTabLocked {
    return [_delegate areAllSessionsInTabLocked];
}

- (BOOL)textViewIsAnyPaneInTabLocked {
    return [_delegate isAnySessionInTabLocked];
}

- (BOOL)textViewTabHasMaximizedPanel
{
    return [_delegate hasMaximizedPane];
}

- (void)textViewDidBecomeFirstResponder {
    DLog(@"textViewDidBecomeFirstResponder for %@", self);
    [[iTermInputSourceForcer sharedInstance] forceKeyboardForSessionIfNeeded:self];
    [self notifyActive];
}

- (void)notifyActive {
    DLog(@"notifyActive for %@", self);
    [_delegate setActiveSession:self];
    [_view setNeedsDisplay:YES];
    [_view.findDriver owningViewDidBecomeFirstResponder];
    if (self.haveAutoComposer) {
        [self makeComposerFirstResponderIfAllowed];
    }
}

- (void)makeComposerFirstResponderIfAllowed {
    if (!self.copyMode) {
        [_composerManager makeDropDownComposerFirstResponder];
    }
}

- (void)textViewDidResignFirstResponder {
    [_view setNeedsDisplay:YES];
    self.copyMode = false;
}

- (BOOL)textViewAnyMouseReportingModeIsEnabled {
    return _screen.terminalMouseMode != MOUSE_REPORTING_NONE;
}

- (BOOL)textViewSmartSelectionActionsShouldUseInterpolatedStrings {
    return [iTermProfilePreferences boolForKey:KEY_SMART_SELECTION_ACTIONS_USE_INTERPOLATED_STRINGS
                                     inProfile:self.profile];
}

- (BOOL)textViewReportMouseEvent:(NSEventType)eventType
                       modifiers:(NSUInteger)modifiers
                          button:(MouseButtonNumber)button
                      coordinate:(VT100GridCoord)coord
                           point:(NSPoint)point
                           delta:(CGSize)delta
        allowDragBeforeMouseDown:(BOOL)allowDragBeforeMouseDown
                        testOnly:(BOOL)testOnly {
    return [_mouseReporting reportEvent:eventType
                                   mode:_screen.terminalMouseMode
                                 output:_screen.terminalOutput
                              modifiers:modifiers
                                 button:button
                             coordinate:coord
                                  point:point
                                  delta:delta
               allowDragBeforeMouseDown:allowDragBeforeMouseDown
                               testOnly:testOnly];
}

- (void)writeMouseReport:(NSData *)data {
    [self noteUserInput];
    if ([_reportRecovery observeReport:data kind:PTYSessionReportKindMouse]) {
        [self sync];
    }
    [self writeLatin1EncodedData:data
                broadcastAllowed:NO
                       reporting:NO];

}

- (VT100GridAbsCoordRange)textViewRangeOfLastCommandOutput {
    return _commandSelection.rangeOfLastCommandOutput;
}

- (VT100GridAbsCoordRange)textViewRangeOfCurrentCommand {
    return _commandSelection.rangeOfCurrentCommand;
}

- (NSArray<iTermSubSelection *> *)textViewSubSelectionsOfCurrentCommand {
    return _commandSelection.subSelectionsOfCurrentCommand;
}

- (BOOL)textViewCanSelectOutputOfLastCommand {
    return _commandSelection.canSelectOutputOfLastCommand;
}

- (BOOL)textViewCanSelectCurrentCommand {
    return _commandSelection.canSelectCurrentCommand;
}

- (iTermUnicodeNormalization)textViewUnicodeNormalizationForm {
    return _screen.config.normalization;
}

- (NSColor *)textViewCursorGuideColor {
    return _cursorGuideColor;
}

- (NSColor *)textViewBadgeColor {
    return [iTermProfilePreferences colorForKey:KEY_BADGE_COLOR dark:_screen.colorMap.darkMode profile:_profile];
}

// Returns a dictionary with only string values by converting non-strings.
- (NSDictionary *)textViewVariables {
    return _variables.stringValuedDictionary;
}

- (iTermVariableScope<iTermSessionScope> *)variablesScope {
    if (_variablesScope == nil) {
        _variablesScope = [iTermVariableScope newSessionScopeWithVariables:self.variables];
    }
    return _variablesScope;
}

- (iTermVariableScope *)genericScope {
    return self.variablesScope;
}

- (NSView *)genericView {
    return _view;
}

- (BOOL)textViewSuppressingAllOutput {
    return _swiftState.terminalPolicyCoordinator.suppressAllOutput;
}

- (BOOL)textViewIsZoomedIn {
    return _liveSession && !_replay && !_swiftState.findCoordinator.currentFilter && !_inScreenshotMode;
}

- (BOOL)textViewIsFiltered {
    return _liveSession && _swiftState.findCoordinator.currentFilter;
}

- (BOOL)textViewIsInScreenshotMode {
    return _inScreenshotMode;
}

- (BOOL)textViewIsSyntheticSession {
    return _liveSession != nil;
}

- (BOOL)textViewSessionHasChannelParent {
    return self.channelParentGuid != nil;
}

- (BOOL)textViewIsBufferingInput {
    return _swiftState.inputQueueCoordinator.buffering;
}

- (BOOL)textViewInPinnedHotkeyWindow {
    if (![iTermAdvancedSettingsModel showPinnedIndicator]) {
        return NO;
    }
    iTermProfileHotKey *profileHotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:[PseudoTerminal castFrom:_delegate.realParentWindow]];
    if (!profileHotkey) {
        return NO;
    }
    return !profileHotkey.autoHides;
}

- (void)textViewThinksUserIsTryingToSendArrowKeysWithScrollWheel:(BOOL)isTrying {
    [self.naggingController tryingToSendArrowKeysWithScrollWheel:isTrying];
}

// Grow or shrink the height of the frame if the number of lines in the data
// source + IME has changed.
- (BOOL)textViewResizeFrameIfNeeded {
    // Check if the frame size needs to grow or shrink.
    NSRect frame = [_textview frame];
    const CGFloat desiredHeight = _textview.desiredHeight;
    if (fabs(desiredHeight - NSHeight(frame)) >= 0.5) {
        // Update the wrapper's size, which in turn updates textview's size.
        frame.size.height = desiredHeight + [iTermPreferences topBottomMargins];  // The wrapper is always larger by VMARGIN.
        _wrapper.frame = [self safeFrameForWrapperViewFrame:frame];

        AccLog(@"Post notification: row count changed (PTYSession)");
        NSAccessibilityPostNotification(_textview,
                                        NSAccessibilityRowCountChangedNotification);
        return YES;
    }
    return NO;
}

- (NSInteger)textViewUnicodeVersion {
    return _swiftState.terminalPolicyCoordinator.unicodeVersion;
}

- (void)textViewDidRefresh {
    if (_textview.window.firstResponder != _textview) {
        return;
    }
    iTermTextExtractor *textExtractor = [[iTermTextExtractor alloc] initWithDataSource:_screen];
    // It would be nice to support bidi here, but on the other hand that would mean thinking about the touch bar. Revisit this when death is cured.
    NSString *word = [textExtractor fastWordAt:VT100GridCoordMake(_screen.cursorX - 1, _screen.cursorY + _screen.numberOfScrollbackLines - 1)];
    [[_delegate realParentWindow] currentSessionWordAtCursorDidBecome:word];
}

- (void)textViewBackgroundColorDidChangeFrom:(NSColor *)before to:(NSColor *)after {
    DLog(@"%@", [NSThread callStackSymbols]);
    [self backgroundColorDidChangeJigglingIfNeeded:before.isDark != after.isDark];
    const BOOL darknessDidChange = (before.isDark != after.isDark);
    [self updateAutoComposerSeparatorVisibility];
    // Can't call this synchronously because we could get here from a side effect and
    // viewDidChangeEffectiveAppearance can cause performBlockWithJoinedThreads to be called.
    // Also, sending a report requires joining the mutation thread.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateAppearanceForMinimalTheme];
        [weakSelf sendTmuxPaneForeground:NO background:YES];
        if (darknessDidChange) {
            [weakSelf notifyTerminalOfDarknessChange];
        }
    });
}

- (void)notifyTerminalOfDarknessChange {
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState darknessDidChange];
    }];
}

- (void)themeDidChange:(NSNotification *)notification {
    [self updateAppearanceForMinimalTheme];
}

- (void)updateAppearanceForMinimalTheme {
    const BOOL minimal = [iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL;
    if (minimal) {
        NSAppearance *appearance = self.effectiveUnprocessedBackgroundColor.isDark ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        _view.appearance = appearance;
        self.statusBarViewController.view.appearance = appearance;
    } else {
        _view.appearance = nil;
        self.statusBarViewController.view.appearance = nil;
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (context == &iTermEffectiveAppearanceKey) {
        DLog(@"System appearance changed to %@", [NSApp effectiveAppearance]);
        const BOOL minimal = [iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL;
        if (minimal && _screen.colorMap.useSeparateColorsForLightAndDarkMode) {
            DLog(@"Manually update view appearance");
            // The view's appearance determines which colors should be used. In minimal, we manually
            // manage the appearance so that window chrome matches up with the background color. To
            // break that dependency cycle, we manually update the appearance for minimal when the
            // system theme changes.
            NSAppearance *desiredAppearance = [self colorMapShouldBeInDarkMode] ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            if ([desiredAppearance.name isEqual:self.view.effectiveAppearance.name]) {
                [self.view updateForAppearanceChange];
            } else {
                self.view.appearance = desiredAppearance;
            }
        }
    } else {
        [super observeValueForKeyPath:keyPath
                             ofObject:object
                               change:change
                              context:context];
    }
}

- (BOOL)colorMapShouldBeInDarkMode {
    const BOOL minimal = [iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL;
    if (minimal) {
        NSColor *backgroundColor = [iTermProfilePreferences colorForKey:KEY_BACKGROUND_COLOR
                                                                   dark:[NSApp effectiveAppearance].it_isDark
                                                                profile:self.profile];
        DLog(@"dark=%@", @(backgroundColor.isDark));
        return backgroundColor.isDark;
    }
    DLog(@"Not minimal so fall back to view (%@)/app (%@) appearance", self.view.effectiveAppearance, [NSApp effectiveAppearance]);
    return (self.view.effectiveAppearance ?: [NSApp effectiveAppearance]).it_isDark;
}


- (void)textViewTransparencyDidChange {
    [self backgroundColorDidChangeJigglingIfNeeded:NO];
}

- (void)backgroundColorDidChangeJigglingIfNeeded:(BOOL)canJiggle {
    [_delegate sessionBackgroundColorDidChange:self];
    [_delegate sessionUpdateMetalAllowed];
    [self.statusBarViewController updateColors];
    [_wrapper setNeedsDisplay:YES];
    [self.view setNeedsDisplay:YES];
    if (canJiggle && _profileInitialized) {
        // See issue 9855.
        self.needsJiggle = YES;
    }
}
- (void)textViewForegroundColorDidChangeFrom:(NSColor *)before to:(NSColor *)after {
    DLog(@"%@", [NSThread callStackSymbols]);
    if (_profileInitialized && before.isDark != after.isDark) {
        self.needsJiggle = YES;
    }
    [_composerManager updateFont];
    __weak __typeof(self) weakSelf = self;
    // Can't call this synchronously because we could get here from a side effect and
    // sending a report requires joining the mutation thread.
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf sendTmuxPaneForeground:YES background:NO];
    });
}

- (void)textViewCursorColorDidChangeFrom:(NSColor *)before to:(NSColor *)after {
    [_composerManager updateFont];
}

- (void)setNeedsJiggle:(BOOL)needsJiggle {
    DLog(@"setNeedsJiggle:%@", @(needsJiggle));
    [_swiftState.geometryAndBindingsCoordinator setNeedsJiggle:needsJiggle
                                        initializationFinished:_initializationFinished];
}

- (void)jiggleIfNeeded {
    DLog(@"jiggleIfNeeded");
    [_swiftState.geometryAndBindingsCoordinator jiggleIfNeeded];
}

- (void)textViewProcessedBackgroundColorDidChange {
    [self updateViewBackgroundImage];
}

- (void)textViewBurySession {
    [self bury];
}

- (NSRect)boundingFrameForWindowedRange:(VT100GridWindowedRange)range {
    const NSRect visibleRect = _textview.enclosingScrollView.documentVisibleRect;
    const VT100GridRect gridRect = VT100GridWindowedRangeBoundingRect(range);
    const NSRect topLeft = [_textview rectForCoord:VT100GridRectTopLeft(gridRect)];
    const NSRect topRight = [_textview rectForCoord:VT100GridRectTopRight(gridRect)];
    const NSRect bottomLeft = [_textview rectForCoord:VT100GridRectBottomLeft(gridRect)];
    const NSRect bottomRight = [_textview rectForCoord:VT100GridRectBottomRight(gridRect)];
    const NSRect anchorRect = NSUnionRect(NSUnionRect(NSUnionRect(topLeft, topRight), bottomLeft), bottomRight);
    const NSRect visibleAnchorRect = NSIntersectionRect(anchorRect, visibleRect);
    return [_view convertRect:visibleAnchorRect fromView:_textview];
}

- (BOOL)textViewShowHoverURL:(NSString *)url anchor:(VT100GridWindowedRange)anchor {
    return [_view setHoverURL:url
                  anchorFrame:url ? [self boundingFrameForWindowedRange:anchor] : NSZeroRect];
}

- (BOOL)textViewCopyMode {
    return _modeHandler.mode == iTermSessionModeCopy;
}

- (BOOL)textViewCopyModeSelecting {
    return _modeHandler.copyModeHandler.state.selecting;
}

- (VT100GridCoord)textViewCopyModeCursorCoord {
    return [iTermCopyModeState castFrom:_modeHandler.copyModeHandler.state].coord;
}

- (BOOL)textViewPasswordInput {
    return _passwordInput;
}

- (void)textViewDidSelectRangeForFindOnPage:(VT100GridCoordRange)range {
    if (_modeHandler.mode == iTermSessionModeCopy) {
        [iTermCopyModeState castFrom:_modeHandler.copyModeHandler.state].coord = range.start;
        [iTermCopyModeState castFrom:_modeHandler.copyModeHandler.state].start = range.end;
        [self.textview requestDelegateRedraw];
    }
}

- (void)textViewNeedsDisplayInRect:(NSRect)rect {
    DLog(@"text view needs display in rect %@", NSStringFromRect(rect));
    if (NSIsEmptyRect(rect)) {
        [self requestRedraw];
        return;
    }
    // Skip -updateWrapperAlphaForMetalEnabled: and
    // -configureIndicatorsHelperWithRightMargin: on the partial-rect path.
    // Both depend only on session-level state (porthole/annotation/nav-shortcut
    // presence and useMetal) — none of which a partial-rect
    // invalidation can change. Anything that does change that state already
    // funnels through the empty-rect / -requestRedraw path or calls those
    // updaters directly (e.g. -textViewDidAddOrRemovePorthole).
    [_view requestRedrawInRect:rect];
}

- (void)requestRedraw {
    [_view requestRedraw];
    [self updateWrapperAlphaForMetalEnabled:_view.useMetal];
}

- (BOOL)textViewShouldDrawRect {
    // In issue 8843 we see that sometimes the background color can get out of sync. I can't
    // figure it out. This patches the problem until I can collect more info.
    [_view setTerminalBackgroundColor:[self processedBackgroundColor]];
    return !_textview.suppressDrawing;
}

- (void)textViewDidHighlightMark {
    if (self.useMetal) {
        [_textview requestDelegateRedraw];
    }
}

- (NSEdgeInsets)textViewEdgeInsets {
    NSEdgeInsets insets;
    const NSRect innerFrame = _view.scrollview.frame;
    NSSize containerSize;
    containerSize = _view.frame.size;

    insets.bottom = NSMinY(innerFrame);
    insets.top = containerSize.height - NSMaxY(innerFrame);
    insets.left = NSMinX(innerFrame);
    insets.right = containerSize.width - NSMaxX(innerFrame);

    return insets;
}

- (BOOL)textViewInInteractiveApplication {
    return _screen.terminalSoftAlternateScreenMode;
}

// Records that the user just sent input to this session. Called by the write
// path for broadcastable writes and explicitly by no-broadcast user routes.
// See _lastUserInput.
- (void)noteUserInput {
    [_swiftState.activityAndCadenceCoordinator noteUserInput];
    DLog(@"User input noted for %@", self);
}

- (NSTimeInterval)textViewTimeSinceLastUserInput {
    return [_swiftState.activityAndCadenceCoordinator timeSinceLastUserInput];
}

- (iTermEmulationLevel)textViewTerminalStateEmulationLevel {
    return _screen.terminalEmulationLevel;
}

- (BOOL)textViewCanToggleTerminalStateForMenuItem:(NSMenuItem *)menuItem {
    return [PTYSessionTerminalStateMenu enabledForTag:menuItem.tag
                                           tmuxClient:self.isTmuxClient
                                 serverEncodesAllKeys:_tmuxController.gateway.serverEncodesAllKeys];
}

- (BOOL)textViewTerminalStateForMenuItem:(NSMenuItem *)menuItem {
    iTermTmuxPaneKeyMode *pane = [_swiftState.tmuxMonitorCoordinator effectiveTmuxPaneKeyMode];
    return [PTYSessionTerminalStateMenu checkedForTag:menuItem.tag screen:_screen keyMode:self.sessionKeyMappingMode pane:pane];
}

- (void)setShowAlternateScreen:(BOOL)showAlternateScreen announce:(BOOL)announce {
    if (_screen.showingAlternateScreen == showAlternateScreen) {
        return;
    }
    if (announce) {
        if (showAlternateScreen) {
            [_view showUnobtrusiveMessage:@"Switching to alternate screen"];
        } else {
            [_view showUnobtrusiveMessage:@"Switching to main screen"];
        }
    }
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        [terminal toggleAlternateScreen];
    }];
}

- (void)textViewToggleTerminalStateForMenuItem:(NSMenuItem *)menuItem {
    _modeHandler.mode = iTermSessionModeDefault;
    const NSInteger tag = menuItem.tag;
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        [PTYSessionTerminalStateMenu toggleTag:tag terminal:terminal keyModeTarget:self];
    }];
}

- (void)textViewResetTerminal {
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        [terminal gentleReset];
    }];
}

- (CGFloat)textViewBadgeTopMargin {
    return [iTermProfilePreferences floatForKey:KEY_BADGE_TOP_MARGIN inProfile:self.profile];
}

- (CGFloat)textViewBadgeRightMargin {
    return [iTermProfilePreferences floatForKey:KEY_BADGE_RIGHT_MARGIN inProfile:self.profile];
}

- (iTermVariableScope *)textViewVariablesScope {
    return self.variablesScope;
}

- (BOOL)textViewTerminalBackgroundColorDeterminesWindowDecorationColor {
    return self.view.window.ptyWindow.it_terminalWindowUseMinimalStyle;
}

- (iTermExpect *)textViewExpect {
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf sync];
    });
    return _expect;
}

- (void)textViewDidDetectMouseReportingFrustration {
    [self.naggingController didDetectMouseReportingFrustration];
}

- (BOOL)textViewCanBury {
    return self.canMoveToBackground || (!_synthetic && self.isTmuxClient);
}

- (void)textViewFindOnPageLocationsDidChange {
    [_view.searchResultsMinimap invalidate];
    [_view.marksMinimap invalidate];
}

- (void)textViewFindOnPageSelectedResultDidChange {
    [_view.findDriver.viewController countDidChange];
}

- (CGFloat)textViewBlend {
    return [self effectiveBlend];
}

- (id<iTermSwipeHandler>)textViewSwipeHandler {
    return [self.delegate sessionSwipeHandler];
}

- (void)textViewAddContextMenuItems:(NSMenu *)menu {
    if (!self.isTmuxClient) {
        return;
    }
    if (!_tmuxController.gateway.pauseModeEnabled) {
        return;
    }
    [menu addItem:[NSMenuItem separatorItem]];
    if (self.tmuxPaused) {
        NSMenuItem *item = [menu addItemWithTitle:@"Unpause tmux Pane" action:@selector(toggleTmuxPaused) keyEquivalent:@""];
        item.target = self;
    } else {
        NSMenuItem *item = [menu addItemWithTitle:@"Pause tmux Pane" action:@selector(toggleTmuxPaused) keyEquivalent:@""];
        item.target = self;
    }
}

- (NSString *)textViewShell {
    return self.userShell;
}

- (void)textViewContextMenuInvocation:(NSString *)invocation
                      failedWithError:(NSError *)error
                          forMenuItem:(NSString *)title {
    [PTYSession reportFunctionCallError:error
                          forInvocation:invocation
                                 origin:[NSString stringWithFormat:@"Menu Item “%@”", title]
                                 window:self.view.window];
}

- (void)textViewEditTriggers {
    [self openTriggersViewController];
}

- (void)textViewToggleEnableTriggersInInteractiveApps {
    const BOOL value = [iTermProfilePreferences boolForKey:KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS inProfile:self.profile];
    [self setSessionSpecificProfileValues:@{ KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS: @(!value) }];
}

- (BOOL)textViewTriggersAreEnabledInInteractiveApps {
    return [iTermProfilePreferences boolForKey:KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS inProfile:self.profile];
}

- (iTermTimestampsMode)timestampsMode {
    return [self desiredTimestampMode];
}

- (iTermTimestampsMode)textviewTimestampsMode {
    return [self timestampsMode];
}

- (CGFloat)textViewRightExtra {
    return self.view.actualRightExtra;
}

- (CGFloat)textViewPanelReservation {
    return self.view.actualPanelReservation;
}

- (void)textViewLiveSelectionDidEnd {
}

- (void)textViewShowJSONPromotion {
    if ([self.textview.replacementPayloadsForSelection anyWithBlock:^BOOL(iTermSelectionReplacement *replacement) {
        return replacement.kind == iTermSelectionReplacementKindJson;
    }]) {
        [self.naggingController showJSONPromotion];
    }
}

- (void)textViewUserDidClickPathMark:(id<iTermPathMarkReading>)pathMark {
    if (![iTermProfilePreferences boolForKey:KEY_PROMPT_PATH_CLICK_OPENS_NAVIGATOR inProfile:self.profile]) {
        return;
    }
    [_pathCompletionHelper invalidate];
    _pathCompletionHelper = [self showCompletionUIForPathMark:pathMark];
}

- (void)textViewCancelSingleClick {
    [_pathCompletionHelper invalidate];
    _pathCompletionHelper = nil;
}

- (void)textViewRevealChannelWithUID:(NSString *)uid {
    [self swapWithChannelSessionWithUID:uid];
}

- (BOOL)textViewAlternateMouseScroll:(out BOOL *)verticalOnly {
    *verticalOnly = [iTermProfilePreferences boolForKey:KEY_RESTRICT_ALTERNATE_MOUSE_SCROLL_TO_VERTICAL
                                              inProfile:self.profile];
    return (self.screen.terminalSoftAlternateScreenMode &&
            [iTermProfilePreferences boolForKey:KEY_AUTOMATICALLY_ENABLE_ALTERNATE_MOUSE_SCROLL
                                      inProfile:self.profile]);
}

- (void)textviewToggleTimestampsMode {
    const BOOL alreadyVisible = [self desiredTimestampMode] != iTermTimestampsModeOff;
    const BOOL shouldBeVisible = !alreadyVisible;
    [self setSessionSpecificProfileValues:@{ KEY_TIMESTAMPS_VISIBLE: @(shouldBeVisible) }];
}

- (void)textViewSetClickCoord:(VT100GridAbsCoord)coord
                       button:(NSInteger)button
                        count:(NSInteger)count
                    modifiers:(NSEventModifierFlags)modifiers
                  sideEffects:(iTermClickSideEffects)sideEffects
                        state:(iTermMouseState)state {
    NSMutableArray<NSNumber *> *mods = [NSMutableArray array];
    if (modifiers & NSEventModifierFlagControl) { [mods addObject:@1]; }
    if (modifiers & NSEventModifierFlagOption) { [mods addObject:@2]; }
    if (modifiers & NSEventModifierFlagCommand) { [mods addObject:@3]; }
    if (modifiers & NSEventModifierFlagShift) { [mods addObject:@4]; }
    if (modifiers & NSEventModifierFlagNumericPad) { [mods addObject:@6]; }
    if (modifiers & NSEventModifierFlagFunction) { [mods addObject:@5]; }
    self.variablesScope.mouseInfo = @[ @(coord.x), @(coord.y), @(button), @(count), mods, @(sideEffects), @(state) ];
}

- (void)textViewAddTrigger:(NSString *)text {
    [self openAddTriggerViewControllerWithText:text];
}

- (void)textViewShowFindIndicator:(VT100GridWindowedRange)windowedRange {
    FindIndicatorWindow *window = [FindIndicatorWindow showMatch:windowedRange
                                                      inTextView:_textview
                                                          screen:_screen
                                                   referenceView:_view.legacyView];
    if (window) {
        [_textview trackChildWindow:window];
    }
}

- (BOOL)textViewCanWriteToTTY {
    return !_exited;
}

- (void)textViewApplyAction:(iTermAction *)action {
    [self applyAction:action];
}

- (void)textViewhandleSpecialKeyDown:(NSEvent *)event {
}

- (NSString *)userShell {
    return [ITAddressBookMgr customShellForProfile:self.profile] ?: [iTermOpenDirectory userShell] ?: @"/bin/bash";
}

- (void)toggleTmuxPaused {
    if (self.tmuxPaused) {
        [self setTmuxPaused:NO allowAutomaticUnpause:NO];
    } else {
        [self.tmuxController pausePanes:@[ @(self.tmuxPane) ]];
    }
}

- (void)bury {
    RLog(@"Bury %@", self);
    if (_synthetic) {
        DLog(@"Attempt to bury while synthetic");
        return;
    }
    if (self.isTmuxClient) {
        DLog(@"Is tmux");
        if (!self.delegate) {
            return;
        }
        [_tmuxController hideWindow:self.delegate.tmuxWindow];
        return;
    }
    if (!_delegate) {
        // A peer created offscreen is already owned by its workgroup.
        [self unbindBackgroundTextView];
        return;
    }
    [self moveToBackground];
}

- (void)unbindBackgroundTextView {
    _textview.dataSource = nil;
    _textview.delegate = nil;
}

- (BOOL)canMoveToBackground {
    return !_synthetic && !_locked && !_exited && !self.isTmuxClient &&
           _delegate != nil && ![self textViewWindowIsLayoutLocked];
}

- (BOOL)moveToBackground {
    if (!self.canMoveToBackground) {
        return NO;
    }
    return [[iTermBuriedSessions sharedInstance] detachSession:self removePane:^{
        [self unbindBackgroundTextView];
        [self->_delegate sessionRemoveSession:self];
        self->_delegate = nil;
    }];
}

- (void)sendEscapeSequence:(NSString *)text {
    [self sendEscapeSequence:text broadcast:YES];
}

- (void)sendHexCode:(NSString *)codes {
    [self sendHexCode:codes broadcast:YES];
}

- (void)openAdvancedPasteWithText:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    DLog(@"openAdvancedPasteWithText:%@ escaping:%@", text, @(escaping));
    NSString *escaped = [iTermKeyBindingAction escapedText:text mode:escaping];
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard declareTypes:@[ NSPasteboardTypeString ] owner:self];
    [pasteboard setString:escaped forType:NSPasteboardTypeString];
    [_pasteHelper showAdvancedPasteWithFlags:0];
}

- (void)openComposerWithString:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    NSString *escaped = [iTermKeyBindingAction escapedText:text mode:escaping];
    [self.composerManager showOrAppendToDropdownWithString:escaped];
}

- (void)sendText:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    [self sendText:text escaping:escaping broadcast:YES];
}

- (void)sendTextSlowly:(NSString *)text {
    PasteEvent *event = [_pasteHelper pasteEventWithString:text
                                                    slowly:NO
                                          escapeShellChars:NO
                                                  isUpload:NO
                                           allowBracketing:YES
                                              tabTransform:NO
                                              spacesPerTab:0
                                                  progress:^(NSInteger progress) {}];
    event.defaultChunkSize = 80;
    event.defaultDelay = 0.02;
    event.chunkKey = @"";
    event.delayKey = @"";
    event.flags = kPasteFlagsDisableWarnings;
    [_pasteHelper tryToPasteEvent:event];
}

- (void)launchCoprocessWithCommand:(NSString *)command
{
    [self launchCoprocessWithCommand:command mute:NO];
}

- (void)uploadFiles:(NSArray *)localFilenames toPath:(SCPPath *)destinationPath {
    [_swiftState.pasteCoordinator uploadFiles:localFilenames toPath:destinationPath];
}

- (BOOL)textViewCanUploadOverSSHIntegrationTo:(SCPPath *)path {
    return [_conductor canTransferFilesTo:path];
}

- (BOOL)textViewCanUseSSHIntegrationFor:(SCPPath *)path {
    return [_conductor canTransferFilesTo:path];
}

- (BOOL)textViewPerformTextReplacement {
    return [PTYSessionKeyboardInput performTextReplacementInSession:self];
}

- (void)startDownloadOverSCP:(SCPPath *)path {
    if ([_conductor canTransferFilesTo:path]) {
        [_conductor downloadOrView:path window:self.view.window];
        return;
    }

    SCPFile *file = [[SCPFile alloc] init];
    file.path = path;
    [file download];
}

#pragma mark - Tail find

- (iTermTailFindController *)tailFindController {
    if (!_tailFindController) {
        _tailFindController = [[iTermTailFindController alloc] initWithDataSource:_screen syncDistributor:_screen.syncDistributor];
        _tailFindController.delegate = _swiftState.displayCoordinator;
    }
    return _tailFindController;
}

- (void)clearTailFindController {
    _tailFindController.delegate = nil;
    _tailFindController = nil;
}

- (void)sessionContentsChanged:(NSNotification *)notification {
    if ([notification object] == self &&
        [_delegate sessionBelongsToVisibleTab]) {
        [self.tailFindController contentDidChange];
    }
}

#pragma mark - VT100ScreenDelegate

- (void)screenScheduleRedrawSoon {
    self.active = YES;
}

- (void)screenResetTailFind {
    _screen.savedFindContextAbsPos = 0;
    [_screen.searchEngine updateSnapshot];
    [_screen.searchEngine invalidateLastStartPosition];
    [_tailFindController reset];
}

- (void)screenNeedsRedraw {
    DLog(@"screenNeedsRedraw");
    [self refresh];
    [_textview updateSubviewFrames];
}

- (void)screenUpdateDisplay:(BOOL)redraw {
    [self updateDisplayBecause:[NSString stringWithFormat:@"screen requested update redraw=%@", @(redraw)]];
    if (redraw) {
        [_textview requestDelegateRedraw];
    }
}

- (void)screenRefreshFindOnPageView {
    [_view.findDriver.viewController countDidChange];
}

- (void)screenSizeDidChangeWithNewTopLineAt:(int)newTop {
    if ([(PTYScroller*)([_view.scrollview verticalScroller]) userScroll] && newTop >= 0) {
        const VT100GridRange range = VT100GridRangeMake(newTop,
                                                        _textview.rangeOfVisibleLines.length);
        [_textview scrollLineNumberRangeIntoView:range];
    } else {
        [_textview scrollEnd];
    }

    [_textview updateNoteViewFrames];
    [_textview updatePortholeFrames];
    [self.variablesScope setValuesFromDictionary:@{ iTermVariableKeySessionColumns: @(_screen.width),
                                                    iTermVariableKeySessionRows: @(_screen.height) }];
    [_textview setBadgeLabel:[self badgeLabel]];
}

- (void)screenDidReset {
    _cursorGuideSettingHasChanged = NO;
    _textview.highlightCursorLine = [iTermProfilePreferences boolForColorKey:KEY_USE_CURSOR_GUIDE
                                                                        dark:_screen.colorMap.darkMode
                                                                     profile:_profile];
    self.cursorTypeOverride = nil;
    [_textview requestDelegateRedraw];
    [self restoreColorsFromProfile];
    _screen.trackCursorLineMovement = NO;
}

- (void)restoreColorsFromProfile {
    NSMutableDictionary<NSString *, id> *change = [NSMutableDictionary dictionary];
    for (NSString *baseKey in [[_screen.colorMap colormapKeyToProfileKeyDictionary] allValues]) {
        for (NSString *suffix in @[ @"", COLORS_DARK_MODE_SUFFIX, COLORS_LIGHT_MODE_SUFFIX ]) {
            NSString *key = [baseKey stringByAppendingString:suffix];
            if (![_profileOverrides contains:key]) {
                continue;
            }
            id profileValue = self.originalProfile[key] ?: [NSNull null];
            change[key] = profileValue;
        }
    }
    if (change.count == 0) {
        return;
    }
    [self setSessionSpecificProfileValues:change];
}

// If plainText is false then it's a control code.
- (void)screenDidAppendStringToCurrentLine:(NSString * _Nonnull)string
                               isPlainText:(BOOL)plainText
                                foreground:(screen_char_t)fg
                                background:(screen_char_t)bg
                                  atPrompt:(BOOL)atPrompt {
    if (plainText && _swiftState.logging.enabled) {
        [_swiftState.logging logCooked:[string dataUsingEncoding:_screen.terminalEncoding]
                            foreground:fg
                            background:bg
                              atPrompt:atPrompt];
    }
}

- (void)screenDidAppendAsciiDataToCurrentLine:(NSData *)asciiData
                                   foreground:(screen_char_t)fg
                                   background:(screen_char_t)bg
                                     atPrompt:(BOOL)atPrompt {
    [_swiftState.logging logCooked:asciiData foreground:fg background:bg atPrompt:atPrompt];
}

- (void)screenDidBecomeAutoComposerEligible {
    _promptStateAllowsAutoComposer = YES;
}

- (void)screenRevealComposerWithPrompt:(NSArray<ScreenCharArray *> *)prompt {
    _promptStateAllowsAutoComposer = YES;
    if ([iTermPreferences boolForKey:kPreferenceAutoComposer]) {
        if (_initializationFinished) {
            if (![self haveAutoComposer]) {
                [_composerManager reset];
                [self revealAutoComposerWithPrompt:prompt];
            }
        } else {
            _desiredComposerPrompt = [prompt copy];
        }
    }
}

- (void)screenDismissComposer {
    _promptStateAllowsAutoComposer = NO;
    if (_initializationFinished) {
        [self.composerManager dismissAnimated:NO];
    } else {
        _desiredComposerPrompt = nil;
    }
    [_textview requestDelegateRedraw];
}

- (void)screenAppendStringToComposer:(NSString *)string {
    if (self.haveAutoComposer) {
        DLog(@"Append to composer: %@", string);
        [_composerManager insertText:string];
        _composerManager.haveShellProvidedText = YES;
    }
}

- (void)screenSetCursorType:(ITermCursorType)newType {
    [self applyTerminalCursorType:newType];
}

- (void)screenSetCursorBlinking:(BOOL)blink {
    [self applyTerminalCursorBlink:blink];
}

- (BOOL)screenCursorIsBlinking {
    return self.textview.blinkingCursor;
}

- (void)screenResetCursorTypeAndBlink {
    [self resetTerminalCursor];
}

- (void)screenGetCursorType:(ITermCursorType *)cursorTypeOut
                   blinking:(BOOL *)blinking {
    *cursorTypeOut = self.cursorType;
    *blinking = self.textview.blinkingCursor;
}

- (PTYSessionResizePermission)screenShouldInitiateWindowResize {
    return [self terminalResizePermissionWhenFocused:_swiftState.focusAndGraphicCoordinator.focused];
}

- (void)screenResizeToWidth:(int)width height:(int)height {
    [_delegate sessionInitiatedResize:self width:width height:height];
}

- (void)screenSetSize:(VT100GridSize)proposedSize {
    // VT100 supplies CSI 8 t’s row parameter first.
    [self requestTerminalRows:proposedSize.width columns:proposedSize.height];
}

- (void)reallySetCellSize:(VT100GridSize)proposedSize {
    [self applyTerminalRows:proposedSize.width columns:proposedSize.height];
}

- (void)revealProfileSettingWithKey:(NSString *)key {
    PreferencePanel *panel;
    NSString *guid;
    if (self.isDivorced && ([_profileOverrides contains:KEY_STATUS_BAR_LAYOUT] ||
                            [_profileOverrides contains:KEY_SHOW_STATUS_BAR])) {
        panel = [PreferencePanel sessionsInstance];
        guid = _profile[KEY_GUID];
    } else {
        panel = [PreferencePanel sharedInstance];
        guid = self.originalProfile[KEY_GUID];
    }
    [panel openToProfileWithGuid:guid key:key];
    [panel.window makeKeyAndOrderFront:nil];
}

- (void)screenSetPointSize:(NSSize)proposedSize {
    [self requestTerminalPointSize:proposedSize];
}

- (void)screenPrintStringIfAllowed:(NSString *)string
                        completion:(void (^)(void))completion {
    [_printer printText:string completion:completion];
}

- (void)screenSetWindowTitle:(NSString *)title {
    [self applyTerminalWindowTitle:title];
}

- (NSString *)screenWindowTitle {
    return [self windowTitle];
}

- (NSString *)screenIconTitle {
    return self.terminalIconTitle;
}

- (void)setUntrustedIconName:(NSString *)theName {
    [self setIconName:[TerminalSessionTitles literal:theName]];
    [self deferEnablingSessionNameTitleComponent];
}

- (void)screenSetIconName:(NSString *)theName {
    [self setUntrustedIconName:theName];
}

- (void)screenSetSubtitle:(NSString *)subtitle {
    [self applyTerminalSubtitle:subtitle];
}

- (BOOL)screenWindowIsFullscreen {
    return [[_delegate parentWindow] anyFullScreen];
}

- (void)screenMoveWindowTopLeftPointTo:(NSPoint)point {
    [self moveTerminalWindowTo:point];
}

- (NSRect)screenWindowScreenFrame {
    return [[[_delegate parentWindow] windowScreen] visibleFrame];
}

// If flag is set, miniaturize; otherwise, deminiaturize.
- (void)screenMiniaturizeWindow:(BOOL)flag {
    if (flag) {
        [[_delegate parentWindow] windowPerformMiniaturize:nil];
    } else {
        [[_delegate parentWindow] windowDeminiaturize:nil];
    }
}

// If flag is set, bring to front; if not, move to back.
- (void)screenRaise:(BOOL)flag {
    if (flag) {
        [[_delegate parentWindow] windowOrderFront:nil];
    } else {
        [[_delegate parentWindow] windowOrderBack:nil];
    }
}

// Sets current session proxy icon.
- (void)screenSetPreferredProxyIcon:(NSString *)value {
    NSURL *url = nil;
    if (value) {
        url = [NSURL URLWithString:value];
    }
    self.preferredProxyIcon = url;
    [_delegate sessionProxyIconDidChange:self];
}

- (BOOL)screenWindowIsMiniaturized {
    return [[_delegate parentWindow] windowIsMiniaturized];
}

- (void)screenSendReportData:(NSData *)data {
    if (_shell == nil) {
        return;
    }
    if (self.tmuxMode == TMUX_GATEWAY) {
        // Prevent joining threads when writing the tmux message. Also, this doesn't make sense to do.
        return;
    }
    [self writeLatin1EncodedData:data broadcastAllowed:NO reporting:YES];
}

- (void)screenDidSendAllPendingReports {
    [_swiftState.inputQueueCoordinator flushDataQueueIfReady];
}

- (void)screenSendTmuxOSC4Report:(NSData *)report {
    if (!_tmuxController.shouldHandleOSC4Queries) {
        DLog(@"Not handling osc 4 queries");
        return;  // tmux < 3.6, tmux handles it
    }
    if (!_tmuxController.isResponsibleForOSCQueries) {
        DLog(@"Not responsible for OSC queries");
        return;  // Another client will respond
    }
    DLog(@"Sending OSC 4 report");
    [self writeLatin1EncodedData:report broadcastAllowed:NO reporting:YES];
}

- (NSRect)screenWindowFrame {
    return [[_delegate parentWindow] windowFrame];
}

- (NSSize)screenSize {
    return [[[[[_delegate parentWindow] currentSession] view] scrollview] documentVisibleRect].size;
}

- (void)screenPushCurrentTitleForWindow:(BOOL)flag {
    [self pushTerminalTitleForWindow:flag];
}

- (void)screenPopCurrentTitleForWindow:(BOOL)flag completion:(void (^)(void))completion {
    [self popTerminalTitleForWindow:flag completion:completion];
}

- (NSString *)screenName {
    return [self name];
}

- (int)screenNumber {
    return [_delegate tabNumber];
}

- (int)screenWindowIndex {
    return [[iTermController sharedInstance] indexOfTerminal:(PseudoTerminal *)[_delegate realParentWindow]];
}

- (int)screenTabIndex {
    return [_delegate number];
}

- (int)screenViewIndex {
    return [[self view] viewId];
}

- (void)screenStartTmuxModeWithDCSIdentifier:(NSString *)dcsID {
    [self startTmuxMode:dcsID];
}

- (void)screenHandleTmuxInput:(VT100Token *)token {
    [_swiftState.tmuxState.gateway executeToken:token];
}

- (BOOL)screenShouldTreatAmbiguousCharsAsDoubleWidth {
    return [self treatAmbiguousWidthAsDoubleWidth];
}

- (void)screenPrintVisibleAreaIfAllowed {
    [_printer printVisibleArea];
}

- (BOOL)screenShouldSendContentsChangedNotification {
    return [self wantsContentChangedNotification];
}

- (void)screenRemoveSelection {
    [_textview deselect];
}

- (void)screenDidClearFromAbsoluteLineToEnd:(long long)absY {
    VT100GridAbsCoordRange (^converter)(id<IntervalTreeImmutableObject>) = ^VT100GridAbsCoordRange(id<IntervalTreeImmutableObject> obj) {
        const VT100GridCoordRange range = [self.screen coordRangeForInterval:obj.entry.interval];
        return VT100GridAbsCoordRangeFromCoordRange(range, self.screen.totalScrollbackOverflow);
    };
    // Post against the main-thread RC pool guid (VT100ScreenState), not the
    // PTYSession guid. The mutation-thread pool's own post happens inside
    // VT100ScreenMutableState.m and uses its uniqueIdentifier.
    [iTermRCClearToEndNotification postWithGuid:self.screen.immutableState.mainThreadPoolGuid
                                           absY:absY
                              intervalConverter:converter];
}

- (void)screenMoveSelectionUpBy:(int)n
                       inRegion:(VT100GridRect)region {
    [_textview moveSelectionUpBy:n inRegion:region];
}

- (iTermSelection *)screenSelection {
    return _textview.selection;
}

- (NSSize)screenCellSize {
    return NSMakeSize([_textview charWidth], [_textview lineHeight]);
}

- (void)screenDidClearScrollbackBuffer {
    [_delegate sessionDidClearScrollbackBuffer:self];
}

- (void)screenClearHighlights {
    [_textview clearHighlights:NO];
}

- (void)screenMouseModeDidChange {
    [_textview updateCursor:nil];
    [self.view updateTrackingAreas];
    [self.variablesScope setValue:@(_screen.terminalMouseMode)
                 forVariableNamed:iTermVariableKeySessionMouseReportingMode];
}

- (void)screenFlashImage:(NSString *)identifier {
    [_textview beginFlash:identifier];
}

- (void)screenGetWorkingDirectoryWithCompletion:(void (^)(NSString *))completion {
    DLog(@"screenGetWorkingDirectoryWithCompletion");
    [_directoryTracker addOneTimeCompletion:completion];
    [_directoryTracker poll];
}

- (void)screenSetCursorVisible:(BOOL)visible {
    [_textview setCursorVisible:visible];
}

- (void)screenCursorDidMoveToLine:(int)line {
    if (_textview.cursorVisible) {
        [_textview setNeedsDisplayOnLine:line];
    }
}

- (void)screenSetHighlightCursorLine:(BOOL)highlight {
    [self internalSetHighlightCursorLine:highlight];
}

- (void)setHighlightCursorLine:(BOOL)highlight {
    [self internalSetHighlightCursorLine:highlight];
    _screen.trackCursorLineMovement = highlight;
}

- (void)internalSetHighlightCursorLine:(BOOL)highlight {
    _cursorGuideSettingHasChanged = YES;
    _textview.highlightCursorLine = highlight;
    [_textview requestDelegateRedraw];
}

- (BOOL)highlightCursorLine {
    return _textview.highlightCursorLine;
}

- (BOOL)screenHasView {
    return _textview != nil;
}

- (void)revealIfTabSelected {
    if (![self.delegate sessionIsInSelectedTab:self]) {
        return;
    }
    [_delegate setActiveSession:self];
    [[iTermPaneFocusFollowsMouse shared] freeze];
}

- (void)revealAsPeerWithoutActivatingWindow {
    [self activatePeerForSilentReveal];
}

- (void)reveal {
    [self revealTerminalWindowAndPane:^{
        [self orderWindowForSessionReveal];
    }];
}

- (void)orderWindowForSessionReveal {
    NSWindowController<iTermWindowController> *terminal = [_delegate realParentWindow];
    iTermController *controller = [iTermController sharedInstance];
    BOOL okToActivateApp = YES;
    const BOOL isHotKey = [terminal isHotKeyWindow];
    if (isHotKey) {
        DLog(@"Showing hotkey window");
        iTermProfileHotKey *hotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:(PseudoTerminal *)terminal];
        [[iTermHotKeyController sharedInstance] showWindowForProfileHotKey:hotKey url:nil];
        okToActivateApp = (hotKey.hotkeyWindowType != iTermHotkeyWindowTypeFloatingPanel);
    } else if (terminal) {
        DLog(@"Making window current");
        [controller setCurrentTerminal:(PseudoTerminal *)terminal];
        DLog(@"Making window key and ordering front");
        [[terminal window] makeKeyAndOrderFront:self];
    } else {
        // Still no window (e.g. an unfulfilled peer spawn was
        // activated, so the swap is deferred). Don't pass nil to
        // setCurrentTerminal: — that clobbers the front-terminal state.
        DLog(@"No window to focus for %@", self);
    }
    if (okToActivateApp) {
        DLog(@"Activate the app");
        [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
    }

}

- (void)revealSelection:(iTermSelection *)selection {
    [_textview setSelection:selection];
    [_textview scrollToSelection];
}

- (void)makeActive {
    [self.delegate sessionActivate:self];
}

- (void)screenDidAddMark:(id<iTermMark>)newMark alert:(BOOL)alert completion:(void (^)(void))completion {
    [self updateNavigationPositionForMark:newMark];
    NSString *command = [_swiftState.inputQueueCoordinator dequeueNextCommand];
    if (command) {
        [self sendCommand:command];
    }
    __weak __typeof(self) weakSelf = self;
    [self deliverMarkAlert:newMark
                 requested:alert
                 suspended:_swiftState.alertCoordinator.temporarilySuspendOffscreenMarkAlerts
                     rearm:^{
        [weakSelf enableOffscreenMarkAlertsIfNeeded];
    } completion:completion];
}

- (void)screenPromptDidStartAtLine:(int)line {
    [_shellCommands promptStarted];
    // Dispatch because we are in a side-effect and it wouldn't be safe to call clearTabStatus,
    // which can have big consequences (like terminating sessions if we're in CC integration mode).
    dispatch_async(dispatch_get_main_queue(), ^{
        [self clearTabStatus];
    });
    [_pasteHelper unblock];
}

- (void)screenPromptOfNonInitialKindDidStart:(VT100PromptKind)kind {
    // The user just produced a PS2/right/continuation prompt while typing a
    // command. The only side effect we want is unblocking Advanced Paste's
    // "Wait for shell prompt" loop so it can advance past this line (issue 5749).
    // No tab-status clearing, no prompt subscription notifications, no mark.
    [_pasteHelper unblock];
}

- (void)screenPromptDidEndWithMark:(id<VT100ScreenMarkReading>)mark {
    [_shellCommands promptEnded];
    if (_eventTriggerEvaluator.hasPromptDetectedTrigger) {
        [_eventTriggerEvaluator promptDetected];
    }
    _composerManager.haveShellProvidedText = NO;
    [_swiftState.logging logPrompt:mark];
    __weak __typeof(self) weakSelf = self;
    // Can't just do it here because it may trigger a resize and this runs as a side-effect.
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateAutoComposerFrame];
    });
}

- (void)updateAutoComposerFrame {
    if (_composerManager.dropDownComposerViewIsVisible && _composerManager.isAutoComposer) {
        [_composerManager updateFrame];
    }
}

// Save the current scroll position
- (void)screenSaveScrollPosition {
    [self saveScrollPositionWithName:nil];
}

- (void)removeNamedMark:(id<iTermGenericNamedMarkReading>)genericMark {
    if ([[NSObject castFrom:genericMark] conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
        id<VT100ScreenMarkReading> mark = (id)genericMark;
        [_screen removeNamedMark:mark];
    }
}

- (NSArray<id<iTermGenericNamedMarkReading>> *)namedMarks {
    return _screen.namedMarks;
}

- (void)screenStealFocus {
    [self requestTerminalFocus];
}

- (void)screenSetProfileToProfileNamed:(NSString *)value {
    if (![self.naggingController terminalCanChangeProfile]) {
        return;
    }
    Profile *newProfile;
    if ([value length]) {
        newProfile = [[ProfileModel sharedInstance] bookmarkWithName:value];
    } else {
        newProfile = [[ProfileModel sharedInstance] defaultBookmark];
    }
    if (newProfile) {
        [self setProfile:newProfile preservingName:YES];
    }
}

- (void)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preservingName {
    [self setProfile:newProfile preservingName:preservingName adjustWindow:YES];
}

- (void)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preserveName
      adjustWindow:(BOOL)adjustWindow {
    DLog(@"Set profile to\n%@", newProfile);
    // Force triggers to be checked. We may be switching to a profile without triggers
    // and we don't want them to run on the lines of text above _triggerLine later on
    // when switching to a profile that does have triggers. See issue 7832.
    [self syncCheckingTriggers:VT100ScreenTriggerCheckTypeFullLines];

    [_profileOverrides selectProfile:newProfile
                         forSession:self
                     preservingName:preserveName
                       adjustWindow:adjustWindow];
    if (preserveName) {
        [self.variablesScope setValuesFromDictionary:@{ iTermVariableKeySessionProfileName: newProfile[KEY_NAME] ?: [NSNull null] }];
        return;
    }
    [self profileDidChangeToProfileWithName:newProfile[KEY_NAME]];
    DLog(@"Done setting profile of %@", self);
}

- (void)screenSetPasteboard:(NSString *)value {
    [_terminalClipboard beginTerminalCopy:value];
}

- (void)screenDidAddNote:(id<PTYAnnotationReading>)note
                   focus:(BOOL)focus
                 visible:(BOOL)visible {
    [_textview addViewForNote:note focus:focus visible:visible];
    [self.delegate sessionUpdateMetalAllowed];
}

- (void)screenDidAddPorthole:(id<Porthole>)porthole {
    [_textview addPorthole:porthole];
}

// Stop pasting (despite the name)
- (void)screenCopyBufferToPasteboard {
    [_terminalClipboard finish];
}

- (void)screenAppendDataToPasteboard:(NSData *)data {
    [_terminalClipboard appendData:data];
}

- (BOOL)screenWillReceiveFileNamed:(NSString *)filename ofSize:(NSInteger)size preconfirmed:(BOOL)preconfirmed {
    // Choosing a destination may run the event loop and replace the task.
    PTYSessionInputQueueCoordinator *queue = _swiftState.inputQueueCoordinator;
    const NSInteger generation = queue.generation;
    [self screenFileReceiptEndedUnexpectedly];
    TerminalFileDownload *download = [[TerminalFileDownload alloc] initWithName:filename size:size window:_view.window];
    if (![queue acceptsInputForGeneration:generation] || self.download) {
        return NO;
    }
    self.download = download;
    download.preconfirmed = preconfirmed;
    [download download];
    return [queue acceptsInputForGeneration:generation];
}

- (void)screenDidFinishReceivingFile {
    TerminalFileDownload *download = self.download;
    self.download = nil;
    [_naggingController didFinishDownload];
    [download endOfData];
}

- (void)screenDidFinishReceivingInlineFile {
    [_naggingController didFinishDownload];
}

- (void)screenDidReceiveBase64FileData:(NSString * _Nonnull)data
                               confirm:(void (^ NS_NOESCAPE)(NSString *name,
                                                             NSInteger lengthBefore,
                                                             NSInteger lengthAfter))confirm {
    TerminalFileDownload *download = self.download;
    if (!download) {
        return;
    }
    const NSInteger lengthBefore = download.length;
    if (![download appendData:data]) {
        iTermAnnouncementViewController *announcement =
        [iTermAnnouncementViewController announcementWithTitle:@"A file transfer was aborted for exceeding its declared size."
                                                         style:iTermAnnouncementViewStyleWarning
                                                   withActions:@[ ]
                                                    completion:^(int selection) {}];
        [self queueAnnouncement:announcement identifier:@"FileTransferAbortedOversize"];

        [self screenFileReceiptEndedUnexpectedly];
        return;
    }
    if (download == self.download && !download.preconfirmed &&
        download.status == kTransferrableFileStatusTransferring) {
        confirm(download.shortName, lengthBefore, download.length);
    }
}

- (void)screenFileReceiptEndedUnexpectedly {
    // An inline transfer can also have an outstanding cancellation prompt.
    TerminalFileDownload *download = self.download;
    self.download = nil;  // stop posts a synchronous notification.
    [_naggingController didFinishDownload];
    [download stop];
    [download endOfData];
}

- (void)abortFileDownload {
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        [terminal stopReceivingFile];
        mutableState.inlineImageHelper = nil;
    }];
    [self screenFileReceiptEndedUnexpectedly];
}

- (void)screenRequestUpload:(NSString *)args completion:(void (^)(void))completion {
    [_swiftState.terminalUpload request:args completion:completion];
}

- (void)setAlertOnNextMark:(BOOL)alertOnNextMark {
    _alertOnNextMark = alertOnNextMark;
    [_textview requestDelegateRedraw];
    [self sync];
}

- (void)screenRequestAttention:(VT100AttentionRequestType)request {
    [_swiftState.inputQueueCoordinator screenRequestAttention:request];
}

- (void)screenDidTryToUseDECRQCRA {
    NSString *const userDefaultsKey = @"NoSyncDisableDECRQCRA";
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    NSNumber *obj = [NSNumber castFrom:[ud objectForKey:userDefaultsKey]];
    if (obj) {
        return;
    }

    iTermAnnouncementViewController *announcement =
    [iTermAnnouncementViewController announcementWithTitle:@"An app tried to read screen contents with DECRQCRA. Enable this feature?"
                                                     style:iTermAnnouncementViewStyleQuestion
                                               withActions:@[ @"Yes", @"No" ]
                                                completion:^(int selection) {
        switch (selection) {
            case -2:  // Dismiss programmatically
                break;

            case -1: // Closed
                break;

            case 0: // Enable
                [iTermAdvancedSettingsModel setNoSyncDisableDECRQCRA:NO];
                break;

            case 1: // Disable
                [iTermAdvancedSettingsModel setNoSyncDisableDECRQCRA:YES];
                break;
        }
    }];
    [self queueAnnouncement:announcement identifier:userDefaultsKey];
}

- (void)screenDisinterSession {
    [[iTermBuriedSessions sharedInstance] restoreSession:self];
}

- (void)screenSetBackgroundImageFile:(NSString *)originalFilename {
    NSString *const filename = [[originalFilename stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding] stringByTrimmingTrailingCharactersFromCharacterSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (filename.length && ![[NSFileManager defaultManager] fileExistsAtPath:filename]) {
        DLog(@"file %@ does not exist", filename);
        return;
    }
    [self.naggingController setBackgroundImageToFileWithName:filename];
}

- (void)screenSetProfileProperties:(NSDictionary *)dict {
    DLog(@"begin with dict %@", dict);
    __block BOOL ok = YES;
    [dict enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
        if (![iTermProfilePreferences valueIsLegal:value forKey:key]) {
            DLog(@"Value %@ not legal for %@", value, key);
            ok = NO;
            *stop = YES;
        }
    }];
    if (!ok) {
        return;
    }
    [self.naggingController offerToSetProfileProperties:dict];
}

- (void)screenSetBadgeFormat:(NSString *)base64Format {
    NSString *theFormat = [base64Format stringByBase64DecodingStringWithEncoding:self.encoding];
    iTermParsedExpression *parsedExpression = [iTermExpressionParser parsedExpressionWithInterpolatedString:theFormat scope:self.variablesScope];
    if ([parsedExpression containsAnyFunctionCall]) {
        XLog(@"Rejected control-sequence provided badge format containing function calls: %@", theFormat);
        [self showSimpleWarningAnnouncment:@"The application attempted to set the badge to a value that would invoke a function call. For security reasons, this is not allowed and the badge was not updated."
                                identifier:@"UnsaveBadgeFormatRejected"];
        return;
    }
    if (theFormat) {
        [self setSessionSpecificProfileValues:@{ KEY_BADGE_FORMAT: theFormat }];
        _textview.badgeLabel = [self badgeLabel];
    } else {
        XLog(@"Badge is not properly base64 encoded: %@", base64Format);
    }
}

- (void)screenSetUserVar:(NSString *)kvpString {
    iTermUserVariableAssignment *assignment = [[iTermUserVariableAssignment alloc] initWithPayload:kvpString];
    if (!assignment) {
        return;
    }
    [self.variablesScope setValue:assignment.value
                 forVariableNamed:assignment.name];
    if (self.isTmuxClient) {
        [self.tmuxController setUserVariableWithKey:assignment.name
                                              value:assignment.value
                                               pane:self.tmuxPane];
    }
}

- (void)setVariableNamed:(NSString *)name toValue:(id)newValue {
    [self.variablesScope setValue:newValue forVariableNamed:name];
}

- (void)injectData:(NSData *)data {
    [self.screen injectData:data];
}

- (NSDictionary<NSNumber *, id> *)screenResetColorWithColorMapKey:(int)key
                                                       profileKey:(NSString *)profileKey
                                                             dark:(BOOL)dark {
    if ([_colorOverrides resetColorWithProfileKey:profileKey]) {
        return @{};
    }
    return [self resetColorWithKey:key fromProfile:self.originalProfile profileKey:profileKey dark:dark];
}

- (BOOL)screenSetColor:(NSColor *)color profileKey:(NSString *)profileKey {
    return [_colorOverrides setColor:color profileKey:profileKey];
}

- (void)screenSelectColorPresetNamed:(NSString *)name {
    if (![iTermColorPresets presetWithName:name]) {
        return;
    }
    [_colorOverrides applyPresetWithBaseKeys:[ProfileModel colorKeysWithModes:NO] apply:^{
        [self setColorsFromPresetNamed:name];
    }];
}

- (void)screenSetCurrentTabColor:(NSColor *)color {
    [_colorOverrides setTabColor:color fromEscapeSequence:YES];
    [[_delegate parentWindow] updateTabColors];
}

- (NSColor *)tabColor {
    return [self tabColorInProfile:_profile];
}

- (void)setTabColor:(NSColor *)color {
    [_colorOverrides setTabColor:color fromEscapeSequence:NO];
}

- (void)screenSetTabColorRedComponentTo:(CGFloat)color {
    NSColor *curColor = [self tabColor] ?: [NSColor it_colorInDefaultColorSpaceWithRed:0 green:0 blue:0 alpha:0];
    [self screenSetCurrentTabColor:[curColor it_colorWithRed:color
                                          green:curColor.greenComponent
                                           blue:curColor.blueComponent
                                          alpha:1]];
}

- (void)screenSetTabColorGreenComponentTo:(CGFloat)color {
    NSColor *curColor = [self tabColor] ?: [NSColor it_colorInDefaultColorSpaceWithRed:0 green:0 blue:0 alpha:0];
    [self screenSetCurrentTabColor:[curColor it_colorWithRed:curColor.redComponent
                                          green:color
                                           blue:curColor.blueComponent
                                          alpha:1]];
}

- (void)screenSetTabColorBlueComponentTo:(CGFloat)color {
    NSColor *curColor = [self tabColor] ?: [NSColor it_colorInDefaultColorSpaceWithRed:0 green:0 blue:0 alpha:0];
    [self screenSetCurrentTabColor:[curColor it_colorWithRed:curColor.redComponent
                                          green:curColor.greenComponent
                                           blue:color
                                          alpha:1]];
}

- (void)screenCurrentHostDidChange:(id<VT100RemoteHostReading>)host
                               pwd:(NSString *)workingDirectory
                 viaSSHIntegration:(BOOL)viaSSHIntegration {
    [_hostCoordinator hostDidChange:host directory:workingDirectory viaSSHIntegration:viaSSHIntegration];
}

- (iTermQuickLookController *)quickLookController {
    return _textview.quickLookController;
}

- (void)showSimpleWarningAnnouncment:(NSString *)message
                          identifier:(NSString *)identifier {
    iTermAnnouncementViewController *announcement =
    [iTermAnnouncementViewController announcementWithTitle:message
                                                     style:iTermAnnouncementViewStyleWarning
                                               withActions:@[ @"OK" ]
                                                completion:^(int selection) {}];
    [self queueAnnouncement:announcement identifier:identifier];
}

- (void)offerToTurnOffFocusReportingRespectingSavedPreference:(VT100Terminal *)terminal {
    [_reportRecovery disableOrOffer:PTYSessionReportKindFocus inTerminal:terminal];
}

- (void)maybeOfferToResetKeyReportingModeWithFlags:(VT100TerminalKeyReportingFlags)keyReportingFlags {
    // Don't offer if the profile has CSI u mode enabled
    if ([iTermProfilePreferences boolForKey:KEY_USE_LIBTICKIT_PROTOCOL inProfile:self.profile]) {
        return;
    }
    if (![_shellCommands.keyReportingDetector commandDidEndWithKeyReportingFlags:keyReportingFlags]) {
        return;
    }
    // Ask nagging controller - it handles user defaults and showing the nag
    if ([self.naggingController shouldResetKeyReportingMode]) {
        [_swiftState.naggingCoordinator naggingControllerResetKeyReportingMode];
    }
}

- (void)screenCurrentDirectoryDidChangeTo:(NSString *)newPath
                               remoteHost:(id<VT100RemoteHostReading> _Nullable)remoteHost {
    [_hostCoordinator directoryDidChange:newPath remoteHost:remoteHost];
}

- (void)screenPollLocalDirectoryOnly {
    DLog(@"screenPollLocalDirectoryOnly");
    [_directoryTracker pollLocalDirectoryOnly];
}

- (void)screenDidReceiveCustomEscapeSequenceWithParameters:(NSDictionary<NSString *, NSString *> *)parameters
                                                   payload:(NSString *)payload {
    if (_eventTriggerEvaluator.hasCustomEscapeSequenceTrigger) {
        NSString *identifier = parameters[@"id"] ?: @"";
        iTermEventCustomEscapeSequenceInfo *info = [[iTermEventCustomEscapeSequenceInfo alloc] initWithIdentifier:identifier
                                                                                                          payload:payload ?: @""];
        [_eventTriggerEvaluator customEscapeSequenceWithInfo:info];
    }
}

- (iTermNaggingController *)naggingController {
    if (!_naggingController) {
        _naggingController = [[iTermNaggingController alloc] init];
        _naggingController.delegate = _swiftState.naggingCoordinator;
    }
    return _naggingController;
}

- (void)screenReportVariableNamed:(NSString *)name {
    NSString *value = nil;
    if ([self.naggingController permissionToReportVariableNamed:name]) {
        value = [self stringValueOfVariable:name];
    }
    NSData *data = [_screen.terminalOutput reportVariableNamed:name
                                                         value:value];
    [self screenSendReportData:data];
}

- (void)screenReportIconTitle {
    [self reportTerminalTitleForIcon:YES];
}

- (void)screenReportWindowTitle {
    [self reportTerminalTitleForIcon:NO];
}

- (void)screenReportCapabilities {
    if (self.isTmuxClient) {
        return;
    }
    NSData *data = [_screen.terminalOutput reportCapabilities:[self capabilities]];
    [self screenSendReportData:data];
}

- (VT100Capabilities)capabilities {
    const BOOL clipboardAccessAllowed = [iTermPreferences boolForKey:kPreferenceKeyAllowClipboardAccessFromTerminal];
    return VT100OutputMakeCapabilities(YES,                                // compatibility24Bit
                                YES,                                // full24Bit
                                clipboardAccessAllowed,             // clipboardWritable
                                YES,                                // decslrm
                                YES,                                // mouse
                                YES,                                // DECSCUSR14
                                YES,                                // DECSCUSR56
                                YES,                                // DECSCUSR0
                                YES,                                // unicode
                                _treatAmbiguousWidthAsDoubleWidth,  // ambiguousWide
                                _swiftState.terminalPolicyCoordinator.unicodeVersion,  // unicodeVersion
                                YES,                                // titleStacks
                                YES,                                // titleSetting
                                YES,                                // bracketedPaste
                                YES,                                // focusReporting
                                YES,                                // strikethrough
                                NO,                                 // overline
                                YES,                                // sync
                                YES,                                // hyperlinks
                                YES,                                // notifications
                                YES,                                // sixel
                                YES,                                // file
                                YES                                 // progress indicator
                                       );
}

- (VT100GridRange)screenRangeOfVisibleLines {
    return [_textview rangeOfVisibleLines];
}

- (void)screenSetPointerShape:(NSString *)pointerShape {
    [self applyTerminalPointerShape:pointerShape];
}

- (void)screenFoldRange:(NSRange)range {
    if (_screen.terminalSoftAlternateScreenMode) {
        DLog(@"Declining to fold in alternate screen mode");
        return;
    }
    [_screen foldAbsLineRange:range];
}

- (void)screenDidShiftLinesAtAbsLine:(long long)absLine
                                  by:(long long)delta
                                mark:(id<iTermWidthSavingMark>)mark
                              reason:(iTermLinesShiftedReason)reason
                       replacedRange:(NSRange)replacedRange
                           converter:(VT100GridCoord (^)(VT100GridCoord))converter {
    NSMutableDictionary *userInfo = [@{
        iTermLinesShiftedNotification.absLineKey: @(absLine),
        iTermLinesShiftedNotification.deltaKey: @(delta),
        iTermLinesShiftedNotification.reasonKey: @(reason),
        iTermLinesShiftedNotification.replacedRangeKey: [NSValue valueWithRange:replacedRange],
        iTermLinesShiftedNotification.converterKey: converter
    } mutableCopy];
    if (mark) {
        userInfo[iTermLinesShiftedNotification.markKey] = mark;
    }
    // Post against the main-thread RC pool guid (VT100ScreenState). The
    // mutation-thread pool has its own linesShifted post site in
    // VT100ScreenMutableState.m that uses uniqueIdentifier. Matches the
    // other three main-thread RC posts in this file (clearToEnd, resize,
    // dealloc) — never fall back to self.guid, since no observer is
    // registered against it after the two-pool refactor.
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermLinesShiftedNotification.name
                                                        object:self.screen.immutableState.mainThreadPoolGuid
                                                      userInfo:userInfo];
}

- (void)screenStatPath:(NSString *)path
                 queue:(dispatch_queue_t)queue
            completion:(void (^)(int32_t, const struct stat *))completion {
    if (!_conductor) {
        completion(1, nil);
    } else {
        [_conductor stat:path queue:queue completion:completion];
    }
}

#pragma mark - FinalTerm

- (NSString *)currentCommand {
    return self.haveAutoComposer ? _composerManager.contents : _commandSelection.currentCommand;
}

- (NSString *)currentCommandUpToCursor {
    return _commandSelection.currentCommandUpToCursor;
}

- (NSArray<NSString *> *)commands {
    return _shellCommands.history;
}

- (void)screenDidExecuteCommand:(NSString *)command
                        absRange:(VT100GridAbsCoordRange)absRange
                          onHost:(id<VT100RemoteHostReading>)host
                     inDirectory:(NSString *)directory
                            mark:(id<VT100ScreenMarkReading>)mark
               keyReportingFlags:(VT100TerminalKeyReportingFlags)keyReportingFlags
                          paused:(BOOL)paused {
    __weak __typeof(self) weakSelf = self;
    [_shellCommands didExecuteCommand:command mark:mark range:absRange flags:keyReportingFlags paused:paused resetComposer:^{
        PTYSession *session = weakSelf;
        if (session) {
            [session->_composerManager reset];
        }
    }];
}

- (void)screenCommandDidAbortOnLine:(int)line
                        outputRange:(VT100GridCoordRange)outputRange
                            command:(NSString *)command
                               mark:(id<VT100ScreenMarkReading>)mark {
    [_shellCommands didAbortOnLine:line outputRange:outputRange command:command mark:mark];
}

- (void)screenCommandDidExitWithCode:(int)code
                   keyReportingFlags:(VT100TerminalKeyReportingFlags)keyReportingFlags
                                mark:(id<VT100ScreenMarkReading>)maybeMark {
    [self maybeOfferToResetKeyReportingModeWithFlags:keyReportingFlags];
    [_shellCommands didExitWithCode:code mark:maybeMark];
}

- (iTermTerminalContentSnapshot *)contentSnapshot {
    return [_screen snapshotDataSource];
}

- (void)updateConfigurationFields {
    BOOL dirty = [_config updateSessionWithGuid:_guid
                                 unicodeVersion:_swiftState.terminalPolicyCoordinator.unicodeVersion
                                    doubleWidth:self.treatAmbiguousWidthAsDoubleWidth
                                           tmux:self.isTmuxClient
                                        logging:_swiftState.logging.enabled
                                          alert:[self shouldAlert]
                                     publishing:_swiftState.contentPublisher.hasSubscribers];
    dirty |= [self updateTerminalWindowConfiguration:_config];
    dirty |= [_config updatePermissionsWithPrinting:[_printer canPrintForRequest:NO]
                                     clearScrollback:[self clearScrollbackAllowed]
                                               osc52:[self supportsOSC52]];
    dirty |= [_config updateTerminfoWithDigest:_textview.keyboardHandler.dictionaryValue ?: @{}
                                      keypress:^NSString *(unsigned short keyCode, NSEventModifierFlags flags, NSString *characters) {
        return [self stringForKeyCode:keyCode flags:flags characters:characters charactersIgnoringModifiers:characters];
    }];
    const BOOL dark = NSApp.effectiveAppearance.it_isDark;
    if (_swiftState.alertCoordinator.profileDidChange || _config.darkMode != dark) {
        [_config applyProfile:_profile ?: @{} name:[self profileName] dark:dark triggers:_eventTriggerEvaluator];
        _swiftState.alertCoordinator.profileDidChange = NO;
        dirty = YES;
    }
    const BOOL autoComposer = [iTermPreferences boolForKey:kPreferenceAutoComposer];
    NSNumber *rows = nil;
    if (autoComposer && _promptStateAllowsAutoComposer) {
        rows = @((int)MAX(1, _composerManager.desiredHeight / _textview.lineHeight));
    }
    dirty |= [_config updateComposerEnabled:autoComposer desiredRows:rows];
    if (dirty) {
        _config.isDirty = YES;
    }
}

- (BOOL)shouldAlert {
    return [self shouldAlertForMarkWhenOffscreenEnabled:_swiftState.alertCoordinator.alertOnMarksInOffscreenSessions
                                            suspended:_swiftState.alertCoordinator.temporarilySuspendOffscreenMarkAlerts];
}


- (void)setSuppressAllOutput:(BOOL)suppressAllOutput {
    [_swiftState.terminalPolicyCoordinator updateSuppressAllOutput:suppressAllOutput];
}

- (void)resumeOutputIfNeeded {
    [_swiftState.terminalPolicyCoordinator resumeOutputIfNeeded];
}

- (void)screenActivateBellAudibly:(BOOL)audibleBell
                          visibly:(BOOL)flashBell
                    showIndicator:(BOOL)showBellIndicator
                            quell:(BOOL)quell {
    [_swiftState.terminalPolicyCoordinator screenActivateBellAudibly:audibleBell
                                                             visibly:flashBell
                                                       showIndicator:showBellIndicator
                                                               quell:quell];
}

- (NSString *)profileName {
    return [_swiftState.terminalPolicyCoordinator profileName];
}

// MARK: - Directory Tracking Forwarding Properties

- (NSString *)lastDirectory {
    return _directoryTracker.lastDirectory;
}

- (NSString *)lastLocalDirectory {
    return _directoryTracker.lastLocalDirectory;
}

- (BOOL)lastLocalDirectoryWasPushed {
    return _directoryTracker.lastLocalDirectoryWasPushed;
}

- (id<VT100RemoteHostReading>)lastRemoteHost {
    return _directoryTracker.lastRemoteHost;
}

- (NSArray<NSString *> *)directories {
    return _directoryTracker.directories;
}

- (NSArray<id<VT100RemoteHostReading>> *)hosts {
    return _directoryTracker.hosts;
}

- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectory:(void (^)(NSString *pwd))completion {
    [_directoryTracker asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSshIdentity:nil
                                                                                     completion:completion];
}

- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:(SSHIdentity *)newSessionSSHIdentity
                                                                       completion:(void (^)(NSString *pwd))completion {
    [_directoryTracker asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSshIdentity:newSessionSSHIdentity
                                                                                     completion:completion];
}

- (void)asyncCurrentLocalWorkingDirectory:(void (^)(NSString *pwd))completion {
    [_directoryTracker asyncCurrentLocalWorkingDirectoryWithCompletion:completion];
}

// POTENTIALLY SLOW - AVOID CALLING!
- (NSString *)currentLocalWorkingDirectory {
    return _directoryTracker.currentLocalWorkingDirectory;
}

- (void)screenLogWorkingDirectoryOnAbsoluteLine:(long long)absLine
                                     remoteHost:(id<VT100RemoteHostReading>)remoteHost
                                  withDirectory:(NSString *)directory
                                       pushType:(VT100ScreenWorkingDirectoryPushType)pushType
                                       accepted:(BOOL)accepted {
    DLog(@"screenLogWorkingDirectoryOnAbsoluteLine:%@ remoteHost:%@ withDirectory:%@ pushType:%@ accepted:%@",
         @(absLine), remoteHost, directory, @(pushType), @(accepted));
    [_directoryTracker screenLogWorkingDirectoryOnAbsoluteLine:absLine
                                                    remoteHost:remoteHost
                                                 withDirectory:directory
                                                      pushType:pushType
                                                      accepted:accepted];
}

- (BOOL)screenAllowTitleSetting {
    return [_swiftState.terminalPolicyCoordinator screenAllowTitleSetting];
}

- (void)didUpdateCurrentDirectory:(NSString *)newPath {
    _directoryTracker.shouldExpectCurrentDirUpdates = YES;
    _conductor.currentDirectory = newPath;
}

- (void)screenDidDetectShell:(NSString *)shell {
    [_swiftState.terminalPolicyCoordinator screenDidDetectShell:shell];
}

- (NSString *)bestGuessAtUserShellWithPath:(BOOL)withPath {
    return [_swiftState.terminalPolicyCoordinator bestGuessAtUserShellWithPath:withPath];
}

- (NSString *)bestGuessAtUName {
    return [_swiftState.terminalPolicyCoordinator bestGuessAtUName];
}

- (BOOL)screenShouldReduceFlicker {
    return [_swiftState.terminalPolicyCoordinator screenShouldReduceFlicker];
}

- (NSInteger)screenUnicodeVersion {
    return _swiftState.terminalPolicyCoordinator.unicodeVersion;
}

- (void)screenSetUnicodeVersion:(NSInteger)unicodeVersion {
    [_swiftState.terminalPolicyCoordinator screenSetUnicodeVersion:unicodeVersion];
}

- (NSDictionary<NSString *, NSString *> *)keyLabels {
    return _keyLabelState.labels;
}

- (int64_t)keyLabelCursorLine {
    return _screen.cursorY - 1 + _screen.numberOfScrollbackLines + _screen.totalScrollbackOverflow;
}

- (void)screenSetLabel:(NSString *)label forKey:(NSString *)keyName {
    [_keyLabelState setLabel:label forKey:keyName cursorLine:^int64_t { return [self keyLabelCursorLine]; }];
    [_delegate sessionKeyLabelsDidChange:self];
}

- (void)screenPushKeyLabels:(NSString *)value {
    if ([_keyLabelState push:value]) {
        [_delegate sessionKeyLabelsDidChange:self];
    }
}

- (void)screenPopKeyLabels:(NSString *)value {
    [_keyLabelState pop:value];
    [_delegate sessionKeyLabelsDidChange:self];
}

- (void)screenSendModifiersDidChange {
    [_swiftState.terminalPolicyCoordinator screenSendModifiersDidChange];
}

- (void)screenDidResetKeyReportingLocally {
    __weak __typeof(self) weakSelf = self;
    [_shellCommands.keyReportingDetector ignoringOurOwnWrites:^{
        [weakSelf screenKeyReportingFlagsDidChange:YES];
    }];
}

- (void)screenKeyReportingFlagsDidChange:(BOOL)wholeValueReplaced {
    [_swiftState.terminalPolicyCoordinator screenKeyReportingFlagsDidChange:wholeValueReplaced];
}

- (void)screenTerminalAttemptedPasteboardAccess {
    [self didAttemptTerminalClipboardAccess];
}

- (NSString *)stringValueOfVariable:(NSString *)name {
    return [_swiftState.terminalPolicyCoordinator stringValueOfVariable:name];
}

- (void)screenReportFocusWillChangeTo:(BOOL)reportFocus {
    [_reportRecovery dismissFocusOffer];
}

- (void)screenReportPasteBracketingWillChangeTo:(BOOL)bracket {
    [self dismissAnnouncementWithIdentifier:kTurnOffBracketedPasteOnHostChangeAnnouncementIdentifier];
}

// BE CAREFUL! If you change this you MUST change -[VT100ScreenMutableState appendLineFeed].
// When this would be idempotent then it's called via a flag change.
// When this is not idempotent it is called as a side effect, which is slower.
// -appendLineFeed contains an idempotency test that must match the implementation of this method.
- (void)screenDidReceiveLineFeedAtLineBufferGeneration:(long long)lineBufferGeneration {
    [_swiftState.contentPublisher publishNewlineWithLineBufferGeneration:lineBufferGeneration];  // Idempotent exactly when not publishing
    [_directoryTracker didReceiveLineFeed];  // Idempotent
    [_swiftState.logging logNewline];  // Idempotent when logging is disabled
}

- (void)screenSoftAlternateScreenModeDidChangeTo:(BOOL)enabled
                                showingAltScreen:(BOOL)showing {
    [_swiftState.terminalPolicyCoordinator screenSoftAlternateScreenModeDidChangeTo:enabled
                                                                   showingAltScreen:showing];
}

- (void)screenReportKeyUpDidChange:(BOOL)reportKeyUp {
    [_swiftState.terminalPolicyCoordinator screenReportKeyUpDidChange:reportKeyUp];
}

#pragma mark - Announcements

- (BOOL)hasAnnouncementWithIdentifier:(NSString *)identifier {
    return [_swiftState.announcementCoordinator hasAnnouncementWithIdentifier:identifier];
}

- (void)dismissAnnouncementWithIdentifier:(NSString *)identifier {
    [_swiftState.announcementCoordinator dismissAnnouncementWithIdentifier:identifier];
}

- (void)queueAnnouncement:(iTermAnnouncementViewController *)announcement
               identifier:(NSString *)identifier {
    [_swiftState.announcementCoordinator queueAnnouncement:announcement identifier:identifier];
}

- (void)setCompletion:(void (^)(int))completion
       inAnnouncement:(iTermAnnouncementViewController *)announcement
           identifier:(NSString *)identifier {
    [_swiftState.announcementCoordinator setCompletion:completion inAnnouncement:announcement identifier:identifier];
}

- (void)removeAnnouncementWithIdentifier:(NSString *)identifier {
    [_swiftState.announcementCoordinator removeAnnouncementWithIdentifier:identifier];
}

- (iTermAnnouncementViewController *)announcementWithIdentifier:(NSString *)identifier {
    return [_swiftState.announcementCoordinator announcementWithIdentifier:identifier];
}

- (BOOL)screenConfirmDownloadNamed:(NSString *)name canExceedSize:(NSInteger)limit {
    NSString *identifier = @"NoSyncAllowBigDownload";
    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:[NSString stringWithFormat:@"The download “%@” is larger than %@. Continue?", name, [NSString it_formatBytes:limit]]
                               actions:@[ @"Allow", @"Deny" ]
                             accessory:nil
                            identifier:identifier
                           silenceable:kiTermWarningTypePermanentlySilenceable
                               heading:@"Allow Large File Download?"
                                window:_view.window];
    return selection == kiTermWarningSelection0;
}

- (BOOL)screenConfirmDownloadAllowed:(NSString *)name
                                size:(NSInteger)size
                       displayInline:(BOOL)displayInline
                         promptIfBig:(BOOL *)promptIfBig {
    // Both confirmation dialogs run a nested event loop. An approval belongs
    // only to the task that initiated the download.
    PTYSessionInputQueueCoordinator *queue = _swiftState.inputQueueCoordinator;
    const NSInteger generation = queue.generation;
    NSString *identifier = @"NoSyncSuppressDownloadConfirmation";
    *promptIfBig = YES;
    const BOOL wasSilenced = [iTermWarning identifierIsSilenced:identifier];
    NSString *sizeDescription = size < 0 ? @"unknown size" : [NSString stringWithFormat:@"size %@", [NSString it_formatBytes:size]];
    NSString *title;
    NSString *heading;
    if (displayInline) {
        title = [NSString stringWithFormat:@"The terminal has initiated display of a file named “%@” of %@. Allow it?",
                 name, sizeDescription];
        heading = @"Allow Terminal-Initiated Display?";
    } else {
        title = [NSString stringWithFormat:@"The terminal has initiated transfer of a file named “%@” of %@. Download it?",
                 name, sizeDescription];
        heading = @"Allow Terminal-Initiated Download?";
    }
    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:title
                               actions:@[ @"Yes", @"No" ]
                             accessory:nil
                            identifier:identifier
                           silenceable:kiTermWarningTypePermanentlySilenceable
                               heading:heading
                                window:_view.window];
    const BOOL allow = selection == kiTermWarningSelection0 && [queue acceptsInputForGeneration:generation];
    DLog(@"allow=%@", @(allow));
    if (allow && wasSilenced && size > VT100ScreenBigFileDownloadThreshold) {
        *promptIfBig = NO;
        return [self screenConfirmDownloadNamed:name canExceedSize:VT100ScreenBigFileDownloadThreshold] &&
               [queue acceptsInputForGeneration:generation];
    }
    return allow;
}

- (BOOL)clearScrollbackAllowed {
    if (self.naggingController.shouldAskAboutClearingScrollbackHistory) {
        return NO;
    }
    const BOOL *boolPtr = iTermAdvancedSettingsModel.preventEscapeSequenceFromClearingHistory;
    if (!boolPtr) {
        return NO;
    }
    return !*boolPtr;
}

- (void)screenAskAboutClearingScrollback {
    if (self.naggingController.shouldAskAboutClearingScrollbackHistory) {
        [self.naggingController askAboutClearingScrollbackHistory];
    }
}

- (void)screenDidResize {
    DLog(@"screenDidResize");
    [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionDidResizeNotification
                                                        object:self];
    [self.delegate sessionDidResize:self];
}

- (void)screenDidAppendImageData:(NSData *)data {
    [_swiftState.logging logImage:data];
}

- (void)screenAppendScreenCharArray:(ScreenCharArray *)sca
                           metadata:(iTermImmutableMetadata)metadata
               lineBufferGeneration:(long long)lineBufferGeneration {
    [_swiftState.contentPublisher publishScreenCharArray:sca
                                               metadata:metadata
                                   lineBufferGeneration:lineBufferGeneration];
}

- (NSString *)screenStringForKeypressWithCode:(unsigned short)keycode
                                        flags:(NSEventModifierFlags)flags
                                   characters:(NSString *)characters
                  charactersIgnoringModifiers:(NSString *)charactersIgnoringModifiers {
    return [self stringForKeyCode:keycode flags:flags characters:characters charactersIgnoringModifiers:charactersIgnoringModifiers];
}

- (NSString *)stringForKeyCode:(unsigned short)keycode
                         flags:(NSEventModifierFlags)flags
                    characters:(NSString *)characters
   charactersIgnoringModifiers:(NSString *)charactersIgnoringModifiers {
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:NSZeroPoint
                                 modifierFlags:flags
                                     timestamp:0
                                  windowNumber:self.view.window.windowNumber
                                       context:nil
                                    characters:characters
                   charactersIgnoringModifiers:charactersIgnoringModifiers
                                     isARepeat:NO
                                       keyCode:keycode];
    return [_textview.keyboardHandler stringForEventWithoutSideEffects:event
                                                              encoding:_screen.terminalEncoding ?: NSUTF8StringEncoding];
}

- (void)screenApplicationKeypadModeDidChange:(BOOL)mode {
    self.variablesScope.applicationKeypad = mode;
}

- (void)screenRestoreColorsFromSlot:(VT100SavedColorsSlot *)slot {
    [_colorOverrides restoreColorsFromSlot:slot];
}

- (BOOL)supportsOSC52 {
    if ([iTermPreferences boolForKey:kPreferenceKeyAllowClipboardAccessFromTerminal]) {
        DLog(@"Clipboard access allowed");
        return YES;
    }
    if ([[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyAllowClipboardAccessFromTerminal] != nil) {
        DLog(@"Clipboard access explicitly denied");
        return NO;
    }
    if ([iTermAdvancedSettingsModel noSyncSuppressClipboardAccessDeniedWarning]) {
        DLog(@"Clipboard access implicitly denied and prompt disabled");
        return NO;
    }
    DLog(@"Claim to support osc52 but will actually prompt");
    return YES;
}

- (void)screenCopyStringToPasteboard:(NSString *)string {
    [self copyTerminalString:string];
}

- (void)screenReportPasteboard:(NSString *)pasteboard completion:(void (^)(void))completion {
    [_swiftState.inputModeCoordinator requestTerminalPasteboardReport:pasteboard completion:completion];
}

- (void)screenOfferToDisableTriggersInInteractiveApps:(NSString *)stats {
    [self.naggingController offerToDisableTriggersInInteractiveAppsWithStats:stats];
}

- (void)screenDidUpdateReturnCodeForMark:(id<VT100ScreenMarkReading>)mark
                              remoteHost:(id<VT100RemoteHostReading>)remoteHost {
    [self screenNeedsRedraw];
}

- (void)screenPostUserNotification:(NSString *)message rich:(BOOL)rich {
    [self postTerminalNotification:message rich:rich triggers:_eventTriggerEvaluator];
}

- (void)screenExecutorDidUpdate:(VT100ScreenTokenExecutorUpdate *)update {
    DLog(@"screenExecutorDidUpdate");
    _swiftState.activityAndCadenceCoordinator.estimatedThroughput = update.estimatedThroughput;
    DLog(@"estimated throughput: %@", @(update.estimatedThroughput));

    if (update.numberOfBytesExecutedExcludingInBandSignaling > 0) {
        DLog(@"Session %@ (%@) is processing", self, _nameController.presentationSessionTitle);
        if (![self haveResizedRecently]) {
            _lastOutputIgnoringOutputAfterResizing = [NSDate timeIntervalSinceReferenceDate];
        }
        // If you're in an interactive app in another tab it'll draw itself on
        // jiggle but we shouldn't count that as activity.
        if (self.shell.winSizeController.timeSinceLastJiggle > 0.25) {
            _newOutput = YES;
            if (_eventTriggerEvaluator.hasIdleTrigger || _eventTriggerEvaluator.hasActivityAfterIdleTrigger) {
                [_eventTriggerEvaluator outputReceived];
            }
        }

        // Make sure the screen gets redrawn soonish
        self.active = YES;

        if (self.shell.pid > 0 || [[[self variablesScope] valueForVariableName:@"jobName"] length] > 0) {
            [self.processInfoProvider setNeedsUpdate:YES];
        }
    }

    [_swiftState.activityAndCadenceCoordinator recordEstimatedThroughput:update.estimatedThroughput];
}

- (void)screenConvertAbsoluteRange:(VT100GridAbsCoordRange)range
              toTextDocumentOfType:(NSString *)type
                          filename:(NSString *)filename
                         forceWide:(BOOL)forceWide {
    [_textview renderRange:range type:type filename:filename forceWide:forceWide];
}

- (BOOL)sshProfileStateActive {
    return _sshState == iTermSSHStateProfile;
}

- (void)setSshProfileStateActive:(BOOL)active {
    _sshState = active ? iTermSSHStateProfile : iTermSSHStateNone;
}

- (iTermSSHReconnectionInfo *)popPendingSSHJump {
    if (!_pendingJumps.count) {
        return nil;
    }
    iTermSSHReconnectionInfo *jump = _pendingJumps[0];
    [_pendingJumps removeObjectAtIndex:0];
    return jump;
}

- (NSArray<iTermSSHReconnectionInfo *> *)remainingPendingSSHJumps {
    return _pendingJumps ?: @[];
}

- (void)replaceSSHConductorWith:(iTermConductor *)newConductor
           removeChannelClients:(BOOL)removeChannelClients {
    iTermConductor *previousConductor = _conductor;
    if (previousConductor != newConductor) {
        [_swiftState.terminalUpload discard];
    }
    if (previousConductor) {
        if (removeChannelClients) {
            [self removeChannelClientsForConductor:previousConductor];
        }
        previousConductor.delegate = nil;
        CFAutorelease(CFBridgingRetain(previousConductor));
    }
    _conductor = newConductor;
    _conductor.delegate = _swiftState.sshCoordinator;
    _shell.sshIntegrationActive = (_conductor != nil);
}

- (void)screenDidHookSSHConductorWithToken:(NSString *)token
                                  uniqueID:(NSString *)uniqueID
                                  boolArgs:(NSString *)boolArgs
                                   sshargs:(NSString *)sshargs
                                     dcsID:(NSString * _Nonnull)dcsID
                                savedState:(NSDictionary *)savedState {
    [_swiftState.sshCoordinator handleHookSSHConductorWithToken:token
                                                       uniqueID:uniqueID
                                                       boolArgs:boolArgs
                                                        sshargs:sshargs
                                                          dcsID:dcsID
                                                     savedState:savedState];
}

- (void)screenDidReadSSHConductorLine:(NSString *)string depth:(int)depth {
    [_swiftState.sshCoordinator handleReadSSHConductorLine:string depth:depth];
}

- (void)screenDidUnhookSSHConductor {
    [_swiftState.sshCoordinator handleUnhookSSHConductor];
}

- (void)unhookSSHConductor {
    [_swiftState.sshCoordinator unhookSSHConductor];
}

- (void)screenDidBeginSSHConductorCommandWithIdentifier:(NSString *)identifier
                                                  depth:(int)depth {
    [_swiftState.sshCoordinator handleBeginSSHConductorCommandWithIdentifier:identifier depth:depth];
}

- (void)screenDidEndSSHConductorCommandWithIdentifier:(NSString *)identifier
                                                 type:(NSString *)type
                                               status:(uint8_t)status
                                                depth:(int)depth {
    [_swiftState.sshCoordinator handleEndSSHConductorCommandWithIdentifier:identifier
                                                                      type:type
                                                                    status:status
                                                                     depth:depth];
}

- (void)screenHandleSSHSideChannelOutput:(NSString *)string
                                     pid:(int32_t)pid
                                 channel:(uint8_t)channel
                                   depth:(int)depth {
    [_swiftState.sshCoordinator handleSSHSideChannelOutput:string pid:pid channel:channel depth:depth];
}

- (void)screenDidReadRawSSHData:(NSData *)data {
    [_swiftState.sshCoordinator handleReadRawSSHData:data];
}

- (void)screenDidTerminateSSHProcess:(int)pid code:(int)code depth:(int)depth {
    [_swiftState.sshCoordinator handleTerminateSSHProcess:pid code:code depth:depth];
}

- (void)screenHandleIT2:(NSString *)string depth:(int)depth {
}

- (NSInteger)screenEndSSH:(NSString *)uniqueID {
    return [_swiftState.sshCoordinator handleEndSSH:uniqueID];
}

- (NSString *)screenSSHLocation {
    return [_swiftState.sshCoordinator sshLocation];
}

- (void)screenBeginFramerRecovery:(int)parentDepth {
    [_swiftState.sshCoordinator handleBeginFramerRecovery:parentDepth];
}

- (iTermConductorRecovery *)screenHandleFramerRecoveryString:(NSString * _Nonnull)string {
    return [_swiftState.sshCoordinator handleFramerRecoveryString:string];
}

- (void)screenDidResynchronizeSSH {
    [_swiftState.sshCoordinator handleResynchronizeSSH];
}

- (void)screenFramerRecoveryDidFinish {
    [_swiftState.sshCoordinator handleFramerRecoveryDidFinish];
}

- (void)screenEnsureDefaultMode {
    [self resetMode];
}

- (void)resetMode {
    _modeHandler.mode = iTermSessionModeDefault;
}

- (void)screenOpenURL:(NSURL *)url completion:(void (^)(void))completion {
    DLog(@"url=%@", url);
    [self.naggingController openURL:url];
    completion();
}

- (void)enclosingTabWillBeDeselected {
    DLog(@"enclosingTabWillBeDeselected %@", self);
    [_swiftState.alertCoordinator syncIfAlertingOnOffscreenMarks];
}

- (void)enclosingTabDidBecomeSelected {
    DLog(@"enclosingTabDidBecomeSelected %@", self);
    [_swiftState.alertCoordinator syncIfAlertingOnOffscreenMarks];
}

#pragma mark - iTermSessionViewDelegate

- (NSRect)sessionViewFrameForLegacyView {
    const CGFloat bottomMarginHeight = [_textview excess];
    return NSMakeRect(0,
                      bottomMarginHeight,
                      NSWidth(_textview.bounds),
                      _textview.lineHeight * _screen.height);
}

- (CGFloat)sessionViewBottomMarginHeight {
    return [_textview excess];
}
- (CGFloat)sessionViewTransparencyAlpha {
    return _textview.transparencyAlpha;
}

- (void)sessionViewMouseEntered:(NSEvent *)event {
    DLog(@"sessionViewMouseEntered");
    [_textview mouseEntered:event];
    [_textview requestDelegateRedraw];
    [_textview updateCursor:event];
}

- (void)sessionViewMouseExited:(NSEvent *)event {
    [_textview mouseExited:event];
    [_textview requestDelegateRedraw];
    [_textview updateCursor:event];
}

- (void)sessionViewMouseMoved:(NSEvent *)event {
    [_textview mouseMoved:event];
}

- (NSView *)sessionViewFocusFollowsMouseMainResponder {
    return self.mainResponder;
}

- (void)sessionViewFocusFollowsMouseActivateSession {
    [self textViewDidBecomeFirstResponder];
}

- (void)sessionViewFocusFollowsMouseStolenKeyFocusDidChange {
    [_textview requestDelegateRedraw];
}

- (void)sessionViewRightMouseDown:(NSEvent *)event {
    [_textview rightMouseDown:event];
}

- (BOOL)sessionViewShouldForwardMouseDownToSuper:(NSEvent *)event {
    return [_textview mouseDownImpl:event];
}

- (void)sessionViewDimmingAmountDidChange:(CGFloat)newDimmingAmount {
    [self sync];
    [_textview requestDelegateRedraw];
}

- (void)sessionViewDraggingExited:(id<NSDraggingInfo>)sender {
    [self.delegate sessionDraggingExited:self];
    [_textview requestDelegateRedraw];
}

- (NSDragOperation)sessionViewDraggingEntered:(id<NSDraggingInfo>)sender {
    [self.delegate sessionDraggingEntered:self];
    return [[MovePaneController sharedInstance] dragEntered:sender destination:self];
}

- (BOOL)sessionViewPerformDragOperation:(id<NSDraggingInfo>)sender {
    return [[MovePaneController sharedInstance] performDrop:sender destination:self];
}

- (NSString *)sessionViewTitle {
    return _nameController.presentationSessionTitle;
}

- (NSSize)sessionViewCellSize {
    return NSMakeSize([_textview charWidth], [_textview lineHeight]);
}

- (VT100GridSize)sessionViewGridSize {
    return VT100GridSizeMake(_screen.width, _screen.height);
}

- (NSColor *)sessionViewBackgroundColor {
    return [self effectiveUnprocessedBackgroundColor];
}

- (BOOL)textViewOrComposerIsFirstResponder {
    return ((_textview.window.firstResponder == _textview ||
             [_composerManager dropDownComposerIsFirstResponder]) &&
            [NSApp isActive] &&
            _textview.window.isKeyWindow);
}

- (void)textViewShowFindPanel {
    [self userInitiatedShowFindPanel];
}

- (void)userInitiatedShowFindPanel {
    [_swiftState.findCoordinator userInitiatedShowFindPanel];
}

- (void)textViewEnterShortcutNavigationMode:(BOOL)clearOnEnd {
    _modeHandler.mode = iTermSessionModeShortcutNavigation;
    _modeHandler.clearSelectionsOnExit = clearOnEnd;
}

- (void)textViewExitShortcutNavigationMode {
    if (_modeHandler.mode == iTermSessionModeShortcutNavigation) {
        _modeHandler.mode = iTermSessionModeDefault;
    }
}

- (void)textViewWillHandleMouseDown:(NSEvent *)event {
    if (_modeHandler.mode == iTermSessionModeShortcutNavigation) {
        _modeHandler.mode = iTermSessionModeDefault;
    }
}

- (BOOL)textViewPasteFiles:(NSArray<NSString *> *)filenames {
    return [_swiftState.alertCoordinator textViewPasteFiles:filenames];
}

- (BOOL)textViewIsOnLocalhost {
    return [_swiftState.alertCoordinator textViewIsOnLocalhost];
}

- (void)textViewShowPasteOptionsForDroppedFiles:(NSArray<NSString *> *)filenames {
    [_swiftState.pasteCoordinator showPasteOptionsForDroppedFiles:filenames];
}

- (void)textViewUpdateTrackingAreas {
    [self.view updateTrackingAreas];
}

- (BOOL)textViewShouldUseSelectedTextColor {
    return [_swiftState.alertCoordinator textViewShouldUseSelectedTextColor];
}

- (BOOL)sessionViewTerminalIsFirstResponder {
    return [self textViewOrComposerIsFirstResponder];
}

- (BOOL)sessionViewShouldDimOnlyText {
    return [iTermPreferences dimOnlyText];
}

- (NSColor *)sessionViewTabColor {
    return self.tabColor;
}

- (BOOL)sessionViewTabHasMultipleDistinctTabColors {
    return [self.delegate sessionTabHasMultipleDistinctTabColors];
}

- (BOOL)sessionViewUseActivePaneBorder {
    return _useActivePaneBorder;
}

- (NSColor *)sessionViewActivePaneBorderColor {
    return _activePaneBorderColor;
}

- (BOOL)sessionViewIsActiveSession {
    return [_delegate sessionIsActiveInTab:self];
}

- (BOOL)sessionViewIsInTraditionalFullScreen {
    return [[_delegate realParentWindow] fullScreen];
}

- (NSMenu *)sessionViewContextMenu {
    return [_textview titleBarMenu];
}

- (void)sessionViewConfirmAndClose {
    [[_delegate realParentWindow] closeSessionWithConfirmation:self];
}

- (void)sessionViewBeginDrag {
    if (![[MovePaneController sharedInstance] session]) {
        [[MovePaneController sharedInstance] beginDrag:self event:NSApp.currentEvent];
    }
}

- (CGFloat)sessionViewDesiredHeightOfDocumentView {
    return _textview.desiredHeight + [iTermPreferences topBottomMargins];
}

- (BOOL)sessionViewShouldUpdateSubviewsFramesAutomatically {
    [_composerManager layout];

    // We won't automatically layout the session view's descendents for tmux
    // tabs. Instead the change gets reported to the tmux server and it will
    // send us a new layout.
    if (self.isTmuxClient) {
        // This makes dragging a split pane in a tmux tab look way better.
        return ![_delegate sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged];
    } else {
        return YES;
    }
}

- (NSSize)sessionViewScrollViewWillResize:(NSSize)proposedSize {
    return [_swiftState.viewBridgeCoordinator sessionViewScrollViewWillResize:proposedSize];
}

- (CGFloat)backingScaleFactor {
    return [_swiftState.viewBridgeCoordinator backingScaleFactor];
}

// Ensure the wrapper is at least as tall as its enclosing scroll view. Mostly this goes unnoticed
// except in Monterey betas (see issue 9799) but it's the right thing to do regardless.
- (NSRect)safeFrameForWrapperViewFrame:(NSRect)proposed {
    return [_swiftState.viewBridgeCoordinator safeFrameForWrapperViewFrame:proposed];
}

- (void)sessionViewScrollViewDidResize {
    DLog(@"sessionViewScrollViewDidResize to %@", NSStringFromRect(_view.scrollview.frame));
    [self updateTTYSize];
    _wrapper.frame = [self safeFrameForWrapperViewFrame:_wrapper.frame];
}

- (BOOL)updateTTYSize {
    DLog(@"%@\n%@", self, [NSThread callStackSymbols]);
    return [_shell.winSizeController setGridSize:_screen.size
                                        viewSize:_screen.viewSize
                                     scaleFactor:self.backingScaleFactor];
}

- (iTermStatusBarViewController *)sessionViewStatusBarViewController {
    return self.statusBarViewController;
}

- (void)textViewOpenComposer:(NSString *)string {
    [_swiftState.composerCoordinator setCommand:string forceLarge:YES];
}

- (BOOL)textViewIsAutoComposerOpen {
    return [_composerManager dropDownComposerViewIsVisible] && _composerManager.isAutoComposer && !_composerManager.temporarilyHidden;
}

- (CGFloat)textViewPointsOnBottomToSuppressDrawing {
    return [_swiftState.viewBridgeCoordinator textViewPointsOnBottomToSuppressDrawing];
}

- (VT100GridRange)textViewLinesToSuppressDrawing {
    return [_swiftState.viewBridgeCoordinator textViewLinesToSuppressDrawing];
}

- (NSRect)textViewCursorFrameInScreenCoords {
    return [_swiftState.viewBridgeCoordinator textViewCursorFrameInScreenCoords];
}

- (void)textViewDidReceiveSingleClick {
    DLog(@"textViewDidReceiveSingleClick");
}

- (void)textViewSaveScrollPositionForMark:(id<VT100ScreenMarkReading>)mark withName:(NSString *)name {
    [self renameMark:mark to:name];
}

- (void)textViewRemoveBookmarkForMark:(id<VT100ScreenMarkReading>)mark {
    [self renameMark:mark to:nil];
}

- (BOOL)textViewEnclosingTabHasMultipleSessions {
    return [[self.delegate sessions] count] > 1;
}

- (BOOL)textViewSelectionScrollAllowed {
    return [_swiftState.viewBridgeCoordinator textViewSelectionScrollAllowed];
}

- (id<VT100ScreenMarkReading>)textViewMarkForCommandAt:(VT100GridCoord)coord {
    return [_screen commandMarkAtOrBeforeLine:coord.y];
}

- (VT100GridAbsCoordRange)textViewCoordRangeForCommandAndOutputAtMark:(id<iTermMark>)mark {
    if ([mark conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
        return [self rangeOfCommandAndOutputForMark:(id<VT100ScreenMarkReading>)mark
                             includeSucessorDivider:YES];
    }
    return [_screen absCoordRangeForInterval:mark.entry.interval];
}

- (void)showHorizontalScrollInfo {
    [_swiftState.announcementCoordinator showHorizontalScrollInfo];
}

- (NSCursor *)textViewDefaultPointer {
    return self.defaultPointer;
}

- (BOOL)textViewSplitPaneWidthIsLocked:(out BOOL *)allowedPtr {
    return [_swiftState.viewBridgeCoordinator textViewSplitPaneWidthIsLocked:allowedPtr];
}

- (void)textViewToggleLockSplitPaneWidth {
    [_swiftState.viewBridgeCoordinator textViewToggleLockSplitPaneWidth];
}

- (BOOL)textViewWouldReportControlReturn {
    return [_swiftState.inputModeCoordinator.keyMapper wouldReportControlReturn];
}

- (BOOL)textViewCanChangeProfileInArrangement {
    return [self canChangeProfileInArrangement];
}

- (void)textViewChangeProfileInArrangement {
    [self changeProfileInArrangement];
}

- (void)textViewSmearCursorFrom:(NSRect)from to:(NSRect)to color:(NSColor *)color {
    [_view smearCursorFrom:from to:to color:color];
}

- (void)textViewMarginColorDidChange {
    [self backgroundColorDidChangeJigglingIfNeeded:NO];
}

- (void)textViewSaveArchive:(iTermSavePanelItem *)location {
    PseudoTerminal *term = [PseudoTerminal castFrom:self.delegate.realParentWindow];
    if (term) {
        [self saveArchiveTo:location term:term];
    }
}

- (void)textViewSendCustomButtonCode:(int)code {
    [_swiftState.alertCoordinator textViewSendCustomButtonCode:code];
}

- (void)textViewToggleBufferInput {
    [self toggleBufferInput];
}

- (VT100GridAbsCoordRange)rangeOfCommandAndOutputForMark:(id<VT100ScreenMarkReading>)mark
                                  includeSucessorDivider:(BOOL)includeSucessorDivider {
    return [_screen rangeOfCommandAndOutputForMark:mark includeSucessorDivider:includeSucessorDivider];
}

#pragma mark - iTermHotkeyNavigableSession

- (void)sessionHotkeyDidNavigateToSession:(iTermShortcut *)shortcut {
    [_swiftState.viewBridgeCoordinator sessionHotkeyDidNavigateToSession:shortcut];
}

- (BOOL)sessionHotkeyIsAlreadyFirstResponder {
    return [_swiftState.viewBridgeCoordinator sessionHotkeyIsAlreadyFirstResponder];
}

- (BOOL)sessionHotkeyIsAlreadyActiveInNonkeyWindow {
    return [_swiftState.viewBridgeCoordinator sessionHotkeyIsAlreadyActiveInNonkeyWindow];
}

- (void)sessionViewDoubleClickOnTitleBar {
    [self.delegate sessionDoubleClickOnTitleBar:self];
}

- (void)sessionViewBecomeFirstResponder {
    [self.textview.window makeFirstResponder:self.mainResponder];
}

- (void)sessionViewDidChangeWindow {
    [self invalidateBlend];
    [self updateMetalDriver];
    if (!_shell.ttySizeInitialized) {
        if ([self updateTTYSize]) {
            _shell.ttySizeInitialized = YES;
        }
    }
    // If the session is in screenshot mode and its view lost its window, close the screenshot panel
    if (_inScreenshotMode && _view.window == nil) {
        [iTermScreenshotPanel closePanelForSession:self];
    }
    [_swiftState.metalCoordinator sessionViewDidChangeWindowAfterMetalDriverUpdate];
}

- (void)sessionViewAnnouncementDidChange:(SessionView *)sessionView {
    [self.delegate sessionUpdateMetalAllowed];
}


- (void)sessionViewRecreateMetalView {
    [_swiftState.metalCoordinator sessionViewRecreateMetalView];
}

- (void)sessionViewUserScrollDidChange:(BOOL)userScroll {
    [self.delegate sessionUpdateMetalAllowed];
    [self updateAutoComposerSeparatorVisibility];
}

- (void)sessionViewDidChangeHoverURLVisible:(BOOL)visible {
    [self.delegate sessionUpdateMetalAllowed];
}

- (iTermVariableScope *)sessionViewScope {
    return self.variablesScope;
}

- (BOOL)sessionViewUseSeparateStatusBarsPerPane {
    return [_swiftState.viewBridgeCoordinator sessionViewUseSeparateStatusBarsPerPane];
}

- (void)sessionViewDidChangeEffectiveAppearance {
    [_swiftState.viewBridgeCoordinator sessionViewDidChangeEffectiveAppearance];
}

- (BOOL)sessionViewCaresAboutMouseMovement {
    return [_textview wantsMouseMovementEvents];
}

- (void)sessionViewUpdateComposerFrame {
    [[self composerManager] layout];
}

- (NSDictionary *)sessionViewStatusBarAdvancedConfigurationDictionary {
    return [_swiftState.viewBridgeCoordinator sessionViewStatusBarAdvancedConfigurationDictionary];
}

- (void)sessionViewWillDraw {
}

- (BOOL)sessionViewIsLocked {
    return _locked;
}

- (void)sessionViewToggleLock {
    self.locked = !_locked;
}

- (id<PSMPUAFontProvider>)sessionViewPUAFontProvider {
    return self;
}

#pragma mark - PSMPUAFontProvider

- (NSFont *)fontForPUACodePoint:(UTF32Char)codePoint {
    return [_swiftState.viewBridgeCoordinator fontForPUACodePoint:codePoint];
}

#pragma mark - Variable Change Handlers

- (void)boundVariableDidChange:(NSString *)key value:(id)value {
    [_swiftState.profileAndLoggingCoordinator boundVariableDidChange:key value:value];
}

- (void)jobPidDidChange {
    [_swiftState.focusAndGraphicCoordinator jobPidDidChange];
}

- (void)graphicSourceDidReload:(NSNotification *)notification {
    [_swiftState.focusAndGraphicCoordinator graphicSourceDidReload];
}

#pragma mark - iTermEchoProbeDelegate

- (void)echoProbe:(iTermEchoProbe *)echoProbe writeString:(NSString *)string {
    [_swiftState.echoProbeCoordinator echoProbe:echoProbe writeString:string];
}

- (void)echoProbe:(iTermEchoProbe *)echoProbe writeData:(NSData *)data {
    [_swiftState.echoProbeCoordinator echoProbe:echoProbe writeData:data];
}

- (void)echoProbeDidFail:(iTermEchoProbe *)echoProbe {
    [_swiftState.echoProbeCoordinator echoProbeDidFail:echoProbe];
}

- (void)echoProbeDidSucceed:(iTermEchoProbe *)echoProbe {
    [_swiftState.echoProbeCoordinator echoProbeDidSucceed:echoProbe];
}

- (BOOL)echoProbeShouldSendPassword:(iTermEchoProbe *)echoProbe {
    return [_swiftState.echoProbeCoordinator echoProbeShouldSendPassword:echoProbe];
}

- (void)echoProbeDelegateWillChange:(iTermEchoProbe *)echoProbe {
    [_swiftState.echoProbeCoordinator echoProbeDelegateWillChange:echoProbe];
}

#pragma mark - Status Bar Coordinator Bridges

- (NSColor *)textColorForStatusBar {
    return [_swiftState.statusBarCoordinator textColorForStatusBar];
}

- (void)updateStatusBarStyle {
    [_swiftState.statusBarCoordinator updateStatusBarStyle];
}

- (iTermActivityInfo)activityInfo {
    return _swiftState.activityAndCadenceCoordinator.activityInfo;
}

- (NSSet<NSString *> *)overriddenProfileFields {
    return _profileOverrides.fields;
}

- (id<iTermTriggersDataSource>)triggersDataSource {
    return self;
}

- (void)openPreferencesPanel:(PreferencePanel *)panel
                 profileGuid:(NSString *)guid
         componentIdentifier:(NSString *)identifier {
    [panel openToProfileWithGuid:guid
  andEditComponentWithIdentifier:identifier
                            tmux:self.isTmuxClient
                           scope:self.variablesScope];
    [panel.window makeKeyAndOrderFront:nil];
}

- (void)applyActionObject:(id)action {
    iTermAction *typedAction = [iTermAction castFrom:action];
    if (typedAction) {
        [self applyAction:typedAction];
    }
}

// Called on the synthetic session.
- (void)stopFiltering {
    [_swiftState.findCoordinator stopFiltering];
}

- (ProfileModel *)profileModel {
    return [_swiftState.statusBarCoordinator profileModel];
}

#pragma mark - iTermBadgeLabelDelegate

- (NSFont *)badgeLabelFontOfSize:(CGFloat)pointSize {
    return [_swiftState.interactionCoordinator badgeLabelFontOfSize:pointSize];
}

- (NSSize)badgeLabelSizeFraction {
    return [_swiftState.interactionCoordinator badgeLabelSizeFraction];
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    return [_swiftState.objectMethodsCoordinator objectMethodRegistry];
}

- (iTermVariableScope *)objectScope {
    return self.variablesScope;
}

#pragma mark - Nagging & Composer Coordinator Bridges

- (void)abortFileUpload {
    [_swiftState.terminalUpload cancel];
}

- (BOOL)canChangeProfileInArrangement {
    return [_swiftState.naggingCoordinator canChangeProfileInArrangement];
}

- (void)changeProfileInArrangement {
    [_swiftState.naggingCoordinator changeProfileInArrangement];
}

- (iTermComposerManager *)existingComposerManager {
    return _composerManager;
}

- (void)enqueueComposerCommand:(NSString *)command {
    [_swiftState.inputQueueCoordinator enqueueCommand:command];
}

- (void)forwardComposerMenuItem:(NSMenuItem *)menuItem {
    [_textview it_performNonObjectReturningSelector:menuItem.action withObject:menuItem];
}

- (void)findSlowCompletionsWithPrefix:(NSString *)prefix
                        inDirectories:(NSArray<NSString *> *)directories
                     workingDirectory:(NSString *)workingDirectory
                             maxCount:(NSInteger)maxCount
                           executable:(BOOL)executable
                           completion:(void (^)(NSArray<NSString *> *))completion {
    [[iTermSlowOperationGateway sharedInstance] findCompletionsWithPrefix:prefix
                                                            inDirectories:directories
                                                                      pwd:workingDirectory
                                                                 maxCount:maxCount
                                                               executable:executable
                                                               completion:completion];
}

- (BOOL)haveAutoComposer {
    return [_swiftState.composerCoordinator haveAutoComposer];
}

- (void)screenWillSynchronize {
}

- (void)screenDidSynchronize {
    [self updateAutoComposerFrame];
    if (_view.progress != _screen.progress) {
        BOOL wasVisible = VT100ScreenProgressIsVisible(_view.progress);
        BOOL isVisible = VT100ScreenProgressIsVisible(_screen.progress);
        _view.progress = _screen.progress;
        [self.delegate session:self progressDidChange:_screen.progress];
        if (wasVisible != isVisible && _eventTriggerEvaluator.hasProgressBarChangedTrigger) {
            [_eventTriggerEvaluator progressBarChangedWithAppeared:isVisible];
        }
    }
}

- (void)screenStartWrappedCommand:(NSString *)command channel:(NSString *)uid {
    DLog(@"command=%@ uid=%@ tmux=%@", command, uid, @(self.isTmuxClient));
    if (self.isTmuxClient) {
        return;
    }
    NSError *error = nil;
    iTermChannelClient *channelClient = [[iTermChannelClient alloc] initWithID:uid
                                                                      conductor:self.conductor
                                                                          error:&error];
    if (error) {
        DLog(@"%@", error);
        return;
    }
    [self addChannelClient:channelClient command:command];
}

- (void)screenExecDidFail {
    _taskLifecycle.execDidFail = YES;
}

- (void)screenResizeResilientCoordinates:(VT100GridAbsCoord(^ _Nonnull)(VT100GridAbsCoord))convert {
    // Post against the main-thread RC pool guid (VT100ScreenState), not the
    // PTYSession guid. The mutation-thread pool's own post happens inside
    // VT100ScreenMutableState+Resizing.m and uses its uniqueIdentifier.
    [iTermRCResizeNotification postWithGuid:self.screen.immutableState.mainThreadPoolGuid
                                  converter:convert];
}

- (void)screenResizeResilientCoordinatesForSavedTree:(VT100GridAbsCoord(^ _Nonnull)(VT100GridAbsCoord))convert
                                                guid:(NSString * _Nonnull)savedTreeMainGuid {
    // The saved-tree main pool has its own guid (distinct from the
    // primary pool guid). RCs bound to the saved tree's main DS observe
    // this notification; primary-tree RCs are not affected.
    [iTermRCResizeNotification postWithGuid:savedTreeMainGuid
                                  converter:convert];
}

- (void)screenUpdateBlock:(NSString *)blockID action:(iTermUpdateBlockAction)action {
    switch (action) {
        case iTermUpdateBlockActionFold:
            [_textview foldBlock:blockID];
            break;
        case iTermUpdateBlockActionUnfold:
            [_textview unfoldBlock:blockID];
            break;
    }
}

- (void)sendCommand:(NSString *)command {
    [_swiftState.composerCoordinator sendCommand:command];
}

- (void)updateAutoComposerSeparatorVisibility {
    [_swiftState.composerCoordinator updateAutoComposerSeparatorVisibility];
}

#pragma mark - iTermTmuxControllerSession

- (void)tmuxControllerSessionSetTTL:(NSTimeInterval)ttl redzone:(BOOL)redzone {
    [self applyTmuxPauseWarning:ttl redzone:redzone];
}

#pragma mark - iTermUniquelyIdentifiable

- (NSString *)stringUniqueIdentifier {
    return self.guid;
}

#pragma mark - iTermLegacyViewDelegate

- (void)legacyView:(iTermLegacyView *)legacyView drawRect:(NSRect)dirtyRect {
    [_swiftState.viewBridgeCoordinator legacyView:legacyView drawRect:dirtyRect];
}

#pragma mark - iTermImmutableColorMapDelegate

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap didChangeColorForKey:(iTermColorMapKey)theKey from:(NSColor *)before to:(NSColor *)after {
    [_swiftState.interactionCoordinator immutableColorMap:colorMap didChangeColorForKey:theKey from:before to:after];
}

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap dimmingAmountDidChangeTo:(double)dimmingAmount {
    [_swiftState.interactionCoordinator immutableColorMap:colorMap dimmingAmountDidChangeTo:dimmingAmount];
}

- (void)immutableColorMap:(id<iTermColorMapReading>)colorMap mutingAmountDidChangeTo:(double)mutingAmount {
    [_swiftState.interactionCoordinator immutableColorMap:colorMap mutingAmountDidChangeTo:mutingAmount];
}

#pragma mark - Triggers Bridge

- (BOOL)buffering {
    return _swiftState.inputQueueCoordinator.buffering;
}

- (NSArray<NSDictionary *> *)triggerProfileDicts {
    return _config.triggerProfileDicts;
}

- (void)toggleBufferInput {
    [_swiftState.inputQueueCoordinator toggleBufferInput];
}

- (id<iTermTriggerSideEffectExecutor>)triggerExecutor {
    return self;
}

#pragma mark - Wave 3 Coordinator Bridges

- (NSDictionary *)sessionEnvironment {
    return self.environment;
}

- (void)withWindowAdjustmentDisabled:(void (^NS_NOESCAPE)(void))block {
    [_swiftState.geometryAndBindingsCoordinator withWindowAdjustmentDisabled:block];
}

- (BOOL)inLiveResize {
    return _swiftState.activityAndCadenceCoordinator.inLiveResize;
}

- (BOOL)useAdaptiveFrameRateSetting {
    return _swiftState.activityAndCadenceCoordinator.useAdaptiveFrameRate;
}

- (NSInteger)adaptiveFrameRateThroughputThreshold {
    return _swiftState.activityAndCadenceCoordinator.adaptiveFrameRateThroughputThreshold;
}

- (NSInteger)estimatedThroughput {
    return _swiftState.activityAndCadenceCoordinator.estimatedThroughput;
}

- (iTermSessionTabStatus *)tabStatus {
    if (!_tabStatus) {
        _tabStatus = [[iTermSessionTabStatus alloc] initWithSessionID:self.guid];
    }
    return _tabStatus;
}

- (iTermSessionTabStatus *)existingTabStatus {
    return _tabStatus;
}

- (void)screenSetTabStatus:(VT100TabStatusUpdate *)status {
    [_swiftState.profileAndLoggingCoordinator screenSetTabStatus:status];
}

- (void)clearTabStatus {
    [_swiftState.profileAndLoggingCoordinator clearTabStatus];
}

#pragma mark - Wave 6 Coordinator Bridges

- (BOOL)sessionExited {
    return _exited;
}

- (BOOL)terminalReportsFocus {
    return _screen.terminalReportFocus;
}

- (void)recordFocusReportDate:(NSDate *)date {
    self.lastFocusReportDate = date;
}

- (void)sendFocusReportGained:(BOOL)gained {
    // This is not considered reporting because it's not in response to a remote request.
    [self writeLatin1EncodedData:[_screen.terminalOutput reportFocusGained:gained] broadcastAllowed:NO reporting:NO];
}

#pragma mark - Wave 7 Coordinator Bridges

- (VT100TerminalKeyReportingFlags)screenTerminalKeyReportingFlags {
    return _screen.terminalKeyReportingFlags;
}

- (int)screenModifyOtherKeysMode {
    return _screen.terminalSendModifiers[4].intValue;
}

- (iTermKeyMappingMode)sessionKeyMappingMode {
    return _swiftState.inputModeCoordinator.keyMappingMode;
}

- (void)setSessionKeyMappingMode:(iTermKeyMappingMode)sessionKeyMappingMode {
    self.keyMappingMode = sessionKeyMappingMode;
}

- (NSString *)conductorUName {
    return _conductor.uname;
}

- (BOOL)hasBellReceivedTrigger {
    return _eventTriggerEvaluator.hasBellReceivedTrigger;
}

- (void)setScreenSuppressAllOutput:(BOOL)suppress {
    [_screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        mutableState.suppressAllOutput = suppress;
    }];
}

- (void)notifyBellMonitorDidResumeOutput {
    [_bellMonitor didResumeOutput];
}

- (BOOL)bellMonitorShouldIgnoreAudible:(BOOL)audible visible:(BOOL)visible {
    return [_bellMonitor shouldIgnoreAudible:audible visible:visible];
}

- (void)fireBellReceivedTrigger {
    [_eventTriggerEvaluator bellReceived];
}

- (void)flashBellIndicator {
    [self screenFlashImage:kiTermIndicatorBell];
}

- (void)recordKeyReportingFlagsDidChangeWithWholeValueReplaced:(BOOL)wholeValueReplaced {
    [_shellCommands.keyReportingDetector keyReportingFlagsDidChangeWithWholeValueReplaced:wholeValueReplaced];
}

- (void)runFileDropCoprocessWithCommandLine:(NSString *)commandLine {
    [_swiftState.objectMethodsCoordinator runCoprocessWithCompletion:^(id output, NSError *error) {}
                                                         commandLine:commandLine
                                                                mute:@YES];
}

#pragma mark - Wave 8 Coordinator Bridges

- (void)showTextViewFireworks {
    [_textview showFireworks];
}

- (void)beginFlashingFullScreenIndicator {
    [_textview.indicatorsHelper beginFlashingFullScreen];
}

- (void)performJiggle {
    [self jiggle];
}

- (void)notifyBoundVariableDidChange:(NSString *)key value:(nullable id)value {
    [self boundVariableDidChange:key value:value];
}

#pragma mark - Wave 9 Coordinator Bridges

- (void)cadenceWillStartLiveResize {
    [_cadenceController willStartLiveResize];
}

- (void)cadenceLiveResizeDidEnd {
    [_cadenceController liveResizeDidEnd];
}

- (void)cadenceDidHandleInputWithThroughput:(NSInteger)throughput {
    [_cadenceController didHandleInputWithThroughput:throughput];
}

@end
