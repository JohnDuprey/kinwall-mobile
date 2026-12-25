import Foundation
import Testing
@testable import KinwallKit

@Suite struct PendingListOwnerTests {
    let ours = KinwallClient(baseURL: URL(string: "https://ourfamily.example/")!, key: "watch-a")

    @Test func anotherKeyOrServerDropsUnsentChanges() throws {
        for other in [KinwallClient(baseURL: ours.baseURL, key: "watch-b"),
                      KinwallClient(baseURL: URL(string: "https://another.example/")!, key: "watch-a")] {
            let name = "PendingOwner.\(UUID())"
            let d = try #require(UserDefaults(suiteName: name))
            defer { d.removePersistentDomain(forName: name) }
            var pending = PendingListChanges.load(for: ours, d)
            pending.setDone(true, item: "milk", in: "groceries")
            pending.save(d)
            PendingListChanges.use(ours.connection, d) // a repeated iPhone context is the same sign-in
            #expect(PendingListChanges.load(for: ours, d) == pending)
            #expect(PendingListChanges.load(for: other, d).isEmpty)
            pending.save(d) // a save returning late from the old page cannot restore it
            #expect(PendingListChanges.load(for: other, d).isEmpty)
            #expect(PendingListChanges.load(for: ours, d).isEmpty)
        }
    }

    @Test func signOutClearsAndLateSaveCannotRestoreChanges() throws {
        let name = "PendingSignOut.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        var pending = PendingListChanges.load(for: ours, d)
        pending.add("Milk", to: "groceries")
        pending.save(d)
        PendingListChanges.clear(d)
        pending.save(d)
        #expect(d.data(forKey: "pendingListChanges") == nil)
        #expect(PendingListChanges.load(for: ours, d).isEmpty)
    }

    @Test func legacyUnownedChangesAreDropped() throws {
        let name = "PendingLegacy.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        var legacy = PendingListChanges()
        legacy.add("Milk", to: "groceries")
        d.set(try JSONEncoder().encode(legacy), forKey: "pendingListChanges")
        #expect(PendingListChanges.load(for: ours, d).isEmpty)
    }
}

extension ClientTests {
    @Test func pendingTicksNeverUseAnotherSignInOrContinueAfterSignOut() async throws {
        let name = "PendingSending.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let ours = KinwallClient(baseURL: base, key: "watch-a", session: stubSession())
        let other = KinwallClient(baseURL: base, key: "watch-b", session: stubSession())
        var pending = PendingListChanges.load(for: ours, d)
        pending.setDone(true, item: "milk", in: "groceries")
        pending.setDone(true, item: "eggs", in: "groceries")
        pending.save(d)
        StubProtocol.seen = []
        await pending.flush(other, d)
        #expect(StubProtocol.seen.isEmpty)
        #expect(pending.changes.count == 2)
        StubProtocol.handler = { _ in
            PendingListChanges.clear(d) // the iPhone signs out while the first tick is saving
            return (200, Data("{}".utf8))
        }
        await pending.flush(ours, d)
        #expect(StubProtocol.seen.count == 1)
        pending.save(d)
        #expect(PendingListChanges.load(for: ours, d).isEmpty)
    }
}
