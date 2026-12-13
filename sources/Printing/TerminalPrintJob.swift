import AppKit

@MainActor
@objc(TerminalPrintJob)
final class TerminalPrintJob: NSObject {
    @objc(runWithContent:frame:font:)
    static func run(content: Any, frame: NSRect, font: NSFont?) {
        let view = NSTextView(frame: frame)
        let accessory = prepare(view, content: content, font: font)
        let info = NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        let operation = NSPrintOperation(view: view, printInfo: info)
        if let accessory {
            operation.printPanel.options = [.showsCopies, .showsPaperSize, .showsOrientation,
                                             .showsScaling, .showsPreview]
            operation.printPanel.addAccessoryController(accessory)
        }
        operation.run()
    }

    static func prepare(_ view: NSTextView,
                        content: Any,
                        font: NSFont?,
                        defaults: UserDefaults = iTermUserDefaults.userDefaults()) -> PrintColorAccessory? {
        guard let storage = view.textStorage else { return nil }
        if let attributed = content as? NSAttributedString {
            return PrintColorAccessory(original: attributed, storage: storage, defaults: defaults)
        }
        guard let text = content as? String else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [
            .backgroundColor: NSColor.textBackgroundColor,
            .foregroundColor: NSColor.textColor,
            .font: font ?? NSFont.userFixedPitchFont(ofSize: 0) ?? NSFont.monospacedSystemFont(ofSize: 0, weight: .regular)
        ]
        storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        return nil
    }
}

@MainActor
final class PrintColorAccessory: NSViewController, NSPrintPanelAccessorizing {
    private static let key = "Print In Black And White"
    private let defaults: UserDefaults
    private let original: NSAttributedString
    private weak var storage: NSTextStorage?

    @objc dynamic private(set) var blackAndWhite: Bool {
        didSet {
            defaults.set(blackAndWhite, forKey: Self.key)
            updatePreview()
        }
    }

    init(original: NSAttributedString, storage: NSTextStorage, defaults: UserDefaults) {
        self.original = original
        self.storage = storage
        self.defaults = defaults
        defaults.register(defaults: [Self.key: true])
        blackAndWhite = defaults.bool(forKey: Self.key)
        super.init(nibName: nil, bundle: nil)
        updatePreview()
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let checkbox = NSButton(checkboxWithTitle: "Black and white", target: self, action: #selector(toggle(_:)))
        checkbox.state = blackAndWhite ? .on : .off
        checkbox.sizeToFit()
        checkbox.setFrameOrigin(NSPoint(x: 18, y: 18))
        view = NSView(frame: checkbox.frame.insetBy(dx: -18, dy: -18))
        view.addSubview(checkbox)
    }

    @objc private func toggle(_ sender: NSButton) {
        blackAndWhite = sender.state == .on
    }

    private func updatePreview() {
        storage?.setAttributedString(blackAndWhite ? original.removingColor() : original)
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(blackAndWhite)]
    }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        [[.itemName: "blackAndWhite",
          .itemDescription: "Should the document print only in black and white?"]]
    }
}
