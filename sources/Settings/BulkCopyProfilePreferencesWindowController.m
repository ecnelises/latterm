//
//  BulkCopyProfilePreferencesWindowController.m
//  iTerm
//
//  Created by George Nachman on 4/10/14.
//
//

#import "BulkCopyProfilePreferencesWindowController.h"

#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "NSArray+iTerm.h"
#import "PreferencePanel.h"
#import "ProfileListView.h"
#import "ProfileModel.h"

typedef enum {
    BulkCopyColors,
    BulkCopyText,
    BulkCopyWindow,
    BulkCopyTerminal,
    BulkCopyKeyboard,
    BulkCopySession,
    BulkCopyAdvanced
} BulkCopySettings;

// These match labels in the profiles tab view. I guess it should be identifiers but I would probably forget to set them.
NSString *const iTermBulkCopyIdentifierColors = @"Colors";
NSString *const iTermBulkCopyIdentifierText = @"Text";
NSString *const iTermBulkCopyIdentifierWindow = @"Window";
NSString *const iTermBulkCopyIdentifierTerminal = @"Terminal";
NSString *const iTermBulkCopyIdentifierSession = @"Session";
NSString *const iTermBulkCopyIdentifierKeys = @"Keys";
NSString *const iTermBulkCopyIdentifierAdvanced = @"Advanced";

@interface BulkCopyProfilePreferencesWindowController () <NSWindowDelegate, ProfileListViewDelegate>
@end

@implementation BulkCopyProfilePreferencesWindowController {
    // Copy Profile Settings...
    IBOutlet NSTextField *_bulkCopyLabel;
    IBOutlet NSButton *_copyColors;
    IBOutlet NSButton *_copyText;
    IBOutlet NSButton *_copyTerminal;
    IBOutlet NSButton *_copyWindow;
    IBOutlet NSButton *_copyKeyboard;
    IBOutlet NSButton *_copySession;
    IBOutlet NSButton *_copyAdvanced;
    IBOutlet ProfileListView *_copyTo;
    IBOutlet NSButton *_copyButton;
    NSArray<NSString *> *_identifiersToKeep;
}

- (instancetype)initWithIdentifiers:(NSArray<NSString *> *)identifiers {
    const NSRect contentRect = NSMakeRect(162, 79, 619, 400);
    const NSWindowStyleMask styleMask = (NSWindowStyleMaskTitled |
                                         NSWindowStyleMaskUtilityWindow |
                                         NSWindowStyleMaskDocModalWindow);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:contentRect
                                                styleMask:styleMask
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    self = [super initWithWindow:panel];
    if (self) {
        _identifiersToKeep = [identifiers copy];
        panel.title = NSLocalizedString(@"Copy Bookmark Settings", @"Bulk copy profile settings title");
        panel.hidesOnDeactivate = YES;
        panel.titlebarAppearsTransparent = YES;
        panel.delegate = self;

        NSView *contentView = panel.contentView;

        _bulkCopyLabel = [NSTextField labelWithString:@""];
        _bulkCopyLabel.frame = NSMakeRect(17, 364, 438, 17);
        _bulkCopyLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
        _bulkCopyLabel.lineBreakMode = NSLineBreakByClipping;
        _bulkCopyLabel.cell.scrollable = YES;
        [contentView addSubview:_bulkCopyLabel];

        _copyColors = [self makeCheckboxWithTitle:NSLocalizedString(@"Colors", @"Profile settings section")
                                            frame:NSMakeRect(30, 340, 63, 18)];
        _copyText = [self makeCheckboxWithTitle:NSLocalizedString(@"Text", @"Profile settings section")
                                          frame:NSMakeRect(97, 340, 51, 18)];
        _copyWindow = [self makeCheckboxWithTitle:NSLocalizedString(@"Window", @"Profile settings section")
                                            frame:NSMakeRect(154, 340, 72, 18)];
        _copyTerminal = [self makeCheckboxWithTitle:NSLocalizedString(@"Terminal", @"Profile settings section")
                                              frame:NSMakeRect(234, 340, 78, 18)];
        _copyKeyboard = [self makeCheckboxWithTitle:NSLocalizedString(@"Keys", @"Profile settings section")
                                              frame:NSMakeRect(378, 340, 57, 18)];
        _copySession = [self makeCheckboxWithTitle:NSLocalizedString(@"Session", @"Profile settings section")
                                             frame:NSMakeRect(439, 340, 72, 18)];
        _copyAdvanced = [self makeCheckboxWithTitle:NSLocalizedString(@"Advanced", @"Profile settings section")
                                              frame:NSMakeRect(515, 340, 84, 18)];
        for (NSButton *checkbox in @[_copyColors, _copyText, _copyWindow, _copyTerminal, _copyKeyboard, _copySession, _copyAdvanced]) {
            [contentView addSubview:checkbox];
        }

        NSTextField *destinationLabel = [NSTextField labelWithString:NSLocalizedString(@"To these profiles:", @"Bulk copy destination profiles label")];
        destinationLabel.frame = NSMakeRect(17, 305, 200, 17);
        destinationLabel.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
        destinationLabel.lineBreakMode = NSLineBreakByClipping;
        [contentView addSubview:destinationLabel];

        _copyTo = [[ProfileListView alloc] initWithFrame:NSMakeRect(32, 62, 567, 235)];
        _copyTo.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
        _copyTo.autoresizesSubviews = NO;
        _copyTo.delegate = self;
        [contentView addSubview:_copyTo];

        NSButton *cancelButton = [NSButton buttonWithTitle:NSLocalizedString(@"Cancel", @"Button title")
                                                    target:self
                                                    action:@selector(cancelBulkCopy:)];
        cancelButton.frame = NSMakeRect(401, 14, 96, 32);
        cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
        cancelButton.keyEquivalent = @"\x1b";
        [contentView addSubview:cancelButton];

        _copyButton = [NSButton buttonWithTitle:NSLocalizedString(@"Copy", @"Button title")
                                         target:self
                                         action:@selector(performBulkCopy:)];
        _copyButton.frame = NSMakeRect(509, 14, 96, 32);
        _copyButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
        _copyButton.keyEquivalent = @"\r";
        [contentView addSubview:_copyButton];

        _copyColors.nextKeyView = _copyText;
        _copyText.nextKeyView = _copyWindow;
        _copyWindow.nextKeyView = _copyTerminal;
        _copyTerminal.nextKeyView = _copyKeyboard;
        _copyKeyboard.nextKeyView = _copyTo;
        _copySession.nextKeyView = _copyTo;
        _copyAdvanced.nextKeyView = _copyTo;
        _copyTo.nextKeyView = cancelButton;
        cancelButton.nextKeyView = _copyButton;

        [self configureViews];
    }
    return self;
}

- (NSButton *)makeCheckboxWithTitle:(NSString *)title frame:(NSRect)frame {
    NSButton *button = [NSButton checkboxWithTitle:title target:nil action:nil];
    button.frame = frame;
    button.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    button.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    return button;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)configureViews {
    NSDictionary *map = @{
        iTermBulkCopyIdentifierColors: _copyColors,
        iTermBulkCopyIdentifierText: _copyText,
        iTermBulkCopyIdentifierWindow: _copyWindow,
        iTermBulkCopyIdentifierTerminal: _copyTerminal,
        iTermBulkCopyIdentifierSession: _copySession,
        iTermBulkCopyIdentifierKeys: _copyKeyboard,
        iTermBulkCopyIdentifierAdvanced: _copyAdvanced,
    };
    [map enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSView *view, BOOL * _Nonnull stop) {
        if (![_identifiersToKeep containsObject:key]) {
            view.hidden = YES;
        }
    }];
    NSArray<NSView *> *views = [[map allValues] sortedArrayUsingComparator:^NSComparisonResult(NSView *lhs, NSView *rhs) {
        return [@(lhs.frame.origin.x) compare:@(rhs.frame.origin.x)];
    }];

    NSMutableArray<NSNumber *> *offsets = [NSMutableArray array];
    for (NSUInteger i = 1; i < views.count; i++) {
        [offsets addObject:@(views[i].frame.origin.x - views[i - 1].frame.origin.x)];
    }
    CGFloat x = views.firstObject.frame.origin.x;
    NSUInteger i = 0;

    for (NSView *view in views) {
        NSRect frame = view.frame;
        if (!view.hidden) {
            frame.origin.x = x;
            view.frame = frame;
            if (i < offsets.count) {
                x += offsets[i].doubleValue;
            }
        }
        i += 1;
    }

    [_copyTo allowMultipleSelections];
    [self updateLabel];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(profileFieldsDidChange)
                                                 name:kPreferencePanelDidUpdateProfileFields
                                               object:nil];
}

- (void)setSourceGuid:(NSString *)sourceGuid {
    _sourceGuid = [sourceGuid copy];
    [self updateLabel];
}

#pragma mark - Actions

- (IBAction)performBulkCopy:(id)sender {
    ProfileModel *profileModel = [ProfileModel sharedInstance];
    if (!_sourceGuid || ![profileModel bookmarkWithGuid:_sourceGuid]) {
        RLog(@"Beep: bulk copy failed");
        NSBeep();
        return;
    }

    NSSet* destGuids = [_copyTo selectedGuids];
    for (NSString* destGuid in destGuids) {
        if ([destGuid isEqualToString:_sourceGuid]) {
            continue;
        }

        if (![profileModel bookmarkWithGuid:destGuid]) {
            NSLog(@"Selected profile %@ doesn't exist", destGuid);
            continue;
        }

        if ([_copyColors state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopyColors fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
        if ([_copyText state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopyText fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
        if ([_copyWindow state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopyWindow fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
        if ([_copyTerminal state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopyTerminal fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
        if ([_copyKeyboard state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopyKeyboard fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
        if ([_copySession state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopySession fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
        if ([_copyAdvanced state] == NSControlStateValueOn) {
            [self copyAttributes:BulkCopyAdvanced fromProfileWithGuid:_sourceGuid toProfileWithGuid:destGuid];
        }
    }
    [self.window.sheetParent endSheet:self.window];

    [[NSNotificationCenter defaultCenter] postNotificationName:kReloadAllProfiles
                                                        object:nil
                                                      userInfo:nil];
}

- (IBAction)cancelBulkCopy:(id)sender {
    [self.window.sheetParent endSheet:self.window];
}

#pragma mark - Private

- (void)updateLabel {
    Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:_sourceGuid];
    NSString *name = profile[KEY_NAME] ?: @"";
    [_bulkCopyLabel setStringValue:[NSString stringWithFormat:
                                    NSLocalizedString(@"Copy these settings from profile “%@”:", @"Bulk copy source profile label"),
                                    name]];
}

- (void)copyAttributes:(BulkCopySettings)attributes
   fromProfileWithGuid:(NSString*)guid
     toProfileWithGuid:(NSString*)destGuid {
    ProfileModel *profileModel = [ProfileModel sharedInstance];

    Profile* dest = [profileModel bookmarkWithGuid:destGuid];
    Profile* src = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    NSMutableDictionary* newDict = [dest mutableCopy];
    NSArray *keys = nil;

    switch (attributes) {
        case BulkCopyColors:
            keys = _keysForColors;
            break;
        case BulkCopyText:
            keys = _keysForText;
            break;
        case BulkCopyWindow:
            keys = _keysForWindow;
            break;
        case BulkCopyTerminal:
            keys = _keysForTerminal;
            break;
        case BulkCopyKeyboard:
            keys = _keysForKeyboard;
            break;
        case BulkCopySession:
            keys = _keysForSession;
            break;
        case BulkCopyAdvanced:
            keys = _keysForAdvanced;
            break;
        default:
            NSLog(@"Unexpected copy attribute %d", (int)attributes);
            return;
    }

    for (NSString *theKey in keys) {
        id srcValue = [src objectForKey:theKey];
        if (srcValue) {
            [newDict setObject:srcValue forKey:theKey];
        } else {
            [newDict removeObjectForKey:theKey];
        }
    }

    [profileModel setBookmark:newDict withGuid:[dest objectForKey:KEY_GUID]];
}


#pragma mark - Notifications

- (void)profileFieldsDidChange {
    [_copyTo reloadData];
}

@end
