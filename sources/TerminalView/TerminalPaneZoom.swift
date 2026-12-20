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
    private let activePaneSize: NSSize

    @objc(initWithPane:readingOrder:capture:)
    init?(pane: SessionView, readingOrder: [SessionView], capture: (NSMutableDictionary) -> [String: Any]?) {
        let map = NSMutableDictionary()
        let size = pane.frame.size
        guard let arrangement = capture(map),
              let root = arrangement[TAB_ARRANGEMENT_ROOT] as? [String: Any],
              root[TAB_ARRANGEMENT_VIEW_TYPE] as? String == VIEW_TYPE_SPLITTER,
              let panes = map as? [NSNumber: SessionView] else { return nil }
        var ids: [ObjectIdentifier: NSNumber] = [:]
        for (id, pane) in panes { ids[ObjectIdentifier(pane)] = id }
        guard ids[ObjectIdentifier(pane)] != nil else { return nil }
        let ordered = readingOrder.compactMap { ids[ObjectIdentifier($0)] }
        guard ordered.count == panes.count, Set(ordered).count == panes.count else { return nil }
        self.arrangement = arrangement
        viewsByID = panes
        treeOrder = panes.keys.sorted { $0.intValue < $1.intValue }
        orderedIDs = ordered
        activePaneSize = size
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
        replacement.savedSize = old.savedSize
    }

    @objc(restoreSplitTreeFromRoot:)
    func restoreSplitTree(from visibleRoot: NSSplitView) -> NSSplitView {
        let children = visibleRoot.subviews
        for pane in children { pane.removeFromSuperview() }
        if children.count == 1 { children[0].setFrameSize(activePaneSize) }
        guard let saved = arrangement[TAB_ARRANGEMENT_ROOT] as? [String: Any],
              let rebuilt = iTermSplitTreeRebuilder.buildSplitterTree(arrangement: saved, idMap: viewsByID,
                                                                       sessionMap: nil, revivedSessions: nil) as? NSSplitView else {
            it_fatalError("A captured pane layout must restore its root split view")
        }
        return rebuilt
    }
}
