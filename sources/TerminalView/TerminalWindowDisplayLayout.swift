import AppKit

struct TerminalDisplayMetrics: Equatable {
    var number: Int32 = 0
    var size: NSSize = .zero
    var scale: CGFloat = 0
    var safeAreaTop: CGFloat = 0
}

enum TerminalFullscreenLayout {
    case windowed, native, traditional

    var needsDisplayRefresh: Bool { self == .native || self == .traditional }
}

@MainActor
protocol TerminalWindowDisplayHost: AnyObject {
    var currentDisplayMetrics: TerminalDisplayMetrics { get }
    var fullscreenLayout: TerminalFullscreenLayout { get }
    var changingFullscreenLayout: Bool { get }
    var hasLoanedTabBar: Bool { get }
    func refreshDisplayLayout(_ mode: TerminalFullscreenLayout)
}

@MainActor
@objc(TerminalWindowDisplayLayout)
final class TerminalWindowDisplayLayout: NSObject {
    private weak var host: TerminalWindowDisplayHost?
    private var previous = TerminalDisplayMetrics()
    private var refreshPending = false

    init(host: TerminalWindowDisplayHost) {
        self.host = host
    }

    @objc(initWithTerminal:)
    convenience init(terminal: PseudoTerminal) {
        self.init(host: terminal)
    }

    @objc func recordCurrentDisplay() {
        guard let host else { return }
        previous = host.currentDisplayMetrics
    }

    @objc func displayParametersChanged() {
        guard let host else { return }
        let mode = host.fullscreenLayout
        guard mode.needsDisplayRefresh else { return }
        let current = host.currentDisplayMetrics
        guard current != previous || (mode == .native && host.hasLoanedTabBar) else { return }
        previous = current
        scheduleRefresh()
    }

    /// AppKit also posts this when an unchanged display intersects a moving window.
    /// Only an actual size or scale change requires resetting every tab’s Metal renderer.
    @objc func windowChangedDisplay() -> Bool {
        guard let host else { return false }
        let current = host.currentDisplayMetrics
        let geometryChanged = current.size != previous.size || current.scale != previous.scale
        let displayChanged = geometryChanged || current.safeAreaTop != previous.safeAreaTop ||
            (previous.number != 0 && current.number != previous.number)
        if geometryChanged {
            RLog("Display size changed \(previous.size) → \(current.size), scale \(previous.scale) → \(current.scale)")
        }
        previous = current
        if displayChanged { scheduleRefresh() }
        return geometryChanged
    }

    private func scheduleRefresh() {
        guard !refreshPending, let host, !host.changingFullscreenLayout,
              host.fullscreenLayout.needsDisplayRefresh else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            refreshPending = false
            guard let host = self.host, !host.changingFullscreenLayout else { return }
            let mode = host.fullscreenLayout
            if mode.needsDisplayRefresh { host.refreshDisplayLayout(mode) }
        }
    }
}

extension PseudoTerminal: TerminalWindowDisplayHost {
    var currentDisplayMetrics: TerminalDisplayMetrics {
        let screen = window?.screen
        return TerminalDisplayMetrics(number: ptyWindow()?.screenNumber ?? 0, size: screen?.frame.size ?? .zero,
                                      scale: screen?.backingScaleFactor ?? 0, safeAreaTop: screen?.safeAreaInsets.top ?? 0)
    }

    var fullscreenLayout: TerminalFullscreenLayout {
        if lionFullScreen() { return .native }
        return fullScreen() ? .traditional : .windowed
    }

    func refreshDisplayLayout(_ mode: TerminalFullscreenLayout) {
        refreshContentLayout(inNativeFullscreen: mode == .native)
    }
}
