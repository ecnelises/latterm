//
//  PSMCachedTitle.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/2/20.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int, PSMTabBarOrientation) {
    PSMTabBarHorizontalOrientation,
    PSMTabBarVerticalOrientation
};

/// Protocol for looking up fonts for Private Use Area code points.
/// This allows different PUA ranges to use different fonts (e.g., nerd font bundles).
@protocol PSMPUAFontProvider <NSObject>
- (nullable NSFont *)fontForPUACodePoint:(UTF32Char)codePoint;
@end

@class PSMCachedTitleInputs, PSMCachedTitle;

NS_ASSUME_NONNULL_END
