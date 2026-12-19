//
//  iTermStatusBarSetupConfigureComponentWindowController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/5/18.
//

#import "iTermStatusBarSetupConfigureComponentWindowController.h"
#import "iTermFocusablePanel.h"

@interface iTermStatusBarSetupConfigureComponentWindowController () <NSWindowDelegate>

@end

@interface iTermStatusBarSetupConfigureComponentContainerView : NSView
@end

@implementation iTermStatusBarSetupConfigureComponentContainerView

- (NSSize)intrinsicContentSize {
    return self.subviews.firstObject.frame.size;
}

@end

@implementation iTermStatusBarSetupConfigureComponentWindowController {
    IBOutlet NSView *_knobsView;
    NSViewController *_knobsViewController;
}

- (instancetype)init {
    const NSRect contentRect = NSMakeRect(196, 240, 480, 270);
    const NSWindowStyleMask styleMask = (NSWindowStyleMaskTitled |
                                         NSWindowStyleMaskClosable |
                                         NSWindowStyleMaskMiniaturizable |
                                         NSWindowStyleMaskResizable |
                                         NSWindowStyleMaskUtilityWindow);
    iTermFocusablePanel *panel = [[iTermFocusablePanel alloc] initWithContentRect:contentRect
                                                                        styleMask:styleMask
                                                                          backing:NSBackingStoreBuffered
                                                                            defer:NO];
    self = [super initWithWindow:panel];
    if (self) {
        panel.title = @"Window";
        panel.titlebarAppearsTransparent = YES;
        panel.hidesOnDeactivate = YES;
        panel.delegate = self;

        NSView *contentView = panel.contentView;
        contentView.wantsLayer = YES;

        _knobsView = [[iTermStatusBarSetupConfigureComponentContainerView alloc] initWithFrame:NSMakeRect(20, 64, 440, 186)];
        _knobsView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _knobsView.identifier = @"nscolo";
        [contentView addSubview:_knobsView];

        NSButton *cancelButton = [NSButton buttonWithTitle:NSLocalizedString(@"Cancel", @"Button title")
                                                    target:self
                                                    action:@selector(cancel:)];
        cancelButton.frame = NSMakeRect(305, 20, 66, 24);
        cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
        cancelButton.keyEquivalent = @"\x1b";
        [contentView addSubview:cancelButton];

        NSButton *okButton = [NSButton buttonWithTitle:NSLocalizedString(@"OK", @"Button title")
                                                target:self
                                                action:@selector(ok:)];
        okButton.frame = NSMakeRect(383, 20, 77, 24);
        okButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
        okButton.keyEquivalent = @"\r";
        [contentView addSubview:okButton];
    }
    return self;
}

- (instancetype)initWithWindowNibName:(NSNibName)windowNibName {
    return [self init];
}

- (void)setKnobsViewController:(NSViewController *)viewController {
    const CGFloat chromeWidth = NSWidth(self.window.contentView.bounds) - NSWidth(_knobsView.frame);
    const CGFloat chromeHeight = NSHeight(self.window.contentView.bounds) - NSHeight(_knobsView.frame);

    if (_knobsViewController) {
        [_knobsViewController.view removeFromSuperview];
        [_knobsViewController removeFromParentViewController];
    }

    _knobsViewController = viewController;
    [self.window.contentViewController addChildViewController:viewController];
    NSView *view = _knobsViewController.view;
    view.frame = NSMakeRect(0, 0, NSWidth(view.frame), NSHeight(view.frame));
    [self.window setContentSize:NSMakeSize(MAX(NSWidth(view.frame) + chromeWidth, 300),
                                           NSHeight(view.frame) + chromeHeight)];
    [_knobsView addSubview:view];
    [_knobsView invalidateIntrinsicContentSize];
}

- (IBAction)ok:(id)sender {
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseOK];
}

- (IBAction)cancel:(id)sender {
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseCancel];
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)becomeFirstResponder {
    return YES;
}

@end
