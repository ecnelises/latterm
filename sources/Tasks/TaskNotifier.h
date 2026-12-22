// Task contract and signal-safe wakeup for the Swift I/O loop.

#import <Foundation/Foundation.h>

extern NSString *const kCoprocessStatusChangeNotification;

@class Coprocess;
@class MultiServerReplay;
@class PTYTask;

@protocol iTermTask<NSObject>

@property (nonatomic, readonly) int fd;

@property (nonatomic, readonly) pid_t pid;
@property (nonatomic, readonly) pid_t pidToWaitOn;

@property (nonatomic, readonly) BOOL hasCoprocess;
@property (nonatomic, strong) Coprocess *coprocess;

// Installed before registration, consumed on the notifier thread.
@property (nonatomic, strong) MultiServerReplay *pendingOutput;
@property (nonatomic, readonly) BOOL hasPendingOutput;
@property (nonatomic, readonly) BOOL wantsRead;
@property (nonatomic, readonly) BOOL wantsWrite;
@property (nonatomic, readonly) BOOL writeBufferHasRoom;
@property (nonatomic, readonly) BOOL hasBrokenPipe;
@property (atomic, readonly) BOOL sshIntegrationActive;

- (void)processRead;
- (void)processWrite;
// Called on any thread
- (void)brokenPipe;
- (void)writeTask:(NSData *)data coprocess:(BOOL)coprocess;
- (void)didRegister;

@end

// Installed once by the notifier. Only the write side is used by SIGCHLD.
int TaskNotifierCreateWakeupPipe(void);
void UnblockTaskNotifier(void);
