//
//  PTYSessionNaggingCoordinatorTests.swift
//  ModernTests
//
//  Unit tests for session announcements, policy, and arrangement cache logic.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionNaggingCoordinatorTests: XCTestCase {
    private final class TransferSession: PTYSession {
        var uploadAborts = 0
        var downloadAborts = 0

        override func abortFileUpload() { uploadAborts += 1 }
        override func abortFileDownload() { downloadAborts += 1 }
    }

    private let uploadID = "AbortUploadOnKeyPressAnnouncement"
    private let downloadID = "AbortDownloadOnKeyPressAnnouncement"

    @MainActor
    func testFinishingTransferInvalidatesOnlyItsOwnAbortPrompt() throws {
        let session = try XCTUnwrap(TransferSession(synthetic: false))
        let controller = session.naggingController
        let announcements = session.swiftState.announcementCoordinator
        controller.askAboutAbortingDownload()
        controller.askAboutAbortingUpload()
        let oldDownload = try XCTUnwrap(announcements.announcement(withIdentifier: downloadID)?.completion)
        let oldUpload = try XCTUnwrap(announcements.announcement(withIdentifier: uploadID)?.completion)

        controller.didFinishUpload()
        XCTAssertFalse(announcements.hasAnnouncement(withIdentifier: uploadID))
        XCTAssertTrue(announcements.hasAnnouncement(withIdentifier: downloadID))
        controller.askAboutAbortingUpload()
        controller.didFinishDownload()
        XCTAssertFalse(announcements.hasAnnouncement(withIdentifier: downloadID))
        controller.askAboutAbortingDownload()
        oldUpload(0)
        oldDownload(0)
        XCTAssertEqual(session.uploadAborts, 0)
        XCTAssertEqual(session.downloadAborts, 0)

        let upload = try XCTUnwrap(announcements.announcement(withIdentifier: uploadID)?.completion)
        let download = try XCTUnwrap(announcements.announcement(withIdentifier: downloadID)?.completion)
        upload(0)
        upload(0)
        XCTAssertEqual(session.uploadAborts, 1)
        XCTAssertEqual(session.downloadAborts, 0)
        download(0)
        download(0)
        XCTAssertEqual(session.uploadAborts, 1)
        XCTAssertEqual(session.downloadAborts, 1)
    }

    @MainActor
    func testReplacedCancelledAndRecycledTransferPromptsIgnoreLateAnswers() throws {
        let session = try XCTUnwrap(TransferSession(synthetic: false))
        let controller = session.naggingController
        let announcements = session.swiftState.announcementCoordinator
        controller.askAboutAbortingUpload()
        let replaced = try XCTUnwrap(announcements.announcement(withIdentifier: uploadID)?.completion)
        controller.askAboutAbortingUpload()
        let cancelled = try XCTUnwrap(announcements.announcement(withIdentifier: uploadID)?.completion)
        replaced(0)
        cancelled(1)
        cancelled(0)

        controller.askAboutAbortingDownload()
        controller.askAboutAbortingUpload()
        let download = try XCTUnwrap(announcements.announcement(withIdentifier: downloadID)?.completion)
        let upload = try XCTUnwrap(announcements.announcement(withIdentifier: uploadID)?.completion)
        controller.willRecycleSession()
        XCTAssertFalse(announcements.hasAnnouncement(withIdentifier: downloadID))
        XCTAssertFalse(announcements.hasAnnouncement(withIdentifier: uploadID))
        download(0)
        upload(0)
        XCTAssertEqual(session.downloadAborts, 0)
        XCTAssertEqual(session.uploadAborts, 0)
    }

    func testAnnouncementObscuresCursorBoundariesAndZeroLineHeight() {
        // Exactly 2 lines high -> cursor on lines 0, 1, 2 is obscured; line 3 is not.
        XCTAssertTrue(PTYSessionNaggingPolicy.announcementObscuresCursor(
            announcementHeight: 24,
            lineHeight: 12,
            cursorY: 2
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.announcementObscuresCursor(
            announcementHeight: 24,
            lineHeight: 12,
            cursorY: 3
        ))
        // Fractional line height rounds up via ceil.
        XCTAssertTrue(PTYSessionNaggingPolicy.announcementObscuresCursor(
            announcementHeight: 25,
            lineHeight: 12,
            cursorY: 3
        ))
        // Zero or non-finite lineHeight safely returns false.
        XCTAssertFalse(PTYSessionNaggingPolicy.announcementObscuresCursor(
            announcementHeight: 24,
            lineHeight: 0,
            cursorY: 0
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.announcementObscuresCursor(
            announcementHeight: 24,
            lineHeight: -5,
            cursorY: 0
        ))
    }

    func testBackgroundImageUpdatePayloadHandlesNilEmptyAndNonEmpty() {
        let nilPayload = PTYSessionNaggingPolicy.backgroundImageUpdatePayload(for: nil)
        XCTAssertTrue(nilPayload[KEY_BACKGROUND_IMAGE_LOCATION] is NSNull)

        let emptyPayload = PTYSessionNaggingPolicy.backgroundImageUpdatePayload(for: "")
        XCTAssertTrue(emptyPayload[KEY_BACKGROUND_IMAGE_LOCATION] is NSNull)

        let pathPayload = PTYSessionNaggingPolicy.backgroundImageUpdatePayload(for: "/tmp/bg.png")
        XCTAssertEqual(pathPayload[KEY_BACKGROUND_IMAGE_LOCATION] as? String, "/tmp/bg.png")
    }

    func testProfileMutationTargetAndCodeReviewReloadPolicy() {
        XCTAssertEqual(PTYSessionNaggingPolicy.profileMutationTarget(isDivorced: true), .sessionSpecific)
        XCTAssertEqual(PTYSessionNaggingPolicy.profileMutationTarget(isDivorced: false), .sharedProfileModel)

        XCTAssertTrue(PTYSessionNaggingPolicy.shouldReloadCodeReviewPrompt(mode: .codeReview, hasRawCommand: true))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldReloadCodeReviewPrompt(mode: .codeReview, hasRawCommand: false))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldReloadCodeReviewPrompt(mode: .regular, hasRawCommand: true))
    }

    func testArrangementRepairCacheHonorsMissingInputsAndCachesPerGeneration() {
        var cache = PTYSessionArrangementRepairCache()

        // Unconfigured -> false without invoking finder.
        var finderCalls = 0
        XCTAssertFalse(cache.canChangeProfile(currentGeneration: 1, hasWindowArrangements: true) { _ in
            finderCalls += 1
            return true
        })
        XCTAssertEqual(finderCalls, 0)

        // Missing GUID -> false without invoking finder.
        cache.setOriginating(arrangement: [:], name: "Default")
        XCTAssertFalse(cache.canChangeProfile(currentGeneration: 1, hasWindowArrangements: true) { _ in
            finderCalls += 1
            return true
        })
        XCTAssertEqual(finderCalls, 0)

        // Valid arrangement + non-empty arrangements -> finder runs once for generation 1.
        cache.setOriginating(arrangement: [SESSION_ARRANGEMENT_GUID: "session-1"], name: "Default")
        XCTAssertFalse(cache.canChangeProfile(currentGeneration: 1, hasWindowArrangements: false) { _ in
            finderCalls += 1
            return true
        })
        XCTAssertEqual(finderCalls, 0)

        XCTAssertTrue(cache.canChangeProfile(currentGeneration: 1, hasWindowArrangements: true) { guid in
            finderCalls += 1
            XCTAssertEqual(guid, "session-1")
            return true
        })
        XCTAssertTrue(cache.canChangeProfile(currentGeneration: 1, hasWindowArrangements: true) { _ in
            finderCalls += 1
            return false
        })
        XCTAssertEqual(finderCalls, 1)

        // Generation bump invalidates cache and re-runs finder.
        XCTAssertFalse(cache.canChangeProfile(currentGeneration: 2, hasWindowArrangements: true) { _ in
            finderCalls += 1
            return false
        })
        XCTAssertEqual(finderCalls, 2)
    }

    func testReplacingProfileInSessionArrangementUpdatesOnlyMatchingGUID() {
        let replacementProfile: [AnyHashable: Any] = [KEY_GUID: "new-profile", KEY_NAME: "New"]
        let matching: [AnyHashable: Any] = [
            SESSION_ARRANGEMENT_GUID: "target-guid",
            SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "old-profile"]
        ]
        let nonMatching: [AnyHashable: Any] = [
            SESSION_ARRANGEMENT_GUID: "other-guid",
            SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "keep-profile"]
        ]

        let updated = PTYSessionArrangementRepairCache.replacingProfile(
            in: matching,
            matchingGUID: "target-guid",
            with: replacementProfile
        )
        let bookmark = updated[SESSION_ARRANGEMENT_BOOKMARK] as? [AnyHashable: Any]
        XCTAssertEqual(bookmark?[KEY_GUID] as? String, "new-profile")

        let untouched = PTYSessionArrangementRepairCache.replacingProfile(
            in: nonMatching,
            matchingGUID: "target-guid",
            with: replacementProfile
        )
        let keptBookmark = untouched[SESSION_ARRANGEMENT_BOOKMARK] as? [AnyHashable: Any]
        XCTAssertEqual(keptBookmark?[KEY_GUID] as? String, "keep-profile")
    }

    func testShouldOfferTouchIDForSudoGuardsEveryExclusion() {
        XCTAssertTrue(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true,
            jobName: "sudo",
            isSingleUseSession: false,
            commandLine: "sudo ls",
            lastCommand: "ls",
            tmuxMode: TMUX_NONE,
            hasConductor: false,
            isRemoteHost: false,
            biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: false, jobName: "sudo", isSingleUseSession: false,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "ssh", isSingleUseSession: false,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: true,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: false,
            commandLine: "bash install-touchid-sudo.sh", lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: false,
            commandLine: nil, lastCommand: "./install-touchid-sudo.sh", tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: false,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_CLIENT,
            hasConductor: false, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: false,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: true, isRemoteHost: false, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: false,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: true, biometricAvailable: true
        ))
        XCTAssertFalse(PTYSessionNaggingPolicy.shouldOfferTouchIDForSudo(
            isPasswordInput: true, jobName: "sudo", isSingleUseSession: false,
            commandLine: nil, lastCommand: nil, tmuxMode: TMUX_NONE,
            hasConductor: false, isRemoteHost: false, biometricAvailable: false
        ))
    }

    func testDownloadConfirmationPromptFormatting() {
        let inlineUnknown = PTYSessionNaggingPolicy.downloadConfirmationPrompt(
            name: "cat.png",
            size: -1,
            formattedSize: nil,
            displayInline: true
        )
        XCTAssertEqual(inlineUnknown.heading, "Allow Terminal-Initiated Display?")
        XCTAssertEqual(
            inlineUnknown.title,
            "The terminal has initiated display of a file named “cat.png” of unknown size. Allow it?"
        )

        let transferKnown = PTYSessionNaggingPolicy.downloadConfirmationPrompt(
            name: "archive.tar",
            size: 1024,
            formattedSize: "1 KB",
            displayInline: false
        )
        XCTAssertEqual(transferKnown.heading, "Allow Terminal-Initiated Download?")
        XCTAssertEqual(
            transferKnown.title,
            "The terminal has initiated transfer of a file named “archive.tar” of size 1 KB. Download it?"
        )
    }

    func testDECRQCRAPromptVisibilityAndSelectionMapping() {
        XCTAssertTrue(PTYSessionNaggingCoordinator.shouldShowDECRQCRAPrompt(storedPreference: nil))
        XCTAssertTrue(PTYSessionNaggingCoordinator.shouldShowDECRQCRAPrompt(storedPreference: "not-a-number"))
        XCTAssertFalse(PTYSessionNaggingCoordinator.shouldShowDECRQCRAPrompt(storedPreference: NSNumber(value: true)))
        XCTAssertFalse(PTYSessionNaggingCoordinator.shouldShowDECRQCRAPrompt(storedPreference: NSNumber(value: false)))

        XCTAssertEqual(PTYSessionNaggingCoordinator.decrqcraDisableValue(forSelection: 0), false)
        XCTAssertEqual(PTYSessionNaggingCoordinator.decrqcraDisableValue(forSelection: 1), true)
        XCTAssertNil(PTYSessionNaggingCoordinator.decrqcraDisableValue(forSelection: -1))
        XCTAssertNil(PTYSessionNaggingCoordinator.decrqcraDisableValue(forSelection: -2))
    }

    func testBigDownloadAndCannotDisconnectSSHMessagesUseCurlyQuotes() {
        XCTAssertEqual(
            PTYSessionNaggingCoordinator.bigDownloadWarningTitle(name: "archive.tar", formattedLimit: "1 GB"),
            "The download “archive.tar” is larger than 1 GB. Continue?"
        )
        XCTAssertEqual(
            PTYSessionNaggingCoordinator.cannotDisconnectSSHTitle(minimumPythonVersion: "3.7", hostname: nil),
            "Advanced SSH features are unavailable because Python 3.7 or later was not found on remote host"
        )
        XCTAssertEqual(
            PTYSessionNaggingCoordinator.cannotDisconnectSSHTitle(minimumPythonVersion: "3.7", hostname: "box"),
            "Advanced SSH features are unavailable because Python 3.7 or later was not found on box"
        )
    }
}
