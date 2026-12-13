/*
 **  DVRDecoder.m
 **
 **  Copyright 20101
 **
 **  Author: George Nachman
 **
 **  Project: iTerm2
 **
 **  Description: Decodes the key+diff frame scheme implemented in
 **    DVREncoder. Used by the instant replay feature to load screen
 **    images out of a circular DVRBuffer owned by a DVR.
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */

#import "DVRDecoder.h"

#import "DVRIndexEntry.h"
#import "iTermExternalAttributeIndex.h"
#import "iTermMetadata.h"
#import "ScreenChar.h"

@implementation DVRDecodedFrame

- (instancetype)initWithInfo:(DVRFrameInfo)info cells:(NSData *)cells metadata:(NSArray<NSArray *> *)metadata {
    self = [super init];
    if (self) {
        _info = info;
        _cells = cells;
        _metadata = metadata;
    }
    return self;
}

@end

@implementation DVRDecoder {
    DVRBuffer *buffer_;
    long long key_;
}

- (instancetype)initWithBuffer:(DVRBuffer *)buffer {
    self = [super init];
    if (self) {
        buffer_ = buffer;
        key_ = -1;
    }
    return self;
}

- (BOOL)seek:(long long)timestamp {
    for (long long key = buffer_.firstKey; key <= buffer_.lastKey; key++) {
        DVRIndexEntry *entry = [buffer_ entryForKey:key];
        if (entry->info.timestamp >= timestamp) {
            return [self decodeKey:key];
        }
    }
    return NO;
}

- (int)migrateFromVersion {
    return buffer_.migrateFromVersion;
}

- (BOOL)next {
    return [self decodeKey:MAX(key_ + 1, buffer_.firstKey)];
}

- (BOOL)prev {
    return key_ > buffer_.firstKey && [self decodeKey:key_ - 1];
}

- (long long)timestamp {
    return _frame.info.timestamp;
}

- (void)invalidateIndex:(long long)key {
    if (key == key_) {
        key_ = -1;
    }
}

// Key frames store all cells, followed by length-prefixed per-row metadata.
// Early v1 diffs split rows into byte runs. Later writers use a single run
// per screen row and optionally a second section of metadata runs.
// Unchanged runs keep the last value. A metadata run may change size.
typedef struct {
    const uint8_t *bytes;
    NSUInteger remaining;
} DVRFrameReader;

static BOOL DVRReadLength(DVRFrameReader *reader, int *length) {
    if (reader->remaining < sizeof(*length)) {
        return NO;
    }
    memcpy(length, reader->bytes, sizeof(*length));
    reader->bytes += sizeof(*length);
    reader->remaining -= sizeof(*length);
    return *length >= 0;
}

static BOOL DVRReadMetadata(DVRFrameReader *reader, int height, NSMutableArray<NSArray *> *rows) {
    for (int row = 0; row < height; row++) {
        if (!reader->remaining) {
            // Early recordings did not store metadata.
            [rows addObject:@[]];
            continue;
        }
        int length;
        if (!DVRReadLength(reader, &length) || length > reader->remaining) {
            return NO;
        }
        NSData *data = [NSData dataWithBytes:reader->bytes length:length];
        [rows addObject:iTermMetadataArrayFromData(data) ?: @[]];
        reader->bytes += length;
        reader->remaining -= length;
    }
    return reader->remaining == 0;
}

static BOOL DVRReadRun(DVRFrameReader *reader, BOOL *changed, int *length) {
    if (!reader->remaining) {
        return NO;
    }
    const uint8_t tag = *reader->bytes++;
    reader->remaining--;
    if ((tag != kSameSequence && tag != kDiffSequence) || !DVRReadLength(reader, length)) {
        return NO;
    }
    *changed = tag == kDiffSequence;
    return !*changed || *length <= reader->remaining;
}

static BOOL DVRApplyDiff(DVRFrameReader reader, NSUInteger stride, BOOL legacy,
                         NSMutableData *cells, NSMutableArray<NSArray *> *rows) {
    NSUInteger offset = 0;
    while (offset < cells.length) {
        BOOL changed;
        int length;
        if (!DVRReadRun(&reader, &changed, &length) || !length ||
            length > cells.length - offset || (!legacy && length != stride)) {
            return NO;
        }
        if (changed) {
            memcpy((uint8_t *)cells.mutableBytes + offset, reader.bytes, length);
            reader.bytes += length;
            reader.remaining -= length;
        }
        offset += length;
    }
    if (!reader.remaining) {
        return legacy;
    }
    for (NSUInteger row = 0; row < rows.count; row++) {
        BOOL changed;
        int length;
        if (!DVRReadRun(&reader, &changed, &length) || (!changed && length)) {
            return NO;
        }
        if (changed) {
            NSData *data = [NSData dataWithBytes:reader.bytes length:length];
            rows[row] = iTermMetadataArrayFromData(data) ?: @[];
            reader.bytes += length;
            reader.remaining -= length;
        }
    }
    return reader.remaining == 0;
}

- (void)migrateCells:(NSMutableData *)cells stride:(NSUInteger)stride metadata:(NSMutableArray<NSArray *> *)rows {
    for (NSUInteger row = 0; row < rows.count; row++) {
        const NSRange range = NSMakeRange(row * stride, stride);
        NSData *legacy = [cells subdataWithRange:range];
        iTermExternalAttributeIndex *index = nil;
        NSData *modern = [legacy migrateV1ToV3:&index];
        [cells replaceBytesInRange:range withBytes:modern.bytes];
        if (index) {
            iTermMetadata metadata = { 0 };
            iTermMetadataInitFromArray(&metadata, rows[row]);
            if (!iTermMetadataGetExternalAttributesIndex(metadata)) {
                iTermMetadataSetExternalAttributes(&metadata, index);
                rows[row] = iTermMetadataEncodeToArray(metadata);
            }
            iTermMetadataRelease(metadata);
        }
    }
}

- (BOOL)decodeKey:(long long)key {
    if (key < buffer_.firstKey || key > buffer_.lastKey) {
        return NO;
    }
    long long base = key;
    while (base > buffer_.firstKey && [buffer_ entryForKey:base]->info.frameType == DVRFrameTypeDiffFrame) {
        base--;
    }
    DVRIndexEntry *entry = [buffer_ entryForKey:base];
    const DVRFrameInfo info = entry->info;
    if (info.frameType != DVRFrameTypeKeyFrame || info.width <= 0 || info.height <= 0) {
        return NO;
    }
    const NSUInteger stride = ((NSUInteger)info.width + 1) * sizeof(screen_char_t);
    if (entry->frameLength < 0 || info.height > entry->frameLength / stride) {
        return NO;
    }
    const NSUInteger cellBytes = info.height * stride;
    const uint8_t *bytes = [buffer_ blockForKey:base];
    DVRFrameReader reader = { bytes + cellBytes, entry->frameLength - cellBytes };
    NSMutableArray<NSArray *> *rows = [NSMutableArray arrayWithCapacity:info.height];
    if (!DVRReadMetadata(&reader, info.height, rows)) {
        return NO;
    }
    NSMutableData *cells = [NSMutableData dataWithBytes:bytes length:cellBytes];
    for (long long i = base + 1; i <= key; i++) {
        entry = [buffer_ entryForKey:i];
        if (entry->info.width != info.width || entry->info.height != info.height ||
            entry->info.frameType != DVRFrameTypeDiffFrame) {
            return NO;
        }
        DVRFrameReader diff = { [buffer_ blockForKey:i], entry->frameLength };
        if (!DVRApplyDiff(diff, stride, self.migrateFromVersion == 1, cells, rows)) {
            return NO;
        }
    }
    if (self.migrateFromVersion == 1) {
        [self migrateCells:cells stride:stride metadata:rows];
    } else if (self.migrateFromVersion == 2) {
        cells = [cells migrateV2ToV3];
    }
    // A failed seek leaves the previous frame and playback position intact.
    _frame = [[DVRDecodedFrame alloc] initWithInfo:entry->info cells:cells metadata:rows];
    key_ = key;
    return YES;
}

@end
