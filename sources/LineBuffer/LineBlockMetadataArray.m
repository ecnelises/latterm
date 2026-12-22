//
//  LineBlockMetadataArray.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/19/24.
//

#import "LineBlockMetadataArray.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermMalloc.h"
#import "DebugLogging.h"

// ARC owns the two cache references. The C metadata separately retains
// its external attributes and must release them before the slot is reused.
static inline void ClearRow(LineBlockMetadata *row) {
    iTermMetadataRelease(row->lineMetadata);
    *row = (LineBlockMetadata){ 0 };
}

static inline void InvalidateLayout(LineBlockMetadata *row) {
    row->number_of_wrapped_lines = 0;
    row->width_for_number_of_wrapped_lines = 0;
    row->doubleWidthCharacters = nil;
    row->bidi_display_info = nil;
}

@interface LineBlockMetadataStorage () {
@public
    LineBlockMetadata *_array;
    int _numEntries;
    int _first;
    int _capacity;
    // A provider may survive a storage split or capacity change, but
    // must never resolve a row reused after a structural edit.
    int64_t _structuralGeneration;
}
- (instancetype)initWithCapacity:(int)capacity;
@end

@implementation LineBlockMetadataStorage

- (instancetype)initWithCapacity:(int)capacity {
    self = [super init];
    if (self) {
        ITAssertWithMessage(capacity >= 0, @"Negative row capacity %d", capacity);
        _array = (LineBlockMetadata *)iTermCalloc(sizeof(LineBlockMetadata), capacity);
        _capacity = capacity;
    }
    return self;
}

- (instancetype)duplicate {
    LineBlockMetadataStorage *copy = [[LineBlockMetadataStorage alloc] initWithCapacity:_capacity];
    copy->_numEntries = _numEntries;
    copy->_first = _first;
    copy->_structuralGeneration = _structuralGeneration;
    for (int i = _first; i < _numEntries; i++) {
        const LineBlockMetadata *source = &_array[i];
        LineBlockMetadata *row = &copy->_array[i];
        row->lineMetadata = iTermMetadataCopy(source->lineMetadata);
        row->continuation = source->continuation;
        row->bidi_display_info = source->bidi_display_info;
    }
    return copy;
}

- (void)dealloc {
    for (int i = _first; i < _numEntries; i++) {
        ClearRow(&_array[i]);
    }
    free(_array);
}

@end

@implementation LineBlockMetadataArray {
    LineBlockMetadataStorage *_rows;
    // Only allocated by cowCopy. Exclusive appends need no locking.
    ScrollbackRowSnapshot *_snapshot;
}

- (instancetype)initWithCapacity:(int)capacity {
    return [self initWithRows:[[LineBlockMetadataStorage alloc] initWithCapacity:capacity]];
}

- (instancetype)initWithRows:(LineBlockMetadataStorage *)rows {
    self = [super init];
    if (self) {
        _rows = rows;
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p rows=%p first=%d>", self.class, self, _rows, _rows->_first];
}

- (int)capacity {
    return _rows->_capacity;
}

- (int)numEntries {
    return _rows->_numEntries;
}

- (int)first {
    return _rows->_first;
}

- (void)initializeEntries:(int)count usingBlock:(void (^NS_NOESCAPE)(LineBlockMetadata *))block {
    ITAssertWithMessage(_rows->_numEntries == 0 && _rows->_structuralGeneration == 0 &&
                        count >= 0 && count <= _rows->_capacity,
                        @"Cannot initialize %d rows in %@", count, self);
    if (!count) { return; }
    [self willMutate];
    _rows->_numEntries = count;
    _rows->_structuralGeneration += 1;
    block(_rows->_array);
}

- (void)setFirstIndex:(int)i {
    ITAssertWithMessage(i >= _rows->_first && i <= _rows->_numEntries, @"Invalid first row %d", i);
    [self removeFirst:i - _rows->_first];
}

- (LineBlockMetadataArray *)cowCopy {
    if (!_snapshot) {
        _snapshot = [[ScrollbackRowSnapshot alloc] initWithRows:_rows];
    }
    LineBlockMetadataArray *copy = [[LineBlockMetadataArray alloc] initWithRows:_rows];
    copy->_snapshot = [_snapshot fork];
    return copy;
}

- (void)willMutate {
    if (!_snapshot) { return; }
    _rows = [_snapshot rowsForWriting];
    _snapshot = nil;
}

- (const LineBlockMetadata *)metadataAtIndex:(int)i {
    ITAssertWithMessage(i >= 0 && i < _rows->_numEntries, @"i=%@ < 0 || i < numEntries=%@", @(i), @(_rows->_numEntries));
    return &_rows->_array[i];
}

- (iTermImmutableMetadata)immutableLineMetadataAtIndex:(int)i {
    iTermMetadataRetainAutorelease(_rows->_array[i].lineMetadata);
    return iTermMetadataMakeImmutable(_rows->_array[i].lineMetadata);
}

- (screen_char_t)lastContinuation {
    ITAssertWithMessage(_rows->_numEntries > 0, @"numEntries=%@ <= 0", @(_rows->_numEntries));
    return _rows->_array[_rows->_numEntries - 1].continuation;
}

- (id<iTermExternalAttributeIndexReading>)lastExternalAttributeIndex {
    if (_rows->_numEntries == 0) {
        return nil;
    }
    return iTermMetadataGetExternalAttributesIndex(_rows->_array[_rows->_numEntries - 1].lineMetadata);
}

- (NSArray *)encodedArray {
    NSMutableArray *metadataArray = [NSMutableArray arrayWithCapacity:_rows->_numEntries];
    for (int i = 0; i < _rows->_numEntries; i++) {
        // The array is defined as base objects followed by any number of metadata objects (none of
        // which may be arrays). Optionally, it may be followed by an empty array followed by a
        // dictionary containing bidi display info. The empty array is used as a delimiter for the
        // end of metadata objets.
        NSArray *baseObjects = @[ @(_rows->_array[i].continuation.code),
                                  @(_rows->_array[i].continuation.backgroundColor),
                                  @(_rows->_array[i].continuation.bgGreen),
                                  @(_rows->_array[i].continuation.bgBlue),
                                  @(_rows->_array[i].continuation.backgroundColorMode) ];
        NSArray *metadataObjects = iTermMetadataEncodeToArray(_rows->_array[i].lineMetadata);

        NSMutableArray *combined = [baseObjects mutableCopy];
        [combined addObjectsFromArray:metadataObjects];
        if (_rows->_array[i].bidi_display_info != nil) {
            [combined addObject:@[]];
            [combined addObject:_rows->_array[i].bidi_display_info.dictionaryValue];
        }
        [metadataArray addObject:combined];
    }
    return metadataArray;
}

#pragma mark - Mutation

- (void)append:(iTermImmutableMetadata)lineMetadata continuation:(screen_char_t)continuation {
    ITAssertWithMessage(_rows->_numEntries < _rows->_capacity, @"Row capacity exceeded");
    [self willMutate];
    LineBlockMetadata *row = &_rows->_array[_rows->_numEntries++];
    row->lineMetadata = iTermImmutableMetadataMutableCopy(lineMetadata);
    row->continuation = continuation;
    _rows->_structuralGeneration++;
}

- (void)appendToLastLine:(const iTermImmutableMetadata *)metadataToAppend
          originalLength:(int)originalLength
        additionalLength:(int)additionalLength
            continuation:(screen_char_t)continuation {
    ITAssertWithMessage(_rows->_numEntries > _rows->_first, @"No live row to extend");
    [self willMutate];
    LineBlockMetadata *row = &_rows->_array[_rows->_numEntries - 1];
    iTermMetadataAppend(&row->lineMetadata, originalLength, metadataToAppend, additionalLength);
    row->continuation = continuation;
    InvalidateLayout(row);
}

- (void)increaseCapacityTo:(int)newCapacity {
    if (newCapacity <= _rows->_capacity) {
        return;
    }
    [self willMutate];
    const int formerCapacity = _rows->_capacity;
    _rows->_capacity = newCapacity;
    _rows->_array = (LineBlockMetadata *)iTermZeroingRealloc((void *)_rows->_array,
                                                         formerCapacity,
                                                      _rows->_capacity,
                                                         sizeof(LineBlockMetadata));
}

- (iTermLineBlockMetadataProvider)metadataProviderAtIndex:(int)i {
    return (iTermLineBlockMetadataProvider){
        ._array = self,
        ._index = i,
        ._generation = _rows->_structuralGeneration
    };
}

- (LineBlockMetadata *)providerEntryAtIndex:(int)index generation:(int64_t)generation {
    ITAssertWithMessage(generation == _rows->_structuralGeneration,
                        @"Metadata provider outlived a structural mutation: generation=%@ current=%@ index=%@",
                        @(generation), @(_rows->_structuralGeneration), @(index));
    ITAssertWithMessage(index >= _rows->_first && index < _rows->_numEntries,
                        @"Metadata provider index %@ out of bounds (numEntries=%@)",
                        @(index), @(_rows->_numEntries));
    return &_rows->_array[index];
}

- (void)removeLast {
    ITAssertWithMessage(_rows->_numEntries > _rows->_first, @"No live row to remove");
    [self willMutate];
    _rows->_numEntries--;
    _rows->_structuralGeneration++;
    ClearRow(&_rows->_array[_rows->_numEntries]);
}

- (void)eraseLastLineCache {
    if (_rows->_numEntries == _rows->_first) { return; }
    [self willMutate];
    InvalidateLayout(&_rows->_array[_rows->_numEntries - 1]);
}

- (void)trimPrefixOfFirstLine:(int)count {
    if (count <= 0 || _rows->_numEntries == _rows->_first) { return; }
    [self willMutate];
    LineBlockMetadata *first = &_rows->_array[_rows->_first];
    InvalidateLayout(first);
    iTermMetadata *metadata = &first->lineMetadata;
    iTermExternalAttributeIndex *attributes = iTermMetadataGetExternalAttributesIndex(*metadata);
    if (attributes) {
        iTermMetadataSetExternalAttributes(metadata, [attributes subAttributesFromIndex:count]);
    }
}

- (void)setLastExternalAttributeIndex:(iTermExternalAttributeIndex *)eaIndex {
    [self willMutate];
    ITAssertWithMessage(_rows->_numEntries > 0, @"numEntries=%@ <= 0", @(_rows->_numEntries));
    ITAssertWithMessage(_rows->_numEntries > _rows->_first, @"numEntries=%@ <= first=%@", @(_rows->_numEntries), @(_rows->_first));

    iTermMetadataSetExternalAttributes(&_rows->_array[_rows->_numEntries - 1].lineMetadata,
                                       eaIndex);

}

- (void)setBidiInfo:(iTermBidiDisplayInfo *)bidiInfo
             atLine:(int)index
           rtlFound:(BOOL)rtlFound {
    [self willMutate];
    _rows->_array[index].lineMetadata.rtlFound = rtlFound;
    _rows->_array[index].bidi_display_info = bidiInfo;
}

- (void)removeFirst {
    [self removeFirst:1];
}

- (void)removeFirst:(int)n {
    if (n == 0) { return; }
    ITAssertWithMessage(n > 0 && n <= _rows->_numEntries - _rows->_first,
                        @"Invalid leading row count %d", n);
    [self willMutate];
    const int end = _rows->_first + n;
    for (int i = _rows->_first; i < end; i++) {
        ClearRow(&_rows->_array[i]);
    }
    _rows->_first = end;
    _rows->_structuralGeneration++;
}

- (void)reset {
    if (_snapshot) {
        // No old entry survives. Leave shared attributes with their readers
        // instead of copying every row just to release it immediately.
        const int64_t generation = _rows->_structuralGeneration;
        _rows = [[LineBlockMetadataStorage alloc] initWithCapacity:_rows->_capacity];
        _rows->_structuralGeneration = generation + 1;
        _snapshot = nil;
        return;
    }
    for (int i = _rows->_first; i < _rows->_numEntries; i++) {
        ClearRow(&_rows->_array[i]);
    }
    _rows->_numEntries = 0;
    _rows->_first = 0;
    _rows->_structuralGeneration++;
}

@end

