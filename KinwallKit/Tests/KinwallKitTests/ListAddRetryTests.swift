import Foundation
import Testing
@testable import KinwallKit

extension ClientTests {
    @MainActor @Test func previousVersionQueueKeepsItsUUIDAndOldServerReceipt() async throws {
        let name = "LegacyUUID.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        let uuid = "8CB5F558-E3C4-42C6-84B8-5590BF036A82"
        d.set(Data(#"{"changes":[{"add":{"id":"pending-8CB5F558-E3C4-42C6-84B8-5590BF036A82","listId":"groceries","title":"Milk"}}]}"#.utf8), forKey: "pendingListChanges")
        PendingListChanges.use(client.connection, d)
        var queue = WatchListQueue(d)
        StubProtocol.seen = []
        let returned = ListItem(id: "old-server-id", listId: "groceries", title: "Milk")
        StubProtocol.handler = { _ in (201, try! JSONEncoder().encode([returned])) }
        await queue.flush(client)
        let body = try JSONSerialization.jsonObject(with: #require(StubProtocol.seen.first?.httpBody)) as? [[String: String]]
        #expect(body?.first?["id"] == uuid)
        #expect(queue.value(for: client).applied(to: [], list: "groceries") == [returned])
        #expect(queue.value(for: client).applied(to: [returned], list: "groceries") == [returned])
        queue.didRead("groceries", for: client)
        #expect(queue.value(for: client).applied(to: [], list: "groceries").isEmpty)
        // The old server's capability decision survives restart, like the pending add itself.
        queue = WatchListQueue(d)
        queue.add("Eggs", to: "groceries", for: client)
        StubProtocol.handler = { _ in (504, Data("{}".utf8)) }
        await queue.flush(client)
        await queue.flush(client)
        #expect(StubProtocol.seen.count == 2)
        #expect(queue.value(for: client).isEmpty)
        #expect(!queue.refusals(for: client, in: "groceries").isEmpty)
    }

    @MainActor @Test(arguments: [502, 503, 504]) func retryUsesPersistedUUIDAndMergesTheReturnedRow(status: Int) async throws {
        let name = "UUIDRetry.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, d)
        var queue = WatchListQueue(d)
        queue.add("Milk", to: "groceries", for: client)
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (status, Data("{}".utf8)) }
        await queue.flush(client)
        let body = try #require(StubProtocol.seen.first?.httpBody)
        let item = try #require((JSONSerialization.jsonObject(with: body) as? [[String: String]])?.first)
        let id = try #require(item["id"])
        #expect(UUID(uuidString: id)?.uuidString.lowercased() == id.lowercased())
        #expect(StubProtocol.seen.first?.url?.query == nil)
        // Recreate the sender, as after an app restart or update.
        queue = WatchListQueue(d)
        let returned = ListItem(id: id, listId: "groceries", title: "Milk edited").with(done: true)
        #expect(queue.value(for: client).applied(to: [returned], list: "groceries").count == 1)
        StubProtocol.handler = { _ in (201, try! JSONEncoder().encode([returned])) }
        await queue.flush(client)
        let retried = try JSONSerialization.jsonObject(with: #require(StubProtocol.seen.last?.httpBody)) as? [[String: String]]
        #expect(retried == [item])
        #expect(queue.value(for: client).isEmpty)
        #expect(queue.value(for: client).applied(to: [], list: "groceries") == [returned])
        #expect(queue.value(for: client).applied(to: [returned], list: "groceries") == [returned])
    }

    @MainActor @Test(arguments: [400, 409]) func refusedUUIDAddKeepsItsReasonAndDoesNotRetry(status: Int) async throws {
        let name = "UUIDRefusal.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, d)
        let queue = WatchListQueue(d)
        queue.add("Milk", to: "groceries", for: client)
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (status, Data(#"{"error":"Cannot add this item."}"#.utf8)) }
        await queue.flush(client)
        await queue.flush(client)
        #expect(StubProtocol.seen.count == 1)
        #expect(queue.refusals(for: client, in: "groceries") == ["Cannot add this item."])
    }
}
