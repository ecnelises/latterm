import AppKit

@objc protocol PTYSessionBackgroundImageTarget: AnyObject {
    var backgroundImagePath: String? { get set }
    var genericScope: iTermVariableScope { get }
    @objc(reallySetBackgroundImagePath:) func displayBackgroundImage(at path: String?)
}

/// Owns the profile's folder rotation and the variable subscriptions for the current path.
@objc final class PTYSessionBackgroundImageSource: NSObject {
    private var rotator: iTermBackgroundImageRotationManager?
    private var expression: iTermSwiftyString?
    private weak var target: PTYSessionBackgroundImageTarget?

    @objc(initWithTarget:)
    init(target: PTYSessionBackgroundImageTarget) {
        self.target = target
    }

    @objc var path: String? {
        get { expression?.swiftyString }
        set {
            DLog("setBackgroundImagePath: \(d(newValue))")
            expression?.invalidate()
            expression = nil
            guard let newValue else {
                target?.displayBackgroundImage(at: nil)
                return
            }
            expression = iTermSwiftyString(string: newValue, scope: target?.genericScope, sideEffectsAllowed: false) {
                [weak self] value, error in
                if error == nil { self?.target?.displayBackgroundImage(at: value as? String) }
                return value
            }
        }
    }

    @objc(applyProfile:)
    func apply(profile: [AnyHashable: Any]) {
        let raw = iTermProfilePreferences.unsignedInteger(forKey: KEY_BACKGROUND_IMAGE_SOURCE_MODE, inProfile: profile)
        switch iTermBackgroundImageSourceMode(rawValue: raw) {
        case .singleImage:
            observe(nil)
            target?.backgroundImagePath = profile[KEY_BACKGROUND_IMAGE_LOCATION] as? String
        case .folderRotation:
            let folder = iTermProfilePreferences.string(forKey: KEY_BACKGROUND_IMAGE_FOLDER_LOCATION, inProfile: profile)
            guard let folder, !folder.isEmpty else {
                observe(nil)
                target?.backgroundImagePath = nil
                return
            }
            let interval = iTermProfilePreferences.integer(forKey: KEY_BACKGROUND_IMAGE_FOLDER_INTERVAL, inProfile: profile)
            let next = iTermBackgroundImageRotationManager.sharedRotator(forFolder: folder, interval: TimeInterval(interval))
            observe(next)
            target?.backgroundImagePath = next.currentImage
        default:
            break
        }
    }

    @objc func stopObservingRotation() {
        if let rotator {
            NotificationCenter.default.removeObserver(self, name: iTermBackgroundImageRotationManager.didChangeNotification, object: rotator)
        }
    }

    private func observe(_ next: iTermBackgroundImageRotationManager?) {
        guard rotator !== next else { return }
        stopObservingRotation()
        rotator = next
        if let next {
            NotificationCenter.default.addObserver(self, selector: #selector(imageChanged(_:)),
                                                   name: iTermBackgroundImageRotationManager.didChangeNotification, object: next)
        }
    }

    @objc private func imageChanged(_ notification: Notification) {
        guard let sender = notification.object as? iTermBackgroundImageRotationManager, sender === rotator else { return }
        target?.backgroundImagePath = sender.currentImage
    }
}
