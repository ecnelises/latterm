/*
**  iTermProfilesWindowController.m
**  iTerm
**
**  Created by George Nachman on 8/29/10.
**  Project: iTerm
**
**  Description: Display a window with searchable bookmarks. You can use this
**    to open bookmarks in a new window or tab.
**
**  This program is free software; you can redistribute it and/or modify
**  it under the terms of the GNU General Public License as published by
**  the Free Software Foundation; either version 2 of the License, or
**  (at your option) any later version.
**
**  This program is distributed in the hope that it will be useful,
**  but WITHOUT ANY WARRANTY; without even the implied warranty of
**  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
**  GNU General Public License for more details.
**
**  You should have received a copy of the GNU General Public License
**  along with this program; if not, write to the Free Software
*/

#import "iTermProfilesWindowController.h"

#import "DebugLogging.h"
#import "NSEvent+iTerm.h"
#import "PTYTab.h"
#import "PreferencePanel.h"
#import "ProfileModel.h"
#import "PseudoTerminal.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermController.h"
#import "iTermFlagsChangedNotification.h"
#import "iTermSessionLauncher.h"
#import "iTermUserDefaults.h"
#import "iTerm2SharedARC-Swift.h"

static NSString *const kCloseBookmarksWindowAfterOpeningKey = @"CloseBookmarksWindowAfterOpening";
static NSString *const iTermProfilesWindowTagsOpen = @"NoSyncProfilesWindowTagsOpen";

typedef enum {
    HORIZONTAL_PANE,
    VERTICAL_PANE,
    NO_PANE
} PaneMode;

@interface iTermProfilesWindowRestorer : NSObject<NSWindowRestoration>
@end

@implementation iTermProfilesWindowRestorer

+ (void)restoreWindowWithIdentifier:(NSString *)identifier
                              state:(NSCoder *)state
                  completionHandler:(void (^)(NSWindow *, NSError *))completionHandler {
    iTermProfilesWindowController *windowController = [iTermProfilesWindowController sharedInstance];
    [windowController.window restoreStateWithCoder:state];
    completionHandler(windowController.window, NULL);
}

@end

@implementation iTermProfilesWindowController {
    iTermProfilesPanel *_panel;
}

+ (iTermProfilesWindowController*)sharedInstance {
    static iTermProfilesWindowController* instance;
    if (!instance) {
        instance = [[iTermProfilesWindowController alloc] init];
    }
    return instance;
}

- (instancetype)init {
    self = [super initWithWindow:nil];
    if (!self) {
        return nil;
    }
    _panel = [[iTermProfilesPanel alloc] initWithController:self];
    if (!_panel) {
        return nil;
    }
    self.window = _panel;
    _panel.delegate = self;
    _panel.collectionBehavior = [iTermAdvancedSettingsModel profilesWindowJoinsActiveSpace]
        ? NSWindowCollectionBehaviorCanJoinAllSpaces : NSWindowCollectionBehaviorMoveToActiveSpace;
    _panel.restorable = YES;
    _panel.restorationClass = [iTermProfilesWindowRestorer class];
    NSUserDefaults *prefs = [iTermUserDefaults userDefaults];
    _panel.closeAfterOpening = [prefs boolForKey:kCloseBookmarksWindowAfterOpeningKey];
    _panel.profiles.delegate = self;
    [_panel.profiles setTagsOpen:NO animated:NO];
    if ([prefs boolForKey:iTermProfilesWindowTagsOpen]) {
        [_panel.profiles setTagsOpen:YES animated:NO];
    }
    [_panel updateTagsTitle];
    [self updatePaneButtons:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updatePaneButtons:)
                                                 name:@"iTermWindowBecameKey"
                                               object:nil];
    __weak iTermProfilesPanel *panel = _panel;
    [iTermFlagsChangedNotification subscribe:self block:^(iTermFlagsChangedNotification *notification) {
        [panel updateSplitIcons:notification.event.modifierFlags];
    }];
    return self;
}

- (IBAction)closeCurrentSession:(id)sender
{
    if ([[self window] isKeyWindow]) {
        [self close];
    }
}

- (void)_openBookmarkInTab:(BOOL)inTab firstInWindow:(BOOL)firstInWindow inPane:(PaneMode)inPane
{
    NSArray* guids = [_panel.profiles orderedSelectedGuids];
    if (![guids count]) {
        DLog(@"Beep: no guids");
        NSBeep();
        return;
    }
    BOOL isFirst = YES;
    for (NSString* guid in guids) {
        PseudoTerminal* terminal = nil;
        BOOL openInTab = inTab && !(isFirst && firstInWindow);
        if (openInTab) {
            terminal = [[iTermController sharedInstance] currentTerminal];
        }
        Profile* bookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
        if (inPane != NO_PANE && terminal != nil) {
            [terminal asyncSplitVertically:(inPane == VERTICAL_PANE)
                                    before:NO
                                   profile:bookmark
                             targetSession:[[terminal currentTab] activeSession]
                                completion:nil
                                     ready:nil];
        } else {
            [iTermSessionLauncher launchBookmark:bookmark
                                      inTerminal:terminal
                              respectTabbingMode:NO
                                      completion:nil];
        }
        isFirst = NO;
    }
}

// Open the first profile in a new window, then split remaining profiles into that window.
- (void)_openProfilesAsSplitsInNewWindow:(PaneMode)inPane {
    NSArray *guids = [_panel.profiles orderedSelectedGuids];
    if (![guids count]) {
        DLog(@"Beep: no guids");
        NSBeep();
        return;
    }
    Profile *firstBookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:guids.firstObject];
    NSArray *remainingGuids = [guids subarrayWithRange:NSMakeRange(1, guids.count - 1)];
    BOOL closeAfter = _panel.closeAfterOpening;
    __weak typeof(self) weakSelf = self;
    [iTermSessionLauncher launchBookmark:firstBookmark
                              inTerminal:nil
                      respectTabbingMode:NO
                              completion:^(PTYSession *session) {
        if (!session) {
            return;
        }
        PseudoTerminal *terminal = (PseudoTerminal *)[(PTYTab *)session.delegate parentWindow];
        if (!terminal) {
            return;
        }
        [weakSelf _splitProfiles:remainingGuids
                      inTerminal:terminal
                            mode:inPane];
        if (closeAfter) {
            [[weakSelf window] close];
        }
    }];
}

- (void)_splitProfiles:(NSArray<NSString *> *)guids
            inTerminal:(PseudoTerminal *)terminal
                  mode:(PaneMode)inPane {
    for (NSString *guid in guids) {
        Profile *bookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
        [terminal asyncSplitVertically:(inPane == VERTICAL_PANE)
                                before:NO
                               profile:bookmark
                         targetSession:[[terminal currentTab] activeSession]
                            completion:nil
                                 ready:nil];
    }
}

- (IBAction)openBookmarkInVerticalPane:(id)sender
{
    if (([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagOption) != 0) {
        [self _openProfilesAsSplitsInNewWindow:VERTICAL_PANE];
        return;
    }
    BOOL windowExists = [[iTermController sharedInstance] currentTerminal] != nil;
    [self _openBookmarkInTab:YES firstInWindow:!windowExists inPane:VERTICAL_PANE];
    if (_panel.closeAfterOpening) {
        [[self window] close];
    }
}

- (IBAction)openBookmarkInHorizontalPane:(id)sender
{
    if (([[NSApp currentEvent] modifierFlags] & NSEventModifierFlagOption) != 0) {
        [self _openProfilesAsSplitsInNewWindow:HORIZONTAL_PANE];
        return;
    }
    BOOL windowExists = [[iTermController sharedInstance] currentTerminal] != nil;
    [self _openBookmarkInTab:YES firstInWindow:!windowExists inPane:HORIZONTAL_PANE];
    if (_panel.closeAfterOpening) {
        [[self window] close];
    }
}

- (IBAction)openBookmarkInTab:(id)sender{
    [self _openBookmarkInTab:YES firstInWindow:NO inPane:NO_PANE];
    if (_panel.closeAfterOpening) {
        [[self window] close];
    }
}

- (IBAction)openBookmarkInWindow:(id)sender
{
    [self _openBookmarkInTab:NO firstInWindow:NO inPane:NO_PANE];
    if (_panel.closeAfterOpening) {
        [[self window] close];
    }
}

- (IBAction)toggleTags:(id)sender {
    [[iTermUserDefaults userDefaults] setBool:!_panel.profiles.tagsVisible
                                              forKey:iTermProfilesWindowTagsOpen];
    [_panel.profiles toggleTags];
    [[self window] invalidateRestorableState];
}

- (void)updatePaneButtons:(id)sender
{
    [self profileTableSelectionDidChange:_panel.profiles];
}

- (void)profileTableTagsVisibilityDidChange:(ProfileListView *)profileListView {
    [_panel updateTagsTitle];
}

- (void)profileTableSelectionDidChange:(id)profileTable {
    NSSet *guids = _panel.profiles.selectedGuids;
    BOOL allowsTabs = YES;
    for (NSString *guid in guids) {
        Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
        if ([profile[KEY_PREVENT_TAB] boolValue]) {
            allowsTabs = NO;
            break;
        }
    }
    [_panel updateSelectionWithCount:guids.count
                         allowsTabs:allowsTabs
                        hasTerminal:[iTermController sharedInstance].currentTerminal != nil];
    [_panel updateSplitIcons:[NSEvent modifierFlags]];
}

- (void)profileTableRowSelected:(id)profileTable {
    [_panel openSelection:[[iTermApplication sharedApplication] it_modifierFlags]];
}

- (IBAction)editBookmarks:(id)sender {
    if ([_panel.profiles selectedGuid]) {
        [self editSelectedBookmark:nil];
    } else {
        [[PreferencePanel sharedInstance] run];
        [[[PreferencePanel sharedInstance] window] makeKeyAndOrderFront:nil];
        [[PreferencePanel sharedInstance] selectProfilesTab];
    }
}

- (void)editSelectedBookmark:(id)sender {
    NSString *guid = [_panel.profiles selectedGuid];
    if (guid) {
        [[PreferencePanel sharedInstance] openToProfileWithGuid:guid
                                               selectGeneralTab:YES
                                                           tmux:NO
                                                          scope:nil
                                                     showWindow:YES];
        [[[PreferencePanel sharedInstance] window] makeKeyAndOrderFront:nil];
    }
}

- (NSMenu *)profileTable:(id)profileTable menuForEvent:(NSEvent *)theEvent {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Contextual Menu"];

    int count = [[profileTable selectedGuids] count];
    if (count == 1) {
        [menu addItemWithTitle:NSLocalizedString(@"Edit Profile…", @"Profiles window")
                        action:@selector(editSelectedBookmark:)
                 keyEquivalent:@""];
        [menu addItemWithTitle:NSLocalizedString(@"Open in New Tab", @"Profiles window")
                        action:@selector(openBookmarkInTab:)
                 keyEquivalent:@""];
        [menu addItemWithTitle:NSLocalizedString(@"Open in New Window", @"Profiles window")
                        action:@selector(openBookmarkInWindow:)
                 keyEquivalent:@""];
    } else if (count > 1) {
        [menu addItemWithTitle:NSLocalizedString(@"Open in New Tabs", @"Profiles window")
                        action:@selector(openBookmarkInTab:)
                 keyEquivalent:@""];
        [menu addItemWithTitle:NSLocalizedString(@"Open in New Windows", @"Profiles window")
                        action:@selector(openBookmarkInWindow:)
                 keyEquivalent:@""];
    }
    return menu;
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    [[NSNotificationCenter defaultCenter] postNotificationName:kNonTerminalWindowBecameKeyNotification
                                                        object:nil
                                                      userInfo:nil];
    [_panel.profiles focusSearchField];
}

- (IBAction)closeAfterOpeningChanged:(id)sender
{
    [[iTermUserDefaults userDefaults] setBool:_panel.closeAfterOpening forKey:kCloseBookmarksWindowAfterOpeningKey];
    [_panel invalidateRestorableState];
}

- (IBAction)newTabsInNewWindow:(id)sender
{
    [self _openBookmarkInTab:YES firstInWindow:YES inPane:NO_PANE];
    if (_panel.closeAfterOpening) {
        [[self window] close];
    }
}

- (void)windowDidMove:(NSNotification *)notification {
    [[self window] invalidateRestorableState];
}

- (BOOL)autoHidesHotKeyWindow {
    return NO;
}

@end
