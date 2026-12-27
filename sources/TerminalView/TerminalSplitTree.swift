import AppKit

/// The root remains attached to its tab. Interior splits alternate direction and have two or more children.
@MainActor
@objc(TerminalSplitTree)
final class TerminalSplitTree: NSObject {
    /// Ignore non-pane AppKit subviews and use the same depth-first order for all consumers.
    private static func visit(_ root: NSSplitView, split: (NSSplitView) -> Void, pane: (SessionView) -> Void) {
        split(root)
        for view in root.subviews {
            if let child = view as? NSSplitView { visit(child, split: split, pane: pane) }
            else if let child = view as? SessionView { pane(child) }
        }
    }

    @objc(splittersInRoot:)
    static func splitters(in root: NSSplitView) -> [NSSplitView] {
        var result = [NSSplitView]()
        visit(root, split: { result.append($0) }, pane: { _ in })
        return result
    }

    @objc(panesInRoot:)
    static func panes(in root: NSSplitView) -> [SessionView] {
        var result = [SessionView]()
        visit(root, split: { _ in }, pane: { result.append($0) })
        return result
    }

    @objc(sessionsInRoot:zoom:map:)
    static func sessions(in root: NSSplitView?, zoom: TerminalPaneZoom?,
                         map: NSMapTable<SessionView, PTYSession>) -> [PTYSession] {
        if let zoom { return zoom.panes.compactMap { map.object(forKey: $0) } }
        guard let root else { return [] }
        var result = [PTYSession]()
        visit(root, split: { _ in }) { pane in
            if let session = map.object(forKey: pane) { result.append(session) }
        }
        return result
    }

    @objc(validationErrorInRoot:)
    static func validationError(in root: NSSplitView) -> String? {
        func validate(_ split: NSSplitView) -> String? {
            let children = split.subviews
            if split !== root && children.count < 2 {
                return "A non-root split must have at least two children."
            }
            for child in children {
                guard let nested = child as? NSSplitView else { continue }
                if split === root && children.count == 1 {
                    return "A single root child must be a pane."
                }
                if nested.isVertical == split.isVertical {
                    return "Nested split views must have alternating orientations."
                }
                if let error = validate(nested) { return error }
            }
            return nil
        }
        return validate(root)
    }

    @objc(removeView:inRoot:)
    static func remove(_ pane: NSView, in root: NSSplitView) {
        // A replay's live session may already be detached.
        guard pane.isDescendant(of: root), var split = pane.superview as? NSSplitView else { return }
        pane.removeFromSuperview()
        while split !== root && split.subviews.isEmpty {
            guard let parent = split.superview as? NSSplitView else { return }
            split.removeFromSuperview()
            split = parent
        }
        guard split.subviews.count == 1, let child = split.subviews.first else { return }
        if split === root {
            guard let nested = child as? NSSplitView else { return }
            nested.removeFromSuperview()
            root.isVertical = nested.isVertical
            for pane in nested.subviews {
                pane.removeFromSuperview()
                root.addSubview(pane)
            }
        } else if let parent = split.superview as? NSSplitView {
            if let nested = child as? NSSplitView, let index = parent.subviews.firstIndex(of: split) {
                var siblings = parent.subviews
                siblings.replaceSubrange(index...index, with: nested.subviews)
                parent.subviews = siblings
            } else {
                parent.replaceSubview(split, with: child)
            }
        }
    }

    @objc(arrangeEvenly:didArrange:)
    static func arrangeEvenly(_ split: NSSplitView, didArrange: (NSSplitView) -> Void) {
        let children = split.subviews
        guard !children.isEmpty else { return }
        let vertical = split.isVertical
        let length = vertical ? split.bounds.width : split.bounds.height
        let divider = split.dividerThickness
        let available = max(0, length - CGFloat(children.count - 1) * divider)
        // Round cumulative positions so the last pane reaches the far edge, including on odd sizes.
        let share = available / CGFloat(children.count)
        var previous: CGFloat = 0
        for (index, child) in children.enumerated() {
            let end = index + 1 == children.count ? available : min(available, (CGFloat(index + 1) * share).rounded())
            let start = previous + CGFloat(index) * divider
            var frame = child.frame
            if vertical {
                frame.origin.x = start
                frame.size.width = end - previous
            } else {
                frame.origin.y = start
                frame.size.height = end - previous
            }
            child.frame = frame
            if let nested = child as? NSSplitView { arrangeEvenly(nested, didArrange: didArrange) }
            previous = end
        }
        didArrange(split)
    }

    @objc(moveDividerOfPane:horizontally:by:apply:step:)
    static func moveDivider(of pane: NSView?, horizontally: Bool, by direction: Int, apply: Bool,
                            step: (NSSplitView, Int) -> CGFloat) -> Bool {
        guard let pane, let enclosing = pane.superview as? PTYSplitView else { return false }
        let child = horizontally == enclosing.isVertical ? pane : enclosing
        guard let split = child.superview as? PTYSplitView, split.isVertical == horizontally,
              let delegate = split.delegate, split.subviews.count >= 2,
              let childIndex = split.subviews.firstIndex(of: child) else { return false }
        let divider = min(childIndex, split.subviews.count - 2)
        let distance = CGFloat(direction) * step(split, divider)
        guard distance.isFinite, distance != 0 else { return false }
        let frame = split.subviews[divider].frame
        let proposed = (horizontally ? frame.maxX : frame.maxY) + distance
        if direction > 0 {
            let bound = delegate.splitView?(split, constrainMaxCoordinate: proposed - split.dividerThickness,
                                            ofSubviewAt: divider)
            if let bound, bound < proposed { return false }
        } else {
            let bound = delegate.splitView?(split, constrainMinCoordinate: proposed, ofSubviewAt: divider)
            if let bound, bound > proposed { return false }
        }
        if apply {
            let movement = horizontally ? NSSize(width: distance, height: 0) : NSSize(width: 0, height: distance)
            delegate.splitView(split, draggingWillBeginOfSplit: Int32(divider))
            split.setPosition(proposed, ofDividerAt: divider)
            delegate.splitView(split, draggingDidEndOfSplit: Int32(divider), pixels: movement)
            split.adjustSubviews()
            split.needsDisplay = true
        }
        return true
    }
}

/// A divider is only valid while both neighboring subtrees are present.
/// Resolve it again for each drag event since the split can change mid-drag.
@MainActor
@objc final class TerminalSplitDivider: NSObject {
    private let before: NSView
    private let after: NSView
    private let vertical: Bool
    private let thickness: CGFloat

    @objc(initWithSplit:index:)
    init?(split: NSSplitView, index: Int) {
        let children = split.subviews
        guard index >= 0, index < children.count - 1 else { return nil }
        before = children[index]
        after = children[index + 1]
        vertical = split.isVertical
        thickness = split.dividerThickness
        super.init()
    }

    private func panes(in view: NSView) -> [SessionView] {
        if let pane = view as? SessionView { return [pane] }
        guard let split = view as? NSSplitView else { return [] }
        return TerminalSplitTree.panes(in: split)
    }

    // A missing leading pane must never redirect a resize to the trailing subtree.
    @objc var leadingPane: SessionView? { panes(in: before).first }

    var adjacentPanes: [SessionView] { panes(in: before) + panes(in: after) }

    @objc(sessionsInTab:)
    func sessions(in tab: PTYTab) -> [PTYSession] {
        adjacentPanes.compactMap { tab.session(for: $0) }
    }

    @objc(stepInTab:)
    func step(in tab: PTYTab) -> CGFloat {
        sessions(in: tab).reduce(0) { result, session in
            guard let text = session.textview else { return result }
            return max(result, vertical ? text.charWidth : text.lineHeight)
        }
    }

    @objc(boundForMinimum:measure:)
    func bound(minimum: Bool, measure: (NSView) -> NSSize) -> CGFloat {
        let side = minimum ? before : after
        let size = measure(side)
        let length = vertical ? size.width : size.height
        if minimum {
            return (vertical ? side.frame.minX : side.frame.minY) + length
        }
        return (vertical ? side.frame.maxX : side.frame.maxY) - length - thickness
    }

    @objc(snappedPosition:step:)
    func snappedPosition(_ proposed: CGFloat, step: CGFloat) -> CGFloat {
        guard step > 0, step.isFinite else { return proposed }
        let position = vertical ? before.frame.maxX : before.frame.maxY
        return position + ((proposed - position) / step).rounded(.towardZero) * step
    }

    @objc(cellDeltaForMovement:cellSize:)
    func cellDelta(movement: NSSize, cellSize: NSSize) -> Int32 {
        let points = vertical ? movement.width : movement.height
        let cell = vertical ? cellSize.width : cellSize.height
        guard cell > 0 else { return 0 }
        return Int32(exactly: (points / cell).rounded(.towardZero)) ?? 0
    }
}
