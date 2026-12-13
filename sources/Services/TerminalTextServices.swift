import AppKit

extension PTYTextView: NSServicesMenuRequestor {
    @objc(writeSelectionToPasteboard:types:)
    public func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        writeServiceSelection(to: pasteboard, maxBytes: iTermAdvancedSettingsModel.maximumBytesToProvideToServices())
    }

    func writeServiceSelection(to pasteboard: NSPasteboard, maxBytes: Int32) -> Bool {
        // AppKit may request this just to open a menu. Limit extraction itself before encoding.
        guard let text = selectionText(limit: maxBytes) else { return false }
        let value = Self.serviceText(text, maxBytes: Int(maxBytes))
        guard !value.isEmpty else { return false }
        pasteboard.declareTypes([.string], owner: self)
        return pasteboard.setString(value, forType: .string)
    }

    // The extractor measures NSString length and can append a final newline. Enforce the
    // actual UTF-8 budget here without splitting a composed character at the boundary.
    static func serviceText(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0, text.utf8.count > maxBytes else { return text }
        var remaining = maxBytes
        for index in text.indices {
            let size = text[index].utf8.count
            if size > remaining { return String(text[..<index]) }
            remaining -= size
        }
        return text
    }

    @objc(readSelectionFromPasteboard:)
    public func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty, let delegate else { return false }
        delegate.insertText(text)
        return true
    }
}
