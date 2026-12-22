//
//  iTermExternalAttributeIndex.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/17/21.
//

#import "iTermExternalAttributeIndex.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermURLStore.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSMutableData+iTerm.h"
#import "ScreenChar.h"

NSString *const iTermExternalAttributeBlockIDDelimiter = @"\uf8ff";

@implementation iTermExternalAttributeIndex {
    // A grid write usually applies one hyperlink or underline to a bounded
    // run. Keep that case compact through scrollback copies and reflow.
    // Disjoint edits use a copy-on-write array of bounded Swift runs.
    NSRange _run;
    iTermExternalAttribute *_value;
    TerminalAttributeRuns *_runs;
}

+ (instancetype)withDictionary:(NSDictionary *)dictionary {
    return [[self alloc] initWithDictionary:dictionary];
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    if (!dictionary.count) {
        return nil;
    }
    iTermUniformExternalAttributes *uniform = [[iTermUniformExternalAttributes alloc] initWithDictionary:dictionary];
    if (uniform) {
        return uniform;
    }
    self = [self init];
    if (self) {
        for (NSNumber *key in [self sortedColumns:dictionary]) {
            NSDictionary *value = [[NSDictionary castFrom:dictionary[key]] dictionaryByRemovingNullValues];
            if (value) {
                [self setAttributes:[[iTermExternalAttribute alloc] initWithDictionary:value]
                                 at:key.intValue count:1];
            }
        }
    }
    return self;
}

+ (instancetype)fromData:(NSData *)data {
    iTermExternalAttributeIndex *eaIndex = [[iTermExternalAttributeIndex alloc] init];
    iTermTLVDecoder *decoder = [[iTermTLVDecoder alloc] initWithData:data];
    while (!decoder.finished) {
        NSRange range;
        if (![decoder decodeRange:&range]) {
            return nil;
        }
        NSData *data = [decoder decodeData];
        if (!data) {
            return nil;
        }
        iTermExternalAttribute *attr = [iTermExternalAttribute fromData:data];
        if (range.location == 0 && range.length == NSUIntegerMax) {
            if (!decoder.finished || !eaIndex.isEmpty || !attr) { return nil; }
            return [iTermUniformExternalAttributes withAttribute:attr];
        }
        if (range.location > INT_MAX || range.length > INT_MAX ||
            NSMaxRange(range) > (NSUInteger)INT_MAX + 1) {
            return nil;
        }
        [eaIndex setAttributes:attr at:(int)range.location count:(int)range.length];
    }
    return eaIndex;
}

- (NSData *)data {
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    [self enumerateValuesInRange:NSMakeRange(0, NSIntegerMax) block:^(NSRange range, iTermExternalAttribute *attr) {
        [encoder encodeRange:range];
        [encoder encodeData:[attr data]];
    }];
    return encoder.data;
}

// Materialize individual cells only for the legacy dictionary API. Never
// change a published index or its backing representation during a read.
- (NSDictionary *)expandedAttributesEncoded:(BOOL)encoded {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    [self enumerateValuesInRange:NSMakeRange(0, NSIntegerMax) block:^(NSRange range, iTermExternalAttribute *attr) {
        id value = encoded ? attr.dictionaryValue : attr;
        for (NSUInteger x = range.location; x < NSMaxRange(range); x++) {
            result[@(x)] = value;
        }
    }];
    return result;
}

- (NSDictionary *)attributes {
    return [self expandedAttributesEncoded:NO];
}

- (NSArray<NSNumber *> *)sortedColumns:(NSDictionary *)entries {
    NSMutableArray<NSNumber *> *keys = [NSMutableArray arrayWithCapacity:entries.count];
    for (id column in entries) {
        NSNumber *key = [NSNumber castFrom:column];
        if (key && key.longLongValue >= 0 && key.unsignedLongLongValue <= INT_MAX) {
            [keys addObject:key];
        }
    }
    [keys sortUsingSelector:@selector(compare:)];
    return keys;
}

- (void)setAttributes:(NSDictionary *)attributes {
    _value = nil;
    _run = NSMakeRange(0, 0);
    _runs = nil;
    for (NSNumber *key in [self sortedColumns:attributes]) {
        [self setAttributes:attributes[key] at:key.intValue count:1];
    }
}

- (NSDictionary *)dictionaryValue {
    return [self expandedAttributesEncoded:YES];
}

- (NSString *)description {
    const NSUInteger end = _value ? NSMaxRange(_run) : _runs.end;
    return [NSString stringWithFormat:@"<%@: %p %@>", NSStringFromClass([self class]), self,
            [self shortDescriptionWithLength:(int)MIN(end, INT_MAX)]];
}

- (NSString *)shortDescriptionWithLength:(int)length {
    NSMutableArray<NSString *> *array = [NSMutableArray array];
    [self enumerateValuesInRange:NSMakeRange(0, length) block:^(NSRange range, iTermExternalAttribute *attr) {
        [array addObject:[NSString stringWithFormat:@"%@=%@", NSStringFromRange(range), [attr description]]];
    }];
    return [array componentsJoinedByString:@","];
}

- (void)enumerateValuesInRange:(NSRange)range block:(void (^NS_NOESCAPE)(NSRange, iTermExternalAttribute * _Nonnull))block {
    if (_value) {
        const NSRange clipped = NSIntersectionRange(_run, range);
        if (clipped.length) { block(clipped, _value); }
        return;
    }
    [_runs enumerateRange:range block:block];
}

- (TerminalAttributeRuns *)storage {
    return _runs ?: [[TerminalAttributeRuns alloc] initWithRange:_run value:_value];
}

// Reclaim the inline representation when a split is undone.
- (void)adoptStorage:(TerminalAttributeRuns *)storage {
    if (storage.count <= 1) {
        _run = storage.firstRange;
        _value = storage.firstValue;
        _runs = nil;
    } else {
        _run = NSMakeRange(0, 0);
        _value = nil;
        _runs = storage;
    }
}

+ (iTermExternalAttributeIndex *)boundedIndex:(id<iTermExternalAttributeIndexReading>)source {
    if (!source || [source isKindOfClass:iTermExternalAttributeIndex.class]) {
        return (iTermExternalAttributeIndex *)source;
    }
    iTermExternalAttributeIndex *index = [[iTermExternalAttributeIndex alloc] init];
    index.attributes = source.attributes;
    return index;
}

- (void)copyFrom:(id<iTermExternalAttributeIndexReading>)source
          source:(int)loadBase
     destination:(int)storeBase
           count:(int)count {
    if (count <= 0) { return; }
    if (!source || [source isKindOfClass:[iTermUniformExternalAttributes class]]) {
        [self setAttributes:source[loadBase] at:storeBase count:count];
        return;
    }
    if (storeBase < 0 || loadBase < 0) { return; }
    iTermExternalAttributeIndex *index = [iTermExternalAttributeIndex boundedIndex:source];
    const NSRange input = NSMakeRange(loadBase, count);
    if (!index->_runs) {
        const NSRange clipped = NSIntersectionRange(index->_run, input);
        if (!clipped.length || clipped.length == (NSUInteger)count) {
            [self setAttributes:clipped.length ? index->_value : nil at:storeBase count:count];
            return;
        }
    }
    TerminalAttributeRuns *storage = self.storage;
    [storage replaceRange:NSMakeRange(storeBase, count) from:index.storage sourceRange:input];
    [self adoptStorage:storage];
}

- (BOOL)isEmpty {
    return !_value && !_runs;
}

- (iTermLineAttribute)uniformLineAttribute {
    if (_value) { return _value.lineAttribute; }
    __block iTermLineAttribute result = iTermLineAttributeSingleWidth;
    __block BOOL first = YES;
    [self enumerateValuesInRange:NSMakeRange(0, NSIntegerMax)
                           block:^(NSRange range, iTermExternalAttribute *attr) {
        if (first) {
            result = attr.lineAttribute;
            first = NO;
        } else if (attr.lineAttribute != result) {
            result = iTermLineAttributeSingleWidth;
        }
    }];
    return result;
}

- (void)mutateAttributesFrom:(int)start
                          to:(int)end
                       block:(iTermExternalAttribute * _Nullable(^)(iTermExternalAttribute * _Nullable))block {
    if (start < 0 || end < start) { return; }
    for (NSInteger x = start; x <= end; x++) {
        self[x] = block(self[x]);
    }
}

- (id)objectForKeyedSubscript:(id)key {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}

- (iTermExternalAttribute *)objectAtIndexedSubscript:(NSInteger)idx {
    if (_value) { return NSLocationInRange(idx, _run) ? _value : nil; }
    return [_runs valueAtIndex:idx];
}

- (iTermExternalAttribute *)attributeAtIndex:(int)i {
    return self[i];
}

- (void)setObject:(iTermExternalAttribute * _Nullable)ea atIndexedSubscript:(NSUInteger)i {
    if (i <= INT_MAX) {
        [self setAttributes:ea at:(int)i count:1];
    }
}

- (iTermExternalAttributeIndex *)indexByDeletingFirst:(int)n {
    return [self subAttributesFromIndex:n];
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index {
    return [self subAttributesFromIndex:index maximumLength:INT_MAX];
}

- (iTermExternalAttributeIndex *)subAttributesToIndex:(int)index {
    return [self subAttributesFromIndex:0 maximumLength:index];
}

- (iTermExternalAttributeIndex *)subAttributesInRange:(NSRange)range {
    if (range.location > INT_MAX) { return [[iTermExternalAttributeIndex alloc] init]; }
    return [self subAttributesFromIndex:(int)range.location maximumLength:(int)MIN(range.length, INT_MAX)];
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index maximumLength:(int)maxLength {
    iTermExternalAttributeIndex *sub = [[iTermExternalAttributeIndex alloc] init];
    if (maxLength <= 0) { return sub; }
    if (_value && index >= 0) {
        const NSRange clipped = NSIntersectionRange(_run, NSMakeRange(index, maxLength));
        if (clipped.length) {
            sub->_run = NSMakeRange(clipped.location - index, clipped.length);
            sub->_value = _value;
        }
        return sub;
    }
    const NSInteger start = MAX(index, 0);
    const NSInteger end = (NSInteger)index + maxLength;
    if (end <= start) { return sub; }
    [self enumerateValuesInRange:NSMakeRange(start, end - start) block:^(NSRange range, iTermExternalAttribute *value) {
        [sub setAttributes:value at:(int)((NSInteger)range.location - index) count:(int)range.length];
    }];
    return sub;
}

- (id)copyWithZone:(NSZone *)zone {
    iTermExternalAttributeIndex *copy = [[iTermExternalAttributeIndex alloc] init];
    [self copyInto:copy];
    return copy;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

- (void)eraseAt:(int)x {
    [self setAttributes:nil at:x count:1];
}

- (void)eraseInRange:(VT100GridRange)range {
    [self setAttributes:nil at:range.location count:range.length];
}

- (void)deleteRange:(NSRange)range {
    if (!range.length || self.isEmpty || range.location > INT_MAX) { return; }
    range.length = MIN(range.length, (NSUInteger)INT_MAX + 1 - range.location);
    TerminalAttributeRuns *storage = self.storage;
    [storage replaceRange:range from:nil sourceRange:NSMakeRange(0, 0)];
    [self adoptStorage:storage];
}

- (void)insertFrom:(iTermExternalAttributeIndex *)eaIndex
       sourceRange:(NSRange)sourceRange
           atIndex:(int)destinationIndex {
    if (!sourceRange.length || sourceRange.length > INT_MAX ||
        sourceRange.location > INT_MAX || destinationIndex < 0) {
        return;
    }
    TerminalAttributeRuns *source = [eaIndex isKindOfClass:iTermUniformExternalAttributes.class]
        ? [[TerminalAttributeRuns alloc] initWithRange:sourceRange value:eaIndex[0]]
        : eaIndex.storage;
    TerminalAttributeRuns *storage = self.storage;
    [storage replaceRange:NSMakeRange(destinationIndex, 0) from:source sourceRange:sourceRange];
    [self adoptStorage:storage];
}

- (void)copyInto:(iTermExternalAttributeIndex *)destination {
    destination->_run = _run;
    destination->_value = _value;
    destination->_runs = [_runs copy];
}

- (void)copyFrom:(id<iTermExternalAttributeIndexReading>)source startOffset:(int)startOffset {
    iTermExternalAttributeIndex *index = [iTermExternalAttributeIndex boundedIndex:source];
    const NSInteger start = MAX(startOffset, 0);
    const NSInteger length = (NSInteger)INT_MAX + 1 + MIN(startOffset, 0) - start;
    if (length <= 0) { return; }
    [index enumerateValuesInRange:NSMakeRange(start, length) block:^(NSRange range, iTermExternalAttribute *value) {
        [self setAttributes:value at:(int)((NSInteger)range.location - startOffset) count:(int)range.length];
    }];
}

- (BOOL)isEqualToExternalAttributeIndex:(id<iTermExternalAttributeIndexReading>)other {
    if (other == self) { return YES; }
    if (!other || other.isEmpty) { return self.isEmpty; }
    const BOOL uniform = [self isKindOfClass:[iTermUniformExternalAttributes class]];
    const BOOL otherUniform = [other isKindOfClass:[iTermUniformExternalAttributes class]];
    if (uniform || otherUniform) {
        return uniform && otherUniform && [self[0] isEqualToExternalAttribute:other[0]];
    }
    iTermExternalAttributeIndex *rhs = [iTermExternalAttributeIndex boundedIndex:other];
    if (_value || rhs->_value) {
        return _value && rhs->_value && NSEqualRanges(_run, rhs->_run) &&
            [_value isEqualToExternalAttribute:rhs->_value];
    }
    return [_runs matches:rhs->_runs];
}

+ (BOOL)externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)lhs
                isEqualToIndex:(id<iTermExternalAttributeIndexReading>)rhs {
    if (lhs == nil && rhs == nil) {
        return YES;
    }
    if (lhs) {
        return [lhs isEqualToExternalAttributeIndex:rhs];
    } else {
        return [rhs isEqualToExternalAttributeIndex:lhs];
    }
}

- (void)setAttributes:(iTermExternalAttribute *)attributes at:(int)start count:(int)count {
    if (count <= 0) { return; }
    if (start < 0) { return; }
    if (!_runs) {
        const NSRange span = NSMakeRange(start, count);
        if (!_value || (span.location <= _run.location && NSMaxRange(span) >= NSMaxRange(_run))) {
            _run = attributes ? span : NSMakeRange(0, 0);
            _value = attributes;
            return;
        }
        if (NSMaxRange(span) >= _run.location && NSMaxRange(_run) >= span.location &&
            (attributes == _value || [attributes isEqualToExternalAttribute:_value])) {
            _run = NSUnionRange(_run, span);
            return;
        }
        if (!attributes) {
            const NSRange erased = NSIntersectionRange(_run, span);
            if (!erased.length) { return; }
            if (erased.location == _run.location || NSMaxRange(erased) == NSMaxRange(_run)) {
                if (erased.location == _run.location) { _run.location += erased.length; }
                _run.length -= erased.length;
                return;
            }
        }
    }
    TerminalAttributeRuns *storage = self.storage;
    [storage setValue:attributes inRange:NSMakeRange(start, count)];
    [self adoptStorage:storage];
}

+ (iTermExternalAttributeIndex *)concatenationOf:(id<iTermExternalAttributeIndexReading>)lhs
                                          length:(int)lhsLength
                                            with:(id<iTermExternalAttributeIndexReading>)rhs
                                          length:(int)rhsLength {
    iTermExternalAttributeIndex *result = [[iTermExternalAttributeIndex alloc] init];
    [lhs copyPrefixOfLength:lhsLength to:result at:0];
    [rhs copyPrefixOfLength:rhsLength to:result at:lhsLength];
    return result;
}

- (void)copyPrefixOfLength:(int)length to:(iTermExternalAttributeIndex *)destination at:(int)index {
    if (_value) {
        const NSInteger count = MIN((NSInteger)length, (NSInteger)NSMaxRange(_run)) - (NSInteger)_run.location;
        if (count > 0) {
            [destination setAttributes:_value at:index + (int)_run.location count:(int)count];
        }
        return;
    }
    if (length <= 0) { return; }
    [_runs enumerateRange:NSMakeRange(0, length) block:^(NSRange range, iTermExternalAttribute *value) {
        [destination setAttributes:value at:index + (int)range.location count:(int)range.length];
    }];
}

@end

static NSString *const iTermExternalAttributeKeyUnderlineColor = @"uc";
static NSString *const iTermExternalAttributeKeyURLCode_Deprecated = @"url";
static NSString *const iTermExternalAttributeKeyBlockIDList = @"b";
static NSString *const iTermExternalAttributeKeyControlCode = @"cc";
static NSString *const iTermExternalAttributeKeyURL = @"u";
static NSString *const iTermExternalAttributeKeyLineAttribute = @"la";
static NSString *const iTermExternalAttributeKeyDualModeForeground = @"dmf";
static NSString *const iTermExternalAttributeKeyDualModeBackground = @"dmb";

// Field-by-field comparison; avoids depending on the padding bytes inside
// VT100TerminalColorValue (BOOL hasDarkVariant followed by int redDark)
// being zero, which would be required for a memcmp to be reliable.
static BOOL iTermTerminalColorValueEquals(const VT100TerminalColorValue *a,
                                          const VT100TerminalColorValue *b) {
    return a->red == b->red &&
           a->green == b->green &&
           a->blue == b->blue &&
           a->mode == b->mode &&
           a->hasDarkVariant == b->hasDarkVariant &&
           a->redDark == b->redDark &&
           a->greenDark == b->greenDark &&
           a->blueDark == b->blueDark;
}

static BOOL iTermDualModeColorEquals(const iTermDualModeColor *a,
                                     const iTermDualModeColor *b) {
    if (a->valid != b->valid) {
        return NO;
    }
    if (!a->valid) {
        return YES;
    }
    return iTermTerminalColorValueEquals(&a->light, &b->light) &&
           iTermTerminalColorValueEquals(&a->dark, &b->dark);
}

@interface iTermExternalAttribute()
@property (atomic, readwrite) BOOL hasUnderlineColor;
@property (atomic, readwrite) VT100TerminalColorValue underlineColor;
@property (atomic, copy, readwrite) NSString *blockIDList;
@property (atomic, readwrite) iTermControlCodeAttribute controlCode;
@property (atomic, readwrite) iTermDualModeColor dualModeForeground;
@property (atomic, readwrite) iTermDualModeColor dualModeBackground;
@end

@implementation iTermExternalAttribute

static BOOL iTermControlCodeAttributeEqualsNumber(const iTermControlCodeAttribute *attr,
                                                  NSNumber *number) {
    if (!number && !attr->valid) {
        return YES;
    }
    if (number && attr->valid && number.intValue == attr->code) {
        return YES;
    }
    return NO;
}

+ (iTermExternalAttribute *)attributeHavingUnderlineColor:(BOOL)hasUnderlineColor
                                           underlineColor:(VT100TerminalColorValue)underlineColor
                                                      url:(iTermURL * _Nullable)url
                                              blockIDList:(NSString *)blockIDList
                                              controlCode:(NSNumber *)code
                                       dualModeForeground:(iTermDualModeColor)dualFg
                                       dualModeBackground:(iTermDualModeColor)dualBg {
    if (!hasUnderlineColor && !url && blockIDList == nil && !code &&
        !dualFg.valid && !dualBg.valid) {
        return nil;
    }
    static iTermExternalAttribute *last;
    if (last &&
        last.hasUnderlineColor == hasUnderlineColor &&
        iTermTerminalColorValueEquals(&last->_underlineColor, &underlineColor) &&
        [NSObject object:last.url isEqualToObject:url] &&
        [NSObject object:last.blockIDList isEqualToObject:blockIDList] &&
        iTermControlCodeAttributeEqualsNumber(&last->_controlCode, code) &&
        iTermDualModeColorEquals(&last->_dualModeForeground, &dualFg) &&
        iTermDualModeColorEquals(&last->_dualModeBackground, &dualBg)) {
        // Since this class is immutable, there's a nice optimization in reusing the last one created.
        return last;
    }
    iTermExternalAttribute *result;
    if (hasUnderlineColor) {
        result = [[self alloc] initWithUnderlineColor:underlineColor
                                                  url:url
                                          blockIDList:blockIDList
                                          controlCode:code];
    } else {
        result = [[self alloc] initWithURL:url blockIDList:blockIDList controlCode:code];
    }
    result.dualModeForeground = dualFg;
    result.dualModeBackground = dualBg;
    last = result;
    return result;
}

// Reads four ints in order red, green, blue, mode from `decoder` into `value`.
// Returns YES on success, NO on EOF. Always clears the dark variant fields
// so callers using stack-allocated scratch values don't end up with phantom
// dual-mode state when decoding a single-color blob.
static BOOL iTermDecodeColorValue(iTermTLVDecoder *decoder, VT100TerminalColorValue *value) {
    if (![decoder decodeInt:&value->red]) {
        return NO;
    }
    if (![decoder decodeInt:&value->green]) {
        return NO;
    }
    if (![decoder decodeInt:&value->blue]) {
        return NO;
    }
    int mode = 0;
    if (![decoder decodeInt:&mode]) {
        return NO;
    }
    value->mode = mode;
    value->hasDarkVariant = NO;
    value->redDark = 0;
    value->greenDark = 0;
    value->blueDark = 0;
    return YES;
}

// Reads three ints in order redDark, greenDark, blueDark and applies them to
// `value` if the trailer is present. Both light and dark share the same mode.
static BOOL iTermDecodeDarkVariantTrailer(iTermTLVDecoder *decoder, VT100TerminalColorValue *value) {
    int rd = 0, gd = 0, bd = 0;
    if (![decoder decodeInt:&rd]) {
        return NO;
    }
    if (![decoder decodeInt:&gd]) {
        return NO;
    }
    if (![decoder decodeInt:&bd]) {
        return NO;
    }
    value->hasDarkVariant = YES;
    value->redDark = rd;
    value->greenDark = gd;
    value->blueDark = bd;
    return YES;
}

+ (instancetype)fromData:(NSData *)data {
    iTermTLVDecoder *decoder = [[iTermTLVDecoder alloc] initWithData:data];

    // v1
    BOOL hasUnderlineColor;
    if (![decoder decodeBool:&hasUnderlineColor]) {
        return nil;
    }
    VT100TerminalColorValue underlineColor = { 0 };
    if (hasUnderlineColor) {
        if (!iTermDecodeColorValue(decoder, &underlineColor)) {
            return nil;
        }
    }

    // v2
    unsigned int urlCode = 0;
    (void)[decoder decodeUnsignedInt:&urlCode];

    // V3
    NSData *blockData = [decoder decodeData];
    NSString *blockIDList = nil;
    if (blockData) {
        blockIDList = [[NSString alloc] initWithData:blockData encoding:NSUTF8StringEncoding];
        if (!blockIDList.length) {
            blockIDList = nil;
        }
    }

    int cc = -1;
    (void)[decoder decodeInt:&cc];

    NSData *urlData = [decoder decodeData];
    iTermURL *url = nil;
    // UINT_MAX means the archive carries links inline. It must never
    // match a legacy table lookup, even after decoding a linked record.
    if (urlData.length || (urlCode && urlCode != UINT_MAX)) {
        url = [iTermURL urlWithData:urlData code:urlCode];
    }

    iTermLineAttribute lineAttr = 0;
    (void)[decoder decodeInt:&lineAttr];

    // V4 (optional, append-at-end for forward compat). Old data that lacks
    // these trailing bytes simply yields no dual-mode color.
    iTermDualModeColor dualFg = { 0 };
    iTermDualModeColor dualBg = { 0 };
    BOOL hasDualFg = NO;
    if ([decoder decodeBool:&hasDualFg] && hasDualFg) {
        if (!iTermDecodeColorValue(decoder, &dualFg.light)) {
            return nil;
        }
        if (!iTermDecodeColorValue(decoder, &dualFg.dark)) {
            return nil;
        }
        dualFg.valid = YES;
    }
    BOOL hasDualBg = NO;
    if ([decoder decodeBool:&hasDualBg] && hasDualBg) {
        if (!iTermDecodeColorValue(decoder, &dualBg.light)) {
            return nil;
        }
        if (!iTermDecodeColorValue(decoder, &dualBg.dark)) {
            return nil;
        }
        dualBg.valid = YES;
    }

    // V5 (optional, append-at-end): dark variant of underline color. Only
    // present when an EA already crossed into the v4+ section, so old data
    // (no v4) won't even attempt to read this.
    BOOL hasDualUnderline = NO;
    if ([decoder decodeBool:&hasDualUnderline] && hasDualUnderline) {
        if (hasUnderlineColor) {
            if (!iTermDecodeDarkVariantTrailer(decoder, &underlineColor)) {
                return nil;
            }
        } else {
            // Pathological: dark variant flagged without a base underline color.
            // Drain the three ints to keep the decoder stream aligned, then
            // ignore them.
            VT100TerminalColorValue scratch = { 0 };
            if (!iTermDecodeDarkVariantTrailer(decoder, &scratch)) {
                return nil;
            }
        }
    }

    if (!hasUnderlineColor && !blockIDList && !url && lineAttr == 0 &&
        !dualFg.valid && !dualBg.valid) {
        return nil;
    }

    NSNumber *codeBox = cc >= 0 && cc < 256 ? @(cc) : nil;
    iTermExternalAttribute *result;
    if (hasUnderlineColor) {
        result = [[self alloc] initWithUnderlineColor:underlineColor
                                                  url:url
                                          blockIDList:blockIDList
                                          controlCode:codeBox];
    } else {
        result = [[self alloc] initWithURL:url
                               blockIDList:blockIDList
                               controlCode:codeBox];
    }
    result->_lineAttribute = lineAttr;
    result->_dualModeForeground = dualFg;
    result->_dualModeBackground = dualBg;
    return result;
}

+ (BOOL)externalAttribute:(iTermExternalAttribute *)lhs isEqualToExternalAttribute:(iTermExternalAttribute *)rhs {
    if (lhs == rhs) {
        return YES;
    }
    if (lhs && rhs) {
        return [lhs isEqualToExternalAttribute:rhs];
    }
    if (lhs && lhs.isDefault) {
        return YES;
    }
    return rhs.isDefault;
}

- (instancetype)init {
    return [super init];
}

- (instancetype)initWithUnderlineColor:(VT100TerminalColorValue)color
                                   url:(iTermURL * _Nullable)url
                           blockIDList:(NSString *)blockIDList
                           controlCode:(NSNumber *)code {
    self = [self init];
    if (self) {
        self.hasUnderlineColor = YES;
        self.underlineColor = color;
        _url = url;
        self.blockIDList = blockIDList;
        if (code) {
            self.controlCode = (iTermControlCodeAttribute){ .valid = YES, .code = code.intValue };
        } else {
            self.controlCode = (iTermControlCodeAttribute){ .valid = NO };
        }
    }
    return self;
}

- (instancetype)initWithURL:(iTermURL *)url
                blockIDList:(NSString *)blockIDList
                    controlCode:(nonnull NSNumber *)code {
    self = [self init];
    if (self) {
        _url = url;
        self.blockIDList = blockIDList;
        if (code) {
            self.controlCode = (iTermControlCodeAttribute){ .valid = YES, .code = code.intValue };
        } else {
            self.controlCode = (iTermControlCodeAttribute){ .valid = NO };
        }
    }
    return self;
}

- (NSNumber *)controlCodeNumber {
    if (_controlCode.valid) {
        return @(_controlCode.code);
    }
    return nil;
}

// This is intended for users, so don't make it too wonky.
- (NSString *)humanReadableDescription {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (_hasUnderlineColor) {
        [parts addObject:[NSString stringWithFormat:@"underline=%@",
                          VT100TerminalColorValueDescription(_underlineColor, YES)]];
    }
    if (_url) {
        [parts addObject:@"URL"];
    }
    if (_blockIDList) {
        [parts addObject:@"block"];
    }
    if (_dualModeForeground.valid) {
        [parts addObject:@"dualFg"];
    }
    if (_dualModeBackground.valid) {
        [parts addObject:@"dualBg"];
    }
    if (parts.count == 0) {
        return @"none";
    }
    if (_controlCode.valid) {
        [parts addObject:@"Control Code"];
    }
    return [parts componentsJoinedByString:@","];
}

- (NSString *)description {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (_hasUnderlineColor) {
        [parts addObject:[NSString stringWithFormat:@"ulc=%@",
                          VT100TerminalColorValueDescription(_underlineColor, YES)]];
    }
    if (_url) {
        [parts addObject:[NSString stringWithFormat:@"url=%@", _url]];
    }
    if (_blockIDList) {
        [parts addObject:[NSString stringWithFormat:@"block=%@", _blockIDList]];
    }
    if (_controlCode.valid) {
        [parts addObject:[NSString stringWithFormat:@"cc=%d", _controlCode.code]];
    }
    if (_dualModeForeground.valid) {
        [parts addObject:[NSString stringWithFormat:@"dualFg=light(%@),dark(%@)",
                          VT100TerminalColorValueDescription(_dualModeForeground.light, YES),
                          VT100TerminalColorValueDescription(_dualModeForeground.dark, YES)]];
    }
    if (_dualModeBackground.valid) {
        [parts addObject:[NSString stringWithFormat:@"dualBg=light(%@),dark(%@)",
                          VT100TerminalColorValueDescription(_dualModeBackground.light, NO),
                          VT100TerminalColorValueDescription(_dualModeBackground.dark, NO)]];
    }
    if (parts.count == 0) {
        return @"none";
    }
    return [parts componentsJoinedByString:@","];
}

- (NSData *)data {
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    [encoder encodeBool:_hasUnderlineColor];
    if (_hasUnderlineColor) {
        [encoder encodeInt:_underlineColor.red];
        [encoder encodeInt:_underlineColor.green];
        [encoder encodeInt:_underlineColor.blue];
        [encoder encodeInt:_underlineColor.mode];
    }
    [encoder encodeUnsignedInt:-1];  // urlCode, which is now deprecated and replaced with the URL itself.
    [encoder encodeData:[_blockIDList dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]];
    if (_controlCode.valid) {
        [encoder encodeInt:_controlCode.code];
    } else {
        [encoder encodeInt:-1];
    }
    const BOOL hasDualUnderline = _hasUnderlineColor && _underlineColor.hasDarkVariant;
    const BOOL hasTrailingFields = _url ||
                                   _lineAttribute != iTermLineAttributeSingleWidth ||
                                   _dualModeForeground.valid ||
                                   _dualModeBackground.valid ||
                                   hasDualUnderline;
    if (!hasTrailingFields) {
        return encoder.data;
    }
    [encoder encodeData:_url.data ?: [NSData data]];
    const BOOL hasFurtherTrailing = _lineAttribute != iTermLineAttributeSingleWidth ||
                                    _dualModeForeground.valid ||
                                    _dualModeBackground.valid ||
                                    hasDualUnderline;
    if (!hasFurtherTrailing) {
        return encoder.data;
    }
    [encoder encodeInt:_lineAttribute];
    if (!_dualModeForeground.valid && !_dualModeBackground.valid && !hasDualUnderline) {
        return encoder.data;
    }
    [encoder encodeBool:_dualModeForeground.valid];
    if (_dualModeForeground.valid) {
        [encoder encodeInt:_dualModeForeground.light.red];
        [encoder encodeInt:_dualModeForeground.light.green];
        [encoder encodeInt:_dualModeForeground.light.blue];
        [encoder encodeInt:_dualModeForeground.light.mode];
        [encoder encodeInt:_dualModeForeground.dark.red];
        [encoder encodeInt:_dualModeForeground.dark.green];
        [encoder encodeInt:_dualModeForeground.dark.blue];
        [encoder encodeInt:_dualModeForeground.dark.mode];
    }
    [encoder encodeBool:_dualModeBackground.valid];
    if (_dualModeBackground.valid) {
        [encoder encodeInt:_dualModeBackground.light.red];
        [encoder encodeInt:_dualModeBackground.light.green];
        [encoder encodeInt:_dualModeBackground.light.blue];
        [encoder encodeInt:_dualModeBackground.light.mode];
        [encoder encodeInt:_dualModeBackground.dark.red];
        [encoder encodeInt:_dualModeBackground.dark.green];
        [encoder encodeInt:_dualModeBackground.dark.blue];
        [encoder encodeInt:_dualModeBackground.dark.mode];
    }
    if (!hasDualUnderline) {
        return encoder.data;
    }
    // V5: dual-mode underline dark variant. Three ints; light variant and
    // mode are already in the v1 underline block.
    [encoder encodeBool:YES];
    [encoder encodeInt:_underlineColor.redDark];
    [encoder encodeInt:_underlineColor.greenDark];
    [encoder encodeInt:_underlineColor.blueDark];
    return encoder.data;
}

// Decodes a stored array shape @[mode, R, G, B] (legacy single-color) or
// @[mode, R, G, B, RDark, GDark, BDark] (dual-mode) into `out`. Length-
// discriminated for forward compatibility — old data ships only 4 elements
// and decodes with hasDarkVariant=NO.
// Returns YES if values were valid, NO otherwise (in which case `out` is unchanged).
// Always writes the dark variant fields (clearing them on the legacy path)
// so callers using stack scratch values don't get phantom dual-mode state.
static BOOL iTermDecodeColorValueArray(NSArray<NSNumber *> *values,
                                       VT100TerminalColorValue *out) {
    if (!values || values.count < 4) {
        return NO;
    }
    out->mode = [values[0] intValue];
    out->red = [values[1] intValue];
    out->green = [values[2] intValue];
    out->blue = [values[3] intValue];
    if (values.count >= 7) {
        out->hasDarkVariant = YES;
        out->redDark = [values[4] intValue];
        out->greenDark = [values[5] intValue];
        out->blueDark = [values[6] intValue];
    } else {
        out->hasDarkVariant = NO;
        out->redDark = 0;
        out->greenDark = 0;
        out->blueDark = 0;
    }
    return YES;
}

// Decodes a stored array shape @[lightMode, lightR, lightG, lightB,
// darkMode, darkR, darkG, darkB] into `out`.
static BOOL iTermDecodeDualModeColorArray(NSArray<NSNumber *> *values,
                                          iTermDualModeColor *out) {
    if (!values || values.count < 8) {
        return NO;
    }
    out->light.mode = [values[0] intValue];
    out->light.red = [values[1] intValue];
    out->light.green = [values[2] intValue];
    out->light.blue = [values[3] intValue];
    out->dark.mode = [values[4] intValue];
    out->dark.red = [values[5] intValue];
    out->dark.green = [values[6] intValue];
    out->dark.blue = [values[7] intValue];
    out->valid = YES;
    return YES;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    self = [super init];
    if (self) {
        self.blockIDList = [NSString castFrom:dict[iTermExternalAttributeKeyBlockIDList]];
        id obj = dict[iTermExternalAttributeKeyUnderlineColor];
        if (obj != nil && ![obj isKindOfClass:[NSNull class]]) {
            NSArray<NSNumber *> *values = [NSArray castFrom:obj];
            if (!iTermDecodeColorValueArray(values, &_underlineColor)) {
                return nil;
            }
            _hasUnderlineColor = YES;
        }
        const int urlCode = [dict[iTermExternalAttributeKeyURLCode_Deprecated] unsignedIntValue];
        if (urlCode) {
            _url = [iTermURL urlWithData:nil code:urlCode];
        } else {
            _url = [iTermURL urlWithData:dict[iTermExternalAttributeKeyURL] code:0];
        }
        NSNumber *cc = [NSNumber castFrom:dict[iTermExternalAttributeKeyControlCode]];
        if (cc && cc.intValue >= 0 && cc.intValue < 256) {
            _controlCode = (iTermControlCodeAttribute){ .valid = YES, .code = cc.intValue };
        } else {
            _controlCode = (iTermControlCodeAttribute){ .valid = NO };
        }
        NSNumber *la = [NSNumber castFrom:dict[iTermExternalAttributeKeyLineAttribute]];
        if (la) {
            _lineAttribute = (iTermLineAttribute)la.intValue;
        }
        id dualFgObj = dict[iTermExternalAttributeKeyDualModeForeground];
        if (dualFgObj != nil && ![dualFgObj isKindOfClass:[NSNull class]]) {
            NSArray<NSNumber *> *values = [NSArray castFrom:dualFgObj];
            iTermDualModeColor dualFg = { 0 };
            if (iTermDecodeDualModeColorArray(values, &dualFg)) {
                _dualModeForeground = dualFg;
            }
        }
        id dualBgObj = dict[iTermExternalAttributeKeyDualModeBackground];
        if (dualBgObj != nil && ![dualBgObj isKindOfClass:[NSNull class]]) {
            NSArray<NSNumber *> *values = [NSArray castFrom:dualBgObj];
            iTermDualModeColor dualBg = { 0 };
            if (iTermDecodeDualModeColorArray(values, &dualBg)) {
                _dualModeBackground = dualBg;
            }
        }
        if (!_hasUnderlineColor && !_url && !self.blockIDList && !_controlCode.valid &&
            _lineAttribute == iTermLineAttributeSingleWidth &&
            !_dualModeForeground.valid && !_dualModeBackground.valid) {
            return nil;
        }
    }
    return self;
}

static NSArray<NSNumber *> *iTermDualModeColorAsArray(const iTermDualModeColor *c) {
    return @[ @(c->light.mode), @(c->light.red), @(c->light.green), @(c->light.blue),
              @(c->dark.mode), @(c->dark.red), @(c->dark.green), @(c->dark.blue) ];
}

// Encode the underline color as a length-discriminated array. The 4-element
// shape matches what pre-dual-underline iTerm2 wrote, so saved scrollback
// without a dark variant is byte-identical to the old form.
static NSArray<NSNumber *> *iTermUnderlineColorAsArray(const VT100TerminalColorValue *uc) {
    if (uc->hasDarkVariant) {
        return @[ @(uc->mode), @(uc->red), @(uc->green), @(uc->blue),
                  @(uc->redDark), @(uc->greenDark), @(uc->blueDark) ];
    }
    return @[ @(uc->mode), @(uc->red), @(uc->green), @(uc->blue) ];
}

- (NSDictionary *)dictionaryValue {
    return [@{
        iTermExternalAttributeKeyURL: _url.data ?: [NSNull null],
        iTermExternalAttributeKeyBlockIDList: self.blockIDList ?: [NSNull null],
        iTermExternalAttributeKeyUnderlineColor: _hasUnderlineColor ? iTermUnderlineColorAsArray(&_underlineColor) : [NSNull null] ,
        iTermExternalAttributeKeyControlCode: _controlCode.valid ? @(_controlCode.code) : [NSNull null],
        iTermExternalAttributeKeyLineAttribute: _lineAttribute != iTermLineAttributeSingleWidth ? @(_lineAttribute) : [NSNull null],
        iTermExternalAttributeKeyDualModeForeground: _dualModeForeground.valid ? iTermDualModeColorAsArray(&_dualModeForeground) : [NSNull null],
        iTermExternalAttributeKeyDualModeBackground: _dualModeBackground.valid ? iTermDualModeColorAsArray(&_dualModeBackground) : [NSNull null]
    } dictionaryByRemovingNullValues];
}

- (id)copyWithZone:(NSZone *)zone {
    return self;
}

- (BOOL)isEqualToExternalAttribute:(iTermExternalAttribute *)rhs {
    if (![NSObject object:_url isEqualToObject:rhs.url]) {
        return NO;
    }
    if (_lineAttribute != rhs.lineAttribute) {
        return NO;
    }
    if (_hasUnderlineColor != rhs.hasUnderlineColor) {
        return NO;
    }
    if (_hasUnderlineColor && !iTermTerminalColorValueEquals(&_underlineColor, &rhs->_underlineColor)) {
        return NO;
    }
    if (_controlCode.valid != rhs.controlCode.valid) {
        return NO;
    }
    if (_controlCode.valid && _controlCode.code != rhs.controlCode.code) {
        return NO;
    }
    if (![NSObject object:_blockIDList isEqualToObject:rhs.blockIDList]) {
        return NO;
    }
    if (!iTermDualModeColorEquals(&_dualModeForeground, &rhs->_dualModeForeground)) {
        return NO;
    }
    if (!iTermDualModeColorEquals(&_dualModeBackground, &rhs->_dualModeBackground)) {
        return NO;
    }
    return YES;
}

- (BOOL)isDefault {
    return !self.hasUnderlineColor && self.blockIDList == nil && self.controlCodeNumber == nil && self.url == nil && _lineAttribute == iTermLineAttributeSingleWidth && !_dualModeForeground.valid && !_dualModeBackground.valid;
}

+ (iTermExternalAttribute *)attributeWithLineAttribute:(iTermLineAttribute)attr {
    if (attr == iTermLineAttributeSingleWidth) {
        return nil;
    }
    iTermExternalAttribute *result = [[self alloc] init];
    result->_lineAttribute = attr;
    return result;
}

- (iTermExternalAttribute *)copyWithLineAttribute:(iTermLineAttribute)attr {
    // NSCopying returns self for this immutable value. A line-width change
    // must not mutate other cells or snapshots sharing the same attribute.
    if (attr == _lineAttribute) { return self.isDefault ? nil : self; }
    iTermExternalAttribute *result = [[iTermExternalAttribute alloc] init];
    result->_hasUnderlineColor = _hasUnderlineColor;
    result->_underlineColor = _underlineColor;
    result->_url = _url;
    result->_blockIDList = _blockIDList;
    result->_controlCode = _controlCode;
    result->_dualModeForeground = _dualModeForeground;
    result->_dualModeBackground = _dualModeBackground;
    result->_lineAttribute = attr;
    if (result.isDefault) {
        return nil;
    }
    return result;
}

- (BOOL)isEqual:(id)object {
    if (self == object) {
        return YES;
    }
    iTermExternalAttribute *other = [iTermExternalAttribute castFrom:object];
    if (!other) {
        return NO;
    }
    return [self isEqualToExternalAttribute:other];
}

@end

@implementation iTermUniformExternalAttributes  {
    iTermExternalAttribute *_attr;
}

+ (instancetype)withAttribute:(iTermExternalAttribute *)attr {
    return [[self alloc] initWithAttribute:attr];
}

- (instancetype)initWithAttribute:(iTermExternalAttribute *)attr {
    if (!attr) {
        return nil;
    }
    self = [super init];
    if (self) {
        _attr = attr;
    }
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
    NSDictionary *value = dictionary[@"all"];
    if (!value) {
        return nil;
    }
    self = [super init];
    if (self) {
        _attr = [[iTermExternalAttribute alloc] initWithDictionary:value];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p %@>", NSStringFromClass([self class]), self, _attr];
}

- (NSString *)shortDescriptionWithLength:(int)length {
    return [self description];
}

- (BOOL)isEmpty {
    return _attr == nil || _attr.isDefault;
}

- (iTermLineAttribute)uniformLineAttribute {
    return _attr ? _attr.lineAttribute : iTermLineAttributeSingleWidth;
}

- (NSDictionary *)dictionaryValue {
    return @{ @"all": _attr.dictionaryValue };
}

- (void)copyPrefixOfLength:(int)length to:(iTermExternalAttributeIndex *)destination at:(int)index {
    [destination setAttributes:_attr at:index count:length];
}

- (void)copyFrom:(id<iTermExternalAttributeIndexReading>)source
          source:(int)loadBase
     destination:(int)storeBase
           count:(int)count {
    [self doesNotRecognizeSelector:_cmd];
}

- (iTermExternalAttribute *)objectAtIndexedSubscript:(NSInteger)idx {
    return _attr;
}

- (iTermExternalAttribute *)attributeAtIndex:(int)i {
    return _attr;
}

- (iTermExternalAttributeIndex *)indexByDeletingFirst:(int)n {
    return self;
}

- (iTermExternalAttributeIndex *)subAttributesToIndex:(int)index {
    return self;
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index {
    return self;
}

- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index maximumLength:(int)maxLength {
    return self;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
    return [self copyWithZone:zone];
}

- (id)copyWithZone:(NSZone *)zone {
    return self;
}

- (void)eraseAt:(int)x {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)eraseInRange:(VT100GridRange)range {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)deleteRange:(NSRange)range {
}

- (void)setAttributes:(iTermExternalAttribute *)attributes at:(int)start count:(int)count {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)setObject:(iTermExternalAttribute * _Nullable)ea atIndexedSubscript:(NSUInteger)i {
    [self doesNotRecognizeSelector:_cmd];
}

- (void)mutateAttributesFrom:(int)start
                          to:(int)end
                       block:(iTermExternalAttribute * _Nullable (^)(iTermExternalAttribute * _Nullable))block {
    [self doesNotRecognizeSelector:_cmd];
}

- (NSData *)data {
    // The dictionary form uses "all". Its binary equivalent has one unbounded
    // range, which cannot be enumerated one column at a time.
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    if (_attr) {
        [encoder encodeRange:NSMakeRange(0, NSUIntegerMax)];
        [encoder encodeData:_attr.data];
    }
    return encoder.data;
}

@end

@interface NSMutableData(ScreenCharMigration)
- (void)migrateV2ToV3InPlace;
@end

@implementation NSMutableData(ScreenCharMigration)
- (void)migrateV2ToV3InPlace {
    screen_char_t *chars = (screen_char_t *)self.mutableBytes;
    for (NSUInteger i = 0; i < self.length / sizeof(screen_char_t); i++) {
        if (!chars[i].complexChar &&
            !chars[i].image &&
            chars[i].code >= ITERM2_LEGACY_PRIVATE_BEGIN &&
            chars[i].code <= ITERM2_LEGACY_PRIVATE_END) {
            chars[i].code = ITERM2_PRIVATE_BEGIN + (chars[i].code - ITERM2_LEGACY_PRIVATE_BEGIN);
        }
    }
}
@end

@implementation NSData(iTermExternalAttributes)

- (void)migrateV2ToV1:(NSMutableData *)modern {
    screen_char_t *chars = (screen_char_t *)modern.mutableBytes;
    for (NSUInteger i = 0; i < self.length / sizeof(screen_char_t); i++) {
        if (!chars[i].complexChar &&
            !chars[i].image &&
            chars[i].code >= ITERM2_PRIVATE_BEGIN &&
            chars[i].code <= ITERM2_PRIVATE_END) {
            chars[i].code = ITERM2_LEGACY_PRIVATE_BEGIN + (chars[i].code - ITERM2_PRIVATE_BEGIN);
        }
    }
}

- (NSData *)migrateV1ToV3:(iTermExternalAttributeIndex **)indexOut {
    const legacy_screen_char_t *source = (legacy_screen_char_t *)self.bytes;
    const NSUInteger length = self.length;
    assert(length < NSUIntegerMax);
    assert(length % sizeof(screen_char_t) == 0);
    assert(sizeof(legacy_screen_char_t) == sizeof(screen_char_t));
    const NSUInteger count = length / sizeof(legacy_screen_char_t);
    NSUInteger firstURLIndex = 0;
    for (firstURLIndex = 0; firstURLIndex < count; firstURLIndex++) {
        if (source[firstURLIndex].urlCode) {
            break;
        }
    }
    if (firstURLIndex == count) {
        // Fast path - no URLs present.
        if (indexOut) {
            *indexOut = nil;
        }
        return self;
    }
    
    // Slow path - convert URLs to external attributes.
    NSMutableData *modern = [NSMutableData dataWithLength:length];
    legacy_screen_char_t *dest = (legacy_screen_char_t *)modern.mutableBytes;
    memmove(dest, self.bytes, length);
    iTermExternalAttributeIndex *eaIndex = nil;
    for (NSUInteger i = firstURLIndex; i < count; i++) {
        if (dest[i].urlCode) {
            if (!eaIndex) {
                eaIndex = [[iTermExternalAttributeIndex alloc] init];
            }

            iTermURL *url = [iTermURL urlWithData:nil code:dest[i].urlCode];
            iTermExternalAttribute *ea = [iTermExternalAttribute attributeHavingUnderlineColor:NO
                                                                                underlineColor:(VT100TerminalColorValue){}
                                                                                           url:url
                                                                                   blockIDList:nil
                                                                                   controlCode:nil
                                                                            dualModeForeground:(iTermDualModeColor){ 0 }
                                                                            dualModeBackground:(iTermDualModeColor){ 0 }];
            eaIndex[i] = ea;
            // This is a little hinky. dest goes from being a pointer to legacy_screen_char_t to screen_char_t at this point.
            // There's a rule that you can safely initialize a screen_char_t with 0s, so regardless of what future changes
            // screen_char_t undergoes, it will always migrate to 0s in the fields formerly occupied by urlCode.
            dest[i].urlCode = 0;
        }
    }
    [modern migrateV2ToV3InPlace];
    if (indexOut) {
        *indexOut = eaIndex;
    }
    return modern;
}

- (NSMutableData *)migrateV2ToV3 {
    NSMutableData *temp = [self mutableCopy];
    [temp migrateV2ToV3InPlace];
    return temp;
}

- (NSData *)legacyScreenCharArrayWithExternalAttributes:(iTermExternalAttributeIndex * _Nullable)eaIndex {
    const NSUInteger length = self.length;
    assert(length < NSUIntegerMax);
    assert(length % sizeof(screen_char_t) == 0);
    assert(sizeof(legacy_screen_char_t) == sizeof(screen_char_t));

    NSMutableData *legacyData = [self mutableCopy];
    [self migrateV2ToV1:legacyData];
    // The deprecation of URL codes means that they won't survive downgrading.

    return legacyData;
}

@end

@implementation iTermURL

+ (instancetype _Nullable)urlWithData:(NSData * _Nullable)data code:(int)code {
    return [[self alloc] initWithData:data code:code];
}

- (instancetype)initWithData:(NSData *)data code:(int)code {
    if (!data.length && code == 0) {
        return nil;
    }

    static NSData *lastData;
    static int lastCode;
    static iTermURL *lastURL;

    self = [super init];
    if (self) {
        if (data) {
            if (lastURL != nil && [NSObject object:data isEqualToObject:lastData]) {
                return lastURL;
            }
            iTermTLVDecoder *decoder = [[iTermTLVDecoder alloc] initWithData:data];
            NSData *urlData = [decoder decodeData];
            if (!urlData) {
                return nil;
            }
            NSString *urlString = [[NSString alloc] initWithData:urlData encoding:NSUTF8StringEncoding];
            if (!urlString) {
                return nil;
            }
            _url = [NSURL URLWithString:urlString];
            if (!_url) {
                return nil;
            }

            NSData *idData = [decoder decodeData];
            if (idData.length > 0) {
                _identifier = [[NSString alloc] initWithData:idData encoding:NSUTF8StringEncoding];
            }

            NSData *targetData = [decoder decodeData];
            if (targetData.length > 0) {
                _target = [[NSString alloc] initWithData:targetData encoding:NSUTF8StringEncoding];
            }
        } else {
            if (code == lastCode && lastURL != nil) {
                return lastURL;
            }
            _url = [[iTermURLStore sharedInstance] urlForCode:code];
            if (!_url) {
                return nil;
            }
            _identifier = [[iTermURLStore sharedInstance] paramWithKey:@"id" forCode:code];
            _target = [[iTermURLStore sharedInstance] paramWithKey:@"target" forCode:code];
        }
    }

    lastData = [data copy];
    lastCode = code;
    lastURL = self;
    
    return self;
}

+ (instancetype)urlWithURL:(NSURL *)url
                identifier:(NSString * _Nullable)identifier
                    target:(NSString * _Nullable)target {
    return [[iTermURL alloc] initWithURL:url identifier:identifier target:target];
}

- (instancetype)initWithURL:(NSURL *)url
                 identifier:(NSString *)identifier
                     target:(NSString * _Nullable)target {
    static iTermURL *lastObject;

    if (lastObject != nil &&
        [lastObject.url isEqual:url] &&
        [NSObject object:identifier isEqualToObject:lastObject.identifier] &&
        [NSObject object:target isEqualToObject:lastObject.target]) {
        return lastObject;
    }

    self = [super init];
    if (self) {
        _url = url;
        _identifier = [identifier copy];
        _target = [target copy];
    }

    lastObject = self;

    return self;
}

- (NSData *)data {
    iTermTLVEncoder *encoder = [[iTermTLVEncoder alloc] init];
    [encoder encodeData:[_url.absoluteString dataUsingEncoding:NSUTF8StringEncoding]];
    [encoder encodeData:[_identifier dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]];
    [encoder encodeData:[_target dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data]];
    return [encoder data];
}

@end
