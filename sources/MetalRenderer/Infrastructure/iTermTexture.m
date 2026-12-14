//
//  iTermTexture.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/28/18.
//

#import "iTermTexture.h"
#import <objc/runtime.h>

const char *iTermTextureMetadataKey = "iTermTextureMetadataKey";

@implementation iTermTexture

+ (CGImageRef)newImageFromTexture:(id<MTLTexture>)texture colorSpace:(CGColorSpaceRef)colorSpace {
    CGBitmapInfo info;
    size_t bitsPerComponent;
    switch (texture.pixelFormat) {
        case MTLPixelFormatBGRA8Unorm:
            info = (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little;
            bitsPerComponent = 8;
            break;
        case MTLPixelFormatRGBA16Float:
            info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little;
            bitsPerComponent = 16;
            break;
        default:
            return NULL;
    }

    // Let Core Graphics allocate and align each row for the selected format.
    CGContextRef context = CGBitmapContextCreate(NULL, texture.width, texture.height,
                                                bitsPerComponent, 0, colorSpace, info);
    if (!context) {
        return NULL;
    }
    [texture getBytes:CGBitmapContextGetData(context)
          bytesPerRow:CGBitmapContextGetBytesPerRow(context)
           fromRegion:MTLRegionMake2D(0, 0, texture.width, texture.height)
          mipmapLevel:0];
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return image;
}

+ (void)setBytesPerRow:(int)bytesPerRow
           rawDataSize:(int)size
       samplesPerPixel:(int)samplesPerPixel
            forTexture:(id<MTLTexture>)texture {
    [self attachMetadata:@{ @"bytesPerRow": @(bytesPerRow),
                            @"rawDataSize": @(size),
                            @"samplesPerPixel": @(samplesPerPixel) }
               toTexture:texture];
}

+ (void)attachMetadata:(NSDictionary *)metadata toTexture:(id<MTLTexture>)texture {
    objc_setAssociatedObject(texture, iTermTextureMetadataKey, metadata, OBJC_ASSOCIATION_RETAIN);
}

+ (NSDictionary *)metadataForTexture:(id<MTLTexture>)texture {
    return objc_getAssociatedObject(texture, iTermTextureMetadataKey);
}

+ (int)bytesPerRowForForTexture:(id<MTLTexture>)texture {
    return [[[self metadataForTexture:texture] objectForKey:@"bytesPerRow"] intValue];
}

+ (int)rawDataSizeForTexture:(id<MTLTexture>)texture {
    return [[[self metadataForTexture:texture] objectForKey:@"rawDataSize"] intValue];
}

+ (int)samplesPerPixelForTexture:(id<MTLTexture>)texture {
    return [[[self metadataForTexture:texture] objectForKey:@"samplesPerPixel"] intValue];
}

+ (void)setMetadataObject:(id)object forKey:(id)key onTexture:(id<MTLTexture>)texture {
    NSMutableDictionary *dict = [[self metadataForTexture:texture] mutableCopy] ?: [NSMutableDictionary dictionary];
    dict[key] = object;
    [self attachMetadata:dict toTexture:texture];
}

@end
