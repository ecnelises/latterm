//
//  TerminalFile.m
//  iTerm
//
//  Created by George Nachman on 1/5/14.
//
//

#import "TerminalFile.h"

#import "DebugLogging.h"
#import "FileTransferManager.h"
#import "NSSavePanel+iTerm.h"
#import "iTermWarning.h"

#import "iTerm2SharedARC-Swift.h"

NSString *const kTerminalFileShouldStopNotification = @"kTerminalFileShouldStopNotification";

@interface TerminalFile ()
@property(nonatomic, strong) TerminalDownloadWriter *writer;
@property(nonatomic, copy) NSString *lockedPath;
@property(nonatomic) BOOL allowReplacement;
@property(nonatomic) BOOL downloadEnded;
@property(nonatomic, copy) NSString *filename;  // No path, just a name.
@property(nonatomic, strong) NSString *error;
@end

@implementation TerminalFileDownload

// Only real downloads (not uploads, which share TerminalFile’s initializer) ask where to save.
- (BOOL)offersDownloadLocationPrompt {
    return YES;
}

@end

@implementation TerminalFile

- (instancetype)initWithName:(NSString *)name size:(NSInteger)size {
    return [self initWithName:name size:size window:nil];
}

- (instancetype)initWithName:(NSString *)name size:(NSInteger)size window:(NSWindow *)window {
    self = [super init];
    if (self) {
        if (!name) {
            // The sender didn’t provide a name, so we have no choice but to ask where to save.
            [self promptForLocalPathWithSuggestedName:nil];
        } else {
            _filename = [[name lastPathComponent] copy];
            if ([self offersDownloadLocationPrompt] && [self shouldPromptForDownloadLocationInWindow:window]) {
                [self promptForLocalPathWithSuggestedName:_filename];
            } else {
                NSString *directory = [self downloadsDirectory];
                NSString *candidate = [directory stringByAppendingPathComponent:_filename];
                const BOOL existed = self.isDownloading && [[NSFileManager defaultManager] fileExistsAtPath:candidate];
                _localPath = [[self finalDestinationForPath:_filename
                                       destinationDirectory:directory
                                                     prompt:YES] copy];
                // The original name is returned on a collision only after
                // the user has chosen Replace. A Keep Both path stays exclusive.
                _allowReplacement = existed && [_localPath isEqualToString:candidate];
            }
        }
        if (self.isDownloading && _localPath && ![TransferrableFile fileNameIsLocked:_localPath]) {
            _lockedPath = [_localPath copy];
            [TransferrableFile lockFileName:_lockedPath];
        }
        self.fileSize = size;
    }
    return self;
}

// Subclasses that represent actual downloads return YES to be offered a save-location choice.
- (BOOL)offersDownloadLocationPrompt {
    return NO;
}

// Asks the user whether to save downloads to the Downloads folder or to choose a destination.
// The choice is silenceable, so a user can make it permanent in either direction. The question is
// attached to `window` so it matches the terminal-initiated download confirmation.
- (BOOL)shouldPromptForDownloadLocationInWindow:(NSWindow *)window {
    const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:@"Where would you like to save this download?"
                                   actions:@[ @"Save to Downloads", @"Choose…" ]
                                 accessory:nil
                                identifier:@"NoSyncPromptForDownloadLocation"
                               silenceable:kiTermWarningTypePermanentlySilenceable
                                   heading:@"Save Terminal-Initiated Download"
                                    window:window];
    return selection == kiTermWarningSelection1;
}

// Runs a save panel anchored at the downloads directory and records the chosen path. Leaves
// _localPath nil if the user cancels, which -download treats as a canceled transfer.
//
// Unlike the "Save to Downloads" branch, the chosen path is used verbatim: we intentionally trust
// the user's explicit selection rather than running it through finalDestinationForPath:, which would
// rename it to "foo (1)" on collision. NSSavePanel already handles the replace-existing-file prompt
// for on-disk collisions. A second active download cannot claim the same path.
- (void)promptForLocalPathWithSuggestedName:(NSString *)suggestedName {
    NSSavePanel *panel = [NSSavePanel savePanel];

    NSString *path = [self downloadsDirectory];
    if (path) {
        NSURL *url = [NSURL fileURLWithPath:path];
        [NSSavePanel setDirectoryURL:url onceForID:@"TerminalFile" savePanel:panel];
    }
    panel.nameFieldStringValue = suggestedName ?: @"";

    if ([panel runModal] == NSModalResponseOK) {
        _localPath = [panel.URL.path copy];
        _filename = [[_localPath lastPathComponent] copy];
        _allowReplacement = [[NSFileManager defaultManager] fileExistsAtPath:_localPath];
    }
}

- (void)dealloc {
    if (_lockedPath) {
        [TransferrableFile unlockFileName:_lockedPath];
    }
}

#pragma mark - Overridden methods from superclass

- (void)didFailWithError:(NSString *)error {
    @synchronized (self) {
        [super didFailWithError:error];
        self.error = error;
    }
}

- (NSString *)displayName {
    return self.localPath ? [self.localPath lastPathComponent] : @"Unnamed file";
}

- (NSString *)shortName {
    return self.localPath ? [self.localPath lastPathComponent] : @"Unnamed file";
}

- (NSString *)subheading {
    return self.filename ?: @"Terminal download";
}

- (void)download {
    if (self.status != kTransferrableFileStatusUnstarted) {
        return;
    }
    self.status = kTransferrableFileStatusStarting;
    [[FileTransferManager sharedInstance] transferrableFileDidStartTransfer:self];
    if (self.status != kTransferrableFileStatusStarting) {
        return;
    }
    if (!_localPath) {
        // The save panel was cancelled before a writer was opened.
        [self endOfData];
        return;
    }
    if (!_lockedPath) {
        NSError *error = [NSError errorWithDomain:@"com.googlecode.iterm2.TerminalFile"
                                             code:1
                                         userInfo:@{ NSLocalizedDescriptionKey: @"Another download is using this location." }];
        [self finishDownloadWithError:error];
        return;
    }
    NSError *error = nil;
    _writer = [[TerminalDownloadWriter alloc] initWithDestinationPath:_lockedPath
                                                        expectedSize:self.fileSize
                                                    allowReplacement:_allowReplacement
                                                               error:&error];
    if (!_writer) {
        [self finishDownloadWithError:error];
    }
}

- (void)upload {
    assert(false);
}

- (void)stop {
    const TransferrableFileStatus status = self.status;
    if (_downloadEnded || status == kTransferrableFileStatusCancelling ||
        status == kTransferrableFileStatusCancelled ||
        status == kTransferrableFileStatusFinishedSuccessfully ||
        status == kTransferrableFileStatusFinishedWithError) {
        return;
    }
    self.status = kTransferrableFileStatusCancelling;
    [self discardDownload];
    [[FileTransferManager sharedInstance] transferrableFileWillStop:self];
    // The observer may synchronously call endOfData.
    [[NSNotificationCenter defaultCenter] postNotificationName:kTerminalFileShouldStopNotification
                                                        object:self];
}

- (NSString *)destination  {
    return self.localPath;
}

- (BOOL)isDownloading {
    return YES;
}

#pragma mark - APIs

- (BOOL)appendData:(NSString *)data {
    if (!_writer) {
        return YES;
    }
    NSError *error = nil;
    if (![_writer appendEncodedString:data error:&error]) {
        // The screen delegate reserves NO for its oversized-file warning.
        if (_writer.exceededDeclaredSize) {
            return NO;
        }
        [self finishDownloadWithError:error];
        return YES;
    }
    self.status = kTransferrableFileStatusTransferring;
    self.bytesTransferred = _writer.decodedLength;
    [[FileTransferManager sharedInstance] transferrableFileProgressDidChange:self];
    return YES;
}

- (NSInteger)length {
    return _writer.encodedLength;
}

- (void)endOfData {
    if (_downloadEnded) {
        return;
    }
    NSError *error = nil;
    if (_writer) {
        [_writer finishWithQuarantine:^BOOL(NSString *path) {
            return [self quarantine:path sourceURL:nil];
        } error:&error];
    }
    [self finishDownloadWithError:error];
}

- (void)finishDownloadWithError:(NSError *)error {
    if (_downloadEnded) {
        return;
    }
    _downloadEnded = YES;
    const BOOL cancelled = !_writer && !error;
    [self discardDownload];
    if (cancelled) {
        [[FileTransferManager sharedInstance] transferrableFileDidStopTransfer:self];
    } else {
        [[FileTransferManager sharedInstance] transferrableFile:self didFinishTransmissionWithError:error];
    }
}

- (void)discardDownload {
    [_writer cancel];
    NSString *unremovedPath = _writer.stagingPath;
    _writer = nil;
    if (_lockedPath) {
        [TransferrableFile unlockFileName:_lockedPath];
        _lockedPath = nil;
    }
    if (unremovedPath) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self failedToRemoveUnquarantinedFileAt:unremovedPath];
        });
    }
}

@end

@implementation TerminalFileUpload

- (BOOL)isDownloading {
    return NO;
}

- (void)upload {
    self.status = kTransferrableFileStatusTransferring;
    [[[FileTransferManager sharedInstance] files] addObject:self];
    [[FileTransferManager sharedInstance] transferrableFileDidStartTransfer:self];
}

- (void)endOfData {
    self.status = kTransferrableFileStatusCancelled;
    [[FileTransferManager sharedInstance] transferrableFileDidStopTransfer:self];
}

- (void)didUploadBytes:(NSInteger)count {
    self.bytesTransferred = count;
    if (count == self.fileSize) {
        [[FileTransferManager sharedInstance] transferrableFile:self didFinishTransmissionWithError:nil];
    } else {
        [[FileTransferManager sharedInstance] transferrableFileProgressDidChange:self];
    }
}

- (NSString *)finalDestinationForPath:(NSString *)originalBaseName
                 destinationDirectory:(NSString *)destinationDirectory
                               prompt:(BOOL)prompt {
    return originalBaseName;
}

@end
