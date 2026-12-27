import AppKit

/// A single navigation operation uses one root-relative frame per pane. Never
/// convert AppKit coordinates while comparing candidates or sorting sessions.
@MainActor
@objc final class TerminalPaneNavigation: NSObject {
    struct Pane {
        let session: PTYSession
        let frame: NSRect
        @MainActor var activity: Int { session.activityCounter?.intValue ?? -1 }
    }

    private let panes: [Pane]
    private let columnsFirst: Bool

    init(panes: [Pane], columnsFirst: Bool) {
        self.panes = panes
        self.columnsFirst = columnsFirst
    }

    @objc(initWithRoot:zoom:map:)
    convenience init(root: NSSplitView, zoom: TerminalPaneZoom?, map: NSMapTable<SessionView, PTYSession>) {
        let frames = zoom?.savedFrames ?? TerminalSplitTree.panes(in: root).map { ($0, root.convert($0.bounds, from: $0)) }
        let panes = frames.compactMap { view, frame -> Pane? in
            guard let session = map.object(forKey: view) else { return nil }
            return Pane(session: session, frame: frame)
        }
        self.init(panes: panes, columnsFirst: root.isVertical)
    }

    @objc var readingOrder: [PTYSession] {
        Self.readingOrder(panes, columnsFirst: columnsFirst) { $0.frame.origin }.map(\.session)
    }

    /// Group fractional offsets relative to the start of each row or column.
    /// A pairwise tolerance in a sort comparator can produce a cycle.
    static func readingOrder<T>(_ values: [T], columnsFirst: Bool, origin: (T) -> NSPoint) -> [T] {
        let positions = values.map { value in
            let point = origin(value)
            return (value: value, primary: columnsFirst ? point.x : point.y,
                    secondary: columnsFirst ? point.y : point.x)
        }.sorted { $0.primary < $1.primary }
        var result = [T]()
        var start = 0
        while start < positions.count {
            var end = start + 1
            while end < positions.count && positions[end].primary - positions[start].primary < 1 {
                end += 1
            }
            let band = positions[start..<end].sorted { $0.secondary < $1.secondary }
            result.append(contentsOf: band.map(\.value))
            start = end
        }
        return result
    }

    @objc(activityOrder:)
    static func activityOrder(_ sessions: [PTYSession]) -> [PTYSession] {
        sessions.sorted { ($0.activityCounter?.intValue ?? -1) < ($1.activityCounter?.intValue ?? -1) }
    }

    /// Rotate or reflect the requested direction so every search looks right.
    private struct Projection {
        let pane: Pane
        let near, far, top, bottom: CGFloat

        init(_ pane: Pane, toward edge: NSRectEdge) {
            self.pane = pane
            let rect = pane.frame
            let horizontal = edge == .minX || edge == .maxX
            let forward = edge == .maxX || edge == .maxY
            let low = horizontal ? rect.minX : rect.minY
            let high = horizontal ? rect.maxX : rect.maxY
            near = forward ? low : -high
            far = forward ? high : -low
            top = horizontal ? rect.minY : rect.minX
            bottom = horizontal ? rect.maxY : rect.maxX
        }
    }

    @objc(sessionsAtEdge:)
    func sessions(at edge: NSRectEdge) -> [PTYSession] {
        var limit = -CGFloat.infinity
        var result = [PTYSession]()
        for pane in panes {
            let coordinate = Projection(pane, toward: edge).far.rounded()
            if coordinate > limit {
                limit = coordinate
                result.removeAll(keepingCapacity: true)
            }
            if coordinate == limit { result.append(pane.session) }
        }
        return result
    }

    @objc(neighborOf:toward:wrap:)
    func neighbor(of session: PTYSession, toward edge: NSRectEdge, wrap: Bool) -> PTYSession? {
        guard let source = panes.first(where: { $0.session === session }) else { return nil }
        let origin = Projection(source, toward: edge)
        var candidates = [Projection]()
        var opposite: Projection?
        for pane in panes where pane.session !== session {
            let other = Projection(pane, toward: edge)
            // Preserve the one-point margin against rounding at shared corners.
            guard other.bottom >= origin.top + 1, other.top + 1 < origin.bottom else { continue }
            if other.near >= origin.far {
                candidates.append(other)
            } else if wrap && other.far <= origin.near {
                if let best = opposite, best.near < other.near ||
                    (best.near == other.near && best.pane.activity >= pane.activity) { continue }
                opposite = other
            }
        }
        // Different rows can have different divider positions. Only a pane
        // overlapping this candidate's row can block it.
        var best: Pane?
        for target in candidates {
            if let best, best.activity >= target.pane.activity { continue }
            let blocked = candidates.contains {
                $0.far < target.near && $0.bottom >= target.top && $0.top < target.bottom
            }
            if !blocked { best = target.pane }
        }
        return best?.session ?? opposite?.pane.session
    }

    @objc(replacementForPane:)
    static func replacement(for pane: SessionView?) -> SessionView? {
        guard let pane, let split = pane.superview as? NSSplitView else { return nil }
        let siblings = split.subviews
        guard siblings.count > 1, let index = siblings.firstIndex(of: pane) else { return nil }
        var view = siblings[index == 0 ? 1 : index - 1]
        while let nested = view as? NSSplitView {
            guard let first = nested.subviews.first else { return nil }
            view = first
        }
        return view as? SessionView
    }
}
