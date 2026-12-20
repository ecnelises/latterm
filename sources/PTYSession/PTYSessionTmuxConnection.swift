import AppKit
import Synchronization

/// TaskNotifier owns the read descriptor after installation. Each pane has
/// its own serial writer so a full pipe cannot block unrelated panes.
final class PTYSessionTmuxPipe {
    private let writer: FileHandle
    private let queue = DispatchQueue(label: "com.iterm2.tmuxReadTask")

    init(installReader: (Int32) -> Void) throws {
        var fds = [Int32](repeating: -1, count: 2)
        guard Darwin.pipe(&fds) == 0 else { throw Self.lastError() }
        // A new pipe is blocking. Keep that backpressure on the write end,
        // but never block TaskNotifier while reading.
        let flags = fcntl(fds[0], F_GETFL)
        guard flags >= 0, fcntl(fds[0], F_SETFL, flags | O_NONBLOCK) == 0 else {
            let error = Self.lastError()
            close(fds[0])
            close(fds[1])
            throw error
        }
        writer = FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
        installReader(fds[0])
    }

    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    func write(_ data: Data) {
        queue.async { [weak writer] in
            do {
                try writer?.write(contentsOf: data)
            } catch {
                DLog("\(error) while writing to tmux pipe")
            }
        }
    }
}

extension PTYSession {
    @objc func tmuxWindowTitleDidChange() {
        swiftState.tmuxMonitorCoordinator.tmuxForegroundJobMonitor()?.updateOnce()
    }

    @objc func tmuxDetach() {
        guard isTmuxGateway else { return }
        printTmuxMessage("Detaching...")
        swiftState.tmuxState.gateway?.detach()
    }

    @objc func forceTmuxDetach() {
        guard let owner = tmuxGateway, let dcsID = owner.swiftState.tmuxState.gateway?.dcsID else { return }
        owner.printTmuxMessage("Exiting tmux mode, but tmux client may still be running.")
        owner.tmuxHostDisconnected(dcsID)
    }

    @MainActor fileprivate func applyTmuxMode(_ mode: PTYSessionTmuxMode, directoryTracker: iTermSessionDirectoryTracker) {
        let client = mode == TMUX_CLIENT
        guard !client || !exited else { return }
        resetMode()
        let controller = tmuxController
        screen.performBlock(joinedThreads: { terminal, _, _ in
            terminal?.tmuxMode = client
            if client { terminal?.termType = controller?.defaultTerminal ?? "screen" }
        })
        if client {
            requestTmuxProcessID()
            let monitors = swiftState.tmuxMonitorCoordinator
            monitors.installTmuxStatusBarMonitor()
            monitors.installTmuxTitleMonitor()
            monitors.installTmuxForegroundJobMonitor()
            monitors.installOtherTmuxMonitors()
            if let controller { directoryTracker.switchToTmuxPoller(tmuxController: controller) }
            sendTmuxPaneColors(foreground: true, background: true)
            if let gateway = tmuxGateway {
                let source = iTermCPUUtilization.instance(forSessionID: gateway.guid)
                iTermCPUUtilization.instance(forSessionID: guid).publisher = source.publisher
            }
        }
        let role = client ? "client" : (mode == TMUX_GATEWAY ? "gateway" : nil)
        genericScope.setValue(role, forVariableNamed: iTermVariableKeySessionTmuxRole)
    }

    @objc(sendTmuxPaneForeground:background:)
    func sendTmuxPaneColors(foreground: Bool, background: Bool) {
        guard isTmuxClient, let tmuxController, let map = textview?.colorMap else { return }
        // OSC 10 and 11 report the pane’s foreground and background.
        let fg = foreground ? map.color(forKey: kColorMapForeground) : nil
        let bg = background ? map.color(forKey: kColorMapBackground) : nil
        var reports = [Data]()
        screen.performBlock(joinedThreads: { terminal, _, _ in
            guard let output = terminal?.output else { return }
            if let fg, let data = output.report(fg, at: 10, prefix: "") { reports.append(data) }
            if let bg, let data = output.report(bg, at: 11, prefix: "") { reports.append(data) }
        })
        for report in reports { tmuxController.sendReport(report, pane: tmuxPane) }
    }

    private func requestTmuxProcessID() {
        guard let controller = tmuxController, controller.serverIsLocal else { return }
        let target = PTYSessionTmuxMonitorCoordinator.paneTargetString(for: tmuxPane)
        let command = "display-message -t '\(target)' -p '#{pane_pid}'"
        DLog("Request pane PID with command \(command)")
        controller.gateway?.sendCommand(command, responseTarget: self, responseSelector: #selector(didFetchTmuxPid(_:)),
                                       responseObject: nil, flags: kTmuxGatewayCommandOptions.tmuxGatewayCommandShouldTolerateErrors.rawValue)
    }

    @objc private func didFetchTmuxPid(_ text: String?) {
        guard !exited, isTmuxClient, tmuxController?.serverIsLocal == true,
              let value = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              let pid = Int32(value), pid > 0 else { return }
        shell.tmuxClientProcessID = NSNumber(value: pid)
        updateTitles()
    }

    static func preferredTmuxClientName(host: VT100RemoteHostReading?, title: String?) -> String {
        if let host { return host.usernameAndHostname() }
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        return "tmux"
    }

    @objc(openTmuxGateway:)
    func openTmuxGateway(_ dcsID: String) -> TmuxController? {
        // Interrupt a shell before any possible newline. Wait for the first
        // %end or %error before sending commands, starting with a phony one.
        writeToPTY("\u{03}", encoding: String.Encoding.utf8.rawValue, forceEncoding: false,
                   canBroadcast: false, reporting: false)
        let clientName = Self.preferredTmuxClientName(host: currentHost, title: nameController.presentationSessionTitle)
        setSessionTmuxMode(TMUX_GATEWAY)
        let state = swiftState.tmuxState
        guard let gateway = TmuxGateway(delegate: self, dcsID: dcsID) else {
            setSessionTmuxMode(TMUX_NONE)
            return nil
        }
        state.gateway = gateway
        if iTermProfilePreferences.bool(forKey: KEY_TMUX_NEWLINE, inProfile: justProfile) { gateway.newline = "\n" }
        let useTmuxProfile = iTermPreferences.useTmuxProfile()
        let model = useTmuxProfile || !isDivorced ? ProfileModel.sharedInstance() : ProfileModel.sessionsInstance()
        let profile = useTmuxProfile ? model?.tmuxProfile() : self.profile
        state.haveKickedOffTmux = false
        guard let controller = TmuxController(gateway: gateway, clientName: clientName,
                                              profile: profile, profileModel: model) else {
            state.gateway = nil
            setSessionTmuxMode(TMUX_NONE)
            return nil
        }
        genericScope.setValue(controller.clientName, forVariableNamed: iTermVariableKeySessionTmuxClientName)
        controller.ambiguousIsDoubleWidth = treatAmbiguousWidthAsDoubleWidth
        controller.unicodeVersion = swiftState.terminalPolicyCoordinator.unicodeVersion
        for line in ["** tmux mode started **", "", "Command Menu", "----------------------------",
                     "esc    Detach cleanly.", "  X    Force-quit tmux mode.",
                     "  L    Toggle logging.", "  C    Run tmux command."] {
            printTmuxMessage(line)
        }
        state.hideAfterTmuxWindowOpens = iTermPreferences.bool(forKey: kPreferenceKeyAutoHideTmuxClientSession)
        if state.hideAfterTmuxWindowOpens { controller.initialWindowHint = view?.window?.frame ?? .zero }
        return controller
    }
}

@objc final class PTYSessionTmuxState: NSObject {
    // The task thread reads the role. Only protect the snapshot, never the
    // screen mutation or callbacks performed while changing it.
    private let role = Synchronization.Mutex(TMUX_NONE)
    @objc var mode: PTYSessionTmuxMode { role.withLock { $0 } }
    @objc var gateway: TmuxGateway?
    @objc private(set) var paused = false
    @objc var hideAfterTmuxWindowOpens = false
    @objc var tmuxWindowClosingByClientRequest = false
    var haveKickedOffTmux = false
    var tmuxSecureLogging = false
    var ttlTracker = PTYSessionTmuxTTLTracker()
    private(set) var pipe: PTYSessionTmuxPipe?
    private var transitionID: UInt = 0
    private var pauseID: UInt = 0

    func setPaused(_ paused: Bool) {
        self.paused = paused
        pauseID &+= 1
    }

    /// A delayed unpause belongs to one pause notification. If the user
    /// resumed and paused again, the earlier timer must leave it alone.
    func automaticUnpause(for session: PTYSession) -> () -> Void {
        let id = pauseID
        return { [weak self, weak session] in
            guard let self, self.paused, self.pauseID == id else { return }
            session?.setTmuxPaused(false, allowAutomaticUnpause: true)
        }
    }

    @objc(transitionToMode:session:directoryTracker:)
    func transition(to mode: PTYSessionTmuxMode, session: PTYSession, directoryTracker: iTermSessionDirectoryTracker) {
        role.withLock { $0 = mode }
        transitionID &+= 1
        let id = transitionID
        switch mode {
        case TMUX_GATEWAY:
            session.screen.performBlock(joinedThreads: { _, state, _ in state.isTmuxGateway = true })
        case TMUX_NONE:
            // A detach may be a paused side effect; it cannot join the screen.
            session.screen.mutateAsynchronously { [weak self] _, state, _ in
                if self?.mode != TMUX_GATEWAY { state.isTmuxGateway = false }
            }
            setPaused(false)
            ttlTracker.reset()
            // Keep the writer alive until PTYSession releases the task. Its
            // read descriptor may still be registered with TaskNotifier.
        case TMUX_CLIENT:
            if pipe == nil {
                do {
                    pipe = try PTYSessionTmuxPipe { session.shell.readOnlyFileDescriptor = $0 }
                } catch {
                    let message = "Failed to create pipe: \(error.localizedDescription)"
                    DLog(message)
                    session.screen.mutateAsynchronously { _, state, _ in state.appendString(atCursor: message) }
                }
            }
        default:
            it_assert(false, "Unknown tmux mode")
            return
        }
        DispatchQueue.main.async { [weak session, weak self] in
            guard let self, let session, self.transitionID == id else { return }
            session.applyTmuxMode(mode, directoryTracker: directoryTracker)
        }
    }
}
