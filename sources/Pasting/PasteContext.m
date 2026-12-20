//
//  PasteContext.m
//  iTerm
//
//  Created by George Nachman on 3/12/13.
//
//

#import "PasteContext.h"
#import "PasteEvent.h"
#import "iTermPasteHelper.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermUserDefaults.h"

@interface PasteContext ()
@property(nonatomic, copy) NSString *bytesPerCallKey;
@property(nonatomic, copy) NSString *delayBetweenCallsKey;
@end

@implementation PasteContext

- (instancetype)initWithPasteEvent:(PasteEvent *)pasteEvent {
    self = [super init];
    if (self) {
        _pasteEvent = pasteEvent;
        _bytesPerCallKey = [pasteEvent.chunkKey copy];
        _delayBetweenCallsKey = [pasteEvent.delayKey copy];
        _bytesPerCall = pasteEvent.defaultChunkSize;
        _delayBetweenCalls = pasteEvent.defaultDelay;
        _blockAtNewline = !!(pasteEvent.flags & kPasteFlagsCommands);
        _isUpload = pasteEvent.isUpload;
        _progress = [pasteEvent.progress copy];
        [self updateValues];
    }
    return self;
}

- (void)updateValues {
    if (_isUpload && [iTermAdvancedSettingsModel accelerateUploads]) {
        _bytesPerCall = 40960;
        _delayBetweenCalls = 0.01;
        return;
    }
    // Missing or obsolete Paste Special settings must still make progress.
    if (_bytesPerCallKey && [[iTermUserDefaults userDefaults] objectForKey:_bytesPerCallKey]) {
        _bytesPerCall = [[iTermUserDefaults userDefaults] integerForKey:_bytesPerCallKey];
    }
    if (_delayBetweenCallsKey && [[iTermUserDefaults userDefaults] objectForKey:_delayBetweenCallsKey]) {
        _delayBetweenCalls = [[iTermUserDefaults userDefaults] floatForKey:_delayBetweenCallsKey];
    }
    if (_bytesPerCall <= 0) {
        const int fallback = _pasteEvent.defaultChunkSize;
        _bytesPerCall = fallback > 0 ? fallback : (int)iTermQuickPasteBytesPerCallDefaultValue;
    }
    if (!isfinite(_delayBetweenCalls) || _delayBetweenCalls < 0) {
        _delayBetweenCalls = 0;
    }
}

- (void)setBytesPerCall:(int)newBytesPerCall {
    _bytesPerCall = newBytesPerCall;
    if (_bytesPerCallKey) {
        [[iTermUserDefaults userDefaults] setInteger:_bytesPerCall forKey:_bytesPerCallKey];
    }
}

- (void)setDelayBetweenCalls:(float)newDelayBetweenCalls {
    _delayBetweenCalls = newDelayBetweenCalls;
    if (_delayBetweenCallsKey) {
        [[iTermUserDefaults userDefaults] setFloat:newDelayBetweenCalls
                                                 forKey:_delayBetweenCallsKey];
    }
}

@end
