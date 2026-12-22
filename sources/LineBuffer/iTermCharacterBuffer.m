//
//  iTermCharacterBuffer.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/26/24.
//

#import "iTermCharacterBuffer.h"
#import "iTermMalloc.h"
#import "DebugLogging.h"

@implementation iTermCharacterBuffer {
    screen_char_t *_buffer;
    int _size;
}

- (void)dealloc {
    free(_buffer);
}

- (NSString *)description {
    return ScreenCharArrayToStringDebug(self.pointer, self.size);
}

- (NSString *)shortDescription {
    const int maxLength = 40;
    if (self.size > maxLength + 1) {
        return [ScreenCharArrayToStringDebug(self.pointer, MIN(self.size, maxLength - 1)) stringByAppendingString:@"…"];
    } else {
        return [self description];
    }
}
- (int)size {
    return _size;
}

- (screen_char_t *)mutablePointer {
    return _buffer;
}

- (const screen_char_t *)pointer {
    return _buffer;
}

- (NSData *)dataFromOffset:(int)offset end:(int)end {
    ITAssertWithMessage(offset >= 0 && end >= offset && end <= _size,
                        @"Invalid saved range %d..%d in %d cells", offset, end, _size);
    if (!offset) {
        return [NSData dataWithBytes:_buffer length:end * sizeof(screen_char_t)];
    }
    // Search positions are absolute within a block. Preserve the prefix
    // coordinates without copying any of the no-longer-visible text.
    NSMutableData *data = [NSMutableData dataWithLength:end * sizeof(screen_char_t)];
    memcpy((screen_char_t *)data.mutableBytes + offset, _buffer + offset,
           (end - offset) * sizeof(screen_char_t));
    return data;
}

- (instancetype)initWithSize:(int)size {
    self = [super init];
    if (self) {
        _buffer = iTermUninitializedCalloc(size, sizeof(screen_char_t));
        _size = size;
    }
    return self;
}

- (instancetype)initWithCells:(NSData *)data capacity:(int)capacity {
    self = [self initWithSize:capacity];
    if (self && data.length) {
        ITAssertWithMessage(data.length <= capacity * sizeof(screen_char_t), @"Invalid history size");
        memcpy(_buffer, data.bytes, data.length);
    }
    return self;
}

// Makes a copy
- (instancetype)initWithChars:(screen_char_t *)source size:(int)size {
    self = [super init];
    if (self) {
        _buffer = iTermMemdup(source, size, sizeof(screen_char_t));
        _size = size;
    }
    return self;
}

- (void)resize:(int)newSize {
    _buffer = iTermRealloc(_buffer, newSize, sizeof(screen_char_t));
    _size = newSize;
}

- (iTermCharacterBuffer *)clone {
    return [[iTermCharacterBuffer alloc] initWithChars:_buffer size:_size];
}

@end
