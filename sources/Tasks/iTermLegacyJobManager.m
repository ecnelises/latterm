//
//  iTermLegacyJobManager.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/16/19.
//

#import "iTermLegacyJobManager.h"

#import "DebugLogging.h"
#import "iTermProcessCache.h"
#import "PTYTask.h"
#import "TaskNotifier.h"
#import "iTerm2SharedARC-Swift.h"

@interface iTermLegacyJobManager()
@property (atomic) pid_t childPid;
@end

@implementation iTermLegacyJobManager

@synthesize fd = _fd;
@synthesize tty = _tty;
@synthesize queue = _queue;

+ (BOOL)available {
    return YES;
}

- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    self = [super init];
    if (self) {
        _queue = queue;
        _fd = -1;
        self.childPid = -1;
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p fd=%d tty=%@ childPid=%@>",
            NSStringFromClass([self class]), self, _fd, _tty, @(self.childPid)];
}

- (pid_t)serverPid {
    return -1;
}

- (void)setServerPid:(pid_t)serverPid {
    assert(NO);
}

- (int)socketFd {
    return -1;
}

- (void)setSocketFd:(int)socketFd {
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
                     completion:(void (^)(iTermJobManagerForkAndExecStatus,
                                          NSNumber *))completion  {
    dispatch_async(self.queue, ^{
        NSError *error = nil;
        const iTermJobManagerForkAndExecStatus status =
        [self queueForkAndExecWithTtyState:ttyState
                                   argpath:argpath
                                      argv:argv
                                initialPwd:initialPwd
                                newEnviron:newEnviron
                                     error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (status == iTermJobManagerForkAndExecStatusSuccess) {
                RLog(@"Register task for pid %@", @(self.childPid));
                [[TaskNotifier sharedInstance] registerTask:task];
            }
            if (completion) {
                completion(status, error ? @(error.code) : nil);
            }
        });
    });
}

- (iTermJobManagerForkAndExecStatus)queueForkAndExecWithTtyState:(iTermTTYState)ttyState
                                                         argpath:(NSString *)argpath
                                                            argv:(NSArray<NSString *> *)argv
                                                      initialPwd:(NSString *)initialPwd
                                                      newEnviron:(NSArray<NSString *> *)newEnviron
                                                           error:(NSError **)error {
    PTYProcessLaunch *launch = [PTYProcessLaunch startWithCommand:argpath
                                                       arguments:argv
                                                     environment:newEnviron
                                                       directory:initialPwd
                                                           state:&ttyState
                                                          server:NO
                                                           error:error];
    if (!launch) {
        return iTermJobManagerForkAndExecStatusFailedToFork;
    }
    self.fd = [launch takeMaster];
    self.childPid = launch.pid;
    self.tty = launch.tty;
    [[iTermProcessCache sharedInstance] registerTrackedPID:self.childPid];
    return iTermJobManagerForkAndExecStatusSuccess;
}

- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
         withProcessID:(NSNumber *)thePid
                  task:(id<iTermTask>)task
            completion:(void (^)(iTermJobManagerAttachResults))completion {
    completion(iTermJobManagerAttachResultsAttached | iTermJobManagerAttachResultsRegistered);
}

- (void)sendSignal:(int)signo toProcessGroup:(BOOL)toProcessGroup {
    dispatch_async(self.queue, ^{
        [self queueSendSignal:signo toProcessGroup:toProcessGroup];
    });
}

- (void)queueSendSignal:(int)signo toProcessGroup:(BOOL)toProcessGroup {
    if (self.childPid <= 0) {
        return;
    }
    [[iTermProcessCache sharedInstance] unregisterTrackedPID:self.childPid];
    if (toProcessGroup) {
        RLog(@"Kill process group %@ with signal %@", @(self.childPid), @(signo));
        killpg(self.childPid, signo);
    } else {
        RLog(@"Kill process %@ with signal %@", @(self.childPid), @(signo));
        kill(self.childPid, signo);
    }
    DLog(@"%@", [NSThread callStackSymbols]);
}

- (void)killWithMode:(iTermJobManagerKillingMode)mode {
    RLog(@"%@ killWithMode:%@", self, @(mode));
    switch (mode) {
        case iTermJobManagerKillingModeRegular:
            [self sendSignal:SIGHUP toProcessGroup:NO];
            break;

        case iTermJobManagerKillingModeForce:
            [self sendSignal:SIGKILL toProcessGroup:NO];
            break;

        case iTermJobManagerKillingModeForceUnrestorable:
            // TODO: Shouldn't this be sigkill?
            [self sendSignal:SIGHUP toProcessGroup:NO];
            break;

        case iTermJobManagerKillingModeProcessGroup:
            [self sendSignal:SIGHUP toProcessGroup:YES];
            break;

        case iTermJobManagerKillingModeBrokenPipe:
            break;
    }
}

- (pid_t)pidToWaitOn {
    return self.childPid;
}

- (BOOL)isSessionRestorationPossible {
    return NO;
}

- (pid_t)externallyVisiblePid {
    return self.childPid;
}

- (BOOL)hasJob {
    return self.childPid != -1;
}

- (id)sessionRestorationIdentifier {
    return nil;
}

- (BOOL)ioAllowed {
    return self.fd >= 0;
}

- (BOOL)isReadOnly {
    return NO;
}

@end
