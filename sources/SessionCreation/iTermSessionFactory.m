//
//  iTermSessionFactory.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/3/18.
//

#import "iTermSessionFactory.h"
#import "iTermModalSheetRunner.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermProfilePreferences.h"
#import "iTermParameterPanelWindowController.h"
#import "NSObject+iTerm.h"
#import "PTYSession.h"
#import "PseudoTerminal.h"

NS_ASSUME_NONNULL_BEGIN

@implementation iTermSessionFactory

// Allocate a new session and assign it a bookmark.
- (PTYSession *)newSessionWithProfile:(Profile *)profile
                               parent:(nullable PTYSession *)parent {
    assert(profile);
    PTYSession *aSession;

    // Initialize a new session
    aSession = [[PTYSession alloc] initSynthetic:NO];
    aSession.needsNewTerminalKeyboardForced = YES;

    if ([[NSNumber castFrom:profile[KEY_SHORT_LIVED_SINGLE_USE]] boolValue]) {
        aSession.shortLivedSingleUse = YES;
    }
    // set our preferences
    [aSession setProfile:profile];
    if (parent) {
        [aSession setParentScope:parent.variablesScope];
    }
    NSString *guid = profile[KEY_GUID];
    NSString *name = profile[KEY_NAME];
    if (guid && name) {
        [ProfileDocument addToRecentsWithGuid:guid name:name];
    }
    return aSession;
}

- (void)attachOrLaunchWithRequest:(SessionLaunchRequest *)request {
    [request performWithParameterPrompt:^NSString * _Nullable(NSString *name, NSWindow * _Nullable window) {
        return self.promptingDisabled ? @"" : [self promptForParameter:name inWindow:window];
    }];
}

- (nullable NSString *)promptForParameter:(NSString *)name inWindow:(nullable NSWindow *)window {
    // Make the name pretty.
    name = [name stringByReplacingOccurrencesOfString:@"$$" withString:@""];
    name = [name stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    name = [name lowercaseString];
    if (name.length) {
        NSString *firstLetter = [name substringWithRange:NSMakeRange(0, 1)];
        NSString *lastLetters = [name substringFromIndex:1];
        name = [[firstLetter uppercaseString] stringByAppendingString:lastLetters];
    }
    iTermParameterPanelWindowController *panel = [[iTermParameterPanelWindowController alloc] init];
    [panel window];
    [panel.parameterName setStringValue:[NSString stringWithFormat:@"“%@”:", name]];
    [panel.parameterValue setStringValue:@""];

    [window beginSheet:panel.window completionHandler:nil];

    const NSModalResponse response = iTermRunModalForWindowAbortingIfParentCloses(panel.window, window);

    [window endSheet:panel.window];

    [panel.window orderOut:self];

    // -canceled is only set when the user clicks a button (-parameterPanelEnd: calls
    // -stopModal, which returns NSModalResponseStop). If the parent window closed while
    // the sheet was up, the guard aborted the modal (NSModalResponseAbort) without that
    // running, and parameterValue is still the empty default -- treat that as a cancel
    // rather than launching with an empty substitution.
    if (panel.canceled || response == NSModalResponseAbort) {
        return nil;
    } else {
        return [panel.parameterValue.stringValue copy];
    }
}

@end

NS_ASSUME_NONNULL_END
