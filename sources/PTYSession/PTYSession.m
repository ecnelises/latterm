#import "PTYSession+Private.h"
#import "PTYSession.h"

#import "CVector.h"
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
#import "iTermNaggingController.h"
#import "iTermNotificationCenter.h"
#import "iTermNotificationController.h"
#import "iTermObject.h"
#import "iTermOpenDirectory+MainApp.h"
#import "iTermPasteHelper.h"
#import "iTermPreferences.h"
#import "iTermPowerManager.h"
#import "iTermProfilePreferences.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermRestorableSession.h"
#import "iTermRightGutterPanelRegistry.h"
#import "iTermScriptFunctionCall.h"
#import "iTermSecureKeyboardEntryController.h"
#import "iTermSelection.h"
#import "iTermSemanticHistoryController.h"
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

NSString *const SESSION_ARRANGEMENT_PROGRAM = @"Program";  // Dictionary. See kProgram constants below.
NSString *const SESSION_ARRANGEMENT_ENVIRONMENT = @"Environment";  // Dictionary of environment vars program was run in
NSString *const SESSION_ARRANGEMENT_IS_UTF_8 = @"Is UTF-8";  // TTY is in utf-8 mode
NSString *const SESSION_ARRANGEMENT_FONT_OVERRIDES = @"Font Overrides";  // Not saved; just used internally when creating a new tmux session.
NSString *const SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES = @"Keyboard Map Overrides";  // Not saved; just used internally when creating a new tmux session.
NSString *const SESSION_ARRANGEMENT_AUTOLOG_FILENAME = @"AutoLog File Name";  // NSString. New as of 12/4/19
NSString *const SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS = @"Overridden Fields";  // NSArray<NSString *>
NSString *const SESSION_ARRANGEMENT_CONDUCTOR = @"Conductor";  // NSString (json)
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
// Anti-idle grace period moved to PTYSessionLifecycle.swift (Wave 32).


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

    iTermVariableReference *_jobPidRef;


    iTermVariableScope *_variablesScope;


    TerminalSessionPrinter *_printer;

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

        [self configureInitialVariablesScopeWithAutoLogID:_autoLogId guid:_guid];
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
        [self registerSessionNotificationsWithMetalClipViewWillScroll:iTermMetalClipViewWillScroll
                                                    tmuxFontChanged:kTmuxFontChanged];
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
    _liveSessionWindow = liveSession ? [[FakeWindow alloc] initFromRealWindow:[liveSession.delegate realParentWindow]
                                                                      session:liveSession] : nil;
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

- (void)clearInstantReplay {
    _replay = nil;
    [_screen.dvr clear];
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

- (NSArray<iTermSessionToolbarItem *> *)desiredToolbarItems {
    if (self.workgroupInstance) {
        return [self.workgroupInstance toolbarItemsFor:self];
    }
    return nil;
}

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure {
    return closure(arrangement);
}

+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator {
    return mutator(arrangement);
}

- (void)startTailFindIfVisible {
    [_tailFindController startTailFindIfVisible];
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

- (NSString *)sessionId {
    return [PTYSessionTerminalPolicyCoordinator formattedSessionIDWithWindowNumber:[[_delegate realParentWindow] number]
                                                                           tabNumber:_delegate.tabNumberForItermSessionId
                                                                          paneNumber:[_delegate sessionPaneNumber:self]
                                                                                guid:self.guid];
}

- (void)profileNameDidChangeTo:(NSString *)name {
    [_profileApplication handleProfileNameChangeTo:name inSession:self];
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
    return [PTYSessionArrangementProfile checkForSuspiciousLocale:lang
                                                         encoding:self.encoding
                                                             guid:guid
                                                           window:self.view.window];
}


- (NSDictionary *)promptForLocaleForArrangement:(NSString *)arrangementName
                                fromArrangement:(BOOL)fromArrangement {
    return [PTYSessionArrangementProfile promptForLocaleWithEncoding:self.encoding
                                                     arrangementName:arrangementName
                                                     fromArrangement:fromArrangement
                                                     originalProfile:self.originalProfile
                                                              window:self.view.window
                                                               model:self.profileModel];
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
    [_taskLifecycle startCommand:command
                     customShell:customShell
                     environment:environment
                          isUTF8:isUTF8
                   substitutions:substitutions
                         context:self
                             ssh:ssh
                     arrangement:arrangementName
                 fromArrangement:fromArrangement
                      completion:completion];
}

- (void)restartSessionWithCommand:(NSString *)command {
    [_taskLifecycle restartSessionWithCommand:command];
}

- (void)restartSession {
    [_taskLifecycle restartSession];
}

// Terminate a replay session but not the live session
// Request that the session close. It may or may not be undoable. Only undoable terminations support
// "restart", which is done by first calling revive and then replaceTerminatedShellWithNewInstance.
- (void)terminate {
    [_taskLifecycle terminateSession];
}

- (void)setExited:(BOOL)exited {
    if (exited && !_exited) {
        if (_eventTriggerEvaluator.hasSessionEndedTrigger) {
            [_eventTriggerEvaluator sessionEnded];
        }
    }
    [self setExitedSilently:exited];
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

- (NSDate *)lastNonFocusReportingWrite {
    return _swiftState.inputQueueCoordinator.lastNonFocusReportingWrite;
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


- (void)tmuxDidDisconnect {
    [_taskLifecycle tmuxDidDisconnect];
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
    [_taskLifecycle replaceTerminatedShellWithNewInstance];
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

- (PTYScroller *)textViewVerticalScroller {
    return (PTYScroller *)[_view.scrollview verticalScroller];
}

- (BOOL)textViewHasCoprocess {
    return [_shell hasCoprocess];
}

- (void)textViewStopCoprocess {
    [_shell stopCoprocess];
}

- (void)textViewOpen:(NSString *)string
    workingDirectory:(NSString *)folder
          remoteHost:(id<VT100RemoteHostReading>)remoteHost {
    [_swiftState.terminalPolicyCoordinator textViewOpen:string workingDirectory:folder remoteHost:remoteHost];
}

- (void)setBell:(BOOL)flag {
    if (flag != _bell) {
        [_swiftState.profileAndLoggingCoordinator setBell:flag];
    }
}

- (void)markProfileInitialized {
    DLog(@"Mark profile initialized %@", self);
    _profileInitialized = YES;
}

- (void)sessionProfileDidChange {
    [_profileOverrides refreshSession:self];
}

- (BOOL)reloadProfile {
    const BOOL changed = [_profileOverrides reloadSession:self];
    [self profileNameDidChangeTo:_profile[KEY_NAME]];
    return changed;
}

// Restore a color to the value in `profile`.
- (NSDictionary<NSNumber *, id> *)resetColorWithKey:(int)colorKey
                                        fromProfile:(Profile *)profile
                                         profileKey:(NSString *)profileKey
                                               dark:(BOOL)dark {
    DLog(@"resetColorWithKey:%d fromProfile:%@", colorKey, profile[KEY_GUID]);
    return [_colorOverrides resetColorWithKey:colorKey
                                  fromProfile:profile
                                   profileKey:profileKey
                                         dark:dark];
}

- (void)reallySetPreferencesFromAddressBookEntry:(NSDictionary *)aePrefs
                                        terminal:(VT100Terminal *)terminal {
    [_profileApplication applyPreferencesFromAddressBookEntry:aePrefs
                                                     terminal:terminal
                                                    toSession:self];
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

- (NSString *)badgeLabel {
    return _profileApplication.badge.evaluatedString;
}

- (BOOL)isAtShellPrompt {
    return _commandSelection.isAtShellPrompt;
}

// You're processing if data was read off the socket in the last "idleTimeSeconds".
// You're idle if it's been one second since isProcessing was true.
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

- (void)setBackgroundImageMode:(iTermBackgroundImageMode)mode {
    _backgroundImageMode = mode;
    [_swiftState.displayCoordinator setBackgroundImageMode:mode];
}

- (NSString *)backgroundImagePath {
    return _backgroundImageSource.path;
}

// This intentionally does all the work when the path gets set to the same value because that's how
// we reload when the image mode changes.
- (void)setBackgroundImagePath:(NSString *)interpolatedString {
    _backgroundImageSource.path = interpolatedString;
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

- (void)setBackgroundImage:(iTermImageWrapper *)backgroundImage {
    DLog(@"setBackgroundImage:%@", backgroundImage);
    _backgroundImage = backgroundImage;
    [self updateViewBackgroundImage];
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

- (void)setTreatAmbiguousWidthAsDoubleWidth:(BOOL)set {
    _treatAmbiguousWidthAsDoubleWidth = set;
    _tmuxController.ambiguousIsDoubleWidth = set;
}

- (BOOL)xtermMouseReporting {
    const BOOL restrictToAlt = !_screen.terminalSoftAlternateScreenMode &&
        [iTermProfilePreferences boolForKey:KEY_RESTRICT_MOUSE_REPORTING_TO_ALTERNATE_SCREEN_MODE inProfile:self.profile];
    return [PTYSessionTerminalPolicyCoordinator xtermMouseReportingAllowedWithMouseReportingAllowed:_reportRecovery.mouseReportingAllowed
                                                                           softAlternateScreenMode:_screen.terminalSoftAlternateScreenMode
                                                                         restrictToAlternateScreen:restrictToAlt];
}

- (void)setXtermMouseReportingEverAllowed:(BOOL)set
{
    _reportRecovery.mouseReportingAllowed = set;
    [_textview updateCursor:[NSApp currentEvent]];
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

- (pid_t)titleRootPID {
    return _shell.foregroundRootPID;
}

- (NSString *)jobName {
    return [self.variablesScope valueForVariableName:iTermVariableKeySessionJob];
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

- (BOOL)canInstantReplayPrev {
    return !_replay || _replay.decoder.timestamp != _replay.recording.firstTimeStamp;
}

- (BOOL)canInstantReplayNext {
    return _replay != nil;
}

NSString *const PTYSessionComposerPrefixUserDataKeyPrompt = @"prompt";
NSString *const PTYSessionComposerPrefixUserDataKeyDetectedByTrigger = @"detected by trigger";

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

- (iTermComposerManager *)composerManager {
    if (!_composerManager) {
        _composerManager = [[iTermComposerManager alloc] init];
        _composerManager.delegate = _swiftState.composerCoordinator;
        [_composerManager setPreferredOffsetFromTop:[iTermProfilePreferences doubleForKey:KEY_COMPOSER_TOP_OFFSET
                                                                                inProfile:self.profile]];
    }
    return _composerManager;
}

// Note that the caller is responsible for respecting swapFindNextPrevious
// Note that the caller is responsible for respecting swapFindNextPrevious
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

- (void)findViewControllerMakeDocumentFirstResponder {
    [_swiftState.findCoordinator findViewControllerMakeDocumentFirstResponder];
}

- (void)findViewControllerClearSearch {
    [_swiftState.findCoordinator findViewControllerClearSearch];
}

- (void)findViewControllerVisibilityDidChange:(id<iTermFindViewController>)sender {
    [_swiftState.findCoordinator findViewControllerVisibilityDidChange:sender];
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

- (NSInteger)findDriverNumberOfSearchResults {
    return [_swiftState.findCoordinator findDriverNumberOfSearchResults];
}

- (NSInteger)findDriverCurrentIndex {
    return [_swiftState.findCoordinator findDriverCurrentIndex];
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

// Exposed for test compatibility (MetalLigaturePerFrameTests.m).
- (BOOL)metalAllowed {
    return [self metalAllowed:nil];
}

#pragma mark - Password Management

- (void)setTmuxMode:(PTYSessionTmuxMode)tmuxMode {
    [_swiftState.tmuxState transitionToMode:tmuxMode session:self directoryTracker:_directoryTracker];
}

- (PTYSessionTmuxMode)tmuxMode {
    return _swiftState.tmuxState.mode;
}

- (BOOL)isTmuxClient {
    return self.tmuxMode == TMUX_CLIENT;
}

- (BOOL)newOutput {
    return _newOutput;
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
        [PTYSessionNaggingCoordinator showCannotDisconnectSSHWarningForHostname:_conductor.sshIdentity.hostname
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

#pragma mark - Key Handling

- (void)textViewSelectionDidChangeToTruncatedString:(NSString *)maybeSelection {
    [_swiftState.viewBridgeCoordinator textViewSelectionDidChangeToTruncatedString:maybeSelection];
}

- (void)keyDown:(NSEvent *)event {
    [_swiftState.inputModeCoordinator keyDown:event cursorType:self.cursorType];
}

- (void)keyUp:(NSEvent *)event {
    [_swiftState.inputModeCoordinator keyUp:event];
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
// See -[iTermPasteHelper pasteLiteralString:afterDelay:].
- (void)paste:(id)sender {
    [_swiftState.pasteCoordinator paste:sender];
}

// Show advanced paste window.
- (IBAction)pasteOptions:(id)sender {
    [_pasteHelper showPasteOptionsInWindow:_delegate.realParentWindow.window
                         bracketingEnabled:_screen.terminalBracketedPasteMode];
}

- (void)textViewFontDidChange {
    [_swiftState.displayCoordinator textViewFontDidChange];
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
    return [_swiftState.displayCoordinator drawBackgroundImageInView:view
                                                            viewRect:dirtyRect
                                              blendDefaultBackground:blendDefaultBackground
                                                       virtualOffset:virtualOffset];
}

- (CGRect)textViewRelativeFrame {
    return [_swiftState.viewBridgeCoordinator textViewRelativeFrame];
}

- (CGRect)textViewContainerRect {
    return [_swiftState.viewBridgeCoordinator textViewContainerRect];
}

- (NSEdgeInsets)textViewExtraMargins {
    return [_swiftState.viewBridgeCoordinator textViewExtraMargins];
}

- (iTermImageWrapper *)textViewBackgroundImage {
    return _backgroundImage;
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
    return [self urlForHost:[self currentHost] path:_directoryTracker.lastDirectory];
}

- (BOOL)textViewShouldPlaceCursorAt:(VT100GridCoord)coord verticalOk:(BOOL *)verticalOk {
    return [_commandSelection shouldPlaceCursorAt:coord verticalOk:verticalOk];
}

- (void)textViewWillNeedUpdateForBlink {
    self.active = YES;
}

- (void)textViewSplitVertically:(BOOL)vertically withProfileGuid:(NSString *)guid {
    [_swiftState.geometryAndBindingsCoordinator textViewSplitVertically:vertically withProfileGuid:guid];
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

- (void)textViewCompareOutputForCommandID:(NSString *)commandID {
    [self compareOutputForCommandID:commandID];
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
    return [_swiftState.viewBridgeCoordinator textViewResizeFrameIfNeeded];
}

- (NSInteger)textViewUnicodeVersion {
    return _swiftState.terminalPolicyCoordinator.unicodeVersion;
}

- (void)textViewDidRefresh {
    [_swiftState.viewBridgeCoordinator textViewDidRefresh];
}

- (void)textViewBackgroundColorDidChangeFrom:(NSColor *)before to:(NSColor *)after {
    [_swiftState.displayCoordinator textViewBackgroundColorDidChangeFrom:before to:after];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if (context == &iTermEffectiveAppearanceKey) {
        [_swiftState.displayCoordinator handleEffectiveAppearanceChange];
    } else {
        [super observeValueForKeyPath:keyPath
                             ofObject:object
                               change:change
                              context:context];
    }
}

- (void)textViewTransparencyDidChange {
    [self backgroundColorDidChangeJigglingIfNeeded:NO];
}

- (void)textViewForegroundColorDidChangeFrom:(NSColor *)before to:(NSColor *)after {
    [_swiftState.displayCoordinator textViewForegroundColorDidChangeFrom:before to:after];
}

- (void)textViewCursorColorDidChangeFrom:(NSColor *)before to:(NSColor *)after {
    [_composerManager updateFont];
}

- (void)textViewProcessedBackgroundColorDidChange {
    [self updateViewBackgroundImage];
}

- (void)textViewBurySession {
    [self bury];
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
    [_swiftState.viewBridgeCoordinator textViewDidSelectRangeForFindOnPage:range];
}

- (void)textViewNeedsDisplayInRect:(NSRect)rect {
    [_swiftState.displayCoordinator textViewNeedsDisplayInRect:rect];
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

- (BOOL)textViewInInteractiveApplication {
    return _screen.terminalSoftAlternateScreenMode;
}

// Records that the user just sent input to this session. Called by the write
// path for broadcastable writes and explicitly by no-broadcast user routes.
// See _lastUserInput.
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
    [_swiftState.viewBridgeCoordinator textViewAddContextMenuItems:menu];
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
    [_swiftState.terminalPolicyCoordinator textViewToggleEnableTriggersInInteractiveApps];
}

- (BOOL)textViewTriggersAreEnabledInInteractiveApps {
    return [iTermProfilePreferences boolForKey:KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS inProfile:self.profile];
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
    return [_swiftState.terminalPolicyCoordinator textViewAlternateMouseScroll:verticalOnly];
}

- (void)textviewToggleTimestampsMode {
    [_swiftState.terminalPolicyCoordinator textViewToggleTimestampsMode];
}

- (void)textViewSetClickCoord:(VT100GridAbsCoord)coord
                       button:(NSInteger)button
                        count:(NSInteger)count
                    modifiers:(NSEventModifierFlags)modifiers
                  sideEffects:(iTermClickSideEffects)sideEffects
                        state:(iTermMouseState)state {
    [_swiftState.terminalPolicyCoordinator textViewSetClickCoord:coord
                                                          button:button
                                                           count:count
                                                       modifiers:modifiers
                                                     sideEffects:sideEffects
                                                           state:state];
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

- (void)bury {
    [_taskLifecycle burySession];
}

- (BOOL)canMoveToBackground {
    return [PTYSessionTerminalPolicyCoordinator canMoveToBackgroundWithSynthetic:_synthetic
                                                                          locked:_locked
                                                                          exited:_exited
                                                                    isTmuxClient:self.isTmuxClient
                                                                     hasDelegate:(_delegate != nil)
                                                                    layoutLocked:[self textViewWindowIsLayoutLocked]];
}

- (void)sendEscapeSequence:(NSString *)text {
    [self sendEscapeSequence:text broadcast:YES];
}

- (void)sendHexCode:(NSString *)codes {
    [self sendHexCode:codes broadcast:YES];
}

- (void)sendText:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    [self sendText:text escaping:escaping broadcast:YES];
}

- (void)sendTextSlowly:(NSString *)text {
    [_swiftState.pasteCoordinator sendTextSlowly:text];
}

- (void)openAdvancedPasteWithText:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    [self swiftOpenAdvancedPasteWithText:text escaping:escaping];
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

#pragma mark - VT100ScreenDelegate

- (void)screenScheduleRedrawSoon {
    self.active = YES;
}

- (void)screenResetTailFind {
    [_swiftState.displayCoordinator screenResetTailFind];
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
    [_swiftState.viewBridgeCoordinator screenSizeDidChangeWithNewTopLineAt:newTop];
}

- (void)screenDidReset {
    [_swiftState.displayCoordinator screenDidReset];
}

- (void)restoreColorsFromProfile {
    [_colorOverrides restoreColorsFromProfileWithBaseKeys:[[_screen.colorMap colormapKeyToProfileKeyDictionary] allValues]
                                                overrides:_profileOverrides
                                          originalProfile:self.originalProfile];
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
    [_swiftState.composerCoordinator screenRevealComposerWithPrompt:prompt];
}

- (void)screenDismissComposer {
    [_swiftState.composerCoordinator screenDismissComposer];
}

- (void)screenAppendStringToComposer:(NSString *)string {
    [_swiftState.composerCoordinator screenAppendStringToComposer:string];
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

- (void)screenMiniaturizeWindow:(BOOL)flag {
    [_swiftState.viewBridgeCoordinator screenMiniaturizeWindow:flag];
}

- (void)screenRaise:(BOOL)flag {
    [_swiftState.viewBridgeCoordinator screenRaise:flag];
}

- (void)screenSetPreferredProxyIcon:(NSString *)value {
    [_swiftState.viewBridgeCoordinator screenSetPreferredProxyIcon:value];
}

- (BOOL)screenWindowIsMiniaturized {
    return [[_delegate parentWindow] windowIsMiniaturized];
}

- (void)screenSendReportData:(NSData *)data {
    if (_shell == nil) {
        return;
    }
    [_swiftState.terminalPolicyCoordinator screenSendReportData:data];
}

- (void)screenDidSendAllPendingReports {
    [_swiftState.inputQueueCoordinator flushDataQueueIfReady];
}

- (void)screenSendTmuxOSC4Report:(NSData *)report {
    [_swiftState.terminalPolicyCoordinator screenSendTmuxOSC4Report:report];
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
    [_swiftState.viewBridgeCoordinator screenDidClearFromAbsoluteLineToEnd:absY];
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
    [_swiftState.viewBridgeCoordinator screenMouseModeDidChange];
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

- (void)screenDidAddMark:(id<iTermMark>)newMark alert:(BOOL)alert completion:(void (^)(void))completion {
    [_swiftState.alertCoordinator screenDidAddMark:newMark alert:alert completion:completion];
}

- (void)screenPromptDidStartAtLine:(int)line {
    [_swiftState.terminalPolicyCoordinator screenPromptDidStartAtLine:line];
}

- (void)screenPromptOfNonInitialKindDidStart:(VT100PromptKind)kind {
    // The user just produced a PS2/right/continuation prompt while typing a
    // command. The only side effect we want is unblocking Advanced Paste's
    // "Wait for shell prompt" loop so it can advance past this line (issue 5749).
    // No tab-status clearing, no prompt subscription notifications, no mark.
    [_pasteHelper unblock];
}

- (void)screenPromptDidEndWithMark:(id<VT100ScreenMarkReading>)mark {
    [_swiftState.terminalPolicyCoordinator screenPromptDidEndWithMark:mark];
}

// Save the current scroll position
- (void)screenSaveScrollPosition {
    [self saveScrollPositionWithName:nil];
}

- (void)screenStealFocus {
    [self requestTerminalFocus];
}

- (void)screenSetProfileToProfileNamed:(NSString *)value {
    [_swiftState.terminalPolicyCoordinator screenSetProfileToProfileNamed:value];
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
    return [_swiftState.terminalPolicyCoordinator screenWillReceiveFileNamed:filename ofSize:size preconfirmed:preconfirmed];
}

- (void)screenDidFinishReceivingFile {
    [_swiftState.terminalPolicyCoordinator screenDidFinishReceivingFile];
}

- (void)screenDidFinishReceivingInlineFile {
    [_naggingController didFinishDownload];
}

- (void)screenDidReceiveBase64FileData:(NSString * _Nonnull)data
                               confirm:(void (^ NS_NOESCAPE)(NSString *name,
                                                             NSInteger lengthBefore,
                                                             NSInteger lengthAfter))confirm {
    [_swiftState.terminalPolicyCoordinator handleScreenDidReceiveBase64FileData:data confirm:confirm];
}

- (void)screenFileReceiptEndedUnexpectedly {
    [_swiftState.terminalPolicyCoordinator screenFileReceiptEndedUnexpectedly];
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
    __weak __typeof(self) weakSelf = self;
    [PTYSessionNaggingCoordinator handleDECRQCRAAttemptWithQueueAnnouncement:^(iTermAnnouncementViewController *announcement, NSString *identifier) {
        [weakSelf queueAnnouncement:announcement identifier:identifier];
    }];
}

- (void)screenDisinterSession {
    [[iTermBuriedSessions sharedInstance] restoreSession:self];
}

- (void)screenSetBackgroundImageFile:(NSString *)originalFilename {
    [_swiftState.terminalPolicyCoordinator screenSetBackgroundImageFile:originalFilename];
}

- (void)screenSetProfileProperties:(NSDictionary *)dict {
    [_swiftState.terminalPolicyCoordinator screenSetProfileProperties:dict];
}

- (void)screenSetBadgeFormat:(NSString *)base64Format {
    [_swiftState.terminalPolicyCoordinator handleScreenSetBadgeFormat:base64Format];
}

- (void)screenSetUserVar:(NSString *)kvpString {
    [_swiftState.terminalPolicyCoordinator screenSetUserVar:kvpString];
}

- (NSDictionary<NSNumber *, id> *)screenResetColorWithColorMapKey:(int)key
                                                       profileKey:(NSString *)profileKey
                                                             dark:(BOOL)dark {
    return [_swiftState.terminalPolicyCoordinator screenResetColorWithColorMapKey:key profileKey:profileKey dark:dark];
}

- (BOOL)screenSetColor:(NSColor *)color profileKey:(NSString *)profileKey {
    return [_colorOverrides setColor:color profileKey:profileKey];
}

- (void)screenSelectColorPresetNamed:(NSString *)name {
    [_swiftState.terminalPolicyCoordinator screenSelectColorPresetNamed:name];
}

- (void)screenSetCurrentTabColor:(NSColor *)color {
    [_swiftState.terminalPolicyCoordinator screenSetCurrentTabColor:color];
}

- (NSColor *)tabColor {
    return [self tabColorInProfile:_profile];
}

- (void)setTabColor:(NSColor *)color {
    [_colorOverrides setTabColor:color fromEscapeSequence:NO];
}

- (void)screenSetTabColorRedComponentTo:(CGFloat)color {
    [self screenSetCurrentTabColor:[PTYSessionColorOverrides tabColorByReplacingRed:color
                                                                            inColor:[self tabColor]]];
}

- (void)screenSetTabColorGreenComponentTo:(CGFloat)color {
    [self screenSetCurrentTabColor:[PTYSessionColorOverrides tabColorByReplacingGreen:color
                                                                              inColor:[self tabColor]]];
}

- (void)screenSetTabColorBlueComponentTo:(CGFloat)color {
    [self screenSetCurrentTabColor:[PTYSessionColorOverrides tabColorByReplacingBlue:color
                                                                             inColor:[self tabColor]]];
}

- (void)screenCurrentHostDidChange:(id<VT100RemoteHostReading>)host
                               pwd:(NSString *)workingDirectory
                 viaSSHIntegration:(BOOL)viaSSHIntegration {
    [_hostCoordinator hostDidChange:host directory:workingDirectory viaSSHIntegration:viaSSHIntegration];
}

- (void)offerToTurnOffFocusReportingRespectingSavedPreference:(VT100Terminal *)terminal {
    [_reportRecovery disableOrOffer:PTYSessionReportKindFocus inTerminal:terminal];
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
    [_swiftState.terminalPolicyCoordinator screenDidReceiveCustomEscapeSequenceWithParameters:parameters payload:payload];
}

- (iTermNaggingController *)naggingController {
    if (!_naggingController) {
        _naggingController = [[iTermNaggingController alloc] init];
        _naggingController.delegate = _swiftState.naggingCoordinator;
    }
    return _naggingController;
}

- (void)screenReportVariableNamed:(NSString *)name {
    [_swiftState.terminalPolicyCoordinator screenReportVariableNamed:name];
}

- (void)screenReportIconTitle {
    [self reportTerminalTitleForIcon:YES];
}

- (void)screenReportWindowTitle {
    [self reportTerminalTitleForIcon:NO];
}

- (void)screenReportCapabilities {
    [_swiftState.terminalPolicyCoordinator screenReportCapabilities];
}

- (VT100Capabilities)capabilities {
    const BOOL clipboardAccessAllowed = [iTermPreferences boolForKey:kPreferenceKeyAllowClipboardAccessFromTerminal];
    return [PTYSessionTerminalPolicyCoordinator capabilitiesWithClipboardAccessAllowed:clipboardAccessAllowed
                                                      treatAmbiguousWidthAsDoubleWidth:_treatAmbiguousWidthAsDoubleWidth
                                                                        unicodeVersion:_swiftState.terminalPolicyCoordinator.unicodeVersion];
}

- (VT100GridRange)screenRangeOfVisibleLines {
    return [_textview rangeOfVisibleLines];
}

- (void)screenSetPointerShape:(NSString *)pointerShape {
    [self applyTerminalPointerShape:pointerShape];
}

- (void)screenFoldRange:(NSRange)range {
    [_swiftState.terminalPolicyCoordinator screenFoldRange:range];
}

- (void)screenDidShiftLinesAtAbsLine:(long long)absLine
                                  by:(long long)delta
                                mark:(id<iTermWidthSavingMark>)mark
                              reason:(iTermLinesShiftedReason)reason
                       replacedRange:(NSRange)replacedRange
                           converter:(VT100GridCoord (^)(VT100GridCoord))converter {
    [_swiftState.displayCoordinator postLinesShiftedAtAbsLine:absLine
                                                           by:delta
                                                         mark:mark
                                                       reason:reason
                                                replacedRange:replacedRange
                                                    converter:converter];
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


- (void)setSuppressAllOutput:(BOOL)suppressAllOutput {
    [_swiftState.terminalPolicyCoordinator updateSuppressAllOutput:suppressAllOutput];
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

// MARK: - Directory Tracking Forwarding Properties

- (iTermVariableScope *)genericScope {
    return self.variablesScope;
}

- (NSString *)lastDirectory {
    return _directoryTracker.lastDirectory;
}

- (NSString *)lastLocalDirectory {
    return _directoryTracker.lastLocalDirectory;
}

- (NSString *)currentLocalWorkingDirectory {
    return _directoryTracker.currentLocalWorkingDirectory;
}

- (void)asyncCurrentLocalWorkingDirectory:(void (^)(NSString *pwd))completion {
    [_directoryTracker asyncCurrentLocalWorkingDirectoryWithCompletion:completion];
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

- (void)didUpdateCurrentDirectory:(NSString *)newPath {
    _directoryTracker.shouldExpectCurrentDirUpdates = YES;
    _conductor.currentDirectory = newPath;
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

// POTENTIALLY SLOW - AVOID CALLING!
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

- (void)screenDidDetectShell:(NSString *)shell {
    [_swiftState.terminalPolicyCoordinator screenDidDetectShell:shell];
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

- (BOOL)screenConfirmDownloadNamed:(NSString *)name canExceedSize:(NSInteger)limit {
    return [PTYSessionNaggingCoordinator confirmBigDownloadNamed:name
                                                   canExceedSize:limit
                                                          window:_view.window];
}

- (BOOL)screenConfirmDownloadAllowed:(NSString *)name
                                size:(NSInteger)size
                       displayInline:(BOOL)displayInline
                         promptIfBig:(BOOL *)promptIfBig {
    return [PTYSessionNaggingCoordinator confirmDownloadAllowedNamed:name
                                                                size:size
                                                       displayInline:displayInline
                                                         promptIfBig:promptIfBig
                                                          inputQueue:_swiftState.inputQueueCoordinator
                                                              window:_view.window];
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

- (void)screenApplicationKeypadModeDidChange:(BOOL)mode {
    self.variablesScope.applicationKeypad = mode;
}

- (void)screenRestoreColorsFromSlot:(VT100SavedColorsSlot *)slot {
    [_colorOverrides restoreColorsFromSlot:slot];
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
    [_swiftState.activityAndCadenceCoordinator handleScreenExecutorDidUpdate:update];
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

- (void)screenOpenURL:(NSURL *)url completion:(void (^)(void))completion {
    DLog(@"url=%@", url);
    [self.naggingController openURL:url];
    completion();
}

#pragma mark - iTermSessionViewDelegate

- (NSRect)sessionViewFrameForLegacyView {
    return [_swiftState.viewBridgeCoordinator sessionViewFrameForLegacyView];
}

- (CGFloat)sessionViewBottomMarginHeight {
    return [_textview excess];
}
- (CGFloat)sessionViewTransparencyAlpha {
    return _textview.transparencyAlpha;
}

- (void)sessionViewMouseEntered:(NSEvent *)event {
    [_swiftState.viewBridgeCoordinator sessionViewMouseEntered:event];
}

- (void)sessionViewMouseExited:(NSEvent *)event {
    [_swiftState.viewBridgeCoordinator sessionViewMouseExited:event];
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
    return [_swiftState.viewBridgeCoordinator textViewOrComposerIsFirstResponder];
}

- (void)textViewShowFindPanel {
    [self userInitiatedShowFindPanel];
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
    return [_swiftState.viewBridgeCoordinator sessionViewShouldUpdateSubviewsFramesAutomatically];
}

- (NSSize)sessionViewScrollViewWillResize:(NSSize)proposedSize {
    return [_swiftState.viewBridgeCoordinator sessionViewScrollViewWillResize:proposedSize];
}

// Ensure the wrapper is at least as tall as its enclosing scroll view. Mostly this goes unnoticed
// except in Monterey betas (see issue 9799) but it's the right thing to do regardless.
- (void)sessionViewScrollViewDidResize {
    [_swiftState.viewBridgeCoordinator sessionViewScrollViewDidResize];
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
    return [_swiftState.viewBridgeCoordinator textViewCoordRangeForCommandAndOutputAtMark:mark];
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
    [_swiftState.viewBridgeCoordinator textViewSaveArchive:location];
}

- (void)textViewSendCustomButtonCode:(int)code {
    [_swiftState.alertCoordinator textViewSendCustomButtonCode:code];
}

- (void)textViewToggleBufferInput {
    [self toggleBufferInput];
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
    [_swiftState.viewBridgeCoordinator sessionViewDidChangeWindow];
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

- (void)screenWillSynchronize {
}

- (void)screenDidSynchronize {
    [_swiftState.viewBridgeCoordinator screenDidSynchronize];
}

- (void)screenStartWrappedCommand:(NSString *)command channel:(NSString *)uid {
    [_swiftState.viewBridgeCoordinator screenStartWrappedCommand:command channel:uid];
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
    [_swiftState.viewBridgeCoordinator screenUpdateBlock:blockID action:action];
}

- (void)sendCommand:(NSString *)command {
    [_swiftState.composerCoordinator sendCommand:command];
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

#pragma mark - Wave 17 Coordinator Bridges

- (NSString *)reusableCookie {
    return [_cookie copy];
}

- (BOOL)hasInstantReplay {
    return _replay != nil;
}

- (NSUInteger)arrangementSSHState {
    return _sshState;
}

- (void)setArrangementSSHState:(NSUInteger)arrangementSSHState {
    _sshState = (iTermSSHState)arrangementSSHState;
}

- (NSDictionary *)arrangementSessionHotkeyDictionary {
    return [[[iTermSessionHotkeyController sharedInstance] shortcutForSession:self] dictionaryValue];
}

- (void)restoreArrangementSessionHotkeyDictionary:(NSDictionary *)shortcutDictionary {
    [[iTermSessionHotkeyController sharedInstance] setShortcut:[iTermShortcut shortcutWithDictionary:shortcutDictionary]
                                                    forSession:self];
    [self setSessionSpecificProfileValues:@{ KEY_SESSION_HOTKEY: shortcutDictionary }];
}

- (void)encodeKeyLabelsInto:(id<iTermEncoderAdapter>)encoder {
    [_keyLabelState encodeInto:encoder];
}

- (void)restoreKeyLabelsFromArrangement:(NSDictionary *)arrangement
                       updateStatusLine:(BOOL)updateStatusLine {
    [_keyLabelState restoreFrom:arrangement
               updateStatusLine:updateStatusLine
                     cursorLine:^int64_t {
        return [self keyLabelCursorLine];
    }];
}

- (NSArray<NSString *> *)overriddenArrangementFieldsWithReplacementProfile:(Profile *)replacementProfile {
    return [_profileOverrides arrangementFieldsForProfile:_profile replacement:replacementProfile];
}

- (void)encodeDirectoryTrackerArrangementWith:(id<iTermEncoderAdapter>)encoder {
    [_directoryTracker encodeArrangementWith:encoder];
}

- (void)restoreDirectoryTrackerFromArrangement:(NSDictionary *)arrangement {
    [_directoryTracker restoreFromArrangement:arrangement];
}

- (void)recordLastRemoteHostInDirectoryTracker:(id<VT100RemoteHostReading>)host {
    [_directoryTracker recordLastRemoteHost:host];
}

- (void)restoreShellCommandHistory:(NSArray *)commands {
    [_shellCommands restoreHistory:commands];
}

- (void)restoreTabStatus:(iTermSessionTabStatus *)tabStatus {
    _tabStatus = tabStatus;
    if (_tabStatus) {
        [[iTermSessionStatusController instance] tabStatusDidChange:_tabStatus];
    }
}

- (void)attachMetalGlueDataSourceToSessionView:(SessionView *)sessionView {
    sessionView.driver.dataSource = _metalGlue;
}

- (void)setPendingSSHJumps:(NSArray<iTermSSHReconnectionInfo *> *)jumps {
    _pendingJumps = [jumps mutableCopy];
}

- (void)setArchiveFlag:(BOOL)isArchive {
    _isArchive = isArchive;
}

- (void)setAbortBuryFlag:(BOOL)abortBury {
    _abortBury = abortBury;
}

- (void)setArrangementGUID:(NSString *)guid {
    _arrangementGUID = [guid copy];
}

- (void)adoptRestoredIdentityWithGUID:(NSString *)guid
                             stableID:(NSString *)stableID {
    self.guid = guid;
    if (stableID) {
        self.stableID = stableID;
    }
}

- (void)restoreCurrentRemoteHost:(id<VT100RemoteHostReading>)host
                             pwd:(NSString *)pwd {
    [self screenCurrentHostDidChange:host pwd:pwd viaSSHIntegration:NO];
}

#pragma mark - Wave 18 Coordinator Bridges

- (void)setEventTriggerForegroundJobAncestors:(NSArray<NSString *> *)ancestors {
    _eventTriggerEvaluator.foregroundJobAncestors = ancestors;
}

- (BOOL)profileOverridesContainsKey:(NSString *)key {
    return [_profileOverrides contains:key];
}

- (void)applyBackgroundImageProfile:(Profile *)profile {
    [_backgroundImageSource applyProfile:profile];
}

- (void)setTransparencyAffectsOnlyDefaultBackgroundColorFlag:(BOOL)value {
    [self setTransparencyAffectsOnlyDefaultBackgroundColor:value];
}

- (void)applyProfileEncoding:(NSStringEncoding)encoding
                termVariable:(NSString *)termVariable
              unicodeVersion:(NSInteger)unicodeVersion
                    terminal:(VT100Terminal *)terminal {
    [self setEncoding:encoding terminal:terminal];
    [self setTermVariable:termVariable terminal:terminal];
    [self setUnicodeVersion:unicodeVersion];
}

- (void)ensureAutomaticProfileSwitchingContext {
    if (!_apsContext) {
        _apsContext = [[iTermAutomaticProfileSwitchingSession alloc] initWithScope:self.variablesScope];
        _apsContext.delegate = self;
    }
}

- (void)recordLastResizeTimestamp:(NSTimeInterval)timestamp {
    self.lastResize = timestamp;
}

#pragma mark - Wave 21 Coordinator Bridges

- (BOOL)isSyntheticSession {
    return _synthetic;
}

- (BOOL)isInitializationFinished {
    return _initializationFinished;
}

- (TerminalFileDownload *)activeFileDownload {
    return self.download;
}

- (void)setExitedState:(BOOL)exited {
    [self setExited:exited];
}

- (void)clearConductorForRestart {
    if (_conductor) {
        [self removeChannelClientsForConductor:_conductor];
        _conductor.delegate = nil;
        _conductor = nil;
    }
}

- (void)assignFreshShell:(PTYTask *)shell withGUID:(NSString *)guid {
    self.guid = guid;
    self.shell = shell;
}

- (void)finishSessionTerminationPreClose {
    [_backgroundImageSource stopObservingRotation];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)removeSessionFromHotkeyController {
    [[iTermSessionHotkeyController sharedInstance] removeSession:self];
}

- (void)updateDebouncedPasswordInput {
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
}

- (void)recordExecutorOutputActivityWithNewOutput:(BOOL)recordNewOutput {
    if (![self haveResizedRecently]) {
        _lastOutputIgnoringOutputAfterResizing = [NSDate timeIntervalSinceReferenceDate];
    }
    if (recordNewOutput) {
        _newOutput = YES;
        if (_eventTriggerEvaluator.hasIdleTrigger || _eventTriggerEvaluator.hasActivityAfterIdleTrigger) {
            [_eventTriggerEvaluator outputReceived];
        }
    }
}

- (void)showSimpleWarningAnnouncement:(NSString *)message identifier:(NSString *)identifier {
    [self showSimpleWarningAnnouncment:message identifier:identifier];
}

- (void)handleFileReceiptEndedUnexpectedly {
    [self screenFileReceiptEndedUnexpectedly];
}

- (void)setCurrentForegroundJobProcessInfoFromCachedProvider {
    [self setCurrentForegroundJobProcessInfo:[self.sessionProcessInfoProvider cachedProcessInfoIfAvailable]];
}

- (void)stopContinuousTailFind {
    [_tailFindController stopContinuousTailFind];
}

- (void)saveUpdateDisplayCadenceLog {
    iTermPreciseTimerSaveLog([NSString stringWithFormat:@"%@: updateDisplay interval", _view.driver.identifier],
                             _cadenceController.histogram.stringValue);
}

- (void)pollTitleRefresh {
    [_swiftState.titleRefresh poll:self];
}

#pragma mark - Wave 25 Coordinator Bridges

- (TextViewWrapper *)textViewWrapper {
    return _wrapper;
}

- (void)setTextViewWrapper:(TextViewWrapper *)textViewWrapper {
    _wrapper = textViewWrapper;
}

- (NSColor *)sessionCursorGuideColor {
    return self.cursorGuideColor;
}

- (void)setSessionCursorGuideColor:(NSColor *)sessionCursorGuideColor {
    self.cursorGuideColor = sessionCursorGuideColor;
}

- (BOOL)sessionUseActivePaneBorder {
    return self.useActivePaneBorder;
}

- (void)setSessionUseActivePaneBorder:(BOOL)sessionUseActivePaneBorder {
    self.useActivePaneBorder = sessionUseActivePaneBorder;
}

- (NSColor *)sessionActivePaneBorderColor {
    return self.activePaneBorderColor;
}

- (void)setSessionActivePaneBorderColor:(NSColor *)sessionActivePaneBorderColor {
    self.activePaneBorderColor = sessionActivePaneBorderColor;
}

- (BOOL)cursorGuideSettingHasChanged {
    return _cursorGuideSettingHasChanged;
}

- (void)setCursorGuideSettingHasChanged:(BOOL)cursorGuideSettingHasChanged {
    _cursorGuideSettingHasChanged = cursorGuideSettingHasChanged;
}

- (BOOL)promptStateAllowsAutoComposer {
    return _promptStateAllowsAutoComposer;
}

- (VT100MutableScreenConfiguration *)mutableScreenConfig {
    return _config;
}

- (BOOL)printerCanPrintWithoutRequest {
    return [_printer canPrintForRequest:NO];
}

- (BOOL)sessionClearScrollbackAllowed {
    return [self clearScrollbackAllowed];
}

- (BOOL)sessionSupportsOSC52 {
    return [self supportsOSC52];
}

- (BOOL)sessionIsRestartable {
    return self.isRestartable;
}

- (BOOL)sessionBellFlag {
    return _bell;
}

- (void)setSessionBellFlag:(BOOL)flag {
    _bell = flag;
}

- (void)attachMetalGlueToTextView:(PTYTextView *)textView {
    _metalGlue.textView = textView;
}

- (void)bindShellDelegateToTaskLifecycle {
    _shell.delegate = _taskLifecycle;
}

- (void)resetAntiIdleState {
    _antiIdleCode = 0;
    [_antiIdleTimer invalidate];
    _antiIdleTimer = nil;
}

- (void)offerTaskLifecycleRestart {
    [_taskLifecycle offerRestart];
}

- (void)selectProfileOverrides:(NSDictionary *)newProfile
                preservingName:(BOOL)preserveName
                  adjustWindow:(BOOL)adjustWindow {
    [_profileOverrides selectProfile:newProfile
                          forSession:self
                      preservingName:preserveName
                        adjustWindow:adjustWindow];
}

- (void)applyProfileToScreenConfig:(VT100MutableScreenConfiguration *)config
                              dark:(BOOL)dark {
    [config applyProfile:_profile ?: @{}
                    name:[self profileName]
                    dark:dark
                triggers:_eventTriggerEvaluator];
}

- (BOOL)shouldAlertForConfiguration {
    return [self shouldAlert];
}

- (void)themeDidChange:(NSNotification *)notification {
    [self updateAppearanceForMinimalTheme];
}

#pragma mark - Wave 29 Coordinator Bridges

- (BOOL)isProfileInitialized {
    return _profileInitialized;
}

- (NSString *)arrangementGUIDValue {
    return _arrangementGUID;
}

- (NSTimeInterval)lastResizeTimestamp {
    return _lastResize;
}

- (BOOL)sessionClearScrollbackAllowedDirect {
    return [self clearScrollbackAllowed];
}

- (void)attachMetalGlueDataSourceToView:(SessionView *)view useMetal:(BOOL)useMetal {
    [view setUseMetal:useMetal dataSource:_metalGlue];
}

- (void)setSessionTmuxPaused:(BOOL)paused allowAutomaticUnpause:(BOOL)allow {
    [self setTmuxPaused:paused allowAutomaticUnpause:allow];
}

- (void)makeDropDownComposerFirstResponder {
    [_composerManager makeDropDownComposerFirstResponder];
}

- (void)resetSessionNameTitleComponentsBridge {
    [self resetSessionNameTitleComponents];
}

- (void)setTmuxModeValue:(PTYSessionTmuxMode)tmuxMode {
    self.tmuxMode = tmuxMode;
}

- (void)drawMetalFrameAsynchronouslyWithCompletion:(void (^)(BOOL ok))completion {
    [_view.driver drawAsynchronouslyInView:_view.metalView completion:completion];
}

- (NSEdgeInsets)textViewEdgeInsets {
    return [PTYSessionDisplayCoordinator textViewEdgeInsetsForContainerSize:_view.frame.size
                                                                 innerFrame:_view.scrollview.frame];
}

// Required protocol forwarders (SessionTitleTarget, iTermSessionViewDelegate, iTermFindDriverDelegate, PTYTextViewDelegate).
- (void)updateTitleWithProcessInfo:(iTermProcessInfo *)processInfo {
    [_swiftState.terminalPolicyCoordinator updateTitleWithProcessInfo:processInfo];
}
- (CGFloat)desiredRightExtra {
    return [PTYSessionGeometryAndBindingsCoordinator desiredRightExtraForProfile:self.profile session:self];
}
- (void)pasteString:(NSString *)aString {
    [self pasteString:aString flags:0];
}
- (void)pasteStringWithoutBracketing:(NSString *)theString {
    [self pasteString:theString flags:kPTYSessionPasteBracketingDisabled];
}
- (void)writeStringWithLatin1Encoding:(NSString *)string {
    [self writeTask:string encoding:NSISOLatin1StringEncoding forceEncoding:YES canBroadcast:YES reporting:NO];
}
- (void)writeTask:(NSString *)string {
    [self writeTask:string encoding:_screen.terminalEncoding forceEncoding:NO canBroadcast:YES reporting:NO];
}
- (void)launchProfileInCurrentTerminal:(Profile *)profile withURL:(NSString *)url {
    [PTYSessionGeometryAndBindingsCoordinator launchProfileInCurrentTerminal:profile withURL:url];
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

- (void)updateSessionHotkeyForProfile:(Profile *)profile {
    NSDictionary *shortcutDictionary = [iTermProfilePreferences objectForKey:KEY_SESSION_HOTKEY inProfile:profile];
    iTermShortcut *shortcut = [iTermShortcut shortcutWithDictionary:shortcutDictionary];
    [[iTermSessionHotkeyController sharedInstance] setShortcut:shortcut forSession:self];
}

- (void)orderWindowForSessionReveal {
    NSWindowController<iTermWindowController> *terminal = [_delegate realParentWindow];
    iTermController *controller = [iTermController sharedInstance];
    BOOL isHotKey = [terminal isHotKeyWindow];
    iTermHotkeyWindowType hotkeyWindowType = iTermHotkeyWindowTypeNone;
    if (isHotKey) {
        DLog(@"Showing hotkey window");
        iTermProfileHotKey *hotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:(PseudoTerminal *)terminal];
        [[iTermHotKeyController sharedInstance] showWindowForProfileHotKey:hotKey url:nil];
        hotkeyWindowType = hotKey.hotkeyWindowType;
    } else if (terminal) {
        DLog(@"Making window current");
        [controller setCurrentTerminal:(PseudoTerminal *)terminal];
        DLog(@"Making window key and ordering front");
        [[terminal window] makeKeyAndOrderFront:self];
    } else {
        DLog(@"No window to focus for %@", self);
    }
    if ([PTYSessionGeometryAndBindingsCoordinator shouldActivateAppForSessionRevealWithIsHotKeyWindow:isHotKey
                                                                                      hotkeyWindowType:hotkeyWindowType]) {
        DLog(@"Activate the app");
        [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
    }
}

- (void)tryOpenStringAsURL:(NSString *)selection {
    NSURL *url =
    [NSURL URLWithUserSuppliedString:[selection stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
    if (url) {
        [self openURL:url];
        return;
    }
    DLog(@"Beep: bad url %@", selection);
    NSBeep();
}

+ (void)selectMenuItem:(NSString *)theName {
    NSArray *parts = [theName componentsSeparatedByString:@"\n"];
    NSString *title = parts.firstObject;
    NSString *identifier = parts.count > 1 ? parts[1] : nil;
    if (![NSApp.mainMenu it_selectMenuItemWithTitle:title identifier:identifier]) {
        DLog(@"Beep: failed to find menu item with title %@ and identifier %@", title, identifier);
        NSBeep();
    }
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

- (void)revealSelection:(iTermSelection *)selection {
    [_textview setSelection:selection];
    [_textview scrollToSelection];
}

#pragma mark - Wave 32 Coordinator Bridges

- (BOOL)promptStateAllowsAutoComposerFlag {
    return _promptStateAllowsAutoComposer;
}

- (void)setPromptStateAllowsAutoComposerFlag:(BOOL)flag {
    _promptStateAllowsAutoComposer = flag;
}

- (NSArray<ScreenCharArray *> *)desiredComposerPrompt {
    return _desiredComposerPrompt;
}

- (void)setDesiredComposerPrompt:(NSArray<ScreenCharArray *> *)prompt {
    _desiredComposerPrompt = [prompt copy];
}

- (BOOL)treatAmbiguousWidthAsDoubleWidthFlag {
    return _treatAmbiguousWidthAsDoubleWidth;
}

- (void)setTreatAmbiguousWidthAsDoubleWidthFlag:(BOOL)flag {
    _treatAmbiguousWidthAsDoubleWidth = flag;
}

- (iTermTailFindController *)existingTailFindController {
    return _tailFindController;
}

- (BOOL)composerManagerIsAutoComposer {
    return _composerManager.isAutoComposer;
}

- (BOOL)composerManagerDropDownVisible {
    return _composerManager.dropDownComposerViewIsVisible;
}

- (BOOL)composerManagerDropDownIsFirstResponder {
    return [_composerManager dropDownComposerIsFirstResponder];
}

- (BOOL)hasEventTriggerProgressBarChanged {
    return _eventTriggerEvaluator.hasProgressBarChangedTrigger;
}

- (void)updateComposerManagerFont {
    [_composerManager updateFont];
}

- (void)sendTmuxPaneForegroundReport {
    [self sendTmuxPaneForeground:YES background:NO];
}

- (void)setBackgroundImagePathValue:(NSString *)path {
    [self setBackgroundImagePath:path];
}

- (void)writeLatin1EncodedDataBridge:(NSData *)data broadcastAllowed:(BOOL)broadcast reporting:(BOOL)reporting {
    [self writeLatin1EncodedData:data broadcastAllowed:broadcast reporting:reporting];
}

- (BOOL)permissionToReportVariableNamed:(NSString *)name {
    return [self.naggingController permissionToReportVariableNamed:name];
}

- (void)applyColorPresetNamed:(NSString *)name {
    [_colorOverrides applyPresetWithBaseKeys:[ProfileModel colorKeysWithModes:NO] apply:^{
        [self setColorsFromPresetNamed:name];
    }];
}

- (NSDictionary<NSNumber *, id> *)resetColorWithProfileKey:(NSString *)profileKey
                                               colorMapKey:(int)key
                                                      dark:(BOOL)dark {
    if ([_colorOverrides resetColorWithProfileKey:profileKey]) {
        return @{};
    }
    return [self resetColorWithKey:key fromProfile:self.originalProfile profileKey:profileKey dark:dark];
}

- (void)setColorOverridesTabColor:(NSColor *)color fromEscapeSequence:(BOOL)fromEscapeSequence {
    [_colorOverrides setTabColor:color fromEscapeSequence:fromEscapeSequence];
}

- (void)fireCustomEscapeSequenceTriggerWithIdentifier:(NSString *)identifier payload:(NSString *)payload {
    if (_eventTriggerEvaluator.hasCustomEscapeSequenceTrigger) {
        iTermEventCustomEscapeSequenceInfo *info = [[iTermEventCustomEscapeSequenceInfo alloc] initWithIdentifier:identifier
                                                                                                          payload:payload];
        [_eventTriggerEvaluator customEscapeSequenceWithInfo:info];
    }
}

- (void)notifyShellCommandsPromptStarted {
    [_shellCommands promptStarted];
}

- (void)clearTabStatusBridge {
    [self clearTabStatus];
}

- (void)unblockPasteHelper {
    [_pasteHelper unblock];
}

- (void)notifyShellCommandsPromptEnded {
    [_shellCommands promptEnded];
}

- (void)firePromptDetectedTriggerIfNeeded {
    if (_eventTriggerEvaluator.hasPromptDetectedTrigger) {
        [_eventTriggerEvaluator promptDetected];
    }
}

- (void)setComposerHaveShellProvidedText:(BOOL)value {
    _composerManager.haveShellProvidedText = value;
}

- (NSInteger)currentInputQueueGeneration {
    return _swiftState.inputQueueCoordinator.generation;
}

- (BOOL)shouldAcceptFileDownloadGeneration:(NSInteger)generation {
    return [_swiftState.inputQueueCoordinator acceptsInputForGeneration:generation];
}

- (void)setDownloadObject:(TerminalFileDownload *)download {
    self.download = download;
}

- (void)notifyNaggingControllerDidFinishDownload {
    [_naggingController didFinishDownload];
}

- (id)currentCopyModeState {
    if (_modeHandler.mode == iTermSessionModeCopy) {
        return [iTermCopyModeState castFrom:_modeHandler.copyModeHandler.state];
    }
    return nil;
}

- (void)saveArchiveToLocation:(iTermSavePanelItem *)location term:(PseudoTerminal *)term {
    [self saveArchiveTo:location term:term];
}

- (void)fireProgressBarChangedTriggerWithAppeared:(BOOL)appeared {
    [_eventTriggerEvaluator progressBarChangedWithAppeared:appeared];
}

- (void)startChannelClientWithCommand:(NSString *)command uid:(NSString *)uid {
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

- (void)resetComposerManager {
    [_composerManager reset];
}

- (void)dismissComposerManagerNotAnimated {
    [self.composerManager dismissAnimated:NO];
}

- (void)insertTextIntoComposerManager:(NSString *)text {
    [_composerManager insertText:text];
}

- (void)updateComposerManagerFrame {
    [_composerManager updateFrame];
}

- (BOOL)dismissComposerManager {
    return [_composerManager dismiss];
}

- (void)expireNonASCIIGlyphsOnMetalDriver {
    [_view.driver expireNonASCIIGlyphs];
}

- (NSTimeInterval)antiIdlePeriodValue {
    return _antiIdlePeriod;
}

- (int)antiIdleCodeValue {
    return _antiIdleCode;
}

- (long long)keyLabelStatusChangedAbsLine {
    return _keyLabelState.statusChangedAbsLine;
}

- (void)showAdvancedPasteWithZeroFlags {
    [_pasteHelper showAdvancedPasteWithFlags:0];
}

- (void)resetTaskLifecycleExecDidFail {
    _taskLifecycle.execDidFail = NO;
}

- (void)resetTabStatusObject {
    _tabStatus = nil;
}

- (NSString *)popNameControllerWindowTitle {
    return [_nameController popWindowTitle];
}

- (NSString *)popNameControllerIconTitle {
    return [_nameController popIconTitle];
}

- (void)setExitedValue:(BOOL)exited {
    [self setExited:exited];
}

- (void)deferEnablingSessionNameTitleComponentBridge {
    [self deferEnablingSessionNameTitleComponent];
}

#pragma mark - Wave 37 Coordinator Bridges

- (void)markInitializationFinished {
    _initializationFinished = YES;
}

- (void)pollDirectoryTracker {
    [_directoryTracker poll];
}

- (nullable id)currentTaskLifecycleToken {
    return _taskLifecycle;
}

- (BOOL)isCurrentTaskLifecycleToken:(nullable id)token {
    return _taskLifecycle == token;
}

- (void)remarryProfileOverridesWithNilOriginal {
    [_profileOverrides remarryWithOriginal:nil];
}

- (BOOL)metalDriverCapturingDebugInfo {
    return _view.driver.captureDebugInfoForNextFrame;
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

- (NSTimeInterval)lastOutputIgnoringOutputAfterResizingValue {
    return _lastOutputIgnoringOutputAfterResizing;
}

- (BOOL)keyReportingDetectorCommandDidEndWithFlags:(VT100TerminalKeyReportingFlags)flags {
    return [_shellCommands.keyReportingDetector commandDidEndWithKeyReportingFlags:flags];
}

- (void)removeSessionFromDelegateAndClearDelegate {
    [_delegate sessionRemoveSession:self];
    _delegate = nil;
}

- (void)setTmuxControllerFromGateway:(nullable TmuxController *)controller {
    _tmuxController = controller;
}

@end
