import Foundation

/// One operation is a whole SGR parameter, including any following color
/// components. The parser and executor stream operations directly. Triggers
/// decode once and reuse the operations for the whole rectangle.
private enum StyleChange {
    case attribute(Int32)
    case underline(Int32)
    case foreground(VT100TerminalColorValue)
    case background(VT100TerminalColorValue)
    case underlineColor(VT100TerminalColorValue?)

    static func decode(_ csi: UnsafeMutablePointer<CSIParam>, emit: (Self) -> Void) {
        let count = csi.pointee.count
        guard (0...VT100CSIPARAM_MAX).contains(count),
              (0...VT100CSISUBPARAM_MAX).contains(csi.pointee.num_subparameters) else { return }
        guard count > 0 else {
            emit(.attribute(VT100CHARATTR_ALLOFF))
            return
        }
        var i: Int32 = 0
        while i < count {
            let code = iTermParserCSIParameterAtIndex(csi, i)
            switch code {
            case 30...37: emit(.foreground(.indexed(code - 30)))
            case 40...47: emit(.background(.indexed(code - 40)))
            case 90...97: emit(.foreground(.indexed(code - 90 + 8)))
            case 100...107: emit(.background(.indexed(code - 100 + 8)))
            case 39: emit(.foreground(.defaultColor))
            case 49: emit(.background(.defaultColor))
            case VT100CHARATTR_UNDERLINE_COLOR_DEFAULT:
                emit(.underlineColor(nil))
            case 38, 48, VT100CHARATTR_UNDERLINE_COLOR:
                let value = VT100TerminalColorValueFromCSI(csi, &i)
                if value.red >= 0 {
                    switch code {
                    case 38: emit(.foreground(value))
                    case 48: emit(.background(value))
                    default: emit(.underlineColor(value))
                    }
                }
            case VT100CHARATTR_UNDERLINE:
                emit(.underline(iTermParserGetCSISubparameter(csi, i, 0)))
            case VT100CHARATTR_DOUBLE_UNDERLINE:
                emit(.underline(2))
            default:
                emit(.attribute(code))
            }
            i += 1
        }
    }

    /// Returns whether the out-of-line colors need publishing. The caller
    /// publishes once, after all overrides in the same sequence have run.
    func apply(to r: inout VT100GraphicRendition) -> Bool {
        switch self {
        case .foreground(let color):
            let external = r.hasDualModeFg.boolValue || color.hasDarkVariant.boolValue
            r.foreground = color
            return external
        case .background(let color):
            let external = r.hasDualModeBg.boolValue || color.hasDarkVariant.boolValue
            r.background = color
            return external
        case .underlineColor(let color):
            r.hasUnderlineColor = ObjCBool(color != nil)
            if let color { r.underlineColor = color }
            return true
        case .underline(let style):
            r.underline = ObjCBool(style != 0)
            switch style {
            case -1, 1: r.underlineStyle = .single
            case 2: r.underlineStyle = .double
            case 3: r.underlineStyle = .curly
            case 4: r.underlineStyle = .dotted
            case 5: r.underlineStyle = .dashed
            default: break
            }
        case .attribute(let code):
            switch code {
            case VT100CHARATTR_ALLOFF:
                VT100GraphicRenditionInitialize(&r)
                return true
            case VT100CHARATTR_BOLD: r.bold = true
            case VT100CHARATTR_FAINT: r.faint = true
            case VT100CHARATTR_NORMAL:
                r.bold = false
                r.faint = false
            case VT100CHARATTR_ITALIC: r.italic = true
            case VT100CHARATTR_NOT_ITALIC: r.italic = false
            case VT100CHARATTR_NOT_UNDERLINE: r.underline = false
            case VT100CHARATTR_BLINK: r.blink = true
            case VT100CHARATTR_STEADY: r.blink = false
            case VT100CHARATTR_INVISIBLE: r.invisible = true
            case VT100CHARATTR_VISIBLE: r.invisible = false
            case VT100CHARATTR_STRIKETHROUGH: r.strikethrough = true
            case VT100CHARATTR_NOT_STRIKETHROUGH: r.strikethrough = false
            case VT100CHARATTR_REVERSE, VT100CHARATTR_POSITIVE:
                let reversed = code == VT100CHARATTR_REVERSE
                guard r.reversed.boolValue != reversed else { return false }
                r.reversed = ObjCBool(reversed)
                return r.hasDualModeFg.boolValue || r.hasDualModeBg.boolValue
            default: break
            }
        }
        return false
    }
}

@objc final class TerminalRendition: NSObject {
    @objc(apply:to:)
    @discardableResult
    static func apply(_ csi: UnsafeMutablePointer<CSIParam>,
                      to rendition: UnsafeMutablePointer<VT100GraphicRendition>) -> Bool {
        var changed = false
        StyleChange.decode(csi) { operation in
            if operation.apply(to: &rendition.pointee) { changed = true }
        }
        return changed
    }

    @objc(restyleGrid:parameters:from:to:)
    static func restyle(_ grid: VT100Grid, parameters: UnsafeMutablePointer<CSIParam>,
                        from: VT100GridCoord, to: VT100GridCoord) {
        let left = max(0, from.x)
        let top = max(0, from.y)
        let right = min(grid.size.width - 1, to.x)
        let bottom = min(grid.size.height - 1, to.y)
        guard left <= right, top <= bottom else { return }

        var changes = [StyleChange]()
        StyleChange.decode(parameters) { changes.append($0) }
        guard !changes.isEmpty else { return }
        for y in top...bottom {
            guard let cells = grid.screenChars(atLineNumber: y) else { continue }
            restyle(cells, info: grid.lineInfo(atLineNumber: y),
                    columns: Int(left)..<(Int(right) + 1), changes: changes)
        }
        grid.markCharsDirty(true, inRectFrom: VT100GridCoord(x: left, y: top),
                            to: VT100GridCoord(x: right, y: bottom))
    }

    private static func restyle(_ cells: UnsafeMutablePointer<screen_char_t>, info: VT100LineInfo,
                                columns: Range<Int>, changes: [StyleChange]) {
        let source = info.externalAttributesCreatingIfNeeded(false)
        var replacement: iTermExternalAttributeIndex?
        var firstChange: Int32 = 0
        var start = columns.lowerBound
        while start < columns.upperBound {
            let original = source?.attribute(at: Int32(start))
            var style = cells[start]
            style.code = 0
            var end = start + 1
            while end < columns.upperBound {
                var next = cells[end]
                next.code = 0
                guard style == next && source?.attribute(at: Int32(end)) === original else { break }
                end += 1
            }

            // For an image the color slots hold placement coordinates.
            var updated = original
            if style.image == 0 && style.virtualPlaceholder == 0 {
                var rendition = VT100GraphicRendition(cell: style, attributes: original)
                var external = false
                for change in changes {
                    if change.apply(to: &rendition) { external = true }
                }
                if external { updated = rendition.styling(original) }
                let rtl = style.rtlStatus
                let guarded = style.guarded != 0
                VT100GraphicRenditionUpdateForeground(&rendition, true, guarded, &style)
                VT100GraphicRenditionUpdateBackground(&rendition, true, &style)
                style.rtlStatus = rtl
                for x in start..<end {
                    style.code = cells[x].code
                    cells[x] = style
                }
            }

            // Replace the affected suffix once, so a row of alternating
            // styles never forces a full index splice for each column.
            if replacement == nil && updated !== original {
                firstChange = Int32(start)
                replacement = iTermExternalAttributeIndex()
            }
            if let updated {
                replacement?.setAttributes(updated, at: Int32(start), count: Int32(end - start))
            }
            start = end
        }
        if let replacement {
            let destination = source ?? info.externalAttributesCreatingIfNeeded(true)
            destination?.copy(from: replacement, source: firstChange, destination: firstChange,
                              count: Int32(columns.upperBound) - firstChange)
        }
    }
}
