import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalPaneSwapTests: XCTestCase {
    func testSameTabSiblingSwapExchangesOrderAndPreservesActiveSession() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let first = try XCTUnwrap(tab.activeSession)
        let second = fixture.split(first, vertically: true)
        tab.activeSession = first

        let split = try XCTUnwrap(first.view?.superview as? PTYSplitView)
        XCTAssertTrue(split.subviews.first === first.view)

        tab.swapSession(first, with: second)

        XCTAssertTrue(split.subviews.first === second.view)
        XCTAssertTrue(split.subviews.last === first.view)
        XCTAssertTrue(tab.activeSession === first)
        XCTAssertTrue(first.delegate === tab)
        XCTAssertTrue(second.delegate === tab)
        XCTAssertTrue(tab.session(for: first.view) === first)
        XCTAssertTrue(tab.session(for: second.view) === second)
        tab.checkInvariants("After same-tab swap")
    }

    func testCrossTabSwapUpdatesDelegatesMapsAndActiveSessionsWithoutLeaks() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab1 = try XCTUnwrap(fixture.terminal.currentTab())
        let session1 = try XCTUnwrap(tab1.activeSession)
        let session2 = fixture.addTab()
        let tab2 = try XCTUnwrap(session2.delegate as? PTYTab)
        let view1 = try XCTUnwrap(session1.view)
        let view2 = try XCTUnwrap(session2.view)

        tab1.swapSession(session1, with: session2)

        XCTAssertTrue(session1.delegate === tab2)
        XCTAssertTrue(session2.delegate === tab1)
        XCTAssertTrue(tab1.activeSession === session2)
        XCTAssertTrue(tab2.activeSession === session1)
        XCTAssertTrue(tab1.session(for: view2) === session2)
        XCTAssertNil(tab1.session(for: view1))
        XCTAssertTrue(tab2.session(for: view1) === session1)
        XCTAssertNil(tab2.session(for: view2))
        XCTAssertEqual((tab1.sessions() ?? []).map(ObjectIdentifier.init), [ObjectIdentifier(session2)])
        XCTAssertEqual((tab2.sessions() ?? []).map(ObjectIdentifier.init), [ObjectIdentifier(session1)])
        tab1.checkInvariants("After cross-tab swap tab1")
        tab2.checkInvariants("After cross-tab swap tab2")
    }

    func testCrossTabSwapWhileMaximizedUnmaximizesBothTabs() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab1 = try XCTUnwrap(fixture.terminal.currentTab())
        let session1 = try XCTUnwrap(tab1.activeSession)
        _ = fixture.split(session1, vertically: true)
        tab1.activeSession = session1
        tab1.maximize()

        let session2 = fixture.addTab()
        let tab2 = try XCTUnwrap(session2.delegate as? PTYTab)
        _ = fixture.split(session2, vertically: true)
        tab2.activeSession = session2
        tab2.maximize()

        XCTAssertTrue(tab1.isMaximized)
        XCTAssertTrue(tab2.isMaximized)

        tab1.swapSession(session1, with: session2)

        XCTAssertFalse(tab1.isMaximized)
        XCTAssertFalse(tab2.isMaximized)
        XCTAssertTrue(session1.delegate === tab2)
        XCTAssertTrue(session2.delegate === tab1)
        tab1.checkInvariants("After maximized cross-tab swap tab1")
        tab2.checkInvariants("After maximized cross-tab swap tab2")
    }

    func testSwapWithSelfOrLockedSessionIsNoOp() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let first = try XCTUnwrap(tab.activeSession)
        let second = fixture.split(first, vertically: true)
        tab.activeSession = first
        let split = try XCTUnwrap(first.view?.superview as? PTYSplitView)

        tab.swapSession(first, with: first)
        XCTAssertTrue(split.subviews.first === first.view)

        tab.lockedSession = first
        tab.swapSession(first, with: second)
        XCTAssertTrue(split.subviews.first === first.view)
        XCTAssertTrue(split.subviews.last === second.view)
    }

    private func makeBuriedPeer(like session: PTYSession) throws -> PTYSession {
        let buried = try XCTUnwrap(PTYSession(synthetic: false))
        buried.profile = session.profile
        let frame = session.view?.frame ?? NSRect(x: 0, y: 0, width: 400, height: 300)
        buried.view = SessionView(frame: frame)
        buried.bury()
        return buried
    }

    func testBuriedPeerSwapClearsDetachedDelegateAndMapEntry() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let existing = try XCTUnwrap(tab.activeSession)
        let sibling = fixture.split(existing, vertically: true)
        let existingView = try XCTUnwrap(existing.view)
        let split = try XCTUnwrap(existingView.superview as? PTYSplitView)
        let originalIndex = try XCTUnwrap(split.subviews.firstIndex(of: existingView))

        let buried = try makeBuriedPeer(like: existing)
        let buriedView = try XCTUnwrap(buried.view)
        XCTAssertNil(buriedView.superview)

        tab.activeSession = existing
        tab.swapSession(existing, withBuriedSession: buried)

        XCTAssertEqual(split.subviews.firstIndex(of: buriedView), originalIndex)
        XCTAssertNil(existingView.superview)
        XCTAssertNil(existing.delegate)
        XCTAssertTrue(buried.delegate === tab)
        XCTAssertNil(tab.session(for: existingView))
        XCTAssertTrue(tab.session(for: buriedView) === buried)
        XCTAssertTrue(tab.activeSession === buried)
        XCTAssertEqual(Set((tab.sessions() ?? []).map(ObjectIdentifier.init)),
                       Set([ObjectIdentifier(buried), ObjectIdentifier(sibling)]))
        tab.checkInvariants("After buried peer swap")
    }

    func testBuriedPeerSwapWhileMaximizedRestoresMaximizationWithNewPeer() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let existing = try XCTUnwrap(tab.activeSession)
        _ = fixture.split(existing, vertically: true)
        tab.activeSession = existing
        tab.maximize()
        XCTAssertTrue(tab.isMaximized)

        let buried = try makeBuriedPeer(like: existing)
        let buriedView = try XCTUnwrap(buried.view)

        tab.swapSession(existing, withBuriedSession: buried)

        XCTAssertTrue(tab.isMaximized)
        XCTAssertTrue(tab.activeSession === buried)
        XCTAssertTrue(buried.delegate === tab)
        XCTAssertNil(existing.delegate)
        XCTAssertNil(tab.session(for: existing.view))
        XCTAssertTrue(tab.session(for: buriedView) === buried)
    }

    func testBuriedPeerSwapRefusesSyntheticSession() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let live = try XCTUnwrap(tab.activeSession)
        let synthetic = try XCTUnwrap(fixture.terminal.syntheticSession(for: live))
        XCTAssertTrue(tab.install(synthetic, replacing: live))

        let buried = try makeBuriedPeer(like: live)

        tab.swapSession(synthetic, withBuriedSession: buried)

        XCTAssertTrue(synthetic.delegate === tab)
        XCTAssertNil(buried.delegate)
        XCTAssertTrue(tab.session(for: synthetic.view) === synthetic)
        XCTAssertNil(tab.session(for: buried.view))
    }

    func testReplaceContentsAdoptsSourceWithoutLeakingOldMapEntries() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let oldSession = try XCTUnwrap(tab.activeSession)
        let oldView = try XCTUnwrap(oldSession.view)

        let newSession = fixture.addTab()
        let source = try XCTUnwrap(newSession.delegate as? PTYTab)
        let newView = try XCTUnwrap(newSession.view)

        tab.replaceContents(with: source)

        XCTAssertNil(tab.session(for: oldView))
        XCTAssertTrue(tab.session(for: newView) === newSession)
        XCTAssertTrue(newSession.delegate === tab)
        XCTAssertTrue(source.sessions()?.isEmpty == true)
        XCTAssertEqual((tab.sessions() ?? []).map(ObjectIdentifier.init), [ObjectIdentifier(newSession)])
        tab.checkInvariants("After replaceContents")
    }

    private final class ToolbarSession: PTYSession {
        var movedTo: PTYSession?
        var customToolbarItems = [SessionToolbarGenericView]()

        override func moveToolbar(to destination: PTYSession) {
            movedTo = destination
            super.moveToolbar(to: destination)
        }

        override var desiredToolbarItems: [SessionToolbarGenericView]? {
            customToolbarItems.isEmpty ? nil : customToolbarItems
        }
    }

    func testActivatePeerDoesNotStealToolbarWhenSwapIsLocked() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let anchor = try XCTUnwrap(tab.activeSession)
        let visible = try XCTUnwrap(ToolbarSession(synthetic: false))
        visible.profile = anchor.profile
        XCTAssertTrue(fixture.terminal.splitVertically(true, before: false, adding: visible,
                                                       targetSession: anchor, performSetup: true))
        let buried = try makeBuriedPeer(like: visible)
        let port = PTYSessionPeerPort(peers: [
            "visible": iTermPromise<PTYSession>(value: visible),
            "buried": iTermPromise<PTYSession>(value: buried)
        ], activeSessionIdentifier: "visible", leaderIdentifier: "visible")
        let item = SessionToolbarGenericView(identifier: "test-toolbar",
                                             priority: 0,
                                             view: NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 20)))
        visible.customToolbarItems = [item]
        visible.view?.setToolbarItems([item])

        tab.lockedSession = visible
        tab.sessionActivate(buried, amongPeers: port, moveToolbar: true)

        XCTAssertNil(visible.movedTo)
        XCTAssertTrue(visible.delegate === tab)
        XCTAssertNil(buried.delegate)
        XCTAssertGreaterThan(visible.view?.toolbarReservedHeight ?? 0, 0)
        XCTAssertEqual(buried.view?.toolbarReservedHeight ?? 0, 0)
        visible.peerPort = nil
        buried.peerPort = nil
    }
}
