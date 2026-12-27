import AppKit

/// Accumulates child frames in the parent's coordinates, never using stale view
/// frames. A divider belongs between siblings, not after the final child.
struct SplitGeometry {
    let vertical: Bool
    let divider: CGFloat
    private(set) var size = NSSize.zero
    private var hasChild = false

    init(vertical: Bool, divider: CGFloat) {
        self.vertical = vertical
        self.divider = divider
    }

    @discardableResult
    mutating func append(_ child: NSSize) -> NSRect {
        let gap = hasChild ? divider : 0
        hasChild = true
        if vertical {
            let x = size.width + gap
            size = NSSize(width: x + child.width, height: max(size.height, child.height))
            return NSRect(origin: NSPoint(x: x, y: 0), size: child)
        }
        let y = size.height + gap
        size = NSSize(width: max(size.width, child.width), height: y + child.height)
        return NSRect(origin: NSPoint(x: 0, y: y), size: child)
    }
}

/// Measures the live split tree using the caller's preferred or minimum pane sizes.
@MainActor
@objc(TerminalSplitLayout)
final class TerminalSplitLayout: NSObject {
    @objc(sizeOfView:lockedPane:measurePane:)
    static func size(of root: NSView, lockedPane: SessionView?, measurePane: (SessionView) -> NSSize) -> NSSize {
        func measure(_ view: NSView) -> (size: NSSize, containsLock: Bool) {
            if let pane = view as? SessionView {
                return (measurePane(pane), pane === lockedPane)
            }
            guard let split = view as? NSSplitView else { return (.zero, false) }
            let vertical = split.isVertical
            var length: CGFloat = 0
            var breadth: CGFloat = 0
            var containsLock = false

            for (index, subview) in split.subviews.enumerated() {
                let child = measure(subview)
                if index > 0 { length += split.dividerThickness }
                length += vertical ? child.size.width : child.size.height
                let childBreadth = vertical ? child.size.height : child.size.width
                // Layout compares whole points, retaining the first fractional measurement on ties.
                if breadth == 0 {
                    breadth = childBreadth
                } else if childBreadth.rounded(.towardZero) != breadth.rounded(.towardZero) {
                    if child.containsLock || (!containsLock && childBreadth > breadth) {
                        breadth = childBreadth
                    }
                }
                containsLock = containsLock || child.containsLock
            }
            let size = vertical ? NSSize(width: length, height: breadth) : NSSize(width: breadth, height: length)
            return (size, containsLock)
        }
        return measure(root).size
    }
}

extension TerminalSplitLayout {
    struct PaneLength {
        let previous: CGFloat
        let minimum: CGFloat
        let maximum: CGFloat

        func clamped(_ proposed: CGFloat) -> CGFloat {
            return min(max(proposed, minimum), maximum).rounded()
        }
    }

    /// Proportionally resize panes along one axis, honoring locks and pinned widths when feasible.
    /// A nil result asks the caller to measure again without pinning.
    static func lengths(for panes: [PaneLength], available: CGFloat, respectPinning: Bool) -> [CGFloat]? {
        guard !panes.isEmpty else { return [] }
        let target = max(available, 0)
        let total = panes.reduce(0) { $0 + $1.previous }
        if total == 0 {
            let equal = (target / CGFloat(panes.count)).rounded()
            var result = Array(repeating: equal, count: panes.count)
            distributeRemainder(in: &result, target: target) { _, length in length >= 0 }
            return result
        }
        let scale = target / total
        var result = panes.map { $0.clamped($0.previous * scale) }
        var previousSum: CGFloat?
        while true {
            let sum = result.reduce(0, +)
            let difference = target - sum
            if abs(difference) <= 0.5 { return result }

            // A clamped pane may already occupy all the available space. Scale only by the
            // remaining space, then enforce the limits again on each proposed length.
            var fixed: CGFloat = 0
            for (index, length) in result.enumerated() {
                let bound = difference > 0 ? panes[index].maximum : panes[index].minimum
                if length == bound { fixed += length }
            }
            guard sum - fixed >= 0.5 else { break }
            let factor = (target - fixed) / (sum - fixed)
            let next = panes.indices.map { panes[$0].clamped(result[$0] * factor) }
            if next == result || next.reduce(0, +) == previousSum {
                if abs(difference) <= CGFloat(panes.count) {
                    redistribute(&result, target: target, panes: panes)
                    return result
                }
                break
            }
            previousSum = sum
            result = next
        }

        guard !respectPinning else { return nil }
        result = panes.map { ($0.previous * scale).rounded() }
        redistribute(&result, target: target, panes: panes)
        return result
    }

    private static func redistribute(_ sizes: inout [CGFloat], target: CGFloat, panes: [PaneLength]) {
        distributeRemainder(in: &sizes, target: target) { index, length in
            length >= panes[index].minimum && length <= panes[index].maximum
        }
        // A severely undersized window may be unable to respect every minimum.
        distributeRemainder(in: &sizes, target: target) { _, length in length > 0 }
    }

    private static func distributeRemainder(in sizes: inout [CGFloat], target: CGFloat,
                                            allowed: (Int, CGFloat) -> Bool) {
        var remainder = (target - sizes.reduce(0, +)).rounded(.towardZero)
        let delta: CGFloat = remainder > 0 ? 1 : -1
        while remainder != 0 {
            let previous = remainder
            for index in sizes.indices where allowed(index, sizes[index] + delta) {
                sizes[index] += delta
                remainder -= delta
                if remainder == 0 { return }
            }
            if previous == remainder { return }
        }
    }

    /// Match surplus points in one leaf with deficits in another, in reverse pane order.
    private static func alignToCells(_ sizes: inout [CGFloat], errors: [Int]) {
        var remaining = errors
        var donor = errors.count - 1
        var recipient = donor
        while donor >= 0 && recipient >= 0 {
            if remaining[donor] <= 0 {
                donor -= 1
                continue
            }
            if remaining[recipient] >= 0 {
                recipient -= 1
                continue
            }
            let transfer = min(remaining[donor], -remaining[recipient])
            sizes[donor] -= CGFloat(transfer)
            sizes[recipient] += CGFloat(transfer)
            remaining[donor] -= transfer
            remaining[recipient] += transfer
        }
    }

    /// Subtrees containing the locked pane inherit its fixed size across the split.
    /// Siblings may grow freely along their own axis.
    private static func lockedBounds(of view: NSView, ancestors: Set<ObjectIdentifier>,
                                     minimumSize: (SessionView) -> NSSize,
                                     idealSize: (SessionView) -> NSSize) -> (min: NSSize, max: NSSize) {
        guard ancestors.contains(ObjectIdentifier(view)) else {
            return (size(of: view, lockedPane: nil, measurePane: minimumSize),
                    NSSize(width: CGFloat.infinity, height: CGFloat.infinity))
        }
        if let pane = view as? SessionView {
            let ideal = idealSize(pane)
            return (ideal, ideal)
        }
        guard let split = view as? NSSplitView else { return (.zero, .zero) }
        let vertical = split.isVertical
        var minimum = NSSize.zero
        var maximum = vertical ? NSSize(width: 0, height: CGFloat.infinity) : NSSize(width: CGFloat.infinity, height: 0)
        for (index, child) in split.subviews.enumerated() {
            let bounds = lockedBounds(of: child, ancestors: ancestors, minimumSize: minimumSize, idealSize: idealSize)
            let divider = index == 0 ? 0 : split.dividerThickness
            if vertical {
                minimum.width += bounds.min.width + divider
                maximum.width += bounds.max.width + divider
                minimum.height = max(minimum.height, bounds.min.height)
                maximum.height = min(maximum.height, bounds.max.height)
            } else {
                minimum.height += bounds.min.height + divider
                maximum.height += bounds.max.height + divider
                minimum.width = max(minimum.width, bounds.min.width)
                maximum.width = min(maximum.width, bounds.max.width)
            }
        }
        return (minimum, maximum)
    }

    @objc(resizeSplitView:lockedPane:respectPinning:minimumSize:idealSize:cellRemainder:)
    static func resize(_ split: NSSplitView, lockedPane: SessionView?, respectPinning: Bool,
                       minimumSize: (SessionView) -> NSSize, idealSize: (SessionView) -> NSSize,
                       cellRemainder: (SessionView, CGFloat) -> Int) -> Bool {
        let children = split.subviews
        guard !children.isEmpty, split.frame.width > 0 else { return true }
        let vertical = split.isVertical
        let dimension = vertical ? \NSSize.width : \NSSize.height
        let extent = split.frame.size[keyPath: dimension]
        let available = max(0, extent - CGFloat(children.count - 1) * split.dividerThickness)
        var ancestors = Set<ObjectIdentifier>()
        var ancestor: NSView? = lockedPane
        while let view = ancestor {
            ancestors.insert(ObjectIdentifier(view))
            if view === split { break }
            ancestor = view.superview
        }
        let previousLengths = children.map { $0.frame.size[keyPath: dimension] }
        let hasPreviousSize = previousLengths.contains { $0 > 0 }
        let panes = children.enumerated().map { index, child -> PaneLength in
            var minimum: CGFloat = 0
            var maximum = available
            if hasPreviousSize {
                let bounds = lockedBounds(of: child, ancestors: ancestors, minimumSize: minimumSize, idealSize: idealSize)
                minimum = bounds.min[keyPath: dimension]
                if ancestors.contains(ObjectIdentifier(child)) {
                    maximum = bounds.max[keyPath: dimension]
                } else if respectPinning && vertical, let width = (child as? SessionView)?.preferredWidth {
                    maximum = CGFloat(width.doubleValue)
                }
            }
            return PaneLength(previous: previousLengths[index], minimum: minimum, maximum: maximum)
        }
        guard var sizes = lengths(for: panes, available: available, respectPinning: respectPinning) else { return false }
        if let leaves = children as? [SessionView] {
            let errors = leaves.indices.map { cellRemainder(leaves[$0], sizes[$0]) }
            alignToCells(&sizes, errors: errors)
        }
        var origin: CGFloat = 0
        for (index, child) in children.enumerated() {
            let length = sizes[index]
            if vertical {
                child.frame = NSRect(x: origin, y: 0, width: length, height: split.frame.height)
            } else {
                child.frame = NSRect(x: 0, y: origin, width: split.frame.width, height: length)
            }
            origin += length + split.dividerThickness
        }
        return true
    }
}

extension TerminalSplitLayout {
    /// Measure bottom-up, then assign frames parent-first. Resizing an NSSplitView
    /// can automatically move its children, so their final positions must be set last.
    @objc(compactRoot:measurePane:)
    static func compact(_ root: NSSplitView, measurePane: (SessionView) -> NSSize) {
        var frames = [(view: NSView, frame: NSRect)]()
        func measure(_ view: NSView) -> NSSize {
            if let pane = view as? SessionView { return measurePane(pane) }
            guard let split = view as? NSSplitView else { return view.frame.size }
            var geometry = SplitGeometry(vertical: split.isVertical, divider: split.dividerThickness)
            for child in split.subviews {
                let index = frames.count
                frames.append((child, .zero))
                let size = measure(child)
                frames[index].frame = geometry.append(size)
            }
            return geometry.size
        }
        let size = measure(root)
        root.frame = NSRect(origin: .zero, size: size)
        for (view, frame) in frames { view.frame = frame }
    }

    @objc(sessionFrameSizeForCellSize:dimensions:showTitles:bottomStatusBarHeight:showToolbar:rightExtra:hasScrollbar:scrollerStyle:)
    static func sessionFrameSize(cellSize: NSSize,
                                 dimensions: NSSize,
                                 showTitles: Bool,
                                 bottomStatusBarHeight: CGFloat,
                                 showToolbar: Bool,
                                 rightExtra: CGFloat,
                                 hasScrollbar: Bool,
                                 scrollerStyle: NSScroller.Style) -> NSSize {
        let contentWidth = ceil(dimensions.width * cellSize.width) + CGFloat(iTermPreferences.sideMargins()) * 2
        let contentHeight = dimensions.height * cellSize.height + CGFloat(iTermPreferences.topBottomMargins()) * 2
        var outerSize = PTYScrollView.frameSize(forContentSize: NSSize(width: contentWidth, height: contentHeight),
                                                horizontalScrollerClass: nil,
                                                verticalScrollerClass: hasScrollbar ? PTYScroller.self : nil,
                                                borderType: .noBorder,
                                                controlSize: .regular,
                                                scrollerStyle: scrollerStyle,
                                                rightExtra: rightExtra)
        if showTitles {
            outerSize.height += SessionView.titleHeight()
        }
        outerSize.height += bottomStatusBarHeight
        // The per-session toolbar is always at the top and steals vertical space from cells.
        if showToolbar {
            outerSize.height += SessionView.toolbarHeight()
        }
        return outerSize
    }
}
