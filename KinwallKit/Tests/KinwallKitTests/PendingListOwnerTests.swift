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
    @MainActor @Test(arguments: [200, 403]) func pendingTicksNeverUseAnotherSignInOrContinueAfterSignOut(status: Int) async throws {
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
        let queue = WatchListQueue(d)
        await queue.flush(other)
        #expect(StubProtocol.seen.isEmpty)
        #expect(queue.value(for: ours).changes == pending.changes)
        StubProtocol.handler = { _ in
            PendingListChanges.clear(d) // the iPhone signs out while the first tick is saving
            return (status, Data("{}".utf8))
        }
        #expect(await queue.flush(ours).isEmpty)
        #expect(StubProtocol.seen.count == 1)
        #expect(queue.refusals(for: ours, in: "groceries").isEmpty)
        pending.save(d)
        #expect(PendingListChanges.load(for: ours, d).isEmpty)
    }
}

extension ClientTests {
    @MainActor @Test func sendingAddCannotBeTickedUntilTheServerReturnsIt() async throws {
        let name = "SendingAdd.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, d)
        let queue = WatchListQueue(d)
        queue.add("Milk", to: "groceries", for: client)
        guard case let .add(id, _, _) = try #require(queue.value(for: client).changes.first) else {
            Issue.record("Expected a pending add"); return
        }
        #expect(!queue.isSending(item: id, for: client))
        StubProtocol.seen = []
        StubProtocol.handler = { _ in
            let checked = DispatchSemaphore(value: 0)
            Task { @MainActor in
                #expect(queue.isSending(item: id, for: client))
                queue.setDone(true, item: id, in: "groceries", for: client)
                #expect(queue.value(for: client).changes == [.add(id: id, listId: "groceries", title: "Milk")])
                checked.signal()
            }
            #expect(checked.wait(timeout: .now() + 5) == .success)
            return (201, Data(#"[{"id":"milk","listId":"groceries","title":"Milk","done":false}]"#.utf8))
        }
        await queue.flush(client)
        #expect(!queue.isSending(item: id, for: client))
        #expect(queue.value(for: client).isEmpty && StubProtocol.seen.count == 1)
    }

    @MainActor @Test func refusalSurvivesAConcurrentRefreshAndIsScopedToItsSignIn() async throws {
        let name = "RefusedAdd.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, d)
        let queue = WatchListQueue(d)
        queue.add("Milk", to: "groceries", for: client)
        StubProtocol.handler = { _ in
            let refreshed = DispatchSemaphore(value: 0)
            Task { @MainActor in
                await queue.flush(client)
                refreshed.signal()
            }
            #expect(refreshed.wait(timeout: .now() + 5) == .success)
            return (403, Data(#"{"error":"This list is read-only."}"#.utf8))
        }
        await queue.flush(client) // the overview page does not consume the reason
        await queue.flush(client) // the item page opens after the refusal
        #expect(queue.refusals(for: client, in: "groceries") == ["This list is read-only."])
        #expect(queue.refusals(for: client, in: "another-list").isEmpty)
        queue.setDone(true, item: "eggs", in: "groceries", for: client)
        StubProtocol.handler = { _ in (404, Data(#"{"error":"Item no longer exists."}"#.utf8)) }
        await queue.flush(client)
        #expect(queue.refusals(for: client, in: "groceries") == ["This list is read-only.", "Item no longer exists."])
        queue.dismissRefusal(for: client, in: "groceries")
        #expect(queue.refusals(for: client, in: "groceries").isEmpty)
        queue.add("Milk", to: "groceries", for: client)
        await queue.flush(client)
        PendingListChanges.clear(d)
        #expect(queue.refusals(for: client, in: "groceries").isEmpty)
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
