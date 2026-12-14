import AppKit
import SwiftUI

/// Offscreen evidence uses shipping views. Neither renderer connects to IPC or observes apps.
enum PreviewRenderer {
    static var directory: URL {
        let path = ProcessInfo.processInfo.environment["KINWALL_PREVIEW_OUT"] ?? "/tmp/kinwall-mac-preview"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return URL(fileURLWithPath: path)
    }
    static func save(_ view: NSView, name: String) {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name))
    }
    static func render<V: View>(_ root: V, size: NSSize, dark: Bool = false, name: String, completion: @escaping () -> Void) {
        let view = NSHostingView(rootView: root.environment(\.colorScheme, dark ? .dark : .light))
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame.offsetBy(dx: -10000, dy: -10000), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view; view.frame = frame; view.layoutSubtreeIfNeeded()
        // AppKit-backed SwiftUI controls need a run-loop turn before caching their display.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            save(view, name: name)
            withExtendedLifetime(window) {}
            completion()
        }
    }
    static func simulation(model: SimulatorModel, updateMenu: @escaping () -> Void, status: NSStatusItem?) {
        func next(_ index: Int) {
            guard index < SimulationScript.Scenario.allCases.count else { pickers(); return }
            let scenario = SimulationScript.Scenario.allCases[index]
            model.select(scenario)
            if [.warning10, .warning5, .warning1].contains(scenario), let threshold = model.script.advance(realSeconds: 1).first {
                model.banner = threshold == 60 ? "One minute left. Find a good place to pause." : "\(threshold / 60) minutes left. Find a good place to pause."
            }
            updateMenu()
            let state = model.script.state
            let root = HStack(spacing: 0) {
                SimulatorView(model: model).frame(width: 540, height: 720)
                if state.locked {
                    ShieldView(state: state, openKinwall: {}, openFinder: {}, allowed: [], endSimulation: {}).frame(width: 820, height: 720)
                }
            }
            render(root, size: NSSize(width: state.locked ? 1360 : 540, height: 720), name: "\(scenario.rawValue).png") {
                if let button = status?.button { save(button, name: "\(scenario.rawValue)-menu.png") }
                next(index + 1)
            }
        }
        next(0)
    }
    static func pickers() {
        let fixtures = ["com.apple.Terminal", "com.apple.dt.Xcode", "com.apple.Notes", "com.apple.calculator", "com.apple.Dictionary", "com.apple.Preview"].map(InstalledApps.resolve)
        let request = AllowedAppsRequest(title: "Allowed apps for Maya", home: nil, selected: ["com.apple.Terminal", "com.apple.dt.Xcode"], copySources: [.init(name: "Leo", ids: ["com.apple.Preview"])])
        render(AllowedAppsPicker(request: request, catalog: fixtures, save: { _ in }, cancel: {}), size: NSSize(width: 648, height: 698), name: "allowed-apps-light.png") {
            render(AllowedAppsPicker(request: request, catalog: fixtures, save: { _ in }, cancel: {}), size: NSSize(width: 648, height: 698), dark: true, name: "allowed-apps-dark.png") { exit(0) }
        }
    }
    /// The administrator's Preview lock screen button and each preview message, with fictional accounts.
    static func lockPreview() {
        let model = SettingsModel(client: ServiceClient())
        model.message = ""; model.server = "https://kinwall.example"
        model.accounts = [.init(uid: 501, name: "maya", realName: "Maya", uuid: "A", admin: false),
                          .init(uid: 502, name: "parent", realName: "Parent", uuid: "B", admin: true)]
        model.mappings = [.init(uid: 501, accountUUID: "A", server: "https://kinwall.example", memberID: "maya", allowlist: ["com.apple.Notes"])]
        let shots: [(String, SimulationScript.Scenario, Bool)] = ShieldPreview.scenarios.map { ("preview-\($0.rawValue).png", $0, false) } + [("preview-chores-dark.png", .chores, true)]
        func next(_ index: Int) {
            guard index < shots.count else { exit(0) }
            let (name, scenario, dark) = shots[index]
            let state = ShieldPreview.state(scenario, live: nil, allowlist: ["com.apple.Notes"])
            render(ShieldView(state: state, openKinwall: {}, openFinder: {}, allowed: [], closePreview: {}),
                   size: NSSize(width: 1280, height: 800), dark: dark, name: name) { next(index + 1) }
        }
        render(SettingsView(model: model), size: NSSize(width: 600, height: 680), name: "preview-settings.png") {
            render(SettingsView(model: model), size: NSSize(width: 600, height: 680), dark: true, name: "preview-settings-dark.png") { next(0) }
        }
    }
    static func shields(state: SessionState, status: NSStatusItem?, updateMenu: @escaping () -> Void) {
        let cases = [0, 1, 6].flatMap { count in [false, true].flatMap { dark in [false, true].map { large in (count, dark, large) } } }
        func matrix(_ index: Int) {
            guard index < cases.count else { exit(0) }
            let (count, dark, large) = cases[index]
            var sample = state
            sample.remaining = (0..<count).map { i in .init(title: ["Put away the clean laundry and choose clothes for tomorrow morning", "Clear the table, wipe it down and put the dishes in the dishwasher", "Pack your school bag with your library books and water bottle"][i % 3], pending: i % 2 == 1) }
            let size = large ? NSSize(width: 2560, height: 1440) : NSSize(width: 1280, height: 800)
            render(ShieldView(state: sample, openKinwall: {}, openFinder: {}, allowed: []), size: size, dark: dark,
                   name: "shield-\(large ? "large" : "small")-\(dark ? "dark" : "light")-\(count).png") { matrix(index + 1) }
        }
        render(ShieldView(state: state, openKinwall: {}, openFinder: {}, allowed: []), size: NSSize(width: 1280, height: 800), name: "shield.png") {
            if let button = status?.button { save(button, name: "menu-bar-locked.png") }
            updateMenu()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if let button = status?.button { save(button, name: "menu-bar.png") }
                matrix(0)
            }
        }
    }
}
