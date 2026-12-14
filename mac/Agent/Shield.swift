import AppKit
import SwiftUI

final class ShieldWindow: NSPanel {
    /// Ends a simulation or closes a preview: Esc, ⌘⌥Q or ⌘W. Never set for a child's real shield.
    var exit: (() -> Void)?
    func isExitKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return (event.charactersIgnoringModifiers == "q" && flags.contains([.command, .option]))
            || (event.charactersIgnoringModifiers == "w" && flags == .command)
    }
    override func keyDown(with event: NSEvent) {
        if let exit, event.keyCode == 53 || isExitKey(event) { exit(); return }
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) {
        if let exit { exit() } else { super.cancelOperation(sender) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let exit, isExitKey(event) { exit(); return true }
        return super.performKeyEquivalent(with: event)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
struct ShieldView: View {
    let state: SessionState
    let openKinwall: () -> Void
    let openFinder: () -> Void
    let allowed: [(String, URL)]
    var openAllowedApp: (URL) -> Void = { NSWorkspace.shared.openApplication(at: $0, configuration: .init()) }
    var endSimulation: (() -> Void)? = nil
    var closePreview: (() -> Void)? = nil
    var body: some View {
        ZStack(alignment: .top) {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 20) {
                        Image("KinwallMark").resizable().scaledToFit().frame(width: 96, height: 56).accessibilityLabel("Kinwall")
                        Text(state.title == "Bedtime" ? "Bedtime" : state.detail == "Free time isn't earned yet" ? "Free time isn't earned yet" : "Free time is over")
                            .font(.system(size: 36, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
                        Text("Your allowed apps are still available.").font(.title3).foregroundStyle(.secondary)
                        if !state.remaining.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(state.remaining.enumerated()), id: \.offset) { _, chore in
                                    Label(chore.pending ? "\(chore.title) — waiting for a grown-up" : chore.title,
                                          systemImage: chore.pending ? "clock" : "circle").fixedSize(horizontal: false, vertical: true)
                                }
                            }.font(.body).frame(maxWidth: 480)
                        }
                        HStack(spacing: 16) {
                            Button("Open Kinwall", action: openKinwall).buttonStyle(.borderedProminent).controlSize(.large)
                            Button("Open Finder", action: openFinder).buttonStyle(.bordered).controlSize(.large)
                        }
                        ForEach(allowed, id: \.1) { name, url in
                            Button("Open \(name)") { openAllowedApp(url) }
                                .buttonStyle(.bordered).controlSize(.large)
                        }
                        if let endSimulation {
                            Label("Simulation", systemImage: "testtube.2").font(.headline)
                            Button("End simulation (Esc or ⌘⌥Q)", action: endSimulation).buttonStyle(.bordered).controlSize(.large)
                        }
                        Text("Kinwall").font(.headline).foregroundStyle(.secondary).padding(.top, 20)
                    }.frame(maxWidth: 580).padding(48).padding(.top, closePreview == nil ? 0 : 40)
                    .frame(maxWidth: .infinity).frame(minHeight: geometry.size.height)
                }
            }
            if let closePreview {
                // Pinned above the scrolling content so it stays visible with any number of chores.
                HStack(spacing: 16) {
                    Label("Preview", systemImage: "eye").font(.headline)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                    Text("This is what your child sees. Nothing is locked.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Close preview (Esc or ⌘W)", action: closePreview).buttonStyle(.borderedProminent).controlSize(.large)
                }.padding(.horizontal, 24).padding(.vertical, 16).background(.bar)
            }
        }
    }
}
final class ShieldController {
    private var windows: [ShieldWindow] = []
    private var lastScreens: [CGRect] = []
    private var lastState: SessionState?
    private(set) var visible = false
    func hide() {
        guard visible else { return }
        visible = false
        windows.forEach { $0.orderOut(nil) }
    }
    func show(_ state: SessionState, endSimulation: (() -> Void)? = nil,
              openFinder: @escaping () -> Void = { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory())) },
              openAllowedApp: @escaping (URL) -> Void = { NSWorkspace.shared.openApplication(at: $0, configuration: .init()) },
              closePreview: (() -> Void)? = nil, openKinwall: @escaping () -> Void) {
        let screens = NSScreen.screens, frames = screens.map(\.frame)
        guard !visible || frames != lastScreens || state != lastState else { return }
        let contentChanged = state != lastState
        let wasVisible = visible
        let allowed = state.allowlist.compactMap { id -> (String, URL)? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url)
        }
        func content() -> ShieldView {
            ShieldView(state: state, openKinwall: { [weak self] in self?.hide(); openKinwall() },
                       openFinder: { [weak self] in self?.hide(); openFinder() }, allowed: allowed,
                       openAllowedApp: { [weak self] url in self?.hide(); openAllowedApp(url) }, endSimulation: endSimulation,
                       closePreview: closePreview)
        }
        // Keep panels alive across ticks, state updates, hide/show, and display resizing.
        // Only a disconnected display removes a panel; no update tears down the others.
        while windows.count > screens.count { windows.removeLast().close() }
        for (index, screen) in screens.enumerated() {
            let isNew = index >= windows.count
            if isNew {
                let panel = ShieldWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                panel.level = .screenSaver
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.isOpaque = true
                panel.contentView = NSHostingView(rootView: content())
                windows.append(panel)
            } else if contentChanged, let host = windows[index].contentView as? NSHostingView<ShieldView> {
                host.rootView = content()
            }
            let panel = windows[index]
            panel.exit = endSimulation ?? closePreview
            if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
            if isNew || !wasVisible { panel.orderFrontRegardless() }
        }
        lastScreens = frames; lastState = state; visible = !windows.isEmpty
        if !wasVisible && visible {
            NSApp.activate(ignoringOtherApps: true)
            windows.first?.makeKeyAndOrderFront(nil)
        }
    }
}
