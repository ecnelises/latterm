import AppKit

/// A local split can outlive a tab selection, a layout lock or the target
/// itself. Revalidate the actual target when directory resolution finishes.
extension PseudoTerminal {
    typealias SplitReply = (PTYSession?, Bool) -> Void

    @objc(beginLocalSplitVertically:before:profile:target:completion:ready:)
    func beginLocalSplit(vertically: Bool, before: Bool, profile: [AnyHashable: Any]?,
                         target: PTYSession?, completion: SplitReply?, ready: SplitReply?) {
        func failed() {
            ready?(nil, false)
            completion?(nil, false)
        }
        guard let target, let profile, splitTargetTab(for: target) != nil,
              iTermSessionLauncher.profileIsWellFormed(profile) else { return failed() }

        var resolved = false
        let identity = (profile as NSDictionary).sshIdentity
        target.initialDirectoryForNewSession(sshIdentity: identity) { [weak self, weak target] directory in
            guard !resolved else { return }
            resolved = true
            guard let self, let target, let tab = self.splitTargetTab(for: target),
                  let factory = self.sessionFactory else { return failed() }
            let scale = self.window?.screen?.backingScaleFactor ?? self.window?.backingScaleFactor ?? 1
            let minimum = TerminalWindowSizeHelper.minimumPaneSize(profile: profile, scale: scale)
            guard tab.canSplitVertically(vertically, with: minimum) else {
                NSSound.beep()
                return failed()
            }
            let selected = Self.splitProfile(profile, target: target)
            let child = factory.newSession(withProfile: selected, parent: target)
            self.splitVertically(vertically, before: before, adding: child, targetSession: target, performSetup: true)
            var rejected = false
            factory.launchSession(child, objectType: .paneObject, in: self,
                                  previousDirectory: directory, environment: [:],
                                  ready: { [weak self, weak task = child.shell] ok in
                guard !ok else { return }
                rejected = true
                guard let task, task === child.shell, !child.exited else { return }
                RLog("Split launch failed")
                child.terminate()
                self?.tab(for: child)?.remove(child)
            }, completion: ready)
            completion?(rejected ? nil : child, !rejected)
        }
    }

    private func splitTargetTab(for session: PTYSession) -> PTYTab? {
        guard !layoutLocked, !inInstantReplay(), !session.isTmuxClient,
              let tab = tab(for: session), tabs()?.contains(tab) == true,
              tab.sessions()?.contains(where: { $0 === session }) == true else { return nil }
        return tab
    }

    // Divorced profiles belong to exactly one live session. Keep the
    // original shared GUID for the split's later override bookkeeping.
    private static func splitProfile(_ profile: [AnyHashable: Any], target: PTYSession) -> [AnyHashable: Any] {
        guard let guid = profile[KEY_GUID] as? String, let model = ProfileModel.sessionsInstance(),
              model.bookmark(withGuid: guid) != nil else { return profile }
        var copy = profile
        copy[KEY_GUID] = ProfileModel.freshGuid()
        copy[KEY_ORIGINAL_GUID] = target.originalProfile?[KEY_GUID]
        model.addBookmark(copy)
        return copy
    }
}
