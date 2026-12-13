import AppKit

/// Run in a logged-in GUI session via mac/test-shield.sh. Shows only test panels;
/// never starts the agent, observes apps, hides foreign apps, or requests permission.
@main struct ShieldPresentationChecks {
    static func panels() -> Set<Int> {
        Set(NSApp.windows.compactMap { window in
            window is ShieldWindow ? window.windowNumber : nil
        })
    }
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory); app.finishLaunching()
        precondition(!NSScreen.screens.isEmpty, "Run in a logged-in Mac GUI session")
        let shield = ShieldController()
        defer { shield.hide() }
        var state = SessionState(locked: true, title: "Shield regression test", detail: "Free time isn't earned yet")
        shield.show(state, openKinwall: {})
        let original = panels()
        precondition(original.count == NSScreen.screens.count, "One panel per display")
        for _ in 0..<100 { shield.show(state, openKinwall: {}) }
        precondition(panels() == original, "Unchanged ticks must retain every native panel")
        for index in 0..<20 {
            state.remaining = [.init(title: "Sample chore \(index)", pending: index % 2 == 0)]
            shield.show(state, openKinwall: {})
            precondition(panels() == original, "State changes must update content without recreating panels")
        }
        for _ in 0..<100 { shield.hide() }
        precondition(!shield.visible && panels() == original, "Hide must retain the panels")
        shield.show(state, openKinwall: {})
        precondition(shield.visible && panels() == original, "Relock must reuse the same panels")
        print("Native shield lifetime checks passed on \(original.count) displays")
    }
}
