#define MAXRW 1024

#import "PTYTask.h"
#import "PTYTask+Private.h"

#import "DebugLogging.h"
#import "TaskNotifier.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermLSOF.h"
#import "iTermThreadSafety.h"
#import "iTermTmuxJobManager.h"

#import "iTerm2SharedARC-Swift.h"
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

@interface PTYTask(WinSizeControllerDelegate)<iTermWinSizeControllerDelegate>
@end

@implementation PTYTask {
    NSString* path;
    BOOL hasOutput;

    PTYWriteBuffer *writeBuffer;

    Coprocess *coprocess_;  // synchronized (self)
    BOOL brokenPipe_;  // synchronized (self)

    BOOL _paused;

    dispatch_queue_t _jobManagerQueue;
    BOOL _isTmuxTask;
}

@synthesize pendingOutput = _pendingOutput;

+ (void)trackJobProcess:(pid_t)pid {
    [[iTermProcessCache sharedInstance] registerTrackedPID:pid];
    [[iTermProcessCache sharedInstance] setNeedsUpdate:YES];
}

+ (void)untrackJobProcess:(pid_t)pid {
    [[iTermProcessCache sharedInstance] unregisterTrackedPID:pid];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        const char *label = [iTermThread uniqueQueueLabelWithName:@"com.iterm2.job-manager"].UTF8String;
        _jobManagerQueue = dispatch_queue_create(label, DISPATCH_QUEUE_SERIAL);
        _winSizeController = [[iTermWinSizeController alloc] init];
        _winSizeController.delegate = self;
        writeBuffer = [[PTYWriteBuffer alloc] init];
        self.jobManager = [PTYJobManagers defaultManagerWithQueue:_jobManagerQueue];
    }
    return self;
}

- (void)dealloc {
    RLog(@"Dealloc PTYTask %p", self);
    // TODO: The use of killpg seems pretty sketchy. It takes a pgid_t, not a
    // pid_t. Are they guaranteed to always be the same for process group
    // leaders? It is not clear from git history why killpg is used here and
    // not in other places. I suspect it's what we ought to use everywhere.
    [self.jobManager killWithMode:iTermJobManagerKillingModeProcessGroup];
    if (_tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] unregisterTrackedPID:_tmuxClientProcessID.intValue];
    }
    [self.ioBuffer invalidate];

    [self closeFileDescriptorAndDeregisterIfPossible];

    @synchronized (self) {
        [coprocess_ terminate];
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p jobManager=%@ pid=%@ fd=%@ tmuxClientProcessID=%@>",
            NSStringFromClass([self class]),
            self,
            self.jobManager,
            @(self.pid),
            @(self.fd),
            _tmuxClientProcessID];
}

#pragma mark - APIs

- (BOOL)paused {
    @synchronized(self) {
        return _paused;
    }
}

- (void)setPaused:(BOOL)paused {
    @synchronized(self) {
        _paused = paused;
    }
    // Refresh the reader's interests.
    [[TaskNotifier sharedInstance] unblock];
    [_delegate taskDidChangePaused:self paused:paused];
}

- (pid_t)pidToWaitOn {
    return self.jobManager.pidToWaitOn;
}

- (BOOL)isSessionRestorationPossible {
    return self.jobManager.isSessionRestorationPossible;
}

- (id)sessionRestorationIdentifier {
    return self.jobManager.sessionRestorationIdentifier;
}

- (int)fd {
    assert(self.jobManager);
    return self.jobManager.fd;
}

- (void)setFd:(int)fd {
    assert(self.jobManager);
    self.jobManager.fd = fd;
}

- (pid_t)pid {
    return self.jobManager.externallyVisiblePid;
}

- (NSString *)path {
    return path;
}

- (NSString *)getWorkingDirectory {
    DLog(@"Want working directory of %@ - SYNCHRONOUS", @(self.pid));
    if (self.pid == -1) {
        DLog(@"Want to use the kernel to get the working directory but pid = -1");
        return nil;
    }
    return [iTermLSOF workingDirectoryOfProcess:self.pid];
}

- (void)getWorkingDirectoryWithCompletion:(void (^)(NSString *pwd))completion {
    DLog(@"Want working directory of %@ - async", @(self.pid));
    if (self.pid == -1) {
        DLog(@"Want to use the kernel to get the working directory but pid = -1");
        completion(nil);
        return;
    }
    [iTermLSOF asyncWorkingDirectoryOfProcess:self.pid queue:dispatch_get_main_queue() block:completion];
}

- (Coprocess *)coprocess {
    @synchronized (self) {
        return coprocess_;
    }
    return nil;
}

// The main thread starts and stops filters. The notifier also clears them on EOF.
- (void)setCoprocess:(Coprocess *)coprocess {
    RLog(@"Set coprocess of %@ to %@", self, coprocess);
    @synchronized (self) {
        if (coprocess_ == coprocess) {
            return;
        }
        [coprocess_ terminate];
        coprocess_ = coprocess;
        self.hasMuteCoprocess = coprocess_.mute;
    }
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        PTYTask *task = weakSelf;
        [task.delegate taskMuteCoprocessDidChange:task hasMuteCoprocess:task.hasMuteCoprocess];
    });
    [[TaskNotifier sharedInstance] unblock];
}

- (BOOL)writeBufferHasRoom {
    return writeBuffer.hasRoom;
}

- (BOOL)hasCoprocess {
    @synchronized (self) {
        return coprocess_ != nil;
    }
    return NO;
}

- (BOOL)passwordInput {
    struct termios termAttributes;
    if ([iTermAdvancedSettingsModel detectPasswordInput] &&
        self.fd > 0 &&
        isatty(self.fd) &&
        tcgetattr(self.fd, &termAttributes) == 0) {
        return !(termAttributes.c_lflag & ECHO) && (termAttributes.c_lflag & ICANON);
    } else {
        return NO;
    }
}

- (BOOL)hasBrokenPipe {
    @synchronized(self) {
        return brokenPipe_;
    }
}

- (NSString *)originalCommand {
    return self.path;
}

- (void)launchWithPath:(NSString *)progpath
             arguments:(NSArray *)args
           environment:(NSDictionary *)env
           customShell:(NSString *)customShell
              gridSize:(VT100GridSize)gridSize
              viewSize:(NSSize)viewSize
      maybeScaleFactor:(CGFloat)maybeScaleFactor
                isUTF8:(BOOL)isUTF8
            completion:(void (^)(BOOL launched))completion {
    path = [progpath copy];
    [_winSizeController setInitialSize:gridSize viewSize:viewSize scaleFactor:maybeScaleFactor];
    [self startJob:progpath
         arguments:args
       environment:env
       customShell:customShell
          gridSize:gridSize
          viewSize:viewSize
       scaleFactor:maybeScaleFactor
              utf8:isUTF8
        completion:completion];
}

- (void)setTmuxClientProcessID:(NSNumber *)tmuxClientProcessID {
    if ([NSObject object:tmuxClientProcessID isEqualToObject:_tmuxClientProcessID]) {
        return;
    }
    RLog(@"Set tmux client process ID for %@ to %@", self, tmuxClientProcessID);
    if (_tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] unregisterTrackedPID:_tmuxClientProcessID.intValue];
    }
    if (tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] registerTrackedPID:tmuxClientProcessID.intValue];
    }
    _requestedForegroundPID = 0;
    _tmuxClientProcessID = tmuxClientProcessID;
}

- (void)setReadOnlyFileDescriptor:(int)readOnlyFileDescriptor {
    iTermTmuxJobManager *jobManager = [[iTermTmuxJobManager alloc] initWithQueue:self->_jobManagerQueue];
    jobManager.fd = readOnlyFileDescriptor;
    RLog(@"Configure %@ as tmux task", self);
    _jobManager = jobManager;
    [[TaskNotifier sharedInstance] registerTask:self];
}

- (void)setIoBuffer:(iTermIOBuffer *)ioBuffer {
    iTermChannelJobManager *jobManager = [[iTermChannelJobManager alloc] initWithQueue:_jobManagerQueue];
    jobManager.ioBuffer = ioBuffer;
    _jobManager = jobManager;
}

- (iTermIOBuffer *)ioBuffer {
    return [[iTermChannelJobManager castFrom:_jobManager] ioBuffer];
}

- (int)readOnlyFileDescriptor {
    if (![_jobManager isKindOfClass:[iTermTmuxJobManager class]]) {
        return -1;
    }
    return _jobManager.fd;
}

// Send keyboard input, coprocess output, tmux commands, etc.
- (void)writeTask:(NSData *)data {
    [self writeTask:data coprocess:NO];
}

- (void)writeTask:(NSData *)data coprocess:(BOOL)fromCoprocessOutput {
    if (_isTmuxTask) {
        // Send keypresses to tmux.
        NSData *copyOfData = [data copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate tmuxClientWrite:copyOfData];
        });
        return;
    }
    if (self.sshIntegrationActive && fromCoprocessOutput) {
        NSData *copyOfData = [data copy];
        DLog(@"Direct data from coprocess to session to route to conductor: %@", data);
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf.delegate taskDidReadFromCoprocessWhileSSHIntegrationInUse:copyOfData];
        });
        return;
    }
    iTermIOBuffer *ioBuffer = self.ioBuffer;
    if (ioBuffer) {
        [ioBuffer write:data];
        return;
    }
    if (!data.length) {
        return;
    }
    assert(!self.jobManager.isReadOnly);
    [writeBuffer appendData:data];
    [[TaskNotifier sharedInstance] unblock];
}

- (void)killWithMode:(iTermJobManagerKillingMode)mode {
    [self.jobManager killWithMode:mode];
    if (_tmuxClientProcessID) {
        [[iTermProcessCache sharedInstance] unregisterTrackedPID:_tmuxClientProcessID.intValue];
    }
}

- (void)relinquishMultiserverJobForQuit {
    if (![self.jobManager isKindOfClass:iTermMultiServerJobManager.class]) {
        return;
    }
    [(iTermMultiServerJobManager *)self.jobManager prepareForHandoff];
    // Drop this process's PTY and ownership of the signal target. The
    // daemon keeps its own descriptor for the next application instance.
    [self closeFileDescriptorAndDeregisterIfPossible];
}

- (void)stop {
    RLog(@"stop %@", self);
    self.paused = NO;
    self.coprocess = nil;
    [self.loggingHelper stop];
    [self killWithMode:iTermJobManagerKillingModeRegular];

    // Ensure the server is broken out of accept()ing for future connections
    // in case the child doesn't die right away.
    [self killWithMode:iTermJobManagerKillingModeBrokenPipe];

    [self closeFileDescriptorAndDeregisterIfPossible];
}

- (void)brokenPipe {
    RLog(@"brokenPipe %@", self);
    @synchronized(self) {
        if (brokenPipe_) { return; }
        brokenPipe_ = YES;
    }
    [[TaskNotifier sharedInstance] deregisterTask:self];
    self.coprocess = nil;
    [self.delegate threadedTaskBrokenPipe];
}

// Main queue
- (void)didRegister {
    RLog(@"didRegister %@", self);
    [self.delegate taskDidRegister:self];
}

// Check again after poll. Capacity may have changed, and consuming a
// byte before acquiring the permit would require buffering or dropping it.
- (void)processRead {
    if (self.paused) { return; }
    id<PTYTaskDelegate> delegate = self.delegate;
    PTYInputGate *gate = delegate.taskInputGate;
    PTYInputPermit *permit = [gate tryReserve];
    if (gate && !permit) { return; }

    enum { iterations = 4 };
    char buffer[MAXRW * iterations];
    if (_pendingOutput) {
        // Feed the normal parser, log and coprocess in bounded turns. A
        // readable live PTY or EOF must never overtake this prefix.
        char *bytes = buffer;
        const BOOL done = [_pendingOutput deliverInto:bytes capacity:sizeof(buffer) handler:^(int count) {
            self->hasOutput = YES;
            [self readTask:bytes length:count delegate:delegate permit:permit];
        }];
        if (done) { _pendingOutput = nil; }
        return;
    }

    int bytesRead = 0;
    BOOL ended = NO;
    for (int i = 0; i < iterations; ++i) {
        const ssize_t n = read(self.fd, buffer + bytesRead, MAXRW);
        if (n <= 0) {
            ended = n == 0 || (errno != EAGAIN && errno != EINTR);
            break;
        }
        bytesRead += n;
        if (n < MAXRW) { break; }
    }
    // EOF may arrive in the same turn as the last full block.
    if (bytesRead > 0) {
        hasOutput = YES;
        [self readTask:buffer length:bytesRead delegate:delegate permit:permit];
    }
    if (ended) { [self brokenPipe]; }
}

- (void)processWrite {
    if ([writeBuffer writeTo:self.fd] < 0) {
        [self brokenPipe];
    }
}

- (void)stopCoprocess {
    self.coprocess = nil;
    [[TaskNotifier sharedInstance] performSelectorOnMainThread:@selector(notifyCoprocessChange)
                                                    withObject:nil
                                                 waitUntilDone:NO];
}

- (iTermJobManagerAttachResults)finishAttachingToMultiserver:(id<iTermJobManagerPartialResult>)partialResult
                                                  jobManager:(id<iTermJobManager>)jobManager
                                                       queue:(dispatch_queue_t)queue {
    assert([NSThread isMainThread]);
    self.jobManager = jobManager;
    _jobManagerQueue = queue;
    return [_jobManager finishAttaching:partialResult task:self];
}

- (void)registerTmuxTask {
    _isTmuxTask = YES;
    RLog(@"Register pid %@ as coprocess-only task", @(self.pid));
    [[TaskNotifier sharedInstance] registerTask:self];
}

#pragma mark - Private

- (NSString *)tty {
    return self.jobManager.tty;
}

#pragma mark I/O

- (BOOL)hasPendingOutput {
    return _pendingOutput != nil;
}

- (BOOL)wantsRead {
    if (self.paused || !self.jobManager.ioAllowed) { return NO; }
    PTYInputGate *gate = self.delegate.taskInputGate;
    return !gate || gate.canRead;
}

- (BOOL)wantsWrite {
    return !self.paused && !self.jobManager.isReadOnly &&
        writeBuffer.hasPendingBytes && self.jobManager.ioAllowed;
}

- (BOOL)hasOutput {
    return hasOutput;
}

- (void)writeToCoprocess:(NSData *)data {
    @synchronized (self) {
        [coprocess_ appendData:data];
    }
    UnblockTaskNotifier();
}

// The bytes in data were just read from the fd.
- (void)readTask:(char *)buffer
          length:(int)length
        delegate:(id<PTYTaskDelegate>)delegate
          permit:(PTYInputPermit *)permit {
    if (self.loggingHelper) {
        [self.loggingHelper logData:[NSData dataWithBytes:buffer
                                                   length:length]];
    }

    [delegate threadedReadTask:buffer length:length permit:permit];

    @synchronized (self) {
        if (coprocess_ && !self.sshIntegrationActive) {
            [coprocess_ appendData:[NSData dataWithBytes:buffer length:length]];
        }
    }
}

- (void)closeFileDescriptorAndDeregisterIfPossible {
    assert(self.jobManager);
    const int fd = self.fd;
    if ([self.jobManager closeFileDescriptor]) {
        RLog(@"Deregister file descriptor %d for process %@ after closing it", fd, @(self.pid));
        [[TaskNotifier sharedInstance] deregisterTask:self];
    }
}

#pragma mark - iTermLoggingHelper

// NOTE: This can be called before the task is launched. It is not used when logging plain text.
- (void)loggingHelperStart:(iTermLoggingHelper *)loggingHelper {
    self.loggingHelper = loggingHelper;
}

- (void)loggingHelperStop:(iTermLoggingHelper *)loggingHelper {
    self.loggingHelper = nil;
}

@end

@implementation PTYTask(WinSizeControllerDelegate)

- (BOOL)winSizeControllerIsReady {
    return self.fd != -1;
}

- (void)winSizeControllerSetGridSize:(VT100GridSize)gridSize
                            viewSize:(NSSize)pointSize
                         scaleFactor:(CGFloat)scaleFactor {
    PTYTaskSize desiredSize = {
        .cellSize = iTermTTYCellSizeMake(gridSize.width, gridSize.height),
        .pixelSize = iTermTTYPixelSizeMake(pointSize.width * scaleFactor,
                                           pointSize.height * scaleFactor)
    };
    iTermSetTerminalSize(self.fd, desiredSize);
    [self.delegate taskDidResizeToGridSize:gridSize pixelSize:NSMakeSize(desiredSize.pixelSize.width,
                                                                         desiredSize.pixelSize.height)];
}

@end
