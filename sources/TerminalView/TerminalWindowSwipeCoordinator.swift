//
//  TerminalWindowSwipeCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 1) to isolate horizontal tab-swipe
//  container management, offset clamping, and session lifecycle.
//

import AppKit

@MainActor
@objc final class TerminalWindowSwipeCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?
    private var swipeContainerView: NSView?
    @objc var swipeIdentifier: String?

    @objc var isSwiping: Bool {
        swipeContainerView != nil
    }

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func shouldBeginNewSwipe() -> Bool {
        (terminal?.tabs()?.count ?? 0) > 1
    }

    @objc func parameters() -> iTermSwipeHandlerParameters {
        guard let terminal else {
            return iTermSwipeHandlerParameters(count: 0, currentIndex: NSNotFound, width: 0)
        }
        let tabs = terminal.tabs() ?? []
        let currentIndex: Int
        if let currentTab = terminal.currentTab() {
            currentIndex = tabs.firstIndex(where: { $0 === currentTab }) ?? NSNotFound
        } else {
            currentIndex = NSNotFound
        }
        let width = terminal.tabView()?.frame.width ?? 0
        return iTermSwipeHandlerParameters(count: tabs.count,
                                           currentIndex: currentIndex,
                                           width: width)
    }

    @objc static func truncatedOffset(_ x: CGFloat, count: Int, width: CGFloat) -> CGFloat {
        let maxWiggle = width * 0.25
        let upperBound = CGFloat(max(0, count - 1)) * width
        return iTermSquash(x, upperBound, maxWiggle)
    }

    @objc func truncatedOffset(_ x: CGFloat) -> CGFloat {
        let params = parameters()
        return Self.truncatedOffset(x, count: params.count, width: params.width)
    }

    @objc(beginSessionAtOffset:identifier:)
    func beginSession(atOffset offset: CGFloat, identifier: Any) -> Any {
        it_assert(swipeContainerView == nil, "Swipe session already active")
        guard let terminal else {
            return [:]
        }
        let tabs = terminal.tabs() ?? []
        swipeIdentifier = identifier as? String

        let firstSize = tabs.first?.realRootView.frame.size ?? .zero
        let frame = NSRect(x: offset,
                           y: 0,
                           width: firstSize.width * CGFloat(tabs.count),
                           height: firstSize.height)
        let container = NSView(frame: frame)
        swipeContainerView = container
        terminal.updateUseMetalInAllTabs()

        let width = parameters().width
        for (idx, tab) in tabs.enumerated() {
            guard let view = tab.realRootView else {
                continue
            }
            var clipFrame = view.frame
            clipFrame.origin.x = CGFloat(idx) * width
            clipFrame.origin.y = 0
            clipFrame.size.width = width
            let clipView = NSView(frame: clipFrame)
            clipView.addSubview(view)
            view.frame = clipView.bounds
            container.addSubview(clipView)
        }
        terminal.tabView()?.addSubview(container)
        return [:]
    }

    @objc(setOffset:forSession:)
    func setOffset(_ rawOffset: CGFloat, forSession session: Any) {
        guard let container = swipeContainerView else {
            return
        }
        var frame = container.frame
        frame.origin.x = -truncatedOffset(-rawOffset)
        container.frame = frame
    }

    @objc(endSession:atIndex:)
    func endSession(_ session: Any, atIndex index: Int) {
        swipeIdentifier = nil
        guard let terminal else {
            swipeContainerView?.removeFromSuperview()
            swipeContainerView = nil
            return
        }
        if let tabView = terminal.tabView(),
           let currentRootView = terminal.currentTab()?.realRootView {
            tabView.addSubview(currentRootView)
            currentRootView.frame = tabView.bounds
        }
        swipeContainerView?.removeFromSuperview()
        terminal.updateUseMetalInAllTabs()
        swipeContainerView = nil

        guard let tabView = terminal.tabView() else {
            return
        }
        if index == NSNotFound {
            if let item = terminal.currentTab()?.tabViewItem {
                tabView.selectTabViewItem(item)
            }
            return
        }
        let tabs = terminal.tabs() ?? []
        if index >= 0 && index < tabs.count {
            tabView.selectTabViewItem(at: index)
        } else if !tabs.isEmpty {
            tabView.selectLastTabViewItem(nil)
        }
        if let responder = terminal.currentSession()?.mainResponder {
            terminal.window?.makeFirstResponder(responder)
        }
        terminal.currentTab()?.recheckBlur()
    }

    @objc func invalidate() {
        swipeIdentifier = nil
        swipeContainerView?.removeFromSuperview()
        swipeContainerView = nil
    }
}
