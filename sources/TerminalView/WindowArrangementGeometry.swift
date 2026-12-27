import AppKit

/// The window geometry shared by saved arrangements, system restoration, and their previews.
@objcMembers
final class WindowArrangementGeometry: NSObject {
    let windowType: iTermWindowType
    let savedWindowType: iTermWindowType
    let percentage: iTermPercentage
    let screenIndex: Int32
    let frame: NSRect
    let oldFrame: NSRect

    @objc(initWithArrangement:)
    init(arrangement: NSDictionary) {
        func number(_ key: String) -> Double {
            let value = Self.double(arrangement[key]) ?? 0
            return value.isFinite ? value : 0
        }
        let type = Self.windowType(in: arrangement)
        let inFullscreen = type == .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN || type == .WINDOW_TYPE_LION_FULL_SCREEN
        let savedType = Self.type(arrangement[TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE]) ?? .WINDOW_TYPE_NORMAL
        if !inFullscreen && Self.flag(arrangement[TERMINAL_ARRANGEMENT_EDGE_SPANNING_OFF]) {
            windowType = Self.cellSizedEdge(for: type)
        } else {
            windowType = type
        }
        savedWindowType = inFullscreen ? savedType : windowType
        percentage = Self.percentage(arrangement[TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE],
                                     type: inFullscreen ? savedType : type)
        screenIndex = Self.int32(arrangement[TERMINAL_ARRANGEMENT_SCREEN_INDEX]) ?? 0
        frame = NSRect(x: number(TERMINAL_ARRANGEMENT_X_ORIGIN), y: number(TERMINAL_ARRANGEMENT_Y_ORIGIN),
                       width: number(TERMINAL_ARRANGEMENT_WIDTH), height: number(TERMINAL_ARRANGEMENT_HEIGHT))
        oldFrame = NSRect(x: number(TERMINAL_ARRANGEMENT_OLD_X_ORIGIN), y: number(TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN),
                          width: number(TERMINAL_ARRANGEMENT_OLD_WIDTH), height: number(TERMINAL_ARRANGEMENT_OLD_HEIGHT))
        super.init()
    }

    private static func flag(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        return (value as? NSString)?.boolValue ?? false
    }

    private static func int32(_ value: Any?) -> Int32? {
        if let number = value as? NSNumber { return number.int32Value }
        return (value as? NSString)?.intValue
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        return (value as? NSString)?.doubleValue
    }

    private static func type(_ value: Any?) -> iTermWindowType? {
        // NS_ENUM accepts arbitrary raw values. A retired type (3) or a
        // future type must not reach iTermThemedWindowType's assertion.
        guard let raw = int32(value),
              (iTermWindowType.WINDOW_TYPE_NORMAL.rawValue...iTermWindowType.WINDOW_TYPE_CENTERED.rawValue).contains(raw),
              raw != 3 else { return nil }
        return iTermWindowType(rawValue: raw)
    }

    @objc(windowTypeInArrangement:)
    static func windowType(in arrangement: NSDictionary) -> iTermWindowType {
        if let value = arrangement[TERMINAL_ARRANGEMENT_WINDOW_TYPE] {
            return type(value).map(iTermThemedWindowType) ?? iTermWindowDefaultType()
        }
        if flag(arrangement[TERMINAL_ARRANGEMENT_FULLSCREEN]) { return .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN }
        if flag(arrangement[TERMINAL_ARRANGEMENT_LION_FULLSCREEN]) { return .WINDOW_TYPE_LION_FULL_SCREEN }
        return iTermWindowDefaultType()
    }

    private static func cellSizedEdge(for type: iTermWindowType) -> iTermWindowType {
        switch type {
        case .WINDOW_TYPE_TOP_PERCENTAGE: return .WINDOW_TYPE_TOP_CELLS
        case .WINDOW_TYPE_BOTTOM_PERCENTAGE: return .WINDOW_TYPE_BOTTOM_CELLS
        case .WINDOW_TYPE_LEFT_PERCENTAGE: return .WINDOW_TYPE_LEFT_CELLS
        case .WINDOW_TYPE_RIGHT_PERCENTAGE: return .WINDOW_TYPE_RIGHT_CELLS
        default: return type
        }
    }

    private static func percentage(_ value: Any?, type: iTermWindowType) -> iTermPercentage {
        var size = iTermPercentage(width: -1, height: -1)
        if let pair = value as? NSArray, pair.count >= 2 {
            size.width = double(pair[0]) ?? -1
            size.height = double(pair[1]) ?? -1
        } else if let scalar = value as? NSNumber {
            // Old arrangements encoded just the dimension parallel to the anchored edge.
            switch type {
            case .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE: size.width = scalar.doubleValue
            case .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE: size.height = scalar.doubleValue
            default: break
            }
        }
        return sanitized(size)
    }

    static func sanitized(_ size: iTermPercentage) -> iTermPercentage {
        func dimension(_ value: Double) -> Double {
            guard value.isFinite else { return -1 }
            return value == 0 || value > 100 ? 100 : value
        }
        return iTermPercentage(width: dimension(size.width), height: dimension(size.height))
    }

    /// Some 3.6 arrangements saved a zero-sized window. Keep its origin when repairing the size.
    @objc(frameWithFallbackSize:)
    func frame(fallback: NSSize) -> NSRect {
        NSRect(origin: frame.origin, size: frame.size.width > 0 && frame.size.height > 0 ? frame.size : fallback)
    }

    @MainActor
    @objc(sanitizedWindowFrame:)
    static func sanitizedWindowFrame(_ frame: NSRect) -> NSRect {
        guard iTermAdvancedSettingsModel.restoreWindowsWithinScreens() else { return frame }
        return constrained(frame, to: NSScreen.screens.map(\.frame))
    }

    /// Preserve the user's saved size. If a display is gone, move the window
    /// back inside the remaining desktop as far as that size permits.
    static func constrained(_ frame: NSRect, to screens: [NSRect]) -> NSRect {
        guard let first = screens.first else { return frame }
        let bounds = screens.dropFirst().reduce(first) { $0.union($1) }
        let x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
        let y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        return NSRect(origin: NSPoint(x: x, y: y), size: frame.size)
    }

    /// Map the saved AppKit frame into the flipped coordinates of one monitor in the preview.
    @objc(previewFrameForScreen:inRect:)
    func previewFrame(screen: NSRect, in preview: NSRect) -> NSRect {
        guard screen.width > 0, screen.height > 0 else { return .zero }
        let scaleX = preview.width / screen.width
        let scaleY = preview.height / screen.height
        let recorded = NSSize(width: frame.size.width * scaleX, height: frame.size.height * scaleY)
        let width = percentage.width >= 0 ? preview.width * percentage.width / 100 : recorded.width
        let height = percentage.height >= 0 ? preview.height * percentage.height / 100 : recorded.height
        switch windowType {
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_COMPACT_MAXIMIZED, .WINDOW_TYPE_MAXIMIZED:
            return preview
        case .WINDOW_TYPE_TOP_PERCENTAGE:
            return NSRect(x: preview.midX - width / 2, y: preview.minY, width: width, height: height)
        case .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            return NSRect(x: preview.midX - width / 2, y: preview.maxY - height, width: width, height: height)
        case .WINDOW_TYPE_LEFT_PERCENTAGE:
            return NSRect(x: preview.minX, y: preview.midY - height / 2, width: width, height: height)
        case .WINDOW_TYPE_RIGHT_PERCENTAGE:
            return NSRect(x: preview.maxX - width, y: preview.midY - height / 2, width: width, height: height)
        case .WINDOW_TYPE_CENTERED:
            return NSRect(x: preview.midX - recorded.width / 2, y: preview.midY - recorded.height / 2,
                          width: recorded.width, height: recorded.height)
        case .WINDOW_TYPE_BOTTOM_CELLS:
            return NSRect(x: preview.minX, y: preview.maxY - recorded.height, width: recorded.width, height: recorded.height)
        case .WINDOW_TYPE_RIGHT_CELLS:
            return NSRect(x: preview.maxX - recorded.width, y: preview.minY, width: recorded.width, height: recorded.height)
        case .WINDOW_TYPE_TOP_CELLS, .WINDOW_TYPE_LEFT_CELLS:
            return NSRect(origin: preview.origin, size: recorded)
        case .WINDOW_TYPE_NO_TITLE_BAR, .WINDOW_TYPE_ACCESSORY, .WINDOW_TYPE_COMPACT, .WINDOW_TYPE_NORMAL:
            return NSRect(x: preview.minX + (frame.minX - screen.minX) * scaleX,
                          y: preview.minY + (screen.maxY - frame.maxY) * scaleY,
                          width: recorded.width, height: recorded.height)
        @unknown default:
            return .zero
        }
    }

    @objc(encodeFrame:oldFrame:fullscreen:windowType:savedWindowType:percentage:inEncoder:)
    static func encode(frame: NSRect, oldFrame: NSRect, fullscreen: Bool, windowType: iTermWindowType,
                       savedWindowType: iTermWindowType, percentage: iTermPercentage, in encoder: iTermEncoderAdapter) {
        encoder.setObject(frame.origin.x, forKey: TERMINAL_ARRANGEMENT_X_ORIGIN)
        encoder.setObject(frame.origin.y, forKey: TERMINAL_ARRANGEMENT_Y_ORIGIN)
        encoder.setObject(frame.size.width, forKey: TERMINAL_ARRANGEMENT_WIDTH)
        encoder.setObject(frame.size.height, forKey: TERMINAL_ARRANGEMENT_HEIGHT)
        if fullscreen {
            encoder.setObject(oldFrame.origin.x, forKey: TERMINAL_ARRANGEMENT_OLD_X_ORIGIN)
            encoder.setObject(oldFrame.origin.y, forKey: TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN)
            encoder.setObject(oldFrame.size.width, forKey: TERMINAL_ARRANGEMENT_OLD_WIDTH)
            encoder.setObject(oldFrame.size.height, forKey: TERMINAL_ARRANGEMENT_OLD_HEIGHT)
        }
        encoder.setObject(windowType.rawValue, forKey: TERMINAL_ARRANGEMENT_WINDOW_TYPE)
        encoder.setObject(savedWindowType.rawValue, forKey: TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE)
        encoder.setObject([percentage.width, percentage.height], forKey: TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE)
    }

    struct ArrangementPreviewLayout {
        let tabsRect: NSRect
        let tabRects: [NSRect]
        let contentRect: NSRect
        let toolbeltRect: NSRect?
    }

    static func previewLayout(windowRect rect: NSRect,
                              tabCount: Int,
                              tabPosition: PSMTabPosition,
                              hasToolbelt: Bool) -> ArrangementPreviewLayout? {
        guard tabCount > 0 else { return nil }
        let kLeftTabPreviewWidth: CGFloat = 20
        var tabsRect = NSRect(x: rect.origin.x + 1, y: rect.origin.y, width: rect.size.width - 2, height: 10)
        var step = NSSize(width: min(20, floor((rect.size.width - 2) / CGFloat(tabCount))), height: 6)
        var tabSize = NSSize.zero
        switch tabPosition {
        case .bottomTab:
            tabsRect.origin.y += rect.size.height - 10
            step.height = 0
            tabSize = NSSize(width: step.width - 2, height: 8)
        case .topTab:
            step.height = 0
            tabSize = NSSize(width: step.width - 2, height: 8)
        case .leftTab, .rightTab:
            tabsRect.size.width = kLeftTabPreviewWidth
            if tabPosition == .rightTab {
                tabsRect.origin.x = rect.maxX - kLeftTabPreviewWidth - 1
            }
            tabsRect.size.height = rect.size.height
            step.width = 0
            tabSize = NSSize(width: kLeftTabPreviewWidth - 2, height: 4)
        @unknown default:
            step.height = 0
            tabSize = NSSize(width: step.width - 2, height: 8)
        }

        var tabRects = [NSRect]()
        var tabRect = NSRect(x: tabsRect.origin.x + 1,
                             y: tabsRect.origin.y + 1,
                             width: tabSize.width,
                             height: tabSize.height)
        for _ in 0..<tabCount {
            if tabRect.maxY > rect.maxY || tabRect.maxX > rect.maxX {
                break
            }
            tabRects.append(tabRect)
            tabRect.origin.x += step.width
            tabRect.origin.y += step.height
        }

        var contentRect = NSRect(x: rect.origin.x + 1,
                                 y: rect.origin.y,
                                 width: rect.size.width - 2,
                                 height: rect.size.height - 11)
        switch tabPosition {
        case .bottomTab:
            break
        case .topTab:
            contentRect.origin.y += 10
        case .leftTab:
            contentRect.origin.x += kLeftTabPreviewWidth
            contentRect.size.width -= kLeftTabPreviewWidth
            contentRect.size.height += 10
        case .rightTab:
            contentRect.size.width -= kLeftTabPreviewWidth
            contentRect.size.height += 10
        @unknown default:
            contentRect.origin.y += 10
        }

        var toolbeltRect: NSRect?
        if hasToolbelt {
            let toolbeltWidth = Int(rect.size.width * 0.1)
            toolbeltRect = NSRect(x: rect.origin.x + rect.size.width - CGFloat(toolbeltWidth),
                                  y: rect.origin.y,
                                  width: CGFloat(toolbeltWidth) - 1,
                                  height: rect.size.height)
        }

        return ArrangementPreviewLayout(tabsRect: tabsRect,
                                        tabRects: tabRects,
                                        contentRect: contentRect,
                                        toolbeltRect: toolbeltRect)
    }

    @MainActor
    @objc(drawArrangementPreview:screenFrames:dark:)
    static func drawArrangementPreview(_ terminalArrangement: NSDictionary,
                                       screenFrames frames: [NSValue],
                                       dark: Bool) {
        let geometry = WindowArrangementGeometry(arrangement: terminalArrangement)
        let screens = NSScreen.screens
        let count = min(screens.count, frames.count)
        guard count > 0 else { return }
        let index = geometry.screenIndex >= 0 && geometry.screenIndex < count ? Int(geometry.screenIndex) : 0
        let rect = geometry.previewFrame(screen: screens[index].frame, in: frames[index].rectValue)

        NSColor.black.set()
        rect.fill()
        NSColor.gray.set()
        rect.frame()

        guard let tabs = terminalArrangement[TERMINAL_ARRANGEMENT_TABS] as? [NSDictionary],
              !tabs.isEmpty else { return }
        let tabPosition = PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) ?? .topTab
        let hasToolbelt = (terminalArrangement[TERMINAL_ARRANGEMENT_HAS_TOOLBELT] as? NSNumber)?.boolValue ?? false
        guard let layout = previewLayout(windowRect: rect,
                                         tabCount: tabs.count,
                                         tabPosition: tabPosition,
                                         hasToolbelt: hasToolbelt) else { return }

        NSColor.controlAccentColor.set()
        layout.tabsRect.fill()

        NSColor.darkGray.set()
        for tabRect in layout.tabRects {
            tabRect.fill()
        }

        if let firstTab = tabs.first as? [AnyHashable: Any] {
            PTYTab.drawArrangementPreview(firstTab, frame: layout.contentRect, dark: dark)
        }
        if let toolbeltRect = layout.toolbeltRect {
            NSColor.white.set()
            toolbeltRect.fill()
            NSColor.black.set()
            toolbeltRect.frame()
        }
    }
}
