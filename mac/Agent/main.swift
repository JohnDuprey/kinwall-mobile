import AppKit
import SwiftUI
import UserNotifications

final class HelperApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    lazy var client = ServiceClient()
    let shield = ShieldController()
    var status: NSStatusItem?
    var state = SessionState(managed: false, locked: false)
    var timer: Timer?
    var window: NSWindow?
    var observers: [NSObjectProtocol] = []
    var enforcement = ShieldEnforcement()
    var enforcementWork: DispatchWorkItem?
    var refreshDisplays = false
    var pending = false
    var previousSeconds: Int?
    var answered = (state: SessionState(), at: Monotonic.now())
    var notificationPermissionRequested = false
    let preview = CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--render-preview")
    let simulate = CommandLine.arguments.contains("--simulate")
    let simulator = SimulatorModel()
    var hiddenApps: [pid_t: NSRunningApplication] = [:]
    var lastTick = Monotonic.now()
    var endingSimulation = false
    let agent = CommandLine.arguments.contains("--agent")
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if simulate {
            startSimulation(); return
        }
        if CommandLine.arguments.contains("--render-lock-preview") { PreviewRenderer.lockPreview(); return }
        if preview {
            state = .init(locked: true, title: "2 chores left", detail: "Free time isn't earned yet",
                          remaining: [.init(title: "Put away your laundry", pending: false), .init(title: "Clear the table", pending: true)])
            updateMenu()
            if CommandLine.arguments.contains("--render-preview") { renderPreview(); return }
            shield.show(state, openKinwall: { [weak self] in self?.shield.hide() }); return
        }
        if !agent { openSettings(); return }
        observeSession()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
        poll(check: true)
    }
    func observeSession() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.requestEnforcement() })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in if self?.simulate == true { self?.tickSimulation() } else { self?.poll(check: true) } })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshDisplays = true; self?.requestEnforcement()
        })
    }
    func startSimulation() {
        state = simulator.script.state
        updateMenu()
        if CommandLine.arguments.contains("--render-simulation") { renderSimulation(); return }
        simulator.changed = { [weak self] in
            self?.lastTick = Monotonic.now()
            self?.refreshSimulation()
        }
        simulator.showShield = { [weak self] in self?.showShield() }
        simulator.end = { [weak self] in self?.endSimulation() }
        UNUserNotificationCenter.current().delegate = self
        observeSession()
        openSimulator()
        lastTick = Monotonic.now()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tickSimulation() }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    func refreshSimulation() {
        let next = simulator.script.state
        guard state != next else { return }
        state = next; updateMenu(); requestEnforcement()
    }
    func tickSimulation() {
        guard !endingSimulation else { return }
        let now = Monotonic.now()
        let warnings = simulator.script.advance(realSeconds: now - lastTick)
        lastTick = now
        for threshold in warnings { warn(minutes: threshold / 60) }
        refreshSimulation()
    }
    @objc func openSimulator() {
        dismissShield()
        if window == nil {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 680), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window?.isReleasedWhenClosed = false
            window?.delegate = self
            window?.title = "Kinwall Simulator"
            window?.contentView = NSHostingView(rootView: SimulatorView(model: simulator))
            window?.center()
        }
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func showShield() { applyEnforcement(enforcement.requestShield(state)) }
    func renderShield() {
        shield.show(state, endSimulation: simulate ? { [weak self] in self?.endSimulation() } : nil,
                    openFinder: { [weak self] in self?.openFinder() },
                    openAllowedApp: { [weak self] url in
                        self?.dismissShield(); NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }, behindKinwall: enforcement.behindKinwall, openKinwall: { [weak self] in self?.openKinwall() })
    }
    func dismissShield() {
        enforcementWork?.cancel(); enforcementWork = nil
        enforcement.dismiss(); shield.hide()
    }
    func requestEnforcement() {
        guard !endingSimulation else { return }
        enforcementWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.enforce() }
        enforcementWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
    func applyEnforcement(_ actions: [ShieldEnforcement.Action], app: NSRunningApplication? = nil) {
        for action in actions {
            switch action {
            case .show, .update, .backdrop: renderShield()
            case .hide: shield.hide()
            case .hideApp(let pid):
                guard let app, app.processIdentifier == pid, !app.isHidden else { continue }
                // Hide only, once per blocked activation; never quit or kill an app.
                if simulate { hiddenApps[pid] = app }
                _ = app.hide()
            }
        }
    }
    func restoreSimulation() {
        endingSimulation = true; timer?.invalidate(); timer = nil
        enforcementWork?.cancel(); enforcementWork = nil
        dismissShield()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        for app in hiddenApps.values where !app.isTerminated { _ = app.unhide() }
        hiddenApps.removeAll()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["simulation-free-time-10", "simulation-free-time-5", "simulation-free-time-1"])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["simulation-free-time-10", "simulation-free-time-5", "simulation-free-time-1"])
    }
    @objc func endSimulation() {
        restoreSimulation(); state.managed = false; NSApp.terminate(nil)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if simulate { endSimulation(); return false }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        if simulate { restoreSimulation() }
    }
    func renderSimulation() {
        PreviewRenderer.simulation(model: simulator, updateMenu: { [weak self] in
            guard let self else { return }; self.state = self.simulator.script.state; self.updateMenu()
        }, status: status)
    }
    func renderPreview() { PreviewRenderer.shields(state: state, status: status, updateMenu: { [weak self] in
        self?.state.locked = false; self?.state.title = "1:12 left"; self?.state.seconds = 4320; self?.updateMenu()
    }) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        state.managed && !preview && !simulate ? .terminateCancel : .terminateNow
    }
    /// Settings is the only window in this mode; closing it quits. The agent never quits this way.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !agent && !preview && !simulate }
    func openSettings() {
        NSApp.setActivationPolicy(.regular)
        // Only the settings app gets Cmd-Q and Cmd-W. The child's agent has no app menu.
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Kinwall Helper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = NSMenu()
        for menu in [appMenu, fileMenu] { NSApp.mainMenu?.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = menu }
        let view = SettingsView(model: SettingsModel(client: client))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 680), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window?.title = "Kinwall Helper"; window?.contentView = NSHostingView(rootView: view)
        window?.center(); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func poll(check: Bool = false) {
        guard !simulate else { tickSimulation(); return }
        guard !pending else { return }; pending = true
        client.call(.init(operation: check ? "check" : "state")) { [weak self] response in
            guard let self else { return }; self.pending = false
            let next: SessionState
            if let answer = response.state {
                if !answer.managed { self.state = answer; NSApp.terminate(nil); return }
                next = answer; self.answered = (answer, Monotonic.now())
                if !self.notificationPermissionRequested {
                    self.notificationPermissionRequested = true
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                }
            } else {
                // A service outage keeps a known countdown but cannot preserve an unlock with an unknown expiry.
                next = .unreachable(last: self.answered.state, elapsed: Monotonic.now() - self.answered.at)
            }
            if let previous = self.previousSeconds, !next.locked {
                for threshold in WarningThresholds.crossed(previous: previous, current: next.seconds) {
                    self.warn(minutes: threshold / 60)
                }
            }
            self.previousSeconds = next.locked ? nil : next.seconds
            self.state = next
            self.updateMenu(); self.requestEnforcement()
        }
    }
    func enforce() {
        guard !endingSimulation else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let foreground: ShieldEnforcement.Foreground
        if let app {
            if app.processIdentifier == getpid() { foreground = .own }
            else if AppIdentity.allowed(app, local: state.allowlist) {
                switch app.bundleIdentifier {
                case "family.kinwall.app": foreground = .kinwall
                case "com.apple.finder": foreground = .finder(app.processIdentifier)
                default: foreground = .allowed
                }
            }
            else { foreground = .blocked(app.processIdentifier) }
        } else { foreground = .none }
        applyEnforcement(enforcement.evaluate(state, foreground: foreground), app: app)
        if refreshDisplays && enforcement.visible { renderShield() }
        refreshDisplays = false
    }
    func updateMenu() {
        if status == nil { status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        status?.button?.title = state.locked ? "Locked · \(state.title)" : state.title
        if let mark = NSImage(named: "KinwallMenu")?.copy() as? NSImage {
            mark.size = NSSize(width: 28, height: 17); mark.isTemplate = true
            status?.button?.image = mark
        }
        status?.button?.setAccessibilityLabel("\(state.locked ? "Free time locked" : "Free time countdown"): \(state.title)")
        status?.button?.imagePosition = .imageLeading
        let menu = NSMenu(); menu.delegate = self
        let detail = NSMenuItem(title: state.detail, action: nil, keyEquivalent: ""); detail.isEnabled = false; menu.addItem(detail)
        for chore in state.remaining {
            let item = NSMenuItem(title: chore.pending ? "\(chore.title) — waiting for a grown-up" : chore.title, action: nil, keyEquivalent: "")
            item.isEnabled = false; menu.addItem(item)
        }
        menu.addItem(.separator())
        if KinwallAccess.canOpenKinwall(state) {
            add("Open Kinwall", #selector(openKinwall), to: menu)
        } else {
            menu.addItem(NSMenuItem(title: KinwallAccess.browserHint, action: nil, keyEquivalent: ""))
        }
        add("Open Finder", #selector(openFinder), to: menu)
        add("Check now", #selector(checkNow), to: menu)
        if simulate {
            add("Simulator…", #selector(openSimulator), to: menu)
            add("End simulation", #selector(endSimulation), to: menu)
            menu.items.last?.keyEquivalent = "q"
            menu.items.last?.keyEquivalentModifierMask = [.command, .option]
        }
        if preview { add("Quit preview", #selector(quitPreview), to: menu) }
        status?.menu = menu
    }
    func add(_ title: String, _ action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
    }
    @objc func checkNow() { poll(check: true) }
    @objc func quitPreview() { NSApp.terminate(nil) }
    @objc func openFinder() { dismissShield(); NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory())) }
    @objc func openKinwall() {
        guard KinwallAccess.canOpenKinwall(state) else { return }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "family.kinwall.app") {
            if preview { dismissShield() }
            else {
                enforcementWork?.cancel(); enforcementWork = nil
                applyEnforcement(enforcement.keepBehindKinwall(state))
                if enforcement.behindKinwall {
                    // The backdrop is below normal windows so Kinwall can stay above it.
                    // Hide their other owners instead of manipulating foreign windows.
                    // Allowed apps remain available when opened intentionally afterward.
                    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular
                        && app.processIdentifier != getpid() && app.bundleIdentifier != "family.kinwall.app" && !app.isHidden {
                        if simulate { hiddenApps[app.processIdentifier] = app }
                        _ = app.hide()
                    }
                    if simulate { window?.orderOut(nil) }
                }
            }
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else if let url = URL(string: state.server), url.scheme == "https" {
            dismissShield()
            // A browser must also be locally allowlisted to use Kinwall on the web while locked.
            NSWorkspace.shared.open(url)
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
    func warn(minutes: Int) {
        if simulate {
            simulator.banner = minutes == 1 ? "One minute left. Find a good place to pause." : "\(minutes) minutes left. Find a good place to pause."
        }
        let content = UNMutableNotificationContent()
        content.title = "Free time ends soon"
        content.body = minutes == 1 ? "One minute left. Find a good place to pause." : "\(minutes) minutes left. Find a good place to pause."
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            DispatchQueue.main.async {
                guard let self, !self.endingSimulation else { return }
                center.add(.init(identifier: "\(self.simulate ? "simulation-" : "")free-time-\(minutes)", content: content, trigger: nil))
            }
        }
    }
}
let app = NSApplication.shared
let delegate = HelperApp(); app.delegate = delegate
app.run()
