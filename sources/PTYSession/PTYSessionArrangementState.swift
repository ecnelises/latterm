import AppKit

/// Presentation state shared by saved arrangements, archives and crash recovery.
@objc final class PTYSessionArrangementState: NSObject {
    enum Key {
        static let name = "Name Controller State"
        static let activity = "Last Activity Ordinal"
        static let variables = "Variables"
        static let clippings = "Clippings"
        static let archive = "Clippings Archive"
        static let archiveIndex = "Clippings View Index"
        static let visible = "Clippings Visible"
        static let autoSend = "Auto Send Clippings When Idle"
        static let autoReview = "Auto Request Review When Idle"
        static let prompt = "Code Review Last Prompt"
        static let columns = "Columns"
        static let rows = "Rows"
        static let hotkey = "Session Hotkey"
        static let tmuxHistory = "Tmux History"
        static let tmuxAltHistory = "Tmux AltHistory"
        static let tmuxState = "Tmux State"
        static let filter = "Filter"
        static let channelID = "Channel ID"
        static let timestampBaseline = "Timestamp Baseline"
        static let commands = "Commands"
        static let aps = "Automatic Profile Switching"
        static let sshState = "SSH State"
        static let cursorTypeOverride = "Cursor Type Override"
        static let tabStatus = "Tab Status"
        static let sessionNote = "Session Note"
        static let alertOnNextMark = "Alert on Next Mark"
        static let locked = "Locked"
        static let cursorGuide = "Cursor Guide"
        static let selection = "Selection"
        static let pendingJumps = "Pending Jumps"
        static let shortLivedSingleUse = "Short Lived Single Use"
        static let hostnameToShell = "Hostname to Shell"
        static let reusableCookie = "Reusable Cookie"
        static let conductorDCSID = "Conductor DCS ID"
        static let conductorTree = "Conductor Parser Tree"
        static let shellIntegrationEverUsedDeprecated = "Shell Integration Ever Used"
        static let shouldExpectPromptMarks = "Should Expect Prompt Marks"
    }

    struct ServerRestorationFields: Equatable {
        let serverPID: NSNumber?
        let serverDict: NSDictionary?
        let tty: String?
    }

    struct TmuxGatewayFields: Equatable {
        let sessionID: Int32
        let sessionName: String
        let dcsID: String?
    }

    static func serverRestorationFields(
        includeContents: Bool,
        isTmuxClient: Bool,
        runJobsInServers: Bool,
        isRestorationPossible: Bool,
        restorationIdentifier: Any?,
        tty: String?
    ) -> ServerRestorationFields {
        guard includeContents, !isTmuxClient, runJobsInServers, isRestorationPossible else {
            return ServerRestorationFields(serverPID: nil, serverDict: nil, tty: nil)
        }
        let pid = restorationIdentifier as? NSNumber
        let dict = pid == nil ? (restorationIdentifier as? NSDictionary) : nil
        return ServerRestorationFields(serverPID: pid, serverDict: dict, tty: tty)
    }

    static func tmuxGatewayFields(
        includeContents: Bool,
        tmuxMode: PTYSessionTmuxMode,
        sessionName: String?,
        sessionID: Int32,
        dcsID: String?
    ) -> TmuxGatewayFields? {
        guard includeContents, tmuxMode == TMUX_GATEWAY, let sessionName else {
            return nil
        }
        return TmuxGatewayFields(sessionID: sessionID, sessionName: sessionName, dcsID: dcsID)
    }

    static func shouldExpectPromptMarks(in arrangement: NSDictionary) -> Bool {
        if let legacy = arrangement[Key.shellIntegrationEverUsedDeprecated] as? NSNumber {
            return legacy.boolValue
        }
        return (arrangement[Key.shouldExpectPromptMarks] as? NSNumber)?.boolValue ?? false
    }

    static func hasBrokenArrangementProfile(in arrangement: NSDictionary) -> Bool {
        guard let profile = arrangement[SESSION_ARRANGEMENT_BOOKMARK] as? NSDictionary else {
            return false
        }
        return profile[KEY_NAME] == nil || profile[KEY_GUID] == nil
    }

    static func savedGridSize(from arrangement: NSDictionary) -> VT100GridSize {
        let columns = max(1, (arrangement[Key.columns] as? NSNumber)?.int32Value ?? 0)
        let rows = max(1, (arrangement[Key.rows] as? NSNumber)?.int32Value ?? 0)
        return VT100GridSizeMake(columns, rows)
    }

    static func shouldRegisterWorkgroupRestoration(workgroupState: Any?, isArchive: Bool) -> Bool {
        return (workgroupState as? [AnyHashable: Any]) != nil && !isArchive
    }

    static func reconnectionInfos(from arrangement: NSDictionary) -> [SSHReconnectionInfoObjC]? {
        guard arrangement[Key.pendingJumps] != nil else {
            return nil
        }
        guard let array = arrangement[Key.pendingJumps] as? [Any] else {
            return []
        }
        return array.compactMap { ($0 as? Data).flatMap(SSHReconnectionInfoObjC.init(serialized:)) }
    }

    @objc(arrangementForChannelID:profile:workingDirectory:size:)
    static func arrangement(
        forChannelID channelID: String,
        profile: [AnyHashable: Any],
        workingDirectory: String?,
        size: VT100GridSize
    ) -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [
            Key.columns: size.width,
            Key.rows: size.height,
            SESSION_ARRANGEMENT_BOOKMARK: profile,
            Key.channelID: channelID
        ]
        if let workingDirectory {
            result[SESSION_ARRANGEMENT_WORKING_DIRECTORY] = workingDirectory
        }
        return result
    }

    @MainActor
    @objc(encodeArrangementOfSession:includeContents:encoder:replacementProfile:saveProgram:pendingJumps:options:)
    static func encodeArrangement(
        of session: PTYSession,
        includeContents: Bool,
        encoder: iTermEncoderAdapter,
        replacementProfile: [AnyHashable: Any]?,
        saveProgram: Bool,
        pendingJumps: [SSHReconnectionInfoObjC]?,
        options: NSDictionary?
    ) -> Bool {
        DLog("Construct arrangement for session \(session) with includeContents=\(includeContents)")
        let activeFilter = session.swiftState.findCoordinator.currentFilter
        if let activeFilter, !activeFilter.isEmpty, let liveSession = session.live {
            DLog("Encode live session because this one is filtered.")
            let ok = liveSession.encodeArrangement(withContents: includeContents, encoder: encoder)
            if ok && includeContents {
                encoder.setObject(activeFilter, forKey: Key.filter)
            }
            return ok
        }
        let screen = session.screen
        encoder.setObject(NSNumber(value: screen.width()), forKey: Key.columns)
        encoder.setObject(NSNumber(value: screen.height()), forKey: Key.rows)
        encoder.setObject(replacementProfile ?? session.profile, forKey: SESSION_ARRANGEMENT_BOOKMARK)

        if let substitutions = session.swiftState.launchProgram?.substitutions {
            encoder.setObject(substitutions, forKey: SESSION_ARRANGEMENT_SUBSTITUTIONS)
        }
        if saveProgram,
           let descriptor = PTYSessionArrangementProgram.encode(
               command: session.swiftState.launchProgram?.command,
               customShell: session.swiftState.launchProgram?.customShell
           ) {
            encoder.setObject(descriptor, forKey: SESSION_ARRANGEMENT_PROGRAM)
        }
        if let pendingJumps {
            encoder.setObject(pendingJumps.map(\.serialized), forKey: Key.pendingJumps)
        }
        if includeContents {
            session.encodeKeyLabels(into: encoder)
            encoder.setObject(session.environment ?? [:], forKey: SESSION_ARRANGEMENT_ENVIRONMENT)
        }
        encoder.setObject(
            NSNumber(value: session.swiftState.launchProgram?.utf8?.boolValue ?? false),
            forKey: SESSION_ARRANGEMENT_IS_UTF_8
        )
        encoder.setObject(NSNumber(value: session.shortLivedSingleUse), forKey: Key.shortLivedSingleUse)
        if let hostnameToShell = session.hostnameToShell, includeContents {
            encoder.setObject(hostnameToShell.copy(), forKey: Key.hostnameToShell)
        }
        if let shortcutDictionary = session.arrangementSessionHotkeyDictionary() {
            encoder.setObject(shortcutDictionary, forKey: Key.hotkey)
        }

        encodeName(of: session, with: encoder)
        if includeContents {
            var numberOfLinesDropped: Int32 = 0
            let unlimited = (options?[PTYSessionArrangementOptionsUnlimitedHistory] as? NSNumber)?.boolValue ?? false
            encoder.encodeDictionary(
                withKey: SESSION_ARRANGEMENT_CONTENTS,
                generation: iTermGenerationAlwaysEncode
            ) { subEncoder in
                return screen.encodeContents(
                    subEncoder,
                    linesDropped: &numberOfLinesDropped,
                    unlimited: unlimited
                )
            }
            encodeVariables(session.variables, with: encoder)
            encoder.setObject(NSNumber(value: session.alertOnNextMark), forKey: Key.alertOnNextMark)
            encoder.setObject(NSNumber(value: session.locked), forKey: Key.locked)
            encoder.setObject(
                NSNumber(value: session.textview?.highlightCursorLine ?? false),
                forKey: Key.cursorGuide
            )
            encoder.setObject(session.cursorTypeOverride, forKey: Key.cursorTypeOverride)
            let selectionDict = session.textview?.selection.dictionaryValue(
                withYOffset: -numberOfLinesDropped,
                totalScrollbackOverflow: screen.totalScrollbackOverflow()
            )
            encoder.setObject(selectionDict, forKey: Key.selection)
            encoder.setObject(session.automaticProfileSwitcher.savedState(), forKey: Key.aps)
            encoder.setObject(NSNumber(value: session.arrangementSSHState), forKey: Key.sshState)
            if let conductor = session.conductor, let json = conductor.jsonValue {
                encoder.setObject(json, forKey: SESSION_ARRANGEMENT_CONDUCTOR)
            }
            encoder.setObject(
                NSNumber(value: session.textview?.timestampBaseline ?? 0),
                forKey: Key.timestampBaseline
            )
        } else if session.conductor != nil,
                  (session.profile?[KEY_CUSTOM_COMMAND] as? String) == kProfilePreferenceCommandTypeSSHValue {
            let serialized = session.sshCommandLineSequence?.map(\.serialized)
            encoder.setObject(serialized, forKey: Key.pendingJumps)
        }

        encoder.setObject(session.guid, forKey: SESSION_ARRANGEMENT_GUID)
        encoder.setObject(session.stableID, forKey: SESSION_ARRANGEMENT_STABLE_ID)
        encodeActivity(of: session, with: encoder)
        if let liveSession = session.live, includeContents, !session.hasInstantReplay {
            encoder.encodeDictionary(
                withKey: SESSION_ARRANGEMENT_LIVE_SESSION,
                generation: iTermGenerationAlwaysEncode
            ) { subEncoder in
                return liveSession.encodeArrangement(withContents: includeContents, encoder: subEncoder)
            }
        }

        let isTmuxClient = session.isTmuxClient
        DLog("self.isTmuxClient=\(isTmuxClient)")
        let serverFields = serverRestorationFields(
            includeContents: includeContents,
            isTmuxClient: isTmuxClient,
            runJobsInServers: iTermAdvancedSettingsModel.runJobsInServers(),
            isRestorationPossible: session.shell.isSessionRestorationPossible,
            restorationIdentifier: session.shell.sessionRestorationIdentifier,
            tty: session.tty
        )
        if let serverPID = serverFields.serverPID {
            encoder.setObject(serverPID, forKey: SESSION_ARRANGEMENT_SERVER_PID)
        } else if let serverDict = serverFields.serverDict {
            encoder.setObject(serverDict, forKey: SESSION_ARRANGEMENT_SERVER_DICT)
        }
        if let tty = serverFields.tty {
            encoder.setObject(tty, forKey: SESSION_ARRANGEMENT_TTY)
        }

        if includeContents {
            encoder.setObject(session.swiftState.logging.activePath, forKey: SESSION_ARRANGEMENT_AUTOLOG_FILENAME)
            if let cookie = session.reusableCookie {
                encoder.setObject(cookie, forKey: Key.reusableCookie)
            }
        }
        if let overrides = session.overriddenArrangementFields(withReplacementProfile: replacementProfile) {
            encoder.setObject(overrides, forKey: SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS)
        }
        if let gatewayFields = tmuxGatewayFields(
            includeContents: includeContents,
            tmuxMode: session.tmuxMode,
            sessionName: session.tmuxController?.sessionName,
            sessionID: session.tmuxController?.sessionId ?? 0,
            dcsID: session.tmuxController?.gateway?.dcsID
        ) {
            encoder.setObject(NSNumber(value: true), forKey: SESSION_ARRANGEMENT_IS_TMUX_GATEWAY)
            encoder.setObject(NSNumber(value: gatewayFields.sessionID), forKey: SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID)
            encoder.setObject(gatewayFields.sessionName, forKey: SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME)
            if let dcsID = gatewayFields.dcsID {
                encoder.setObject(dcsID, forKey: SESSION_ARRANGEMENT_TMUX_DCS_ID)
            }
        }
        if let conductor = session.conductor, includeContents {
            encoder.setObject(conductor.dcsID, forKey: Key.conductorDCSID)
            encoder.setObject(conductor.tree.it_keyValueCodedData(), forKey: Key.conductorTree)
        }

        encoder.setObject(NSNumber(value: screen.shouldExpectPromptMarks()), forKey: Key.shouldExpectPromptMarks)
        if includeContents {
            encoder.setObject(session.commands, forKey: Key.commands)
            session.encodeDirectoryTrackerArrangement(with: encoder)
        }
        encodeClippings(of: session, with: encoder)

        // Workgroup peer-group membership. The descriptor is opaque here:
        // iTermWorkgroupRestoration owns its schema and embeds the other
        // (buried) peers' arrangements so the group can be rebuilt on
        // relaunch. Returns nil unless self is the visible/anchor member of
        // a peer group.
        if let workgroupState = iTermWorkgroupRestoration.encodeState(
            forSession: session,
            includeContents: includeContents
        ) {
            encoder.setObject(workgroupState, forKey: SESSION_ARRANGEMENT_WORKGROUP)
        }

        encoder.setObject(session.currentLocalWorkingDirectory ?? "", forKey: SESSION_ARRANGEMENT_WORKING_DIRECTORY)
        if includeContents {
            if let tabStatusDict = session.tabStatus?.arrangementDictionary() {
                encoder.setObject(tabStatusDict, forKey: Key.tabStatus)
            }
            if let noteModel = session.sessionNoteModel, noteModel.hasContent {
                encoder.encodeChild(
                    withKey: Key.sessionNote,
                    identifier: "note",
                    generation: noteModel.generation
                ) { subEncoder in
                    noteModel.encode(with: subEncoder)
                    return true
                }
            }
        }
        return true
    }

    @objc(restorePresentation:session:attached:)
    static func restorePresentation(_ arrangement: NSDictionary, session: PTYSession, attached: Bool) {
        session.nameController.restoreName(fromStateDictionary: arrangement[Key.name] as? [AnyHashable: Any])
        if let ordinal = arrangement[Key.activity] as? NSNumber {
            session.lastActivityOrdinal = ordinal.intValue
            FocusOrder.instance.ratchet(to: ordinal.intValue)
        }
        guard let variables = arrangement[Key.variables] as? [String: Any] else { return }
        for (name, value) in variables {
            // Legacy states also saved the global namespace. Bindings to
            // scopes, the live broadcasting flag and a new PTY must survive restore.
            guard !name.hasPrefix("iterm2."), name != iTermVariableKeyIsBroadcastSource,
                  attached || name != iTermVariableKeySessionTTY,
                  !(session.genericScope.value(forVariableName: name) is iTermVariables) else { continue }
            _ = session.genericScope.setValue(value, forVariableNamed: name)
        }
        session.textview?.setBadgeLabel(session.badgeLabel)
    }

    @objc(encodeNameOfSession:with:)
    static func encodeName(of session: PTYSession, with encoder: iTermEncoderAdapter) {
        encoder.setObject(session.nameController.stateDictionary(), forKey: Key.name)
    }

    @objc(encodeVariables:with:)
    static func encodeVariables(_ variables: iTermVariables, with encoder: iTermEncoderAdapter) {
        encoder.setObject(variables.encodableDictionaryValue, forKey: Key.variables)
    }

    @objc(encodeActivityOfSession:with:)
    static func encodeActivity(of session: PTYSession, with encoder: iTermEncoderAdapter) {
        if session.lastActivityOrdinal > 0 { encoder.setObject(session.lastActivityOrdinal, forKey: Key.activity) }
    }

    @objc(restoreClippings:session:)
    static func restoreClippings(_ arrangement: NSDictionary, session: PTYSession) {
        if let live = arrangement[Key.clippings] as? [[String: String]] {
            session.setLocalClippingsFromDictionaries(live)
        }
        if let archive = arrangement[Key.archive] as? [[[String: String]]] {
            session.setLocalClippingsArchiveFromDictionaries(archive)
        }
        // A stale archive index can only be checked once the snapshots have decoded.
        if let index = arrangement[Key.archiveIndex] as? NSNumber {
            session.localClippingsViewIndex = PTYSession.clampClippingsViewIndex(index.intValue,
                                                                                 archiveCount: session.localClippingsArchive.count)
        }
        session.clippingsVisible = (arrangement[Key.visible] as? NSNumber)?.boolValue ?? false
        session.autoSendClippingsWhenIdle = (arrangement[Key.autoSend] as? NSNumber)?.boolValue ?? false
        session.autoRequestReviewWhenIdle = (arrangement[Key.autoReview] as? NSNumber)?.boolValue ?? false
    }

    @objc(encodeClippingsOfSession:with:)
    static func encodeClippings(of session: PTYSession, with encoder: iTermEncoderAdapter) {
        let live = session.localClippingsAsDictionaries
        if !live.isEmpty { encoder.setObject(live, forKey: Key.clippings) }
        let archive = session.localClippingsArchiveAsDictionaries
        if !archive.isEmpty { encoder.setObject(archive, forKey: Key.archive) }
        let index = session.localClippingsViewIndex
        if index != -1 { encoder.setObject(index, forKey: Key.archiveIndex) }
        encoder.setObject(session.clippingsVisible, forKey: Key.visible)
        if session.autoSendClippingsWhenIdle { encoder.setObject(true, forKey: Key.autoSend) }
        if session.autoRequestReviewWhenIdle { encoder.setObject(true, forKey: Key.autoReview) }
        if let prompt = session.codeReviewLastUsedPrompt { encoder.setObject(prompt, forKey: Key.prompt) }
    }

    @objc(restoreLastPrompt:session:)
    static func restoreLastPrompt(_ arrangement: NSDictionary, session: PTYSession) {
        if let prompt = arrangement[Key.prompt] as? String { session.codeReviewLastUsedPrompt = prompt }
    }

    static func arrangementFromTmuxParsedLayout(
        parseNode: [AnyHashable: Any],
        bookmark: [AnyHashable: Any],
        fontOverrides: [AnyHashable: Any]?,
        keyboardMapOverrides: [AnyHashable: Any]?
    ) -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [
            SESSION_ARRANGEMENT_BOOKMARK: bookmark,
            SESSION_ARRANGEMENT_WORKING_DIRECTORY: ""
        ]
        if let columns = parseNode[kLayoutDictWidthKey] {
            result[Key.columns] = columns
        }
        if let rows = parseNode[kLayoutDictHeightKey] {
            result[Key.rows] = rows
        }
        if let pane = parseNode[kLayoutDictWindowPaneKey] {
            result[SESSION_ARRANGEMENT_TMUX_PANE] = pane
        }
        if let hotkey = parseNode[kLayoutDictHotkeyKey] as? [AnyHashable: Any] {
            result[Key.hotkey] = hotkey
        }
        if let history = parseNode[kLayoutDictHistoryKey] {
            result[Key.tmuxHistory] = history
        }
        if let altHistory = parseNode[kLayoutDictAltHistoryKey] {
            result[Key.tmuxAltHistory] = altHistory
        }
        if let state = parseNode[kLayoutDictStateKey] {
            result[Key.tmuxState] = state
        }
        if let tabColor = parseNode[kLayoutDictTabColorKey] {
            result[SESSION_ARRANGEMENT_TMUX_TAB_COLOR] = tabColor
        }
        if let fontOverrides {
            result[SESSION_ARRANGEMENT_FONT_OVERRIDES] = fontOverrides
        }
        if let keyboardMapOverrides {
            result[SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES] = keyboardMapOverrides
        }
        return result
    }

    @objc(arrangementFromTmuxParsedLayout:bookmark:tmuxController:window:)
    static func arrangementFromTmuxParsedLayout(
        _ parseNode: [AnyHashable: Any],
        bookmark: [AnyHashable: Any],
        tmuxController: TmuxController?,
        window: Int32
    ) -> [AnyHashable: Any] {
        arrangementFromTmuxParsedLayout(
            parseNode: parseNode,
            bookmark: bookmark,
            fontOverrides: tmuxController?.fontOverrides(forWindow: window),
            keyboardMapOverrides: tmuxController?.sharedKeyMappingOverrides
        )
    }
}
