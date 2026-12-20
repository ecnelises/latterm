//
//  iTermPasteViewManager.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/26/18.
//

#import "iTermPasteViewManager.h"

#import "iTermStatusBarProgressComponent.h"
#import "iTermStatusBarViewController.h"
#import "PasteViewController.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermPasteViewManager()<iTermStatusBarProgressComponentDelegate, PasteViewControllerDelegate>
@end

@implementation iTermPasteViewManager {
    PasteViewController *_dropDownViewController;
    NSUInteger _dropdownGeneration;
    iTermStatusBarViewController *_statusBarController;
    iTermStatusBarProgressComponent *_component;
}

- (void)startWithViewForDropdown:(nullable NSView *)dropdownSuperview
         statusBarViewController:(nullable iTermStatusBarViewController *)statusBarController {
    // A temporary composer or filter can already own the status bar slot.
    if (statusBarController && !statusBarController.temporaryRightComponent) {
        [self showInStatusBar:statusBarController];
    } else if (dropdownSuperview) {
        [self showDropDownInView:dropdownSuperview];
    }
}

- (void)didStop {
    // The context owns the entire paste and any progress closure.
    _pasteContext = nil;
    _bufferLength = 0;
    if (_dropDownViewController) {
        [self hideDropdown];
    } else {
        [self hideInStatusBar];
    }
}

- (void)setRemainingLength:(int)remainingLength {
    if (_component) {
        _component.remainingLength = remainingLength;
    } else {
        _dropDownViewController.remainingLength = remainingLength;
    }
}

- (int)remainingLength {
    return _component ? _component.remainingLength : _dropDownViewController.remainingLength;
}

- (void)temporaryRightStatusBarComponentDidBecomeAvailable {
    if (!_component || _statusBarController.temporaryRightComponent) {
        return;
    }
    _statusBarController.temporaryRightComponent = _component;
}

#pragma mark - Status bar

- (void)showInStatusBar:(iTermStatusBarViewController *)statusBar {
    NSDictionary *knobs = @{ iTermStatusBarPriorityKey: @(INFINITY) };
    NSDictionary *configuration = @{ iTermStatusBarComponentConfigurationKeyKnobValues: knobs};
    _component = [[iTermStatusBarProgressComponent alloc] initWithConfiguration:configuration
                                                                          scope:self.delegate.pasteViewManagerScope];
    _component.progressDelegate = self;
    _component.pasteContext = self.pasteContext;
    _component.bufferLength = self.bufferLength;

    _statusBarController = statusBar;
    _statusBarController.temporaryRightComponent = _component;
}

- (void)hideInStatusBar {
    iTermStatusBarViewController *statusBar = _statusBarController;
    iTermStatusBarProgressComponent *component = _component;
    component.progressDelegate = nil;
    _statusBarController = nil;
    _component = nil;
    if (component && statusBar.temporaryRightComponent == component) {
        statusBar.temporaryRightComponent = nil;
    }
}

#pragma mark - Dropdown

- (void)hideDropdown {
    PasteViewController *controller = _dropDownViewController;
    controller.delegate = nil;
    _dropDownViewController = nil;
    _dropDownPasteViewIsVisible = NO;
    const NSUInteger generation = _dropdownGeneration;
    __weak iTermPasteViewManager *weakSelf = self;
    [controller closeWithCompletion:^{
        iTermPasteViewManager *manager = weakSelf;
        if (manager && manager->_dropdownGeneration == generation) {
            [manager.delegate pasteViewManagerDropDownPasteViewVisibilityDidChange];
        }
    }];
}

- (void)showDropDownInView:(NSView *)superview {
    _dropdownGeneration++;
    _dropDownViewController = [[PasteViewController alloc] initWithContext:_pasteContext
                                                                    length:_bufferLength
                                                                      mini:NO];
    _dropDownViewController.delegate = self;
    _dropDownViewController.view.frame = NSMakeRect(20,
                                                    superview.frame.size.height - _dropDownViewController.view.frame.size.height,
                                                    _dropDownViewController.view.frame.size.width,
                                                    _dropDownViewController.view.frame.size.height);
    [superview addSubview:_dropDownViewController.view];
    [_dropDownViewController updateFrame];
    _dropDownPasteViewIsVisible = YES;
    [self.delegate pasteViewManagerDropDownPasteViewVisibilityDidChange];
}

#pragma mark - PasteViewControllerDelegate

- (void)pasteViewControllerDidCancel {
    [self.delegate pasteViewManagerUserDidCancel];
}

#pragma mark - iTermStatusBarProgressComponent

- (void)statusBarProgressComponentDidCancel {
    [self.delegate pasteViewManagerUserDidCancel];
}

@end

NS_ASSUME_NONNULL_END

