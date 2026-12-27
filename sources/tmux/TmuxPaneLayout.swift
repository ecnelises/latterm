import AppKit

/// A measured tmux window. The parser's dictionaries hold grid coordinates and
/// restoration data only. Each measurement starts from the original grid.
@objc final class TmuxPaneLayout: NSObject {
    typealias Measure = (Int32, NSSize) -> NSSize

    private struct Node {
        enum Content {
            case pane(Int32, VT100GridSize, NSDictionary)
            case split(vertical: Bool, divider: CGFloat, children: [Node])
        }
        let content: Content
        let size: NSSize

        static func split(vertical: Bool, divider: CGFloat, children: [Node]) -> Node {
            var geometry = SplitGeometry(vertical: vertical, divider: divider)
            for child in children { geometry.append(child.size) }
            return Node(content: .split(vertical: vertical, divider: divider, children: children), size: geometry.size)
        }

        static func decode(_ raw: NSDictionary, divider: CGFloat, seen: inout Set<Int32>, measure: Measure) -> Node? {
            guard let type = raw[kLayoutDictNodeType] as? NSNumber else { return nil }
            switch LayoutNodeType(rawValue: type.intValue) {
            case .leafLayoutNode:
                // The parser supplies decimal strings, while zoom and border corrections use numbers.
                func integer(_ key: String) -> Int32? {
                    if let text = raw[key] as? String { return Int32(text) }
                    return (raw[key] as? NSNumber)?.int32Value
                }
                guard let width = integer(kLayoutDictWidthKey), width > 0,
                      let height = integer(kLayoutDictHeightKey), height > 0,
                      let pane = integer(kLayoutDictWindowPaneKey), pane >= 0,
                      seen.insert(pane).inserted else { return nil }
                let grid = VT100GridSize(width: width, height: height)
                let size = measure(pane, NSSize(width: Int(width), height: Int(height)))
                return Node(content: .pane(pane, grid, raw), size: size)
            case .vSplitLayoutNode, .hSplitLayoutNode:
                guard let entries = raw[kLayoutDictChildrenKey] as? [NSDictionary], !entries.isEmpty else { return nil }
                var children = [Node]()
                children.reserveCapacity(entries.count)
                for entry in entries {
                    guard let child = decode(entry, divider: divider, seen: &seen, measure: measure) else { return nil }
                    children.append(child)
                }
                return split(vertical: type.intValue == LayoutNodeType.vSplitLayoutNode.rawValue,
                             divider: divider, children: children)
            default:
                return nil
            }
        }

        /// Distribute unused space in pane order along the split. Siblings share
        /// the perpendicular allowance. No leaf can absorb more than one cell.
        func growing(by extra: NSSize, cell: NSSize) -> Node {
            guard extra.width > 0 || extra.height > 0 else { return self }
            switch content {
            case .pane:
                let grown = NSSize(width: size.width + min(cell.width, max(0, extra.width)),
                                   height: size.height + min(cell.height, max(0, extra.height)))
                return Node(content: content, size: grown)
            case let .split(vertical, divider, children):
                var remaining = extra
                return .split(vertical: vertical, divider: divider, children: children.map { child in
                    let grown = child.growing(by: remaining, cell: cell)
                    if vertical {
                        remaining.width -= grown.size.width - child.size.width
                    } else {
                        remaining.height -= grown.size.height - child.size.height
                    }
                    return grown
                })
            }
        }

        /// Child origins are local to the parent, including for nested splits.
        func visitChildren(_ visit: (Int, Node, NSRect) -> Bool) -> Bool {
            guard case let .split(vertical, divider, children) = content else { return false }
            var geometry = SplitGeometry(vertical: vertical, divider: divider)
            for (index, child) in children.enumerated() {
                guard visit(index, child, geometry.append(child.size)) else { return false }
            }
            return true
        }
    }

    private let root: Node
    @objc var size: NSSize { root.size }
    @objc let cellSize: NSSize

    @objc(initWithTree:cellSize:dividerThickness:filling:measure:)
    init?(tree: NSMutableDictionary, cellSize: NSSize, dividerThickness: CGFloat,
          filling target: NSSize, measure: Measure) {
        var seen = Set<Int32>()
        guard var node = Node.decode(tree, divider: dividerThickness, seen: &seen, measure: measure) else { return nil }
        if case .pane = node.content {
            node = .split(vertical: true, divider: dividerThickness, children: [node])
        }
        self.cellSize = cellSize
        root = node.growing(by: NSSize(width: target.width - node.size.width,
                                       height: target.height - node.size.height), cell: cellSize)
        super.init()
    }

    /// Only new or rearranged tabs need restoration dictionaries.
    @objc(arrangementWithActivePane:session:)
    func arrangement(activePane: Int32, session: (NSDictionary) -> NSDictionary) -> PTYTab.Arrangement {
        func encode(_ node: Node, frame: NSRect) -> PTYTab.Arrangement {
            switch node.content {
            case let .pane(id, _, raw):
                var result: PTYTab.Arrangement = [
                    TAB_ARRANGEMENT_VIEW_TYPE: VIEW_TYPE_SESSIONVIEW,
                    TAB_ARRANGEMENT_SESSIONVIEW_FRAME: PTYTab.arrangementFrame(frame),
                    TAB_ARRANGEMENT_SESSION: session(raw),
                    TAB_ARRANGEMENT_TMUX_WINDOW_PANE: id
                ]
                if id == activePane { result[TAB_ARRANGEMENT_IS_ACTIVE] = true }
                return result
            case let .split(vertical, _, _):
                var subviews = [PTYTab.Arrangement]()
                _ = node.visitChildren { _, child, childFrame in
                    subviews.append(encode(child, frame: childFrame))
                    return true
                }
                return [TAB_ARRANGEMENT_VIEW_TYPE: VIEW_TYPE_SPLITTER,
                        TAB_ARRANGEMENT_SPLITTER_FRAME: PTYTab.arrangementFrame(frame),
                        SPLITTER_IS_VERTICAL: vertical, SUBVIEWS: subviews]
            }
        }
        return [TAB_ARRANGEMENT_ROOT: encode(root, frame: NSRect(origin: .zero, size: size))]
    }

    /// Validate the entire hierarchy before resizing any live terminal. A
    /// mismatched last pane must leave the old tree intact for restoration.
    @MainActor
    @objc(resizePlanForRoot:tab:)
    func resizePlan(for view: NSView, tab: PTYTab) -> TmuxPaneResizePlan? {
        let plan = TmuxPaneResizePlan()
        func bind(_ node: Node, to view: NSView, frame: NSRect) -> Bool {
            switch node.content {
            case let .pane(id, grid, _):
                guard let pane = view as? SessionView, let session = tab.session(for: pane),
                      PTYTab.tmuxLayoutPane(for: session) == id else { return false }
                plan.steps.append(.pane(pane, session, grid, frame))
                return true
            case let .split(vertical, _, children):
                guard let split = view as? NSSplitView, split.isVertical == vertical else { return false }
                let subviews = split.subviews
                guard subviews.count == children.count else { return false }
                plan.steps.append(.split(split, frame))
                return node.visitChildren { index, child, childFrame in
                    bind(child, to: subviews[index], frame: childFrame)
                }
            }
        }
        return bind(root, to: view, frame: NSRect(origin: .zero, size: size)) ? plan : nil
    }
}

@MainActor
@objc final class TmuxPaneResizePlan: NSObject {
    fileprivate enum Step {
        case split(NSSplitView, NSRect)
        case pane(SessionView, PTYSession, VT100GridSize, NSRect)
    }
    fileprivate var steps = [Step]()

    @objc func apply() {
        for step in steps {
            switch step {
            case let .split(split, frame):
                split.needsDisplay = true
                split.frame = frame
            case let .pane(view, session, grid, frame):
                view.needsDisplay = true
                session.setSize(grid)
                view.frame = frame
                view.updateTitleFrame()
            }
        }
    }
}
