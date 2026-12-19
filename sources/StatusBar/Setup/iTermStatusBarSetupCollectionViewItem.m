//
//  iTermStatusBarSetupCollectionViewItem.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/29/18.
//

#import "iTermStatusBarSetupCollectionViewItem.h"
#import "NSView+iTerm.h"

@interface iTermStatusBarSetupCollectionViewItem ()

@end

@implementation iTermStatusBarSetupCollectionViewItem {
    IBOutlet NSBox *_box;
    IBOutlet NSVisualEffectView *_selectionView;
    IBOutlet NSView *_vevContainer;
    IBOutlet NSView *_boxContent;
    IBOutlet NSTextField *_description;
    NSEdgeInsets _textFieldInsets;
    CGFloat _boxMinY;
    CGFloat _descriptionMinY;
    NSColor *_backgroundColor;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    NSView *rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 280, 50)];
    rootView.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;

    _vevContainer = [[NSView alloc] initWithFrame:NSMakeRect(2, 24, 280, 70)];
    _vevContainer.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;

    _selectionView = [[NSVisualEffectView alloc] initWithFrame:_vevContainer.bounds];
    _selectionView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _selectionView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _selectionView.material = NSVisualEffectMaterialSelection;
    _selectionView.state = NSVisualEffectStateFollowsWindowActiveState;
    [_vevContainer addSubview:_selectionView];
    [rootView addSubview:_vevContainer];

    _box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 24, 280, 26)];
    _box.autoresizingMask = (NSViewMinXMargin | NSViewWidthSizable | NSViewMaxXMargin |
                             NSViewMinYMargin | NSViewHeightSizable | NSViewMaxYMargin);
    _box.boxType = NSBoxCustom;
    _box.cornerRadius = 4;
    _box.titlePosition = NSNoTitle;
    _box.fillColor = [NSColor controlColor];
    _box.contentViewMargins = NSZeroSize;
    _boxContent = _box.contentView;

    NSTextField *textField = [NSTextField labelWithString:@""];
    textField.frame = NSMakeRect(12, 7, 266, 17);
    textField.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;
    textField.focusRingType = NSFocusRingTypeNone;
    textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    textField.textColor = [NSColor labelColor];
    textField.lineBreakMode = NSLineBreakByClipping;
    textField.cell.scrollable = YES;
    [_box.contentView addSubview:textField];
    self.textField = textField;
    [rootView addSubview:_box];

    _description = [NSTextField labelWithString:@""];
    _description.frame = NSMakeRect(-2, 7, 284, 14);
    _description.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    _description.focusRingType = NSFocusRingTypeNone;
    _description.controlSize = NSControlSizeSmall;
    _description.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
    _description.textColor = [NSColor secondaryLabelColor];
    _description.alignment = NSTextAlignmentCenter;
    _description.lineBreakMode = NSLineBreakByClipping;
    _description.cell.scrollable = YES;
    [rootView addSubview:_description];

    self.view = rootView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.wantsLayer = YES;
    self.view.autoresizesSubviews = NO;
    self.textField.superview.autoresizesSubviews = NO;

    const NSRect textFieldFrame = self.textField.frame;
    // Minus one because the box has a content view inset by 1 in both margins
    _textFieldInsets.left =  textFieldFrame.origin.x - 1;
    _textFieldInsets.right = _textFieldInsets.left;
    _textFieldInsets.top = (_box.frame.size.height - self.textField.frame.size.height) / 2 - 1;
    _textFieldInsets.bottom = _textFieldInsets.top;
    _boxMinY = _box.frame.origin.y;
    _descriptionMinY = _description.frame.origin.y;
    _selectionView.hidden = YES;
    _vevContainer.wantsLayer = YES;
    _vevContainer.layer.cornerRadius = 4.0;
    _vevContainer.layer.masksToBounds = YES;
    [self updateFillColor];
}

- (void)setBackgroundColor:(NSColor *)backgroundColor {
    _backgroundColor = backgroundColor;
    [self updateFillColor];
}

- (NSColor *)backgroundColor {
    return _backgroundColor;
}

- (void)sizeToFit {
    [self view];

    _description.hidden = self.hideDetail;

    NSRect textFieldFrame = self.textField.frame;
    textFieldFrame.size = self.textField.fittingSize;
    self.textField.frame = [self.view retinaRoundRect:textFieldFrame];

    NSRect descriptionFrame = _description.frame;
    descriptionFrame.size = _description.fittingSize;
    _description.frame = [self.view retinaRoundRect:descriptionFrame];

    const CGFloat descriptionWidth = self.hideDetail ? 0 : _description.frame.size.width;
    const NSSize textFieldSize = NSMakeSize(MAX(textFieldFrame.size.width, descriptionWidth),
                                            textFieldFrame.size.height);

    const CGFloat totalWidth = textFieldSize.width + _textFieldInsets.left + _textFieldInsets.right;

    const CGFloat boxMinY = self.hideDetail ? 0 : _boxMinY;
    self.view.frame = [self.view retinaRoundRect:NSMakeRect(self.view.frame.origin.x,
                                                            self.view.frame.origin.y,
                                                            totalWidth,
                                                            boxMinY + _box.frame.size.height)];

    const CGFloat boxWidth = textFieldFrame.size.width + _textFieldInsets.left + _textFieldInsets.right;
    _box.frame = [self.view retinaRoundRect:NSMakeRect(round((totalWidth - boxWidth) / 2),
                                                       boxMinY,
                                                       boxWidth,
                                                       textFieldSize.height + _textFieldInsets.top + _textFieldInsets.bottom)];
    self.textField.frame = [self.view retinaRoundRect:NSMakeRect(_textFieldInsets.left,
                                                                 _textFieldInsets.bottom,
                                                                 textFieldSize.width,
                                                                 textFieldSize.height)];
    _vevContainer.frame = NSMakeRect(0, _box.frame.origin.y, self.view.bounds.size.width, _box.frame.size.height);
    _selectionView.frame = _vevContainer.bounds;

    if (!self.hideDetail) {
        _description.frame = [self.view retinaRoundRect:NSMakeRect(_textFieldInsets.left,
                                                                   _descriptionMinY,
                                                                   textFieldSize.width,
                                                                   _description.frame.size.height)];
    }
}

- (void)setDetailText:(NSString *)detailText {
    _detailText = detailText.copy;
    _description.stringValue = detailText;
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    [self updateFillColor];
}

- (void)setHighlightState:(NSCollectionViewItemHighlightState)highlightState {
    [super setHighlightState:highlightState];
    [self updateFillColor];
}

- (void)updateFillColor {
    if (!self.hideDetail) {
        return;
    }
    if (self.selected) {
        _selectionView.hidden = NO;
    } else {
        switch (self.highlightState) {
            case NSCollectionViewItemHighlightNone:
                _selectionView.hidden = YES;
                break;

            case NSCollectionViewItemHighlightAsDropTarget:
            case NSCollectionViewItemHighlightForSelection:
            case NSCollectionViewItemHighlightForDeselection:
                _selectionView.hidden = NO;
                break;
        }
    }
}

@end
