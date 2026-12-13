import QuickLookUI

/// The responder owns a preview request. Quick Look has one shared panel whose
/// delegate and data source are unretained, so keep its current request alive
/// until both references have been replaced or cleared.
@MainActor
@objc(iTermQuickLookController)
final class QuickLookController: NSObject, @MainActor QLPreviewPanelDataSource, @MainActor QLPreviewPanelDelegate {
    private static var active: QuickLookController?
    private weak var owner: AnyObject?
    private let urls: [URL]
    private let sourceRect: NSRect
    private var temporaryFile: URL?
    var onDetach: (() -> Void)?

    @objc(initWithURLs:sourceRect:)
    init?(urls: [URL], sourceRect: NSRect) {
        guard !urls.isEmpty else { return nil }
        self.urls = urls
        self.sourceRect = sourceRect
    }

    @objc(initWithImage:sourceRect:)
    convenience init?(image: iTermImageInfoReading, sourceRect: NSRect) {
        guard let path = image.nameForNewSavedTempFile else { return nil }
        let url = URL(fileURLWithPath: path)
        self.init(urls: [url], sourceRect: sourceRect)
        temporaryFile = url
    }

    deinit {
        if let temporaryFile { unlink(temporaryFile.path) }
    }

    private static var existingPanel: QLPreviewPanel? {
        QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared() : nil
    }

    static func origin(for size: NSSize, near source: NSRect, in bounds: NSRect) -> NSPoint {
        NSPoint(x: max(bounds.minX, min(source.midX - size.width / 2, bounds.maxX - size.width)),
                y: max(bounds.minY, min(source.midY - size.height / 2, bounds.maxY - size.height)))
    }

    @objc(showForController:)
    func show(for controller: AnyObject) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.currentController as AnyObject? === controller {
            attach(to: panel, owner: controller)
        } else {
            panel.updateController()
        }
        if !panel.isVisible, !sourceRect.isEmpty,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: sourceRect.midX, y: sourceRect.midY)) }) {
            panel.setFrameOrigin(Self.origin(for: panel.frame.size, near: sourceRect, in: screen.visibleFrame))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    @objc(attachToPanel:owner:)
    func attach(to panel: QLPreviewPanel, owner: AnyObject) {
        self.owner = owner
        panel.delegate = self
        panel.dataSource = self
        Self.active = self
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    @objc(endControlOfPanel:owner:)
    static func endControl(of panel: QLPreviewPanel, owner: AnyObject) {
        guard let active, active.owner === owner else { return }
        active.detach(from: panel)
    }

    private func detach(from panel: QLPreviewPanel) {
        if panel.dataSource as AnyObject? === self { panel.dataSource = nil }
        if panel.delegate as AnyObject? === self { panel.delegate = nil }
        if Self.active === self { Self.active = nil }
        owner = nil
        let completion = onDetach
        onDetach = nil
        completion?()
    }

    @objc(updateForWindow:controller:)
    static func update(for window: AnyObject, controller: QuickLookController?) {
        guard let panel = existingPanel, let active, active.owner === window,
              panel.delegate as AnyObject? === active else { return }
        if let controller {
            if active !== controller { controller.attach(to: panel, owner: window) }
        } else {
            active.close()
        }
    }

    @objc static func dismissSharedPanel() {
        active?.close()
    }

    @objc func close() {
        guard Self.active === self, let panel = Self.existingPanel else { return }
        if panel.isVisible, panel.delegate as AnyObject? === self { panel.orderOut(nil) }
        detach(from: panel)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard urls.indices.contains(index) else { return nil }
        return urls[index] as QLPreviewItem
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1b}" else { return false }
        close()
        return true
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        sourceRect
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: QLPreviewItem!,
                      contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        guard let url = item?.previewItemURL, url.isFileURL else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
