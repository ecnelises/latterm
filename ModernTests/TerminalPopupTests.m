#import <XCTest/XCTest.h>
#import "Autocomplete.h"
#import "PasteboardHistory.h"
#import "PopupWindow.h"
#import "PopupModel.h"
#import "iTermKeyboardNavigatableTableView.h"
#import "iTermRoundedCornerScrollView.h"

@interface TerminalPopupTests : XCTestCase
@end

@implementation TerminalPopupTests

- (void)checkController:(iTermPopupWindowController *)controller
                columns:(NSArray<NSString *> *)columns {
    NSTableView *table = controller.tableView;
    XCTAssertTrue([controller.window isKindOfClass:[PopupWindow class]]);
    XCTAssertEqual(controller.window.delegate, (id)controller);
    XCTAssertTrue([table isKindOfClass:[iTermKeyboardNavigatableTableView class]]);
    XCTAssertEqual(table.window, controller.window);
    XCTAssertEqual(controller.window.initialFirstResponder, table);
    XCTAssertEqual(table.dataSource, (id)controller);
    XCTAssertEqual(table.delegate, (id)controller);
    XCTAssertTrue([table.enclosingScrollView isKindOfClass:[iTermRoundedCornerScrollView class]]);
    XCTAssertEqualObjects([table.tableColumns valueForKey:@"identifier"], columns);
    XCTAssertNil(table.headerView);
    XCTAssertFalse(table.allowsTypeSelect);
}

- (void)testAutocompleteDisplaysModelEntries {
    AutocompleteView *controller = [[AutocompleteView alloc] init];
    [self checkController:controller columns:@[ @"value" ]];
    PopupEntry *entry = [PopupEntry entryWithString:@"terminal" score:1];
    [controller.unfilteredModel addObject:entry];
    [controller reloadData:NO];
    XCTAssertEqual(controller.tableView.numberOfRows, 1);
    XCTAssertEqual(controller.tableView.selectedRow, 0);
    NSAttributedString *value = [controller tableView:controller.tableView
                             objectValueForTableColumn:controller.tableView.tableColumns.firstObject
                                                   row:0];
    XCTAssertTrue([value.string containsString:entry.mainValue]);
}

- (void)testPasteHistoryHasSeparateValueAndDateColumns {
    PasteboardHistoryWindowController *controller = [[PasteboardHistoryWindowController alloc] init];
    [self checkController:controller columns:@[ @"value", @"date" ]];
    XCTAssertTrue(controller.tableView.tableColumns.lastObject.resizingMask & NSTableColumnUserResizingMask);
}

@end
