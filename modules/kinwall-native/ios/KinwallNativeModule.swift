import ExpoModulesCore
import WidgetKit
import WatchConnectivity
import Security
import ActivityKit
import DeviceCheck
import UIKit

/// What the shell can't do from JavaScript: reload the widgets' timelines, hand the Watch its key
/// over WatchConnectivity (src/sharedKey.ts mints it; targets/watch keeps it), and keep keys in
/// the Keychain exactly as KinwallKit's KeychainConnectionStore does (expo-secure-store adds a
/// suffix to the service name, which the widgets, Watch and Siri wouldn't find).
public class KinwallNativeModule: Module {
    private let watch = WatchBridge()
    private let printing = PagePrinting()

    // ActivityKit may deliver its first token before React Native has attached a listener.
    // Keep the newest token per activity so JS can replay it immediately after subscribing.
    private let activityTokenLock = NSLock()
    private var activityTokens: [String: [String: Any]] = [:]
    private func emitActivityToken(_ token: [String: Any]) {
        let key = (token["kind"] as? String ?? "") + ":" + (token["activity"] as? String ?? "")
        activityTokenLock.lock()
        if token["discarded"] as? Bool == true {
            if activityTokens[key]?["instance"] as? String == token["instance"] as? String { activityTokens.removeValue(forKey: key) }
        } else {
            activityTokens[key] = token
            if activityTokens.count > 8 {
                let alternatives = activityTokens.keys.sorted().filter { $0 != key && !$0.hasPrefix("start:") }
                if let old = alternatives.first(where: { !$0.hasPrefix("update:medication:") }) ?? alternatives.first {
                    activityTokens.removeValue(forKey: old)
                }
            }
        }
        activityTokenLock.unlock()
        sendEvent("activityToken", token)
    }

    public func definition() -> ModuleDefinition {
        Name("KinwallNative")
        Function("printSupported") { UIPrintInteractionController.isPrintingAvailable }
        AsyncFunction("printCurrentPage") { (viewTag: Int, title: String) in
            guard let host = self.appContext?.findView(withTag: viewTag, ofType: UIView.self) else {
                throw Exception(name: "PrintError", description: "The recipe is not ready to print.")
            }
            try self.printing.printPage(in: host, title: title)
        }.runOnQueue(.main)
        Function("routineSupported") { !ProcessInfo.processInfo.isiOSAppOnMac }
        AsyncFunction("routineStatus") { await RoutineMode.status() }
        AsyncFunction("routineUnenroll") { (memberId: String, server: String) in try await RoutineMode.unenroll(memberId: memberId, server: server) }
        AsyncFunction("routineAuthorize") { (memberId: String, server: String) in try await RoutineMode.authorize(memberId: memberId, server: server) }
        AsyncFunction("routineChoose") { (memberId: String, appMode: String, websiteList: Bool, encoded: String?) in try await RoutineMode.choose(memberId: memberId, appMode: appMode, websiteList: websiteList, encoded: encoded) }
        AsyncFunction("routineImportSelection") { (memberId: String, server: String, encoded: String, revision: Int) in try await RoutineMode.importSelection(memberId: memberId, server: server, encoded: encoded, revision: revision) }
        AsyncFunction("routineSetup") { (memberId: String, appMode: String, websiteList: Bool) in try await RoutineMode.setup(memberId: memberId, appMode: appMode, websiteList: websiteList) }
        AsyncFunction("routineApply") { (json: String) in try await RoutineMode.apply(json: json) }
        AsyncFunction("routineDemoStatus") { await RoutineMode.demoStatus() }
        AsyncFunction("routineDemoAuthorize") { try await RoutineMode.demoAuthorize() }
        AsyncFunction("routineDemoChoose") { (appMode: String, websiteList: Bool, preview: Bool) in try await RoutineMode.demoChoose(appMode: appMode, websiteList: websiteList, preview: preview) }
        AsyncFunction("routineDemoApply") { (json: String) in try await RoutineMode.demoApply(json: json) }
        AsyncFunction("routineDemoClear") { await RoutineMode.demoClear() }
        Events("watchStateChanged", "activityToken", "link", "cookingTimerChanged")
        Function("cookingTimerChanges") { CookingTimerControls.changes() }
        // Weak all the way down: the observers and watch.onChange outlive this closure, and a strong
        // outer capture would make the inner [weak self] pointless.
        OnCreate { [weak self] in
            NotificationCenter.default.addObserver(forName: CookingTimerControls.changed, object: nil, queue: .main) { [weak self] _ in self?.sendEvent("cookingTimerChanged") }
            NotificationCenter.default.addObserver(forName: PendingLink.posted, object: nil, queue: .main) { [weak self] _ in self?.sendEvent("link") }
            self?.watch.onChange = { [weak self] in self?.sendEvent("watchStateChanged") }
            self?.watch.start()
            LiveActivities.watchPush { [weak self] token in self?.emitActivityToken(token) }
        }
        Function("activityPushTokens") { () -> [[String: Any]] in
            self.activityTokenLock.lock()
            defer { self.activityTokenLock.unlock() }
            return Array(self.activityTokens.values)
        }
        /// Live Activities (LiveActivities.swift): `payload` is the web app's JSON for that kind; a
        /// cooking one also sets its timers' alarms (CookingAlarms.swift).
        /// `colors` the family's (#RRGGBB bg, fg, accent), or nil for Kinwall's.
        AsyncFunction("activitySet") { [weak self] (kind: String, payload: String, colors: [String: String]?) in
            let theme = colors.flatMap { c in c["bg"].flatMap { bg in c["fg"].flatMap { fg in c["accent"].map { KinwallActivityAttributes.Colors(bg: bg, fg: fg, accent: $0) } } } }
            if kind == "cooking" { try await CookingTimerControls.set(json: payload, colors: theme); return }
            try await LiveActivities.set(kind: kind, json: payload, colors: theme) { [weak self] token in self?.emitActivityToken(token) }
        }
        AsyncFunction("activityEnd") { (kind: String?) in
            if kind == nil || kind == "cooking" { try await CookingTimerControls.clear() }
            if let kind { await LiveActivities.end(kind: kind) } else { await LiveActivities.endAll() }
        }
        AsyncFunction("activityMedicineOwnership") { (owned: Bool) -> [String] in await LiveActivities.setMedicineOwnership(owned) }
        AsyncFunction("activityEndStale") { await LiveActivities.endStale() }
        /// After src/reminders.ts schedules: the Focus tag and Time Sensitive (Reminders.swift).
        AsyncFunction("tagReminders") { await Reminders.tag() }
        /// Off in iPhone Settings → Kinwall → Live Activities (the web app says so in its Notifications section).
        Function("activitiesEnabled") { ActivityAuthorizationInfo().areActivitiesEnabled }
        AsyncFunction("pushEncryption") { (live: Bool) -> [String: Any]? in
            PushStore.announcement(live: live)
        }
        AsyncFunction("clearPushEncryption") { PushStore.clear() }
        Function("openPush") { (json: String) -> [String: String]? in
            guard let box = try? JSONDecoder().decode(PushBox.self, from: Data(json.utf8)),
                  let message = try? PushStore.open(box) else { return nil }
            return ["type": message.type, "server": message.server, "url": message.url ?? ""]
        }
        Function("pushEnabled") { LiveActivities.pushEnabled }
        Function("appAttestSupported") { AppAttest.supported }
        AsyncFunction("appAttestGenerateKey") { try await AppAttest.generateKey() }
        AsyncFunction("appAttestKey") { (key: String, challenge: String) in
            do { return try await AppAttest.proof(key: key, data: challenge, initial: true) }
            catch {
                let invalid = (error as NSError).domain == DCError.errorDomain && (error as NSError).code == DCError.invalidKey.rawValue
                throw Exception(name: "AppAttestError", description: "App verification failed", code: invalid ? "ERR_APP_ATTEST_INVALID_KEY" : "ERR_APP_ATTEST")
            }
        }
        AsyncFunction("appAttestAssertion") { (key: String, data: String) in
            do { return try await AppAttest.proof(key: key, data: data, initial: false) }
            catch {
                let invalid = (error as NSError).domain == DCError.errorDomain && (error as NSError).code == DCError.invalidKey.rawValue
                throw Exception(name: "AppAttestError", description: "App verification failed", code: invalid ? "ERR_APP_ATTEST_INVALID_KEY" : "ERR_APP_ATTEST")
            }
        }
        /// `shared`: the group the widgets, Watch and Siri read (SharedKeychain.group).
        AsyncFunction("keychainGet") { (service: String, shared: Bool) -> String? in
            if let value = Keychain.read(Keychain.query(service, shared)) { return value }
            // Earlier builds put the app-only items in the shared group: move one across on its first read.
            guard !shared, Keychain.query(service, false)[kSecAttrAccessGroup as String] != nil,
                  let old = Keychain.read(Keychain.query(service, true)) else { return nil }
            if (try? Keychain.write(Keychain.query(service, false), old)) != nil { SecItemDelete(Keychain.query(service, true) as CFDictionary) }
            return old
        }
        AsyncFunction("keychainSet") { (service: String, shared: Bool, value: String?) in
            guard let value else {
                SecItemDelete(Keychain.query(service, shared) as CFDictionary)
                if !shared, Keychain.query(service, false)[kSecAttrAccessGroup as String] != nil {
                    SecItemDelete(Keychain.query(service, true) as CFDictionary) // an earlier build's copy
                }
                return
            }
            try Keychain.write(Keychain.query(service, shared), value)
            // Saved in the app's own group: only now drop an earlier build's copy in the shared one.
            if !shared, Keychain.query(service, false)[kSecAttrAccessGroup as String] != nil {
                SecItemDelete(Keychain.query(service, true) as CFDictionary)
            }
        }
        /// Spotlight (Spotlight.swift): replace the family's items, or clear them on sign-out.
        AsyncFunction("spotlightSet") { (items: [[String: String]]) in try await Spotlight.replace(items) }
        AsyncFunction("spotlightClear") { try await Spotlight.clear() }
        /// A link an App Intent left for the web app (PendingLink), once.
        Function("takeLink") { PendingLink.take() }
        Function("reloadWidgets") { WidgetCenter.shared.reloadAllTimelines() }
        Function("watchAppInstalled") { self.watch.installed }
        /// Delivered whenever the Watch is next reachable: {server, key}, or {signedOut: true}. The
        /// timers the Watch mirrors (WatchBridge.send) ride along in the same context.
        Function("updateWatch") { (context: [String: Any]) in
            guard self.watch.installed else { return }
            try WCSession.default.updateApplicationContext(context.merging(WCSession.default.applicationContext.filter { $0.key == "timers" }) { new, _ in new })
        }
    }
}

final class WatchBridge: NSObject, WCSessionDelegate {
    var onChange: (() -> Void)?
    var installed: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }
    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { onChange?() }
    func sessionWatchStateDidChange(_ session: WCSession) { onChange?() } // e.g. the Watch app was just installed
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() } // switched to another Watch

    /// The timers the Watch mirrors (its Timers page and My chores), as JSON next to the key in the
    /// application context, so the Watch gets the latest whenever it's next in reach.
    static func send(timers: [CookingTimerState.Timer]) {
        let s = WCSession.default
        guard WCSession.isSupported(), s.activationState == .activated, s.isPaired, s.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(timers) else { return }
        var context = s.applicationContext
        context["timers"] = data
        try? s.updateApplicationContext(context)
    }

    /// Pause or Start from the Watch, the same revision-checked change as the Live Activity's button.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        // The Watch's Timers page, just scrolled to: the timers as they are now.
        if message["timers"] as? Bool == true {
            replyHandler(["timers": (try? JSONEncoder().encode(CookingTimerState.load().timers)) ?? Data("[]".utf8)])
            return
        }
        guard let id = message["timerId"] as? Double, let start = message["start"] as? Bool,
              let endsAt = message["endsAt"] as? Double, let revision = message["revision"] as? String else { replyHandler(["ok": false]); return }
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            do { try await CookingTimerControls.change(id: id, start: start, expectedEnd: endsAt, expectedRevision: revision); reply(["ok": true]) }
            catch { reply(["ok": false]) }
        }
    }
}

enum Keychain {
    /// KinwallKit's KeychainConnectionStore query: account "household", the service, and the group.
    /// `shared`: the group the widgets, share extension and Siri also read. Otherwise the app's own
    /// group, its application identifier (prefix + bundle ID), which no extension has: without an
    /// explicit group an item lands in the first of keychain-access-groups, the shared one.
    static func query(_ service: String, _ shared: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "household"]
        if let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String, !prefix.isEmpty, !prefix.hasPrefix("$("),
           let app = Bundle.main.bundleIdentifier {
            q[kSecAttrAccessGroup as String] = prefix + (shared ? "family.kinwall.shared" : app)
        }
        return q
    }

    static func read(_ query: [String: Any]) -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Kept on this device only: sign-ins and keys never go into a backup or onto another phone.
    static func write(_ q: [String: Any], _ value: String) throws {
        let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(q.merging(attrs) { $1 } as CFDictionary, nil) }
        if status != errSecSuccess { throw Exception(name: "KeychainError", description: "Keychain status \(status)") }
    }
}
