import Foundation

/// The terminal can save named sets of Touch Bar labels and restore them through an arrangement.
@objc final class PTYSessionKeyLabels: NSObject {
    private struct Frame {
        let name: String
        let labels: [String: String]

        init(name: String, labels: [String: String]) {
            self.name = name
            self.labels = labels
        }

        init(archive: NSDictionary) {
            name = archive["name"] as? String ?? ""
            labels = archive["map"] as? [String: String] ?? [:]
        }

        var archive: [String: Any] { ["name": name, "map": labels] }
    }

    @objc private(set) var labels: [String: String]?
    @objc private(set) var statusChangedAbsLine: Int64 = -1
    private var stack: [Frame]?

    @objc(setLabel:forKey:cursorLine:)
    func set(label: String?, for key: String, cursorLine: () -> Int64) {
        if labels == nil { labels = [:] }
        let previous = labels?[key]
        if let label, !label.isEmpty { labels?[key] = label } else { labels?.removeValue(forKey: key) }
        if key == "status" && (previous == nil || previous != label) { statusChangedAbsLine = cursorLine() }
    }

    @objc(push:)
    func push(_ name: String) -> Bool {
        guard let labels else { return false }
        if stack == nil { stack = [] }
        stack?.append(Frame(name: name, labels: labels))
        if !name.hasPrefix(".") { self.labels = [:] }
        return true
    }

    @objc(pop:)
    func pop(_ name: String) {
        while let saved = stack?.popLast() {
            if name.isEmpty || saved.name == name {
                labels = saved.labels
                return
            }
        }
        labels = nil
    }

    @objc(encodeInto:)
    func encode(into encoder: iTermEncoderAdapter) {
        encoder.setObject(labels ?? [:], forKey: "Key Labels")
        encoder.setObject(stack?.map { $0.archive }, forKey: "Key Labels Stack")
    }

    @objc(restoreFrom:updateStatusLine:cursorLine:)
    func restore(from arrangement: NSDictionary, updateStatusLine: Bool, cursorLine: () -> Int64) {
        guard let raw = arrangement["Key Labels"] else { return }
        if let saved = raw as? NSDictionary, saved.count > 0 {
            if labels == nil { labels = [:] }
            for (rawKey, rawValue) in saved {
                guard let key = rawKey as? String, let value = rawValue as? String, !value.isEmpty else { continue }
                labels?[key] = value
                if key == "status" && updateStatusLine { statusChangedAbsLine = cursorLine() }
            }
        }
        if let frames = arrangement["Key Labels Stack"] as? [NSDictionary] {
            stack = frames.map(Frame.init(archive:))
        }
    }
}
