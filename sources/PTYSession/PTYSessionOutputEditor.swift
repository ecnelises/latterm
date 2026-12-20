import AppKit

extension PTYSession {
    /// Resolve a diagnostic against the directory recorded for that command.
    /// The active prompt can belong to a different directory by the time the
    /// user opens the browser. Its caller also excludes remote snapshots.
    @MainActor
    func openCommandOutputLocation(_ path: String, line: Int, column: Int?, directory: String?) -> Bool {
        guard line > 0, (column ?? 1) > 0,
              let file = Self.commandOutputFile(path, directory: directory),
              let editor = textview?.semanticHistoryController else { return false }
        return editor.openDiagnosticFile(file, line: String(line), column: column.map(String.init))
    }

    static func commandOutputFile(_ path: String, directory: String?) -> String? {
        guard !path.isEmpty, !path.contains("://"), !path.hasPrefix("//"),
              path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let fullPath: String
        if path.hasPrefix("/") {
            fullPath = path
        } else if path.hasPrefix("~/") {
            fullPath = (path as NSString).expandingTildeInPath
        } else {
            guard let directory, directory.hasPrefix("/"), !directory.hasPrefix("//"),
                  directory.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            fullPath = (directory as NSString).appendingPathComponent(path)
        }

        let manager = FileManager.default
        let ignored = iTermAdvancedSettingsModel.pathsToIgnore()?.components(separatedBy: ",") ?? []
        guard manager.fileIsLocal(fullPath, additionalNetworkPaths: ignored, allowNetworkMounts: false) else {
            return nil
        }
        let url = URL(fileURLWithPath: fullPath).resolvingSymlinksInPath()
        guard !manager.fileHasForbiddenPrefix(url.path, additionalNetworkPaths: ignored),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey]),
              values.isRegularFile == true, values.volumeIsLocal == true,
              manager.isReadableFile(atPath: url.path) else { return nil }
        return url.path
    }
}
