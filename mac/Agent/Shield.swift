import AppKit
import SwiftUI

final class ShieldWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
struct ShieldView: View {
    let state: SessionState
    let openKinwall: () -> Void
    let openFinder: () -> Void
    let allowed: [(String, URL)]
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    Image(systemName: "leaf.circle").font(.system(size: 56, weight: .light)).foregroundStyle(.green)
                    Text(state.detail == "Free time isn't earned yet" ? "Free time isn't earned yet" : "Free time is over")
                        .font(.system(size: 36, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
                    Text("Your allowed apps are still available.").font(.title3).foregroundStyle(.secondary)
                    if !state.remaining.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(state.remaining.enumerated()), id: \.offset) { _, chore in
                                Label(chore.pending ? "\(chore.title) — waiting for a grown-up" : chore.title,
                                      systemImage: chore.pending ? "clock" : "circle")
                            }
                        }.font(.body).frame(maxWidth: 480, alignment: .leading)
                    }
                    HStack(spacing: 16) {
                        Button("Open Kinwall", action: openKinwall).buttonStyle(.borderedProminent).controlSize(.large)
                        Button("Open Finder", action: openFinder).buttonStyle(.bordered).controlSize(.large)
                    }
                    ForEach(allowed, id: \.1) { name, url in
                        Button("Open \(name)") { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
                            .buttonStyle(.bordered).controlSize(.large)
                    }
                    Text("Kinwall").font(.headline).foregroundStyle(.secondary).padding(.top, 20)
                }.padding(48).frame(maxWidth: .infinity).frame(minHeight: 550)
            }
        }
    }
}
final class ShieldController {
    private var windows: [NSPanel] = []
    private var lastScreens: [CGRect] = []
    private var lastState: Data?
    var visible: Bool { !windows.isEmpty }
    func hide() { windows.forEach { $0.orderOut(nil) }; windows.removeAll(); lastState = nil }
    func show(_ state: SessionState, openKinwall: @escaping () -> Void) {
        let screens = NSScreen.screens, frames = screens.map(\.frame), encoded = try? JSONEncoder().encode(state)
        guard frames != lastScreens || encoded != lastState || windows.isEmpty else { return }
        hide(); lastScreens = frames; lastState = encoded
        let allowed = state.allowlist.compactMap { id -> (String, URL)? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url)
        }
        for screen in screens {
            let panel = ShieldWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.isOpaque = true
            panel.contentView = NSHostingView(rootView: ShieldView(state: state, openKinwall: { [weak self] in
                self?.hide(); openKinwall()
            }, openFinder: { [weak self] in
                self?.hide()
                NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()))
            }, allowed: allowed))
            panel.setFrame(screen.frame, display: true); panel.orderFrontRegardless()
            windows.append(panel)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)
    }
}
