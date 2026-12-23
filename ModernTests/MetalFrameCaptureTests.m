#import <XCTest/XCTest.h>
#import <Metal/Metal.h>
#import "iTermMetalDriver.h"
#import "iTermTexture.h"
#import "iTermTextureArray.h"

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

- (void)testMarkAtlasKeepsRowsAndClearsTransparentPixelsBetweenSlices {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    XCTSkipIf(!device, @"A Metal device is required");
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    uint8_t source[2][12] = { { [0] = 255, [3] = 255 }, { [10] = 128, [11] = 128 } };
    CGContextRef context = CGBitmapContextCreate(source, 3, 2, 8, sizeof(source[0]), space,
                                                (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(context);
    NSImage *mark = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
    CGImageRelease(image);
    CGContextClearRect(context, CGRectMake(0, 0, 3, 2));
    image = CGBitmapContextCreateImage(context);
    NSImage *empty = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
    CGImageRelease(image);
    CGContextRelease(context);

    NSArray *icons = @[ mark, empty, empty, mark, empty, mark ];
    iTermTextureArray *atlas = [[iTermTextureArray alloc] initWithImages:icons device:device];
    XCTAssertEqual(atlas.count, icons.count);
    XCTAssertEqual(atlas.width, 3u);
    XCTAssertEqual(atlas.height, 2u);
    XCTAssertEqual(atlas.texture.pixelFormat, MTLPixelFormatRGBA8Unorm);
    for (NSUInteger i = 0; i < icons.count; i++) {
        const MTLOrigin origin = [atlas offsetForIndex:i];
        uint8_t pixels[2][12] = {};
        [atlas.texture getBytes:pixels bytesPerRow:sizeof(pixels[0])
                     fromRegion:MTLRegionMake2D(origin.x, origin.y, 3, 2) mipmapLevel:0];
        const BOOL filled = icons[i] == mark;
        XCTAssertEqual(pixels[0][0], filled ? 255 : 0);
        XCTAssertEqual(pixels[0][3], filled ? 255 : 0);
        XCTAssertEqual(pixels[1][10], filled ? 128 : 0);
        XCTAssertEqual(pixels[1][11], filled ? 128 : 0);
    }
    XCTAssertNil([[iTermTextureArray alloc] initWithImages:@[] device:device]);
    CGImageRef crop = CGImageCreateWithImageInRect([mark CGImageForProposedRect:NULL context:nil hints:nil],
                                                  CGRectMake(0, 0, 1, 1));
    NSImage *small = [[NSImage alloc] initWithCGImage:crop size:NSZeroSize];
    CGImageRelease(crop);
    NSArray *mismatched = @[ mark, small ];
    XCTAssertNil([[iTermTextureArray alloc] initWithImages:mismatched device:device]);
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
