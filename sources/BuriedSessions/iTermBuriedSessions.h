//
//  iTermBuriedSessions.h
//  iTerm2
//
//  Created by George Nachman on 1/25/17.
//
//

#import <Cocoa/Cocoa.h>

@class PTYSession;
@class iTermRestorableSession;

extern NSString *const iTermSessionBuriedStateChangeTabNotification;
extern NSString *const iTermBuriedSessionState;

@interface iTermBuriedSessions : NSObject
@property (nonatomic, strong) NSArray<NSMenu *> *menus;

+ (instancetype)sharedInstance;

- (void)restoreFromState:(NSArray<NSDictionary *> *)state;

- (BOOL)detachSession:(PTYSession *)session removePane:(void (^NS_NOESCAPE)(void))removePane;
- (void)addRestorableSession:(iTermRestorableSession *)restorableSession
                  forSession:(PTYSession *)sessionToBury;

- (void)restoreSession:(PTYSession *)session;
- (NSArray<PTYSession *> *)buriedSessions;
- (NSArray<NSDictionary *> *)restorableState;
- (void)updateMenus;
- (void)terminateAll;
- (BOOL)swapSession:(PTYSession *)living withBuriedSession:(PTYSession *)buried;

@end
