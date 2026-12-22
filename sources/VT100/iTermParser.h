//
//  iTermParser.h
//  iTerm2
//
//  Created by George Nachman on 1/5/15.
//
//  Utilities for parsing escape codes.

#import "NSStringITerm.h"

typedef struct {
    // Pointer to next character to read.
    unsigned char *datap;
    // Number of valid bytes starting at datap.
    int datalen;
    // Number of bytes already consumed. Subtract this from datap to get the original value of datap.
    int rmlen;
} iTermParserContext;

NS_INLINE iTermParserContext iTermParserContextMake(unsigned char *datap, int length) {
    iTermParserContext context = {
        .datap = datap,
        .datalen = length,
        .rmlen = 0
    };
    return context;
}

NS_INLINE NSString *iTermParserDebugString(iTermParserContext *context) {
    NSData *data = [NSData dataWithBytes:context->datap length:context->datalen];
    return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByReplacingControlCharactersWithCaretLetter];
}

NS_INLINE BOOL iTermParserCanAdvance(iTermParserContext *context) {
    return context->datalen > 0;
}

NS_INLINE unsigned char iTermParserPeek(iTermParserContext *context) {
    return context->datap[0];
}

NS_INLINE BOOL iTermParserTryPeek(iTermParserContext *context, unsigned char *c) {
    if (iTermParserCanAdvance(context)) {
        *c = iTermParserPeek(context);
        return YES;
    } else {
        return NO;
    }
}

NS_INLINE void iTermParserAdvance(iTermParserContext *context) {
    context->datap++;
    context->datalen--;
    context->rmlen++;
}

NS_INLINE void iTermParserAdvanceMultiple(iTermParserContext *context, int n) {
    assert(context->datalen >= n);
    context->datap += n;
    context->datalen -= n;
    context->rmlen += n;
}

NS_INLINE BOOL iTermParserTryAdvance(iTermParserContext *context) {
    if (!iTermParserCanAdvance(context)) {
        return NO;
    }
    iTermParserAdvance(context);
    return YES;
}

NS_INLINE NSInteger iTermParserNumberOfBytesConsumed(iTermParserContext *context) {
    return context->rmlen;
}

// Only safe to call if iTermParserCanAdvance returns YES.
NS_INLINE unsigned char iTermParserConsume(iTermParserContext *context) {
    unsigned char c = context->datap[0];
    iTermParserAdvance(context);
    return c;
}

NS_INLINE BOOL iTermParserTryConsume(iTermParserContext *context, unsigned char *c) {
    if (!iTermParserCanAdvance(context)) {
        return NO;
    }
    *c = iTermParserConsume(context);
    return YES;
}

NS_INLINE void iTermParserConsumeOrDie(iTermParserContext *context, unsigned char expected) {
    unsigned char actual;
    BOOL consumedOk = iTermParserTryConsume(context, &actual);

    assert(consumedOk);
    assert(actual == expected);
}

NS_INLINE void iTermParserBacktrackBy(iTermParserContext *context, int n) {
    context->datap -= n;
    context->datalen += n;
    context->rmlen -= n;
}

NS_INLINE void iTermParserBacktrack(iTermParserContext *context) {
    iTermParserBacktrackBy(context, context->rmlen);
}

NS_INLINE int iTermParserNumberOfBytesUntilCharacter(iTermParserContext *context, unsigned char c) {
    unsigned char *pointer = (unsigned char *)memchr(context->datap, c, context->datalen);
    if (!pointer) {
        return -1;
    } else {
        return (int)(pointer - context->datap);
    }
}

NS_INLINE int iTermParserLength(iTermParserContext *context) {
    return context->datalen;
}

NS_INLINE unsigned char *iTermParserPeekRawBytes(const iTermParserContext *context, int length) {
    if (context->datalen < length) {
        return NULL;
    } else {
        return context->datap;
    }
}

// Returns YES if any digits were found, NO if the first character was not a digit. |n| must be a
// valid pointer. It will be filled in with the integer at the start of the context and the context
// will be advanced to the end of the integer.
NS_INLINE BOOL iTermParserConsumeInteger(iTermParserContext *context, int *n, BOOL *overflowPtr) {
    int numDigits = 0;
    *n = 0;
    unsigned char c;
    while (iTermParserCanAdvance(context) &&
           isdigit((c = iTermParserPeek(context)))) {
        ++numDigits;
        if (*n > (INT_MAX - 10) / 10) {
            *overflowPtr = YES;
        } else {
            *n *= 10;
            *n += (c - '0');
        }
        iTermParserAdvance(context);
    }
    *overflowPtr = NO;
    return numDigits > 0;
}

#pragma mark - CSI

#define VT100CSIPARAM_MAX 16  // Maximum number of CSI parameters in VT100Token.csi->p.
#define VT100CSISUBPARAM_MAX 44  // Total components across all colon-delimited parameters.

typedef struct {
    // Integer parameters. The first |count| elements are valid. -1 means the value is unset; set
    // values are always nonnegative.
    int p[VT100CSIPARAM_MAX];

    // Number of defined values in |p|.
    int count;

    // An integer that holds a packed representation of the prefix byte, intermediate byte, and
    // final byte.
    int32_t cmd;

    // Subparameters of a given parameter are contiguous. The common path
    // appends in wire order. A byte per count leaves room for all three
    // light/dark RGB pairs and their fallbacks without growing a CSI token.
    uint8_t subparameterCounts[VT100CSIPARAM_MAX];
    int subparameters[VT100CSISUBPARAM_MAX];
    int num_subparameters;
} CSIParam;

static inline int iTermParserCSIParameterAtIndex(const CSIParam *csi, int index) {
    return csi->p[index];
}

static inline BOOL iTermParserAddCSIParameter(CSIParam *csi, int value) {
    if ((unsigned)csi->count >= VT100CSIPARAM_MAX) {
        return NO;
    }
    csi->p[csi->count++] = value;
    return YES;
}

static inline int iTermParserGetNumberOfCSISubparameters(const CSIParam *csi, int parameter) {
    return (unsigned)parameter < VT100CSIPARAM_MAX ? csi->subparameterCounts[parameter] : 0;
}

static inline int iTermParserSubparameterOffset(const CSIParam *csi, int parameter) {
    int offset = 0;
    for (int i = 0; i < parameter; i++) {
        offset += csi->subparameterCounts[i];
    }
    return offset;
}

static inline void iTermParserAddCSISubparameter(CSIParam *csi, int parameter, int value) {
    const int count = csi->num_subparameters;
    if ((unsigned)count >= VT100CSISUBPARAM_MAX || (unsigned)parameter >= VT100CSIPARAM_MAX ||
        parameter >= csi->count) {
        return;
    }
    int next = count;
    if (parameter != csi->count - 1) {
        // A caller constructing a sequence by hand can revisit a parameter.
        next = iTermParserSubparameterOffset(csi, parameter + 1);
        if (next > count) { return; }
        memmove(csi->subparameters + next + 1, csi->subparameters + next, (count - next) * sizeof(int));
    }
    csi->subparameters[next] = value;
    csi->subparameterCounts[parameter]++;
    csi->num_subparameters++;
}

// Returns -1 for a missing component.
static inline int iTermParserGetCSISubparameter(const CSIParam *csi, int parameter, int subparameter) {
    if (subparameter < 0 || subparameter >= iTermParserGetNumberOfCSISubparameters(csi, parameter)) { return -1; }
    const int index = iTermParserSubparameterOffset(csi, parameter) + subparameter;
    return index < VT100CSISUBPARAM_MAX ? csi->subparameters[index] : -1;
}

static inline int iTermParserGetAllCSISubparametersForParameter(const CSIParam *csi, int parameter,
                                                               int arrayToFill[VT100CSISUBPARAM_MAX]) {
    const int count = iTermParserGetNumberOfCSISubparameters(csi, parameter);
    if (!count) { return 0; }
    const int offset = iTermParserSubparameterOffset(csi, parameter);
    if (offset + count > VT100CSISUBPARAM_MAX) { return 0; }
    memcpy(arrayToFill, csi->subparameters + offset, count * sizeof(int));
    return count;
}

static inline NSString *CSIParamDescription(CSIParam csi) {
    NSMutableString *result = [NSMutableString string];
    for (int i = 0; i < csi.count; i++) {
        if (i) { [result appendString:@";"]; }
        if (csi.p[i] >= 0) { [result appendFormat:@"%d", csi.p[i]]; }
        const int count = iTermParserGetNumberOfCSISubparameters(&csi, i);
        for (int j = 0; j < count; j++) {
            [result appendFormat:@":%d", iTermParserGetCSISubparameter(&csi, i, j)];
        }
    }
    return result;
}

// If the n'th parameter has a negative (default) value, replace it with |value|.
// CSI parameter values are all initialized to -1 before parsing, so this has the effect of setting
// a value iff it hasn't already been set.
// If there aren't yet n+1 parameters, increase the count to n+1.
NS_INLINE void iTermParserSetCSIParameterIfDefault(CSIParam *csiParam, int n, int value) {
    csiParam->p[n] = csiParam->p[n] < 0 ? value : csiParam->p[n];
    csiParam->count = MAX(csiParam->count, n + 1);
}
