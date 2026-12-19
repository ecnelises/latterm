//
//  iTermNumberOfSpacesAccessoryViewController.m
//  iTerm2
//
//  Created by George Nachman on 11/30/14.
//
//

#import "iTermNumberOfSpacesAccessoryViewController.h"
#import "iTermPreferences.h"

@interface iTermNumberOfSpacesAccessoryViewController()<NSTextFieldDelegate>
@end

@implementation iTermNumberOfSpacesAccessoryViewController {
    int _numberOfSpaces;
    NSTextField *_textField;
    NSStepper *_stepper;
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 172, 24)];
    container.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(-2, 4, 121, 17)];
    label.editable = NO;
    label.selectable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.lineBreakMode = NSLineBreakByClipping;
    label.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    label.textColor = [NSColor labelColor];
    label.backgroundColor = [NSColor controlColor];
    label.stringValue = NSLocalizedString(@"Tab size in spaces:", @"Paste tab size accessory");

    NSTextField *textField = [[NSTextField alloc] initWithFrame:NSMakeRect(125, 2, 31, 22)];
    textField.editable = YES;
    textField.selectable = YES;
    textField.bezeled = YES;
    textField.drawsBackground = YES;
    textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    textField.textColor = [NSColor textColor];
    textField.backgroundColor = [NSColor textBackgroundColor];
    textField.delegate = self;

    NSStepper *stepper = [[NSStepper alloc] initWithFrame:NSMakeRect(156, -1, 19, 27)];
    stepper.minValue = 0;
    stepper.maxValue = 100;
    stepper.continuous = YES;
    stepper.target = self;
    stepper.action = @selector(stepperDidChange:);

    [container addSubview:label];
    [container addSubview:textField];
    [container addSubview:stepper];

    _textField = textField;
    _stepper = stepper;
    self.view = container;
    self.numberOfSpaces =
        [iTermPreferences intForKey:kPreferenceKeyPasteWarningNumberOfSpacesPerTab];
}

- (void)saveToUserDefaults {
    [iTermPreferences setInt:_numberOfSpaces forKey:kPreferenceKeyPasteWarningNumberOfSpacesPerTab];
}

- (void)setNumberOfSpaces:(int)numberOfSpaces {
    _numberOfSpaces = numberOfSpaces;
    _textField.integerValue = numberOfSpaces;
    _stepper.integerValue = numberOfSpaces;
}

#pragma mark - Actions

- (IBAction)stepperDidChange:(id)sender {
    _textField.integerValue = [sender integerValue];
    _numberOfSpaces = _textField.integerValue;
}

#pragma mark - NSTextField Delegate

- (void)controlTextDidChange:(NSNotification *)obj {
    _textField.integerValue = MAX(0, MIN(100, _textField.integerValue));
    _stepper.integerValue = _textField.integerValue;
    _numberOfSpaces = _textField.integerValue;
}


@end
