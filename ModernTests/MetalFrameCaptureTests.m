#import <XCTest/XCTest.h>
#import <Metal/Metal.h>
#import "iTermMetalDriver.h"
#import "iTermTexture.h"

@interface iTermMetalDriver (FrameCaptureTests)
- (MTLCaptureDescriptor *)frameCaptureDescriptor;
@end

@interface MetalFrameCaptureTests : XCTestCase
@end

// A view may decline a draw without calling its delegate (for example,
// when detached or throttled by the display link).
@interface SkippingMetalView : NSObject
@end

@implementation SkippingMetalView
- (void)draw {}
@end

@implementation MetalFrameCaptureTests

- (void)testSkippedDrawFinishesWithoutWaitingForAnotherFrame {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    XCTSkipIf(!device, @"A Metal device is required");
    iTermMetalDriver *driver = [[iTermMetalDriver alloc] initWithDevice:device];
    XCTestExpectation *finished = [self expectationWithDescription:@"Skipped draw completed"];
    [driver drawAsynchronouslyInView:(id)[[SkippingMetalView alloc] init] completion:^(BOOL ok) {
        XCTAssertFalse(ok);
        [finished fulfill];
    }];
    [self waitForExpectations:@[ finished ] timeout:5];
    XCTAssertNil([driver drawAndCaptureInView:(id)[[SkippingMetalView alloc] init]]);
}

- (void)testCapturePreservesPixelDepthAndChannelsAcrossRows {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    XCTSkipIf(!device, @"A Metal device is required");
    // Odd width exercises padding. The second row ends in blue, the first in red.
    const uint8_t bgra[2][12] = { { [10] = 255, [11] = 255 }, { [8] = 255, [11] = 255 } };
    const __fp16 rgba[2][12] = { { [8] = 1, [11] = 1 }, { [10] = 1, [11] = 1 } };
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    for (NSNumber *format in @[ @(MTLPixelFormatBGRA8Unorm), @(MTLPixelFormatRGBA16Float) ]) {
        MTLTextureDescriptor *descriptor =
            [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format.unsignedIntegerValue
                                                              width:3 height:2 mipmapped:NO];
        descriptor.storageMode = MTLStorageModeShared;
        id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
        const BOOL hdr = texture.pixelFormat == MTLPixelFormatRGBA16Float;
        [texture replaceRegion:MTLRegionMake2D(0, 0, 3, 2) mipmapLevel:0
                     withBytes:hdr ? (const void *)rgba : (const void *)bgra
                   bytesPerRow:hdr ? sizeof(rgba[0]) : sizeof(bgra[0])];
        CGImageRef image = [iTermTexture newImageFromTexture:texture colorSpace:space];
        XCTAssertNotEqual(image, NULL);
        if (!image) {
            continue;
        }
        XCTAssertEqual(CGImageGetBitsPerComponent(image), hdr ? 16u : 8u);
        XCTAssertEqual(CGImageGetColorSpace(image), space);
        uint8_t pixels[2][12] = {};
        CGContextRef context = CGBitmapContextCreate(pixels, 3, 2, 8, sizeof(pixels[0]), space,
                                                    (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(context, CGRectMake(0, 0, 3, 2), image);
        XCTAssertEqual(pixels[0][8], 255);
        XCTAssertEqual(pixels[0][10], 0);
        XCTAssertEqual(pixels[1][8], 0);
        XCTAssertEqual(pixels[1][10], 255);
        XCTAssertEqual(pixels[1][3], 0);
        CGContextRelease(context);
        CGImageRelease(image);
    }
    CGColorSpaceRelease(space);
}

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
