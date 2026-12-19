import AppKit

// Cell view used by iTermHotkeyPreferencesWindowController's additional shortcuts table.
@objc(iTermAdditionalHotKeyTableCellView)
final class iTermAdditionalHotKeyTableCellView: NSTableCellView, iTermShortcutInputViewDelegate {
    @IBOutlet private weak var shortcutInput: iTermShortcutInputView?
    @IBOutlet private weak var duplicateWarning: NSView?
    private var rowValue: iTermAdditionalHotKeyObjectValue?

    @objc override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildSubviews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    private func buildSubviews() {
        let container = NSView(frame: NSRect(x: 5, y: 5, width: 253, height: 22))
        container.autoresizingMask = [.maxXMargin, .minYMargin]

        let input = iTermShortcutInputView(frame: NSRect(x: 19, y: 0, width: 214, height: 22))
        input.autoresizingMask = [.maxXMargin, .minYMargin]
        input.focusRingType = .none
        input.purpose = "as a hotkey"
        input.shortcutDelegate = self
        container.addSubview(input)
        shortcutInput = input

        let warning = NSTextField(labelWithString: "⚠️")
        warning.frame = NSRect(x: 233, y: 2, width: 21, height: 17)
        warning.autoresizingMask = [.maxXMargin, .minYMargin]
        warning.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        warning.textColor = .labelColor
        warning.isHidden = true
        container.addSubview(warning)
        duplicateWarning = warning

        addSubview(container)
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        shortcutInput?.purpose = "as a hotkey"
        shortcutInput?.shortcutDelegate = self
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { shortcutInput?.backgroundStyle = backgroundStyle }
    }

    override var objectValue: Any? {
        get { rowValue }
        set {
            rowValue = newValue as? iTermAdditionalHotKeyObjectValue
            shortcutInput?.stringValue = rowValue?.shortcut?.stringValue ?? ""
            updateDuplicateWarning()
        }
    }

    func shortcutInputView(_ view: iTermShortcutInputView!, didReceiveKeyPress event: NSEvent!) {
        // Mutate the shared shortcut so the sheet's model sees edits and clears.
        rowValue?.shortcut?.setFrom(event)
        updateDuplicateWarning()
    }

    private func updateDuplicateWarning() {
        duplicateWarning?.isHidden = !(rowValue?.isDuplicate ?? false)
    }
}
