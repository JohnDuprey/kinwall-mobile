import ExpoModulesCore
import FamilyControls
import SwiftUI
import UIKit

@MainActor enum RoutineMode {
    private static func requireSupportedHost() throws {
        guard !ProcessInfo.processInfo.isiOSAppOnMac else {
            throw Exception(name: "RoutineMode", description: "Choose apps and approve Screen Time in Kinwall on an iPhone or iPad.")
        }
    }
    static var simulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }
    private static func topPresenter() throws -> UIViewController {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var presenter = scene.windows.first(where: \.isKeyWindow)?.rootViewController else {
            throw Exception(name: "RoutineMode", description: "Open Kinwall to choose apps.")
        }
        while let next = presenter.presentedViewController { presenter = next }
        return presenter
    }
    static func status() -> [String: Any] {
        if !simulator { RoutineEnforcement.expire() }
        let selection = RoutineEnforcement.selection
        return ["simulator": simulator, "authorized": simulator ? !RoutineEnforcement.defaults.bool(forKey: "previewUnenrolled") : AuthorizationCenter.shared.authorizationStatus == .approved,
                "appMode": RoutineEnforcement.defaults.string(forKey: "appMode") ?? "selected",
                "selected": simulator ? RoutineEnforcement.defaults.integer(forKey: "previewCount") : selection.applicationTokens.count + selection.categoryTokens.count + selection.webDomainTokens.count,
                "allowedApps": simulator ? RoutineEnforcement.defaults.integer(forKey: "previewAllowedCount") : RoutineEnforcement.allowedSelection.applicationTokens.count, "allowedWebsitesOnly": RoutineEnforcement.defaults.bool(forKey: "allowedWebsitesOnly"),
                "locked": RoutineEnforcement.defaults.bool(forKey: "locked"), "memberId": RoutineEnforcement.defaults.string(forKey: "memberId") ?? "",
                "server": RoutineEnforcement.defaults.string(forKey: "server") ?? "",
                "appliedRevision": RoutineEnforcement.defaults.integer(forKey: "selectionRevision"),
                "hasAppChoices": RoutineEnforcement.defaults.object(forKey: "previewCount") != nil || RoutineEnforcement.defaults.integer(forKey: "selectionRevision") > 0,
                "remoteSelection": true]
    }
    // Child authorization and guardian app selection are separate Apple flows. A guardian's
    // picker lists authorized child devices in their Family Sharing group without requesting
    // .child authorization on the guardian's own phone.
    static func authorize(memberId: String, server: String) async throws -> [String: Any] {
        try requireSupportedHost()
        if !simulator { try await AuthorizationCenter.shared.requestAuthorization(for: .child) }
        RoutineEnforcement.defaults.removeObject(forKey: "previewUnenrolled")
        if RoutineEnforcement.defaults.string(forKey: "memberId") != memberId || RoutineEnforcement.defaults.string(forKey: "server") != server {
            for key in ["selectionRevision", "selection", "allowedSelection", "previewCount", "previewAllowedCount"] { RoutineEnforcement.defaults.removeObject(forKey: key) }
            if !simulator { try RoutineEnforcement.apply(enabled: false, locked: false, until: Date()) }
        }
        RoutineEnforcement.defaults.set(memberId, forKey: "memberId")
        RoutineEnforcement.defaults.set(server, forKey: "server")
        return status()
    }
    // Called only after the paired server supplies an explicit parent unenrollment command.
    // The WebView cannot invoke this method directly or grant itself an unenrollment.
    static func unenroll(memberId: String, server: String) async throws -> [String: Any] {
        let savedMember = RoutineEnforcement.defaults.string(forKey: "memberId") ?? ""
        let savedServer = RoutineEnforcement.defaults.string(forKey: "server") ?? ""
        guard (savedMember.isEmpty || savedMember == memberId) && (savedServer.isEmpty || savedServer == server) else {
            throw Exception(name: "RoutineMode", description: "This device was set up for a different child or family.")
        }
        try RoutineEnforcement.apply(enabled: false, locked: false, until: Date())
        if !simulator && AuthorizationCenter.shared.authorizationStatus == .approved {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                AuthorizationCenter.shared.revokeAuthorization { result in continuation.resume(with: result) }
            }
            guard AuthorizationCenter.shared.authorizationStatus != .approved else {
                throw Exception(name: "RoutineMode", description: "Apple still reports Screen Time approval. Open Kinwall again to finish removing management.")
            }
        }
        for key in ["selectionRevision", "selection", "allowedSelection", "previewCount", "previewAllowedCount", "allowedWebDomains", "allowedWebsitesOnly"] {
            RoutineEnforcement.defaults.removeObject(forKey: key)
        }
        RoutineEnforcement.defaults.set(memberId, forKey: "memberId")
        RoutineEnforcement.defaults.set(server, forKey: "server")
        RoutineEnforcement.defaults.set(true, forKey: "previewUnenrolled")
        return status()
    }
    private static func transfer(_ encoded: String) throws -> RoutineSelectionTransfer {
        guard encoded.utf8.count <= 174764, let data = Data(base64Encoded: encoded), data.count <= 131072,
              let value = try? JSONDecoder().decode(RoutineSelectionTransfer.self, from: data), value.version == 1 else {
            throw Exception(name: "RoutineMode", description: "The saved app choices could not be read. Choose apps again.")
        }
        guard simulator || value.preview == nil else {
            throw Exception(name: "RoutineMode", description: "Simulator choices cannot be used on a child’s device.")
        }
        guard value.allowed.categoryTokens.isEmpty, value.allowed.webDomainTokens.isEmpty, value.selected.webDomainTokens.isEmpty else {
            throw Exception(name: "RoutineMode", description: "Choose apps and categories to pause, and individual apps to keep available.")
        }
        return value
    }
    static func importSelection(memberId: String, server: String, encoded: String, revision: Int) throws -> [String: Any] {
        guard revision > 0, RoutineEnforcement.defaults.string(forKey: "memberId") == memberId,
              RoutineEnforcement.defaults.string(forKey: "server") == server,
              simulator || AuthorizationCenter.shared.authorizationStatus == .approved else {
            throw Exception(name: "RoutineMode", description: "Approve Screen Time on this child’s device before receiving app choices.")
        }
        let value = try transfer(encoded)
        RoutineEnforcement.selection = value.selected
        RoutineEnforcement.allowedSelection = value.allowed
        RoutineEnforcement.defaults.set(revision, forKey: "selectionRevision")
        if let preview = value.preview {
            RoutineEnforcement.defaults.set(preview.selectedApps + preview.selectedCategories, forKey: "previewCount")
            RoutineEnforcement.defaults.set(preview.allowedApps, forKey: "previewAllowedCount")
        }
        if RoutineEnforcement.defaults.bool(forKey: "enabled") && RoutineEnforcement.defaults.bool(forKey: "locked") && !simulator { RoutineEnforcement.shield() }
        return status()
    }
    static func choose(memberId: String, appMode: String, websiteList: Bool, encoded: String?) async throws -> [String: Any] {
        try requireSupportedHost()
        guard appMode == "selected" || appMode == "all" else {
            throw Exception(name: "RoutineMode", description: "Choose a valid app mode.")
        }
        let previous = try encoded.map { try transfer($0) }
        let presenter = try topPresenter()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
            let picker = RoutinePicker(simulator: simulator, appMode: appMode, websiteList: websiteList,
                initialSelected: previous?.selected ?? FamilyActivitySelection(includeEntireCategory: true),
                initialAllowed: previous?.allowed ?? FamilyActivitySelection(), initialPreview: previous?.preview ?? RoutinePreview(),
                save: { selected, allowed, preview in
                    do {
                        let value = RoutineSelectionTransfer(version: 1, selected: selected, allowed: allowed, preview: simulator ? preview : nil)
                        let data = try JSONEncoder().encode(value).base64EncodedString()
                        // No local enforcement state is changed on a guardian's device.
                        let result: [String: Any] = ["data": data,
                            "selectedApps": simulator ? preview.selectedApps : selected.applicationTokens.count,
                            "selectedCategories": simulator ? preview.selectedCategories : selected.categoryTokens.count,
                            "allowedApps": simulator ? preview.allowedApps : allowed.applicationTokens.count]
                        presenter.dismiss(animated: true) { continuation.resume(returning: result) }
                    } catch { presenter.dismiss(animated: true) { continuation.resume(throwing: error) } }
                }, cancel: { presenter.dismiss(animated: true) { continuation.resume(returning: ["cancelled": true]) } })
            let controller = UIHostingController(rootView: picker)
            controller.isModalInPresentation = true
            presenter.present(controller, animated: true)
        }
    }
    static func apply(json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8), let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let enabled = raw["enabled"] as? Bool, let locked = raw["locked"] as? Bool,
              let cutoff = raw["validUntil"] as? String,
              let until = ISO8601DateFormatter.fractional.date(from: cutoff) ?? ISO8601DateFormatter().date(from: cutoff) else {
            throw Exception(name: "RoutineMode", description: "The routine decision could not be read.")
        }
        let appMode = raw["appMode"] as? String ?? "selected"
        let calendar: RoutineCalendar?
        if let value = raw["calendar"] {
            guard let data = try? JSONSerialization.data(withJSONObject: value),
                  let decoded = try? JSONDecoder().decode(RoutineCalendar.self, from: data), decoded.isValid,
                  let date = raw["date"] as? String, date.count == 10 else {
                throw Exception(name: "RoutineMode", description: "The routine schedule could not be read.")
            }
            calendar = decoded
        } else { calendar = nil }
        guard appMode == "selected" || appMode == "all" else {
            throw Exception(name: "RoutineMode", description: "Choose a valid app mode.")
        }
        RoutineEnforcement.defaults.set(appMode, forKey: "appMode")
        let schoolOnly = raw["allowedWebsitesOnly"] as? Bool ?? false
        var domains = raw["allowedWebDomains"] as? [String] ?? []
        // The shell supplies the connected server's host, never a host claimed by the web page.
        if let host = raw["kinwallHost"] as? String, !host.isEmpty { domains.append(host) }
        RoutineEnforcement.defaults.set(schoolOnly, forKey: "allowedWebsitesOnly")
        RoutineEnforcement.defaults.set(domains, forKey: "allowedWebDomains")
        if simulator {
            RoutineEnforcement.defaults.set(enabled && (locked || until <= Date()), forKey: "locked")
        } else {
            guard AuthorizationCenter.shared.authorizationStatus == .approved else { return status() }
            let bonusUntil = (raw["bonusUntil"] as? String).flatMap { ISO8601DateFormatter.fractional.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            try RoutineEnforcement.apply(enabled: enabled, locked: locked, until: until, calendar: calendar, decisionDate: raw["date"] as? String, bonusUntil: bonusUntil)
        }
        return status()
    }
    static func setup(memberId: String, appMode: String, websiteList: Bool) async throws -> [String: Any] {
        try requireSupportedHost()
        guard appMode == "selected" || appMode == "all" else {
            throw Exception(name: "RoutineMode", description: "Choose a valid app mode.")
        }
        if !simulator { try await AuthorizationCenter.shared.requestAuthorization(for: .child) }
        let presenter = try topPresenter()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let controller = UIHostingController(rootView: RoutinePicker(simulator: simulator, appMode: appMode, websiteList: websiteList, save: { selected, allowed, preview in
                RoutineEnforcement.defaults.set(appMode, forKey: "appMode")
                RoutineEnforcement.selection = selected
                RoutineEnforcement.allowedSelection = allowed
                RoutineEnforcement.defaults.set(memberId, forKey: "memberId")
                RoutineEnforcement.defaults.set(preview.selectedApps + preview.selectedCategories, forKey: "previewCount")
                RoutineEnforcement.defaults.set(preview.allowedApps, forKey: "previewAllowedCount")
                if !simulator && RoutineEnforcement.defaults.bool(forKey: "locked") { RoutineEnforcement.shield() }
                presenter.dismiss(animated: true) { continuation.resume() }
            }, cancel: { presenter.dismiss(animated: true) { continuation.resume() } }))
            controller.isModalInPresentation = true
            presenter.present(controller, animated: true)
        }
        return status()
    }
}
// Try the demo on a physical device (RoutineDemo.swift). Never called for a paired family.
extension RoutineMode {
    // Leaving the demo ends its session: a prompt or picker still open from it changes nothing
    // afterwards, and the demo enforces again only after a new approval or choice.
    private static var demoSession = 0
    private static var demoOpen = false
    private static var demoPickerCancel: (() -> Void)?
    static func demoStatus() -> [String: Any] {
        if !simulator { RoutineDemo.expire() }
        let selection = RoutineDemo.selection
        return ["simulator": simulator, "demo": true, "authorized": !simulator && AuthorizationCenter.shared.authorizationStatus == .approved,
                "selected": selection.applicationTokens.count + selection.categoryTokens.count, "allowedApps": RoutineDemo.allowedSelection.applicationTokens.count,
                "hasAppChoices": RoutineDemo.hasChoices, "locked": RoutineDemo.locked, "memberId": ""]
    }
    // Apple's own individual prompt: one device plays both roles. A family's child device keeps
    // the .child approval it already has; only an approval the demo asked for is undone on leaving.
    static func demoAuthorize() async throws -> [String: Any] {
        try requireSupportedHost()
        let session = demoSession
        demoOpen = true
        if !simulator && AuthorizationCenter.shared.authorizationStatus != .approved {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            let granted = AuthorizationCenter.shared.authorizationStatus == .approved
            guard session == demoSession else {
                // Approved after the demo was left: undo it, as leaving would have.
                if granted && (RoutineEnforcement.defaults.string(forKey: "memberId") ?? "").isEmpty { await revokeDemoApproval() }
                throw Exception(name: "RoutineMode", description: "The demo ended. Try again.")
            }
            RoutineDemo.start(granted: granted)
        } else { RoutineDemo.start(granted: false) }
        return demoStatus()
    }
    /** Apple's picker for the demo child, saved only in the demo's keys; `preview` shows sample switches instead. */
    static func demoChoose(appMode: String, websiteList: Bool, preview: Bool) async throws -> [String: Any] {
        try requireSupportedHost()
        guard appMode == "selected" || appMode == "all" else {
            throw Exception(name: "RoutineMode", description: "Choose a valid app mode.")
        }
        let real = !preview && !simulator && AuthorizationCenter.shared.authorizationStatus == .approved
        let presenter = try topPresenter(), session = demoSession
        demoOpen = true
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
            let picker = RoutinePicker(simulator: !real, appMode: appMode, websiteList: websiteList,
                initialSelected: real ? RoutineDemo.selection : FamilyActivitySelection(includeEntireCategory: true),
                initialAllowed: real ? RoutineDemo.allowedSelection : FamilyActivitySelection(),
                save: { selected, allowed, sample in
                    demoPickerCancel = nil
                    guard session == demoSession else { presenter.dismiss(animated: true) { continuation.resume(returning: ["cancelled": true]) }; return }
                    if real {
                        RoutineDemo.start(granted: false)
                        RoutineDemo.selection = selected
                        RoutineDemo.allowedSelection = allowed
                        RoutineEnforcement.defaults.set(appMode, forKey: "demo.appMode")
                        if RoutineDemo.locked { RoutineDemo.shield() }
                    }
                    let result: [String: Any] = ["data": "",
                        "selectedApps": real ? selected.applicationTokens.count : sample.selectedApps,
                        "selectedCategories": real ? selected.categoryTokens.count : sample.selectedCategories,
                        "allowedApps": real ? allowed.applicationTokens.count : sample.allowedApps]
                    presenter.dismiss(animated: true) { continuation.resume(returning: result) }
                }, cancel: { demoPickerCancel = nil; presenter.dismiss(animated: true) { continuation.resume(returning: ["cancelled": true]) } })
            let controller = UIHostingController(rootView: picker)
            controller.isModalInPresentation = true
            demoPickerCancel = { presenter.dismiss(animated: true) { continuation.resume(returning: ["cancelled": true]) } }
            presenter.present(controller, animated: true)
        }
    }
    /** The demo's sample decision (web/src/mock-routine.ts), enforced with the demo's own store. */
    static func demoApply(json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8), let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let enabled = raw["enabled"] as? Bool, let locked = raw["locked"] as? Bool, let cutoff = raw["validUntil"] as? String,
              let until = ISO8601DateFormatter.fractional.date(from: cutoff) ?? ISO8601DateFormatter().date(from: cutoff) else {
            throw Exception(name: "RoutineMode", description: "The routine decision could not be read.")
        }
        guard demoOpen, !simulator, AuthorizationCenter.shared.authorizationStatus == .approved else { return demoStatus() }
        let bonusUntil = (raw["bonusUntil"] as? String).flatMap { ISO8601DateFormatter.fractional.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        try RoutineDemo.apply(enabled: enabled, locked: locked, until: max(until, bonusUntil ?? until), appMode: raw["appMode"] as? String == "all" ? "all" : "selected")
        return demoStatus()
    }
    /** Leaving the demo. A paired family's store, keys, monitors and approval are never touched. */
    static func demoClear() async {
        demoSession += 1; demoOpen = false
        let cancel = demoPickerCancel; demoPickerCancel = nil; cancel?()
        guard !ProcessInfo.processInfo.isiOSAppOnMac, RoutineDemo.reset(), !simulator,
              (RoutineEnforcement.defaults.string(forKey: "memberId") ?? "").isEmpty else { return }
        await revokeDemoApproval()
    }
    private static func revokeDemoApproval() async {
        guard AuthorizationCenter.shared.authorizationStatus == .approved else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            AuthorizationCenter.shared.revokeAuthorization { _ in continuation.resume() }
        }
    }
}
private struct RoutineSelectionTransfer: Codable {
    let version: Int
    let selected: FamilyActivitySelection
    let allowed: FamilyActivitySelection
    let preview: RoutinePreview?
}
private struct RoutinePreview: Codable {
    var games = true
    var videos = true
    var reading = true
    var calculator = false
    var browser = true
    var selectedApps: Int { videos ? 1 : 0 }
    var selectedCategories: Int { games ? 1 : 0 }
    var allowedApps: Int { (reading ? 1 : 0) + (calculator ? 1 : 0) + (browser ? 1 : 0) }
}
private struct RoutinePicker: View {
    let simulator: Bool
    let appMode: String
    let websiteList: Bool
    let save: (FamilyActivitySelection, FamilyActivitySelection, RoutinePreview) -> Void
    let cancel: () -> Void
    @State private var selected: FamilyActivitySelection
    @State private var allowed: FamilyActivitySelection
    @State private var keepingAvailable = false
    @State private var browserAllowed = true
    @State private var games = true
    @State private var videos = true
    @State private var readingAllowed = true
    @State private var calculatorAllowed = false
    init(simulator: Bool, appMode: String, websiteList: Bool,
         initialSelected: FamilyActivitySelection = RoutineEnforcement.selection,
         initialAllowed: FamilyActivitySelection = RoutineEnforcement.allowedSelection,
         initialPreview: RoutinePreview = RoutinePreview(),
         save: @escaping (FamilyActivitySelection, FamilyActivitySelection, RoutinePreview) -> Void, cancel: @escaping () -> Void) {
        self.simulator = simulator; self.appMode = appMode; self.websiteList = websiteList
        self.save = save; self.cancel = cancel
        _selected = State(initialValue: initialSelected); _allowed = State(initialValue: initialAllowed)
        _games = State(initialValue: initialPreview.games); _videos = State(initialValue: initialPreview.videos)
        _readingAllowed = State(initialValue: initialPreview.reading); _calculatorAllowed = State(initialValue: initialPreview.calculator)
        _browserAllowed = State(initialValue: initialPreview.browser)
    }
    var body: some View {
        NavigationStack {
            Group {
                if simulator {
                    Form {
                        Section(RoutineMode.simulator ? "Simulator preview" : "Demo preview") {
                            Text(RoutineMode.simulator ? "Apple Screen Time enforcement needs a physical child device. These choices preview the flow only." : "Screen Time wasn’t approved, so these sample choices only preview the flow. Nothing is blocked.")
                            Text(appMode == "all" ? "All apps are paused except allowed apps. Kinwall stays available." : "Pause categories, individual apps, or a combination. Allowed apps take priority.")
                            if appMode == "selected" {
                                Toggle("Pause Games category", isOn: $games)
                                Toggle("Pause Video player app", isOn: $videos)
                            }
                            Toggle("Keep Reading app available", isOn: $readingAllowed)
                            Toggle("Keep Calculator available", isOn: $calculatorAllowed)
                            if websiteList { Text("Safari stays available for allowed websites in this preview. On a real device, select Safari in Keep available.") }
                            else { Toggle("Keep Safari available", isOn: $browserAllowed) }
                        }
                    }
                } else {
                    VStack {
                        if appMode == "selected" {
                            Picker("Choose apps", selection: $keepingAvailable) {
                                Text("Pause").tag(false)
                                Text("Keep available").tag(true)
                            }.pickerStyle(.segmented).padding(.horizontal)
                        }
                        if appMode == "all" {
                            Text("All apps are paused except the apps you keep available. Kinwall stays available automatically.").font(.footnote).padding(.horizontal)
                        }
                        Text((keepingAvailable || appMode == "all") ? "Choose individual apps such as Safari, your school browser and essential tools. When Only allowed websites is on, include Safari or your school browser here. Allowed website rules still apply in the browser." : "Choose entertainment apps and categories to pause until the routine is complete. Configure allowed websites in Settings.")
                            .font(.footnote).padding(.horizontal)
                        FamilyActivityPicker(selection: (keepingAvailable || appMode == "all") ? $allowed : $selected)
                        if appMode == "selected" && !selected.webDomainTokens.isEmpty {
                            Text("Choose apps and categories here. Configure allowed websites in Settings.").font(.footnote).padding()
                        }
                        if !allowed.categoryTokens.isEmpty || !allowed.webDomainTokens.isEmpty {
                            Text("Under Keep available, choose individual apps rather than categories or websites.").font(.footnote).padding()
                        }
                    }
                }
            }
            .navigationTitle("Routine apps")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(selected, allowed, RoutinePreview(games: games, videos: videos, reading: readingAllowed, calculator: calculatorAllowed, browser: websiteList || browserAllowed)) }
                        .disabled(!simulator && ((appMode == "selected" && !selected.webDomainTokens.isEmpty) || !allowed.categoryTokens.isEmpty || !allowed.webDomainTokens.isEmpty)) }
            }
        }
    }
}
private extension ISO8601DateFormatter {
    static var fractional: ISO8601DateFormatter { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }
}
