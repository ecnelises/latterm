//
//  PTYSession+Private.h
//  iTerm2
//
//  Created by George Nachman on 12/27/21.
//
#import "PTYSession.h"

#import "PSMCachedTitle.h"
#import "SessionView.h"
#import "TerminalFile.h"
#import "TmuxController.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermColorMap.h"
#import "iTermComposerManager.h"
#import "iTermExpect.h"
#import "iTermObject.h"
#import "iTermSessionHotkeyController.h"

@interface PTYSession () <
PTYSessionBackgroundImageTarget,
PTYSessionBellOutput,
PTYSessionLaunchContext,
PTYSessionMouseReportingOutput,
SessionTitleTarget,
PTYSessionTerminalKeyModeTarget,
iTermHotKeyNavigableSession,
iTermImmutableColorMapDelegate,
iTermObject,
iTermSessionViewDelegate,
PSMPUAFontProvider,
iTermTmuxControllerSession> {
    // Changes are made in the main thread to this and it periodically copied to the mutation thread.
    iTermExpect *_expect;

    iTermComposerManager *_composerManager;
}

@property(nonatomic, retain) TerminalFileDownload *download;

// Time since reference date when last output was received. New output in a brief period after the
// session is resized is ignored to avoid making the spinner spin due to resizing.
@property(nonatomic) NSTimeInterval lastOutputIgnoringOutputAfterResizing;

// Time the window was last resized at.
@property(nonatomic) NSTimeInterval lastResize;
@property(atomic, assign) PTYSessionTmuxMode tmuxMode;
@property(nonatomic, readonly) NSString *lastDirectory;
@property(nonatomic, readonly) BOOL lastLocalDirectoryWasPushed;  // was lastLocalDirectory from shell integration?
@property(nonatomic, readonly) id<VT100RemoteHostReading> lastRemoteHost;  // last remote host at time of setting current directory
@property(nonatomic, strong) iTermSessionDirectoryTracker *directoryTracker;
@property(nonatomic, retain) NSColor *cursorGuideColor;
@property(nonatomic, assign) BOOL useActivePaneBorder;
@property(nonatomic, retain) NSColor *activePaneBorderColor;

@property(nonatomic, copy) NSString *guid;
@property(nonatomic, copy) NSString *stableID;
@property(nonatomic, copy) NSString *cookie;
@property(nonatomic, copy, nullable) NSDate *lastFocusReportDate;
@property(nonatomic) NSStringEncoding encoding;

@end
