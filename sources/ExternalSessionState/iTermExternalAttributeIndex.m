//
//  iTermExternalAttributeIndex.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/17/21.
//

#import "iTermExternalAttributeIndex.h"
#import "iTerm2SharedARC-Swift.h"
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
    if (dictionary[@"all"]) {
        return [[iTermUniformExternalAttributes alloc] initWithDictionary:dictionary];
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

- (void)transformRunsInRange:(NSRange)range
                       block:(iTermExternalAttribute * _Nullable (^NS_NOESCAPE)(iTermExternalAttribute * _Nullable))block {
    if (!range.length || range.location > INT_MAX || range.length > INT_MAX) { return; }
    if (!_runs) {
        const NSRange overlap = NSIntersectionRange(_run, range);
        if (!overlap.length || overlap.length == range.length) {
            [self setAttributes:block(overlap.length ? _value : nil)
                             at:(int)range.location count:(int)range.length];
            return;
        }
    }
    TerminalAttributeRuns *storage = self.storage;
    [storage transformRange:range block:block];
    [self adoptStorage:storage];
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
    NSDictionary *value = [NSDictionary castFrom:dictionary[@"all"]];
    if (!value) {
        return nil;
    }
    self = [super init];
    if (self) {
        _attr = [[iTermExternalAttribute alloc] initWithDictionary:value];
        if (!_attr) { return nil; }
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

- (void)transformRunsInRange:(NSRange)range
                       block:(iTermExternalAttribute * _Nullable (^NS_NOESCAPE)(iTermExternalAttribute * _Nullable))block {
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
