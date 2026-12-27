// Implements the model class for a terminal session.

#import "DVR.h"
#import "iTermActivityInfo.h"
#import "iTermEchoProbe.h"
#import "iTermEncoderAdapter.h"
#import "iTermFindDriver.h"
#import "iTermFileDescriptorClient.h"
#import "iTermMetalUnavailableReason.h"
#import "iTermWeakReference.h"
#import "ITAddressBookMgr.h"
#import "iTermPopupWindowController.h"
#import "iTermSessionNameController.h"

#import "LineBuffer.h"
#import "PTYTask.h"
#import "PTYTextView.h"
#import "PTYTextView+ARC.h"
#import "ProfileModel.h"
#import "TextViewWrapper.h"
#import "TmuxController.h"
#import "TmuxGateway.h"
#import "VT100Screen.h"
#import "VT100ScreenMark.h"
#import "WindowControllerInterface.h"
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <sys/time.h>

NS_ASSUME_NONNULL_BEGIN

@class iTermSwiftyString;

// Posted when the tmux font changes. Window layouts will need to be updated.
extern NSString *const kPTYSessionTmuxFontDidChange;

extern NSString *const PTYSessionCreatedNotification;
extern NSString *const PTYSessionTerminatedNotification;
extern NSString *const PTYSessionRevivedNotification;
extern NSString *const iTermSessionWillTerminateNotification;
extern NSString *const PTYSessionDidResizeNotification;
extern NSString *const PTYSessionDidDealloc;
extern NSNotificationName const PTYCommandDidExitNotification;
// Posted on every presentation-name change, regardless of which
// window owns the session. Unlike the older iTermNameOfSessionDidChange
// notification (which gates on the session belonging to the current
// terminal because it drives a window-scoped menu rebuild), this fires
// unconditionally so cross-window observers (e.g. the cockpit outline)
// can keep stale labels in sync. Notification object is the PTYSession.
extern NSNotificationName const PTYSessionPresentationNameDidChangeNotification;

extern NSString *const PTYCommandDidExitUserInfoKeyCommand;
extern NSString *const PTYCommandDidExitUserInfoKeyExitCode;
extern NSString *const PTYCommandDidExitUserInfoKeyRemoteHost;
extern NSString *const PTYCommandDidExitUserInfoKeyDirectory;
extern NSString *const PTYCommandDidExitUserInfoKeyDataSource;
extern NSString *const PTYCommandDidExitUserInfoKeyStartLine;
extern NSString *const PTYCommandDidExitUserInfoKeyLineCount;
extern NSString *const PTYCommandDidExitUserInfoKeyURL;
extern NSString *const PTYSessionArrangementOptionsForDuplication;
extern NSString *const PTYSessionArrangementOptionsUnlimitedHistory;
extern NSString *const PTYSessionArrangementOptionsArchive;
extern NSString *const PTYSessionArrangementOptionsLargeContentProvider;
// When set, restoration will not launch a replacement program if there is
// no running program to attach to; the session is finalized showing its
// restored contents. Used for code-review/diff workgroup peers so a dead
// peer leaves its last output on screen instead of spawning a stray shell.
extern NSString *const PTYSessionArrangementOptionsInhibitRelaunch;
extern NSString *const PTYSessionDidRepairSavedArrangement;
extern NSString *const PTYSessionComposerPrefixUserDataKeyPrompt;
extern NSString *const PTYSessionComposerPrefixUserDataKeyDetectedByTrigger;

@protocol ExternalSearchResultsController;
@class FakeWindow;
@class PTYSessionSwiftState;
@class iTermAction;
@class iTermAnnouncementViewController;
@class iTermAutomaticProfileSwitcher;
@class iTermAutomaticProfileSwitchingSession;
@class iTermChannelClient;
@class iTermComposerManager;
@class iTermConductor;
@class iTermConductorRecovery;
@class iTermEchoProbe;
@class iTermExpect;
@class iTermImageWrapper;
@class iTermKeyBindingAction;
@class iTermNaggingController;
@class iTermPasteHelper;
@class iTermPathCompletionHelper;
@class iTermSSHReconnectionInfo;
@class iTermSessionTabStatus;
@class iTermSessionModeHandler;
@class iTermStatusBarViewController;
@class iTermSwiftyStringGraph;
@class iTermTailFindController;
@class iTermUpdateCadenceController;
@class iTermVariableReference;
@class iTermVariables;
@class iTermVariableScope;
@class PTYSessionPeerPort;
@class PTYSessionZoomState;
@class PTYTab;
@class PTYTask;
@class PTYTextView;
@class PasteContext;
@class PreferencePanel;
@protocol ProcessInfoProvider;
@class PTYSession;
@class SCPPath;
@class SSHIdentity;
@protocol VT100RemoteHostReading;
@class VT100Screen;
@class VT100Terminal;
@class iTermColorMap;
@class iTermController;
@class iTermNotificationController;
@class iTermQuickLookController;
@protocol iTermSessionScope;
@class SessionView;
@protocol iTermTriggersDataSource;
@class iTermSessionNoteModel;
@class iTermSessionToolbarItem;
@class TmuxGateway;
@class TmuxHistory;
@class TerminalFileDownload;

typedef NS_ENUM(NSInteger, SplitSelectionMode) {
    kSplitSelectionModeOn,
    kSplitSelectionModeOff,
    kSplitSelectionModeCancel,
    kSplitSelectionModeInspect,
    kSplitSelectionModeSelect
};

typedef enum {
    TMUX_NONE,
    TMUX_GATEWAY,  // Receiving tmux protocol messages
    TMUX_CLIENT  // Session mirrors a tmux virtual window
} PTYSessionTmuxMode;

// This is implemented by a view that contains a collection of sessions, nominally a tab.
@protocol PTYSessionDelegate<NSObject>

// Return the window controller for this session. This is the "real" one, not a
// possible proxy that gets subbed in during instant replay.
// `realParentWindow_` in PTYTab is weak and "non-nil only if parent is
// PseudoTerminal*", so callers must handle nil.
- (nullable NSWindowController<iTermWindowController> *)realParentWindow;

// A window controller which may be a proxy during instant replay.
// Backed by the same weak ref as -realParentWindow, so callers must handle nil.
- (nullable id<WindowControllerInterface>)parentWindow;

// Bind the hidden live pane while restoring a saved synthetic session.
- (void)session:(PTYSession *)synthetic setLiveSession:(PTYSession *)live;

// Provides a tab number for the ITERM_SESSION_ID environment variable. This
// may not correspond to the physical tab number because it's immutable for a
// given tab.
- (int)tabNumberForItermSessionId;

// Sibling sessions in this tab.
- (NSArray<PTYSession *> *)sessions;

// Remove aSession from the tab.
// Remove a dead session. This should be called from [session terminate] only.
- (void)removeSession:(PTYSession *)aSession;

// Is the tab this session belongs to currently visible?
- (BOOL)sessionBelongsToVisibleTab;

// The tab number as shown in the tab bar, starting at 1. May go into double digits.
- (int)tabNumber;

- (void)updateLabelAttributes;

// End the session (calling terminate normally or killing/hiding a tmux
// session), and closes the tab if needed.
- (void)closeSession:(PTYSession *)session;
- (void)softCloseSession:(PTYSession *)session;

// Sets whether the bell indicator should show.
- (void)setBell:(BOOL)flag;

// Something changed with the profile that might cause the window to be blurred.
- (void)recheckBlur;

// Indicates if this session is the active one in its tab, even if the tab
// isn't necessarily selected.
- (BOOL)sessionIsActiveInTab:(PTYSession *)session;

// Is this session active in a currently selected tab? This ignores whether the
// window is key.
- (BOOL)sessionIsActiveInSelectedTab:(PTYSession *)session;

// Do two or more panes in this tab have different (non-nil) tab colors?
- (BOOL)sessionTabHasMultipleDistinctTabColors;

// Session-initiated name change. Nullable so implementations cope with a session
// that has no computed name yet; -[PTYTab updateTabTitleForCurrentSessionName:],
// which the implementation forwards to, is reached that way from -updateTabTitle.
- (void)nameOfSession:(PTYSession *)session didChangeTo:(nullable NSString *)newName;

// Session-initiated font size. May cause window size to adjust.
- (void)sessionDidChangeFontSize:(PTYSession *)session
                    adjustWindow:(BOOL)adjustWindow;

// Session-initiated resize.
- (BOOL)sessionInitiatedResize:(PTYSession*)session width:(int)width height:(int)height;

// Select the "next" session in this tab.
- (void)nextSession;

// Select the "previous" session in this tab.
- (void)previousSession;

// Does the tab have a maximized pane?
- (BOOL)hasMaximizedPane;

// Lock all sessions in this tab.
- (void)lockAllSessionsInTab;

// Unlock all sessions in this tab.
- (void)unlockAllSessionsInTab;

// Are all sessions in this tab locked?
@property (nonatomic, readonly) BOOL areAllSessionsInTabLocked;

// Is any session in this tab locked?
@property (nonatomic, readonly) BOOL isAnySessionInTabLocked;

// Make session active in this tab. Assumes session belongs to thet ab.
- (void)setActiveSession:(PTYSession*)session;
- (void)setActiveSessionPreservingMaximization:(PTYSession *)session;

// Index of the tab. 0-based.
- (int)number;

// Make the containing tab selected in its window. The window may not be visible, though.
- (void)sessionSelectContainingTab;

// Add the session to the restorableSession.
- (void)addSession:(PTYSession *)self toRestorableSession:(iTermRestorableSession *)restorableSession;

// Unmaximize the maximized pane (if any) in the tab.
- (void)unmaximize;

// Tmux window number (a tmux window is like a tab).
- (void)setTmuxFontTable:(iTermFontTable *)fontTable
                hSpacing:(double)horizontalSpacing
                vSpacing:(double)verticalSpacing;

// The tmux window title changed.
- (void)sessionDidChangeTmuxWindowNameTo:(NSString *)newName;

// Returns the objectSpecifier of the tab (used to identify a tab for AppleScript).
- (NSScriptObjectSpecifier *)objectSpecifier;

// Returns the tmux window ID of the containing tab. -1 if not tmux.
- (int)tmuxWindow;

// If the tab is a tmux window, this gives its name.
- (nullable NSString *)tmuxWindowName;


// Indicates if the splits in a tmux tab are currently being dragged. Affects how resizing works for tmux tabs.
- (BOOL)sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged;

// As above but for all tabs, not just tmux.
- (BOOL)sessionBelongsToTabWhoseSplitsAreBeingDragged;

// User double clicked on title bar
- (void)sessionDoubleClickOnTitleBar:(PTYSession *)session;

// Returns the 0-based pane number to use in $ITERM_SESSION_ID.
- (NSUInteger)sessionPaneNumber:(PTYSession *)session;

// The background color changed.
- (void)sessionBackgroundColorDidChange:(PTYSession *)session;

- (void)sessionKeyLabelsDidChange:(PTYSession *)session;

- (void)sessionCurrentDirectoryDidChange:(PTYSession *)session;
- (void)sessionCurrentHostDidChange:(PTYSession *)session;
- (void)sessionProxyIconDidChange:(PTYSession *)session;
- (void)sessionDidRestart:(PTYSession *)session;

// Remove a session from the tab, even if it's the only one.
- (void)sessionRemoveSession:(PTYSession *)session;

// Returns the size of the tab in rows x cols. Initial tmux client size.
- (VT100GridSize)sessionTmuxSizeWithProfile:(Profile *)profile;

// Whether metal is allowed has changed
- (void)sessionUpdateMetalAllowed;
- (void)sessionDidChangeMetalViewAlphaValue:(PTYSession *)session to:(CGFloat)newValue;

// Amount of transparency changed (perhaps to none!)
- (void)sessionTransparencyDidChange;

// Scrollback buffer cleared.
- (void)sessionDidClearScrollbackBuffer:(PTYSession *)session;

- (iTermVariables *)sessionTabVariables;
- (void)sessionDuplicateTab;

- (BOOL)sessionShouldAutoClose:(PTYSession *)session;
- (void)sessionDidChangeGraphic:(PTYSession *)session
                     shouldShow:(BOOL)shouldShow
                          image:(nullable NSImage *)image;
- (NSView *)sessionContainerView:(PTYSession *)session;


- (void)sessionDraggingEntered:(PTYSession *)session;
- (void)sessionDraggingExited:(PTYSession *)session;

- (BOOL)sessionShouldSendWindowSizeIOCTL:(PTYSession *)session;

- (void)sessionDidInvalidateStatusBar:(PTYSession *)session;
- (void)sessionAddSwiftyStringsToGraph:(iTermSwiftyStringGraph *)graph;
- (iTermVariableScope *)sessionTabScope;
- (void)sessionDidReportSelectedTmuxPane:(PTYSession *)session;
- (void)sessionDidUpdatePaneTitle:(PTYSession *)session;
- (void)sessionDidSetWindowTitle:(NSString *)title;
- (void)sessionJobDidChange:(PTYSession *)session;
- (void)sessionEditActions;
- (void)sessionEditSnippets;
- (void)session:(PTYSession *)session
setBackgroundImage:(nullable iTermImageWrapper *)image
           mode:(iTermBackgroundImageMode)imageMode
backgroundColor:(nullable NSColor *)backgroundColor;
- (nullable iTermImageWrapper *)sessionBackgroundImage;
- (iTermBackgroundImageMode)sessionBackgroundImageMode;
- (CGFloat)sessionBlend;
- (void)sessionDidUpdatePreferencesFromProfile:(PTYSession *)session;

// Signals that the session's desired toolbar items may have changed. The tab
// should run its chrome update (which calls setToolbarItems: on the view and
// refits the session if the toolbar's presence changed).
- (void)sessionDidChangeDesiredToolbarItems:(PTYSession *)session;
- (nullable id<iTermSwipeHandler>)sessionSwipeHandler;
- (BOOL)sessionIsInSelectedTab:(PTYSession *)session;
- (void)sessionDidResize:(PTYSession *)session;
- (BOOL)sessionPasswordManagerWindowIsOpen;
- (BOOL)sessionShouldDragWindowByPaneTitleBar:(PTYSession *)session;
- (void)sessionSubtitleDidChange:(PTYSession *)session;
- (void)sessionTabStatusDidChange:(PTYSession *)session;
- (void)sessionActivate:(PTYSession *)session;

- (void)session:(PTYSession *)session setFilter:(nullable NSString *)filter;
- (nullable PTYSession *)sessionSyntheticSessionFor:(PTYSession *)live;
- (void)sessionClose:(PTYSession *)session;
- (void)sessionProcessInfoProviderDidChange:(PTYSession *)session;
- (void)sessionSwapWithSessionInDirection:(int)direction;
- (BOOL)sessionBelongsToHotkeyWindow:(PTYSession *)session;
- (void)swapSession:(PTYSession *)existing withBuriedSession:(PTYSession *)buried;
- (void)session:(PTYSession *)session progressDidChange:(VT100ScreenProgress)progress;
- (void)sessionActivateSession:(PTYSession *)session
                    amongPeers:(PTYSessionPeerPort *)peerPort
                   moveToolbar:(BOOL)moveToolbar;

@end

@class SessionView;
@interface PTYSession : NSResponder <
    iTermEchoProbeDelegate,
    iTermFindDriverDelegate,
    iTermTmuxControllerSession,
    iTermUniquelyIdentifiable,
    iTermWeaklyReferenceable,
    PTYTextViewDelegate,
    VT100ScreenDelegate>
@property(nonatomic, weak, nullable) id<PTYSessionDelegate> delegate;

// A session is active when it's in a visible tab and it needs periodic redraws (something is
// blinking, it isn't idle, etc), or when a background tab is updating its tab label. This controls
// how often -updateDisplay gets called to check for dirty characters and invalidate dirty rects,
// update the tab and window titles, stop "tail find" (searching the live session repeatedly
// because the find window is open), and evaluating partial-line triggers.
@property(nonatomic, assign) BOOL active;

@property(nonatomic, assign) BOOL alertOnNextMark;
// Prevents the pane from being dragged or detached.
@property(nonatomic, assign) BOOL locked;
// Floating session note model.
@property(nonatomic, retain, nullable) iTermSessionNoteModel *sessionNoteModel;
// This comes from prefs and is kept up to date.
@property(nonatomic, copy, nullable) NSColor *tabColor;

// Seconds (monotonic) since the rendered screen contents last changed, i.e.
// since the last textViewDidFindDirtyRects. Used by the orchestrator's
// tab-status escalation backstop to tell an actively-updating session from a
// visually quiet one.

// The monotonic (it_timeSinceBoot) timestamp of that last change. Compared
// for equality across checks so the backstop can tell whether the screen has
// changed since it last read it (an unchanged screen yields the same verdict,
// so there's no point re-checking).

// Whether textViewDidFindDirtyRects has fired at least once. Until it has,
// the two properties above describe session creation, not an actual screen
// change, so consumers reporting "screen last changed N ago" should treat
// the age as unknown rather than implying fresh output.
@property(nonatomic, readonly) BOOL screenContentsHaveEverChanged;

@property(nonatomic, readonly, nullable) DVR *dvr;
@property(nonatomic, readonly, nullable) DVRDecoder *dvrDecoder;
// Returns the "real" session while in instant replay, else nil if not in IR.
@property(nonatomic, retain, nullable) PTYSession *liveSession;
@property(nonatomic, readonly, nullable) FakeWindow *liveSessionWindow;
@property(nonatomic, readonly) BOOL canInstantReplayPrev;
@property(nonatomic, readonly) BOOL canInstantReplayNext;

@property(nonatomic, readonly) BOOL isTmuxClient;

// Does the session have new output? Used by -[PTYTab updateLabelAttributes] to color the tab's title
// appropriately.
@property(nonatomic, assign) BOOL newOutput;


// Array of subprocessess names. WARNING: This forces a synchronous update of the process cache.
// It is up-to-date but too slow to call frequently.
// The first value is the name and the second is the process title.

// Is the session idle? Used by updateLabelAttributes to send a user notification when processing ends.
@property(nonatomic, assign) BOOL havePostedIdleNotification;

// Is there new output for the purposes of user notifications? They run on a different schedule
// than tab colors.
@property(nonatomic, assign) BOOL havePostedNewOutputNotification;

@property(nonatomic, readonly) iTermSessionNameController *nameController;

// Returns the presentationName from the nameController. This is only here because
// it's nearly impossible to find all the call sites for it.

// The window title that should be used when this session is current. Otherwise defaultName
// should be used.

// The path to the proxy icon that should be used when this session is current. If is nil the current directory icon
// is shown.
@property(nonatomic, retain, nullable) NSURL *preferredProxyIcon;

// Shell wraps the underlying file descriptor pair.
@property(nonatomic, retain) PTYTask *shell;

// The value of the $TERM environment var.
@property(nonatomic, copy, nullable) NSString *termVariable;

// The value of the $COLORFGBG environment var.
@property(nonatomic, copy, nullable) NSString *colorFgBgVariable;

// Screen contents, plus scrollback buffer.
@property(nonatomic, retain) VT100Screen *screen;

// The view in which this session's objects live. Can't call this from swift because of dependency madness.
// nil before -setScreenSize:parent: runs and after -terminate.
@property(nonatomic, retain, nullable) SessionView *view;

// The view that contains all the visible text in this session and that does most input handling.
// This is the one and only subview of the document view of -scrollview.
// nil before init completes and after -terminate.
@property(nonatomic, retain, nullable) PTYTextView *textview;
@property(nonatomic, readonly) NSStringEncoding encoding;

// Send a character periodically.
@property(nonatomic, assign) BOOL antiIdle;

// The code to send in the anti idle timer.
@property(nonatomic, assign) char antiIdleCode;

// The interval between sending anti-idle codes.
@property(nonatomic, assign) NSTimeInterval antiIdlePeriod;

// If true, close the tab when the session ends.
@property(nonatomic, assign) iTermSessionEndAction endAction;

// Should ambiguous-width characters (e.g., Greek) be treated as double-width? Usually a bad idea.
@property(nonatomic, assign) BOOL treatAmbiguousWidthAsDoubleWidth;

// True if mouse movements are sent to the host.
@property(nonatomic, readonly) BOOL xtermMouseReporting;

// True if the mouse wheel movements are sent to the host.
@property(nonatomic, assign) BOOL xtermMouseReportingAllowMouseWheel;
@property(nonatomic, assign) BOOL xtermMouseReportingAllowClicksAndDrags;

// Profile for this session. Nil between -initSynthetic: and the first
// -setProfile: (e.g., during arrangement restore where -setView: lands
// before the profile is wired in). Use -justProfile when you want a
// guaranteed non-nil dictionary (defaults to @{}) for read-only lookups.
@property(nonatomic, copy, nullable) Profile *profile;

// Like -profile but returns @{} instead of nil when no profile has been
// assigned yet. For Swift call sites that just want to look up keys.

// Return the address book that the session was originally created with.
@property(nonatomic, readonly, nullable) Profile *originalProfile;

// tty device

@property(nonatomic, assign) iTermBackgroundImageMode backgroundImageMode;

// Blend level as specified in this session's profile.

// Filename of background image.
@property(nonatomic, copy, nullable) NSString *backgroundImagePath;  // Used by scripting
@property(nonatomic, retain, nullable) iTermImageWrapper *backgroundImage;


@property(nonatomic, readonly) BOOL exited;

// Is bell currently in ringing state?
@property(nonatomic, assign) BOOL bell;


// Returns whether this session considers itself eligible to use the Metal renderer.
@property(nonatomic, readonly) BOOL metalAllowed;

// Controls whether this session uses the Metal renderer.

// Has this session's bookmark been divorced from the profile in the ProfileModel? Changes
// in this bookmark may happen independently of the persistent bookmark.
// You should usually not assign to this; instead use divorceAddressBookEntryFromPreferences.
@property(nonatomic, assign, readonly) BOOL isDivorced;

// Ignore resize notifications. This would be set because the session's size mustn't be changed
// due to temporary changes in the window size, as code later on may need to know the session's
// size to set the window size properly.
@property(nonatomic, assign) BOOL ignoreResizeNotifications;

// This number (int) imposes an ordering on session activity time.
@property(nonatomic, retain, nullable) NSNumber *activityCounter;

// Monotonically increasing ordinal stamped from a global counter when this
// session becomes the active session (within a tab) or its window becomes
// frontmost. 0 means it has never been active. Used for cross-window MRU
// sorting (e.g. by the Open Quickly picker).
@property(nonatomic) NSInteger lastActivityOrdinal;

// Last visited interval for next/previous mark and annotation navigation.
@property(nonatomic, strong, nullable) Interval *currentMarkOrNotePosition;

// Image for dragging one session.


@property(nonatomic, retain, nullable) TmuxController *tmuxController;

// Call this on tmux clients to get the session with the tmux gateway.

@property(nonatomic, strong, nullable) id<VT100RemoteHostReading> currentHost;


// FinalTerm
@property(nonatomic, readonly, nullable) NSString *currentCommand;
@property(nonatomic, readonly, nullable) NSString *currentCommandUpToCursor;

// Session is not in foreground and notifications are enabled on the screen.


@property(nonatomic, assign) BOOL highlightCursorLine;

// The computed label
@property(nonatomic, readonly, nullable) NSString *badgeLabel;
@property(nonatomic, readonly, nullable) NSString *subtitle;
@property(nonatomic, readonly, nullable) iTermSessionTabStatus *tabStatus;
- (void)clearTabStatus;

// Commands issued, directories entered, and hosts connected to during this session.
@property(nonatomic, readonly) NSArray<NSString *> *commands;
@property(nonatomic, readonly) NSMutableArray<NSString *> *directories;  // of NSString
@property(nonatomic, readonly) NSMutableArray<id<VT100RemoteHostReading>> *hosts;  // of VT100RemoteHost

@property (nonatomic, readonly) iTermVariables *variables;
@property (nonatomic, readonly) iTermVariableScope<iTermSessionScope> *variablesScope;
@property (nonatomic, readonly) iTermVariableScope *genericScope;

@property(atomic, readonly) PTYSessionTmuxMode tmuxMode;

// Has output been received recently?

// Indicates if you're at the shell prompt and not running a command. Returns
// NO if shell integration is not in use.
@property(nonatomic, readonly) BOOL isAtShellPrompt;

// Has it been at least a second since isProcessing became false?

// Tries to return the current local working directory without resolving symlinks (possible if
// shell integration is on). If that can't be done then the current local working directory with
// symlinks resolved is returned.
@property(nonatomic, readonly, nullable) NSString *currentLocalWorkingDirectory;
@property(nonatomic, readonly, nullable) NSString *lastLocalDirectory;

// If a restored local working directory is unavailable, launch in the home directory and retain
// the requested path long enough to explain the fallback in the terminal.
@property(nonatomic, nullable, copy) NSString *unavailableWorkingDirectory;

// Async version of currentLocalWorkingDirectory.
- (void)asyncCurrentLocalWorkingDirectory:(void (^)(NSString * _Nullable pwd))completion;
- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectory:(void (^)(NSString * _Nullable pwd))completion;


// Like the above but filters by SSH identity of the new session.
// If newSessionSSHIdentity is non-nil, only returns a directory if it came from the same SSH host.
- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:(nullable SSHIdentity *)newSessionSSHIdentity
                                                                       completion:(void (^)(NSString * _Nullable pwd))completion
    NS_SWIFT_NAME(initialDirectoryForNewSession(sshIdentity:completion:));

// Gets the local directory as URL. Weirdly, combines the remote hostname and the local path because this is really only used for the proxy icon.
// (Wave 29: moved to SwiftSupport)

// A UUID that uniquely identifies this session.
// Used to link serialized data back to a restored session and to link content
// from an arrangement provided to us by the OS during system window restoration with a
// session in a saved arrangement when we're opening a saved arrangement at
// startup instead of respecting the wishes of system window restoration.
// Also used by the websocket API to reference a session.
@property(nonatomic, readonly) NSString *guid;

// A stable identifier that, unlike guid, survives a shell reload
// (replaceTerminatedShellWithNewInstance rotates guid but leaves this alone) and
// is serialized into the arrangement so it also survives state restoration.
// Format "ptys_" + Crockford base32 (see iTermStableSessionID). Preferred over
// guid for binding a chat or a companion reference to a session.
@property(nonatomic, readonly) NSString *stableID;

// Indicates if this session predates a tmux split pane. Used to figure out which pane is new when
// layout changes due to a user-initiated pane split.
@property(nonatomic, assign) BOOL sessionIsSeniorToTmuxSplitPane;

// If we want to show quicklook this will not be nil.

@property(nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *keyLabels;
@property(nonatomic) BOOL copyMode;

// Is the user currently typing at a password prompt?
@property(nonatomic, readonly) BOOL passwordInput;

@property(nonatomic) BOOL isSingleUseSession;
@property(nonatomic) BOOL overrideGlobalDisableMetalWhenIdleSetting;
@property(nonatomic, readonly, nullable) NSColor *textColorForStatusBar;
// May be nil before the colormap has been populated (e.g., during early
// init, before -setPreferencesFromAddressBookEntry: runs).
@property(nonatomic, readonly) iTermEchoProbe *echoProbe;
@property(nonatomic) BOOL shortLivedSingleUse;
@property(nonatomic) BOOL needsNewTerminalKeyboardForced;

// nil unless this session has an active workgroup instance.
@property(nonatomic, readonly, nullable) NSArray<iTermSessionToolbarItem *> *desiredToolbarItems;
@property(nonatomic, retain, nullable) NSMutableDictionary<NSString *, NSString *> *hostnameToShell;  // example.com -> fish
@property(nonatomic, readonly) NSString *sessionId;
@property(nonatomic, strong, nullable) PTYSessionZoomState *savedStateForZoom;  // set in synthetic sessions, not in live sessions.
@property(nonatomic) BOOL inScreenshotMode;  // set for synthetic sessions used for screenshot capture
// Set on the synthetic session when entering instant replay: the window frame from
// before replay. Instant replay shrinks the window because the synthetic session drops
// the live session's chrome (peer-mode toolbar, gutter panels); this lets the exit
// restore the window exactly instead of leaving it short. nil for non-replay synthetics.
@property(nonatomic, strong, nullable) NSValue *savedWindowFrameForInstantReplay;

// Excludes SESSION_ARRANGEMENT_CONTENTS. Nil if session not created from arrangement.
@property(nonatomic, copy, nullable) NSDictionary *foundingArrangement;
@property(nonatomic, readonly, nullable) id<ProcessInfoProvider> processInfoProvider;
@property(nonatomic, strong, nullable) NSCursor *defaultPointer;
@property(nonatomic, readonly, nullable) iTermConductor *conductor;
@property(nonatomic, readonly) iTermExpect *expect;
@property(nonatomic, readonly) iTermSessionModeHandler *modeHandler;
@property(nonatomic, strong, nullable) iTermPathCompletionHelper *pathCompletionHelper;
@property(nonatomic, readonly) NSMutableArray<iTermChannelClient *> *channelClients;
@property(nonatomic, copy, nullable) NSString *channelUID;
@property(nonatomic, copy, nullable) NSString *channelParentGuid;

// Autodetected dominant color, otherwise configured bg color
@property(nonatomic, readonly) BOOL abortBury;
@property(nonatomic, readonly) BOOL isArchive;
@property(nonatomic, retain) iTermAutomaticProfileSwitcher *automaticProfileSwitcher;
@property(nonatomic, readonly, nullable) iTermAutomaticProfileSwitchingSession *apsContext;

@property(nonatomic, readonly, retain) iTermNaggingController *naggingController;
@property(nonatomic, readonly, strong) PTYSessionSwiftState *swiftState;
@property(nonatomic, retain, nullable) iTermPasteHelper *pasteHelper;
@property(nonatomic, readonly, strong) iTermUpdateCadenceController *cadenceController;
@property(nonatomic, assign) BOOL textViewWrapperUseMetal;
@property(nonatomic, readonly, strong) iTermComposerManager *composerManager;
@property(nonatomic, readonly, nullable) iTermComposerManager *existingComposerManager;
@property(nonatomic, readonly) iTermActivityInfo activityInfo;
@property(nonatomic, readonly) NSSet<NSString *> *overriddenProfileFields;
@property(nonatomic, readonly) id<iTermTriggersDataSource> triggersDataSource;
@property(nonatomic, assign) BOOL sshProfileStateActive;
#pragma mark - methods

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure;
+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator;
+ (void)registerBuiltInFunctions;
+ (NSMapTable<NSString *, PTYSession *> *)sessionMap;

- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initSynthetic:(BOOL)synthetic NS_DESIGNATED_INITIALIZER;


// Jump to a particular point in time.
- (long long)irSeekToAtLeast:(long long)timestamp;

// Begin showing DVR frames from some live session.
- (void)setDvr:(nullable DVR*)dvr liveSession:(nullable PTYSession*)liveSession;
- (void)clearInstantReplay;


// Append a bunch of lines from this (presumably synthetic) session from another (presumably live)
// session.
- (void)appendLinesInRange:(NSRange)rangeOfLines fromSession:(PTYSession *)source;

// Go forward/back in time. Must call setDvr:liveSession: first.

// Session specific methods

- (void)textViewFontDidChange;

- (void)startProgram:(NSString *)program
                 ssh:(BOOL)ssh
         environment:(nullable NSDictionary *)prog_env
         customShell:(nullable NSString *)customShell
              isUTF8:(BOOL)isUTF8
       substitutions:(nullable NSDictionary *)substitutions
         arrangement:(nullable NSString *)arrangement
     fromArrangement:(BOOL)fromArrangement
          completion:(nullable void (^)(BOOL))completion;

- (void)setExitedSilently:(BOOL)exited;

// Acts like the user pressing cmd-W but without confirmation.

- (void)terminate;

// Moved to Wave 32 Swift Implementations

// Preferences

// Call this after the profile changed. If not divorced, the profile and
// settings are updated. If divorced, changes are found in the session and
// shared profiles and merged, updating this object's addressBookEntry and
// overriddenFields.
- (BOOL)reloadProfile;

- (void)inheritDivorceFrom:(PTYSession *)parent decree:(NSString *)decree;

// Records that the user just sent input to this session. Broadcastable writes
// call this themselves; call it explicitly only for a user-initiated write that
// deliberately does not broadcast, such as password entry. Drives the cursor
// movement animation gate.

// Moved to Wave 32 Swift Implementations
- (NSRect)textViewCursorFrameInScreenCoords;
- (iTermTailFindController *)tailFindController;

// PTYTextView
- (void)paste:(nullable id)sender;
- (void)insertText:(NSString *)string;
// Paste `string` literally (no bracketing, no warnings), waiting `delay` seconds
// after any in-progress paste drains before writing it. Used to submit a
// preceding bracketed paste with a Return without the Return being absorbed into
// the paste. See -[iTermPasteHelper pasteLiteralString:afterDelay:].

// Resize the grid the way a terminal-initiated resize does, honoring the same
// window-fitting logic. Note the unusual argument convention: proposedSize.width
// is the desired row count and proposedSize.height is the desired column count
// (a value of -1 means "keep the current dimension" and 0 means "as many as the
// window allows").


// Assigns a new GUID to the session so that changes to the bookmark will not
// affect it. Returns the GUID of a divorced bookmark. Does nothing if already
// divorced, but still returns the divorced GUID.
- (NSString*)divorceAddressBookEntryFromPreferences;
- (void)remarry;

// After divorcing, if there are already profile values that differ from underlying, call this to
// set overridden fields.
- (void)refreshOverriddenFields;

// Call refresh on the textview and schedule a timer if anything is blinking.
- (void)refresh;

// Show the find view
- (void)stopFiltering;

// The dcsID identifies the parser associated with this session. Parsers run in
// a different thread and communication between the main thread and the parser
// thread use the dcsID to ensure that the current parser is still the one that
// the main thread is expecting.



- (BOOL)canChangeProfileInArrangement;
- (void)changeProfileInArrangement;

- (void)tmuxDidDisconnect;

// Kill the running command (if possible), print a banner, and rerun the profile's command.
- (void)restartSession;

// Like restartSession, but replace the program before relaunching. Used by
// workgroups so a "reload" button or a per-file diff selector can restart
// the session with a different command instead of just typing keystrokes
// into whatever's running.
- (void)restartSessionWithCommand:(nullable NSString *)command;


// Change the current profile but keep the name the same.


// Set a value in the session's dictionary without affecting the backing profile.
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues reload:(BOOL)reload;


// Detach an ordinary, window-backed pane without stopping its PTY.
@property(nonatomic, readonly) BOOL canMoveToBackground;

// Also supports tmux hiding and workgroup peers created without a window.
- (void)bury;

- (void)uploadFiles:(NSArray<NSString *> *)localFilenames toPath:(SCPPath *)destinationPath;
- (void)tearDownTmuxGatewayConnection;
- (void)replaceTerminatedShellWithNewInstance;
- (void)abortFileUpload;
- (void)screenSetWindowTitle:(NSString *)title;
- (void)screenSetIconName:(NSString *)theName;
- (void)enqueueComposerCommand:(NSString *)command;
- (void)forwardComposerMenuItem:(NSMenuItem *)menuItem;
- (void)findSlowCompletionsWithPrefix:(NSString *)prefix
                        inDirectories:(NSArray<NSString *> *)directories
                     workingDirectory:(nullable NSString *)workingDirectory
                             maxCount:(NSInteger)maxCount
                           executable:(BOOL)executable
                           completion:(void (^)(NSArray<NSString *> *))completion;
- (void)openPreferencesPanel:(PreferencePanel *)panel
                 profileGuid:(nullable NSString *)guid
         componentIdentifier:(nullable NSString *)identifier;
- (void)applyActionObject:(id)action;
- (ProfileModel *)profileModel;
- (nullable iTermSSHReconnectionInfo *)popPendingSSHJump;
- (NSArray<iTermSSHReconnectionInfo *> *)remainingPendingSSHJumps;
- (void)replaceSSHConductorWith:(nullable iTermConductor *)newConductor
           removeChannelClients:(BOOL)removeChannelClients;

- (void)profileNameDidChangeTo:(NSString *)name;
- (void)updateStatusBarStyle;
- (void)sync;

#pragma mark - Built-in Functions


#pragma mark - Triggers

@property (nonatomic, readonly) BOOL buffering;
@property (nonatomic, readonly, nullable) NSArray<NSDictionary *> *triggerProfileDicts;

- (void)toggleBufferInput;
- (int)screenWindowIndex;
- (int)screenTabIndex;
- (int)screenViewIndex;

#pragma mark - Wave 3 Coordinator Bridges

@property(nonatomic, readonly) iTermOptionKeyBehavior optionKey;
@property(nonatomic, readonly) iTermOptionKeyBehavior rightOptionKey;
@property(nonatomic, readonly, copy, nullable) NSDictionary *sessionEnvironment;
@property(nonatomic, readonly, nullable) iTermSessionTabStatus *existingTabStatus;
@property(nonatomic, readonly, nullable) iTermImageWrapper *effectiveBackgroundImage;
@property(nonatomic, readonly) iTermBackgroundImageMode effectiveBackgroundImageMode;
@property(nonatomic, readonly) BOOL inLiveResize;
@property(nonatomic, readonly) BOOL useAdaptiveFrameRateSetting;
@property(nonatomic, readonly) NSInteger adaptiveFrameRateThroughputThreshold;
@property(nonatomic, readonly) NSInteger estimatedThroughput;

- (void)screenSendReportData:(NSData *)data;
- (void)withWindowAdjustmentDisabled:(void (^NS_NOESCAPE)(void))block;
- (void)clearTailFindController;

#pragma mark - Wave 6 Coordinator Bridges

@property(nonatomic, readonly) BOOL sessionExited;
@property(nonatomic, readonly) BOOL terminalReportsFocus;
- (BOOL)textViewOrComposerIsFirstResponder;
- (void)recordFocusReportDate:(NSDate *)date;
- (void)sendFocusReportGained:(BOOL)gained;

#pragma mark - Wave 7 Coordinator Bridges

@property(nonatomic, readonly) VT100TerminalKeyReportingFlags screenTerminalKeyReportingFlags;
@property(nonatomic, readonly) int screenModifyOtherKeysMode;
@property(nonatomic) iTermKeyMappingMode sessionKeyMappingMode;
@property(nonatomic, readonly, nullable) NSString *conductorUName;
@property(nonatomic, readonly) BOOL hasBellReceivedTrigger;
- (void)setScreenSuppressAllOutput:(BOOL)suppress;
- (void)notifyBellMonitorDidResumeOutput;
- (BOOL)bellMonitorShouldIgnoreAudible:(BOOL)audible visible:(BOOL)visible;
- (void)fireBellReceivedTrigger;
- (void)flashBellIndicator;
- (void)recordKeyReportingFlagsDidChangeWithWholeValueReplaced:(BOOL)wholeValueReplaced;
- (void)runFileDropCoprocessWithCommandLine:(NSString *)commandLine;

- (void)didUpdateCurrentDirectory:(NSString *)newPath;

#pragma mark - Wave 8 Coordinator Bridges

- (void)showTextViewFireworks;
- (void)beginFlashingFullScreenIndicator;
- (void)performJiggle;
- (void)notifyBoundVariableDidChange:(NSString *)key value:(nullable id)value;

#pragma mark - Wave 9 Coordinator Bridges

- (void)cadenceWillStartLiveResize;
- (void)cadenceLiveResizeDidEnd;
- (void)cadenceDidHandleInputWithThroughput:(NSInteger)throughput;

#pragma mark - Wave 17 Coordinator Bridges

@property(nonatomic, readonly, copy, nullable) NSString *reusableCookie;
@property(nonatomic, readonly) BOOL hasInstantReplay;
@property(nonatomic) NSUInteger arrangementSSHState;

- (nullable NSDictionary *)arrangementSessionHotkeyDictionary;
- (void)restoreArrangementSessionHotkeyDictionary:(NSDictionary *)shortcutDictionary;
- (void)encodeKeyLabelsInto:(id<iTermEncoderAdapter>)encoder;
- (void)restoreKeyLabelsFromArrangement:(NSDictionary *)arrangement
                       updateStatusLine:(BOOL)updateStatusLine;
- (nullable NSArray<NSString *> *)overriddenArrangementFieldsWithReplacementProfile:(nullable Profile *)replacementProfile;
- (void)encodeDirectoryTrackerArrangementWith:(id<iTermEncoderAdapter>)encoder;
- (void)restoreDirectoryTrackerFromArrangement:(NSDictionary *)arrangement;
- (void)recordLastRemoteHostInDirectoryTracker:(nullable id<VT100RemoteHostReading>)host;
- (void)restoreShellCommandHistory:(NSArray *)commands;
- (void)restoreTabStatus:(iTermSessionTabStatus *)tabStatus;
- (void)sessionProfileDidChange;
- (void)attachMetalGlueDataSourceToSessionView:(SessionView *)sessionView;
- (void)setPendingSSHJumps:(NSArray<iTermSSHReconnectionInfo *> *)jumps;
- (void)setArchiveFlag:(BOOL)isArchive;
- (void)setAbortBuryFlag:(BOOL)abortBury;
- (void)setArrangementGUID:(nullable NSString *)guid;
- (void)adoptRestoredIdentityWithGUID:(NSString *)guid
                             stableID:(nullable NSString *)stableID;
- (void)restoreCurrentRemoteHost:(id<VT100RemoteHostReading>)host
                             pwd:(nullable NSString *)pwd;

#pragma mark - Wave 18 Coordinator Bridges

@property(nonatomic, readonly) pid_t titleRootPID;
@property(nonatomic, readonly, copy, nullable) NSString *jobName;

- (void)setEventTriggerForegroundJobAncestors:(nullable NSArray<NSString *> *)ancestors;
- (BOOL)profileOverridesContainsKey:(NSString *)key;
- (void)applyBackgroundImageProfile:(Profile *)profile;
- (void)setTransparencyAffectsOnlyDefaultBackgroundColorFlag:(BOOL)value;
- (void)applyProfileEncoding:(NSStringEncoding)encoding
                termVariable:(nullable NSString *)termVariable
              unicodeVersion:(NSInteger)unicodeVersion
                    terminal:(nullable VT100Terminal *)terminal;
- (void)ensureAutomaticProfileSwitchingContext;
- (void)recordLastResizeTimestamp:(NSTimeInterval)timestamp;
- (void)startTailFindIfVisible;

#pragma mark - Wave 21 Coordinator Bridges

@property(nonatomic, readonly) BOOL isSyntheticSession;
@property(nonatomic, readonly) BOOL isInitializationFinished;
@property(nonatomic, readonly, nullable) TerminalFileDownload *activeFileDownload;

- (void)setExitedState:(BOOL)exited;
- (void)clearConductorForRestart;
- (void)assignFreshShell:(PTYTask *)shell withGUID:(NSString *)guid;
- (void)finishSessionTerminationPreClose;
- (void)removeSessionFromHotkeyController;
- (void)updateDebouncedPasswordInput;
- (void)recordExecutorOutputActivityWithNewOutput:(BOOL)recordNewOutput;
- (void)showSimpleWarningAnnouncement:(NSString *)message identifier:(NSString *)identifier;
- (void)handleFileReceiptEndedUnexpectedly;
- (void)setCurrentForegroundJobProcessInfoFromCachedProvider;
- (void)stopContinuousTailFind;
- (void)saveUpdateDisplayCadenceLog;
- (void)pollTitleRefresh;

#pragma mark - Wave 25 Coordinator Bridges

@property(nonatomic, strong, nullable) TextViewWrapper *textViewWrapper;
@property(nonatomic, strong, nullable) NSColor *sessionCursorGuideColor;
@property(nonatomic, assign) BOOL sessionUseActivePaneBorder;
@property(nonatomic, strong, nullable) NSColor *sessionActivePaneBorderColor;
@property(nonatomic, assign) BOOL cursorGuideSettingHasChanged;
@property(nonatomic, readonly) BOOL promptStateAllowsAutoComposer;
@property(nonatomic, readonly, nullable) VT100MutableScreenConfiguration *mutableScreenConfig;
@property(nonatomic, readonly) BOOL printerCanPrintWithoutRequest;
@property(nonatomic, readonly) BOOL sessionClearScrollbackAllowed;
@property(nonatomic, readonly) BOOL sessionSupportsOSC52;
@property(nonatomic, readonly) BOOL sessionIsRestartable;
@property(nonatomic, readonly) BOOL sessionBellFlag;

- (void)setSessionBellFlag:(BOOL)flag;
- (void)attachMetalGlueToTextView:(nullable PTYTextView *)textView;
- (void)bindShellDelegateToTaskLifecycle;
- (void)resetAntiIdleState;
- (void)offerTaskLifecycleRestart;
- (void)syncCheckingTriggers:(VT100ScreenTriggerCheckType)checkTriggers;
- (void)selectProfileOverrides:(NSDictionary *)newProfile
                preservingName:(BOOL)preserveName
                  adjustWindow:(BOOL)adjustWindow;
- (void)applyProfileToScreenConfig:(VT100MutableScreenConfiguration *)config
                              dark:(BOOL)dark;
- (BOOL)shouldAlertForConfiguration;
- (void)sendCommand:(NSString *)command;

#pragma mark - Wave 29 Coordinator Bridges

@property(nonatomic, readonly) BOOL isProfileInitialized;
@property(nonatomic, readonly, copy, nullable) NSString *arrangementGUIDValue;
@property(nonatomic, readonly) NSTimeInterval lastResizeTimestamp;
@property(nonatomic, readonly) BOOL sessionClearScrollbackAllowedDirect;

- (void)markProfileInitialized;
- (void)attachMetalGlueDataSourceToView:(SessionView *)view useMetal:(BOOL)useMetal;
- (void)setSessionTmuxPaused:(BOOL)paused allowAutomaticUnpause:(BOOL)allow;
- (void)makeDropDownComposerFirstResponder;
- (void)resetSessionNameTitleComponentsBridge;
- (void)setTmuxModeValue:(PTYSessionTmuxMode)tmuxMode;
- (void)drawMetalFrameAsynchronouslyWithCompletion:(void (^)(BOOL ok))completion;
- (void)updateSessionHotkeyForProfile:(Profile *)profile NS_SWIFT_NAME(updateSessionHotkey(forProfile:));
- (CGFloat)desiredRightExtra;
- (void)writeTask:(NSString *)string;
- (void)setXtermMouseReportingEverAllowed:(BOOL)enabled NS_SWIFT_NAME(setMouseReportingEnabled(_:));
- (void)restoreColorsFromProfile;
- (nullable NSMutableAttributedString *)attributedStringForScreenChars:(NSArray<ScreenCharArray *> *)promptText
                                           elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor;

- (void)applyAction:(iTermAction *)action;
- (void)orderWindowForSessionReveal;
- (void)tryOpenStringAsURL:(NSString *)selection;
+ (void)selectMenuItem:(NSString *)theName;
- (void)revealSelection:(iTermSelection *)selection;

#pragma mark - Wave 32 Coordinator Bridges

@property(nonatomic, assign) BOOL promptStateAllowsAutoComposerFlag;
@property(nonatomic, copy, nullable) NSArray<ScreenCharArray *> *desiredComposerPrompt;
@property(nonatomic, assign) BOOL treatAmbiguousWidthAsDoubleWidthFlag;
@property(nonatomic, readonly, nullable) iTermTailFindController *existingTailFindController;
@property(nonatomic, readonly) BOOL composerManagerIsAutoComposer;
@property(nonatomic, readonly) BOOL composerManagerDropDownVisible;
@property(nonatomic, readonly) BOOL composerManagerDropDownIsFirstResponder;
@property(nonatomic, readonly) BOOL hasEventTriggerProgressBarChanged;
@property(nonatomic, readonly) NSTimeInterval antiIdlePeriodValue;
@property(nonatomic, readonly) int antiIdleCodeValue;
@property(nonatomic, readonly) long long keyLabelStatusChangedAbsLine;

- (void)updateComposerManagerFont;
- (void)sendTmuxPaneForegroundReport;
- (void)setBackgroundImagePathValue:(nullable NSString *)path;
- (void)writeLatin1EncodedDataBridge:(NSData *)data broadcastAllowed:(BOOL)broadcast reporting:(BOOL)reporting;
- (BOOL)permissionToReportVariableNamed:(NSString *)name;
- (void)applyColorPresetNamed:(NSString *)name;
- (nullable NSDictionary<NSNumber *, id> *)resetColorWithProfileKey:(NSString *)profileKey
                                                        colorMapKey:(int)key
                                                               dark:(BOOL)dark;
- (void)setColorOverridesTabColor:(nullable NSColor *)color fromEscapeSequence:(BOOL)fromEscapeSequence;
- (void)fireCustomEscapeSequenceTriggerWithIdentifier:(NSString *)identifier payload:(NSString *)payload;
- (void)notifyShellCommandsPromptStarted;
- (void)clearTabStatusBridge;
- (void)unblockPasteHelper;
- (void)notifyShellCommandsPromptEnded;
- (void)firePromptDetectedTriggerIfNeeded;
- (void)setComposerHaveShellProvidedText:(BOOL)value;
- (NSInteger)currentInputQueueGeneration;
- (BOOL)shouldAcceptFileDownloadGeneration:(NSInteger)generation;
- (void)setDownloadObject:(nullable TerminalFileDownload *)download;
- (void)notifyNaggingControllerDidFinishDownload;
- (nullable id)currentCopyModeState;
- (void)saveArchiveToLocation:(iTermSavePanelItem *)location term:(PseudoTerminal *)term;
- (void)fireProgressBarChangedTriggerWithAppeared:(BOOL)appeared;
- (void)startChannelClientWithCommand:(NSString *)command uid:(NSString *)uid;
- (void)resetComposerManager;
- (void)dismissComposerManagerNotAnimated;
- (void)insertTextIntoComposerManager:(NSString *)text;
- (void)updateComposerManagerFrame;
- (BOOL)dismissComposerManager;
- (void)expireNonASCIIGlyphsOnMetalDriver;
- (void)showAdvancedPasteWithZeroFlags;
- (void)resetTaskLifecycleExecDidFail;
- (void)resetTabStatusObject;
- (nullable NSString *)popNameControllerWindowTitle;
- (nullable NSString *)popNameControllerIconTitle;
- (void)setExitedValue:(BOOL)exited;
- (void)deferEnablingSessionNameTitleComponentBridge;

#pragma mark - Wave 37 Coordinator Bridges

- (void)markInitializationFinished;
- (void)pollDirectoryTracker;
- (nullable id)currentTaskLifecycleToken;
- (BOOL)isCurrentTaskLifecycleToken:(nullable id)token;
- (void)remarryProfileOverridesWithNilOriginal;
@property(nonatomic, readonly) BOOL metalDriverCapturingDebugInfo;
- (BOOL)checkForCyclesInSwiftyStrings;
- (void)configureMetalDriverWithCellSize:(CGSize)cellSize
                  cellSizeWithoutSpacing:(CGSize)cellSizeWithoutSpacing
                               glyphSize:(CGSize)glyphSize
                                gridSize:(VT100GridSize)gridSize
                             asciiOffset:(CGSize)asciiOffset
                                   scale:(CGFloat)scale
                                 context:(CGContextRef)context
                    legacyScrollbarWidth:(unsigned int)legacyScrollbarWidth
                        rightExtraPoints:(CGFloat)rightExtraPoints
                  panelReservationPoints:(CGFloat)panelReservationPoints;
@property(nonatomic, readonly) NSTimeInterval lastOutputIgnoringOutputAfterResizingValue;
- (BOOL)keyReportingDetectorCommandDidEndWithFlags:(VT100TerminalKeyReportingFlags)flags;
- (void)removeSessionFromDelegateAndClearDelegate;
- (void)setTmuxControllerFromGateway:(nullable TmuxController *)controller;
- (NSDictionary *)environmentForNewJobFromEnvironment:(nullable NSDictionary *)environment
                                        substitutions:(nullable NSDictionary *)substitutions
                                          arrangement:(nullable NSString *)arrangementName
                                      fromArrangement:(BOOL)fromArrangement
                                     sshConfiguration:(nullable NSDictionary *)sshConfiguration;
- (void)reallySetPreferencesFromAddressBookEntry:(NSDictionary *)aePrefs
                                        terminal:(VT100Terminal *)terminal;

@end

@interface PTYSession (SwiftSupport)

- (BOOL)setScreenSize:(NSSize)size parent:(nullable id<WindowControllerInterface>)parent NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)prepareParserForRestoration:(NSDictionary *)arrangement gateway:(BOOL)gateway NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)showUnavailableWorkingDirectoryNoticeIfNeeded NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)restoreAfterUndo NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)loadColorsFromProfile:(Profile *)aDict NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateViewBackgroundImage NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setScrollViewDocumentView NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setShowAlternateScreen:(BOOL)showAlternateScreen announce:(BOOL)announce NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)revealProfileSettingWithKey:(NSString *)key NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preserveName
      adjustWindow:(BOOL)adjustWindow NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateConfigurationFields NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSString *)stringForKeyCode:(unsigned short)keycode
                                  flags:(NSEventModifierFlags)flags
                             characters:(NSString *)characters
            charactersIgnoringModifiers:(NSString *)charactersIgnoringModifiers NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)notifyTmuxFontChange NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)synchronizeTmuxFonts:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Non-protocol forwarders moved directly to Swift extensions.
- (void)updateSizeAfterAttach NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)didChangeScreen:(CGFloat)scaleFactor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setSize:(VT100GridSize)size NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable Profile *)profileForSplit NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setParentScope:(nullable iTermVariableScope *)parentScope NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)setScrollBarVisible:(BOOL)visible style:(NSScrollerStyle)style NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)removeBindings NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)makeBindings:(NSDictionary *)bindings NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)hasAnnouncementWithIdentifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)dismissAnnouncementWithIdentifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)queueAnnouncement:(iTermAnnouncementViewController *)announcement
               identifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)removeAnnouncementWithIdentifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable iTermAnnouncementViewController *)announcementWithIdentifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)compose NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setOrAppendComposerString:(nullable NSString *)string NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)haveAutoComposer NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateAutoComposerSeparatorVisibility NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)enclosingTabWillBeDeselected NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)enclosingTabDidBecomeSelected NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)performBlockWithoutFocusReporting:(void (^NS_NOESCAPE)(void))block NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)incrementDisableFocusReporting:(NSInteger)delta NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setFocused:(BOOL)focused NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)metalAllowed:(out nullable iTermMetalUnavailableReason *)reason NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)willEnableMetal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateMetalDriver NS_SWIFT_UNAVAILABLE("Implemented in Swift");

#pragma mark - Wave 29 Swift Implementations

// Cluster 1: Arrangement & Restoration
+ (void)drawArrangementPreview:(NSDictionary *)arrangement frame:(NSRect)frame dark:(BOOL)dark NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setSizeFromArrangement:(NSDictionary *)arrangement NS_SWIFT_NAME(restoreGridSize(from:)) NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement settingCustomLocale:(nullable NSString *)lang NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)didFinishRestoration NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable PTYSession *)newSessionForChannelID:(NSString *)channelID command:(NSString *)command NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (nullable PTYSession *)sessionFromArrangement:(NSDictionary *)arrangement
                                          named:(nullable NSString *)arrangementName
                                         inView:(nullable SessionView *)sessionView
                                   withDelegate:(nullable id<PTYSessionDelegate>)delegate
                                  forObjectType:(iTermObjectType)objectType
                             partialAttachments:(nullable NSDictionary *)partialAttachments
                                        options:(nullable NSDictionary *)options NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)arrangementWithName:(NSString *)arrangementName hasBadPWD:(NSString *)pwd NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)encodeArrangementWithContents:(BOOL)includeContents encoder:(id<iTermEncoderAdapter>)result NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)result
                   replacementProfile:(nullable Profile *)replacementProfile
                          saveProgram:(BOOL)saveProgram
                         pendingJumps:(nullable NSArray<iTermSSHReconnectionInfo *> *)pendingJumps
                              options:(nullable NSDictionary *)options NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (NSDictionary *)arrangementForChannelID:(NSString *)channelID
                                  profile:(Profile *)profile
                         workingDirectory:(nullable NSString *)workingDirectory
                                     size:(VT100GridSize)size NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (NSDictionary *)arrangementFromTmuxParsedLayout:(NSDictionary *)parseNode
                                         bookmark:(Profile *)bookmark
                                   tmuxController:(TmuxController *)tmuxController
                                           window:(int)window NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Cluster 2: Display, Snapshots, Blend, Color, Dark Mode & Fonts
- (void)setNeedsDisplay:(BOOL)needsDisplay NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldDrawBackgroundImageManually NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setSmartCursorColor:(BOOL)value NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setMinimumContrast:(float)value NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)useTransparencyDidChange NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)invalidateBlend NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setTransparencyAffectsOnlyDefaultBackgroundColor:(BOOL)value NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)snapshot NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)terminalContentSnapshot NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)screenshotBackgroundSliceForRect:(NSRect)sliceRect ofTotalSize:(NSSize)totalSize NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSData *)screenshotPNGData NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)snapshotCenteredOn:(VT100GridAbsCoord)coord size:(NSSize)size NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)colorMapShouldBeInDarkMode NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)backgroundColorDidChangeJigglingIfNeeded:(BOOL)canJiggle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSRect)boundingFrameForWindowedRange:(VT100GridWindowedRange)range NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)requestRedraw NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)copyTextFromBlockWithID:(NSString *)blockID NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)loadInitialColorTableAndResetCursorGuide NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)resetCursorGuide NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSColor *)tabColorInProfile:(NSDictionary *)profile NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setColorsFromPresetNamed:(NSString *)presetName NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSString *)amendedColorKey:(NSString *)baseKey NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSFont *)fontWithRelativeSize:(int)dir from:(NSFont *)font NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setFontTable:(iTermFontTable *)newFontTable horizontalSpacing:(CGFloat)horizontalSpacing verticalSpacing:(CGFloat)verticalSpacing NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)changeFontSizeDirection:(int)dir NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)applicationDidResignActive:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)refreshTerminal:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Cluster 3: Find & Filter
- (void)findWithSelection NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)showFindPanel NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)showFilter NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)convertVisibleSearchResultsToContentNavigationShortcutsWithAction:(iTermContentNavigationAction)action clearOnEnd:(BOOL)clearOnEnd NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)searchNext NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)searchPrevious NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)takeFocus NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setFilterProgress:(double)progress NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)sessionContentsChanged:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Cluster 4: Metal
- (void)applyMetalEnabledToView:(BOOL)useMetal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateWrapperAlphaForMetalEnabled:(BOOL)useMetal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable CGContextRef)metalGlueContext NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable CGContextRef)metalGlueContextDoubleWidth NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable iTermImageWrapper *)metalGlueBackgroundImage NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (iTermBackgroundImageMode)metalGlueBackgroundImageMode NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (CGFloat)metalGlueBackgroundImageBlend NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)metalGlueDidDrawFrameAndNeedsRedraw:(BOOL)redrawAsap NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)metalClipViewWillScroll:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Cluster 5: Geometry, Reveal, Navigation & Lifecycle
- (void)moveToolbarTo:(PTYSession *)destination NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)coprocessChanged NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)showOrphanAnnouncement NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (int)overUnder:(int)proposedSize inVerticalDimension:(BOOL)vertically NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)didMoveSession NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)didInitializeSessionWithName:(NSString *)name NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)softTerminate NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)disinter NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)broadcastDomainsDidChange:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)lockScroll NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSSize)idealScrollViewSizeWithStyle:(NSScrollerStyle)scrollerStyle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (iTermTimestampsMode)desiredTimestampsModeForProfile:(Profile *)profile NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (iTermTimestampsMode)desiredTimestampMode NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (CGFloat)desiredRightExtraForProfile:(Profile *)profile session:(nullable PTYSession *)session NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (CGFloat)desiredPanelReservationForProfile:(Profile *)profile session:(nullable PTYSession *)session NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (CGFloat)desiredPanelReservation NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)jiggle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setNeedsJiggle:(BOOL)needsJiggle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)jiggleIfNeeded NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)revealAsPeerWithoutActivatingWindow NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)reveal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)makeActive NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)hideSession NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)notifyActive NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)updateTTYSize NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)invalidateStatusBar NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)abortFileDownload NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Cluster 6: Input, Write & Paste
- (void)enterUsername:(NSString *)username NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)writeTaskNoBroadcast:(NSString *)string NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)writeTaskNoBroadcast:(NSString *)string encoding:(NSStringEncoding)encoding forceEncoding:(BOOL)forceEncoding reporting:(BOOL)reporting NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)writeLatin1EncodedData:(NSData *)data broadcastAllowed:(BOOL)broadcast reporting:(BOOL)reporting NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)hasTextSendingKeyMappingForEvent:(NSEvent *)event NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (BOOL)handleShortcutWithoutTerminal:(NSEvent *)event NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldSendEscPrefixForModifier:(unsigned int)modmask NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)handleEventWithBuckyBits:(NSEvent *)event NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)unzoomIfPossible NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)isBroadcastingAsReceiver:(BOOL)asReceiver NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)runCommand:(nullable NSString *)command inDirectory:(nullable NSString *)directory onHost:(nullable NSString *)hostname asUser:(nullable NSString *)username NS_SWIFT_UNAVAILABLE("Implemented in Swift");

// Cluster 7: Policy, Activity, Alerts, Logging, Focus/Graphic, Composer, Tmux, Interaction, Announcements
- (NSArray<iTermProcessInfo *> *)processInfoForShellAndDescendants NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldSetCtype NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldShowPasswordManagerAutomatically NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)didBeginPasswordInput NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)checkForSudoPasswordPromptToOfferTouchID NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateTitles NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setCurrentForegroundJobProcessInfo:(nullable iTermProcessInfo *)processInfo NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)applyForegroundJobAncestors:(NSArray<NSString *> *)ancestorNames NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)foregroundJobAncestorsDidChange:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)clearScrollbackAllowed NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)asyncGetCurrentLocationWithCompletion:(void (^)(NSURL * _Nullable url))completion NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSURL *)urlForHost:(nullable id<VT100RemoteHostReading>)host path:(nullable NSString *)path NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)haveResizedRecently NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)enterPassword:(NSString *)password NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)stopCoprocess NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)launchSilentCoprocessWithCommand:(NSString *)command NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)resetIconName NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)updateDisplayBecause:(NSString *)reason NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)windowWillStartLiveResize:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)windowDidEndLiveResize:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)alertOnMarksinOffscreenSessionsDidChange:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)windowDidMiniaturize:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)activeSpaceDidChange:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)logStop NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldShowTabGraphicForProfile:(Profile *)profile NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)tabGraphicForProfile:(Profile *)profile NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)customIconImage NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)customIconImageForProfile:(Profile *)profile NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)dismissComposerIfEmpty NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)autoComposerDidChange:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)revealAutoComposerWithPrompt:(NSArray<ScreenCharArray *> *)promptText NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)makeComposerFirstResponderIfAllowed NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSMutableAttributedString *)kernedAttributedStringForScreenChars:(NSArray<ScreenCharArray *> *)promptText elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)profileSessionNameDidEndEditing:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)sessionHotkeyDidChange:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)applicationWillTerminate:(NSNotification *)notification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)toggleTmuxZoom NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)toggleTmuxPaused NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)isCompatibleWith:(PTYSession *)otherSession NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setSessionTmuxMode:(PTYSessionTmuxMode)tmuxMode NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)openSelection NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)open:(NSString *)selection workingDirectory:(nullable NSString *)workingDirectory NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)openURL:(NSURL *)url NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)addNoteAtCursor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)addNoteToSelection NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)removeNamedMark:(id<iTermGenericNamedMarkReading>)genericMark NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setCompletion:(void (^)(int))completion inAnnouncement:(iTermAnnouncementViewController *)announcement identifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)showSimpleWarningAnnouncment:(NSString *)message identifier:(NSString *)identifier NS_SWIFT_UNAVAILABLE("Implemented in Swift");

#pragma mark - Wave 32 Swift Implementations

- (void)insertNewline:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)insertTab:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)moveUp:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)moveDown:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)moveLeft:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)moveRight:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)pageUp:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)pageDown:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)deleteBackward:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)deleteForward:(nullable id)sender NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)openComposerWithString:(nullable NSString *)text escaping:(iTermSendTextEscaping)escaping NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)cleanUpAfterBrokenPipe NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)releaseClosedTextView NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)jumpToLocationWhereCurrentStatusChanged NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)popWindowTitle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)popIconTitle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setUntrustedIconName:(nullable NSString *)theName NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)userInitiatedReset NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)resetForRelaunch NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)clearBuffer NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)clearScrollbackBuffer NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)doAntiIdle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)wantsContentChangedNotification NS_SWIFT_UNAVAILABLE("Implemented in Swift");


#pragma mark - Wave 37 Swift Implementations

- (BOOL)alertOnMarksinOffscreenSessions NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSTimeInterval)timeSinceScreenContentsLastChanged NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSTimeInterval)screenContentsLastChangedAt NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)isTmuxGateway NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSArray<iTermTuple<NSString *, NSString *> *> *)childJobNameTuples NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSString *)name NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSView *)genericView NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSView *)mainResponder NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (Profile *)justProfile NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSString *)tty NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (CGFloat)desiredBlend NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)logging NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (int)columns NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (int)rows NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)idleForMetal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)dragImage NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)hasCoprocess NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable PTYSession *)tmuxGatewaySession NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldPostUserNotification NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)hasSelection NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)isProcessing NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)isIdle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable iTermQuickLookController *)quickLookController NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (iTermRestorableSession *)restorableSession NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)canProduceMetalFramecap NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSColor *)processedBackgroundColor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSImage *)tabGraphic NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable iTermStatusBarViewController *)statusBarViewController NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldShowTabGraphic NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSData *)backspaceData NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)canOpenPasswordManager NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSDictionary *)environment NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)hasNontrivialJob NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)tmuxPaused NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSString *)userShell NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable id<ExternalSearchResultsController>)externalSearchResultsController NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable SSHIdentity *)sshIdentity NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSArray<iTermSSHReconnectionInfo *> *)sshCommandLineSequence NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)shouldShowAutoComposer NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSColor *)effectiveUnprocessedBackgroundColor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSColor *)effectiveProcessedBackgroundColor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (CGFloat)effectiveBlend NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (VT100GridSize)savedGridSize NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)didFinishInitialization NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)willRetireSyntheticSession:(PTYSession *)syntheticSession NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)irAdvance:(int)dir NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)checkRestoredDirectory:(NSString *)path arrangement:(NSString *)arrangement NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)close NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setPreferencesFromAddressBookEntry: (NSDictionary *)aePrefs NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)noteUserInput NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)pasteString:(NSString *)str flags:(PTYSessionPasteFlags)flags NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)pasteLiteralString:(NSString *)string afterDelay:(NSTimeInterval)delay NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setSplitSelectionMode:(SplitSelectionMode)mode move:(BOOL)move NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)reallySetCellSize:(VT100GridSize)proposedSize NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)pushWindowTitle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)pushIconTitle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)userInitiatedShowFindPanel NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)startTmuxMode:(NSString *)dcsID NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSArray<id<iTermGenericNamedMarkReading>> *)namedMarks NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable id)tmuxFormat:(NSString *)tmuxFormat
                reference:(iTermVariableReference *)ref
                    error:(out NSError * _Nullable * _Nullable)errorPtr NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preserveName NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)performKeyBindingAction:(iTermKeyBindingAction *)action event:(nullable NSEvent *)event NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)moveToBackground NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)unbindBackgroundTextView NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)injectData:(NSData *)data NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSString *)bestGuessAtUserShellWithPath:(BOOL)withPath NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSString *)bestGuessAtUName NS_SWIFT_UNAVAILABLE("Implemented in Swift");
+ (void)reportFunctionCallError:(NSError *)error
                  forInvocation:(NSString *)invocation
                         origin:(NSString *)origin
                         window:(nullable NSWindow *)window NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)unhookSSHConductor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)profileDidChangeToProfileWithName:(NSString *)name NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)sessionModeConsumesEvent:(NSEvent *)event NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)closeComposer NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)resetMode NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)launchCoprocessWithCommand:(NSString *)command mute:(BOOL)mute NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)enableOffscreenMarkAlertsIfNeeded NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSRect)safeFrameForWrapperViewFrame:(NSRect)proposed NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (CGFloat)backingScaleFactor NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)logStart NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (NSRect)asciiBoundingRectForScale:(CGFloat)scale context:(CGContextRef)context NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (float)transparency NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setTransparency:(float)transparency NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)useBoldFont NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setUseBoldFont:(BOOL)useBoldFont NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (iTermThinStrokesSetting)thinStrokes NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setThinStrokes:(iTermThinStrokesSetting)thinStrokes NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)asciiLigatures NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setAsciiLigatures:(BOOL)asciiLigatures NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)nonAsciiLigatures NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setNonAsciiLigatures:(BOOL)nonAsciiLigatures NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)useItalicFont NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setUseItalicFont:(BOOL)useItalicFont NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSString *)windowTitle NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (BOOL)useMetal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setUseMetal:(BOOL)useMetal NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (int)tmuxPane NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setTmuxPane:(int)windowPane NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSNumber *)cursorTypeOverride NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setCursorTypeOverride:(nullable NSNumber *)cursorTypeOverride NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable NSString *)filter NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)setFilter:(nullable NSString *)filter NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (nullable iTermAsyncFilter *)asyncFilter NS_SWIFT_UNAVAILABLE("Implemented in Swift");
- (void)toggleSettingWithKey:(nullable NSString *)key
                   isProfile:(BOOL)isProfile NS_SWIFT_UNAVAILABLE("Implemented in Swift");

@end

NS_ASSUME_NONNULL_END
