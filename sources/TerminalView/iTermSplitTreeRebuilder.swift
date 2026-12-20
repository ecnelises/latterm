//
//  iTermSplitTreeRebuilder.swift
//  iTerm2SharedARC
//
//  Builds saved tab layouts and live layout transactions using the same
//  AppKit split views. Saved layouts supply their own pane resolver.
//

import AppKit

/// Resolves a leaf node arrangement to the SessionView that should
/// occupy that leaf in the rebuilt tree. The resolver is responsible for:
/// - Looking up an existing SessionView (from any map the caller maintains)
/// - Setting or restoring the SessionView's frame as appropriate
/// - Creating a fresh SessionView if no existing one matches
typealias iTermLeafResolver = (_ arrangement: [String: Any]) -> SessionView

/// A target layout for `iTermSplitTreeRebuilder.replaceViewHierarchy`.
/// Leaves identify a SessionView either by GUID (existing live session)
/// or by a pre-created SessionView (for sessions created by the
/// transaction coordinator before this call).
indirect enum LayoutTreeNode {
    case splitter(vertical: Bool, children: [LayoutTreeNode])
    case session(guid: String)
    case newSession(view: SessionView)
}

/// Errors thrown by the GUID-keyed replace entry. Validation in the
/// transaction coordinator should make these unreachable in practice;
/// they remain as a defensive backstop.
enum SplitTreeRebuilderError: Error {
    case maximizedTab
    case missingSession(guid: String)
    case emptyLayout
}

@objc(iTermSplitTreeRebuilder)
class iTermSplitTreeRebuilder: NSObject {

    /// Maximization uses numeric pane IDs. Older callers can also match
    /// sessions by GUID and collect the sessions whose views were reused.
    @objc(buildSplitterTreeForArrangement:idMap:sessionMap:revivedSessions:)
    static func buildSplitterTree(arrangement: [String: Any],
                                  idMap: [NSNumber: SessionView]?,
                                  sessionMap: [String: PTYSession]?,
                                  revivedSessions: NSMutableArray?) -> NSView {
        buildSplitterTree(arrangement: arrangement) { node in
            let saved = node[TAB_ARRANGEMENT_SESSION] as? PTYTab.Arrangement
            let session = PTYSession.guid(inArrangement: saved).flatMap { sessionMap?[$0] }
            let recycled = reusableView(in: node, map: idMap)
            if recycled == nil, let session { revivedSessions?.add(session) }
            return resolveLeaf(in: node, recycled: recycled, revived: session)
        }
    }

    /// Visit panes in archive order and let the caller bind their sessions.
    static func buildSplitterTree(arrangement: [String: Any],
                                  resolver: iTermLeafResolver) -> NSView {
        let viewType = arrangement[TAB_ARRANGEMENT_VIEW_TYPE] as? String
        if viewType == VIEW_TYPE_SPLITTER {
            return buildSplitter(arrangement: arrangement, resolver: resolver)
        }
        return resolver(arrangement)
    }

    /// Generic Swift entry point: builds an NSSplitView/SessionView tree
    /// directly from a `LayoutTreeNode`, skipping the arrangement-dict
    /// representation. Used by the layout-application API.
    static func buildTree(layoutTree: LayoutTreeNode,
                          frame: NSRect,
                          idMap: [String: SessionView]) throws -> NSView {
        switch layoutTree {
        case .splitter(let vertical, let children):
            guard children.count >= 2 else {
                throw SplitTreeRebuilderError.emptyLayout
            }
            let splitter = PTYSplitView(frame: frame, uniqueIdentifier: UUID().uuidString)!
            if iTermSplitTreeRebuilder.useThinSplitters {
                splitter.dividerStyle = .thin
            }
            splitter.isVertical = vertical
            for child in children {
                let childView = try buildTree(layoutTree: child, frame: .zero, idMap: idMap)
                splitter.addSubview(childView)
            }
            return splitter
        case .session(let guid):
            guard let view = idMap[guid] else {
                throw SplitTreeRebuilderError.missingSession(guid: guid)
            }
            return view
        case .newSession(let view):
            return view
        }
    }

    /// Replaces a tab's view hierarchy with a new tree built from
    /// `layoutTree`. Sessions referenced by GUID are recycled from
    /// `idMap`; sessions in `keepAlive` are not terminated even if
    /// absent from the new tree (cross-tab move case). The caller is
    /// responsible for unmaximizing the tab beforehand and for managing
    /// `lockedSession`/`activeSession` re-targeting outside this method.
    ///
    /// On entry, sessions in `keepAlive` may still be parented in this
    /// tab's old tree or already detached — both are acceptable. On
    /// return, the tab's root is the freshly built tree, sized via
    /// `arrangeSplitPanesEvenlyInSplitView:`, and any sessions of this
    /// tab not in `keepAlive` and not referenced by the new tree have
    /// been terminated.
    @discardableResult
    static func replaceViewHierarchy(in tab: PTYTab,
                                     layoutTree: LayoutTreeNode,
                                     idMap: [String: SessionView],
                                     keepAlive: Set<String>,
                                     sessionsToAdopt: [String: PTYSession] = [:]) throws -> NSSplitView {
        if tab.isMaximized {
            throw SplitTreeRebuilderError.maximizedTab
        }

        let outerFrame = tab.realRootView.bounds
        let newRoot: NSSplitView
        let builtView = try buildTree(layoutTree: layoutTree, frame: outerFrame, idMap: idMap)
        if let asSplitView = builtView as? NSSplitView {
            newRoot = asSplitView
        } else {
            // A single-leaf layout still needs a wrapping splitter so the
            // tab always has an NSSplitView root.
            let wrapper = PTYSplitView(frame: outerFrame, uniqueIdentifier: UUID().uuidString)!
            if iTermSplitTreeRebuilder.useThinSplitters {
                wrapper.dividerStyle = .thin
            }
            wrapper.isVertical = true
            wrapper.addSubview(builtView)
            newRoot = wrapper
        }

        // Note on termination: sessions that were in this tab's old
        // tree but are NOT in the new tree are NOT terminated here.
        // The resolver's orphan check guarantees they are accounted
        // for in `close_sessions` / `close_tabs`, and the transaction
        // coordinator's close phase will terminate them after the
        // attach phase finishes. Terminating here would race with the
        // explicit close (double-termination → unknownSession).
        let referencedGuids = collectReferencedGuids(layoutTree)

        // Clear lockedSession if it points to a session that's no longer
        // in this tab and not being preserved elsewhere.
        if let locked = tab.lockedSession {
            let lockedGuid = locked.guid
            if !referencedGuids.contains(lockedGuid) && !keepAlive.contains(lockedGuid) {
                tab.lockedSession = nil
            }
        }

        tab.setRoot(newRoot)

        // Adopt cross-tab-moved sessions BEFORE numberOfSessionsDidChange
        // and active-session promotion: those steps consult
        // viewToSessionMap via PTYTab.sessions, and adopted sessions
        // wouldn't be visible until we register them here.
        for (_, session) in sessionsToAdopt {
            tab.adoptSession(session)
        }

        tab.fitSubviewsToRoot()
        tab.arrangeSplitPanesEvenly(in: newRoot)
        tab.numberOfSessionsDidChange()

        // Promote a sensible active session: keep the existing active if
        // it survived, otherwise pick the first session in the new tree.
        let surviving = tab.sessions() ?? []
        if let active = tab.activeSession, surviving.contains(where: { $0 === active }) {
            // Active session survived; the pointer is unchanged so
            // setActiveSession: (below) won't run and won't restore the
            // first responder. But setRoot above reparented every
            // SessionView, which severed the window's responder chain, so
            // we must restore focus explicitly or the tab ends up with no
            // focused pane until the user clicks one.
            tab.restoreActiveSessionFirstResponder()
        } else if let first = surviving.first {
            tab.activeSession = first
        }

        // `setRoot` reparented every SessionView, which detaches whatever
        // view held first-responder status and leaves the window with a
        // nil/stale responder. When the active session survived above,
        // `setActiveSession`'s makeFirstResponder was never invoked (it's
        // gated on the active pointer changing), so nothing restored focus.
        // Do it unconditionally here, matching the tmux rebuild paths.
        tab.restoreFirstResponderAfterViewHierarchyRebuild()

        return newRoot
    }

    private static func collectReferencedGuids(_ node: LayoutTreeNode) -> Set<String> {
        var result: Set<String> = []
        collectReferencedGuids(node, into: &result)
        return result
    }

    private static func collectReferencedGuids(_ node: LayoutTreeNode, into set: inout Set<String>) {
        switch node {
        case .splitter(_, let children):
            for child in children {
                collectReferencedGuids(child, into: &set)
            }
        case .session(let guid):
            set.insert(guid)
        case .newSession:
            break
        }
    }

    private static func buildSplitter(arrangement: [String: Any],
                                      resolver: iTermLeafResolver) -> NSSplitView {
        let frame = frameFromDict(arrangement[TAB_ARRANGEMENT_SPLITTER_FRAME])
        let identifier = (arrangement[TAB_ARRANGEMENT_SPLITTER_ID] as? String) ?? UUID().uuidString
        let splitter = PTYSplitView(frame: frame, uniqueIdentifier: identifier)!
        if iTermSplitTreeRebuilder.useThinSplitters {
            splitter.dividerStyle = .thin
        }
        let isVertical = (arrangement[SPLITTER_IS_VERTICAL] as? NSNumber)?.boolValue ?? false
        splitter.isVertical = isVertical

        let subviews = arrangement[SUBVIEWS] as? [[String: Any]] ?? []
        for subArrangement in subviews {
            let subView = buildSplitterTree(arrangement: subArrangement, resolver: resolver)
            splitter.addSubview(subView)
        }
        return splitter
    }

    // Validation and tree construction must agree on which pane will move.
    // A matching saved ID takes precedence over the current tmux pane number.
    static func reusableView(in node: [String: Any],
                             map: [NSNumber: SessionView]?) -> (view: SessionView, restoreSize: Bool)? {
        guard let map else { return nil }
        if let id = node[TAB_ARRANGEMENT_ID] as? NSNumber, let pane = map[id] { return (pane, true) }
        if let id = node[TAB_ARRANGEMENT_TMUX_WINDOW_PANE] as? NSNumber, let pane = map[id] { return (pane, false) }
        return nil
    }

    static func resolveLeaf(in node: [String: Any], recycled: (view: SessionView, restoreSize: Bool)?,
                            revived: PTYSession?) -> SessionView {
        let frame = frameFromDict(node[TAB_ARRANGEMENT_SESSIONVIEW_FRAME])
        guard let view = recycled?.view ?? revived?.view else { return SessionView(frame: frame) }
        if recycled?.restoreSize == true {
            view.restoreFrameSize()
        } else {
            view.frame = frame
        }
        return view
    }

    private static let useThinSplitters = true

    static func frameFromDict(_ value: Any?) -> NSRect {
        guard let dict = value as? [String: Any] else {
            return .zero
        }
        let x = (dict[TAB_X] as? NSNumber)?.doubleValue ?? 0
        let y = (dict[TAB_Y] as? NSNumber)?.doubleValue ?? 0
        let w = (dict[TAB_WIDTH] as? NSNumber)?.doubleValue ?? 0
        let h = (dict[TAB_HEIGHT] as? NSNumber)?.doubleValue ?? 0
        return NSRect(x: x, y: y, width: w, height: h)
    }
}
