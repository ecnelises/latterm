//
//  AlertTrigger.m
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

#import "AlertTrigger.h"
#import "PTYSession.h"
#import "iTerm2SharedARC-Swift.h"
#import "PTYTab.h"
#import "PseudoTerminal.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermRateLimitedUpdate.h"
#import <stdatomic.h>

@implementation AlertTrigger {
    atomic_bool disabled_;
    iTermRateLimitedUpdate *_rateLimit;
}

+ (NSString *)title
{
    return NSLocalizedString(@"Show Alert…", @"Trigger action");
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return NSLocalizedString(@"Enter text to show in alert", @"Trigger action");
}

- (NSString *)description {
    return [NSString stringWithFormat:@"Show alert “%@”", self.param];
}

- (BOOL)takesParameter
{
    return YES;
}

- (NSSet<NSNumber *> *)allowedMatchTypes {
    NSMutableSet *set = [NSMutableSet setWithObject:@(iTermTriggerMatchTypeRegex)];
    [set unionSet:[iTermEventTriggerMatchTypeHelper allEventTypesSet]];
    return set;
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    if (atomic_load(&disabled_)) {
        return YES;
    }
    // Need to stop the world to get scope, provided it is needed. Alerts are so slow & rare that this is ok.
    id<iTermTriggerScopeProvider> scopeProvider = [aSession triggerSessionVariableScopeProvider:self];
    id<iTermTriggerCallbackScheduler> scheduler = [scopeProvider triggerCallbackScheduler];
    [[self paramWithBackreferencesReplacedWithValues:stringArray
                                             absLine:lineNumber
                                               scope:scopeProvider
                                    useInterpolation:useInterpolation] then:^(NSString * _Nonnull message) {
        [scheduler scheduleTriggerCallback:^{
            [self showAlertWithMessage:message inSession:aSession];
        }];
    }];
    return YES;
}

- (iTermRateLimitedUpdate *)rateLimit {
    if (!_rateLimit) {
        _rateLimit = [[iTermRateLimitedUpdate alloc] initWithName:@"AlertTrigger"
                                                  minimumInterval:[iTermAdvancedSettingsModel alertTriggerRateLimit]];
        _rateLimit.suppressionMode = YES;
    }
    return _rateLimit;
}

- (void)showAlertWithMessage:(NSString *)message inSession:(id<iTermTriggerSession>)aSession {
    [aSession triggerSession:self showAlertWithMessage:message rateLimit:[self rateLimit] disable:^{
        atomic_store(&self->disabled_, true);
    }];
}

@end
