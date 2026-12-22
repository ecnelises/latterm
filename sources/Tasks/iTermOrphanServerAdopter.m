//
//  iTermOrphanServerAdopter.m
//  iTerm2
//
//  Created by George Nachman on 6/7/15.
//
//

#import "iTermOrphanServerAdopter.h"

#import "DebugLogging.h"
#import "NSApplication+iTerm.h"
#import "NSArray+iTerm.h"
#import "PseudoTerminal.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermController.h"
#import "iTermFileDescriptorSocketPath.h"
#import "iTermMultiServerConnection.h"
#import "iTermMultiServerJobManager.h"
#import "iTermSessionFactory.h"
#import "iTermSessionLauncher.h"
#import "iTerm2SharedARC-Swift.h"

@implementation iTermOrphanServerAdopter {
    NSArray<NSString *> *_pathsOfOrphanedMonoServers;
    NSArray<NSNumber *> *_multiServerNumbers;
    dispatch_group_t _group;
    __weak PseudoTerminal *_window;
}

+ (instancetype)sharedInstance {
    static id instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

static void iTermOrphanServerAdopterFindMonoServers(void (^completion)(NSArray<NSString *> *)) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *dir = [NSString stringWithUTF8String:iTermFileDescriptorDirectory()];
        NSString *prefix = [NSString stringWithUTF8String:iTermFileDescriptorSocketNamePrefix()];
        NSArray<NSString *> *array = [MultiServerSocketPaths dedicatedSocketsInDirectory:dir prefix:prefix];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(array);
        });
    });
}

- (instancetype)init {
    if (![iTermAdvancedSettingsModel runJobsInServers]) {
        return nil;
    }
    if ([[NSApplication sharedApplication] isRunningUnitTests]) {
        return nil;
    }
    self = [super init];
    if (self) {
        _group = dispatch_group_create();
        if ([iTermMultiServerJobManager available]) {
            dispatch_group_enter(_group);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                NSArray<NSNumber *> *numbers = MultiServerSocketPaths.current.socketNumbers;
                dispatch_async(dispatch_get_main_queue(), ^{
                    DLog(@"Found job server sockets %@", numbers);
                    self->_multiServerNumbers = numbers;
                    dispatch_group_leave(self->_group);
                });
            });
        }
        dispatch_group_enter(_group);
        iTermOrphanServerAdopterFindMonoServers(^(NSArray<NSString *> *paths) {
            RLog(@"Have found monoservers at %@", paths);
            self->_pathsOfOrphanedMonoServers = paths;
            dispatch_group_leave(self->_group);
        });
    }
    return self;
}

- (void)removePath:(NSString *)path {
    _pathsOfOrphanedMonoServers = [_pathsOfOrphanedMonoServers arrayByRemovingObject:path];
}

- (void)openWindowWithOrphansWithCompletion:(void (^)(void))completion {
    DLog(@"openWindowWithOrphansWithCompletion");
    dispatch_group_notify(_group, dispatch_get_main_queue(), ^{
        // Buried and workgroup sessions may still be claiming their jobs.
        [PTYSessionRestoration afterPendingLookups:^{
            [self reallyOpenWindowWithOrphansWithCompletion:completion];
        }];
    });
}

- (void)reallyOpenWindowWithOrphansWithCompletion:(void (^)(void))completion {
    DLog(@"Orphan adoption beginning");
    dispatch_group_t group = dispatch_group_create();
    for (NSString *path in _pathsOfOrphanedMonoServers) {
        dispatch_group_enter(group);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self adoptMonoServerOrphanWithPath:path completion:^(PTYSession *session) {
                dispatch_group_leave(group);
            }];
        });
    }
    for (NSNumber *number in _multiServerNumbers) {
        dispatch_group_enter(group);
        [self enqueueAdoptionsOfMultiServerOrphansOnSocket:number.intValue completion:^{
            dispatch_group_leave(group);
        }];
    }
    if (completion) {
        dispatch_group_notify(group, dispatch_get_main_queue(), completion);
    }
}

- (void)adoptMonoServerOrphanWithPath:(NSString *)filename completion:(void (^)(PTYSession *))completion {
    RLog(@"Try to connect to orphaned server at %@", filename);
    pid_t pid = iTermFileDescriptorProcessIdFromPath(filename.UTF8String);
    id<iTermOrphanServerAdopterDelegate> delegate = self.delegate;
    if (pid < 0 || !delegate) {
        DLog(@"Skipping orphan server at %@", filename);
        completion(nil);
        return;
    }

    iTermFileDescriptorServerConnection serverConnection = iTermFileDescriptorClientRun(pid);
    if (serverConnection.ok) {
        DLog(@"Restore it");
        iTermGeneralServerConnection generalConnection = {
            .type = iTermGeneralServerConnectionTypeMono,
            .mono = serverConnection
        };
        [delegate orphanServerAdopterOpenSessionForConnection:generalConnection
                                                     inWindow:_window
                                                   completion:^(PTYSession *session) {
            assert(dispatch_queue_get_label(dispatch_get_main_queue()) == dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL));
            if (!self->_window) {
                self->_window = [[iTermController sharedInstance] terminalWithSession:session];
            }
            completion(session);
        }];
    } else {
        RLog(@"Failed: %s", serverConnection.error);
        completion(nil);
    }
}

- (void)enqueueAdoptionsOfMultiServerOrphansOnSocket:(int)number completion:(void (^)(void))completion {
    [iTermMultiServerConnection getConnectionForSocketNumber:number
                                            createIfPossible:NO
                                                    callback:[iTermThread.main newCallbackWithBlock:^(iTermMainThreadState *state, iTermResult<iTermMultiServerConnection *> *result) {
        [result handleObject:^(iTermMultiServerConnection * _Nonnull connection) {
            [self didEstablishMultiserverConnection:connection
                                       socketNumber:number
                                              state:state
                                         completion:completion];
        } error:^(NSError * _Nonnull error) {
            DLog(@"Orphan server adopter could not connect to socket %@", @(number));
            completion();
        }];
    }]];
}

- (void)didEstablishMultiserverConnection:(iTermMultiServerConnection *)connection
                             socketNumber:(NSInteger)number
                                    state:(iTermMainThreadState *)state
                               completion:(void (^)(void))completion {
    dispatch_group_t group = dispatch_group_create();

    id<iTermOrphanServerAdopterDelegate> delegate = self.delegate;
    if (!delegate) {
        completion();
        return;
    }
    NSArray<MultiServerChild *> *children = [connection.unattachedChildren copy];
    for (MultiServerChild *child in children) {
        iTermGeneralServerConnection generalConnection = {
            .type = iTermGeneralServerConnectionTypeMulti,
            .multi = {
                .pid = child.pid,
                .launchID = child.launchID,
                .number = number
            }
        };
        dispatch_group_enter(group);
        RLog(@"Orphan server adopter wants to open session for pid %@ on socket %@", @(child.pid), @(number));
        [delegate orphanServerAdopterOpenSessionForConnection:generalConnection
                                                     inWindow:self->_window
                                                   completion:^(PTYSession *session) {
            if (!self->_window) {
                self->_window = [[iTermController sharedInstance] terminalWithSession:session];
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), completion);
}

- (void)adoptPartialAttachments:(NSArray<id<iTermPartialAttachment>> *)partialAttachments {
    [partialAttachments enumerateObjectsUsingBlock:^(id<iTermPartialAttachment> obj, NSUInteger idx, BOOL *stop) {
        // A daemon reply can also be a failed lookup or an already reaped job.
        if (!obj.partialResult.shouldRegister) {
            return;
        }
        [self.delegate orphanServerAdopterOpenSessionForPartialAttachment:obj
                                                                 inWindow:self->_window
                                                          completion:^(PTYSession *session) {
            if (!self->_window) {
                self->_window = [[iTermController sharedInstance] terminalWithSession:session];
            }
        }];
    }];
}

#pragma mark - Properties

- (BOOL)haveOrphanServers {
    return _pathsOfOrphanedMonoServers.count > 0 || _multiServerNumbers.count > 0;
}

@end

