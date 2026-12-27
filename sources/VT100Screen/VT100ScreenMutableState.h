//
//  VT100ScreenMutableState.h
//  iTerm2
//
//  Created by George Nachman on 12/28/21.
//

#import <Foundation/Foundation.h>
#import "VT100RemoteHost.h"
#import "VT100WorkingDirectory.h"
#import "VT100ScreenState.h"
#import "VT100ScreenDelegate.h"

@protocol VT100ScreenConfiguration;
@class DVRDecodedFrame;
@class iTermEchoProbe;
@protocol iTermEchoProbeDelegate;
@protocol iTermLargeContentProvider;
@protocol iTermOrderedToken;
@class iTermTokenExecutor;
@class TmuxHistory;
@class iTermEventuallyConsistentIntervalTree;
@class iTermResilientCoordinate;
@protocol iTermResilientCoordinateDataSource;

NS_ASSUME_NONNULL_BEGIN

@protocol VT100ScreenSideEffectPerforming<NSObject>
- (nullable id<VT100ScreenDelegate>)sideEffectPerformingScreenDelegate;
- (nullable id<iTermIntervalTreeObserver>)sideEffectPerformingIntervalTreeObserver;
@end

// A lightweight ResilientCoordinateDataSource that proxies width /
// numberOfLines / scrollbackOverflow to a backing data source but
// returns its OWN rcGuid. Used to give the saved interval tree a
// distinct RC pool guid from the primary tree, so the resize / fold /
// porthole notification broadcasts can target only the right tree's
// marks. One instance per pool: mutation-thread (backed by
// VT100ScreenMutableState) and main-thread (backed by VT100ScreenState).
// iTermResilientCoordinateDataSource conformance is declared in a class
// extension in VT100ScreenMutableState.m, where the Swift-generated header
// that defines the protocol is imported. This header can only forward
// declare the protocol, and declaring conformance against a forward
// declaration warns ("cannot find protocol definition").
@interface iTermSavedTreeRCDataSource : NSObject
@property (nonatomic, weak, nullable) id<iTermResilientCoordinateDataSource> backing;
@property (nonatomic, copy) NSString *guid;
- (instancetype)initWithGuid:(NSString *)guid
                     backing:(id<iTermResilientCoordinateDataSource>)backing NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface VT100ScreenMutableState: VT100ScreenState<NSCopying, VT100ScreenMutableState>
@property (nonatomic, strong, readwrite) iTermOrderEnforcer *currentDirectoryDidChangeOrderEnforcer;
@property (nullable, nonatomic, strong) VT100InlineImageHelper *inlineImageHelper;
@property (nonatomic, strong, readwrite) iTermOrderEnforcer *setWorkingDirectoryOrderEnforcer;
@property (atomic, weak, nullable) id<VT100ScreenSideEffectPerforming> sideEffectPerformer;
@property (nonatomic, readonly) iTermTokenExecutor *tokenExecutor;
@property (nonatomic) BOOL exited;
@property (nonatomic, strong, readonly, nullable) VT100Terminal *terminal;
@property (nonatomic, strong) iTermEchoProbe *echoProbe;
@property (nonatomic, weak, nullable) id<iTermEchoProbeDelegate> echoProbeDelegate;
@property (nullable, nonatomic, strong) VT100ScreenState *mainThreadCopy;

// Saved-tree RC pool: distinct guid from the primary tree so resize /
// fold / porthole notifications can target only the right tree's
// marks. Held strongly so VT100Screen.init can wire them onto the
// tree's mainThreadDataSource / mutationThreadDataSource and leave
// lifetime management to mutableState. Configured by VT100Screen.init.
@property (nullable, nonatomic, strong) iTermSavedTreeRCDataSource *savedTreeMutationThreadDataSource;
@property (nullable, nonatomic, strong) iTermSavedTreeRCDataSource *savedTreeMainThreadDataSource;

- (instancetype)initWithSideEffectPerformer:(id<VT100ScreenSideEffectPerforming>)performer NS_DESIGNATED_INITIALIZER;
- (VT100ScreenState *)copy;

- (iTermEventuallyConsistentIntervalTree *)mutableIntervalTree;
- (iTermEventuallyConsistentIntervalTree *)mutableSavedIntervalTree;
- (void)setConfig:(nullable VT100MutableScreenConfiguration *)config;

// Specific to the mutable state. Not related to PTYSession's guid.
@property (nonatomic, readonly) NSString *uniqueIdentifier;

// Sets the foreground job ancestor chain on the trigger evaluator (atomic, safe from any thread).
// The array contains lowercased argv0 values ordered deepest-first.
- (void)setForegroundJobAncestorsForTriggerFiltering:(nullable NSArray<NSString *> *)ancestors;

#pragma mark - Internal

@property (class, atomic, readonly) BOOL performingJoinedBlock;
@property (nonatomic) BOOL terminalEnabled;
@property (nonatomic, readonly) VT100ScreenState *sanitizingAdapter;
@property (atomic) BOOL performingSideEffect;
@property (atomic) BOOL performingPausedSideEffect;

// Number of times a report took the pause+sync path (rather than being coalesced
// via skip-sync). Test observability for the issue 13013 coalescing; read on the
// mutation thread. A burst of OSC 4 color queries should advance this by 1.
@property (nonatomic, readonly) NSInteger reportSyncCount;

// This is how mutation code schedules work to be done on the main thread later. In particular, this
// is the only way for it to call delegate methods. It will be performed asynchronously at some
// later time.
- (void)addSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name;
// For purely outbound report-send side effects only. See implementation.
- (void)addReportSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name;
- (void)addIntervalTreeSideEffect:(void (^)(id<iTermIntervalTreeObserver> observer))sideEffect
                             name:(NSString *)name;
- (void)addUnmanagedPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))block
                                name:(NSString *)name;

- (void)setNeedsRedraw;
- (void)markFoldCacheDirty;
- (void)ensureContentEndsAt:(int)line;
- (void)performBlockWithoutTriggers:(void (^)(void))block;
- (void)redrawSoon;
- (iTermTokenExecutorUnpauser *)pauseTokenExecution;

#pragma mark - Scrollback

- (void)incrementOverflowBy:(int)overflowCount;
- (void)resetScrollbackOverflow;

#pragma mark - Reset

- (void)resetPreservingPrompt:(BOOL)preservePrompt modifyContent:(BOOL)modifyContent;

#pragma mark - Terminal Fundamentals

#pragma mark Cursor Movement

// Move the cursor down one position, scrolling if needed. Scroll regions are respected.
- (void)appendLineFeed;
- (void)carriageReturn;

// This disregards scroll regions. It's useful for system messages, like the tmux mode menu.
- (void)appendCarriageReturnLineFeed;
- (void)cursorToX:(int)x;
- (void)cursorToY:(int)y;
- (void)cursorToX:(int)x Y:(int)y;
- (void)removeSoftEOLBeforeCursor;
- (void)cursorLeft:(int)n;
- (void)cursorRight:(int)n;
- (void)cursorDown:(int)n andToStartOfLine:(BOOL)toStart;
- (void)cursorUp:(int)n andToStartOfLine:(BOOL)toStart;
- (void)advanceCursorPastLastColumn;

#pragma mark Alternate Screen

- (void)softAlternateScreenModeDidChange;

#pragma mark Write Text

- (void)appendAsciiDataAtCursor:(AsciiData *)asciiData;
- (BOOL)shouldConvertCharactersToGraphicsCharacterSetInTerminal:(VT100Terminal *)terminal;

// Append a string to the screen at the current cursor position. The terminal's insert and wrap-
// around modes are respected, the cursor is advanced, the screen may be scrolled, and the line
// buffer may change.
- (void)appendStringAtCursor:(NSString *)string;
- (void)appendStringAtCursor:(NSString *)string
          preconvertedData:(nullable PreconvertedStringData *)preconvertedData;

- (void)appendScreenCharArrayAtCursor:(const screen_char_t *)buffer
                               length:(int)len
               externalAttributeIndex:(id<iTermExternalAttributeIndexReading> _Nullable)externalAttributes
                             rtlFound:(BOOL)rtlFound
                              dwcFree:(BOOL)dwcFree;

- (void)appendTabAtCursor:(BOOL)setBackgroundColors;

- (void)appendScreenChars:(const screen_char_t *)line
                      length:(int)length
      externalAttributeIndex:(nullable id<iTermExternalAttributeIndexReading>)externalAttributeIndex
             continuation:(screen_char_t)continuation
                 rtlFound:(BOOL)rtlFound;

// Like appendScreenChars: but handles DWL/DHL source data: sets the
// lineAttribute on the current grid line and strips DWL_SPACERs before
// appending so the append code can re-expand correctly.
- (void)appendScreenChars:(const screen_char_t *)line
                   length:(int)length
   externalAttributeIndex:(nullable id<iTermExternalAttributeIndexReading>)externalAttributeIndex
             continuation:(screen_char_t)continuation
                 rtlFound:(BOOL)rtlFound
            lineAttribute:(iTermLineAttribute)lineAttribute;

#pragma mark Bidi

- (void)populateRTLStateIfNeeded;

#pragma mark Erase

- (void)backspace;
- (BOOL)selectiveEraseRange:(VT100GridCoordRange)range eraseAttributes:(BOOL)eraseAttributes;
- (void)eraseInDisplayBeforeCursor:(BOOL)before afterCursor:(BOOL)after decProtect:(BOOL)dec;
- (void)eraseLineBeforeCursor:(BOOL)before afterCursor:(BOOL)after decProtect:(BOOL)dec;
- (int)numberOfLinesToPreserveWhenClearingScreen;
- (void)clearBufferWithoutTriggersSavingPrompt:(BOOL)savePrompt;
- (void)eraseCharactersAfterCursor:(int)j;
- (void)eraseScreenAndRemoveSelection;
- (void)clearFromAbsoluteLineToEnd:(long long)absLine;

void VT100ScreenEraseCell(screen_char_t *sct,
                          iTermExternalAttribute * _Nullable * _Nonnull eaOut,
                          BOOL eraseAttributes,
                          const screen_char_t *defaultChar);

#pragma mark Bell

#pragma mark - Scroll Regions

- (void)setUseColumnScrollRegion:(BOOL)mode;
- (void)setLeftMargin:(int)scrollLeft rightMargin:(int)scrollRight;
- (void)setScrollRegionTop:(int)top bottom:(int)bottom;

#pragma mark - Scrolling

- (void)reverseIndex;
- (void)forwardIndex;
- (void)backIndex;

#pragma mark - Bulk Operations

- (void)setAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect;
- (void)toggleAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect;
- (void)copyFrom:(VT100GridRect)source to:(VT100GridCoord)dest;
- (void)fillRectangle:(VT100GridRect)rect
                 with:(screen_char_t)c
   externalAttributes:(iTermExternalAttribute * _Nullable)ea;
- (void)selectiveEraseRectangle:(VT100GridRect)rect;

#pragma mark - Character Sets

#pragma mark - Interval Tree

#pragma mark Tabstops

#pragma mark - Shell Integration

#pragma mark Marks

@property (nonatomic) BOOL namedMarksDirty;

#pragma mark Prompt

- (void)pauseAtNextPrompt:(nullable void (^)(void))paused;

#pragma mark Command

// Bytes from the user (or from iTerm2 on the user's behalf) were written to the
// pty. Ends the window in which a tokenless OSC 7 is treated as a duplicate of
// shell integration's verified report for the same prompt. See issue 13117.
- (void)inputWasWrittenToTask;
// Ends that window on 133;B or 133;C.
- (void)closeVerifiedOSC7Window;
// Safe to call from any thread. Lets the main thread skip -inputWasWrittenToTask
// when there's no window to close, which is nearly always.
- (BOOL)verifiedOSC7WindowIsOpen;

#pragma mark Working Directory

#pragma mark - Annotations

#pragma mark - Folding

#pragma mark - Portholes

#pragma mark - URLs

#pragma mark - Highlighting

#pragma mark - Token Execution

// Factors that cause tokens to be discarded.
@property (nonatomic) BOOL isTmuxGateway;
@property (nonatomic) BOOL hasMuteCoprocess;
@property (nonatomic) BOOL suppressAllOutput;

// Kind of the most-recently-opened OSC 133;A / 133;P. The delegate methods
// for `terminalCommandDidStart` and friends consult this to decide whether
// the matching B closes a real command read (.initial) or a non-input
// region like a PS2 or right-prompt. Reset to .initial after each B/C/D.
@property (nonatomic) VT100PromptKind currentPromptKind;

// Cursor position recorded at a non-initial OSC 133;A (PS2 or right-prompt
// open). Consumed by the matching `terminalCommandDidStart` to append
// (pendingNonInitialPromptStart.coord, cursor) as an excluded subrange on
// the active prompt mark. Resilient so resize / scrollback overflow that
// happens between the A and the B doesn't corrupt the recorded coord.
// nil means "no pending range".
@property (nonatomic, strong, nullable) iTermResilientCoordinate *pendingNonInitialPromptStart;

// Registry of currently-open command marks keyed by OSC 133 `aid=<id>`.
// Populated when an aid'd prompt mark is created (at A) and removed when
// that aid's matching D arrives (or its parent closes via cascade).
// Empty in the common case where shells don't emit aid. Used to dispatch
// `D;aid=X` close-by-aid and to compute `parentAid` (set on a new mark to
// the deepest-open aid at the moment its first marker arrives — drives
// the cascade-close that prevents leaked open marks when an outer
// command like ssh dies).
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, VT100ScreenMark *> *marksByAid;

// Stack of currently-open aids in arrival order (top = deepest). Pushed
// at A;aid=X (when X isn't already present), popped at D;aid=X. The
// deepest entry is the `parentAid` for any new aid'd mark that opens
// while a parent is still in-flight.
//
// Maintenance comes in two flavors:
//   1. The D-by-aid close paths in +TerminalDelegate.m (setReturnCodeForAidMark:,
//      closeAidMark:'s cascade loop) drop targeted aids inline — the marks
//      stay in the tree after the close (endDate set, mark not removed),
//      so the removal hook can't help here.
//   2. PERMANENT removals from the tree fire
//      -willRemoveScreenMarksFromIntervalTree:, which drops the aid'd
//      mark's registry entry centrally. That covers every path that goes
//      through -removeObjectFromIntervalTree: / -removeObjectsFromIntervalTree:
//      (scrollback clear, prompt-marks-below, removeInaccessibleIntervalTreeObjects,
//      etc.).
//   3. Two paths use -[mutableIntervalTree removeObject:] directly and
//      thereby bypass the will/did hooks: -commandWasAborted (legacy abort)
//      and -abortSpecificAidMark: (close-by-aid abort). Both call
//      -pruneAidRegistry explicitly because their removals are permanent.
//
// Patterns that temporarily remove + re-add a mark (replaceMark:,
// changeHeightOfMark:, reallyReplaceRange:, intervalTree's internal
// move-and-rebind during bulkMoveObjects:) use -[mutableIntervalTree
// removeObject:] directly too. Because they bypass the will/did hooks,
// the registry stays correct for those — the mark survives the operation
// and its entry is restored by the matching addObject:.
//
// Serialized through kScreenStateOpenAidStackKey; marksByAid rebuilds
// from the restored stack at the end of fixUpDeserializedIntervalTree:.
@property (nonatomic, strong, readonly) NSMutableArray<NSString *> *openAidStack;

// This will be true while there's a request for a report that hasn't been responded to yet.
@property (atomic, readonly) BOOL sendingIsBlocked;

#pragma mark - Triggers

- (void)performPeriodicTriggerCheck;
- (void)clearTriggerLine;
- (void)appendStringToTriggerLine:(NSString *)string;
- (BOOL)appendAsciiDataToTriggerLine:(AsciiData *)asciiData;
- (void)forceCheckTriggers;
- (BOOL)shouldEvaluateTriggers;
- (NSArray<iTermHistogram *> *)triggerStats;

#pragma mark - Color

// This is the only safe way to modify the color map. Call it from the mutation thread.
- (void)mutateColorMap:(void (^)(iTermColorMap *colorMap))block;

#pragma mark - Cross-Thread Sync

- (void)willSynchronize;
- (void)updateExpectFrom:(iTermExpect *)source;
- (void)didSynchronize:(BOOL)resetOverflow;

// Call this on the main thread to sync with the mutation thread. In the block you can adjust
// mutable state and main thread state safely. The block does not escape and is called synchronously.
// It may block for some time until the current token or other high-priority tasks finish processing.
// Pass a nil block to sync state without doing anything else.
- (void)performBlockWithJoinedThreads:(void (^ _Nullable NS_NOESCAPE)(VT100Terminal * _Nullable terminal,
                                                                      VT100ScreenMutableState *mutableState,
                                                                      id<VT100ScreenDelegate> _Nullable delegate))block;

// This is called eventually. It does not block the caller. It should be called from the main thread.
- (void)performBlockAsynchronously:(void (^ _Nullable)(VT100Terminal * _Nullable terminal,
                                                       VT100ScreenMutableState *mutableState,
                                                       id<VT100ScreenDelegate> _Nullable delegate))block;

// Doesn't sync before or after running the block. Calls it even if there is no delegate.
- (void)performLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *mutableState))block;

#pragma mark - State Restoration

// Sets the primary grid's contents and scrollback history. `history` is an array of NSData
// containing screen_char_t's. It contains a bizarre workaround for tmux bugs.
- (void)setHistory:(TmuxHistory *)history;

// Sets the alt grid's contents. `lines` is NSData with screen_char_t's.
- (void)setAltScreen:(NSArray<NSData *> *)lines;

#pragma mark - Inline Images

- (void)appendNativeImageAtCursorWithName:(NSString *)name width:(int)width;

#pragma mark - DVR

// Load a frame from a dvr decoder.
- (void)applyReplayFrame:(DVRDecodedFrame *)frame;

#pragma mark - Testing

// Exposed for testing. Shifts interval tree objects in the given range down by deltaLines.
// If deltaLines is negative, objects move up. The startingAfter parameter specifies that
// only the end of intervals moves for objects whose start.y <= startingAfter.
- (void)shiftIntervalTreeObjectsInRange:(VT100GridCoordRange)range
                          startingAfter:(int)startingAfter
                            downByLines:(int)deltaLines;

@end

// Methods implemented in sources/VT100Screen/VT100ScreenMutableStateSupport.swift.
@interface VT100ScreenMutableState (SwiftSupport)

#pragma mark - URLs

- (void)linkTextInRange:(NSRange)range
basedAtAbsoluteLineNumber:(long long)absoluteLineNumber
                    URL:(iTermURL *)url NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

- (void)linkRun:(VT100GridRun)run
        withURL:(iTermURL *)url NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Highlighting

- (void)highlightRun:(VT100GridRun)run
 withForegroundColor:(nullable NSColor *)fgColor
     backgroundColor:(nullable NSColor *)bgColor NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

- (void)highlightTextInRange:(NSRange)range
   basedAtAbsoluteLineNumber:(long long)absoluteLineNumber
                      colors:(NSDictionary *)colors NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - OSC 133 Aid Registry

// Drop registry entries whose mark is no longer in the interval tree
// (mark.entry == nil). Called from the two PERMANENT direct-removal
// paths (commandWasAborted, abortSpecificAidMark:) that bypass the
// willRemove hook. Safe to call unconditionally — it's a no-op when
// nothing's stale.
- (void)pruneAidRegistry NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Color

- (void)loadInitialColorTable NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setColor:(nullable NSColor *)color forKey:(int)key NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)restoreColorsFromSlot:(VT100SavedColorsSlot *)slot NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setColorsFromDictionary:(NSDictionary<NSNumber *, id> *)dict harmonize:(BOOL)harmonize NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)darknessDidChange NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Tmux

- (void)setTmuxState:(NSDictionary *)state NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

// Applies the modifyOtherKeys level from a tmux #{pane_key_mode} value. A value
// that does not describe one (including the empty string from tmux before 3.5)
// leaves it alone.
- (void)applyTmuxPaneKeyMode:(nullable NSString *)paneKeyMode NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - SSH

- (NSString *)sshEndBannerTerminatingCount:(NSInteger)count
                               newLocation:(nullable NSString *)sshLocation NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Character Sets, Tab Stops & Columns

- (void)setCharacterSet:(int)charset usesLineDrawingMode:(BOOL)lineDrawingMode NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setTabStopAtCursor NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeTabStopAtCursor NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)backTab:(int)n NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)insertColumns:(int)n NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)deleteColumns:(int)n NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Banners

- (void)appendBannerMessage:(NSString *)message NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Inline Images

- (void)stopTerminalReceivingFile NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)fileReceiptEndedUnexpectedly NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
// Main queue
- (BOOL)confirmBigDownloadWithBeforeSize:(NSInteger)sizeBefore
                               afterSize:(NSInteger)afterSize
                                    name:(NSString *)name
                                delegate:(id<VT100ScreenDelegate>)delegate
                                   queue:(dispatch_queue_t)queue
                                unpauser:(iTermTokenExecutorUnpauser *)unpauser NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Remote Host & OSC 7

- (void)setWorkingDirectoryFromURLString:(NSString *)URLString NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setRemoteHostFromString:(NSString *)remoteHost NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - State Restoration

- (void)restoreFromDictionary:(NSDictionary *)dictionary
     includeRestorationBanner:(BOOL)includeRestorationBanner
                   reattached:(BOOL)reattached
                    isArchive:(BOOL)isArchive
         largeContentProvider:(id<iTermLargeContentProvider> _Nullable)largeContentProvider NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)restoreFromSavedState:(NSDictionary *)savedState NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Buffer Clear, Marks, Prompt/Command Lifecycle, Working Directory & Tree Swap (Wave 24)

- (void)clearBufferSavingPrompt:(BOOL)savePrompt NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)reallyClearFromAbsoluteLineToEnd:(long long)unsafeAbsLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandDidEndWithRange:(VT100GridCoordRange)range NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeInaccessibleIntervalTreeObjects NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeNamedMark:(VT100ScreenMark *)mark NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)addBookmarkAnnotationForMark:(VT100ScreenMark *)mark NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeBookmarkAnnotationForMark:(VT100ScreenMark *)mark atAbsLine:(long long)line NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (VT100ScreenMark * _Nullable)setPromptStartLine:(int)line
                                detectedByTrigger:(BOOL)detectedByTrigger
                                              aid:(NSString * _Nullable)aid NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (VT100ScreenMark * _Nullable)promptDidStartAt:(VT100GridAbsCoord)coord
                                   wasInCommand:(BOOL)wasInCommand
                              detectedByTrigger:(BOOL)detectedByTrigger
                                      freshLine:(BOOL)freshLine
                                            aid:(NSString * _Nullable)aid NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandRangeDidChange NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setWorkingDirectory:(NSString * _Nullable)workingDirectory
                  onAbsLine:(long long)absLine
                     pushed:(BOOL)pushed
                      token:(id<iTermOrderedToken> _Nullable)token NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)swapOnscreenIntervalTreeObjects NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)handleTriggerDetectedPromptAt:(VT100GridAbsCoordRange)range NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Buffer Clear, Alt Screen, Marks & Shell Integration (Wave 28)

- (void)clearScrollbackBuffer NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)clearAndResetScreenSavingLines:(int)linesToSave NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeLastLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)clearForComposer NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)activateBell NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (BOOL)shouldQuellBell NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)showAltBuffer NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)showPrimaryBuffer NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)hideOnScreenNotesAndTruncateSpanners NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

- (nullable id<iTermMark>)addMark:(iTermMark *)mark
                           onLine:(long long)line
                       singleLine:(BOOL)oneLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (nullable id<iTermMark>)addMark:(iTermMark *)mark
                           onLine:(long long)line
                           column:(int)column
                       singleLine:(BOOL)oneLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)didRemoveObjectFromIntervalTree:(id<IntervalTreeObject>)obj
                         formerInterval:(nullable Interval *)interval NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)reclaimPortholesCarriedByPermanentlyRemovedFold:(id<IntervalTreeObject>)obj NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)willRemoveScreenMarksFromIntervalTree:(NSArray<VT100ScreenMark *> *)objects NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (nullable VT100ScreenMark *)promptMarkOnLine:(int)line NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSArray<VT100ScreenMark *> *)promptMarksBelowLine:(int)line NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removePromptMarksBelowLine:(int)line NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSArray<id<IntervalTreeObject>> *)moveNotesOnScreenFrom:(IntervalTree *)source
                                                        to:(IntervalTree *)dest
                                                    offset:(long long)offset
                                              screenOrigin:(int)screenOrigin NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSArray<iTermTuple<id<IntervalTreeObject>, Interval *> *> *)removeNotesOnScreenFrom:(IntervalTree *)source
                                                                                offset:(long long)offset
                                                                          screenOrigin:(int)screenOrigin NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)reloadMarkCache NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

- (void)currentDirectoryReallyDidChangeTo:(nullable NSString *)dir
                                onAbsLine:(long long)cursorAbsLine
                               completion:(void (^)(void))completion NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)currentDirectoryDidChangeTo:(nullable NSString *)dir
                         completion:(void (^)(void))completion NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setHost:(nullable NSString *)host
           user:(nullable NSString *)user
viaSSHIntegration:(BOOL)viaSSHIntegration
       locality:(VT100RemoteHostLocality)locality
localityVerified:(BOOL)localityVerified
     completion:(void (^)(void))completion NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (id<VT100RemoteHostReading>)setRemoteHost:(nullable NSString *)host
                                       user:(nullable NSString *)user
                                   locality:(VT100RemoteHostLocality)locality
                           localityVerified:(BOOL)localityVerified
                                     onLine:(int)line NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setReturnCodeOfLastCommand:(int)returnCode NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandWasAborted NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)promptEndedAndCommandStartedAt:(VT100GridCoord)commandStartLocation
                      shortCircuitDups:(BOOL)shortCircuitDups NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)addMarksForPathsInRange:(VT100GridAbsCoordRange)absRange NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSArray<ScreenCharArray *> *)contentInRange:(VT100GridAbsCoordRange)range NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (nullable id<VT100ScreenMarkReading>)updatePromptMarkRangesForPromptEndingOnLine:(int)line
                                                                       promptText:(NSArray<ScreenCharArray *> *)promptText NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandDidEnd NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (BOOL)commandDidEndAtAbsCoord:(VT100GridAbsCoord)coord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

#pragma mark - Interval Tree, Shell Integration, Annotations, Folding & Portholes (Wave 33)

// Interval Tree
- (void)setName:(NSString * _Nullable)name forMark:(VT100ScreenMark *)mark NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                        column:(int)column
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass
                                      modifier:(void (^ _Nullable)(id<iTermMark>))modifier NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                        column:(int)column
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass
                                      modifier:(void (^ _Nullable)(id<iTermMark>))modifier NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (BOOL)removeObjectFromIntervalTree:(id<IntervalTreeObject>)obj NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeObjectsFromIntervalTree:(NSArray<id<IntervalTreeObject>> *)objects NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeIntervalTreeObjectsInRange:(VT100GridCoordRange)coordRange NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSMutableArray<id<IntervalTreeObject>> *)removeIntervalTreeObjectsInRange:(VT100GridCoordRange)coordRange
                                                            exceptCoordRange:(VT100GridCoordRange)coordRangeToSave NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSMutableArray<id<IntervalTreeObject>> *)removeIntervalTreeObjectsInAbsRange:(VT100GridAbsCoordRange)absCoordRange
                                                            exceptAbsCoordRange:(VT100GridAbsCoordRange)absCoordRangeToSave NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

// Shell Integration
- (void)assignCurrentCommandEndDate NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (__kindof id<iTermMark>)addMarkOnLine:(int)line ofClass:(Class)markClass NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (id<iTermMark>)addMarkOnLine:(int)line column:(int)column ofClass:(Class)markClass NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)didUpdatePromptLocation NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeUnusedPromptMarkOnLine:(int)line NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (NSString *)intervalTreeDump NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (int)insertNewlinesBeforeAddingPromptMarkAfterPrompt:(BOOL)afterPrompt NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setCoordinateOfCommandStart:(VT100GridAbsCoord)coord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)saveCursorLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setCommandStartCoordWithoutSideEffects:(VT100GridAbsCoord)coord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)invalidateCommandStartCoordWithoutSideEffects NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)invalidateCommandStartCoord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandDidStartAtScreenCoord:(VT100GridCoord)coord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandDidStartAt:(VT100GridAbsCoord)coord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)commandDidStart NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)didSendCommand NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)composerWillSendCommand:(NSString *)command
                     startingAt:(VT100GridAbsCoord)startAbsCoord NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)didInferEndOfCommand NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

// Annotations
- (id<PTYAnnotationReading> _Nullable)addNoteWithText:(NSString *)text inAbsoluteRange:(VT100GridAbsCoordRange)absRange NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)removeAnnotation:(PTYAnnotation *)annotation NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)addAnnotation:(id<PTYAnnotationReading>)annotation
              inRange:(VT100GridCoordRange)range
                focus:(BOOL)focus
              visible:(BOOL)visible NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)setStringValueOfAnnotation:(id<PTYAnnotationReading>)annotation to:(NSString *)stringValue NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

// Folding & Portholes
- (void)recomputeBottommostFoldAbsLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (BOOL)removeFoldsInRange:(NSRange)absRange NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)replaceRange:(VT100GridAbsCoordRange)range
            withLine:(ScreenCharArray *)line
        promptLength:(NSInteger)promptLength NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)replaceRange:(VT100GridAbsCoordRange)range
           withLines:(NSArray<ScreenCharArray *> *)lines
        promptLength:(NSInteger)promptLength
          blockMarks:(NSDictionary<NSString *, iTermRange *> * _Nullable)blockMarks NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)replaceRange:(VT100GridAbsCoordRange)range
        withPorthole:(id<Porthole>)porthole
            ofHeight:(int)numLines NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)addSavedIntervalTreeObjects:(NSArray<iTermSavedIntervalTreeObject *> *)savedITOs
                           baseLine:(long long)baseLine NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)replaceMark:(iTermMark *)mark
          withLines:(NSArray<ScreenCharArray *> *)lines
          savedITOs:(NSArray<iTermSavedIntervalTreeObject *> *)savedITOs NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");
- (void)changeHeightOfMark:(iTermMark *)mark to:(int)newHeight NS_SWIFT_UNAVAILABLE("Implemented in VT100ScreenMutableStateSupport.swift");

@end

@interface VT100ScreenMutableState (Wave20Bridges)
- (BOOL)isVerifiedOSC7WindowOpen;
- (void)markVerifiedOSC7WindowOpen;
- (void)loadPromptStateDictionary:(nullable NSDictionary *)dict;
- (void)recordRestoredCursorStateWithAbsLine:(long long)absLine
                                  gridHeight:(int)gridHeight
                         offsetFromPreferred:(int)offset;
- (void)markAppendedTextSinceCommandExecuted;
- (VT100Grid * _Nullable)makeGridFromDictionary:(nullable NSDictionary *)dictionary;
- (VT100Grid *)makeGridWithSize:(VT100GridSize)size;
- (void)installRestoredLineBuffer:(LineBuffer *)lineBuffer;
- (void)attachDelegateToRestoredScreenMark:(VT100ScreenMark *)mark;
- (id<iTermResilientCoordinateDataSource>)progenitorRCDataSource;
- (nullable id<iTermResilientCoordinateDataSource>)mainRCDataSource;
@end

@interface VT100ScreenMutableState (Wave24Bridges)
- (void)clearKittyImages;
- (void)clearGridFromLineToEnd:(int)line;
- (void)clearScrollbackBufferFromLine:(int)line;
- (void)addPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                       name:(NSString *)name;
- (BOOL)isSecureEventInputEnabled;
- (BOOL)hasNextPromptBlock;
- (nullable void (^)(void))consumeNextPromptBlock;
- (void)assertOnMutationThread;
- (VT100GridCoordRange)previousCommandRangeValue;
- (void)recordPreviousCommandRange:(VT100GridCoordRange)range;
- (BOOL)hadCommandFlag;
- (void)setHadCommandFlag:(BOOL)hadCommand;
- (dispatch_queue_t)mutationQueue;
- (void)clearTriggerDidDetectPrompt;
- (void)rebindResilientCoordinatesOnObject:(id)obj toDataSource:(id<iTermResilientCoordinateDataSource>)dataSource;
- (nullable id)doppelgangerOfObject:(id)obj;
- (nullable VT100WorkingDirectory *)workingDirectoryObjectOnOrBeforeLine:(int)line;
- (nullable VT100ScreenMark *)addScreenMarkOnLine:(int)line;
@end

@interface VT100ScreenMutableState (Wave28Bridges)
- (BOOL)isPromptStateMachineEnteringCommand;
- (void)notifyPromptStateMachineDidCapturePrompt:(NSArray<ScreenCharArray *> *)promptText;
- (void)terminalKeyReportingFlagsDidChange:(BOOL)wholeValueReplaced;
- (void)resetTemporaryDoubleBuffer;
- (VT100Grid *)makeAltGridWithPrimaryGridSize;
- (void)assignSelfAsMarkDelegate:(VT100ScreenMark *)mark;
- (nullable NSString *)lastPushedHostnameValue;
- (VT100RemoteHostLocality)lastPushedLocalityValue;
- (BOOL)lastPushedLocalityVerifiedValue;
- (void)recordLastPushedHost:(NSString *)hostname
                    locality:(VT100RemoteHostLocality)locality
                    verified:(BOOL)verified;
- (void)resetBlockStartAbsLineCache;
- (void)setBlockStartAbsLine:(long long)absLine forBlockID:(NSString *)blockID;
- (void)setAppendedTextSinceCommandExecutedFlag:(BOOL)flag;
@end

@interface VT100ScreenMutableState (Wave33Bridges)
- (iTermMark *)makeMarkOfClass:(Class)markClass;
- (BOOL)consumeAlertOnNextMark;
- (void)notifyPromptStateMachineWillSendCommand;
- (int)lengthOfStringInCells:(NSString *)string;
- (void)assignSelfAsAnnotationDelegate:(PTYAnnotation *)annotation;
- (NSArray<id<iTermFoldMarkReading>> *)foldMarksInAbsLineRange:(NSRange)absLineRange max:(NSUInteger)maxCount;
- (void)setBottommostFoldAbsLine:(long long)absLine;
- (VT100GridAbsCoordRange)wave33ReplaceRange:(VT100GridAbsCoordRange)absRange
                                   withLines:(NSArray<ScreenCharArray *> *)replacementLines
                                markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                      reason:(iTermLinesShiftedReason)reason
                          captureRemovedITOs:(void (^ _Nullable NS_NOESCAPE)(NSArray<iTermSavedIntervalTreeObject *> * _Nullable removedITOs))captureRemovedITOs
                         captureRemovedLines:(void (^ _Nullable NS_NOESCAPE)(NSArray<ScreenCharArray *> * _Nullable removedLines))captureRemovedLines
                              beforeDeferred:(void (^ _Nullable NS_NOESCAPE)(VT100GridAbsCoordRange markRange))beforeDeferred;
@end

NS_ASSUME_NONNULL_END
