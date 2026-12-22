//
//  iTermMonoServerJobManager.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/16/19.
//

#import "iTermMonoServerJobManager.h"

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermFileDescriptorSocketPath.h"
#import "iTermOrphanServerAdopter.h"
#import "iTermProcessCache.h"
#import "PTYTask.h"
#import "TaskNotifier.h"
#import "iTerm2SharedARC-Swift.h"

#import <Foundation/Foundation.h>

@interface iTermMonoServerJobManager()
@property (atomic, strong, readwrite) dispatch_queue_t queue;
@end

@implementation iTermMonoServerJobManager {
    pid_t _serverChildPid;
    pid_t _serverPid;

    // File descriptor for unix domain socket connected to server. Only safe to close after server is dead.
    pid_t _socketFd;
}

@synthesize fd = _fd;
@synthesize tty = _tty;
@synthesize queue;

+ (BOOL)available {
    return YES;
}

- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    self = [super init];
    if (self) {
        self.queue = queue;
        _serverPid = (pid_t)-1;
        _serverChildPid = -1;
        _socketFd = -1;
        _fd = -1;
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p fd=%d tty=%@ serverPid=%@ serverChildPid=%@ socketFd=%@>",
            NSStringFromClass([self class]), self,
            _fd, _tty, @(_serverPid), @(_serverChildPid), @(_socketFd)];
}

- (pid_t)childPid {
    return -1;
}

- (void)setChildPid:(pid_t)childPid {
    assert(NO);
}

- (BOOL)closeFileDescriptor {
    @synchronized (self) {
        if (self.fd == -1) {
            return NO;
        }
        close(self.fd);
        self.fd = -1;
        return YES;
    }
}

- (void)forkAndExecWithTtyState:(iTermTTYState)ttyState
                        argpath:(NSString *)argpath
                           argv:(NSArray<NSString *> *)argv
                     initialPwd:(NSString *)initialPwd
                     newEnviron:(NSArray<NSString *> *)newEnviron
                           task:(id<iTermTask>)task
                     completion:(void (^)(iTermJobManagerForkAndExecStatus, NSNumber *))completion  {
    // Completion wrapper. NOT called on self.queue because that will deadlock.
    void (^wrapper)(iTermJobManagerForkAndExecStatus, NSNumber *) = ^(iTermJobManagerForkAndExecStatus status,
                                                                      NSNumber *optionalErrorCode) {
        if (status == iTermJobManagerForkAndExecStatusSuccess) {
            RLog(@"Register %@ after fork and exec", @(task.pid));
            [[TaskNotifier sharedInstance] registerTask:task];
        }
        completion(status, optionalErrorCode);
    };

    dispatch_async(self.queue, ^{
        [self queueForkAndExecWithTtyState:ttyState
                                   argpath:argpath
                                      argv:argv
                                initialPwd:initialPwd
                                newEnviron:newEnviron
                                      task:task
                                completion:^(iTermJobManagerForkAndExecStatus status,
                                             NSNumber *optionalErrorCode) {
            // Completion handler called after queueForkAndExecWithTtyState returns, but still
            // on self.queue.
            dispatch_async(dispatch_get_main_queue(), ^{
                wrapper(status, optionalErrorCode);
            });
        }];
    });
}

- (void)queueForkAndExecWithTtyState:(iTermTTYState)ttyState
                             argpath:(NSString *)argpath
                                argv:(NSArray<NSString *> *)argv
                          initialPwd:(NSString *)initialPwd
                          newEnviron:(NSArray<NSString *> *)newEnviron
                                task:(id<iTermTask>)task
                          completion:(void (^)(iTermJobManagerForkAndExecStatus,
                                               NSNumber *))completion {
    NSError *error = nil;
    PTYProcessLaunch *launch = [PTYProcessLaunch startWithCommand:argpath
                                                       arguments:argv
                                                     environment:newEnviron
                                                       directory:initialPwd
                                                           state:&ttyState
                                                          server:YES
                                                           error:&error];
    if (!launch) {
        completion(iTermJobManagerForkAndExecStatusFailedToFork, @(error.code));
        return;
    }
    _serverPid = launch.pid;
    self.tty = launch.tty;
    const int socket = [launch takeConnection];
    const int death = [launch takeDeathPipe];
    // The server returns a copy of the PTY master in the handshake.
    // Release our original immediately. The helper already owns its copy.
    close([launch takeMaster]);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        iTermFileDescriptorServerConnection connection = iTermFileDescriptorClientRead(socket, death);
        close(death);
        dispatch_async(self.queue, ^{
            if (!connection.ok) {
                completion(iTermJobManagerForkAndExecStatusTaskDiedImmediately, nil);
                return;
            }
            iTermGeneralServerConnection general = {
                .type = iTermGeneralServerConnectionTypeMono,
                .mono = connection
            };
            general.mono.serverPid = self->_serverPid;
            [self queueAttachToServer:general task:task];
            completion(iTermJobManagerForkAndExecStatusSuccess, nil);
        });
    });
}

// After this returns you must do:
//     [[TaskNotifier sharedInstance] registerTask:task];
// but not on self.queue!
- (void)queueAttachToServer:(iTermGeneralServerConnection)serverConnection
                       task:(id<iTermTask>)task {
    assert(serverConnection.type == iTermGeneralServerConnectionTypeMono);
    assert([iTermAdvancedSettingsModel runJobsInServers]);
    _fd = serverConnection.mono.ptyMasterFd;
    fcntl(_fd, F_SETFD, FD_CLOEXEC);
    fcntl(_fd, F_SETFL, fcntl(_fd, F_GETFL) | O_NONBLOCK);
    _serverPid = serverConnection.mono.serverPid;
    _serverChildPid = serverConnection.mono.childPid;
    _socketFd = serverConnection.mono.socketFd;
    if (_serverChildPid > 0) {
        [[iTermProcessCache sharedInstance] registerTrackedPID:_serverChildPid];
    }
}

// NOTE: The caller assumes this is synchronous and can't fail when it knows it's a monoserver.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
         withProcessID:(NSNumber *)pidNumber
                  task:(id<iTermTask>)task
            completion:(void (^)(iTermJobManagerAttachResults results))completion {
    const iTermJobManagerAttachResults results = iTermJobManagerAttachResultsAttached | iTermJobManagerAttachResultsRegistered;
    dispatch_sync(self.queue, ^{
        [self queueAttachToServer:serverConnection task:task];
    });
    RLog(@"Register task for %@", pidNumber);
    [[TaskNotifier sharedInstance] registerTask:task];
    if (pidNumber == nil) {
        completion(results);
        return;
    }

    const pid_t thePid = pidNumber.integerValue;
    // Prevent any future attempt to connect to this server as an orphan.
    char buffer[PATH_MAX + 1];
    iTermFileDescriptorSocketPath(buffer, sizeof(buffer), thePid);
    [[iTermOrphanServerAdopter sharedInstance] removePath:[NSString stringWithUTF8String:buffer]];
    [[iTermProcessCache sharedInstance] setNeedsUpdate:YES];
    completion(results);
}

- (void)closeSocketFd {
    close(_socketFd);
    _socketFd = -1;
}

- (void)sendSignal:(int)signo toServer:(BOOL)toServer {
    if (toServer) {
        if (_serverPid < 0) {
            return;
        }
        RLog(@"Sending signal %@ to server %@", @(signo), @(_serverPid));
        kill(_serverPid, signo);
        return;
    }
    if (_serverChildPid <= 0) {
        return;
    }
    [[iTermProcessCache sharedInstance] unregisterTrackedPID:_serverChildPid];
    RLog(@"Sending signal %@ to child %@", @(signo), @(_serverChildPid));
    kill(_serverChildPid, signo);
}

// Sends a signal to the server. This breaks it out of accept()ing forever when iTerm2 quits.
- (void)killServerIfRunning {
    __block pid_t serverPid = 0;
    dispatch_sync(self.queue, ^{
        if (_serverPid < 0) {
            return;
        }
        // This makes the server unlink its socket and exit immediately.
        DLog(@"Sending SIGUSR1 to server %@", @(_serverChildPid));
        kill(_serverPid, SIGUSR1);
        serverPid = _serverPid;
        // Don't want to leak these. They exist to let the server know when iTerm2 crashes, but if
        // the server is dead it's not needed any more.
        [self closeSocketFd];
    });
    // Mac OS seems to have a bug in waitpid. I've seen a case where the child has exited
    // (ps shows it in parens) but when the parent calls waitPid it just hangs. Rather than
    // wait here, I'll add the server to the deadpool. The TaskNotifier thread can wait
    // on it when it spins. I hope in this weird case that waitpid doesn't take long to run
    // and that it's rare enough that the zombies don't pile up. Not much else I can do.
    [[TaskNotifier sharedInstance] waitForPid:serverPid];
}

- (void)killWithMode:(iTermJobManagerKillingMode)mode {
    RLog(@"%@ killWithMode:%@", self, @(mode));
    switch (mode) {
        case iTermJobManagerKillingModeRegular:
            [self sendSignal:SIGHUP toServer:NO];
            break;

        case iTermJobManagerKillingModeForce:
            [self sendSignal:SIGKILL toServer:NO];
            break;

        case iTermJobManagerKillingModeForceUnrestorable:
            [self sendSignal:SIGKILL toServer:YES];
            [self sendSignal:SIGHUP toServer:NO];
            break;

        case iTermJobManagerKillingModeProcessGroup:
            if (_serverChildPid > 0) {
                [[iTermProcessCache sharedInstance] unregisterTrackedPID:_serverChildPid];
                // Kill a server-owned child.
                killpg(_serverChildPid, SIGHUP);
            }
            break;

        case iTermJobManagerKillingModeBrokenPipe:
            [self killServerIfRunning];
            break;
    }
}

- (pid_t)pidToWaitOn {
    // Prevent server from becoming a zombie.
    return _serverPid;
}

- (BOOL)isSessionRestorationPossible {
    return _serverChildPid > 0;
}

- (pid_t)externallyVisiblePid {
    __block pid_t result = 0;
    dispatch_sync(self.queue, ^{
        result = _serverChildPid;
    });
    return result;
}

- (BOOL)hasJob {
    __block BOOL result = NO;
    dispatch_sync(self.queue, ^{
        result = (_serverChildPid != -1);
    });
    return result;
}

- (id)sessionRestorationIdentifier {
    __block id result;
    dispatch_sync(self.queue, ^{
        result = @(_serverPid);
    });
    return result;
}

- (BOOL)ioAllowed {
    __block BOOL result;
    dispatch_sync(self.queue, ^{
        result = (_fd != -1);
    });
    return result;
}

- (BOOL)isReadOnly {
    return NO;
}

@end
