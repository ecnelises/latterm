import AppKit

/// Retains the split tree's panes by arrangement ID while the tab displays one of them.
@MainActor
@objc(TerminalPaneZoom)
final class TerminalPaneZoom: NSObject {
    @objc let arrangement: [String: Any]
    private var viewsByID: [NSNumber: SessionView]
    @objc var paneMapForEncoding: NSMutableDictionary { NSMutableDictionary(dictionary: viewsByID) }
    // IDs were allocated in split-tree order. Reading-order navigation can
    // differ from this sequence and is intentionally tracked separately.
    private let treeOrder: [NSNumber]
    @objc let orderedIDs: [NSNumber]
    private let framesByID: [NSNumber: NSRect]

    @objc(initWithPane:root:capture:)
    init?(pane: SessionView, root: NSSplitView, capture: (NSMutableDictionary) -> [String: Any]?) {
        let map = NSMutableDictionary()
        guard let arrangement = capture(map),
              let savedRoot = arrangement[TAB_ARRANGEMENT_ROOT] as? [String: Any],
              savedRoot[TAB_ARRANGEMENT_VIEW_TYPE] as? String == VIEW_TYPE_SPLITTER,
              let panes = map as? [NSNumber: SessionView] else { return nil }
        let captured = Set(panes.values.map(ObjectIdentifier.init))
        guard captured.count == panes.count, captured.contains(ObjectIdentifier(pane)),
              captured == Set(TerminalSplitTree.panes(in: root).map(ObjectIdentifier.init)) else { return nil }
        let frames = panes.mapValues { root.convert($0.bounds, from: $0) }
        let ids = panes.keys.sorted { $0.intValue < $1.intValue }
        self.arrangement = arrangement
        framesByID = frames
        viewsByID = panes
        treeOrder = ids
        orderedIDs = TerminalPaneNavigation.readingOrder(ids, columnsFirst: root.isVertical) {
            frames[$0]?.origin ?? .zero
        }
    }

    // Replay and filtering replace views but retain the original layout slot.
    var savedFrames: [(SessionView, NSRect)] {
        treeOrder.compactMap { id in
            guard let pane = viewsByID[id], let frame = framesByID[id] else { return nil }
            return (pane, frame)
        }
    }

    @objc var panes: [SessionView] { treeOrder.compactMap { viewsByID[$0] } }
    @objc var panesInReadingOrder: [SessionView] { orderedIDs.compactMap { viewsByID[$0] } }

    @objc(idForPane:)
    func id(for pane: SessionView?) -> NSNumber? {
        guard let pane else { return nil }
        return viewsByID.first { $0.value === pane }?.key
    }

    @objc(replacePane:withPane:)
    func replace(_ old: SessionView, with replacement: SessionView) {
        guard let key = id(for: old) else { return }
        viewsByID[key] = replacement
    }

    /// Preflight the original split without unzooming or touching detached views.
    /// Parallel inserts share the entire parent, just as in the live tree.
    func canSplit(_ target: SessionView, vertical: Bool, minimum: NSSize, moving: SessionView?,
                  divider: CGFloat, measure: (SessionView) -> NSSize) -> Bool {
        guard let targetID = id(for: target), let frame = framesByID[targetID],
              let root = arrangement[TAB_ARRANGEMENT_ROOT] as? PTYTab.Arrangement else { return false }
        func pane(_ node: PTYTab.Arrangement) -> SessionView? {
            (node[TAB_ARRANGEMENT_ID] as? NSNumber).flatMap { viewsByID[$0] }
        }
        func parent(_ node: PTYTab.Arrangement) -> PTYTab.Arrangement? {
            guard let children = node[SUBVIEWS] as? [PTYTab.Arrangement] else { return nil }
            for child in children {
                if pane(child) === target { return node }
                if let found = parent(child) { return found }
            }
            return nil
        }
        func size(_ node: PTYTab.Arrangement) -> NSSize? {
            if let view = pane(node) { return view === moving ? nil : measure(view) }
            guard let children = node[SUBVIEWS] as? [PTYTab.Arrangement],
                  let axis = node[SPLITTER_IS_VERTICAL] as? Bool else { return nil }
            var geometry = SplitGeometry(vertical: axis, divider: divider)
            for child in children {
                if let minimum = size(child) { geometry.append(minimum) }
            }
            return geometry.size
        }
        guard let split = parent(root) else { return false }
        let available: NSSize
        var geometry = SplitGeometry(vertical: vertical, divider: divider)
        if split[SPLITTER_IS_VERTICAL] as? Bool == vertical, let existing = size(split) {
            available = iTermSplitTreeRebuilder.frameFromDict(split[TAB_ARRANGEMENT_SPLITTER_FRAME]).size
            geometry.append(existing)
        } else {
            available = frame.size
            geometry.append(measure(target))
        }
        geometry.append(minimum)
        return available.width >= geometry.size.width && available.height >= geometry.size.height
    }

    @objc(restoreSplitTreeFromRoot:)
    func restoreSplitTree(from visibleRoot: NSSplitView) -> NSSplitView {
        let children = visibleRoot.subviews
        for pane in children { pane.removeFromSuperview() }
        guard let saved = arrangement[TAB_ARRANGEMENT_ROOT] as? [String: Any],
              let rebuilt = iTermSplitTreeRebuilder.buildSplitterTree(arrangement: saved, idMap: viewsByID,
                                                                       sessionMap: nil, revivedSessions: nil) as? NSSplitView else {
            it_fatalError("A captured pane layout must restore its root split view")
        }
        return rebuilt
    }
}
