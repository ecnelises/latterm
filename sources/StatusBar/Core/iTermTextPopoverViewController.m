//
//  iTermTextPopoverViewController.m
//  iTerm2
//
//  Created by George Nachman on 1/21/19.
//

#import "iTermTextPopoverViewController.h"

#import "DebugLogging.h"
#import "SolidColorView.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"

const CGFloat iTermTextPopoverViewControllerHorizontalMarginWidth = 4;

@interface iTermTextPopoverViewController ()

@end

@implementation iTermTextPopoverViewController

@synthesize popover = _popover;

- (instancetype)init {
    return [self initWithNibName:nil bundle:nil];
}

- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil {
    return [super initWithNibName:nil bundle:nil];
}

- (NSPopover *)popover {
    if (!_popover) {
        _popover = [[NSPopover alloc] init];
        _popover.behavior = NSPopoverBehaviorTransient;
        _popover.contentViewController = self;
    }
    return _popover;
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 272)];
    container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(4, 4, 472, 264)];
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.borderType = NSNoBorder;
    scrollView.hasHorizontalScroller = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.horizontalLineScroll = 10;
    scrollView.horizontalPageScroll = 10;
    scrollView.verticalLineScroll = 10;
    scrollView.verticalPageScroll = 10;
    scrollView.drawsBackground = NO;
    scrollView.contentView.drawsBackground = NO;

    NSTextView *textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 472, 264)];
    textView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    textView.editable = NO;
    textView.selectable = YES;
    textView.importsGraphics = NO;
    textView.richText = NO;
    textView.verticallyResizable = YES;
    textView.horizontallyResizable = NO;
    textView.usesFindBar = YES;
    textView.incrementalSearchingEnabled = YES;
    textView.smartInsertDeleteEnabled = YES;
    textView.minSize = NSMakeSize(472, 264);
    textView.maxSize = NSMakeSize(480, 10000000);
    textView.textColor = [NSColor textColor];
    textView.backgroundColor = [NSColor textBackgroundColor];
    textView.insertionPointColor = [NSColor textColor];
    textView.delegate = self;

    scrollView.documentView = textView;
    [container addSubview:scrollView];
    _textView = textView;
    self.view = container;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // When shown in a popover, the clip view adopts 6pt top and bottom content insets (macOS 27).
    // Since -sizeToFit makes the view exactly as tall as the text, that clips the last line and
    // lets the text scroll even when it fits.
    NSClipView *clipView = _textView.enclosingScrollView.contentView;
    clipView.automaticallyAdjustsContentInsets = NO;
    clipView.contentInsets = NSEdgeInsetsZero;
}

- (void)appendString:(NSString *)string {
    if (!string.length) {
        return;
    }
    NSDictionary *attributes = self.defaultAttributes;
    [_textView.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:string attributes:attributes]];
}

- (NSDictionary *)defaultAttributes {
    return @{ NSFontAttributeName: self.textView.font,
              NSForegroundColorAttributeName: self.textView.textColor ?: [NSColor textColor] };
}

- (void)appendAttributedString:(NSAttributedString *)string {
    [_textView.textStorage appendAttributedString:string];
}

- (NSSize)marginSize {
    NSScrollView *scrollView = _textView.enclosingScrollView;
    NSSize size;
    size.width = NSMinX(scrollView.frame) + (NSWidth(self.view.bounds) - NSMaxX(scrollView.frame));
    size.height = NSMinY(scrollView.frame) + (NSHeight(self.view.bounds) - NSMaxY(scrollView.frame));

    NSSize contentSize = [NSScrollView contentSizeForFrameSize:scrollView.frame.size
                                       horizontalScrollerClass:nil
                                         verticalScrollerClass:scrollView.verticalScroller.class
                                                    borderType:scrollView.borderType
                                                   controlSize:NSControlSizeRegular
                                                 scrollerStyle:scrollView.scrollerStyle];
    size.width += scrollView.bounds.size.width - contentSize.width;
    size.height += scrollView.bounds.size.height - contentSize.height;
    return size;
}

- (void)sizeToFit {
    [_textView.layoutManager ensureLayoutForTextContainer:_textView.textContainer];

    // I wish I could get the size with -[NSLayoutManager usedRectForTextContainer:] but it seems to
    // be buggy and gives giant widths that I never see when looking at each line fragment.

    NSUInteger glyphIndex = 0;
    NSRange effectiveRange = NSMakeRange(0, 0);
    CGFloat width = 0;
    CGFloat height = 0;
    while (glyphIndex < _textView.layoutManager.numberOfGlyphs) {
        NSRect lineRect = [_textView.layoutManager lineFragmentUsedRectForGlyphAtIndex:glyphIndex effectiveRange:&effectiveRange withoutAdditionalLayout:NO];
        width = MAX(width, NSMaxX(lineRect));
        height = MAX(height, NSMaxY(lineRect));
        glyphIndex = NSMaxRange(effectiveRange);
    }

    NSSize size = {
        .width = width,
        .height = height
    };
    NSSize margins = [self marginSize];
    size.width += margins.width;
    size.height += margins.height;
    const BOOL clipped = (_maxHeight > 0 && size.height > _maxHeight);
    if (clipped) {
        size.height = _maxHeight;
    }
    // When all the text fits there is nothing to scroll, so don't let it rubber-band.
    _textView.enclosingScrollView.verticalScrollElasticity = clipped ? NSScrollElasticityAutomatic : NSScrollElasticityNone;
    NSRect frame = self.view.frame;
    frame.size = size;
    self.view.frame = frame;
}

#pragma mark - NSTextViewDelegate

- (BOOL)textView:(NSTextView *)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex {
    RLog(@"Click on %@", link);
    NSURL *url = nil;
    if ([link isKindOfClass:[NSString class]]) {
        url = [NSURL URLWithString:link];
    } else if ([link isKindOfClass:[NSURL class]]) {
        url = link;
    }
    if (!url) {
        return NO;
    }
    if (self.closeOnLinkClick) {
        [self.popover close];
    }
    return [[[iTermApplication sharedApplication] delegate] handleInternalURL:url];
}

@end
