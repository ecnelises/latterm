//
//  PTYSessionTabColorResetTests.swift
//  iTerm2 ModernTests
//
//  OSC 6;1;bg;*;default (and OSC 1337 SetColors=tab=default) must put the tab
//  color back exactly the way the profile had it. The hard case is a profile
//  that has separate light/dark colors turned on but carries its tab color on
//  the base key alone, which is what a profile predating the per-appearance
//  variants looks like: the escape sequence invents the (Light)/(Dark) keys, so
//  the reset has to remove them again rather than leave them holding a value the
//  profile never had. Issue 13058.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionTabColorResetTests: XCTestCase {
    private let lightTabColorKey = KEY_TAB_COLOR + COLORS_LIGHT_MODE_SUFFIX
    private let darkTabColorKey = KEY_TAB_COLOR + COLORS_DARK_MODE_SUFFIX
    private let lightUseTabColorKey = KEY_USE_TAB_COLOR + COLORS_LIGHT_MODE_SUFFIX
    private let darkUseTabColorKey = KEY_USE_TAB_COLOR + COLORS_DARK_MODE_SUFFIX

    private let green = NSColor(srgbRed: 0, green: 0.8, blue: 0.2, alpha: 1)

    private func makeSession(profile: [AnyHashable: Any],
                             file: StaticString = #filePath,
                             line: UInt = #line) -> PTYSession {
        let session = PTYSession(synthetic: false)!
        // Assign the profile directly. setProfile(_:preservingName:) is the API a
        // window would use, but it refuses a session that has no profile yet.
        session.profile = profile.merging([KEY_GUID: ProfileModel.freshGuid()!]) { a, _ in a }
        XCTAssertNotNil(session.profile, "Test setup: the session must have a profile",
                        file: file, line: line)
        return session
    }

    /// NSColor equality is too strict here: a color that round-tripped through the
    /// profile carries a different colorspace flavor than the literal it came from,
    /// so compare the components.
    private func assertSameColor(_ actual: NSColor?,
                                 _ expected: NSColor,
                                 _ message: String = "",
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        guard let actual = actual?.usingColorSpace(.sRGB) else {
            XCTFail("Expected a tab color. " + message, file: file, line: line)
            return
        }
        let want = expected.usingColorSpace(.sRGB)!
        XCTAssertEqual(actual.redComponent, want.redComponent, accuracy: 0.001, message, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, want.greenComponent, accuracy: 0.001, message, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, want.blueComponent, accuracy: 0.001, message, file: file, line: line)
    }

    /// The session's profile, or an empty dictionary plus a failure. Going through
    /// this keeps a nil profile from satisfying the XCTAssertNil checks vacuously.
    private func profile(of session: PTYSession,
                         file: StaticString = #filePath,
                         line: UInt = #line) -> [AnyHashable: Any] {
        guard let profile = session.profile else {
            XCTFail("The session lost its profile", file: file, line: line)
            return [:]
        }
        return profile
    }

    /// A profile that uses separate light/dark colors and has a tab color on the
    /// base key only.
    private func baseOnlyTabColorProfile() -> [AnyHashable: Any] {
        return [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                KEY_USE_TAB_COLOR: true,
                KEY_TAB_COLOR: ITAddressBookMgr.encode(green)!]
    }

    /// The three-write form every wrapper script uses: one control sequence per
    /// component. The first write is the one that invents the variant keys.
    private func setTabColorByEscapeSequence(_ session: PTYSession,
                                             red: CGFloat,
                                             green: CGFloat,
                                             blue: CGFloat) {
        session.screenSetTabColorRedComponent(to: red)
        session.screenSetTabColorGreenComponent(to: green)
        session.screenSetTabColorBlueComponent(to: blue)
    }

    func testRepeatedForegroundOverridesRestoreTheEditedSessionColor() {
        let key = KEY_FOREGROUND_COLOR
        let lightKey = key + COLORS_LIGHT_MODE_SUFFIX
        let darkKey = key + COLORS_DARK_MODE_SUFFIX
        let original = green.dictionaryValue
        let session = makeSession(profile: [key: original])

        XCTAssertFalse(session.screenSetColor(.red, profileKey: darkKey))
        XCTAssertFalse(session.screenSetColor(.blue, profileKey: lightKey))
        XCTAssertNotNil(profile(of: session)[lightKey])
        let edited = NSColor.orange.dictionaryValue
        session.setSessionSpecificProfileValues([darkKey: edited])
        _ = session.screenResetColor(withColorMapKey: kColorMapForeground, profileKey: key, dark: false)

        let after = profile(of: session)
        XCTAssertEqual(after[key] as? NSDictionary, original as NSDictionary)
        XCTAssertEqual(after[darkKey] as? NSDictionary, edited as NSDictionary)
        XCTAssertNil(after[lightKey])
    }

    func testSavedColorsShareTheFirstOverrideBaseline() {
        let key = KEY_FOREGROUND_COLOR
        let slot = SavedColorsSlot(text: .blue, background: .black, selectionText: .white,
                                   selectionBackground: .red) { _ in .green }
        let original = green.dictionaryValue
        let session = makeSession(profile: [key: original, KEY_MATCH_COLOR: original])

        XCTAssertFalse(session.screenSetColor(.red, profileKey: key))
        session.screenRestoreColors(from: slot)
        XCTAssertEqual(profile(of: session)[key] as? NSDictionary, slot.text.dictionaryValue as NSDictionary)
        _ = session.screenResetColor(withColorMapKey: kColorMapForeground, profileKey: key, dark: true)

        let after = profile(of: session)
        XCTAssertEqual(after[key] as? NSDictionary, original as NSDictionary)
        XCTAssertNil(after[key + COLORS_LIGHT_MODE_SUFFIX])
        XCTAssertNil(after[key + COLORS_DARK_MODE_SUFFIX])
        XCTAssertEqual(after[KEY_MATCH_COLOR] as? NSDictionary, original as NSDictionary)
    }

    func testResetRestoresBaseTabColorAndRemovesInventedVariants() {
        let session = makeSession(profile: baseOnlyTabColorProfile())

        setTabColorByEscapeSequence(session, red: 1, green: 0.5, blue: 0)
        XCTAssertNotNil(profile(of: session)[darkTabColorKey],
                        "Baseline: the escape sequence writes the variant keys")

        session.screenSetCurrentTabColor(nil)

        let after = profile(of: session)
        XCTAssertNil(after[darkTabColorKey],
                     "The reset must remove the Tab Color (Dark) key the escape sequence invented, not leave a color there")
        XCTAssertNil(after[lightTabColorKey],
                     "The reset must remove the Tab Color (Light) key the escape sequence invented, not leave a color there")
        XCTAssertNil(after[darkUseTabColorKey],
                     "The reset must not leave a Use Tab Color (Dark) bit behind, which would shadow the profile's own Use Tab Color")
        XCTAssertNil(after[lightUseTabColorKey],
                     "The reset must not leave a Use Tab Color (Light) bit behind, which would shadow the profile's own Use Tab Color")

        XCTAssertEqual(after[KEY_TAB_COLOR] as? NSDictionary,
                       ITAddressBookMgr.encode(green) as NSDictionary?,
                       "The reset must restore the profile's own tab color")
        XCTAssertEqual(after[KEY_USE_TAB_COLOR] as? Bool, true,
                       "The reset must restore the profile's own enable bit")
        assertSameColor(session.tabColor, green,
                        "The effective tab color must be the profile's again")
    }

    func testResetAfterASingleWriteAlsoRemovesInventedVariants() {
        // A single write can't capture a polluted baseline, but it still invents
        // the variant keys, so the reset has the same work to do.
        let session = makeSession(profile: baseOnlyTabColorProfile())

        session.screenSetCurrentTabColor(.red)
        XCTAssertNotNil(profile(of: session)[darkTabColorKey],
                        "Baseline: the escape sequence writes the variant keys")

        session.screenSetCurrentTabColor(nil)

        let after = profile(of: session)
        XCTAssertNil(after[darkTabColorKey])
        XCTAssertNil(after[darkUseTabColorKey])
        assertSameColor(session.tabColor, green,
                        "The effective tab color must be the profile's again")
    }

    func testResetRestoresVariantsTheProfileActuallyHas() {
        // The other shape: the profile carries all three variants. Those are real
        // profile values, so the reset must put them back rather than remove them.
        let encoded = ITAddressBookMgr.encode(green)!
        let session = makeSession(profile: [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                                            KEY_USE_TAB_COLOR: true,
                                            lightUseTabColorKey: true,
                                            darkUseTabColorKey: true,
                                            KEY_TAB_COLOR: encoded,
                                            lightTabColorKey: encoded,
                                            darkTabColorKey: encoded])

        setTabColorByEscapeSequence(session, red: 1, green: 0.5, blue: 0)
        session.screenSetCurrentTabColor(nil)

        let after = profile(of: session)
        XCTAssertEqual(after[darkTabColorKey] as? NSDictionary, encoded as NSDictionary,
                       "A variant the profile really had must be restored, not removed")
        XCTAssertEqual(after[darkUseTabColorKey] as? Bool, true)
        assertSameColor(session.tabColor, green)
    }

    func testResetWithNoTabColorInProfileLeavesNoTabColor() {
        // A profile with no tab color at all: the reset must leave the session
        // with no tab color and no invented keys.
        let session = makeSession(profile: [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true])

        setTabColorByEscapeSequence(session, red: 1, green: 0, blue: 0)
        session.screenSetCurrentTabColor(nil)

        let after = profile(of: session)
        XCTAssertNil(session.tabColor, "The session must end up with no tab color")
        XCTAssertNil(after[darkTabColorKey])
        XCTAssertNil(after[lightTabColorKey])
    }

    func testPaletteUsesIndexedDefaultsAndClearsDisabledUnderline() {
        let profile: [AnyHashable: Any] = [
            KEY_USE_UNDERLINE_COLOR: false,
            KEY_UNDERLINE_COLOR: green.dictionaryValue,
            String(format: KEYTEMPLATE_ANSI_X_COLOR, 1): green.dictionaryValue
        ]
        let palette = PTYSessionProfilePalette.table(profile: profile, dark: false)
        XCTAssertTrue(palette[NSNumber(value: kColorMapUnderline)] is NSNull)
        let first = Int(kColorMap8bitBase)
        XCTAssertTrue((0..<16).allSatisfy { palette[NSNumber(value: first + $0)] is NSColor })
        assertSameColor(palette[NSNumber(value: first)] as? NSColor,
                        NSColor(srgbRed: 0.078431375, green: 0.098039217, blue: 0.117647059, alpha: 1))
        assertSameColor(palette[NSNumber(value: first + 1)] as? NSColor, green)
    }

    func testColorFgBgUsesLastMatchingIndexForActiveAppearance() {
        let suffix = COLORS_DARK_MODE_SUFFIX
        let profile: [AnyHashable: Any] = [
            KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
            KEY_FOREGROUND_COLOR + suffix: green.dictionaryValue,
            KEY_BACKGROUND_COLOR + suffix: NSColor.black.dictionaryValue,
            String(format: KEYTEMPLATE_ANSI_X_COLOR, 3) + suffix: NSColor.black.dictionaryValue,
            String(format: KEYTEMPLATE_ANSI_X_COLOR, 5) + suffix: green.dictionaryValue,
            String(format: KEYTEMPLATE_ANSI_X_COLOR, 14) + suffix: green.dictionaryValue
        ]
        XCTAssertEqual(PTYSessionProfilePalette.colorFgBg(profile: profile, keyProfile: profile, dark: true), "14;3")
    }

    func testTabColorChannelReplacementPreservesOtherChannelsAndDefaultsFromNil() {
        let fromNilRed = PTYSessionColorOverrides.tabColorByReplacingRed(0.5, in: nil)
        XCTAssertEqual(fromNilRed.redComponent, 0.5, accuracy: 0.001)
        XCTAssertEqual(fromNilRed.greenComponent, 0, accuracy: 0.001)
        XCTAssertEqual(fromNilRed.blueComponent, 0, accuracy: 0.001)
        XCTAssertEqual(fromNilRed.alphaComponent, 1, accuracy: 0.001)

        let withGreen = PTYSessionColorOverrides.tabColorByReplacingGreen(0.75, in: fromNilRed)
        XCTAssertEqual(withGreen.redComponent, 0.5, accuracy: 0.001)
        XCTAssertEqual(withGreen.greenComponent, 0.75, accuracy: 0.001)
        XCTAssertEqual(withGreen.blueComponent, 0, accuracy: 0.001)

        let withBlue = PTYSessionColorOverrides.tabColorByReplacingBlue(0.25, in: withGreen)
        XCTAssertEqual(withBlue.redComponent, 0.5, accuracy: 0.001)
        XCTAssertEqual(withBlue.greenComponent, 0.75, accuracy: 0.001)
        XCTAssertEqual(withBlue.blueComponent, 0.25, accuracy: 0.001)
    }

    func testProfileColorResetChangesIncludesOnlyOverriddenKeysAndUsesNSNullForMissing() {
        let darkKey = "Foreground Color" + COLORS_DARK_MODE_SUFFIX
        let lightKey = "Background Color" + COLORS_LIGHT_MODE_SUFFIX
        let originalColor: [String: Any] = ["Red Component": 0.2]
        let changes = PTYSessionColorOverrides.profileColorResetChanges(
            baseKeys: ["Foreground Color", "Background Color"],
            overriddenKeys: [darkKey, lightKey],
            originalProfile: [darkKey: originalColor]
        )
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual((changes[darkKey] as? [String: Any])?["Red Component"] as? Double, 0.2)
        XCTAssertTrue(changes[lightKey] is NSNull)
    }

    func testProfileColorsSnapshotResolvesDarkAndLightAmendedKeys() {
        let prev: [AnyHashable: Any] = [
            KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
            KEY_USE_SELECTED_TEXT_COLOR + COLORS_DARK_MODE_SUFFIX: false
        ]
        let next: [AnyHashable: Any] = [
            KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
            KEY_USE_SELECTED_TEXT_COLOR + COLORS_DARK_MODE_SUFFIX: true,
            KEY_HARMONIZE_256_COLORS + COLORS_DARK_MODE_SUFFIX: true,
            KEY_MINIMUM_CONTRAST + COLORS_DARK_MODE_SUFFIX: 0.4,
            KEY_USE_ACTIVE_PANE_BORDER + COLORS_DARK_MODE_SUFFIX: true,
            KEY_SMART_CURSOR_COLOR + COLORS_DARK_MODE_SUFFIX: true
        ]
        let snapshot = PTYSessionColorOverrides.profileColorsSnapshot(
            forProfile: next,
            previousProfile: prev,
            dark: true
        )
        XCTAssertTrue(snapshot.harmonize)
        XCTAssertTrue(snapshot.selectedTextColorChanged)
        XCTAssertTrue(snapshot.willUseSelectedTextColor)
        XCTAssertTrue(snapshot.useActivePaneBorder)
        XCTAssertTrue(snapshot.smartCursorColor)
        XCTAssertEqual(snapshot.minimumContrast, 0.4, accuracy: 0.001)
        XCTAssertEqual(snapshot.minimumContrastKey, KEY_MINIMUM_CONTRAST + COLORS_DARK_MODE_SUFFIX)
    }
}
