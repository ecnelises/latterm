#import <Metal/Metal.h>

#import "iTermCharacterBitmap.h"
#import "iTermCharacterParts.h"

@interface iTermTextureArray : NSObject {
@public
    uint32_t _width;
    uint32_t _height;
    NSInteger _cellsPerRow;
}

@property (nonatomic, readonly) id <MTLTexture> texture;
@property (nonatomic, readonly) uint32_t width;
@property (nonatomic, readonly) uint32_t height;
// Number of addressable cells, excluding padding in the final row.
@property (nonatomic, readonly) NSUInteger count;
@property (nonatomic, readonly) CGSize atlasSize;

+ (CGSize)atlasSizeForUnitSize:(CGSize)unitSize
                   arrayLength:(NSUInteger)length
                   cellsPerRow:(out NSInteger *)cellsPerRowOut;

- (instancetype)initWithTextureWidth:(uint32_t)width
                       textureHeight:(uint32_t)height
                         arrayLength:(NSUInteger)length
                         pixelFormat:(MTLPixelFormat)pixelFormat
                              device:(id <MTLDevice>)device;
- (instancetype)initWithImages:(NSArray<NSImage *> *)images device:(id <MTLDevice>)device;

- (void)setSlice:(NSUInteger)slice withBitmap:(iTermCharacterBitmap *)bitmap;

- (MTLOrigin)offsetForIndex:(NSInteger)index;

@end

NS_INLINE MTLOrigin iTermTextureArrayOffsetForIndex(iTermTextureArray *self, const NSInteger index) {
    return MTLOriginMake(self->_width * (index % self->_cellsPerRow),
                         self->_height * (index / self->_cellsPerRow),
                         0);
}
