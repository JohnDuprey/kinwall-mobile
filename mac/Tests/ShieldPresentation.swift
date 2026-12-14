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
        let window = { NSApp.windows.compactMap { $0 as? ShieldWindow }.first }
        precondition(window()?.exit == nil, "A child's shield has no exit key")
        shield.hide()
        shield.show(state, behindKinwall: true, openKinwall: {})
        precondition(panels() == original, "Kinwall's backdrop reuses the shield panels")
        precondition(shield.visible && NSApp.windows.filter { original.contains($0.windowNumber) }.allSatisfy(\.isVisible),
                     "Opening Kinwall from a hidden shield orders every backdrop panel in")
        precondition(NSApp.windows.filter { original.contains($0.windowNumber) }.allSatisfy {
            $0.level.rawValue == NSWindow.Level.normal.rawValue - 1
        }, "The backdrop stays below normal app windows and above the desktop")
        shield.show(state, openKinwall: {})
        precondition(panels() == original && window()?.level == .screenSaver, "A blocked app restores the full shield")
        shield.hide()
        let preview = ShieldController()
        var closed = 0
        func showPreview() { preview.show(state, closePreview: { closed += 1; preview.hide() }, openKinwall: {}) }
        showPreview()
        let previewPanel = NSApp.windows.compactMap { $0 as? ShieldWindow }.first { !original.contains($0.windowNumber) }
        precondition(preview.visible && previewPanel?.exit != nil, "Preview panels can be closed")
        previewPanel?.cancelOperation(nil)
        precondition(!preview.visible && closed == 1, "Esc closes the preview")
        showPreview()
        let commandW = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                        context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        precondition(previewPanel?.performKeyEquivalent(with: commandW) == true && !preview.visible && closed == 2, "⌘W closes the preview")
        print("Native shield lifetime checks passed on \(original.count) displays")
    }
}
