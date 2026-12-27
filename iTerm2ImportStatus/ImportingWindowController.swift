//
//  ImportingWindowController.swift
//  iTerm2ImportStatus
//
//  Created by George Nachman on 5/6/23.
//

import AppKit

@objc
class ImportingWindowController: NSWindowController {
    private let status = NSTextField(labelWithString: "Status")
    private let progressIndicator = NSProgressIndicator()

    var cancelCallback: (() -> ())?

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 100),
            styleMask: [.titled, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Importing…"
        window.allowsToolTipsWhenApplicationIsInactive = false
        window.autorecalculatesKeyViewLoop = false
        window.isRestorable = false
        window.isReleasedWhenClosed = false

        self.init(window: window)
        configureContentView(in: window)
    }

    private func configureContentView(in window: NSWindow) {
        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 100))
        contentView.wantsLayer = true
        window.contentView = contentView

        let iconView = NSImageView(frame: NSRect(x: 15, y: 15, width: 70, height: 70))
        iconView.image = NSImage(named: NSImage.applicationIconName) ?? NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyDown
        iconView.refusesFirstResponder = true
        iconView.autoresizingMask = [.maxXMargin, .minYMargin]
        contentView.addSubview(iconView)

        progressIndicator.frame = NSRect(x: 173, y: 64, width: 16, height: 16)
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.isIndeterminate = true
        progressIndicator.maxValue = 100
        progressIndicator.autoresizingMask = [.maxXMargin, .minYMargin]
        progressIndicator.startAnimation(nil)
        contentView.addSubview(progressIndicator)

        let titleField = NSTextField(labelWithString: "Importing settings and data…")
        titleField.frame = NSRect(x: 195, y: 64, width: 182, height: 16)
        titleField.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        titleField.textColor = .labelColor
        titleField.lineBreakMode = .byClipping
        titleField.autoresizingMask = [.maxXMargin, .minYMargin]
        contentView.addSubview(titleField)

        status.frame = NSRect(x: 86, y: 31, width: 376, height: 16)
        status.alignment = .center
        status.lineBreakMode = .byTruncatingTail
        status.textColor = .labelColor
        status.autoresizingMask = [.width, .minYMargin]
        contentView.addSubview(status)
    }

    func setStatus(_ string: String) {
        status.stringValue = string
    }
}

