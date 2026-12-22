//
//  VT100ScreenState+Private.h
//  iTerm2
//
//  Created by George Nachman on 12/28/21.
//

#import "VT100ScreenMutableState.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *VT100ScreenTerminalStateKeyVT100Terminal;
extern NSString *VT100ScreenTerminalStateKeySavedColors;
extern NSString *VT100ScreenTerminalStateKeyTabStops;
extern NSString *VT100ScreenTerminalStateKeyLineDrawingCharacterSets;
extern NSString *VT100ScreenTerminalStateKeyRemoteHost;
extern NSString *VT100ScreenTerminalStateKeyPath;

// Returns a row from the grid or materializes a scrollback row into destination.
// The caller owns both backing stores. The returned pointer stays valid until
// the grid or destination changes.
const screen_char_t * _Nonnull VT100ScreenReadRow(int index,
                                                  id<LineBufferRowReading> _Nonnull history,
                                                  id<VT100GridReading> _Nonnull grid,
                                                  NSMutableData * _Nonnull destination);

@class iTermFoldMark;

@interface VT100ScreenState() <VT100ScreenMutableState> {
@protected
    VT100Grid *_primaryGrid;
    VT100Grid * _Nullable _altGrid;
}
- (instancetype _Nonnull)initForMutationOnQueue:(dispatch_queue_t _Nonnull)queue;
- (instancetype _Nonnull)initWithState:(VT100ScreenMutableState * _Nonnull)source
                           predecessor:(VT100ScreenState * _Nullable)predecessor;
- (NSArray<iTermFoldMark *> *)foldMarksInRange:(NSRange)absLineRange max:(NSUInteger)maxCount;

@end

NS_ASSUME_NONNULL_END
