import Foundation

/// Only initialized fields participate in equality. Absence of a value
/// never depends on the representation or padding of a C color structure.
struct TerminalAttributeValue: Hashable {
    var underline: VT100TerminalColorValue?
    var url: iTermURL?
    var blockIDList: String?
    var controlCode: Int32?
    var lineAttribute: iTermLineAttribute = .singleWidth
    var foreground = iTermDualModeColor()
    var background = iTermDualModeColor()

    var isEmpty: Bool {
        underline == nil && url == nil && blockIDList == nil && controlCode == nil &&
            lineAttribute == .singleWidth && !foreground.valid.boolValue && !background.valid.boolValue
    }
}

/// A shared, immutable value for cells whose attributes do not fit in
/// screen_char_t. The grid, scrollback and renderer can all retain it.
@objc(iTermExternalAttribute) public final class iTermExternalAttribute: NSObject, NSCopying {
    let value: TerminalAttributeValue

    fileprivate init(_ value: TerminalAttributeValue) {
        self.value = value
    }

    public override convenience init() {
        self.init(TerminalAttributeValue())
    }

    @objc(initWithUnderlineColor:url:blockIDList:controlCode:)
    public convenience init(underlineColor: VT100TerminalColorValue, url: iTermURL?,
                            blockIDList: String?, controlCode: NSNumber?) {
        self.init(TerminalAttributeValue(underline: underlineColor, url: url, blockIDList: blockIDList,
                                         controlCode: controlCode?.int32Value))
    }

    public convenience init?(havingUnderlineColor: Bool, underlineColor: VT100TerminalColorValue,
                             url: iTermURL?, blockIDList: String?, controlCode: NSNumber?,
                             dualModeForeground: iTermDualModeColor, dualModeBackground: iTermDualModeColor) {
        let value = TerminalAttributeValue(underline: havingUnderlineColor ? underlineColor : nil,
                                           url: url, blockIDList: blockIDList, controlCode: controlCode?.int32Value,
                                           foreground: dualModeForeground, background: dualModeBackground)
        guard !value.isEmpty else { return nil }
        self.init(value)
    }

    @objc(attributeHavingUnderlineColor:underlineColor:url:blockIDList:controlCode:dualModeForeground:dualModeBackground:)
    static func make(havingUnderlineColor: Bool, underlineColor: VT100TerminalColorValue,
                     url: iTermURL?, blockIDList: String?, controlCode: NSNumber?,
                     dualModeForeground: iTermDualModeColor, dualModeBackground: iTermDualModeColor) -> iTermExternalAttribute? {
        iTermExternalAttribute(havingUnderlineColor: havingUnderlineColor, underlineColor: underlineColor,
                               url: url, blockIDList: blockIDList, controlCode: controlCode,
                               dualModeForeground: dualModeForeground, dualModeBackground: dualModeBackground)
    }

    public convenience init?(lineAttribute: iTermLineAttribute) {
        guard lineAttribute != .singleWidth else { return nil }
        self.init(TerminalAttributeValue(lineAttribute: lineAttribute))
    }

    @objc(attributeWithLineAttribute:)
    static func make(lineAttribute: iTermLineAttribute) -> iTermExternalAttribute? {
        iTermExternalAttribute(lineAttribute: lineAttribute)
    }

    @objc(initWithDictionary:)
    public convenience init?(dictionary: [AnyHashable: Any]) {
        guard let value = TerminalAttributeValue(dictionary: dictionary), !value.isEmpty else { return nil }
        self.init(value)
    }

    @objc public static func fromData(_ data: Data) -> Self? {
        guard let value = TerminalAttributeValue(data: data), !value.isEmpty else { return nil }
        return self.init(value)
    }

    @objc public var dictionaryValue: [AnyHashable: Any] { value.dictionary }
    @objc public func data() -> Data { value.encoded() }

    @objc public var hasUnderlineColor: Bool { value.underline != nil }
    @objc public var underlineColor: VT100TerminalColorValue { value.underline ?? VT100TerminalColorValue() }
    @objc public var url: iTermURL? { value.url }
    @objc public var blockIDList: String? { value.blockIDList }
    @objc public var controlCode: iTermControlCodeAttribute {
        iTermControlCodeAttribute(valid: ObjCBool(value.controlCode != nil), code: value.controlCode ?? 0)
    }
    @objc public var controlCodeNumber: NSNumber? { value.controlCode.map { NSNumber(value: $0) } }
    @objc public var lineAttribute: iTermLineAttribute { value.lineAttribute }
    @objc public var dualModeForeground: iTermDualModeColor { value.foreground }
    @objc public var dualModeBackground: iTermDualModeColor { value.background }
    @objc public var isDefault: Bool { value.isEmpty }

    public func copy(with zone: NSZone? = nil) -> Any { self }

    // Line width is stamped onto each span on entry to scrollback and
    // recovered when the line is wrapped at a different display width.
    @objc(copyWithLineAttribute:)
    public func copy(with lineAttribute: iTermLineAttribute) -> iTermExternalAttribute? {
        if value.lineAttribute == lineAttribute { return isDefault ? nil : self }
        var updated = value
        updated.lineAttribute = lineAttribute
        return updated.isEmpty ? nil : iTermExternalAttribute(updated)
    }

    @objc(externalAttribute:isEqualToExternalAttribute:)
    public static func externalAttribute(_ lhs: iTermExternalAttribute?, isEqualTo rhs: iTermExternalAttribute?) -> Bool {
        if let lhs, let rhs { return lhs.isEqual(to: rhs) }
        return (lhs ?? rhs)?.isDefault ?? true
    }

    @objc(isEqualToExternalAttribute:)
    public func isEqual(to other: iTermExternalAttribute) -> Bool {
        self === other || value == other.value
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? iTermExternalAttribute else { return false }
        return isEqual(to: other)
    }

    public override var hash: Int { value.hashValue }

    @objc public var humanReadableDescription: String { describe(details: false) }
    public override var description: String { describe(details: true) }

    private func describe(details: Bool) -> String {
        var parts = [String]()
        func color(_ c: VT100TerminalColorValue, foreground: Bool) -> String {
            VT100TerminalColorValueDescription(c, foreground)
        }
        if let underline = value.underline {
            parts.append((details ? "ulc=" : "underline=") + color(underline, foreground: true))
        }
        if let url { parts.append(details ? "url=\(url)" : "URL") }
        if let blockIDList { parts.append(details ? "block=\(blockIDList)" : "block") }
        if let code = value.controlCode { parts.append(details ? "cc=\(code)" : "Control Code") }
        func append(_ dual: iTermDualModeColor, name: String, foreground: Bool) {
            guard dual.valid.boolValue else { return }
            if details {
                let light = color(dual.light, foreground: foreground)
                let dark = color(dual.dark, foreground: foreground)
                parts.append("\(name)=light(\(light)),dark(\(dark))")
            } else {
                parts.append(name)
            }
        }
        append(value.foreground, name: "dualFg", foreground: true)
        append(value.background, name: "dualBg", foreground: false)
        return parts.isEmpty ? "none" : parts.joined(separator: ",")
    }
}

extension iTermExternalAttributeIndex {
    private func apply<Value: Equatable>(_ field: WritableKeyPath<TerminalAttributeValue, Value>,
                                         _ value: Value, in columns: NSRange) {
        transformRuns(in: columns) { current in
            var updated = current?.value ?? TerminalAttributeValue()
            if updated[keyPath: field] == value { return current }
            updated[keyPath: field] = value
            return updated.isEmpty ? nil : iTermExternalAttribute(updated)
        }
    }

    @objc(setLink:inColumns:)
    func setLink(_ link: iTermURL?, in columns: NSRange) {
        apply(\.url, link, in: columns)
    }

    @objc(setBlockIDList:inColumns:)
    func setBlockIDList(_ list: String?, in columns: NSRange) {
        apply(\.blockIDList, list, in: columns)
    }

    @objc(setLineAttribute:inColumns:)
    func setLineAttribute(_ width: iTermLineAttribute, in columns: NSRange) {
        apply(\.lineAttribute, width, in: columns)
    }
}
