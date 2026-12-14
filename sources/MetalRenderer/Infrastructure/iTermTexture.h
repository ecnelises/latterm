//
//  iTermTexture.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/28/18.
//

#import <Foundation/Foundation.h>
#import <MetalKit/MetalKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface iTermTexture : NSObject

// Read a completed, CPU-accessible BGRA8 or RGBA16F render target.
+ (nullable CGImageRef)newImageFromTexture:(id<MTLTexture>)texture
                               colorSpace:(CGColorSpaceRef)colorSpace CF_RETURNS_RETAINED;

+ (void)setBytesPerRow:(int)bytesPerRow
           rawDataSize:(int)size
       samplesPerPixel:(int)samplesPerPixel
            forTexture:(id<MTLTexture>)texture;

+ (int)samplesPerPixelForTexture:(id<MTLTexture>)texture;
+ (int)bytesPerRowForForTexture:(id<MTLTexture>)texture;
+ (int)rawDataSizeForTexture:(id<MTLTexture>)texture;
+ (nullable NSDictionary *)metadataForTexture:(id<MTLTexture>)texture;
+ (void)setMetadataObject:(id)object forKey:(id)key onTexture:(id<MTLTexture>)texture;

@end

NS_ASSUME_NONNULL_END
