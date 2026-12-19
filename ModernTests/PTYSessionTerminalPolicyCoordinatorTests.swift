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
}
