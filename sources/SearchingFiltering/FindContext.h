//
//  FindContext.h
//  iTerm
//
//  Created by George Nachman on 10/26/13.
//
//

#import <Foundation/Foundation.h>
#import "iTermFindDriver.h"
#import "LineBufferHelpers.h"
#import "VT100GridTypes.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(NSUInteger, FindOptions) {
    FindOptBackwards         = (1 << 0),
    FindMultipleResults      = (1 << 1),
    FindOneResultPerRawLine  = (1 << 2),
    FindOptEmptyQueryMatches = (1 << 3),
    FindOptMultiLine         = (1 << 4)
};

typedef NS_ENUM(NSInteger, FindContextStatus) {
    Searching,
    Matched,
    NotFound
};

@class FindContext;

NS_ASSUME_NONNULL_END
