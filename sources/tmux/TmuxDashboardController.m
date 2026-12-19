//
//  TmuxDashboardController.m
//  iTerm
//
//  Created by George Nachman on 12/23/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

#import "TmuxDashboardController.h"

#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "iTermInitialDirectory.h"
#import "iTermNotificationCenter.h"
#import "iTermPreferenceDidChangeNotification.h"
#import "iTermPreferences.h"
#import "iTermUserDefaults.h"
#import "iTermVariableScope.h"
#import "iTermVariableScope+Global.h"
#import "TmuxSessionsTable.h"
#import "TmuxController.h"
#import "iTerm2SharedARC-Swift.h"
#import "TmuxControllerRegistry.h"
#import "PTYTab.h"
#import "PseudoTerminal.h"

@interface TmuxDashboardController ()<NSControlTextEditingDelegate, NSTextFieldDelegate>

- (void)tmuxControllerDetached:(NSNotification *)notification;
- (TmuxController *)tmuxController;

@end

@implementation TmuxDashboardController {
    IBOutlet TmuxSessionsTable *sessionsTable_;
    IBOutlet TmuxWindowsTable *windowsTable_;
    IBOutlet NSPopUpButton *connectionsButton_;
    IBOutlet NSTextField *setting_;
    IBOutlet NSStepper *stepper_;
    IBOutlet NSButton *_openDashboardIfHiddenWindows;
}

+ (TmuxDashboardController *)sharedInstance {
    static TmuxDashboardController *instance;
    if (!instance) {
        instance = [[TmuxDashboardController alloc] init];
    }
    return instance;
}

- (instancetype)init {
    return [super initWithWindow:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSNibName)windowNibName {
    return @"TmuxDashboard";
}

- (void)loadWindow {
    NSWindowStyleMask styleMask = (NSWindowStyleMaskTitled |
                                   NSWindowStyleMaskClosable |
                                   NSWindowStyleMaskMiniaturizable |
                                   NSWindowStyleMaskResizable);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 500, 576, 439)
                                                   styleMask:styleMask
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"tmux Dashboard";
    window.minSize = NSMakeSize(576, 378);
    window.releasedWhenClosed = NO;

    NSView *content = window.contentView;
    sessionsTable_ = [[TmuxSessionsTable alloc] init];
    windowsTable_ = [[TmuxWindowsTable alloc] init];

    // Sessions table (left).
    NSScrollView *sessionsScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 128, 210, 291)];
    sessionsScroll.autoresizingMask = NSViewMaxXMargin | NSViewHeightSizable;
    sessionsScroll.hasVerticalScroller = YES;
    sessionsScroll.hasHorizontalScroller = YES;
    sessionsScroll.autohidesScrollers = YES;
    sessionsScroll.borderType = NSBezelBorder;

    NSTableView *sessionsTV = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 217, 272)];
    sessionsTV.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    sessionsTV.allowsMultipleSelection = NO;
    sessionsTV.allowsEmptySelection = NO;
    sessionsTV.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    sessionsTV.intercellSpacing = NSMakeSize(3, 2);
    sessionsTV.rowHeight = 17;

    NSTableColumn *checkColumn = [[NSTableColumn alloc] initWithIdentifier:@"check"];
    checkColumn.width = 18;
    checkColumn.minWidth = 10;
    checkColumn.editable = NO;
    checkColumn.title = @"";
    [sessionsTV addTableColumn:checkColumn];

    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    nameColumn.width = 184;
    nameColumn.minWidth = 40;
    nameColumn.maxWidth = 1000;
    nameColumn.title = @"Session";
    [sessionsTV addTableColumn:nameColumn];

    sessionsTV.dataSource = sessionsTable_;
    sessionsTV.delegate = sessionsTable_;
    sessionsScroll.documentView = sessionsTV;
    [content addSubview:sessionsScroll];

    // Windows table (right).
    NSScrollView *windowsScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(239, 128, 317, 291)];
    windowsScroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    windowsScroll.hasVerticalScroller = YES;
    windowsScroll.hasHorizontalScroller = YES;
    windowsScroll.autohidesScrollers = YES;
    windowsScroll.borderType = NSBezelBorder;

    NSTableView *windowsTV = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 315, 272)];
    windowsTV.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    windowsTV.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    windowsTV.intercellSpacing = NSMakeSize(3, 2);
    windowsTV.rowHeight = 17;

    NSTableColumn *windowColumn = [[NSTableColumn alloc] initWithIdentifier:@"window"];
    windowColumn.width = 282;
    windowColumn.minWidth = 10;
    windowColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    windowColumn.title = @"Window";
    [windowsTV addTableColumn:windowColumn];

    windowsTV.dataSource = windowsTable_;
    windowsTV.delegate = windowsTable_;
    windowsScroll.documentView = windowsTV;
    [content addSubview:windowsScroll];

    // Connection picker & window search field.
    connectionsButton_ = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(18, 95, 215, 26) pullsDown:NO];
    connectionsButton_.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    connectionsButton_.target = self;
    connectionsButton_.action = @selector(connectionSelectionDidChange:);
    [content addSubview:connectionsButton_];

    NSSearchField *searchField = [[NSSearchField alloc] initWithFrame:NSMakeRect(238, 98, 318, 22)];
    searchField.autoresizingMask = NSViewWidthSizable | NSViewMaxXMargin | NSViewMaxYMargin;
    searchField.placeholderString = @"Search Windows";
    searchField.sendsSearchStringImmediately = YES;
    searchField.delegate = windowsTable_;
    [content addSubview:searchField];

    // Session buttons.
    NSButton *addSessionButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(20, 68, 21, 23)
                                                                     title:nil
                                                                     image:[NSImage imageNamed:NSImageNameAddTemplate]
                                                                    target:sessionsTable_
                                                                    action:NSSelectorFromString(@"addSession:")];
    [content addSubview:addSessionButton];

    NSButton *removeSessionButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(40, 68, 21, 23)
                                                                        title:nil
                                                                        image:[NSImage imageNamed:NSImageNameRemoveTemplate]
                                                                       target:sessionsTable_
                                                                       action:NSSelectorFromString(@"removeSession:")];
    [content addSubview:removeSessionButton];

    NSButton *attachButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(60, 68, 92, 23)
                                                                 title:@"Attach"
                                                                 image:nil
                                                                target:sessionsTable_
                                                                action:NSSelectorFromString(@"attach:")];
    [content addSubview:attachButton];

    NSButton *detachButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(150, 68, 80, 23)
                                                                 title:@"Detach"
                                                                 image:nil
                                                                target:sessionsTable_
                                                                action:NSSelectorFromString(@"detach:")];
    [content addSubview:detachButton];

    // Window buttons.
    NSButton *addWindowButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(239, 68, 21, 23)
                                                                    title:nil
                                                                    image:[NSImage imageNamed:NSImageNameAddTemplate]
                                                                   target:windowsTable_
                                                                   action:@selector(addWindow:)];
    [content addSubview:addWindowButton];

    NSButton *removeWindowButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(259, 68, 21, 23)
                                                                       title:nil
                                                                       image:[NSImage imageNamed:NSImageNameRemoveTemplate]
                                                                      target:windowsTable_
                                                                      action:@selector(removeWindow:)];
    [content addSubview:removeWindowButton];

    NSButton *openInTabsButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(279, 68, 101, 23)
                                                                     title:@"Open in Tabs"
                                                                     image:nil
                                                                    target:windowsTable_
                                                                    action:@selector(showInTabs:)];
    [content addSubview:openInTabsButton];

    NSButton *openInWindowsButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(379, 68, 130, 23)
                                                                        title:@"Open in Windows"
                                                                        image:nil
                                                                       target:windowsTable_
                                                                       action:@selector(showInWindows:)];
    [content addSubview:openInWindowsButton];

    NSButton *hideWindowButton = [self dashboardSmallSquareButtonWithFrame:NSMakeRect(508, 68, 47, 23)
                                                                     title:@"Hide"
                                                                     image:nil
                                                                    target:windowsTable_
                                                                    action:@selector(hideWindow:)];
    [content addSubview:hideWindowButton];

    // Bottom settings row.
    _openDashboardIfHiddenWindows = [NSButton checkboxWithTitle:@"Open dashboard when attaching if there are hidden windows"
                                                         target:self
                                                         action:@selector(toggleOpenDashboardIfHiddenWindows:)];
    _openDashboardIfHiddenWindows.frame = NSMakeRect(18, 45, 390, 18);
    _openDashboardIfHiddenWindows.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    [content addSubview:_openDashboardIfHiddenWindows];

    NSTextField *limitLabel = [NSTextField labelWithString:@"Don’t open windows when attaching if there are at least this many windows:"];
    limitLabel.frame = NSMakeRect(18, 23, 462, 17);
    limitLabel.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    [content addSubview:limitLabel];

    setting_ = [[NSTextField alloc] initWithFrame:NSMakeRect(482, 21, 53, 22)];
    setting_.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    setting_.bezeled = YES;
    setting_.bezelStyle = NSTextFieldSquareBezel;
    setting_.drawsBackground = YES;
    setting_.editable = YES;
    setting_.selectable = YES;
    setting_.cell.scrollable = YES;
    setting_.cell.sendsActionOnEndEditing = YES;
    setting_.delegate = self;
    [content addSubview:setting_];

    stepper_ = [[NSStepper alloc] initWithFrame:NSMakeRect(540, 19, 19, 27)];
    stepper_.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    stepper_.minValue = 0;
    stepper_.maxValue = 100;
    stepper_.continuous = YES;
    stepper_.target = self;
    stepper_.action = @selector(step:);
    [content addSubview:stepper_];

    [sessionsTable_ attachTableView:sessionsTV
                        checkColumn:checkColumn
                         nameColumn:nameColumn
                       attachButton:attachButton
                       detachButton:detachButton
                       removeButton:removeSessionButton];
    [windowsTable_ attachTableView:windowsTV
                       searchField:searchField
                   addWindowButton:addWindowButton
                removeWindowButton:removeWindowButton
                  openInTabsButton:openInTabsButton
               openInWindowsButton:openInWindowsButton
                  hideWindowButton:hideWindowButton];

    self.window = window;
}

- (NSButton *)dashboardSmallSquareButtonWithFrame:(NSRect)frame
                                            title:(NSString *)title
                                            image:(NSImage *)image
                                           target:(id)target
                                           action:(SEL)action {
    NSButton *button = [[NSButton alloc] initWithFrame:frame];
    button.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    button.bezelStyle = NSBezelStyleSmallSquare;
    button.buttonType = NSButtonTypeMomentaryPushIn;
    button.title = title ?: @"";
    if (image) {
        button.image = image;
        button.imagePosition = NSImageOnly;
    }
    button.target = target;
    button.action = action;
    return button;
}

- (void)windowDidLoad {
    RLog(@"dashboard: windowDidLoad with tmux controller %@", self.tmuxController);
    [super windowDidLoad];

    [sessionsTable_ selectSessionNumber:[[self tmuxController] sessionId]];
    [self reloadWindows];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerDetached:)
                                                 name:kTmuxControllerDetachedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerSessionsDidChange:)
                                                 name:kTmuxControllerSessionsDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerSessionsWillChange:)
                                                 name:kTmuxControllerSessionsWillChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerWindowsDidChange:)
                                                 name:kTmuxControllerWindowsChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerWindowWasRenamed:)
                                                 name:kTmuxControllerWindowWasRenamed
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerWindowOpenedOrClosed:)
                                                 name:kTmuxControllerWindowDidOpen
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerWindowOpenedOrClosed:)
                                                 name:kTmuxControllerWindowDidClose
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerAttachedSessionChanged:)
                                                 name:kTmuxControllerAttachedSessionDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerSessionWasRenamed:)
                                                 name:kTmuxControllerSessionWasRenamed
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxControllerRegistryDidChange:)
                                                 name:kTmuxControllerRegistryDidChange
                                               object:nil];
    __weak __typeof(self) weakSelf = self;
    [iTermPreferenceDidChangeNotification subscribe:self block:^(iTermPreferenceDidChangeNotification *notification) {
        [weakSelf preferenceDidChange:notification];
    }];

    [self tmuxControllerRegistryDidChange:nil];
    if ([connectionsButton_ numberOfItems] > 0) {
        [connectionsButton_ selectItemAtIndex:0];
    }
    [sessionsTable_ setDelegate:self];
    [windowsTable_ setDelegate:self];
    setting_.integerValue = [iTermPreferences intForKey:kPreferenceKeyTmuxDashboardLimit];
    stepper_.integerValue = setting_.integerValue;
    _openDashboardIfHiddenWindows.state = iTermUserDefaults.openTmuxDashboardIfHiddenWindows ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)didAttachWithHiddenWindows:(BOOL)anyHidden
                    tooManyWindows:(BOOL)tooMany {
    RLog(@"anyHidden=%@ tooMany=%@", @(anyHidden), @(tooMany));
    if (anyHidden && iTermUserDefaults.openTmuxDashboardIfHiddenWindows) {
        [self show];
        return;
    }
    if (tooMany) {
        [self show];
        return;
    }
}

- (void)show {
    DLog(@"Show");
    [[TmuxDashboardController sharedInstance] showWindow:nil];
    [[[TmuxDashboardController sharedInstance] window] makeKeyAndOrderFront:nil];
}

- (void)preferenceDidChange:(iTermPreferenceDidChangeNotification *)notification {
    if ([notification.key isEqualToString:kPreferenceKeyTmuxDashboardLimit]) {
        setting_.integerValue = [notification.value integerValue];
        stepper_.integerValue = [notification.value integerValue];
    }
}

- (void)controlTextDidChange:(NSNotification *)aNotification {
    NSTextField *field = [aNotification object];
    if (field != setting_) {
        return;
    }

    int i = [setting_ intValue];
    [iTermPreferences setInt:i forKey:kPreferenceKeyTmuxDashboardLimit];
}

- (IBAction)step:(id)sender {
    [iTermPreferences setInt:stepper_.intValue forKey:kPreferenceKeyTmuxDashboardLimit];
}

// cmd-w
- (IBAction)closeCurrentSession:(id)sender
{
    if ([[self window] isKeyWindow]) {
        [self close];
    }
}

- (IBAction)toggleOpenDashboardIfHiddenWindows:(id)sender {
    iTermUserDefaults.openTmuxDashboardIfHiddenWindows = _openDashboardIfHiddenWindows.state == NSControlStateValueOn;
    _openDashboardIfHiddenWindows.state = iTermUserDefaults.openTmuxDashboardIfHiddenWindows ? NSControlStateValueOn : NSControlStateValueOff;
}

#pragma mark TmuxSessionsTableProtocol

- (void)renameSessionWithNumber:(int)sessionNumber toName:(NSString *)newName {
    [[self tmuxController] renameSessionNumber:sessionNumber
                                            to:newName];
}

- (void)removeSessionWithNumber:(int)sessionNumber {
    [[self tmuxController] killSessionNumber:sessionNumber];
}

- (void)addSessionWithName:(NSString *)sessionName {
    [[self tmuxController] addSessionWithName:sessionName];
}

- (void)attachToSessionWithNumber:(int)sessionNumber {
    [[self tmuxController] attachToSessionWithNumber:sessionNumber];
}

- (void)detach {
    [[self tmuxController] requestDetach];
}

- (NSNumber *)numberOfAttachedSession {
    TmuxController *controller = [self tmuxController];
    if (!controller) {
        return nil;
    }
    return @([controller sessionId]);
}

- (NSArray<iTermTmuxSessionObject *> *)sessionsTableModelValues:(id)sender {
    return [self.tmuxController sessionObjects];
}

- (NSArray<iTermTmuxSessionObject *> *)sessionsTableObjects:(TmuxSessionsTable *)sender {
    return [[self tmuxController] sessionObjects];
}

- (void)selectedSessionDidChange {
    [windowsTable_ setWindows:[NSArray array]];
    [self reloadWindows];
}

- (void)linkWindowId:(int)windowId
     inSessionNumber:(int)sourceSessionNumber
     toSessionNumber:(int)targetSessionNumber {
    [[self tmuxController] linkWindowId:windowId
                        inSessionNumber:sourceSessionNumber
                        toSessionNumber:targetSessionNumber];
}

- (void)moveWindowId:(int)windowId
     inSessionNumber:(int)sessionNumber
     toSessionNumber:(int)targetSessionNumber {
    [[self tmuxController] moveWindowId:windowId
                        inSessionNumber:sessionNumber
                        toSessionNumber:targetSessionNumber];
}

#pragma mark TmuxWindowsTableProtocol

- (void)reloadWindows {
    NSNumber *sessionNumber = [sessionsTable_ selectedSessionNumber];
    if (!sessionNumber) {
        return;
    }
    [[self tmuxController] listWindowsInSessionNumber:sessionNumber.intValue
                                               target:self
                                             selector:@selector(setWindows:forSession:)
                                               object:[sessionsTable_ selectedSessionNumber]];
}

- (void)setWindows:(TSVDocument *)doc forSession:(NSNumber *)sessionNumber {
    RLog(@"dashboard: setWindows:%@ forSession:%@", doc, sessionNumber);
    if ([sessionNumber isEqual:[sessionsTable_ selectedSessionNumber]]) {
        NSMutableArray *windows = [NSMutableArray array];
        for (NSArray *record in doc.records) {
            [windows addObject:[NSMutableArray arrayWithObjects:
                                [doc valueInRecord:record forField:@"window_name"],
                                [[doc valueInRecord:record forField:@"window_id"] substringFromIndex:1],
                                nil]];
        }
        [windowsTable_ setWindows:windows];
    }
}

- (void)renameWindowWithId:(int)windowId toName:(NSString *)newName {
    NSNumber *sessionNumber = [sessionsTable_ selectedSessionNumber];
    if (!sessionNumber) {
        return;
    }
    [[self tmuxController] renameWindowWithId:windowId
                              inSessionNumber:sessionNumber
                                       toName:newName];
    [self reloadWindows];
}

- (void)unlinkWindowWithId:(int)windowId {
    [[self tmuxController] unlinkWindowWithId:windowId];
    [self reloadWindows];
}

- (void)addWindow {
    NSString *lastName = [[windowsTable_ names] lastObject];
    if (lastName) {
        TmuxController *tmuxController = self.tmuxController;
        [tmuxController newWindowInSessionNumber:[sessionsTable_ selectedSessionNumber]
                                           scope:[iTermVariableScope globalsScope]
                                initialDirectory:[iTermInitialDirectory initialDirectoryFromProfile:tmuxController.sharedProfile
                                                                                         objectType:iTermWindowObject]];
    }
}

- (void)showWindowsWithIds:(NSArray *)windowIds inTabs:(BOOL)inTabs {
    if (inTabs) {
        for (NSNumber *wid in windowIds) {
            [[self tmuxController] openWindowWithId:[wid intValue]
                                         affinities:windowIds
                                        intentional:YES
                                            profile:self.tmuxController.sharedProfile];
        }
    } else {
        for (NSNumber *wid in windowIds) {
            [[self tmuxController] openWindowWithId:[wid intValue]
                                        intentional:YES
                                            profile:self.tmuxController.sharedProfile];
        }
    }
    [[self tmuxController] saveHiddenWindows];
}

- (void)hideWindowWithId:(int)windowId
{
    [[self tmuxController] hideWindow:windowId];
    [windowsTable_ updateEnabledStateOfButtons];
}

- (BOOL)haveSelectedSession {
    return [sessionsTable_ selectedSessionNumber] != nil;
}

- (BOOL)currentSessionSelected {
    return [[sessionsTable_ selectedSessionNumber] isEqual:@([[self tmuxController] sessionId])];
}

- (BOOL)haveOpenWindowWithId:(int)windowId {
    return [[self tmuxController] window:windowId] != nil;
}

- (void)tmuxWindowsTableDidSelectWindowWithId:(int)windowId {
    PTYTab *tab = [[self tmuxController] window:windowId];
    [tab.activeSession reveal];
}

- (NSNumber *)selectedSessionNumber {
    return [sessionsTable_ selectedSessionNumber];
}

#pragma mark - Private

- (void)tmuxControllerDetached:(NSNotification *)notification {
    [sessionsTable_ setSessionObjects:@[]];
}

- (void)tmuxControllerSessionsWillChange:(NSNotification *)notification {
    [sessionsTable_ endEditing];
}

- (void)tmuxControllerSessionsDidChange:(NSNotification *)notification {
    [sessionsTable_ setSessionObjects:[[self tmuxController] sessionObjects]];
}

- (void)tmuxControllerWindowsDidChange:(NSNotification *)notification {
    if ([[self window] isVisible]) {
        [self reloadWindows];
    }
}

- (void)tmuxControllerAttachedSessionChanged:(NSNotification *)notification {
    if ([[self window] isVisible]) {
        [sessionsTable_ selectSessionNumber:[[self tmuxController] sessionId]];
        [windowsTable_ updateEnabledStateOfButtons];
    }
}

- (void)tmuxControllerWindowOpenedOrClosed:(NSNotification *)notification {
    if ([[self window] isVisible]) {
        [windowsTable_ updateEnabledStateOfButtons];
        [windowsTable_ reloadData];
    }
}

- (void)tmuxControllerWindowWasRenamed:(NSNotification *)notification {
    if ([[self window] isVisible]) {
        NSArray *objects = [notification object];
        int wid = [[objects objectAtIndex:0] intValue];
        NSString *newName = [objects objectAtIndex:1];
        [windowsTable_ setNameOfWindowWithId:wid to:newName];
    }
}

- (void)tmuxControllerSessionWasRenamed:(NSNotification *)notification {
    // This is a bit of extra work but the sessions table wasn't built knowing about session IDs.
    [[self tmuxController] listSessions];
}

- (void)tmuxControllerRegistryDidChange:(NSNotification *)notification {
    DLog(@"dashboard: tmuxControllerRegistryDidChange");
    NSString *previousSelection = [[self currentClient] copy];
    [connectionsButton_.menu cancelTracking];
    [connectionsButton_.cell dismissPopUp];
    [connectionsButton_ removeAllItems];

    // Get a load of this! Nonbreaking spaces are converted to regular spaces in menu item
    // titles, which means they do not round trip. So we use the identifier to find the connection
    // by name.
    [[[TmuxControllerRegistry sharedInstance] clientNames] enumerateObjectsUsingBlock:^(NSString * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:obj action:nil keyEquivalent:@""];
        item.identifier = obj;
        [connectionsButton_.menu addItem:item];
    }];
    if (previousSelection && [self haveConnection:previousSelection]) {
        [self selectConnection:previousSelection];
    } else if ([connectionsButton_ numberOfItems] > 0) {
        [connectionsButton_ selectItemAtIndex:0];
    }
    [self connectionSelectionDidChange:nil];
}

- (BOOL)haveConnection:(NSString *)identifier {
    for (NSMenuItem *item in connectionsButton_.menu.itemArray) {
        if ([item.identifier isEqualToString:identifier]) {
            return YES;
        }
    }
    return NO;
}

- (void)selectConnection:(NSString *)identifier {
    for (NSMenuItem *item in connectionsButton_.menu.itemArray) {
        if ([item.identifier isEqualToString:identifier]) {
            [connectionsButton_ selectItem:item];
            return;
        }
    }
}

- (TmuxController *)tmuxController {
    DLog(@"dashboard: Looking for tmux controller for current client, %@", self.currentClient);
    DLog(@"dashboard: Registry: %@", [TmuxControllerRegistry sharedInstance]);
    return [[TmuxControllerRegistry sharedInstance] controllerForClient:[self currentClient]];  // TODO: track the current client when multiples are supported
}

- (NSString *)currentClient {
    return [[connectionsButton_ selectedItem] identifier];
}


- (IBAction)connectionSelectionDidChange:(id)sender {
    RLog(@"dashboard: connectionSelectionDidChange controller=%@", [self tmuxController]);
    [sessionsTable_ setSessionObjects:[[self tmuxController] sessionObjects]];
    [self reloadWindows];
}

@end
