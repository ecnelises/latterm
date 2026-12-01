//
//  iTermOpenQuicklyView.m
//  iTerm
//
//  Created by George Nachman on 7/13/14.
//
//

#import "iTermOpenQuicklyView.h"
#import "iTermOpenQuicklyTextField.h"
#import "iTermOpenQuicklyTableView.h"
#import "SFSymbolEnum/SFSymbolEnum.h"
#import "NSColor+iTerm.h"

@implementation iTermOpenQuicklyView {
    NSView *_backgroundEffectView;
    NSView *_glassContentView;
    NSView *_container;
}

- (BOOL)isFlipped {
    return YES;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) {
        return nil;
    }
    self.color = NSColor.clearColor;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 10;
    self.layer.masksToBounds = YES;
    self.autoresizesSubviews = NO;
    _container = [[NSView alloc] initWithFrame:self.bounds];
    [self addSubview:_container];

    if (@available(macOS 26, *)) {
        NSGlassEffectView *glassView = [[NSGlassEffectView alloc] initWithFrame:self.bounds];
        _backgroundEffectView = glassView;
        glassView.tintColor = [NSColor it_dynamicColorForLightMode:[NSColor colorWithWhite:0.95 alpha:0.55]
                                                          darkMode:[NSColor colorWithWhite:0.08 alpha:0.88]];
        _glassContentView = [[NSView alloc] initWithFrame:_backgroundEffectView.bounds];
        glassView.contentView = _glassContentView;
        [_container addSubview:_backgroundEffectView];
    } else {
        self.layer.borderColor = [NSColor colorWithCalibratedWhite:0.66 alpha:1].CGColor;
        self.layer.borderWidth = 0.5;
        NSVisualEffectView *visual = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        visual.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        visual.material = NSVisualEffectMaterialMenu;
        visual.state = NSVisualEffectStateActive;
        _backgroundEffectView = visual;
        [_container addSubview:_backgroundEffectView];
    }

    _queryField = [[iTermOpenQuicklyTextField alloc] initWithFrame:NSMakeRect(43, 11, 410, 26)];
    _queryField.bezeled = NO;
    _queryField.drawsBackground = NO;
    _queryField.focusRingType = NSFocusRingTypeNone;
    _queryField.editable = YES;
    _queryField.selectable = YES;
    _queryField.continuous = YES;
    _queryField.usesSingleLineMode = YES;
    _queryField.font = [NSFont systemFontOfSize:20 weight:NSFontWeightLight];
    _queryField.textColor = NSColor.headerTextColor;
    _queryField.placeholderString = NSLocalizedString(@"Search for sessions, profiles, or arrangements", @"Open Quickly");
    _queryField.accessibilityLabel = NSLocalizedString(@"Search", @"Open Quickly");
    [self addSubview:_queryField];

    _resultsScrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 47, NSWidth(frame), MAX(0, NSHeight(frame) - 47))];
    _resultsScrollView.borderType = NSNoBorder;
    _resultsScrollView.drawsBackground = NO;
    _resultsScrollView.hasVerticalScroller = YES;
    _resultsScrollView.autohidesScrollers = YES;
    _resultsTable = [[iTermOpenQuicklyTableView alloc] initWithFrame:_resultsScrollView.bounds];
    _resultsTable.headerView = nil;
    _resultsTable.style = NSTableViewStyleInset;
    _resultsTable.rowHeight = 44;
    _resultsTable.intercellSpacing = NSZeroSize;
    _resultsTable.backgroundColor = NSColor.clearColor;
    _resultsTable.allowsTypeSelect = NO;
    _resultsTable.allowsColumnReordering = NO;
    _resultsTable.allowsColumnResizing = NO;
    _resultsTable.autoresizingMask = NSViewWidthSizable;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"OpenQuicklyResult"];
    column.minWidth = 40;
    column.width = NSWidth(_resultsTable.bounds);
    column.resizingMask = NSTableColumnAutoresizingMask;
    [_resultsTable addTableColumn:column];
    _resultsScrollView.documentView = _resultsTable;
    [self addSubview:_resultsScrollView];

    NSImage *loupe = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolMagnifyingglass)
                               accessibilityDescription:nil];
    NSImageView *icon = [NSImageView imageViewWithImage:[loupe imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:21 weight:NSFontWeightRegular]]];
    icon.frame = NSMakeRect(13, 11, 22, 22);
    [self addSubview:icon];

    NSString *clearLabel = NSLocalizedString(@"Clear search query", @"Open Quickly");
    NSImage *clear = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolXmarkCircleFill)
                               accessibilityDescription:clearLabel];
    _clearButton = [NSButton buttonWithImage:[clear imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightRegular]]
                                       target:nil action:NULL];
    _clearButton.bordered = NO;
    _clearButton.accessibilityLabel = clearLabel;
    _clearButton.frame = NSMakeRect(455, 12, 23, 23);
    _clearButton.keyEquivalent = @"\e";
    [self addSubview:_clearButton];
    return self;
}

- (void)drawRect:(NSRect)dirtyRect {
    return;
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    _container.frame = self.bounds;
    _backgroundEffectView.frame = _container.bounds;
    _glassContentView.frame = _backgroundEffectView.bounds;
}

- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
    [super resizeWithOldSuperviewSize:oldSize];
    _container.frame = self.bounds;
    _backgroundEffectView.frame = _container.bounds;
    _glassContentView.frame = _backgroundEffectView.bounds;
}

@end
