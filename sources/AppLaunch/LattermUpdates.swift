import AppKit

/// The aozy.app feed is metadata only. Never open a URL supplied by a feed.
struct LattermRelease: Decodable, Sendable {
    static let identifier = "com.ecnelises.latterm"
    private static let base = URL(string: "https://aozy.app/downloads/com.ecnelises.latterm/")!
    static let feed = base.appendingPathComponent("latest.json")
    static let byteLimit = 4096

    let bundleID: String
    let version: String
    let build: Int
    let minimumOS: String
    let sha256: String

    enum Offer: Equatable {
        case current
        case incompatible(String)
        case available(version: String, download: URL)
    }

    static func offer(from data: Data, installed: String, system: OperatingSystemVersion) throws -> Offer {
        guard data.count <= byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
        let release = try JSONDecoder().decode(Self.self, from: data)
        let versionPattern = #/[0-9]{2}\.([1-9]|1[0-2])\.(0|[1-9][0-9]{0,3})/#
        guard release.bundleID == identifier, release.build > 0,
              installed.wholeMatch(of: versionPattern) != nil,
              release.version.wholeMatch(of: versionPattern) != nil,
              release.sha256.wholeMatch(of: #/[a-f0-9]{64}/#) != nil,
              release.minimumOS.wholeMatch(of: #/[1-9][0-9]{0,2}\.[0-9]{1,3}(\.[0-9]{1,3})?/#) != nil else {
            throw URLError(.cannotParseResponse)
        }
        // Latterm's bundle versions are dotted. The feed's integer build is
        // part of the distribution filename, not a replacement for them.
        guard iTermVersionComparator.compareVersion(release.version, toVersion: installed) == .orderedDescending else {
            return .current
        }
        let os = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        guard iTermVersionComparator.compareVersion(os, toVersion: release.minimumOS) != .orderedAscending else {
            return .incompatible(release.minimumOS)
        }
        let url = base.appendingPathComponent("\(release.version)-\(release.build).zip")
        return .available(version: release.version, download: url)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func fetch() async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 15
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: feed, delegate: NoRedirect())
        guard response.url == feed, (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}

@MainActor
final class LattermUpdates: NSObject {
    @objc static let shared = LattermUpdates(defaults: iTermUserDefaults.userDefaults())
    private let defaults: UserDefaults
    private let load: () async throws -> Data
    private enum Key {
        static let enabled = "NoSyncLattermAutomaticUpdateChecks"
        static let lastCheck = "NoSyncLattermLastUpdateCheck"
        static let skipped = "NoSyncLattermSkippedVersion"
    }
    private var timer: Timer?
    private var pending: LattermRelease.Offer?
    @objc private(set) var checking = false

    init(defaults: UserDefaults, load: @escaping () async throws -> Data = LattermRelease.fetch) {
        self.defaults = defaults
        self.load = load
    }

    @objc var automatic: Bool {
        get { defaults.bool(forKey: Key.enabled) }
        set {
            defaults.set(newValue, forKey: Key.enabled)
            if !newValue {
                timer?.invalidate()
                timer = nil
                pending = nil
            }
        }
    }

    @objc func toggleAutomatic() {
        automatic.toggle()
        if automatic { becameActive() }
    }

    @objc func becameActive() {
        guard automatic else { return }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.becameActive() }
            }
        }
        guard NSApp.isActive, NSApp.modalWindow == nil, NSApp.keyWindow?.attachedSheet == nil else { return }
        if let pending {
            self.pending = nil
            present(pending, manual: false)
        } else {
            request(manual: false)
        }
    }

    @objc func checkManually() { request(manual: true) }

    private func request(manual: Bool) {
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        Task {
            do {
                if let offer = try await check(manual: manual, installed: installed, now: Date()) {
                    present(offer, manual: manual)
                }
            } catch {
                DLog("Latterm update check failed: \(error)")
                guard manual else { return }
                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Couldn’t check for updates.", comment: "")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    func check(manual: Bool, installed: String, now: Date) async throws -> LattermRelease.Offer? {
        guard !checking else { return nil }
        if !manual {
            guard automatic else { return nil }
            if let last = defaults.object(forKey: Key.lastCheck) as? Date,
               (0..<86_400).contains(now.timeIntervalSince(last)) { return nil }
        }
        checking = true
        defer { checking = false }
        // Throttle failed background attempts too, including when offline.
        defaults.set(now, forKey: Key.lastCheck)
        let data = try await load()
        let offer = try LattermRelease.offer(from: data, installed: installed,
                                              system: ProcessInfo.processInfo.operatingSystemVersion)
        if manual {
            pending = nil
            return offer
        }
        guard automatic, case .available(let version, _) = offer,
              defaults.string(forKey: Key.skipped) != version else { return nil }
        return offer
    }

    func skip(_ version: String) {
        defaults.set(version, forKey: Key.skipped)
    }

    private func present(_ offer: LattermRelease.Offer, manual: Bool) {
        if !manual && (!NSApp.isActive || NSApp.modalWindow != nil || NSApp.keyWindow?.attachedSheet != nil) {
            pending = offer
            return
        }
        let alert = NSAlert()
        switch offer {
        case .current:
            alert.messageText = NSLocalizedString("Latterm is up to date.", comment: "")
        case .incompatible(let minimum):
            alert.messageText = String(format: NSLocalizedString("This update requires macOS %@ or later.", comment: ""), minimum)
        case .available(let version, let url):
            alert.messageText = String(format: NSLocalizedString("Latterm %@ is available.", comment: ""), version)
            alert.informativeText = NSLocalizedString("Download the ZIP from aozy.app and replace Latterm when you’re ready to quit.", comment: "")
            let download = alert.addButton(withTitle: NSLocalizedString("Download ZIP", comment: ""))
            let later = alert.addButton(withTitle: NSLocalizedString("Later", comment: ""))
            if !manual {
                download.keyEquivalent = ""
                later.keyEquivalent = "\r"
                alert.addButton(withTitle: NSLocalizedString("Skip This Version", comment: ""))
            }
            let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                if response == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(url)
                } else if response == .alertThirdButtonReturn {
                    self?.skip(version)
                }
            }
            if let window = NSApp.keyWindow, window.attachedSheet == nil {
                alert.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(alert.runModal())
            }
            return
        }
        alert.runModal()
    }
}
