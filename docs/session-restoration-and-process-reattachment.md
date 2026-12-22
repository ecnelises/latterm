# Session Restoration and Process Reattachment

Latterm can restore a pane’s layout and scrollback even when its process
has exited. To resume a live job, it also needs a connection to the child
process owned by the multiserver daemon.

## The problem

During startup, Latterm needs to find surviving jobs without holding up
every pane in a window. It sends a *partial attachment* request for each
eligible pane before creating the sessions in that window.

The multiserver reports which children survived. The app keeps each reply
with the job manager and queue used to obtain it. Once a pane exists, its
`PTYTask` can take over that manager and finish attaching.

Originally, restoration waited synchronously for the daemon. An unhealthy
daemon could stall startup indefinitely. Commit `3dd3c5672` introduced
partial attachment, and `6692315a2` added orphan adoption for late replies.

## The two-phase attach

Attaching a session to a surviving process is split into two halves:

| Phase | When | What it does | Needs a `PTYSession`? |
|-------|------|--------------|-----------------------|
| **Partial attach** | Before creating the window’s sessions | Connect to the daemon, ask whether the child PID is still alive, keep the connection and the answer | No |
| **Finish attach** | After the session is created | Register the process with the task system and wire up its file descriptors to the new session | Yes |

The window can stop waiting for replies at its deadline. A tab that misses
the deadline can still contribute jobs to orphan adoption. The deadline
applies only to the asynchronous batch. See “Synchronous opening and Undo
Close” for the separate path used by a live session inside a replay.

### `iTermPartialAttachment`

The result of a partial attach is parked in an `iTermPartialAttachment`, a small
container holding everything the finish phase will need:

```objc
@protocol iTermPartialAttachment
@property (nonatomic, strong) id<iTermJobManagerPartialResult> partialResult;
@property (nonatomic, strong) id<iTermJobManager> jobManager;
@property (nonatomic, strong) dispatch_queue_t queue;
@end
```

- `jobManager` + `queue` - the live `iTermMultiServerJobManager` and its serial
  queue: the established connection to the daemon for that child.
- `partialResult` (an `iTermMultiServerJobManagerPartialAttachment`) - the facts
  learned by reaching the daemon: `attached` (did the child exist),
  `shouldRegister` (exists and has not terminated), `pid`, and a `brokenPipe`
  flag.

`iTermPartialAttachment` is **not** related to screen-content attachments
(images, URLs, ScreenChar arrays). It is purely about process reattachment.

**Key files:** `sources/Tasks/PTYTask.h` (protocol),
`sources/SessionCreation/SessionRestorationAttachments.swift` (creation and completion),
`sources/Tasks/iTermMultiServerJobManager.m` (`partialResult` implementation,
`asyncPartialAttachToServer:withProcessID:completion:`, `finishAttaching:task:`).

## The restoration flow

The default SQLite restoration path separates window creation from loading
its panes. There are two callbacks to distinguish. The first returns a bare
window to the application delegate. The second completes restoration of the
database record and lets the driver satisfy the pending AppKit callback.

1. Validate the saved tab layouts and session identifiers.
2. Create the empty window and return it to the application delegate.
3. Request partial attachments keyed by the saved server identifiers.
4. Collect complete tabs until the window deadline.
5. Build the views and sessions using the available replies.

### Steps 1 and 2. Validate the layout and create an empty window

`+[PseudoTerminal bareTerminalWithArrangement:forceOpeningHotKeyWindow:restoring:]`
sets up the frame, geometry and hotkey handling. Two paths call it.

- During startup, `PseudoTerminalRestorer.swift` validates the arrangement
  with `TerminalWindowTabRestoration` before creating a window with
  `restoring:YES`. In `iTermApplicationDelegate.m`, the completion handler for
  `restorableStateRestoreWithRecord:identifier:completion:` starts
  `asyncRestoreState:timeout:completion:`.
- When opening a saved arrangement or undoing a window close,
  `TerminalWindowRestorationCoordinator.window(arrangement:named:sessions:forceOpeningHotKeyWindow:)`
  uses `restoring:NO` and passes `partialAttachments:nil` to `loadArrangement`.

### Step 3. Collect daemon replies

`TerminalWindowTabRestoration` checks the layout and rejects duplicate session
identifiers before opening jobs. `SessionRestorationAttachments.swift` walks
the saved dictionaries with `PTYTab.visitSessionLeaves`. Each eligible leaf
starts a partial attachment through `iTermMultiServerJobManager`. Archives,
tmux panes, replay wrappers and legacy single-server records skip this phase.

### Step 4. Enforce the deadline

A `RestorationAttachmentBatch` collects replies for each tab. The window gets
a tab’s results only when all its panes have replied. The window batch finishes
once, when all tabs are ready or `timeoutForDaemonAttachment` expires
(default **10 seconds**). If one pane is slow, even the replies already
collected for its tab remain in the tab batch. When a late tab completes,
its results go to `iTermOrphanServerAdopter`. Closing the window or replacing
its pending restoration also redirects unused connections to the adopter.

### Step 5. Choose the source of each pane

`PTYTabRestoration` in `PTYTab+Arrangement.swift` pairs the saved panes with
their views in split order. For each new session,
`PTYSessionRestoration` makes the following decisions in order.

1. An archive shows saved output. Its nested sessions inherit archive mode.
   Closing the snapshot skips the short-lived job warning.
2. A tmux pane belongs to its controller. A replay wrapper restores its live
   session separately. Neither wrapper launches a local command.
3. A successful attachment takes over the surviving job. The task reuses the
   manager and serial queue from the partial reply. Only the `attached` bit
   confirms success.
4. A restartable session with relaunch inhibited stays exited.
5. Otherwise `SessionLaunchOperation` resolves the command and directory.
   `PTYSessionProcessLaunch.swift` starts logging and launches the job. Only
   success on the current task permits initial input. A callback from a
   replaced task cannot complete the replacement’s startup.

For an ordinary pane, scrollback registered under the session GUID takes
precedence over embedded contents. An archive uses its own embedded contents.

## Relationship to macOS state restoration

With the default settings, AppKit and Latterm use a window GUID to match
a system restoration request to a window stored in Latterm’s database.

### Registration and encoding

Every terminal window opts into restoration and names `PseudoTerminalRestorer` as
its restoration class:

```objc
[[self window] setRestorable:YES];
[[self window] setRestorationClass:[PseudoTerminalRestorer class]];
```

On the encode side, `-[PseudoTerminal window:willEncodeRestorableState:]` runs
when macOS asks a window to serialize itself. With `storeStateInSqlite` (the
default) it writes only the window's GUID into the system coder
(`iTermWindowStateKeyGUID`) and keeps the real arrangement in Latterm’s own
database. Otherwise it stores the full arrangement into the coder under
`kTerminalWindowStateRestorationWindowArrangementKey` (`ptyarrangement`) via
`iTermWindowImpl.m` in `encodeRestorableStateWithCoder:`.

### Two restoration systems

- **macOS `NSWindowRestoration`** - at launch the system calls
  `+[PseudoTerminalRestorer restoreWindowWithIdentifier:state:completionHandler:]`
  for each window it remembers. That forwards internally to
  `...pseudoTerminalState:system:completionHandler:` with `system:YES`.
- **`iTermRestorableStateController`** - Latterm’s own SQLite-backed controller,
  on by default (`useRestorableStateController`). It holds the actual window
  state, including large scrollback via a `largeContentProvider`, and is what
  drives the async partial-attachment flow.

### How the system path is intercepted

At startup Latterm sets `ignoreSystemWindowRestoration` to match
`useRestorableStateController`. When enabled, the restorer stores AppKit’s
`system:YES` callback under the window GUID via
`setSystemRestorationCallback:windowIdentifier:`. If the coder has no GUID,
the restorer immediately completes that request with a nil window.

### Completing the database record and the AppKit callback

`iTermRestorableStateDriver` requests each saved window. The application
delegate calls `PseudoTerminalRestorer` with `system:NO`, which bypasses
the interception above. For an ordinary window the restorer calls the
delegate’s completion handler as soon as the bare window is ready. During
a native fullscreen transition it retains the controller and pauses
`WindowRestorationQueue` until `didEnterLionFullscreen` registers the window
and resumes the queue.

The delegate completes the database record after `asyncRestoreState`
finishes. The driver then removes and invokes the matching AppKit callback
with the restored window so macOS can place it on its Space. The controller
resolves any unmatched callbacks with a nil window in
`invokeRemainingCompletionBlocksAsFailure`.

`WindowRestorationQueue.deliverCompletions` waits for both the window queue
and the database restoration to finish. The post-restoration block restores
buried sessions and reconstructs ready workgroups before scanning for orphaned
jobs. This gives workgroup peers a chance to reclaim their processes first.

### Precedence and opt-outs

Before any of the above, the restorer bails early in several cases
(`PseudoTerminalRestorer.swift`):

- compare-rendering mode and unit tests complete
  with a `nil` window.
- `kPreferenceKeyOpenArrangementAtStartup`: restoration is aborted (complete
  `nil`), the arrangement's sessions are registered, and the saved default
  arrangement is opened instead (`iTermController.loadWindowArrangementWithName:`).
  The startup arrangement wins over restoration.
- `kPreferenceKeyOpenNoWindowsAtStartup`: abort and open nothing.

Above all of this, the OS-level "Close windows when quitting an app"
(`NSQuitAlwaysKeepsWindows`) still governs whether macOS attempts restoration at
all.

**Key files:** `sources/TerminalView/PseudoTerminalRestorer.swift`
(`restoreWindowWithIdentifier:pseudoTerminalState:system:completionHandler:`,
`WindowRestorationQueue`,
`runQueuedBlocks`, `deliverCompletions`),
`sources/StateRestoration/iTermRestorableStateController.m`
(`setSystemRestorationCallback:windowIdentifier:`,
`invokeRemainingCompletionBlocksAsFailure`),
`sources/StateRestoration/iTermRestorableStateDriver.m`
(`restoreWithSystemCallbacks:ready:completion:`),
`sources/TerminalView/PseudoTerminal.m` (`setRestorationClass:`,
`window:willEncodeRestorableState:`), `sources/TerminalView/iTermWindowImpl.m`
(`encodeRestorableStateWithCoder:`),
`sources/AppKit/iTermApplicationDelegate.m` (sets `ignoreSystemWindowRestoration`,
calls the restorer with `system:NO`, sets the post-restoration block).

## Synchronous opening and Undo Close

A missing multiserver entry in a completed batch is final for that restore.
Even an empty dictionary suppresses a second synchronous attempt. With a nil
batch, a saved arrangement can try a synchronous connection. Legacy
single-server records use their saved PID.

A replay wrapper in `PTYSession.m` passes `partialAttachments:nil` when
restoring its embedded live session. Outside archive mode, this can reach
the synchronous `iTermMultiServerJobManager.attachToServer:withProcessID:task:`.
Its `dispatch_group_wait` uses `DISPATCH_TIME_FOREVER`, so the window’s
batch deadline does not bound this wait.

Undo Close takes a separate path. The session pauses I/O and retains its view
until the profile’s undo timer expires. `SessionCloseHistory` groups the panes
of a closed tab or window under one menu entry. Each timer removes only its own
pane. The last expiry removes the menu entry. A shutdown pass takes a snapshot
of the remaining tasks because stopping them can change the history.

Reviving cancels the timer and resumes the same task. When the saved split
tree still matches, the session and view return together. If a pane expired
or the user changed the splits, surviving unplaced sessions open separately.
An incomplete undo map never authorizes a fresh launch. An explicit restart
replaces the task while preserving the stable session identifier.

## Orphan adoption

A surviving daemon child is *orphaned* when it is not claimed by any restored
session. Rather than leave such a process running with no window attached to it,
Latterm adopts it into a freshly created session so the user can get back to it.
There are two distinct paths into adoption, both handled by
`iTermOrphanServerAdopter` and both funneling through the same delegate hooks on
`iTermApplicationDelegate`.

### Path 1: late partial attachments (the restore timeout fallback)

The window’s timeout handler forwards late tab batches to
`iTermOrphanServerAdopter.adoptPartialAttachments:`. Each reply goes to
`orphanServerAdopterOpenSessionForPartialAttachment:inWindow:completion:`.
The reply can describe a failed lookup. `SessionLaunchOperation` checks
the `attached` flag before reporting success. Only a child that is still
running can be registered for I/O.

### Path 2: the filesystem sweep for fully-orphaned servers

This catches processes whose owning session was never restored at all, for any
reason: the window was closed without saving, Latterm crashed, the arrangement
did not include the session, or a daemon outlived the app entirely.

At construction, `iTermOrphanServerAdopter` asynchronously scans the filesystem
for live server sockets:

- **Mono-servers** (the legacy one-process-per-server model) -
  `iTermOrphanServerAdopterFindMonoServers` looks in the file-descriptor
  directory for sockets matching the socket-name prefix.
- **Multi-servers** (the daemon model) -
  `iTermOrphanServerAdopterFindMultiServers` looks in Application Support for
  `iterm2-daemon-*.socket` (plus a transitional legacy glob).

The application delegate starts the sweep only when
`numberOfDecodesPending == 0`. If any window is still decoding, the delegate
rechecks this condition on `iTermDidDecodeWindowRestorableStateNotification`.
The adopter’s `openWindowWithOrphansWithCompletion:` waits for socket discovery
to finish, then connects to the servers. For each multiserver, it offers the
connection’s `unattachedChildren` to
`orphanServerAdopterOpenSessionForConnection:inWindow:completion:`.

### What an adopted session looks like

Both paths request a new tab with the default profile through
`iTermSessionLauncher` using `makeKey:NO` and `canActivate:NO`. The delegate
calls `showOrphanAnnouncement` on the session. Adoption can recover a live
job without its original scrollback, name or split geometry.

The adopter keeps a weak reference to the first session’s window. It reuses
that window for later adoptions while the window is available.

**Key files:** `sources/Tasks/iTermOrphanServerAdopter.m`
(`adoptPartialAttachments:`, `openWindowWithOrphansWithCompletion:`,
`adoptMonoServerOrphanWithPath:completion:`,
`enqueueAdoptionsOfMultiServerOrphansWithPath:completion:`,
`didEstablishMultiserverConnection:socketNumber:state:completion:`),
`sources/AppKit/iTermApplicationDelegate.m`
(`orphanServerAdopterOpenSessionForConnection:inWindow:completion:`,
`orphanServerAdopterOpenSessionForPartialAttachment:inWindow:completion:`, and
the post-restoration completion block that triggers the sweep).

## Verification

- `iTermSessionRestorationTests` exercises the batch deadline, orphan handoff,
  saved directory and source selection.
- `TerminalWindowRestorationCoordinatorTests` covers expired panes, malformed
  layouts, archive windows and stale callbacks.
- `SessionLaunchOperationTests` checks repeated callbacks and attachment results.
- `PTYSessionEndActionTests.testUndoKeepsTheLiveJobAndOnlyRestartReplacesIt`
  launches Bash, verifies an outstanding read survives Undo Close, then checks
  that an explicit restart replaces the process.
