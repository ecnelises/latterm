//
//  SpecialExceptionsWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/13/23.
//

import Foundation
import BetterFontPicker
import UniformTypeIdentifiers

protocol SpecialExceptionEntryEditorWindowControllerDelegate: AnyObject {
    func editorRangeIsValid(range: ClosedRange<Int>) -> Bool
}

enum SpecialExceptionRangePreset: CaseIterable {
    case han
    case hiraganaKatakana
    case hangulSyllables
    case arabic
    case cyrillic
    case greek
    case privateUseArea

    var title: String {
        switch self {
        case .han:
            return NSLocalizedString("Han (CJK Unified Ideographs)", comment: "Character font preset")
        case .hiraganaKatakana:
            return NSLocalizedString("Hiragana/Katakana", comment: "Character font preset")
        case .hangulSyllables:
            return NSLocalizedString("Hangul Syllables", comment: "Character font preset")
        case .arabic:
            return NSLocalizedString("Arabic", comment: "Character font preset")
        case .cyrillic:
            return NSLocalizedString("Cyrillic", comment: "Character font preset")
        case .greek:
            return NSLocalizedString("Greek (Greek and Coptic)", comment: "Character font preset")
        case .privateUseArea:
            return NSLocalizedString("Private Use Area", comment: "Character font preset")
        }
    }

    var range: ClosedRange<Int> {
        switch self {
        case .han:
            return 0x4E00...0x9FFF
        case .hiraganaKatakana:
            return 0x3040...0x30FF
        case .hangulSyllables:
            return 0xAC00...0xD7AF
        case .arabic:
            return 0x0600...0x06FF
        case .cyrillic:
            return 0x0400...0x04FF
        case .greek:
            return 0x0370...0x03FF
        case .privateUseArea:
            return 0xE000...0xF8FF
        }
    }

    var entry: FontTable.Entry {
        FontTable.Entry(start: range.lowerBound,
                        count: range.upperBound - range.lowerBound + 1,
                        destination: nil,
                        fontName: "")
    }

    static var menuOrder: [SpecialExceptionRangePreset] {
        allCases.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
}

@objc
class SpecialExceptionEntryEditorWindowController: NSWindowController, NSTextFieldDelegate, AffordanceDelegate {
    private(set) var start: NSTextField!
    private(set) var end: NSTextField!
    private(set) var ok: NSButton!
    private(set) var compositeView: BetterFontPicker.FontPickerCompositeView!
    private(set) var preview: NSTextView!
    private(set) var hasDestination: NSButton!
    private(set) var destination: NSTextField!

    private var affordance: Affordance { compositeView.affordance }
    weak var delegate: SpecialExceptionEntryEditorWindowControllerDelegate?
    var disallowedIndexes = IndexSet()

    var entry: FontTable.Entry? {
        didSet {
            copyEntryToControls()
            updateEnabled()
            updatePreview()
        }
    }

    convenience init() {
        self.init(window: nil)
        loadWindow()
        windowDidLoad()
    }

    override func loadWindow() {
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .utilityWindow, .docModalWindow]
        let panel = iTermFocusablePanel(contentRect: NSRect(x: 173, y: 115, width: 382, height: 271),
                                        styleMask: styleMask,
                                        backing: .buffered,
                                        defer: false)
        panel.title = NSLocalizedString("Edit Special Exception", comment: "Font rule editor")
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.autorecalculatesKeyViewLoop = false
        panel.allowsToolTipsWhenApplicationIsInactive = false

        let contentView = panel.contentView!

        let useLabel = NSTextField(labelWithString: NSLocalizedString("Use Code Points", comment: "Font rule editor"))
        useLabel.frame = NSRect(x: 18, y: 233, width: 105, height: 16)
        useLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        useLabel.alignment = .right
        useLabel.focusRingType = .none
        contentView.addSubview(useLabel)

        start = NSTextField(frame: NSRect(x: 130, y: 230, width: 100, height: 21))
        start.autoresizingMask = [.maxXMargin, .minYMargin]
        start.focusRingType = .none
        start.isEditable = true
        start.isSelectable = true
        start.isBezeled = true
        start.bezelStyle = .squareBezel
        start.drawsBackground = true
        start.placeholderString = "U+xxx"
        start.tag = 0
        start.cell?.sendsActionOnEndEditing = true
        start.delegate = self
        contentView.addSubview(start)

        let toLabel = NSTextField(labelWithString: NSLocalizedString("to", comment: "Font rule editor"))
        toLabel.frame = NSRect(x: 237, y: 233, width: 17, height: 16)
        toLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        toLabel.focusRingType = .none
        contentView.addSubview(toLabel)

        end = NSTextField(frame: NSRect(x: 262, y: 230, width: 100, height: 21))
        end.autoresizingMask = [.maxXMargin, .minYMargin]
        end.focusRingType = .none
        end.isEditable = true
        end.isSelectable = true
        end.isBezeled = true
        end.bezelStyle = .squareBezel
        end.drawsBackground = true
        end.placeholderString = "U+xxx"
        end.tag = 1
        end.cell?.sendsActionOnEndEditing = true
        end.delegate = self
        contentView.addSubview(end)

        let fontLabel = NSTextField(labelWithString: NSLocalizedString("Of Font:", comment: "Font rule editor"))
        fontLabel.frame = NSRect(x: 18, y: 204, width: 54, height: 16)
        fontLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        fontLabel.alignment = .right
        fontLabel.focusRingType = .none
        contentView.addSubview(fontLabel)

        compositeView = BetterFontPicker.FontPickerCompositeView(frame: NSRect(x: 78, y: 197, width: 284, height: 25))
        compositeView.autoresizingMask = [.maxXMargin, .minYMargin]
        contentView.addSubview(compositeView)

        hasDestination = NSButton(checkboxWithTitle: NSLocalizedString("For characters starting at", comment: "Font rule editor"),
                                  target: self,
                                  action: #selector(haveDestinationDidChange(_:)))
        hasDestination.frame = NSRect(x: 18, y: 170, width: 180, height: 18)
        hasDestination.autoresizingMask = [.maxXMargin, .minYMargin]
        hasDestination.state = .on
        contentView.addSubview(hasDestination)

        destination = NSTextField(frame: NSRect(x: 200, y: 168, width: 162, height: 21))
        destination.autoresizingMask = [.maxXMargin, .minYMargin]
        destination.focusRingType = .none
        destination.isEditable = true
        destination.isSelectable = true
        destination.isBezeled = true
        destination.bezelStyle = .squareBezel
        destination.drawsBackground = true
        destination.placeholderString = "U+xxx"
        destination.tag = 1
        destination.cell?.sendsActionOnEndEditing = true
        destination.delegate = self
        contentView.addSubview(destination)

        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 60, width: 342, height: 100))
        scrollView.autoresizingMask = [.maxXMargin, .minYMargin]
        scrollView.borderType = .lineBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.contentView.drawsBackground = false

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(containerSize: NSSize(width: 340, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        preview = NSTextView(frame: NSRect(x: 0, y: 0, width: 340, height: 98), textContainer: textContainer)
        preview.autoresizingMask = [.width, .height]
        preview.wantsLayer = true
        preview.isEditable = false
        preview.isRichText = false
        preview.importsGraphics = false
        preview.isVerticallyResizable = true
        preview.minSize = NSSize(width: 340, height: 98)
        preview.maxSize = NSSize(width: 404, height: 10_000_000)
        preview.backgroundColor = .textBackgroundColor
        preview.insertionPointColor = .textColor
        scrollView.documentView = preview
        contentView.addSubview(scrollView)

        let cancelButton = NSButton(title: NSLocalizedString("Cancel", comment: "Cancel"),
                                    target: self,
                                    action: #selector(cancel(_:)))
        cancelButton.frame = NSRect(x: 242, y: 13, width: 76, height: 32)
        cancelButton.autoresizingMask = [.maxXMargin, .minYMargin]
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        contentView.addSubview(cancelButton)

        ok = NSButton(title: NSLocalizedString("OK", comment: "Confirm"),
                      target: self,
                      action: #selector(ok(_:)))
        ok.frame = NSRect(x: 316, y: 13, width: 53, height: 32)
        ok.autoresizingMask = [.maxXMargin, .minYMargin]
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"
        contentView.addSubview(ok)

        window = panel
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        // CJK and other script fonts are not necessarily tagged as fixed pitch.
        // Terminal cell metrics still come from the primary profile font.
        compositeView.mode = .normal
        compositeView.removeSizePicker()
        compositeView.removeMemberPicker()
        compositeView.removeOptionsButton()
        compositeView.affordance.delegate = self
        preview.textColor = .textColor
        copyEntryToControls()
        updateEnabled()
    }

    private func destinationIsValid(range: ClosedRange<Int>) -> Bool {
        guard hasDestination.state == .on else {
            return true
        }
        guard let d = parseUnicode(Substring(destination.stringValue)) else {
            return false
        }
        guard d >= 0 && d < FontTable.unicodeLimit && range.count <= FontTable.unicodeLimit - d else {
            return false
        }
        return true
    }

    private var shouldEnableOK: Bool {
        guard let delegate else {
            return false
        }
        guard let range = validDestinationRange else {
            return false
        }
        if affordance.familyName == nil {
            return false
        }
        return delegate.editorRangeIsValid(range: range)
    }

    private func updateEnabled() {
        ok.isEnabled = shouldEnableOK
        destination.isEnabled = hasDestination.state == .on
    }

    private func updatePreview() {
        preview.textColor = .textColor
        switch checkedRange {
        case .ascii:
            preview.string = NSLocalizedString("Start must be at least U+80. ASCII doesn’t support special exceptions.", comment: "Character font validation")
        case .incomplete:
            preview.string = ""
        case .inverted:
            preview.string = NSLocalizedString("Invalid range.", comment: "Character font validation")
        case .limitTooLarge:
            preview.string = NSLocalizedString("End is higher than U+10FFFF, the maximum Unicode code point.", comment: "Character font validation")
        case .taken:
            preview.string = NSLocalizedString("Range includes an already-assigned code point.", comment: "Character font validation")
        case .invalidDestination:
            preview.string = NSLocalizedString("Invalid destination", comment: "Character font validation")
        case let .valid(source: sourceRange, destination: _):
            guard let familyName = affordance.familyName,
                  let font = NSFont(name: familyName, size: NSFont.systemFontSize) else {
                preview.string = NSLocalizedString("No font selected.", comment: "Character font validation")
                return
            }
            if (!destinationIsValid(range: sourceRange)) {
                preview.string = NSLocalizedString("Invalid destination.", comment: "Character font validation")
                return
            }
            let disallowed = IndexSet([9, 10, 13, 0xad, 0x200e, 0x200f, 0x200b, 0x200c])
            let combined = NSMutableAttributedString()
            for i in sourceRange {
                if combined.length >= 1024 * 10 {
                    combined.append(NSAttributedString(string: NSLocalizedString(" [truncated]", comment: "Font preview truncation"),
                                                       attributes: [
                                                        .foregroundColor: NSColor.textColor,
                                                        .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]))
                    break
                }
                guard let scalar = UnicodeScalar(i) else {
                    continue
                }
                if disallowed.contains(i) {
                    continue
                }
                combined.append(NSAttributedString(string: String(Character(scalar)),
                                                   attributes: [.foregroundColor: NSColor.textColor,
                                                                .font: font]))
            }
            preview.textStorage?.setAttributedString(combined)
        }
    }

    func copyEntryToControls() {
        guard let entry else {
            start.stringValue = ""
            end.stringValue = ""
            compositeView.affordance.familyName = nil
            hasDestination.state = .off
            destination.stringValue = ""
            return
        }
        start.stringValue = Self.formatUnicode(entry.start)
        end.stringValue = Self.formatUnicode(entry.start + entry.count - 1)
        compositeView.affordance.familyName = entry.fontName.isEmpty ? nil : entry.fontName
        if let d = entry.destination {
            hasDestination.state = .on
            destination.stringValue = Self.formatUnicode(d)
        } else {
            hasDestination.state = .off
            destination.stringValue = ""
        }
    }

    @discardableResult
    private func copyControlsToEntryIfValid() -> Bool {
        guard let familyName = affordance.familyName, let range = validSourceRange else {
            return false
        }
        entry = FontTable.Entry(start: range.lowerBound,
                                count: range.count,
                                destination: hasDestination.state == .on ? parseUnicode(Substring(destination.stringValue)) : nil,
                                fontName: familyName,
                                pointSize: entry?.pointSize)
        return true
    }

    static func formatUnicode(_ value: Int) -> String {
        return "U+" + String(format: "%x", value)
    }

    private struct CodePointPrefix {
        var string: String
        var radix: Int
    }
    private let prefixes = [CodePointPrefix(string: "U+", radix: 16),
                            CodePointPrefix(string: "u+", radix: 16),
                            CodePointPrefix(string: "0x", radix: 16) ]

    private func parseUnicode(_ value: Substring, radix: Int? = nil) -> Int? {
        if radix == nil {
            for entry in prefixes {
                if value.hasPrefix(entry.string) {
                    return parseUnicode(value.dropFirst(entry.string.count), radix: entry.radix)
                }
            }
        }
        return Int(value, radix: radix ?? 10)
    }

    private enum CheckedRange {
        case incomplete
        case ascii
        case inverted
        case limitTooLarge
        case taken
        case invalidDestination
        case valid(source: ClosedRange<Int>, destination: ClosedRange<Int>)
    }

    // Start of range we remap *to*
    private var beginning: Int? {
        if hasDestination.state == .on {
            return parseUnicode(Substring(destination.stringValue))
        }
        return parseUnicode(Substring(start.stringValue))
    }

    private var count: Int? {
        if let start = parseUnicode(Substring(start.stringValue)),
           let end = parseUnicode(Substring(end.stringValue)),
           (0..<FontTable.unicodeLimit).contains(start),
           (0..<FontTable.unicodeLimit).contains(end) {
            return end - start + 1
        }
        return nil
    }

    private var checkedRange: CheckedRange {
        if hasDestination.state == .on &&
            parseUnicode(Substring(destination.stringValue)) == nil {
            return .invalidDestination
        }
        guard let sourceStart = parseUnicode(Substring(start.stringValue)),
              let destStart = beginning,
              let count else {
            return .incomplete
        }
        guard destStart >= 128 else {
            return .ascii
        }
        guard count > 0 else {
            return .inverted
        }
        guard destStart < FontTable.unicodeLimit,
              count <= FontTable.unicodeLimit - destStart else {
            return .limitTooLarge
        }
        let destEnd = destStart + count - 1
        if disallowedIndexes.intersects(integersIn: destStart...destEnd) {
            return .taken
        }
        return .valid(source: sourceStart...(sourceStart + count - 1),
                      destination: destStart...destEnd)
    }

    private var validSourceRange: ClosedRange<Int>? {
        switch checkedRange {
        case .valid(source: let value, _):
            return value
        default:
            return nil
        }
    }

    private var validDestinationRange: ClosedRange<Int>? {
        switch checkedRange {
        case .valid(_, destination: let value):
            return value
        default:
            return nil
        }
    }

    // MARK: - Actions

    @IBAction
    func haveDestinationDidChange(_ sender: AnyObject) {
        updateEnabled()
        updatePreview()
    }

    @IBAction
    func ok(_ sender: AnyObject) {
        copyControlsToEntryIfValid()
        window?.sheetParent?.endSheet(window!, returnCode: .OK)
    }

    @IBAction
    func cancel(_ sender: AnyObject) {
        window?.sheetParent?.endSheet(window!, returnCode: .cancel)
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField else {
            return
        }
        if let parsed = parseUnicode(Substring(textField.stringValue)) {
            textField.stringValue = Self.formatUnicode(parsed)
        } else if let entry {
            let originalValue = textField.tag == 0 ? entry.start : entry.start + entry.count - 1
            textField.stringValue = Self.formatUnicode(originalValue)
        } else {
            textField.stringValue = ""
        }
        if copyControlsToEntryIfValid() {
            copyEntryToControls()
        }
        updatePreview()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateEnabled()
    }

    // MARK: - AffordanceDelegate

    func affordance(_ affordance: Affordance, didSelectFontFamily fontFamily: String) {
        updatePreview()
        compositeView.affordance(affordance, didSelectFontFamily: fontFamily)
        updateEnabled()
    }
}

class SpecialExceptionsWindow: NSPanel {
    override var acceptsFirstResponder: Bool {
        true
    }
    override var canBecomeKey: Bool {
        true
    }
    override var canBecomeMain: Bool {
        true
    }
}

@objc
final class SpecialExceptionsWindowController: NSWindowController {
    private(set) var tableView: CompetentTableView!
    private(set) var addRemove: NSSegmentedControl!
    private(set) var editorWindowController: SpecialExceptionEntryEditorWindowController!
    private(set) var installNerdBundleButton: NSButton!
    private(set) var progressIndicator: NSProgressIndicator!

    private(set) var config: FontTable.Config!
    private(set) var crud: CRUDTableViewController<SpecialExceptionsWindowController>!
    @objc var configString: String { config.stringValue }
    private var rowBeingEdited = -1

    @objc
    static func create(configString: String?) -> SpecialExceptionsWindowController {
        let instance = SpecialExceptionsWindowController(window: nil)
        instance.config = FontTable.Config(string: configString ?? "") ?? FontTable.Config(entries: [])
        instance.loadWindow()
        instance.windowDidLoad()
        return instance
    }

    override func loadWindow() {
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .utilityWindow, .docModalWindow]
        let panel = SpecialExceptionsWindow(contentRect: NSRect(x: 196, y: 240, width: 554, height: 382),
                                            styleMask: styleMask,
                                            backing: .buffered,
                                            defer: false)
        panel.title = NSLocalizedString("Character Fonts", comment: "Font editor")
        panel.titlebarAppearsTransparent = true
        panel.isRestorable = false
        panel.hidesOnDeactivate = true
        panel.autorecalculatesKeyViewLoop = false
        panel.allowsToolTipsWhenApplicationIsInactive = false

        let contentView = panel.contentView!
        contentView.wantsLayer = true

        let descriptionLabel = NSTextField(labelWithString: NSLocalizedString("Choose fonts for Unicode ranges or scripts; terminal cell widths stay unchanged.", comment: "Font editor"))
        descriptionLabel.frame = NSRect(x: 18, y: 351, width: 368, height: 11)
        descriptionLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        descriptionLabel.alignment = .center
        descriptionLabel.controlSize = .mini
        descriptionLabel.font = .systemFont(ofSize: NSFont.systemFontSize(for: .mini))
        descriptionLabel.focusRingType = .none
        contentView.addSubview(descriptionLabel)

        let presetButton = NSButton(title: NSLocalizedString("Add Preset…", comment: "Font editor"),
                                    target: self,
                                    action: #selector(addPreset(_:)))
        presetButton.frame = NSRect(x: 394, y: 346, width: 140, height: 32)
        presetButton.autoresizingMask = [.maxXMargin, .minYMargin]
        presetButton.bezelStyle = .rounded
        contentView.addSubview(presetButton)

        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 65, width: 514, height: 278))
        scrollView.autoresizingMask = [.width, .minYMargin]
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.usesPredominantAxisScrolling = false
        scrollView.horizontalLineScroll = 24
        scrollView.horizontalPageScroll = 10
        scrollView.verticalLineScroll = 24
        scrollView.verticalPageScroll = 10

        tableView = CompetentTableView(frame: NSRect(x: 0, y: 0, width: 512, height: 276))
        tableView.autoresizingMask = [.width, .height]
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = false
        tableView.autosaveTableColumns = false
        tableView.rowHeight = 24
        tableView.rowSizeStyle = .default
        tableView.headerView = nil
        tableView.intercellSpacing = NSSize(width: 17, height: 0)
        tableView.backgroundColor = .controlBackgroundColor
        tableView.gridColor = .gridColor

        let startCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("start"))
        startCol.width = 64
        startCol.minWidth = 10
        startCol.maxWidth = CGFloat.greatestFiniteMagnitude
        startCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let endCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("end"))
        endCol.width = 64
        endCol.minWidth = 10
        endCol.maxWidth = CGFloat.greatestFiniteMagnitude
        endCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let fontCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("font"))
        fontCol.width = 338
        fontCol.minWidth = 10
        fontCol.maxWidth = CGFloat.greatestFiniteMagnitude
        fontCol.resizingMask = [.autoresizingMask, .userResizingMask]

        tableView.addTableColumn(startCol)
        tableView.addTableColumn(endCol)
        tableView.addTableColumn(fontCol)
        scrollView.documentView = tableView
        contentView.addSubview(scrollView)

        addRemove = NSSegmentedControl(images: [NSImage(named: NSImage.addTemplateName)!,
                                                NSImage(named: NSImage.removeTemplateName)!],
                                       trackingMode: .momentary,
                                       target: nil,
                                       action: nil)
        addRemove.frame = NSRect(x: 17, y: 19, width: 71, height: 24)
        addRemove.autoresizingMask = [.maxXMargin, .minYMargin]
        addRemove.setWidth(32, forSegment: 0)
        addRemove.setWidth(32, forSegment: 1)
        addRemove.setTag(0, forSegment: 0)
        addRemove.setTag(1, forSegment: 1)
        contentView.addSubview(addRemove)

        let shareImage = NSImage(systemSymbolName: SFSymbol.squareAndArrowUp.rawValue,
                                 accessibilityDescription: "Export") ?? NSImage()
        let shareButton = NSButton(image: shareImage, target: self, action: #selector(share(_:)))
        shareButton.frame = NSRect(x: 93, y: 21, width: 19, height: 24)
        shareButton.autoresizingMask = [.maxXMargin, .minYMargin]
        shareButton.bezelStyle = .shadowlessSquare
        shareButton.isBordered = false
        shareButton.imagePosition = .imageOnly
        shareButton.imageScaling = .scaleProportionallyUpOrDown
        contentView.addSubview(shareButton)

        let importImage = NSImage(systemSymbolName: SFSymbol.squareAndArrowDown.rawValue,
                                  accessibilityDescription: "Import") ?? NSImage()
        let importButton = NSButton(image: importImage, target: self, action: #selector(importExceptions(_:)))
        importButton.frame = NSRect(x: 115, y: 21, width: 19, height: 24)
        importButton.autoresizingMask = [.maxXMargin, .minYMargin]
        importButton.bezelStyle = .shadowlessSquare
        importButton.isBordered = false
        importButton.imagePosition = .imageOnly
        importButton.imageScaling = .scaleProportionallyUpOrDown
        contentView.addSubview(importButton)

        progressIndicator = NSProgressIndicator(frame: NSRect(x: 141, y: 22, width: 16, height: 16))
        progressIndicator.autoresizingMask = [.maxXMargin, .minYMargin]
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.maxValue = 100
        progressIndicator.isIndeterminate = true
        progressIndicator.isHidden = true
        contentView.addSubview(progressIndicator)

        installNerdBundleButton = NSButton(title: NSLocalizedString("Install Nerd Font Bundle…", comment: "Font editor"),
                                           target: self,
                                           action: #selector(installNerdFontBundle(_:)))
        installNerdBundleButton.frame = NSRect(x: 193, y: 13, width: 190, height: 32)
        installNerdBundleButton.autoresizingMask = [.maxXMargin, .minYMargin]
        installNerdBundleButton.bezelStyle = .rounded
        contentView.addSubview(installNerdBundleButton)

        let cancelButton = NSButton(title: NSLocalizedString("Cancel", comment: "Cancel"),
                                    target: self,
                                    action: #selector(cancel(_:)))
        cancelButton.frame = NSRect(x: 393, y: 13, width: 76, height: 32)
        cancelButton.autoresizingMask = [.maxXMargin, .minYMargin]
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        contentView.addSubview(cancelButton)

        let okButton = NSButton(title: NSLocalizedString("OK", comment: "Confirm"),
                                target: self,
                                action: #selector(ok(_:)))
        okButton.frame = NSRect(x: 481, y: 13, width: 53, height: 32)
        okButton.autoresizingMask = [.maxXMargin, .minYMargin]
        okButton.bezelStyle = .rounded
        okButton.keyEquivalent = "\r"
        contentView.addSubview(okButton)

        editorWindowController = SpecialExceptionEntryEditorWindowController()
        window = panel
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        crud = CRUDTableViewController(tableView: tableView,
                                       addRemove: addRemove,
                                       schema: CRUDSchema(columns: [CRUDColumn(type: .string),
                                                                    CRUDColumn(type: .string),
                                                                    CRUDColumn(type: .string)],
                                                          dataProvider: self))
        crud.delegate = self
        updateEnabled()
    }

    private var nerdBundleInstalled: Bool {
        return config == NerdFontInstaller.config
    }

    private func updateEnabled() {
        installNerdBundleButton.isEnabled = !nerdBundleInstalled
    }

    // MARK: - Actions

    @IBAction func ok(_ sender: AnyObject) {
        window?.sheetParent?.endSheet(window!, returnCode: .OK)
    }

    @IBAction func cancel(_ sender: AnyObject) {
        window?.sheetParent?.endSheet(window!, returnCode: .cancel)
    }

    private let ext = "itse"

    @IBAction func share(_ sender: AnyObject) {
        let panel = iTermModernSavePanel()

        if let uttype = UTType.init(filenameExtension: ext) {
            panel.allowedContentTypes = [uttype]
        }

        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.allowsOtherFileTypes = false
        panel.preferredSSHIdentity = .localhost
        panel.beginWithFallback { [weak self] response, item in
            guard let self else {
                return
            }
            if response == .OK, let item {
                let encoder = JSONEncoder()
                if let data = try? encoder.encode(config) {
                    Task { @MainActor [weak self] in
                        do {
                            try await data.writeTo(saveItem: item)
                            item.revealInFinderIfLocal()
                        } catch {
                            self?.showError(error.localizedDescription,
                                            heading: NSLocalizedString("Export Failed", comment: "Character font export"))
                        }
                    }
                }
            }
        }
    }

    @IBAction func importExceptions(_ sender: AnyObject) {
        let panel = NSOpenPanel()

        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [ext].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            importString(content)
            updateEnabled()
        } catch {
            showError(error.localizedDescription)
            return
        }
    }

    private func importString(_ content: String) {
        guard let newConfig = FontTable.Config(string: content) else {
            showError(NSLocalizedString("This file contains invalid or unsupported character-font rules.", comment: "Character font import"))
            return
        }
        let missing = missingFonts(newConfig)
        guard missing.isEmpty else {
            showError(String(format: NSLocalizedString("You must install the following fonts to use the exceptions in this file:\n\n%@", comment: "Missing fonts"), missing.joined(separator: "\n")))
            return
        }
        var merged = newConfig
        if merged.languageRules.isEmpty && !config.languageRules.isEmpty {
            merged.languageRules = config.languageRules
        }
        crud.undoable {
            config = merged
        }
        crud.reload()
    }

    @IBAction func addPreset(_ sender: NSButton) {
        let menu = NSMenu()
        for (index, preset) in SpecialExceptionRangePreset.menuOrder.enumerated() {
            let item = NSMenuItem(title: preset.title,
                                  action: #selector(addPresetMenuItem(_:)),
                                  keyEquivalent: "")
            item.tag = index
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: sender.bounds.maxY + 4),
                   in: sender)
    }

    @objc
    private func addPresetMenuItem(_ sender: NSMenuItem) {
        let preset = SpecialExceptionRangePreset.menuOrder[sender.tag]
        beginAdd(with: preset.entry) { [weak self] in
            self?.acceptAddPreset()
        }
    }

    private func showError(_ message: String, heading: String = NSLocalizedString("Problem Importing Special Exceptions", comment: "Character font editor")) {
        iTermWarning.show(withTitle: message,
                          actions: [NSLocalizedString("OK", comment: "Confirm")],
                          accessory: nil,
                          identifier: "SpecialExceptionsImportError",
                          silenceable: .kiTermWarningTypePersistent,
                          heading: heading,
                          window: window)
    }

    private func missingFonts(_ config: FontTable.Config) -> [String] {
        return config.entries.compactMap { entry in
            if NSFont(name: entry.fontName, size: 12) == nil {
                return entry.fontName
            }
            return nil
        }
    }

    @IBAction func installNerdFontBundle(_ sender: Any) {
        if !config.entries.isEmpty {
            let selection = iTermWarning.show(withTitle: NSLocalizedString("This will replace existing special exceptions. Continue?", comment: "Character font editor"),
                                              actions: [NSLocalizedString("OK", comment: "Confirm"), NSLocalizedString("Cancel", comment: "Cancel")],
                                              accessory: nil,
                                              identifier: "SpecialExceptionsInstallNerdBundleConfirmation",
                                              silenceable: .kiTermWarningTypePersistent,
                                              heading: NSLocalizedString("Confirm", comment: "Character font editor"),
                                              window: window)
            if selection == .kiTermWarningSelection1 {
                return
            }
        }
        installNerdBundleButton.isHidden = true
        progressIndicator.isHidden = false
        progressIndicator.startAnimation(nil)
        NerdFontInstaller.start(window: window) { [weak self] error in
            defer {
                self?.updateEnabled()
            }
            if let error {
                switch error {
                case .saveDownloadFailed, .downloadFailed, .fontInstallationFailed,
                        .missingRequiredFonts, .unzipFailed:
                    self?.showError(error.localizedDescription)

                case .userDeniedPermission:
                    break
                }
            } else {
                self?.importString(NerdFontInstaller.configString)
            }
            self?.installNerdBundleButton.isHidden = false
            self?.progressIndicator.stopAnimation(nil)
            self?.progressIndicator.isHidden = true
        }
    }
}

extension SpecialExceptionsWindowController: SpecialExceptionEntryEditorWindowControllerDelegate {
    func editorRangeIsValid(range: ClosedRange<Int>) -> Bool {
        var entries = config.entries
        if rowBeingEdited >= 0 {
            entries.remove(at: rowBeingEdited)
        }
        return !entries.anySatisfies {
            $0.closedRange.overlaps(range)
        }
    }
}

extension FontTable.Entry {
    var closedRange: ClosedRange<Int> {
        let beginning = destination ?? start
        return beginning...(beginning + count - 1)
    }
}

extension SpecialExceptionsWindowController: CRUDTableViewControllerDelegate {
    var crudState: FontTable.Config {
        get {
            return config
        }
        set {
            config = newValue
        }
    }

    func crudTableSelectionDidChange(_ sender: CRUDTableViewController<SpecialExceptionsWindowController>, selectedRows: IndexSet) {
    }

    func crudTextFieldDidChange(_ sender: CRUDTableViewController<SpecialExceptionsWindowController>,
                                row: Int,
                                column: Int,
                                newValue: String) {
        defer {
            updateEnabled()
        }
        switch column {
        case 0:
            if let i = Int(newValue) {
                config.entries[row].start = i
            }
        case 1:
            let start = config.entries[row].start
            if let i = Int(newValue), i > start {
                config.entries[row].count = start - i
            }
        case 2:
            config.entries[row].fontName = newValue
        default:
            it_fatalError()
        }
    }

    private var assignedIndexes: IndexSet {
        var result = IndexSet()
        for entry in config.entries {
            result.insert(integersIn: entry.closedRange)
        }
        return result
    }

    func crudDoubleClick(_ sender: CRUDTableViewController<SpecialExceptionsWindowController>, row: Int, column: Int) {
        rowBeingEdited = row
        editorWindowController.delegate = self
        var disallowedIndexes = assignedIndexes
        if row == -1 {
            editorWindowController.disallowedIndexes = disallowedIndexes
            editorWindowController.entry = FontTable.Entry(start: 0, count: 0, fontName: "")
        } else {
            disallowedIndexes.remove(integersIn: config.entries[row].closedRange)
            editorWindowController.disallowedIndexes = disallowedIndexes
            editorWindowController.entry = config.entries[row]
        }

        window?.beginSheet(editorWindowController.window!) { [weak self] status in
            if status == .OK {
                self?.acceptEdit(row: row)
            }
        }
    }

    private func acceptEdit(row: Int) {
        rowBeingEdited = -1
        config.entries[row] = editorWindowController!.entry!
        crud.reload(row: row)
        updateEnabled()
    }
}

extension SpecialExceptionsWindowController: CRUDDataProvider {
    var supportsReorder: Bool { false }
    func reorder(from sourceIndex: Int, to destinationIndex: Int) {}
    var supportsInlineEditing: Bool { false }

    private struct Row: CRUDRow {
        var entry: FontTable.Entry

        func format(column: Int) -> CRUDFormatted {
            switch column {
            case 0:
                return .string(SpecialExceptionEntryEditorWindowController.formatUnicode(entry.closedRange.lowerBound))
            case 1:
                return .string(SpecialExceptionEntryEditorWindowController.formatUnicode(entry.closedRange.upperBound))
            case 2:
                return .string(entry.fontName)
            default:
                it_fatalError()
            }
        }
    }

    var count: Int {
        config.entries.count
    }

    subscript(index: Int) -> CRUDRow {
        get {
            let entry = config.entries[index]
            return Row(entry: entry)
        }
    }

    func delete(_ indexes: IndexSet) {
        config.entries.remove(at: indexes)
        updateEnabled()
    }

    func makeNew(completion: @escaping (Int) -> ()) {
        beginAdd(with: nil) { [weak self] in
            self?.acceptAdd(completion: completion)
        }
    }

    private func acceptAdd(completion: (Int) -> ()) {
        let row = insertEditorEntry()
        completion(row)
        updateEnabled()
    }

    private func acceptAddPreset() {
        let row = insertEditorEntry()
        crud.reload()
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        updateEnabled()
    }

    private func beginAdd(with entry: FontTable.Entry?, completion: @escaping () -> ()) {
        rowBeingEdited = -1
        editorWindowController.entry = entry
        editorWindowController.delegate = self
        editorWindowController.disallowedIndexes = assignedIndexes
        editorWindowController.copyEntryToControls()
        window?.beginSheet(editorWindowController.window!) { status in
            if status == .OK {
                completion()
            }
        }
    }

    @discardableResult
    private func insertEditorEntry() -> Int {
        let entry = editorWindowController!.entry!
        let row = config.entries.insertionIndex {
            $0.closedRange.lowerBound < entry.closedRange.lowerBound
        }
        crud.undoable {
            config.entries.insert(entry, at: row)
        }
        return row
    }
}

extension RandomAccessCollection {
    func insertionIndex(by comparison: (Element) -> Bool) -> Index {
        var currentSlice = self[...]

        while !currentSlice.isEmpty {
            let middle = currentSlice.index(currentSlice.startIndex,
                                            offsetBy: currentSlice.count / 2)
            if comparison(currentSlice[middle]) {
                currentSlice = currentSlice[index(after: middle)...]
            } else {
                currentSlice = currentSlice[..<middle]
            }
        }
        return currentSlice.startIndex
    }
}
