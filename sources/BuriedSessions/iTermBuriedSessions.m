//
//  iTermBuriedSessions.m
//  iTerm2
//
//  Created by George Nachman on 1/25/17.
//
//

#import "iTermBuriedSessions.h"

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermProfilePreferences.h"
#import "iTermRestorableSession.h"
#import "iTermTmuxWindowCache.h"
#import "iTermVariableScope.h"
#import "NSArray+iTerm.h"
#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "TmuxControllerRegistry.h"

NSString *const iTermSessionBuriedStateChangeTabNotification = @"iTermSessionBuriedStateChangeTabNotification";
NSString *const iTermBuriedSessionState = @"iTermBuriedSessionState";

@implementation iTermBuriedSessions {
    DetachedSessionStore *_store;
}

+ (instancetype)sharedInstance {
    static id instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _store = [[DetachedSessionStore alloc] init];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(tmuxWindowCacheDidChange:)
                                                     name:iTermTmuxWindowCacheDidChange
                                                   object:nil];
    }
    return self;
}

- (BOOL)swapSession:(PTYSession *)living withBuriedSession:(PTYSession *)buried {
    if (![_store replaceSession:buried withSession:living]) {
        return NO;
    }
    [self refresh:living];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBuriedStateChangeTabNotification
                                                        object:buried];
    return YES;
}

- (BOOL)detachSession:(PTYSession *)session removePane:(void (^NS_NOESCAPE)(void))removePane {
    id<iTermWindowController> windowController = (PseudoTerminal *)session.delegate.parentWindow;
    iTermRestorableSession *record = [windowController restorableSessionForSession:session];
    if (![_store detachSession:session record:record removePane:removePane]) {
        DLog(@"Cannot detach session without a restorable owner");
        return NO;
    }
    [session taskDidChangeAttachment:NO];
    [self refresh:session];
    return YES;
}

- (void)addRestorableSession:(iTermRestorableSession *)record forSession:(PTYSession *)session {
    if ([_store registerRecord:record]) {
        [self refresh:session];
    }
}

- (void)refresh:(PTYSession *)session {
    [self updateMenus];
    [NSApp invalidateRestorableState];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBuriedStateChangeTabNotification
                                                        object:session];
}

- (void)restoreSession:(PTYSession *)session {
    const BOOL restored = [_store restoreSession:session attachPane:^BOOL(iTermRestorableSession *record) {
        [self attachSession:session withRestorableSession:record];
        if (!session.delegate) {
            // The window could not be recreated. Leave the session findable
            // in the registry and keep its terminal running without a view.
            [session unbindBackgroundTextView];
            return NO;
        }
        return YES;
    }];
    if (restored) {
        [session taskDidChangeAttachment:YES];
        [self refresh:session];
    }
}

- (NSInteger)indexForTabForChannelSessionWithParent:(NSString *)parentGuid {
    PTYSession *parent = [[iTermController sharedInstance] sessionWithGUID:parentGuid];
    if (!parent) {
        return NSNotFound;
    }
    PseudoTerminal *term = [[iTermController sharedInstance] terminalWithSession:parent];
    if (!term) {
        return NSNotFound;
    }
    PTYTab *tab = [term tabForSession:parent];
    NSInteger i = term.tabs.count;
    if (tab) {
        i = [term.tabs indexOfObject:tab];
        if (i == NSNotFound) {
            i = term.tabs.count;
        }
    }
    return i;
}

- (void)attachSession:(PTYSession *)session withRestorableSession:(iTermRestorableSession *)restorableSession {
    RLog(@"Restore %@", session);
    [session disinter];
    DLog(@"Look for terminal with guid %@", restorableSession.terminalGuid);
    PseudoTerminal *term = [[iTermController sharedInstance] terminalWithGuid:restorableSession.terminalGuid];
    if (term) {
        DLog(@"Found it. Look for tab with unique id %@", @(restorableSession.tabUniqueId));
        // Reuse an existing window
        PTYTab *tab = [term tabWithUniqueId:restorableSession.tabUniqueId];
        if (restorableSession.group == kiTermRestorableSessionGroupChannel) {
            const NSInteger i = [self indexForTabForChannelSessionWithParent:restorableSession.channelParentGuid];
            if (i != NSNotFound) {
                [term insertSession:session atIndex:[term numberOfTabs]];
                [[term currentTab] numberOfSessionsDidChange];
            } else {
                [term addRevivedSession:restorableSession.sessions[0]];
            }
        } else if (tab) {
            DLog(@"Found it. Re-create the tab.");
            // Add to existing tab by destroying and recreating it.
            [term recreateTab:tab
              withArrangement:restorableSession.arrangement
                     sessions:restorableSession.sessions
                       revive:NO];
        } else {
            RLog(@"The tab doesn't exist. Create a new tab and add the session to it");
            // Create a new tab and add the session to it.
            [term addRevivedSession:restorableSession.sessions[0]];
        }
    } else {
        // Create a new term and add the session to it.
        RLog(@"Failed to find the terminal by uid. Create a new window and add the session to it.");
        term = [[iTermController sharedInstance] reviveSession:restorableSession.sessions[0]
                                           inNewWindowWithType:restorableSession.windowType
                                               savedWindowType:restorableSession.savedWindowType
                                                    percentage:restorableSession.percentage
                                                        screen:restorableSession.screen
                                                  terminalGuid:restorableSession.terminalGuid];
        if (term) {
            // Restorable-state extras stay here: the shared revive
            // helper only handles the create/add/fit sequence.
            if (restorableSession.windowTitle) {
                [term.scope setValue:restorableSession.windowTitle
                    forVariableNamed:iTermVariableKeyWindowTitleOverrideFormat];
            }
            if (restorableSession.windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
                [term delayedEnterFullscreen];
            }
        }
    }
}

- (NSArray<PTYSession *> *)buriedSessions {
    return _store.sessions;
}

- (NSArray<NSDictionary *> *)restorableState {
    return [_store.records mapWithBlock:^id(iTermRestorableSession *anObject) {
        return [anObject restorableState];
    }];
}

- (void)restoreFromState:(NSArray<NSDictionary *> *)state {
    for (NSDictionary *dict in state) {
        iTermRestorableSession *restorable = [[iTermRestorableSession alloc] initWithRestorableState:dict];
        if (restorable && [_store registerRecord:restorable]) {
            for (PTYSession *session in restorable.sessions) {
                if (session.abortBury) {
                    [self restoreSession:session];
                }
            }
        }
    }
    [self updateMenus];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBuriedStateChangeTabNotification object:nil];
}

- (void)setMenus:(NSArray<NSMenu *> *)menus {
    _menus = [menus copy];
    [self updateMenus];
}

- (void)updateMenus {
    for (NSMenu *menu in _menus) {
        [self updateMenu:menu];
    }
}

- (void)updateMenu:(NSMenu *)menu {
    if (!menu) {
        return;
    }
    BOOL needsSeparator = NO;
    [menu removeAllItems];
    for (PTYSession *session in [[iTermBuriedSessions sharedInstance] buriedSessions]) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[session.name removingHTMLFromTabTitleIfNeeded]
                                                      action:@selector(disinter:)
                                               keyEquivalent:@""];
        item.representedObject = session;
        item.target = self;
        [menu addItem:item];
        needsSeparator = YES;
    }

    for (iTermTmuxWindowCacheWindowInfo *window in [[iTermTmuxWindowCache sharedInstance] hiddenWindows]) {
        if (needsSeparator) {
            needsSeparator = NO;
            [menu addItem:[NSMenuItem separatorItem]];
        }

        NSString *clientName = [window.clientName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (!clientName.length) {
            clientName = @"tmux";
        }
        NSString *title = [NSString stringWithFormat:@"%@%@ — %@", [iTermAdvancedSettingsModel tmuxTitlePrefix], clientName, window.name];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                      action:@selector(disinterTmuxWindow:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = window;
        [menu addItem:item];
    }

    [[menu.supermenu.itemArray objectPassingTest:^BOOL(NSMenuItem *element, NSUInteger index, BOOL *stop) {
        return element.submenu == menu;
    }] setEnabled:menu.itemArray.count > 0];
}

- (void)disinter:(NSMenuItem *)menuItem {
    PTYSession *session = menuItem.representedObject;
    [[iTermBuriedSessions sharedInstance] restoreSession:session];
}

// TODO: Remember the affinities and the profile.
- (void)disinterTmuxWindow:(NSMenuItem *)menuItem {
    iTermTmuxWindowCacheWindowInfo *window = menuItem.representedObject;
    TmuxController *controller =
        [[TmuxControllerRegistry sharedInstance] controllerForClient:window.clientName];
    [controller openWindowWithId:window.windowNumber
                     intentional:YES
                         profile:controller.sharedProfile];

}

- (void)terminateAll {
    RLog(@"terminateAll");
    for (PTYSession *session in _store.sessions) {
        if (!session.isTmuxClient) {
            [session terminate];
        }
    }
}

#pragma mark - tmux

- (void)tmuxWindowCacheDidChange:(NSNotification *)notification {
    [self updateMenus];
}

@end
