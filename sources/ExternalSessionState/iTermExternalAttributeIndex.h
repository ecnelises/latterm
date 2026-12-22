//
//  iTermExternalAttributeIndex.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/17/21.
//

#import <Foundation/Foundation.h>
#include <simd/vector_types.h>

#import "VT100GridTypes.h"
#import "ScreenChar.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermExternalAttributeIndex;
@class iTermURL;

extern NSString *const iTermExternalAttributeBlockIDDelimiter;

typedef struct {
    BOOL valid;
    int code;
} iTermControlCodeAttribute;

@class iTermExternalAttribute;

@protocol iTermExternalAttributeIndexReading<NSCopying, NSMutableCopying, NSObject>
@property (nonatomic, readonly) NSDictionary<NSNumber *, iTermExternalAttribute *> *attributes;
@property (nonatomic, readonly) NSDictionary *dictionaryValue;
@property (nonatomic, readonly) BOOL isEmpty;
- (NSData *)data;
- (NSString *)shortDescriptionWithLength:(int)length;
- (iTermExternalAttributeIndex *)subAttributesInRange:(NSRange)range;
- (iTermExternalAttributeIndex *)subAttributesToIndex:(int)index;
- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index;
- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index maximumLength:(int)maxLength;
- (iTermExternalAttribute * _Nullable)objectAtIndexedSubscript:(NSInteger)idx;
- (id<iTermExternalAttributeIndexReading>)copy;
- (iTermExternalAttributeIndex *)indexByDeletingFirst:(int)n;
- (void)copyInto:(iTermExternalAttributeIndex *)destination;
// Overlay attributes from the first length cells onto the destination at index.
// Gaps in a sparse source leave destination cells alone.
- (void)copyPrefixOfLength:(int)length to:(iTermExternalAttributeIndex *)destination at:(int)index;
- (void)copyFrom:(id<iTermExternalAttributeIndexReading> _Nullable)destination startOffset:(int)startOffset;
- (BOOL)isEqualToExternalAttributeIndex:(id<iTermExternalAttributeIndexReading>)other;
- (iTermExternalAttribute * _Nullable)attributeAtIndex:(int)i;
// Returns the lineAttribute if all entries share the same non-singleWidth
// value, or singleWidth if empty/mixed. Efficient for uniform attrs.
- (iTermLineAttribute)uniformLineAttribute;
@end

@interface iTermExternalAttributeIndex: NSObject<iTermExternalAttributeIndexReading>
@property (nonatomic, strong) NSDictionary<NSNumber *, iTermExternalAttribute *> *attributes;
@property (nonatomic, readonly) NSDictionary *dictionaryValue;

+ (BOOL)externalAttributeIndex:(id<iTermExternalAttributeIndexReading> _Nullable)lhs
                isEqualToIndex:(id<iTermExternalAttributeIndexReading> _Nullable)rhs;

+ (instancetype _Nullable)withDictionary:(NSDictionary *)dictionary;  // return nil if input is NSNull
+ (instancetype _Nullable)fromData:(NSData *)data;
- (NSData *)data;
- (instancetype _Nullable)initWithDictionary:(NSDictionary *)dictionary;
- (NSString *)shortDescriptionWithLength:(int)length;

- (void)eraseAt:(int)x;
- (void)eraseInRange:(VT100GridRange)range;
- (void)deleteRange:(NSRange)range;
- (void)insertFrom:(iTermExternalAttributeIndex *)eaIndex
       sourceRange:(NSRange)sourceRange
           atIndex:(int)destinationIndex;

- (void)setAttributes:(iTermExternalAttribute * _Nullable)attributes at:(int)cursorX count:(int)count;
- (void)copyFrom:(id<iTermExternalAttributeIndexReading> _Nullable)source
          source:(int)source
     destination:(int)destination
           count:(int)count;
// The transform is pure and runs once per span, including empty gaps.
- (void)transformRunsInRange:(NSRange)range
                       block:(iTermExternalAttribute * _Nullable (^NS_NOESCAPE)(iTermExternalAttribute * _Nullable))block
    NS_SWIFT_NAME(transformRuns(in:_:));

- (iTermExternalAttributeIndex *)subAttributesToIndex:(int)index;
- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index;
- (iTermExternalAttributeIndex *)subAttributesFromIndex:(int)index maximumLength:(int)maxLength;
- (void)setObject:(iTermExternalAttribute * _Nullable)ea atIndexedSubscript:(NSUInteger)i;

+ (iTermExternalAttributeIndex *)concatenationOf:(nullable id<iTermExternalAttributeIndexReading>)lhs
                                      length:(int)lhsLength
                                        with:(nullable id<iTermExternalAttributeIndexReading>)rhs
                                      length:(int)rhsLength;
@end

@interface iTermUniformExternalAttributes: iTermExternalAttributeIndex
+ (instancetype)withAttribute:(iTermExternalAttribute *)attr;

- (void)copyFrom:(id<iTermExternalAttributeIndexReading> _Nullable)source
          source:(int)source
     destination:(int)destination
           count:(int)count NS_UNAVAILABLE;
@end


@interface NSData(iTermExternalAttributes)
- (NSData *)migrateV1ToV3:(iTermExternalAttributeIndex * _Nullable * _Nonnull)indexOut;
- (NSMutableData *)migrateV2ToV3;
- (NSData *)legacyScreenCharArrayWithExternalAttributes:(iTermExternalAttributeIndex * _Nullable)eaIndex;
@end

NS_ASSUME_NONNULL_END

