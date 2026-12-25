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
    @MainActor @Test(arguments: [502, 503, 504], [false, true]) func gatewayFailureKeepsTheChangeUntilKinwallReturns(status: Int, adding: Bool) async throws {
        let name = "GatewayChange.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, defaults)
        let queue = WatchListQueue(defaults)
        if adding { queue.add("Milk", to: "groceries", for: client) }
        else { queue.setDone(true, item: "milk", in: "groceries", for: client) }
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (status, Data("{}".utf8)) }
        #expect(await queue.flush(client).isEmpty)
        #expect(queue.value(for: client).changes.count == 1)
        #expect(queue.refusals(for: client, in: "groceries").isEmpty)
        #expect(queue.settledCount(for: client, in: "groceries") == 0)
        StubProtocol.handler = { request in
            (200, Data((request.httpMethod == "POST" ? #"[{"id":"milk","listId":"groceries","title":"Milk","done":false}]"# : "{}").utf8))
        }
        await queue.flush(client)
        #expect(queue.value(for: client).isEmpty && StubProtocol.seen.count == 2)
    }

    @MainActor @Test func connectionFailuresKeepTheAddForALaterFlush() async throws {
        let name = "RetryAdd.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let online = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(online.connection, defaults)
        let queue = WatchListQueue(defaults)
        queue.add("Milk", to: "groceries", for: online)
        for protocolClass in [OfflineProtocol.self, TimedOutListProtocol.self] {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [protocolClass]
            let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: URLSession(configuration: configuration))
            #expect(await queue.flush(client).isEmpty)
            #expect(queue.value(for: client).changes.count == 1)
            #expect(queue.settledCount(for: client, in: "groceries") == 0)
        }
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (201, Data(#"[{"id":"milk","listId":"groceries","title":"Milk","done":false}]"#.utf8)) }
        await queue.flush(online)
        #expect(queue.value(for: online).isEmpty && StubProtocol.seen.count == 1)
    }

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
    @MainActor @Test func unconfirmedAddSettlesInsteadOfPostingAgain() async throws {
        let name = "UnconfirmedAdd.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, defaults)
        let queue = WatchListQueue(defaults)
        queue.add("Milk", to: "groceries", for: client)
        StubProtocol.seen = []
        StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
        #expect(await queue.flush(client) == [APIError.notSaved.message])
        #expect(queue.value(for: client).isEmpty)
        await queue.flush(client)
        #expect(StubProtocol.seen.count == 1)
        #expect(queue.refusals(for: client, in: "groceries") == [APIError.notSaved.message])
    }

    @MainActor @Test func listRefreshChangesOnlyWhenItsSendSettles() async throws {
        let name = "ListRefresh.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "fake-watch-key", session: stubSession())
        PendingListChanges.use(client.connection, defaults)
        let queue = WatchListQueue(defaults)
        #expect(queue.settledCount(for: client, in: "groceries") == 0)
        queue.add("Milk", to: "groceries", for: client)
        #expect(queue.settledCount(for: client, in: "groceries") == 0)
        StubProtocol.seen = []
        StubProtocol.handler = { request in
            request.httpMethod == "POST"
                ? (201, Data(#"[{"id":"milk","listId":"groceries","title":"Milk","done":false}]"#.utf8))
                : (200, Data(#"{"list":{"id":"groceries","name":"Groceries","kind":"shopping","archived":false,"itemCount":1,"openCount":1},"items":[{"id":"milk","listId":"groceries","title":"Milk","done":false}]}"#.utf8))
        }
        await queue.flush(client) // a different page owns the sender
        #expect(queue.settledCount(for: client, in: "groceries") == 1)
        #expect(queue.settledCount(for: client, in: "another-list") == 0)
        let rows = try await client.list("groceries").items // the observing page reloads the rows
        #expect(rows.map(\.id) == ["milk"])
        await queue.flush(client) // an empty refresh must not start a reload loop
        #expect(queue.settledCount(for: client, in: "groceries") == 1)
        #expect(StubProtocol.seen.filter { $0.httpMethod == "GET" }.count == 1)
        PendingListChanges.clear(defaults)
        #expect(queue.settledCount(for: client, in: "groceries") == 0)
    }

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

final class TimedOutListProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.timedOut)) }
    override func stopLoading() {}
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
