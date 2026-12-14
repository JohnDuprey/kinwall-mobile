import Foundation
import Security
import SystemConfiguration

@MainActor final class DaemonModel {
    let store: RootStore
    let directory = AccountDirectory()
    var samples: [UInt32: DecisionSample] = [:]
    var lastAttempt: [UInt32: TimeInterval] = [:]
    var refreshing: Set<UInt32> = []
    var heartbeats: [UInt32: TimeInterval] = [:]
    var lastKick: [UInt32: TimeInterval] = [:]
    var lastManaged: [UInt32: Bool] = [:]
    struct Pairing { let server: String; let id: String; let token: String; let expires: Date; let uuid: String; let code: String }
    var pending: [UInt32: Pairing] = [:]
    var editing: Set<UInt32> = []
    var timer: Timer?
    var network: SCDynamicStore?
    init() throws {
        store = try RootStore()
        for mapping in store.mappings {
            if var decision = store.decision(mapping.accountUUID), let checked = MacDecision.instant(decision.checkedAt) {
                decision.checkedAt = ISO8601DateFormatter().string(from: max(checked, Date()))
                samples[mapping.uid] = .init(decision: decision, receivedAt: Monotonic.now(), restored: true)
            }
        }
    }
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // A network interface/address change triggers a fresh authenticated poll.
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        network = SCDynamicStoreCreate(nil, macService as CFString, { _, _, info in
            guard let info else { return }
            let model = Unmanaged<DaemonModel>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in model.lastAttempt.removeAll() }
        }, &context)
        if let network {
            SCDynamicStoreSetNotificationKeys(network, nil, ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] as CFArray)
            SCDynamicStoreSetDispatchQueue(network, .main)
        }
        tick()
    }
    func state(_ mapping: AccountMapping, accounts: [LocalAccount]) -> SessionState {
        guard let account = accounts.first(where: { $0.uid == mapping.uid }), mapping.manages(account) else {
            return .init(managed: false, locked: false, title: "This account isn't managed")
        }
        var state = samples[mapping.uid]?.state(at: Monotonic.now()) ?? SessionState()
        state.allowlist = mapping.allowlist; state.server = mapping.server
        return state
    }
    func tick() {
        guard let accounts = try? directory.list() else { return } // Directory failure never grants access.
        let now = Monotonic.now()
        for mapping in store.mappings {
            let state = state(mapping, accounts: accounts)
            if lastManaged[mapping.uid] != state.managed { lastAttempt[mapping.uid] = nil }
            lastManaged[mapping.uid] = state.managed
            let interval: Double = state.locked ? 60 : 300
            if now - (lastAttempt[mapping.uid] ?? -1000) >= interval { refresh(mapping) }
            guard state.managed, now - (heartbeats[mapping.uid] ?? -1000) > 8,
                  now - (lastKick[mapping.uid] ?? -1000) > 10 else { continue }
            lastKick[mapping.uid] = now
            // A GUI domain exists independently for each logged-in user, including switched-away sessions.
            // No domain means logged out; kickstart fails harmlessly. Never run an app as root.
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["enable", "gui/\(mapping.uid)/\(macAgent)"]
            process.terminationHandler = { _ in
                let restart = Process(); restart.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                restart.arguments = ["kickstart", "gui/\(mapping.uid)/\(macAgent)"]
                restart.standardOutput = FileHandle.nullDevice; restart.standardError = FileHandle.nullDevice
                try? restart.run()
            }
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }
    func refresh(_ mapping: AccountMapping) {
        guard !refreshing.contains(mapping.uid) else { return }
        refreshing.insert(mapping.uid); lastAttempt[mapping.uid] = Monotonic.now()
        Task { @MainActor in
            defer { refreshing.remove(mapping.uid) }
            do {
                let api = KinwallAPI(server: mapping.server, key: try store.credential(mapping.accountUUID))
                let began = Monotonic.now()
                let data = try await api.request("GET", "routine-mode/\(mapping.memberID)")
                let decision = try JSONDecoder().decode(MacDecision.self, from: data)
                guard store.mappings.contains(mapping) else { return } // Ignore responses after unpair/config change.
                guard MacDecision.instant(decision.checkedAt) != nil, MacDecision.instant(decision.validUntil) != nil,
                      decision.calendar.isValid else { throw HelperError.message("Invalid routine decision.") }
                samples[mapping.uid] = .init(decision: decision, receivedAt: Monotonic.now(), roundTrip: Monotonic.now() - began)
                try store.saveDecision(decision, uuid: mapping.accountUUID)
                let accounts = try directory.list(), current = state(mapping, accounts: accounts)
                var body: [String: Any] = ["authorized": current.managed && decision.enrolled != false,
                    "locked": current.locked, "appliedRevision": 0, "platform": "macos"]
                if let revision = decision.enrollmentRevision { body["enrollmentRevision"] = revision }
                _ = try await api.request("PUT", "routine-mode/\(mapping.memberID)/device", body: body)
            } catch {
                // Retain last authenticated decision. Expiry continues on the monotonic clock.
                // No credentials, decisions or children's chore titles go into logs.
                NSLog("Kinwall: routine refresh failed for a mapped account")
            }
        }
    }
    func handle(_ command: Command, caller: UInt32) async throws -> Response {
        let accounts = try directory.list()
        if command.operation == "state" || command.operation == "check" {
            guard let mapping = store.mappings.first(where: { $0.uid == caller }) else {
                return .init(state: .init(managed: false, locked: false))
            }
            heartbeats[caller] = Monotonic.now()
            if command.operation == "check", Monotonic.now() - (lastAttempt[caller] ?? -1000) >= 5 { refresh(mapping) }
            return .init(state: state(mapping, accounts: accounts))
        }
        guard HelperOperation.allowed(command.operation, admin: try directory.isAdmin(caller)) else { throw HelperError.message("A grown-up with a Mac administrator account must change setup.") }
        if command.operation == "list" { return .init(accounts: accounts, mappings: store.mappings) }
        if command.operation == "uninstall" {
            guard editing.isEmpty else { throw HelperError.message("An account is being updated. Try again shortly.") }
            var offline = false
            for mapping in store.mappings where !(try await unpair(mapping)) { offline = true }
            try startUninstall()
            return .init(message: offline
                ? "Kinwall Helper is being removed. Some device keys could not be revoked; remove them in Kinwall Settings → Family when online."
                : "Kinwall Helper is being removed.")
        }
        guard let uid = command.uid else {
            throw HelperError.message("Choose a local account.")
        }
        if command.operation == "preview" {
            // Read only: no refresh, heartbeat, or server report for the child.
            guard let mapping = store.mappings.first(where: { $0.uid == uid }) else { throw HelperError.message("Pair this account first.") }
            return .init(state: state(mapping, accounts: accounts))
        }
        guard !editing.contains(uid) else { throw HelperError.message("This account is being updated. Try again shortly.") }
        editing.insert(uid); defer { editing.remove(uid) }
        if command.operation == "unpair" {
            guard let mapping = store.mappings.first(where: { $0.uid == uid }) else { return .init(message: "Already unpaired.") }
            return .init(message: try await unpair(mapping) ? "Account unpaired." : "Account unpaired on this Mac. Remove its device key in Kinwall Settings when online.")
        }
        guard let account = accounts.first(where: { $0.uid == uid }) else { throw HelperError.message("Choose a local account.") }
        guard !account.admin else { throw HelperError.message("Administrator accounts are excluded. Use a standard child account.") }
        if command.operation == "allowlist" {
            guard let index = store.mappings.firstIndex(where: { $0.manages(account) }) else { throw HelperError.message("Pair this account first.") }
            let ids = Array(Set(command.allowlist ?? [])).sorted()
            guard ids.count <= 100, ids.allSatisfy({ $0.count <= 255 && $0.range(of: "^[A-Za-z0-9][A-Za-z0-9.-]+$", options: .regularExpression) != nil }) else {
                throw HelperError.message("Choose valid application bundle identifiers.")
            }
            store.mappings[index].allowlist = ids; try store.save()
            return .init(message: "Allowed apps saved on this Mac.")
        }
        if command.operation == "begin" {
            guard !store.mappings.contains(where: { $0.uid == uid }) else { throw HelperError.message("Unpair this account before pairing it again.") }
            let server = try KinwallAPI.origin(command.server ?? "")
            let data = try await KinwallAPI(server: server).object("POST", "pair")
            guard let id = data["pairingId"] as? String, let token = data["pollToken"] as? String,
                  let code = data["code"] as? String, let expires = data["expiresAt"] as? String,
                  let expiry = MacDecision.instant(expires) else { throw HelperError.message("Could not start pairing.") }
            pending[uid] = .init(server: server, id: id, token: token, expires: expiry, uuid: account.uuid, code: code)
            return .init(code: code, message: "Approve this code in Kinwall Settings → Family as a kid's device. Name it \(Host.current().localizedName ?? "Mac") – \(account.name).")
        }
        if command.operation == "poll" {
            guard let pair = pending[uid], pair.uuid == account.uuid, pair.expires > Date() else { throw HelperError.message("Pairing expired. Start again.") }
            let api = KinwallAPI(server: pair.server)
            let result = try await api.object("POST", "pair/poll", body: ["pairingId": pair.id, "pollToken": pair.token])
            guard let key = result["key"] as? String else { return .init(code: pair.code, message: "Waiting for approval in Kinwall Settings → Family.") }
            pending[uid] = nil
            let paired = KinwallAPI(server: pair.server, key: key)
            do {
                let identity = try await paired.object("GET", "me")
                guard identity["scope"] as? String == "display", result["kind"] as? String == "kid",
                      let owner = identity["owner"] as? String, owner != "shared",
                      owner.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil,
                      let fresh = try directory.list().first(where: { $0.uid == uid }), !fresh.admin, fresh.uuid == pair.uuid,
                      !store.mappings.contains(where: { $0.uid == uid }) else { throw HelperError.message("Approve this pairing as a kid's device for a standard account.") }
                try store.removeDecision(pair.uuid)
                try store.saveCredential(key, uuid: pair.uuid)
                let mapping = AccountMapping(uid: uid, accountUUID: pair.uuid, server: pair.server, memberID: owner, allowlist: [])
                store.mappings.append(mapping); try store.save(); refresh(mapping)
                return .init(message: "Paired. Sign in to the child's standard account to check Free time.")
            } catch {
                _ = try? await paired.request("DELETE", "device-keys/self")
                throw error
            }
        }
        throw HelperError.message("Unknown helper request.")
    }
    /// Removes the mapping, credential and cached decision. Returns whether the server revoked the key.
    func unpair(_ mapping: AccountMapping) async throws -> Bool {
        let key = try? store.credential(mapping.accountUUID)
        let api = KinwallAPI(server: mapping.server, key: key)
        // Always permit the local administrator to remove management, even if a key
        // was already revoked remotely or the server is offline.
        var revoked = false
        if key != nil { revoked = (try? await api.request("DELETE", "device-keys/self")) != nil }
        try store.removeDecision(mapping.accountUUID)
        store.mappings.removeAll { $0.uid == mapping.uid }; try store.save()
        try store.removeCredential(mapping.accountUUID); samples[mapping.uid] = nil; pending[mapping.uid] = nil
        return revoked
    }
    /// Runs the packaged uninstall script in its own session, so booting out this daemon,
    /// its last step, cannot kill it. The script waits for this reply first.
    func startUninstall() throws {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes); defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        var pid = pid_t()
        let status = macUninstaller.withCString { path in
            var argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
            defer { free(argv[0]) }
            return posix_spawn(&pid, path, nil, &attributes, &argv, environ)
        }
        guard status == 0 else { throw HelperError.message("Could not start the uninstaller. Try again, or remove Kinwall Helper by hand.") }
    }
}
final class ConnectionHandler: NSObject, HelperService {
    let uid: UInt32
    let model: DaemonModel
    init(uid: UInt32, model: DaemonModel) { self.uid = uid; self.model = model }
    func request(_ data: Data, reply: @escaping (Data) -> Void) {
        guard data.count <= 65536 else { reply(Data()); return }
        Task { @MainActor in
            let response: Response
            do { response = try await model.handle(JSONDecoder().decode(Command.self, from: data), caller: uid) }
            catch { response = .init(error: error.localizedDescription) }
            reply((try? JSONEncoder().encode(response)) ?? Data())
        }
    }
}
final class Listener: NSObject, NSXPCListenerDelegate {
    let model: DaemonModel
    init(model: DaemonModel) { self.model = model }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        do { connection.setCodeSigningRequirement(try Signing.requirement(identifier: "family.kinwall.mac.helper")) }
        catch { return false }
        connection.exportedInterface = NSXPCInterface(with: HelperService.self)
        connection.exportedObject = ConnectionHandler(uid: connection.effectiveUserIdentifier, model: model)
        connection.resume(); return true
    }
}
