//
//  iTermStatusBarSetupViewController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/29/18.
//

#import "iTermStatusBarSetupViewController.h"

#import "iTermFontPanel.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermStatusBarActionComponent.h"
#import "iTermStatusBarBatteryComponent.h"
#import "iTermStatusBarComponent.h"
#import "iTermStatusBarCPUUtilizationComponent.h"
#import "iTermStatusBarClockComponent.h"
#import "iTermStatusBarComposerComponent.h"
#import "iTermStatusBarFixedSpacerComponent.h"
#import "iTermStatusBarFunctionCallComponent.h"
#import "iTermStatusBarGitComponent.h"
#import "iTermStatusBarGraphicComponent.h"
#import "iTermStatusBarJobComponent.h"
#import "iTermStatusBarLayout.h"
#import "iTermStatusBarMemoryUtilizationComponent.h"
#import "iTermStatusBarNetworkUtilizationComponent.h"
#import "iTermStatusBarSearchFieldComponent.h"
#import "iTermStatusBarSnippetComponent.h"
#import "iTermStatusBarSpringComponent.h"
#import "iTermStatusBarSetupCollectionViewItem.h"
#import "iTermStatusBarSetupDestinationCollectionViewController.h"
#import "iTermStatusBarSetupElement.h"
#import "iTermStatusBarSwiftyStringComponent.h"
#import "iTermStatusBarVariableBaseComponent.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSView+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import <ColorPicker/ColorPicker.h>

NS_ASSUME_NONNULL_BEGIN


@interface iTermStatusBarAdvancedConfigurationPanel : NSPanel
@end

@implementation iTermStatusBarAdvancedConfigurationPanel

- (BOOL)canBecomeKeyWindow {
    return YES;
}

- (BOOL)canBecomeMainWindow {
    return YES;
}

@end

@interface iTermStatusBarSetupViewController ()<NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSFontChanging, NSMenuItemValidation>

@end

@implementation iTermStatusBarSetupViewController {
    IBOutlet NSCollectionView *_collectionView;
    IBOutlet iTermStatusBarSetupDestinationCollectionViewController *_destinationViewController;
    IBOutlet CPKColorWell *_separatorColorWell;
    IBOutlet CPKColorWell *_backgroundColorWell;
    IBOutlet CPKColorWell *_defaultTextColorWell;
    IBOutlet NSTextField *_fontLabel;
    IBOutlet NSPanel *_advancedPanel;
    IBOutlet NSButton *_tightPacking;
    IBOutlet NSButton *_removeEmptyComponents;
    IBOutlet NSButton *_drawSeparatorBetweenStatusBarAndTerminal;
    IBOutlet NSPopUpButton *_autoRainbow;
    NSArray<iTermStatusBarSetupElement *> *_elements;
    iTermStatusBarLayout *_layout;
    BOOL _darkBackground;
    BOOL _allowRainbow;
}

- (nullable instancetype)initWithLayoutDictionary:(NSDictionary *)layoutDictionary
                                   darkBackground:(BOOL)darkBackground
                                     allowRainbow:(BOOL)allowRainbow {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _layout = [[iTermStatusBarLayout alloc] initWithDictionary:layoutDictionary
                                                             scope:nil];
        _darkBackground = darkBackground;
        _allowRainbow = allowRainbow;
    }
    return self;
}

- (void)loadView {
    NSView *rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 918, 526)];
    rootView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    NSTextField *menuLabel = [NSTextField labelWithString:@"Status Bar Component Menu"];
    menuLabel.frame = NSMakeRect(18, 489, 179, 17);
    menuLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [rootView addSubview:menuLabel];

    NSTextField *hintLabel = [NSTextField labelWithString:@"Drag a component from the menu to Active Components to add it to your status bar."];
    hintLabel.frame = NSMakeRect(18, 475, 444, 11);
    hintLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    hintLabel.font = [NSFont systemFontOfSize:9];
    hintLabel.controlSize = NSControlSizeMini;
    [rootView addSubview:hintLabel];

    // Source component palette.
    NSScrollView *sourceScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 286, 878, 182)];
    sourceScroll.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    sourceScroll.hasVerticalScroller = YES;
    sourceScroll.hasHorizontalScroller = NO;
    sourceScroll.autohidesScrollers = YES;
    sourceScroll.borderType = NSBezelBorder;

    NSCollectionViewFlowLayout *sourceLayout = [[NSCollectionViewFlowLayout alloc] init];
    sourceLayout.itemSize = NSMakeSize(50, 50);
    sourceLayout.minimumInteritemSpacing = 10;
    sourceLayout.minimumLineSpacing = 10;
    sourceLayout.sectionInset = NSEdgeInsetsMake(5, 5, 5, 5);

    _collectionView = [[iTermNoFirstResponderCollectionView alloc] initWithFrame:NSMakeRect(0, 0, 876, 180)];
    _collectionView.autoresizingMask = NSViewWidthSizable;
    _collectionView.collectionViewLayout = sourceLayout;
    _collectionView.backgroundColors = @[ [NSColor controlBackgroundColor] ];
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    sourceScroll.documentView = _collectionView;
    [rootView addSubview:sourceScroll];

    NSTextField *activeLabel = [NSTextField labelWithString:@"Active Components"];
    activeLabel.frame = NSMakeRect(18, 261, 123, 17);
    activeLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [rootView addSubview:activeLabel];

    // Destination active components list.
    NSScrollView *destScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 68, 878, 182)];
    destScroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    destScroll.hasVerticalScroller = YES;
    destScroll.hasHorizontalScroller = NO;
    destScroll.autohidesScrollers = YES;
    destScroll.borderType = NSBezelBorder;

    NSCollectionViewFlowLayout *destLayout = [[NSCollectionViewFlowLayout alloc] init];
    destLayout.itemSize = NSMakeSize(50, 50);
    destLayout.minimumInteritemSpacing = 10;
    destLayout.minimumLineSpacing = 10;
    destLayout.sectionInset = NSEdgeInsetsMake(5, 5, 5, 5);

    iTermStatusBarSetupDestinationCollectionView *destCollectionView =
        [[iTermStatusBarSetupDestinationCollectionView alloc] initWithFrame:NSMakeRect(0, 0, 876, 180)];
    destCollectionView.autoresizingMask = NSViewWidthSizable;
    destCollectionView.collectionViewLayout = destLayout;
    destCollectionView.backgroundColors = @[ [NSColor controlBackgroundColor] ];
    destCollectionView.selectable = YES;
    destScroll.documentView = destCollectionView;
    [rootView addSubview:destScroll];

    // Bottom bar controls.
    _destinationViewController = [[iTermStatusBarSetupDestinationCollectionViewController alloc] initWithNibName:nil bundle:nil];

    NSButton *configureButton = [NSButton buttonWithTitle:@"Configure Component"
                                                   target:_destinationViewController
                                                   action:NSSelectorFromString(@"configureComponent:")];
    configureButton.frame = NSMakeRect(14, 16, 174, 32);
    configureButton.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    configureButton.bezelStyle = NSBezelStyleRounded;
    configureButton.keyEquivalent = @"\x1b";
    [rootView addSubview:configureButton];

    [_destinationViewController configureWithCollectionView:destCollectionView
                                            configureButton:configureButton];

    NSTextField *rainbowLabel = [NSTextField labelWithString:@"🌈 Auto-Rainbow:"];
    rainbowLabel.frame = NSMakeRect(194, 24, 116, 16);
    rainbowLabel.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    [rootView addSubview:rainbowLabel];

    _autoRainbow = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(316, 20, 147, 25) pullsDown:NO];
    _autoRainbow.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _autoRainbow.target = self;
    _autoRainbow.action = @selector(autoRainbow:);
    NSMenuItem *disabledItem = [[NSMenuItem alloc] initWithTitle:@"Disabled" action:nil keyEquivalent:@""];
    disabledItem.tag = 0;
    [_autoRainbow.menu addItem:disabledItem];
    [_autoRainbow.menu addItem:[NSMenuItem separatorItem]];
    NSArray<NSDictionary *> *rainbowItems = @[
        @{ @"title": @"Light Colors", @"tag": @1 },
        @{ @"title": @"Dark Colors", @"tag": @2 },
        @{ @"title": @"Automatic", @"tag": @3 }
    ];
    for (NSDictionary *entry in rainbowItems) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:entry[@"title"] action:nil keyEquivalent:@""];
        item.tag = [entry[@"tag"] integerValue];
        [_autoRainbow.menu addItem:item];
    }
    [rootView addSubview:_autoRainbow];

    NSButton *helpButton = [[NSButton alloc] initWithFrame:NSMakeRect(593, 19, 25, 25)];
    helpButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    helpButton.bezelStyle = NSBezelStyleHelpButton;
    helpButton.title = @"";
    helpButton.target = self;
    helpButton.action = @selector(help:);
    [rootView addSubview:helpButton];

    NSButton *advancedButton = [NSButton buttonWithTitle:@"Advanced…" target:self action:@selector(advanced:)];
    advancedButton.frame = NSMakeRect(630, 16, 116, 32);
    advancedButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    advancedButton.bezelStyle = NSBezelStyleRounded;
    [rootView addSubview:advancedButton];

    NSButton *cancelButton = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
    cancelButton.frame = NSMakeRect(754, 16, 82, 32);
    cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    cancelButton.bezelStyle = NSBezelStyleRounded;
    cancelButton.keyEquivalent = @"\x1b";
    [rootView addSubview:cancelButton];

    NSButton *okButton = [NSButton buttonWithTitle:@"OK" target:self action:@selector(ok:)];
    okButton.frame = NSMakeRect(845, 16, 59, 32);
    okButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    okButton.bezelStyle = NSBezelStyleRounded;
    okButton.keyEquivalent = @"\r";
    [rootView addSubview:okButton];

    // Advanced configuration panel.
    NSWindowStyleMask panelStyle = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
    _advancedPanel = [[iTermStatusBarAdvancedConfigurationPanel alloc] initWithContentRect:NSMakeRect(272, 176, 468, 261)
                                                                                 styleMask:panelStyle
                                                                                   backing:NSBackingStoreBuffered
                                                                                     defer:NO];
    _advancedPanel.title = @"Window";
    _advancedPanel.restorable = NO;
    _advancedPanel.hidesOnDeactivate = YES;
    _advancedPanel.releasedWhenClosed = NO;

    NSView *panelContent = _advancedPanel.contentView;

    NSColorSpace *colorSpace = [NSColorSpace it_defaultColorSpace];

    NSTextField *sepLabel = [NSTextField labelWithString:@"Separator Color:"];
    sepLabel.frame = NSMakeRect(18, 222, 117, 17);
    sepLabel.alignment = NSTextAlignmentRight;
    [panelContent addSubview:sepLabel];

    _separatorColorWell = [[CPKColorWell alloc] initWithFrame:NSMakeRect(152, 220, 32, 21) colorSpace:colorSpace];
    [panelContent addSubview:_separatorColorWell];

    NSTextField *bgLabel = [NSTextField labelWithString:@"Background Color:"];
    bgLabel.frame = NSMakeRect(18, 193, 117, 17);
    bgLabel.alignment = NSTextAlignmentRight;
    [panelContent addSubview:bgLabel];

    _backgroundColorWell = [[CPKColorWell alloc] initWithFrame:NSMakeRect(152, 191, 32, 21) colorSpace:colorSpace];
    [panelContent addSubview:_backgroundColorWell];

    NSTextField *textLabel = [NSTextField labelWithString:@"Default Text Color:"];
    textLabel.frame = NSMakeRect(18, 164, 117, 17);
    textLabel.alignment = NSTextAlignmentRight;
    [panelContent addSubview:textLabel];

    _defaultTextColorWell = [[CPKColorWell alloc] initWithFrame:NSMakeRect(152, 162, 32, 21) colorSpace:colorSpace];
    [panelContent addSubview:_defaultTextColorWell];

    NSTextField *fontTitle = [NSTextField labelWithString:@"Font:"];
    fontTitle.frame = NSMakeRect(100, 139, 35, 17);
    fontTitle.alignment = NSTextAlignmentRight;
    [panelContent addSubview:fontTitle];

    NSButton *changeFontButton = [NSButton buttonWithTitle:@"Change" target:self action:@selector(openFontPanel:)];
    changeFontButton.frame = NSMakeRect(136, 131, 79, 28);
    changeFontButton.bezelStyle = NSBezelStyleRounded;
    changeFontButton.controlSize = NSControlSizeSmall;
    changeFontButton.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    [panelContent addSubview:changeFontButton];

    _fontLabel = [NSTextField labelWithString:@"Font name goes here"];
    _fontLabel.frame = NSMakeRect(216, 139, 190, 17);
    [panelContent addSubview:_fontLabel];

    _tightPacking = [NSButton checkboxWithTitle:@"Prefer tight packing to stable positioning" target:nil action:nil];
    _tightPacking.frame = NSMakeRect(139, 113, 268, 18);
    _tightPacking.toolTip = @"The tight packing algorithm allows more status bar components to be visible at a time but they tend to jump around more.";
    [panelContent addSubview:_tightPacking];

    _removeEmptyComponents = [NSButton checkboxWithTitle:@"Remove components with empty values" target:nil action:nil];
    _removeEmptyComponents.frame = NSMakeRect(139, 89, 262, 18);
    _removeEmptyComponents.toolTip = @"The tight packing algorithm allows more status bar components to be visible at a time but they tend to jump around more.";
    [panelContent addSubview:_removeEmptyComponents];

    _drawSeparatorBetweenStatusBarAndTerminal = [NSButton checkboxWithTitle:@"Draw separator between status bar and terminal" target:nil action:nil];
    _drawSeparatorBetweenStatusBarAndTerminal.frame = NSMakeRect(139, 65, 314, 18);
    _drawSeparatorBetweenStatusBarAndTerminal.toolTip = @"Draws a thin line between the status bar and the terminal content.";
    [panelContent addSubview:_drawSeparatorBetweenStatusBarAndTerminal];

    NSButton *advancedOKButton = [NSButton buttonWithTitle:@"OK" target:self action:@selector(advancedOK:)];
    advancedOKButton.frame = NSMakeRect(394, 13, 59, 32);
    advancedOKButton.bezelStyle = NSBezelStyleRounded;
    advancedOKButton.keyEquivalent = @"\r";
    [panelContent addSubview:advancedOKButton];

    self.view = rootView;
}

- (void)loadElements {
    NSArray<Class> *classes = @[
                                 [iTermStatusBarBatteryComponent class],
                                 [iTermStatusBarCPUUtilizationComponent class],
                                 [iTermStatusBarMemoryUtilizationComponent class],
                                 [iTermStatusBarNetworkUtilizationComponent class],

                                 [iTermStatusBarClockComponent class],
                                 [iTermStatusBarActionComponent class],
                                 [iTermStatusBarActionMenuComponent class],
                                 [iTermStatusBarSnippetMenuComponent class],
                                 [iTermStatusBarTriggersComponent class],

                                 [iTermStatusBarGitComponent class],
                                 [iTermStatusBarHostnameComponent class],
                                 [iTermStatusBarUsernameComponent class],
                                 [iTermStatusBarJobComponent class],
                                 [iTermStatusBarWorkingDirectoryComponent class],

                                 [iTermStatusBarSearchFieldComponent class],
                                 [iTermStatusBarFilterComponent class],
                                 [iTermStatusBarComposerComponent class],

                                 [iTermStatusBarFixedSpacerComponent class],
                                 [iTermStatusBarSpringComponent class],

                                 [iTermStatusBarSwiftyStringComponent class],
                                 [iTermStatusBarFunctionCallComponent class],
                                 ];
    _elements = [classes mapWithBlock:^id(Class theClass) {
        iTermStatusBarBuiltInComponentFactory *factory =
            [[iTermStatusBarBuiltInComponentFactory alloc] initWithClass:theClass];
        return [[iTermStatusBarSetupElement alloc] initWithComponentFactory:factory
                                                            layoutAlgorithm:self->_layout.advancedConfiguration.layoutAlgorithm
                                                                      knobs:factory.defaultKnobs];
    }];
}

- (void)awakeFromNib {
    [super awakeFromNib];
}

- (void)initializeUI {
    switch (_layout.advancedConfiguration.layoutAlgorithm) {
        case iTermStatusBarLayoutAlgorithmSettingStable:
            _tightPacking.state = NSControlStateValueOff;
            break;
        case iTermStatusBarLayoutAlgorithmSettingTightlyPacked:
            _tightPacking.state = NSControlStateValueOn;
            break;
    }

    _removeEmptyComponents.state = _layout.advancedConfiguration.removeEmptyComponents ? NSControlStateValueOn : NSControlStateValueOff;
    _drawSeparatorBetweenStatusBarAndTerminal.state = _layout.advancedConfiguration.drawSeparatorBetweenStatusBarAndTerminal ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)initializeColorWell:(CPKColorWell *)colorWell
                 withAction:(SEL)selector
                      color:(NSColor *)color
               alphaAllowed:(BOOL)alphaAllowed {
    colorWell.color = color;
    colorWell.noColorAllowed = YES;
    colorWell.alphaAllowed = alphaAllowed;
    colorWell.target = self;
    colorWell.action = selector;
    colorWell.continuous = YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [_collectionView registerClass:[iTermStatusBarSetupCollectionViewItem class]
             forItemWithIdentifier:@"element"];

    _destinationViewController.defaultBackgroundColor = self.defaultBackgroundColor;
    _destinationViewController.defaultTextColor = self.defaultTextColor;
    _destinationViewController.sourceCollectionView = _collectionView;

    [self loadElements];
    [_collectionView registerForDraggedTypes:@[iTermStatusBarElementPasteboardType]];
    [_collectionView setDraggingSourceOperationMask:NSDragOperationCopy forLocal:YES];
    _collectionView.selectable = YES;

    [_autoRainbow selectItemWithTag:_layout.advancedConfiguration.autoRainbowStyle];

    _destinationViewController.darkBackground = _darkBackground;
    _destinationViewController.advancedConfiguration = _layout.advancedConfiguration;

    [_destinationViewController setLayout:_layout];

    __weak __typeof(self) weakSelf = self;
    _destinationViewController.onChange = ^{
        [weakSelf apply];
    };
    [self setFont:_layout.advancedConfiguration.font ?: [iTermStatusBarAdvancedConfiguration defaultFont]];
    [self initializeColorWell:_separatorColorWell
                   withAction:@selector(noop:)
                        color:_layout.advancedConfiguration.separatorColor
                 alphaAllowed:YES];
    [self initializeColorWell:_backgroundColorWell
                   withAction:@selector(noop:)
                        color:_layout.advancedConfiguration.backgroundColor
                 alphaAllowed:NO];
    [self initializeColorWell:_defaultTextColorWell
                   withAction:@selector(noop:)
                        color:_layout.advancedConfiguration.defaultTextColor
                 alphaAllowed:NO];
    [self initializeUI];
}

- (void)deleteBackward:(nullable id)sender {
    [_destinationViewController deleteSelected];
}

- (NSDictionary *)layoutDictionary {
    return [_destinationViewController layoutDictionary];
}

- (IBAction)noop:(id)sender {
}

- (NSView *)fontPanelAccessory {
    NSButton *button = [[NSButton alloc] init];
    button.title = @"Reset to System Font";
    button.buttonType = NSButtonTypeMomentaryPushIn;
    button.bezelStyle = NSBezelStyleRounded;
    button.target = self;
    button.action = @selector(resetFont:);
    button.autoresizingMask = (NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin);
    [button sizeToFit];

    NSView *wrapper = [[NSView alloc] init];
    wrapper.frame = button.bounds;
    [wrapper addSubview:button];
    wrapper.autoresizesSubviews = YES;

    return wrapper;
}

- (IBAction)openFontPanel:(id)sender {
    _advancedPanel.nextResponder = self;
    NSFontPanel *fontPanel = [[NSFontManager sharedFontManager] fontPanel:YES];
    [fontPanel setAccessoryView:[self fontPanelAccessory]];
    NSFont *theFont = _layout.advancedConfiguration.font ?: [iTermStatusBarAdvancedConfiguration defaultFont];
    [[NSFontManager sharedFontManager] setSelectedFont:theFont isMultiple:NO];
    [[NSFontManager sharedFontManager] orderFrontFontPanel:self];
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wpartial-availability"
- (NSFontPanelModeMask)validModesForFontPanel:(NSFontPanel *)fontPanel {
#pragma clang diagnostic pop
    return kValidModesForFontPanel;
}

- (IBAction)resetFont:(id)sender {
    [self setFont:[iTermStatusBarAdvancedConfiguration defaultFont]];
}

- (void)changeFont:(nullable id)sender {
    NSFont *font = [sender convertFont:_layout.advancedConfiguration.font ?: [iTermStatusBarAdvancedConfiguration defaultFont]];
    [self setFont:font];
}

- (void)setFont:(NSFont *)font {
    _layout.advancedConfiguration.font = font;

    if ([font isEqual:[iTermStatusBarAdvancedConfiguration defaultFont]]) {
        _fontLabel.stringValue = @"System Font";
        return;
    }
    _fontLabel.stringValue = [NSString stringWithFormat:@"%@pt %@", @(font.pointSize), font.fontName];
}

- (IBAction)ok:(id)sender {
    _ok = YES;
    [self endSheet];
}

- (void)apply {
    if (self.applyBlock) {
        self.applyBlock(self.layoutDictionary);
    }
    const NSInteger tag = _destinationViewController.advancedConfiguration.autoRainbowStyle;
    [_autoRainbow selectItemWithTag:tag];
    const NSInteger index = [_autoRainbow indexOfItemWithTag:tag];
    if (index != NSNotFound) {
        _autoRainbow.title = [_autoRainbow.menu.itemArray[index] title];
    } else {
        _autoRainbow.title = _autoRainbow.menu.itemArray.firstObject.title;
    }
}

- (IBAction)cancel:(id)sender {
    [self endSheet];
}

- (IBAction)advanced:(id)sender {
    __weak __typeof(self) weakSelf = self;
    [self.view.window beginSheet:_advancedPanel completionHandler:^(NSModalResponse returnCode) {
        [weakSelf advancedPanelDidClose];
    }];
}

- (IBAction)autoRainbow:(id)sender {
    NSPopUpButton *control = sender;
    iTermStatusBarAdvancedConfiguration *config = [_destinationViewController.advancedConfiguration copy];
    config.autoRainbowStyle = control.selectedTag;
    _destinationViewController.advancedConfiguration = config;
}

- (IBAction)advancedOK:(id)sender {
    [self.view.window endSheet:_advancedPanel];
}

- (IBAction)help:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/status-bar-layout"]];
}

- (void)advancedPanelDidClose {
    NSFontManager *fontManager = [NSFontManager sharedFontManager];
    NSFontPanel *fontPanel = [fontManager fontPanel:YES];
    [fontPanel close];

    _layout.advancedConfiguration.separatorColor = _separatorColorWell.color;
    _layout.advancedConfiguration.backgroundColor = _backgroundColorWell.color;
    _layout.advancedConfiguration.defaultTextColor = _defaultTextColorWell.color;
    _layout.advancedConfiguration.layoutAlgorithm = (_tightPacking.state == NSControlStateValueOn) ? iTermStatusBarLayoutAlgorithmSettingTightlyPacked : iTermStatusBarLayoutAlgorithmSettingStable;
    _layout.advancedConfiguration.removeEmptyComponents = (_removeEmptyComponents.state == NSControlStateValueOn);
    _layout.advancedConfiguration.drawSeparatorBetweenStatusBarAndTerminal = (_drawSeparatorBetweenStatusBarAndTerminal.state == NSControlStateValueOn);
    _layout.delegate = nil;

    _layout = [[iTermStatusBarLayout alloc] initWithDictionary:_layout.dictionaryValue scope:nil];

    _destinationViewController.advancedConfiguration = _layout.advancedConfiguration;
    [self loadElements];
    [_collectionView reloadData];
}

- (void)endSheet {
    NSWindow *window = self.view.window;
    [window.sheetParent endSheet:window];
}

- (void)configureStatusBarComponentWithIdentifier:(NSString *)identifier {
    [_destinationViewController configureStatusBarComponentWithIdentifier:identifier];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(autoRainbow:)) {
        menuItem.state = (_destinationViewController.advancedConfiguration.autoRainbowStyle == menuItem.tag);
    }
    return YES;
}

#pragma mark - NSCollectionViewDataSource

- (NSInteger)collectionView:(NSCollectionView *)collectionView
     numberOfItemsInSection:(NSInteger)section {
    return _elements.count;
}

- (iTermStatusBarSetupCollectionViewItem *)newItemWithIndexPath:(NSIndexPath *)indexPath {
    iTermStatusBarSetupCollectionViewItem *item =
        [_collectionView makeItemWithIdentifier:@"element" forIndexPath:indexPath];
    [self initializeItem:item atIndexPath:indexPath];
    [item sizeToFit];
    return item;
}

- (void)initializeItem:(iTermStatusBarSetupCollectionViewItem *)item atIndexPath:(NSIndexPath *)indexPath {
    const NSInteger index = [indexPath indexAtPosition:1];
    item.textField.attributedStringValue = [_elements[index] exemplarWithBackgroundColor:_layout.advancedConfiguration.backgroundColor
                                                                               textColor:_layout.advancedConfiguration.defaultTextColor
                                                                             defaultFont:_layout.advancedConfiguration.font];
    item.detailText = _elements[index].shortDescription;
    item.textField.toolTip = _elements[index].detailedDescription;
    item.backgroundColor = _layout.advancedConfiguration.backgroundColor;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView
     itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath {
    return [self newItemWithIndexPath:indexPath];
}

#pragma mark - NSCollectionViewDelegateFlowLayout

- (NSSize)collectionView:(NSCollectionView *)collectionView
                  layout:(NSCollectionViewLayout*)collectionViewLayout
  sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    iTermStatusBarSetupCollectionViewItem *item = [[iTermStatusBarSetupCollectionViewItem alloc] init];
    [item view];
    [self initializeItem:item atIndexPath:indexPath];
    [item sizeToFit];
    return item.view.frame.size;
}

#pragma mark - NSCollectionViewDelegate

- (BOOL)collectionView:(NSCollectionView *)collectionView
canDragItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths
             withEvent:(NSEvent *)event {
    return YES;
}

- (nullable id<NSPasteboardWriting>)collectionView:(NSCollectionView *)collectionView pasteboardWriterForItemAtIndex:(NSUInteger)index {
    NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
    [pbItem setData:[NSData it_dataWithArchivedObject:_elements[index]]
            forType:iTermStatusBarElementPasteboardType];
    return pbItem;
}

- (NSImage *)collectionView:(NSCollectionView *)collectionView draggingImageForItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths
                  withEvent:(NSEvent *)event
                     offset:(NSPointPointer)dragImageOffset {
    NSPoint locationInWindow = event.locationInWindow;
    iTermStatusBarSetupCollectionViewItem *item = [self newItemWithIndexPath:indexPaths.anyObject];
    item.hideDetail = YES;
    [item sizeToFit];
    assert(item);

    iTermStatusBarSetupCollectionViewItem *originalItem = [iTermStatusBarSetupCollectionViewItem castFrom:[collectionView itemAtIndexPath:indexPaths.anyObject]];

    NSPoint locationInItem = [originalItem.view convertPoint:locationInWindow fromView:nil];
    NSPoint center = NSMakePoint(originalItem.view.frame.size.width / 2,
                                 originalItem.view.frame.size.height / 2);
    const CGFloat heightDifference = originalItem.view.frame.size.height - item.view.frame.size.height;
    *dragImageOffset = NSMakePoint(center.x - locationInItem.x,
                                   center.y - locationInItem.y + heightDifference / 2);

    NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:item.view.bounds];
    [vev addSubview:item.view];
    [self.view addSubview:vev];
    NSImage *image = item.view.snapshot;
    [vev removeFromSuperview];
    return image;
}

@end

NS_ASSUME_NONNULL_END
