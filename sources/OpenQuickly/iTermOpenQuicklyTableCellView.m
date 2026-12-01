#import "iTermOpenQuicklyTableCellView.h"

@implementation iTermOpenQuicklyTableCellView


- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(9, 2, 40, 40)];
        icon.imageScaling = NSImageScaleProportionallyDown;
        [self addSubview:icon];
        self.imageView = icon;

        NSTextField *title = [NSTextField labelWithString:@""];
        title.frame = NSMakeRect(56, 15, MAX(0, NSWidth(frame) - 56), 23);
        title.autoresizingMask = NSViewWidthSizable;
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:title];
        self.textField = title;

        _detailTextField = [NSTextField labelWithString:@""];
        _detailTextField.frame = NSMakeRect(56, 0, NSWidth(title.frame), 20);
        _detailTextField.autoresizingMask = NSViewWidthSizable;
        _detailTextField.lineBreakMode = NSLineBreakByTruncatingTail;
        _detailTextField.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        [self addSubview:_detailTextField];
    }
    return self;
}

@end
