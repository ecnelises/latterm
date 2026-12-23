#import <AppKit/AppKit.h>

#import "DebugLogging.h"
#import "iTermTexture.h"
#import "iTermTextureArray.h"
#import "NSImage+iTerm.h"

@implementation iTermTextureArray

+ (CGSize)atlasSizeForUnitSize:(CGSize)unitSize arrayLength:(NSUInteger)length cellsPerRow:(out NSInteger *)cellsPerRowOut {
    CGFloat pixelsNeeded = unitSize.width * unitSize.height * (double)length;
    CGFloat minimumEdgeLength = ceil(sqrt(pixelsNeeded));
    NSInteger cellsPerRow = MAX(1, ceil(minimumEdgeLength / unitSize.width));
    if (cellsPerRowOut) {
        *cellsPerRowOut = cellsPerRow;
    }
    return CGSizeMake(unitSize.width * cellsPerRow,
                      unitSize.height * ceil((double)length / (double)cellsPerRow));
}

- (instancetype)initWithImages:(NSArray<NSImage *> *)images device:(id <MTLDevice>)device {
    // Mark icons are already decoded. A synchronous MTKTextureLoader call
    // waits for a worker on the shared pool and can stall every pane on the
    // serial render queue. Copy one normalized bitmap straight into each
    // atlas region without intermediate GPU textures or GPU readback.
    CGImageRef first = images.firstObject.CGImage;
    if (!first) {
        return nil;
    }
    const size_t width = CGImageGetWidth(first);
    const size_t height = CGImageGetHeight(first);
    if (!width || !height || width > UINT32_MAX || height > UINT32_MAX) {
        return nil;
    }
    self = [self initWithTextureWidth:(uint32_t)width
                        textureHeight:(uint32_t)height
                          arrayLength:images.count
                          pixelFormat:MTLPixelFormatRGBA8Unorm
                               device:device];
    if (!self || !_texture) {
        return nil;
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space,
                                                (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) {
        return nil;
    }
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    const CGRect bounds = CGRectMake(0, 0, width, height);
    for (NSUInteger index = 0; index < images.count; index++) {
        CGImageRef source = images[index].CGImage;
        if (!source || CGImageGetWidth(source) != width || CGImageGetHeight(source) != height) {
            CGContextRelease(context);
            return nil;
        }
        CGContextDrawImage(context, bounds, source);
        const MTLOrigin origin = [self offsetForIndex:index];
        [_texture replaceRegion:MTLRegionMake2D(origin.x, origin.y, width, height)
                    mipmapLevel:0
                      withBytes:CGBitmapContextGetData(context)
                    bytesPerRow:CGBitmapContextGetBytesPerRow(context)];
    }
    CGContextRelease(context);
    return self;
}

- (instancetype)initWithTextureWidth:(uint32_t)width
                       textureHeight:(uint32_t)height
                         arrayLength:(NSUInteger)length
                         pixelFormat:(MTLPixelFormat)pixelFormat
                              device:(id <MTLDevice>)device {
    self = [super init];
    if (self) {
        _width = width;
        _height = height;
        _count = length;
        CGSize atlasSize = [iTermTextureArray atlasSizeForUnitSize:CGSizeMake(width, height)
                                                       arrayLength:length
                                                       cellsPerRow:&_cellsPerRow];

        MTLTextureDescriptor *textureDescriptor = [[MTLTextureDescriptor alloc] init];

        textureDescriptor.textureType = MTLTextureType2D;
        textureDescriptor.pixelFormat = pixelFormat;
        textureDescriptor.width = atlasSize.width;
        textureDescriptor.height = atlasSize.height;
        textureDescriptor.arrayLength = 1;

        _atlasSize = CGSizeMake(textureDescriptor.width, textureDescriptor.height);

        _texture = [device newTextureWithDescriptor:textureDescriptor];
        _texture.label = @"iTermTextureArray";
        NSInteger bytesPerSample = 1;
        if (pixelFormat == MTLPixelFormatRGBA16Float) {
            bytesPerSample = 2;
        } else if (pixelFormat == MTLPixelFormatBGRA8Unorm ||
                   pixelFormat == MTLPixelFormatRGBA8Unorm) {
            bytesPerSample = 1;
        } else {
            ITAssertWithMessage(NO, @"Unexpected pixel format %@", @(pixelFormat));
        }
        [iTermTexture setBytesPerRow:_atlasSize.width * 4 * bytesPerSample
                         rawDataSize:_atlasSize.width * _atlasSize.height * 4 * bytesPerSample
                     samplesPerPixel:4
                          forTexture:_texture];
    }

    return self;
}

- (MTLOrigin)offsetForIndex:(NSInteger)index {
    return iTermTextureArrayOffsetForIndex(self, index);
}

- (void)setSlice:(NSUInteger)slice withBitmap:(iTermCharacterBitmap *)bitmap {
    ITDebugAssert(slice < _count);
    MTLOrigin origin = [self offsetForIndex:slice];
    MTLRegion region = MTLRegionMake2D(origin.x, origin.y, _width, _height);

    [_texture replaceRegion:region
                mipmapLevel:0
                      slice:0
                  withBytes:bitmap.data.bytes
                bytesPerRow:bitmap.size.width * 4
              bytesPerImage:bitmap.size.height * bitmap.size.width * 4];
}

@end

