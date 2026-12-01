#import <XCTest/XCTest.h>
#import <Metal/Metal.h>
#import "iTermMetalDriver.h"

@interface iTermMetalDriver (FrameCaptureTests)
- (MTLCaptureDescriptor *)frameCaptureDescriptor;
@end

@interface MetalFrameCaptureTests : XCTestCase
@end

@implementation MetalFrameCaptureTests

- (void)testEachPaneCapturesItsOwnCommandQueue {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    XCTSkipIf(!device, @"A Metal device is required");
    iTermMetalDriver *first = [[iTermMetalDriver alloc] initWithDevice:device];
    iTermMetalDriver *second = [[iTermMetalDriver alloc] initWithDevice:device];
    MTLCaptureDescriptor *descriptor = [first frameCaptureDescriptor];
    id<MTLCommandQueue> queue = descriptor.captureObject;
    XCTAssertTrue([queue conformsToProtocol:@protocol(MTLCommandQueue)]);
    XCTAssertEqual(queue.device, device);
    XCTAssertEqual(queue, [first frameCaptureDescriptor].captureObject);
    XCTAssertNotEqual(queue, [second frameCaptureDescriptor].captureObject);
    XCTAssertEqual(descriptor.destination, MTLCaptureDestinationGPUTraceDocument);
    XCTAssertTrue(descriptor.outputURL.isFileURL);
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:descriptor.outputURL.path]);
}

@end
