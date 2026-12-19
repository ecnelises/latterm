//
//  PTYSessionGeometryAndBindingsCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 8) to isolate window-adjustment guarding,
//  saved grid size, jiggle scheduling, and profile expression bindings.
//

import Cocoa

@objc final class PTYSessionGeometryAndBindingsCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var windowAdjustmentDisabled: Bool = false
    @objc var savedGridSize: VT100GridSize = VT100GridSizeMake(0, 0)
    @objc var jiggleUponAttach: Bool = false
    @objc private(set) var needsJiggle: Bool = false

    private var bindings: [String: iTermExpressionObserver] = [:]
    @objc var bindingCount: Int { bindings.count }

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - Pure Helpers

    static func clampedGridSize(_ size: VT100GridSize) -> VT100GridSize {
        return VT100GridSizeMake(max(1, size.width), max(1, size.height))
    }

    // MARK: - Window Adjustment Guard

    @objc(withWindowAdjustmentDisabled:)
    func withWindowAdjustmentDisabled(_ block: () -> Void) {
        let saved = windowAdjustmentDisabled
        windowAdjustmentDisabled = true
        defer {
            windowAdjustmentDisabled = saved
        }
        block()
    }

    // MARK: - Jiggle Scheduling

    @objc(setNeedsJiggle:initializationFinished:)
    func setNeedsJiggle(_ newValue: Bool, initializationFinished: Bool) {
        guard initializationFinished, needsJiggle != newValue else {
            return
        }
        needsJiggle = newValue
        if newValue {
            DispatchQueue.main.async { [weak self] in
                self?.jiggleIfNeeded()
            }
        }
    }

    @objc func jiggleIfNeeded() {
        guard needsJiggle else {
            return
        }
        needsJiggle = false
        session?.performJiggle()
    }

    // MARK: - Profile Expression Bindings

    @objc func removeBindings() {
        for observer in bindings.values {
            observer.invalidate()
        }
        bindings.removeAll()
    }

    @objc(makeBindings:)
    func makeBindings(_ rawBindings: [String: String]) {
        guard let session else {
            return
        }
        let myScope = session.genericScope
        for (key, expression) in rawBindings {
            let observer = iTermExpressionObserver(
                string: expression,
                scope: myScope,
                sideEffectsAllowed: false,
                observer: { [weak session] valueWithPlaceholders, _ in
                    iTermExpressionEvaluator.evaluateExpression(
                        expression,
                        timeout: 30,
                        sideEffectsAllowed: true,
                        scope: myScope
                    ) { value, _, _ in
                        session?.notifyBoundVariableDidChange(key, value: value)
                    }
                    return valueWithPlaceholders
                }
            )
            bindings[key] = observer
        }
    }

    @objc(updateBindingsFromProfile:)
    func updateBindings(fromProfile profile: [AnyHashable: Any]) {
        removeBindings()
        if let rawBindings = iTermProfilePreferences.object(forKey: KEY_BINDINGS, inProfile: profile) as? [String: String] {
            makeBindings(rawBindings)
        }
    }
}
