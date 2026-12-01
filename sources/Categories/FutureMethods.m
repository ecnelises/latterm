//
//  FutureMethods.m
//  iTerm
//
//  Created by George Nachman on 8/29/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

#import "FutureMethods.h"

static NSString *const kApplicationServicesFramework = @"/System/Library/Frameworks/ApplicationServices.framework";
static NSString *const kMultitouchSupportFramework =  @"/System/Library/PrivateFrameworks/MultitouchSupport.framework";

static void *GetFunctionByName(NSString *library, char *func) {
    CFBundleRef bundle;
    CFURLRef bundleURL = CFURLCreateWithFileSystemPath(kCFAllocatorDefault, (CFStringRef) library, kCFURLPOSIXPathStyle, true);
    CFStringRef functionName = CFStringCreateWithCString(kCFAllocatorDefault, func, kCFStringEncodingASCII);
    bundle = CFBundleCreate(kCFAllocatorDefault, bundleURL);
    void *f = NULL;
    if (bundle) {
        f = CFBundleGetFunctionPointerForName(bundle, functionName);
        CFRelease(bundle);
    }
    CFRelease(functionName);
    CFRelease(bundleURL);
    return f;
}


CPSGetCurrentProcessFunction *GetCPSGetCurrentProcessFunction(void) {
    static dispatch_once_t onceToken;
    static CPSGetCurrentProcessFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kApplicationServicesFramework, "CPSGetCurrentProcess");
    });
    return function;
}

CPSStealKeyFocusFunction *GetCPSStealKeyFocusFunction(void) {
    static dispatch_once_t onceToken;
    static CPSStealKeyFocusFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kApplicationServicesFramework, "CPSStealKeyFocus");
    });
    return function;
}

CPSReleaseKeyFocusFunction *GetCPSReleaseKeyFocusFunction(void) {
    static dispatch_once_t onceToken;
    static CPSReleaseKeyFocusFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kApplicationServicesFramework, "CPSReleaseKeyFocus");
    });
    return function;
}

CGError iTermSetWindowBackgroundBlurRadius(NSInteger windowNumber, NSUInteger radius) {
    if (windowNumber <= 0 || windowNumber > INT_MAX) {
        return kCGErrorIllegalArgument;
    }
    // Both WindowServer identifiers use a 32-bit signed integer.
    typedef int (*ConnectionForThread)(void);
    typedef CGError (*SetBlurRadius)(int connection, int windowID, NSUInteger radius);
    static ConnectionForThread connectionForThread;
    static SetBlurRadius setBlurRadius;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        connectionForThread = GetFunctionByName(kApplicationServicesFramework, "CGSDefaultConnectionForThread");
        setBlurRadius = GetFunctionByName(kApplicationServicesFramework, "CGSSetWindowBackgroundBlurRadius");
    });
    if (!connectionForThread || !setBlurRadius) {
        return kCGErrorNotImplemented;
    }
    const int connection = connectionForThread();
    return connection ? setBlurRadius(connection, (int)windowNumber, radius) : kCGErrorCannotComplete;
}

MTActuatorCreateFromDeviceIDFunction *iTermGetMTActuatorCreateFromDeviceIDFunction(void) {
    static dispatch_once_t onceToken;
    static MTActuatorCreateFromDeviceIDFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kMultitouchSupportFramework,
                                     "MTActuatorCreateFromDeviceID");
    });
    return function;
}

MTActuatorOpenFunction *iTermGetMTActuatorOpenFunction(void) {
    static dispatch_once_t onceToken;
    static MTActuatorOpenFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kMultitouchSupportFramework,
                                     "MTActuatorOpen");
    });
    return function;
}

MTActuatorCloseFunction *iTermGetMTActuatorCloseFunction(void) {
    static dispatch_once_t onceToken;
    static MTActuatorCloseFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kMultitouchSupportFramework,
                                     "MTActuatorClose");
    });
    return function;
}

MTActuatorActuateFunction *iTermGetMTActuatorActuateFunction(void) {
    static dispatch_once_t onceToken;
    static MTActuatorActuateFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kMultitouchSupportFramework,
                                     "MTActuatorActuate");
    });
    return function;
}

MTActuatorIsOpenFunction *iTermGetMTActuatorIsOpenFunction(void) {
    static dispatch_once_t onceToken;
    static MTActuatorIsOpenFunction *function;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(kMultitouchSupportFramework,
                                     "MTActuatorIsOpen");
    });
    return function;
}


@implementation NSFont(Future)

- (BOOL)futureShouldAntialias {
    typedef BOOL CTFontShouldAntialiasFunction(CTFontRef);
    static CTFontShouldAntialiasFunction *function = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        function = GetFunctionByName(@"/System/Library/Frameworks/ApplicationServices.framework",
                                     "CTFontShouldAntiAlias");
    });
    if (function) {
        return function((__bridge CTFontRef)self);
    }
    return NO;
}

@end
