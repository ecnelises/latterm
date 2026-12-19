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
@protocol iTermContentSubscriber;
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
@class TriggerController;
@protocol iTermTriggersDataSource;
@class iTermSessionNoteModel;
@class iTermSessionToolbarItem;
@class TmuxGateway;
@class TmuxHistory;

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

// When a surrogate view is replacing the real SessionView, a reference to the
// real (or "live") view must be held. Invoke this to add it to an array of
// live views so it will be kept alive. Use -showLiveSession:inPlaceOf: to
// remove a view from this list.
- (void)addHiddenLiveView:(SessionView *)hiddenLiveView;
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
    PopupDelegate,
    PTYTaskDelegate,
    PTYTextViewDelegate,
    TmuxGatewayDelegate,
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
@property(nonatomic, readonly) BOOL alertOnMarksinOffscreenSessions;
@property(nonatomic, copy, nullable) NSColor *tabColor;

// Seconds (monotonic) since the rendered screen contents last changed, i.e.
// since the last textViewDidFindDirtyRects. Used by the orchestrator's
// tab-status escalation backstop to tell an actively-updating session from a
// visually quiet one.
@property(nonatomic, readonly) NSTimeInterval timeSinceScreenContentsLastChanged;

// The monotonic (it_timeSinceBoot) timestamp of that last change. Compared
// for equality across checks so the backstop can tell whether the screen has
// changed since it last read it (an unchanged screen yields the same verdict,
// so there's no point re-checking).
@property(nonatomic, readonly) NSTimeInterval screenContentsLastChangedAt;

// Whether textViewDidFindDirtyRects has fired at least once. Until it has,
// the two properties above describe session creation, not an actual screen
// change, so consumers reporting "screen last changed N ago" should treat
// the age as unknown rather than implying fresh output.
@property(nonatomic, readonly) BOOL screenContentsHaveEverChanged;

@property(nonatomic, readonly, nullable) DVR *dvr;
@property(nonatomic, readonly, nullable) DVRDecoder *dvrDecoder;
// Returns the "real" session while in instant replay, else nil if not in IR.
@property(nonatomic, retain, nullable) PTYSession *liveSession;
@property(nonatomic, readonly) BOOL canInstantReplayPrev;
@property(nonatomic, readonly) BOOL canInstantReplayNext;

@property(nonatomic, readonly) BOOL isTmuxClient;
@property(nonatomic, readonly) BOOL isTmuxGateway;

// Does the session have new output? Used by -[PTYTab updateLabelAttributes] to color the tab's title
// appropriately.
@property(nonatomic, assign) BOOL newOutput;


// Array of subprocessess names. WARNING: This forces a synchronous update of the process cache.
// It is up-to-date but too slow to call frequently.
// The first value is the name and the second is the process title.
@property(nonatomic, readonly) NSArray<iTermTuple<NSString *, NSString *> *> *childJobNameTuples;

// Is the session idle? Used by updateLabelAttributes to send a user notification when processing ends.
@property(nonatomic, assign) BOOL havePostedIdleNotification;

// Is there new output for the purposes of user notifications? They run on a different schedule
// than tab colors.
@property(nonatomic, assign) BOOL havePostedNewOutputNotification;

@property(nonatomic, readonly) iTermSessionNameController *nameController;

// Returns the presentationName from the nameController. This is only here because
// it's nearly impossible to find all the call sites for it.
@property (nonatomic, readonly) NSString *name;

// The window title that should be used when this session is current. Otherwise defaultName
// should be used.
@property(nonatomic, copy, nullable) NSString *windowTitle;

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
@property(nonatomic, readonly, nullable) NSView *genericView;  // Use this from swift

// The view that contains all the visible text in this session and that does most input handling.
// This is the one and only subview of the document view of -scrollview.
// nil before init completes and after -terminate.
@property(nonatomic, retain, nullable) PTYTextView *textview;
@property(nonatomic, readonly, nullable) NSView *mainResponder;  // textView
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
@property(nonatomic, readonly) Profile *justProfile;

// Return the address book that the session was originally created with.
@property(nonatomic, readonly, nullable) Profile *originalProfile;

// tty device
@property(nonatomic, readonly, nullable) NSString *tty;

@property(nonatomic, assign) iTermBackgroundImageMode backgroundImageMode;

// Blend level as specified in this session's profile.
@property(nonatomic, readonly) CGFloat desiredBlend;

// Filename of background image.
@property(nonatomic, copy, nullable) NSString *backgroundImagePath;  // Used by scripting
@property(nonatomic, retain, nullable) iTermImageWrapper *backgroundImage;

@property(nonatomic, assign) float transparency;
@property(nonatomic, assign) BOOL useBoldFont;
@property(nonatomic, assign) iTermThinStrokesSetting thinStrokes;
@property(nonatomic, assign) BOOL asciiLigatures;
@property(nonatomic, assign) BOOL nonAsciiLigatures;
@property(nonatomic, assign) BOOL useItalicFont;

@property(nonatomic, readonly) BOOL logging;
@property(nonatomic, readonly) BOOL exited;

// Is bell currently in ringing state?
@property(nonatomic, assign) BOOL bell;

@property(nonatomic, readonly) int columns;
@property(nonatomic, readonly) int rows;

// Returns whether this session considers itself eligible to use the Metal renderer.
@property(nonatomic, readonly) BOOL metalAllowed;
@property(nonatomic, readonly) BOOL idleForMetal;

// Controls whether this session uses the Metal renderer.
@property(nonatomic) BOOL useMetal;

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
@property(nonatomic, readonly, nullable) NSImage *dragImage;

@property(nonatomic, readonly) BOOL hasCoprocess;

@property(nonatomic, retain, nullable) TmuxController *tmuxController;

// Call this on tmux clients to get the session with the tmux gateway.
@property(nonatomic, readonly, nullable) PTYSession *tmuxGatewaySession;

@property(nonatomic, strong, nullable) id<VT100RemoteHostReading> currentHost;

@property(nonatomic, readonly) int tmuxPane;

// FinalTerm
@property(nonatomic, readonly, nullable) NSString *currentCommand;
@property(nonatomic, readonly, nullable) NSString *currentCommandUpToCursor;

// Session is not in foreground and notifications are enabled on the screen.
@property(nonatomic, readonly) BOOL shouldPostUserNotification;

@property(nonatomic, readonly) BOOL hasSelection;

@property(nonatomic, assign) BOOL highlightCursorLine;

// Used to help remember total ordering on views while one is maximized
@property(nonatomic, assign) NSPoint savedRootRelativeOrigin;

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
@property (nonatomic, readonly) iTermVariableScope *genericScope;  // Just like `variablesScope` but usable from Swift.

@property(atomic, readonly) PTYSessionTmuxMode tmuxMode;

// Has output been received recently?
@property(nonatomic, readonly) BOOL isProcessing;

// Indicates if you're at the shell prompt and not running a command. Returns
// NO if shell integration is not in use.
@property(nonatomic, readonly) BOOL isAtShellPrompt;

// Has it been at least a second since isProcessing became false?
@property(nonatomic, readonly) BOOL isIdle;

// Tries to return the current local working directory without resolving symlinks (possible if
// shell integration is on). If that can't be done then the current local working directory with
// symlinks resolved is returned.
@property(nonatomic, readonly, nullable) NSString *currentLocalWorkingDirectory;

// If a restored local working directory is unavailable, launch in the home directory and retain
// the requested path long enough to explain the fallback in the terminal.
@property(nonatomic, nullable, copy) NSString *unavailableWorkingDirectory;

// Async version of currentLocalWorkingDirectory.
- (void)asyncCurrentLocalWorkingDirectory:(void (^)(NSString * _Nullable pwd))completion;

- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectory:(void (^)(NSString * _Nullable pwd))completion;

// Like the above but filters by SSH identity of the new session.
// If newSessionSSHIdentity is non-nil, only returns a directory if it came from the same SSH host.
- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:(nullable SSHIdentity *)newSessionSSHIdentity
                                                                       completion:(void (^)(NSString * _Nullable pwd))completion;

// Gets the local directory as URL. Weirdly, combines the remote hostname and the local path because this is really only used for the proxy icon.
- (void)asyncGetCurrentLocationWithCompletion:(void (^)(NSURL * _Nullable url))completion;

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
@property(nonatomic, readonly, nullable) iTermQuickLookController *quickLookController;

@property(nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *keyLabels;
@property(nonatomic, readonly) iTermRestorableSession *restorableSession;
@property(nonatomic) BOOL copyMode;

// Is the user currently typing at a password prompt?
@property(nonatomic, readonly) BOOL passwordInput;

@property(nonatomic) BOOL isSingleUseSession;
@property(nonatomic) BOOL overrideGlobalDisableMetalWhenIdleSetting;
@property(nonatomic, readonly) BOOL canProduceMetalFramecap;
@property(nonatomic, readonly, nullable) NSColor *textColorForStatusBar;
// May be nil before the colormap has been populated (e.g., during early
// init, before -setPreferencesFromAddressBookEntry: runs).
@property(nonatomic, readonly, nullable) NSColor *processedBackgroundColor;
@property(nonatomic, readonly, nullable) NSImage *tabGraphic;
@property(nonatomic, readonly, nullable) iTermStatusBarViewController *statusBarViewController;
@property(nonatomic, readonly) BOOL shouldShowTabGraphic;
@property(nonatomic, readonly, nullable) NSData *backspaceData;
@property(nonatomic, readonly) iTermEchoProbe *echoProbe;
@property(nonatomic, readonly) BOOL canOpenPasswordManager;
@property(nonatomic) BOOL shortLivedSingleUse;
@property(nonatomic) BOOL needsNewTerminalKeyboardForced;

// nil unless this session has an active workgroup instance.
@property(nonatomic, readonly, nullable) NSArray<iTermSessionToolbarItem *> *desiredToolbarItems;
@property(nonatomic, retain, nullable) NSMutableDictionary<NSString *, NSString *> *hostnameToShell;  // example.com -> fish
@property(nonatomic, readonly) NSString *sessionId;
@property(nonatomic, retain, nullable) NSNumber *cursorTypeOverride;
@property(nonatomic, readonly, nullable) NSDictionary *environment;
@property(nonatomic, readonly) BOOL hasNontrivialJob;
@property(nonatomic, readonly) BOOL tmuxPaused;
@property(nonatomic, readonly, nullable) NSString *userShell;  // Something like "/bin/bash".
@property(nonatomic, copy, nullable) NSString *filter;
@property(nonatomic, readonly, strong, nullable) iTermAsyncFilter *asyncFilter;
@property(nonatomic, readonly, nullable) NSMutableArray<id<iTermContentSubscriber>> *contentSubscribers;
@property(nonatomic, strong, nullable) PTYSessionZoomState *savedStateForZoom;  // set in synthetic sessions, not in live sessions.
@property(nonatomic) BOOL inScreenshotMode;  // set for synthetic sessions used for screenshot capture
// Set on the synthetic session when entering instant replay: the window frame from
// before replay. Instant replay shrinks the window because the synthetic session drops
// the live session's chrome (peer-mode toolbar, gutter panels); this lets the exit
// restore the window exactly instead of leaving it short. nil for non-replay synthetics.
@property(nonatomic, strong, nullable) NSValue *savedWindowFrameForInstantReplay;

// Excludes SESSION_ARRANGEMENT_CONTENTS. Nil if session not created from arrangement.
@property(nonatomic, copy, nullable) NSDictionary *foundingArrangement;
@property(nonatomic, readonly, nullable) id<ExternalSearchResultsController> externalSearchResultsController;
@property(nonatomic, readonly, nullable) SSHIdentity *sshIdentity;
@property(nonatomic, readonly, nullable) NSArray<iTermSSHReconnectionInfo *> *sshCommandLineSequence;
@property(nonatomic, readonly, nullable) id<ProcessInfoProvider> processInfoProvider;
@property(nonatomic, readonly) BOOL shouldShowAutoComposer;
@property(nonatomic, strong, nullable) NSCursor *defaultPointer;
@property(nonatomic, readonly, nullable) iTermConductor *conductor;
@property(nonatomic, readonly) iTermExpect *expect;
@property(nonatomic, readonly) iTermSessionModeHandler *modeHandler;
@property(nonatomic, strong, nullable) iTermPathCompletionHelper *pathCompletionHelper;
@property(nonatomic, readonly) NSMutableArray<iTermChannelClient *> *channelClients;
@property(nonatomic, copy, nullable) NSString *channelUID;
@property(nonatomic, copy, nullable) NSString *channelParentGuid;

// Autodetected dominant color, otherwise configured bg color
@property(nonatomic, readonly, nullable) NSColor *effectiveUnprocessedBackgroundColor;
@property(nonatomic, readonly, nullable) NSColor *effectiveProcessedBackgroundColor;
@property(nonatomic, readonly) BOOL abortBury;
@property(nonatomic, readonly) BOOL isArchive;
@property(nonatomic, retain) iTermAutomaticProfileSwitcher *automaticProfileSwitcher;
@property(nonatomic, readonly, nullable) iTermAutomaticProfileSwitchingSession *apsContext;

@property(nonatomic, readonly, retain) iTermNaggingController *naggingController;
@property(nonatomic, readonly, strong) PTYSessionSwiftState *swiftState;
@property(nonatomic, retain, nullable) iTermPasteHelper *pasteHelper;
@property(nonatomic, readonly, strong) iTermUpdateCadenceController *cadenceController;
@property(nonatomic, assign) BOOL textViewWrapperUseMetal;
@property(nonatomic, readonly) CGFloat effectiveBlend;
@property(nonatomic, readonly) BOOL metalDriverCapturingDebugInfo;
@property(nonatomic, readonly, nullable) TmuxGateway *sessionTmuxGateway;
@property(nonatomic, readonly, nullable) NSFileHandle *tmuxClientWritePipe;
@property(nonatomic, readonly) VT100GridSize savedGridSize;
@property(nonatomic, readonly, strong) iTermComposerManager *composerManager;
@property(nonatomic, readonly, nullable) iTermComposerManager *existingComposerManager;
@property(nonatomic, readonly, nullable) NSString *lastLocalDirectory;
@property(nonatomic, readonly) iTermActivityInfo activityInfo;
@property(nonatomic, readonly) NSSet<NSString *> *overriddenProfileFields;
@property(nonatomic, readonly) id<iTermTriggersDataSource> triggersDataSource;
@property(nonatomic, assign) BOOL sshProfileStateActive;
#pragma mark - methods

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure;
+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator;
+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                  settingCustomLocale:(nullable NSString *)lang;
+ (BOOL)handleShortcutWithoutTerminal:(NSEvent*)event;
+ (void)selectMenuItem:(NSString*)theName;
+ (void)registerBuiltInFunctions;
+ (NSMapTable<NSString *, PTYSession *> *)sessionMap;

- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initSynthetic:(BOOL)synthetic NS_DESIGNATED_INITIALIZER;

- (void)didFinishInitialization;

// Jump to a particular point in time.
- (long long)irSeekToAtLeast:(long long)timestamp;

// Begin showing DVR frames from some live session.
- (void)setDvr:(nullable DVR*)dvr liveSession:(nullable PTYSession*)liveSession;
- (void)clearInstantReplay;

- (void)willRetireSyntheticSession:(PTYSession *)syntheticSession;

// Append a bunch of lines from this (presumably synthetic) session from another (presumably live)
// session.
- (void)appendLinesInRange:(NSRange)rangeOfLines fromSession:(PTYSession *)source;

// Go forward/back in time. Must call setDvr:liveSession: first.
- (void)irAdvance:(int)dir;

// Session specific methods
- (BOOL)setScreenSize:(NSSize)size parent:(nullable id<WindowControllerInterface>)parent;

// triggers
- (void)setAllTriggersEnabled:(BOOL)enabled;
- (BOOL)anyTriggerCanBeEnabled;
- (BOOL)anyTriggerCanBeDisabled;
// (regex, enabled)
- (NSArray<iTermTuple<NSString *, NSNumber *> *> *)triggerTuples;
- (void)toggleTriggerEnabledAtIndex:(NSInteger)index;

+ (void)drawArrangementPreview:(NSDictionary *)arrangement frame:(NSRect)frame dark:(BOOL)dark;
- (void)setSizeFromArrangement:(NSDictionary*)arrangement;
+ (nullable PTYSession*)sessionFromArrangement:(NSDictionary *)arrangement
                                         named:(nullable NSString *)arrangementName
                                        inView:(SessionView *)sessionView
                                  withDelegate:(nullable id<PTYSessionDelegate>)delegate
                                 forObjectType:(iTermObjectType)objectType
                            partialAttachments:(nullable NSDictionary *)partialAttachments
                                       options:(nullable NSDictionary *)options;

- (nullable PTYSession *)newSessionForChannelID:(NSString *)channelID command:(NSString *)command;

+ (NSDictionary *)arrangementFromTmuxParsedLayout:(NSDictionary *)parseNode
                                         bookmark:(Profile *)bookmark
                                   tmuxController:(TmuxController *)tmuxController
                                           window:(int)window;
+ (NSDictionary *)arrangementForChannelID:(NSString *)channelID
                                  profile:(Profile *)profile
                         workingDirectory:(NSString *)workingDirectory
                                     size:(VT100GridSize)size;
- (void)textViewFontDidChange;

- (void)notifyActive;

// Set rows, columns from arrangement.
- (void)resizeFromArrangement:(NSDictionary *)arrangement;

- (void)startProgram:(NSString *)program
                 ssh:(BOOL)ssh
         environment:(nullable NSDictionary *)prog_env
         customShell:(nullable NSString *)customShell
              isUTF8:(BOOL)isUTF8
       substitutions:(nullable NSDictionary *)substitutions
         arrangement:(nullable NSString *)arrangement
     fromArrangement:(BOOL)fromArrangement
          completion:(nullable void (^)(BOOL))completion;

// This is an alternative to runCommandWithOldCwd and startProgram. It attaches
// to an existing server. Use only if [iTermAdvancedSettingsModel runJobsInServers]
// is YES.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
            completion:(nullable void (^)(void))completion;

// Acts like the user pressing cmd-W but without confirmation.
- (void)close;

- (void)softTerminate;
- (void)terminate;

// Tries to revive a terminated session. Returns YES on success. It should be re-added to a tab if
// after reviving.
- (BOOL)revive;

// Preferences
- (void)setPreferencesFromAddressBookEntry: (NSDictionary *)aePrefs;
- (void)loadInitialColorTableAndResetCursorGuide;

// Call this after the profile changed. If not divorced, the profile and
// settings are updated. If divorced, changes are found in the session and
// shared profiles and merged, updating this object's addressBookEntry and
// overriddenFields.
- (BOOL)reloadProfile;

- (void)inheritDivorceFrom:(PTYSession *)parent decree:(NSString *)decree;

- (BOOL)shouldSendEscPrefixForModifier:(unsigned int)modmask;

// Writes output as though a key was pressed. Broadcast allowed. Supports tmux integration properly.
- (void)writeTask:(NSString *)string;
- (void)enterUsername:(NSString *)username;

// Writes output as though a key was pressed. Does not broadcast. Supports tmux integration properly.
- (void)writeTaskNoBroadcast:(NSString *)string;

// Write with a particular encoding. If the encoding is just session.terminal.encoding then pass
// NO for `forceEncoding` and the terminal's encoding will be used instead of `optionalEncoding`.
- (void)writeTaskNoBroadcast:(NSString *)string
                    encoding:(NSStringEncoding)optionalEncoding
               forceEncoding:(BOOL)forceEncoding
                   reporting:(BOOL)reporting;

- (void)writeLatin1EncodedData:(NSData *)data broadcastAllowed:(BOOL)broadcast reporting:(BOOL)reporting;

// Records that the user just sent input to this session. Broadcastable writes
// call this themselves; call it explicitly only for a user-initiated write that
// deliberately does not broadcast, such as password entry. Drives the cursor
// movement animation gate.
- (void)noteUserInput;

- (void)updateViewBackgroundImage;
- (void)invalidateBlend;
- (BOOL)updateTTYSize;
- (void)updateAutoComposerSeparatorVisibility;
- (void)loadColorsFromProfile:(Profile *)aDict;
- (NSRect)textViewCursorFrameInScreenCoords;
- (iTermTailFindController *)tailFindController;
- (void)setShowAlternateScreen:(BOOL)showAlternateScreen announce:(BOOL)announce;

// PTYTextView
- (BOOL)hasTextSendingKeyMappingForEvent:(NSEvent*)event;
- (void)insertNewline:(nullable id)sender;
- (void)insertTab:(nullable id)sender;
- (void)moveUp:(nullable id)sender;
- (void)moveDown:(nullable id)sender;
- (void)moveLeft:(nullable id)sender;
- (void)moveRight:(nullable id)sender;
- (void)pageUp:(nullable id)sender;
- (void)pageDown:(nullable id)sender;
- (void)paste:(nullable id)sender;
- (void)insertText:(NSString *)string;
- (void)pasteString:(NSString *)str flags:(PTYSessionPasteFlags)flags;
// Paste `string` literally (no bracketing, no warnings), waiting `delay` seconds
// after any in-progress paste drains before writing it. Used to submit a
// preceding bracketed paste with a Return without the Return being absorbed into
// the paste. See -[iTermPasteHelper pasteLiteralString:afterDelay:].
- (void)pasteLiteralString:(NSString *)string afterDelay:(NSTimeInterval)delay;
- (void)deleteBackward:(nullable id)sender;
- (void)deleteForward:(nullable id)sender;
- (void)setSplitSelectionMode:(SplitSelectionMode)mode move:(BOOL)move;
- (void)setSmartCursorColor:(BOOL)value;

// Returns the frame size for a scrollview that perfectly contains the contents
// of this session based on rows/cols, and taking into account the presence of
// a scrollbar.
- (NSSize)idealScrollViewSizeWithStyle:(NSScrollerStyle)scrollerStyle;
- (void)lockScroll;

// Update the scrollbar's visibility and style. Returns YES if a change was made.
// This is the one and only way that scrollbars should be changed after initialization. It ensures
// the content view's frame is updated.
- (BOOL)setScrollBarVisible:(BOOL)visible style:(NSScrollerStyle)style;

// Change the size of the session and its tty.
- (void)setSize:(VT100GridSize)size;

// Resize the grid the way a terminal-initiated resize does, honoring the same
// window-fitting logic. Note the unusual argument convention: proposedSize.width
// is the desired row count and proposedSize.height is the desired column count
// (a value of -1 means "keep the current dimension" and 0 means "as many as the
// window allows").
- (void)reallySetCellSize:(VT100GridSize)proposedSize;

// Returns the number of pixels over or under the an ideal size.
// Will never exceed +/- cell size/2.
// If vertically is true, proposedSize is a height, else it's a width.
// Example: If the line height is 10 (no margin) and you give a proposed size of 101,
// 1 is returned. If you give a proposed size of 99, -1 is returned.
- (int)overUnder:(int)proposedSize inVerticalDimension:(BOOL)vertically;

- (void)pushWindowTitle;
- (void)popWindowTitle;
- (void)pushIconTitle;
- (void)popIconTitle;
- (void)setUntrustedIconName:(nullable NSString *)theName;

- (void)clearBuffer;
- (void)clearScrollbackBuffer;
- (void)logStart;
- (void)logStop;

// Display timer stuff
- (void)updateDisplayBecause:(NSString *)reason;
- (void)doAntiIdle;

- (void)changeFontSizeDirection:(int)dir;
- (void)setFontTable:(iTermFontTable *)fontTable
   horizontalSpacing:(CGFloat)horizontalSpacing
     verticalSpacing:(CGFloat)verticalSpacing;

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

// Force a jiggle (re-layout) of the session view so triggers have a chance to fire.
- (void)setNeedsJiggle:(BOOL)needsJiggle;

// Open the current selection with semantic history.
- (void)openSelection;

// Search for the selected text.
- (void)findWithSelection;

// Show the find view
- (void)userInitiatedShowFindPanel;
- (void)showFindPanel;
- (void)showFilter;
- (void)stopFiltering;

// Find next/previous occurrence of find string.
- (void)searchNext;
- (void)searchPrevious;
- (void)convertVisibleSearchResultsToContentNavigationShortcutsWithAction:(iTermContentNavigationAction)action
                                                               clearOnEnd:(BOOL)clearOnEnd;

- (void)stopCoprocess;
- (void)launchSilentCoprocessWithCommand:(NSString *)command;

- (void)setFocused:(BOOL)focused;
- (void)performBlockWithoutFocusReporting:(void (^NS_NOESCAPE)(void))block;
- (void)incrementDisableFocusReporting:(NSInteger)delta;
- (BOOL)wantsContentChangedNotification;

// The dcsID identifies the parser associated with this session. Parsers run in
// a different thread and communication between the main thread and the parser
// thread use the dcsID to ensure that the current parser is still the one that
// the main thread is expecting.
- (void)startTmuxMode:(NSString *)dcsID;

- (void)tmuxDetach;
// Two sessions are compatible if they may share the same tab. Tmux clients
// impose this restriction because they must belong to the same controller.
- (BOOL)isCompatibleWith:(PTYSession *)otherSession;
- (void)setTmuxPane:(int)windowPane;
- (void)setTmuxHistory:(nullable TmuxHistory *)history
            altHistory:(nullable TmuxHistory *)altHistory
                 state:(NSDictionary *)state;
- (void)toggleTmuxPausePane;

- (void)addNoteAtCursor;
- (void)addNoteToSelection;
- (NSArray<id<iTermGenericNamedMarkReading>> *)namedMarks;
- (void)removeNamedMark:(id<iTermGenericNamedMarkReading>)mark;
// Select this session and tab and bring window to foreground.
- (void)reveal;
// Switch the workgroup peer switcher to this session within its shared pane,
// if needed, without ordering the window front, activating the app, or
// changing the selected tab. See the implementation for details.
- (void)revealAsPeerWithoutActivatingWindow;
- (void)revealSelection:(iTermSelection *)selection;

// Make this session active in its tab but don't reveal the tab or window if not already active.
- (void)makeActive;

// Refreshes the textview and takes a snapshot of the SessionView.
- (nullable NSImage *)snapshot;
- (nullable NSImage *)snapshotCenteredOn:(VT100GridAbsCoord)coord size:(NSSize)size;

// Renders just the currently-visible terminal grid (no chrome) via the offscreen
// drawing helper. Works whether or not Metal is the active renderer. Falls back
// to a Metal capture or the SessionView snapshot if the offscreen render isn't
// possible (e.g. empty visible range, zero-width textview frame, missing data
// source), so the returned image may include chrome or be empty in those cases.
- (nullable NSImage *)terminalContentSnapshot;

// Renders one slice of the session's configured background (a background image
// with its mode and default-background blend, or the solid background color when
// there's no image) for compositing behind a screenshot whose content has
// transparent margins and uncovered areas. The background is laid out as though
// the pane were `totalSize`; `sliceRect` (in that full space, origin bottom-left)
// selects the region to render, so callers can render large screenshots in bounded
// pieces. Must be called on the main thread. The result is opaque.
- (nullable NSImage *)screenshotBackgroundSliceForRect:(NSRect)sliceRect
                                           ofTotalSize:(NSSize)totalSize;

// Renders the visible screen contents to PNG data for the scripting API. The
// session’s own background fill is applied by the shared snapshot path.
- (nullable NSData *)screenshotPNGData;

- (void)enterPassword:(NSString *)password;

- (void)queueAnnouncement:(iTermAnnouncementViewController *)announcement
               identifier:(NSString *)identifier;
- (void)removeAnnouncementWithIdentifier:(NSString *)identifier;
- (nullable iTermAnnouncementViewController *)announcementWithIdentifier:(NSString *)identifier;

- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)encoder;

- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)result
                   replacementProfile:(nullable Profile *)replacementProfile
                          saveProgram:(BOOL)saveProgram
                         pendingJumps:(nullable NSArray<iTermSSHReconnectionInfo *> *)pendingJumps
                              options:(nullable NSDictionary *)options;

- (BOOL)canChangeProfileInArrangement;
- (void)changeProfileInArrangement;

- (void)toggleTmuxZoom;
- (void)forceTmuxDetach;
- (void)tmuxDidDisconnect;
- (void)tmuxWindowTitleDidChange;

// This is to work around a macOS bug where setNeedsDisplay: on the root view controller does not
// cause the TextViewWrapper to be redrawn in its entirety.
- (void)setNeedsDisplay:(BOOL)needsDisplay;

// Kill the running command (if possible), print a banner, and rerun the profile's command.
- (void)restartSession;

// Like restartSession, but replace the program before relaunching. Used by
// workgroups so a "reload" button or a per-file diff selector can restart
// the session with a different command instead of just typing keystrokes
// into whatever's running.
- (void)restartSessionWithCommand:(nullable NSString *)command;

// Make this session's textview the first responder.
- (void)takeFocus;

- (nullable id)tmuxFormat:(NSString *)tmuxFormat
                reference:(iTermVariableReference *)ref
                    error:(out NSError * _Nullable * _Nullable)errorPtr;

// Show an announcement explaining why a restored session is an orphan.
- (void)showOrphanAnnouncement;

- (BOOL)hasAnnouncementWithIdentifier:(NSString *)identifier;

// Change the current profile but keep the name the same.
- (void)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preserveName;

// Make the scroll view's document view be this session's textViewWrapper.
- (void)setScrollViewDocumentView;

// Set a value in the session's dictionary without affecting the backing profile.
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues;
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues reload:(BOOL)reload;
- (NSString *)amendedColorKey:(NSString *)baseKey;

- (void)useTransparencyDidChange;

- (void)performKeyBindingAction:(iTermKeyBindingAction *)action event:(nullable NSEvent *)event;

- (void)setColorsFromPresetNamed:(NSString *)presetName;

// Burys a session
- (void)bury;

// Undoes burying of a session.
- (void)disinter;

- (void)jumpToLocationWhereCurrentStatusChanged;
- (void)updateMetalDriver;

- (BOOL)willEnableMetal;
- (BOOL)metalAllowed:(out nullable iTermMetalUnavailableReason *)reason;
- (void)applyMetalEnabledToView:(BOOL)useMetal;
- (void)updateWrapperAlphaForMetalEnabled:(BOOL)useMetal;
- (void)drawMetalFrameAsynchronouslyWithCompletion:(void (^)(BOOL ok))completion;
- (NSRect)asciiBoundingRectForScale:(CGFloat)scale
                            context:(CGContextRef)context;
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
- (void)uploadFiles:(NSArray<NSString *> *)localFilenames toPath:(SCPPath *)destinationPath;
- (void)setSessionTmuxMode:(PTYSessionTmuxMode)tmuxMode;
- (void)setSessionTmuxPaused:(BOOL)paused;
- (void)setTmuxPaneKeyModeString:(nullable NSString *)paneKeyMode;
- (void)hideSession;
- (BOOL)unzoomIfPossible;
- (void)revealProfileSettingWithKey:(NSString *)key;
- (void)logRawTmuxDataIfEnabled:(NSData *)data;
- (void)tearDownTmuxGatewayConnection;
- (void)writeTaskForTmuxGateway:(NSString *)string;
- (void)printTmuxMessage:(NSString *)message;
- (void)printTmuxCommandOutputToScreen:(NSString *)response;
- (void)kickOffTmuxForRestoration:(BOOL)restoration;
- (void)setTmuxState:(NSDictionary *)state;
- (void)handleTmuxData:(NSData *)data;
- (void)askToMirrorTmuxPasteBuffer;
- (void)setTmuxPaused:(BOOL)paused allowAutomaticUnpause:(BOOL)allowAutomaticUnpause;
- (void)showTmuxPausedAnnouncement:(BOOL)notification;
- (void)unpauseTmux;
- (void)pauseTmux;
- (void)injectData:(NSData *)data;
- (void)replaceTerminatedShellWithNewInstance;
- (void)abortFileUpload;
- (void)screenSetWindowTitle:(NSString *)title;
- (void)screenSetIconName:(NSString *)theName;
- (void)enqueueComposerCommand:(NSString *)command;
- (NSString *)bestGuessAtUserShellWithPath:(BOOL)withPath;
- (NSString *)bestGuessAtUName;
- (void)logCookedComposerCommand:(NSString *)trimmedCommand;
- (void)openAdvancedPasteWithText:(NSString *)text escaping:(iTermSendTextEscaping)escaping;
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
- (void)invalidateStatusBar;
- (void)applyActionObject:(id)action;
- (ProfileModel *)profileModel;
+ (void)reportFunctionCallError:(NSError *)error
                  forInvocation:(NSString *)invocation
                         origin:(NSString *)origin
                         window:(nullable NSWindow *)window;
- (void)sendInitialText;
- (void)unhookSSHConductor;
- (void)updateVariablesFromConductor;
- (nullable iTermSSHReconnectionInfo *)popPendingSSHJump;
- (NSArray<iTermSSHReconnectionInfo *> *)remainingPendingSSHJumps;
- (void)replaceSSHConductorWith:(nullable iTermConductor *)newConductor
           removeChannelClients:(BOOL)removeChannelClients;
- (void)flushSSHWriteQueue;
- (void)clearSSHWriteQueue;

// Call this when a session moves to a different tab or window to update the session ID.
- (void)didMoveSession;
- (void)didInitializeSessionWithName:(NSString *)name;
- (void)profileNameDidChangeTo:(NSString *)name;
- (void)profileDidChangeToProfileWithName:(NSString *)name;
- (void)updateStatusBarStyle;
- (BOOL)checkForCyclesInSwiftyStrings;
- (void)applyAction:(iTermAction *)action;
- (BOOL)sessionModeConsumesEvent:(NSEvent *)event;
- (nullable Profile *)profileForSplit;
- (void)compose;
- (void)openComposerWithString:(nullable NSString *)text escaping:(iTermSendTextEscaping)escaping;
- (BOOL)closeComposer;
- (void)didChangeScreen:(CGFloat)scaleFactor;
- (void)addContentSubscriber:(id<iTermContentSubscriber>)contentSubscriber;
- (void)removeContentSubscriber:(id<iTermContentSubscriber>)contentSubscriber;
- (void)didFinishRestoration;
- (void)userInitiatedReset;
- (void)resetForRelaunch;
- (void)resetMode;
- (void)enclosingTabWillBeDeselected;
- (void)enclosingTabDidBecomeSelected;
- (void)copyTextFromBlockWithID:(NSString *)blockID;
- (void)runCommand:(nullable NSString *)command
       inDirectory:(nullable NSString *)directory
            onHost:(nullable NSString *)hostname
            asUser:(nullable NSString *)username;
- (BOOL)handleEventWithBuckyBits:(NSEvent *)event;
- (CGFloat)desiredRightExtra;
+ (CGFloat)desiredRightExtraForProfile:(Profile *)profile
                               session:(nullable PTYSession *)session;

// Portion of desiredRightExtra contributed by right-gutter panels (the rest
// is the timestamp-Adjacent reservation, if any). Used to position
// timestamps at the inner edge of the panel area instead of all the way at
// PTYTextView's right edge.
- (CGFloat)desiredPanelReservation;
+ (CGFloat)desiredPanelReservationForProfile:(Profile *)profile
                                     session:(nullable PTYSession *)session;
- (void)showError:(NSString *)message suppressionKey:(NSString *)key identifier:(NSString *)identifier;
- (void)dismissAnnouncementWithIdentifier:(NSString *)identifier;
- (void)sync;
- (void)toggleSettingWithKey:(NSString *)key
                   isProfile:(BOOL)isProfile;
- (void)moveToolbarTo:(PTYSession *)destination;

#pragma mark - Built-in Functions

// Run a built-in function call. Can include composition, references to variables.
// origin is used to show why the function was called and goes in the error's title. e.g., "Trigger".
- (void)invokeFunctionCall:(NSString *)invocation
                     scope:(iTermVariableScope *)scope
                    origin:(NSString *)origin;
- (void)setParentScope:(nullable iTermVariableScope *)parentScope;
- (void)setOrAppendComposerString:(nullable NSString *)string;

#pragma mark - Triggers

@property (nonatomic, readonly) BOOL buffering;
@property (nonatomic, readonly, nullable) NSArray<NSDictionary *> *triggerProfileDicts;
@property (nonatomic, readonly, nullable) TriggerController *triggerWindowController;

- (void)toggleBufferInput;
- (void)openAddTriggerViewControllerWithText:(NSString *)text;
- (void)openTriggersViewController;
- (void)closeTriggerWindowController;
- (void)didUpdateCurrentDirectory:(NSString *)newPath;
- (int)screenWindowIndex;
- (int)screenTabIndex;
- (int)screenViewIndex;

#pragma mark - Wave 3 Coordinator Bridges

@property(nonatomic, readonly) iTermOptionKeyBehavior optionKey;
@property(nonatomic, readonly) iTermOptionKeyBehavior rightOptionKey;
@property(nonatomic, readonly) iTermBuckyBit leftControlKey;
@property(nonatomic, readonly) iTermBuckyBit rightControlKey;
@property(nonatomic, readonly) iTermBuckyBit leftCommandKey;
@property(nonatomic, readonly) iTermBuckyBit rightCommandKey;
@property(nonatomic, readonly) iTermBuckyBit functionKey;
@property(nonatomic, readonly, copy, nullable) NSDictionary *sessionEnvironment;
@property(nonatomic, readonly, nullable) iTermSessionTabStatus *existingTabStatus;
@property(nonatomic, readonly, nullable) iTermImageWrapper *effectiveBackgroundImage;
@property(nonatomic, readonly) iTermBackgroundImageMode effectiveBackgroundImageMode;
@property(nonatomic, readonly) BOOL inLiveResize;
@property(nonatomic, readonly) BOOL useAdaptiveFrameRateSetting;
@property(nonatomic, readonly) NSInteger adaptiveFrameRateThroughputThreshold;
@property(nonatomic, readonly) NSInteger estimatedThroughput;

- (void)screenSendReportData:(NSData *)data;
- (void)launchCoprocessWithCommand:(NSString *)command mute:(BOOL)mute;
- (void)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preserveName
      adjustWindow:(BOOL)adjustWindow;
- (void)withWindowAdjustmentDisabled:(void (^NS_NOESCAPE)(void))block;
- (BOOL)haveAutoComposer;
- (nullable NSMutableAttributedString *)kernedAttributedStringForScreenChars:(NSArray<ScreenCharArray *> *)promptText
                                               elideDefaultBackgroundColor:(BOOL)elideDefaultBackgroundColor;
- (void)setFilterProgress:(double)progress;
- (void)clearTailFindController;

#pragma mark - Wave 6 Coordinator Bridges

@property(nonatomic, readonly) BOOL sessionExited;
@property(nonatomic, readonly, nullable) NSString *tmuxForegroundJobLastValue;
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
- (void)refreshTmuxForegroundJobMonitor;
- (void)runFileDropCoprocessWithCommandLine:(NSString *)commandLine;

#pragma mark - Wave 8 Coordinator Bridges

@property(nonatomic, readonly) BOOL screenSendingIsBlocked;
- (void)writeQueuedInputData:(NSData *)data;
- (void)showTextViewFireworks;
- (void)beginFlashingFullScreenIndicator;
- (void)requestRedraw;
- (void)performJiggle;
- (void)notifyBoundVariableDidChange:(NSString *)key value:(nullable id)value;

#pragma mark - Wave 9 Coordinator Bridges

- (void)cadenceWillStartLiveResize;
- (void)cadenceLiveResizeDidEnd;
- (void)cadenceDidHandleInputWithThroughput:(NSInteger)throughput;
- (void)setCurrentForegroundJobNameForTmux:(NSString *)command;
- (void)setTitleFromTmuxTitleMonitor:(NSString *)title;
- (int)delegateTmuxWindow;

@end

NS_ASSUME_NONNULL_END
