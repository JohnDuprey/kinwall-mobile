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
            PendingListChanges.use(ours.connection, d)
            var pending = PendingListChanges.load(for: ours, d)
            pending.setDone(true, item: "milk", in: "groceries")
            pending.save(d)
            PendingListChanges.use(ours.connection, d) // a repeated iPhone context is the same sign-in
            #expect(PendingListChanges.load(for: ours, d) == pending)
            PendingListChanges.use(other.connection, d)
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
        PendingListChanges.use(ours.connection, d)
        var pending = PendingListChanges.load(for: ours, d)
        pending.add("Milk", to: "groceries")
        pending.save(d)
        PendingListChanges.clear(d)
        pending.save(d)
        #expect(d.data(forKey: "pendingListChanges") == nil)
        #expect(PendingListChanges.load(for: ours, d).isEmpty)
    }

    @Test func legacyUnownedChangesAreAdopted() throws {
        let name = "PendingLegacy.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        var legacy = PendingListChanges()
        legacy.add("Milk", to: "groceries")
        legacy.setDone(true, item: "eggs", in: "groceries")
        d.set(try JSONEncoder().encode(legacy), forKey: "pendingListChanges")
        PendingListChanges.use(ours.connection, d)
        #expect(PendingListChanges.load(for: ours, d).changes == legacy.changes)
        let before = d.dictionaryRepresentation() as NSDictionary
        #expect(PendingListChanges.load(for: KinwallClient(baseURL: ours.baseURL, key: "stale"), d).isEmpty)
        #expect(before == d.dictionaryRepresentation() as NSDictionary)
    }
}

extension ClientTests {
    @Test func pendingTicksNeverUseAnotherSignInOrContinueAfterSignOut() async throws {
        let name = "PendingSending.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let ours = KinwallClient(baseURL: base, key: "watch-a", session: stubSession())
        let other = KinwallClient(baseURL: base, key: "watch-b", session: stubSession())
        PendingListChanges.use(ours.connection, d)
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

extension ClientTests {
    @MainActor @Test func sharedSenderKeepsEditsDuringAnAddAndDoesNotSendTwice() async throws {
        let name = "SharedPending.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "watch-a", session: stubSession())
        PendingListChanges.use(client.connection, d)
        let queue = WatchListQueue(d)
        queue.add("Milk", to: "groceries", for: client)
        queue.setDone(true, item: "eggs", in: "groceries", for: client)
        StubProtocol.seen = []
        StubProtocol.handler = { _ in
            if StubProtocol.seen.count == 1 {
                let edited = DispatchSemaphore(value: 0)
                Task { @MainActor in
                    queue.setDone(false, item: "eggs", in: "groceries", for: client)
                    await queue.flush(client) // another page refreshes during the add
                    edited.signal()
                }
                _ = edited.wait(timeout: .now() + 5)
            }
            return (200, Data(#"{"id":"milk","listId":"groceries","title":"Milk","done":false}"#.utf8))
        }
        await queue.flush(client)
        #expect(StubProtocol.seen.filter { $0.httpMethod == "POST" }.count == 1)
        #expect(StubProtocol.seen.count == 2)
        #expect(queue.value(for: client).isEmpty)
        let body = try JSONSerialization.jsonObject(with: #require(StubProtocol.seen.last?.httpBody)) as? [String: Bool]
        #expect(body?["done"] == false)
    }
}
