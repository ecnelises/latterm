//
//  LineBlock+Private.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/7/23.
//

#import "LineBlock.h"

@class LineBlockMetadataArray;
@class ScrollbackStorage;

NS_ASSUME_NONNULL_BEGIN

// Mutation and copying of a particular block are serialized by its
// owning queue. Independent forks may be used on different queues.
@interface LineBlock() {
    int _startOffset;  // Index of the first non-dropped screen_char_t in storage.

@public
    // The raw lines, end-to-end. There is no delimiter between each line.
    ScrollbackStorage *_storage;
    BOOL _mayShareStorage;

    int _firstEntry;  // first valid cumulative_line_length

    // Borrowed from _storage for inner loops. Refresh after any split
    // or growth. The i-th value is the exclusive end of raw line i.
    int *cumulative_line_lengths;
    LineBlockMetadataArray *_metadataArray;

    // The number of elements allocated for cumulative_line_lengths.
    int cll_capacity;

    // The number of values in the cumulative_line_lengths array.
    int cll_entries;

    // If true, then the last raw line does not include a logical newline at its terminus.
    BOOL is_partial;

    // The number of wrapped lines if width==cached_numlines_width.
    int cached_numlines;

    // This is -1 if the cache is invalid; otherwise it specifies the width for which
    // cached_numlines is correct.
    int cached_numlines_width;

    NSString *_guid;

    __weak LineBlock *_progenitor;
    long long _absoluteBlockNumber;

    // In progenitor: YES if only partial-line appends occurred since last cowCopy.
    // Reset to YES on cowCopy, set to NO on any non-append mutation.
    BOOL _appendOnlySinceLastCopy;

    // Forks remember the prefix they share. A newer fork must not
    // requalify a snapshot made before a destructive edit.
    NSInteger _prefixRevision;
    BOOL _hasDiverged;

    // The value of _mutationCounter when bidi info was last brought up to date by
    // reloadBidiInfo. Since every content mutation bumps _mutationCounter and bidi
    // is a pure function of the raw content, an equal value means bidi is still
    // valid and reloadBidiInfo can return in O(1) without recomputing anything.
    // -1 (never computed) forces the first reload to run.
    int64_t _bidiValidForMutationCounter;
}

@property(nonatomic, readwrite) NSInteger generation;
@property(nonatomic, readwrite) int64_t mutationCounter;
@property(atomic, readwrite) BOOL hasBeenCopied;

- (int)bufferStartOffset;
- (void)setBufferStartOffset:(ptrdiff_t)offset;
- (LineBlock *)copyDeep:(BOOL)deep absoluteBlockNumber:(long long)absoluteBlockNumber;
- (void)ensureUniqueStorage;
- (int) _lineLength:(int)anIndex;
- (int)_lineRawOffset:(int) anIndex;


typedef struct {
    // Is this structure valid?
    BOOL found;

    // Offset of the start of the wrapped line from bufferStart.
    int prev;

    // How many empty lines to skip at prev.
    int numEmptyLines;

    // Raw line number.
    int index;

    // Length of the raw line.
    int length;
} LineBlockLocation;


- (LineBlockLocation)locationOfRawLineForWidth:(int)width
                                       lineNum:(int *)lineNum;

// Search for a multi-line pattern starting at the given entry.
// Returns a state object indicating the result:
// - nil: no match was found starting at this entry.
// - Non-nil with state.result set: a complete match was found.
// - Non-nil with state.needsContinuation: ran out of lines, continue on next block.
//
// To resume a search on a subsequent block, pass in the returned state as priorState.
// For a fresh search, pass nil for priorState.
- (LineBlockMultiLineSearchState * _Nullable)_searchMultiLineFromEntry:(int)entry
                                                            splitLines:(NSArray<NSString *> *)splitLines
                                                               options:(FindOptions)options
                                                                  mode:(iTermFindMode)mode
                                                                  skip:(int)skipped
                                                       multipleResults:(BOOL)multipleResults
                                                            priorState:(LineBlockMultiLineSearchState * _Nullable)priorState;

- (int)_wrappedLineWithWrapWidth:(int)width
                        location:(LineBlockLocation)location
                         lineNum:(int *)lineNum
                      lineLength:(int *)lineLength
               includesEndOfLine:(int *)includesEndOfLine
                         yOffset:(int * _Nullable)yOffsetPtr
                    continuation:(screen_char_t * _Nullable)continuationPtr
            isStartOfWrappedLine:(BOOL * _Nullable)isStartOfWrappedLine
                        metadata:(out iTermImmutableMetadata * _Nullable)metadataPtr
                        bidiInfo:(out iTermBidiDisplayInfo * _Nullable * _Nullable)bidiInfoPtr
                      lineOffset:(out int * _Nullable)lineOffset;

@end

NS_ASSUME_NONNULL_END
