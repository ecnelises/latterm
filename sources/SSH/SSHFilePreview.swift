import QuickLookUI

/// One Space-key request. Keep downloaded files separate even when search results
/// contain files with the same name from different hosts or directories.
@MainActor
final class SSHFilePreview {
    enum Source {
        case local(URL)
        case remote(name: String, download: @MainActor (URL, Cancellation) async throws -> Void)
    }

    private var directories: [URL] = []
    private var transfers: [(Task<URL?, Never>, Cancellation)] = []
    private var cancelled = false
    private(set) var controller: QuickLookController?

    deinit {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func cancel() {
        cancelled = true
        for (task, token) in transfers {
            task.cancel()
            token.cancel()
        }
        controller?.close()
        controller = nil
    }

    /// Start transfers together, then consume their results in selection order.
    func load(_ sources: [Source], from sourceRect: NSRect) async {
        guard !cancelled else { return }
        for source in sources {
            let token = Cancellation()
            let task = Task<URL?, Never> { @MainActor [weak self] in
                guard !Task.isCancelled else { return nil }
                let url: URL
                switch source {
                case .local(let local):
                    guard local.isFileURL else { return nil }
                    url = local
                case .remote(let name, let download):
                    do {
                        guard let destination = try self?.destination(for: name) else { return nil }
                        url = destination
                        try await download(url, token)
                    } catch {
                        DLog("Quick Look download failed: \(error)")
                        return nil
                    }
                }
                var isDirectory: ObjCBool = false
                guard !Task.isCancelled, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                      !isDirectory.boolValue else { return nil }
                return url
            }
            transfers.append((task, token))
        }
        var urls = [URL]()
        for (task, _) in transfers {
            if let url = await task.value { urls.append(url) }
        }
        transfers.removeAll()
        guard !cancelled else { return }
        controller = QuickLookController(urls: urls, sourceRect: sourceRect)
    }

    private func destination(for name: String) throws -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("latterm-preview-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        directories.append(directory)
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    static func sourceFrame(for outline: NSOutlineView) -> NSRect {
        guard let window = outline.window else { return .zero }
        let visible = outline.visibleRect
        var rows = NSRect.null
        for row in outline.selectedRowIndexes {
            rows = rows.union(outline.rect(ofRow: row).intersection(visible))
        }
        var frame = window.convertToScreen(outline.convert(rows.isEmpty ? visible : rows, to: nil))
        frame.size.width = min(frame.width, frame.height)
        return frame
    }
}
