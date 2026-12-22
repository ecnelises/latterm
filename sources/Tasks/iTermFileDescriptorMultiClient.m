//
//  iTermFileDescriptorMultiClient.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/9/19.
//

#import "iTermFileDescriptorMultiClient.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermFileDescriptorMultiClientState.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermFileDescriptorServer.h"
#import "iTermProcessCache.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermResult.h"
#import "iTermThreadSafety.h"
#import "NSArray+iTerm.h"
#import "NSObject+iTerm.h"

#include <syslog.h>
#include <sys/un.h>

NSString *const iTermFileDescriptorMultiClientErrorDomain = @"iTermFileDescriptorMultiClientErrorDomain";

@interface iTermFileDescriptorMultiClient()
@property (atomic, readwrite) BOOL didLaunchDaemon;
@property (atomic, readwrite) int protocolVersion;
@end

@implementation iTermFileDescriptorMultiClient {
    NSString *_socketPath;  // Thread safe because this is only assigned to in -initWithPath:
    iTermThread<iTermFileDescriptorMultiClientState *> *_thread;
}

#pragma mark - NSObject

- (instancetype)initWithPath:(NSString *)path {
    self = [super init];
    if (self) {
        _socketPath = [path copy];
        _thread = [iTermThread withLabel:@"com.iterm2.multi-client"
                            stateFactory:^iTermSynchronizedState * _Nullable(dispatch_queue_t  _Nonnull queue) {
            return [[iTermFileDescriptorMultiClientState alloc] initWithQueue:queue];
        }];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p %@>", NSStringFromClass([self class]),
            self, _socketPath];
}

#pragma mark - APIs

- (pid_t)serverPID {
    __block pid_t pid;
    [_thread dispatchSync:^(iTermFileDescriptorMultiClientState * _Nullable state) {
        pid = state.serverPID;
    }];
    return pid;
}

- (void)attachToOrLaunchNewDaemonWithCallback:(iTermCallback<id, NSNumber *> *)callback {
    [_thread dispatchAsync:^(iTermFileDescriptorMultiClientState * _Nonnull state) {
        [self attachToOrLaunchNewDaemonServerWithState:state
                                              callback:callback];
    }];
}

// Connect on the unix domain socket. Send a handshake request. Read initial
// child reports. Start the read-dispatch loop. Then run the callback.
- (void)attachWithCallback:(iTermCallback<id, NSNumber *> *)callback {
    iTermThread<iTermFileDescriptorMultiClientState *> *thread = _thread;
    [_thread dispatchAsync:^(iTermFileDescriptorMultiClientState *state) {
        [self tryAttachWithState:state callback:[thread newCallbackWithBlock:
                                                 ^(iTermFileDescriptorMultiClientState *_Nonnull state,
                                                   NSNumber *_Nullable value) {
            const MultiServerAttachStatus status = value.unsignedIntegerValue;
            if (status != MultiServerAttachStatusSuccess) {
                [callback invokeWithObject:@NO];
                return;
            }
            [self handshakeWithState:state callback:callback];
        }]];
    }];
}

- (void)disconnect {
    [_thread dispatchAsync:^(iTermFileDescriptorMultiClientState *state) {
        [self closeWithState:state];
    }];
}

- (void)launchChild:(MultiServerLaunch *)launch callback:(iTermMultiClientLaunchCallback *)callback {
    [_thread dispatchAsync:^(iTermFileDescriptorMultiClientState *state) {
        if (state.transport.writeFD < 0) {
            [callback invokeWithObject:[iTermResult withError:self.connectionLostError]];
            return;
        }
        NSNumber *key = @(launch.launchID);
        if (!launch || state.pendingLaunches[key]) {
            [callback invokeWithObject:[iTermResult withError:self.protocolError]];
            return;
        }
        state.pendingLaunches[key] = callback;
        // A transport error closes the connection and fails all pending
        // callbacks. Success is reported only after the helper replies.
        [self enqueueRequest:launch.data state:state handoff:NO callback:nil];
    }];
}

// Callable from any thread.
- (void)waitForChild:(MultiServerChild *)child
  removePreemptively:(BOOL)removePreemptively
            callback:(iTermCallback<id, iTermResult<NSNumber *> *> *)callback {
    [_thread dispatchAsync:^(iTermFileDescriptorMultiClientState * _Nullable state) {
        [self waitForChild:child
        removePreemptively:removePreemptively
                     state:state
                  callback:callback];
    }];
}

#pragma mark - Attach

// Connect on the unix domain socket. If successful, handshake and start read-dispatch
// loop and run callback. Otherwise, launch a server, handshake, start the read-dispatch
// loop, and then run the callback.
- (void)attachToOrLaunchNewDaemonServerWithState:(iTermFileDescriptorMultiClientState *)state
                                        callback:(iTermCallback<id, NSNumber *> *)callback {
    [state check];
    __weak __typeof(self) weakSelf = self;
    [self tryAttachWithState:state callback:[_thread newCallbackWithBlock:
                                             ^(iTermFileDescriptorMultiClientState *_Nonnull state,
                                               NSNumber *_Nullable statusNumber) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [callback invokeWithObject:@(MultiServerAttachStatusFatalError)];
            return;
        }
        [strongSelf didAttachWithState:state status:statusNumber.integerValue callback:callback];
    }]];
}

- (void)didAttachWithState:(iTermFileDescriptorMultiClientState *)state
                    status:(MultiServerAttachStatus)status
                  callback:(iTermCallback<id, NSNumber *> *)callback {
    switch (status) {
        case MultiServerAttachStatusSuccess:
            RLog(@"Attached to %@. Will handshake.", _socketPath);
            [self handshakeWithState:state callback:callback];
            return;

        case MultiServerAttachStatusConnectFailed:
            RLog(@"Connection failed to %@. Will launch..", _socketPath);
            [self launchNewDaemonAndHandshakeWithState:state callback:callback];
            return;

        case MultiServerAttachStatusFatalError:
            RLog(@"Fatal error attaching to %@.", _socketPath);
            assert(state.transport.readFD < 0);
            [state.transport close];
            [callback invokeWithObject:@NO];
            return;
    }
}

// Connect to the unix domain socket. Read the hello message. Then run the callback.
// NOTE: Sets _readFD and_writeFD as a side-effect.
// Result will be @(enum MultiServerAttachStatus).
- (void)tryAttachWithState:(iTermFileDescriptorMultiClientState *)state
                  callback:(iTermCallback<id, NSNumber *> *)callback {
    DLog(@"tryAttachWithState(%@): Try attach", _socketPath);
    [state check];
    assert(state.transport.readFD < 0);

    // Connect to the socket. This gets us the reading file descriptor.
    int temp = -1;
    const MultiServerAttachStatus status = [MultiServerEndpoint connectPath:_socketPath readFD:&temp];
    if (status != MultiServerAttachStatusSuccess) {
        // Server dead or already connected.
        DLog(@"tryAttachWithState(%@): Server dead or already connected", _socketPath);
        [callback invokeWithObject:@(status)];
        return;
    }

    if (![state.transport installReadFD:temp]) {
        [callback invokeWithObject:@(MultiServerAttachStatusFatalError)];
        return;
    }

    // Receive the file descriptor to write to.
    // TODO: why? Unix domain sockets are bidirectional.
    __weak __typeof(self) weakSelf = self;
    [self readMessageWithState:state callback:[_thread newCallbackWithBlock:
                                               ^(iTermFileDescriptorMultiClientState *_Nonnull state,
                                                 iTermResult<MultiServerFrame *> *_Nullable result) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [callback invokeWithObject:@(MultiServerAttachStatusFatalError)];
            return;
        }

        __block BOOL ok = NO;
        [result handleObject:^(MultiServerFrame * _Nonnull messageBox) {
            if (messageBox.decoded && messageBox.decoded->type == iTermMultiServerRPCTypeHello &&
                [state.transport installWriteFD:[messageBox takeFileDescriptor]]) {
                DLog(@"tryAttachWithState(%@): Success", strongSelf->_socketPath);
                [callback invokeWithObject:@(MultiServerAttachStatusSuccess)];
                ok = YES;
            } else {
                DLog(@"tryAttachWithState(%@): Failed to get a file descriptor", strongSelf->_socketPath);
            }
        } error:^(NSError * _Nonnull error) {
            DLog(@"tryAttachWithState(%@): Error reading file descriptor: %@", strongSelf->_socketPath, error);
            ok = NO;
        }];
        if (!ok) {
            [state.transport close];
            // You can get here if the server crashes right after accepting the connection. It can
            // also happen if the server already has a connected client and rejects.
            DLog(@"tryAttachWithState(%@): Fatal error (see above)", strongSelf->_socketPath);
            [callback invokeWithObject:@(MultiServerAttachStatusFatalError)];
        }
    }]];
}

#pragma mark - Handshake

// Send a handshake message. Read child reports. Start the read-dispatch loop.
// Then run the callback.
- (void)handshakeWithState:(iTermFileDescriptorMultiClientState *)state
                  callback:(iTermCallback<id, NSNumber *> *)callback {
    // Just launched the server. Now handshake with it.
    assert(state.transport.readFD >= 0);
    assert(state.transport.writeFD >= 0);
    RLog(@"Handshake with %@", _socketPath);

    iTermCallback<id, NSNumber *> *innerCallback =
    [_thread newCallbackWithBlock:^(iTermFileDescriptorMultiClientState *state,
                                    NSNumber *handshakeOK) {
        // All child reports have been read, or it failed and we're giving up.
        RLog(@"Handshake completed for %@", self->_socketPath);
        if (!handshakeOK.boolValue) {
            RLog(@"HANDSHAKE FAILED FOR %@", self->_socketPath);
            [self closeWithState:state];
        }
        [callback invokeWithObject:handshakeOK];
    }];
    __weak __typeof(self) weakSelf = self;
    [self sendHandshakeRequestWithState:state
                               callback:[_thread newCallbackWithBlock:^(iTermFileDescriptorMultiClientState *state,
                                                                        NSNumber *sendResult) {
        [weakSelf didSendHandshakeRequestWithSuccess:sendResult.boolValue
                                               state:state
                                            callback:innerCallback];
    }]];
}

- (int)maximumProtocolVersion {
    return iTermMultiServerProtocolVersion4;
}

- (void)sendHandshakeRequestWithState:(iTermFileDescriptorMultiClientState *)state
                             callback:(iTermCallback<id, NSNumber *> *)callback {
    NSData *data = [MultiServerRequest handshakeWithMaximumVersion:self.maximumProtocolVersion];
    [self enqueueRequest:data state:state handoff:NO callback:callback];
}

// Publish children only once the entire handshake has succeeded.
- (void)didSendHandshakeRequestWithSuccess:(BOOL)sendOK
                                     state:(iTermFileDescriptorMultiClientState *)state
                                  callback:(iTermCallback<id, NSNumber *> *)callback {
    if (!sendOK) {
        RLog(@"FAILED: Send handshake request for %@", _socketPath);
        [callback invokeWithObject:@NO];
        return;
    }

    NSString *socketPath = _socketPath;
    [self readHandshakeResponseWithState:state
                              completion:^(iTermFileDescriptorMultiClientState *state,
                                           BOOL ok,
                                           int numberOfChildren,
                                           pid_t pid) {
        if (!ok) {
            [callback invokeWithObject:@NO];
            return;
        }
        state.serverPID = pid;
        [self readInitialChildReports:numberOfChildren
                                state:state
                         outputBudget:(self.protocolVersion >= iTermMultiServerProtocolVersion3 ?
                                       iTermMultiServerMaximumOutputPerServer : 0)
                             children:[NSMutableArray array]
                           completion:^(iTermFileDescriptorMultiClientState *state, BOOL ok) {
            RLog(@"Done reading child reports for %@ with ok=%@", socketPath, @(ok));
            if (!ok) {
                [callback invokeWithObject:@NO];
                return;
            }

            // Ensure the completion callback runs before the read loop starts producing events.
            [callback invokeWithObject:@YES];
            [self readAndDispatchNextMessageWhenReadyWithState:state];
        }];
    }];
}

// Read the handshake response and run the completion block.
- (void)readHandshakeResponseWithState:(iTermFileDescriptorMultiClientState *)state
                            completion:(void (^)(iTermFileDescriptorMultiClientState *state,
                                                 BOOL ok,
                                                 int numberOfChildren,
                                                 pid_t pid))completion {
    NSString *socketPath = _socketPath;
    DLog(@"Read handshake response for %@", socketPath);
    [self readMessageWithState:state
                      callback:[_thread newCallbackWithBlock:^(id  _Nonnull state,
                                                               iTermResult<MultiServerFrame *> *result) {
        [result handleObject:^(MultiServerFrame * _Nonnull boxedMessage) {
            DLog(@"Got a response for %@", socketPath);
            if (!boxedMessage.decoded) {
                DLog(@"Failed to decode message for %@", socketPath);
                completion(state, NO, 0, -1);
                return;
            }
            if (boxedMessage.decoded->type != iTermMultiServerRPCTypeHandshake) {
                  DLog(@"Got an unexpected response for %@", socketPath);
                completion(state, NO, 0, -1);
                return;
            }
            DLog(@"Got a valid handshake response for %@", socketPath);
            const int version = boxedMessage.decoded->payload.handshake.protocolVersion;
            if (version < iTermMultiServerProtocolVersion2 || version > self.maximumProtocolVersion) {
                completion(state, NO, 0, -1);
                return;
            }
            self.protocolVersion = version;
            completion(state,
                       YES,
                       boxedMessage.decoded->payload.handshake.numChildren,
                       boxedMessage.decoded->payload.handshake.pid);
        } error:^(NSError * _Nonnull error) {
            RLog(@"FAILED: Invalid handshake response for %@", socketPath);
            completion(state, NO, 0, -1);
        }];
    }]];
}

- (void)readInitialChildReports:(int)remaining
                          state:(iTermFileDescriptorMultiClientState *)state
                   outputBudget:(NSInteger)budget
                       children:(NSMutableArray<MultiServerChild *> *)children
                     completion:(void (^)(iTermFileDescriptorMultiClientState *state, BOOL ok))completion {
    if (remaining == 0) {
        for (MultiServerChild *child in children) {
            [self addChild:child state:state attached:NO];
        }
        completion(state, YES);
        return;
    }
    MultiServerFrame *frame = [[MultiServerFrame alloc] initWithOutputBudget:budget];
    [self readFrame:frame state:state callback:[_thread newCallbackWithBlock:
        ^(iTermFileDescriptorMultiClientState *state, iTermResult<MultiServerFrame *> *result) {
        [result handleObject:^(MultiServerFrame *box) {
            iTermMultiServerServerOriginatedMessage *message = box.decoded;
            if (!message || message->type != iTermMultiServerRPCTypeReportChild) {
                completion(state, NO);
                return;
            }
            iTermMultiServerReportChild *report = &message->payload.reportChild;
            const BOOL extended = self.protocolVersion >= iTermMultiServerProtocolVersion3;
            if (!!report->isLast != (remaining == 1) || report->pid <= 0 ||
                !!report->uniqueId != extended || report->outputLength != box.replay.length) {
                completion(state, NO);
                return;
            }
            report->fd = [box takeFileDescriptor];
            MultiServerChild *child = [[MultiServerChild alloc]
                initWithProcessID:report->pid
                        launchID:report->uniqueId
                             tty:report->tty
                takingDescriptor:report->fd
                      terminated:report->terminated
                           queue:state.queue
                          client:self
                          replay:box.replay];
            if (!child) {
                completion(state, NO);
                return;
            }
            [children addObject:child];
            [self readInitialChildReports:remaining - 1
                                    state:state
                             outputBudget:budget - report->outputLength
                                 children:children
                               completion:completion];
        } error:^(NSError *error) {
            completion(state, NO);
        }];
    }]];
}

#pragma mark - Launch Child

- (void)handleLaunch:(iTermMultiServerResponseLaunch)launch
               state:(iTermFileDescriptorMultiClientState *)state {
    NSNumber *key = @(launch.uniqueId);
    iTermMultiClientLaunchCallback *callback = state.pendingLaunches[key];
    if (!callback) {
        if (launch.fd >= 0) { close(launch.fd); }
        RLog(@"Ignoring job server reply for unknown launch %@", key);
        return;
    }
    [state.pendingLaunches removeObjectForKey:key];
    if (launch.status != 0) {
        [callback invokeWithObject:[iTermResult withError:[self forkErrorWithCode:launch.status]]];
        return;
    }

    const uint64_t identity = self.protocolVersion >= iTermMultiServerProtocolVersion3 ? launch.uniqueId : 0;
    MultiServerChild *child = [[MultiServerChild alloc]
        initWithProcessID:launch.pid
                launchID:identity
                     tty:launch.tty
        takingDescriptor:launch.fd
              terminated:NO
                   queue:state.queue
                  client:self
                  replay:nil];
    if (!child) {
        [callback invokeWithObject:[iTermResult withError:self.ioError]];
        return;
    }
    [self addChild:child state:state attached:YES];
    RLog(@"Launched pid %@ on server %@", @(launch.pid), _socketPath);
    [callback invokeWithObject:[iTermResult withObject:child]];
}

#pragma mark - Wait for Child

// Send a wait request. The response handler gets attached to the child to
// avoid coupling request and response in time. The callback is run right
// away if the request can't be written, or else it gets called when the
// wait response for this pid is received.
- (void)waitForChild:(MultiServerChild *)child
  removePreemptively:(BOOL)removePreemptively
               state:(iTermFileDescriptorMultiClientState *)state
            callback:(iTermCallback<id, iTermResult<NSNumber *> *> *)callback {
    if (![state.inventory contains:child]) {
        NSError *error = child.terminationStatus ? [self waitError:2] : [self waitError:-1];
        [callback invokeWithObject:[iTermResult withError:error]];
        return;
    }
    MultiServerWaitAction action = [child beginWaitRemoving:removePreemptively
                                                    reply:^(NSNumber *status, NSError *error) {
        if (callback) {
            [callback invokeWithObject:error ? [iTermResult withError:error] : [iTermResult withObject:status]];
        }
    }];
    switch (action) {
        case MultiServerWaitActionSend:
            [self sendWaitForChild:child removePreemptively:removePreemptively state:state];
            break;
        case MultiServerWaitActionJoined:
            break;
        case MultiServerWaitActionAlreadyWaited:
        case MultiServerWaitActionAlreadyRemoving:
            [callback invokeWithObject:[iTermResult withError:[self waitError:action == MultiServerWaitActionAlreadyWaited ? 2 : 1]]];
            break;
    }
}

- (void)sendWaitForChild:(MultiServerChild *)child
      removePreemptively:(BOOL)removePreemptively
                   state:(iTermFileDescriptorMultiClientState *)state {
    const uint64_t launchID = self.protocolVersion >= iTermMultiServerProtocolVersion4 ? child.launchID : 0;
    NSData *request = [MultiServerRequest waitForProcess:child.pid
                                                launchID:launchID
                                      removePreemptively:removePreemptively];
    [self enqueueRequest:request state:state handoff:NO callback:nil];
}

- (void)handleWait:(iTermMultiServerResponseWait)wait
             state:(iTermFileDescriptorMultiClientState *)state {
    MultiServerChild *child = [state.inventory matchProcessID:wait.pid launchID:wait.uniqueId];
    if (!child) { return; }
    const BOOL running = wait.resultType == iTermMultiServerResponseWaitResultTypeNotTerminated;
    NSNumber *status = wait.resultType == iTermMultiServerResponseWaitResultTypeStatusIsValid ? @(wait.status) : nil;
    if (!running) { [self removeChild:child state:state]; }
    if ([child finishWaitWithStatus:status error:[self waitError:wait.resultType] stillRunning:running]) {
        [self sendWaitForChild:child removePreemptively:YES state:state];
    }
}

#pragma mark - Termination

// Handle a termination notification from the daemon. Notifies the delegate.
- (void)handleTermination:(iTermMultiServerReportTermination)termination
                    state:(iTermFileDescriptorMultiClientState *)state {
    RLog(@"handleTermination for %@", _socketPath);
    MultiServerChild *child = [state.inventory matchProcessID:termination.pid launchID:termination.uniqueId];
    if (child) {
        [child didTerminate];
        [self.delegate fileDescriptorMultiClient:self childDidTerminate:child];
    }
}

#pragma mark - Launch Daemon

// Launch a new daemon, handshake with it, start the read-dispatch loop, and run the callback.
- (void)launchNewDaemonAndHandshakeWithState:(iTermFileDescriptorMultiClientState *)state
                                    callback:(iTermCallback<id, NSNumber *> *)callback {
    assert(state.transport.readFD < 0);
    assert(state.transport.writeFD < 0);

    if (![self launchNewDaemonWithState:state]) {
        assert(state.transport.readFD < 0);
        assert(state.transport.writeFD < 0);
        [callback invokeWithObject:@NO];
        return;
    }

    [self handshakeWithState:state callback:callback];
}

- (NSString *)serverPathCopyingIfNeeded {
    NSError *error = nil;
    NSString *path = [JobServerInstallation installWithProcessProvider:^id<ProcessCollectionProvider>{
        return [iTermProcessCache newProcessCollection];
    } error:&error];
    if (path) { return path; }

    RLog(@"Could not install the job server: %@", error);
    dispatch_async(dispatch_get_main_queue(), ^{
        static iTermRateLimitedUpdate *rateLimit;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            rateLimit = [[iTermRateLimitedUpdate alloc] initWithName:@"Multi client error"
                                                     minimumInterval:2];
        });
        [rateLimit performRateLimitedBlock:^{
            DLog(@"Called");
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Problem Starting Latterm Daemon";
            alert.informativeText = error.localizedDescription ?: @"The job server could not be installed.";
            [alert runModal];
        }];
    });
    return nil;
}

- (BOOL)usePosixSpawnForChildren {
    return [iTermAdvancedSettingsModel usePosixSpawn];
}

// Launch a daemon synchronously.
- (BOOL)launchNewDaemonWithState:(iTermFileDescriptorMultiClientState *)state {
    assert(state.transport.readFD < 0);

    NSString *executable = [self serverPathCopyingIfNeeded];
    if (!executable) {
        return NO;
    }

    int readFD = -1;
    int writeFD = -1;
    const pid_t serverPID = [MultiServerEndpoint launchAtPath:_socketPath
                                                   executable:executable
                                                        spawn:self.usePosixSpawnForChildren
                                                     disclaim:[iTermAdvancedSettingsModel disclaimChildren]
                                                       readFD:&readFD
                                                      writeFD:&writeFD];
    if (serverPID < 0) {
        return NO;
    }
    // This process is the server's parent, so it is also the responsible process for every
    // job the server spawns. That attribution dies with us, which is why connections we only
    // attached to must not be reused for new sessions. See issue 12106.
    self.didLaunchDaemon = YES;

    // Capture locals so the handler block doesn't retain self (the source is owned by
    // `state`), and so we have context to log with.
    NSString *socketPath = [_socketPath copy];
    state.daemonProcessSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC,
                                                       serverPID,
                                                       DISPATCH_PROC_EXIT,
                                                       state.queue);
    dispatch_source_set_event_handler(state.daemonProcessSource, ^{
        // The server remains a direct child. Record its status and reap it.
        int statLoc = 0;
        const pid_t reaped = waitpid(serverPID, &statLoc, WNOHANG);
        if (reaped != serverPID) {
            RLog(@"Server %@ (pid %d) exited but waitpid returned %d, errno %d (%s)",
                 socketPath, serverPID, reaped, errno, strerror(errno));
        } else if (WIFSIGNALED(statLoc)) {
            RLog(@"Server %@ (pid %d) was killed by signal %d%@",
                 socketPath, serverPID, WTERMSIG(statLoc),
                 WCOREDUMP(statLoc) ? @" (core dumped)" : @"");
        } else if (WIFEXITED(statLoc)) {
            RLog(@"Server %@ (pid %d) exited with status %d",
                 socketPath, serverPID, WEXITSTATUS(statLoc));
        } else {
            RLog(@"Server %@ (pid %d) terminated with wait status 0x%x",
                 socketPath, serverPID, statLoc);
        }
    });
    dispatch_resume(state.daemonProcessSource);

    assert(readFD >= 0);
    assert(writeFD >= 0);
    const BOOL reading = [state.transport installReadFD:readFD];
    const BOOL writing = [state.transport installWriteFD:writeFD];
    if (!reading || !writing) {
        [state.transport close];
        return NO;
    }

    return YES;
}

#pragma mark - Tear Down

// Close the file descriptors. Notify the delegate.
- (void)closeWithState:(iTermFileDescriptorMultiClientState *)state {
    if (state.transport.readFD < 0 && state.transport.writeFD < 0) {
        DLog(@"Already closed %@, doing nothing", _socketPath);
        return;
    }
    RLog(@"CLOSE %@", _socketPath);

    [state.transport close];

    NSArray<iTermMultiClientLaunchCallback *> *pending = state.pendingLaunches.allValues;
    [state.pendingLaunches removeAllObjects];
    for (iTermMultiClientLaunchCallback *callback in pending) {
        [callback invokeWithObject:[iTermResult withError:self.connectionLostError]];
    }

    NSArray<MultiServerChild *> *children = [state.inventory drain];
    for (MultiServerChild *child in children) {
        (void)[child finishWaitWithStatus:nil error:self.connectionLostError stillRunning:NO];
    }

    [self.delegate fileDescriptorMultiClientDidClose:self];
}

#pragma mark - Read-Dispatch Loop

// Keep the idle receiver independent of the lifetime of its owner.
- (void)readAndDispatchNextMessageWhenReadyWithState:(iTermFileDescriptorMultiClientState *)state {
    if (state.transport.readFD < 0 || state.transport.writeFD < 0) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    __weak __typeof(state) weakState = state;
    MultiServerFrame *frame = [[MultiServerFrame alloc] init];
    [state.transport receiveFrame:frame completion:^(MultiServerReadStatus status) {
        __strong __typeof(self) strongSelf = weakSelf;
        iTermFileDescriptorMultiClientState *owner = weakState;
        if (!strongSelf || !owner || owner.transport.readFD < 0) {
            return;
        }
        if (status != MultiServerReadStatusComplete || ![strongSelf dispatch:frame state:owner]) {
            RLog(@"Job server read ended with status %ld", (long)status);
            [strongSelf closeWithState:owner];
            return;
        }
        [strongSelf readAndDispatchNextMessageWhenReadyWithState:owner];
    }];
}

// Invoke the appropriate handler for a just-received message.
- (BOOL)dispatch:(MultiServerFrame *)box
           state:(iTermFileDescriptorMultiClientState *)state {
    DLog(@"dispatch for %@", _socketPath);
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    if (!decoded) {
        return NO;
    }
    const BOOL identified = self.protocolVersion >= iTermMultiServerProtocolVersion4;
    switch (decoded->type) {
        case iTermMultiServerRPCTypeWait:
            if (identified != (decoded->payload.wait.uniqueId != 0)) { return NO; }
            [self handleWait:decoded->payload.wait state:state];
            break;

        case iTermMultiServerRPCTypeLaunch:
            if (decoded->payload.launch.status == 0) {
                decoded->payload.launch.fd = [box takeFileDescriptor];
            }
            [self handleLaunch:decoded->payload.launch state:state];
            break;

        case iTermMultiServerRPCTypeTermination:
            if (identified != (decoded->payload.termination.uniqueId != 0)) { return NO; }
            [self handleTermination:decoded->payload.termination state:state];
            break;

        case iTermMultiServerRPCTypeHandoff: {
            if (!identified) { return NO; }
            const iTermMultiServerResponseHandoff receipt = decoded->payload.handoff;
            return [state.transport receiveReceiptForPID:receipt.pid
                                                 launchID:receipt.uniqueId
                                                 accepted:receipt.accepted];
        }
        case iTermMultiServerRPCTypeHello:  // Shouldn't happen at this point
        case iTermMultiServerRPCTypeHandshake:
        case iTermMultiServerRPCTypeReportChild:
            RLog(@"Close %@ because of unexpected message of type %@", _socketPath, @(decoded->type));
            return NO;
    }
    return YES;
}

#pragma mark - Child Management

- (void)addChild:(MultiServerChild *)child
           state:(iTermFileDescriptorMultiClientState *)state
        attached:(BOOL)attached {
    DLog(@"Add child %@ attached=%@", child, @(attached));
    [state.inventory discover:child];
    if (!attached) {
        [self.delegate fileDescriptorMultiClient:self didDiscoverChild:child];
    }
}

- (void)removeChild:(MultiServerChild *)child
              state:(iTermFileDescriptorMultiClientState *)state {
    if (!child) {
        return;
    }
    DLog(@"Remove child %@", child);
    [state.inventory remove:child];
}

#pragma mark - Reading

// Keep a single in-flight read on the serial client queue. The frame owns
// both its partially received payload and any ancillary descriptor.
- (void)readMessageWithState:(iTermFileDescriptorMultiClientState *)state
                    callback:(iTermCallback<id, iTermResult<MultiServerFrame *> *> *)callback {
    [self readFrame:[[MultiServerFrame alloc] init] state:state callback:callback];
}

- (void)readFrame:(MultiServerFrame *)frame
            state:(iTermFileDescriptorMultiClientState *)state
         callback:(iTermCallback<id, iTermResult<MultiServerFrame *> *> *)callback {
    __weak __typeof(self) weakSelf = self;
    [state.transport receiveFrame:frame completion:^(MultiServerReadStatus status) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            NSError *error = [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                                                code:iTermFileDescriptorMultiClientErrorCodeConnectionLost
                                            userInfo:nil];
            [callback invokeWithObject:[iTermResult withError:error]];
            return;
        }
        switch (status) {
            case MultiServerReadStatusPending:
                [callback invokeWithObject:[iTermResult withError:strongSelf.protocolError]];
                break;
            case MultiServerReadStatusComplete:
                [callback invokeWithObject:[iTermResult withObject:frame]];
                break;
            case MultiServerReadStatusClosed:
                [callback invokeWithObject:[iTermResult withError:strongSelf.connectionLostError]];
                break;
            case MultiServerReadStatusInvalid:
                [callback invokeWithObject:[iTermResult withError:strongSelf.protocolError]];
                break;
            case MultiServerReadStatusFailed:
                [callback invokeWithObject:[iTermResult withError:strongSelf.ioError]];
                break;
        }
    }];
}

#pragma mark - Writing

- (void)handoffChild:(MultiServerChild *)child keepReading:(BOOL)keepReading {
    if (!child.launchID) { return; }
    [_thread dispatchRecursiveSync:^(iTermFileDescriptorMultiClientState *state) {
        if (state.transport.writeFD < 0 || ![state.inventory contains:child]) { return; }
        NSData *data = [MultiServerRequest handoffProcess:child.pid
                                                 launchID:child.launchID
                                                 consumed:child.replay.consumed
                                              keepReading:keepReading];
        if (!data) { return; }
        const BOOL confirm = keepReading && self.protocolVersion >= iTermMultiServerProtocolVersion4;
        if (confirm && ![state.transport expectReceiptForPID:child.pid launchID:child.launchID]) { return; }
        [self enqueueRequest:data state:state handoff:keepReading && !confirm callback:nil];
    }];
}

- (void)enqueueRequest:(NSData *)data
                 state:(iTermFileDescriptorMultiClientState *)state
               handoff:(BOOL)handoff
              callback:(iTermCallback<id, NSNumber *> *)callback {
    if (!data || state.transport.writeFD < 0) {
        [callback invokeWithObject:@NO];
        return;
    }
    __weak __typeof(self) weakSelf = self;
    __weak __typeof(state) weakState = state;
    [state.transport send:data handoff:handoff completion:^(BOOL success) {
        [callback invokeWithObject:@(success)];
        iTermFileDescriptorMultiClientState *owner = weakState;
        if (!success && owner && owner.transport.readFD >= 0) {
            [weakSelf closeWithState:owner];
        }
    }];
}

#pragma mark - Error Helpers

- (NSError *)forkErrorWithCode:(int)code {
    return [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                               code:iTermFileDescriptorMultiClientErrorCodeForkFailed
                           userInfo:@{ @"code": @(code) }];
}

- (NSError *)connectionLostError {
    return [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                               code:iTermFileDescriptorMultiClientErrorCodeConnectionLost
                           userInfo:nil];
}

- (NSError *)waitError:(int)errorNumber {
    iTermFileDescriptorMultiClientErrorCode code = iTermFileDescriptorMultiClientErrorCodeUnknown;
    switch (errorNumber) {
        case 2:
            code = iTermFileDescriptorMultiClientErrorAlreadyWaited;
            break;
        case 1:
            code = iTermFileDescriptorMultiClientErrorCodePreemptiveWaitResponse;
            break;
        case 0:
            return nil;
        case -1:
            code = iTermFileDescriptorMultiClientErrorCodeNoSuchChild;
            break;
        case -2:
            code = iTermFileDescriptorMultiClientErrorCodeCanNotWait;
            break;
    }
    return [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                               code:code
                           userInfo:nil];
}

- (NSError *)ioError {
    return [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                               code:iTermFileDescriptorMultiClientErrorIO
                           userInfo:nil];
}

- (NSError *)protocolError {
    return [NSError errorWithDomain:iTermFileDescriptorMultiClientErrorDomain
                               code:iTermFileDescriptorMultiClientErrorProtocolError
                           userInfo:nil];
}

@end
