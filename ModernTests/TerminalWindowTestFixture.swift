//
//  TerminalWindowTestFixture.swift
//  ModernTests
//
//  Hosts a real terminal window (PseudoTerminal) in the test process with sessions that are set up
//  like ordinary ones but never launch a process. Pair it with MouseEventSynthesizer to drive views
//  with mouse events the way a user would, without a person at the keyboard.
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowTestFixture {
    let terminal: PseudoTerminal
    private let profile: [AnyHashable: Any]

    var window: NSWindow {
        guard let window = terminal.window else {
            it_fatalError("Terminal has no window")
        }
        return window
    }

    /// Build a window with one tab and one session. Rendering tests can
    /// keep its view hierarchy offscreen and avoid changing keyboard focus.
    init(showWindow: Bool = true) {
        guard let profile = ProfileModel.sharedInstance().defaultBookmark(),
              let terminal = PseudoTerminal(smartLayout: false,
                                            windowType: .WINDOW_TYPE_NORMAL,
                                            savedWindowType: .WINDOW_TYPE_NORMAL,
                                            percentage: iTermPercentage(width: 0, height: 0),
                                            screen: -1,
                                            profile: profile) else {
            it_fatalError("Could not create a terminal window")
        }
        self.profile = profile
        self.terminal = terminal
        iTermController.sharedInstance()?.addTerminalWindow(terminal)
        _ = addTab()
        if showWindow {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }

    // In a long AppKit suite an XCTNSPredicateExpectation can run
    // its initial probe only. Observe subsequent frames on the same
    // main queue that processes launch callbacks and publishes draws.
    @MainActor
    func waitUntil(_ name: String, _ check: @escaping @MainActor () -> Bool) -> Bool {
        let ready = XCTestExpectation(description: name)
        let probe = DispatchSource.makeTimerSource(queue: .main)
        var completed = false
        probe.setEventHandler {
            MainActor.assumeIsolated {
                if !completed && check() {
                    completed = true
                    ready.fulfill()
                }
            }
        }
        probe.schedule(deadline: .now(), repeating: .milliseconds(50))
        probe.activate()
        defer { probe.cancel() }
        return XCTWaiter().wait(for: [ready], timeout: 15) == .completed
    }

    /// Closes the window. Call from tearDown.
    func close() {
        window.close()
    }

    private func makeSession() -> PTYSession {
        guard let session = PTYSession(synthetic: false) else {
            it_fatalError("Could not create a session")
        }
        session.profile = profile
        return session
    }

    /// Adds a tab with one session and returns the session.
    @discardableResult
    func addTab() -> PTYSession {
        let session = makeSession()
        terminal.setupSession(session, with: nil)
        terminal.insert(session, at: Int32(terminal.numberOfTabs()))
        return session
    }

    /// Splits `target` and returns the new session, which goes after (right of or below) it.
    @discardableResult
    func split(_ target: PTYSession, vertically: Bool) -> PTYSession {
        let session = makeSession()
        terminal.splitVertically(vertically,
                                 before: false,
                                 adding: session,
                                 targetSession: target,
                                 performSetup: true)
        return session
    }

    /// The center of a view, in window coordinates.
    func center(of view: NSView) -> NSPoint {
        return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }
}
