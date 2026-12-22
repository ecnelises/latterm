//
//  iTermFileDescriptorMultiClientChild.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/15/20.
//

#import "iTermFileDescriptorMultiClientChild.h"
#import "iTermFileDescriptorMultiClient.h"
#import "iTerm2SharedARC-Swift.h"

@implementation iTermFileDescriptorMultiClientChild {
    iTermThread *_thread;
    __weak iTermFileDescriptorMultiClient *_client;
    NSMutableArray<iTermCallback<id, iTermResult<NSNumber *> *> *> *_callbacks;
}
@synthesize hasTerminated = _hasTerminated;
@synthesize haveWaited = _haveWaited;
@synthesize haveSentPreemptiveWait = _haveSentPreemptiveWait;
@synthesize terminationStatus = _terminationStatus;

- (instancetype)initWithProcessID:(pid_t)pid
                        launchID:(uint64_t)launchID
                             tty:(const char *)tty
                takingDescriptor:(int)fd
                      terminated:(BOOL)terminated
                          thread:(iTermThread *)thread
                          client:(iTermFileDescriptorMultiClient *)client
                          replay:(MultiServerReplay *)replay {
    self = [super init];
    if (self) {
        _fd = fd;
        const int flags = fcntl(fd, F_GETFL);
        if (pid <= 0 || flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
            return nil;
        }
        _thread = thread;
        _pid = pid;
        _client = client;
        _launchID = launchID;
        _replay = replay;
        if (replay) {
            __weak __typeof(self) weakSelf = self;
            replay.onCompletion = ^{
                __strong __typeof(self) child = weakSelf;
                if (child) {
                    [child->_client handoffChild:child keepReading:NO];
                }
            };
        }
        _hasTerminated = terminated;
        _tty = [NSString stringWithUTF8String:tty] ?: @"";
        _haveWaited = NO;
        _callbacks = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    if (_fd >= 0) {
        close(_fd);
        _fd = -1;
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p pid=%@ fd=%@>", NSStringFromClass(self.class),
            self, @(self.pid), @(self.fd)];
}

- (void)prepareForHandoff {
    [_client handoffChild:self keepReading:YES];
}

- (void)closeFileDescriptor {
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        close(_fd);
        _fd = -1;
    }];
}

- (void)willWaitPreemptively {
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        assert(!_haveSentPreemptiveWait);
        _haveSentPreemptiveWait = YES;
        [self didTerminate];
    }];
}

- (void)setTerminationStatus:(int)status {
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        assert(_hasTerminated);
        _haveWaited = YES;
        _terminationStatus = status;
    }];
}

- (void)didTerminate {
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        _hasTerminated = YES;
    }];
}

- (BOOL)hasTerminated {
    __block BOOL result;
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        result = _hasTerminated;
    }];
    return result;
}

- (BOOL)haveWaited {
    __block BOOL result;
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        result = _haveWaited;
    }];
    return result;
}

- (BOOL)haveSentPreemptiveWait {
    __block BOOL result;
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        result = _haveSentPreemptiveWait;
    }];
    return result;
}

- (int)terminationStatus {
    __block BOOL result;
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        result = _terminationStatus;
    }];
    return result;
}

- (void)addWaitCallback:(iTermCallback<id, iTermResult<NSNumber *> *> *)callback {
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        [_callbacks addObject:callback];
    }];
}

- (void)invokeAllWaitCallbacks:(iTermResult<NSNumber *> *)status {
    __block NSArray<iTermCallback<id, iTermResult<NSNumber *> *> *> *callbacks;
    [_thread dispatchRecursiveSync:^(id _Nonnull state) {
        callbacks = [_callbacks copy];
        [_callbacks removeAllObjects];
    }];
    for (iTermCallback<id, iTermResult<NSNumber *> *> *callback in callbacks) {
        [callback invokeWithObject:status];
    }
}

@end
