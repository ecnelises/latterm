//
//  iTermMultiServerJobManager.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 11/25/19.
//

#import <Foundation/Foundation.h>
#import "PTYTask.h"

NS_ASSUME_NONNULL_BEGIN

// The shared connection owns the server inventory and serial client queue.
// Each task's job manager retains one claimed child. The child owns its
// descriptor and refers weakly to the client for replay and handoff.

@interface iTermMultiServerJobManager : NSObject<iTermJobManager>

- (void)prepareForHandoff;

- (void)asyncPartialAttachToServer:(iTermGeneralServerConnection)serverConnection
                     withProcessID:(NSNumber *)pid
                        completion:(void (^)(id<iTermJobManagerPartialResult> result))completion;

@end

NS_ASSUME_NONNULL_END
