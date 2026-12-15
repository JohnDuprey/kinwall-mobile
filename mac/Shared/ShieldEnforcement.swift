import Foundation

/// Activation is a hint to inspect the frontmost app, never a reason to remove an overlay.
/// In particular, hiding a blocked app can transiently activate Finder or our own panel.
struct ShieldEnforcement {
    enum Foreground: Equatable { case own, kinwall, finder(Int32), allowed, blocked(Int32), none }
    enum Action: Equatable { case show, update, backdrop, hide, hideApp(Int32) }
    private(set) var visible = false
    private(set) var behindKinwall = false
    // Dismissing an overlay does not end the lock episode. Only an unlock rearms it.
    private var wasLocked = false
    private var presented: SessionState?
    private var lastBlocked: Int32?

    mutating func evaluate(_ state: SessionState, foreground: Foreground) -> [Action] {
        guard state.managed && state.locked else {
            let actions: [Action] = visible ? [.hide] : []
            wasLocked = false
            dismiss(); return actions
        }
        let enteringLock = !wasLocked
        wasLocked = true
        var actions: [Action] = []
        if visible && presented != state { presented = state; actions.append(.update) }
        switch foreground {
        case .blocked(let pid):
            if lastBlocked != pid { actions.append(.hideApp(pid)); lastBlocked = pid }
            if !visible || behindKinwall { visible = true; behindKinwall = false; presented = state; actions.append(.show) }
        case .allowed where behindKinwall:
            dismiss(); return [.hide]
        case .finder(let pid) where behindKinwall:
            // Desktop/activation fallbacks are not an intentional Open Finder action.
            // Keep the backdrop and cover any Finder window that just reappeared.
            actions.append(.hideApp(pid))
            lastBlocked = nil
        case .own, .kinwall, .finder, .allowed, .none:
            // No show, hide or activation for an unchanged state. An actual subsequent
            // activation of a blocked app is a new attempt, even if it has the same PID.
            lastBlocked = nil
        }
        if enteringLock && !visible { actions += requestShield(state) }
        return actions
    }
    mutating func requestShield(_ state: SessionState) -> [Action] {
        guard state.managed && state.locked else { return [] }
        wasLocked = true
        if visible && !behindKinwall {
            guard presented != state else { return [] }
            presented = state; return [.update]
        }
        visible = true; behindKinwall = false; presented = state; return [.show]
    }
    mutating func keepBehindKinwall(_ state: SessionState) -> [Action] {
        guard state.managed && state.locked else { return [] }
        wasLocked = true
        visible = true; behindKinwall = true; presented = state; lastBlocked = nil
        return [.backdrop]
    }
    mutating func dismiss() { visible = false; behindKinwall = false; presented = nil; lastBlocked = nil }
}
