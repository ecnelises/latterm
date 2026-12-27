#import "PTYTab.h"
#import "FakeWindow.h"
#import "ITAddressBookMgr.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermArrangementKeys.h"
#import "iTermApplicationDelegate.h"
#import "iTermController.h"
#import "iTermExpressionEvaluator.h"
#import "iTermFlexibleView.h"
#import "iTermMoveTabToWindowBuiltInFunction.h"
#import "iTermNotificationController.h"
#import "iTermObject.h"
#import "iTermPowerManager.h"
#import "iTermPreferenceDidChangeNotification.h"
#import "iTermPreferences.h"
#import "iTermPresentationController.h"
#import "iTermProfilePreferences.h"
#import "iTermSwiftyString.h"
#import "iTermSwiftyStringGraph.h"
#import "iTermTmuxLayoutBuilder.h"
#import "iTermUserDefaults.h"
#import "iTermVariableReference.h"
#import "iTermVariableScope.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope+Tab.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSView+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSView+RecursiveDescription.h"
#import "PreferencePanel.h"
#import "ProfileModel.h"
#import "ProfilesWindowPreferencesViewController.h"
#import "TerminalTabBarView.h"
#import "PSMTabStyle.h"
#import "PTYNoteViewController.h"
#import "PTYScrollView.h"
#import "PTYSession.h"
#import "PTYTab+Scripting.h"
#import "SessionView.h"
#import "SolidColorView.h"
#import "TmuxController.h"
#import "TmuxDashboardController.h"
#import "TmuxGateway.h"
#import "TmuxLayoutParser.h"
#import "iTermTmuxOptionMonitor.h"
#import "VT100GridTypes.h"
#import "VT100ScreenMutableState.h"
#import "WindowControllerInterface.h"

#define PtyLog DLog

NSString *const iTermTabDidChangeWindowNotification = @"iTermTabDidChangeWindowNotification";
NSString *const iTermSessionBecameKey = @"iTermSessionBecameKey";
NSString *const iTermCurrentSessionDidChange = @"iTermCurrentSessionDidChange";

// Constants for saved window arrangement keys.
NSString *const TAB_ARRANGEMENT_ROOT = @"Root";
NSString *const TAB_ARRANGEMENT_VIEW_TYPE = @"View Type";
NSString *const VIEW_TYPE_SPLITTER = @"Splitter";
NSString *const VIEW_TYPE_SESSIONVIEW = @"SessionView";
NSString *const SPLITTER_IS_VERTICAL = @"isVertical";
NSString *const TAB_ARRANGEMENT_SPLITTER_FRAME = @"frame";
NSString *const TAB_ARRANGEMENT_SPLITTER_ID = @"Splitter ID";
NSString *const TAB_ARRANGEMENT_SESSIONVIEW_FRAME = @"frame";
NSString *const TAB_X = @"x";
NSString *const TAB_Y = @"y";
NSString *const TAB_WIDTH = @"width";
NSString *const TAB_HEIGHT = @"height";
NSString *const SUBVIEWS = @"Subviews";
NSString *const TAB_ARRANGEMENT_SESSION = @"Session";
NSString *const TAB_ARRANGEMENT_IS_ACTIVE = @"Is Active";
NSString *const TAB_ARRANGEMENT_ID = @"ID";  // only for maximize/unmaximize
NSString *const TAB_ARRANGEMENT_IS_MAXIMIZED = @"Maximized";
NSString *const TAB_ARRANGEMENT_TMUX_WINDOW_PANE = @"tmux window pane";
static NSString* TAB_ARRANGEMENT_COLOR = @"Tab color";  // DEPRECATED - Each PTYSession has its own tab color now
NSString *const TAB_ARRANGEMENT_TITLE_OVERRIDE = @"Title Override";
NSString *const TAB_GUID = @"Tab GUID";
static NSString* TAB_ARRANGEMENT_PINNED = @"Pinned";

@interface PTYTab()<iTermObject>
@property(nonatomic, strong) NSMapTable<SessionView *, PTYSession *> *viewToSessionMap;
@end

@implementation PTYTab {
    int _activityCounter;

    // Not really unique because it starts at 0 when the app is relaunched
    int _uniqueId;

    // Actually globally unique but rarely used.
    NSString *_guid;

    // See kPTYTab*State constants above.
    int _tabNumberForItermSessionId;

    // Owning tab view item
    __weak NSTabViewItem* tabViewItem_;

    __weak NSWindowController<iTermWindowController> *realParentWindow_;  // non-nil only if parent is PseudoTerminal*. Implements optional methods of protocol.

    // The tab number that is observed by TerminalTabBarView.
    int objectCount_;

    // The icon to display in the tab. Observed by TerminalTabBarView.
    NSImage* icon_;

    TerminalTabActivity *_activity;

    // The root view of this tab. May be a SolidColorView for tmux tabs or the
    // same as root_ otherwise (the normal case).
    __weak NSView *tabView_;

    // If there is a flexible root view, this is set and is the tabview's view.
    // Otherwise it is nil.
    iTermFlexibleView *flexibleView_;

    // The root of a tree of split views whose leaves are SessionViews. The root is the view of the
    // NSTabViewItem.
    //
    // NSTabView -> NSTabViewItem -> NSSplitView (root) -> ... -> SessionView -> PTYScrollView -> etc.
    NSSplitView* root_;

    TerminalPaneZoom *_paneZoom;
    TerminalTabTmuxCoordinator *_tmux;

    // This tab broadcasts to all its sessions?
    BOOL broadcasting_;

    iTermSwiftyString *_tabTitleOverrideSwiftyString;

    NSInteger _numberOfSplitViewDragsInProgress;

    // If YES then force metal off. Does a hard reset when changing screens.
    BOOL _bounceMetal;
    NSString *_temporarilyUnmaximizedSessionGUID;

    NSMutableArray<PTYSession *> *_sessionsWithDeferredFontChanges;
    iTermVariableScope<iTermTabScope> *_variablesScope;

    iTermBuiltInFunctions *_methods;
    BOOL _pinned;
}

@synthesize activeSession = activeSession_;
@synthesize broadcasting = broadcasting_;
@synthesize tabViewItem = tabViewItem_;
@synthesize lockedSession = lockedSession_;

+ (void)registerBuiltInFunctions {
    [iTermMoveTabToWindowBuiltInFunction registerBuiltInFunction];
    [MoveSessionBuiltInFunction registerBuiltInFunction];
    [MoveSessionToNewTabBuiltInFunction registerBuiltInFunction];
    [MoveSessionToNewWindowBuiltInFunction registerBuiltInFunction];
    [ApplyLayoutBuiltInFunction registerBuiltInFunction];
}

+ (NSSize)cellSizeForBookmark:(Profile *)bookmark {
    NSFont *font;

    font = [ITAddressBookMgr fontWithDesc:[bookmark objectForKey:KEY_NORMAL_FONT]
                         ligaturesEnabled:[iTermProfilePreferences boolForKey:KEY_ASCII_LIGATURES
                                                                    inProfile:bookmark]];
    const CGFloat hspace = [iTermProfilePreferences doubleForKey:KEY_HORIZONTAL_SPACING inProfile:bookmark];
    const CGFloat vspace = [iTermProfilePreferences doubleForKey:KEY_VERTICAL_SPACING inProfile:bookmark];
    return [PTYTextView charSizeForFont:font
                      horizontalSpacing:hspace
                        verticalSpacing:vspace];
}

+ (NSColor *)colorForHtmlName:(NSString *)name {
    if (!name || [name length] != 6) {
        return nil;
    }
    unsigned int i;
    NSScanner *scanner = [NSScanner scannerWithString:name];
    if (![scanner scanHexInt:&i] || !scanner.isAtEnd) {
        return nil;
    }
    CGFloat r = (i >> 16) & 0xff;
    CGFloat g = (i >> 8) & 0xff;
    CGFloat b = (i >> 0) & 0xff;
    return [NSColor colorWithCalibratedRed:r / 255.0
                                     green:g / 255.0
                                      blue:b / 255.0
                                     alpha:1.0];
}

+ (NSSize)sizeForTmuxWindowWithAffinity:(NSString *)affinity
                             controller:(TmuxController *)controller {
    return [TerminalTabTmuxCoordinator windowSizeForAffinity:affinity controller:controller];
}

#pragma mark - NSObject

- (instancetype)initWithSession:(PTYSession *)session
                   parentWindow:(NSWindowController<iTermWindowController> *)parentWindow {
    self = [super init];
    if (self) {
        PtyLog(@"PTYTab initWithSession - begin %p", self);
        [self commonInit];
        activeSession_ = session;
        [session setActivityCounter:@(_activityCounter++)];
        [[session view] setDimmed:NO];
        [self setRoot:[[PTYSplitView alloc] init]];
        PTYTab *oldTab = (PTYTab *)[session delegate];
        if (oldTab && [oldTab tmuxWindow] >= 0) {
            self.tmuxWindow = [oldTab tmuxWindow];
            [_tmux adoptStateFrom:oldTab->_tmux forTab:self];
        }
        if (parentWindow) {
            [self setParentWindow:parentWindow];
        }
        session.delegate = self;
        [root_ addSubview:[session view]];
        [self.viewToSessionMap setObject:session forKey:session.view];
        PtyLog(@"PTYTab initWithSession - end %p", self);
    }
    return self;
}

// This is used when restoring a window arrangement. A tree of splits and
// sessionviews is passed in but the sessionviews don't have sessions yet.
- (instancetype)initWithRoot:(NSSplitView *)root
                    sessions:(NSMapTable<SessionView *, PTYSession *> *)sessions {
    self = [super init];
    if (self) {
        PtyLog(@"PTYTab initWithRoot - begin %p", self);
        [self commonInit];
        [self setRoot:root];
        for (SessionView *sessionView in [self sessionViews]) {
            [self.viewToSessionMap setObject:[sessions objectForKey:sessionView] forKey:sessionView];
        }
        PtyLog(@"PTYTab initWithRoot - end %p", self);
    }
    return self;
}

- (void)commonInit {
    _activity = [[TerminalTabActivity alloc] init];
    _tmux = [[TerminalTabTmuxCoordinator alloc] init];
    _guid = [[NSUUID UUID] UUIDString];
    self.viewToSessionMap = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPersonality
                                                      valueOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPersonality
                                                          capacity:1];
    _tabNumberForItermSessionId = -1;
    _variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextTab
                                                   owner:self];
    _variables.primaryKey = @"id";
    _userVariables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextTab
                                                       owner:self];
    _userVariables.isUserWritable = YES;
    [self.variablesScope setValue:_userVariables forVariableNamed:@"user"];
    [self.variablesScope setValue:[iTermVariables globalInstance] forVariableNamed:iTermVariableKeyGlobalScopeName];
    [self.variablesScope setValue:[@(self.uniqueId) stringValue] forVariableNamed:iTermVariableKeyTabID];

    self.tmuxWindow = -1;
    _sessionsWithDeferredFontChanges = [[NSMutableArray alloc] init];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_refreshLabels:)
                                                 name:kUpdateLabelsNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateUseMetal)
                                                 name:iTermPowerManagerStateDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(metalSettingsDidChange:)
                                                 name:iTermMetalSettingsDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxDidFetchSetTitlesStringOption:)
                                                 name:kTmuxControllerDidFetchSetTitlesStringOption
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(annotationVisibilityDidChange:)
                                                 name:iTermAnnotationVisibilityDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_refreshLabels:)
                                                 name:iTermShowSessionStatusInTabSubtitleDidChange
                                               object:nil];
    [iTermPreferenceDidChangeNotification subscribe:self selector:@selector(preferenceDidChange:)];
    _tabTitleOverrideSwiftyString = [[iTermSwiftyString alloc] initWithScope:self.variablesScope
                                                                  sourcePath:iTermVariableKeyTabTitleOverrideFormat
                                                             destinationPath:iTermVariableKeyTabTitleOverride
                                                          sideEffectsAllowed:NO];
    __weak __typeof(self) weakSelf = self;
    _tabTitleOverrideSwiftyString.observer = ^(NSString * _Nonnull newValue, NSError *error) {
        if (error) {
            return [NSString stringWithFormat:@"🐞 %@", error.localizedDescription];
        }
        [weakSelf updateTitleOverrideFromFormatVariable];
        return newValue;
    };
}

- (void)encodeWithCoder:(NSCoder *)coder {
    // NSTabViewItem called this in one crash. We don't have a decoder, but at least we can
    // avoid dying by implementing a do-nothing method. It doesn't seem to be common.
}

- (void)dealloc {
    // Post a notification
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermTabClosing"
                                                        object:self
                                                      userInfo:nil];
    PtyLog(@"PTYTab dealloc");
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_tmux invalidateTitleMonitor];
    for (SessionView *aView in _paneZoom.panes) {

        PTYSession* aSession = [self sessionForSessionView:aView];
        aSession.active = NO;
    }

    root_ = nil;
    flexibleView_ = nil;
}

- (NSString *)description {
    if (self.tmuxTab) {
        return [NSString stringWithFormat:@"<%@: %p label=%@ objectCount=%@ tmuxWindow=%@ tmuxController=%@>",
                NSStringFromClass([self class]),
                self,
                tabViewItem_.label,
                @(objectCount_),
                @(self.tmuxWindow),
                self.tmuxController];
    }
    return [NSString stringWithFormat:@"<%@: %p label=%@ objectCount=%@>",
            NSStringFromClass([self class]),
            self,
            tabViewItem_.label,
            @(objectCount_)];
}

#pragma mark - NSCopying

- (id)copyWithZone:(NSZone *)zone {
    RLog(@"Making a copy of tab %@", self);
    NSDictionary *arrangement = [self arrangementForDuplication];
    PTYTab *theCopy = [PTYTab tabWithArrangement:arrangement
                                           named:nil
                                      inTerminal:[self realParentWindow]
                                 hasFlexibleView:flexibleView_ != nil
                                         viewMap:nil
                                      sessionMap:nil
                                  tmuxController:_tmux.controller
                              partialAttachments:nil
                                reservedTabGUIDs:[NSSet set]
                                         options:nil];
    return theCopy;
}

#pragma mark - Everything else

- (void)setDelegate:(id<PTYTabDelegate>)delegate {
    _delegate = delegate;
    [self.variablesScope setValue:[delegate tabWindowVariables:self]
                 forVariableNamed:iTermVariableKeyTabWindow
                             weak:YES];
}

- (NSView *)rootView {
    return root_;
}

- (NSView *)realRootView {
    if (flexibleView_) {
        return flexibleView_;
    }
    return root_;
}

- (BOOL)useSeparateStatusbarsPerPane {
    if (![iTermPreferences boolForKey:kPreferenceKeySeparateStatusBarsPerPane]) {
        return NO;
    }
    if (self.tmuxTab) {
        return NO;
    }
    return YES;
}

- (BOOL)updatePaneTitles {
    return [TerminalTabPresentation updatePaneChromeInTab:self
                                                 sessions:[self sessions]
                                                isTmuxTab:self.isTmuxTab
                                           showTitlesPref:[iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles]
                                     showTitlesSinglePane:[iTermPreferences boolForKey:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane]
                                separateStatusBarsPerPane:[self useSeparateStatusbarsPerPane]
                                        statusBarPosition:[iTermPreferences unsignedIntegerForKey:kPreferenceKeyStatusBarPosition]];
}

// Applies -updatePaneTitles and, if it changed a session's dimensions on a tmux tab, renegotiates
// the window size with the server. Per-session decoration changes (title bar, workgroups toolbar)
// alter how many rows fit and tmux owns pane sizes, so it must be told. `reason` is for logging.
- (void)updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:(NSString *)reason {
    if ([self updatePaneTitles] && [self isTmuxTab]) {
        DLog(@"PTYTab %@ triggering windowDidResize", reason);
        [_tmux.controller windowDidResize:realParentWindow_];
    }
}

- (void)numberOfSessionsDidChange {
    [self updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:@"numberOfSessionsDidChange"];
    [self updateSessionOrdinals];
    [realParentWindow_ invalidateRestorableState];
    if (self.isBroadcasting) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermBroadcastDomainsDidChangeNotification object:nil];
    }
    // A session can join or leave the tab
    // while already carrying a status (closed, moved between tabs, reparented
    // by a workgroup, restored from an arrangement, …) without any such change,
    // which would leave the tab showing a stale or missing status. All of those
    // paths funnel through here, so recompute from the current sessions.
    [self updateAggregatedTabStatus];
    [_delegate numberOfSessionsDidChangeInTab:self];
}

- (void)updateSessionOrdinals {
    [TerminalTabPresentation applySessionOrdinalsToSessions:[self orderedSessions]];
}

- (int)uniqueId {
    static int gNextId;
    if (!_uniqueId) {
        _uniqueId = ++gNextId;
    }
    return _uniqueId;
}

- (PTYSession *)sessionForSessionView:(SessionView *)sessionView {
    return [self.viewToSessionMap objectForKey:sessionView];
}

- (NSRect)absoluteFrame {
    NSRect result;
    result.origin = [root_ convertPoint:NSMakePoint(0, 0) toView:nil];
    result.origin = [[root_ window] convertPointToScreen:result.origin];
    result.size = [root_ frame].size;
    return result;
}

- (NSString *)tabBarLabel {
    // Refresh from the resolved tab title, preserving manual overrides.
    NSString *title = self.title ?: [[self activeSession] name];
    return [self stringByAppendingSubtitleForActiveSession:title];
}

- (NSString *)stringByAppendingSubtitleForActiveSession:(NSString *)title {
    return [TerminalTabPresentation tabBarLabelWithTitle:title
                                                subtitle:self.activeSession.subtitle
                                              statusText:_activity.status.statusText
                                    showStatusInSubtitle:iTermUserDefaults.showSessionStatusInTabSubtitle];
}

- (void)_refreshLabels:(id)sender {
    if ([self activeSession]) {
        [tabViewItem_ setLabel:[self tabBarLabel]];
        [self.parentWindow setWindowTitle];
    }
}

- (void)setBell:(BOOL)flag {
    PtyLog(@"setBell:%d", (int)flag);
    if (flag) {
        [self setState:kPTYTabBellState reset:0];
    } else {
        [self setState:0 reset:kPTYTabBellState];
    }
}

- (void)setState:(NSUInteger)flagsToSet reset:(NSUInteger)flagsToReset {
    NSUInteger before = _state;
    _state |= flagsToSet;
    _state &= ~flagsToReset;
    if (_state != before) {
        DLog(@"Set state of %@ from %@ to %@", self, @(before), @(_state));
        [self updateIcon];
        [_delegate tab:self didChangeToState:_state];
    }
}

- (void)updateIcon {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    NSImage *icon = [TerminalTabPresentation iconForStatus:_activity.status
                                                 prominent:_activity.prominent
                                                     state:_state
                                    showNewOutputIndicator:[iTermPreferences boolForKey:kPreferenceKeyShowNewOutputIndicator]
                                                appearance:self.realParentWindow.window.effectiveAppearance
                                         preferredTabStyle:preferredStyle];
    [self setIcon:icon];
}

- (void)nameOfSession:(PTYSession *)session didChangeTo:(NSString*)newName {
    if ([self activeSession] == session) {
        [self updateTabTitleForCurrentSessionName:newName];
    }
}

- (void)updateTabTitleForCurrentSessionName:(NSString *)newName {
    NSString *value = [TerminalTabPresentation resolvedTitleWithOverride:self.variablesScope.tabTitleOverride
                                                             sessionName:newName
                                                     fallbackSessionName:self.activeSession.name
                                                                 tmuxTab:self.tmuxTab
                                                          tmuxWindowName:[self.variablesScope valueForVariableName:iTermVariableKeyTabTmuxWindowName]
                                                              tmuxPrefix:[iTermAdvancedSettingsModel tmuxTitlePrefix]];
    [self.variablesScope setValue:value forVariableNamed:iTermVariableKeyTabTitle];
    // Derive the label through -tabBarLabel rather than assembling it from `value`:
    // two derivations that can drift apart is how issue 13072 happened.
    [tabViewItem_ setLabel:[self tabBarLabel]];  // PSM uses bindings to bind the label to its title
    [self.realParentWindow tabTitleDidChange:self];
}

- (BOOL)isForegroundTab {
    return [[tabViewItem_ tabView] selectedTabViewItem] == tabViewItem_;
}

- (void)sessionDidChangeTmuxWindowNameTo:(NSString *)newName {
    [self setTmuxWindowName:newName];
}

- (void)makeActive {
    PTYSession *activeSession = [self activeSession];
    NSTabView *tabView = [self.realParentWindow tabView];
    if (tabView && [tabView indexOfTabViewItemWithIdentifier:self] == NSNotFound) {
        // E.g., tmux said its window became current just after the tab was closed here.
        // Selecting it would raise.
        RLog(@"Not making %@ active: its window's tab view no longer has it", self);
        return;
    }
    [tabView selectTabViewItemWithIdentifier:self];
    if ([self activeSession] != activeSession && [self.sessions containsObject:activeSession]) {
        [self setActiveSession:activeSession];
    }
}
- (void)willDeselectTab {
    RLog(@"willDeselectTab %@", self);
    for (PTYSession *session in self.sessions) {
        [session enclosingTabWillBeDeselected];
    }
}

- (void)didSelectTab {
    RLog(@"didSelectTab %@", self);
    if (_activity.prominent) {
        [_activity acknowledge];
        [self updateIcon];
    }
    [[iTermDockBadgeController sharedInstance] tabWasSelected:self];
    for (PTYSession *session in self.sessions) {
        [session enclosingTabDidBecomeSelected];
    }
    // A tab switch changes the focused session without changing any tab's
    // active pane, so setActiveSession: wouldn't otherwise register it. Stamp
    // the now-focused session (coalesced) for cross-window Open Quickly MRU.
    [[iTermFocusOrder sharedInstance] setNeedsUpdate];
}

- (void)sessionSelectContainingTab {
    [self makeActive];
}

- (BOOL)sessionInitiatedResize:(PTYSession *)session width:(int)width height:(int)height {
    FakeWindow *proxy = session.liveSessionWindow ?: [self sessionSyntheticSessionFor:session].liveSessionWindow;
    id<WindowControllerInterface> window = proxy ?: realParentWindow_;
    return [window sessionInitiatedResize:session width:width height:height];
}

- (void)addSession:(PTYSession *)session toRestorableSession:(iTermRestorableSession *)restorableSession {
    RLog(@"Add %@ to restorable session", session);
    NSArray *sessions = restorableSession.sessions ?: @[];
    restorableSession.sessions = [sessions arrayByAddingObject:session];
    restorableSession.terminalGuid = self.realParentWindow.terminalGuid;
    restorableSession.tabUniqueId = self.uniqueId;
    restorableSession.arrangement = self.arrangement;
    restorableSession.group = kiTermRestorableSessionGroupSession;
    [realParentWindow_ storeWindowStateInRestorableSession:restorableSession];
}

- (void)setActiveSession:(PTYSession *)session {
    [self setActiveSession:session updateActivityCounter:YES];
}

- (void)setActiveSession:(PTYSession *)session updateActivityCounter:(BOOL)updateActivityCounter {
    PtyLog(@"PTYTab setActiveSession:%p", session);
    if (activeSession_ &&  activeSession_ != session && [activeSession_ dvr]) {
        [realParentWindow_ closeInstantReplay:self orTerminateSession:NO];
    }
    BOOL changed = session != activeSession_;
    if (changed && updateActivityCounter) {
        [activeSession_ setActivityCounter:@(_activityCounter++)];
        [session setActivityCounter:@(_activityCounter++)];
    }
    activeSession_ = session;
    if (activeSession_ == nil) {
        [self recheckBlur];
        [self.variablesScope setValue:nil forVariableNamed:iTermVariableKeyTabCurrentSession];
        return;
    }
    // Recompute the title (and the label) before anything below observes the
    // change: -setWindowTitle reads it, and so do the iTermSessionBecameKey
    // observers and -[PseudoTerminal tabActiveSessionDidChange], which re-renders
    // the touch bar's tab labels. Issue 13072.
    if (changed) {
        [self updateTabPresentationAfterFocusChange];
    } else {
        [self updateTabTitle];
    }
    if (changed) {
        [self.parentWindow setWindowTitle];
        if ([realParentWindow_ currentTab] == self) {
            // If you set a textview in a non-current tab to the first responder and
            // then close that tab, it crashes with NSTextInput calling
            // -[PTYTextView respondsToSelector:] on a deallocated instance of the
            // first responder. This kind of hacky workaround keeps us from making
            // a invisible textview the first responder.
            [[realParentWindow_ window] makeFirstResponder:[session mainResponder]];
        }
        [realParentWindow_ setDimmingForSessions];
        // The active pane in this tab changed, so the focused session may have
        // changed. Stamp it (coalesced) for cross-window Open Quickly MRU. Not
        // gated on updateActivityCounter: even cmd-[/] navigation moves focus,
        // and focus order is what Open Quickly ranks by. The per-tab
        // _activityCounter above stays gated to preserve cmd-[/] toggling.
        [[iTermFocusOrder sharedInstance] setNeedsUpdate];
    }
    // TODO: It's dangerous to call refresh here because it causes side effects to run.
    // I need to audit every call to refresh and remove them all if possible.
    // I don't know why this one is here. It has been here since the beginning of time.
    /*
    for (PTYSession *aSession in [self sessions]) {
        [[aSession textview] refresh];
        [[aSession textview] requestDelegateRedraw];
    }
     */
    [self updateLabelAttributes];
    [self.variablesScope setValue:activeSession_.variables forVariableNamed:iTermVariableKeyTabCurrentSession];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBecameKey
                                                        object:activeSession_
                                                      userInfo:@{ @"changed": @(changed) }];
    // If the active session changed in the active tab in the key window then update the
    // focused state of all sessions in that window.
    if ([[self realParentWindow] currentTab] == self &&
        [[[self realParentWindow] window] isKeyWindow]) {
      for (PTYSession *aSession in [[self realParentWindow] allSessions]) {
        [aSession setFocused:(aSession == session)];
      }
    }

    // Update active pane borders for all sessions in this tab
    if (changed) {
        for (PTYSession *aSession in [self sessions]) {
            [aSession.view updateActivePaneBorder];
        }
    }

    [realParentWindow_ invalidateRestorableState];

    if (changed) {
        [[self realParentWindow] tabActiveSessionDidChange];
        [self.delegate tab:self
        setBackgroundImage:self.activeSession.backgroundImage
                      mode:self.activeSession.backgroundImageMode
           backgroundColor:self.activeSession.effectiveProcessedBackgroundColor];
    }

    [[self realParentWindow] updateTabColors];
    [self recheckBlur];

    [[NSNotificationCenter defaultCenter] postNotificationName:iTermCurrentSessionDidChange
                                                        object:activeSession_
                                                      userInfo:nil];
}

- (void)restoreActiveSessionFirstResponder {
    if (!activeSession_) {
        return;
    }
    if ([realParentWindow_ currentTab] != self) {
        // Don't make a non-current tab's textview the first responder.
        // See setActiveSession:updateActivityCounter: for the crash this
        // avoids.
        return;
    }
    [[realParentWindow_ window] makeFirstResponder:[activeSession_ mainResponder]];
}

- (void)sessionActivate:(PTYSession *)session {
    if (self.activeSession == session) {
        return;
    }
    const BOOL wasMaximized = self.isMaximized;
    if (wasMaximized) {
        [self unmaximize];
    }
    [self setActiveSession:session];
    if (wasMaximized) {
        [self maximize];
    }
}

// Do a depth-first search for a leaf with viewId==requestedId. Returns nil if not found under 'node'.
- (PTYSession *)sessionWithViewId:(int)viewId {
    for (SessionView *pane in [TerminalSplitTree panesInRoot:root_]) {
        if (pane.viewId == viewId) {
            return [self sessionForSessionView:pane];
        }
    }
    return nil;
}

- (TerminalPaneNavigation *)paneNavigation {
    return [[TerminalPaneNavigation alloc] initWithRoot:root_ zoom:_paneZoom map:self.viewToSessionMap];
}

- (NSArray *)orderedSessions {
    if (![iTermAdvancedSettingsModel navigatePanesInReadingOrder]) {
        return [TerminalPaneNavigation activityOrder:self.sessions];
    }
    if (_paneZoom) {
        return [_paneZoom.panesInReadingOrder mapWithBlock:^id(SessionView *pane) {
            return [self sessionForSessionView:pane];
        }];
    }
    return self.paneNavigation.readingOrder;
}

- (void)setActiveSessionPreservingMaximization:(PTYSession *)session {
    [self activatePickedSession:^PTYSession *{ return session; } updateActivityCounter:YES];
}

- (BOOL)sessionBelongsToHotkeyWindow:(PTYSession *)session {
    return [self.delegate tabBelongsToHotkeyWindow:self];
}

- (void)sessionSwapWithSessionInDirection:(int)direction {
    PTYSession *session = [self sessionInDirection:direction];
    if (session == self.activeSession || !session) {
        return;
    }
    [self swapSession:self.activeSession withSession:session];
}

- (PTYSession *)sessionInDirection:(int)offset {
    DLog(@"offset=%@", @(offset));
    NSArray *orderedSessions = [self orderedSessions];
    NSUInteger index = [orderedSessions indexOfObject:[self activeSession]];
    if (index == NSNotFound) {
        // Should not happen: the active session is always a registered pane, and
        // -orderedSessions re-derives sessions from the live SessionViews. Log
        // loudly if the maximized snapshot ever drifts out of sync again.
        RLog(@"sessionInDirection: activeSession %@ (guid=%@) not found in orderedSessions. "
             @"isMaximized=%@ activeIsTrackedPane=%@ activeKeyInSnapshot=%@ "
             @"orderedSessions=%@ sessions=%@ orderedSessionIDs=%@",
             self.activeSession, self.activeSession.guid, @(self.isMaximized),
             @([[self sessions] containsObject:self.activeSession]),
             @([_paneZoom.orderedIDs containsObject:[_paneZoom idForPane:self.activeSession.view]]),
             orderedSessions, [self sessions], _paneZoom.orderedIDs);
        return nil;
    }
    index = (index + orderedSessions.count + offset) % orderedSessions.count;
    return orderedSessions[index];
}

- (void)activateSessionInDirection:(int)offset {
    DLog(@"offset=%@", @(offset));
    [self unmaximizeTemporarilyAndActivate:^PTYSession *{
        return [self sessionInDirection:offset];
    }];
}

- (void)unmaximizeTemporarilyAndActivate:(PTYSession *(^)(void))sessionPicker {
    // Cycling through panes must leave their activity order intact.
    [self activatePickedSession:sessionPicker updateActivityCounter:NO];
}

- (void)activatePickedSession:(PTYSession *(NS_NOESCAPE ^)(void))picker
       updateActivityCounter:(BOOL)updateActivityCounter {
    const BOOL toggleZoom = self.isMaximized && self.activeSession.isTmuxClient;
    if (toggleZoom) {
        [self.activeSession toggleTmuxZoom];
    }
    PTYSession *session = picker();
    if (session) {
        if (self.isMaximized && session.view != root_.subviews.firstObject) {
            [root_ replaceSubview:root_.subviews.firstObject with:session.view];
            session.view.frame = root_.bounds;
        }
        [self setActiveSession:session updateActivityCounter:updateActivityCounter];
    }
    if (toggleZoom) {
        [self.activeSession toggleTmuxZoom];
    }
}

- (void)previousSession {
    [self activateSessionInDirection:-1];
}

- (void)nextSession {
    [self activateSessionInDirection:1];
}

- (int)indexOfSessionView:(SessionView*)sessionView {
    return [[self sessionViews] indexOfObject:sessionView];
}

- (NSWindowController<iTermWindowController> *)realParentWindow {
    return realParentWindow_;
}

- (NSColor *)flexibleViewColor {
    NSColor *backgroundColor = [self.activeSession.screen.colorMap colorForKey:kColorMapBackground];
    return [TerminalTabPresentation flexibleViewColorWithBackgroundColor:backgroundColor
                                                            transparency:self.activeSession.transparency
                                                         useTransparency:self.realParentWindow.useTransparency
                                                              fullScreen:[realParentWindow_ anyFullScreen]
                                                    useBlackInFullScreen:[iTermAdvancedSettingsModel useBlackFillerColorForTmuxInFullScreen]];
}

- (void)updateFlexibleViewColors {
    if (!flexibleView_) {
        return;
    }
    Profile *profile = [self.tmuxController profileForWindow:self.tmuxWindow];
    NSSize cellSize = [PTYTab cellSizeForBookmark:profile];
    NSColor *color = [TerminalTabPresentation flexibleViewEffectiveColorWithRootSize:root_.frame.size
                                                                        flexibleSize:flexibleView_.frame.size
                                                                            cellSize:cellSize
                                                                          fullScreen:[realParentWindow_ anyFullScreen]
                                                                             profile:profile
                                                                     useTransparency:[self.delegate tabShouldUseTransparency:self]
                                                                      darkAppearance:root_.effectiveAppearance.it_isDark
                                                                       fallbackColor:^NSColor * {
        return [self flexibleViewColor];
    }];
    [flexibleView_ setColor:color];
}

- (void)setParentWindow:(NSWindowController<iTermWindowController> *)theParent {
    // Parent holds a reference to us (indirectly) so we mustn't reference it.
    if (realParentWindow_ && theParent && realParentWindow_ != theParent) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermTabDidChangeWindowNotification object:self];
    }
    realParentWindow_ = theParent;
    [self updateFlexibleViewColors];
    for (PTYSession *session in self.sessions) {
        [session useTransparencyDidChange];
        [session didMoveSession];
    }
}

- (id<WindowControllerInterface>)parentWindow {
    return activeSession_.liveSessionWindow ?: realParentWindow_;
}

- (void)setLockedSession:(PTYSession*)lockedSession {
    PtyLog(@"PTYTab setLockedSession:%p", lockedSession);
    lockedSession_ = lockedSession;
}

- (void)setTabViewItem:(NSTabViewItem *)theTabViewItem {
    PtyLog(@"PTYTab setTabViewItem:%p", theTabViewItem);
    // The tab view item holds a reference to us. So we don't hold a reference to it.
    tabViewItem_ = theTabViewItem;
    if (theTabViewItem != nil) {
        // While Lion-restoring windows, there may be no active session.
        if ([self activeSession]) {
            [tabViewItem_ setLabel:[self tabBarLabel]];
        } else {
            [tabViewItem_ setLabel:@""];
        }
        [tabViewItem_ setView:tabView_];
    }
}

- (int)number {
    return [[tabViewItem_ tabView] indexOfTabViewItem:tabViewItem_];
}

- (int)tabNumber {
    return objectCount_;
}

- (NSImage *)psmTabGraphic {
    return self.activeSession.tabGraphic;
}

- (NSColor *)psmTabStatusSubtitleColor {
    if (!_activity.status.hasActiveStatus ||
        !_activity.status.hasStatusTextColor ||
        _activity.status.statusText.length == 0 ||
        !iTermUserDefaults.showSessionStatusInTabSubtitle) {
        return nil;
    }
    iTermSRGBColor c = _activity.status.statusTextColor;
    return [NSColor colorWithSRGBRed:c.r green:c.g blue:c.b alpha:1];
}

- (int)objectCount {
    return [iTermPreferences boolForKey:kPreferenceKeyHideTabNumber] ? 0 : objectCount_;
}

- (void)setObjectCount:(int)value {
    if (objectCount_ == value) {
        return;
    }
    objectCount_ = value;
    [_delegate tab:self didChangeObjectCount:self.objectCount];
}

- (NSImage *)icon {
    return icon_;
}

- (void)setIcon:(NSImage *)anIcon {
    icon_ = anIcon;
    [_delegate tab:self didChangeIcon:anIcon];
}

- (BOOL)isProcessing {
    return _activity.processing && !self.isForegroundTab && ![iTermPreferences hideTabActivityIndicator];
}

- (NSArray<PTYSession *> *)sessionsAtEdge:(NSRectEdge)edge {
    if (self.isMaximized) {
        return self.activeSession ? @[self.activeSession] : @[];
    }
    return [self.paneNavigation sessionsAtEdge:edge];
}

- (NSArray<PTYSession *> *)sessionsAtTop {
    return [self sessionsAtEdge:NSRectEdgeMinY];
}

- (NSArray<PTYSession *> *)sessionsAtLeft {
    return [self sessionsAtEdge:NSRectEdgeMinX];
}

- (NSArray<PTYSession *> *)sessionsAtRight {
    return [self sessionsAtEdge:NSRectEdgeMaxX];
}

- (NSArray<PTYSession *> *)sessionsAtBottom {
    return [self sessionsAtEdge:NSRectEdgeMaxY];
}

- (PTYSession *)neighborTowardEdge:(NSRectEdge)edge {
    if (!self.activeSession) {
        return nil;
    }
    return [self.paneNavigation neighborOf:self.activeSession toward:edge wrap:[iTermAdvancedSettingsModel wrapFocus]];
}

- (PTYSession *)selectPaneTowardEdge:(NSRectEdge)edge {
    PTYSession *target = [self neighborTowardEdge:edge];
    if (target) {
        [self setActiveSessionPreservingMaximization:target];
    }
    return target;
}

- (void)swapPaneTowardEdge:(NSRectEdge)edge {
    PTYSession *target = [self neighborTowardEdge:edge];
    if (target) {
        [self swapSession:self.activeSession withSession:target];
    }
}

- (void)updateLabelAttributes {
    const BOOL wasProcessing = _activity.processing;
    const PTYTabState activity = [_activity updateTab:self
                                           foreground:self.isForegroundTab
                                         broadcasting:realParentWindow_.broadcastMode != BROADCAST_OFF
                                         windowResize:realParentWindow_.lastResizeTime];
    const PTYTabState mask = kPTYTabDeadState | kPTYTabNewOutputState | kPTYTabIdleState;
    if (wasProcessing != _activity.processing) {
        [_delegate tab:self didChangeProcessingStatus:self.isProcessing];
    }
    [self setState:activity reset:mask & ~activity];
}

- (void)closeSession:(PTYSession *)session {
    [[self parentWindow] closeSession:session];
}

- (void)softCloseSession:(PTYSession *)session {
    [[self realParentWindow] softCloseSession:session];
}

- (void)terminateAllSessions {
    [self.sessions makeObjectsPerformSelector:@selector(terminate)];
}

- (NSArray<NSNumber *> *)windowPanes {
    NSArray *sessions = [self sessions];
    NSMutableArray *panes = [NSMutableArray array];
    for (PTYSession *session in sessions) {
        [panes addObject:@([session tmuxPane])];
    }
    return panes;
}

- (NSArray *)sessions {
    return [TerminalSplitTree sessionsInRoot:root_ zoom:_paneZoom map:self.viewToSessionMap];
}

- (NSArray<SessionView *> *)sessionViews {
    return _paneZoom ? _paneZoom.panes : [TerminalSplitTree panesInRoot:root_];
}

- (void)session:(PTYSession *)synthetic setLiveSession:(PTYSession *)live {
    // Restoring an arrangement already installed the visible pane.
    if (!live.view || synthetic == live || synthetic.liveSession) {
        return;
    }
    synthetic.liveSession = live;
    [self.viewToSessionMap setObject:live forKey:live.view];
    if (synthetic == activeSession_) {
        [self restoreActiveSessionFirstResponder];
    }
}

- (BOOL)installSyntheticSession:(PTYSession *)synthetic replacing:(PTYSession *)live {
    return [self exchangeSession:live withSession:synthetic restoring:NO];
}

- (BOOL)showLiveSession:(PTYSession *)live inPlaceOf:(PTYSession *)synthetic {
    return [self exchangeSession:synthetic withSession:live restoring:YES];
}

- (BOOL)exchangeSession:(PTYSession *)outgoing withSession:(PTYSession *)incoming restoring:(BOOL)restoring {
    FakeWindow *pending = restoring ? outgoing.liveSessionWindow : nil;
    if (!outgoing || !incoming ||
        ![TerminalPaneReplacement exchange:outgoing withSession:incoming restoring:restoring
                                       root:root_ zoom:_paneZoom map:self.viewToSessionMap]) {
        DLog(@"Ignoring stale pane replacement %@ -> %@", outgoing, incoming);
        return NO;
    }
    const BOOL focused = activeSession_ == outgoing;
    if (focused) {
        activeSession_ = incoming;
    }
    if (restoring) {
        [pending rejoin:realParentWindow_];
    } else {
        [incoming.nameController setNeedsUpdate];
        [incoming updateDisplayBecause:@"installing synthetic pane"];
    }
    [TerminalPaneReplacement refit:incoming inTab:self];
    if (focused) {
        [self restoreActiveSessionFirstResponder];
        [self updateTabPresentationAfterFocusChange];
    } else {
        [self updateAggregatedTabStatus];
    }
    return YES;
}

- (int)tabNumberForItermSessionId {
    if (_tabNumberForItermSessionId != -1) {
        return _tabNumberForItermSessionId;
    }

    NSMutableSet *tabNumbersInUse = [NSMutableSet set];
    for (PTYTab *tab in realParentWindow_.tabs) {
        [tabNumbersInUse addObject:@(tab->_tabNumberForItermSessionId)];
    }
    int i = objectCount_ - 1;
    int next = 0;
    while ([tabNumbersInUse containsObject:@(i)]) {
        i = next;
        next++;
    }
    _tabNumberForItermSessionId = i;
    return i;
}


- (void)_dumpView:(__kindof NSView *)view withPrefix:(NSString *)prefix {
    if ([view isKindOfClass:[SessionView class]]) {
        PtyLog(@"%@%@", prefix, NSStringFromSize(view.frame.size));
    } else {
        NSSplitView* sv = view;
        for (NSView *v in [sv subviews]) {
            [self _dumpView:v withPrefix:[NSString stringWithFormat:@"  %@", prefix]];
        }
    }
}

- (void)dump {
    for (NSView *v in [root_ subviews]) {
        [self _dumpView:v withPrefix:@""];
    }
}

- (void)checkInvariants:(NSString *)when {
    NSString *error = [TerminalSplitTree validationErrorInRoot:root_];
    ITCriticalError(!error, @"%@ %@", when, error);
}

- (void)fitSubviewsToRoot {
    // Make SessionViews full-size.
    [root_ adjustSubviews];

    // Make scrollbars the right size and put them at the tops of their session views.
    for (PTYSession *theSession in [self sessions]) {
        NSSize theSize = [theSession idealScrollViewSizeWithStyle:[self.parentWindow scrollerStyle]];
        [[theSession.view scrollview] setFrame:NSMakeRect(0,
                                                          0,
                                                          theSize.width,
                                                          theSize.height)];
        [[theSession view] updateTitleFrame];
    }
}

- (BOOL)sessionBelongsToVisibleTab {
    return [self isForegroundTab];
}

- (void)setDeferFontChanges:(BOOL)deferFontChanges {
    if (deferFontChanges == _deferFontChanges) {
        return;
    }
    _deferFontChanges = deferFontChanges;
    if (!deferFontChanges) {
        for (PTYSession *session in _sessionsWithDeferredFontChanges) {
            [self reallyChangeSessionFontSize:session adjustWindow:YES];
        }
        [_sessionsWithDeferredFontChanges removeAllObjects];
    }
}

- (void)sessionDidChangeFontSize:(PTYSession *)session
                    adjustWindow:(BOOL)adjustWindow {
    if (self.deferFontChanges) {
        if (![_sessionsWithDeferredFontChanges containsObject:session]) {
            [_sessionsWithDeferredFontChanges addObject:session];
        }
        return;
    }
    [self reallyChangeSessionFontSize:session adjustWindow:adjustWindow];
}

- (void)reallyChangeSessionFontSize:(PTYSession *)session
                       adjustWindow:(BOOL)adjustWindow {
    if (adjustWindow &&
        ![[self parentWindow] anyFullScreen] &&
        [iTermPreferences boolForKey:kPreferenceKeyAdjustWindowForFontSizeChange]) {
        [[self parentWindow] fitWindowToTab:self];
    }

    // If the window isn't able to adjust, or adjust enough, make the session
    // work with whatever size we ended up having.
    if ([session isTmuxClient]) {
        RLog(@"font size change triggering windowDidResize:");
        [session.tmuxController windowDidResize:[self realParentWindow]];
    } else {
        [self fitSessionToCurrentViewSize:session];
    }
    [self updateUseMetal];
}

- (void)adoptSession:(PTYSession *)session {
    if (!session) {
        return;
    }
    [self.viewToSessionMap setObject:session forKey:session.view];
    // Newly restored sessions are already attached. Reassigning a tmux
    // delegate also deregisters and registers its window.
    if (session.delegate != self) {
        session.delegate = self;
    }
}

- (void)restoreFirstResponderAfterViewHierarchyRebuild {
    if (!activeSession_) {
        return;
    }
    if ([realParentWindow_ currentTab] != self) {
        return;
    }
    [[realParentWindow_ window] makeFirstResponder:[activeSession_ mainResponder]];
}

- (void)removeSession:(PTYSession*)aSession {
    SessionView *theView = aSession.view;

    // Replay can remove either its visible pane or its already detached live session.
    // Restore the layout only when this removal would change one of its saved slots.
    if (_paneZoom && ([_paneZoom idForPane:theView] ||
                   [[root_ subviews] firstObject] == theView)) {
        [self unmaximize];
    }
    PtyLog(@"PTYTab removeSession:%p", aSession);
    SessionView *nearestNeighbor = [TerminalPaneNavigation replacementForPane:theView];

    // Remove the session.
    [self checkInvariants:@"Before removal"];
    [TerminalSplitTree removeView:theView inRoot:root_];
    [self checkInvariants:@"After removal"];

    if (aSession == activeSession_) {
        [self setActiveSession:[self sessionForSessionView:nearestNeighbor]];
    }

    [self recheckBlur];
    [realParentWindow_ sessionWasRemoved];
    if ([self isTmuxTab]) {
        [self fitSubviewsToRoot];
    }
    [self numberOfSessionsDidChange];

    [self.viewToSessionMap removeObjectForKey:theView];
}

- (BOOL)canSplitSession:(PTYSession *)target
             vertically:(BOOL)vertical
            minimumSize:(NSSize)minimum
             movingPane:(SessionView *)movingPane {
    if (!target.view || [self sessionForSessionView:target.view] != target) {
        return NO;
    }
    return [TerminalSplitTree canSplitPane:target.view inRoot:root_ zoom:_paneZoom vertical:vertical
                                  minimum:minimum moving:movingPane measure:^NSSize(SessionView *pane) {
        return [self _minSessionSize:pane respectPinning:YES];
    }];
}

- (void)adjustSubviewsOf:(NSSplitView *)split {
    if (split.subviews.count == 0) {
        return;
    }
    [split adjustSubviews];
    [self splitView:split resizeSubviewsWithOldSize:split.frame.size];
}

- (void)arrangeSplitPanesEvenly {
    [self arrangeSplitPanesEvenlyInSplitView:root_];
}

- (void)arrangeSplitPanesEvenlyInSplitView:(NSSplitView *)splitView {
    if (self.isTmuxTab) {
        [_tmux.controller setLayoutInWindow:self.tmuxWindow toLayout:[TerminalSplitTree tmuxLayoutForRoot:root_]];
        return;
    }
    [TerminalSplitTree arrangeEvenly:splitView didArrange:^(NSSplitView *split) {
        [self adjustSubviewsOf:split];
        [self _splitViewDidResizeSubviews:split];
    }];
}

- (BOOL)splitVertically:(BOOL)isVertical
             newSession:(PTYSession *)newSession
                 before:(BOOL)before
          targetSession:(PTYSession *)targetSession {
    SessionView *target = targetSession.view;
    if (!target || !newSession || targetSession == newSession || [self sessionForSessionView:target] != targetSession) {
        return NO;
    }
    if (self.isMaximized) {
        if (![_paneZoom idForPane:target]) {
            return NO;
        }
        [self unmaximize];
    }
    [self checkInvariants:@"Before splitting"];
    SessionView *newView = [[SessionView alloc] initWithFrame:target.frame];
    NSSplitView *changed = [TerminalSplitTree insertPane:newView
                                                   beside:target
                                                   inRoot:root_
                                                 vertical:isVertical
                                                   before:before
                                                 delegate:self
                                            prepareNested:^(NSSplitView *split) {
        [self resizeSubviewsOfSplitView:split oldSize:split.frame.size respectPinning:YES];
    } adjust:^(NSSplitView *split) {
        [self adjustSubviewsOf:split];
    }];
    if (!changed) {
        return NO;
    }
    [self _splitViewDidResizeSubviews:changed];
    newSession.delegate = self;
    newSession.view = newView;
    [self.viewToSessionMap setObject:newSession forKey:newView];
    [self checkInvariants:@"After splitting"];
    newSession.useMetal = NO;
    [self updateUseMetal];
    return YES;
}

+ (NSSize)_sessionSizeWithCellSize:(NSSize)cellSize
                        dimensions:(NSSize)dimensions
                        showTitles:(BOOL)showTitles
               showBottomStatusBar:(BOOL)showBottomStatusBar
                       showToolbar:(BOOL)showToolbar
                        rightExtra:(CGFloat)rightExtra
                        inTerminal:(id<WindowControllerInterface>)term {
    return [TerminalSplitLayout sessionFrameSizeForCellSize:cellSize
                                                 dimensions:dimensions
                                                 showTitles:showTitles
                                      bottomStatusBarHeight:showBottomStatusBar ? iTermGetStatusBarHeight() : 0
                                                showToolbar:showToolbar
                                                 rightExtra:rightExtra
                                               hasScrollbar:[term scrollbarShouldBeVisible]
                                              scrollerStyle:[term scrollerStyle]];
}

- (NSSize)_sessionSize:(SessionView *)sessionView {
    PTYSession *session = [self sessionForSessionView:sessionView];
    DLog(@"Compute size of session %@", session);
    return [PTYTab _sessionSizeWithCellSize:NSMakeSize([[session textview] charWidth], [[session textview] lineHeight])
                                 dimensions:NSMakeSize([session columns], [session rows])
                                 showTitles:[sessionView showTitle]
                        showBottomStatusBar:sessionView.showBottomStatusBar
                              showToolbar:(sessionView.toolbarReservedHeight > 0)
                                 rightExtra:session.desiredRightExtra
                                 inTerminal:self.parentWindow];
}

- (NSSize)_minSessionSize:(SessionView*)sessionView respectPinning:(BOOL)respectPinning {
    PTYSession *session = [self sessionForSessionView:sessionView];
    const NSSize cell = NSMakeSize(session.textview.charWidth, session.textview.lineHeight);
    const NSSize size = [iTermTerminalWindowSizeHelper minimumPaneSizeForCell:cell];

    BOOL hasScrollbar = [self.parentWindow scrollbarShouldBeVisible];
    NSSize scrollViewSize =
        [PTYScrollView frameSizeForContentSize:size
                       horizontalScrollerClass:nil
                         verticalScrollerClass:hasScrollbar ? [PTYScroller class] : nil
                                    borderType:NSNoBorder
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[self.parentWindow scrollerStyle]
                                    rightExtra:session.desiredRightExtra];
    if (respectPinning && sessionView.preferredWidth != nil) {
        scrollViewSize.width = sessionView.preferredWidth.doubleValue;
    }
    return scrollViewSize;
}

// This returns the content size that would best fit the existing panes. It is the minimum size that
// fits them without having to resize downwards.
- (NSSize)size {
    return [TerminalSplitLayout sizeOfView:root_ lockedPane:lockedSession_.view measurePane:^NSSize(SessionView *pane) {
        return [self _sessionSize:pane];
    }];
}

- (void)setReportIdealSizeAsCurrent:(BOOL)v {
    DLog(@"set reportIdealSizeAsCurrent=%@ for tab %@", @(v), self);
    _reportIdeal = v;
}

// This returns the current size
- (NSSize)currentSize {
    if (_reportIdeal) {
        DLog(@"Reporting ideal size %@ for tab %@", NSStringFromSize(self.size), self);
        return [self size];
    } else {
        DLog(@"Reporting size %@ of root frame for tab %@", NSStringFromSize(root_.frame.size), self);
        return [root_ frame].size;
    }
}

- (NSSize)minSize {
    return [self _minSizeOfView:root_ respectPinning:YES];
}

- (void)setSize:(NSSize)newSize {
    if ([self isTmuxTab]) {
        [tabView_ setFrameSize:newSize];
    } else {
        PtyLog(@"PTYTab setSize:%fx%f", (float)newSize.width, (float)newSize.height);
        [root_ setFrameSize:newSize];
        [self adjustSubviewsOf:root_];
        [self _splitViewDidResizeSubviews:root_];
    }
}

- (void)recompact {
    [TerminalSplitLayout compactRoot:root_ measurePane:^NSSize(SessionView *pane) {
        return [pane compactFrame];
    }];
    [self fitSubviewsToRoot];
}

- (NSSize)sessionSizeForViewSize:(PTYSession *)aSession {
    PtyLog(@"PTYTab fitSessionToCurrentViewSzie");
    PtyLog(@"fitSessionToCurrentViewSize begins");
    [aSession setScrollBarVisible:[self.parentWindow scrollbarShouldBeVisible]
                            style:[self.parentWindow scrollerStyle]];
    NSSize size = [[aSession view] maximumPossibleScrollViewContentSize];
    DLog(@"Max size is %@", [NSValue valueWithSize:size]);
    const NSSize cellSize = NSMakeSize(MAX(1.0, [[aSession textview] charWidth]),
                                       MAX(1.0, [[aSession textview] lineHeight]));
    int width = (size.width - [iTermPreferences sideMargins] * 2) / cellSize.width;
    int height = (size.height - [iTermPreferences topBottomMargins] * 2) / cellSize.height;
    PtyLog(@"fitSessionToCurrentViewSize %@ gives %d rows", [NSValue valueWithSize:size], height);
    if (width <= 0) {
        XLog(@"WARNING: Session has %d width", width);
        width = 1;
    }
    if (height <= 0) {
        XLog(@"WARNING: Session has %d height", height);
        height = 1;
    }

    PtyLog(@"PTYTab sessionSizeForViewSize: view is %fx%f, set screen to %dx%d", size.width, size.height, width, height);
    return NSMakeSize(width, height);
}

// Resize a session's rows and columns for the existing pixel size of its
// containing view.
- (BOOL)fitSessionToCurrentViewSize:(PTYSession *)aSession {
    __block BOOL result = NO;
    [aSession resetMode];
    [aSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        DLog(@"fitSessionToCurrentViewSize:%@", aSession);
        if ([aSession isTmuxClient]) {
            result = NO;
            return;
        }
        NSSize temp = [self sessionSizeForViewSize:aSession];
        result = [self resizeSession:aSession toSize:VT100GridSizeMake(temp.width, temp.height)];
    }];
    return result;
}

- (BOOL)resizeSession:(PTYSession *)aSession toSize:(VT100GridSize)newSize {
    if ([aSession rows] == newSize.height &&
        [aSession columns] == newSize.width) {
        PtyLog(@"PTYTab fitSessionToCurrentViewSize: noop");
        return NO;
    }

    PtyLog(@"fitSessionToCurrentViewSize -  calling setSize:%@", VT100GridSizeDescription(newSize));
    [aSession setSize:newSize];
    [[aSession.view scrollview] setLineScroll:[[aSession textview] lineHeight]];
    [[aSession.view scrollview] setPageScroll:2 * [[aSession textview] lineHeight]];
    if ([aSession backgroundImagePath]) {
        [aSession setBackgroundImagePath:[aSession backgroundImagePath]];
    }
    PtyLog(@"PTYTab fitSessionToCurrentViewSize returns");
    return YES;
}

- (BOOL)hasMultipleSessions {
    return [[root_ subviews] count] > 1;
}

- (NSSize)_minSizeOfView:(NSView*)view respectPinning:(BOOL)respectPinning {
    return [TerminalSplitLayout sizeOfView:view lockedPane:nil measurePane:^NSSize(SessionView *pane) {
        return [self _minSessionSize:pane respectPinning:respectPinning];
    }];
}

// Blur the window if any session is blurred.
- (BOOL)blur {
    return [TerminalTabPresentation blurEnabledForSessions:[self sessions]];
}

- (double)blurRadius {
    return [TerminalTabPresentation blurRadiusForSessions:[self sessions] maxRadius:iTermMaxBlurRadius()];
}

- (void)recheckBlur {
    PtyLog(@"PTYTab recheckBlur");
    if ([realParentWindow_ currentTab] == self &&
        ![[realParentWindow_ window] isMiniaturized]) {
        if ([self blur]) {
            [self.parentWindow enableBlur:[self blurRadius]];
        } else {
            [self.parentWindow disableBlur];
        }
    }

    // Handles a change to the parent window's useTransparency setting.
    [self updateFlexibleViewColors];
}

+ (void)drawArrangementPreview:(NSDictionary*)arrangement frame:(NSRect)frame dark:(BOOL)dark {
    [self renderArrangementPreview:arrangement frame:frame dark:dark];
}

- (void)replaceWithContentsOfTab:(PTYTab *)tabToGut {
    [TerminalPaneSwap replaceContentsOfTab:self
                                   withTab:tabToGut
                                      root:root_
                                sourceRoot:tabToGut->root_
                                       map:self.viewToSessionMap
                                 sourceMap:tabToGut.viewToSessionMap];
}

- (void)enableFlexibleView {
    assert(!flexibleView_);
    // Interpose a vew between the tab and the root so the root can be smaller than the tab.
    flexibleView_ = [[iTermFlexibleView alloc] initWithFrame:root_.frame
                                                       color:[self flexibleViewColor]];
    [flexibleView_ setFlipped:YES];
    tabView_ = flexibleView_;
    [root_ setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    [tabView_ setAutoresizesSubviews:YES];
    [root_ removeFromSuperview];
    [tabView_ addSubview:root_];
    [tabViewItem_ setView:tabView_];
}

- (void)notifyWindowChanged {
    if ([self isTmuxTab]) {
        if (!flexibleView_) {
            [self enableFlexibleView];
        }
        [self updateFlexibleViewColors];
        [flexibleView_ setFrameSize:[[realParentWindow_ tabView] frame].size];
        for (PTYSession *aSession in [self sessions]) {
            // Because it's a tmux view it won't automatically resize.
            [[aSession view] updateTitleFrame];
        }
    }
}

// reservedTabGUIDs gives GUIDs of other tabs which are not reachable through
// iTermController.terminals because they are siblings of a window that is still being created.
// It's passed in to ensure that tab GUIDs are truly globally unique.
+ (PTYTab *)tabWithArrangement:(NSDictionary*)arrangement
                         named:(NSString *)arrangementName
                    inTerminal:(NSWindowController<iTermWindowController> *)term
               hasFlexibleView:(BOOL)hasFlexible
                       viewMap:(NSDictionary<NSNumber *, SessionView *> *)viewMap
                    sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                tmuxController:(TmuxController *)tmuxController
            partialAttachments:(NSDictionary *)partialAttachments
              reservedTabGUIDs:(NSSet<NSString *> *)reservedTabGUIDs
                       options:(NSDictionary *)options {
    PTYTabRestoration *plan = [[PTYTabRestoration alloc] initWithArrangement:arrangement
                                                                   viewMap:viewMap
                                                                sessionMap:sessionMap];
    if (!plan) {
        return nil;
    }
    PTYTab *theTab = [[PTYTab alloc] initWithRoot:plan.root sessions:nil];
    theTab->_tmux.controller = tmuxController;
    if (hasFlexible) {
        [theTab enableFlexibleView];
    }
    [theTab setParentWindow:term];
    theTab.delegate = term;

    const int count = [term numberOfTabs];
    [theTab setObjectCount:count + 1];
    if (![plan restoreInTab:theTab
                     named:arrangementName
                objectType:count ? iTermTabObject : iTermWindowObject
        partialAttachments:partialAttachments
                   options:options]) {
        return nil;
    }
    theTab.activeSession = plan.activeSession ?: theTab.sessions.firstObject;
    theTab.titleOverride = [NSString castFrom:arrangement[TAB_ARRANGEMENT_TITLE_OVERRIDE]];
    id pinned = arrangement[TAB_ARRANGEMENT_PINNED];
    theTab->_pinned = [pinned respondsToSelector:@selector(boolValue)] && [pinned boolValue];
    // Keep the fresh identity from commonInit when an archive is damaged or duplicated.
    NSString *guid = [NSString castFrom:arrangement[TAB_GUID]];
    if (guid.length && ![reservedTabGUIDs containsObject:guid] && ![[iTermController sharedInstance] tabWithGUID:guid]) {
        theTab->_guid = [guid copy];
    }
    [theTab updateTmuxTitleMonitor];
    return theTab;
}

// This can only be used in conjunction with
// +[tabWithArrangement:inTerminal:hasFlexibleView:viewMap:].
- (void)didAddToTerminal:(NSWindowController<iTermWindowController> *)term
         withArrangement:(NSDictionary *)arrangement {
    NSDictionary* root = [arrangement objectForKey:TAB_ARRANGEMENT_ROOT];
    id maximized = root[TAB_ARRANGEMENT_IS_MAXIMIZED];
    if ([maximized respondsToSelector:@selector(boolValue)] && [maximized boolValue]) {
        [self maximize];
    }

    [self numberOfSessionsDidChange];
    [term setDimmingForSessions];

    // Handle old-style (now deprecated) tab color field.
    NSString *colorName = [NSString castFrom:arrangement[TAB_ARRANGEMENT_COLOR]];
    NSColor *tabColor = [[self class] colorForHtmlName:colorName];
    if (tabColor) {
        PTYSession *session = [self activeSession];
        [session setSessionSpecificProfileValues:@{ [session amendedColorKey:KEY_TAB_COLOR]: [tabColor dictionaryValue],
                                                     [session amendedColorKey:KEY_USE_TAB_COLOR]: @YES }];
    } else {
        [term updateTabColors];
    }
    for (PTYSession *session in self.sessions) {
        [session didFinishRestoration];
    }
}

NSString *const PTYTabArrangementOptionsOnlySessionID = @"PTYTabArrangementOptionsOnlySessionID";
NSString *const PTYTabArrangementOptionsReplacementProfile = @"PTYTabArrangementOptionsReplacementProfile";
NSString *const PTYTabArrangementOptionsReplacementSaveProgram = @"PTYTabArrangementOptionsReplacementSaveProgram";
NSString *const PTYTabArrangementOptionsPendingJumps = @"PTYTabArrangementOptionsPendingJumps";

// State restoration periodically saves the layout. Keep this independent of visible resizing.
- (NSDictionary *)arrangementWithContents:(BOOL)contents
                              captureMap:(NSMutableDictionary *)captureMap
                                 options:(NSDictionary *)options {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    iTermMutableDictionaryEncoderAdapter *adapter = [[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:dict];
    const BOOL commit = [self encodeWithContents:contents
                                      captureMap:captureMap
                                         encoder:adapter
                                         options:options];
    if (!commit) {
        return nil;
    }
    return dict;
}

- (NSDictionary *)arrangementWithOnlySession:(PTYSession *)session
                                     profile:(Profile *)profile
                                 saveProgram:(BOOL)saveProgram
                                pendingJumps:(NSArray<iTermSSHReconnectionInfo *> *)pendingJumps {
    NSDictionary *options = [@{ PTYTabArrangementOptionsOnlySessionID: session.guid,
                                PTYTabArrangementOptionsReplacementProfile: profile,
                                PTYTabArrangementOptionsPendingJumps: pendingJumps ?: [NSNull null],
                                PTYTabArrangementOptionsReplacementSaveProgram: @(saveProgram),
                             } dictionaryByRemovingNullValues];
    return [self arrangementWithContents:NO captureMap:nil options:options];
}

- (BOOL)encodeWithContents:(BOOL)contents
                   encoder:(id<iTermEncoderAdapter>)encoder {
    return [self encodeWithContents:contents captureMap:nil encoder:encoder options:@{}];
}

- (BOOL)encodeWithContents:(BOOL)contents
                captureMap:(NSMutableDictionary *)captureMap
                   encoder:(id<iTermEncoderAdapter>)encoder
                   options:(NSDictionary *)options {
    DLog(@"Encode tab %@", self);
    encoder[TAB_ARRANGEMENT_PINNED] = @(self.isPinned);
    return [self encodeTabLayoutWithContents:contents
                                 captureMap:captureMap
                                    encoder:encoder
                                    options:options
                                       zoom:_paneZoom];
}

- (NSDictionary *)arrangementForDuplication {
    NSMutableDictionary *arrangement = [[self arrangementWithContents:NO captureMap:nil options:@{ PTYSessionArrangementOptionsForDuplication: @YES }] mutableCopy];
    arrangement[TAB_GUID] = [[NSUUID UUID] UUIDString];
    return arrangement;
}

- (NSDictionary*)arrangement {
    return [self arrangementWithContents:NO captureMap:nil options:@{}];
}

- (NSDictionary*)arrangementWithContents:(BOOL)contents {
    return [self arrangementWithContents:contents captureMap:nil options:@{}];
}

+ (BOOL)showTmuxTitlesForMultiplePanes:(BOOL)multiple {
    return [TerminalTabTmuxCoordinator showPaneTitlesForMultiplePanes:multiple];
}

- (BOOL)isTmuxTab
{
    return _tmux.isTmuxTab;
}

- (int)tmuxWindow {
    ITBetaAssert(self.variablesScope.tmuxWindow != nil, @"No tmux window");
    return self.variablesScope.tmuxWindow.intValue;
}

- (void)setTmuxWindow:(int)window {
    assert(self.variables);
    assert([self variablesScope]);
    [[self variablesScope] setValue:@(window) forVariableNamed:iTermVariableKeyTabTmuxWindow];
}

- (NSString *)tmuxWindowName {
    return [self.variablesScope valueForVariableName:iTermVariableKeyTabTmuxWindowName];
}

// Note this is to inform of us of the window name, not to initiate a change of it.
- (void)setTmuxWindowName:(NSString *)tmuxWindowName {
    [[self realParentWindow] setWindowTitle];
    [self.variablesScope setValue:tmuxWindowName forVariableNamed:iTermVariableKeyTabTmuxWindowName];
    // In case the name change causes the title to change
    [_tmux refreshTitleMonitor];
    [self updateTabTitle];
}

- (void)setTmuxFontTable:(iTermFontTable *)fontTable
                hSpacing:(double)hs
                vSpacing:(double)vs {
    [_tmux.controller setTmuxFontTable:fontTable
                              hSpacing:hs
                              vSpacing:vs
                                window:self.tmuxWindow];
}

- (void)reloadTmuxLayout {
    [_tmux reloadLayoutInTab:self
                        root:^NSSplitView * { return self->root_; }
                flexibleView:flexibleView_];
}

+ (PTYTab *)openTabWithTmuxLayout:(NSMutableDictionary *)parseTree
                    visibleLayout:(NSMutableDictionary *)visibleParseTree
                       inTerminal:(NSWindowController<iTermWindowController> *)term
                       tmuxWindow:(int)tmuxWindow
                   tmuxController:(TmuxController *)tmuxController
                 openInBackground:(BOOL)openInBackground {
    return [TerminalTabTmuxCoordinator openTabWithLayout:parseTree
                                           visibleLayout:visibleParseTree
                                              inTerminal:term
                                              tmuxWindow:tmuxWindow
                                              controller:tmuxController
                                        openInBackground:openInBackground
                                          configureTrees:^(PTYTab *tab, NSMutableDictionary *tree, NSMutableDictionary *visibleTree) {
        tab->_tmux.parseTree = tree;
        tab->_tmux.visibleParseTree = visibleTree;
    }];
}

- (NSSize)tmuxSize {
    return [TerminalTabTmuxCoordinator adjustedTmuxSizeForContentSize:[self tmuxContentGridSize]
                                                     paneBorderStatus:[self.tmuxController paneBorderStatusForWindow:self.tmuxWindow]];
}

- (void)setRoot:(NSSplitView *)newRoot
{
    root_ = newRoot;
    root_.dividerStyle = NSSplitViewDividerStyleThin;
    [root_ setAutoresizesSubviews:YES];
    for (NSSplitView *split in [TerminalSplitTree splittersInRoot:root_]) {
        split.delegate = self;
    }
    [flexibleView_ setSubviews:[NSArray array]];
    [flexibleView_ addSubview:newRoot];
    if (!flexibleView_) {
        [root_ setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
        tabView_ = newRoot;
    }
    [tabViewItem_ setView:tabView_];
}

- (TmuxController *)tmuxController {
    return _tmux.controller;
}

- (void)setTmuxController:(TmuxController *)tmuxController {
    _tmux.controller = tmuxController;
}

- (NSSize)rootViewSize {
    if (flexibleView_) {
        return flexibleView_.frame.size;
    }
    return root_.frame.size;
}

+ (int)tmuxLayoutPaneForSession:(PTYSession *)session {
    PTYSession *real = session.liveSession ?: session;
    return real.isTmuxClient ? real.tmuxPane : -1;
}

- (void)setTmuxLayout:(NSMutableDictionary *)parseTree
        visibleLayout:(NSMutableDictionary *)visibleParseTree
       tmuxController:(TmuxController *)tmuxController
               zoomed:(NSNumber *)zoomed {
    [_tmux applyLayout:parseTree
         visibleLayout:visibleParseTree
            controller:tmuxController
                zoomed:zoomed
                 inTab:self
                  root:^NSSplitView * { return self->root_; }
          flexibleView:flexibleView_];
}

- (BOOL)updatedTmuxLayoutRequiresAdjustment {
    if (!flexibleView_) {
        DLog(@"Not too large because there is no flexible view");
        return NO;
    }
    const NSSize cellSize = [PTYTab cellSizeForBookmark:[_tmux.controller profileForWindow:self.tmuxWindow]];
    return [TerminalTabTmuxCoordinator requiresLayoutAdjustmentForRootSize:root_.frame.size
                                                              flexibleSize:flexibleView_.frame.size
                                                                  cellSize:cellSize
                                                     disableWindowResizing:[iTermAdvancedSettingsModel disableTmuxWindowResizing]];
}

- (BOOL)isMaximized {
    return _paneZoom != nil;
}

- (BOOL)hasMaximizedPane {
    return self.isMaximized;
}

- (BOOL)areAllSessionsInTabLocked {
    for (PTYSession *session in [self sessions]) {
        if (!session.locked) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)isAnySessionInTabLocked {
    for (PTYSession *session in [self sessions]) {
        if (session.locked) {
            return YES;
        }
    }
    return NO;
}

- (void)lockAllSessionsInTab {
    for (PTYSession *session in [self sessions]) {
        session.locked = YES;
    }
}

- (void)unlockAllSessionsInTab {
    for (PTYSession *session in [self sessions]) {
        session.locked = NO;
    }
}

- (void)maximize {
    RLog(@"maximize %@", self);
    ITAssertWithMessage(!_paneZoom, @"Pane is already maximized");
    SessionView *temp = activeSession_.view;
    _paneZoom = [[TerminalPaneZoom alloc] initWithPane:temp root:root_ capture:^NSDictionary *(NSMutableDictionary *map) {
        return [self arrangementWithContents:NO captureMap:map options:@{}];
    }];
    if (!_paneZoom) {
        XLog(@"Could not save the pane layout before maximizing");
        return;
    }

    NSRect oldRootFrame = [root_ frame];
    [root_ removeFromSuperview];

    NSSplitView *newRoot = [[PTYSplitView alloc] init];
    [newRoot setFrame:oldRootFrame];
    [self setRoot:newRoot];

    [temp removeFromSuperview];
    [root_ addSubview:temp];

    NSView *responder = [activeSession_ mainResponder];
    if (responder.window == [root_ window]) {
        [[root_ window] makeFirstResponder:responder];
    }
    [realParentWindow_ invalidateRestorableState];

    [_tmux resizeMaximizedPaneInTab:self];
    [self updateUseMetal];
}

- (void)unmaximize {
    ITAssertWithMessage(_paneZoom, @"Cannot unmaximize without a saved layout");
    ITCriticalError(root_.subviews.count == 1,
                    @"Expected one visible pane while unmaximizing, found %@ in %@",
                    @(root_.subviews.count), self);
    NSSplitView *newRoot = [_paneZoom restoreSplitTreeFromRoot:root_];

    // Create a tab.
    [self setRoot:newRoot];

    _paneZoom = nil;
    [self updateUseMetal];

    [[root_ window] makeFirstResponder:[activeSession_ mainResponder]];
    [realParentWindow_ invalidateRestorableState];

    for (SessionView *sessionView in self.sessionViews) {
        // I don't know why, but this doesn't get called automatically and so focus follows mouse
        // breaks. Issue 4810.
        [sessionView updateTrackingAreas];
    }
}

- (BOOL)canMoveCurrentSessionDividerBy:(int)direction horizontally:(BOOL)horizontally {
    return [self moveDividerBy:direction horizontally:horizontally apply:NO];
}

- (void)moveCurrentSessionDividerBy:(int)direction horizontally:(BOOL)horizontally {
    [self moveDividerBy:direction horizontally:horizontally apply:YES];
}

- (BOOL)moveDividerBy:(int)direction horizontally:(BOOL)horizontally apply:(BOOL)apply {
    return [TerminalSplitTree moveDividerOfPane:self.activeSession.view
                                   horizontally:horizontally
                                             by:direction
                                          apply:apply
                                           step:^CGFloat(NSSplitView *split, NSInteger divider) {
        return [[[TerminalSplitDivider alloc] initWithSplit:split index:divider] stepInTab:self];
    }];
}

- (void)swapSession:(PTYSession *)existing withBuriedSession:(PTYSession *)buried {
    [TerminalPaneSwap swapSession:existing
                withBuriedSession:buried
                            inTab:self
                              map:self.viewToSessionMap];
}

- (void)swapSession:(PTYSession *)session1 withSession:(PTYSession *)session2 {
    PTYTab *otherTab = (PTYTab *)session2.delegate;
    [TerminalPaneSwap swapSession:session1
                      withSession:session2
                            inTab:self
                              map:self.viewToSessionMap
                         otherTab:otherTab
                         otherMap:otherTab.viewToSessionMap];
}

- (void)updateTabPresentationAfterFocusChange {
    if (_paneZoom) {
        [self updateUseMetal];
    }
    // Publish the new pane’s title and status together before focus observers run.
    [_activity updateStatusForTab:self];
    [self updateTabTitle];
    [self updateIcon];
    [_delegate tabDidChangeTabStatus:self];
}

- (void)updateTabTitle {
    NSString *sessionName = [self.activeSession.variablesScope valueForVariableName:iTermVariableKeySessionPresentationName];
    [self updateTabTitleForCurrentSessionName:sessionName];
}

- (iTermVariableScope<iTermTabScope> *)variablesScope {
    if (!_variablesScope) {
        _variablesScope = [iTermVariableScope newTabScopeWithVariables:_variables];
    }
    return _variablesScope;
}

- (id)valueForVariable:(NSString *)name {
    return [self.variablesScope valueForVariableName:name];
}

- (NSString *)tmuxPerTabSetting {
    return [TerminalTabPresentation encodeTmuxPerTabSettingWithTitleOverrideFormat:self.variablesScope.tabTitleOverrideFormat];
}

- (void)setPerTabSettings:(NSString *)setting {
    DLog(@"SET per-tab settings %@ for %@", setting, self);
    NSString *titleOverride = [TerminalTabPresentation decodeTmuxPerTabTitleOverrideFromSetting:setting];
    if (titleOverride.length > 0 &&
        ![NSObject object:titleOverride isEqualToObject:self.variablesScope.tabTitleOverrideFormat]) {
        self.variablesScope.tabTitleOverrideFormat = titleOverride;
    }
}

- (void)setPinned:(BOOL)pinned {
    if (_pinned == pinned) {
        return;
    }
    _pinned = pinned;
    [_delegate tab:self didChangePinnedState:pinned];
    [realParentWindow_ invalidateRestorableState];
}

- (BOOL)isPinned {
    return _pinned;
}

- (void)setTitleOverride:(NSString *)titleOverride {
    NSString *const sanitized = titleOverride.length ? titleOverride : nil;
    self.variablesScope.tabTitleOverrideFormat = sanitized;
    if (self.tmuxTab) {
        if (titleOverride) {
            [self.tmuxController setWindowTitleOverride:titleOverride
                                                 window:self.tmuxWindow];
        }
    }
}

- (void)applyProfileCustomTabTitleForNewTmuxWindow:(NSString *)template {
    if (template.length == 0) {
        return;
    }
    // The profile’s custom tab title is an interpolated-string template. Evaluate
    // it up front against this tab’s scope so that -setTitleOverride:, which for a
    // tmux tab renames the tmux window (a change shared with every attached
    // client), gets a concrete value like the session name rather than the literal
    // template text (e.g. “\(session.name)”). A zero timeout completes
    // synchronously and makes no RPCs. Ignore an empty result so we never rename
    // the tmux window to a blank name.
    iTermExpressionEvaluator *evaluator =
        [[iTermExpressionEvaluator alloc] initWithInterpolatedString:template
                                                              scope:self.variablesScope];
    [evaluator evaluateWithTimeout:0
                sideEffectsAllowed:NO
                        completion:^(iTermExpressionEvaluator *evaluator) {
        NSString *evaluated = [NSString castFrom:evaluator.value];
        if (evaluated.length > 0) {
            [self setTitleOverride:evaluated];
        }
    }];
}

- (void)updateTitleOverrideFromFormatVariable {
    [self updateTabTitle];
    for (PTYSession *session in self.sessions) {
        if ([session checkForCyclesInSwiftyStrings]) {
            _tabTitleOverrideSwiftyString.swiftyString = @"[Cycle detected]";
        }
    }
}

- (NSString *)titleOverride {
    return _tabTitleOverrideSwiftyString.swiftyString;
}

- (NSString *)title {
    return self.variablesScope.title;
}

#pragma mark NSSplitView delegate methods

- (void)splitViewDidChangeSubviews:(PTYSplitView *)splitView {
    for (PTYSession *session in self.sessions) {
        // Pane number may have changed for all sessions by adding or removing a split pane anywhere.
        [session didMoveSession];
    }
}

- (void)splitView:(PTYSplitView *)splitView draggingWillBeginOfSplit:(int)splitterIndex {
    RLog(@"%@: draggingWillBeginOfSplit:%@", self, @(splitterIndex));
    _numberOfSplitViewDragsInProgress++;
    DLog(@"%@ split drags in progress", @(_numberOfSplitViewDragsInProgress));
    [_tmux beginSplitDrag];
}

- (void)splitView:(PTYSplitView *)splitView
  draggingDidEndOfSplit:(int)splitterIndex
           pixels:(NSSize)pxMoved {
    RLog(@"%@: draggingDidEndOfSplit:%@", self, @(splitterIndex));
    _numberOfSplitViewDragsInProgress--;
    DLog(@"%@ split drags in progress", @(_numberOfSplitViewDragsInProgress));
    TerminalSplitDivider *divider = [[TerminalSplitDivider alloc] initWithSplit:splitView index:splitterIndex];
    NSArray<PTYSession *> *neighbors = [divider sessionsInTab:self];
    for (PTYSession *session in neighbors) {
        DLog(@"session did resize: %@", session);
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionDidResizeNotification object:session];
    }
    [_tmux endSplitDragInSplitView:splitView divider:divider pixelsMoved:pxMoved tab:self];
}

- (CGFloat)boundForSplit:(NSSplitView *)split
                 divider:(NSInteger)index
                 minimum:(BOOL)minimum
                proposed:(CGFloat)proposed {
    if (_tmux.isOriginatedResizeInProgress) {
        return proposed;
    }
    TerminalSplitDivider *divider = [[TerminalSplitDivider alloc] initWithSplit:split index:index];
    if (!divider) {
        return proposed;
    }
    return [divider boundForMinimum:minimum measure:^NSSize(NSView *view) {
        return [self _minSizeOfView:view respectPinning:YES];
    }];
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMinCoordinate:(CGFloat)proposedMin ofSubviewAt:(NSInteger)index {
    return [self boundForSplit:splitView divider:index minimum:YES proposed:proposedMin];
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMaxCoordinate:(CGFloat)proposedMax ofSubviewAt:(NSInteger)index {
    return [self boundForSplit:splitView divider:index minimum:NO proposed:proposedMax];
}

// Called after a splitter has been resized. This adjusts session sizes appropriately,
// with special attention paid to the "locked" session, which never resizes.
- (void)splitView:(NSSplitView *)splitView resizeSubviewsWithOldSize:(NSSize)oldSize {
    if (![self resizeSubviewsOfSplitView:splitView oldSize:oldSize respectPinning:YES]) {
        [self resizeSubviewsOfSplitView:splitView oldSize:oldSize respectPinning:NO];
    }
}

- (BOOL)resizeSubviewsOfSplitView:(NSSplitView *)splitView
                          oldSize:(NSSize)oldSize
                   respectPinning:(BOOL)respectPinning {
    const BOOL vertical = splitView.isVertical;
    return [TerminalSplitLayout resizeSplitView:splitView
                                     lockedPane:lockedSession_.view
                                 respectPinning:respectPinning
                                    minimumSize:^NSSize(SessionView *pane) {
        return [self _minSessionSize:pane respectPinning:respectPinning];
    } idealSize:^NSSize(SessionView *pane) {
        return [self _sessionSize:pane];
    } cellRemainder:^NSInteger(SessionView *pane, CGFloat size) {
        return [[self sessionForSessionView:pane] overUnder:(int)size inVerticalDimension:!vertical];
    }];
}

- (void)splitViewWillResizeSubviews:(NSNotification *)notification {
    [self updateUseMetal];
}

// Inform sessions about their new sizes. This is called after views have finished
// being resized.
- (void)splitViewDidResizeSubviews:(NSNotification *)aNotification {
    if (_tmux.isOriginatedResizeInProgress) {
        // Whoever's doing the resizing is responsible for making everything
        // perfect.
        return;
    }
    if ([root_ frame].size.width == 0) {
        XLog(@"Warning: splitViewDidResizeSubviews: resized to 0 width");
        return;
    }
    PtyLog(@"splitViewDidResizeSubviews notification received. new height is %lf", [root_ frame].size.height);
    NSSplitView* splitView = [aNotification object];
    [self _splitViewDidResizeSubviews:splitView];
    [self updateUseMetal];
}

// This is the implementation of splitViewDidResizeSubviews. The delegate method isn't called when
// views are added or adjusted, so we often have to call this ourselves.
- (void)_splitViewDidResizeSubviews:(NSSplitView*)splitView {
    for (SessionView *pane in [TerminalSplitTree panesInRoot:splitView]) {
        PTYSession *session = [self sessionForSessionView:pane];
        if (session && !session.ignoreResizeNotifications) {
            PtyLog(@"splitViewDidResizeSubviews - adjust session %p to %@", session, NSStringFromSize(pane.frame.size));
            [self fitSessionToCurrentViewSize:session];
        }
    }
}

- (CGFloat)splitView:(NSSplitView *)splitView
        constrainSplitPosition:(CGFloat)proposedPosition
                   ofSubviewAt:(NSInteger)dividerIndex {
    if (_tmux.isOriginatedResizeInProgress) {
        return proposedPosition;
    }
    TerminalSplitDivider *divider = [[TerminalSplitDivider alloc] initWithSplit:splitView index:dividerIndex];
    return divider ? [divider snappedPosition:proposedPosition step:[divider stepInTab:self]] : proposedPosition;
}

- (BOOL)sessionIsActiveInTab:(PTYSession *)session {
    return [self activeSession] == session;
}

- (BOOL)tabIsSelected {
    return [[tabViewItem_ tabView] selectedTabViewItem] == [self tabViewItem];
}

- (BOOL)sessionIsActiveInSelectedTab:(PTYSession *)session {
    if (![self tabIsSelected]) {
        return NO;
    }
    return [self activeSession] == session;
}

- (BOOL)sessionIsInSelectedTab:(PTYSession *)session {
    return [[tabViewItem_ tabView] selectedTabViewItem] == [self tabViewItem];
}

#pragma mark - Private

- (void)updateUseMetal {
    const BOOL enabled = [TerminalWindowTabChromeCoordinator updateMetalForTab:self
                                                                   foreground:self.isForegroundTab
                                                                     resizing:realParentWindow_.windowIsAnimatingSize
                                                                     bouncing:_bounceMetal
                                                                       reason:&_metalUnavailableReason];
    DLog(@"Metal availability: %@", iTermMetalUnavailableReasonDescription(_metalUnavailableReason));
    [_delegate tab:self didSetMetalEnabled:enabled];
}

- (void)metalSettingsDidChange:(NSNotification *)notification {
    [self bounceMetal];
}

- (void)tmuxDidFetchSetTitlesStringOption:(NSNotification *)notification {
    if (notification.object != _tmux.controller) {
        return;
    }

    [self updateTmuxTitleMonitor];
}

// Metal is disabled when any note anywhere is visible because compositing NSViews over Metal
// is a horror and besides these are subviews of PTYTextView and I really don't
// want to invest any more in this little-used feature.
- (void)annotationVisibilityDidChange:(NSNotification *)notification {
    if ([iTermPreferences boolForKey:kPreferenceKeyUseMetal]) {
        [self updateUseMetal];
    }
}

- (void)preferenceDidChange:(iTermPreferenceDidChangeNotification *)notification {
    if ([notification.key isEqualToString:kPreferenceKeyUseMetal]) {
        [self updateUseMetal];
    }
}

- (void)updateTmuxTitleMonitor {
    [_tmux updateTitleMonitorForTab:self];
}

- (void)bounceMetal {
    _bounceMetal = YES;
    [self updateUseMetal];
    _bounceMetal = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateUseMetal];
    });
}

#pragma mark - PTYSessionDelegate
// TODO: Move the rest of the delegate methods here.

- (BOOL)sessionTabHasMultipleDistinctTabColors {
    return [TerminalTabPresentation hasMultipleDistinctTabColorsInSessions:[self sessions]];
}

- (BOOL)sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged {
    return _tmux.isDraggingSplit;
}

- (BOOL)sessionBelongsToTabWhoseSplitsAreBeingDragged {
    return _numberOfSplitViewDragsInProgress > 0;
}

- (void)sessionDoubleClickOnTitleBar:(PTYSession *)session {
    [self toggleMaximizeSession:session];
}

- (void)toggleMaximizeSession:(PTYSession *)session {
    if (session.isTmuxClient) {
        [session toggleTmuxZoom];
    } else if ([self hasMaximizedPane]) {
        [self unmaximize];
    } else {
        if (self.activeSession != session) {
            [self setActiveSession:session];
        }
        [self maximize];
    }
}

- (NSArray<PTYSession *> *)minimizedSessions {
    return [[self sessions] arrayByRemovingObject:self.activeSession];
}

- (NSUInteger)sessionPaneNumber:(PTYSession *)session {
    NSArray<PTYSession *> *sessions = self.sessions;
    const NSUInteger index = [sessions indexOfObjectIdenticalTo:session];
    // During launch the pane may not have been inserted yet.
    return index == NSNotFound ? sessions.count : index;
}

- (void)sessionBackgroundColorDidChange:(PTYSession *)session {
    if (session.isTmuxClient) {
        [self updateFlexibleViewColors];
    }
    [self.delegate tabSessionDidChangeBackgroundColor:self];
    for (PTYSession *session in self.sessions) {
        [session.view updateColors];
    }
    [root_ setNeedsDisplay:YES];
}

- (void)sessionKeyLabelsDidChange:(PTYSession *)session {
    [_delegate tabKeyLabelsDidChangeForSession:session];
}

- (void)sessionCurrentDirectoryDidChange:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabInvalidateProxyIcon:self];
    }
}

- (void)sessionCurrentHostDidChange:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabInvalidateProxyIcon:self];
    }
}

- (void)sessionDidRestart:(PTYSession *)session {
    [self.delegate tab:self sessionDidRestart:session];
}

- (void)sessionProxyIconDidChange:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabInvalidateProxyIcon:self];
    }
}

- (void)sessionRemoveSession:(PTYSession *)session {
    BOOL removeTab = (self.sessions.count == 1);
    [self removeSession:session];
    if (removeTab) {
        [_delegate tabRemoveTab:self];
    }
}

- (VT100GridSize)sessionTmuxSizeWithProfile:(Profile *)profile {
    return [TerminalTabTmuxCoordinator sessionGridSizeForProfile:profile
                                                 openWindowsMode:[iTermPreferences intForKey:kPreferenceKeyOpenTmuxWindowsIn]
                                                  useTmuxProfile:[iTermPreferences useTmuxProfile]
                                                       frameSize:tabView_.frame.size
                                                    firstSession:self.sessions.firstObject
                                                scrollbarVisible:[realParentWindow_ scrollbarShouldBeVisible]];
}

- (void)sessionUpdateMetalAllowed {
    [self updateUseMetal];
}

- (void)sessionDidChangeMetalViewAlphaValue:(PTYSession *)session to:(CGFloat)newValue {
    [self.delegate tabDidChangeMetalViewVisibility:self];
}

- (void)sessionTransparencyDidChange {
    [self sessionUpdateMetalAllowed];
    [realParentWindow_ tabSessionDidChangeTransparency:self];
}

- (void)sessionDidClearScrollbackBuffer:(PTYSession *)session {
    [realParentWindow_ tabDidClearScrollbackBufferInSession:session];
}

- (iTermVariables *)sessionTabVariables {
    return _variables;
}

- (void)sessionDuplicateTab {
    if ([self isTmuxTab]) {
        RLog(@"Declining to dup tmux tab");
        return;
    }
    [self.parentWindow createDuplicateOfTab:self];
}

- (BOOL)sessionShouldAutoClose:(PTYSession *)session {
    return _numberOfSplitViewDragsInProgress == 0;
}

- (void)sessionDidChangeGraphic:(PTYSession *)session shouldShow:(BOOL)shouldShow image:(NSImage *)image {
    if (session == self.activeSession) {
        [self.delegate tabDidChangeGraphic:self
                                shouldShow:shouldShow
                                     image:image];
    }
}

- (PTYSession *)sessionWithGUID:(NSString *)guid {
    return [self.sessions objectPassingTest:^BOOL(PTYSession *session, NSUInteger index, BOOL *stop) {
        return [session.guid isEqualToString:guid];
    }];
}

- (NSView *)sessionContainerView:(PTYSession *)session {
    return root_;
}

- (void)sessionDraggingExited:(PTYSession *)session {
    if (_temporarilyUnmaximizedSessionGUID) {
        PTYSession *session = [self sessionWithGUID:_temporarilyUnmaximizedSessionGUID];
        if (session && !self.hasMaximizedPane) {
            [self setActiveSession:session];
            [self maximize];
        }
    }
    _temporarilyUnmaximizedSessionGUID = nil;
}

- (void)sessionDraggingEntered:(PTYSession *)session {
    if (self.hasMaximizedPane) {
        _temporarilyUnmaximizedSessionGUID = [[session guid] copy];
        [self unmaximize];
    }
}

- (BOOL)sessionShouldSendWindowSizeIOCTL:(PTYSession *)session {
    if ([[MovePaneController sharedInstance] dropping]) {
        return YES;
    }
    if (TerminalTabDrag.shared.isDropping) {
        return YES;
    }
    if ([[MovePaneController sharedInstance] isDragInProgress]) {
        return NO;
    }
    if (TerminalTabDrag.shared.isDragging) {
        return NO;
    }
    return _temporarilyUnmaximizedSessionGUID == nil;
}

- (void)sessionDidInvalidateStatusBar:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabDidInvalidateStatusBar:self];
    }
}

- (void)sessionAddSwiftyStringsToGraph:(iTermSwiftyStringGraph *)graph {
    [graph addSwiftyString:_tabTitleOverrideSwiftyString
            withFormatPath:iTermVariableKeyTabTitleOverrideFormat
            evaluationPath:iTermVariableKeyTabTitleOverride
                     scope:self.variablesScope];

    [self.realParentWindow tabAddSwiftyStringsToGraph:graph];
}

- (iTermVariableScope *)sessionTabScope {
    return self.variablesScope;
}

- (void)sessionDidReportSelectedTmuxPane:(PTYSession *)session {
    [_tmux refreshTitleMonitor];
}

- (void)sessionDidUpdatePaneTitle:(PTYSession *)session {
    [_tmux refreshTitleMonitor];
}

- (void)sessionDidChangeDesiredToolbarItems:(PTYSession *)session {
    // Showing/hiding the toolbar changes how much vertical space is available for cells, so a tmux
    // tab must renegotiate its window size; otherwise the grid keeps its old (toolbar-less) height
    // and renders rows behind the toolbar.
    [self updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:@"sessionDidChangeDesiredToolbarItems"];
}

- (void)sessionDidSetWindowTitle:(NSString *)title {
    [self.delegate tabDidSetWindowTitle:self to:title];
}

- (void)sessionJobDidChange:(PTYSession *)session {
    [self.delegate tabHasNontrivialJobDidChange:self];
}

- (void)sessionEditActions {
    [self.delegate tabEditActions:self];
}

- (void)sessionEditSnippets {
    [self.delegate tabEditSnippets:self];
}

- (iTermImageWrapper *)sessionBackgroundImage {
    return [self.delegate tabBackgroundImage];
}

- (iTermBackgroundImageMode)sessionBackgroundImageMode {
    return [self.delegate tabBackgroundImageMode];
}

- (CGFloat)sessionBlend {
    return [self.delegate tabBlend];
}

- (void)sessionDidUpdatePreferencesFromProfile:(PTYSession *)session {
    if (session == self.activeSession) {
        // Background-image handling only concerns the active session.
        [self.delegate tabActiveSessionDidUpdatePreferencesFromProfile:self];
    }
    // Applying a reloaded profile can change a session's decoration (e.g. the title bar) as a side
    // effect of -updatePaneTitles, which changes how many rows fit. This delegate fires per session,
    // so don't gate on the active session: a background pane's reload must renegotiate too. The
    // helper resizes tmux only if -updatePaneTitles actually changed a pane's dimensions.
    [self updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:@"sessionDidUpdatePreferencesFromProfile"];
}

- (void)session:(PTYSession *)session
setBackgroundImage:(iTermImageWrapper *)image
           mode:(iTermBackgroundImageMode)imageMode
backgroundColor:(NSColor *)backgroundColor {
    if (session != self.activeSession) {
        DLog(@"Inactive session tried to set the background image. Ignore it.");
        return;
    }
    [self.delegate tab:self setBackgroundImage:image mode:imageMode backgroundColor:backgroundColor];
}

- (id<iTermSwipeHandler>)sessionSwipeHandler {
    return self.delegate;
}

- (void)sessionDidResize:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [self.delegate tabActiveSessionDidResize:self];
}

- (BOOL)sessionPasswordManagerWindowIsOpen {
    return [self.delegate tabPasswordManagerWindowIsOpen];
}

- (BOOL)sessionShouldDragWindowByPaneTitleBar:(PTYSession *)session {
    if ([[self windowPanes] count] != 1) {
        return NO;
    }
    return [realParentWindow_ tabCanDragByPaneTitleBar];
}

- (void)sessionSubtitleDidChange:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [self _refreshLabels:nil];
}

- (void)sessionTabStatusDidChange:(PTYSession *)session {
    DLog(@"sessionTabStatusDidChange: %@", session);
    if ([[iTermStatusPrioritySettings shared] isHighestPriorityFor:session.tabStatus.statusText]) {
        [[iTermDockBadgeController sharedInstance] sessionDidEnterWaiting:session.guid];
    } else {
        [[iTermDockBadgeController sharedInstance] sessionDidLeaveWaiting:session.guid];
    }
    [self updateAggregatedTabStatus];
}

- (iTermSessionTabStatus *)aggregatedTabStatus {
    return _activity.status;
}

- (void)updateAggregatedTabStatus {
    [_activity updateStatusForTab:self];
    [self updateIcon];
    [self _refreshLabels:nil];
    [_delegate tabDidChangeTabStatus:self];
}

- (void)session:(PTYSession *)session setFilter:(NSString *)filter {
    [self setFilter:filter inSession:session];
}

- (PTYSession *)sessionSyntheticSessionFor:(PTYSession *)live {
    // A screenshot can sit above a filter. Return the immediate owner
    // so a resize stays deferred until its own live session returns.
    for (PTYSession *pane in self.sessions) {
        for (PTYSession *session = pane; session.liveSession; session = session.liveSession) {
            if (session.liveSession == live) {
                return session;
            }
        }
    }
    return nil;
}

- (void)sessionClose:(PTYSession *)session {
    [self.delegate tab:self closeSession:session];
}

- (void)sessionProcessInfoProviderDidChange:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [self.delegate tabProcessInfoProviderDidChange:self];
}

- (VT100ScreenProgress)progress {
    return [TerminalTabPresentation aggregatedProgressWithActive:self.activeSession sessions:self.sessions];
}

- (void)session:(PTYSession *)session progressDidChange:(VT100ScreenProgress)progress {
    [self.delegate tab:self progressDidChange:self.progress];
}

- (void)sessionActivateSession:(PTYSession *)sessionToActivate
                    amongPeers:(PTYSessionPeerPort *)peerPort
                   moveToolbar:(BOOL)moveToolbar {
    [TerminalPaneSwap activatePeer:sessionToActivate
                        amongPeers:peerPort
                       moveToolbar:moveToolbar
                             inTab:self
                               map:self.viewToSessionMap];
}

- (NSScriptObjectSpecifier *)objectSpecifier {
    return [self scriptingObjectSpecifier];
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    if (!_methods) {
        _methods = [[iTermBuiltInFunctions alloc] init];
        iTermBuiltInMethod *method;
        method = [[iTermBuiltInMethod alloc] initWithName:@"set_title"
                                            defaultValues:@{}
                                                    types:@{ @"title": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextSession
                                   sideEffectsPlaceholder:@"[set_title]"
                                                   target:self
                                                   action:@selector(setTitleWithCompletion:title:)];
        [_methods registerFunction:method namespace:@"iterm2"];

        method = [[iTermBuiltInMethod alloc] initWithName:@"select_pane_in_direction"
                                            defaultValues:@{}
                                                    types:@{ @"direction": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextSession
                                   sideEffectsPlaceholder:@"[select_pane_in_direction]"
                                                   target:self
                                                   action:@selector(selectPaneInDirectionWithCompletion:direction:)];
        [_methods registerFunction:method namespace:@"iterm2"];
    }
    return _methods;
}

- (void)setTitleWithCompletion:(void (^)(id, NSError *))completion
                         title:(NSString *)title {
    [self setTitleOverride:title];
    completion(nil, nil);
}

- (void)selectPaneInDirectionWithCompletion:(void (^)(id, NSError *))completion
                                  direction:(NSString *)direction {
    NSNumber *edge = [TerminalTabPresentation edgeForDirectionName:direction];
    if (!edge) {
        NSError *error = [NSError errorWithDomain:@"com.iterm2.select-pane-in-direction"
                                             code:0
                                         userInfo:@{ NSLocalizedDescriptionKey: @"Invalid direction. Should be left, right, above or below." }];
        completion(nil, error);
        return;
    }
    completion([self selectPaneTowardEdge:edge.unsignedIntegerValue].guid, nil);
}

- (iTermVariableScope *)objectScope {
    return self.variablesScope;
}

#pragma mark - iTermUniquelyIdentifiable

- (NSString *)stringUniqueIdentifier {
    return _guid;
}

@end
