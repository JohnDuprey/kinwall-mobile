import Foundation
import Testing
@testable import KinwallKit

@Suite struct LastReadTests {
    let ours = Connection(baseURL: URL(string: "https://ourfamily.example/")!, key: "kw_widgets_a")

    func fresh(_ name: String) throws -> UserDefaults {
        let d = try #require(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func offlineShowsThisSignInsLastAnswer() throws {
        let cache = LastRead(try fresh("LastRead.offline"))
        #expect(cache.value("List.default", for: ours, "groceries-1") == "groceries-1")
        #expect(cache.value("List.default", for: ours, nil as String?) == "groceries-1", "offline: the default list as last read")
    }

    @Test func anotherServerHouseholdOrSignInStartsEmpty() throws {
        let cache = LastRead(try fresh("LastRead.other"))
        _ = cache.value("List.default", for: ours, "groceries-1")
        _ = cache.value("Chores.2026-12-24", for: ours, ["c1"])
        let otherServer = Connection(baseURL: URL(string: "https://another.example/")!, key: ours.key)
        #expect(cache.value("List.default", for: otherServer, nil as String?) == nil)
        let newSignIn = Connection(baseURL: ours.baseURL, key: "kw_widgets_b") // a new sign-in or household mints a new key
        #expect(cache.value("List.default", for: newSignIn, nil as String?) == nil)
        #expect(cache.value("List.default", for: ours, nil as String?) == nil, "the last sign-in's rows went when it changed")
        #expect(cache.value("Chores.2026-12-24", for: ours, nil as [String]?) == nil)
    }

    @Test func signOutLeavesNothing() throws {
        let d = try fresh("LastRead.signout")
        let cache = LastRead(d)
        _ = cache.value("List.abc", for: ours, "rows")
        #expect(cache.value("List.abc", for: nil, nil as String?) == nil)
        #expect(!d.dictionaryRepresentation().keys.contains { $0.hasPrefix("kinwall.lastRead") }, "nothing kept, not even the sign-in's digest")
        #expect(cache.value("List.abc", for: ours, nil as String?) == nil)
    }

    @Test func theKeyIsNotWrittenDown() throws {
        let d = try fresh("LastRead.digest")
        _ = LastRead(d).value("List.abc", for: ours, "rows")
        let stored = d.dictionaryRepresentation().filter { $0.key.hasPrefix("kinwall.lastRead") }.map { "\($0.value)" }.joined()
        #expect(!stored.contains("kw_widgets_a"))
    }

    @Test func aKeychainThatCantBeReadIsNotASignOut() throws {
        struct Locked: ConnectionStore { // before the first unlock after a restart
            func load() throws -> Connection? { throw KeychainError(status: -25308) }
            func save(_ connection: Connection) throws {}
            func clear() throws {}
        }
        let d = try fresh("LastRead.locked")
        let cache = LastRead(d)
        _ = cache.value("Chores.2026-12-24", for: ours, ["c1"])
        #expect(Locked().isUnreadable)
        struct Garbled: ConnectionStore { // the item reads, but isn't a sign-in
            func load() throws -> Connection? { try JSONDecoder().decode(Connection.self, from: Data("{}".utf8)) }
            func save(_ connection: Connection) throws {}
            func clear() throws {}
        }
        #expect(!Garbled().isUnreadable, "only a Keychain error is 'can't read it now'")
        #expect(!MemoryConnectionStore(ours).isUnreadable && !MemoryConnectionStore().isUnreadable)
        #expect(cache.value("Chores.2026-12-24", from: Locked(), nil as [String]?) == nil, "whose rows they are can't be checked: none shown")
        #expect(cache.value("Chores.2026-12-24", from: MemoryConnectionStore(ours), nil as [String]?) == ["c1"], "but kept: this sign-in's again once readable")
        #expect(cache.value("Chores.2026-12-24", from: Locked(), nil as [String]?) == nil, "never another family's, either")
        #expect(cache.value("Chores.2026-12-24", from: MemoryConnectionStore(), nil as [String]?) == nil, "signed out: gone")
    }
}

@Suite struct NeedsSignInTests {
    @Test func onlyARevokedKeyAsksToSignIn() {
        #expect(APIError.needsSignIn(APIError(status: 401, message: "unauthorized")))
        #expect(!APIError.needsSignIn(APIError.unreachable), "no answer: can't reach")
        #expect(!APIError.needsSignIn(APIError(status: 500, message: "down")))
        #expect(!APIError.needsSignIn(URLError(.notConnectedToInternet)))
    }
}
