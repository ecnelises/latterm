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

@interface iTermSessionAttachOrLaunchRequest()
@property (nonatomic) BOOL submitted;
- (NSString *)redactedDescription;
@end

@implementation iTermSessionAttachOrLaunchRequest

+ (instancetype)launchRequestWithSession:(PTYSession *)aSession
                               canPrompt:(BOOL)canPrompt
                              objectType:(iTermObjectType)objectType
                     hasServerConnection:(BOOL)hasServerConnection
                        serverConnection:(iTermGeneralServerConnection)serverConnection
                               urlString:(nullable NSString *)urlString
                            allowURLSubs:(BOOL)allowURLSubs
                             environment:(nullable NSDictionary *)environment
                             customShell:(nullable NSString *)customShell
                                  oldCWD:(nullable NSString *)oldCWD
                          forceUseOldCWD:(BOOL)forceUseOldCWD
                                 command:(nullable NSString *)command
                                  isUTF8:(nullable NSNumber *)isUTF8Number
                           substitutions:(nullable NSDictionary *)substitutions
                        windowController:(nullable PseudoTerminal *)windowController
                                   ready:(void (^ _Nullable)(BOOL ok))ready
                              completion:(void (^ _Nullable)(PTYSession * _Nullable, BOOL))completion {
    iTermSessionAttachOrLaunchRequest *request = [[self alloc] init];
    request.session = aSession;
    request.canPrompt = canPrompt;
    request.objectType = objectType;
    request.hasServerConnection = hasServerConnection;
    request.xx_serverConnection = serverConnection;
    request.urlString = urlString;
    request.allowURLSubs = allowURLSubs;
    request.environment = environment;
    request.oldCWD = oldCWD;
    request.forceUseOldCWD = forceUseOldCWD;
    request.command = command;
    request.completion = completion;
    if (isUTF8Number) {
        request.isUTF8 = isUTF8Number.boolValue;
    } else {
        const NSUInteger profileEncoding =
            [iTermProfilePreferences unsignedIntegerForKey:KEY_CHARACTER_ENCODING
                                                 inProfile:aSession.profile];
        request.isUTF8 = (profileEncoding == NSUTF8StringEncoding);
    }
    request.substitutions = substitutions;
    request.windowController = windowController;
    request.ready = ready;
    request->_launchProfile = [aSession.profile copy] ?: @{};
    request.customShell = customShell ?: [ITAddressBookMgr customShellForProfile:request.launchProfile];
    return request;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p session=%@ canPrompt=%@ objectType=%@ serverConnection=%@ urlString=%@ allowURLSubs=%@ environment=%@ customShell=%@ oldCWD=%@ forceUseOldCWD=%@ command=%@ isUTF8=%@ substitutions=%@ windowController=%@>",
            NSStringFromClass(self.class),
            self,
            self.session,
            @(self.canPrompt),
            @(self.objectType),
            self.hasServerConnection ? @(self.xx_serverConnection.type) : @"none",
            self.urlString,
            @(self.allowURLSubs),
            self.environment,
            self.customShell,
            self.oldCWD,
            @(self.forceUseOldCWD),
            self.command,
            @(self.isUTF8),
            self.substitutions,
            self.windowController];
}

// -description includes the command line, environment, substitutions, URL, and
// working directory, all of which can carry secrets or private data. Use this
// for the always-on retrospective ring (RLog); keep -description for opt-in DLog.
- (NSString *)redactedDescription {
    return [NSString stringWithFormat:@"<%@: %p session=%@ canPrompt=%@ objectType=%@ serverConnection=%@ isUTF8=%@ command/env/url/cwd/substitutions=[redacted]>",
            NSStringFromClass(self.class),
            self,
            self.session,
            @(self.canPrompt),
            @(self.objectType),
            self.hasServerConnection ? @(self.xx_serverConnection.type) : @"none",
            @(self.isUTF8)];
}

@end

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

- (void)attachOrLaunchWithRequest:(iTermSessionAttachOrLaunchRequest *)request {
    if (request.submitted) {
        DLog(@"Ignoring a duplicate session launch request");
        return;
    }
    request.submitted = YES;
    RLog(@"attachOrLaunchWithRequest:%@", RLogRedact(request, request.redactedDescription));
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
