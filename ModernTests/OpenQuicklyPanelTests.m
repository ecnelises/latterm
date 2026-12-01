#import <XCTest/XCTest.h>
#import "iTermOpenQuicklyWindowController.h"
#import "iTermOpenQuicklyWindow.h"
#import "iTermOpenQuicklyView.h"
#import "iTermOpenQuicklyTextField.h"
#import "iTermOpenQuicklyTableCellView.h"
#import "iTermOpenQuicklyItem.h"
#import "iTermOpenQuicklyModel.h"

@interface OpenQuicklyPanelTests : XCTestCase
@end

@implementation OpenQuicklyPanelTests

- (void)testPanelUsesTheQueryFieldForKeyboardNavigation {
    iTermOpenQuicklyWindowController *controller = [[iTermOpenQuicklyWindowController alloc] init];
    NSWindow *window = controller.window;
    iTermOpenQuicklyView *content = (iTermOpenQuicklyView *)window.contentView;
    XCTAssertTrue([window isKindOfClass:iTermOpenQuicklyWindow.class]);
    XCTAssertTrue(window.styleMask & NSWindowStyleMaskNonactivatingPanel);
    XCTAssertTrue(content.isFlipped);
    XCTAssertEqual(window.initialFirstResponder, content.queryField);
    XCTAssertEqual(content.queryField.arrowHandler, (id)controller);
    XCTAssertEqual(content.resultsTable.target, controller);
    XCTAssertEqual(content.resultsScrollView.documentView, content.resultsTable);
    XCTAssertGreaterThanOrEqual(NSMinY(content.resultsScrollView.frame), NSMaxY(content.queryField.frame));
    XCTAssertEqual(content.clearButton.target, controller);
    XCTAssertEqualObjects(content.clearButton.keyEquivalent, @"\e");
}

- (void)testResultCellDisplaysAndTruncatesBothLines {
    iTermOpenQuicklyWindowController *controller = [[iTermOpenQuicklyWindowController alloc] init];
    iTermOpenQuicklyView *content = (iTermOpenQuicklyView *)controller.window.contentView;
    iTermOpenQuicklySettingItem *item = [[iTermOpenQuicklySettingItem alloc] init];
    item.title = [[NSAttributedString alloc] initWithString:@"Build"];
    item.detail = [[NSAttributedString alloc] initWithString:@"Release checks"];
    iTermOpenQuicklyModel *model = [controller valueForKey:@"model"];
    model.items = [NSMutableArray arrayWithObject:item];
    NSTableView *table = content.resultsTable;
    [table reloadData];
    iTermOpenQuicklyTableCellView *cell = (id)[table.delegate tableView:table
                                                     viewForTableColumn:table.tableColumns.firstObject row:0];
    XCTAssertEqualObjects(cell.textField.stringValue, @"Build");
    XCTAssertEqualObjects(cell.detailTextField.stringValue, @"Release checks");
    XCTAssertEqual(cell.detailTextField.lineBreakMode, NSLineBreakByTruncatingTail);
    XCTAssertEqual(cell.imageView.superview, cell);
    XCTAssertEqualObjects(cell.identifier, table.tableColumns.firstObject.identifier);
    CGFloat oldWidth = NSWidth(cell.textField.frame);
    [cell setFrameSize:NSMakeSize(NSWidth(cell.frame) + 50, NSHeight(cell.frame))];
    XCTAssertEqual(NSWidth(cell.detailTextField.frame), oldWidth + 50);
}

@end
