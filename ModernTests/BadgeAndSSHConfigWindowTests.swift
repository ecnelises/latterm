//
//  BadgeAndSSHConfigWindowTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

final class BadgeAndSSHConfigWindowTests: XCTestCase {
    func testSSHConfigurationWindowLoadsProgrammatically() {
        let controller = SSHConfigurationWindowController()
        let initial: [String: AnyObject] = [
            "sshIntegration": NSNumber(value: true),
            "environmentVariablesToCopy": ["LANG", "TERM"] as AnyObject,
            "filesToCopy": [["~/.vimrc", "~"]] as AnyObject,
            "pathToSSH": "/usr/bin/ssh" as AnyObject
        ]
        controller.load(initial)
        XCTAssertNotNil(controller.window)
        XCTAssertTrue(controller.window is iTermFocusablePanel)
        XCTAssertEqual(controller.window?.minSize, NSSize(width: 480, height: 296))
        XCTAssertEqual(controller.sshIntegrationButton.state, .on)
        XCTAssertEqual(controller.pathToSSH.stringValue, "/usr/bin/ssh")
        XCTAssertEqual(controller.filesToCopyTable.tableColumns.count, 2)
        XCTAssertEqual(controller.filesToCopyTable.numberOfRows, 1)
        XCTAssertTrue(controller.environmentVariablesToCopy.isEnabled)
        XCTAssertTrue(controller.filesToCopyTable.isEnabled)

        controller.sshIntegrationButton.state = .off
        controller.sshIntegrationEnabledDidChange(controller.sshIntegrationButton!)
        XCTAssertFalse(controller.environmentVariablesToCopy.isEnabled)
        XCTAssertFalse(controller.filesToCopyTable.isEnabled)

        let saved = controller.dictionaryValue
        XCTAssertEqual(saved["sshIntegration"] as? Bool, false)
        XCTAssertEqual(saved["pathToSSH"] as? String, "/usr/bin/ssh")
        XCTAssertEqual(saved["environmentVariablesToCopy"] as? [String], ["LANG", "TERM"])
        controller.close()
    }
}
