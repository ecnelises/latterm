#import <XCTest/XCTest.h>
#import "FindView.h"
#import "iTermDropDownFindViewController.h"
#import "iTermFindDriver.h"
#import "iTermSearchFieldCell.h"

@interface TerminalFindBarTests : XCTestCase
@end

@implementation TerminalFindBarTests

- (NSSearchField *)searchFieldInView:(NSView *)view cellClass:(Class)cellClass {
    if ([view isKindOfClass:NSSearchField.class] && [[(NSSearchField *)view cell] class] == cellClass) {
        return (NSSearchField *)view;
    }
    for (NSView *child in view.subviews) {
        NSSearchField *field = [self searchFieldInView:child cellClass:cellClass];
        if (field) {
            return field;
        }
    }
    return nil;
}

- (NSArray<NSNumber *> *)menuTagsForField:(NSSearchField *)field {
    NSMutableArray *tags = [NSMutableArray array];
    for (NSMenuItem *item in field.searchMenuTemplate.itemArray) {
        if (!item.separatorItem) {
            [tags addObject:@(item.tag)];
        }
    }
    return tags;
}

- (void)testQueryStaysInTheSearchTextRectWhileEditing {
    for (NSNumber *classicStyle in @[ @YES, @NO ]) {
        iTermDropDownFindViewController *controller =
            [[iTermDropDownFindViewController alloc] initWithClassicStyle:classicStyle.boolValue];
        Class cellClass = classicStyle.boolValue ? iTermSearchFieldCell.class : iTermMinimalSearchFieldCell.class;
        NSSearchField *search = [self searchFieldInView:controller.view cellClass:cellClass];
        XCTAssertNotNil(search);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:controller.view.frame
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.contentView = controller.view;
        [search selectText:nil];
        NSTextView *editor = (NSTextView *)search.currentEditor;
        XCTAssertNotNil(editor);
        [editor insertText:@"needle" replacementRange:editor.selectedRange];
        XCTAssertEqualObjects(editor.string, @"needle");

        NSSearchFieldCell *cell = (NSSearchFieldCell *)search.cell;
        const NSRect textRect = [cell searchTextRectForBounds:search.bounds];
        const NSPoint editorOrigin = [editor convertPoint:editor.textContainerOrigin toView:search];
        XCTAssertEqualWithAccuracy(editorOrigin.x, NSMinX(textRect), 1);
        XCTAssertEqualWithAccuracy(editorOrigin.y, NSMinY(textRect), 1);
        [window makeFirstResponder:nil];
    }
}

- (void)testClassicSearchUsesItsOwnFieldAndNavigationControls {
    iTermDropDownFindViewController *controller = [[iTermDropDownFindViewController alloc] initWithClassicStyle:YES];
    XCTAssertTrue([controller.view isKindOfClass:FindView.class]);
    NSSearchField *search = [self searchFieldInView:controller.view cellClass:iTermSearchFieldCell.class];
    XCTAssertEqualObjects([self menuTagsForField:search], (@[ @0, @1, @2, @3, @4, @5 ]));
    XCTAssertEqual(search.delegate, (id)controller);
    controller.findString = @"needle";
    XCTAssertEqualObjects(search.stringValue, @"needle");
    XCTAssertFalse(controller.filterIsVisible);
    XCTAssertEqual(controller.desiredSize.height, 46);
    NSSegmentedControl *arrows = nil;
    for (NSView *child in controller.view.subviews) {
        if ([child isKindOfClass:NSSegmentedControl.class]) {
            arrows = (NSSegmentedControl *)child;
        }
    }
    XCTAssertEqual(arrows.segmentCount, 2);
    XCTAssertEqual(arrows.target, controller);
}

- (void)testCompactSearchRetainsFilterAndTracksResizing {
    iTermDropDownFindViewController *controller = [[iTermDropDownFindViewController alloc] initWithClassicStyle:NO];
    MinimalFindView *root = (MinimalFindView *)controller.view;
    XCTAssertTrue([root isKindOfClass:MinimalFindView.class]);
    NSSearchField *search = [self searchFieldInView:root cellClass:iTermMinimalSearchFieldCell.class];
    NSSearchField *filter = [self searchFieldInView:root cellClass:iTermMinimalFilterFieldCell.class];
    XCTAssertEqualObjects([self menuTagsForField:search], (@[ @6, @0, @1, @2, @3, @4, @5 ]));
    XCTAssertEqualObjects([self menuTagsForField:filter], (@[ @0, @2, @1, @3, @4 ]));
    XCTAssertEqual(root.closeButton.target, controller);
    XCTAssertEqualObjects(root.closeButton.keyEquivalent, @"\e");
    XCTAssertFalse(controller.filterIsVisible);
    NSSize collapsed = controller.desiredSize;
    controller.filter = @"failure";
    XCTAssertTrue(controller.filterIsVisible);
    XCTAssertEqualObjects(filter.stringValue, @"failure");
    XCTAssertEqual(controller.desiredSize.height, collapsed.height + 30);
    const CGFloat width = NSWidth(search.frame);
    [root setFrameSize:NSMakeSize(NSWidth(root.frame) + 80, controller.desiredSize.height)];
    XCTAssertEqual(NSWidth(search.frame), width + 80);
    XCTAssertGreaterThan(NSMinY(search.superview.frame), NSMinY(filter.superview.frame));
    XCTAssertEqual(NSMinY(root.closeButton.frame), NSMinY(search.superview.frame));
    controller.filter = @"";
    XCTAssertFalse(controller.filterIsVisible);
}
@end
