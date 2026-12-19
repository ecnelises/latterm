//
//  iTermActionsEditingViewController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/7/20.
//

#import "iTermActionsEditingViewController.h"
#import "SFSymbolEnum/SFSymbolEnum.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermActionsModel.h"
#import "iTermEditKeyActionWindowController.h"
#import "iTermPreferencesBaseViewController.h"
#import "iTermWarning.h"
#import "NSArray+iTerm.h"
#import "NSIndexSet+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSTableView+iTerm.h"
#import "NSTextField+iTerm.h"

#import <Carbon/Carbon.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const iTermActionsEditingPasteboardType = @"com.googlecode.iterm2.iTermActionsEditingPasteboardType";

@interface iTermActionsEditingView: NSView
@end

@implementation iTermActionsEditingView
@end

@interface iTermActionsEditingViewController()<NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation iTermActionsEditingViewController {
    IBOutlet NSTableView *_tableView;
    IBOutlet NSTableColumn *_titleColumn;
    IBOutlet NSTableColumn *_actionColumns;
    IBOutlet NSButton *_removeButton;
    IBOutlet NSButton *_editButton;
    IBOutlet NSButton *_exportButton;
    IBOutlet NSButton *_importButton;
    iTermEditKeyActionWindowController *_editActionWindowController;
    NSArray<iTermAction *> *_actions;
    iTermSettingsEmptyStateView *_emptyState;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    iTermActionsEditingView *rootView = [[iTermActionsEditingView alloc] initWithFrame:NSMakeRect(0, 0, 852, 351)];
    rootView.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 49, 812, 284)];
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

    _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 810, 257)];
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
    _titleColumn.width = 346;
    _titleColumn.minWidth = 40;
    _titleColumn.maxWidth = 1000;
    _titleColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    _titleColumn.title = NSLocalizedString(@"Title", @"Settings table column");
    [_tableView addTableColumn:_titleColumn];

    _actionColumns = [[NSTableColumn alloc] initWithIdentifier:@"action"];
    _actionColumns.width = 420;
    _actionColumns.minWidth = 40;
    _actionColumns.maxWidth = 1000;
    _actionColumns.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    _actionColumns.title = NSLocalizedString(@"Action", @"Settings table column");
    [_tableView addTableColumn:_actionColumns];

    _tableView.dataSource = self;
    _tableView.delegate = self;
    scrollView.documentView = _tableView;
    [rootView addSubview:scrollView];

    NSButton *addButton = [[NSButton alloc] initWithFrame:NSMakeRect(20, 19, 21, 23)];
    addButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    addButton.bezelStyle = NSBezelStyleSmallSquare;
    addButton.bordered = YES;
    addButton.image = [NSImage imageNamed:NSImageNameAddTemplate];
    addButton.imagePosition = NSImageOnly;
    addButton.imageScaling = NSImageScaleProportionallyDown;
    addButton.target = self;
    addButton.action = @selector(add:);
    [rootView addSubview:addButton];

    _removeButton = [[NSButton alloc] initWithFrame:NSMakeRect(40, 19, 21, 23)];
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

    _editButton = [[NSButton alloc] initWithFrame:NSMakeRect(60, 19, 49, 23)];
    _editButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _editButton.bezelStyle = NSBezelStyleSmallSquare;
    _editButton.bordered = YES;
    _editButton.title = NSLocalizedString(@"Edit", @"Settings action");
    _editButton.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    _editButton.target = self;
    _editButton.action = @selector(edit:);
    [rootView addSubview:_editButton];

    _importButton = [[NSButton alloc] initWithFrame:NSMakeRect(796, 17, 20, 28)];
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

    _exportButton = [[NSButton alloc] initWithFrame:NSMakeRect(816, 17, 20, 28)];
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

- (void)defineControlsInContainer:(iTermPreferencesBaseViewController *)container
                    containerView:(NSView *)containerView {
    [containerView addSubview:self.view];
    self.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _titleColumn.title = NSLocalizedString(@"Title", @"Settings table column");
    _editButton.title = NSLocalizedString(@"Edit", @"Settings action");
    _importButton.toolTip = NSLocalizedString(@"Import…", @"Settings action");
    _exportButton.toolTip = NSLocalizedString(@"Export…", @"Settings action");
    _removeButton.toolTip = NSLocalizedString(@"Remove", @"Settings action");
    _actionColumns.title = NSLocalizedString(@"Action", @"Settings table column");

    containerView.autoresizesSubviews = YES;
    self.view.frame = containerView.bounds;
    _actions = [[[iTermActionsModel sharedInstance] actions] copy];
    _emptyState = [[iTermSettingsEmptyStateView alloc] initWithScrollView:_tableView.enclosingScrollView];
    __weak typeof(self) weakSelf = self;
    _emptyState.onAction = ^{ [weakSelf add:nil]; };
    [self updateEmptyState];
    [_tableView setDoubleAction:@selector(doubleClickOnTableView:)];
    [self updateEnabled];
    [_tableView registerForDraggedTypes:@[ iTermActionsEditingPasteboardType ]];
    [_tableView reloadData];
    [iTermActionsDidChangeNotification subscribe:self
                                           block:^(iTermActionsDidChangeNotification * _Nonnull notification) {
                                               [weakSelf actionsDidChange:notification];
                                           }];
    [container addViewToSearchIndex:_tableView
                        displayName:@"Actions"
                            phrases:@[ @"Actions" ]
                                key:kPreferenceKeyActions];
}

#pragma mark - Private

- (NSArray<iTermAction *> *)selectedActions {
    NSArray<iTermAction *> *actions = [[iTermActionsModel sharedInstance] actions];
    return [[_tableView.selectedRowIndexes it_array] mapWithBlock:^id(NSNumber *indexNumber) {
        return actions[indexNumber.integerValue];
    }];
}

- (iTermEditKeyActionWindowController *)newEditKeyActionWindowControllerForAction:(iTermAction *)action {
    iTermEditKeyActionWindowController *windowController =
    [[iTermEditKeyActionWindowController alloc] initWithContext:iTermVariablesSuggestionContextSession
                                                           mode:iTermEditKeyActionWindowControllerModeUnbound];
    windowController.escaping = iTermSendTextEscapingCommon;
    if (action) {
        windowController.label = action.title;
        windowController.isNewMapping = NO;
    } else {
        windowController.isNewMapping = YES;
    }
    [windowController setAction:action.action
                      parameter:action.parameter
                      applyMode:action.applyMode];
    [self.view.window beginSheet:windowController.window completionHandler:^(NSModalResponse returnCode) {
        [self editActionDidComplete:action];
    }];
    return windowController;
}

- (void)editActionDidComplete:(iTermAction *)original {
    if (_editActionWindowController.ok) {
        [self pushUndo];
        if (original) {
            [[iTermActionsModel sharedInstance] replaceAction:original
                                                   withAction:_editActionWindowController.unboundAction];
        } else {
            [[iTermActionsModel sharedInstance] addAction:_editActionWindowController.unboundAction];
        }
    }
    [_editActionWindowController.window close];
    _editActionWindowController = nil;
}

- (void)setActions:(NSArray<iTermAction *> *)actions {
    [self pushUndo];
    [[iTermActionsModel sharedInstance] setActions:actions];
}

- (void)pushUndo {
    [[self undoManager] registerUndoWithTarget:self
                                      selector:@selector(setActions:)
                                        object:_actions];
}

- (void)actionsDidChange:(iTermActionsDidChangeNotification *)notif {
    _actions = [[[iTermActionsModel sharedInstance] actions] copy];
    switch (notif.mutationType) {
        case iTermActionsDidChangeMutationTypeEdit: {
            [_tableView it_performUpdateBlock:^{
                [_tableView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:notif.index]
                                      columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _tableView.numberOfColumns)]];
            }];
            break;
        }
        case iTermActionsDidChangeMutationTypeDeletion: {
            [_tableView it_performUpdateBlock:^{
                [_tableView removeRowsAtIndexes:notif.indexSet
                                  withAnimation:YES];
            }];
            break;
        }
        case iTermActionsDidChangeMutationTypeInsertion: {
            [_tableView it_performUpdateBlock:^{
                [_tableView insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:notif.index]
                                  withAnimation:YES];
            }];
            break;
        }
        case iTermActionsDidChangeMutationTypeMove: {
            [_tableView it_performUpdateBlock:^{
                [_tableView removeRowsAtIndexes:notif.indexSet
                                  withAnimation:YES];
                NSMutableIndexSet *insertionIndexes = [NSMutableIndexSet indexSet];
                for (NSInteger i = 0; i < notif.indexSet.count; i++) {
                    [insertionIndexes addIndex:notif.index + i];
                }
                [_tableView insertRowsAtIndexes:insertionIndexes
                                  withAnimation:YES];
            }];
            break;
        }
        case iTermActionsDidChangeMutationTypeFullReplacement:
            [_tableView reloadData];
            break;
    }
    [self updateEmptyState];
    [self updateEnabled];
}

- (void)updateEmptyState {
    _emptyState.hidden = _actions.count > 0;
    if (!_emptyState.hidden) {
        [_emptyState showWithTitle:NSLocalizedString(@"No saved actions", @"Actions empty state")
                          message:NSLocalizedString(@"Save terminal actions here to reuse them from menus and shortcuts.", @"Actions empty state")
                      actionTitle:NSLocalizedString(@"Add Action…", @"Actions empty state action")];
    }
}

- (void)updateEnabled {
    const NSInteger numberOfRows = [[self selectedActions] count];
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
    _editActionWindowController = [self newEditKeyActionWindowControllerForAction:nil];
}

- (IBAction)remove:(id)sender {
    NSArray<iTermAction *> *actions = [self selectedActions];
    [self pushUndo];
    [[iTermActionsModel sharedInstance] removeActions:actions];
}

- (IBAction)edit:(id)sender {
    iTermAction *action = [[self selectedActions] firstObject];
    if (action) {
        _editActionWindowController = [self newEditKeyActionWindowControllerForAction:action];
    }
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (_tableView.window.firstResponder == _tableView && event.keyCode == kVK_Delete) {
        [self remove:nil];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (IBAction)import:(id)sender {
    iTermOpenPanel *panel = [[iTermOpenPanel alloc] init];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"it2actions"] ];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = YES;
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
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"it2actions"] ];
    panel.preferredSSHIdentity = SSHIdentity.localhost;
    [panel beginWithFallback:^(NSModalResponse response, iTermSavePanelItem *item) {
        if (response != NSModalResponseOK) {
            return;
        }
        [self exportToItem:item];
    }];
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
                                identifier:@"NoSyncImportActionsFailed"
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
                                identifier:@"NoSyncImportActionsFailed"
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
        iTermAction *action = [[iTermAction alloc] initWithDictionary:dict];
        if (!action) {
            [self showEncodingErrorForURL:url];
            return;
        }
        [[iTermActionsModel sharedInstance] addAction:action];
    }
}

- (void)showEncodingErrorForURL:(NSURL *)url {
    [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Malformed file at %@", @"Settings import and export"), url.path]
                               actions:@[ @"OK" ]
                             accessory:nil
                            identifier:@"NoSyncActionEncodingError"
                           silenceable:kiTermWarningTypePersistent
                               heading:[NSString stringWithFormat:NSLocalizedString(@"Import Failed", @"Settings import and export")]
                                window:self.view.window];
}

#pragma mark - Export

- (void)exportToItem:(iTermSavePanelItem *)item {
    NSIndexSet *indexes = [_tableView selectedRowIndexes];
    NSMutableArray<NSDictionary *> *array = [NSMutableArray array];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL * _Nonnull stop) {
        iTermAction *action = _actions[i];
        [array addObject:action.dictionaryValue];
    }];
    NSString *json = [NSJSONSerialization it_jsonStringForObject:array];
    [json writeToSaveItem:item completionHandler:^(NSError *error) {
        if (error) {
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Error saving to %@: %@", @"Settings import and export"),
                                                item.displayName, error.localizedDescription]
                                       actions:@[ @"OK" ]
                                     accessory:nil
                                    identifier:@"NoSyncActionWritingError"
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
    return _actions.count;
}

- (NSView *)tableView:(NSTableView *)tableView
   viewForTableColumn:(NSTableColumn *)tableColumn
                  row:(NSInteger)row {
    if (tableColumn == _titleColumn) {
        return [self viewForTitleColumnOnRow:row];
    }
    if (tableColumn == _actionColumns) {
        return [self viewForActionColumnOnRow:row];
    }
    return nil;
}

- (NSView *)viewForTitleColumnOnRow:(NSInteger)row {
    static NSString *const identifier = @"PrefsActionsTitle";
    NSTextField *result = [_tableView makeViewWithIdentifier:identifier owner:self];
    if (result == nil) {
        result = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
        result.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }
    result.stringValue = [_actions[row] title];
    return result;
}

- (NSView *)viewForActionColumnOnRow:(NSInteger)row {
    static NSString *const identifier = @"PrefsActionsAction";
    NSTextField *result = [_tableView makeViewWithIdentifier:identifier owner:self];
    if (result == nil) {
        result = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
        result.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }
    result.stringValue = [_actions[row] displayString];
    return result;
}

#pragma mark Drag-Drop

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
    [pbItem setPropertyList:@[ @(_actions[row].identifier) ] forType:iTermActionsEditingPasteboardType];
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
    NSMutableArray<NSNumber *> *allIdentifiers = [NSMutableArray array];
    [info enumerateDraggingItemsWithOptions:0 forView:aTableView classes:@[[NSPasteboardItem class]] searchOptions:@{} usingBlock:^(NSDraggingItem * _Nonnull draggingItem, NSInteger idx, BOOL * _Nonnull stop) {
        NSPasteboardItem *item = draggingItem.item;
        NSArray<NSNumber *> *identifiers = [item propertyListForType:iTermActionsEditingPasteboardType];
        [allIdentifiers addObjectsFromArray:identifiers];
    }];
    [[iTermActionsModel sharedInstance] moveActionsWithIdentifiers:allIdentifiers
                                                           toIndex:row];
    return YES;
}

@end
