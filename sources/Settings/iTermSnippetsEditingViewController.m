//
//  iTermSnippetsEditingViewController.m
//  iTerm2
//
//  Created by George Nachman on 9/7/20.
//

#import "iTermSnippetsEditingViewController.h"
#import "SFSymbolEnum/SFSymbolEnum.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermEditSnippetWindowController.h"
#import "iTermPreferencesBaseViewController.h"
#import "iTermSnippetsModel.h"
#import "iTermWarning.h"
#import "NSArray+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSIndexSet+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSTableView+iTerm.h"
#import "NSTextField+iTerm.h"
#import "NSView+iTerm.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const iTermSnippetsEditingPasteboardType = @"com.googlecode.iterm2.iTermSnippetsEditingPasteboardType";

@interface iTermSnippetsEditingView: NSView
@end

@implementation iTermSnippetsEditingView
@end

@interface iTermSnippetsEditingViewController ()<NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate, NSMenuItemValidation>
@end

@implementation iTermSnippetsEditingViewController {
    IBOutlet NSTableView *_tableView;
    IBOutlet NSTableColumn *_titleColumn;
    IBOutlet NSTableColumn *_valueColumn;
    IBOutlet NSButton *_removeButton;
    IBOutlet NSButton *_editButton;
    IBOutlet NSButton *_exportButton;
    IBOutlet NSButton *_importButton;
    IBOutlet NSSearchField *_searchField;
    iTermSettingsEmptyStateView *_emptyState;

    NSArray<iTermSnippet *> *_allSnippets;
    NSArray<iTermSnippet *> *_filteredSnippets;
    iTermEditSnippetWindowController *_windowController;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    iTermSnippetsEditingView *rootView = [[iTermSnippetsEditingView alloc] initWithFrame:NSMakeRect(0, 0, 852, 351)];
    rootView.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    _searchField = [[NSSearchField alloc] initWithFrame:NSMakeRect(20, 309, 787, 22)];
    _searchField.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _searchField.wantsLayer = YES;
    _searchField.focusRingType = NSFocusRingTypeNone;
    _searchField.usesSingleLineMode = YES;
    _searchField.bezelStyle = NSTextFieldRoundedBezel;
    _searchField.cell.scrollable = YES;
    _searchField.lineBreakMode = NSLineBreakByClipping;
    _searchField.editable = YES;
    _searchField.selectable = YES;
    _searchField.delegate = self;
    [rootView addSubview:_searchField];

    NSButton *helpButton = [[NSButton alloc] initWithFrame:NSMakeRect(809, 307, 25, 25)];
    helpButton.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    helpButton.bezelStyle = NSBezelStyleHelpButton;
    helpButton.title = @"";
    helpButton.target = self;
    helpButton.action = @selector(help:);
    [rootView addSubview:helpButton];

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 52, 812, 254)];
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.borderType = NSBezelBorder;
    scrollView.autohidesScrollers = YES;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.horizontalLineScroll = 19;
    scrollView.verticalLineScroll = 19;
    scrollView.horizontalPageScroll = 10;
    scrollView.verticalPageScroll = 10;
    scrollView.usesPredominantAxisScrolling = NO;

    _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 810, 227)];
    _tableView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _tableView.allowsExpansionToolTips = YES;
    _tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _tableView.allowsMultipleSelection = YES;
    _tableView.autosaveTableColumns = NO;
    _tableView.rowSizeStyle = NSTableViewRowSizeStyleDefault;
    _tableView.intercellSpacing = NSMakeSize(3, 2);
    _tableView.backgroundColor = [NSColor controlBackgroundColor];
    _tableView.gridColor = [NSColor gridColor];
    _tableView.headerView = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 810, 25)];

    _titleColumn = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    _titleColumn.width = 216;
    _titleColumn.minWidth = 40;
    _titleColumn.maxWidth = 1000;
    _titleColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    _titleColumn.title = NSLocalizedString(@"Title", @"Settings table column");
    [_tableView addTableColumn:_titleColumn];

    _valueColumn = [[NSTableColumn alloc] initWithIdentifier:@"value"];
    _valueColumn.width = 550;
    _valueColumn.minWidth = 40;
    _valueColumn.maxWidth = 1000;
    _valueColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    _valueColumn.title = NSLocalizedString(@"Text", @"Settings table column");
    [_tableView addTableColumn:_valueColumn];

    _tableView.dataSource = self;
    _tableView.delegate = self;
    scrollView.documentView = _tableView;
    [rootView addSubview:scrollView];

    NSButton *addButton = [[NSButton alloc] initWithFrame:NSMakeRect(20, 22, 21, 23)];
    addButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    addButton.bezelStyle = NSBezelStyleSmallSquare;
    addButton.bordered = YES;
    addButton.image = [NSImage imageNamed:NSImageNameAddTemplate];
    addButton.imagePosition = NSImageOnly;
    addButton.imageScaling = NSImageScaleProportionallyDown;
    addButton.target = self;
    addButton.action = @selector(add:);
    [rootView addSubview:addButton];

    _removeButton = [[NSButton alloc] initWithFrame:NSMakeRect(40, 22, 21, 23)];
    _removeButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _removeButton.bezelStyle = NSBezelStyleSmallSquare;
    _removeButton.bordered = YES;
    _removeButton.image = [NSImage imageNamed:NSImageNameRemoveTemplate];
    _removeButton.imagePosition = NSImageOnly;
    _removeButton.imageScaling = NSImageScaleProportionallyDown;
    _removeButton.keyEquivalent = @"\b";
    _removeButton.target = self;
    _removeButton.action = @selector(remove:);
    [rootView addSubview:_removeButton];

    _editButton = [[NSButton alloc] initWithFrame:NSMakeRect(60, 22, 49, 23)];
    _editButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _editButton.bezelStyle = NSBezelStyleSmallSquare;
    _editButton.bordered = YES;
    _editButton.title = NSLocalizedString(@"Edit", @"Settings action");
    _editButton.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    _editButton.target = self;
    _editButton.action = @selector(edit:);
    [rootView addSubview:_editButton];

    _importButton = [[NSButton alloc] initWithFrame:NSMakeRect(784, 20, 20, 28)];
    _importButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    _importButton.bezelStyle = NSBezelStyleSmallSquare;
    _importButton.bordered = YES;
    _importButton.image = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolSquareAndArrowDown)
                                    accessibilityDescription:NSLocalizedString(@"Import…", @"Settings action")];
    _importButton.imagePosition = NSImageOnly;
    _importButton.imageScaling = NSImageScaleProportionallyDown;
    _importButton.target = self;
    _importButton.action = @selector(import:);
    [rootView addSubview:_importButton];

    _exportButton = [[NSButton alloc] initWithFrame:NSMakeRect(804, 20, 20, 28)];
    _exportButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    _exportButton.bezelStyle = NSBezelStyleSmallSquare;
    _exportButton.bordered = YES;
    _exportButton.image = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolSquareAndArrowUp)
                                    accessibilityDescription:NSLocalizedString(@"Export…", @"Settings action")];
    _exportButton.imagePosition = NSImageOnly;
    _exportButton.imageScaling = NSImageScaleProportionallyDown;
    _exportButton.target = self;
    _exportButton.action = @selector(export:);
    [rootView addSubview:_exportButton];

    self.view = rootView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSMenu *menu = [[NSMenu alloc] init];
    menu.delegate = self;
    [menu addItem:[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Duplicate", @"Snippet action")
                                             action:@selector(duplicateSnippets:)
                                      keyEquivalent:@""]];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Delete", @"Snippet action")
                                             action:@selector(deleteSnippets:)
                                      keyEquivalent:@""]];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Add Above", @"Snippet action")
                                             action:@selector(addSnippetAbove:)
                                      keyEquivalent:@""]];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Add Below", @"Snippet action")
                                             action:@selector(addSnippetBelow:)
                                      keyEquivalent:@""]];
    [menu addItem:[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Edit", @"Snippet action")
                                             action:@selector(editClickedSnippet:)
                                      keyEquivalent:@""]];
    _tableView.menu = menu;
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(duplicateSnippets:) ||
        menuItem.action == @selector(deleteSnippets:)) {
        return [self targetSnippetIndexesForContextMenuAction].count > 0;
    }
    if (menuItem.action == @selector(editClickedSnippet:) ||
        menuItem.action == @selector(addSnippetAbove:) ||
        menuItem.action == @selector(addSnippetBelow:)) {
        return [_tableView clickedRow] >= 0;
    }
    return NO;
}

- (NSIndexSet *)targetSnippetIndexesForContextMenuAction {
    const NSInteger i = _tableView.clickedRow;
    if (i >= 0) {
        if ([[_tableView selectedRowIndexes] containsIndex:i]) {
            // Clicked on a selected snippet so apply the action to all selected snippets.
            return _tableView.selectedRowIndexes;
        }
        // Clicked on a non-selected snippet so apply the action only to the clicked one.
        return [NSIndexSet indexSetWithIndex:i];
    } else {
        // You didn't actually click on any row so apply the action to selected snippets.
        // I'm not sure this is reachable but you never know with AppKit.
        return _tableView.selectedRowIndexes;
    }
}

- (NSArray<iTermSnippet *> *)targetSnippetsForContextMenuAction {
    return [_filteredSnippets objectsAtIndexes:[self targetSnippetIndexesForContextMenuAction]];
}

- (void)duplicateSnippets:(id)sender {
    NSIndexSet *indexes = [self targetSnippetIndexesForContextMenuAction];
    NSArray<iTermSnippet *> *original = [_filteredSnippets objectsAtIndexes:indexes];
    const NSInteger lastIndex = indexes.lastIndex;
    if (lastIndex == NSNotFound) {
        return;
    }
    const NSInteger destinationIndex = lastIndex + 1;

    [self pushUndo];

    // Make copies of the snippets with new GUIDs
    NSArray<iTermSnippet *> *copies = [original mapWithBlock:^id _Nullable(iTermSnippet *snippet) {
        return [snippet clone];
    }];
    // Add them to the model
    [copies enumerateObjectsUsingBlock:^(iTermSnippet *snippet, NSUInteger idx, BOOL *stop) {
        [[iTermSnippetsModel sharedInstance] addSnippet:snippet];
    }];
    // Move them to the desired index.
    NSArray<NSString *> *guids = [copies mapWithBlock:^id _Nullable(iTermSnippet *snippet) {
        return snippet.guid;
    }];
    [[iTermSnippetsModel sharedInstance] moveSnippetsWithGUIDs:guids toIndex:destinationIndex];
}

- (void)deleteSnippets:(id)sender {
    [self pushUndo];
    [[iTermSnippetsModel sharedInstance] removeSnippets:[self targetSnippetsForContextMenuAction]];
}

- (void)addSnippetAbove:(id)sender {
    const NSInteger i = _tableView.clickedRow;
    if (i < 0) {
        return;
    }
    [self addSnippetAtIndex:i];
}

- (void)addSnippetAtIndex:(NSInteger)i {
    [self pushUndo];
    _windowController = [[iTermEditSnippetWindowController alloc] initWithSnippet:nil
                                                                       completion:^(iTermSnippet * _Nullable snippet) {
        if (!snippet) {
            return;
        }
        [[iTermSnippetsModel sharedInstance] addSnippet:snippet];
        [[iTermSnippetsModel sharedInstance] moveSnippetsWithGUIDs:@[ snippet.guid ] toIndex:i];
    }];
    [self.view.window beginSheet:_windowController.window completionHandler:^(NSModalResponse returnCode) {}];
}

- (void)addSnippetBelow:(id)sender {
    const NSInteger i = _tableView.clickedRow;
    if (i < 0) {
        return;
    }
    [self addSnippetAtIndex:i + 1];
}

- (void)editClickedSnippet:(id)sender {
    const NSInteger i = _tableView.clickedRow;
    if (i < 0) {
        return;
    }
    [self editSnippet:_filteredSnippets[i]];
}

- (void)defineControlsInContainer:(iTermPreferencesBaseViewController *)container
                    containerView:(NSView *)containerView {
    [containerView addSubview:self.view];
    self.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _titleColumn.title = NSLocalizedString(@"Title", @"Settings table column");
    _editButton.title = NSLocalizedString(@"Edit", @"Settings action");
    _importButton.toolTip = NSLocalizedString(@"Import…", @"Settings action");
    _exportButton.toolTip = NSLocalizedString(@"Export…", @"Settings action");
    _removeButton.toolTip = NSLocalizedString(@"Remove", @"Settings action");
    _valueColumn.title = NSLocalizedString(@"Text", @"Settings table column");
    _searchField.placeholderString = NSLocalizedString(@"Search Snippets", @"Snippet search");

    containerView.autoresizesSubviews = YES;
    self.view.frame = containerView.bounds;
    [self load];
    _emptyState = [[iTermSettingsEmptyStateView alloc] initWithScrollView:_tableView.enclosingScrollView];
    __weak typeof(self) weakSelf = self;
    _emptyState.onAction = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) { return; }
        if (strongSelf.query.length) {
            strongSelf->_searchField.stringValue = @"";
            [strongSelf controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification
                                                                           object:strongSelf->_searchField]];
        } else {
            [strongSelf add:nil];
        }
    };
    [self updateEmptyState];
    [_tableView setDoubleAction:@selector(doubleClickOnTableView:)];
    [self updateEnabled];
    [_tableView registerForDraggedTypes:@[ iTermSnippetsEditingPasteboardType ]];
    [_tableView reloadData];
    [iTermSnippetsDidChangeNotification subscribe:self
                                            block:^(iTermSnippetsDidChangeNotification * _Nonnull notification) {
        [weakSelf snippetsDidChange:notification];
    }];
    [container addViewToSearchIndex:_tableView
                        displayName:@"Snippets"
                            phrases:@[ @"Snippets" ]
                                key:kPreferenceKeySnippets];
}

#pragma mark - Private

- (void)load {
    _allSnippets = [[[iTermSnippetsModel sharedInstance] snippets] copy];
    _filteredSnippets = [[iTermSnippetsModel sharedInstance] snippetsMatchingSearchQuery:self.query
                                                                          additionalTags:@[]
                                                                               tagsFound:nil];
}

- (BOOL)snippetMatchesQuery:(iTermSnippet *)snippet {
    return [iTermSnippetsModel snippet:snippet matchesQuery:self.query];
}

- (NSInteger)unfilteredIndex:(NSInteger)filteredIndex {
    if (filteredIndex >= _filteredSnippets.count) {
        return _allSnippets.count;
    }
    iTermSnippet *snippet = _filteredSnippets[filteredIndex];
    return [_allSnippets indexOfObject:snippet];
}

- (NSInteger)filteredIndex:(NSInteger)unfilteredIndex {
    if (unfilteredIndex >= _allSnippets.count) {
        return _filteredSnippets.count;
    }
    iTermSnippet *snippet = _allSnippets[unfilteredIndex];
    return [_filteredSnippets indexOfObject:snippet];
}

- (NSIndexSet *)filteredIndexSet:(NSIndexSet *)input {
    // Convert set of unfiltered indexes to a set of GUIDs.
    NSMutableSet<NSString *> *guids = [NSMutableSet set];
    [input enumerateIndexesUsingBlock:^(NSUInteger i, BOOL * _Nonnull stop) {
        iTermSnippet *snippet = _allSnippets[i];
        [guids addObject:snippet.guid];
    }];

    // Generate a set of filtered indexes from the set of GUIDs belonging to filtered snippets.
    NSMutableIndexSet *output = [NSMutableIndexSet indexSet];
    [_filteredSnippets enumerateObjectsUsingBlock:^(iTermSnippet * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if ([guids containsObject:obj.guid]) {
            [output addIndex:idx];
        }
    }];
    return output;
}

- (NSInteger)insertionFilteredIndex:(NSInteger)unfilteredIndex {
    for (NSInteger i = unfilteredIndex; i < _allSnippets.count; i++) {
        NSInteger candidate = [self filteredIndex:i];
        if (candidate != NSNotFound) {
            return candidate;
        }
    }
    return _filteredSnippets.count;
}

- (NSString *)query {
    return [_searchField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

- (NSArray<iTermSnippet *> *)selectedSnippets {
    return [[_tableView.selectedRowIndexes it_array] mapWithBlock:^id(NSNumber *indexNumber) {
        return _filteredSnippets[indexNumber.integerValue];
    }];
}

- (void)setSnippets:(NSArray<iTermSnippet *> *)snippets {
    [self pushUndo];
    [[iTermSnippetsModel sharedInstance] setSnippets:snippets];
}

- (void)pushUndo {
    [[self undoManager] registerUndoWithTarget:self
                                      selector:@selector(setSnippets:)
                                        object:_allSnippets];
}

- (void)snippetsDidChange:(iTermSnippetsDidChangeNotification *)notif {
    switch (notif.mutationType) {
        case iTermSnippetsDidChangeMutationTypeEdit: {
            // Remove at notif.index
            const NSInteger removeIndex = [self filteredIndex:notif.index];
            [self load];
            NSInteger insertionIndex = NSNotFound;
            if ([_filteredSnippets containsObject:_allSnippets[notif.index]]) {
                // Add at notif.index
                insertionIndex = [self filteredIndex:notif.index];
            }
            if (removeIndex != NSNotFound || insertionIndex != NSNotFound) {
                [_tableView it_performUpdateBlock:^{
                    if (removeIndex != NSNotFound) {
                        [_tableView removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:removeIndex]
                                          withAnimation:YES];
                    }
                    if (insertionIndex != NSNotFound) {
                        [_tableView insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:insertionIndex]
                                          withAnimation:NO];
                    }
                }];
            }
            break;
        }
        case iTermSnippetsDidChangeMutationTypeDeletion: {
            NSIndexSet *indexes = [self filteredIndexSet:notif.indexSet];
            [self load];
            [_tableView it_performUpdateBlock:^{
                [_tableView removeRowsAtIndexes:indexes
                                  withAnimation:YES];
            }];
            break;
        }
        case iTermSnippetsDidChangeMutationTypeInsertion: {
            [self load];
            NSInteger i = [self filteredIndex:notif.index];
            if (i == NSNotFound) {
                i = _filteredSnippets.count;
            }
            if ([_filteredSnippets containsObject:_allSnippets[notif.index]]) {
                [_tableView it_performUpdateBlock:^{
                    [_tableView insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:i]
                                      withAnimation:YES];
                }];
            }
            break;
        }
        case iTermSnippetsDidChangeMutationTypeMove: {
            NSIndexSet *sourceIndexes = [self filteredIndexSet:notif.indexSet];
            if (sourceIndexes.count == 0) {
                break;
            }
            iTermSnippet *firstSnippet = _filteredSnippets[sourceIndexes.firstIndex];

            [self load];

            [_tableView it_performUpdateBlock:^{
                const NSInteger destinationIndex = [_filteredSnippets indexOfObject:firstSnippet];
                [_tableView it_moveRowsFromSourceIndexes:sourceIndexes toRowsBeginningAtIndex:destinationIndex];
            }];
            break;
        }
        case iTermSnippetsDidChangeMutationTypeFullReplacement:
            [self load];
            [_tableView reloadData];
            break;
    }
    [self updateEmptyState];
    [self updateEnabled];
}

- (void)updateEmptyState {
    _emptyState.hidden = _filteredSnippets.count > 0;
    if (_emptyState.hidden) { return; }
    const BOOL filtering = self.query.length > 0;
    [_emptyState showWithTitle:filtering ? NSLocalizedString(@"No matching snippets", @"Snippets empty state") :
                                         NSLocalizedString(@"No saved snippets", @"Snippets empty state")
                      message:filtering ? NSLocalizedString(@"Try another title, text, or tag, or clear the search.", @"Snippets empty state") :
                                         NSLocalizedString(@"Save commands and text you send often, then insert them from the Snippets menu.", @"Snippets empty state")
                  actionTitle:filtering ? NSLocalizedString(@"Clear Search", @"Snippets empty state action") :
                                         NSLocalizedString(@"Add Snippet…", @"Snippets empty state action")];
}

- (void)updateEnabled {
    const NSInteger numberOfRows = [[self selectedSnippets] count];
    _removeButton.enabled = numberOfRows > 0;
    _editButton.enabled = numberOfRows == 1;
    _exportButton.enabled = numberOfRows > 0;
}

#pragma mark - Actions

- (void)doubleClickOnTableView:(id)sender {
    NSInteger row = [_tableView clickedRow];
    if (row < 0) {
        return;
    }
    [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self edit:nil];
}

- (IBAction)add:(id)sender {
    _windowController = [[iTermEditSnippetWindowController alloc] initWithSnippet:nil
                                                                       completion:^(iTermSnippet * _Nullable snippet) {
        if (!snippet) {
            return;
        }
        [[iTermSnippetsModel sharedInstance] addSnippet:snippet];
    }];
    [self.view.window beginSheet:_windowController.window completionHandler:^(NSModalResponse returnCode) {}];
}

- (IBAction)remove:(id)sender {
    NSArray<iTermSnippet *> *snippets = [self selectedSnippets];
    [self pushUndo];
    [[iTermSnippetsModel sharedInstance] removeSnippets:snippets];
}

- (IBAction)edit:(id)sender {
    iTermSnippet *snippet = [[self selectedSnippets] firstObject];
    if (snippet) {
        [self editSnippet:snippet];
    }
}

- (void)editSnippet:(iTermSnippet *)snippet {
    _windowController = [[iTermEditSnippetWindowController alloc] initWithSnippet:snippet
                                                                       completion:^(iTermSnippet * _Nullable updatedSnippet) {
        if (!updatedSnippet) {
            return;
        }
        [[iTermSnippetsModel sharedInstance] replaceSnippet:snippet withSnippet:updatedSnippet];
    }];
    [self.view.window beginSheet:_windowController.window completionHandler:^(NSModalResponse returnCode) {}];
}

- (IBAction)import:(id)sender {
    iTermOpenPanel *panel = [[iTermOpenPanel alloc] init];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"it2snippets"] ];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = YES;
    panel.preferredSSHIdentity = [SSHIdentity localhost];
    [panel beginWithFallbackWindow:self.view.window handler:^(NSModalResponse response, NSArray<NSURL *> *urls) {
        if (response != NSModalResponseOK) {
            return;
        }
        for (NSURL *url in urls) {
            [self importURL:url];
        }
    }];
}

- (IBAction)export:(id)sender {
    iTermModernSavePanel *panel = [[iTermModernSavePanel alloc] init];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"it2snippets"] ];
    panel.preferredSSHIdentity = SSHIdentity.localhost;
    [panel beginWithFallback:^(NSModalResponse response, iTermSavePanelItem *item) {
        if (response != NSModalResponseOK) {
            return;
        }
        [self exportToItem:item];
    }];
}

- (IBAction)help:(id)sender {
    NSView *view = [NSView castFrom:sender];
    [view it_showWarningWithMarkdown:iTermSnippetHelpMarkdown];
}

#pragma mark - Import

- (void)importURL:(NSURL *)url {
    NSError *error = nil;
    NSString *content = [NSString stringWithContentsOfFile:url.path
                                                  encoding:NSUTF8StringEncoding
                                                     error:&error];
    if (!content || error) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedString(@"While loading %@: %@", @"Settings import and export"), url.path, error.localizedDescription]
                                   actions:@[ @"OK" ]
                                 accessory:nil
                                identifier:@"NoSyncImportSnippetsFailed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:[NSString stringWithFormat:NSLocalizedString(@"Import Failed", @"Settings import and export")]
                                    window:self.view.window];
        return;
    }

    id root = [NSJSONSerialization it_objectForJsonString:content error:&error];
    if (!root) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedString(@"While parsing %@: %@", @"Settings import and export"), url.path, error.localizedDescription]
                                   actions:@[ @"OK" ]
                                 accessory:nil
                                identifier:@"NoSyncImportSnippetsFailed"
                               silenceable:kiTermWarningTypePersistent
                                   heading:[NSString stringWithFormat:NSLocalizedString(@"Import Failed", @"Settings import and export")]
                                    window:self.view.window];
        return;
    }

    NSArray *array = [NSArray castFrom:root];
    if (!array) {
        [self showEncodingErrorForURL:url];
        return;
    }

    [self pushUndo];
    for (id element in array) {
        NSDictionary *dict = [NSDictionary castFrom:element];
        if (!dict) {
            [self showEncodingErrorForURL:url];
            return;
        }
        iTermSnippet *snippet = [[iTermSnippet alloc] initWithDictionary:dict];
        if (!snippet) {
            [self showEncodingErrorForURL:url];
            return;
        }
        [[iTermSnippetsModel sharedInstance] addSnippet:snippet];
    }
}

- (void)showEncodingErrorForURL:(NSURL *)url {
    [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Malformed file at %@", @"Settings import and export"), url.path]
                               actions:@[ @"OK" ]
                             accessory:nil
                            identifier:@"NoSyncSnippetEncodingError"
                           silenceable:kiTermWarningTypePersistent
                               heading:[NSString stringWithFormat:NSLocalizedString(@"Import Failed", @"Settings import and export")]
                                window:self.view.window];
}

#pragma mark - Export

- (void)exportToItem:(iTermSavePanelItem *)item {
    NSIndexSet *indexes = [_tableView selectedRowIndexes];
    NSMutableArray<NSDictionary *> *array = [NSMutableArray array];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL * _Nonnull stop) {
        iTermSnippet *snippet = _filteredSnippets[i];
        [array addObject:snippet.dictionaryValue];
    }];
    NSString *json = [NSJSONSerialization it_jsonStringForObject:array];
    [json writeToSaveItem:item completionHandler:^(NSError *error) {
        if (error) {
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Error saving to %@: %@", @"Settings import and export"),
                                                item.displayName, error.localizedDescription]
                                       actions:@[ @"OK" ]
                                     accessory:nil
                                    identifier:@"NoSyncSnippetWritingError"
                                   silenceable:kiTermWarningTypePersistent
                                       heading:[NSString stringWithFormat:NSLocalizedString(@"Export Failed", @"Settings import and export")]
                                        window:self.view.window];
        } else {
            [item revealInFinderIfLocal];
        }
    }];
}

#pragma mark - NSTableViewDelegate

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    return [[NSTableRowView alloc] initWithFrame:NSZeroRect];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    [self updateEnabled];
}

#pragma mark - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _filteredSnippets.count;
}

- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    if (tableColumn == _titleColumn) {
        return [self viewForTitleColumnOnRow:row];
    }
    return [self viewForValueColumnOnRow:row];
}

- (NSView *)viewForTitleColumnOnRow:(NSInteger)row {
    NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];

    static NSString *const identifier = @"PrefsSnippetsTitle";
    iTermTableCellView *cellView = [_tableView makeViewWithIdentifier:identifier owner:self];
    NSTextField *textField;
    if (cellView == nil) {
        cellView = [[iTermTableCellView alloc] init];
        textField = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
        cellView.strongTextField = textField;
        textField.font = font;
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        [cellView addSubview:textField];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
            [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor],
            [textField.topAnchor constraintEqualToAnchor:cellView.topAnchor],
            [textField.bottomAnchor constraintEqualToAnchor:cellView.bottomAnchor],
        ]];
    } else {
        textField = cellView.textField;
    }

    NSString *trimmedTitle = [_filteredSnippets[row] trimmedTitle:256];
    NSDictionary *attributes = @{ NSFontAttributeName: font,
                                  NSForegroundColorAttributeName: NSColor.textColor };
    NSAttributedString *titleAttributedString =
    [NSAttributedString attributedStringWithString:[@" " stringByAppendingString:trimmedTitle]
                                        attributes:attributes];
    titleAttributedString = [titleAttributedString highlightMatchesForQuery:self.query
                                                           phraseIdentifier:@"title:"];

    if (_filteredSnippets[row].tags.count) {
        NSArray<NSAttributedString *> *substrings = [_filteredSnippets[row].tags flatMapWithBlock:^id _Nullable(NSString * _Nonnull tag) {
            NSDictionary *attributes = @{
                NSForegroundColorAttributeName: NSColor.whiteColor,
                NSBackgroundColorAttributeName: [NSColor colorWithSRGBRed:0.97 green:0.47 blue:0.10 alpha:1.0],
                NSFontAttributeName: font
            };
            NSAttributedString *tagString = [NSAttributedString attributedStringWithString:[NSString stringWithFormat:@" %@ ", tag]
                                                                                attributes:attributes];
            NSAttributedString *space = [NSAttributedString attributedStringWithString:@" "
                                                                            attributes:@{ NSFontAttributeName: font }];
            return @[tagString, space];
        }];
        substrings = [substrings arrayByAddingObject:titleAttributedString];
        textField.attributedStringValue = [NSAttributedString attributedStringWithAttributedStrings:substrings];
    } else {
        textField.attributedStringValue = titleAttributedString;
    }
    return cellView;
}

- (NSView *)viewForValueColumnOnRow:(NSInteger)row {
    NSFont *font = [NSFont systemFontOfSize:[NSFont systemFontSize]];

    static NSString *const identifier = @"PrefsSnippetsValue";
    iTermTableCellView *cellView = [_tableView makeViewWithIdentifier:identifier owner:self];
    NSTextField *textField;
    if (cellView == nil) {
        cellView = [[iTermTableCellView alloc] init];
        textField = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
        cellView.strongTextField = textField;
        textField.font = font;
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        [cellView addSubview:textField];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
            [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor],
            [textField.topAnchor constraintEqualToAnchor:cellView.topAnchor],
            [textField.bottomAnchor constraintEqualToAnchor:cellView.bottomAnchor],
        ]];
    } else {
        textField = cellView.textField;
    }
    NSString *string;
    if (self.query.length > 0) {
        const NSRange range = [_filteredSnippets[row].value rangeOfString:self.query
                                                                  options:NSCaseInsensitiveSearch
                                                                    range:NSMakeRange(0, _filteredSnippets[row].value.length)];
        if (range.location == NSNotFound) {
            string = [_filteredSnippets[row] trimmedValue:80];
        } else {
            string = [_filteredSnippets[row] trimmedValue:80 includingRange:range];
        }
    } else {
        string = [_filteredSnippets[row] trimmedValue:256];
    }

    NSDictionary *attributes = @{ NSFontAttributeName: font,
                                  NSForegroundColorAttributeName: NSColor.textColor };
    NSAttributedString *unhighlightedAttributedString =
    [NSAttributedString attributedStringWithString:string
                                        attributes:attributes];
    textField.attributedStringValue = [unhighlightedAttributedString highlightMatchesForQuery:self.query
                                                                             phraseIdentifier:@"text:"];
    return cellView;
}

#pragma mark Drag-Drop

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
    [pbItem setPropertyList:@[ _filteredSnippets[row].guid ] forType:iTermSnippetsEditingPasteboardType];
    return pbItem;
}

- (NSDragOperation)tableView:(NSTableView *)aTableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation {
    if ([info draggingSource] != aTableView) {
        return NSDragOperationNone;
    }

    // Add code here to validate the drop
    switch (operation) {
        case NSTableViewDropOn:
            return NSDragOperationNone;

        case NSTableViewDropAbove:
            return NSDragOperationMove;

        default:
            return NSDragOperationNone;
    }
}

- (BOOL)tableView:(NSTableView *)aTableView
       acceptDrop:(id <NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation {
    [self pushUndo];
    NSMutableArray<NSString *> *allGuids = [NSMutableArray array];
    [info enumerateDraggingItemsWithOptions:0 forView:aTableView classes:@[[NSPasteboardItem class]] searchOptions:@{} usingBlock:^(NSDraggingItem * _Nonnull draggingItem, NSInteger idx, BOOL * _Nonnull stop) {
        NSPasteboardItem *item = draggingItem.item;
        NSArray<NSString *> *guids = [item propertyListForType:iTermSnippetsEditingPasteboardType];
        [allGuids addObjectsFromArray:guids];
    }];
    [[iTermSnippetsModel sharedInstance] moveSnippetsWithGUIDs:allGuids
                                                       toIndex:[self unfilteredIndex:row]];
    return YES;
}

#pragma mark - NSSearchFieldDelegate

- (void)controlTextDidChange:(NSNotification *)obj {
    [self load];
    [_tableView reloadData];
    [self updateEmptyState];
    [self updateEnabled];
}

@end
