import AppKit

@MainActor
@objc(WindowArrangementEncoder)
final class WindowArrangementEncoder: NSObject {
    @objc(encodeTabs:selected:includingContents:hideAfterOpening:hotkey:inEncoder:)
    static func encode(tabs: [PTYTab], selected: PTYTab?, includingContents: Bool, hideAfterOpening: Bool,
                       hotkey: Bool, in encoder: iTermEncoderAdapter) -> Bool {
        guard !tabs.isEmpty else { return false }
        var complete = true
        encoder.encodeArray(withKey: TERMINAL_ARRANGEMENT_TABS, identifiers: tabs.map { $0.stringUniqueIdentifier() },
                            generation: iTermGenerationAlwaysEncode) { child, index, _, stop in
            complete = tabs[index].encode(withContents: includingContents, encoder: child)
            stop.pointee = ObjCBool(!complete)
            return complete
        }
        guard complete else { return false }
        // A saved layout may omit tmux tabs, empty tabs, or every tab except the one being duplicated.
        let selectedIndex = tabs.firstIndex { $0 === selected } ?? 0
        encoder.setObject(selectedIndex, forKey: TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX)
        encoder.setObject(hideAfterOpening, forKey: TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING)
        encoder.setObject(hotkey, forKey: TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW)
        return true
    }

    /// An archive contains exactly one pane, even when that pane belongs to a split or a workgroup.
    @objc(encodeArchiveOf:inEncoder:)
    static func encodeArchive(of session: PTYSession, in encoder: iTermEncoderAdapter) -> Bool {
        guard let profile = session.profile else { return false }
        let tabID = UUID().uuidString
        let options: PTYTab.Arrangement = [
            PTYTabArrangementOptionsReplacementProfile: profile,
            PTYTabArrangementOptionsReplacementSaveProgram: false,
            PTYSessionArrangementOptionsUnlimitedHistory: true,
            PTYSessionArrangementOptionsArchive: true
        ]
        var complete = false
        encoder.encodeArray(withKey: TERMINAL_ARRANGEMENT_TABS, identifiers: [tabID],
                            generation: iTermGenerationAlwaysEncode) { child, _, _, _ in
            complete = PTYTab.encodeStandaloneArchive(for: session, tabGUID: tabID, encoder: child, options: options)
            return complete
        }
        guard complete else { return false }
        encoder.setObject(0, forKey: TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX)
        encoder.setObject(false, forKey: TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING)
        encoder.setObject(false, forKey: TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW)
        encoder.setObject(["columns": session.screen.width(), "rows": session.screen.height()],
                          forKey: TERMINAL_ARRANGEMENT_ARCHIVE)
        return true
    }

    /// A buried or closing session can have no window to supply the outer archive metadata.
    @objc(standaloneArchiveOf:scrollerWidth:)
    static func standaloneArchive(of session: PTYSession, scrollerWidth: CGFloat) -> NSDictionary? {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        guard encodeArchive(of: session, in: encoder) else { return nil }
        WindowArrangementGeometry.encode(frame: .zero, oldFrame: .zero, fullscreen: false,
                                         windowType: .WINDOW_TYPE_NORMAL, savedWindowType: .WINDOW_TYPE_NORMAL,
                                         percentage: iTermPercentage(width: -1, height: -1), in: encoder)
        encoder.setObject(UUID().uuidString, forKey: TERMINAL_GUID)
        encoder.setObject(true, forKey: TERMINAL_ARRANGEMENT_USE_TRANSPARENCY)
        encoder.setObject(false, forKey: TERMINAL_ARRANGEMENT_HAS_TOOLBELT)
        encoder.setObject(false, forKey: TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW)
        encoder.setObject(session.profile, forKey: TERMINAL_ARRANGEMENT_INITIAL_PROFILE)
        encoder.setObject(0, forKey: TERMINAL_ARRANGEMENT_SCREEN_INDEX)
        encoder.setObject(scrollerWidth, forKey: TERMINAL_ARRANGEMENT_SCROLLER_WIDTH)
        return encoder.mutableDictionary
    }
}
