//
//  iTermRestorableStateSQLite.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/28/20.
//

#import <Foundation/Foundation.h>

#import "iTermEncoderAdapter.h"
#import "iTermGraphEncoder.h"
#import "iTermRestorableStateRestorer.h"
#import "iTermRestorableStateSaver.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermEncoderGraphRecord;

@interface iTermRestorableStateSQLite : NSObject<iTermRestorableStateRestorer, iTermRestorableStateSaver>

@property (nonatomic, weak) id<iTermRestorableStateRestoring, iTermRestorableStateSaving> delegate;
@property (nonatomic) BOOL needsSave;

- (instancetype)initWithURL:(NSURL *)url
                      erase:(BOOL)erase NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Unlike the ordinary save's acceptance flag, this reports the committed
// revision, or nil if the store could not publish this specific snapshot.
- (void)saveCheckpointWithCompletion:(void (^)(iTermEncoderGraphRecord * _Nullable record))completion;

@end

NS_ASSUME_NONNULL_END
