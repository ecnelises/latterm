//
//  VT100ScreenMutableState.m
//  iTerm2
//
//  Created by George Nachman on 12/28/21.
//

#import "VT100ScreenMutableState.h"
#import "DVRDecoder.h"
#import "VT100ScreenMutableState+Private.h"
#import "VT100ScreenMutableState+Resizing.h"
#import "VT100ScreenMutableState+TerminalDelegate.h"
#import "VT100ScreenState+Private.h"
#import "VT100ScreenState+RCDataSource.h"
#import "VT100ScreenMutableState+RCDataSource.h"

#import <stdatomic.h>

@implementation iTermSavedTreeRCDataSource
- (instancetype)initWithGuid:(NSString *)guid
                     backing:(id<iTermResilientCoordinateDataSource>)backing {
    self = [super init];
    if (self) {
        _guid = [guid copy];
        _backing = backing;
    }
    return self;
}
@end

#import "DebugLogging.h"
#import "iTermRateLimitedUpdate.h"
#import "NSArray+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSHost+iTerm.h"
#import "PTYAnnotation.h"
#import "PTYTriggerEvaluator.h"
#import "TmuxStateParser.h"
#import "TmuxWindowOpener.h"
#import "VT100LineInfo.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenConfiguration.h"
#import "VT100ScreenDelegate.h"
#import "VT100ScreenStateSanitizingAdapter.h"
#import "VT100WorkingDirectory.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermGCD.h"
#import "iTermImageMark.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermTextExtractor.h"
#import "iTermTuple.h"
#import "iTermURLStore.h"

#import <stdatomic.h>

static const int64_t VT100ScreenMutableStateSideEffectFlagNeedsRedraw = (1 << 0);
static const int64_t VT100ScreenMutableStateSideEffectFlagIntervalTreeVisibleRangeDidChange = (1 << 1);
const int64_t VT100ScreenMutableStateSideEffectFlagDidReceiveLineFeed = (1 << 2);
static const int64_t VT100ScreenMutableStateSideEffectFlagLineBufferDidDropLines = (1 << 3);

@interface VT100ScreenTokenExecutorUpdate ()
- (instancetype)initWithBytesExecuted:(NSInteger)total
              excludingInBandSignaling:(NSInteger)excludingInBandSignaling
                   estimatedThroughput:(NSInteger)throughput;
@end

@implementation VT100ScreenMutableState {
    NSString *_uniqueIdentifier;
    BOOL _terminalEnabled;
    VT100Terminal *_terminal;
    BOOL _echoProbeShouldSendPassword;
    BOOL _screenNeedsUpdate;
    BOOL _alertOnNextMark;
    BOOL _runSideEffectAfterTopJoinFinishes;
    NSMutableArray<void (^)(void)> *_postTriggerActions;
    void (^_nextPromptBlock)(void);
    // Hostname most recently pushed to the delegate via screenCurrentHostDidChange.
    // Used to fire that side effect once per session even when the new mark equals
    // the tree's last-line host, so the main-thread hostname variable can be
    // refreshed if didFinishInitialization seeded it from a stale gethostname().
    NSString *_lastPushedHostname;
    // Locality and verification most recently pushed alongside _lastPushedHostname.
    // A change to either must reach the session even when user@host is the same,
    // since that's what decides whether a paste can upload. See issue 13117.
    VT100RemoteHostLocality _lastPushedLocality;
    BOOL _lastPushedLocalityVerified;
    // Open from a verified OSC 7 (one carrying a machineID verdict) until the
    // first of 133;B, 133;C, or input written to the pty. A tokenless OSC 7 in
    // that window is a third-party precmd hook (e.g. oh-my-zsh's
    // omz_termsupport_cwd) reporting the same prompt, possibly with a stale
    // $HOST, and must not override the verified host. Atomic because the main
    // thread reads it to skip notifying us on every write. See issue 13117.
    atomic_bool _verifiedOSC7WindowOpen;
}

// Implemented by the superclass (VT100ScreenState), which owns the backing
// ivar. We only redeclare it here with a covariant NSMutableArray type.
@dynamic openAidStack;

// performingJoinedBlock is now centralized in iTermGCD.
// Provide convenience accessors for compatibility with existing callers.
+ (BOOL)performingJoinedBlock {
    return iTermGCD.performingJoinedBlock;
}

+ (void)setPerformingJoinedBlock:(BOOL)value {
    [iTermGCD setPerformingJoinedBlock:value];
}

- (instancetype)initWithSideEffectPerformer:(id<VT100ScreenSideEffectPerforming>)performer {
    dispatch_queue_t queue = [iTermGCD mutationQueue];

    self = [super initForMutationOnQueue:queue];
    if (self) {
        _uniqueIdentifier = [[NSUUID UUID] UUIDString];
        _bottommostFoldAbsLine = -1;
        _restoredCursorAbsLine = -1;
        // The base class's initForMutationOnQueue: already set a fresh
        // _rcGuid (main-thread pool). Don't touch it here; the override of
        // -rcGuid below returns _uniqueIdentifier so the mutation-thread
        // pool gets its own stable guid distinct from the main-thread one.
        _pendingNonInitialPromptStart = nil;
        _marksByAid = [NSMutableDictionary dictionary];
        // _openAidStack is owned and initialized by the base class
        // (VT100ScreenState) so the base's openAidStack getter sees it.
        _queue = queue;
        _derivativeIntervalTree = [[IntervalTree alloc] init];
        _derivativeSavedIntervalTree = [[IntervalTree alloc] init];
        self.intervalTree =
        [[iTermEventuallyConsistentIntervalTree alloc] initWithSideEffectPerformer:self
                                                            derivativeIntervalTree:_derivativeIntervalTree];
        self.savedIntervalTree =
        [[iTermEventuallyConsistentIntervalTree alloc] initWithSideEffectPerformer:self
                                                            derivativeIntervalTree:_derivativeSavedIntervalTree];
        _terminal = [[VT100Terminal alloc] init];
        _sideEffectPerformer = performer;
        _setWorkingDirectoryOrderEnforcer = [[iTermOrderEnforcer alloc] init];
        _currentDirectoryDidChangeOrderEnforcer = [[iTermOrderEnforcer alloc] init];
        _previousCommandRange = VT100GridCoordRangeMake(-1, -1, -1, -1);
        _triggerEvaluator = [[PTYTriggerEvaluator alloc] initWithQueue:queue];
        _postTriggerActions = [NSMutableArray array];
        _triggerEvaluator.delegate = self;
        _triggerEvaluator.dataSource = self;
        const int defaultWidth = 80;
        const int defaultHeight = 25;
        self.primaryGrid = [[VT100Grid alloc] initWithSize:VT100GridSizeMake(defaultWidth,
                                                                             defaultHeight)
                                                  delegate:self];
        self.primaryGrid.defaultChar = _terminal.defaultChar;
        self.currentGrid = self.primaryGrid;

        [self setInitialTabStops];
        _tokenExecutor = [[iTermTokenExecutor alloc] initWithTerminal:_terminal
                                                     slownessDetector:_triggerEvaluator.triggersSlownessDetector
                                                                queue:_queue];
        _tokenExecutor.delegate = self;
        _echoProbe = [[iTermEchoProbe alloc] initWithQueue:_queue];
        _echoProbe.delegate = self;
        self.unconditionalTemporaryDoubleBuffer.delegate = self;
        _sanitizingAdapter = (VT100ScreenState *)[[VT100ScreenStateSanitizingAdapter alloc] initWithSource:self];
        self.linebuffer.delegate = self;
        _promptStateMachine = [[iTermPromptStateMachine alloc] init];
        _promptStateMachine.delegate = self;
        _kittyImageController = [[iTermKittyImageController alloc] init];
        _kittyImageController.delegate = self;
    }
    return self;
}

// ResilientCoordinateDataSource override — the mutation-thread pool uses
// uniqueIdentifier as its rcGuid, distinct from the base class's main-thread
// _rcGuid. ObjC method dispatch (not Swift extension) is required for the
// override to participate in protocol witness selection at runtime.
- (NSString *)rcGuid {
    return _uniqueIdentifier;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p sideEffectPerformer=%@>", NSStringFromClass([self class]), self, self.sideEffectPerformer];
}

// The block will be called twice, once for the mutable-thread copy and later with the main-thread copy.
- (void)mutateColorMap:(void (^)(iTermColorMap *colorMap))block {
    DLog(@"begin");
    // Mutate mutation thread instance.
    block([self mutableColorMap]);
    DLog(@"Schedule side effect");

    // Schedule a side-effect to mutate the main-thread instance.
    // We have to use a no-delegate side effect because this can run before the delegate is assigned.
    // We have to use a paused side effect because this can cause relayout in this incredibly complex scenario:
    // 1. A tab closes
    // 2. The newly revealed tab's session view's viewDidChangeEffectiveAppearance is called because macOS can decide to do that just then
    // 3. Changing appearance causes colors to change to the dark mode/light mode variant
    // 4. Side effects are run synchronously because
    //    reallyPerformBlockWithJoinedThreads:delegate:topmost: calls
    //    TokenExecutor.executeSideEffectsImmediately(syncFirst:).
    // 5. You get here. Eventually the color change leads to -[PTYTab sessionBackgroundColorDidChange:] being called.
    // 6. That eventually calls -[PseudoTerminal updateForTransparency:]. The change to light/dark mode causes
    //    window borders to be shown/hidden, which changes the frame of the sessions.
    // 7. Resizing a session during an unpaused side effect is illegal and an assertion fires.
    __weak __typeof(self) weakSelf = self;
    [self addPausedNoDelegateSideEffect:^(iTermTokenExecutorUnpauser *unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            DLog(@"dealloced");
            [unpauser unpause];
            return;
        }
        DLog(@"Run color map mutation side effect");
        iTermColorMap *mainThreadColorMap = (iTermColorMap *)strongSelf.mainThreadCopy.colorMap;
        mainThreadColorMap.delegate = strongSelf;
        block(mainThreadColorMap);
        [unpauser unpause];
    } name:@"mutateColorMap"];
}

- (VT100Terminal *)terminal {
    if (!self.terminalEnabled) {
        DLog(@"terminal disabled");
        return nil;
    }
    return _terminal;
}

- (void)setTerminalEnabled:(BOOL)enabled {
    if (enabled == _terminalEnabled) {
        return;
    }
    RLog(@"setTerminalEnabled:%@", @(enabled));
    _terminalEnabled = enabled;
    if (enabled) {
        _terminal.delegate = self;
        self.ansi = self.terminal.isAnsi;
        self.wraparoundMode = self.terminal.wraparoundMode;
        self.insert = self.terminal.insertMode;
        _terminal.delegate = self;
        _tokenExecutor.delegate = self;
    } else {
        _tokenExecutor.delegate = nil;
        _terminal.delegate = nil;
    }
}

- (id)copyWithZone:(NSZone *)zone {
    return [[VT100ScreenState alloc] initWithState:self
                                       predecessor:self.mainThreadCopy];
}

- (VT100ScreenState *)copy {
    return [self copyWithZone:nil];
}

#pragma mark - Private

- (void)assertOnMutationThread {
    [iTermGCD assertMutationQueueSafe];
}

#pragma mark - Internal

- (void)markFoldCacheDirty {
    _foldCacheDirty = YES;
}

// Don't create an unpauser yourself. If the delegate is nil, your block
// doesn't get called to unpause. Use this instead unless you really know what
// you're doing.
- (void)addPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                       name:(NSString *)name {
    DLog(@"[side effects] %@ Add paused side effect %@", self.config.sessionGuid, name);
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pause];
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedSideEffect:unpauser block:sideEffect name:name];
    }];
}

- (void)addUrgentSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect
                       name:(NSString *)name {
    DLog(@"[side effects] %@ Add urgent side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addUrgentSideEffect:^{
        DLog(@"[side effects] %@ Execute urgent side effect %@", weakSelf.config.sessionGuid, name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}

- (void)addUrgentPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                             name:(NSString *)name {
    DLog(@"[side effects] %@ Add urgent paused side effect %@", self.config.sessionGuid, name);
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pause];
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addUrgentSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedSideEffect:unpauser block:sideEffect name:name];
    }];
}

// Paused variant of addReportSideEffect:: pauses like addPausedSideEffect: but
// schedules via addReportSideEffect so it does not disarm skip-sync.
- (void)addPausedReportSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                             name:(NSString *)name {
    DLog(@"[side effects] %@ Add paused report side effect %@", self.config.sessionGuid, name);
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pause];
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addReportSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedSideEffect:unpauser block:sideEffect name:name];
    }];
}

- (void)addDeferredSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect
                         name:(NSString *)name {
    DLog(@"[side effects] %@ Add deferred side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addDeferredSideEffect:^{
        DLog(@"[side effects] Execute deferred side effect %@", name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}

- (void)addSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        DLog(@"[side effects] %@ Execute side effect %@", weakSelf.config.sessionGuid, name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}


// Like addSideEffect:name: but for purely outbound report-send side effects.
// Does not invalidate the report skip-sync flag, so a burst of report queries
// coalesces to a single joined sync instead of one per query.
- (void)addReportSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add report side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addReportSideEffect:^{
        DLog(@"[side effects] %@ Execute report side effect %@", weakSelf.config.sessionGuid, name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}

- (void)addNoDelegateSideEffect:(void (^)(void))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        [weakSelf reallyPerformSideEffect:^(id<VT100ScreenDelegate> delegate) { sideEffect(); }
                                 delegate:nil
                                     name:name];
    }];
}

- (void)addPausedNoDelegateSideEffect:(void (^)(iTermTokenExecutorUnpauser *unpauser))sideEffect
                                 name:(NSString *)name {
    DLog(@"[side effects] %@ Add side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pause];
    [_tokenExecutor addSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedNoDelegateSideEffect:unpauser block:sideEffect name:name];
    }];
}

- (void)addIntervalTreeSideEffect:(void (^)(id<iTermIntervalTreeObserver> observer))sideEffect
                             name:(NSString *)name {
    DLog(@"[side effects] %@ Add interval tree side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        [weakSelf performIntervalTreeSideEffect:sideEffect name:name];
    }];
}

// Called on the mutation thread.
// Runs sideEffect asynchronously.
// No more tokens will be executed until it completes.
// The main thread will be stopped while running your side effect and you can safely access both
// mutation and main-thread data in it.
- (void)addJoinedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add joined side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        DLog(@"[side effects] Begin %@", name);
        if (!strongSelf) {
            [unpauser unpause];
            DLog(@"[side effects] dealloced %@", name);
            return;
        }
        if (VT100ScreenMutableState.performingJoinedBlock) {
            sideEffect(delegate);
            [unpauser unpause];
            DLog(@"[side effects] Already performing %@", name);
            return;
        }
        [strongSelf performBlockWithJoinedThreads:^(VT100Terminal * _Nonnull terminal,
                                                    VT100ScreenMutableState * _Nonnull mutableState,
                                                    id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"[side effects] finished %@", name);
            sideEffect(delegate);
            [unpauser unpause];
        }];
    } name:name];
}

// This is run on the main queue.
- (void)performSideEffect:(void (^)(id<VT100ScreenDelegate>))block name:(NSString *)name {
    DLog(@"[side effects] begin side-effect %@", name);
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    if (!delegate) {
        DLog(@"[side effects] no delegate for %@", name);
        return;
    }
    [self reallyPerformSideEffect:block delegate:delegate name:name];
    DLog(@"[side effects] end side-effect %@", name);
}

- (void)reallyPerformSideEffect:(void (^)(id<VT100ScreenDelegate>))block
                       delegate:(id<VT100ScreenDelegate>)delegate
                           name:(NSString *)name {
    const BOOL saved = self.performingSideEffect;
    self.performingSideEffect = YES;
    DLog(@"[side effects] performing for delegate %@ name %@", delegate, name);
    block(delegate);
    DLog(@"[side effects] done performing %@", name);
    self.performingSideEffect = saved;
}

- (void)performPausedSideEffect:(iTermTokenExecutorUnpauser *)unpauser
                          block:(void (^)(id<VT100ScreenDelegate>, iTermTokenExecutorUnpauser *))block
                           name:(NSString *)name {
    DLog(@"[side effects] begin %@", name);
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    if (!delegate) {
        DLog(@"[side effects] dealloced");
        [unpauser unpause];
        return;
    }
    const BOOL savedSideEffect = self.performingSideEffect;
    const BOOL savedPausedSideEffect = self.performingPausedSideEffect;
    self.performingSideEffect = YES;
    self.performingPausedSideEffect = YES;
    DLog(@"[side effects] performing for delegate %@ name %@", delegate, name);
    block(delegate, unpauser);
    DLog(@"[side effects] Done performing %@", name);
    self.performingPausedSideEffect = savedPausedSideEffect;
    self.performingSideEffect = savedSideEffect;
}

- (void)performPausedNoDelegateSideEffect:(iTermTokenExecutorUnpauser *)unpauser
                                    block:(void (^)(iTermTokenExecutorUnpauser *))block
                                     name:(NSString *)name {
    DLog(@"[side effects] begin %@", name);
    const BOOL savedSideEffect = self.performingSideEffect;
    const BOOL savedPausedSideEffect = self.performingPausedSideEffect;
    self.performingSideEffect = YES;
    self.performingPausedSideEffect = YES;
    DLog(@"[side effects] performing for delegate %@ name %@", self.sideEffectPerformer.sideEffectPerformingScreenDelegate, name);
    block(unpauser);
    self.performingPausedSideEffect = savedPausedSideEffect;
    self.performingSideEffect = savedSideEffect;
    DLog(@"[side effects] done %@", name);
}

// See threading notes on performSideEffect:.
- (void)performIntervalTreeSideEffect:(void (^)(id<iTermIntervalTreeObserver>))block name:(NSString *)name {
    DLog(@"[side effects] begin %@", name);
    id<iTermIntervalTreeObserver> observer = self.sideEffectPerformer.sideEffectPerformingIntervalTreeObserver;
    if (!observer) {
        DLog(@"[side effects] no observer for %@", name);
        return;
    }
    const BOOL saved = self.performingSideEffect;
    self.performingSideEffect = YES;
    DLog(@"[side effects] perform for observer %@, name %@", observer, name);
    block(observer);
    self.performingSideEffect = saved;
    DLog(@"[side effects] end %@", name);
}

- (void)setNeedsRedraw {
    DLog(@"begin");
    [_tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagNeedsRedraw];
}

#pragma mark - Accessors

- (void)setForegroundJobAncestorsForTriggerFiltering:(NSArray<NSString *> *)ancestors {
    _triggerEvaluator.foregroundJobAncestors = ancestors;
}

- (void)setConfig:(VT100MutableScreenConfiguration *)config {
    DLog(@"%@ begin %@", self, config);
    assert(VT100ScreenMutableState.performingJoinedBlock);
    if (config.desiredComposerRows.intValue != self.config.desiredComposerRows.intValue) {
        DLog(@"desiredComposerRows <- %@", config.desiredComposerRows);
    }
    [super setConfig:config];
    NSSet<NSString *> *dirty = [config dirtyKeyPaths];
    if ([dirty containsObject:@"triggerProfileDicts"]) {
        [_triggerEvaluator loadFromProfileArray:config.triggerProfileDicts];
    }
    if ([dirty containsObject:@"triggerParametersUseInterpolatedStrings"]) {
        _triggerEvaluator.triggerParametersUseInterpolatedStrings = config.triggerParametersUseInterpolatedStrings;
    }
    static NSSet<NSString *> *colorMapKeyPaths;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        colorMapKeyPaths = [NSSet setWithArray:@[
            @"dimOnlyText",
            @"darkMode",
            @"useSeparateColorsForLightAndDarkMode",
            @"minimumContrast",
            @"faintTextAlpha",
            @"mutingAmount",
            @"dimmingAmount"
        ]];
    });
    if ([dirty intersectsSet:colorMapKeyPaths]) {
        DLog(@"Will mutate colormamp. Mine is colormap=%p, main thread's is colormap=%p", [self mutableColorMap], self.mainThreadCopy.colorMap);
        [self mutateColorMap:^(iTermColorMap *colorMap) {
            colorMap.dimOnlyText = config.dimOnlyText;
            colorMap.darkMode = config.darkMode;
            colorMap.useSeparateColorsForLightAndDarkMode = config.useSeparateColorsForLightAndDarkMode;
            DLog(@"mutable state setting min contrast of colormap=%p to %f, faint=%f", colorMap, config.minimumContrast, config.faintTextAlpha);
            colorMap.minimumContrast = config.minimumContrast;
            colorMap.mutingAmount = config.mutingAmount;
            colorMap.dimmingAmount = config.dimmingAmount;
            colorMap.faintTextAlpha = config.faintTextAlpha;
        }];
    }
    if (config.maxScrollbackLines != self.maxScrollbackLines) {
        self.maxScrollbackLines = config.maxScrollbackLines;
        [self.linebuffer setMaxLines:config.maxScrollbackLines];
        if (!self.unlimitedScrollback) {
            [self incrementOverflowBy:[self.linebuffer dropExcessLinesWithWidth:self.currentGrid.size.width]];
        }
    }
    if (config.useLineStyleMarks) {
        [self movePromptUnderComposerIfNeeded];
    }
    _terminal.terminfoValues = config.terminfoValues;
    _terminal.output.optionIsMetaForSpecialKeys = config.optionIsMetaForSpecialChars;
    _alertOnNextMark = config.alertOnNextMark;
    if (!_triggerEvaluator.sessionID) {
        _triggerEvaluator.sessionID = config.sessionGuid;
    }
    _autoComposerEnabled = config.autoComposerEnabled;
    if ([dirty containsObject:@"desiredComposerRows"]) {
        [_promptStateMachine revealOrDismissComposerAgain];
    }
    _tokenExecutor.isBackgroundSession = !config.sessionIsVisible;

    [self pushStringConversionConfigWithSoftAlternateScreenMode:self.terminal.softAlternateScreenMode];
}

- (void)setExited:(BOOL)exited {
    RLog(@"begin %@", @(exited));
    _exited = exited;
    _triggerEvaluator.sessionExited = exited;
}

- (iTermTokenExecutorUnpauser *)pauseTokenExecution {
    DLog(@"pause\n%@", [NSThread callStackSymbols]);
    return [_tokenExecutor pause];
}

- (iTermUnicodeNormalization)normalization {
    return self.config.normalization;
}

- (BOOL)appendToScrollbackWithStatusBar {
    return self.config.appendToScrollbackWithStatusBar;
}

- (BOOL)saveToScrollbackInAlternateScreen {
    return self.config.saveToScrollbackInAlternateScreen;
}

- (BOOL)unlimitedScrollback {
    return self.config.unlimitedScrollback;
}

- (iTermMarkCache *)mutableMarkCache {
    return (iTermMarkCache *)self.markCache;
}

#pragma mark - Terminal State Accessors

- (BOOL)terminalSoftAlternateScreenMode {
    return self.terminal.softAlternateScreenMode;
}

- (MouseMode)terminalMouseMode {
    return self.terminal.mouseMode;
}

- (NSStringEncoding)terminalEncoding {
    return self.terminal.encoding;
}

- (BOOL)terminalSendReceiveMode {
    return self.terminal.sendReceiveMode;
}

- (VT100Output *)terminalOutput {
    return self.terminal.output;
}

- (BOOL)terminalAllowPasteBracketing {
    return self.terminal.allowPasteBracketing;
}

- (BOOL)terminalBracketedPasteMode {
    return self.terminal.bracketedPasteMode;
}

- (NSMutableArray<NSNumber *> *)terminalSendModifiers {
    return self.terminal.sendModifiers;
}

- (VT100TerminalKeyReportingFlags)terminalKeyReportingFlags {
    return self.terminal.keyReportingFlags;
}

- (BOOL)terminalLiteralMode {
    return self.terminal.literalMode;
}

- (iTermEmulationLevel)terminalEmulationLevel {
    return self.terminal.emulationLevel;
}

- (BOOL)terminalReportFocus {
    return self.terminal.reportFocus;
}

- (BOOL)terminalReportKeyUp {
    return self.terminal.reportKeyUp;
}

- (BOOL)terminalCursorMode {
    return self.terminal.cursorMode;
}

- (BOOL)terminalKeypadMode {
    return self.terminal.keypadMode;
}

- (BOOL)terminalReceivingFile {
    return self.terminal.receivingFile;
}

- (BOOL)terminalMetaSendsEscape {
    return self.terminal.metaSendsEscape;
}

- (BOOL)terminalReverseVideo {
    return self.terminal.reverseVideo;
}

- (BOOL)terminalAlternateScrollMode {
    return self.terminal.alternateScrollMode;
}

- (BOOL)terminalSendResizeNotifications {
    return self.terminal.sendResizeNotifications && !self.config.isTmuxClient;
}

- (BOOL)terminalAutorepeatMode {
    return self.terminal.autorepeatMode;
}

- (int)terminalCharset {
    return self.terminal.charset;
}

- (MouseMode)terminalPreviousMouseMode {
    return self.terminal.previousMouseMode;
}

- (screen_char_t)terminalForegroundColorCode {
    return self.terminal.foregroundColorCode;
}

- (screen_char_t)terminalBackgroundColorCode {
    return self.terminal.backgroundColorCode;
}

- (NSDictionary *)terminalState {
    return self.terminal.stateDictionary;
}

#pragma mark - Scrollback

- (void)incrementOverflowBy:(int)overflowCount {
    [_tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagIntervalTreeVisibleRangeDidChange];
    if (overflowCount == 0) {
        return;
    }

    DLog(@"Increment overflow by %d", overflowCount);
    self.scrollbackOverflow += overflowCount;
    assert(self.cumulativeScrollbackOverflow >= 0);
    assert(overflowCount >= 0);
    self.cumulativeScrollbackOverflow += overflowCount;
}

#pragma mark - Terminal Fundamentals

- (void)appendLineFeed {
    VT100Grid *grid = self.currentGrid;

    LineBuffer *lineBufferToUse = self.linebuffer;
    const BOOL noScrollback = (grid == self.altGrid && !self.saveToScrollbackInAlternateScreen);
    if (noScrollback) {
        // In alt grid but saving to scrollback in alt-screen is off, so pass in a nil linebuffer.
        lineBufferToUse = nil;
    }
    if (_currentBlockIDList) {
        [grid setBlockIDList:_currentBlockIDList onLine:grid.cursor.y];
    }
    const BOOL haveScrollRegion = grid.haveScrollRegion;
    const BOOL shouldMoveSelectionIfUnsent = haveScrollRegion && grid.cursor.y == VT100GridRangeMax(grid.scrollRegionRows);
    BOOL sent = NO;
    [self incrementOverflowBy:[grid moveCursorDownOneLineScrollingIntoLineBuffer:lineBufferToUse
                                                             unlimitedScrollback:self.unlimitedScrollback
                                                         useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                                      willScroll:nil
                                                                sentToLineBuffer:&sent]];

    if (!sent && shouldMoveSelectionIfUnsent) {
        const VT100GridRect rect = [grid scrollRegionRect];
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenMoveSelectionUpBy:1 inRegion:rect];
        } name:@"appendLineFeed"];
    }

    // BE CAREFUL! This condition must match the implementation of -screenDidReceiveLineFeedAtLineBufferGeneration.
    // See the more detailed note there.
    if (self.config.publishing || self.config.loggingEnabled) {
        const long long lineBufferGeneration = self.linebuffer.generation;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenDidReceiveLineFeedAtLineBufferGeneration:lineBufferGeneration];
        } name:@"append line feed"];
    } else {
        [self.tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagDidReceiveLineFeed];
    }
}

- (void)appendCarriageReturnLineFeed {
    [self appendLineFeed];
    self.currentGrid.cursorX = 0;
}

- (void)carriageReturn {
    if (self.currentGrid.useScrollRegionCols && self.currentGrid.cursorX < self.currentGrid.leftMargin) {
        self.currentGrid.cursorX = 0;
    } else {
        [self.currentGrid moveCursorToLeftMargin];
    }
    // Consider moving this up to the top of the function so Inject triggers can run before the cursor moves. I should audit all calls to screenTriggerableChangeDidOccur since there could be other such opportunities.
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)softAlternateScreenModeDidChange {
    const BOOL enabled = self.terminal.softAlternateScreenMode;
    const BOOL showing = self.currentGrid == self.altGrid;
    _triggerEvaluator.triggersSlownessDetector.enabled = enabled;
    [_triggerEvaluator.triggersSlownessDetector reset];
    [_promptStateMachine setAllowed:!enabled];
    if (enabled && !showing && !self.saveToScrollbackInAlternateScreen) {
        DLog(@"Content isn't saved to alt screen so save primary grid now");
        [self scrollScreenIntoHistoryWithLineBuffer:self.linebuffer];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSoftAlternateScreenModeDidChangeTo:enabled showingAltScreen:showing];
    }  name:@"soft alternate screen mode did change"];

    [self pushStringConversionConfigWithSoftAlternateScreenMode:enabled];
}

- (void)performBlockWithoutTriggers:(void (^)(void))block {
    const BOOL saved = _triggerEvaluator.disableExecution;
    _triggerEvaluator.disableExecution = YES;
    block();
    _triggerEvaluator.disableExecution = saved;
}

- (void)appendScreenChars:(const screen_char_t *)line
                   length:(int)length
   externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributeIndex
             continuation:(screen_char_t)continuation
                 rtlFound:(BOOL)rtlFound {
    [self performBlockWithoutTriggers:^{
        [self appendScreenCharArrayAtCursor:line
                                     length:length
                     externalAttributeIndex:externalAttributeIndex
                                   rtlFound:rtlFound
                                    dwcFree:NO];
        if (continuation.code == EOL_HARD) {
            [self carriageReturn];
            [self appendLineFeed];
        }
    }];
}

- (void)appendScreenChars:(const screen_char_t *)line
                   length:(int)length
   externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributeIndex
             continuation:(screen_char_t)continuation
                 rtlFound:(BOOL)rtlFound
            lineAttribute:(iTermLineAttribute)lineAttribute {
    // Always set the lineAttribute on the target grid line so the append
    // code uses the correct width class. This is essential when the target
    // line had a different lineAttribute (e.g., a cleared DWL line that is
    // being overwritten with singleWidth content).
    VT100Grid *grid = self.currentGrid;
    VT100LineInfo *lineInfo = [grid lineInfoAtLineNumber:grid.cursorY];
    iTermMetadata md = lineInfo.metadata;
    const iTermLineAttribute oldLineAttribute = md.lineAttribute;
    md.lineAttribute = lineAttribute;
    lineInfo.metadata = md;
    if (oldLineAttribute != lineAttribute) {
        // lineAttribute is serialized in per-line metadata; when length == 0 nothing
        // else dirties this line. markLineDidChange: dirties it (so copyDirtyFromGrid:
        // copies the metadata into the immutable grid) and bumps the content generation.
        [grid markLineDidChange:grid.cursorY];
    }

    const screen_char_t *chars = line;
    int len = length;
    screen_char_t compactBuf[len];
    if (iTermLineAttributeIsDoubleWidth(lineAttribute)) {
        len = ScreenCharCompactRemovingDWLSpacers(compactBuf, chars, len);
        chars = compactBuf;
    }
    [self appendScreenChars:chars
                     length:len
     externalAttributeIndex:externalAttributeIndex
               continuation:continuation
                   rtlFound:rtlFound];
}

- (VT100StringConversionConfig)stringConversionConfigWithSoftAlternateScreenMode:(BOOL)mode {
    return (VT100StringConversionConfig){
        .ambiguousIsDoubleWidth = self.config.treatAmbiguousCharsAsDoubleWidth,
        .normalization = self.config.normalization,
        .unicodeVersion = self.config.unicodeVersion,
        .softAlternateScreenMode = mode,
    };
}

- (void)pushStringConversionConfigWithSoftAlternateScreenMode:(BOOL)mode {
    const VT100StringConversionConfig convConfig = [self stringConversionConfigWithSoftAlternateScreenMode:mode];
    [self.terminal.parser updateStringConversionConfig:convConfig];
}

- (void)appendStringAtCursor:(NSString *)string {
    [self appendStringAtCursor:string preconvertedData:NULL];
}

- (BOOL)canUsePreconvertedData:(PreconvertedStringData *)pre
                needColorFixup:(BOOL *)needColorFixup {
    if (!pre || !pre->valid) {
        return NO;
    }
    // Check config match field-by-field (memcmp is unsafe due to struct padding).
    const VT100StringConversionConfig currentConfig =
        [self stringConversionConfigWithSoftAlternateScreenMode:self.terminal.softAlternateScreenMode];
    if (!VT100StringConversionConfigEquals(&pre->config, &currentConfig)) {
        return NO;
    }
    // Check rendition match
    screen_char_t actualFg = [self.terminal foregroundColorCode];
    screen_char_t actualBg = [self.terminal backgroundColorCode];
    screen_char_t preFg = { 0 };
    screen_char_t preBg = { 0 };
    VT100GraphicRendition rendition = pre->rendition;
    VT100GraphicRenditionUpdateForeground(&rendition, YES, pre->protectedMode, &preFg);
    VT100GraphicRenditionUpdateBackground(&rendition, YES, &preBg);

    // Combine fg+bg from each side into a single screen_char_t for comparison,
    // since ScreenCharFGBGEqual checks all fields that CopyForeground/BackgroundColor writes.
    screen_char_t actual = { 0 };
    CopyForegroundColor(&actual, actualFg);
    CopyBackgroundColor(&actual, actualBg);
    screen_char_t expected = { 0 };
    CopyForegroundColor(&expected, preFg);
    CopyBackgroundColor(&expected, preBg);

    *needColorFixup = !ScreenCharFGBGEqual(actual, expected);
    return YES;
}

- (void)appendStringAtCursor:(NSString *)string
          preconvertedData:(PreconvertedStringData *)pre {
    int len = [string length];
    if (len < 1 || !string) {
        return;
    }

    DLog(@"appendStringAtCursor: %ld chars starting with %c at x=%d, y=%d, line=%d",
         (unsigned long)len,
         [string characterAtIndex:0],
         self.currentGrid.cursorX,
         self.currentGrid.cursorY,
         self.currentGrid.cursorY + [self.linebuffer numLinesWithWidth:self.currentGrid.size.width]);

    assert(self.terminal);

    // Check if we can use the preconverted data from the parser thread.
    BOOL needColorFixup = NO;
    if (![self canUsePreconvertedData:pre needColorFixup:&needColorFixup]) {
        [self appendStringAtCursorSlowly:string];
        return;
    }

    // Fast or medium path: use the preconverted buffer (space-augmented).
    screen_char_t *buffer = pre->buffer;
    len = pre->length;
    BOOL dwc = pre->foundDwc;
    BOOL rtlFound = pre->rtlFound;

    if (needColorFixup) {
        // Medium path: character codes and DWC_RIGHT markers are correct but colors differ.
        const screen_char_t actualFg = [self.terminal foregroundColorCode];
        const screen_char_t actualBg = [self.terminal backgroundColorCode];
        for (int i = 0; i < len; i++) {
            CopyForegroundColor(&buffer[i], actualFg);
            CopyBackgroundColor(&buffer[i], actualBg);
        }
    }

    // Handle combining mark predecessor fixup.
    // The preconverted buffer was augmented with a space at index 0.
    BOOL predecessorIsDoubleWidth = NO;
    const VT100GridCoord pred = [self.currentGrid coordinateBefore:self.currentGrid.cursor
                                          movedBackOverDoubleWidth:&predecessorIsDoubleWidth];
    NSString *predecessorString = pred.x >= 0 ? [self.currentGrid stringOrKittyPlaceholderStringForCharacterAt:pred] : nil;
    const BOOL hasPredecessor = predecessorString != nil;

    ssize_t bufferOffset = 0;
    if (hasPredecessor && len > 0) {
        // The preconverted buffer stands or falls on the prepended space having absorbed the
        // same prefix of `string` that the real predecessor does. UAX #29 has rules where a
        // predecessor absorbs more: GB11 (emoji ZWJ sequences), GB6-GB8 (conjoining Hangul
        // jamo) and GB12/GB13 (regional indicators). When that happens the extra content is
        // still sitting in the buffer and would be written a second time after having been
        // merged into the predecessor cell. The parser thread cannot tell -- the predecessor
        // is what it cannot see -- so it recorded what the space absorbed and the comparison
        // happens here.
        //
        // Both sides segment with -enumerateComposedCharacters:, as StringToScreenChars does,
        // not with Apple's grapheme clusters. They can disagree: Apple attaches an emoji
        // modifier to a space and to U+1F44D alike, but only the latter keeps it in the same
        // cell (issue 13079), so comparing Apple's clusters would miss the difference.
        NSString *predecessorAugmented = [predecessorString stringByAppendingString:string];
        const NSRange mergedFirstCluster = [predecessorAugmented rangeOfFirstComposedCharacter];
        const NSInteger absorbedByPredecessor =
            (NSInteger)mergedFirstCluster.length - (NSInteger)predecessorString.length;
        if (absorbedByPredecessor < 0 ||
            absorbedByPredecessor != (NSInteger)pre->firstClusterLengthInString) {
            [self appendStringAtCursorSlowly:string];
            return;
        }
        // Take the first character from the predecessor-augmented string: computing it from
        // the bare `string` would give a third answer, matching neither conversion.
        NSString *augmented = [predecessorAugmented substringWithRange:mergedFirstCluster];
        // One cluster usually converts to a cell or two, but it has no length limit and
        // aggressive base-character detection gives each spacing combining mark in it its
        // own cell, so size the buffer from the cluster (issue 13073). The static buffer
        // covers any cluster no longer than a stored complex character (emoji with
        // modifiers, ZWJ sequences) so only pathological runs reach the heap.
        const NSUInteger firstCharsCapacity = iTermStringToScreenCharsCapacity(augmented.length);
        // Not zeroed: this is on the mutation thread's hot path, StringToScreenChars
        // initializes every cell it writes, and only cells below firstLen are read.
        screen_char_t firstCharsStatic[iTermStringToScreenCharsCapacity(kMaxParts)];
        screen_char_t *firstCharsDynamic = NULL;
        screen_char_t *firstChars = firstCharsStatic;
        if (firstCharsCapacity > sizeof(firstCharsStatic) / sizeof(*firstCharsStatic)) {
            firstCharsDynamic = iTermCalloc(firstCharsCapacity, sizeof(screen_char_t));
            firstChars = firstCharsDynamic;
        }
        int firstLen = 0;
        BOOL firstDwc = NO;
        // After color fixup, buffer[0] has correct fg+bg fields.
        StringToScreenChars(augmented,
                            firstChars,
                            buffer[0],
                            buffer[0],
                            &firstLen,
                            self.config.treatAmbiguousCharsAsDoubleWidth,
                            NULL,
                            &firstDwc,
                            self.config.normalization,
                            self.config.unicodeVersion,
                            self.terminal.softAlternateScreenMode,
                            NULL);
        const unichar predecessorCode = firstLen > 0 ? firstChars[0].code : 0;
        const BOOL predecessorComplexChar = firstLen > 0 ? firstChars[0].complexChar : NO;
        const BOOL mergedIsDoubleWidth = (firstLen > 1 && ScreenCharIsDWC_RIGHT(firstChars[1]));
        free(firstCharsDynamic);

        // If the predecessor widens by absorbing the incoming code point, its new right
        // half has to be written, and the space-augmented buffer has no DWC_RIGHT for it:
        // buffer[0] is the prepended space plus any leading marks and buffer[1] is the
        // next real character. Reconstructing the spacer here would also have to cope
        // with the predecessor being the last cell of a soft-wrapped line. Hand the whole
        // string to the slow path instead, which converts predecessor + string in one go.
        // Nothing has been mutated yet.
        if (mergedIsDoubleWidth && !predecessorIsDoubleWidth) {
            [self appendStringAtCursorSlowly:string];
            return;
        }
        if (rtlFound) {
            VT100Grid *grid = self.currentGrid;
            VT100LineInfo *predLineInfo = [grid lineInfoAtLineNumber:pred.y];
            if (!predLineInfo.rtlFound) {
                // Only on the NO->YES transition: rtlFound is serialized in
                // per-line metadata; markLineDidChange: dirties the line (so
                // copyDirtyFromGrid: copies the changed metadata) and bumps the
                // content generation. Guarding avoids O(width) dirtying + a bump
                // per append while RTL text streams over an already-RTL line.
                [predLineInfo setRTLFound:YES];
                [grid markLineDidChange:pred.y];
            }
        }
        const screen_char_t current = [self.currentGrid characterAt:pred];
        if (current.code != predecessorCode || current.complexChar != predecessorComplexChar) {
            [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(pred.x, pred.y, pred.x + 1, pred.y)
                                              dwcFree:YES
                                                block:^(screen_char_t *sct,
                                                        iTermExternalAttribute *__autoreleasing *eaOut,
                                                        VT100GridCoord coord,
                                                        BOOL *stop) {
                sct->code = predecessorCode;
                sct->complexChar = predecessorComplexChar;
            }];
        }
        bufferOffset++;
        if (predecessorIsDoubleWidth && len > 1 && ScreenCharIsDWC_RIGHT(buffer[1])) {
            bufferOffset++;
        }
    } else if (!buffer[0].complexChar) {
        // No predecessor; first char is not a combining mark. Skip the prepended space.
        bufferOffset++;
    }

    if (dwc) {
        self.linebuffer.mayHaveDoubleWidthCharacter = dwc;
    }
    [self appendScreenCharArrayAtCursor:buffer + bufferOffset
                                 length:len - bufferOffset
                 externalAttributeIndex:[iTermUniformExternalAttributes withAttribute:self.terminal.externalAttributes]
                               rtlFound:rtlFound
                                dwcFree:!dwc];
}

// Convert `string` with the real predecessor prepended. Used when there is no usable
// preconverted buffer, and when the fast path finds that the predecessor widens on merge:
// the space-augmented buffer has no DWC_RIGHT for the widened cell, and converting
// predecessor + string in one go produces the whole thing correctly.
- (void)appendStringAtCursorSlowly:(NSString *)string {
    screen_char_t *buffer;
    screen_char_t *dynamicBuffer = NULL;
    BOOL dwc = NO;
    BOOL rtlFound = NO;
    const int kStaticBufferElements = 1024;
    screen_char_t staticBuffer[kStaticBufferElements];
    string = [string normalized:self.normalization];

    // `predecessorIsDoubleWidth` will be true if the cursor is over a double-width character
    // but NOT if it's over a DWC_RIGHT.
    BOOL predecessorIsDoubleWidth = NO;
    const VT100GridCoord pred = [self.currentGrid coordinateBefore:self.currentGrid.cursor
                                          movedBackOverDoubleWidth:&predecessorIsDoubleWidth];
    NSString *augmentedString = string;
    NSString *predecessorString = pred.x >= 0 ? [self.currentGrid stringOrKittyPlaceholderStringForCharacterAt:pred] : nil;
    const BOOL augmented = predecessorString != nil;
    if (augmented) {
        augmentedString = [predecessorString stringByAppendingString:string];
    } else {
    // Prepend a space so we can detect if the first character is a combining mark.
        augmentedString = [@" " stringByAppendingString:string];
    }

    // Size the buffer for what is converted, predecessor included.
    const NSUInteger capacity = iTermStringToScreenCharsCapacity(augmentedString.length);
    if (capacity > kStaticBufferElements) {
        buffer = dynamicBuffer = (screen_char_t *) iTermCalloc(capacity,
                                                               sizeof(screen_char_t));
        assert(buffer);
        if (!buffer) {
            NSLog(@"%s: Out of memory", __PRETTY_FUNCTION__);
            return;
        }
    } else {
        buffer = staticBuffer;
    }
    int len = 0;

    // Add DWC_RIGHT after each double-width character, build complex characters out of surrogates
    // and combining marks, replace private codes with replacement characters, swallow zero-
    // width spaces, and set fg/bg colors and attributes.
    StringToScreenChars(augmentedString,
                        buffer,
                        [self.terminal foregroundColorCode],
                        [self.terminal backgroundColorCode],
                        &len,
                        self.config.treatAmbiguousCharsAsDoubleWidth,
                        NULL,
                        &dwc,
                        self.config.normalization,
                        self.config.unicodeVersion,
                        self.terminal.softAlternateScreenMode,
                        &rtlFound);
    ssize_t bufferOffset = 0;
    if (augmented && len > 0) {
        // Whether the merged character is wider than the predecessor was. `buffer` holds the
        // conversion of predecessor + string, so buffer[1] is the merged character's spacer
        // when it came out double-width.
        const BOOL mergedIsDoubleWidth = (len > 1 && ScreenCharIsDWC_RIGHT(buffer[1]));
        const BOOL predecessorWidens = (mergedIsDoubleWidth && !predecessorIsDoubleWidth);

        // In the pending-wrap state the cursor sits at x == width, still on the
        // predecessor's line, with the predecessor in the last column. A predecessor that
        // widens there no longer fits on the line, so rewind onto it and re-emit the whole
        // character rather than editing it in place: the grid's own right-margin handling
        // then writes DWC_SKIP, marks the line EOL_DWC and puts the character at the start
        // of the next line, exactly as if both halves had arrived in one write.
        const BOOL predecessorIsLastCellOfLine =
            (pred.y == self.currentGrid.cursorY &&
             pred.x + 1 == self.currentGrid.cursorX &&
             self.currentGrid.cursorX == self.currentGrid.size.width);
        if (predecessorWidens && predecessorIsLastCellOfLine) {
            // The merged character is re-emitted from `buffer`, whose cells were built with
            // the SGR state of *this* write. Every other path here changes only code and
            // complexChar on the predecessor and leaves its colors and attributes alone, so
            // carry the predecessor's own screen_char_t over to keep the two in agreement:
            // otherwise a character whose halves arrive under different renditions silently
            // takes the later one.
            screen_char_t merged = [self.currentGrid characterAt:pred];
            merged.code = buffer[0].code;
            merged.complexChar = buffer[0].complexChar;
            buffer[0] = merged;
            buffer[1] = merged;
            ScreenCharSetDWC_RIGHT(&buffer[1]);
            // The character lands on the next line, so that is where RTL was found.
            if (rtlFound) {
                VT100Grid *grid = self.currentGrid;
                const int landingLine = MIN(pred.y + 1, grid.size.height - 1);
                VT100LineInfo *landingLineInfo = [grid lineInfoAtLineNumber:landingLine];
                if (!landingLineInfo.rtlFound) {
                    [landingLineInfo setRTLFound:YES];
                    [grid markLineDidChange:landingLine];
                }
            }
            // bufferOffset stays 0 so buffer[0] (the merged character) is what gets
            // written, starting at the predecessor's column.
            self.currentGrid.cursorX = pred.x;
        } else {
            if (rtlFound) {
                VT100Grid *grid = self.currentGrid;
                VT100LineInfo *predLineInfo = [grid lineInfoAtLineNumber:pred.y];
                if (!predLineInfo.rtlFound) {
                    // Only on the NO->YES transition: rtlFound is serialized in
                    // per-line metadata; markLineDidChange: dirties the line (so
                    // copyDirtyFromGrid: copies the changed metadata) and bumps the
                    // content generation. Guarding avoids O(width) dirtying + a bump
                    // per append while RTL text streams over an already-RTL line.
                    [predLineInfo setRTLFound:YES];
                    [grid markLineDidChange:pred.y];
                }
            }
            const screen_char_t current = [self.currentGrid characterAt:pred];
            if (current.code != buffer[0].code || current.complexChar != buffer[0].complexChar) {
                // This handles the rare case where we receive a combining mark at the beginning of
                // `string` and have to modify the preciding character.
                [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(pred.x, pred.y, pred.x + 1, pred.y)
                                                  dwcFree:YES
                                                    block:^(screen_char_t *sct,
                                                            iTermExternalAttribute *__autoreleasing *eaOut,
                                                            VT100GridCoord coord,
                                                            BOOL *stop) {
                    sct->code = buffer[0].code;
                    sct->complexChar = buffer[0].complexChar;
                }];
            }
            bufferOffset++;

            // The DWC_RIGHT skipped here is one that already exists on the grid after the
            // predecessor, so the test is about the grid and not about the merged result.
            // `predecessorIsDoubleWidth` is exactly that: it is set when
            // -coordinateBefore:movedBackOverDoubleWidth: had to step back over a DWC_RIGHT
            // to reach `pred`. A narrow predecessor that widens by absorbing the incoming
            // code point has no DWC_RIGHT yet, so its second cell has to be written.
            //
            // The pending-wrap case is handled above. What remains is the predecessor being
            // the last cell of an earlier soft-wrapped line, reached with the cursor at
            // column 0; rewinding there would mean moving the cursor onto a previous line,
            // so the predecessor is left narrow in that corner, as it was before. Writing
            // the spacer instead would orphan it at column 0 with its left half on the line
            // above, which is not a representable grid state.
            const BOOL predecessorAdjoinsCursor = (pred.y == self.currentGrid.cursorY &&
                                                   pred.x + 1 == self.currentGrid.cursorX);
            // The cursor can also sit on the predecessor's own DWC_RIGHT (issue 9852). Stepping
            // back from there does not cross a DWC_RIGHT, so predecessorIsDoubleWidth is NO
            // even though the spacer already exists on the grid at the cursor. Skip the merged
            // buffer's spacer in that case too; writing at the cursor then replaces the spacer
            // and erases the orphaned left half, as an overwrite of a DWC_RIGHT always does.
            const BOOL cursorIsOnPredecessorsDWCRight =
                (predecessorAdjoinsCursor &&
                 ScreenCharIsDWC_RIGHT([self.currentGrid characterAt:self.currentGrid.cursor]));
            if ((predecessorIsDoubleWidth ||
                 cursorIsOnPredecessorsDWCRight ||
                 !predecessorAdjoinsCursor) && mergedIsDoubleWidth) {
                // Skip a DWC_RIGHT that already exists on the grid, or one we cannot place.
                bufferOffset++;
            }
        }
    } else if (!buffer[0].complexChar) {
        // We infer that the first character in |string| was not a combining mark. If it were, it
        // would have combined with the space we added to the start of |augmentedString|. Skip past
        // the space.
        bufferOffset++;
    }

    if (dwc) {
        self.linebuffer.mayHaveDoubleWidthCharacter = dwc;
    }
    [self appendScreenCharArrayAtCursor:buffer + bufferOffset
                                 length:len - bufferOffset
                 externalAttributeIndex:[iTermUniformExternalAttributes withAttribute:self.terminal.externalAttributes]
                               rtlFound:rtlFound
                                dwcFree:!dwc];
    if (buffer == dynamicBuffer) {
        free(buffer);
    }
}

- (void)appendScreenCharArrayAtCursor:(const screen_char_t *)buffer
                               length:(int)len
               externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributes
                             rtlFound:(BOOL)rtlFound
                              dwcFree:(BOOL)dwcFree {
    if (len >= 1) {
        self.appendedTextSinceCommandExecuted = YES;
        const int cursorY = self.currentGrid.cursorY;
        iTermLineAttribute lineAttr = [self.currentGrid lineInfoAtLineNumber:cursorY].metadata.lineAttribute;

        const screen_char_t *actualBuffer = buffer;
        int actualLen = len;
        id<iTermExternalAttributeIndexReading> actualExternalAttributes = externalAttributes;
        NSMutableData *expandedData = nil;
        iTermExternalAttributeIndex *expandedEA = nil;

        if (iTermLineAttributeIsDoubleWidth(lineAttr)) {
            // Pre-expand: interleave DWL_SPACERs after each character.
            expandedData = [NSMutableData dataWithLength:(len * 2) * sizeof(screen_char_t)];
            screen_char_t *expanded = (screen_char_t *)expandedData.mutableBytes;
            actualLen = ScreenCharExpandWithDWLSpacers(expanded, buffer, len);
            // Expand external attributes to match new positions.
            expandedEA = [[iTermExternalAttributeIndex alloc] init];
            for (int i = 0; i < len; i++) {
                iTermExternalAttribute *ea = [externalAttributes attributeAtIndex:i];
                if (ea) {
                    [expandedEA setAttributes:ea at:i * 2 count:1];
                }
            }
            actualBuffer = expanded;
            actualExternalAttributes = expandedEA;
            dwcFree = NO;
        }

        screen_char_t lastCharacter = actualBuffer[actualLen - 1];
        if (ScreenCharIsDWC_RIGHT(lastCharacter) && !lastCharacter.complexChar) {
            // Last character is the right half of a double-width character. Use the penultimate character instead.
            if (actualLen >= 2) {
                self.lastCharacter = actualBuffer[actualLen - 2];
                self.lastCharacterIsDoubleWidth = YES;
                self.lastExternalAttribute = actualExternalAttributes[actualLen - 2];
            }
        } else if (ScreenCharIsDWL_SPACER(lastCharacter)) {
            // Last character is a DWL_SPACER. Use the character before it.
            if (actualLen >= 2) {
                self.lastCharacter = actualBuffer[actualLen - 2];
                self.lastCharacterIsDoubleWidth = NO;
                self.lastExternalAttribute = actualExternalAttributes[actualLen - 2];
            }
        } else {
            // Record the last character.
            self.lastCharacter = actualBuffer[actualLen - 1];
            self.lastCharacterIsDoubleWidth = NO;
            self.lastExternalAttribute = actualExternalAttributes[actualLen];
        }
        LineBuffer *lineBuffer = nil;
        if (self.currentGrid != self.altGrid || self.saveToScrollbackInAlternateScreen) {
            // Not in alt screen or it's ok to scroll into line buffer while in alt screen.k
            lineBuffer = self.linebuffer;
        }
        [self incrementOverflowBy:[self.currentGrid appendCharsAtCursor:actualBuffer
                                                                 length:actualLen
                                                scrollingIntoLineBuffer:lineBuffer
                                                    unlimitedScrollback:self.unlimitedScrollback
                                                useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                             wraparound:self.wraparoundMode
                                                                   ansi:self.ansi
                                                                 insert:self.insert
                                                 externalAttributeIndex:actualExternalAttributes
                                                               rtlFound:rtlFound
                                                                dwcFree:dwcFree]];

        if (self.config.publishing) {
            iTermImmutableMetadata temp;
            iTermImmutableMetadataInit(&temp, 0, rtlFound, externalAttributes, iTermLineAttributeSingleWidth);

            screen_char_t continuation = buffer[0];
            continuation.code = EOL_SOFT;
            ScreenCharArray *sca = [[ScreenCharArray alloc] initWithCopyOfLine:buffer
                                                                        length:len
                                                                  continuation:continuation];
            DLog(@"VT100Screen did append %@ to line buffer", sca.stringValue);
            const long long lineBufferGeneration = lineBuffer.generation;
            [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                DLog(@"VT100Screen publishing append of %@", sca.stringValue);
                [delegate screenAppendScreenCharArray:sca
                                             metadata:temp
                                 lineBufferGeneration:lineBufferGeneration];
                iTermImmutableMetadataRelease(temp);
            } name:@"append SCA"];
        }
    }

    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)appendAsciiDataAtCursor:(AsciiData *)asciiData {
    int len = asciiData->length;
    if (len < 1 || !asciiData) {
        return;
    }
    STOPWATCH_START(appendAsciiDataAtCursor);
    char firstChar = asciiData->buffer[0];

    DLog(@"appendAsciiDataAtCursor: %ld chars starting with %c at x=%d, y=%d, line=%d",
         (unsigned long)len,
         firstChar,
         self.currentGrid.cursorX,
         self.currentGrid.cursorY,
         self.currentGrid.cursorY + [self.linebuffer numLinesWithWidth:self.currentGrid.size.width]);

    screen_char_t *buffer;
    buffer = asciiData->screenChars->buffer;

    VT100Terminal *terminal = self.terminal;
    const screen_char_t defaultChar = terminal.processedDefaultChar;
    iTermExternalAttribute *ea = [terminal externalAttributes];

    // Parser thread baked in colors. Check if they match the current terminal state.
    screen_char_t stampFg = { 0 };
    screen_char_t stampBg = { 0 };
    VT100GraphicRendition stampRendition = asciiData->screenChars->rendition;
    VT100GraphicRenditionUpdateForeground(&stampRendition, YES,
                                          asciiData->screenChars->protectedMode, &stampFg);
    VT100GraphicRenditionUpdateBackground(&stampRendition, YES, &stampBg);

    screen_char_t stampCombined = { 0 };
    CopyForegroundColor(&stampCombined, stampFg);
    CopyBackgroundColor(&stampCombined, stampBg);

    if (!ScreenCharFGBGEqual(stampCombined, defaultChar)) {
        // Medium path: colors differ, apply fixup.
        STOPWATCH_START(setUpScreenCharArray);
        for (int i = 0; i < len; i++) {
            CopyForegroundColor(&buffer[i], defaultChar);
            CopyBackgroundColor(&buffer[i], defaultChar);
        }
        STOPWATCH_LAP(setUpScreenCharArray);
    }
    // else: fast path — colors already correct, skip the loop.

    // If a graphics character set was selected then translate buffer
    // characters into graphics characters.
    if ([self shouldConvertCharactersToGraphicsCharacterSetInTerminal:terminal]) {
        ConvertCharsToGraphicsCharset(buffer, len);
    }

    [self appendScreenCharArrayAtCursor:buffer
                                 length:len
                 externalAttributeIndex:ea ? [iTermUniformExternalAttributes withAttribute:ea] : nil
                               rtlFound:NO
                                dwcFree:YES];
    STOPWATCH_LAP(appendAsciiDataAtCursor);
}

- (BOOL)shouldConvertCharactersToGraphicsCharacterSetInTerminal:(VT100Terminal *)terminal {
    return [self.charsetUsesLineDrawingMode containsObject:@(terminal.charset)];
}

- (void)reverseIndex {
    if (self.currentGrid.cursorY == self.currentGrid.topMargin) {
        if (self.cursorOutsideLeftRightMargin) {
            return;
        } else {
            [self.currentGrid scrollDown];
        }
    } else {
        self.currentGrid.cursorY = MAX(0, self.currentGrid.cursorY - 1);
    }
    [self clearTriggerLine];
}

- (void)forwardIndex {
    if ((self.currentGrid.cursorX == self.currentGrid.rightMargin && !self.cursorOutsideLeftRightMargin )||
        self.currentGrid.cursorX == self.currentGrid.size.width) {
        [self.currentGrid moveContentLeft:1];
    } else {
        self.currentGrid.cursorX += 1;
    }
    [self clearTriggerLine];
}

- (void)backIndex {
    if ((self.currentGrid.cursorX == self.currentGrid.leftMargin && !self.cursorOutsideLeftRightMargin )||
        self.currentGrid.cursorX == 0) {
        [self.currentGrid moveContentRight:1];
    } else if (self.currentGrid.cursorX > 0) {
        self.currentGrid.cursorX -= 1;
    } else {
        return;
    }
    [self clearTriggerLine];
}

- (void)cursorLeft:(int)n {
    [self.currentGrid moveCursorLeft:n];
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorRight:(int)n {
    [self.currentGrid moveCursorRight:n];
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorDown:(int)n andToStartOfLine:(BOOL)toStart {
    [self.currentGrid moveCursorDown:n];
    if (toStart) {
        [self.currentGrid moveCursorToLeftMargin];
    }
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorUp:(int)n andToStartOfLine:(BOOL)toStart {
    [self.currentGrid moveCursorUp:n];
    if (toStart) {
        [self.currentGrid moveCursorToLeftMargin];
    }
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorToX:(int)x Y:(int)y {
    DLog(@"cursorToX:Y");
    // Set Y first so cursorToX: can check the target line's attribute.
    [self cursorToY:y];
    [self cursorToX:x];
}

- (void)cursorToX:(int)x {
    DLog(@"cursorToX:%d", x);
    int leftMargin = [self.currentGrid leftMargin];
    int rightMargin = [self.currentGrid rightMargin];
    const BOOL isDWL = [self.currentGrid currentLineIsDoubleWidth];

    int xPos = x - 1;

    if (isDWL) {
        // Snap margins to character boundaries on double-width lines.
        leftMargin = (leftMargin + 1) & ~1;   // round up to even
        rightMargin = rightMargin & ~1;        // round down to even
        xPos = MIN(xPos, self.currentGrid.size.width / 2 - 1);
        xPos *= 2;
    }

    if ([self.terminal originMode]) {
        DLog(@"In origin mode. Interpret relative to left margin %d, don't go past right margin %d",
             leftMargin, rightMargin);
        xPos += leftMargin;
        xPos = MAX(leftMargin, MIN(rightMargin, xPos));
    }

    self.currentGrid.cursorX = xPos;
}

- (void)cursorToY:(int)y {
    DLog(@"cursorToY:%d", y);
    int yPos;
    int topMargin = self.currentGrid.topMargin;
    int bottomMargin = self.currentGrid.bottomMargin;

    yPos = y - 1;

    if ([self.terminal originMode]) {
        DLog(@"In origin mode. Interpret relative to top margin %d, don't go past bottom margin %d",
             topMargin, bottomMargin);
        yPos += topMargin;
        yPos = MAX(topMargin, MIN(bottomMargin, yPos));
    }
    self.currentGrid.cursorY = yPos;
}

- (void)advanceCursorPastLastColumn {
    if (self.currentGrid.cursorX == self.width - 1) {
        self.currentGrid.cursorX = self.width;
    }
}

- (void)ensureContentEndsAt:(int)line {
    if (line < 0 || line >= self.height || self.terminalSoftAlternateScreenMode) {
        return;
    }
    const int delta = self.currentGrid.cursor.y - line;
    if (delta == 0) {
        return;
    }
    DLog(@"delta=%@", @(delta));
    const int cursorX = self.currentGrid.cursor.x;
    if (delta > 0) {
        for (int i = 0; i < delta && self.currentGrid.cursor.y > 0; i++) {
            DLog(@"Scroll up");
            [self incrementOverflowBy:
             [self.currentGrid scrollWholeScreenUpIntoLineBuffer:self.linebuffer unlimitedScrollback:self.unlimitedScrollback]];
            [self.currentGrid setCursor:VT100GridCoordMake(cursorX, self.currentGrid.cursor.y - 1)];
        }
    } else if (self.currentGrid.cursor.y - delta < self.height){
        const int count = [self.currentGrid scrollWholeScreenDownByLines:-delta poppingFromLineBuffer:self.linebuffer];
        DLog(@"Scrolled down by %@", @ (count));
        if (count < -delta) {
            // Line buffer became empty
            const int marginalDelta = -delta - count;
            DLog( @"Scroll down by yet more: %@", @(marginalDelta));
            [self.currentGrid scrollRect:VT100GridRectMake(0, 0, self.width, self.height)
                                  downBy:marginalDelta
                               softBreak:NO];
        }
        [self shiftIntervalTreeObjectsInRange:VT100GridCoordRangeMake(0,
                                                                      0,
                                                                      self.numberOfScrollbackLines + self.height + delta,
                                                                      self.height)
                                startingAfter:-1
                                  downByLines:-delta];
        [self.currentGrid setCursor:VT100GridCoordMake(cursorX, self.currentGrid.cursor.y - delta)];
    }
}

- (void)setScrollRegionTop:(int)top bottom:(int)bottom {
    if (top >= 0 &&
        top < self.currentGrid.size.height &&
        bottom >= 0 &&
        bottom < self.currentGrid.size.height &&
        bottom > top) {
        self.currentGrid.scrollRegionRows = VT100GridRangeMake(top, bottom - top + 1);

        if ([self.terminal originMode]) {
            self.currentGrid.cursor = VT100GridCoordMake(self.currentGrid.leftMargin,
                                                         self.currentGrid.topMargin);
        } else {
            self.currentGrid.cursor = VT100GridCoordMake(0, 0);
        }
    }
}

// Returns -1 if none
- (int)lastGridLineWithKittyImage {
    // I use the delegate because this needs to be pixels, not points.
    const NSSize cellSize = [self kittyImageControllerCellSize];
    iTermKittyImageDraw *last = [self.kittyImageDraws maxWithBlock:^NSComparisonResult(iTermKittyImageDraw *lhs, iTermKittyImageDraw *rhs) {
        return [@(VT100GridRectMax([lhs gridRectWithCellSize:cellSize]).y) compare:@(VT100GridRectMax([rhs gridRectWithCellSize:cellSize]).y)];
    }];
    if (!last) {
        return -1;
    }
    const int y = VT100GridRectMax([last gridRectWithCellSize:cellSize]).y;
    const int history = self.numberOfScrollbackLines;
    if (y < history) {
        return -1;
    }
    return MIN(self.height, y - history);
}

// Returns -1 if none.
- (int)lastGridLineWithVisibleMarkOrAnnotation {
    const int firstGridLine = [self numberOfScrollbackLines];
    NSEnumerator *enumerator = [self.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            id<IntervalTreeObject> ito = obj;
            const VT100GridCoordRange coordRange = [self coordRangeForInterval:ito.entry.interval];
            if (coordRange.start.y < firstGridLine) {
                return -1;
            }
            if ([obj isKindOfClass:[VT100ScreenMark class]] ||
                [obj isKindOfClass:[PTYAnnotation class]]) {
                return coordRange.start.y - firstGridLine;
            }
        }
        objects = [enumerator nextObject];
    }
    return -1;
}

- (void)scrollScreenIntoHistory {
    // Scroll the top lines of the screen into history, up to and including the last non-
    // empty line.
    LineBuffer *lineBuffer;
    if (self.terminal.softAlternateScreenMode && !self.saveToScrollbackInAlternateScreen) {
        lineBuffer = nil;
    } else {
        lineBuffer = self.linebuffer;
    }
    [self scrollScreenIntoHistoryWithLineBuffer:lineBuffer];
}

- (void)scrollScreenIntoHistoryWithLineBuffer:(LineBuffer *)lineBuffer {
    const int n = MAX(self.lastGridLineWithKittyImage,
                      MAX(self.lastGridLineWithVisibleMarkOrAnnotation + 1,
                          [self.currentGrid numberOfNonEmptyLinesIncludingWhitespaceAsEmpty:YES]));
    for (int i = 0; i < n; i++) {
        [self incrementOverflowBy:
         [self.currentGrid scrollWholeScreenUpIntoLineBuffer:lineBuffer
                                         unlimitedScrollback:self.unlimitedScrollback]];
    }
}

- (void)eraseInDisplayBeforeCursor:(BOOL)before afterCursor:(BOOL)after decProtect:(BOOL)dec {
    int x1, yStart, x2, y2;
    BOOL shouldHonorProtected = NO;
    switch (self.protectedMode) {
        case VT100TerminalProtectedModeNone:
            shouldHonorProtected = NO;
            break;
        case VT100TerminalProtectedModeISO:
            shouldHonorProtected = YES;
            break;
        case VT100TerminalProtectedModeDEC:
            shouldHonorProtected = dec;
            break;
    }
    if (before && after) {
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenRemoveSelection];
        } name:@"erase in display"];
        if (!shouldHonorProtected) {
            [self scrollScreenIntoHistory];
        }
        x1 = 0;
        yStart = 0;
        x2 = self.currentGrid.size.width - 1;
        y2 = self.currentGrid.size.height - 1;
    } else if (before) {
        x1 = 0;
        yStart = 0;
        x2 = MIN(self.currentGrid.cursor.x, self.currentGrid.size.width - 1);
        y2 = self.currentGrid.cursor.y;
    } else if (after) {
        x1 = MIN(self.currentGrid.cursor.x, self.currentGrid.size.width - 1);
        yStart = self.currentGrid.cursor.y;
        x2 = self.currentGrid.size.width - 1;
        y2 = self.currentGrid.size.height - 1;
        if (x1 == 0 && yStart == 0 && [iTermAdvancedSettingsModel saveScrollBufferWhenClearing] && self.terminal.softAlternateScreenMode) {
            // Save the whole screen. This helps the "screen" terminal, where CSI H CSI J is used to
            // clear the screen.
            // Only do it in alternate screen mode to avoid doing this for zsh (issue 8822)
            // And don't do it if in a protection mode since that would defeat the purpose.
            [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                [delegate screenRemoveSelection];
            } name:@"erase in display"];
            if (!shouldHonorProtected) {
                [self scrollScreenIntoHistory];
            }
        } else if (self.cursorX == 1 && self.cursorY == 1 && self.terminal.lastToken.type == VT100CSI_CUP) {
            // This is important for tmux integration with shell integration enabled. The screen
            // terminal uses ED 0 instead of ED 2 to clear the screen (e.g., when you do ^L at the shell).
            [self removePromptMarksBelowLine:yStart + self.numberOfScrollbackLines];
        }
    } else {
        return;
    }
    if (after) {
        [self removeSoftEOLBeforeCursor];
    }
    VT100GridRun theRun = VT100GridRunFromCoords(VT100GridCoordMake(x1, yStart),
                                                 VT100GridCoordMake(x2, y2),
                                                 self.currentGrid.size.width);
    if (shouldHonorProtected) {
        const BOOL foundProtected = [self selectiveEraseRange:VT100GridCoordRangeMake(x1, yStart, x2, y2)
                                              eraseAttributes:YES];
        const BOOL eraseAll = (x1 == 0 && yStart == 0 && x2 == self.currentGrid.size.width - 1 && y2 == self.currentGrid.size.height - 1);
        if (!foundProtected && eraseAll) {  // xterm has this logic, so we do too. My guess is that it's an optimization.
            self.protectedMode = VT100TerminalProtectedModeNone;
        }
    } else {
        // Before the cells go, because setCharsFrom: preserves the DWL_SPACER
        // layout of a line it still believes is double-width.
        [self resetLineAttributesForEraseInDisplayBefore:before after:after];
        [self.currentGrid setCharsInRun:theRun
                                 toChar:0
                     externalAttributes:nil];
    }
    [self clearTriggerLine];
}

// DEC's ED says "when you erase complete lines, they become single-height,
// single-width lines, with all visual character attributes cleared." xterm
// implements that in ClearBufRows ("clearing the whole row resets the doublesize
// characters"), with three wrinkles we match: ED 0 from the home position and
// ED 1 from the last cell are promoted to ED 2, so they reset every line; the
// cursor's own line is otherwise left alone even when the erase happens to blank
// it entirely (xterm's ClearBelow/ClearAbove use ClearRight/ClearLeft there,
// which never reset); and a selective erase resets nothing, because xterm falls
// back to per-line ClearInLine when protected mode is on.
- (void)resetLineAttributesForEraseInDisplayBefore:(BOOL)before after:(BOOL)after {
    const int height = self.currentGrid.size.height;
    const int width = self.currentGrid.size.width;
    const int cursorX = self.currentGrid.cursorX;
    const int cursorY = self.currentGrid.cursorY;
    int firstLine;
    int lastLine;

    if (before && after) {
        firstLine = 0;
        lastLine = height - 1;
    } else if (after) {
        const BOOL atHome = (cursorX == 0 && cursorY == 0);
        firstLine = atHome ? 0 : cursorY + 1;
        lastLine = height - 1;
    } else if (before) {
        const BOOL atLastCell = (cursorX >= width - 1 && cursorY == height - 1);
        firstLine = 0;
        lastLine = atLastCell ? height - 1 : cursorY - 1;
    } else {
        return;
    }

    [self.currentGrid setLineAttribute:iTermLineAttributeSingleWidth
                           onLinesFrom:firstLine
                                    to:lastLine];
}

- (void)eraseLineBeforeCursor:(BOOL)before afterCursor:(BOOL)after decProtect:(BOOL)dec {
    BOOL shouldHonorProtected = NO;
    switch (self.protectedMode) {
        case VT100TerminalProtectedModeNone:
            shouldHonorProtected = NO;
            break;
        case VT100TerminalProtectedModeISO:
            shouldHonorProtected = YES;
            break;
        case VT100TerminalProtectedModeDEC:
            shouldHonorProtected = dec;
            break;
    }
    int x1 = 0;
    int x2 = 0;

    if (before && after) {
        x1 = 0;
        x2 = self.currentGrid.size.width - 1;
    } else if (before) {
        x1 = 0;
        x2 = MIN(self.currentGrid.cursor.x, self.currentGrid.size.width - 1);
    } else if (after) {
        x1 = self.currentGrid.cursor.x;
        x2 = self.currentGrid.size.width - 1;
    } else {
        return;
    }
    if (after) {
        [self removeSoftEOLBeforeCursor];
    }

    if (shouldHonorProtected) {
        [self selectiveEraseRange:VT100GridCoordRangeMake(x1,
                                                          self.currentGrid.cursor.y,
                                                          x2,
                                                          self.currentGrid.cursor.y)
                  eraseAttributes:YES];
    } else {
        VT100GridRun theRun = VT100GridRunFromCoords(VT100GridCoordMake(x1, self.currentGrid.cursor.y),
                                                     VT100GridCoordMake(x2, self.currentGrid.cursor.y),
                                                     self.currentGrid.size.width);
        [self.currentGrid setCharsInRun:theRun
                                 toChar:0
                     externalAttributes:nil];
    }
}

- (void)eraseCharactersAfterCursor:(int)j {
    if (self.currentGrid.cursorX >= self.currentGrid.size.width) {
        return;
    }
    if (j <= 0) {
        return;
    }
    if ([self.currentGrid currentLineIsDoubleWidth]) {
        j *= 2;
    }

    switch (self.protectedMode) {
        case VT100TerminalProtectedModeNone:
        case VT100TerminalProtectedModeDEC: {
            // Do not honor protected mode.
            int limit = MIN(self.currentGrid.cursorX + j, self.currentGrid.size.width);
            [self.currentGrid setCharsFrom:self.currentGrid.cursor
                                        to:VT100GridCoordMake(limit - 1, self.currentGrid.cursorY)
                                    toChar:[self.currentGrid defaultChar]
                        externalAttributes:nil];
            // TODO: This used to always set the continuation mark to hard, but I think it should only do that if the last char in the line is erased.
            [self clearTriggerLine];
            break;
        }
        case VT100TerminalProtectedModeISO:
            // honor protected mode.
            [self selectiveEraseRange:VT100GridCoordRangeMake(self.currentGrid.cursorX,
                                                              self.currentGrid.cursorY,
                                                              MIN(self.currentGrid.size.width, self.currentGrid.cursorX + j),
                                                              self.currentGrid.cursorY)
                      eraseAttributes:YES];
            break;
    }
}

// Remove soft eol on previous line, provided the cursor is on the first column. This is useful
// because zsh likes to ED 0 after wrapping around before drawing the prompt. See issue 8938.
// For consistency, EL uses it, too.
- (void)removeSoftEOLBeforeCursor {
    if (self.currentGrid.cursor.x != 0) {
        return;
    }
    if (self.currentGrid.haveScrollRegion) {
        return;
    }
    if (self.currentGrid.cursor.y > 0) {
        // If the previous line has content reaching the right edge, the soft
        // wrap is still valid. This handles the common case where shells like
        // zsh erase and redraw wrapped command lines: the erase removes the
        // continuation content temporarily, but the previous line is still full
        // and will wrap again after the redraw.
        const screen_char_t *prevLine = [self.currentGrid immutableScreenCharsAtLineNumber:self.currentGrid.cursor.y - 1];
        if (prevLine[self.currentGrid.size.width - 1].code != 0) {
            return;
        }
        [self.currentGrid setContinuationMarkOnLine:self.currentGrid.cursor.y - 1 to:EOL_HARD];
    } else {
        [self.linebuffer setPartial:NO];
    }
}

- (BOOL)selectiveEraseRange:(VT100GridCoordRange)range eraseAttributes:(BOOL)eraseAttributes {
    __block BOOL foundProtected = NO;
    const screen_char_t dc = self.currentGrid.defaultChar;
    [self.currentGrid mutateCharactersInRange:range
                                      dwcFree:YES
                                        block:^(screen_char_t *sct,
                                                iTermExternalAttribute **eaOut,
                                                VT100GridCoord coord,
                                                BOOL *stop) {
        if (self.protectedMode != VT100TerminalProtectedModeNone && sct->guarded) {
            foundProtected = YES;
            return;
        }
        VT100ScreenEraseCell(sct, eaOut, eraseAttributes, &dc);
    }];
    [self clearTriggerLine];
    return foundProtected;
}

void VT100ScreenEraseCell(screen_char_t *sct,
                          iTermExternalAttribute **eaOut,
                          BOOL eraseAttributes,
                          const screen_char_t *defaultChar) {
    if (eraseAttributes) {
        *sct = *defaultChar;
        sct->code = ' ';
        *eaOut = nil;
        return;
    }
    sct->code = ' ';
    sct->complexChar = NO;
    sct->image = NO;
    sct->virtualPlaceholder = NO;
    if ((*eaOut).url) {
        *eaOut = [iTermExternalAttribute attributeHavingUnderlineColor:(*eaOut).hasUnderlineColor
                                                        underlineColor:(*eaOut).underlineColor
                                                                   url:nil
                                                           blockIDList:nil
                                                           controlCode:nil
                                                    dualModeForeground:(*eaOut).dualModeForeground
                                                    dualModeBackground:(*eaOut).dualModeBackground];
    }
}

- (void)eraseScreenAndRemoveSelection {
    // Unconditionally clear the whole screen, regardless of cursor position.
    // This behavior changed in the Great VT100Grid Refactoring of 2013. Before, clearScreen
    // used to move the cursor's wrapped line to the top of the screen. It's only used from
    // DECSET 1049, and neither xterm nor terminal have this behavior, and I'm not sure why it
    // would be desirable anyway. Like xterm (and unlike Terminal) we leave the cursor put.
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenRemoveSelection];
    } name:@"erase screen and remove selection"];
    // clearAllWithChar: rather than setCharsFrom: because the alt grid outlives a
    // trip through the primary buffer (showAltBuffer only allocates it when it is
    // nil, and showPrimaryBuffer never clears it), so a line left double-width by
    // a previous visit would otherwise still be double-width when an app enters
    // the alternate screen again.
    [self.currentGrid clearAllWithChar:[self.currentGrid defaultChar]];
}

- (int)numberOfLinesToPreserveWhenClearingScreen {
    if (VT100GridAbsCoordEquals(self.currentPromptRange.start, self.currentPromptRange.end)) {
        // Prompt range not defined.
        return 1;
    }
    if (self.commandStartCoord.x < 0) {
        // Prompt apparently hasn't ended.
        return 1;
    }
    id<VT100ScreenMarkReading> lastCommandMark = [self lastPromptMark];
    if (!lastCommandMark) {
        // Never had a mark.
        return 1;
    }

    VT100GridCoordRange lastCommandMarkRange = [self coordRangeForInterval:lastCommandMark.entry.interval];
    int cursorLine = self.cursorY - 1 + self.numberOfScrollbackLines;
    int cursorMarkOffset = cursorLine - lastCommandMarkRange.start.y;
    return 1 + cursorMarkOffset;
}

- (void)resetPreservingPrompt:(BOOL)preservePrompt modifyContent:(BOOL)modifyContent {
    if (modifyContent) {
        const int linesToSave = [self numberOfLinesToPreserveWhenClearingScreen];
        [self clearTriggerLine];
        if (preservePrompt) {
            [self clearAndResetScreenSavingLines:linesToSave];
        } else {
            [self incrementOverflowBy:[self.currentGrid resetWithLineBuffer:self.linebuffer
                                                        unlimitedScrollback:self.unlimitedScrollback
                                                         preserveCursorLine:NO
                                                      additionalLinesToSave:0]];
        }
    }

    // Use a joined side effect to force any pending side effects (including those possibly added by
    // clearTriggerLine above) to execute.
    __weak __typeof(self) weakSelf = self;
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [weakSelf continueResettingWithModifyContent:modifyContent];
    } name:@"reset preserving prompt"];
}

- (void)continueResettingWithModifyContent:(BOOL)modifyContent {
    [self setInitialTabStops];

    for (int i = 0; i < NUM_CHARSETS; i++) {
        [self setCharacterSet:i usesLineDrawingMode:NO];
    }

    [self loadInitialColorTable];
    if (modifyContent) {
        // Unmanaged because there are various things that add joined blocks, such as changing
        // whether cursor line movement is tracked or resetting colors. Paused because this will change
        // colors that could be queried for.
        dispatch_queue_t queue = _queue;
        __weak __typeof(self) weakSelf = self;
        [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            [delegate screenDidReset];  // This could change the profile
            dispatch_async(queue, ^{
                [weakSelf finishResetting];
                [unpauser unpause];
            });
        } name:@"continue resetting"];
    } else {
        [self finishResetting];
    }
}

- (void)finishResetting {
    [self invalidateCommandStartCoordWithoutSideEffects];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetTabStatus:[VT100TabStatusUpdate clear]];
        [delegate screenSetCursorVisible:YES];
    } name:@"finish resetting"];
    [self.currentGrid markCharDirty:YES at:self.currentGrid.cursor updateTimestamp:NO];
}

- (void)resetScrollbackOverflow {
    DLog(@"begin %@", @(self.scrollbackOverflow));
    self.scrollbackOverflow = 0;
}

- (void)clearBufferWithoutTriggersSavingPrompt:(BOOL)savePrompt {
    [self performBlockWithoutTriggers:^{
        [self clearBufferSavingPrompt:savePrompt];
    }];
}

// Calling -screenUpdateDisplay: while joined erases the dirty bits which breaks syncing grid
// content back to the main thread.
- (void)redrawSoon {
    if (VT100ScreenMutableState.performingJoinedBlock) {
        _screenNeedsUpdate = YES;
        return;
    }
    // Can't do this from a side-effect because it might detect a current job change and join.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        id<VT100ScreenDelegate> delegate = weakSelf.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        [delegate screenUpdateDisplay:NO];
    });
}


- (void)clearFromAbsoluteLineToEnd:(long long)unsafeAbsLine {
    [self performBlockWithoutTriggers:^{
        [self reallyClearFromAbsoluteLineToEnd:unsafeAbsLine];
    }];
}

- (void)clearGridFromLineToEnd:(int)line {
    if (line >= 0 && line < self.height) {
        const VT100GridCoord savedCursor = self.currentGrid.cursor;
        self.currentGrid.cursor = VT100GridCoordMake(0, line);
        [self removeSoftEOLBeforeCursor];
        const VT100GridRun run = VT100GridRunFromCoords(VT100GridCoordMake(0, line),
                                                        VT100GridCoordMake(self.width, self.height),
                                                        self.width);
        [self.currentGrid setCharsInRun:run toChar:0 externalAttributes:nil];
        [self clearTriggerLine];
        self.currentGrid.cursor = savedCursor;
    }
}

- (void)clearScrollbackBufferFromLine:(int)line {
    const int width = self.width;
    const int scrollbackLines = [self.linebuffer numberOfWrappedLinesWithWidth:width];
    if (scrollbackLines < line) {
        return;
    }
    [self.linebuffer removeLastWrappedLines:scrollbackLines - MAX(0, line)
                                      width:width];
}

- (void)setUseColumnScrollRegion:(BOOL)mode {
    self.currentGrid.useScrollRegionCols = mode;
    self.altGrid.useScrollRegionCols = mode;
    if (!mode) {
        self.currentGrid.scrollRegionCols = VT100GridRangeMake(0, self.currentGrid.size.width);
    }
}

- (void)setLeftMargin:(int)scrollLeft rightMargin:(int)scrollRight {
    if (self.currentGrid.useScrollRegionCols) {
        self.currentGrid.scrollRegionCols = VT100GridRangeMake(scrollLeft,
                                                               scrollRight - scrollLeft + 1);
        // set cursor to the home position
        [self cursorToX:1 Y:1];
    }
}

- (void)setCursorVisible:(BOOL)visible {
    DLog(@"VT100ScreenMutableState.setCursorVisible(%@)", visible ? @"true" : @"false");
    if (visible != self.cursorVisible) {
        [super setCursorVisible:visible];
        if (visible) {
            [self.temporaryDoubleBuffer reset];
        } else {
            [self.temporaryDoubleBuffer start];
        }
    }
    if (visible) {
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenSetCursorVisible:YES];
        } name:@"set cursor visible 1"];
    } else {
        // Wait to hide the cursor because it's pretty likely it'll be shown right away, such as
        // when editing in emacs. Doing this prevents flicker. See issue 10206.
        [self addDeferredSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenSetCursorVisible:NO];
        } name:@"set cursor visible 2"];
    }
}

#pragma mark - Alternate Screen

- (void)setAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect {
    void (^block)(VT100GridCoord, screen_char_t *, iTermExternalAttribute *, BOOL *) =
    ^(VT100GridCoord coord,
      screen_char_t *sct,
      iTermExternalAttribute *ea,
      BOOL *stop) {
        switch (sgrAttribute) {
            case 0:
                sct->bold = NO;
                sct->blink = NO;
                sct->underline = NO;
                if (sct->inverse) {
                    ScreenCharInvert(sct);
                }
                break;

            case 1:
                sct->bold = YES;
                break;
            case 4:
                sct->underline = YES;
                break;
            case 5:
                sct->blink = YES;
                break;
            case 7:
                if (!sct->inverse) {
                    ScreenCharInvert(sct);
                }
                break;

            case 22:
                sct->bold = NO;
                break;
            case 24:
                sct->underline = NO;
                break;
            case 25:
                sct->blink = NO;
                break;
            case 27:
                if (sct->inverse) {
                    ScreenCharInvert(sct);
                }
                break;
        }
    };
    if (self.terminal.decsaceRectangleMode) {
        [self.currentGrid mutateCellsInRect:rect
                                      block:^(VT100GridCoord coord,
                                              screen_char_t *sct,
                                              iTermExternalAttribute **eaOut,
                                              BOOL *stop) {
            block(coord, sct, *eaOut, stop);
        }];
    } else {
        [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(rect.origin.x,
                                                                          rect.origin.y,
                                                                          rect.origin.x + rect.size.width,
                                                                          rect.origin.y + rect.size.height - 1)
                                          dwcFree:YES
                                            block:^(screen_char_t *sct,
                                                    iTermExternalAttribute **eaOut,
                                                    VT100GridCoord coord,
                                                    BOOL *stop) {
            block(coord, sct, *eaOut, stop);
        }];
    }
}

- (void)toggleAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect {
    void (^block)(VT100GridCoord, screen_char_t *, iTermExternalAttribute *, BOOL *) =
    ^(VT100GridCoord coord,
      screen_char_t *sct,
      iTermExternalAttribute *ea,
      BOOL *stop) {
        switch (sgrAttribute) {
            case 1:
                sct->bold = !sct->bold;
                break;
            case 4:
                sct->underline = !sct->underline;
                break;
            case 5:
                sct->blink = !sct->blink;
                break;
            case 7:
                ScreenCharInvert(sct);
                break;
        }
    };
    if (self.terminal.decsaceRectangleMode) {
        [self.currentGrid mutateCellsInRect:rect
                                      block:^(VT100GridCoord coord,
                                              screen_char_t *sct,
                                              iTermExternalAttribute **eaOut,
                                              BOOL *stop) {
            block(coord, sct, *eaOut, stop);
        }];
    } else {
        [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(rect.origin.x,
                                                                          rect.origin.y,
                                                                          rect.origin.x + rect.size.width,
                                                                          rect.origin.y + rect.size.height - 1)
                                          dwcFree:YES
                                            block:^(screen_char_t *sct,
                                                    iTermExternalAttribute **eaOut,
                                                    VT100GridCoord coord,
                                                    BOOL *stop) {
            block(coord, sct, *eaOut, stop);
        }];
    }
}

- (void)copyFrom:(VT100GridRect)source to:(VT100GridCoord)dest {
    id<VT100GridReading> copy = [self.currentGrid copy];
    const VT100GridSize size = self.currentGrid.size;
    [copy enumerateCellsInRect:source
                         block:^(VT100GridCoord sourceCoord,
                                 screen_char_t sct,
                                 iTermExternalAttribute *ea,
                                 BOOL *stop) {
        const VT100GridCoord destCoord = VT100GridCoordMake(sourceCoord.x - source.origin.x + dest.x,
                                                            sourceCoord.y - source.origin.y + dest.y);
        if (destCoord.x < 0 || destCoord.x >= size.width || destCoord.y < 0 || destCoord.y >= size.height) {
            return;
        }
        [self.currentGrid setCharsFrom:destCoord
                                    to:destCoord
                                toChar:sct
                    externalAttributes:ea];
    }];
}

- (void)fillRectangle:(VT100GridRect)rect
                 with:(screen_char_t)c
   externalAttributes:(iTermExternalAttribute *)ea {
    [self.currentGrid setCharsFrom:rect.origin
                                to:VT100GridRectMax(rect)
                            toChar:c
                externalAttributes:ea];
}

// Note: this does not erase attributes! It just sets the character to space.
- (void)selectiveEraseRectangle:(VT100GridRect)rect {
    const screen_char_t dc = self.currentGrid.defaultChar;
    [self.currentGrid mutateCellsInRect:rect
                                  block:^(VT100GridCoord coord,
                                          screen_char_t *sct,
                                          iTermExternalAttribute **eaOut,
                                          BOOL *stop) {
        if (self.protectedMode == VT100TerminalProtectedModeDEC && sct->guarded) {
            return;
        }
        VT100ScreenEraseCell(sct, eaOut, NO, &dc);
    }];
    [self clearTriggerLine];
}


#pragma mark - Tabs

// See issue 6592 for why `setBackgroundColors` exists. tl;dr ncurses makes weird assumptions.
- (void)appendTabAtCursor:(BOOL)setBackgroundColors {
    int rightMargin;
    if (self.currentGrid.useScrollRegionCols) {
        rightMargin = self.currentGrid.rightMargin;
        if (self.currentGrid.cursorX > rightMargin) {
            rightMargin = self.width - 1;
        }
    } else {
        rightMargin = self.width - 1;
    }

    if (self.terminal.moreFix && self.cursorX > self.width && self.terminal.wraparoundMode) {
        [self terminalLineFeed];
        [self carriageReturn];
    }

    int nextTabStop = MIN(rightMargin, [self tabStopAfterColumn:self.currentGrid.cursorX]);
    if (nextTabStop <= self.currentGrid.cursorX) {
        // This happens when the cursor can't advance any farther.
        if ([iTermAdvancedSettingsModel tabsWrapAround]) {
            nextTabStop = [self tabStopAfterColumn:self.currentGrid.leftMargin];
            [self softWrapCursorToNextLineScrollingIfNeeded];
        } else {
            return;
        }
    }
    const int y = self.currentGrid.cursorY;
    screen_char_t *aLine = [self.currentGrid dwcFreeScreenCharsAtLineNumber:y];
    BOOL allNulls = YES;
    for (int i = self.currentGrid.cursorX; i < nextTabStop; i++) {
        if (aLine[i].code) {
            allNulls = NO;
            break;
        }
    }
    if (allNulls) {
        screen_char_t filler;
        InitializeScreenChar(&filler, [self.terminal foregroundColorCode], [self.terminal backgroundColorCode]);
        ScreenCharSetTAB_FILLER(&filler);
        const int startX = self.currentGrid.cursorX;
        const int limit = nextTabStop - 1;
        iTermExternalAttribute *ea = [self.terminal externalAttributes];
        [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(startX, y, limit + 1, y)
                                          dwcFree:YES
                                            block:^(screen_char_t *c,
                                                    iTermExternalAttribute **eaOut,
                                                    VT100GridCoord coord,
                                                    BOOL *stop) {
            if (coord.x < limit) {
                if (setBackgroundColors) {
                    *c = filler;
                    *eaOut = ea;
                } else {
                    ScreenCharSetTAB_FILLER(c);
                }
            } else {
                if (setBackgroundColors) {
                    screen_char_t tab = filler;
                    tab.code = '\t';
                    *c = tab;
                    *eaOut = ea;
                } else {
                    c->image = NO;
                    c->virtualPlaceholder = NO;
                    c->complexChar = NO;
                    c->code = '\t';
                }
            }
        }];
        const int cursorX = self.currentGrid.cursorX;
        screen_char_t continuation = aLine[cursorX];
        continuation.code = EOL_SOFT;
        ScreenCharArray *sca = [[ScreenCharArray alloc] initWithCopyOfLine:aLine + cursorX
                                                                    length:nextTabStop - startX continuation:continuation];
        const long long lineBufferGeneration = self.linebuffer.generation;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenAppendScreenCharArray:sca
                                         metadata:iTermImmutableMetadataDefault()
                             lineBufferGeneration:lineBufferGeneration];
        } name:@"append tab"];
    }
    self.currentGrid.cursorX = nextTabStop;
}

- (void)convertHardNewlineToSoftOnGridLine:(int)line {
    screen_char_t *aLine = [self.currentGrid screenCharsAtLineNumber:line];
    if (aLine[self.currentGrid.size.width].code == EOL_HARD) {
        // Go through setContinuationMarkOnLine:to: (rather than a raw write) so the
        // line is dirtied and the content generation bumped, keeping the EOL change
        // in saved state without relying on the caller to move the cursor.
        [self.currentGrid setContinuationMarkOnLine:line to:EOL_SOFT];
    }
}

- (void)softWrapCursorToNextLineScrollingIfNeeded {
    if (self.currentGrid.rightMargin + 1 == self.currentGrid.size.width) {
        [self convertHardNewlineToSoftOnGridLine:self.currentGrid.cursorY];
    }
    if (self.currentGrid.cursorY == self.currentGrid.bottomMargin) {
        [self incrementOverflowBy:[self.currentGrid scrollUpIntoLineBuffer:self.linebuffer
                                                       unlimitedScrollback:self.unlimitedScrollback
                                                   useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                                 softBreak:YES
                                                          sentToLineBuffer:nil]];
    }
    self.currentGrid.cursorX = self.currentGrid.leftMargin;
    self.currentGrid.cursorY++;
}

#pragma mark - Backspace

// Reverse wrap is allowed when the cursor is on the left margin or left edge, wraparoundMode is
// set, the cursor is not at the top margin/edge, and:
// 1. reverseWraparoundMode is set (xterm's rule), or
// 2. there's no left-right margin and the preceding line has EOL_SOFT (Terminal.app's rule)
- (BOOL)shouldReverseWrap {
    if (!self.terminal.wraparoundMode) {
        return NO;
    }

    // Cursor must be at left margin/edge.
    const int leftMargin = self.currentGrid.leftMargin;
    const int cursorX = self.currentGrid.cursorX;
    if (cursorX != leftMargin && cursorX != 0) {
        return NO;
    }

    // Cursor must not be at top margin/edge.
    const int topMargin = self.currentGrid.topMargin;
    const int cursorY = self.currentGrid.cursorY;
    if (cursorY == topMargin || cursorY == 0) {
        return NO;
    }

    // If reverseWraparoundMode is reset, then allow only if there's a soft newline on previous line
    if (!self.terminal.reverseWraparoundMode) {
        if (self.currentGrid.useScrollRegionCols) {
            return NO;
        }

        const screen_char_t *line = [self.currentGrid screenCharsAtLineNumber:cursorY - 1];
        const unichar c = line[self.width].code;
        return (c == EOL_SOFT || c == EOL_DWC);
    }

    return YES;
}

- (void)backspace {
    const int leftMargin = self.currentGrid.leftMargin;
    const int rightMargin = self.currentGrid.rightMargin;
    const int cursorX = self.currentGrid.cursorX;
    const int cursorY = self.currentGrid.cursorY;

    if (cursorX >= self.width && self.terminal.reverseWraparoundMode && self.terminal.wraparoundMode) {
        // Reverse-wrap when past the screen edge is a special case.
        self.currentGrid.cursor = VT100GridCoordMake(rightMargin, cursorY);
    } else if ([self shouldReverseWrap]) {
        self.currentGrid.cursor = VT100GridCoordMake(rightMargin, cursorY - 1);
    } else if (cursorX > leftMargin ||  // Cursor can move back without hitting the left margin: normal case
               (cursorX < leftMargin && cursorX > 0)) {  // Cursor left of left margin, right of left edge.
        if (cursorX >= self.currentGrid.size.width) {
            // Cursor right of right edge, move back twice.
            self.currentGrid.cursorX = cursorX - 2;
        } else {
            // Normal case.
            self.currentGrid.cursorX = cursorX - 1;
        }
    }
    // It is OK to land on the right half of a double-width character (issue 3475).
}

#pragma mark - Interval Tree

- (iTermEventuallyConsistentIntervalTree *)mutableIntervalTree {
    return [iTermEventuallyConsistentIntervalTree castFrom:self.intervalTree];
}

- (iTermEventuallyConsistentIntervalTree *)mutableSavedIntervalTree {
    return [iTermEventuallyConsistentIntervalTree castFrom:self.savedIntervalTree];
}

- (iTermColorMap *)mutableColorMap {
    return (iTermColorMap *)[super colorMap];
}

- (iTermBlockMark *)mutableBlockMarkWithID:(NSString *)blockID {
    return (iTermBlockMark *)[super blockMarkWithID:blockID];
}

#pragma mark - Shell Integration

- (NSDictionary *)promptStateDictionary {
    return _promptStateMachine.dictionaryValue;
}

- (void)inputWasWrittenToTask {
    [self closeVerifiedOSC7Window];
}

- (BOOL)verifiedOSC7WindowIsOpen {
    return atomic_load(&_verifiedOSC7WindowOpen);
}

- (void)closeVerifiedOSC7Window {
    atomic_store(&_verifiedOSC7WindowOpen, false);
}

- (int)lengthOfStringInCells:(NSString *)string {
    screen_char_t *buf = iTermCalloc(string.length * 3, sizeof(screen_char_t));
    int len = string.length;
    BOOL dwc = NO;
    StringToScreenChars(string,
                        buf,
                        (screen_char_t){0},
                        (screen_char_t){0},
                        &len,
                        self.config.treatAmbiguousCharsAsDoubleWidth,
                        NULL,
                        &dwc,
                        self.config.normalization,
                        self.config.unicodeVersion,
                        self.terminal.softAlternateScreenMode,
                        NULL);
    free(buf);
    return len;
}

- (void)setFakePromptDetectedAbsLine:(long long)fakePromptDetectedAbsLine {
    DLog(@"fakePromptDetectedAbsLine <- %@\n%@", @(fakePromptDetectedAbsLine), [NSThread callStackSymbols]);
    [super setFakePromptDetectedAbsLine:fakePromptDetectedAbsLine];
}

- (void)pauseAtNextPrompt:(void (^)(void))paused {
    _nextPromptBlock = [paused copy];
}

#pragma mark - Portholes

- (VT100GridAbsCoordRange)replaceRange:(VT100GridAbsCoordRange)absRange
                             withLines:(NSArray<ScreenCharArray *> *)replacementLines
            removedIntervalTreeObjects:(out NSArray<iTermSavedIntervalTreeObject *> **)removedIntervalTreeObjects
                          removedLines:(out NSArray<ScreenCharArray *> **)removedLines
                          markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                reason:(iTermLinesShiftedReason)reason
                       deferredPostOut:(out void (^ _Nullable __strong * _Nullable)(void))deferredPostOut {
    __block VT100GridAbsCoordRange result;
    __block NSArray<iTermSavedIntervalTreeObject *> *removedMarks = nil;
    __block NSArray<ScreenCharArray *> *removedSCAs = nil;
    __block void (^localPost)(void) = nil;
    [self performBlockWithoutTriggers:^{
        result = [self reallyReplaceRange:absRange
                                withLines:replacementLines
               removedIntervalTreeObjects:&removedMarks
                             removedLines:&removedSCAs
                             markProvider:markProvider
                                   reason:reason
                          deferredPostOut:&localPost];
    }];
    if (removedIntervalTreeObjects) {
        *removedIntervalTreeObjects = removedMarks;
    }
    if (removedLines) {
        *removedLines = removedSCAs;
    }
    if (deferredPostOut) {
        // Hand the deferred post to the caller; they invoke it after
        // assigning createdFoldMark / createdMark.
        *deferredPostOut = localPost;
    } else if (localPost) {
        // No caller-side mark to defer for: fire immediately.
        localPost();
    }
    return result;
}

- (VT100GridAbsCoordRange)reallyReplaceRange:(VT100GridAbsCoordRange)absRange
                                   withLines:(NSArray<ScreenCharArray *> *)replacementLines
                  removedIntervalTreeObjects:(out NSArray<iTermSavedIntervalTreeObject *> **)removedIntervalTreeObjects
                                removedLines:(out NSArray<ScreenCharArray *> **)removedLines
                                markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                      reason:(iTermLinesShiftedReason)reason
                             deferredPostOut:(out void (^ _Nullable __strong * _Nullable)(void))deferredPostOut {
    DLog(@"reallyReplaceRange:%@ withLines:%@", VT100GridAbsCoordRangeDescription(absRange), replacementLines);

    const long long overflow = self.cumulativeScrollbackOverflow;
    const long long numLinesBeforeFolding = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width] + self.height + overflow;
    DLog(@"Buffer size is %@", @(numLinesBeforeFolding));
    if (numLinesBeforeFolding <= 0 || numLinesBeforeFolding <= absRange.start.y) {
        DLog(@"Range not in buffer");
        return VT100GridAbsCoordRangeMake(-1, -1, -1, -1);
    }
    if (absRange.end.y >= numLinesBeforeFolding) {
        DLog(@"Retry with adjusted range");
        VT100GridAbsCoordRange fixed = absRange;
        fixed.end.y = numLinesBeforeFolding - 1;
        return [self reallyReplaceRange:fixed
                              withLines:replacementLines
             removedIntervalTreeObjects:removedIntervalTreeObjects
                           removedLines:removedLines
                           markProvider:markProvider
                                 reason:reason
                        deferredPostOut:deferredPostOut];
    }

    DLog(@"Before replacing range:");
    DLog(@"%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);

    VT100GridCoordRange range = VT100GridCoordRangeFromAbsCoordRange(absRange, self.cumulativeScrollbackOverflow);
    if (range.start.y < 0) {
        // Already scrolled into the dustbin.
        return VT100GridAbsCoordRangeMake(-1, -1, -1, -1);
    }

    // Saved removed lines. We'll need this later to puplate removedIntervalTreeObjects.
    NSMutableArray<ScreenCharArray *> *removedSCAs = [NSMutableArray array];
    for (int i = range.start.y; i <= range.end.y && i < numLinesBeforeFolding; i++) {
        [removedSCAs addObject:[[self screenCharArrayForLine:i] clone]];
    }
    if (removedLines) {
        *removedLines = removedSCAs;
    }

    // Temporarily remove the command mark at the first line, if any, so we can re-add it later.
    VT100ScreenMark *commandMark = [VT100ScreenMark castFrom:self.mutableMarkCache[absRange.start.y]];
    Interval *commandMarkInterval = [commandMark.entry.interval copy];
    if (commandMark) {
        DLog(@"Temporarily remove command mark %@ at %@", commandMark, VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:commandMarkInterval]));
        DLog(@"Before removing command mark:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
        [self.mutableIntervalTree removeObject:commandMark];
        DLog(@"After removing command mark:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    }

    // Remove interval tree objects that were entirely within the replaced range.
    NSArray<id<IntervalTreeObject>> *objectsToRemove = [self.mutableIntervalTree objectsContainedInInterval:[self intervalForGridAbsCoordRange:absRange]];
    if (removedIntervalTreeObjects) {
        *removedIntervalTreeObjects = [iTermSavedIntervalTreeObject fromObjects:objectsToRemove
                                                                      startLine:absRange.start.y
                                                               screenCharArrays:removedSCAs
                                                                          width:self.width];
    }
    // A porthole inside a fold keeps its mark alive (it is retained by the
    // fold's savedITOs and restored on unfold), so -prunePortholes can never
    // free its view via the registry. The bulkRemoveObjects: below also skips
    // the per-object removal hook, so nothing would otherwise tell the view to
    // go away. Hide the porthole views here; -replaceMark:withLines:savedITOs:
    // fires the matching unhide on unfold. Scoped to folds so porthole add /
    // resize (which also pass through here) are unaffected.
    if (reason == iTermLinesShiftedReasonFold) {
        for (id<IntervalTreeObject> obj in objectsToRemove) {
            if (iTermIntervalTreeObjectTypeForObject(obj) != iTermIntervalTreeObjectTypePorthole) {
                continue;
            }
            id<IntervalTreeImmutableObject> doppelganger = obj.doppelganger;
            const long long line = [self absCoordRangeForInterval:obj.entry.interval].start.y;
            [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> _Nonnull observer) {
                [observer intervalTreeDidHideObject:doppelganger
                                             ofType:iTermIntervalTreeObjectTypePorthole
                                             onLine:line];
            } name:@"fold: hide porthole"];
        }
    }
    [self.mutableIntervalTree bulkRemoveObjects:objectsToRemove];

    [self clearTriggerLine];

    const VT100GridSize gridSize = self.currentGrid.size;
    const int originalNumLines = self.numberOfScrollbackLines + gridSize.height;

    // If cursor is inside the range, move it below.
    VT100GridCoord cursorCoord = self.currentGrid.cursor;
    const BOOL cursorOnLastLine = (cursorCoord.y == gridSize.height + 1);
    const int numberOfScrollbackLines = self.numberOfScrollbackLines;
    cursorCoord.y += numberOfScrollbackLines;
    const BOOL rangeIncludesCursor = VT100GridCoordRangeContainsCoord(range, cursorCoord);
    if (rangeIncludesCursor && !cursorOnLastLine) {
        cursorCoord.y = range.end.y + 1;
        self.currentGrid.cursorY = cursorCoord.y - numberOfScrollbackLines;
    }

    const int savedMaxLines = self.linebuffer.maxLines;
    [self.linebuffer setMaxLines:-1];

    // 0 |
    // 1 | linebuffer
    // 2 |               X replacement range
    // 3 )               X
    // 4 ) grid
    // 5 )

    LineBuffer *scratch = [[LineBuffer alloc] init];
    for (ScreenCharArray *sca in replacementLines) {
        [scratch appendScreenCharArray:sca width:gridSize.width];
    }
    const int numLines = [scratch numLinesWithWidth:gridSize.width];

    int deltaLines = numLines - (range.end.y - range.start.y + 1);
    const int numberOfLinesUsed = [self.currentGrid numberOfLinesUsed];
    const int numberOfEmptyLines = gridSize.height - numberOfLinesUsed;
    // Elide empty lines to avoid shifting the grid up into the line buffer unnecessarily.
    [self.currentGrid appendLines:gridSize.height - MIN(numberOfEmptyLines, MAX(0, deltaLines))
                     toLineBuffer:self.linebuffer];
    self.linebuffer.partial = NO;

    // 0 |
    // 1 |
    // 2 |               X replacement range
    // 3 | linebuffer    X
    // 4 |
    // 5 |

    LineBuffer *temp = [self.linebuffer copy];
    const int numLinesAfterReplacementRange = [temp numLinesWithWidth:gridSize.width] - range.end.y - (range.end.x == 0 ? 0 : 1);
    [temp setMaxLines:MAX(0, numLinesAfterReplacementRange)];
    [temp dropExcessLinesWithWidth:gridSize.width];

    // 4 | temp
    // 5 |

    [self clearScrollbackBufferFromLine:range.start.y];

    // 0 |
    // 1 | linebuffer

    // Make sure it ends in a hard newline.
    [self.linebuffer setPartial:NO];

    // Add replacement lines.
    VT100GridCoordRange replacementRange = VT100GridCoordRangeMake(0,
                                                                   range.start.y,
                                                                   gridSize.width - 1,
                                                                   range.start.y + numLines - 1);
    const VT100GridAbsCoordRange resultingRange =
    VT100GridAbsCoordRangeFromCoordRange(replacementRange, self.totalScrollbackOverflow);

    [self.linebuffer appendContentsOfLineBuffer:scratch width:gridSize.width includingCursor:NO];

    // 0 |
    // 1 | linebuffer
    // 2 |             (empty)
    // 3 |             (empty)

    [self.linebuffer appendContentsOfLineBuffer:temp width:gridSize.width includingCursor:YES];

    // 0 |
    // 1 | linebuffer
    // 2 |             (empty)
    // 3 |             (empty)
    // 4 |
    // 5 |

    // clearAllWithChar: because restoreScreenFromLineBuffer: sets metadata only on
    // the lines it restores, which can be fewer than the grid's height.
    [self.currentGrid clearAllWithChar:self.currentGrid.defaultChar];
    [self.currentGrid restoreScreenFromLineBuffer:self.linebuffer
                                  withDefaultChar:self.currentGrid.defaultChar
                                maxLinesToRestore:gridSize.height];
    [self.currentGrid setAllDirty:YES];
    // 0 |
    // 1 | linebuffer
    // 2 |             (empty)
    // 3 )             (empty)
    // 4 ) grid
    // 5 )

    if (rangeIncludesCursor && cursorOnLastLine) {
        self.currentGrid.cursorY = gridSize.height - 1;
        [self appendLineFeed];
    }

    // Shift interval tree objects under range.start.y down this much.
    // The ends of all intervals under the start move up. For those intervals that begin after
    // range.end, also move the start of the interval up.
    const VT100GridCoordRange rangeFromPortholeToEnd =
    VT100GridCoordRangeMake(replacementRange.start.x,
                            replacementRange.start.y,
                            gridSize.width,
                            originalNumLines);

    DLog(@"Before shifting itos:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    [self shiftIntervalTreeObjectsInRange:rangeFromPortholeToEnd
                            startingAfter:range.end.y
                              downByLines:deltaLines];
    DLog(@"After shifting itos:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);

    if (commandMark && commandMarkInterval) {
        DLog(@"Add command mark %@ back at %@", commandMark, VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:commandMarkInterval]));
        [self.mutableIntervalTree addObject:commandMark withInterval:commandMarkInterval];
    }

    // Adjust internal screen state below the replaced range. Mark fields
    // (commandRange, promptRange, outputStart) now back onto
    // ResilientCoordinate storage and self-update via the linesShifted
    // notification posted further down; no bespoke per-mark shift needed.
    const long long originalLength = absRange.end.y - absRange.start.y + 1;
    const long long newLength = replacementLines.count;
    const long long delta = newLength - originalLength;

    // Also adjust absolute coordinate state that tracks the current command/prompt.
    // These are separate from the command ranges stored in marks.
    if (self.commandStartCoord.x >= 0 && self.commandStartCoord.y > absRange.start.y) {
        VT100GridAbsCoord newCoord = self.commandStartCoord;
        newCoord.y += delta;
        self.commandStartCoord = newCoord;
    }
    if (self.currentPromptRange.start.x >= 0 && self.currentPromptRange.start.y > absRange.start.y) {
        VT100GridAbsCoordRange newRange = self.currentPromptRange;
        newRange.start.y += delta;
        newRange.end.y += delta;
        self.currentPromptRange = newRange;
    }
    if (self.startOfRunningCommandOutput.x >= 0 && self.startOfRunningCommandOutput.y > absRange.start.y) {
        VT100GridAbsCoord newCoord = self.startOfRunningCommandOutput;
        newCoord.y += delta;
        self.startOfRunningCommandOutput = newCoord;
    }
    if (self.lastCommandOutputRange.start.x >= 0 && self.lastCommandOutputRange.start.y > absRange.start.y) {
        VT100GridAbsCoordRange newRange = self.lastCommandOutputRange;
        newRange.start.y += delta;
        newRange.end.y += delta;
        self.lastCommandOutputRange = newRange;
    }
    if (self.lastPromptLine > absRange.start.y) {
        self.lastPromptLine += delta;
    }

    [self reloadMarkCache];

    [self.linebuffer setMaxLines:savedMaxLines];
    if (!self.config.unlimitedScrollback) {
        [self incrementOverflowBy:[self.linebuffer dropExcessLinesWithWidth:gridSize.width]];
    }

    DLog(@"After replacing a range with lines:");
    DLog(@"Removed %@", objectsToRemove);
    DLog(@"%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    [self.linebuffer sanityCheck];

    if (delta != 0) {
        const long long absLine = absRange.start.y;
        const NSRange replacedRange = NSMakeRange((NSUInteger)absRange.start.y,
                                                   (NSUInteger)(absRange.end.y - absRange.start.y + 1));

        // Block that converts a coord relative to the replaced range from old layout to new layout.
        // Capture everything by value to avoid retaining self or the mark.
        const int currentWidth = self.width;
        __block LineBuffer *removedContent = nil;
        __block id<iTermWidthSavingMark> cachedMark = nil;
        __block int cachedOriginalWidth = 0;
        __block BOOL cachedMarkResolved = NO;
        VT100GridCoord (^converter)(VT100GridCoord) = ^VT100GridCoord(VT100GridCoord relativeCoord) {
            // Resolve the mark once and cache for subsequent calls.
            if (!cachedMarkResolved) {
                cachedMarkResolved = YES;
                cachedMark = markProvider();
                if (cachedMark) {
                    cachedOriginalWidth = cachedMark.savedWidth;
                }
            }
            if (!cachedMark) {
                return relativeCoord;
            }
            const int originalWidth = cachedOriginalWidth;
            assert(originalWidth > 0);
            const int newWidth = currentWidth;
            if (newWidth == originalWidth) {
                return relativeCoord;
            }
            // Build the LineBuffer lazily on first use and reuse for subsequent calls.
            if (!removedContent) {
                removedContent = [[LineBuffer alloc] init];
                NSArray<ScreenCharArray *> *savedLines = cachedMark.savedLines ?: @[];
                for (ScreenCharArray *sca in savedLines) {
                    [removedContent appendScreenCharArray:sca width:currentWidth];
                }
            }
            LineBufferPosition *pos = [removedContent positionForCoordinate:relativeCoord
                                                                      width:originalWidth
                                                                     offset:0];
            if (!pos) {
                return VT100GridCoordInvalid;
            }
            BOOL ok = NO;
            VT100GridCoord result = [removedContent coordinateForPosition:pos
                                                                    width:newWidth
                                                             extendsRight:NO
                                                                       ok:&ok];
            if (!ok) {
                return VT100GridCoordInvalid;
            }
            return result;
        };

        // Mutation-thread linesShifted post. markProvider() can return
        // nil at THIS point for fold and porthole-add because the caller
        // assigns createdFoldMark / createdMark AFTER replaceRange
        // returns. Defer the post into a block; the caller invokes it
        // once the mark is in place. (For callers that don't supply a
        // deferredPostOut, post immediately — preserves the existing
        // behavior for porthole-resized and other markProvider:nil
        // paths.)
        __weak __typeof(self) weakSelf = self;
        const long long capturedAbsLine = absLine;
        const int32_t capturedDelta = delta;
        const iTermLinesShiftedReason capturedReason = reason;
        const NSRange capturedReplacedRange = replacedRange;
        VT100GridCoord (^capturedConverter)(VT100GridCoord) = [converter copy];
        void (^postBlock)(void) = ^{
            __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            id<iTermWidthSavingMark> mark = markProvider ? markProvider() : nil;
            NSMutableDictionary *userInfo = [@{
                iTermLinesShiftedNotification.absLineKey: @(capturedAbsLine),
                iTermLinesShiftedNotification.deltaKey: @(capturedDelta),
                iTermLinesShiftedNotification.reasonKey: @(capturedReason),
                iTermLinesShiftedNotification.replacedRangeKey: [NSValue valueWithRange:capturedReplacedRange],
                iTermLinesShiftedNotification.converterKey: capturedConverter
            } mutableCopy];
            if (mark) {
                userInfo[iTermLinesShiftedNotification.markKey] = mark;
            }
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermRCNotificationNames.linesShifted
                                                                object:strongSelf.uniqueIdentifier
                                                              userInfo:userInfo];
        };
        if (deferredPostOut) {
            *deferredPostOut = [postBlock copy];
        } else {
            postBlock();
        }

        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            // markProvider() returns the PROGENITOR. Flip to the doppelganger
            // for the main-thread side: PTYSession.m's screenDidShiftLinesAtAbsLine:
            // re-posts the notification on the main thread, and main-pool RCs
            // must store the doppelganger fold/porthole mark (not the
            // progenitor, which lives in the mutation tree).
            id<iTermWidthSavingMark> progenitor = markProvider ? markProvider() : nil;
            id<iTermWidthSavingMark> markForMainPool = (id<iTermWidthSavingMark>)progenitor.doppelganger;
            [delegate screenDidShiftLinesAtAbsLine:absLine
                                                by:delta
                                              mark:markForMainPool
                                            reason:reason
                                     replacedRange:replacedRange
                                         converter:converter];
        } name:@"lines shifted"];
    }

    return resultingRange;
}

// If an object starts on or before the line `startingAfter` then its start stays put but its end
// moves (the end always moves). This is useful when inserting lines into the middle of an interval.
// If you just want to shift everything in inputRange down, use a startingAfter of -1.
- (void)shiftIntervalTreeObjectsInRange:(VT100GridCoordRange)inputRange
                          startingAfter:(int)startingAfter
                            downByLines:(int)deltaLines {
    DLog(@"shiftIntervalTreeObjectsInRange:%@ startingAfter:%@ downByLines:%@",
         VT100GridCoordRangeDescription(inputRange), @(startingAfter), @(deltaLines));
    // This is the common chokepoint for relocating interval-tree objects by a line delta (porthole
    // add/resize via reallyReplaceRange:, the composer reflow in ensureContentEndsAt:/clearForComposer,
    // and fold create/unfold). Any of these can move a fold's absolute coordinate, so invalidate the
    // bottommost-fold cache here. Idempotent with the create/unfold callers that also set it (needed
    // for their zero-delta case, which doesn't reach this method).
    _foldCacheDirty = YES;
    Interval *intervalToMove =
    [self intervalForGridCoordRange:inputRange];

    NSArray<id<IntervalTreeImmutableObject>> *objects =
    [self.intervalTree objectsInInterval:intervalToMove];

    [self.mutableIntervalTree bulkMoveObjects:objects
                                        block:^Interval*(id<IntervalTreeObject> object) {
        VT100GridCoordRange itoRange = [self coordRangeForInterval:object.entry.interval];
        DLog(@"Moving %@. Original range: %@", object, VT100GridCoordRangeDescription(itoRange));
        if (itoRange.start.y > startingAfter) {
            itoRange.start.y += deltaLines;
        }
        itoRange.end.y += deltaLines;
        // Clamp to valid coordinates to prevent negative interval limits.
        if (itoRange.end.y < 0) {
            itoRange.end.y = 0;
            itoRange.end.x = 0;
        }
        if (itoRange.start.y < 0) {
            itoRange.start.y = 0;
            itoRange.start.x = 0;
        }
        DLog(@"        Destination range: %@", VT100GridCoordRangeDescription(itoRange));
        return [self intervalForGridCoordRange:itoRange];
    }];
    NSArray<id<IntervalTreeImmutableObject>> *doppelgangers = [objects mapWithBlock:^id _Nullable(id<IntervalTreeImmutableObject>  _Nonnull anObject) {
        return anObject.doppelganger;
    }];
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
        [observer intervalTreeDidMoveObjects:doppelgangers];
    } name:@"shift itos down"];
    [self reloadMarkCache];
}

#pragma mark - Triggers

- (void)evaluateTriggers:(void (^ NS_NOESCAPE)(PTYTriggerEvaluator *triggerEvaluator))block {
    block(_triggerEvaluator);
    if (_tokenExecutor.isExecutingToken) {
        return;
    }
    [self executePostTriggerActions];
}

- (void)executePostTriggerActions {
    if (_postTriggerActions.count == 0) {
        return;
    }
    NSArray<void (^)(void)> *actions = [_postTriggerActions copy];
    [_postTriggerActions removeAllObjects];
    for (void (^block)(void) in actions) {
        block();
    }
}

- (void)performPeriodicTriggerCheck {
    DLog(@"begin");
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        DLog(@"Perform periodic trigger check");
        [triggerEvaluator checkPartialLineTriggers];
        [triggerEvaluator checkIdempotentTriggersIfAllowed];
    }];
}

- (void)clearTriggerLine {
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        [triggerEvaluator clearTriggerLine];
    }];
}

- (void)appendStringToTriggerLine:(NSString *)string {
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        [triggerEvaluator appendStringToTriggerLine:string];
    }];
}

- (BOOL)shouldEvaluateTriggers {
    return (_triggerEvaluator.haveTriggersOrExpectations ||
            self.config.loggingEnabled ||
            _postTriggerActions.count != 0);
}

- (NSArray<iTermHistogram *> *)triggerStats {
    return [_triggerEvaluator.triggers mapWithBlock:^id _Nullable(Trigger *trigger) {
        return [trigger.performanceHistogram clone];
    }];
}

- (BOOL)appendAsciiDataToTriggerLine:(AsciiData *)asciiData {
    if (![self shouldEvaluateTriggers]) {
        DLog(@"appendAsciiDataToTriggerLine: No expectations or triggers so bail");
        return YES;
    }
    __block BOOL result = NO;
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        result = [self reallyAppendAsciiDataToTriggerLine:asciiData
                                         triggerEvaluator:(PTYTriggerEvaluator *)triggerEvaluator];
    }];
    return result;
}

- (BOOL)reallyAppendAsciiDataToTriggerLine:(AsciiData *)asciiData
                          triggerEvaluator:(PTYTriggerEvaluator *)triggerEvaluator {
    if (!_triggerEvaluator.haveTriggersOrExpectations && !self.config.loggingEnabled) {
        // Avoid making the string, which could be slow.
        DLog(@"reallyAppendAsciiDataToTriggerLine returning early because there are no expectations");
        return YES;
    }
    NSString *string = [_triggerEvaluator appendAsciiDataToCurrentLine:asciiData];
    if (!string) {
        return NO;
    }
    if (self.config.loggingEnabled) {
        const screen_char_t foregroundColorCode = self.terminal.foregroundColorCode;
        const screen_char_t backgroundColorCode = self.terminal.backgroundColorCode;
        const BOOL atPrompt = _promptStateMachine.isAtPrompt;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenDidAppendStringToCurrentLine:string
                                             isPlainText:YES
                                              foreground:foregroundColorCode
                                              background:backgroundColorCode
                                                atPrompt:atPrompt];
        } name:@"really append ascii data to trigger line"];
    }
    return YES;
}

- (void)forceCheckTriggers {
    DLog(@"begin");
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        [triggerEvaluator forceCheck];
    }];
}

#pragma mark - Cross-Thread Sync

- (void)willSynchronize {
    assert(VT100ScreenMutableState.performingJoinedBlock);

    if (self.currentGrid.isAnyCharDirty) {
        [_triggerEvaluator invalidateIdempotentTriggers];
    }
}

- (void)populateRTLStateIfNeeded {
    if ([self shouldPopulateRTLState]) {
        [self populateRTLState];
    }
}

- (BOOL)shouldPopulateRTLState {
    if (self.terminal.softAlternateScreenMode && !iTermAdvancedSettingsModel.alternateScreenBidi) {
        return NO;
    }
    return self.linebuffer.lastRawLine.metadata.rtlFound || self.currentGrid.mayContainRTL;
}

// Set the RTL status for all cells in the primary grid. This may require modifying the last line
// of the line buffer as well since a proper bidi analysis can only be done on full paragraphs, not
// on line segments.
// It's up to the caller to avoid calling this in alternate screen mode if they prefer not to use
// bidi there.
- (void)populateRTLState {
    const int width = self.width;
    __block ScreenCharArray *prefix = nil;
    [self.linebuffer commitLastBlock];
    if ([self.linebuffer numberOfWrappedLinesAtPartialEndforWidth:width] > 0) {
        prefix = [self.linebuffer lastRawLine];
        [prefix makeSafe];
    }
    VT100Grid *grid = self.currentGrid;
    if (grid == self.altGrid && ![iTermAdvancedSettingsModel alternateScreenBidi]) {
        for (int i = 0; i < grid.size.height; i++) {
            [grid setBidiInfo:nil forLine:i];
        }
        return;
    }
    const BOOL updateDirtyLinesOnly = ![grid eraseBidiInfoInDirtyLines];
    [grid enumerateParagraphs:^(int line, NSArray<MutableScreenCharArray *> *scas) {
        if (updateDirtyLinesOnly && ![grid anyLineDirtyInRange:NSMakeRange(line, scas.count)]) {
            return;
        }
        if (![grid mayContainRTLInRange:NSMakeRange(line, scas.count)]) {
            for (int i = 0; i < scas.count; i++) {
                [grid setBidiInfo:nil forLine:line + i];
            }
            return;
        }
        DLog(@"Updating bidi in line %d, wrapped length %@", line, @(scas.count));
        if (line > 0) {
            prefix = nil;
        }
        if (prefix == nil && scas.count == 1) {
            // Fast path - we can modify the line in place.
            iTermBidiDisplayInfo *bidiInfo = [[iTermBidiDisplayInfo alloc] initWithScreenCharArray:scas[0]
                                                                                          paddedTo:width];
            DLog(@"Simple case for line %d. Set bidi info to %@", line, bidiInfo);
            [grid setBidiInfo:bidiInfo forLine:line];
            [iTermBidiDisplayInfo annotateWithBidiInfo:bidiInfo msca:scas[0]];
            return;
        }
        MutableScreenCharArray *joined = [self mutableScreenCharArrayWithPrefix:prefix lines:scas];
        iTermBidiDisplayInfo *bidiInfo = [[iTermBidiDisplayInfo alloc] initUnpaddedWithScreenCharArray:joined];
        [iTermBidiDisplayInfo annotateWithBidiInfo:bidiInfo msca:joined];
        const int prefixLength = prefix.length;
        int offset = prefixLength;
        for (int lineOffset = 0; lineOffset < scas.count; lineOffset++) {
            // These lines come from the grid and already have DWC_SKIP in the right place.
            const int lineLength = MIN(joined.length - offset, width);

            if (prefix) {
                if (lineOffset == 0) {
                    [self.linebuffer removeLastRawLine];
                    [self.linebuffer appendLine:joined.line
                                         length:prefix.length
                                        partial:YES
                                          width:width
                                       metadata:prefix.metadata
                                   continuation:prefix.continuation];
                    [self.linebuffer setBidiForLastRawLine:[bidiInfo subInfoInRange:NSMakeRange(0, prefix.length)]];
                } else {
                    prefix = nil;
                }
            }

            iTermBidiDisplayInfo *sub = [bidiInfo subInfoInRange:NSMakeRange(offset, lineLength)
                                                   paddedToWidth:width];
            DLog(@"Set bidi for line %d to %@", lineOffset + line, sub);
            [grid setBidiInfo:sub forLine:lineOffset + line];
            [grid setCharactersInLine:lineOffset + line
                                   to:joined.line + offset
                               length:lineLength];

            offset += lineLength;
        }
    }];
}

- (MutableScreenCharArray *)mutableScreenCharArrayWithPrefix:(ScreenCharArray *)prefix lines:(NSArray<ScreenCharArray *> *)scas {
    NSArray<ScreenCharArray *> *combined = prefix ? [@[prefix] arrayByAddingObjectsFromArray:scas] : scas;
    ScreenCharRope *rope = [[ScreenCharRope alloc] initWithScreenCharArrays:combined];
    MutableScreenCharArray *joined = [rope joined];
    return joined;
}

- (void)didSynchronize:(BOOL)resetOverflow {
    DLog(@"Did synchronize. Set drewSavedGrid=YES");
    if (resetOverflow) {
        self.temporaryDoubleBuffer.drewSavedGrid = YES;
        self.currentGrid.haveScrolled = NO;
    }
    self.primaryGrid.hasChanged = NO;
    self.altGrid.hasChanged = NO;
    // We don't want to run side effects while joined because that causes syncing to be skipped if
    // one of the side effects adds a joined block.
    _runSideEffectAfterTopJoinFinishes = YES;
    [self removeInaccessibleIntervalTreeObjects];
}

- (void)updateExpectFrom:(iTermExpect *)source {
    DLog(@"Update expect %@", source);
    _triggerEvaluator.expect = [source copy];
    DLog(@"Mutation thread expectations are now %@", _triggerEvaluator.expect);
}

- (void)performLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *mutableState))block {
    DLog(@"[side effects] begin performLightweightBlockWithJoinedThreads");
    DLog(@"%@", [NSThread callStackSymbols]);
    [iTermGCD assertMainQueueSafe];

    if (VT100ScreenMutableState.performingJoinedBlock) {
        // Reentrant call. Avoid deadlock by running it immediately.
        [self reallyPerformLightweightBlockWithJoinedThreads:block];
        return;
    }

    __weak __typeof(self) weakSelf = self;
    [self performSynchroDanceWithBlock:^{
        [weakSelf reallyPerformLightweightBlockWithJoinedThreads:block];
    }];
    if (_runSideEffectAfterTopJoinFinishes) {
        DLog(@"[side effects] Will execute side effects after performing lightweight block");
        [_tokenExecutor executeSideEffectsImmediatelySyncingFirst:NO];
        _runSideEffectAfterTopJoinFinishes = NO;
    }
}

// This is called on the main thread (externally) or while locked up (internally)
- (void)performBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100Terminal *terminal,
                                                            VT100ScreenMutableState *mutableState,
                                                            id<VT100ScreenDelegate> delegate))block {
    DLog(@"%@", [NSThread callStackSymbols]);
    [iTermGCD assertMainQueueSafe];

    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;

    if (iTermGCD.performingJoinedBlock) {
        // Reentrant call. Avoid deadlock by running it immediately.
        [self reallyPerformBlockWithJoinedThreads:block delegate:delegate topmost:NO];
    } else {
        assert([iTermGCD onMainQueue]);

        // Wait for the mutation thread to finish its current tasks+tokens, then run the block.
        __weak __typeof(self) weakSelf = self;
        [self performSynchroDanceWithBlock:^{
            __strong __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            [weakSelf reallyPerformBlockWithJoinedThreads:block
                                                 delegate:delegate
                                                  topmost:YES];
        }];
    }
}

- (void)performSynchroDanceWithBlock:(void (^)(void))block {
    assert(dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL) == dispatch_queue_get_label(dispatch_get_main_queue()));
    DLog(@"begin");
    [iTermGCD setMainQueueSafe:YES];

    // Stop the token executor while we run `block`.
    DLog(@"Calling whilePaused:");
    [_tokenExecutor whilePaused:^{
        // The token executor is now stopped. This runs on the main thread.
        DLog(@"done waiting");
        block();
        DLog(@"block finished");
        [iTermGCD setMainQueueSafe:NO];
        DLog(@"unblock executor");
    }];
    DLog(@"returning");
}

// This runs on the main queue while the mutation queue waits on `group`.
- (void)reallyPerformBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100Terminal *,
                                                                  VT100ScreenMutableState *,
                                                                  id<VT100ScreenDelegate>))block
                                   delegate:(id<VT100ScreenDelegate>)delegate
                                    topmost:(BOOL)topmost {
    DLog(@"begin");
    // Set `performingJoinedBlock` to YES so that a side-effect that wants to join threads won't
    // deadlock.
    // This get-and-set is not a data race because assignment to performingJoinedBlock only happens
    // on the main queue while joined.
    const BOOL wasPerformingJoinedBlock = [iTermGCD setPerformingJoinedBlock:YES];

    VT100ScreenState *oldState;
    if (!wasPerformingJoinedBlock) {
        DLog(@"switch to shared state");
        oldState = [delegate screenSwitchToSharedState];
    }
    [self loadConfigIfNeededFromDelegate:delegate];

    const NSTimeInterval now = [[NSDate date] timeIntervalSinceReferenceDate];
    self.primaryGrid.currentDate = now;
    self.altGrid.currentDate = now;

    // Now that the delegate has the most recent state, perform pending side effects which may operate on
    // that state. Don't have the token executor initiate sync because that depends on having a non-
    // empty list of side-effects. Note that if we're already executing a side-effect this
    // will have no effect because re-entrant side effects are almost impossible to reason about.
    // Reentrancy could happen like this:
    // performSideEffect
    //    [NSAlert run]
    //      (runloop)
    //        applicationDidResignActive
    //          encodeRestorableState
    //            performJoinedBlock
    //              executeSideEffectsImmediatelySyncingFirst (here)
    DLog(@"[side effects] %@ Execute side effects without syncing first", self.config.sessionGuid);
    [_tokenExecutor executeSideEffectsImmediatelySyncingFirst:NO];

    if (block) {
        DLog(@"start block");
        block(self.terminal, self, delegate);
        DLog(@"finish block");
    }
    // Run any side-effects enqueued by the block, taking advantage of the fact that state is in sync.
    DLog(@"[side effects] %@ Execute side effects without syncing first (2)", self.config.sessionGuid);
    [_tokenExecutor executeSideEffectsImmediatelySyncingFirst:NO];
    if (!wasPerformingJoinedBlock) {
        DLog(@"restore state");
        [delegate screenRestoreState:oldState];
    }
    [self loadConfigIfNeededFromDelegate:delegate];
    DLog(@"expect");
    [delegate screenSyncExpect:self];

    if (topmost && _screenNeedsUpdate) {
        [delegate screenUpdateDisplay:NO];
        _screenNeedsUpdate = NO;
    }

    [iTermGCD setPerformingJoinedBlock:wasPerformingJoinedBlock];
    DLog(@"done");
}

- (void)loadConfigIfNeededFromDelegate:(id<VT100ScreenDelegate>)delegate {
    DLog(@"begin");
    assert(VT100ScreenMutableState.performingJoinedBlock);
    VT100MutableScreenConfiguration *config = [delegate screenConfiguration];
    if (config.isDirty) {
        DLog(@"config is dirty");
        self.config = config;
    }
}

- (void)reallyPerformLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *))block {
    // Set `performingJoinedBlock` to YES so that a side-effect that wants to join threads won't
    // deadlock.
    DLog(@"begin");
    const BOOL previousValue = [iTermGCD setPerformingJoinedBlock:YES];
    if (block) {
        block(self);
    }
    [iTermGCD setPerformingJoinedBlock:previousValue];
}

- (void)performBlockAsynchronously:(void (^ _Nullable)(VT100Terminal *terminal,
                                                       VT100ScreenMutableState *mutableState,
                                                       id<VT100ScreenDelegate> delegate))block {
    DLog(@"begin %@", [NSThread callStackSymbols]);
    [iTermGCD assertMainQueueSafe];
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor scheduleHighPriorityTask:^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        block(strongSelf.terminal, strongSelf, delegate);
    }];
}

#pragma mark - State Restoration (Wave 20 Bridges)

- (BOOL)isVerifiedOSC7WindowOpen {
    return atomic_load(&_verifiedOSC7WindowOpen);
}

- (void)markVerifiedOSC7WindowOpen {
    atomic_store(&_verifiedOSC7WindowOpen, true);
}

- (void)loadPromptStateDictionary:(NSDictionary *)dict {
    [_promptStateMachine loadPromptStateDictionary:dict];
}

- (void)recordRestoredCursorStateWithAbsLine:(long long)absLine
                                  gridHeight:(int)gridHeight
                         offsetFromPreferred:(int)offset {
    self.restoredCursorAbsLine = absLine;
    self.restoredGridHeight = gridHeight;
    self.restoredCursorOffsetFromPreferred = offset;
}

- (void)markAppendedTextSinceCommandExecuted {
    self.appendedTextSinceCommandExecuted = YES;
}

- (VT100Grid *)makeGridFromDictionary:(NSDictionary *)dictionary {
    return [[VT100Grid alloc] initWithDictionary:dictionary delegate:self];
}

- (VT100Grid *)makeGridWithSize:(VT100GridSize)size {
    return [[VT100Grid alloc] initWithSize:size delegate:self];
}

- (void)installRestoredLineBuffer:(LineBuffer *)lineBuffer {
    lineBuffer.delegate = self;
    self.linebuffer = lineBuffer;
}

- (void)attachDelegateToRestoredScreenMark:(VT100ScreenMark *)mark {
    mark.delegate = self;
}

- (id<iTermResilientCoordinateDataSource>)progenitorRCDataSource {
    return (id<iTermResilientCoordinateDataSource>)self;
}

- (id<iTermResilientCoordinateDataSource>)mainRCDataSource {
    return (id<iTermResilientCoordinateDataSource>)self.mainThreadCopy;
}

#pragma mark - iTermMarkDelegate

- (void)markDidBecomeCommandMark:(id<VT100ScreenMarkReading>)mark {
    [self assertOnMutationThread];
    RLog(@"mark %@ became command mark", RLogRedact(mark, mark.redactedDescription));
    if (mark.entry.interval.location > self.lastCommandMark.entry.interval.location) {
        DLog(@"Set last command mark to %@", mark);
        self.lastCommandMark = mark;
    }
}

#pragma mark - Inline Images

- (void)appendNativeImageAtCursorWithName:(NSString *)name width:(int)width {
    VT100InlineImageHelper *helper = [[VT100InlineImageHelper alloc] initWithNativeImageNamed:name
                                                                                spanningWidth:width
                                                                                  scaleFactor:self.config.backingScaleFactor];
    helper.delegate = self;
    [helper writeToGrid:self.currentGrid];
}
// TODO: Check what happens with tmux and double width chars
- (void)setHistory:(TmuxHistory *)history {
    // This is way more complicated than it should be to work around something dumb in tmux.
    // It pads lines in its history with trailing spaces, which we'd like to trim. More importantly,
    // we need to trim empty lines at the end of the history because that breaks how we move the
    // screen contents around on resize. So we take the history from tmux, append it to a temporary
    // line buffer, grab each wrapped line and trim spaces from it, and then append those modified
    // line (excluding empty ones at the end) to the real line buffer.
    [self clearBufferWithoutTriggersSavingPrompt:YES];
    LineBuffer *temp = [[LineBuffer alloc] init];
    temp.mayHaveDoubleWidthCharacter = YES;
    self.linebuffer.mayHaveDoubleWidthCharacter = YES;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // TODO(externalAttributes): Add support for external attributes here. This is only used by tmux at the moment.
    iTermMetadata metadata;
    iTermMetadataInit(&metadata, now, NO, nil, iTermLineAttributeSingleWidth);
    for (NSData *chars in history.data) {
        screen_char_t *line = (screen_char_t *) [chars bytes];
        const int len = [chars length] / sizeof(screen_char_t);
        screen_char_t continuation;
        if (len) {
            continuation = line[len - 1];
            continuation.code = EOL_HARD;
        } else {
            memset(&continuation, 0, sizeof(continuation));
        }
        if (history.rtlFound && [iTermPreferences bidiEnabled]) {
            metadata.rtlFound = AnnotateRightToLeftInScreenChars(line, len);
        }
        [temp appendLine:line
                  length:len
                 partial:NO
                   width:self.currentGrid.size.width
                metadata:iTermMetadataMakeImmutable(metadata)
            continuation:continuation];
    }
    NSMutableArray<ScreenCharArray *> *wrappedLines = [NSMutableArray array];
    int n = [temp numLinesWithWidth:self.currentGrid.size.width];
    int numberOfConsecutiveEmptyLines = 0;
    for (int i = 0; i < n; i++) {
        ScreenCharArray *line = [temp wrappedLineAtIndex:i
                                                   width:self.currentGrid.size.width
                                            continuation:NULL];
        if (line.eol == EOL_HARD) {
            [self stripTrailingSpaceFromLine:line];
            if (line.length == 0) {
                ++numberOfConsecutiveEmptyLines;
            } else {
                numberOfConsecutiveEmptyLines = 0;
            }
        } else {
            numberOfConsecutiveEmptyLines = 0;
        }
        [wrappedLines addObject:line];
    }
    for (int i = 0; i < n - numberOfConsecutiveEmptyLines; i++) {
        ScreenCharArray *line = [wrappedLines objectAtIndex:i];
        screen_char_t continuation = { 0 };
        if (line.length) {
            continuation = line.line[line.length - 1];
        }
        [self.linebuffer appendLine:line.line
                             length:line.length
                            partial:(line.eol != EOL_HARD)
                              width:self.currentGrid.size.width
                           metadata:line.metadata
                       continuation:continuation];
    }
    [self.linebuffer commitLastBlock];
    if (!self.unlimitedScrollback) {
        [self.linebuffer dropExcessLinesWithWidth:self.currentGrid.size.width];
    }

    // We don't know the cursor position yet but give the linebuffer something
    // so it doesn't get confused in restoreScreenFromScrollback.
    [self.linebuffer setCursor:0];
    [self.currentGrid restoreScreenFromLineBuffer:self.linebuffer
                                  withDefaultChar:[self.currentGrid defaultChar]
                                maxLinesToRestore:MIN([self.linebuffer numLinesWithWidth:self.currentGrid.size.width],
                                                      self.currentGrid.size.height - numberOfConsecutiveEmptyLines)];
}

- (void)stripTrailingSpaceFromLine:(ScreenCharArray *)line {
    const screen_char_t *p = line.line;
    int len = line.length;
    for (int i = len - 1; i >= 0; i--) {
        // TODO: When I add support for URLs to tmux, don't pass 0 here - pass the URL code instead.
        if (p[i].code == ' ' && ScreenCharHasDefaultAttributesAndColors(p[i], 0)) {
            len--;
        } else {
            break;
        }
    }
    line.length = len;
}

- (void)setAltScreen:(NSArray<NSData *> *)lines {
    self.linebuffer.mayHaveDoubleWidthCharacter = YES;
    if (!self.altGrid) {
        self.altGrid = [self.primaryGrid copy];
    }

    // Initialize alternate screen to be empty
    // altGrid is either a fresh copy of primaryGrid (copying a line copies its
    // metadata, lineAttribute included) or the grid left over from a previous
    // alternate-screen session. Either way it can carry line attributes that the
    // raw cells restored below know nothing about, so clear them.
    [self.altGrid clearAllWithChar:[self.altGrid defaultChar]];
    // Copy the lines back over it
    int o = 0;
    for (int i = 0; o < self.altGrid.size.height && i < MIN(lines.count, self.altGrid.size.height); i++) {
        NSData *chars = [lines objectAtIndex:i];
        screen_char_t *line = (screen_char_t *) [chars bytes];
        int length = [chars length] / sizeof(screen_char_t);

        do {
            // Add up to self.altGrid.size.width characters at a time until they're all used.
            screen_char_t *dest = [self.altGrid screenCharsAtLineNumber:o];
            memcpy(dest, line, MIN(self.altGrid.size.width, length) * sizeof(screen_char_t));
            const BOOL isPartial = (length > self.altGrid.size.width);
            dest[self.altGrid.size.width] = dest[self.altGrid.size.width - 1];  // TODO: This is probably wrong?
            dest[self.altGrid.size.width].code = (isPartial ? EOL_SOFT : EOL_HARD);
            length -= self.altGrid.size.width;
            line += self.altGrid.size.width;
            o++;
        } while (o < self.altGrid.size.height && length > 0);
    }
    [self.altGrid markAllCharsDirty:YES updateTimestamps:NO];
}


#pragma mark - DVR

- (void)applyReplayFrame:(DVRDecodedFrame *)frame {
    const DVRFrameInfo info = frame.info;
    NSMutableData *storage = [NSMutableData dataWithLength:sizeof(iTermMetadata) * info.height];
    iTermMetadata *md = (iTermMetadata *)storage.mutableBytes;
    [frame.metadata enumerateObjectsUsingBlock:^(NSArray * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if (idx >= info.height) {
            *stop = YES;
            return;
        }
        iTermMetadataInitFromArray(&md[idx], obj);
    }];
    [self.currentGrid setContentsFromDVRFrame:frame.cells.bytes metadataArray:md info:info];
    for (int i = 0; i < info.height; i++) {
        iTermMetadataRelease(md[i]);
    }
    [self resetScrollbackOverflow];
    // Unpause so tail find can continue after resetting it.
    [self setNeedsRedraw];
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenResetTailFind];
        [delegate screenRemoveSelection];
        [unpauser unpause];
    } name:@"set from frame"];
    [self.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
}

#pragma mark - PTYTriggerEvaluatorDelegate

- (BOOL)triggerEvaluatorShouldUseTriggers:(PTYTriggerEvaluator *)evaluator {
    if (![self.terminal softAlternateScreenMode]) {
        return YES;
    }
    return self.config.enableTriggersInInteractiveApps;
}

- (void)triggerEvaluatorScheduleSideEffect:(PTYTriggerEvaluator *)evaluator
                                     block:(void (^)(void))block {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        block();
        [unpauser unpause];
    } name:@"trigger side effect"];
}

- (void)triggerEvaluatorOfferToDisableTriggersInInteractiveApps:(PTYTriggerEvaluator *)evaluator {
    // Use unmanaged concurrency because this will be rare and it can't run as a regular side-
    // effect since it modifies the profile.
    NSString *stats = [evaluator stats];
    [self addUnmanagedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenOfferToDisableTriggersInInteractiveApps:stats];
    }
                            name:@"offer to disable triggers"];
}

- (void)addUnmanagedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))block
                          name:(NSString *)name {
    DLog(@"[side effects] Add unmanaged side effect %@", name);
    // Like addUnmanagedPausedSideEffect:, this dispatches straight to the main
    // queue and bypasses the executor's addSideEffect chokepoint, so invalidate
    // the report skip-sync flag explicitly.
    [_tokenExecutor noteStateSideEffectScheduled];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        DLog(@"[side effects] Execute unmanaged side effect %@", name);
        [weakSelf performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            block(delegate);
        } name:name];
    });
}

// Use this when the delegate can cause a sync. It completely prevents reentrant syncs, which are
// very hard to reason about and are almost certainly incorrect.
- (void)addUnmanagedPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))block name:(NSString *)name {
    DLog(@"[side effects] add %@", name);
    // This scheduling path bypasses the executor's addSideEffect chokepoint, so
    // invalidate the report skip-sync flag explicitly. (Color-table sets go
    // through here and are reportable state.)
    [_tokenExecutor noteStateSideEffectScheduled];
    __weak __typeof(self) weakSelf = self;
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pause];
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [unpauser unpause];
            return;
        }
        DLog(@"[side effects] execute unmanaged paused side effect %@", name);
        [strongSelf.tokenExecutor executeSideEffectsImmediatelySyncingFirst:YES];
        DLog(@"[side effects] will execute unmanaged paused side effect %@", name);
        [strongSelf performPausedSideEffect:unpauser
                                      block:^(id<VT100ScreenDelegate> delegate,
                                              iTermTokenExecutorUnpauser *unpauser) {
            block(delegate, unpauser);
        }
                                       name:name];
    });
}

#pragma mark - iTermTriggerScopeProvider

- (void)performBlockWithScope:(void (^)(iTermVariableScope *scope, id<iTermObject> object))block {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [iTermGCD assertMainQueueSafe];
        block([delegate.triggerExecutor triggerSideEffectVariableScope], delegate);
        [unpauser unpause];
    } name:@"trigger requested scope"];
}

// Main queue or mutation queue.
- (id<iTermTriggerCallbackScheduler>)triggerCallbackScheduler {
    return self;
}

#pragma mark - iTermTriggerCallbackScheduler

// Main queue or mutation queue.
- (void)scheduleTriggerCallback:(void (^)(void))block {
    if ([iTermGCD onMutationQueue] && _triggerEvaluator.evaluating) {
        block();
        return;
    }
    [_tokenExecutor scheduleHighPriorityTask:block];
}

#pragma mark - iTermTriggerSession

- (void)triggerSetBufferInput:(Trigger *)trigger
                 shouldBuffer:(BOOL)shouldBuffer {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSessionSetBufferInput:shouldBuffer];
    }
                   name:@"Buffer Input"];
}

- (void)triggerSession:(Trigger *)trigger
  showAlertWithMessage:(NSString *)message
             rateLimit:(iTermRateLimitedUpdate *)rateLimit
               disable:(void (^)(void))disable {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectShowAlertWithMessage:message
                                              rateLimit:rateLimit
                                                disable:disable];
    } name:@"trigger alert"];
}

- (void)triggerSessionRingBell:(Trigger *)trigger {
    [self activateBell];
}

- (void)triggerSession:(Trigger *)trigger
launchCoprocessWithCommand:(NSString *)command
            identifier:(NSString * _Nullable)identifier
                silent:(BOOL)silent {
    NSString *triggerName = [NSString stringWithFormat:@"%@ trigger", [[trigger.class title] stringByRemovingSuffix:@"…"]];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectLaunchCoprocessWithCommand:command
                                                   identifier:identifier
                                                       silent:silent
                                                 triggerTitle:triggerName];
    } name:@"trigger launch coprocess"];
}

- (id<iTermTriggerScopeProvider>)triggerSessionVariableScopeProvider:(Trigger *)trigger {
    return self;
}

- (BOOL)triggerSessionShouldUseInterpolatedStrings:(Trigger *)trigger {
    return _triggerEvaluator.triggerParametersUseInterpolatedStrings;
}

- (void)triggerSession:(Trigger *)trigger postUserNotificationWithMessage:(NSString *)message rateLimit:(nonnull iTermRateLimitedUpdate *)rateLimit {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [rateLimit performRateLimitedBlock:^{
            [delegate.triggerExecutor triggerSideEffectPostUserNotificationWithMessage:message];
        }];
    } name:@"trigger post notification"];
}

- (void)triggerSession:(Trigger *)trigger
  highlightTextInRange:(NSRange)rangeInScreenChars
          absoluteLine:(long long)lineNumber
                colors:(NSDictionary<NSString *, NSColor *> *)colors {
    [self highlightTextInRange:rangeInScreenChars
     basedAtAbsoluteLineNumber:lineNumber
                        colors:colors];
}

- (void)triggerSession:(Trigger *)trigger
              setRange:(NSRange)range
          absoluteLine:(long long)absoluteLineNumber
                   sgr:(CSIParam)csi {
    long long lineNumber = absoluteLineNumber - self.cumulativeScrollbackOverflow - self.numberOfScrollbackLines;

    VT100GridRun gridRun = [self.currentGrid gridRunFromRange:range relativeToRow:lineNumber];
    DLog(@"Set SGR in range %@ with codes %@ at lineNumber %@ giving grid run %@",
         NSStringFromRange(range),
         CSIParamDescription(csi),
         @(lineNumber),
         VT100GridRunDescription(gridRun));

    if (gridRun.length > 0) {
        [self setSGR:csi inRun:gridRun];
    }
}

- (void)triggerSession:(Trigger *)trigger saveCursorLineAndStopScrolling:(BOOL)stopScrolling {
    [self saveCursorLine];
    if (!stopScrolling) {
        return;
    }
    const long long line = self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines + self.currentGrid.cursorY;
    // Pause to avoid a visual stutter if more tokens cause scrolling.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate.triggerExecutor triggerSideEffectStopScrollingAtLine:line];
        [unpauser unpause];
    } name:@"trigger save cursor line and stop scrolling"];
}

- (void)triggerSession:(Trigger *)trigger openPasswordManagerToAccountName:(NSString *)accountName {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectOpenPasswordManagerToAccountName:accountName];
    } name:@"trigger open pw mgr"];
}

- (void)triggerSession:(Trigger *)trigger
            runCommand:(nonnull NSString *)command
        withRunnerPool:(nonnull iTermBackgroundCommandRunnerPool *)pool {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectRunBackgroundCommand:command pool:pool];
    } name:@"trigger run command"];
}

- (void)triggerSession:(Trigger *)trigger writeText:(NSString *)text {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerWriteTextWithoutBroadcasting:text];
    } name:@"trigger write text"];
}

- (void)triggerSession:(Trigger *)trigger setRemoteHostName:(NSString *)remoteHost {
    [self setRemoteHostFromString:remoteHost];
}

- (void)triggerSession:(Trigger *)trigger setCurrentDirectory:(NSString *)currentDirectory {
    // Stop the world (this affects a variable)
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectCurrentDirectoryDidChange:currentDirectory];
    } name:@"trigger set pwd"];
    // This can be sync
    [self currentDirectoryDidChangeTo:currentDirectory completion:^{}];
}

- (void)triggerSession:(Trigger *)trigger didChangeNameTo:(NSString *)newName {
    // This updates the profile so it must be paused.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate.triggerExecutor triggerSideEffectSetTitle:newName];
        [unpauser unpause];
    } name:@"trigger name change"];
}

- (void)triggerSession:(Trigger *)trigger didDetectPromptAtAbsLine:(long long)lineNumber range:(NSRange)wrappedRange {
    const long long overflow = self.totalScrollbackOverflow;
    if (lineNumber < overflow) {
        DLog(@"lineNumber=%@ tso=%@", @(lineNumber), @(overflow));
        return;
    }
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    VT100GridCoord startCoord = VT100GridCoordMake(0, lineNumber - overflow);
    DLog(@"Begin advancing by %@", @(wrappedRange.location));
    startCoord = [extractor coord:startCoord plus:wrappedRange.location];
    DLog(@"Done advancing");
    const VT100GridCoord endCoord = [extractor coord:startCoord plus:wrappedRange.length];
    const VT100GridCoordRange relative = { .start = startCoord, .end = endCoord };
    const VT100GridAbsCoordRange range = VT100GridAbsCoordRangeFromCoordRange(relative, overflow);

    RLog(@"Trigger detected prompt at %@ of %@ (%@)",
         NSStringFromRange(wrappedRange), @(lineNumber),  VT100GridAbsCoordRangeDescription(range));

    id<VT100ScreenMarkReading> lastPromptMark = [self lastPromptMark];
    if (lastPromptMark) {
        const VT100GridAbsCoordRange existingRange = [self absCoordRangeForInterval:lastPromptMark.entry.interval];
        if (existingRange.start.y == range.start.y) {
            DLog(@"There's already a prompt at this line. Ignore. existing=%@ proposed=%@",
                 VT100GridAbsCoordRangeDescription(existingRange),
                 VT100GridAbsCoordRangeDescription(range));
            return;
        }
    }
    // We can't mutate the session at this point. Wait until trigger processing is done and the
    // current token (if any) is executed and then do the prompt handling.
    _triggerDidDetectPrompt = YES;
    __weak __typeof(self) weakSelf = self;
    [_postTriggerActions addObject:[^{
        [weakSelf handleTriggerDetectedPromptAt:range];
    } copy]];
    if (_tokenExecutor.isExecutingToken) {
        self.terminal.wantsDidExecuteCallback = YES;
    }
}

- (void)triggerSession:(Trigger *)trigger
    makeHyperlinkToURL:(NSURL *)url
               inRange:(NSRange)rangeInString
                  line:(long long)lineNumber {
    // Modify grid to add URL attribute to affected cells.
    [self linkTextInRange:rangeInString basedAtAbsoluteLineNumber:lineNumber
                      URL:[iTermURL urlWithURL:url identifier:nil target:nil]];
}

- (void)triggerSession:(Trigger *)trigger
                invoke:(NSString *)invocation
         withVariables:(NSDictionary *)temporaryVariables
              captures:(NSArray<NSString *> *)captureStringArray {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate.triggerExecutor triggerSideEffectInvokeFunctionCall:invocation
                                        withVariables:temporaryVariables
                                             captures:captureStringArray
                                              trigger:trigger];
        [unpauser unpause];
    } name:@"trigger invoke"];
}

- (id<PTYAnnotationReading>)triggerSession:(Trigger *)trigger
                     makeAnnotationInRange:(NSRange)rangeInScreenChars
                                      line:(long long)lineNumber {
    assert(rangeInScreenChars.length > 0);
    const long long width = self.width;
    const VT100GridAbsCoordRange absRange =
    VT100GridAbsCoordRangeMake(rangeInScreenChars.location,
                               lineNumber,
                               NSMaxRange(rangeInScreenChars) % width,
                               lineNumber + (NSMaxRange(rangeInScreenChars) - 1) / width);
    return [self addNoteWithText:@"" inAbsoluteRange:absRange];
}

- (void)triggerSession:(Trigger *)trigger
         setAnnotation:(id<PTYAnnotationReading>)annotation
              stringTo:(NSString *)stringValue {
    if (!annotation) {
        return;
    }
    [self.mutableIntervalTree mutateObject:annotation block:^(id<IntervalTreeObject> _Nonnull obj) {
        PTYAnnotation *mutableAnnotation = (PTYAnnotation *)obj;
        mutableAnnotation.stringValue = stringValue;
    }];
}

- (void)triggerSession:(Trigger *)trigger
       highlightLineAt:(VT100GridAbsCoord)absCoord
                colors:(NSDictionary *)colors {
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    BOOL ok = NO;
    const VT100GridCoord coord = VT100GridCoordFromAbsCoord(absCoord, self.cumulativeScrollbackOverflow, &ok);
    if (!ok) {
        return;
    }
    const VT100GridWindowedRange wrappedRange =
    [extractor rangeForWrappedLineEncompassing:coord
                          respectContinuations:NO
                                      maxChars:self.width * 10];

    const long long lineLength = VT100GridCoordRangeLength(wrappedRange.coordRange,
                                                           self.width);
    const int width = self.width;
    const long long lengthToHighlight = ceil((double)lineLength / (double)width);
    const NSRange range = NSMakeRange(0, lengthToHighlight * width);
    [self highlightTextInRange:range
     basedAtAbsoluteLineNumber:absCoord.y
                        colors:colors];
}

- (void)triggerSession:(Trigger *)trigger injectData:(NSData *)data {
    [self injectData:data];
}

- (void)triggerSession:(Trigger *)trigger setVariableNamed:(NSString *)name toValue:(id)value {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectSetValue:value forVariableNamed:name];
    } name:@"trigger set variable"];
}

- (void)triggerSession:(Trigger *)trigger setTabStatus:(VT100TabStatusUpdate *)status {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetTabStatus:status];
    } name:@"trigger set tab status"];
}

- (void)triggerSession:(Trigger *)trigger
    enterWorkgroupWithIdentifier:(NSString *)workgroupUniqueIdentifier {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectEnterWorkgroupWithIdentifier:workgroupUniqueIdentifier];
    } name:@"trigger enter workgroup"];
}

- (void)triggerSessionExitWorkgroup:(Trigger *)trigger leaderOnly:(BOOL)leaderOnly {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate.triggerExecutor triggerSideEffectExitWorkgroupLeaderOnly:leaderOnly];
    } name:@"trigger exit workgroup"];
}

- (BOOL)triggerSessionIsInAlternateScreen {
    return self.terminal.softAlternateScreenMode;
}

- (void)triggerSession:(Trigger *)trigger
  addNamedMarkWithName:(NSString *)name
        atAbsoluteLine:(long long)absLine {
    [self addMarkStartingAtAbsoluteLine:absLine
                                oneLine:NO
                                ofClass:[VT100ScreenMark class]
                               modifier:^(id<iTermMark> mark) {
        VT100ScreenMark *screenMark = [VT100ScreenMark castFrom:mark];
        screenMark.name = name;
    }];
}

- (void)triggerSession:(Trigger *)trigger
     foldFromNamedMark:(NSString *)markName
        toAbsoluteLine:(long long)absLine {
    VT100ScreenMark *mark = (VT100ScreenMark *)[[self namedMarks] lastObjectPassingTest:^BOOL(NSObject *obj) {
        VT100ScreenMark *mark = (VT100ScreenMark *)obj;
        return [mark.name isEqualToString:markName];
    }];
    if (!mark) {
        DLog(@"Named mark %@ not found", markName);
        return;
    }
    if (!mark.entry) {
        DLog(@"Named mark %@ has no entry", markName);
        return;
    }
    const long long startAbsLine = [self absCoordRangeForInterval:mark.entry.interval].start.y;
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenFoldRange:NSMakeRange(startAbsLine, MAX(1, absLine - startAbsLine))];
        [unpauser unpause];
    } name:@"trigger fold"];
}

#pragma mark - VT100GridDelegate

- (void)gridCursorDidChangeLineFrom:(int)previous {
    if (!self.trackCursorLineMovement) {
        return;
    }
    const int line = self.currentGrid.cursorY + self.numberOfScrollbackLines;
    // This can happen pretty frequently so I think it's worth deferring.
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenCursorDidMoveToLine:line];
    } name:@"grid line change"];
}

- (iTermUnicodeNormalization)gridUnicodeNormalizationForm {
    return self.normalization;
}

- (void)gridCursorDidMove {
}

- (void)gridDidResize {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidResize];
    } name:@"grid did resize"];
}

#pragma mark - VT100InlineImageHelperDelegate

- (void)inlineImageConfirmBigDownloadWithBeforeSize:(NSInteger)lengthBefore
                                          afterSize:(NSInteger)lengthAfter
                                               name:(NSString *)name {
    dispatch_queue_t queue = _queue;
    __weak __typeof(self) weakSelf = self;
    // Unamanged because this will have a runloop.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [unpauser unpause];
            return;
        }
        [strongSelf confirmBigDownloadWithBeforeSize:lengthBefore
                                           afterSize:lengthAfter
                                                name:name
                                            delegate:delegate
                                               queue:queue
                                            unpauser:unpauser];
        [unpauser unpause];
    } name:@"inline image confirm"];
}

- (NSSize)inlineImageCellSize {
    return self.config.cellSize;
}

- (void)inlineImageAppendLinefeed {
    [self appendLineFeed];
}

- (void)inlineImagePerformBlockWithoutScrollRegions:(void (^NS_NOESCAPE)(void))block {
    [self.currentGrid performBlockWithoutScrollRegions:block];
}

- (BOOL)inlineImageLinefeedWouldScroll {
    return self.currentGrid.cursor.y == VT100GridRangeMax(self.currentGrid.scrollRegionRows);
}

- (void)inlineImageSetMarkOnScreenLine:(NSInteger)line
                                  code:(unichar)code {
    long long absLine = (self.cumulativeScrollbackOverflow +
                         self.numberOfScrollbackLines +
                         line);
    iTermImageMark *mark = [[iTermImageMark alloc] initWithImageCode:@(code)];
    [self addMark:mark onLine:absLine singleLine:YES];
    [self setNeedsRedraw];
}

- (void)inlineImageDidFinishWithImageData:(NSData *)imageData {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidAppendImageData:imageData];
    } name:@"inline image did finish"];
}

- (void)inlineImageDidCreateTextDocumentInRange:(VT100GridAbsCoordRange)range
                                           type:(NSString *)type
                                       filename:(NSString *)filename
                                      forceWide:(BOOL)forceWide {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenConvertAbsoluteRange:range
                        toTextDocumentOfType:type
                                    filename:filename
                                   forceWide:forceWide];
        [unpauser unpause];
    } name:@"inline image did create text document"];
}

- (void)inlineImageAppendStringAtCursor:(nonnull NSString *)string {
    [self appendStringAtCursor:string];
}


- (VT100GridAbsCoord)inlineImageCursorAbsoluteCoord {
    return VT100GridAbsCoordMake(self.currentGrid.cursor.x, self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines + self.currentGrid.cursor.y);
}

#pragma mark - iTermEchoProbeDelegate

- (void)echoProbe:(iTermEchoProbe *)echoProbe writeData:(NSData *)data {
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [weakSelf.echoProbeDelegate echoProbe:echoProbe writeData:data];
    } name:@"echo probe write data"];
}

- (void)echoProbe:(iTermEchoProbe *)echoProbe writeString:(NSString *)string {
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [weakSelf.echoProbeDelegate echoProbe:echoProbe writeString:string];
    } name:@"echo probe write string"];
}

- (void)echoProbeDidFail:(iTermEchoProbe *)echoProbe {
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        id<iTermEchoProbeDelegate> echoProbeDelegate = weakSelf.echoProbeDelegate;
        if (!echoProbeDelegate) {
            [echoProbe reset];
        }
        [echoProbeDelegate echoProbeDidFail:echoProbe];
    } name:@"echo probe failed"];
}

- (void)echoProbeDidSucceed:(iTermEchoProbe *)echoProbe {
    __weak __typeof(self) weakSelf = self;
    // I have to use an unmanaed paused side-effect here because it may want to change the echoProbeDelegate,
    // which requires a trip through performBlockWithJoinedThreads:.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate,
                                         iTermTokenExecutorUnpauser *unpauser) {
        [weakSelf.echoProbeDelegate echoProbeDidSucceed:echoProbe];
        [unpauser unpause];
    } name:@"echo probe succeeded"];
}

- (BOOL)echoProbeShouldSendPassword:(iTermEchoProbe *)echoProbe {
    return _echoProbeShouldSendPassword;
}

- (void)echoProbeDelegateWillChange:(iTermEchoProbe *)echoProbe {
}

- (void)setEchoProbeDelegate:(id<iTermEchoProbeDelegate>)echoProbeDelegate {
    if (echoProbeDelegate == _echoProbeDelegate) {
        return;
    }
    [self.echoProbeDelegate echoProbeDelegateWillChange:self.echoProbe];
    _echoProbeDelegate = echoProbeDelegate;
    _echoProbeShouldSendPassword = [echoProbeDelegate echoProbeShouldSendPassword:self.echoProbe];
}

#pragma mark - PTYAnnotationDelegate

- (void)annotationDidRequestHide:(id<PTYAnnotationReading>)annotation {
}

- (void)annotationStringDidChange:(id<PTYAnnotationReading>)annotation {
}

- (void)annotationWillBeRemoved:(id<PTYAnnotationReading>)annotation {
}

- (void)highlight {
}

- (void)setNoteHidden:(BOOL)hidden {
}

#pragma mark - iTermEventuallyConsistentIntervalTreeSideEffectPerformer

- (void)addEventuallyConsistentIntervalTreeSideEffect:(void (^)(void))block name:(NSString *)name {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        block();
    } name:name];
}

#pragma mark - iTermTokenExecutorDelegate

- (BOOL)tokenExecutorShouldQueueTokens {
    const NSTimeInterval now = [[NSDate date] timeIntervalSinceReferenceDate];
    self.primaryGrid.currentDate = now;
    self.altGrid.currentDate = now;

    return !self.terminalEnabled || _tokenExecutor.inputSuspended;
}

- (BOOL)tokenExecutorShouldDiscardToken:(VT100Token *)token
                       withHighPriority:(BOOL)highPriority {
    const BOOL isSSHMeta = VT100TokenTypeIsSSHMeta(token.type);
    if (!_exited && _terminalEnabled && !highPriority && !_isTmuxGateway && _hasMuteCoprocess) {
        DLog(@"%@ (is ssh output=%@, csi.p[0]=%@, csi.p[1]=%@)",
             token, @(token.type == SSH_OUTPUT), @(token.csi->p[0]), @(token.csi->p[1]));
        if (isSSHMeta) {
            DLog(@"not discarding token!");
        }
    }
    return [VT100ScreenTokenDiscardPolicy shouldDiscardTokenWithExited:_exited
                                                       terminalEnabled:_terminalEnabled
                                                          highPriority:highPriority
                                                         isTmuxGateway:_isTmuxGateway
                                                      hasMuteCoprocess:_hasMuteCoprocess
                                                     suppressAllOutput:_suppressAllOutput
                                                             isSSHMeta:isSSHMeta];
}

- (void)tokenExecutorDidExecuteWithLengthTotal:(NSInteger)lengthTotal
                lengthExcludingInBandSignaling:(NSInteger)lengthExcludingInBandSignaling
                                    throughput:(NSInteger)throughput {
    [iTermGCD assertMutationQueueSafe];
    VT100ScreenTokenExecutorUpdate *update = [[VT100ScreenTokenExecutorUpdate alloc]
        initWithBytesExecuted:lengthTotal
      excludingInBandSignaling:lengthExcludingInBandSignaling
           estimatedThroughput:throughput];
    // Not a side-effect since it might join.
    dispatch_async(dispatch_get_main_queue(), ^{
        id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        [delegate screenExecutorDidUpdate:update];
    });
}

- (NSString *)tokenExecutorCursorCoordString {
    return VT100GridCoordDescription(self.currentGrid.cursor);
}

// Main queue or mutation queue while joined.
- (void)tokenExecutorSync {
    DLog(@"[side effects] begin");
    [self performLightweightBlockWithJoinedThreads:^(VT100ScreenMutableState * _Nonnull mutableState) {
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenSync:mutableState];
        } name:@"tokenExecutorSync calling screenSync"];
    }];
    DLog(@"[side effects] end");
}

// Runs on mutation queue
- (void)tokenExecutorWillExecuteTokens {
    DLog(@"begin");
    [self.linebuffer ensureLastBlockUncopied];
}

// Runs on the main thread or while joined.
- (void)tokenExecutorHandleSideEffectFlags:(int64_t)flags {
    DLog(@"[side effects] tokenExecutorHandleSideEffectFlags:%llx", (long long)flags);
    if (flags & VT100ScreenMutableStateSideEffectFlagNeedsRedraw) {
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenNeedsRedraw];
        } name:@"redraw flag"];
    }
    if (flags & VT100ScreenMutableStateSideEffectFlagIntervalTreeVisibleRangeDidChange) {
        [self performIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> observer) {
            [observer intervalTreeVisibleRangeDidChange];
        } name:@"interval tree visible range did change flag"];
    }
    if (flags & VT100ScreenMutableStateSideEffectFlagDidReceiveLineFeed) {
        const long long lineBufferGeneration = self.linebuffer.generation;
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenDidReceiveLineFeedAtLineBufferGeneration:lineBufferGeneration];
        } name:@"received line feed flag"];
    }
    if (flags & VT100ScreenMutableStateSideEffectFlagLineBufferDidDropLines) {
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenRefreshFindOnPageView];
        } name:@"drop lines flag"];
    }
}

- (void)willSendReport {
    const int newCount = ++_pendingReportCount;
    DLog(@"_pendingReportCount += 1 -> %@", @(newCount));
}

- (void)didSendReport:(id<VT100ScreenDelegate>)delegate {
    const int newCount = --_pendingReportCount;
    DLog(@"_pendingReportCount -= 1 -> %@", @(newCount));
    if (newCount == 0) {
        [delegate screenDidSendAllPendingReports];
    }
}

// Main queue
- (BOOL)sendingIsBlocked {
    const BOOL result = _pendingReportCount > 0;
    DLog(@"Block sending");
    return result;
}

#pragma mark - iTermLineBufferDelegate

- (void)lineBufferDidDropLines:(LineBuffer *)lineBuffer {
    if (lineBuffer == self.linebuffer) {
        [_tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagLineBufferDidDropLines];
    }
}

#pragma mark - iTermPromptStateMachineDelegate

- (VT100GridAbsCoord)promptStateMachineCursorAbsCoord {
    return VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                                 self.currentGrid.cursor.y + self.cumulativeScrollbackOverflow);
}

- (void)promptStateMachineRevealComposerWithPrompt:(NSArray<ScreenCharArray *> *)prompt {
    if (self.config.autoComposerEnabled) {
        [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            [delegate screenRevealComposerWithPrompt:prompt];
            [unpauser unpause];
        } name:@"prompt state machine reveal composer 1"];
    } else {
        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenDidBecomeAutoComposerEligible];
        } name:@"prompt state machine reveal composer 2"];
    }
}

- (void)promptStateMachineDismissComposer {
    if (!self.config.autoComposerEnabled) {
        return;
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenDismissComposer];
        [unpauser unpause];
    } name:@"prompt state machine dismiss composer"];
}

- (NSArray<ScreenCharArray *> *)promptStateMachineLastPrompt {
    id<VT100ScreenMarkReading> mark = [self lastPromptMark];
    return mark.promptText;
}

- (void)promptStateMachineAppendCommandToComposer:(NSString *)command {
    if (!self.config.autoComposerEnabled) {
        return;
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenAppendStringToComposer:command];
        [unpauser unpause];
    } name:@"prompt state machine append command to composer"];
}

- (void)promptStateMachineCheckForPrompt {
    DLog(@"Prompt check requested");
    if (_triggerEvaluator.havePromptDetectingTrigger) {
        DLog(@"Have a prompt-detecting trigger");
        [_triggerEvaluator resetRateLimit];
        [self performPeriodicTriggerCheck];
    }
}

#pragma mark - iTermKittyImageControllerDelegate

- (void)kittyImageControllerReportWithMessage:(NSString *)string {
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    const NSStringEncoding encoding = self.terminal.encoding;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSendReportData:[string dataUsingEncoding:encoding]];
        [weakSelf didSendReport:delegate];
    } name:@"kitty image report"];
}

- (void)kittyImageControllerPlacementsDidChange {
    DLog(@"kittyImageControllerPlacementsDidChange called");
    NSArray<iTermKittyImageDraw *> *draws = [_kittyImageController draws];
    DLog(@"kittyImageControllerPlacementsDidChange: got %lu draws from controller", (unsigned long)draws.count);
    if (gDebugLogging) {
        for (NSUInteger i = 0; i < draws.count; i++) {
            iTermKittyImageDraw *draw = draws[i];
            DLog(@"  draw[%lu]: imageID=%u (0x%x) placementID=%u virtual=%@ placementSize=%dx%d zIndex=%d destFrame=%@ sourceFrame=%@",
                 (unsigned long)i, draw.imageID, draw.imageID, draw.placementID,
                 draw.virtual ? @"YES" : @"NO",
                 draw.placementSize.width, draw.placementSize.height,
                 draw.zIndex,
                 NSStringFromRect(draw.destinationFrame),
                 NSStringFromRect(draw.sourceFrame));
        }
    }
    self.kittyImageDraws = draws;
    DLog(@"kittyImageControllerPlacementsDidChange: stored draws, calling setNeedsRedraw");
    [self setNeedsRedraw];
}

- (VT100GridAbsCoord)kittyImageControllerCursorCoord {
    return VT100GridAbsCoordFromCoord(self.currentGrid.cursor, self.numberOfScrollbackLines + self.totalScrollbackOverflow);
}

- (void)kittyImageControllerMoveCursorWithDx:(NSInteger)dx dy:(NSInteger)dy {
    [self.currentGrid moveCursorRight:dx];
    for (int i = 0; i < dy; i++) {
        [self appendLineFeed];
    }
}

- (NSSize)kittyImageControllerCellSize {
    const CGFloat scale = MAX(1.0, self.config.backingScaleFactor);
    NSSize size = self.config.cellSize;
    size.width *= scale;
    size.height *= scale;
    return size;
}

- (long long)kittyImageControllerScreenAbsLine {
    return self.numberOfScrollbackLines + self.totalScrollbackOverflow;
}

#pragma mark - Wave 24 Bridges

- (void)clearKittyImages {
    [_kittyImageController clear];
}

- (BOOL)isSecureEventInputEnabled {
    return IsSecureEventInputEnabled();
}

- (BOOL)hasNextPromptBlock {
    return _nextPromptBlock != nil;
}

- (void (^)(void))consumeNextPromptBlock {
    void (^block)(void) = _nextPromptBlock;
    _nextPromptBlock = nil;
    return block;
}

- (VT100GridCoordRange)previousCommandRangeValue {
    return _previousCommandRange;
}

- (void)recordPreviousCommandRange:(VT100GridCoordRange)range {
    _previousCommandRange = range;
}

- (BOOL)hadCommandFlag {
    return self.hadCommand;
}

- (void)setHadCommandFlag:(BOOL)hadCommand {
    self.hadCommand = hadCommand;
}

- (dispatch_queue_t)mutationQueue {
    return _queue;
}

- (void)clearTriggerDidDetectPrompt {
    _triggerDidDetectPrompt = NO;
}

- (void)rebindResilientCoordinatesOnObject:(id)obj toDataSource:(id<iTermResilientCoordinateDataSource>)dataSource {
    if (dataSource && [obj conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
        [(id<iTermResilientCoordinateHolder>)obj rebindResilientCoordinatesToDataSource:dataSource];
    }
}

- (id)doppelgangerOfObject:(id)obj {
    return [obj doppelganger];
}

- (VT100WorkingDirectory *)workingDirectoryObjectOnOrBeforeLine:(int)line {
    return (VT100WorkingDirectory *)[self objectOnOrBeforeLine:line ofClass:[VT100WorkingDirectory class]];
}

- (VT100ScreenMark *)addScreenMarkOnLine:(int)line {
    return [VT100ScreenMark castFrom:[self addMarkOnLine:line ofClass:[VT100ScreenMark class]]];
}

#pragma mark - Wave 28 Bridges

- (BOOL)isPromptStateMachineEnteringCommand {
    return _promptStateMachine.isEnteringCommand;
}

- (void)notifyPromptStateMachineDidCapturePrompt:(NSArray<ScreenCharArray *> *)promptText {
    [_promptStateMachine didCapturePrompt:promptText];
}

- (void)resetTemporaryDoubleBuffer {
    [self.temporaryDoubleBuffer reset];
}

- (VT100Grid *)makeAltGridWithPrimaryGridSize {
    return [[VT100Grid alloc] initWithSize:self.primaryGrid.size delegate:self];
}

- (void)assignSelfAsMarkDelegate:(VT100ScreenMark *)mark {
    mark.delegate = self;
}

- (NSString *)lastPushedHostnameValue {
    return _lastPushedHostname;
}

- (VT100RemoteHostLocality)lastPushedLocalityValue {
    return _lastPushedLocality;
}

- (BOOL)lastPushedLocalityVerifiedValue {
    return _lastPushedLocalityVerified;
}

- (void)recordLastPushedHost:(NSString *)hostname
                    locality:(VT100RemoteHostLocality)locality
                    verified:(BOOL)verified {
    _lastPushedHostname = [hostname copy];
    _lastPushedLocality = locality;
    _lastPushedLocalityVerified = verified;
}

- (void)resetBlockStartAbsLineCache {
    [self.blockStartAbsLine removeAllObjects];
    self.blocksGeneration += 1;
}

- (void)setBlockStartAbsLine:(long long)absLine forBlockID:(NSString *)blockID {
    self.blockStartAbsLine[blockID] = @(absLine);
}

- (void)setAppendedTextSinceCommandExecutedFlag:(BOOL)flag {
    self.appendedTextSinceCommandExecuted = flag;
}

#pragma mark - Wave 33 Bridges

- (iTermMark *)makeMarkOfClass:(Class)markClass {
    return [[markClass alloc] init];
}

- (BOOL)consumeAlertOnNextMark {
    const BOOL alert = _alertOnNextMark;
    _alertOnNextMark = NO;
    return alert;
}

- (void)notifyPromptStateMachineWillSendCommand {
    [_promptStateMachine willSendCommand];
}

- (void)assignSelfAsAnnotationDelegate:(PTYAnnotation *)annotation {
    annotation.delegate = self;
}

- (NSArray<id<iTermFoldMarkReading>> *)foldMarksInAbsLineRange:(NSRange)absLineRange max:(NSUInteger)maxCount {
    return (NSArray<id<iTermFoldMarkReading>> *)[self foldMarksInRange:absLineRange max:maxCount];
}

- (void)setBottommostFoldAbsLine:(long long)absLine {
    _bottommostFoldAbsLine = absLine;
}

- (VT100GridAbsCoordRange)wave33ReplaceRange:(VT100GridAbsCoordRange)absRange
                                   withLines:(NSArray<ScreenCharArray *> *)replacementLines
                                markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                      reason:(iTermLinesShiftedReason)reason
                          captureRemovedITOs:(void (^ _Nullable NS_NOESCAPE)(NSArray<iTermSavedIntervalTreeObject *> * _Nullable removedITOs))captureRemovedITOs
                         captureRemovedLines:(void (^ _Nullable NS_NOESCAPE)(NSArray<ScreenCharArray *> * _Nullable removedLines))captureRemovedLines
                              beforeDeferred:(void (^ _Nullable NS_NOESCAPE)(VT100GridAbsCoordRange markRange))beforeDeferred {
    NSArray<iTermSavedIntervalTreeObject *> *removedITOs = nil;
    NSArray<ScreenCharArray *> *removedLines = nil;
    void (^deferredPost)(void) = nil;
    const VT100GridAbsCoordRange markRange = [self replaceRange:absRange
                                                      withLines:replacementLines
                                     removedIntervalTreeObjects:captureRemovedITOs ? &removedITOs : nil
                                                   removedLines:captureRemovedLines ? &removedLines : nil
                                                   markProvider:markProvider
                                                         reason:reason
                                                deferredPostOut:&deferredPost];
    if (captureRemovedITOs) {
        captureRemovedITOs(removedITOs);
    }
    if (captureRemovedLines) {
        captureRemovedLines(removedLines);
    }
    if (beforeDeferred) {
        beforeDeferred(markRange);
    }
    if (deferredPost) {
        deferredPost();
    }
    return markRange;
}

@end


@implementation VT100ScreenTokenExecutorUpdate

- (instancetype)initWithBytesExecuted:(NSInteger)total
              excludingInBandSignaling:(NSInteger)excludingInBandSignaling
                   estimatedThroughput:(NSInteger)throughput {
    self = [super init];
    if (self) {
        _numberOfBytesExecutedTotal = total;
        _numberOfBytesExecutedExcludingInBandSignaling = excludingInBandSignaling;
        _estimatedThroughput = throughput;
    }
    return self;
}

@end
