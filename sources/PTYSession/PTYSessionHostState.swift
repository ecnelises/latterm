//
//  PTYSessionHostState.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/15/24.
//

import Foundation

struct PTYSessionHostState {
    fileprivate let remoteHost: VT100RemoteHostReading?
    let keyMappingMode: iTermKeyMappingMode
    let iconName: String?
    let windowName: String?

    func titlesDiffer(iconName: String?, windowName: String?) -> Bool {
        return !((self.iconName ?? "") as NSString).isEqual(to: iconName ?? "") ||
            !((self.windowName ?? "") as NSString).isEqual(to: windowName ?? "")
    }
}

@objc final class PTYSessionHostHistory: NSObject {
    private var stack = [PTYSessionHostState]()

    func transition(to destination: VT100RemoteHostReading?, leaving host: VT100RemoteHostReading?,
                    keyMappingMode: iTermKeyMappingMode, iconName: String?,
                    windowName: String?) -> PTYSessionHostState? {
        if let index = stack.firstIndex(where: {
            $0.remoteHost === destination || $0.remoteHost?.isEqual(toRemoteHost: destination) == true
        }) {
            let saved = stack[index]
            // Returning directly to an ancestor also exits every host visited after it.
            stack.removeSubrange(index...)
            DLog("Restoring key mapping mode \(saved.keyMappingMode.rawValue) for \(d(destination))")
            return saved
        }
        DLog("Saving key mapping mode \(keyMappingMode.rawValue) for \(d(host))")
        stack.append(PTYSessionHostState(remoteHost: host, keyMappingMode: keyMappingMode,
                                         iconName: iconName, windowName: windowName))
        return nil
    }

    @objc func removeAll() {
        stack.removeAll()
    }
}
