import AppKit
import SwiftUI
import UserNotifications

final class HelperApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let client = ServiceClient()
    let shield = ShieldController()
    var status: NSStatusItem?
    var state = SessionState(managed: false, locked: false)
    var timer: Timer?
    var window: NSWindow?
    var observers: [NSObjectProtocol] = []
    var pending = false
    var previousSeconds: Int?
    var notificationPermissionRequested = false
    let preview = CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--render-preview")
    let agent = CommandLine.arguments.contains("--agent")
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if preview {
            state = .init(locked: true, title: "2 chores left", detail: "Free time isn't earned yet",
                          remaining: [.init(title: "Put away your laundry", pending: false), .init(title: "Clear the table", pending: true)])
            updateMenu()
            if CommandLine.arguments.contains("--render-preview") { renderPreview(); return }
            shield.show(state, openKinwall: { [weak self] in self?.shield.hide() }); return
        }
        if !agent { openSettings(); return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.enforce() })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.poll(check: true) })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.enforce() })
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
        poll(check: true)
    }
    func renderPreview() {
        let path = ProcessInfo.processInfo.environment["KINWALL_PREVIEW_OUT"] ?? "/tmp/kinwall-mac-preview"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let view = NSHostingView(rootView: ShieldView(state: state, openKinwall: {}, openFinder: {}, allowed: []))
        let renderWindow = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 1280, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
        renderWindow.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            func save(_ view: NSView, _ name: String) {
                view.layoutSubtreeIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent(name))
            }
            save(view, "shield.png")
            if let button = status?.button { save(button, "menu-bar-locked.png") }
            state.locked = false; state.title = "1:12 left"; state.seconds = 4320
            updateMenu()
            if let button = status?.button { save(button, "menu-bar.png") }
            withExtendedLifetime(renderWindow) {}
            exit(0)
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        state.managed && !preview ? .terminateCancel : .terminateNow
    }
    func openSettings() {
        NSApp.setActivationPolicy(.regular)
        let view = SettingsView(model: SettingsModel(client: client))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 680), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window?.title = "Kinwall Helper"; window?.contentView = NSHostingView(rootView: view)
        window?.center(); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func poll(check: Bool = false) {
        guard !pending else { return }; pending = true
        client.call(.init(operation: check ? "check" : "state")) { [weak self] response in
            guard let self else { return }; self.pending = false
            if let next = response.state {
                if !next.managed { self.state = next; NSApp.terminate(nil); return }
                if let previous = self.previousSeconds, !next.locked {
                    for threshold in WarningThresholds.crossed(previous: previous, current: next.seconds) {
                        self.warn(minutes: threshold / 60)
                    }
                }
                self.previousSeconds = next.locked ? nil : next.seconds
                self.state = next
                if !self.notificationPermissionRequested {
                    self.notificationPermissionRequested = true
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                }
            } else if self.state.managed {
                // A service outage cannot preserve an unlock with an unknown expiry.
                self.state.locked = true; self.state.title = "Checking Free time…"
                self.state.detail = "Connect to Kinwall to check your routine."
            }
            self.updateMenu(); self.enforce()
        }
    }
    func enforce() {
        guard state.managed, state.locked else { shield.hide(); return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        if app.processIdentifier == getpid() {
            if shield.visible { shield.show(state, openKinwall: { [weak self] in self?.openKinwall() }) }
            return
        }
        if AppIdentity.allowed(app, local: state.allowlist) { shield.hide(); return }
        // Hide only. Never terminate, forceTerminate, close windows, or log the user out.
        _ = app.hide()
        shield.show(state, openKinwall: { [weak self] in self?.openKinwall() })
    }
    func updateMenu() {
        if status == nil { status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        status?.button?.title = state.title
        status?.button?.image = NSImage(systemSymbolName: state.locked ? "lock" : "timer", accessibilityDescription: state.locked ? "Free time locked" : "Free time countdown")
        status?.button?.imagePosition = .imageLeading
        let menu = NSMenu(); menu.delegate = self
        let detail = NSMenuItem(title: state.detail, action: nil, keyEquivalent: ""); detail.isEnabled = false; menu.addItem(detail)
        for chore in state.remaining {
            let item = NSMenuItem(title: chore.pending ? "\(chore.title) — waiting for a grown-up" : chore.title, action: nil, keyEquivalent: "")
            item.isEnabled = false; menu.addItem(item)
        }
        menu.addItem(.separator())
        add("Open Kinwall", #selector(openKinwall), to: menu)
        add("Open Finder", #selector(openFinder), to: menu)
        add("Check now", #selector(checkNow), to: menu)
        if preview { add("Quit preview", #selector(quitPreview), to: menu) }
        status?.menu = menu
    }
    func add(_ title: String, _ action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
    }
    @objc func checkNow() { poll(check: true) }
    @objc func quitPreview() { NSApp.terminate(nil) }
    @objc func openFinder() { shield.hide(); NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory())) }
    @objc func openKinwall() {
        shield.hide()
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "family.kinwall.app") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else if let url = URL(string: state.server), url.scheme == "https" {
            // A browser must also be locally allowlisted to use Kinwall on the web while locked.
            NSWorkspace.shared.open(url)
        }
    }
    func warn(minutes: Int) {
        let content = UNMutableNotificationContent()
        content.title = "Free time ends soon"
        content.body = minutes == 1 ? "One minute left. Find a good place to pause." : "\(minutes) minutes left. Find a good place to pause."
        content.sound = .default
        UNUserNotificationCenter.current().add(.init(identifier: "free-time-\(minutes)", content: content, trigger: nil))
    }
}
let app = NSApplication.shared
let delegate = HelperApp(); app.delegate = delegate
app.run()
