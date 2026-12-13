//
//  VT100ScreenProgress.h
//  iTerm2
//
//  Created by George Nachman on 10/29/25.
//

#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, VT100ScreenProgress) {
    VT100ScreenProgressStopped = 0,
    VT100ScreenProgressError = -1,
    VT100ScreenProgressIndeterminate = -2,
    VT100ScreenProgressSuccessBase = 1000,  // values base...base+100 are percentages.
    VT100ScreenProgressErrorBase = 2000,  // same as .successBase
    VT100ScreenProgressWarningBase = 3000  // same as .successBase
};

// Percentage states encode 0...100 as an offset from a status-specific base.
// Return stopped for non-percentage states, including unknown raw values.
NS_INLINE VT100ScreenProgress VT100ScreenProgressPercentageBase(VT100ScreenProgress progress) {
    if (progress >= VT100ScreenProgressSuccessBase && progress <= VT100ScreenProgressSuccessBase + 100) {
        return VT100ScreenProgressSuccessBase;
    }
    if (progress >= VT100ScreenProgressErrorBase && progress <= VT100ScreenProgressErrorBase + 100) {
        return VT100ScreenProgressErrorBase;
    }
    if (progress >= VT100ScreenProgressWarningBase && progress <= VT100ScreenProgressWarningBase + 100) {
        return VT100ScreenProgressWarningBase;
    }
    return VT100ScreenProgressStopped;
}

NS_INLINE BOOL VT100ScreenProgressIsVisible(VT100ScreenProgress progress) {
    return progress == VT100ScreenProgressError ||
           progress == VT100ScreenProgressIndeterminate ||
           VT100ScreenProgressPercentageBase(progress) != VT100ScreenProgressStopped;
}
