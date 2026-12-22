//
//  TaskNotifier.m
//  iTerm
//
//  Created by George Nachman on 12/27/13.
//
//

#import "TaskNotifier.h"
#import "Coprocess.h"
#import "DebugLogging.h"

#include <sys/time.h>
#include <sys/select.h>

#define PtyTaskDebugLog(args...)

NSString *const kCoprocessStatusChangeNotification = @"kCoprocessStatusChangeNotification";

static int unblockPipeR;
static int unblockPipeW;

@implementation TaskNotifier
{
    NSMutableArray<id<iTermTask>> *_tasks;
    // Set to true when an element of '_tasks' was modified
    BOOL tasksChanged;
    // Protects '_tasks' and 'tasksChanged'.
    NSRecursiveLock *tasksLock;

    // A set of NSNumber*s holding pids of tasks that need to be wait()ed on
    NSMutableSet* deadpool;
}


+ (instancetype)sharedInstance {
    static id instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[self alloc] init];
        [NSThread detachNewThreadSelector:@selector(run)
                                 toTarget:instance
                               withObject:nil];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        deadpool = [[NSMutableSet alloc] init];
        _tasks = [[NSMutableArray alloc] init];
        tasksLock = [[NSRecursiveLock alloc] init];
        tasksChanged = NO;

        unblockPipeR = unblockPipeW = -1;
        int unblockPipe[2];
        if (pipe(unblockPipe) != 0) {
            return nil;
        }
        // Set close-on-exec and non-blocking on both sides of the pipe.
        for (int i = 0; i < 2; i++) {
            int flags;
            flags = fcntl(unblockPipe[i], F_GETFD);
            fcntl(unblockPipe[i], F_SETFD, flags | FD_CLOEXEC);
            fcntl(unblockPipe[i], F_SETFL, O_NONBLOCK);
        }
        unblockPipeR = unblockPipe[0];
        unblockPipeW = unblockPipe[1];
    }
    return self;
}

- (void)dealloc {
    if (unblockPipeR >= 0) close(unblockPipeR);
    if (unblockPipeW >= 0) close(unblockPipeW);
}

- (void)registerTask:(id<iTermTask>)task {
    PtyTaskDebugLog(@"registerTask: lock\n");
    [tasksLock lock];
    PtyTaskDebugLog(@"Add task at %p\n", (void*)task);
    [_tasks addObject:task];
    PtyTaskDebugLog(@"There are now %lu tasks\n", (unsigned long)_tasks.count);
    tasksChanged = YES;
    PtyTaskDebugLog(@"registerTask: unlock\n");
    [tasksLock unlock];
    [self unblock];

    __weak __typeof(task) weakTask = task;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakTask didRegister];
    });
}

- (void)deregisterTask:(id<iTermTask>)task {
    PtyTaskDebugLog(@"deregisterTask: lock\n");
    [tasksLock lock];
    PtyTaskDebugLog(@"Begin remove task %p\n", (void*)task);
    PtyTaskDebugLog(@"Add %d to deadpool", [task pid]);
    pid_t pidToWaitOn = task.pidToWaitOn;
    if (pidToWaitOn > 0) {
        [deadpool addObject:@(pidToWaitOn)];
    }
    if ([task hasCoprocess]) {
        [deadpool addObject:@([[task coprocess] pid])];
    }
    [_tasks removeObject:task];
    tasksChanged = YES;
    PtyTaskDebugLog(@"End remove task %p. There are now %lu tasks.\n",
                    (void *)task,
                    (unsigned long)[_tasks count]);
    PtyTaskDebugLog(@"deregisterTask: unlock\n");
    [tasksLock unlock];
    [self unblock];
}

// NB: This is currently used for coprocesses.
- (void)waitForPid:(pid_t)pid {
    [tasksLock lock];
    [deadpool addObject:@(pid)];
    [tasksLock unlock];
    [self unblock];
}

- (void)unblock {
    UnblockTaskNotifier();
}

void UnblockTaskNotifier(void) {
    // This is called in a signal handler and must only call functions listed
    // as safe in sigaction(2)'s man page.
    char dummy = 0;
    write(unblockPipeW, &dummy, 1);
}

- (BOOL)handleReadOnFileDescriptor:(int)fd task:(id<iTermTask>)task fdSet:(fd_set *)fdSet {
    if (FD_ISSET(fd, fdSet) || (task.pendingOutput && task.wantsRead)) {
        PtyTaskDebugLog(@"run/processRead: unlock");
        [tasksLock unlock];
        [task processRead];
        PtyTaskDebugLog(@"run/processRead: lock");
        [tasksLock lock];
        if (tasksChanged) {
            PtyTaskDebugLog(@"Restart iteration\n");
            tasksChanged = NO;
            return YES;
        }
    }
    return NO;
}

- (BOOL)handleWriteOnFileDescriptor:(int)fd task:(id<iTermTask>)task fdSet:(fd_set *)fdSet {
    if (FD_ISSET(fd, fdSet)) {
        PtyTaskDebugLog(@"run/processWrite: unlock");
        [tasksLock unlock];
        [task processWrite];
        PtyTaskDebugLog(@"run/processWrite: lock");
        [tasksLock lock];
        if (tasksChanged) {
            PtyTaskDebugLog(@"Restart iteration\n");
            tasksChanged = NO;
            return YES;
        }
    }
    return NO;
}

- (BOOL)handleErrorOnFileDescriptor:(int)fd task:(id<iTermTask>)task fdSet:(fd_set *)fdSet {
    if (FD_ISSET(fd, fdSet)) {
        PtyTaskDebugLog(@"run/brokenPipe: unlock");
        [tasksLock unlock];
        // brokenPipe will call deregisterTask and add the pid to
        // deadpool.
        [task brokenPipe];
        PtyTaskDebugLog(@"run/brokenPipe: lock");
        [tasksLock lock];
        if (tasksChanged) {
            PtyTaskDebugLog(@"Restart iteration\n");
            tasksChanged = NO;
            return YES;
        }
    }
    return NO;
}

- (void)handleReadOnFileDescriptor:(int)fd
                              task:(id<iTermTask>)task
                     withCoprocess:(Coprocess *)coprocess
                             fdSet:(fd_set *)fdSet {
    if (![coprocess eof] && FD_ISSET(fd, fdSet)) {
        PtyTaskDebugLog(@"Reading from coprocess");
        [coprocess read];
        [task writeTask:coprocess.inputBuffer coprocess:YES];
        [coprocess.inputBuffer setLength:0];
    }
}

- (void)handleErrorOnFileDescriptor:(int)fd
                      withCoprocess:(Coprocess *)coprocess
                              fdSet:(fd_set *)fdSet {
    if (FD_ISSET(fd, fdSet)) {
        PtyTaskDebugLog(@"EOF on coprocess %@", coprocess);
        coprocess.eof = YES;
    }
}

- (void)handleWriteOnFileDescriptor:(int)coprocessWriteFd
                      withCoprocess:(Coprocess *)coprocess
                              fdSet:(fd_set *)fdSet {
    if (FD_ISSET(coprocessWriteFd, fdSet)) {
        if (![coprocess eof]) {
            PtyTaskDebugLog(@"Write to coprocess %@", coprocess);
            [coprocess write];
        }
    }
}

- (void)run {
    fd_set rfds;
    fd_set wfds;
    fd_set efds;
    int highfd;
    for (;;) {
        BOOL replaying = NO;
        @autoreleasepool {
            FD_ZERO(&rfds);
            FD_ZERO(&wfds);
            FD_ZERO(&efds);

            // Unblock pipe to interrupt select() whenever a PTYTask register/unregisters
            highfd = unblockPipeR;
            FD_SET(unblockPipeR, &rfds);

            // Add all the PTYTask pipes
            PtyTaskDebugLog(@"run1: lock");
            [tasksLock lock];
            PtyTaskDebugLog(@"Begin cleaning out dead tasks");
            NSMutableArray<id<iTermTask>> *tasksToDeregister = [NSMutableArray array];
            for (id<iTermTask> theTask in _tasks) {
                if ([theTask fd] < 0) {
                    PtyTaskDebugLog(@"Deregister dead task %@\n", theTask);
                    [tasksToDeregister addObject:theTask];
                }
            }
            for (id<iTermTask> theTask in tasksToDeregister) {
                [self deregisterTask:theTask];
            }

            if ([deadpool count] > 0) {
                // waitpid() on pids that we think are dead or will be dead soon.
                NSMutableSet* newDeadpool = [NSMutableSet setWithCapacity:[deadpool count]];
                for (NSNumber* pid in deadpool) {
                    if ([pid intValue] < 0) {
                        continue;
                    }
                    int statLoc;
                    PtyTaskDebugLog(@"wait on %d", [pid intValue]);
                    pid_t waitresult = waitpid([pid intValue], &statLoc, WNOHANG);
                    if (waitresult == 0) {
                        // the process is not yet dead, so put it back in the pool
                        [newDeadpool addObject:pid];
                    } else if (waitresult < 0) {
                        if (errno != ECHILD) {
                            PtyTaskDebugLog(@"  wait failed with %d (%s), adding back to deadpool", errno, strerror(errno));
                            [newDeadpool addObject:pid];
                        } else {
                            PtyTaskDebugLog(@"  wait failed with ECHILD, I guess we already waited on it.");
                        }
                    }
                }
                deadpool = newDeadpool;
            }

            // Figure out the file descriptors to select on.
            PtyTaskDebugLog(@"Begin enumeration over %lu tasks\n", (unsigned long)[_tasks count]);
            for (id<iTermTask> task in _tasks) {
                PtyTaskDebugLog(@"Got task %@\n", task);
                int fd = [task fd];
                if (fd < 0) {
                    PtyTaskDebugLog(@"Task has fd of %d\n", fd);
                } else {
                    // PtyTaskDebugLog(@"Select on fd %d\n", fd);
                    if (fd > highfd) {
                        highfd = fd;
                    }
                    if (task.pendingOutput) {
                        // Do not select on a replaying PTY, even for EOF.
                        // A paused task waits for an explicit wakeup.
                        replaying |= task.wantsRead;
                    } else {
                        if ([task wantsRead]) {
                            FD_SET(fd, &rfds);
                        }
                        if ([task wantsWrite]) {
                            FD_SET(fd, &wfds);
                        }
                        FD_SET(fd, &efds);
                    }
                }

                @synchronized (task) {
                    Coprocess *coprocess = [task coprocess];
                    if (coprocess) {
                        if ([coprocess wantToRead] && [task writeBufferHasRoom]) {
                            int rfd = [coprocess readFileDescriptor];
                            if (rfd > highfd) {
                                highfd = rfd;
                            }
                            FD_SET(rfd, &rfds);
                        }
                        if ([coprocess wantToWrite]) {
                            int wfd = [coprocess writeFileDescriptor];
                            if (wfd > highfd) {
                                highfd = wfd;
                            }
                            FD_SET(wfd, &wfds);
                        }
                        if (![coprocess eof]) {
                            int rfd = [coprocess readFileDescriptor];
                            if (rfd > highfd) {
                                highfd = rfd;
                            }
                            FD_SET(rfd, &efds);
                        }
                    }
                }
            }

            PtyTaskDebugLog(@"run1: unlock");
            [tasksLock unlock];
        }
        @autoreleasepool {
            // Service ready descriptors alongside bounded in-memory replay.
            struct timeval immediate = { 0, 0 };
            const int ready = select(highfd+1, &rfds, &wfds, &efds, replaying ? &immediate : NULL);
            if (ready < 0 || (!ready && !replaying)) {
                // A task can close its descriptor on the main thread between the
                // snapshot and select. Rebuild the sets after interruptions or errors.
                continue;
            }

            // Interrupted?
            if (FD_ISSET(unblockPipeR, &rfds)) {
                char dummy[32];
                do {
                    read(unblockPipeR, dummy, sizeof(dummy));
                } while (errno != EAGAIN);
            }

            // Check for read events on PTYTask pipes
            PtyTaskDebugLog(@"run2: lock");
            [tasksLock lock];
            PtyTaskDebugLog(@"Iterating over %lu tasks\n", (unsigned long)_tasks.count);
            NSMutableSet *handledFds = [NSMutableSet setWithCapacity:256];
            NSEnumerator *iter = [_tasks objectEnumerator];
            BOOL notifyOfCoprocessChange = NO;

            NS_VALID_UNTIL_END_OF_SCOPE id<iTermTask> task;
            while ((task = [iter nextObject])) {
                PtyTaskDebugLog(@"Got task %@\n", task);
                int fd = [task fd];

                if (fd >= 0) {
                    // This is mostly paranoia, but if two threads
                    // end up with the same fd (because one closed
                    // and there was a race condition) then trying
                    // to read twice would hang.

                    if ([handledFds containsObject:@(fd)]) {
                        PtyTaskDebugLog(@"Duplicate fd %d", fd);
                        continue;
                    }
                    [handledFds addObject:@(fd)];

                    if ([self handleReadOnFileDescriptor:fd task:task fdSet:&rfds]) {
                        iter = [_tasks objectEnumerator];
                    }
                    if ([self handleWriteOnFileDescriptor:fd task:task fdSet:&wfds]) {
                        iter = [_tasks objectEnumerator];
                    }
                    if ([self handleErrorOnFileDescriptor:fd task:task fdSet:&efds]) {
                        iter = [_tasks objectEnumerator];
                    }
                    // Move input around between coprocess and main process.
                    if ([task fd] >= 0 && ![task hasBrokenPipe]) {  // Make sure the pipe wasn't just broken.
                        @synchronized (task) {
                            Coprocess *coprocess = [task coprocess];
                            if (coprocess) {
                                fd = [coprocess readFileDescriptor];
                                if ([handledFds containsObject:@(fd)]) {
                                    NSLog(@"Duplicate fd %d", fd);
                                    continue;
                                }
                                [handledFds addObject:@(fd)];

                                [self handleReadOnFileDescriptor:fd task:task withCoprocess:coprocess fdSet:&rfds];
                                [self handleErrorOnFileDescriptor:fd withCoprocess:coprocess fdSet:&efds];

                                // Handle writes
                                int coprocessWriteFd = [coprocess writeFileDescriptor];
                                if ([handledFds containsObject:@(coprocessWriteFd)]) {
                                    NSLog(@"Duplicate fd %d", coprocessWriteFd);
                                    continue;
                                }
                                [handledFds addObject:@(coprocessWriteFd)];
                                [self handleWriteOnFileDescriptor:coprocessWriteFd withCoprocess:coprocess fdSet:&wfds];

                                if ([coprocess eof]) {
                                    [deadpool addObject:@([coprocess pid])];
                                    [coprocess terminate];
                                    [task setCoprocess:nil];
                                    notifyOfCoprocessChange = YES;
                                }
                            }
                        }
                    }
                }
            }

            PtyTaskDebugLog(@"run3: unlock");
            [tasksLock unlock];
            if (notifyOfCoprocessChange) {
                [self performSelectorOnMainThread:@selector(notifyCoprocessChange)
                                       withObject:nil
                                    waitUntilDone:YES];
            }
        }
    }
}

// This is run in the main thread.
- (void)notifyCoprocessChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:kCoprocessStatusChangeNotification
                                                        object:nil];
}

- (void)lock {
    [tasksLock lock];
}

- (void)unlock {
    [tasksLock unlock];
}

@end
