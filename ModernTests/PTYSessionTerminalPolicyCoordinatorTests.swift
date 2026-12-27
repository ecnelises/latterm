//
//  PTYSessionTerminalPolicyCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionTerminalPolicyCoordinatorTests: XCTestCase {
    func testValidatedUnicodeVersion() {
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.validatedUnicodeVersion(0, defaultVersion: 9, currentProfileVersion: 8),
            9
        )
        XCTAssertNil(
            PTYSessionTerminalPolicyCoordinator.validatedUnicodeVersion(0, defaultVersion: 9, currentProfileVersion: 9)
        )
        XCTAssertNil(
            PTYSessionTerminalPolicyCoordinator.validatedUnicodeVersion(7, defaultVersion: 9, currentProfileVersion: 8)
        )
        XCTAssertNil(
            PTYSessionTerminalPolicyCoordinator.validatedUnicodeVersion(10, defaultVersion: 9, currentProfileVersion: 8)
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.validatedUnicodeVersion(8, defaultVersion: 9, currentProfileVersion: 9),
            8
        )
    }

    func testBestGuessUserShell() {
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.bestGuessUserShell(
                withPath: true,
                customShell: "/opt/homebrew/bin/fish",
                variableShell: "/bin/zsh",
                openDirectoryShell: "/bin/bash"
            ),
            "/opt/homebrew/bin/fish"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.bestGuessUserShell(
                withPath: true,
                customShell: nil,
                variableShell: "/bin/zsh",
                openDirectoryShell: nil
            ),
            "/bin/zsh"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.bestGuessUserShell(
                withPath: false,
                customShell: "/opt/homebrew/bin/fish",
                variableShell: "/bin/bash",
                openDirectoryShell: "/bin/zsh"
            ),
            "bash"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.bestGuessUserShell(
                withPath: false,
                customShell: nil,
                variableShell: nil,
                openDirectoryShell: nil
            ),
            "zsh"
        )
    }

    func testStringValueFromVariable() {
        XCTAssertNil(PTYSessionTerminalPolicyCoordinator.stringValue(from: nil))
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.stringValue(from: "hello"), "hello")
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.stringValue(from: NSNumber(value: 42)), "42")
        XCTAssertNil(PTYSessionTerminalPolicyCoordinator.stringValue(from: NSObject()))
    }

    func testKeyMappingModeForModifyOtherKeys() {
        XCTAssertNil(PTYSessionTerminalPolicyCoordinator.keyMappingModeForModifyOtherKeys(
            allowed: false,
            terminalKeyReportingFlags: [],
            modifyOtherKeysMode: 2
        ))
        XCTAssertNil(PTYSessionTerminalPolicyCoordinator.keyMappingModeForModifyOtherKeys(
            allowed: true,
            terminalKeyReportingFlags: [.disambiguateEscape],
            modifyOtherKeysMode: 2
        ))
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyMappingModeForModifyOtherKeys(
                allowed: true,
                terminalKeyReportingFlags: [],
                modifyOtherKeysMode: 1
            ),
            .modifyOtherKeys1
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyMappingModeForModifyOtherKeys(
                allowed: true,
                terminalKeyReportingFlags: [],
                modifyOtherKeysMode: 2
            ),
            .modifyOtherKeys2
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyMappingModeForModifyOtherKeys(
                allowed: true,
                terminalKeyReportingFlags: [],
                modifyOtherKeysMode: 0
            ),
            .standard
        )
    }

    func testKeyMappingModeForKeyReportingFlags() {
        XCTAssertNil(PTYSessionTerminalPolicyCoordinator.keyMappingModeForKeyReportingFlags(
            allowed: false,
            flags: [.disambiguateEscape],
            profileWantsTickit: false
        ))
        XCTAssertNil(PTYSessionTerminalPolicyCoordinator.keyMappingModeForKeyReportingFlags(
            allowed: true,
            flags: [],
            profileWantsTickit: true
        ))
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyMappingModeForKeyReportingFlags(
                allowed: true,
                flags: [.disambiguateEscape],
                profileWantsTickit: false
            ),
            .csIu
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyMappingModeForKeyReportingFlags(
                allowed: true,
                flags: [.reportAllEventTypes],
                profileWantsTickit: true
            ),
            .csIu
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyMappingModeForKeyReportingFlags(
                allowed: true,
                flags: [.reportAllEventTypes],
                profileWantsTickit: false
            ),
            .standard
        )
    }

    func testFormattedShellCommandLocalAndRemote() {
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.formattedShellCommand("ls", inDirectory: nil, onHost: nil, asUser: nil),
            "ls\n"
        )
        let localWithDir = PTYSessionTerminalPolicyCoordinator.formattedShellCommand(
            "ls",
            inDirectory: "/tmp/my dir",
            onHost: nil,
            asUser: nil
        )
        XCTAssertTrue(localWithDir.hasPrefix("cd "))
        XCTAssertTrue(localWithDir.hasSuffix(" && ls\n"))

        let remoteWithUser = PTYSessionTerminalPolicyCoordinator.formattedShellCommand(
            "uptime",
            inDirectory: "/var/log",
            onHost: "example.com",
            asUser: "alice"
        )
        let expectedHost = ("alice@example.com" as NSString).withEscapedShellCharacters(includingNewlines: true)
        let expectedDir = ("/var/log" as NSString).withEscapedShellCharacters(includingNewlines: true)
        let expectedRemote = ("cd \(expectedDir) && uptime" as NSString).withEscapedShellCharacters(includingNewlines: true)
        XCTAssertEqual(remoteWithUser, "ssh \(expectedHost) \(expectedRemote)\n")

        let remoteNoUserNoDir = PTYSessionTerminalPolicyCoordinator.formattedShellCommand(
            "pwd",
            inDirectory: "",
            onHost: "host",
            asUser: nil
        )
        XCTAssertEqual(remoteNoUserNoDir, "ssh host pwd\n")
    }

    func testSanitizedForegroundJobReplacesITermServerDuringExecWindow() {
        let normal = PTYSessionTerminalPolicyCoordinator.sanitizedForegroundJob(
            displayName: "vim",
            displayArgv0: nil,
            deepestName: "git",
            launchCommand: "/bin/zsh"
        )
        XCTAssertEqual(normal.jobName, "vim")
        XCTAssertEqual(normal.processTitle, "vim")
        XCTAssertEqual(normal.deepestJobName, "git")

        let replaced = PTYSessionTerminalPolicyCoordinator.sanitizedForegroundJob(
            displayName: "iTermServer",
            displayArgv0: "iTermServer",
            deepestName: "iTermServer",
            launchCommand: "/opt/homebrew/bin/fish"
        )
        XCTAssertEqual(replaced.jobName, "fish")
        XCTAssertEqual(replaced.processTitle, "fish")
        XCTAssertEqual(replaced.deepestJobName, "fish")

        let intentional = PTYSessionTerminalPolicyCoordinator.sanitizedForegroundJob(
            displayName: "iTermServer",
            displayArgv0: "iTermServer",
            deepestName: "iTermServer",
            launchCommand: "/Applications/Latterm.app/Contents/MacOS/iTermServer"
        )
        XCTAssertEqual(intentional.jobName, "iTermServer")
        XCTAssertEqual(intentional.processTitle, "iTermServer")
        XCTAssertEqual(intentional.deepestJobName, "iTermServer")
    }

    func testFileURLBuildsFileSchemeWithOptionalHostUserAndPath() {
        let full = PTYSessionTerminalPolicyCoordinator.fileURL(
            hostname: "example.com",
            username: "alice",
            path: "/tmp/work"
        )
        XCTAssertEqual(full?.absoluteString, "file://alice@example.com/tmp/work")

        let localOnly = PTYSessionTerminalPolicyCoordinator.fileURL(
            hostname: nil,
            username: nil,
            path: "/Users/test"
        )
        XCTAssertEqual(localOnly?.absoluteString, "file:/Users/test")

        let empty = PTYSessionTerminalPolicyCoordinator.fileURL(hostname: nil, username: nil, path: nil)
        XCTAssertEqual(empty?.scheme, "file")
    }

    func testValidatedBadgeFormatAcceptsPlainTextRejectsFunctionCallsAndHandlesBadBase64() {
        let scope = iTermVariableScope()
        let plainBase64 = Data("hello \\(session.name)".utf8).base64EncodedString()
        let plain = PTYSessionTerminalPolicyCoordinator.validatedBadgeFormat(
            base64: plainBase64,
            encoding: String.Encoding.utf8.rawValue,
            scope: scope
        )
        XCTAssertEqual(plain.decodedFormat, "hello \\(session.name)")
        XCTAssertFalse(plain.rejectedForFunctionCall)

        let funcBase64 = Data("\\(alert(title: \"x\"))".utf8).base64EncodedString()
        let rejected = PTYSessionTerminalPolicyCoordinator.validatedBadgeFormat(
            base64: funcBase64,
            encoding: String.Encoding.utf8.rawValue,
            scope: scope
        )
        XCTAssertTrue(rejected.rejectedForFunctionCall)

        let invalid = PTYSessionTerminalPolicyCoordinator.validatedBadgeFormat(
            base64: Data([0xFF, 0xFE]).base64EncodedString(),
            encoding: String.Encoding.utf8.rawValue,
            scope: scope
        )
        XCTAssertNil(invalid.decodedFormat)
        XCTAssertFalse(invalid.rejectedForFunctionCall)
    }

    func testCapabilitiesReflectsClipboardAmbiguousWidthAndUnicodeVersion() {
        let caps = PTYSessionTerminalPolicyCoordinator.capabilities(
            clipboardAccessAllowed: true,
            treatAmbiguousWidthAsDoubleWidth: true,
            unicodeVersion: 9
        )
        XCTAssertTrue(caps.clipboardWritable.boolValue)
        XCTAssertTrue(caps.ambiguousWide.boolValue)
        XCTAssertEqual(caps.unicodeWidths, 9)
        XCTAssertFalse(caps.overline.boolValue)
        XCTAssertTrue(caps.hyperlinks.boolValue)
        XCTAssertTrue(caps.sixel.boolValue)

        let restricted = PTYSessionTerminalPolicyCoordinator.capabilities(
            clipboardAccessAllowed: false,
            treatAmbiguousWidthAsDoubleWidth: false,
            unicodeVersion: 8
        )
        XCTAssertFalse(restricted.clipboardWritable.boolValue)
        XCTAssertFalse(restricted.ambiguousWide.boolValue)
        XCTAssertEqual(restricted.unicodeWidths, 8)
    }

    // MARK: - Wave 13

    func testSupportsOSC52Precedence() {
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.supportsOSC52(
            allowClipboardAccess: true,
            hasExplicitPreference: true,
            suppressDeniedWarning: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.supportsOSC52(
            allowClipboardAccess: false,
            hasExplicitPreference: true,
            suppressDeniedWarning: false
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.supportsOSC52(
            allowClipboardAccess: false,
            hasExplicitPreference: false,
            suppressDeniedWarning: true
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.supportsOSC52(
            allowClipboardAccess: false,
            hasExplicitPreference: false,
            suppressDeniedWarning: false
        ))
    }

    func testClearScrollbackAllowedPrecedence() {
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.clearScrollbackAllowed(
            shouldAsk: true,
            preventEscapeSequenceFromClearingHistory: NSNumber(value: false)
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.clearScrollbackAllowed(
            shouldAsk: false,
            preventEscapeSequenceFromClearingHistory: nil
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.clearScrollbackAllowed(
            shouldAsk: false,
            preventEscapeSequenceFromClearingHistory: NSNumber(value: true)
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.clearScrollbackAllowed(
            shouldAsk: false,
            preventEscapeSequenceFromClearingHistory: NSNumber(value: false)
        ))
    }

    func testXtermMouseReportingAllowed() {
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.xtermMouseReportingAllowed(
            mouseReportingAllowed: false,
            softAlternateScreenMode: true,
            restrictToAlternateScreen: true
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.xtermMouseReportingAllowed(
            mouseReportingAllowed: true,
            softAlternateScreenMode: true,
            restrictToAlternateScreen: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.xtermMouseReportingAllowed(
            mouseReportingAllowed: true,
            softAlternateScreenMode: false,
            restrictToAlternateScreen: true
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.xtermMouseReportingAllowed(
            mouseReportingAllowed: true,
            softAlternateScreenMode: false,
            restrictToAlternateScreen: false
        ))
    }

    func testShouldSendEscPrefixForOptionKeys() {
        let opt = UInt32(NSEvent.ModifierFlags.option.rawValue)
        let leftAlt: UInt32 = 0x000020 | opt
        let rightAlt: UInt32 = 0x000040 | opt

        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldSendEscPrefix(
            modifierFlags: opt,
            leftOptionKey: .OPT_ESC,
            rightOptionKey: .OPT_NORMAL
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldSendEscPrefix(
            modifierFlags: leftAlt,
            leftOptionKey: .OPT_ESC,
            rightOptionKey: .OPT_NORMAL
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldSendEscPrefix(
            modifierFlags: rightAlt,
            leftOptionKey: .OPT_ESC,
            rightOptionKey: .OPT_NORMAL
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldSendEscPrefix(
            modifierFlags: rightAlt,
            leftOptionKey: .OPT_NORMAL,
            rightOptionKey: .OPT_ESC
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldSendEscPrefix(
            modifierFlags: opt,
            leftOptionKey: .OPT_NORMAL,
            rightOptionKey: .OPT_META
        ))
    }

    func testSessionsAreCompatibleTmuxMatrix() {
        let controllerA = NSObject()
        let controllerB = NSObject()

        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.sessionsAreCompatible(
            lhsTmuxMode: TMUX_NONE, lhsTmuxController: nil,
            rhsTmuxMode: TMUX_GATEWAY, rhsTmuxController: controllerA
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.sessionsAreCompatible(
            lhsTmuxMode: TMUX_CLIENT, lhsTmuxController: controllerA,
            rhsTmuxMode: TMUX_NONE, rhsTmuxController: nil
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.sessionsAreCompatible(
            lhsTmuxMode: TMUX_CLIENT, lhsTmuxController: controllerA,
            rhsTmuxMode: TMUX_CLIENT, rhsTmuxController: controllerA
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.sessionsAreCompatible(
            lhsTmuxMode: TMUX_CLIENT, lhsTmuxController: controllerA,
            rhsTmuxMode: TMUX_CLIENT, rhsTmuxController: controllerB
        ))
    }

    func testCanMoveToBackgroundAndFormattedSessionID() {
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.canMoveToBackground(
            synthetic: false, locked: false, exited: false,
            isTmuxClient: false, hasDelegate: true, layoutLocked: false
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.canMoveToBackground(
            synthetic: false, locked: true, exited: false,
            isTmuxClient: false, hasDelegate: true, layoutLocked: false
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.canMoveToBackground(
            synthetic: false, locked: false, exited: false,
            isTmuxClient: true, hasDelegate: true, layoutLocked: false
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.canMoveToBackground(
            synthetic: false, locked: false, exited: false,
            isTmuxClient: false, hasDelegate: false, layoutLocked: false
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.canMoveToBackground(
            synthetic: false, locked: false, exited: false,
            isTmuxClient: false, hasDelegate: true, layoutLocked: true
        ))
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.formattedSessionID(
                windowNumber: 2, tabNumber: 3, paneNumber: 4, guid: "ABC"
            ),
            "w2t3p4:ABC"
        )
    }

    func testInteractionSelectionLineNumberAndSemanticHistoryFilenameValidation() {
        XCTAssertEqual(
            PTYSessionInteractionCoordinator.selectionLineNumber(
                firstSubSelectionStartY: 15,
                liveRangeStartY: 30,
                totalScrollbackOverflow: 10
            ),
            5
        )
        XCTAssertEqual(
            PTYSessionInteractionCoordinator.selectionLineNumber(
                firstSubSelectionStartY: nil,
                liveRangeStartY: 12,
                totalScrollbackOverflow: 10
            ),
            2
        )
        XCTAssertNil(
            PTYSessionInteractionCoordinator.selectionLineNumber(
                firstSubSelectionStartY: 9,
                liveRangeStartY: 12,
                totalScrollbackOverflow: 10
            )
        )
        XCTAssertNil(
            PTYSessionInteractionCoordinator.selectionLineNumber(
                firstSubSelectionStartY: Int64(Int32.max) + 11,
                liveRangeStartY: 0,
                totalScrollbackOverflow: 10
            )
        )

        XCTAssertFalse(PTYSessionInteractionCoordinator.isValidSemanticHistoryFilename(nil))
        XCTAssertFalse(PTYSessionInteractionCoordinator.isValidSemanticHistoryFilename("/"))
        XCTAssertFalse(PTYSessionInteractionCoordinator.isValidSemanticHistoryFilename("//"))
        XCTAssertTrue(PTYSessionInteractionCoordinator.isValidSemanticHistoryFilename("/tmp/file.txt"))
    }

    // MARK: - Wave 16

    func testDecodedBackgroundImagePathValidatesNonEmptyExistenceAndAllowsEmptyClear() {
        let validB64 = "/tmp/bg.png\n".data(using: .utf8)!.base64EncodedString()
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.decodedBackgroundImagePath(fromBase64: validB64, fileExists: { $0 == "/tmp/bg.png" }),
            "/tmp/bg.png"
        )
        XCTAssertNil(
            PTYSessionTerminalPolicyCoordinator.decodedBackgroundImagePath(fromBase64: validB64, fileExists: { _ in false })
        )
        let emptyB64 = "   \n".data(using: .utf8)!.base64EncodedString()
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.decodedBackgroundImagePath(fromBase64: emptyB64, fileExists: { _ in false }),
            ""
        )
    }

    func testEffectivePIDUpdateHandlesExitedFramingAndChangeDetection() {
        let exited = PTYSessionTerminalPolicyCoordinator.effectivePIDUpdate(
            exited: true, effectiveShellPID: 123, conductorFraming: false,
            conductorFramedPID: nil, currentEffectiveRootPID: NSNumber(value: 100)
        )
        XCTAssertNil(exited.childPID)
        XCTAssertNil(exited.effectiveRootPID)
        XCTAssertFalse(exited.rootPIDChanged)

        let framed = PTYSessionTerminalPolicyCoordinator.effectivePIDUpdate(
            exited: false, effectiveShellPID: 123, conductorFraming: true,
            conductorFramedPID: NSNumber(value: 456), currentEffectiveRootPID: NSNumber(value: 123)
        )
        XCTAssertEqual(framed.childPID, 123)
        XCTAssertEqual(framed.effectiveRootPID, 456)
        XCTAssertTrue(framed.rootPIDChanged)

        let unchanged = PTYSessionTerminalPolicyCoordinator.effectivePIDUpdate(
            exited: false, effectiveShellPID: 123, conductorFraming: false,
            conductorFramedPID: nil, currentEffectiveRootPID: NSNumber(value: 123)
        )
        XCTAssertEqual(unchanged.effectiveRootPID, 123)
        XCTAssertFalse(unchanged.rootPIDChanged)
    }

    func testResolvedProfileForNameAndBase64DownloadConfirmGate() {
        let named = PTYSessionTerminalPolicyCoordinator.resolvedProfile(
            named: "Dev",
            bookmarkWithName: { $0 == "Dev" ? ["Name": "Dev"] : nil },
            defaultBookmark: { ["Name": "Default"] }
        )
        XCTAssertEqual(named?["Name"] as? String, "Dev")

        let fallback = PTYSessionTerminalPolicyCoordinator.resolvedProfile(
            named: "",
            bookmarkWithName: { _ in ["Name": "Wrong"] },
            defaultBookmark: { ["Name": "Default"] }
        )
        XCTAssertEqual(fallback?["Name"] as? String, "Default")

        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldConfirmBase64Download(
            isSameDownload: true, preconfirmed: false, status: .transferring
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldConfirmBase64Download(
            isSameDownload: false, preconfirmed: false, status: .transferring
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldConfirmBase64Download(
            isSameDownload: true, preconfirmed: true, status: .transferring
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldConfirmBase64Download(
            isSameDownload: true, preconfirmed: false, status: .starting
        ))
    }

    // MARK: - Wave 18

    func testJobsToIgnoreMergesBuiltInsWithProfileJobs() {
        let defaults = PTYSessionTerminalPolicyCoordinator.jobsToIgnore(profileJobs: nil)
        XCTAssertEqual(defaults, ["login", "iTerm2", "ShellLauncher"])

        let merged = PTYSessionTerminalPolicyCoordinator.jobsToIgnore(profileJobs: ["zsh", "login"])
        XCTAssertEqual(merged, ["login", "iTerm2", "ShellLauncher", "zsh"])
    }

    func testIsProcessTrivialHandlesIgnoredNamesLoginArgsAndShellLauncher() {
        let ignored = PTYSessionTerminalPolicyCoordinator.jobsToIgnore(profileJobs: ["zsh"])
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.isProcessTrivial(
            name: "zsh", commandLine: "zsh", pid: 20, parentPID: 10,
            shellPID: 10, launchCommand: "/bin/zsh", customShell: nil, ignoredJobs: ignored
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.isProcessTrivial(
            name: "custom", commandLine: "-custom", pid: 20, parentPID: 10,
            shellPID: 10, launchCommand: "/bin/zsh", customShell: nil, ignoredJobs: ignored
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.isProcessTrivial(
            name: "vim", commandLine: "vim file.txt", pid: 20, parentPID: 10,
            shellPID: 10, launchCommand: nil, customShell: nil, ignoredJobs: ignored
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.isProcessTrivial(
            name: "bash", commandLine: "bash", pid: 10, parentPID: 1,
            shellPID: 10, launchCommand: "/bin/bash", customShell: nil, ignoredJobs: ignored
        ))
        let launcherCmd = ITAddressBookMgr.shellLauncherCommand(withCustomShell: "/bin/fish")
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.isProcessTrivial(
            name: "fish", commandLine: "fish", pid: 20, parentPID: 10,
            shellPID: 10, launchCommand: launcherCmd, customShell: "/bin/fish", ignoredJobs: ignored
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.isProcessTrivial(
            name: "vim", commandLine: "vim", pid: 30, parentPID: 20,
            shellPID: 10, launchCommand: launcherCmd, customShell: "/bin/fish", ignoredJobs: ignored
        ))
    }

    func testLevelsToSkipAndChildJobNameTuplesAndAncestorsFormatting() {
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.levelsToSkipForShellProcess(named: "login"), 1)
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.levelsToSkipForShellProcess(named: "zsh"), 0)
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.levelsToSkipForShellProcess(named: nil), 0)

        final class StubProcessDataSource: NSObject, ProcessDataSource {
            let names: [pid_t: String]
            let argvs: [pid_t: [String]]

            init(names: [pid_t: String], argvs: [pid_t: [String]]) {
                self.names = names
                self.argvs = argvs
            }

            func nameOfProcess(withPid pid: pid_t,
                               isForeground: UnsafeMutablePointer<ObjCBool>) -> String? {
                isForeground.pointee = true
                return names[pid]
            }

            func commandLineArguments(forProcess pid: pid_t,
                                      execName: AutoreleasingUnsafeMutablePointer<NSString?>?) -> [String]? {
                return argvs[pid]
            }

            func startTime(forProcess pid: pid_t) -> Date? { nil }
            func ttyRdev(forFileDescriptor fd: Int32, ofProcess pid: pid_t) -> dev_t { 0 }
        }

        let ds = StubProcessDataSource(
            names: [1: "git", 2: "less"],
            argvs: [1: ["git status"], 3: ["ignored"]]
        )
        let collection = ProcessCollection(dataSource: ds)
        let p1 = collection.addProcess(withProcessID: 1, parentProcessID: 0)
        let p2 = collection.addProcess(withProcessID: 2, parentProcessID: 1)
        let p3 = collection.addProcess(withProcessID: 3, parentProcessID: 1)
        let tuples = PTYSessionTerminalPolicyCoordinator.childJobNameTuples(from: [p1, p2, p3])
        XCTAssertEqual(tuples.count, 2)
        XCTAssertEqual(tuples[0].firstObject, "git")
        XCTAssertEqual(tuples[0].secondObject, "git status")
        XCTAssertEqual(tuples[1].firstObject, "less")
        XCTAssertEqual(tuples[1].secondObject, "less")

        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.formattedForegroundJobAncestors(nil), "")
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.formattedForegroundJobAncestors(["vim", "tmux"]), "vim\ntmux")
    }

    func testForegroundJobAncestorsNotificationAndTouchIDOfferHelpers() {
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldRemoveTouchIDOffer(forJobName: "vim"))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldRemoveTouchIDOffer(forJobName: nil))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldRemoveTouchIDOffer(forJobName: "sudo"))

        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldApplyForegroundJobAncestorsNotification(
            notificationPID: 123, titleRootPID: 123
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldApplyForegroundJobAncestorsNotification(
            notificationPID: 123, titleRootPID: 456
        ))
    }

    func testWave32MouseInfoModifiersTmuxOSC4AndScreenReportPolicies() {
        XCTAssertEqual(PTYSessionTerminalPolicyCoordinator.mouseInfoModifierCodes(for: []), [])
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.mouseInfoModifierCodes(
                for: [.control, .option, .command, .shift, .numericPad, .function]
            ),
            [1, 2, 3, 4, 6, 5]
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.mouseInfoModifierCodes(for: [.command, .shift]),
            [3, 4]
        )

        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldSendTmuxOSC4Report(
            shouldHandleOSC4Queries: true, isResponsibleForOSCQueries: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldSendTmuxOSC4Report(
            shouldHandleOSC4Queries: false, isResponsibleForOSCQueries: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldSendTmuxOSC4Report(
            shouldHandleOSC4Queries: true, isResponsibleForOSCQueries: false
        ))

        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldSendScreenReportData(
            hasShell: true, tmuxMode: TMUX_NONE
        ))
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldSendScreenReportData(
            hasShell: true, tmuxMode: TMUX_CLIENT
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldSendScreenReportData(
            hasShell: false, tmuxMode: TMUX_NONE
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldSendScreenReportData(
            hasShell: true, tmuxMode: TMUX_GATEWAY
        ))
    }

    func testWave37CursorTypeSessionNameUserShellKeyLabelMenuURLAndKeyReportingPolicies() {
        // resolvedCursorType
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedCursorType(
                override: NSNumber(value: ITermCursorType.CURSOR_UNDERLINE.rawValue),
                profileCursorType: ITermCursorType.CURSOR_BOX.rawValue
            ),
            .CURSOR_UNDERLINE
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedCursorType(
                override: nil,
                profileCursorType: ITermCursorType.CURSOR_VERTICAL.rawValue
            ),
            .CURSOR_VERTICAL
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedCursorType(
                override: NSNumber(value: 9999),
                profileCursorType: ITermCursorType.CURSOR_BOX.rawValue
            ),
            ITermCursorType(rawValue: 9999)
        )

        // resolvedSessionName
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedSessionName(sessionName: "Build", profileName: "Default"),
            "Build"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedSessionName(sessionName: nil, profileName: "Default"),
            "Default"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedSessionName(sessionName: nil, profileName: nil),
            "Untitled"
        )

        // resolvedUserShell
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedUserShell(customShell: "/opt/bin/fish", openDirectoryShell: "/bin/zsh"),
            "/opt/bin/fish"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedUserShell(customShell: nil, openDirectoryShell: "/bin/zsh"),
            "/bin/zsh"
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.resolvedUserShell(customShell: nil, openDirectoryShell: nil),
            "/bin/bash"
        )

        // keyLabelCursorLine
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyLabelCursorLine(
                cursorY: 5,
                numberOfScrollbackLines: 100,
                totalScrollbackOverflow: 1000
            ),
            1104
        )
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.keyLabelCursorLine(
                cursorY: 1,
                numberOfScrollbackLines: 0,
                totalScrollbackOverflow: 0
            ),
            0
        )

        // parsedMenuItemTitleAndIdentifier
        let singleLine = PTYSessionTerminalPolicyCoordinator.parsedMenuItemTitleAndIdentifier("Close Tab")
        XCTAssertEqual(singleLine.title, "Close Tab")
        XCTAssertNil(singleLine.identifier)
        let withID = PTYSessionTerminalPolicyCoordinator.parsedMenuItemTitleAndIdentifier("Split Vertically\nsplit.vertical")
        XCTAssertEqual(withID.title, "Split Vertically")
        XCTAssertEqual(withID.identifier, "split.vertical")

        // sanitizedURLStringForOpen
        XCTAssertEqual(
            PTYSessionTerminalPolicyCoordinator.sanitizedURLStringForOpen("  \thttps://example.com/path\n "),
            "https://example.com/path"
        )

        // shouldResetKeyReportingOnCommandEnd
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.shouldResetKeyReportingOnCommandEnd(
            libtickitEnabled: false, detectorTriggered: true, naggingAllowsReset: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldResetKeyReportingOnCommandEnd(
            libtickitEnabled: true, detectorTriggered: true, naggingAllowsReset: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldResetKeyReportingOnCommandEnd(
            libtickitEnabled: false, detectorTriggered: false, naggingAllowsReset: true
        ))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.shouldResetKeyReportingOnCommandEnd(
            libtickitEnabled: false, detectorTriggered: true, naggingAllowsReset: false
        ))
    }
}
