//
//  TmuxWindowsTable.h
//  iTerm
//
//  Created by George Nachman on 12/25/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "FutureMethods.h"

extern NSString *kWindowPasteboardType;

@protocol TmuxWindowsTableProtocol <NSObject>

- (void)reloadWindows;
- (void)renameWindowWithId:(int)windowId toName:(NSString *)newName;
- (void)unlinkWindowWithId:(int)windowId;
- (void)addWindow;
- (void)showWindowsWithIds:(NSArray *)windowIds inTabs:(BOOL)inTabs;
- (void)hideWindowWithId:(int)windowId;
- (BOOL)haveSelectedSession;
- (BOOL)currentSessionSelected;
- (BOOL)haveOpenWindowWithId:(int)windowId;
- (NSNumber *)selectedSessionNumber;
- (void)tmuxWindowsTableDidSelectWindowWithId:(int)windowId;

@end

@interface TmuxWindowsTable : NSObject <NSTableViewDelegate, NSTableViewDataSource, NSSearchFieldDelegate>

@property (nonatomic, assign) id<TmuxWindowsTableProtocol> delegate;

- (void)setWindows:(NSArray *)windows;
- (void)setNameOfWindowWithId:(int)wid to:(NSString *)newName;
- (NSArray<NSString *> *)names;
- (void)updateEnabledStateOfButtons;
- (void)reloadData;
- (void)attachTableView:(NSTableView *)tableView
            searchField:(NSSearchField *)searchField
        addWindowButton:(NSButton *)addWindowButton
     removeWindowButton:(NSButton *)removeWindowButton
       openInTabsButton:(NSButton *)openInTabsButton
    openInWindowsButton:(NSButton *)openInWindowsButton
       hideWindowButton:(NSButton *)hideWindowButton;

#pragma mark Interface Builder actions

- (IBAction)addWindow:(id)sender;
- (IBAction)removeWindow:(id)sender;
- (IBAction)showInWindows:(id)sender;
- (IBAction)showInTabs:(id)sender;
- (IBAction)hideWindow:(id)sender;

@end
