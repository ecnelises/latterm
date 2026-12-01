import AppKit

@objc protocol PTYSessionMouseReportingOutput: AnyObject {
    func writeMouseReport(_ data: Data)
    func showHorizontalScrollInfo()
}

/// Tracks which presses reached the terminal and the last position sent under
/// its current mouse format. A test-only query never consumes either state.
@objc final class PTYSessionMouseReporting: NSObject {
    private weak var destination: PTYSessionMouseReportingOutput?
    private var pressed = Set<NSEvent.EventType>()
    private var lastCoord = VT100GridCoordMake(0, 0)
    private var lastPoint = NSPoint.zero

    @objc(initWithDestination:)
    init(destination: PTYSessionMouseReportingOutput) {
        self.destination = destination
    }

    @objc(reportEvent:mode:output:modifiers:button:coordinate:point:delta:allowDragBeforeMouseDown:testOnly:)
    func report(_ event: NSEvent.EventType, mode: MouseMode, output: VT100Output?, modifiers: UInt,
                button: Int32, coordinate: VT100GridCoord, point: CGPoint, delta: CGSize,
                allowDragBeforeMouseDown: Bool, testOnly: Bool) -> Bool {
        guard button != MOUSE_BUTTON_UNKNOWN.rawValue else { return false }
        let clicks = mode == .MOUSE_REPORTING_NORMAL || mode == .MOUSE_REPORTING_BUTTON_MOTION || mode == .MOUSE_REPORTING_ALL_MOTION
        let flags = UInt32(truncatingIfNeeded: modifiers)

        switch event {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard clicks else { return false }
            if !testOnly {
                pressed.insert(event)
                record(coordinate, point)
                if let data = output?.mousePress(button, withModifiers: flags, at: coordinate, point: point) {
                    destination?.writeMouseReport(data)
                }
            }
            return true

        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if testOnly { return clicks }
            guard pressed.remove(downEvent(for: event)) != nil else { return false }
            // A mode change between press and release still clears the press.
            record(VT100GridCoordMake(-1, -1), CGPoint(x: -1, y: -1))
            guard clicks else { return false }
            record(coordinate, point)
            if let data = output?.mouseRelease(button, withModifiers: flags, at: coordinate, point: point) {
                destination?.writeMouseReport(data)
            }
            return true

        case .mouseMoved:
            guard mode == .MOUSE_REPORTING_ALL_MOTION else { return false }
            if testOnly { return true }
            guard let output, recordMotion(coordinate, point, output: output) else { return false }
            if let data = output.mouseMotion(MOUSE_BUTTON_NONE.rawValue, withModifiers: flags, at: coordinate, point: point) {
                destination?.writeMouseReport(data)
            }
            return true

        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if testOnly { return clicks }
            guard pressed.contains(downEvent(for: event)) || allowDragBeforeMouseDown,
                  let output, recordMotion(coordinate, point, output: output) else { return false }
            if mode == .MOUSE_REPORTING_BUTTON_MOTION || mode == .MOUSE_REPORTING_ALL_MOTION,
               let data = output.mouseMotion(button, withModifiers: flags, at: coordinate, point: point) {
                destination?.writeMouseReport(data)
            }
            // Normal mode consumes a drag to suppress selection without sending a motion packet.
            return clicks

        case .scrollWheel:
            guard clicks else { return false }
            if testOnly { return delta.height != 0 }
            let steps = Self.scrollSteps(delta: delta, proportional: iTermAdvancedSettingsModel.proportionalScrollWheelReporting(),
                                         double: iTermAdvancedSettingsModel.doubleReportScrollWheel())
            if steps > 0 && (button == MOUSE_BUTTON_SCROLLLEFT.rawValue || button == MOUSE_BUTTON_SCROLLRIGHT.rawValue) {
                destination?.showHorizontalScrollInfo()
            }
            if let data = output?.mousePress(button, withModifiers: flags, at: coordinate, point: point) {
                var packet = Data(capacity: data.count * steps)
                for _ in 0..<steps { packet.append(data) }
                destination?.writeMouseReport(packet)
            }
            return true

        default:
            it_assert(false, "Unexpected mouse event type: \(event.rawValue)")
            return false
        }
    }

    static func scrollSteps(delta: CGSize, proportional: Bool, double: Bool) -> Int {
        let magnitude = max(abs(delta.width), abs(delta.height))
        let steps = proportional ? Int(min(32, magnitude)) : 1
        return steps == 1 && double ? 2 : steps
    }

    private func downEvent(for event: NSEvent.EventType) -> NSEvent.EventType {
        switch event {
        case .leftMouseUp, .leftMouseDragged: return .leftMouseDown
        case .rightMouseUp, .rightMouseDragged: return .rightMouseDown
        default: return .otherMouseDown
        }
    }

    private func recordMotion(_ coord: VT100GridCoord, _ point: CGPoint, output: VT100Output) -> Bool {
        guard output.shouldReportMouseMotion(at: coord, last: lastCoord, point: point, last: lastPoint) else { return false }
        record(coord, point)
        return true
    }

    private func record(_ coord: VT100GridCoord, _ point: CGPoint) {
        lastCoord = coord
        lastPoint = point
    }
}
