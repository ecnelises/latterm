import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalTabPresentationTests: XCTestCase {
    func testResolvedTitleHandlesOverridesTmuxAndFallbacks() {
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: "Custom",
                                                  sessionName: "Shell",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: false,
                                                  tmuxWindowName: "win",
                                                  tmuxPrefix: "⌘ "),
            "Custom"
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: "Custom",
                                                  sessionName: "Shell",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: true,
                                                  tmuxWindowName: "win",
                                                  tmuxPrefix: "⌘ "),
            "⌘ Custom"
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: "⌘ Custom",
                                                  sessionName: "Shell",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: true,
                                                  tmuxWindowName: "win",
                                                  tmuxPrefix: "⌘ "),
            "⌘ Custom"
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: nil,
                                                  sessionName: "Shell",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: false,
                                                  tmuxWindowName: nil,
                                                  tmuxPrefix: "⌘ "),
            "Shell"
        )
        // Issue 13072: empty newName must fall back to the session's current name.
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: "",
                                                  sessionName: "",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: false,
                                                  tmuxWindowName: nil,
                                                  tmuxPrefix: "⌘ "),
            "Fallback"
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: nil,
                                                  sessionName: nil,
                                                  fallbackSessionName: nil,
                                                  tmuxTab: false,
                                                  tmuxWindowName: nil,
                                                  tmuxPrefix: "⌘ "),
            ""
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: nil,
                                                  sessionName: "Pane Title",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: true,
                                                  tmuxWindowName: "win",
                                                  tmuxPrefix: "⌘ "),
            "Pane Title"
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: nil,
                                                  sessionName: "",
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: true,
                                                  tmuxWindowName: "win",
                                                  tmuxPrefix: "⌘ "),
            "⌘ win"
        )
        XCTAssertEqual(
            TerminalTabPresentation.resolvedTitle(override: nil,
                                                  sessionName: nil,
                                                  fallbackSessionName: "Fallback",
                                                  tmuxTab: true,
                                                  tmuxWindowName: "",
                                                  tmuxPrefix: "⌘ "),
            "⌘ Fallback"
        )
    }

    func testTabBarLabelCombinesStatusAndSubtitle() {
        XCTAssertEqual(
            TerminalTabPresentation.tabBarLabel(title: "Tab", subtitle: "sub", statusText: nil, showStatusInSubtitle: true),
            "Tab\nsub"
        )
        XCTAssertEqual(
            TerminalTabPresentation.tabBarLabel(title: "Tab", subtitle: nil, statusText: "Waiting", showStatusInSubtitle: true),
            "Tab\nWaiting"
        )
        XCTAssertEqual(
            TerminalTabPresentation.tabBarLabel(title: "Tab", subtitle: "sub", statusText: "Waiting", showStatusInSubtitle: true),
            "Tab\nWaiting \u{2013} sub"
        )
        XCTAssertEqual(
            TerminalTabPresentation.tabBarLabel(title: "Tab", subtitle: "sub", statusText: "Waiting", showStatusInSubtitle: false),
            "Tab\nsub"
        )
        XCTAssertEqual(
            TerminalTabPresentation.tabBarLabel(title: "Tab", subtitle: "", statusText: "Waiting", showStatusInSubtitle: false),
            "Tab\n"
        )
    }

    func testTmuxPerTabSettingRoundTripsWithPaddingAndMultipleKeys() {
        XCTAssertNil(TerminalTabPresentation.encodeTmuxPerTabSetting(titleOverrideFormat: nil))

        let original = "a" // base64 "YQ==" exercises '=' padding after first '='
        let encoded = TerminalTabPresentation.encodeTmuxPerTabSetting(titleOverrideFormat: original)
        XCTAssertEqual(encoded, "t=YQ==")
        XCTAssertEqual(TerminalTabPresentation.decodeTmuxPerTabTitleOverride(from: encoded), original)

        let unicode = "开发终端 🧪"
        let unicodeEncoded = TerminalTabPresentation.encodeTmuxPerTabSetting(titleOverrideFormat: unicode)
        XCTAssertEqual(TerminalTabPresentation.decodeTmuxPerTabTitleOverride(from: "x=1&\(unicodeEncoded!)&y=2"), unicode)

        XCTAssertNil(TerminalTabPresentation.decodeTmuxPerTabTitleOverride(from: nil))
        XCTAssertNil(TerminalTabPresentation.decodeTmuxPerTabTitleOverride(from: "x=1&t=!!!invalid!!!"))
        XCTAssertNil(TerminalTabPresentation.decodeTmuxPerTabTitleOverride(from: "t="))
    }

    func testBlurEnabledAndRadiusAggregation() throws {
        let s1 = try XCTUnwrap(PTYSession(synthetic: true))
        let s2 = try XCTUnwrap(PTYSession(synthetic: true))
        s1.profile = [KEY_BLUR: true, KEY_BLUR_RADIUS: 4.0]
        s2.profile = [KEY_BLUR: true] // defaults to 2.0

        XCTAssertEqual(TerminalTabPresentation.blurRadius(for: [s1, s2], maxRadius: 10.0), 3.0, accuracy: 0.001)
        XCTAssertEqual(TerminalTabPresentation.blurRadius(for: [s1, s2], maxRadius: 2.5), 2.5, accuracy: 0.001)
        XCTAssertEqual(TerminalTabPresentation.blurRadius(for: [], maxRadius: 10.0), 2.0, accuracy: 0.001)

        s1.profile = [KEY_BLUR: false]
        s2.profile = [KEY_BLUR: false]
        XCTAssertEqual(TerminalTabPresentation.blurRadius(for: [s1, s2], maxRadius: 10.0), 2.0, accuracy: 0.001)
        XCTAssertFalse(TerminalTabPresentation.blurEnabled(for: [s1, s2]))
    }

    func testFlexibleViewColorAndEffectiveColor() {
        let black = TerminalTabPresentation.flexibleViewColor(backgroundColor: .white,
                                                              transparency: 0.5,
                                                              useTransparency: true,
                                                              fullScreen: true,
                                                              useBlackInFullScreen: true)
        XCTAssertEqual(black, .black)

        let darkBg = NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 1)
        let lightened = TerminalTabPresentation.flexibleViewColor(backgroundColor: darkBg,
                                                                  transparency: 0.25,
                                                                  useTransparency: true,
                                                                  fullScreen: false,
                                                                  useBlackInFullScreen: false)
        XCTAssertEqual(lightened.redComponent, 0.1, accuracy: 0.001)
        XCTAssertEqual(lightened.alphaComponent, 0.75, accuracy: 0.001)

        let lightBg = NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 1)
        let darkened = TerminalTabPresentation.flexibleViewColor(backgroundColor: lightBg,
                                                                 transparency: 0.25,
                                                                 useTransparency: false,
                                                                 fullScreen: false,
                                                                 useBlackInFullScreen: false)
        XCTAssertEqual(darkened.redComponent, 0.9, accuracy: 0.001)
        XCTAssertEqual(darkened.alphaComponent, 1.0, accuracy: 0.001)

        let profile: [AnyHashable: Any] = [
            KEY_BACKGROUND_COLOR: NSColor(calibratedRed: 0.2, green: 0.4, blue: 0.6, alpha: 1.0).dictionaryValue,
            KEY_TRANSPARENCY: 0.5
        ]
        let fallback = NSColor.red
        let withinCell = TerminalTabPresentation.flexibleViewEffectiveColor(rootSize: NSSize(width: 100, height: 100),
                                                                            flexibleSize: NSSize(width: 105, height: 110),
                                                                            cellSize: NSSize(width: 8, height: 16),
                                                                            fullScreen: false,
                                                                            profile: profile,
                                                                            useTransparency: true,
                                                                            darkAppearance: true,
                                                                            fallbackColor: { fallback })
        XCTAssertNotEqual(withinCell, fallback)
        XCTAssertEqual(withinCell.alphaComponent, 0.5, accuracy: 0.001)

        let tooLarge = TerminalTabPresentation.flexibleViewEffectiveColor(rootSize: NSSize(width: 100, height: 100),
                                                                          flexibleSize: NSSize(width: 110, height: 110),
                                                                          cellSize: NSSize(width: 8, height: 16),
                                                                          fullScreen: false,
                                                                          profile: profile,
                                                                          useTransparency: true,
                                                                          darkAppearance: true,
                                                                          fallbackColor: { fallback })
        XCTAssertEqual(tooLarge, fallback)

        let fullScreen = TerminalTabPresentation.flexibleViewEffectiveColor(rootSize: NSSize(width: 100, height: 100),
                                                                            flexibleSize: NSSize(width: 101, height: 101),
                                                                            cellSize: NSSize(width: 8, height: 16),
                                                                            fullScreen: true,
                                                                            profile: profile,
                                                                            useTransparency: true,
                                                                            darkAppearance: true,
                                                                            fallbackColor: { fallback })
        XCTAssertEqual(fullScreen, fallback)
    }

    func testIconPriorityOrdering() {
        let light = NSAppearance(named: .aqua)
        let status = iTermSessionTabStatus(sessionID: "s")
        status.statusText = "Waiting"
        status.hasIndicator = true
        status.indicatorColor = iTermSRGBColor(r: 1, g: 0, b: 0)

        let dotIcon = TerminalTabPresentation.icon(status: status,
                                                   prominent: true,
                                                   state: [.deadState, .bellState, .newOutputState],
                                                   showNewOutputIndicator: true,
                                                   appearance: light,
                                                   preferredTabStyle: .TAB_STYLE_LIGHT)
        XCTAssertNotNil(dotIcon)
        XCTAssertEqual(dotIcon?.size, NSSize(width: 16, height: 16))

        let deadIcon = TerminalTabPresentation.icon(status: nil,
                                                    prominent: false,
                                                    state: [.deadState, .bellState],
                                                    showNewOutputIndicator: true,
                                                    appearance: light,
                                                    preferredTabStyle: .TAB_STYLE_LIGHT)
        let bellIcon = TerminalTabPresentation.icon(status: nil,
                                                    prominent: false,
                                                    state: [.bellState, .newOutputState],
                                                    showNewOutputIndicator: true,
                                                    appearance: light,
                                                    preferredTabStyle: .TAB_STYLE_LIGHT)
        let outputIcon = TerminalTabPresentation.icon(status: nil,
                                                      prominent: false,
                                                      state: .newOutputState,
                                                      showNewOutputIndicator: true,
                                                      appearance: light,
                                                      preferredTabStyle: .TAB_STYLE_LIGHT)
        let suppressedOutputIcon = TerminalTabPresentation.icon(status: nil,
                                                                prominent: false,
                                                                state: .newOutputState,
                                                                showNewOutputIndicator: false,
                                                                appearance: light,
                                                                preferredTabStyle: .TAB_STYLE_LIGHT)
        let idleIcon = TerminalTabPresentation.icon(status: nil,
                                                    prominent: false,
                                                    state: .idleState,
                                                    showNewOutputIndicator: true,
                                                    appearance: light,
                                                    preferredTabStyle: .TAB_STYLE_LIGHT)
        let noneIcon = TerminalTabPresentation.icon(status: nil,
                                                    prominent: false,
                                                    state: [],
                                                    showNewOutputIndicator: true,
                                                    appearance: light,
                                                    preferredTabStyle: .TAB_STYLE_LIGHT)

        XCTAssertNotNil(deadIcon)
        XCTAssertNotNil(bellIcon)
        XCTAssertNotNil(outputIcon)
        XCTAssertNotNil(idleIcon)
        XCTAssertNil(suppressedOutputIcon)
        XCTAssertNil(noneIcon)
        XCTAssertNotEqual(deadIcon, bellIcon)
        XCTAssertNotEqual(bellIcon, outputIcon)
    }

    func testPaneOrdinalsForOneThroughTenPanes() {
        XCTAssertEqual(TerminalTabPresentation.paneOrdinals(count: 0), [])
        XCTAssertEqual(TerminalTabPresentation.paneOrdinals(count: 1), [1])
        XCTAssertEqual(TerminalTabPresentation.paneOrdinals(count: 3), [1, 2, 3])
        XCTAssertEqual(TerminalTabPresentation.paneOrdinals(count: 8), [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(TerminalTabPresentation.paneOrdinals(count: 9), [1, 2, 3, 4, 5, 6, 7, 8, 9])
        XCTAssertEqual(TerminalTabPresentation.paneOrdinals(count: 10), [1, 2, 3, 4, 5, 6, 7, 8, 0, 9])
    }

    func testAggregatedProgressPrefersActiveVisibleProgressThenSibling() throws {
        let active = try XCTUnwrap(PTYSession(synthetic: true))
        let sibling = try XCTUnwrap(PTYSession(synthetic: true))

        XCTAssertEqual(TerminalTabPresentation.aggregatedProgress(active: active, sessions: [active, sibling]), .stopped)

        sibling.screen.performBlock(joinedThreads: { _, state, _ in
            state.progress = .indeterminate
        })
        sibling.sync()
        XCTAssertEqual(TerminalTabPresentation.aggregatedProgress(active: active, sessions: [active, sibling]), .indeterminate)

        active.screen.performBlock(joinedThreads: { _, state, _ in
            state.progress = .error
        })
        active.sync()
        XCTAssertEqual(TerminalTabPresentation.aggregatedProgress(active: active, sessions: [active, sibling]), .error)
    }

    func testDirectionNameMapping() {
        XCTAssertEqual(TerminalTabPresentation.edge(forDirectionName: "left")?.uintValue, NSRectEdge.minX.rawValue)
        XCTAssertEqual(TerminalTabPresentation.edge(forDirectionName: "right")?.uintValue, NSRectEdge.maxX.rawValue)
        XCTAssertEqual(TerminalTabPresentation.edge(forDirectionName: "above")?.uintValue, NSRectEdge.minY.rawValue)
        XCTAssertEqual(TerminalTabPresentation.edge(forDirectionName: "below")?.uintValue, NSRectEdge.maxY.rawValue)
        XCTAssertNil(TerminalTabPresentation.edge(forDirectionName: "diagonal"))
    }
}
