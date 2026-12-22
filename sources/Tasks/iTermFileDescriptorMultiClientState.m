//
//  iTermFileDescriptorMultiClientState.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/20.
//

#import "iTermFileDescriptorMultiClientState.h"

#import "iTerm2SharedARC-Swift.h"

@implementation iTermFileDescriptorMultiClientState
@synthesize children = _children, pendingLaunches = _pendingLaunches;
@synthesize transport = _transport, serverPID = _serverPID;
@synthesize daemonProcessSource = _daemonProcessSource;

- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    self = [super initWithQueue:queue];
    if (self) {
        _children = [NSMutableArray array];
        _pendingLaunches = [NSMutableDictionary dictionary];
        _transport = [[MultiServerTransport alloc] initWithQueue:queue];
        _serverPID = -1;
    }
    return self;
}

- (MultiServerTransport *)transport {
    [self check];
    return _transport;
}

- (NSMutableArray *)children {
    [self check];
    return _children;
}

- (NSMutableDictionary *)pendingLaunches {
    [self check];
    return _pendingLaunches;
}

- (dispatch_source_t)daemonProcessSource {
    [self check];
    return _daemonProcessSource;
}

- (void)setDaemonProcessSource:(dispatch_source_t)source {
    [self check];
    _daemonProcessSource = source;
}

- (pid_t)serverPID {
    [self check];
    return _serverPID;
}

- (void)setServerPID:(pid_t)serverPID {
    [self check];
    _serverPID = serverPID;
}

@end
