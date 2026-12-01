#import <XCTest/XCTest.h>
#import "FutureMethods.h"

@interface WindowBackgroundBlurTests : XCTestCase
@end

@implementation WindowBackgroundBlurTests

- (void)testUnassignedWindowNumbersAreRejected {
    XCTAssertEqual(iTermSetWindowBackgroundBlurRadius(-1, 1), kCGErrorIllegalArgument);
    XCTAssertEqual(iTermSetWindowBackgroundBlurRadius(0, 1), kCGErrorIllegalArgument);
    XCTAssertEqual(iTermSetWindowBackgroundBlurRadius((NSInteger)INT_MAX + 1, 1), kCGErrorIllegalArgument);
}

- (void)testWindowServerAcceptsTheRadiusForARealWindow {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window orderBack:nil];
    const NSInteger number = window.windowNumber;
    const CGError enabled = iTermSetWindowBackgroundBlurRadius(number, 4);
    const CGError cleared = iTermSetWindowBackgroundBlurRadius(number, 0);
    [window orderOut:nil];
    XCTSkipIf(enabled == kCGErrorNotImplemented, @"This version of the WindowServer does not expose blur");
    XCTAssertEqual(enabled, kCGErrorSuccess);
    XCTAssertEqual(cleared, kCGErrorSuccess);
}

@end
