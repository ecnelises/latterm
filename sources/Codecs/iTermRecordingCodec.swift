import AppKit
import UniformTypeIdentifiers

// Recordings use a gzip-compressed keyed archive with a custom root key.
// The outer version describes the envelope, the inner version belongs to DVR.
struct TerminalRecording {
    enum Failure: LocalizedError {
        case compression, archive, version, missingFields

        var errorDescription: String? {
            switch self {
            case .compression: return "The recording could not be compressed or decompressed."
            case .archive: return "The recording archive could not be read."
            case .version: return "This version of Latterm does not support the recording’s format."
            case .missingFields: return "This recording could not be loaded because it is missing critical information."
            }
        }
    }

    let dvr: [AnyHashable: Any]
    let profile: [String: Any]

    init(dvr: [AnyHashable: Any], profile: [AnyHashable: Any]) {
        self.dvr = dvr
        // Only drawing settings need to travel with a recording, in either direction.
        self.profile = iTermRecordingProfileSanitizer.sanitizedProfile(profile)
    }

    init(data: Data) throws {
        guard let bytes = (data as NSData).gunzippedData() else { throw Failure.compression }
        let decoder = try NSKeyedUnarchiver(forReadingFrom: bytes)
        defer { decoder.finishDecoding() }
        let classes: [AnyClass] = [NSDictionary.self, NSArray.self, NSString.self,
                                   NSNumber.self, NSData.self, NSDate.self, NSNull.self]
        guard let root = decoder.decodeObject(of: classes, forKey: "object") as? [String: Any],
              decoder.error == nil else { throw Failure.archive }
        guard let version = root["version"] as? NSNumber,
              [1, 2, 3, 4].contains(version) else { throw Failure.version }
        guard let dvr = root["dvr"] as? [AnyHashable: Any],
              let profile = root["profile"] as? [AnyHashable: Any] else { throw Failure.missingFields }
        self.init(dvr: dvr, profile: profile)
    }

    func encoded() throws -> Data {
        let encoder = NSKeyedArchiver(requiringSecureCoding: true)
        encoder.encode(["version": 4, "dvr": dvr, "profile": profile] as NSDictionary, forKey: "object")
        encoder.finishEncoding()
        guard let data = (encoder.encodedData as NSData).gzippedData() else { throw Failure.compression }
        return data
    }
}

@MainActor
@objc(iTermRecordingCodec)
final class iTermRecordingCodec: NSObject {
    private static func warn(_ message: String, heading: String, identifier: String) {
        _ = iTermWarning.show(withTitle: message, actions: ["OK"], accessory: nil,
                              identifier: identifier, silenceable: .kiTermWarningTypePersistent,
                              heading: heading, window: nil)
    }

    @objc static func loadRecording() {
        let panel = iTermOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "itr") ?? .data]
        panel.preferredSSHIdentity = .localhost
        panel.beginWithFallback { response, urls in
            guard response == .OK, let url = urls?.first else { return }
            loadRecording(url)
        }
    }

    @objc(loadRecording:)
    static func loadRecording(_ url: URL) {
        do {
            let recording = try TerminalRecording(data: Data(contentsOf: url))
            guard iTermSessionLauncher.profileIsWellFormed(recording.profile) else { return }
            let launcher = iTermSessionLauncher(profile: recording.profile, windowController: nil)
            launcher.makeSession = { profile, terminal, complete in
                guard let session = PTYSession(synthetic: true) else { return complete(nil) }
                session.profile = profile
                guard session.screen.dvr?.load(recording.dvr) == true else {
                    warn("The recording could not be loaded. It might be corrupted.",
                         heading: "Error Loading Recording", identifier: "NoSyncCouldNotLoadRecording")
                    return complete(nil)
                }
                terminal.setupSession(session, with: nil)
                terminal.insert(session, at: 0)
                DispatchQueue.main.async { terminal.replay(session) }
                complete(session)
            }
            launcher.launch(completion: nil)
        } catch {
            warn(error.localizedDescription, heading: "Can’t Load Recording", identifier: "RecordingMalformed")
        }
    }

    @objc(exportRecording:window:)
    static func exportRecording(_ session: PTYSession, window: NSWindow?) {
        guard let dvr = session.screen.dvr else { return }
        exportRecording(session, from: dvr.firstTimeStamp, to: dvr.lastTimeStamp, window: window)
    }

    @objc(exportRecording:from:to:window:)
    static func exportRecording(_ session: PTYSession, from start: Int64, to end: Int64, window: NSWindow?) {
        SavePanel.showExport(identifier: "ExportRecording", filename: "Recording", extension: "itr", window: window) { panel in
            guard let item = panel?.item else { return }
            guard let frames = session.screen.dvr?.dictionaryValue(from: start, to: end) else {
                warn("Error encoding recording.", heading: "The recording could not be saved.", identifier: "ErrorSavingRecording")
                return
            }
            let recording = TerminalRecording(dvr: frames, profile: session.profile ?? [:])
            Task {
                do {
                    let data = try recording.encoded()
                    try await data.writeTo(saveItem: item)
                } catch {
                    warn(error.localizedDescription, heading: "The recording could not be saved.", identifier: "ErrorSavingRecording")
                }
            }
        }
    }
}
