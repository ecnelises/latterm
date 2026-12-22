import Foundation

/// The complete value of an OSC 8 hyperlink. Identifier and target distinguish
/// adjacent links even when their addresses are identical.
@objc(iTermURL) public final class iTermURL: NSObject {
    @objc public let url: URL
    @objc public let identifier: String?
    @objc public let target: String?

    public init(url: URL, identifier: String?, target: String?) {
        self.url = url
        self.identifier = identifier
        self.target = target
    }

    @objc(urlWithURL:identifier:target:)
    static func make(url: URL, identifier: String?, target: String?) -> iTermURL {
        iTermURL(url: url, identifier: identifier, target: target)
    }

    @objc(urlWithData:code:)
    static func decode(_ data: Data?, code: Int32) -> iTermURL? {
        iTermURL(data: data, code: code)
    }

    public convenience init?(data: Data?, code: Int32) {
        if let data, !data.isEmpty {
            let decoder = iTermTLVDecoder(data: data)
            guard let bytes = decoder.decodeData(),
                  let string = String(data: bytes, encoding: .utf8),
                  let url = URL(string: string) else { return nil }
            func optionalField() -> String? {
                guard let field = decoder.decodeData(), !field.isEmpty else { return nil }
                return String(data: field, encoding: .utf8)
            }
            self.init(url: url, identifier: optionalField(), target: optionalField())
        } else {
            // Pre-v3 scrollback stored one integer in each cell. Resolve it
            // against the same restored table for all three fields.
            guard code != 0 && code != -1 else { return nil }
            let key = UInt32(bitPattern: code)
            let store = iTermURLStore.sharedInstance()
            objc_sync_enter(store)
            defer { objc_sync_exit(store) }
            guard let url = store.url(forCode: key) else { return nil }
            self.init(url: url, identifier: store.param(withKey: "id", forCode: key),
                      target: store.param(withKey: "target", forCode: key))
        }
    }

    @objc public var data: Data {
        let encoder = iTermTLVEncoder()
        encoder.encodeData(Data(url.absoluteString.utf8))
        encoder.encodeData(Data((identifier ?? "").utf8))
        encoder.encodeData(Data((target ?? "").utf8))
        return encoder.data
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? iTermURL else { return false }
        return self === other ||
            (url == other.url && identifier == other.identifier && target == other.target)
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(url)
        hasher.combine(identifier)
        hasher.combine(target)
        return hasher.finalize()
    }
}
