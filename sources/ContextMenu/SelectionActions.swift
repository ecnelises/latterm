import AppKit

/// Only invoked by a menu request or an explicit inspection. Keep the selection
/// snapshot independent of subsequent terminal output or filter changes.
@MainActor
@objc(LattermSelectionActions)
final class SelectionActions: NSObject {
    @objc static let terminal = SelectionActions()
    private(set) weak var popover: NSPopover?

    private enum Detail {
        case json(SelectionJSON)
        case url(SelectionURL)
        case log(SelectionLogTimeline)
    }

    private final class Snapshot {
        weak var view: NSView?
        let anchor: NSRect
        let detail: Detail

        init(_ view: NSView, _ anchor: NSRect, _ detail: Detail) {
            self.view = view
            self.anchor = anchor
            self.detail = detail
        }
    }

    @objc(itemsForText:event:inView:target:action:)
    func terminalItems(_ text: String, event: NSEvent?, in view: NSView,
                       target: AnyObject, action: Selector) -> [NSMenuItem] {
        guard let terminal = view as? PTYTextView, terminal.delegate?.textViewPasswordInput() != true else { return [] }
        let anchor = event.map {
            NSRect(origin: view.convert($0.locationInWindow, from: nil), size: NSSize(width: 1, height: 1))
        } ?? view.visibleRect
        return items(for: text, in: view, anchor: anchor, target: target, action: action)
    }

    func items(for text: String, in view: NSView, anchor: NSRect,
               target: AnyObject, action: Selector) -> [NSMenuItem] {
        guard text.utf8.count <= 32768, let first = text.first(where: { !$0.isWhitespace }) else { return [] }
        func inspect(_ title: String, _ detail: Detail) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(showDetail(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Snapshot(view, anchor, detail)
            return item
        }
        if (first == "{" || first == "["), let json = SelectionJSON(text) {
            return [inspect(NSLocalizedString("Inspect JSON", comment: "Terminal selection"), .json(json))]
        }
        if (first == "h" || first == "H"), let url = SelectionURL(text) {
            return [inspect(NSLocalizedString("Inspect URL", comment: "Terminal selection"), .url(url))]
        }

        var results = [NSMenuItem]()
        let multiline = text.contains(where: \.isNewline)
        let log = multiline && (first.isNumber || first == "[") ? SelectionLogTimeline(text) : nil
        if let log {
            let item = inspect(NSLocalizedString("Log Timeline", comment: "Terminal selection"), .log(log))
            item.subtitle = String(format: NSLocalizedString("Elapsed %@  ·  Longest gap %@", comment: "Log timeline"),
                                   SelectionLogTimeline.duration(log.elapsed),
                                   SelectionLogTimeline.duration(log.entries[log.longest].gap))
            results.append(item)
        }
        if multiline, let table = SelectionTable(text) {
            results.append(SelectionTableMenu.item(for: table, target: target, action: action))
        }
        if log == nil, (first.isNumber || "+-.".contains(first)),
           let stats = SelectionStatistics(text) {
            let title = String(format: NSLocalizedString("Statistics for %ld values", comment: "Selection menu"),
                               stats.samples.count)
            results.append(SelectionStatisticsMenu.item(for: stats, title: title, target: target, action: action))
        }
        guard results.count > 1 else { return results }
        let title = NSLocalizedString("More Selection Actions", comment: "Overlapping selection formats")
        let more = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        more.submenu = NSMenu(title: title)
        for item in results.dropFirst() { more.submenu?.addItem(item) }
        return [results[0], more]
    }

    @objc private func showDetail(_ sender: NSMenuItem) {
        guard let snapshot = sender.representedObject as? Snapshot, let view = snapshot.view,
              view.window != nil, (view as? PTYTextView)?.delegate?.textViewPasswordInput() != true else { return }
        popover?.close()
        let controller = NSViewController()
        let focus: NSView
        switch snapshot.detail {
        case .json(let json):
            let content = SelectionJSONView(json)
            controller.view = content
            focus = content.search
        case .url(let url):
            let content = SelectionURLView(url)
            controller.view = content
            focus = content.table
        case .log(let log):
            let content = LogTimelineView(log)
            controller.view = content
            focus = content.table
        }
        let panel = NSPopover()
        panel.behavior = .transient
        panel.contentViewController = controller
        panel.show(relativeTo: snapshot.anchor, of: view, preferredEdge: .maxY)
        popover = panel
        focus.window?.makeFirstResponder(focus)
    }
}
