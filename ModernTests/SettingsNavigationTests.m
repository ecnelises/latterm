#import <XCTest/XCTest.h>
#import "PreferencePanel.h"
#import "ITAddressBookMgr.h"
#import "ProfilePreferencesViewController.h"
#import "iTermSizeRememberingView.h"
#import "iTermPreferences.h"
#import "iTermPreferencesSearch.h"
#import "iTermPreferencesSearchEngineResultsWindowController.h"
#import "iTermUserDefaults.h"
#import "iTermAdvancedSettingsViewController.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermOpenStyle.h"
#import "iTermKeyMappingViewController.h"
#import "iTermEditSnippetWindowController.h"
#import "iTermEditKeyActionWindowController.h"
#import "iTermActionsModel.h"
#import "iTermDynamicProfileManager.h"
#import "PointerPrefsController.h"
#import "iTermOpenQuicklyModel.h"
#import "iTermOpenQuicklyItem.h"
#import "iTermOpenQuicklyCommands.h"
#import "iTermOpenQuicklyWindowController.h"
#import "iTermProfilePreferences.h"
#import "iTermProfilePreferencesBaseViewController.h"
#import "iTermSnippetsEditingViewController.h"
#import "iTermColorPresets.h"
#import "ProfilesColorsPreferencesViewController.h"

@interface NSView (ProfileWorkspaceTests)
- (void)selectWorkspaceTask:(NSString *)identifier;
- (void)showSessionProfiles;
- (BOOL)revealWorkspaceEditor:(NSView *)control;
@end

@interface iTermSnippetsEditingViewController (LayoutTests)
- (void)controlTextDidChange:(NSNotification *)notification;
@end

@interface iTermEditSnippetWindowController (LayoutTests)
- (void)ok:(id)sender;
- (NSString *)escapingHelpText;
@end

@interface ProfilePreferencesViewController (InspectorTests)
- (void)inspectProfileSettings:(id)sender;
@end

@interface NSWindowController (ProfileInspectorTests)
- (void)restoreSelected;
- (void)revealSelected;
@end

@interface iTermOpenQuicklyWindowController (SettingsTests)
- (void)update;
- (void)openSelectedRow;
@end

@interface PointerPrefsController (SettingsTests)
+ (NSDictionary *)localizedActionMap;
@end

@interface ProfilesColorsPreferencesViewController (SettingsTests)
- (void)popupButtonWillPopUp:(id)sender;
@end

@interface PreferencePanel (NavigationTests)
- (void)resizeWindowForTabViewItem:(NSTabViewItem *)item animated:(BOOL)animated;
- (NSArray<iTermPreferencesSearchDocument *> *)searchResults;
- (NSView *)preferencePanelContentView;
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
- (CGFloat)preferencePanelNavigationWidth;
- (BOOL)revealDocument:(iTermPreferencesSearchDocument *)document
        switchingTabs:(BOOL *)switchingTabs
   switchingInnerTabs:(BOOL *)switchingInnerTabs;
@end

@interface iTermAdvancedSettingsViewController (SettingsTests)
- (NSArray *)filteredAdvancedSettings;
- (void)advancedSettingsDidChange:(NSNotification *)notification;
- (void)controlTextDidChange:(NSNotification *)notification;
- (void)controlTextDidEndEditing:(NSNotification *)notification;
@end

@interface iTermKeyMappingViewController (SettingsTests)
- (void)loadPresets:(id)sender;
- (void)importFromOpenPanel:(NSURL *)url;
@end

@interface iTermEditKeyActionWindowController (SettingsTests)
- (BOOL)shouldEnableOK;
- (void)ok:(id)sender;
@end

@interface iTermDynamicProfileManager (SettingsTests)
- (void)writeModifiedProfile:(Profile *)profile toFile:(NSString *)filename;
@end

@interface SettingsKeyMappingDelegate : NSObject <iTermKeyMappingViewControllerDelegate>
@property(nonatomic, copy) NSString *loadedPreset;
@property(nonatomic) NSUInteger importedKeys;
@end
@implementation SettingsKeyMappingDelegate
- (NSDictionary *)keyMappingDictionary:(iTermKeyMappingViewController *)vc { return @{}; }
- (NSArray *)keyMappingSortedKeystrokes:(iTermKeyMappingViewController *)vc { return @[]; }
- (NSArray *)keyMappingPresetNames:(iTermKeyMappingViewController *)vc { return @[@"Factory Defaults"]; }
- (void)keyMapping:(iTermKeyMappingViewController *)vc loadPresetsNamed:(NSString *)name { self.loadedPreset = name; }
- (BOOL)keyMapping:(iTermKeyMappingViewController *)vc shouldImportKeystrokes:(NSSet *)keys { return YES; }
- (void)keyMapping:(iTermKeyMappingViewController *)vc removeKeystrokes:(NSSet *)keys {}
- (void)keyMapping:(iTermKeyMappingViewController *)vc didChangeItem:(iTermKeystroke *)key
          atIndex:(NSInteger)index toAction:(iTermKeyBindingAction *)action isAddition:(BOOL)addition {
    XCTAssertTrue(key.isValid);
    self.importedKeys++;
}
@end

@interface NSView (SettingsSidebarTests)
- (NSInteger)rowFor:(id)page;
- (void)setSelectedProfileTitle:(NSString *)title;
- (void)selectCategoryAt:(NSInteger)index;
- (void)scrollToCategoryAt:(NSInteger)index;
@end

// Load package resources independently to verify their custom view classes.
@interface SettingsDropdownNibOwner : NSViewController
@property(nonatomic, weak) IBOutlet NSSearchField *searchField;
@property(nonatomic, weak) IBOutlet NSTableView *tableView;
@property(nonatomic, weak) IBOutlet NSVisualEffectView *visualEffectView;
@end
@implementation SettingsDropdownNibOwner
@end

@interface SettingsSearchDelegate : NSObject<iTermPreferencesSearchEngineResultsWindowControllerDelegate>
@property(nonatomic, strong) iTermPreferencesSearchDocument *previewed;
@property(nonatomic, strong) iTermPreferencesSearchDocument *activated;
@end
@implementation SettingsSearchDelegate
- (void)preferencesSearchEngineResultsDidSelectDocument:(iTermPreferencesSearchDocument *)document { self.previewed = document; }
- (void)preferencesSearchEngineResultsDidActivateDocument:(iTermPreferencesSearchDocument *)document { self.activated = document; }
@end

@interface SettingsQuicklyDelegate : NSObject<iTermOpenQuicklyModelDelegate>
@end
@implementation SettingsQuicklyDelegate
- (id)openQuicklyModelDisplayStringForFeatureNamed:(NSString *)name value:(NSString *)value
                              highlightedIndexes:(NSIndexSet *)indexes {
    return [[NSAttributedString alloc] initWithString:value];
}
- (NSAttributedString *)openQuicklyModelAttributedStringForDetail:(NSString *)detail featureName:(NSString *)name {
    return [[NSAttributedString alloc] initWithString:detail];
}
@end

@interface SettingsNavigationTests : XCTestCase
@end
@implementation SettingsNavigationTests

- (NSTabViewItem *)tabWithIdentifier:(NSString *)identifier inPanel:(PreferencePanel *)panel {
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSInteger index = [tabs indexOfTabViewItemWithIdentifier:identifier];
    XCTAssertNotEqual(index, NSNotFound);
    return index == NSNotFound ? nil : [tabs tabViewItemAtIndex:index];
}

- (void)testProfileInspectorRestoresOnlyTheSelectedProfileAndRevealsItsEditor {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    [panel showProfilesTabView:nil];
    ProfilePreferencesViewController *profiles = [panel valueForKey:@"_profilesViewController"];
    NSString *originalGuid = [profiles selectedProfile][KEY_GUID];
    ProfileModel *model = [ProfileModel sharedInstance];
    NSMutableDictionary *profile = [[profiles selectedProfile] mutableCopy];
    NSString *guid = [ProfileModel freshGuid];
    NSString *otherGuid = [ProfileModel freshGuid];
    profile[KEY_GUID] = guid;
    profile[KEY_NAME] = @"Settings Inspection Test";
    profile[KEY_SCROLLBACK_LINES] = @54321;
    profile[KEY_UNLIMITED_SCROLLBACK] = @NO;
    profile[KEY_BINDINGS] = @{};
    NSMutableString *longValue = [NSMutableString string];
    for (NSInteger line = 0; line < 40; line++) {
        [longValue appendFormat:@"line %ld: 中文 and literal \\n\n", (long)line];
    }
    profile[KEY_INITIAL_TEXT] = longValue;
    [profile removeObjectForKey:KEY_DYNAMIC_PROFILE_FILENAME];
    [model addBookmark:profile];
    NSMutableDictionary *other = [profile mutableCopy];
    other[KEY_GUID] = otherGuid;
    other[KEY_NAME] = @"Unchanged Profile";
    [model addBookmark:other];
    @try {
        [iTermProfilePreferences commitModel:model];
        [panel showWindow:nil];
        [panel showProfilesTabView:nil];
        [profiles openToProfileWithGuid:guid];
        XCTAssertEqualObjects([profiles selectedProfile][KEY_GUID], guid);
        XCTAssertNotNil(profiles.view.window);
        NSPopUpButton *actions = [profiles valueForKey:@"_otherActionsPopup"];
        XCTAssertNotEqual([actions.menu.itemArray indexOfObjectPassingTest:^BOOL(NSMenuItem *item, NSUInteger index, BOOL *stop) {
            return item.action == @selector(inspectProfileSettings:);
        }], NSNotFound);
        [profiles inspectProfileSettings:nil];
        NSWindowController *inspector = [profiles valueForKey:@"_settingsInspector"];
        XCTAssertNotNil(inspector);
        XCTAssertEqual(inspector.window.sheetParent, panel.window);
        NSTableView *table = [self tableInSidebar:inspector.window.contentView];
        NSSearchField *search = nil;
        NSButton *restore = nil;
        for (NSView *view in inspector.window.contentView.subviews) {
            if ([view isKindOfClass:NSSearchField.class]) { search = (NSSearchField *)view; }
            if ([view isKindOfClass:NSButton.class] && [(NSButton *)view action] == @selector(restoreSelected)) { restore = (NSButton *)view; }
            XCTAssertTrue(NSContainsRect(inspector.window.contentView.bounds, view.frame));
        }
        XCTAssertNotNil(search);
        XCTAssertNotNil(restore);
        search.stringValue = KEY_INITIAL_TEXT;
        [search.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
        XCTAssertEqual(table.numberOfRows, 1);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        NSTextView *fullValue = nil;
        for (NSView *view in inspector.window.contentView.subviews) {
            if ([view isKindOfClass:NSScrollView.class] &&
                [[(NSScrollView *)view documentView] isKindOfClass:NSTextView.class]) {
                fullValue = (NSTextView *)[(NSScrollView *)view documentView];
            }
        }
        XCTAssertNotNil(fullValue);
        XCTAssertTrue(fullValue.selectable);
        XCTAssertFalse(fullValue.editable);
        XCTAssertEqualObjects(fullValue.string, longValue);
        [fullValue.layoutManager ensureLayoutForTextContainer:fullValue.textContainer];
        [fullValue scrollToEndOfDocument:nil];
        XCTAssertGreaterThan(NSMinY(fullValue.enclosingScrollView.documentVisibleRect), 0);
        [self attachSettingsWindow:inspector.window name:@"Inspector complete multiline value"];
        search.stringValue = KEY_SCROLLBACK_LINES;
        [search.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
        XCTAssertEqual(table.numberOfRows, 1);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        XCTAssertTrue(restore.enabled);
        [self attachSettingsWindow:inspector.window name:@"Profile settings inspector"];
        for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            inspector.window.appearance = [NSAppearance appearanceNamed:appearance];
            for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(780, 560)],
                                   [NSValue valueWithSize:NSMakeSize(1100, 780)]]) {
                [inspector.window setContentSize:size.sizeValue];
                [inspector.window.contentView layoutSubtreeIfNeeded];
                for (NSView *view in inspector.window.contentView.subviews) {
                    XCTAssertTrue(NSContainsRect(inspector.window.contentView.bounds, view.frame));
                }
                XCTAssertGreaterThan(table.enclosingScrollView.contentSize.height, 200);
                [self attachSettingsWindow:inspector.window name:[NSString stringWithFormat:@"Inspector %@ %@", appearance, size]];
            }
        }
        [inspector restoreSelected];
        XCTAssertEqualObjects([model bookmarkWithGuid:guid][KEY_SCROLLBACK_LINES],
                              [iTermProfilePreferences factoryObjectForKey:KEY_SCROLLBACK_LINES]);
        XCTAssertEqualObjects([model bookmarkWithGuid:otherGuid][KEY_SCROLLBACK_LINES], @54321);
        XCTAssertEqual(table.numberOfRows, 0);
        XCTAssertFalse(restore.enabled);
        NSView *guidance = nil;
        for (NSView *view in table.enclosingScrollView.contentView.subviews) {
            if ([view.accessibilityIdentifier isEqualToString:@"SettingsEmptyState"]) { guidance = view; }
        }
        XCTAssertNotNil(guidance);
        XCTAssertFalse(guidance.hidden);
        [inspector.window.contentView layoutSubtreeIfNeeded];
        XCTAssertGreaterThan(NSWidth(guidance.bounds), 700);

        // A binding must remain visible as a difference even if the stored
        // value equals factory. It is edited through its specialized control.
        [iTermProfilePreferences setObject:@{KEY_SCROLLBACK_LINES: @"session.name"}
                                    forKey:KEY_BINDINGS inProfile:[model bookmarkWithGuid:guid] model:model];
        XCTAssertEqual(table.numberOfRows, 1);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        XCTAssertFalse(restore.enabled);
        [inspector restoreSelected];
        XCTAssertEqualObjects([model bookmarkWithGuid:guid][KEY_BINDINGS][KEY_SCROLLBACK_LINES], @"session.name");
        [inspector revealSelected];
        XCTAssertNil(inspector.window.sheetParent);
        XCTAssertFalse(inspector.window.visible);
        NSTabView *tabs = [profiles valueForKey:@"_tabView"];
        XCTAssertEqual(tabs.selectedTabViewItem, [profiles valueForKey:@"_terminalTab"]);

        NSPredicate *closed = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
            return [profiles valueForKey:@"_settingsInspector"] == nil;
        }];
        [self expectationForPredicate:closed evaluatedWithObject:profiles handler:nil];
        [self waitForExpectationsWithTimeout:10 handler:nil];
        [iTermProfilePreferences setObjectsFromDictionary:@{ KEY_BINDINGS: @{}, KEY_SCROLLBACK_LINES: @54321 }
                                               inProfile:[model bookmarkWithGuid:guid] model:model];
        [profiles inspectProfileSettings:nil];
        inspector = [profiles valueForKey:@"_settingsInspector"];
        XCTAssertNotNil(inspector);
        table = [self tableInSidebar:inspector.window.contentView];
        for (NSView *view in inspector.window.contentView.subviews) {
            if ([view isKindOfClass:NSSearchField.class]) { search = (NSSearchField *)view; }
        }
        search.stringValue = KEY_SCROLLBACK_LINES;
        [search.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        // Even a programmatic selection change while the sheet is open must
        // not redirect its restore action to a different profile.
        [profiles openToProfileWithGuid:otherGuid];
        [inspector restoreSelected];
        XCTAssertEqualObjects([model bookmarkWithGuid:guid][KEY_SCROLLBACK_LINES], @54321);
        XCTAssertEqualObjects([model bookmarkWithGuid:otherGuid][KEY_SCROLLBACK_LINES], @54321);
        [model removeProfileWithGuid:guid];
        [iTermProfilePreferences commitModel:model];
        XCTAssertEqual(table.numberOfRows, 0);
        [inspector restoreSelected];
        XCTAssertNil([model bookmarkWithGuid:guid]);
        [self attachSettingsWindow:inspector.window name:@"Inspector removed profile"];
        [inspector cancelOperation:nil];
        XCTAssertNil(inspector.window.sheetParent);
    } @finally {
        [profiles windowWillClose];
        [profiles selectGuid:originalGuid];
        [model removeProfileWithGuid:guid];
        [model removeProfileWithGuid:otherGuid];
        [iTermProfilePreferences commitModel:model];
        [panel close];
    }
}

- (void)attachSettingsWindow:(NSWindow *)window name:(NSString *)name {
    [window displayIfNeeded];
    NSView *view = window.contentView.superview;
    [window.effectiveAppearance performAsCurrentDrawingAppearance:^{
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:NSWidth(view.bounds) * 2
            pixelsHigh:NSHeight(view.bounds) * 2 bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        bitmap.size = view.bounds.size;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
        NSImage *image = [[NSImage alloc] initWithCGImage:bitmap.CGImage size:view.bounds.size];
        XCTAttachment *attachment = [XCTAttachment attachmentWithImage:image];
        attachment.name = name;
        attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
        [self addAttachment:attachment];
    }];
}

- (void)testOpenQuicklySelectionOpensAndRevealsTheExactSetting {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    [panel showGlobalTabView:nil];
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    id original = [defaults objectForKey:@"MinTabWidth"];
    NSSearchField *sidebarSearch = [panel valueForKey:@"searchField"];
    NSString *originalQuery = sidebarSearch.stringValue;
    iTermOpenQuicklyWindowController *quickly = [[iTermOpenQuicklyWindowController alloc] init];
    @try {
        [defaults setInteger:123 forKey:@"MinTabWidth"];
        sidebarSearch.stringValue = @"";
        // Exercise the real table, resize and open action without making
        // this nonactivating panel capture someone else's keystrokes.
        quickly.window.ignoresMouseEvents = YES;
        [quickly.window orderFront:nil];
        NSTextField *input = [quickly valueForKey:@"_textField"];
        input.editable = NO;
        input.stringValue = @"/, MinTabWidth";
        [quickly update];
        NSTableView *table = [quickly valueForKey:@"_table"];
        XCTAssertEqual(table.numberOfRows, 1);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        NSPredicate *resultsVisible = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
            return NSContainsRect(quickly.window.contentView.bounds,
                                  [table convertRect:[table rectOfRow:0] toView:quickly.window.contentView]);
        }];
        [self expectationForPredicate:resultsVisible evaluatedWithObject:quickly handler:nil];
        // AppKit delivers the resize and window activation on the main run loop.
        // Under ASan, an application activation can occupy it for several seconds.
        const NSTimeInterval windowTransitionTimeout = 60;
        [self waitForExpectationsWithTimeout:windowTransitionTimeout handler:nil];
        iTermOpenQuicklyModel *model = [quickly valueForKey:@"model"];
        if (table.selectedRow != 0 || model.items.count != 1 ||
            ![model.items.firstObject isKindOfClass:iTermOpenQuicklySettingItem.class]) {
            XCTFail(@"Open Quickly lost the selected setting");
            return;
        }
        XCTAssertTrue(quickly.window.visible);
        [self attachSettingsWindow:quickly.window name:@"Open Quickly setting result"];
        [quickly openSelectedRow];
        iTermAdvancedSettingsViewController *advanced = [panel valueForKey:@"_advancedViewController"];
        NSPredicate *revealed = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
            // Activation immediately detaches _scrim while its view fades.
            // Check durable navigation/scroll state rather than animation state.
            NSTabView *tabs = [panel valueForKey:@"_tabView"];
            return tabs.selectedTabViewItem == [self tabWithIdentifier:@"advanced" inPanel:panel] && panel.window.visible;
        }];
        [self expectationForPredicate:revealed evaluatedWithObject:panel handler:nil];
        [self waitForExpectationsWithTimeout:windowTransitionTimeout handler:nil];
        XCTAssertFalse(quickly.window.visible);
        NSTableView *expert = [advanced valueForKey:@"_tableView"];
        NSArray *rows = [advanced filteredAdvancedSettings];
        NSUInteger row = [rows indexOfObjectPassingTest:^BOOL(id object, NSUInteger idx, BOOL *stop) {
            return [object isKindOfClass:NSDictionary.class] && [object[kAdvancedSettingIdentifier] isEqualToString:@"MinTabWidth"];
        }];
        XCTAssertNotEqual(row, NSNotFound);
        if (row != NSNotFound) {
            NSView *name = [expert viewAtColumn:0 row:row makeIfNecessary:YES];
            XCTAssertEqualObjects(name.accessibilityIdentifier, @"MinTabWidth");
            NSScrollView *scroll = [advanced valueForKey:@"_pageScrollView"];
            const NSRect nameRect = [name convertRect:name.bounds toView:scroll.documentView];
            // AppKit rounds the viewport to pixels while row heights are fractional.
            XCTAssertTrue(NSContainsRect(NSInsetRect(scroll.documentVisibleRect, -1, -1), nameRect), @"Visible %@, name %@",
                          NSStringFromRect(scroll.documentVisibleRect), NSStringFromRect(nameRect));
            NSButton *reset = (NSButton *)[expert viewAtColumn:2 row:row makeIfNecessary:YES];
            XCTAssertFalse(reset.hidden);
            [self attachSettingsWindow:panel.window name:@"Expert setting source and reset"];
        }
    } @finally {
        [NSObject cancelPreviousPerformRequestsWithTarget:quickly];
        [quickly close];
        if (original) { [defaults setObject:original forKey:@"MinTabWidth"]; }
        else { [defaults removeObjectForKey:@"MinTabWidth"]; }
        sidebarSearch.stringValue = originalQuery;
        [panel close];
    }
}

- (void)testExpertResetButtonHandlesFilteredRowRemoval {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    iTermAdvancedSettingsViewController *advanced = [panel valueForKey:@"_advancedViewController"];
    NSTableView *table = [advanced valueForKey:@"_tableView"];
    NSSearchField *search = [advanced valueForKey:@"_searchField"];
    NSButton *exclude = [advanced valueForKey:@"_excludeDefaults"];
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    id original = [defaults objectForKey:@"MinTabWidth"];
    NSString *originalQuery = search.stringValue;
    NSControlStateValue originalState = exclude.state;
    @try {
        [defaults setInteger:123 forKey:@"MinTabWidth"];
        search.stringValue = @"MinTabWidth";
        exclude.state = NSControlStateValueOn;
        [advanced advancedSettingsDidChange:nil];
        XCTAssertEqual(table.numberOfRows, 2);
        NSButton *reset = (NSButton *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[2] row:1];
        XCTAssertFalse(reset.hidden);
        NSTextField *name = (NSTextField *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[0] row:1];
        XCTAssertTrue([name.toolTip containsString:NSLocalizedString(@"Saved preference", @"")]);
        [reset performClick:nil];
        XCTAssertNil([defaults objectForKey:@"MinTabWidth"]);
        XCTAssertEqual(table.numberOfRows, 0);
    } @finally {
        if (original) { [defaults setObject:original forKey:@"MinTabWidth"]; }
        else { [defaults removeObjectForKey:@"MinTabWidth"]; }
        search.stringValue = originalQuery;
        exclude.state = originalState;
        [advanced advancedSettingsDidChange:nil];
        [panel close];
    }
}

- (void)testOpenQuicklySettingsResultsReuseIndexOrderAndKeepScopes {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    NSSearchField *search = [panel valueForKey:@"searchField"];
    NSString *originalQuery = search.stringValue;
    SettingsQuicklyDelegate *delegate = [[SettingsQuicklyDelegate alloc] init];
    iTermOpenQuicklyModel *model = [[iTermOpenQuicklyModel alloc] init];
    model.delegate = delegate;
    @try {
        search.stringValue = @"an unrelated sidebar query";
        for (NSString *query in @[@"UseUnevenTabs", @"font", @"profiles"]) {
            NSArray *documents = [panel settingsDocumentsMatchingQuery:query];
            XCTAssertGreaterThan(documents.count, 0);
            [model updateWithQuery:[@"/, " stringByAppendingString:query]];
            XCTAssertEqual(model.items.count, MIN(40, documents.count));
            NSMutableSet *identifiers = [NSMutableSet set];
            for (NSUInteger i = 0; i < model.items.count; i++) {
                iTermOpenQuicklySettingItem *item = model.items[i];
                XCTAssertTrue([item isKindOfClass:iTermOpenQuicklySettingItem.class]);
                XCTAssertEqual([model objectAtIndex:i], item);
                XCTAssertEqual(item.document, documents[i]);
                XCTAssertEqualObjects(item.title.string, item.document.displayName);
                XCTAssertTrue([item.detail.string containsString:item.document.scope]);
                XCTAssertFalse([identifiers containsObject:item.identifier]);
                [identifiers addObject:item.identifier];
                XCTAssertNotNil(item.icon);
            }
            XCTAssertEqualObjects(search.stringValue, @"an unrelated sidebar query");
        }
        [model updateWithQuery:@"/,  "];
        XCTAssertEqual(model.items.count, 0);
        [model updateWithQuery:@"/"];
        XCTAssertEqual([model.items indexesOfObjectsPassingTest:^BOOL(id item, NSUInteger idx, BOOL *stop) {
            return [item isKindOfClass:iTermOpenQuicklySettingItem.class];
        }].count, 0);
        [model updateWithQuery:@"UseUnevenTabs"];
        XCTAssertTrue([model.items indexesOfObjectsPassingTest:^BOOL(id item, NSUInteger idx, BOOL *stop) {
            return [item isKindOfClass:iTermOpenQuicklySettingItem.class];
        }].count > 0);
        XCTAssertTrue([[[iTermOpenQuicklySettingsCommand alloc] init] supportsSettings]);
        XCTAssertFalse([[[iTermOpenQuicklyScriptCommand alloc] init] supportsSettings]);
    } @finally {
        search.stringValue = originalQuery;
        [panel close];
    }
}

- (void)testPointerWindowAndTabActionsHaveDistinctLocalizedNames {
    NSDictionary *names = [PointerPrefsController localizedActionMap];
    XCTAssertEqualObjects(names[kNewWindowWithProfilePointerAction],
                          NSLocalizedString(@"New Window With Profile…", @""));
    XCTAssertEqualObjects(names[kNewTabWithProfilePointerAction],
                          NSLocalizedString(@"New Tab With Profile…", @""));
    // The action picker resolves its selection by display name.
    XCTAssertEqual([NSSet setWithArray:names.allValues].count, names.count);
}

- (NSTableView *)tableInSidebar:(NSView *)sidebar {
    for (NSView *view in sidebar.subviews) {
        if ([view isKindOfClass:[NSScrollView class]]) {
            return (NSTableView *)[(NSScrollView *)view documentView];
        }
    }
    XCTFail(@"Missing settings category table");
    return nil;
}

- (void)testPageHeadingsFitNarrowAndWideWindowsInBothAppearances {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    NSRect originalFrame = window.frame;
    NSAppearance *originalAppearance = window.appearance;
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSTabViewItem *originalSelection = tabs.selectedTabViewItem;
    NSArray *pages = [panel valueForKey:@"_settingsPages"];
    @try {
        for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            window.appearance = [NSAppearance appearanceNamed:appearance];
            for (NSNumber *width in @[@820, @1280]) {
                [window setContentSize:NSMakeSize(width.doubleValue, 780)];
                for (id page in pages) {
                    [tabs selectTabViewItem:[page valueForKey:@"tabViewItem"]];
                    [window.contentView layoutSubtreeIfNeeded];
                    NSView *header = [panel valueForKey:@"_settingsHeader"];
                    NSTextField *title = header.subviews[0];
                    XCTAssertEqual(header.subviews.count, 1);
                    XCTAssertEqualWithAccuracy(NSMinX(title.frame), 32, 1);
                    XCTAssertGreaterThanOrEqual(title.font.pointSize, 28);
                    XCTAssertGreaterThanOrEqual(NSWidth(title.frame), title.intrinsicContentSize.width, @"%@", title.stringValue);
                    XCTAssertTrue(NSContainsRect(header.bounds, title.frame));
                    if (page == pages[0] || page == pages[2]) {
                        // Include the theme frame so AppKit draws the window backing
                        // as well as the transparent content and vibrant sidebar.
                        [window displayIfNeeded];
                        NSView *content = window.contentView.superview;
                        [window.effectiveAppearance performAsCurrentDrawingAppearance:^{
                            NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
                                initWithBitmapDataPlanes:NULL pixelsWide:NSWidth(content.bounds) * 2
                                pixelsHigh:NSHeight(content.bounds) * 2 bitsPerSample:8 samplesPerPixel:4
                                hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                                bytesPerRow:0 bitsPerPixel:0];
                            bitmap.size = content.bounds.size;
                            [content cacheDisplayInRect:content.bounds toBitmapImageRep:bitmap];
                            NSImage *image = [[NSImage alloc] initWithCGImage:bitmap.CGImage size:content.bounds.size];
                            XCTAttachment *attachment = [XCTAttachment attachmentWithImage:image];
                            attachment.name = [NSString stringWithFormat:@"Settings %@ %@ %@", title.stringValue, width, appearance];
                            attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
                            [self addAttachment:attachment];
                        }];
                    }
                }
            }
        }
    } @finally {
        window.appearance = originalAppearance;
        [tabs selectTabViewItem:originalSelection];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testAppBehaviorSectionsStayLeftAlignedInWideWindow {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    NSTabView *tabs = [[panel valueForKey:@"_generalPreferencesViewController"] tabView];
    @try {
        [panel showGlobalTabView:nil];
        [window setContentSize:NSMakeSize(1280, 780)];
        [window.contentView layoutSubtreeIfNeeded];
        NSView *document = tabs.tabViewItems.firstObject.view.superview;
        NSInteger headings = 0;
        for (NSView *view in document.subviews) {
            if ([view.accessibilityIdentifier hasPrefix:@"SettingsSection."]) {
                XCTAssertEqualWithAccuracy(NSMinX(view.frame), 32, 1);
                headings++;
            }
        }
        XCTAssertEqual(headings, tabs.numberOfTabViewItems);
        for (NSTabViewItem *section in tabs.tabViewItems) {
            NSView *page = section.view;
            XCTAssertNotNil([self descendantWithIdentifier:@"ProfileSwiftUIForm" inView:page], @"%@", section.label);
            [self checkControlsInSettingsView:page document:page];
        }
        NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
        XCTAssertEqualWithAccuracy(NSWidth(viewport.documentView.bounds), NSWidth(viewport.contentView.bounds), 1);
    } @finally {
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}


- (void)testSettingsPagesFitDefaultWindowSize {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSTabViewItem *originalSelection = tabs.selectedTabViewItem;
    NSArray *pages = [panel valueForKey:@"_settingsPages"];
    NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
    @try {
        [window setContentSize:NSMakeSize(1040, 720)];
        for (id page in pages) {
            [tabs selectTabViewItem:[page valueForKey:@"tabViewItem"]];
            [window.contentView layoutSubtreeIfNeeded];
            XCTAssertLessThanOrEqual(NSWidth(viewport.documentView.bounds),
                                     NSWidth(viewport.contentView.bounds) + 1, @"%@", [page valueForKey:@"title"]);
            NSString *identifier = [page valueForKey:@"identifier"];
            if ([identifier isEqualToString:@"arrangements"]) {
                NSView *preview = [[panel arrangements] valueForKey:@"previewView_"];
                NSRect frame = [preview convertRect:preview.bounds toView:viewport.documentView];
                XCTAssertLessThanOrEqual(NSMaxX(frame), NSWidth(viewport.documentView.bounds) + 1);
            } else if ([identifier isEqualToString:@"pointer"]) {
                NSTabView *pointerTabs = [[panel valueForKey:@"_pointerViewController"] valueForKey:@"_tabView"];
                [pointerTabs selectTabViewItem:pointerTabs.tabViewItems.lastObject];
                [window.contentView layoutSubtreeIfNeeded];
                NSView *bindings = [self descendantWithViewIdentifier:@"PointerBindingsCustomView"
                                                               inView:pointerTabs.tabViewItems.lastObject.view];
                XCTAssertNotNil(bindings);
                NSUInteger titledActions = 0;
                for (NSView *child in bindings.subviews) {
                    if ([child isKindOfClass:NSScrollView.class]) {
                        XCTAssertLessThanOrEqual(NSMaxX(child.frame), NSWidth(bindings.bounds) + 0.5);
                    } else if ([child isKindOfClass:NSButton.class]) {
                        NSButton *button = (NSButton *)child;
                        if (button.action == @selector(add:) || button.action == @selector(remove:)) {
                            XCTAssertGreaterThan(button.title.length, 0);
                            XCTAssertEqual(button.imagePosition, NSNoImage);
                            titledActions++;
                        }
                    }
                }
                XCTAssertEqual(titledActions, 2);
            } else if ([identifier isEqualToString:@"shortcuts"]) {
                id shortcuts = [panel valueForKey:@"_shortcutsViewController"];
                NSRect previous = NSZeroRect;
                for (NSString *key in @[@"_actionsViewController", @"_snippetsViewController"]) {
                    NSView *editor = [[shortcuts valueForKey:key] view];
                    for (NSView *child in editor.subviews) {
                        if ([child isKindOfClass:NSScrollView.class]) {
                            NSRect rect = [child convertRect:child.bounds toView:viewport.documentView];
                            if (!NSEqualRects(previous, NSZeroRect)) {
                                XCTAssertEqualWithAccuracy(NSMinX(rect), NSMinX(previous), 1);
                                XCTAssertEqualWithAccuracy(NSWidth(rect), NSWidth(previous), 1);
                            }
                            previous = rect;
                        }
                        if ([child isKindOfClass:NSSearchField.class]) {
                            XCTAssertLessThanOrEqual(NSMaxX(child.frame), NSWidth(editor.bounds));
                        }
                    }
                }
            } else if ([identifier isEqualToString:@"advanced"]) {
                NSTableView *table = [[panel valueForKey:@"_advancedViewController"] valueForKey:@"_tableView"];
                CGFloat columnsWidth = 0;
                for (NSTableColumn *column in table.tableColumns) {
                    columnsWidth += column.width;
                }
                XCTAssertLessThanOrEqual(columnsWidth, NSWidth(table.bounds) + 1);
            }
            [window displayIfNeeded];
            NSView *content = window.contentView.superview;
            [window.effectiveAppearance performAsCurrentDrawingAppearance:^{
                NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
                    initWithBitmapDataPlanes:NULL pixelsWide:NSWidth(content.bounds) * 2
                    pixelsHigh:NSHeight(content.bounds) * 2 bitsPerSample:8 samplesPerPixel:4
                    hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                    bytesPerRow:0 bitsPerPixel:0];
                bitmap.size = content.bounds.size;
                [content cacheDisplayInRect:content.bounds toBitmapImageRep:bitmap];
                NSImage *image = [[NSImage alloc] initWithCGImage:bitmap.CGImage size:content.bounds.size];
                XCTAttachment *attachment = [XCTAttachment attachmentWithImage:image];
                attachment.name = [NSString stringWithFormat:@"Default Settings %@", [page valueForKey:@"title"]];
                attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
                [self addAttachment:attachment];
            }];
        }
    } @finally {
        [tabs selectTabViewItem:originalSelection];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)checkControlsInSettingsView:(NSView *)view document:(NSView *)document {
    if (view.isHidden) { return; }
    if ([view isKindOfClass:NSScrollView.class]) {
        NSScrollView *scroll = (NSScrollView *)view;
        if ([NSStringFromClass(scroll.class) isEqualToString:@"iTermProfileUnifiedScrollView"]) {
            XCTAssertFalse(scroll.hasHorizontalScroller);
            XCTAssertLessThanOrEqual(NSWidth(scroll.documentView.bounds), NSWidth(scroll.contentView.bounds) + 1);
            [self checkControlsInSettingsView:scroll.documentView document:scroll.documentView];
        } else if ([NSStringFromClass(scroll.class) isEqualToString:@"iTermSettingsContentView"] ||
                   [scroll.accessibilityIdentifier isEqualToString:@"SettingsSections"] ||
                   [scroll.accessibilityIdentifier isEqualToString:@"ExpertSettingsPage"]) {
            [self checkControlsInSettingsView:scroll.documentView document:scroll.documentView];
        }
        return;  // Tables and other bounded list editors scroll independently.
    }
    if ([view isKindOfClass:NSControl.class]) {
        if ([view isKindOfClass:NSTextField.class] && ![(NSTextField *)view isEditable]) { return; }
        const NSRect rect = [view convertRect:view.bounds toView:document];
        XCTAssertGreaterThanOrEqual(NSMinX(rect), -1, @"%@ %@", view, NSStringFromRect(rect));
        XCTAssertLessThanOrEqual(NSMaxX(rect), NSWidth(document.bounds) + 1,
                                 @"%@ %@ in %@", view, NSStringFromRect(rect), NSStringFromRect(document.bounds));
        return;
    }
    for (NSView *child in view.subviews) { [self checkControlsInSettingsView:child document:document]; }
}

- (void)testSettingsControlsRemainReachableAtNarrowAndWideWidths {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    NSRect originalFrame = window.frame;
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSTabViewItem *originalSelection = tabs.selectedTabViewItem;
    @try {
        for (NSNumber *width in @[@820, @1040, @1280]) {
            [window setContentSize:NSMakeSize(width.doubleValue, 720)];
            for (NSTabViewItem *page in tabs.tabViewItems) {
                [tabs selectTabViewItem:page];
                [window.contentView layoutSubtreeIfNeeded];
                [self checkControlsInSettingsView:page.view document:page.view];
            }
        }
    } @finally {
        [tabs selectTabViewItem:originalSelection];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testAppearancePopupsReceiveMouseHitsAfterDisplay {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    id appearance = [panel valueForKey:@"_appearancePreferencesViewController"];
    id savedTheme = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyTabStyle];
    @try {
        [window makeKeyAndOrderFront:nil];
        [panel showAppearanceTabView:nil];
        [window.contentView layoutSubtreeIfNeeded];
        [window displayIfNeeded];
        XCTestExpectation *displayed = [self expectationWithDescription:@"Settings window displayed"];
        dispatch_async(dispatch_get_main_queue(), ^{ [displayed fulfill]; });
        [self waitForExpectations:@[displayed] timeout:5];
        for (NSString *key in @[@"_tabStyle", @"_tabPosition", @"_statusBarPosition"]) {
            NSPopUpButton *popup = [appearance valueForKey:key];
            NSView *root = window.contentView;
            NSPoint center = NSMakePoint(NSMidX(popup.bounds), NSMidY(popup.bounds));
            NSView *hit = [root hitTest:[popup convertPoint:center toView:root.superview]];
            XCTAssertEqual(popup.window, window, @"%@", key);
            XCTAssertTrue(hit == popup || [hit isDescendantOf:popup], @"%@ hit %@", key, hit);
        }
        NSPopUpButton *theme = [appearance valueForKey:@"_tabStyle"];
        NSInteger next = theme.indexOfSelectedItem == 0 ? 1 : 0;
        NSMenuItem *choice = [theme itemAtIndex:next];
        [theme.menu performActionForItemAtIndex:next];
        XCTAssertEqual(theme.selectedItem, choice);
        XCTAssertEqual([iTermPreferences intForKey:kPreferenceKeyTabStyle], choice.tag);
    } @finally {
        [iTermPreferences setObject:savedTheme forKey:kPreferenceKeyTabStyle];
        [panel close];
    }
}

- (void)testAppearanceControlsStayLeftAlignedWhenWindowWidens {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    id appearance = [panel valueForKey:@"_appearancePreferencesViewController"];
    NSTabView *tabs = [appearance tabView];
    NSView *theme = [appearance valueForKey:@"_tabStyle"];
    @try {
        [[panel valueForKey:@"_tabView"] selectTabViewItem:[self tabWithIdentifier:@"appearance" inPanel:panel]];
        [window setContentSize:NSMakeSize(1040, 720)];
        [window.contentView layoutSubtreeIfNeeded];
        NSRect initial = [theme convertRect:theme.bounds toView:tabs.tabViewItems.firstObject.view];
        [window setContentSize:NSMakeSize(1400, 720)];
        [window.contentView layoutSubtreeIfNeeded];
        NSRect widened = [theme convertRect:theme.bounds toView:tabs.tabViewItems.firstObject.view];
        XCTAssertEqualWithAccuracy(NSMinX(initial), NSMinX(widened), 1);
        XCTAssertEqualWithAccuracy(NSWidth(initial), NSWidth(widened), 1);
        XCTAssertNotNil([self descendantWithIdentifier:@"ProfileSwiftUIForm" inView:tabs.tabViewItems.firstObject.view]);
        XCTAssertLessThan(NSHeight(tabs.tabViewItems.firstObject.view.frame), 360);
    } @finally {
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testKeyboardSectionsStayLeftAligned {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    NSTabView *pages = [panel valueForKey:@"_tabView"];
    NSTabViewItem *originalPage = pages.selectedTabViewItem;
    NSTabView *sections = [[panel valueForKey:@"_keysViewController"] tabView];
    NSTabViewItem *originalSection = sections.selectedTabViewItem;
    @try {
        [panel showKeyboardTabView:nil];
        for (NSNumber *width in @[@680, @820, @1040, @1400]) {
          [window setContentSize:NSMakeSize(width.doubleValue, 720)];
          [window.contentView layoutSubtreeIfNeeded];
          NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
          XCTAssertEqualWithAccuracy(NSWidth(viewport.documentView.bounds), NSWidth(viewport.contentView.bounds), 1);
          for (NSTabViewItem *section in sections.tabViewItems) {
            [sections selectTabViewItem:section];
            [window.contentView layoutSubtreeIfNeeded];
            NSView *page = section.view;
            XCTAssertNotNil([self descendantWithIdentifier:@"ProfileSwiftUIForm" inView:page]);
            [self checkControlsInSettingsView:page document:page];
            NSView *group = page.subviews.firstObject;
            XCTAssertNotNil(group, @"%@", section.label);
            XCTAssertGreaterThanOrEqual(NSMinX(group.frame), 0, @"%@", section.label);
            XCTAssertLessThanOrEqual(NSMinX(group.frame), 40, @"%@", section.label);
            XCTAssertLessThanOrEqual(NSMaxX(group.frame), NSWidth(page.bounds) + 1,
                                     @"%@", section.label);
          }
        }
    } @finally {
        [sections selectTabViewItem:originalSection];
        [pages selectTabViewItem:originalPage];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (NSView *)descendantWithIdentifier:(NSString *)identifier inView:(NSView *)root {
    if ([root.accessibilityIdentifier isEqualToString:identifier]) {
        return root;
    }
    for (NSView *child in root.subviews) {
        NSView *found = [self descendantWithIdentifier:identifier inView:child];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (NSView *)descendantWithViewIdentifier:(NSString *)identifier inView:(NSView *)root {
    if ([root.identifier isEqualToString:identifier]) {
        return root;
    }
    for (NSView *child in root.subviews) {
        NSView *found = [self descendantWithViewIdentifier:identifier inView:child];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (NSScrollView *)workspaceScrollIn:(NSView *)view {
    if (view.hidden) { return nil; }
    if ([view isKindOfClass:NSScrollView.class]) { return (NSScrollView *)view; }
    for (NSView *child in view.subviews) {
        NSScrollView *scroll = [self workspaceScrollIn:child];
        if (scroll) { return scroll; }
    }
    return nil;
}

- (void)verifyProfilePagesFitInWindow:(PreferencePanel *)panel {
    NSView *root = [[panel valueForKey:@"_profilesViewController"] view];
    NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
    const NSRect original = panel.window.frame;
    id profiles = [panel valueForKey:@"_profilesViewController"];
    for (NSString *key in @[@"_generalViewController", @"_colorsViewController", @"_textViewController",
                           @"_windowViewController", @"_terminalViewController", @"_sessionViewController",
                           @"_keysViewController", @"_advancedViewController"]) {
        NSViewController *controller = [profiles valueForKey:key];
        XCTAssertEqual(controller.view.window, panel.window, @"%@ must retain a window for sheets", key);
    }
    for (NSString *task in @[@"launch", @"appearance", @"input", @"session", @"automation"]) {
        [root selectWorkspaceTask:task];
        [panel.window.contentView layoutSubtreeIfNeeded];
        NSView *host = [self descendantWithIdentifier:@"ProfileWorkspaceHost" inView:root];
        XCTAssertNotNil(host);
        XCTAssertEqualWithAccuracy(NSWidth(host.bounds), NSWidth(root.bounds), 1);
        XCTAssertEqualWithAccuracy(NSWidth(viewport.documentView.bounds), NSWidth(viewport.contentView.bounds), 1);
        NSScrollView *scroll = [self workspaceScrollIn:host];
        XCTAssertNotNil(scroll);
        [self checkControlsInSettingsView:host document:host];
        XCTAssertTrue(NSEqualRects(original, panel.window.frame));
    }
}

- (void)testEveryExistingCategoryRemainsReachableFromSidebar {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    NSView *sidebar = [panel valueForKey:@"_settingsSidebar"];
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSArray *pages = [panel valueForKey:@"_settingsPages"];
    NSArray<NSTabViewItem *> *navigation = [pages valueForKey:@"tabViewItem"];
    NSTableView *table = [self tableInSidebar:sidebar];
    XCTAssertEqual(navigation.count, 8);
    XCTAssertEqual(pages.count, 8);
    XCTAssertEqual([NSSet setWithArray:[pages valueForKey:@"identifier"]].count, 8);
    XCTAssertEqualObjects(navigation, tabs.tabViewItems);
    XCTAssertEqualObjects([navigation valueForKey:@"identifier"], [pages valueForKey:@"identifier"]);
    XCTAssertEqual(table.numberOfRows, 12);
    XCTAssertTrue(window.styleMask & NSWindowStyleMaskFullSizeContentView);
    XCTAssertTrue(window.titlebarAppearsTransparent);
    XCTAssertEqual(window.titleVisibility, NSWindowTitleHidden);
    for (NSInteger row = 0; row < table.numberOfRows; row++) {
        const BOOL isPage = [pages indexesOfObjectsPassingTest:^BOOL(id page, NSUInteger index, BOOL *stop) {
            return [sidebar rowFor:page] == row;
        }].count > 0;
        XCTAssertEqual([table.delegate tableView:table shouldSelectRow:row], isPage);
    }
    NSRect tabFrame = [tabs convertRect:tabs.bounds toView:window.contentView];
    XCTAssertGreaterThanOrEqual(NSMinX(tabFrame), NSMaxX(sidebar.frame));
    const NSRect stableFrame = window.frame;
    XCTAssertGreaterThanOrEqual(NSHeight(window.contentView.bounds), 560);
    XCTAssertNil(window.toolbar);
    for (NSInteger index = 0; index < navigation.count; index++) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:[sidebar rowFor:pages[index]]] byExtendingSelection:NO];
        XCTAssertEqual(tabs.selectedTabViewItem, navigation[index]);
        XCTAssertEqualObjects([sidebar valueForKey:@"selectedIndex"], @(index));
        XCTAssertNotNil(navigation[index].view);
        XCTAssertGreaterThan([[pages[index] valueForKey:@"title"] length], 0);
        NSView *header = [panel valueForKey:@"_settingsHeader"];
        NSTextField *heading = (NSTextField *)header.subviews.firstObject;
        XCTAssertEqualObjects(heading.stringValue, [pages[index] valueForKey:@"title"]);
        XCTAssertEqual(header.subviews.count, 1);
        XCTAssertTrue(NSEqualRects(window.frame, stableFrame));
    }
    [panel showGlobalTabView:nil];
    [panel resizeWindowForTabViewItem:tabs.selectedTabViewItem animated:NO];
    XCTAssertEqualObjects([sidebar valueForKey:@"selectedIndex"], @0);
    [panel showProfilesTabView:nil];
    ProfilePreferencesViewController *profiles = [panel valueForKey:@"_profilesViewController"];
    [panel resizeWindowForTabViewItem:tabs.selectedTabViewItem animated:NO];
    XCTAssertEqualObjects([sidebar valueForKey:@"selectedIndex"], @2);
    [window.contentView layoutSubtreeIfNeeded];
    NSView *workspace = [self descendantWithIdentifier:@"ProfileWorkspaceHost" inView:profiles.view];
    XCTAssertNotNil(workspace);
    NSRect profileFrame = [workspace convertRect:workspace.bounds toView:window.contentView];
    XCTAssertGreaterThanOrEqual(NSMinX(profileFrame), NSMaxX(sidebar.frame));
    XCTAssertLessThanOrEqual(NSMaxX(profileFrame), NSWidth(window.contentView.bounds) + 1);
    NSTableCellView *cell = [table viewAtColumn:0 row:[sidebar rowFor:pages[2]] makeIfNecessary:YES];
    XCTAssertEqualObjects(cell.textField.stringValue, [pages[2] valueForKey:@"title"]);
    XCTAssertTrue(NSContainsRect(cell.bounds, cell.textField.frame));
    [self verifyProfilePagesFitInWindow:panel];
    [panel close];
}

- (void)testSectionsShareOneDocumentAndDeepLinksScrollWithoutHidingSiblings {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    NSArray *pages = [panel valueForKey:@"_settingsPages"];
    for (id page in pages) {
        id controller = [page valueForKey:@"controller"];
        if ([controller isKindOfClass:ProfilePreferencesViewController.class]) { continue; }
        if (![controller respondsToSelector:@selector(tabView)]) { continue; }
        NSTabView *tabs = [controller tabView];
        if (!tabs) { continue; }
        [[panel valueForKey:@"_tabView"] selectTabViewItem:[page valueForKey:@"tabViewItem"]];
        [window.contentView layoutSubtreeIfNeeded];
        NSView *document = tabs.tabViewItems.firstObject.view.superview;
        XCTAssertTrue(document.isFlipped);
        for (NSTabViewItem *item in tabs.tabViewItems) {
            [tabs selectTabViewItem:item];
            [window.contentView layoutSubtreeIfNeeded];
            CGFloat bottom = 0;
            for (NSTabViewItem *sibling in tabs.tabViewItems) {
                XCTAssertEqual(sibling.view.superview, document);
                XCTAssertFalse(sibling.view.hidden);
                XCTAssertGreaterThan(NSMinY(sibling.view.frame), bottom);
                XCTAssertTrue(NSContainsRect(document.bounds, sibling.view.frame));
                bottom = NSMaxY(sibling.view.frame);
            }
            NSScrollView *scroll = document.enclosingScrollView;
            XCTAssertTrue(NSIntersectsRect(scroll.documentVisibleRect, item.view.frame));
        }
    }
    [panel close];
}


- (void)testProgrammaticNavigationDoesNotReenterUserSelection {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    NSView *sidebar = [panel valueForKey:@"_settingsSidebar"];
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    id original = [sidebar valueForKey:@"onSelect"];
    __block NSInteger callbacks = 0;
    [sidebar setValue:[^(id page) { callbacks++; } copy] forKey:@"onSelect"];
    [panel showMouseTabView:nil];
    XCTAssertEqualObjects([sidebar valueForKey:@"selectedIndex"], @5);
    XCTAssertEqual(tabs.selectedTabViewItem, [self tabWithIdentifier:@"pointer" inPanel:panel]);
    XCTAssertEqual(callbacks, 0);
    [sidebar setValue:original forKey:@"onSelect"];
    [panel close];
}

- (void)testSessionEditorKeepsItsProfileOnlyLayout {
    PreferencePanel *panel = [PreferencePanel sessionsInstance];
    XCTAssertNotNil(panel.window);
    XCTAssertNil([panel valueForKey:@"_settingsSidebar"]);
    XCTAssertFalse(panel.window.toolbar.visible);
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    XCTAssertEqual(tabs.numberOfTabViewItems, 1);
    XCTAssertEqual([[panel valueForKey:@"_settingsPages"] count], 1u);
    XCTAssertNil([panel valueForKey:@"_generalPreferencesViewController"]);
    XCTAssertNil([PreferencePanel visibleSessionEditor]);
    XCTAssertEqual(tabs.selectedTabViewItem, [panel valueForKey:@"_profilesTabViewItem"]);
    XCTAssertEqualObjects([panel valueForKey:@"preferencePanelNavigationWidth"], @0);
    [self verifyProfilePagesFitInWindow:panel];
    [panel close];
}

- (void)testSessionEditorRevealsProfileActionsAndReturnsToNameOnExplicitOpen {
    ProfileModel *model = [ProfileModel sessionsInstance];
    NSMutableDictionary *profile = [[[ProfileModel sharedInstance] defaultProfile] mutableCopy];
    NSString *guid = [ProfileModel freshGuid];
    profile[KEY_ORIGINAL_GUID] = profile[KEY_GUID];
    profile[KEY_GUID] = guid;
    profile[KEY_NAME] = @"Session Editor Test";
    [model addBookmark:profile];
    PreferencePanel *panel = [PreferencePanel sessionsInstance];
    @try {
        [panel openToProfileWithGuid:guid selectGeneralTab:NO tmux:NO scope:nil showWindow:NO];
        XCTAssertNil([PreferencePanel visibleSessionEditor]);
        XCTAssertEqualObjects(panel.currentProfileGuid, guid);
        ProfilePreferencesViewController *profiles = [panel valueForKey:@"_profilesViewController"];
        NSView *root = profiles.view;
        id general = [profiles valueForKey:@"_generalViewController"];
        NSView *list = [general valueForKey:@"profiles"];
        NSButton *copy = [general valueForKey:@"copySettingsToProfile"];
        NSTextField *name = [general valueForKey:@"profileNameFieldForEditCurrentSession"];
        [root selectWorkspaceTask:@"appearance"];
        [root showSessionProfiles];
        [panel.window.contentView layoutSubtreeIfNeeded];
        XCTAssertEqualObjects([root valueForKey:@"selectedWorkspaceTask"], @"launch");
        XCTAssertEqual(list.window, panel.window);
        XCTAssertFalse(list.hiddenOrHasHiddenAncestor);
        XCTAssertGreaterThan(NSHeight(list.bounds), 150);
        XCTAssertEqual(copy.target, profiles);
        XCTAssertTrue(copy.enabled);
        XCTAssertEqual(copy.window, panel.window);
        [root selectWorkspaceTask:@"input"];
        [panel openToProfileWithGuid:guid selectGeneralTab:NO tmux:NO scope:nil showWindow:NO];
        XCTAssertEqualObjects([root valueForKey:@"selectedWorkspaceTask"], @"input");
        [panel openToProfileWithGuid:guid selectGeneralTab:YES tmux:NO scope:nil showWindow:YES];
        [panel.window.contentView layoutSubtreeIfNeeded];
        XCTAssertEqual([PreferencePanel visibleSessionEditor], panel);
        XCTAssertEqualObjects([root valueForKey:@"selectedWorkspaceTask"], @"launch");
        XCTAssertEqual(name.window, panel.window);
        XCTAssertFalse(name.hiddenOrHasHiddenAncestor);
        XCTAssertEqualObjects(name.stringValue, profile[KEY_NAME]);
        XCTAssertEqual(panel.window.firstResponder, name.currentEditor);
        XCTAssertNotNil(name.currentEditor);
        const NSRect originalFrame = panel.window.frame;
        for (NSNumber *width in @[@820, @1280]) {
            [panel.window setContentSize:NSMakeSize(width.doubleValue, 780)];
            [panel.window.contentView layoutSubtreeIfNeeded];
            NSRect frame = [list convertRect:list.bounds toView:root];
            XCTAssertEqualWithAccuracy(NSMinX(frame), NSWidth(root.bounds) - NSMaxX(frame), 2);
            [self attachSettingsWindow:panel.window name:[NSString stringWithFormat:@"Edit Session %@", width]];
        }
        [panel.window setFrame:originalFrame display:NO];
    } @finally {
        [panel close];
        [model removeProfileWithGuid:guid];
    }
    XCTAssertNil([PreferencePanel visibleSessionEditor]);
}

- (void)testSearchRevealsProfileSettingAndSidebarDismissesHighlight {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    [panel showGlobalTabView:nil];
    NSSearchField *search = [panel valueForKey:@"searchField"];
    search.stringValue = [NSLocalizedString(@"Font:", @"Font setting search")
                         stringByTrimmingCharactersInSet:NSCharacterSet.punctuationCharacterSet];
    ProfilePreferencesViewController *profiles = [panel valueForKey:@"_profilesViewController"];
    iTermPreferencesBaseViewController *text = [profiles valueForKey:@"_textViewController"];
    NSButton *nonAscii = [text valueForKey:@"_useNonAsciiFont"];
    XCTAssertEqualObjects(nonAscii.title, NSLocalizedString(@"Use a different font for non-ASCII text", @"Font setting"));
    iTermPreferencesSearchDocument *fontDocument = nil;
    for (iTermPreferencesSearchDocument *document in [panel searchResults]) {
        if ([document.ownerIdentifier isEqualToString:text.documentOwnerIdentifier]) {
            fontDocument = document;
            break;
        }
    }
    XCTAssertNotNil(fontDocument);
    BOOL switched = NO;
    XCTAssertTrue([panel revealDocument:fontDocument switchingTabs:&switched switchingInnerTabs:NULL]);
    XCTAssertTrue(switched);
    NSView *sidebar = [panel valueForKey:@"_settingsSidebar"];
    XCTAssertEqualObjects([sidebar valueForKey:@"selectedIndex"], @2);
    NSView *scrim = [panel valueForKey:@"_scrim"];
    XCTAssertNotNil([scrim valueForKey:@"cutoutView"]);
    [[self tableInSidebar:sidebar] selectRowIndexes:[NSIndexSet indexSetWithIndex:[sidebar rowFor:[panel valueForKey:@"_settingsPages"][1]]]
                             byExtendingSelection:NO];
    XCTAssertNil([panel valueForKey:@"_scrim"]);
    search.stringValue = @"";
    [panel close];
}

- (void)testSearchRevealsRegroupedProfileControlInNarrowWindow {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    id profiles = [panel valueForKey:@"_profilesViewController"];
    iTermPreferencesBaseViewController *general = [profiles valueForKey:@"_generalViewController"];
    iTermPreferencesSearchDocument *directory = nil;
    for (iTermPreferencesSearchDocument *document in general.searchableViewControllerDocuments) {
        if ([document.identifier isEqualToString:KEY_CUSTOM_DIRECTORY]) {
            directory = document;
        }
    }
    XCTAssertNotNil(directory);
    @try {
        [window setContentSize:NSMakeSize(820, 560)];
        [panel showGlobalTabView:nil];
        XCTAssertTrue([panel revealDocument:directory switchingTabs:NULL switchingInnerTabs:NULL]);
        [window.contentView layoutSubtreeIfNeeded];
        NSView *target = [[panel valueForKey:@"_scrim"] valueForKey:@"cutoutView"];
        NSScrollView *scroll = target.enclosingScrollView;
        XCTAssertNotNil(target);
        XCTAssertNotNil(scroll);
        NSRect visibleTarget = [target convertRect:target.bounds toView:scroll.documentView];
        XCTAssertTrue(NSContainsRect(scroll.documentVisibleRect, visibleTarget));
        XCTAssertEqualObjects([[[panel valueForKey:@"_profilesViewController"] view] valueForKey:@"selectedWorkspaceTask"], @"launch");
        XCTAssertEqualObjects([[panel valueForKey:@"_settingsSidebar"] valueForKey:@"selectedIndex"], @2);
    } @finally {
        [panel showGlobalTabView:nil];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testSidebarSearchKeepsItsOptionsWithoutAToolbar {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    NSSearchField *search = [panel valueForKey:@"searchField"];
    XCTAssertTrue([search isDescendantOf:[panel valueForKey:@"_settingsSidebar"]]);
    XCTAssertEqual((id)search.delegate, panel);
    XCTAssertEqualObjects(search.accessibilityLabel, NSLocalizedString(@"Search Settings", @"Settings search"));
    NSMenuItem *option = search.searchMenuTemplate.itemArray.firstObject;
    XCTAssertNotNil(option);
    XCTAssertEqual(option.target, panel);
    XCTAssertTrue([panel validateMenuItem:option]);
    const NSControlStateValue originalState = option.state;
    @try {
        XCTAssertTrue([NSApp sendAction:option.action to:option.target from:option]);
        XCTAssertTrue([panel validateMenuItem:option]);
        XCTAssertNotEqual(option.state, originalState);
        [panel showProfilesTabView:nil];
        XCTAssertEqual([panel valueForKey:@"searchField"], search);
        XCTAssertTrue([panel validateMenuItem:option]);
        XCTAssertNotEqual(option.state, originalState);
    } @finally {
        [panel validateMenuItem:option];
        if (option.state != originalState) {
            [NSApp sendAction:option.action to:option.target from:option];
        }
        [panel close];
    }
}

- (void)testDynamicProfileWriteSkipsMissingOrReadOnlyProfiles {
    iTermDynamicProfileManager *manager = [iTermDynamicProfileManager sharedInstance];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSData *original = [@"original contents" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([original writeToFile:path atomically:YES]);
    @try {
        [manager writeModifiedProfile:nil toFile:path];
        [manager writeModifiedProfile:@{KEY_GUID: @"gone"} toFile:path];
        XCTAssertEqualObjects([NSData dataWithContentsOfFile:path], original);
    } @finally {
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    }
}

- (void)testMainScreenPickerNeverSelectsSeparator {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    id profiles = [panel valueForKey:@"_profilesViewController"];
    id controller = [profiles valueForKey:@"_windowViewController"];
    NSPopUpButton *screen = [controller valueForKey:@"_screen"];
    NSInteger original = screen.selectedTag;
    @try {
        XCTAssertTrue([screen selectItemWithTag:0]);
        XCTAssertFalse(screen.selectedItem.separatorItem);
        XCTAssertGreaterThan(screen.title.length, 0);
    } @finally {
        [screen selectItemWithTag:original];
        [panel close];
    }
}

- (void)testSearchResultsShowEmptyStateAndReturnActivatesFirstMatch {
    iTermPreferencesSearchEngineResultsWindowController *results = [[iTermPreferencesSearchEngineResultsWindowController alloc] init];
    SettingsSearchDelegate *delegate = [[SettingsSearchDelegate alloc] init];
    results.delegate = delegate;
    (void)results.window;
    NSTableView *table = [results valueForKey:@"_tableView"];
    @try {
        results.documents = @[];
        XCTAssertEqual(results.window.alphaValue, 1);
        XCTAssertEqual(table.numberOfRows, 1);
        XCTAssertFalse([table.delegate tableView:table shouldSelectRow:0]);
        [results insertNewline:nil];
        XCTAssertNil(delegate.activated);
        iTermPreferencesSearchDocument *document = [iTermPreferencesSearchDocument
            documentWithDisplayName:@"Font" identifier:@"Font" keywordPhrases:@[]];
        document.pathComponents = @[@"Profiles", @"Text"];
        document.scope = @"Selected profile";
        results.documents = @[document];
        NSTableCellView *cell = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
        XCTAssertTrue([cell.toolTip containsString:@"Profiles › Text"]);
        for (NSView *label in cell.subviews) {
            XCTAssertTrue(NSContainsRect(cell.bounds, label.frame));
        }
        [results.window.contentView layoutSubtreeIfNeeded];
        NSView *content = results.window.contentView;
        NSBitmapImageRep *bitmap = [content bitmapImageRepForCachingDisplayInRect:content.bounds];
        [content cacheDisplayInRect:content.bounds toBitmapImageRep:bitmap];
        NSImage *image = [[NSImage alloc] initWithCGImage:bitmap.CGImage size:content.bounds.size];
        XCTAttachment *attachment = [XCTAttachment attachmentWithImage:image];
        attachment.name = @"Settings search result layout";
        attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
        [self addAttachment:attachment];
        [results insertNewline:nil];
        XCTAssertEqual(delegate.previewed, document);
        XCTAssertEqual(delegate.activated, document);
        results.documents = @[];
        XCTAssertNil(results.selectedDocument);
        [results moveDown:nil];
        XCTAssertNil(results.selectedDocument);
    } @finally {
        [results close];
    }
}

- (void)testSearchRanksTitlesAndPreservesDifferentScopes {
    iTermPreferencesSearchEngine *engine = [[iTermPreferencesSearchEngine alloc] init];
    iTermPreferencesSearchDocument *keyword = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"A rendering option" identifier:@"Other" keywordPhrases:@[@"font"]];
    iTermPreferencesSearchDocument *app = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"Font" identifier:@"SharedFont" keywordPhrases:@[]];
    app.ownerIdentifier = @"App";
    iTermPreferencesSearchDocument *profile = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"Font" identifier:@"SharedFont" keywordPhrases:@[]];
    profile.ownerIdentifier = @"Profile";
    profile.pathComponents = @[@"Profiles", @"Text"];
    iTermPreferencesSearchDocument *duplicate = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"Font" identifier:@"SharedFont" keywordPhrases:@[]];
    duplicate.ownerIdentifier = profile.ownerIdentifier;
    duplicate.pathComponents = profile.pathComponents;
    XCTAssertNotEqualObjects(duplicate.docid, profile.docid);
    for (iTermPreferencesSearchDocument *document in @[keyword, app, profile, duplicate]) {
        [engine addDocumentToIndex:document];
    }
    NSArray *results = [engine documentsMatchingQuery:@"font"];
    XCTAssertEqual(results.count, 3);
    XCTAssertEqualObjects([[results valueForKey:@"ownerIdentifier"] firstObject], @"App");
    XCTAssertEqual(results.lastObject, keyword);
    XCTAssertEqualObjects([engine documentsMatchingQuery:@"profiles font"], (@[profile]));
    XCTAssertEqual([engine documentsMatchingQuery:@"  \n"].count, 0);
    XCTAssertEqual([engine documentsMatchingQuery:@"\"\""].count, 0);
}

- (void)testSearchIndexSnapshotKeepsItsPathWhenControllerMetadataChanges {
    iTermPreferencesSearchDocument *source = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"Font" identifier:@"Font" keywordPhrases:@[]];
    source.pathComponents = @[@"Profiles", @"Text"];
    iTermPreferencesSearchDocument *snapshot = [source copy];
    XCTAssertEqualObjects(snapshot, source);
    XCTAssertFalse(snapshot == source);
    iTermPreferencesSearchEngine *engine = [[iTermPreferencesSearchEngine alloc] init];
    [engine addDocumentToIndex:snapshot];
    source.pathComponents = @[@"Other"];
    XCTAssertEqualObjects(snapshot.pathComponents, (@[@"Profiles", @"Text"]));
    XCTAssertEqualObjects([engine documentsMatchingQuery:@"profiles font"], (@[snapshot]));
    XCTAssertEqual([engine documentsMatchingQuery:@"other font"].count, 0);
}

- (void)testSearchResultsFitScreenEdgesAndRecoverTheirHeightAndScrollPosition {
    iTermPreferencesSearchEngineResultsWindowController *results = [[iTermPreferencesSearchEngineResultsWindowController alloc] init];
    iTermPreferencesSearchDocument *document = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"Font" identifier:@"Font" keywordPhrases:@[]];
    NSMutableArray *documents = [NSMutableArray array];
    for (NSInteger i = 0; i < 40; i++) {
        [documents addObject:document];
    }
    @try {
        // Exercise loading via the data setter, without loading the window first.
        results.documents = documents;
        const NSRect smallScreen = NSMakeRect(-700, 100, 600, 400);
        const NSRect middle = NSMakeRect(-160, 300, 200, 28);
        [results positionRelativeToSearchRect:middle visibleFrame:smallScreen];
        XCTAssertTrue(NSContainsRect(smallScreen, results.window.frame));
        XCTAssertLessThan(NSMaxY(results.window.frame), NSMinY(middle));
        const CGFloat shortHeight = NSHeight(results.window.frame);

        const NSRect largeScreen = NSMakeRect(-700, 100, 1200, 900);
        const NSRect high = NSMakeRect(-650, 900, 200, 28);
        [results positionRelativeToSearchRect:high visibleFrame:largeScreen];
        XCTAssertGreaterThan(NSHeight(results.window.frame), shortHeight);
        XCTAssertTrue(NSContainsRect(largeScreen, results.window.frame));

        const NSRect low = NSMakeRect(-160, 120, 200, 28);
        [results positionRelativeToSearchRect:low visibleFrame:smallScreen];
        XCTAssertGreaterThan(NSMinY(results.window.frame), NSMaxY(low));
        XCTAssertTrue(NSContainsRect(smallScreen, results.window.frame));

        [results.window.contentView layoutSubtreeIfNeeded];
        NSTableView *table = [results valueForKey:@"_tableView"];
        [table scrollRowToVisible:39];
        XCTAssertFalse(NSIntersectsRect(table.visibleRect, [table rectOfRow:0]));
        results.documents = documents;
        XCTAssertTrue(NSIntersectsRect(table.visibleRect, [table rectOfRow:0]));
    } @finally {
        [results close];
    }
}

- (void)testSearchPathsFollowRegroupedNavigation {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    NSSearchField *field = [panel valueForKey:@"searchField"];
    NSString *original = field.stringValue;
    @try {
        field.stringValue = @"PromptOnQuit";
        NSArray<iTermPreferencesSearchDocument *> *results = [panel searchResults];
        iTermPreferencesSearchDocument *document = results.firstObject;
        XCTAssertEqualObjects(document.identifier, @"PromptOnQuit");
        XCTAssertTrue([document.pathComponents containsObject:NSLocalizedString(@"Startup & Exit", @"")]);
        XCTAssertEqualObjects(document.scope, NSLocalizedString(@"Application-wide", @""));
        field.stringValue = [NSString stringWithFormat:@"%@ PromptOnQuit", document.pathComponents.firstObject];
        XCTAssertTrue([[panel searchResults] containsObject:document]);
    } @finally {
        field.stringValue = original;
        [panel close];
    }
}

- (void)testChineseSearchFindsCharactersInsideAnIndexedPhrase {
    iTermPreferencesSearchEngine *engine = [[iTermPreferencesSearchEngine alloc] init];
    iTermPreferencesSearchDocument *document = [iTermPreferencesSearchDocument
        documentWithDisplayName:@"为非 ASCII 文本使用另一种字体"
        identifier:@"Non Ascii Font" keywordPhrases:@[]];
    [engine addDocumentToIndex:document];
    XCTAssertEqualObjects([engine documentsMatchingQuery:@"字体"], (@[document]));
    XCTAssertEqualObjects([engine documentsMatchingQuery:@"font"], (@[document]));
    XCTAssertEqual([engine documentsMatchingQuery:@"背景"].count, 0);
}

- (void)testManualWindowSizePersistsAndSmallViewportsKeepContentReachable {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    [window setContentSize:NSMakeSize(900, 600)];
    NSRect resizedFrame = window.frame;
    [panel showProfilesTabView:nil];
    [self verifyProfilePagesFitInWindow:panel];
    XCTAssertTrue(NSEqualRects(resizedFrame, window.frame));
    NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
    [window.contentView layoutSubtreeIfNeeded];
    XCTAssertEqualWithAccuracy(NSWidth(viewport.documentView.bounds), NSWidth(viewport.contentView.bounds), 1);
    XCTAssertEqualWithAccuracy(NSHeight(viewport.documentView.bounds), NSHeight(viewport.contentView.bounds), 1);
    XCTAssertFalse(viewport.hasHorizontalScroller);
    XCTAssertFalse(viewport.hasVerticalScroller);

    NSString *frameName = @"SettingsSizeRegression";
    [window saveFrameUsingName:frameName];
    [window setContentSize:NSMakeSize(1000, 650)];
    XCTAssertTrue([window setFrameUsingName:frameName]);
    XCTAssertTrue(NSEqualRects(resizedFrame, window.frame));
    [[iTermUserDefaults userDefaults] removeObjectForKey:@"NoSyncFrame_SettingsSizeRegression"];
    [panel close];
}

- (void)testProfileDetailsAdaptToWideAndNarrowWindows {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    [panel showProfilesTabView:nil];
    id profiles = [panel valueForKey:@"_profilesViewController"];
    NSView *root = [profiles view];
    id general = [profiles valueForKey:@"_generalViewController"];
    NSView *name = [general valueForKey:@"_profileNameField"];
    NSString *guid = [panel.currentProfileGuid copy];
    @try {
        for (NSNumber *width in @[@820, @1040, @1400, @820]) {
            [window setContentSize:NSMakeSize(width.doubleValue, 680)];
            [root selectWorkspaceTask:@"launch"];
            [window.contentView layoutSubtreeIfNeeded];
            XCTAssertNotNil([self descendantWithIdentifier:@"ProfileWorkspaceHost" inView:root]);
            XCTAssertEqualObjects(panel.currentProfileGuid, guid);
            XCTAssertTrue([name isDescendantOf:root], @"Name editor detached: %@", name.superview);
            XCTAssertFalse(name.hiddenOrHasHiddenAncestor, @"Name editor hidden: %@", name.superview);
            NSRect editor = [name convertRect:name.bounds toView:root];
            XCTAssertGreaterThan(NSWidth(editor), 30);
            XCTAssertGreaterThanOrEqual(NSMinX(editor), 0);
            XCTAssertLessThanOrEqual(NSMaxX(editor), NSWidth(root.bounds) + 1);
            NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
            XCTAssertEqualWithAccuracy(NSWidth(viewport.documentView.bounds), NSWidth(viewport.contentView.bounds), 1);
        }
    } @finally { [window setFrame:originalFrame display:NO]; [panel close]; }
}

- (void)testProfileLibraryStaysVisibleAndPreservesSelection {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect original = window.frame;
    [panel showProfilesTabView:nil];
    NSView *root = [[panel valueForKey:@"_profilesViewController"] view];
    NSString *guid = [panel.currentProfileGuid copy];
    @try {
        for (NSString *task in @[@"launch", @"appearance", @"input", @"session", @"automation"]) {
            [root selectWorkspaceTask:task];
            [window.contentView layoutSubtreeIfNeeded];
            XCTAssertEqualObjects([root valueForKey:@"selectedWorkspaceTask"], task);
            XCTAssertEqualObjects(panel.currentProfileGuid, guid);
            XCTAssertEqualObjects([root valueForKey:@"workspaceTaskCount"], @5);
            XCTAssertNil([self descendantWithIdentifier:@"ProfilesSidebar" inView:root]);
        }
    } @finally { [window setFrame:original display:NO]; [panel close]; }
}

- (void)testProfileHeadingUsesIdentityWhenNamesMatch {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    [panel showProfilesTabView:nil];
    NSView *root = [[panel valueForKey:@"_profilesViewController"] view];
    NSString *guid = [panel.currentProfileGuid copy];
    for (NSString *name in @[@"Same Name", @"Renamed", @""]) {
        [root setSelectedProfileTitle:name];
        [panel.window.contentView layoutSubtreeIfNeeded];
        XCTAssertEqualObjects([root valueForKey:@"selectedProfileIdentifier"], guid);
    }
    [panel close];
}

- (void)testStartupAndClosingShareSearchableResponsivePage {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    iTermPreferencesBaseViewController *general = [panel valueForKey:@"_generalPreferencesViewController"];
    NSView *startup = [general valueForKey:@"_openWindowsAtStartup"];
    NSView *closing = [general valueForKey:@"_promptOnQuit"];
    NSTabView *tabs = [general valueForKey:@"_tabView"];
    @try {
        [window setContentSize:NSMakeSize(820, 560)];
        [panel showGlobalTabView:nil];
        [tabs selectTabViewItem:[general valueForKey:@"_startupClosingTab"]];
        [window.contentView layoutSubtreeIfNeeded];
        XCTAssertEqual(startup.enclosingScrollView, closing.enclosingScrollView);
        XCTAssertNotNil(startup.enclosingScrollView);
        XCTAssertEqual([tabs indexOfTabViewItemWithIdentifier:@"2"], NSNotFound);
        iTermPreferencesSearchDocument *document = nil;
        for (iTermPreferencesSearchDocument *candidate in general.searchableViewControllerDocuments) {
            if ([candidate.identifier isEqualToString:@"PromptOnQuit"]) { document = candidate; }
        }
        XCTAssertNotNil(document);
        XCTAssertTrue([panel revealDocument:document switchingTabs:NULL switchingInnerTabs:NULL]);
        NSView *target = [[panel valueForKey:@"_scrim"] valueForKey:@"cutoutView"];
        NSScrollView *scroll = target.enclosingScrollView;
        XCTAssertNotNil(target);
        XCTAssertTrue(NSContainsRect(scroll.documentVisibleRect, [target convertRect:target.bounds toView:scroll.documentView]));
        NSScrollView *outer = [panel valueForKey:@"_settingsContent"];
        XCTAssertEqualWithAccuracy(NSWidth(outer.documentView.bounds), NSWidth(outer.contentView.bounds), 1);
    } @finally {
        [panel showProfilesTabView:nil];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testEverySelectedPageFillsItsTabContentAfterRepeatedNavigation {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSArray *pages = [panel valueForKey:@"_settingsPages"];
    NSArray<NSTabViewItem *> *navigation = [pages valueForKey:@"tabViewItem"];
    NSView *sidebar = [panel valueForKey:@"_settingsSidebar"];
    NSTableView *table = [self tableInSidebar:sidebar];
    for (NSValue *sizeValue in @[[NSValue valueWithSize:NSMakeSize(1100, 720)],
                                 [NSValue valueWithSize:NSMakeSize(900, 600)]]) {
        [window setContentSize:sizeValue.sizeValue];
        const NSRect windowFrame = window.frame;
        for (NSInteger pass = 0; pass < 2; pass++) {
            for (NSInteger index = 0; index < navigation.count; index++) {
                [table selectRowIndexes:[NSIndexSet indexSetWithIndex:[sidebar rowFor:pages[index]]] byExtendingSelection:NO];
                [window.contentView layoutSubtreeIfNeeded];
                XCTAssertTrue(NSEqualRects(tabs.selectedTabViewItem.view.frame, tabs.contentRect),
                              @"%@ page %@ should fill %@", navigation[index].label,
                              NSStringFromRect(tabs.selectedTabViewItem.view.frame), NSStringFromRect(tabs.contentRect));
                if (navigation[index] == [self tabWithIdentifier:@"advanced" inPanel:panel]) {
                    id advanced = [panel valueForKey:@"_advancedViewController"];
                    NSTableView *settings = [advanced valueForKey:@"_tableView"];
                    NSScrollView *scroll = settings.enclosingScrollView;
                    // The scrolling document includes the filter and help,
                    // and fills the page after every navigation and resize.
                    XCTAssertEqualWithAccuracy(NSMinY(scroll.frame), 0, 1);
                    XCTAssertEqualWithAccuracy(NSMaxY(scroll.frame),
                                               NSHeight(scroll.superview.bounds), 1);
                }
                id controller = [panel valueForKey:@"_shortcutsViewController"];
                XCTAssertEqual([controller valueForKey:@"preferencePanel"], panel);
                XCTAssertTrue(NSEqualRects(window.frame, windowFrame));
            }
        }
    }
    [panel close];
}

- (void)testAdvancedSearchUsesStableIdentifiersAndClearsConflictingLocalFilters {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    iTermAdvancedSettingsViewController *advanced = [panel valueForKey:@"_advancedViewController"];
    NSArray<iTermPreferencesSearchDocument *> *documents = advanced.searchableViewControllerDocuments;
    NSMutableSet *identifiers = [NSMutableSet set];
    iTermPreferencesSearchDocument *target = nil;
    for (iTermPreferencesSearchDocument *document in documents) {
        XCTAssertFalse([identifiers containsObject:document.identifier]);
        [identifiers addObject:document.identifier];
        if ([document.identifier isEqualToString:@"UseUnevenTabs"]) {
            target = document;
        }
    }
    XCTAssertNotNil(target);
    NSSearchField *localSearch = [advanced valueForKey:@"_searchField"];
    localSearch.stringValue = @"not-a-setting";
    [localSearch.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:localSearch]];
    [(NSButton *)[advanced valueForKey:@"_excludeDefaults"] setState:NSControlStateValueOn];
    BOOL switched = NO;
    NSView *revealed = [advanced searchableViewControllerRevealItemForDocument:target forQuery:@"UseUnevenTabs" willChangeTab:&switched];
    XCTAssertNotNil(revealed);
    XCTAssertEqualObjects(localSearch.stringValue, @"");
    NSTableView *table = [advanced valueForKey:@"_tableView"];
    XCTAssertEqual(table.selectedRow, -1);
    XCTAssertEqualObjects(revealed.accessibilityIdentifier, target.identifier);
    NSSearchField *search = [panel valueForKey:@"searchField"];
    search.stringValue = NSLocalizedString(@"Uneven tab widths allowed.", @"Advanced setting");
    XCTAssertTrue([[panel searchResults] containsObject:target]);
    search.stringValue = @"";
    [panel close];
}


- (void)testExpertSettingsScrollAsAWholePageAndResizeAfterFiltering {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    NSRect originalFrame = window.frame;
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSTabViewItem *originalSelection = tabs.selectedTabViewItem;
    iTermAdvancedSettingsViewController *advanced = [panel valueForKey:@"_advancedViewController"];
    NSTableView *table = [advanced valueForKey:@"_tableView"];
    NSSearchField *search = [advanced valueForKey:@"_searchField"];
    NSButton *exclude = [advanced valueForKey:@"_excludeDefaults"];
    NSString *originalQuery = search.stringValue;
    NSControlStateValue originalState = exclude.state;
    @try {
        [tabs selectTabViewItem:[self tabWithIdentifier:@"advanced" inPanel:panel]];
        exclude.state = NSControlStateValueOff;
        search.stringValue = @"";
        [advanced advancedSettingsDidChange:nil];
        NSTextField *heading = (NSTextField *)[table.delegate tableView:table viewForTableColumn:nil row:0];
        XCTAssertNotNil(heading);
        XCTAssertTrue([heading.stringValue containsString:[advanced filteredAdvancedSettings].firstObject]);
        for (NSNumber *width in @[@1040, @1280]) {
            [window setContentSize:NSMakeSize(width.doubleValue, 720)];
            [window.contentView layoutSubtreeIfNeeded];
            NSScrollView *scroll = table.enclosingScrollView;
            XCTAssertEqual(search.enclosingScrollView, scroll);
            XCTAssertEqual(exclude.enclosingScrollView, scroll);
            XCTAssertEqual(table.superview, scroll.documentView);
            XCTAssertEqualWithAccuracy(NSWidth(scroll.frame), NSWidth(advanced.view.bounds), 1);
            XCTAssertGreaterThan(NSHeight(scroll.documentView.frame), NSHeight(scroll.contentView.bounds) * 2);
            XCTAssertEqualWithAccuracy(NSHeight(table.frame), NSMaxY([table rectOfRow:table.numberOfRows - 1]), 1);
            const CGFloat before = [search convertPoint:NSZeroPoint toView:advanced.view].y;
            [scroll.contentView scrollToPoint:NSMakePoint(0, 240)];
            [scroll reflectScrolledClipView:scroll.contentView];
            const CGFloat after = [search convertPoint:NSZeroPoint toView:advanced.view].y;
            XCTAssertEqualWithAccuracy(fabs(after - before), 240, 1);
            XCTAssertFalse(NSIntersectsRect(search.frame, scroll.documentVisibleRect));

            iTermPreferencesSearchDocument *last = advanced.searchableViewControllerDocuments.lastObject;
            BOOL switched = NO;
            NSView *revealed = [advanced searchableViewControllerRevealItemForDocument:last forQuery:last.identifier willChangeTab:&switched];
            XCTAssertNotNil(revealed);
            XCTAssertTrue(NSIntersectsRect([revealed convertRect:revealed.bounds toView:scroll.documentView], scroll.documentVisibleRect));

            search.stringValue = @"UseUnevenTabs";
            [advanced controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
            XCTAssertEqual(table.numberOfRows, 2);
            XCTAssertEqualWithAccuracy(NSHeight(scroll.documentView.frame), scroll.contentSize.height, 1);
            XCTAssertEqualWithAccuracy(scroll.contentView.bounds.origin.y, 0, 1);
            search.stringValue = @"not-a-setting";
            [advanced controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
            XCTAssertEqual(table.numberOfRows, 0);
            XCTAssertEqualWithAccuracy(NSHeight(table.frame), 0, 1);
            search.stringValue = @"";
            [advanced advancedSettingsDidChange:nil];
        }
    } @finally {
        search.stringValue = originalQuery;
        exclude.state = originalState;
        [advanced advancedSettingsDidChange:nil];
        [tabs selectTabViewItem:originalSelection];
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testExternalFileOpenStylePreservesLegacyChoicesAndExplicitOverrides {
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    NSArray<NSString *> *keys = @[@"OpenFileInNewWindows", @"OpenFileInSplitPanes",
                                  @"OpenFileInVerticalSplitPane", @"NewInstanceOpenStyle"];
    NSMutableDictionary *original = [NSMutableDictionary dictionary];
    for (NSString *key in keys) { original[key] = [defaults objectForKey:key] ?: NSNull.null; }
    @try {
        for (NSString *key in keys) { [defaults removeObjectForKey:key]; }
        XCTAssertEqual([iTermAdvancedSettingsModel newInstanceOpenStyle], iTermOpenStyleTab);
        XCTAssertNil([defaults objectForKey:keys.lastObject]);
        // New-window takes precedence over split; missing orientation means
        // vertical. Cover the old -1 sentinel and out-of-range imported values.
        NSArray<NSArray *> *cases = @[
            @[@NO, @NO, @NO, @(iTermOpenStyleTab)],
            @[@NO, @NO, @YES, @(iTermOpenStyleTab)],
            @[@NO, @YES, @NO, @(iTermOpenStyleHorizontalSplit)],
            @[@NO, @YES, @YES, @(iTermOpenStyleVerticalSplit)],
            @[@NO, @YES, NSNull.null, @(iTermOpenStyleVerticalSplit)],
            @[@YES, @NO, @NO, @(iTermOpenStyleWindow)],
            @[@YES, @NO, @YES, @(iTermOpenStyleWindow)],
            @[@YES, @YES, @NO, @(iTermOpenStyleWindow)],
            @[@YES, @YES, @YES, @(iTermOpenStyleWindow)]
        ];
        for (NSArray *values in cases) {
            for (NSUInteger index = 0; index < 3; index++) {
                if (values[index] == NSNull.null) { [defaults removeObjectForKey:keys[index]]; }
                else { [defaults setObject:values[index] forKey:keys[index]]; }
            }
            for (id raw in @[NSNull.null, @(-1), @(-2), @99]) {
                if (raw == NSNull.null) { [defaults removeObjectForKey:keys.lastObject]; }
                else { [defaults setObject:raw forKey:keys.lastObject]; }
                XCTAssertEqual([iTermAdvancedSettingsModel newInstanceOpenStyle], [values[3] intValue]);
                XCTAssertEqualObjects([defaults objectForKey:keys.lastObject] ?: NSNull.null, raw);
            }
            for (NSNumber *explicit in @[@0, @1, @2, @3]) {
                [defaults setObject:explicit forKey:keys.lastObject];
                XCTAssertEqual([iTermAdvancedSettingsModel newInstanceOpenStyle], explicit.intValue);
            }
        }
    } @finally {
        for (NSString *key in keys) {
            if (original[key] == NSNull.null) { [defaults removeObjectForKey:key]; }
            else { [defaults setObject:original[key] forKey:key]; }
        }
    }
}

- (void)testExternalFileOpenStyleEditorShowsResolvedChoiceAndSavesOnlyNewKey {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    iTermAdvancedSettingsViewController *advanced = [panel valueForKey:@"_advancedViewController"];
    NSTableView *table = [advanced valueForKey:@"_tableView"];
    NSSearchField *search = [advanced valueForKey:@"_searchField"];
    NSButton *exclude = [advanced valueForKey:@"_excludeDefaults"];
    NSString *originalQuery = search.stringValue;
    NSControlStateValue originalState = exclude.state;
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    NSArray<NSString *> *keys = @[@"NewInstanceOpenStyle", @"OpenFileInNewWindows"];
    NSMutableDictionary *original = [NSMutableDictionary dictionary];
    for (NSString *key in keys) { original[key] = [defaults objectForKey:key] ?: NSNull.null; }
    @try {
        [defaults setInteger:-1 forKey:keys[0]];
        [defaults setBool:YES forKey:keys[1]];
        exclude.state = NSControlStateValueOn;
        search.stringValue = @"NewInstanceOpenStyle";
        [advanced advancedSettingsDidChange:nil];
        XCTAssertEqual(table.numberOfRows, 2);
        NSDictionary *setting = [advanced filteredAdvancedSettings][1];
        XCTAssertEqual([setting[kAdvancedSettingDefaultValue] intValue], iTermOpenStyleTab);
        NSPopUpButton *popup = (NSPopUpButton *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[1] row:1];
        XCTAssertTrue([popup isKindOfClass:NSPopUpButton.class]);
        XCTAssertEqual(popup.numberOfItems, 4);
        XCTAssertEqual(popup.indexOfSelectedItem, iTermOpenStyleWindow);
        XCTAssertEqualObjects(popup.selectedItem.title, NSLocalizedString(@"New window", @"Open style"));
        [popup selectItemAtIndex:iTermOpenStyleTab];
        [NSApp sendAction:popup.action to:popup.target from:popup];
        XCTAssertEqual([defaults integerForKey:keys[0]], iTermOpenStyleTab);
        XCTAssertTrue([defaults boolForKey:keys[1]]);
        XCTAssertEqual([iTermAdvancedSettingsModel newInstanceOpenStyle], iTermOpenStyleTab);
        XCTAssertEqual(table.numberOfRows, 0);  // The resolved value is now the default.
        NSSet *retired = [NSSet setWithArray:@[@"OpenFileInNewWindows", @"OpenFileInSplitPanes",
                                              @"OpenFileInVerticalSplitPane", @"DisableWindowShadowWhenTransparencyOnMojave"]];
        for (iTermPreferencesSearchDocument *doc in advanced.searchableViewControllerDocuments) {
            XCTAssertFalse([retired containsObject:doc.identifier]);
        }
    } @finally {
        for (NSString *key in keys) {
            if (original[key] == NSNull.null) { [defaults removeObjectForKey:key]; }
            else { [defaults setObject:original[key] forKey:key]; }
        }
        search.stringValue = originalQuery;
        exclude.state = originalState;
        [advanced advancedSettingsDidChange:nil];
        [panel close];
    }
}

- (void)testExpertEditorsPreserveNumericValuesAndMarkChangedBooleans {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    iTermAdvancedSettingsViewController *advanced = [panel valueForKey:@"_advancedViewController"];
    NSTableView *table = [advanced valueForKey:@"_tableView"];
    NSSearchField *search = [advanced valueForKey:@"_searchField"];
    NSButton *exclude = [advanced valueForKey:@"_excludeDefaults"];
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    id originalBool = [defaults objectForKey:@"UseUnevenTabs"];
    id originalInt = [defaults objectForKey:@"MinTabWidth"];
    @try {
        exclude.state = NSControlStateValueOff;
        search.stringValue = @"UseUnevenTabs";
        [advanced advancedSettingsDidChange:nil];
        NSDictionary *setting = [advanced filteredAdvancedSettings][1];
        const BOOL defaultValue = [setting[kAdvancedSettingDefaultValue] boolValue];
        [defaults setBool:defaultValue forKey:@"UseUnevenTabs"];
        NSButton *checkbox = (NSButton *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[1] row:1];
        XCTAssertTrue([checkbox isKindOfClass:NSButton.class]);
        XCTAssertFalse([checkbox isKindOfClass:NSPopUpButton.class]);
        [checkbox performClick:nil];
        XCTAssertEqual([defaults boolForKey:@"UseUnevenTabs"], !defaultValue);
        NSTextField *name = (NSTextField *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[0] row:1];
        NSFont *font = [name.attributedStringValue attribute:NSFontAttributeName atIndex:1 effectiveRange:NULL];
        XCTAssertTrue(([NSFontManager.sharedFontManager traitsOfFont:font] & NSBoldFontMask) != 0);
        XCTAssertFalse([table.delegate tableView:table shouldSelectRow:1]);
        XCTAssertEqual(table.selectionHighlightStyle, NSTableViewSelectionHighlightStyleNone);
        [defaults setBool:defaultValue forKey:@"UseUnevenTabs"];
        name = (NSTextField *)[table.delegate tableView:table viewForTableColumn:table.tableColumns[0] row:1];
        font = [name.attributedStringValue attribute:NSFontAttributeName atIndex:1 effectiveRange:NULL];
        XCTAssertEqual([NSFontManager.sharedFontManager traitsOfFont:font] & NSBoldFontMask, 0);

        search.stringValue = @"MinTabWidth";
        [advanced advancedSettingsDidChange:nil];
        [defaults setInteger:72 forKey:@"MinTabWidth"];
        NSView *wrapper = [table.delegate tableView:table viewForTableColumn:table.tableColumns[1] row:1];
        NSTextField *input = (NSTextField *)wrapper.subviews.firstObject;
        for (NSString *invalid in @[@"", @"-", @"wrong", @"12px", @"4.5"]) {
            input.stringValue = invalid;
            [advanced controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:input]];
            XCTAssertEqual([defaults integerForKey:@"MinTabWidth"], 72);
        }
        [advanced controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification object:input]];
        XCTAssertEqualObjects(input.stringValue, @"72");
        input.stringValue = @"84";
        [advanced controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:input]];
        XCTAssertEqual([defaults integerForKey:@"MinTabWidth"], 84);
    } @finally {
        if (originalBool) { [defaults setObject:originalBool forKey:@"UseUnevenTabs"]; }
        else { [defaults removeObjectForKey:@"UseUnevenTabs"]; }
        if (originalInt) { [defaults setObject:originalInt forKey:@"MinTabWidth"]; }
        else { [defaults removeObjectForKey:@"MinTabWidth"]; }
        search.stringValue = @"";
        [advanced advancedSettingsDidChange:nil];
        [panel close];
    }
}

- (void)testLocalizedKeyPresetsKeepTheirStorageNamesAndImportIgnoresRetiredTouchBarItems {
    SettingsKeyMappingDelegate *delegate = [[SettingsKeyMappingDelegate alloc] init];
    iTermKeyMappingViewController *controller = [[iTermKeyMappingViewController alloc] init];
    controller.delegate = delegate;
    NSView *placeholder = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
    controller.placeholderView = placeholder;
    NSPopUpButton *popup = [controller valueForKey:@"_presetsPopup"];
    NSMenuItem *preset = popup.itemArray[1];
    XCTAssertEqualObjects(preset.title, NSLocalizedString(@"Factory Defaults", @"Preset"));
    XCTAssertEqualObjects(preset.representedObject, @"Factory Defaults");
    [popup selectItem:preset];
    [controller loadPresets:popup];
    XCTAssertEqualObjects(delegate.loadedPreset, @"Factory Defaults");
    XCTAssertEqual(popup.bezelStyle, NSBezelStyleRounded);
    for (iTermPreferencesSearchDocument *document in [(id)[[PreferencePanel sharedInstance] valueForKey:@"_keysViewController"] searchableViewControllerDocuments]) {
        XCTAssertFalse([document.displayName.lowercaseString containsString:@"touch bar"]);
    }
    NSDictionary *legacy = @{@"Key Mappings": @{@"0x61-0x0": @{@"Action": @0, @"Text": @""}},
                             @"Touch Bar Items": @{@"touchbar:old": @{@"Action": @0, @"Text": @"", @"Label": @"Old"}}};
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    NSData *data = [NSJSONSerialization dataWithJSONObject:legacy options:0 error:NULL];
    XCTAssertTrue([data writeToURL:url atomically:YES]);
    [controller importFromOpenPanel:url];
    XCTAssertEqual(delegate.importedKeys, 1);
    [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
}

- (void)testPackagedFontPickerLoadsResourcesAndPreservesFontSelection {
    NSBundle *appBundle = NSBundle.mainBundle;
    NSURL *resourceURL = [appBundle URLForResource:@"BetterFontPicker_BetterFontPicker"
                                    withExtension:@"bundle"];
    XCTAssertNotNil(resourceURL);
    NSBundle *resources = resourceURL ? [NSBundle bundleWithURL:resourceURL] : nil;
    XCTAssertNotNil([resources URLForResource:@"MainViewController" withExtension:@"nib"]);
    for (NSString *name in @[@"EmptyStar", @"FilledStar", @"HorizontalSpacingIcon", @"VerticalSpacingIcon"]) {
        NSImage *image = [resources imageForResource:name];
        XCTAssertNotNil(image, @"%@", name);
        XCTAssertGreaterThan(image.size.width, 1, @"%@", name);
    }
    NSURL *frameworkURL = [appBundle.privateFrameworksURL URLByAppendingPathComponent:@"BetterFontPicker.framework"];
    NSBundle *framework = [NSBundle bundleWithURL:frameworkURL];
    XCTAssertNotNil(framework.executableURL);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:framework.executablePath]);

    Class controllerClass = NSClassFromString(@"BFPMainViewController");
    XCTAssertNotNil(controllerClass);
    NSViewController *controller = [[controllerClass alloc] initWithNibName:nil bundle:nil];
    XCTAssertNotNil(controller.view);
    NSTableView *table = [controller valueForKey:@"tableView"];
    XCTAssertEqualObjects(NSStringFromClass(table.class), @"BFPFontListTableView");
    XCTAssertNotNil(table.dataSource);
    [table reloadData];
    XCTAssertGreaterThan(table.numberOfRows, 0);

    Class pickerClass = NSClassFromString(@"BFPCompositeView");
    XCTAssertNotNil(pickerClass);
    NSView *picker = [[pickerClass alloc] initWithFrame:NSMakeRect(0, 0, 400, 40)];
    NSFont *font = [NSFont monospacedSystemFontOfSize:17 weight:NSFontWeightRegular];
    [picker setValue:font forKey:@"font"];
    NSFont *selectedFont = [picker valueForKey:@"font"];
    XCTAssertEqualObjects(selectedFont.fontName, font.fontName);
    XCTAssertEqualWithAccuracy(selectedFont.pointSize, font.pointSize, 0.01);
}

- (void)testPackagedActionDropdownLoadsItsResourceBundle {
    NSBundle *appBundle = NSBundle.mainBundle;
    NSURL *resourceURL = [appBundle URLForResource:@"SearchableComboListView_SearchableComboListView"
                                    withExtension:@"bundle"];
    XCTAssertNotNil(resourceURL);
    NSBundle *resources = resourceURL ? [NSBundle bundleWithURL:resourceURL] : nil;
    XCTAssertNotNil([resources URLForResource:@"SearchableComboView" withExtension:@"nib"]);
    Class dropdownClass = NSClassFromString(@"iTermSearchableComboView");
    XCTAssertNotNil(dropdownClass);
    NSURL *frameworkURL = [appBundle.privateFrameworksURL URLByAppendingPathComponent:@"SearchableComboListView.framework"];
    NSBundle *framework = [NSBundle bundleWithURL:frameworkURL];
    XCTAssertNotNil(framework.executableURL);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:framework.executablePath]);

    iTermEditKeyActionWindowController *controller = [[iTermEditKeyActionWindowController alloc]
        initWithContext:iTermVariablesSuggestionContextSession
                   mode:iTermEditKeyActionWindowControllerModeKeyboardShortcut];
    [controller setAction:KEY_ACTION_IGNORE parameter:@"" applyMode:iTermActionApplyModeCurrentSession];
    XCTAssertNotNil(controller.window);
    NSPopUpButton *dropdown = [controller valueForKey:@"_comboView"];
    XCTAssertTrue([dropdown isKindOfClass:dropdownClass]);
    XCTAssertTrue([dropdown selectItemWithTag:KEY_ACTION_IGNORE]);
    XCTAssertEqual(dropdown.selectedTag, KEY_ACTION_IGNORE);
    XCTAssertNotNil(dropdown.selectedItem);
    XCTAssertEqualObjects(dropdown.selectedItem.title, dropdown.title);
    XCTAssertFalse([dropdown selectItemWithTag:NSIntegerMax]);
    XCTAssertEqual(dropdown.selectedTag, -1);
    XCTAssertNil(dropdown.selectedItem);
    NSArray *nibObjects = nil;
    SettingsDropdownNibOwner *owner = [[SettingsDropdownNibOwner alloc] initWithNibName:nil bundle:nil];
    XCTAssertTrue([resources loadNibNamed:@"SearchableComboView" owner:owner topLevelObjects:&nibObjects]);
    NSView *content = owner.view;
    XCTAssertEqualObjects(NSStringFromClass(content.class), @"SearchableComboListView.SearchableComboContentView");
    XCTAssertEqualObjects(NSStringFromClass(content.subviews.firstObject.class),
                          @"SearchableComboListView.SearchableComboVibrantVisualEffectView");
    [controller close];
}

- (void)testKeyboardActionEditorRequiresKeystrokeAndHidesActionTitle {
    iTermEditKeyActionWindowController *controller = [[iTermEditKeyActionWindowController alloc]
        initWithContext:iTermVariablesSuggestionContextSession
                   mode:iTermEditKeyActionWindowControllerModeKeyboardShortcut];
    [controller setAction:KEY_ACTION_IGNORE parameter:@"" applyMode:iTermActionApplyModeCurrentSession];
    XCTAssertNotNil(controller.window);
    NSTextField *title = [controller valueForKey:@"_actionTitleField"];
    NSView *shortcut = [controller valueForKey:@"_shortcutField"];
    XCTAssertNotNil(title);
    XCTAssertTrue(title.hidden);
    XCTAssertFalse(shortcut.hidden);
    XCTAssertFalse([controller shouldEnableOK]);
    iTermKeystroke *keystroke = [[iTermKeystroke alloc] initWithSerialized:@"0x61-0x0"];
    controller.currentKeystroke = keystroke;
    XCTAssertTrue([controller shouldEnableOK]);
    [controller ok:nil];
    XCTAssertTrue(controller.ok);
    XCTAssertEqualObjects(controller.currentKeystroke, keystroke);
    XCTAssertEqual(controller.action, KEY_ACTION_IGNORE);
    [controller close];
}

- (void)testUnboundActionEditorPreservesPlainInterpolatedAndEmptyTitles {
    for (NSNumber *interpolated in @[@NO, @YES]) {
        iTermEditKeyActionWindowController *controller = [[iTermEditKeyActionWindowController alloc]
            initWithContext:iTermVariablesSuggestionContextSession
                       mode:iTermEditKeyActionWindowControllerModeUnbound];
        controller.titleIsInterpolated = interpolated.boolValue;
        controller.label = @"Saved action title";
        [controller setAction:KEY_ACTION_IGNORE parameter:@"" applyMode:iTermActionApplyModeCurrentSession];
        XCTAssertNotNil(controller.window);
        NSTextField *title = [controller valueForKey:@"_actionTitleField"];
        NSView *shortcut = [controller valueForKey:@"_shortcutField"];
        XCTAssertNotNil(title);
        XCTAssertFalse(title.hidden);
        XCTAssertTrue(shortcut.hidden);
        XCTAssertNotNil(title.delegate);
        XCTAssertEqualObjects(title.stringValue, controller.label);
        XCTAssertTrue([controller shouldEnableOK]);
        NSString *const editedTitle = interpolated.boolValue ? @"Session \\(session.name)" : @"Renamed action";
        title.stringValue = editedTitle;
        [controller ok:nil];
        XCTAssertTrue(controller.ok);
        XCTAssertEqualObjects(controller.unboundAction.title, editedTitle);
        title.stringValue = @"";
        XCTAssertTrue([controller shouldEnableOK]);
        [controller ok:nil];
        XCTAssertEqualObjects(controller.unboundAction.title, @"");
        [controller close];
    }
}

- (void)testSnippetEditorUsesLocalizedWindowWithoutTranslatingUserContent {
    iTermSnippet *snippet = [[iTermSnippet alloc] initWithTitle:@"Title" value:@"Cancel" guid:NSUUID.UUID.UUIDString
                                                        tags:@[@"General"] escaping:iTermSendTextEscapingCommon
                                                     version:[iTermSnippet currentVersion]];
    iTermEditSnippetWindowController *controller = [[iTermEditSnippetWindowController alloc]
        initWithSnippet:snippet completion:^(iTermSnippet *result) {}];
    XCTAssertEqualObjects(controller.window.title, NSLocalizedString(@"Edit Snippet", @"Snippet editor"));
    XCTAssertEqualObjects([[controller valueForKey:@"_titleView"] stringValue], @"Title");
    XCTAssertEqualObjects([[controller valueForKey:@"_valueView"] string], @"Cancel");
    [controller close];
}

- (void)testSnippetEditorResizesAndSavesMultilineTextWithoutTransformation {
    NSString *text = @"printf ‘hello’\nsecond line\\n\\x1b\t中文";
    iTermSnippet *snippet = [[iTermSnippet alloc] initWithTitle:@"多行命令" value:text guid:NSUUID.UUID.UUIDString
                                                        tags:@[@"工作", @"shell"] escaping:iTermSendTextEscapingNone
                                                     version:[iTermSnippet currentVersion]];
    __block iTermSnippet *saved = nil;
    iTermEditSnippetWindowController *controller = [[iTermEditSnippetWindowController alloc]
        initWithSnippet:snippet completion:^(iTermSnippet *result) { saved = result; }];
    NSWindow *window = controller.window;
    NSTextView *value = [controller valueForKey:@"_valueView"];
    NSButton *save = [controller valueForKey:@"_saveButton"];
    [window orderFront:nil];
    @try {
        XCTAssertEqualObjects(save.title, NSLocalizedString(@"Save", @""));
        XCTAssertEqualObjects(save.keyEquivalent, @"\n");
        XCTAssertEqual(save.keyEquivalentModifierMask, NSEventModifierFlagCommand);
        XCTAssertFalse(value.automaticQuoteSubstitutionEnabled);
        XCTAssertFalse(value.automaticDashSubstitutionEnabled);
        XCTAssertTrue([[controller escapingHelpText] containsString:@"\\x"]);
        XCTAssertTrue([[controller escapingHelpText] containsString:@"\\n"]);
        for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            window.appearance = [NSAppearance appearanceNamed:appearance];
            for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(560, 440)],
                                   [NSValue valueWithSize:NSMakeSize(900, 700)]]) {
                [window setContentSize:size.sizeValue];
                [window.contentView layoutSubtreeIfNeeded];
                for (NSView *view in window.contentView.subviews) {
                    XCTAssertTrue(NSContainsRect(window.contentView.bounds, view.frame), @"%@", view);
                }
                XCTAssertGreaterThan(value.enclosingScrollView.contentSize.height, 100);
                XCTAssertEqualWithAccuracy(NSWidth(value.frame), value.enclosingScrollView.contentSize.width, 1);
                XCTAssertTrue(value.textContainer.widthTracksTextView);
                XCTAssertEqualObjects(value.string, text);
                [self attachSettingsWindow:window name:[NSString stringWithFormat:@"Snippet editor %@ %@", appearance, size]];
            }
        }
        XCTAssertTrue([window makeFirstResponder:value]);
        [value setSelectedRange:NSMakeRange(value.string.length, 0)];
        [value insertNewline:nil];
        [value insertText:@"tail" replacementRange:value.selectedRange];
        NSString *expectedText = [text stringByAppendingString:@"\ntail"];
        XCTAssertEqualObjects(value.string, expectedText);
        NSEvent *commandReturn = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                            modifierFlags:NSEventModifierFlagCommand timestamp:0
                                             windowNumber:window.windowNumber context:nil characters:@"\r"
                              charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
        XCTAssertTrue([window performKeyEquivalent:commandReturn]);
        XCTAssertEqualObjects(saved.title, snippet.title);
        XCTAssertEqualObjects(saved.value, expectedText);
        XCTAssertEqualObjects(saved.tags, snippet.tags);
        XCTAssertEqualObjects(saved.guid, snippet.guid);
        XCTAssertEqual(saved.escaping, snippet.escaping);
    } @finally {
        [controller close];
    }
}

- (void)testEmptyListsAndFilteredSnippetEditsOfferWorkingGuidance {
    iTermSnippetsModel *model = iTermSnippetsModel.sharedInstance;
    NSArray *originalSnippets = model.snippets;
    iTermActionsModel *actions = iTermActionsModel.sharedInstance;
    NSArray *originalActions = actions.actions;
    PreferencePanel *panel = PreferencePanel.sharedInstance;
    NSWindow *window = panel.window;
    NSRect originalFrame = window.frame;
    NSAppearance *originalAppearance = window.appearance;
    NSTabView *tabs = [panel valueForKey:@"_tabView"];
    NSTabViewItem *originalTab = tabs.selectedTabViewItem;
    id shortcuts = [panel valueForKey:@"_shortcutsViewController"];
    iTermSnippetsEditingViewController *editor = [shortcuts valueForKey:@"_snippetsViewController"];
    NSSearchField *search = [editor valueForKey:@"_searchField"];
    NSString *originalSearch = search.stringValue;
    NSTableView *table = [editor valueForKey:@"_tableView"];
    NSView *empty = [editor valueForKey:@"_emptyState"];
    NSView *emptyActions = [[shortcuts valueForKey:@"_actionsViewController"] valueForKey:@"_emptyState"];
    @try {
        for (id page in [panel valueForKey:@"_settingsPages"]) {
            if ([[page valueForKey:@"identifier"] isEqualToString:@"shortcuts"]) {
                [tabs selectTabViewItem:[page valueForKey:@"tabViewItem"]];
            }
        }
        [panel showWindow:nil];
        [window setContentSize:NSMakeSize(1040, 720)];
        [model setSnippets:@[]];
        [actions setActions:@[]];
        search.stringValue = @"";
        [editor controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
        XCTAssertFalse(empty.hidden);
        XCTAssertFalse(emptyActions.hidden);
        NSScrollView *viewport = [panel valueForKey:@"_settingsContent"];
        for (NSValue *size in @[[NSValue valueWithSize:NSMakeSize(820, 560)],
                               [NSValue valueWithSize:NSMakeSize(1040, 720)]]) {
            [window setContentSize:size.sizeValue];
            [window.contentView layoutSubtreeIfNeeded];
            for (NSString *key in @[@"_actionsViewController", @"_snippetsViewController"]) {
                NSView *view = [[shortcuts valueForKey:key] view];
                for (NSView *child in view.subviews) {
                    if ([child isKindOfClass:NSScrollView.class] || [child isKindOfClass:NSButton.class]) {
                        XCTAssertLessThanOrEqual(NSMaxX(child.frame), NSWidth(view.bounds) + 1, @"%@ %@", key, child);
                    }
                }
                NSRect frame = [view convertRect:view.bounds toView:viewport.documentView];
                // The shared 760-point minimum may scroll in a narrow window,
                // but both lists must fit at the default size.
                if (size.sizeValue.width >= 1040) {
                    XCTAssertLessThanOrEqual(NSMaxX(frame), NSWidth(viewport.contentView.bounds) + 1);
                }
            }
        }
        for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            window.appearance = [NSAppearance appearanceNamed:appearance];
            [window.contentView layoutSubtreeIfNeeded];
            for (NSView *guidance in @[empty, emptyActions]) {
                XCTAssertGreaterThan(NSWidth(guidance.bounds), 400);
                for (NSView *child in guidance.subviews) {
                    XCTAssertTrue(NSContainsRect(guidance.bounds, child.frame));
                }
            }
            [self attachSettingsWindow:window name:[NSString stringWithFormat:@"Empty actions and snippets %@", appearance]];
        }
        iTermSnippet *first = [[iTermSnippet alloc] initWithTitle:@"visible-first" value:@"echo first" guid:NSUUID.UUID.UUIDString
                                                          tags:@[] escaping:iTermSendTextEscapingCommon version:iTermSnippet.currentVersion];
        iTermSnippet *second = [[iTermSnippet alloc] initWithTitle:@"visible-second" value:@"echo second" guid:NSUUID.UUID.UUIDString
                                                           tags:@[] escaping:iTermSendTextEscapingCommon version:iTermSnippet.currentVersion];
        [model setSnippets:@[first, second]];
        XCTAssertTrue(empty.hidden);
        search.stringValue = @"visible";
        [editor controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        iTermSnippet *renamed = [[iTermSnippet alloc] initWithTitle:@"hidden" value:first.value guid:first.guid
                                                            tags:first.tags escaping:first.escaping version:first.version];
        [model replaceSnippet:first withSnippet:renamed];
        XCTAssertEqual(table.numberOfRows, 1);
        XCTAssertTrue(empty.hidden);
        XCTAssertEqualObjects([[editor valueForKey:@"_filteredSnippets"] firstObject], second);
        [model removeSnippets:@[second]];
        XCTAssertEqual(table.numberOfRows, 0);
        XCTAssertFalse(empty.hidden);
        NSButton *clear = nil;
        for (NSView *view in empty.subviews) {
            if ([view isKindOfClass:NSButton.class]) { clear = (NSButton *)view; }
        }
        XCTAssertEqualObjects(clear.title, NSLocalizedString(@"Clear Search", @""));
        [clear performClick:nil];
        XCTAssertEqualObjects(search.stringValue, @"");
        XCTAssertEqual(table.numberOfRows, 1);
        XCTAssertTrue(empty.hidden);
        XCTAssertEqualObjects(model.snippets.firstObject.guid, first.guid);
    } @finally {
        search.stringValue = originalSearch;
        [model setSnippets:originalSnippets];
        [actions setActions:originalActions];
        [tabs selectTabViewItem:originalTab];
        window.appearance = originalAppearance;
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (NSArray<NSScrollView *> *)embeddedScrollViewsInView:(NSView *)root {
    NSMutableArray<NSScrollView *> *found = [NSMutableArray array];
    if ([NSStringFromClass(root.class) isEqualToString:@"iTermSettingsEmbeddedScrollView"]) {
        [found addObject:(NSScrollView *)root];
    }
    for (NSView *child in root.subviews) {
        [found addObjectsFromArray:[self embeddedScrollViewsInView:child]];
    }
    return found;
}

- (void)sendVerticalWheelDelta:(int32_t)deltaY toView:(NSView *)targetView {
    NSWindow *window = targetView.window;
    const NSPoint midInView = NSMakePoint(NSMidX(targetView.bounds), NSMidY(targetView.bounds));
    const NSPoint midInWindow = [targetView convertPoint:midInView toView:nil];
    const NSPoint midOnScreen = window ? [window convertPointToScreen:midInWindow] : NSZeroPoint;
    const CGFloat screenHeight = NSScreen.screens.firstObject ? NSHeight(NSScreen.screens.firstObject.frame) : 900;
    const CGPoint cgPoint = CGPointMake(midOnScreen.x, screenHeight - midOnScreen.y);

    NSScrollView *profileScroll = nil;
    for (NSView *cursor = targetView; cursor != nil; cursor = cursor.superview) {
        if ([NSStringFromClass(cursor.class) isEqualToString:@"iTermProfileUnifiedScrollView"]) {
            profileScroll = (NSScrollView *)cursor;
            break;
        }
    }
    const CGFloat startY = profileScroll ? NSMinY(profileScroll.contentView.bounds) : 0;

    CGEventRef lineEvent = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitLine, 1, deltaY / 10 ?: -3, 0, 0);
    XCTAssertTrue(lineEvent != NULL);
    if (!lineEvent) {
        return;
    }
    CGEventSetTimestamp(lineEvent, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    CGEventSetLocation(lineEvent, cgPoint);
    NSEvent *ev = [NSEvent eventWithCGEvent:lineEvent];
    CFRelease(lineEvent);
    XCTAssertNotNil(ev);
    [targetView scrollWheel:ev];

    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.8];
    while ([deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
        if (profileScroll && fabs(NSMinY(profileScroll.contentView.bounds) - startY) > 1.0) {
            break;
        }
    }
}

- (void)testProfileCategoriesScrollVerticallyAndEmbeddedTablesForwardWheelEvents {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect frame = window.frame;
    [panel showProfilesTabView:nil];
    NSView *root = [[panel valueForKey:@"_profilesViewController"] view];
    @try {
        for (NSNumber *width in @[@820, @1040, @1280]) {
            [window setContentSize:NSMakeSize(width.doubleValue, 560)];
            [self verifyProfilePagesFitInWindow:panel];
        }
        [root selectWorkspaceTask:@"input"];
        [window.contentView layoutSubtreeIfNeeded];
        NSView *host = [self descendantWithIdentifier:@"ProfileWorkspaceHost" inView:root];
        NSScrollView *scroll = [self workspaceScrollIn:host];
        XCTAssertNotNil(scroll);
        XCTAssertLessThanOrEqual(NSWidth(scroll.documentView.bounds), NSWidth(scroll.contentView.bounds) + 1);
        XCTAssertGreaterThan(NSHeight(scroll.documentView.bounds), NSHeight(scroll.contentView.bounds));
    } @finally { [window setFrame:frame display:NO]; [panel close]; }
}

- (void)testFontPickerCompositeViewWrapsCleanlyWithoutHorizontalOverflow {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    [panel showProfilesTabView:nil];
    ProfilePreferencesViewController *profiles = [panel valueForKey:@"_profilesViewController"];
    NSTabView *tabs = [profiles valueForKey:@"_tabView"];
    [tabs selectTabViewItem:[profiles valueForKey:@"_textTab"]];
    [profiles.view selectWorkspaceTask:@"appearance"];
    [window.contentView layoutSubtreeIfNeeded];
    NSScrollView *scroll = [self workspaceScrollIn:[self descendantWithIdentifier:@"ProfileWorkspaceHost" inView:profiles.view]];
    XCTAssertNotNil(scroll);
    id textController = [profiles valueForKey:@"_textViewController"];
    NSView *asciiPicker = [textController valueForKey:@"_asciiFontPicker"];
    NSView *nonAsciiPicker = [textController valueForKey:@"_nonASCIIFontPicker"];
    NSButton *useNonAscii = [textController valueForKey:@"_useNonAsciiFont"];
    const NSControlStateValue originalUseNonAscii = useNonAscii.state;
    @try {
        [window setContentSize:NSMakeSize(1280, 780)];
        [window.contentView layoutSubtreeIfNeeded];
        NSRect asciiWide = [asciiPicker convertRect:asciiPicker.bounds toView:scroll.documentView];
        XCTAssertLessThanOrEqual(NSMaxX(asciiWide), NSWidth(scroll.documentView.bounds) + 1);
        XCTAssertGreaterThanOrEqual(NSHeight(asciiWide), 27);

        // The workspace now uses the whole page; wrapping depends on available content width.
        [window setContentSize:NSMakeSize(950, 560)];
        [window.contentView layoutSubtreeIfNeeded];
        NSRect asciiSplitNarrow = [asciiPicker convertRect:asciiPicker.bounds toView:scroll.documentView];
        XCTAssertLessThanOrEqual(NSMaxX(asciiSplitNarrow), NSWidth(scroll.documentView.bounds) + 1);
        XCTAssertGreaterThanOrEqual(NSHeight(asciiSplitNarrow), NSHeight(asciiWide));
        for (NSView *subview in asciiPicker.subviews) {
            if (!subview.hiddenOrHasHiddenAncestor) {
                XCTAssertLessThanOrEqual(NSMaxX(subview.frame), NSWidth(asciiPicker.bounds) + 1);
            }
        }

        [window setContentSize:NSMakeSize(820, 560)];
        [window.contentView layoutSubtreeIfNeeded];
        NSRect asciiNarrow = [asciiPicker convertRect:asciiPicker.bounds toView:scroll.documentView];
        XCTAssertLessThanOrEqual(NSMaxX(asciiNarrow), NSWidth(scroll.documentView.bounds) + 1);
        for (NSView *subview in asciiPicker.subviews) {
            if (!subview.hiddenOrHasHiddenAncestor) {
                XCTAssertLessThanOrEqual(NSMaxX(subview.frame), NSWidth(asciiPicker.bounds) + 1);
            }
        }
        if (useNonAscii.state != NSControlStateValueOn) {
            XCTAssertTrue(nonAsciiPicker.hiddenOrHasHiddenAncestor || ![nonAsciiPicker isDescendantOf:profiles.view]);
            [useNonAscii performClick:nil];
            [window.contentView layoutSubtreeIfNeeded];
        }
        XCTAssertFalse(nonAsciiPicker.hiddenOrHasHiddenAncestor);
        NSRect nonAsciiRect = [nonAsciiPicker convertRect:nonAsciiPicker.bounds toView:scroll.documentView];
        XCTAssertLessThanOrEqual(NSMaxX(nonAsciiRect), NSWidth(scroll.documentView.bounds) + 1);
        for (NSView *subview in nonAsciiPicker.subviews) {
            if (!subview.hiddenOrHasHiddenAncestor) {
                XCTAssertLessThanOrEqual(NSMaxX(subview.frame), NSWidth(nonAsciiPicker.bounds) + 1);
            }
        }
    } @finally {
        if (useNonAscii.state != originalUseNonAscii) {
            [useNonAscii performClick:nil];
            [window.contentView layoutSubtreeIfNeeded];
        }
        [window setFrame:originalFrame display:NO];
        [panel close];
    }
}

- (void)testProfileDynamicTogglesAndEditCurrentSessionAdaptWithoutClipping {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    (void)panel.window;
    [panel showProfilesTabView:nil];
    id profiles = [panel valueForKey:@"_profilesViewController"];
    NSView *root = [profiles view];
    id text = [profiles valueForKey:@"_textViewController"];
    NSButton *toggle = [text valueForKey:@"_useNonAsciiFont"];
    NSView *picker = [text valueForKey:@"_nonASCIIFontPicker"];
    XCTAssertNotNil(root);
    XCTAssertNotNil(toggle);
    XCTAssertNotNil(picker);
    const NSControlStateValue original = toggle.state;
    @try {
        [root selectWorkspaceTask:@"appearance"];
        for (NSNumber *value in @[@NO, @YES, @NO]) {
            toggle.state = value.boolValue ? NSControlStateValueOn : NSControlStateValueOff;
            [toggle sendAction:toggle.action to:toggle.target];
            if (value.boolValue) { (void)[root revealWorkspaceEditor:picker]; }
            [panel.window.contentView layoutSubtreeIfNeeded];
            const BOOL visible = [picker isDescendantOf:root] && !picker.hiddenOrHasHiddenAncestor;
            XCTAssertEqual(visible, value.boolValue, @"task=%@, container hidden=%@, editor parent=%@",
                           [root valueForKey:@"selectedWorkspaceTask"],
                           [[text valueForKey:@"_nonAsciiFontView"] valueForKey:@"hidden"], picker.superview);
        }
    } @finally {
        toggle.state = original; [toggle sendAction:toggle.action to:toggle.target]; [panel close];
    }
    PreferencePanel *session = [PreferencePanel sessionsInstance];
    (void)session.window;
    [self verifyProfilePagesFitInWindow:session];
    [session close];
}

- (void)testSettingsAlignmentAndNoClippingRegression {
    PreferencePanel *panel = [PreferencePanel sharedInstance];
    NSWindow *window = panel.window;
    const NSRect originalFrame = window.frame;
    [window setContentSize:NSMakeSize(1040, 720)];
    @try {
        // Profile workspace picker aligns flush with the left edge of the workspace cards (32pt inset).
        [panel showProfilesTabView:nil];
        ProfilePreferencesViewController *profilesVC = [panel valueForKey:@"_profilesViewController"];
        [profilesVC selectDefaultProfile];
        [window.contentView layoutSubtreeIfNeeded];
        NSView *workspaceHost = [self descendantWithIdentifier:@"ProfileWorkspaceHost" inView:profilesVC.view];
        XCTAssertNotNil(workspaceHost);
        [workspaceHost layoutSubtreeIfNeeded];
        NSView *profilePicker = workspaceHost.subviews.firstObject;
        XCTAssertNotNil(profilePicker);
        NSRect pickerInProfiles = [profilePicker convertRect:profilePicker.bounds
                                                      toView:profilesVC.view];
        XCTAssertLessThanOrEqual(NSMinX(pickerInProfiles), 36.0, @"Profile picker must not have centered leading blank space");
        XCTAssertLessThanOrEqual(NSWidth(pickerInProfiles), 160.0, @"Profile picker must hug its selected title width so Default Profile badge sits adjacent");

        // Font picker spacing icons (v|i and n/n) align vertically with their adjacent text fields.
        [profilesVC.view selectWorkspaceTask:@"appearance"];
        [window.contentView layoutSubtreeIfNeeded];
        id textVC = [profilesVC valueForKey:@"_textViewController"];
        NSView *asciiPicker = [textVC valueForKey:@"_asciiFontPicker"];
        NSView *hSpacing = [asciiPicker valueForKey:@"horizontalSpacing"];
        NSView *vSpacing = [asciiPicker valueForKey:@"verticalSpacing"];
        XCTAssertNotNil(hSpacing);
        XCTAssertNotNil(vSpacing);
        NSUInteger verifiedSpacingIcons = 0;
        for (NSView *sub in asciiPicker.subviews) {
            if ([sub isKindOfClass:NSImageView.class]) {
                XCTAssertEqualWithAccuracy(NSWidth(sub.frame), 18.0, 0.5);
                XCTAssertEqualWithAccuracy(NSHeight(sub.frame), 20.0, 0.5);
                NSTextField *hTF = [hSpacing valueForKey:@"textField"];
                NSTextField *vTF = [vSpacing valueForKey:@"textField"];
                NSRect hRect = [hTF convertRect:hTF.bounds toView:asciiPicker];
                NSRect vRect = [vTF convertRect:vTF.bounds toView:asciiPicker];
                const CGFloat delta = MIN(fabs(NSMidY(sub.frame) - NSMidY(hRect)),
                                          fabs(NSMidY(sub.frame) - NSMidY(vRect)));
                XCTAssertLessThanOrEqual(delta, 1.0,
                                         @"Spacing icon must share vertical centerline with spacing text field");
                verifiedSpacingIcons++;
            }
        }
        XCTAssertEqual(verifiedSpacingIcons, 2);

        // App Behavior & Appearance sections use responsive SwiftUI cards without horizontal overflow.
        [panel showGlobalTabView:nil];
        [window.contentView layoutSubtreeIfNeeded];
        NSTabView *genTabs = [[panel valueForKey:@"_generalPreferencesViewController"] tabView];
        NSScrollView *genScroll = (NSScrollView *)[self descendantWithIdentifier:@"SettingsSections"
                                                                          inView:[[panel valueForKey:@"_generalPreferencesViewController"] view]];
        XCTAssertLessThanOrEqual(NSWidth(genScroll.documentView.bounds), NSWidth(genScroll.contentView.bounds) + 1);
        for (NSTabViewItem *item in genTabs.tabViewItems) {
            XCTAssertNotNil([self descendantWithIdentifier:@"ProfileSwiftUIForm" inView:item.view], @"%@", item.label);
        }

        [panel showAppearanceTabView:nil];
        [window.contentView layoutSubtreeIfNeeded];
        NSTabView *appTabs = [[panel valueForKey:@"_appearancePreferencesViewController"] tabView];
        NSScrollView *appScroll = (NSScrollView *)[self descendantWithIdentifier:@"SettingsSections"
                                                                          inView:[[panel valueForKey:@"_appearancePreferencesViewController"] view]];
        XCTAssertLessThanOrEqual(NSWidth(appScroll.documentView.bounds), NSWidth(appScroll.contentView.bounds) + 1);
        for (NSTabViewItem *item in appTabs.tabViewItems) {
            if ([item.identifier isEqual:@"AppIcon"]) {
                continue;
            }
            XCTAssertNotNil([self descendantWithIdentifier:@"ProfileSwiftUIForm" inView:item.view], @"%@", item.label);
        }

        // Mouse & Trackpad sections use SwiftUI cards, fit within viewport, and align action buttons cleanly.
        [panel showMouseTabView:nil];
        [window.contentView layoutSubtreeIfNeeded];
        id pointerVC = [panel valueForKey:@"_pointerViewController"];
        NSButton *ffmSubviews = [pointerVC valueForKey:@"_focusFollowsMouseIncludingSubviews"];
        XCTAssertFalse([ffmSubviews.title containsString:@"Composer"], @"Removed Composer feature must not appear in Mouse settings");
        NSTabView *mouseTabs = [pointerVC valueForKey:@"_tabView"];
        NSScrollView *mouseScroll = (NSScrollView *)[self descendantWithIdentifier:@"SettingsSections"
                                                                          inView:[pointerVC view]];
        XCTAssertLessThanOrEqual(NSWidth(mouseScroll.documentView.bounds), NSWidth(mouseScroll.contentView.bounds) + 1);
        XCTAssertNotNil([self descendantWithIdentifier:@"ProfileSwiftUIForm" inView:mouseTabs.tabViewItems[0].view]);
        NSView *bindings = [self descendantWithViewIdentifier:@"PointerBindingsCustomView"
                                                       inView:mouseTabs.tabViewItems.lastObject.view];
        XCTAssertNotNil(bindings);
        NSScrollView *bindingsScroll = nil;
        NSMutableArray<NSButton *> *bindingButtons = [NSMutableArray array];
        for (NSView *child in bindings.subviews) {
            if ([child isKindOfClass:NSScrollView.class]) {
                bindingsScroll = (NSScrollView *)child;
            } else if ([child isKindOfClass:NSButton.class]) {
                [bindingButtons addObject:(NSButton *)child];
            }
        }
        [bindingButtons sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) {
            return [@(NSMinX(a.frame)) compare:@(NSMinX(b.frame))];
        }];
        XCTAssertNotNil(bindingsScroll);
        XCTAssertEqual(bindingButtons.count, 4);
        XCTAssertEqualWithAccuracy(NSMinX(bindingButtons[0].frame), 0, 1);
        XCTAssertEqualWithAccuracy(NSMinX(bindingButtons[1].frame) - NSMaxX(bindingButtons[0].frame), 8, 1);
        XCTAssertEqualWithAccuracy(NSMinX(bindingButtons[2].frame) - NSMaxX(bindingButtons[1].frame), 8, 1);
        XCTAssertEqualWithAccuracy(NSMaxX(bindingButtons[3].frame), NSMaxX(bindingsScroll.frame), 1);

        // Actions & Snippets trailing buttons align flush with their scroll views.
        [[panel valueForKey:@"_tabView"] selectTabViewItem:[self tabWithIdentifier:@"shortcuts" inPanel:panel]];
        [window.contentView layoutSubtreeIfNeeded];
        id shortcuts = [panel valueForKey:@"_shortcutsViewController"];
        for (NSString *key in @[@"_actionsViewController", @"_snippetsViewController"]) {
            NSView *editor = [[shortcuts valueForKey:key] view];
            NSScrollView *sv = nil;
            CGFloat maxBottomRight = 0;
            for (NSView *child in editor.subviews) {
                if ([child isKindOfClass:NSScrollView.class]) { sv = (NSScrollView *)child; }
                else if ([child isKindOfClass:NSButton.class] && NSMinY(child.frame) < 40 && NSMinX(child.frame) > NSWidth(editor.bounds) * 0.5) {
                    maxBottomRight = MAX(maxBottomRight, NSMaxX(child.frame));
                }
            }
            XCTAssertNotNil(sv);
            XCTAssertEqualWithAccuracy(maxBottomRight, NSMaxX(sv.frame), 1.0, @"%@ trailing buttons misaligned", key);
        }

        // Expert settings Exclude Defaults checkbox hugs the right margin flush with the table.
        [[panel valueForKey:@"_tabView"] selectTabViewItem:[self tabWithIdentifier:@"advanced" inPanel:panel]];
        [window.contentView layoutSubtreeIfNeeded];
        id adv = [panel valueForKey:@"_advancedViewController"];
        NSButton *exclude = [adv valueForKey:@"_excludeDefaults"];
        NSTableView *advTable = [adv valueForKey:@"_tableView"];
        NSRect excludeInDoc = [exclude convertRect:exclude.bounds toView:exclude.superview];
        NSRect tableInDoc = [advTable convertRect:advTable.bounds toView:exclude.superview];
        XCTAssertEqualWithAccuracy(NSMaxX(excludeInDoc), NSMaxX(tableInDoc), 2.0);
    } @finally {
        [window setFrame:originalFrame display:NO];
        [panel close];
    }

    // Edit Current Session profile list aligns flush with its search field (collapsed tags divider hidden).
    PreferencePanel *sessions = [PreferencePanel sessionsInstance];
    NSWindow *sessionsWindow = sessions.window;
    const NSRect origSessionFrame = sessionsWindow.frame;
    @try {
        [sessionsWindow setContentSize:NSMakeSize(820, 720)];
        [sessionsWindow.contentView layoutSubtreeIfNeeded];
        NSView *listView = nil;
        NSArray *stack = @[sessionsWindow.contentView];
        while (stack.count > 0) {
            NSView *cur = stack.firstObject;
            stack = [stack subarrayWithRange:NSMakeRange(1, stack.count - 1)];
            if ([NSStringFromClass(cur.class) isEqualToString:@"ProfileListView"]) { listView = cur; break; }
            stack = [stack arrayByAddingObjectsFromArray:cur.subviews];
        }
        if (listView) {
            NSSearchField *sf = [listView valueForKey:@"searchField_"];
            NSScrollView *sv = [listView valueForKey:@"scrollView_"];
            NSRect sfInList = [sf convertRect:sf.bounds toView:listView];
            NSRect svInList = [sv convertRect:sv.bounds toView:listView];
            XCTAssertEqualWithAccuracy(NSMinX(svInList), NSMinX(sfInList), 1.0);
        }
    } @finally {
        [sessionsWindow setFrame:origSessionFrame display:NO];
        [sessions close];
    }
}

- (void)testColorPresetsDualModeUpdateAndNoPreviewRestoreRegression {
    // 1. Built-in presets are cached in memory across calls.
    iTermColorPresetDictionary *firstLoad = [iTermColorPresets builtInColorPresets];
    iTermColorPresetDictionary *secondLoad = [iTermColorPresets builtInColorPresets];
    XCTAssertNotNil(firstLoad);
    XCTAssertGreaterThan(firstLoad.count, 0u);
    XCTAssertEqual(firstLoad, secondLoad);

    // Find a dual-mode built-in preset where Light and Dark backgrounds differ.
    NSString *dualPresetName = nil;
    for (NSString *name in firstLoad) {
        NSDictionary *preset = firstLoad[name];
        if (iTermColorPresetHasModes(preset) &&
            ![preset[KEY_BACKGROUND_COLOR COLORS_LIGHT_MODE_SUFFIX]
              isEqual:preset[KEY_BACKGROUND_COLOR COLORS_DARK_MODE_SUFFIX]]) {
            dualPresetName = name;
            break;
        }
    }
    XCTAssertNotNil(dualPresetName);

    ProfileModel *model = [ProfileModel sharedInstance];
    NSString *tempGuid = [[NSUUID UUID] UUIDString];
    NSDictionary *tempProfile = @{
        KEY_GUID: tempGuid,
        KEY_NAME: @"ColorPresetRegressionTemp",
        KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: @YES
    };
    [model addBookmark:tempProfile];
    @try {
        // 2. Updating both modes in a single batch preserves distinct Light and Dark colors.
        const iTermColorPresetMode both = (iTermColorPresetModeLight | iTermColorPresetModeDark);
        XCTAssertTrue([model addColorPresetNamed:dualPresetName
                                       toProfile:[model bookmarkWithGuid:tempGuid]
                                            from:both
                                              to:both
                                  updateUseModes:YES]);
        Profile *updated = [model bookmarkWithGuid:tempGuid];
        NSDictionary *expectedPreset = firstLoad[dualPresetName];
        XCTAssertEqualObjects(updated[KEY_BACKGROUND_COLOR COLORS_LIGHT_MODE_SUFFIX],
                              expectedPreset[KEY_BACKGROUND_COLOR COLORS_LIGHT_MODE_SUFFIX]);
        XCTAssertEqualObjects(updated[KEY_BACKGROUND_COLOR COLORS_DARK_MODE_SUFFIX],
                              expectedPreset[KEY_BACKGROUND_COLOR COLORS_DARK_MODE_SUFFIX]);
        XCTAssertNotEqualObjects(updated[KEY_BACKGROUND_COLOR COLORS_LIGHT_MODE_SUFFIX],
                                 updated[KEY_BACKGROUND_COLOR COLORS_DARK_MODE_SUFFIX]);

        // 3. Opening and closing the presets menu without hover-previewing performs zero profile reloads.
        PreferencePanel *panel = [PreferencePanel sharedInstance];
        (void)panel.window;
        ProfilePreferencesViewController *profilesVC = [panel valueForKey:@"_profilesViewController"];
        ProfilesColorsPreferencesViewController *colorsVC = [profilesVC valueForKey:@"_colorsViewController"];
        XCTAssertNotNil(colorsVC);
        NSMenu *presetsMenu = [colorsVC valueForKey:@"_presetsMenu"];
        __block NSInteger reloadCount = 0;
        id token = [[NSNotificationCenter defaultCenter] addObserverForName:kReloadAllProfiles
                                                                     object:nil
                                                                      queue:nil
                                                                 usingBlock:^(NSNotification *note) {
            reloadCount += 1;
        }];
        @try {
            [colorsVC popupButtonWillPopUp:nil];
            [(id<NSMenuDelegate>)colorsVC menuDidClose:presetsMenu];
            XCTAssertEqual(reloadCount, 0);
        } @finally {
            [[NSNotificationCenter defaultCenter] removeObserver:token];
            [panel close];
        }
    } @finally {
        [model removeProfileWithGuid:tempGuid];
    }
}

@end
