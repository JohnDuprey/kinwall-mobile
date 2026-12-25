import Foundation
import Testing
@testable import KinwallKit

@Suite struct WatchExtrasTests {
    @Test func newPagesHaveLinks() {
        #expect(WatchDestination(url: WatchDestination.pointsURL) == .points)
        #expect(WatchDestination(url: URL(string: "family.kinwall.app:/open?to=timers")!) == .timers)
        #expect(WatchDestination(url: URL(string: "family.kinwall.app:/open?to=notifications")!) == .messages)
        #expect(WatchDestination(url: URL(string: "family.kinwall.app:/open?to=family")!) == .family)
        #expect(WatchDestination(url: WatchDestination.todayURL) == .today)
        #expect(WatchDestination(url: WatchDestination.choresURL) == .chores)
        #expect(WatchDestination(url: WatchDestination.listsURL) == .lists)
        // Live Activity links: a shopping trip and an event.
        #expect(WatchDestination(url: URL(string: "family.kinwall.app:/open?to=lists/l1/shop")!) == .lists)
        #expect(WatchDestination(url: URL(string: "family.kinwall.app:/open?to=event&event=e1")!) == .today)
    }

    @Test func serverAddressesFollowTheAppsRules() {
        #expect(ServerAddress.normalize("ourfamily")?.absoluteString == "https://ourfamily.kinwall.family/")
        #expect(ServerAddress.normalize(" kinwall.local:8080 ")?.absoluteString == "http://kinwall.local:8080/")
        #expect(ServerAddress.normalize("192.168.1.20:8080")?.absoluteString == "http://192.168.1.20:8080/")
        #expect(ServerAddress.normalize("home.example.com/kinwall?x=1")?.absoluteString == "https://home.example.com/kinwall/")
        #expect(ServerAddress.normalize("HTTP://box.lan")?.absoluteString == "HTTP://box.lan/" || ServerAddress.normalize("HTTP://box.lan")?.absoluteString == "http://box.lan/")
        #expect(ServerAddress.normalize("   ") == nil)
    }

    @Test func familyLinesShowEachPersonsNextEventAndChores() {
        let now = ISO8601DateFormatter().date(from: "2030-03-04T12:00:00Z")!
        func ev(_ id: String, _ start: String, _ end: String, _ who: [String]) -> BoardEvent {
            BoardEvent(id: id, title: id, start: start, end: end, allDay: false, memberIds: who, color: nil, location: nil, leaveAt: nil, date: "2030-03-04")
        }
        let board = Board(today: "2030-03-04", events: [
            ev("done", "2030-03-04T09:00:00Z", "2030-03-04T10:00:00Z", ["m1"]),
            ev("later", "2030-03-04T15:00:00Z", "2030-03-04T16:00:00Z", ["m1"]),
            ev("soon", "2030-03-04T13:00:00Z", "2030-03-04T14:00:00Z", ["m1"]),
            ev("family", "2030-03-04T13:00:00Z", "2030-03-04T14:00:00Z", []),
        ], items: [], chores: [.init(memberId: "m1", name: nil, avatar: nil, color: nil, remaining: 2, total: 3)])
        let members = [Member(id: "m1", name: "A", color: "#000", avatar: nil, pointsToday: 0, pointsWeek: 0, balance: 0),
                       Member(id: "m2", name: "B", color: "#000", avatar: nil, pointsToday: 0, pointsWeek: 0, balance: 0)]
        let lines = board.familyLines(members, at: now)
        #expect(lines[0].event?.id == "soon" && lines[0].choresLeft == 2)
        #expect(lines[1].event == nil && lines[1].choresLeft == nil)
    }

    @Test func waitingListChangesShowAndCollapse() {
        var p = PendingListChanges()
        let milk = ListItem(id: "i1", listId: "L", title: "Milk")
        p.setDone(true, item: "i1", in: "L")
        p.setDone(false, item: "i1", in: "L")
        p.setDone(true, item: "i1", in: "L")
        #expect(p.changes == [.done(listId: "L", itemId: "i1", done: true)])
        p.add("Eggs", to: "L")
        p.add("Soap", to: "Other")
        let shown = p.applied(to: [milk], list: "L")
        #expect(shown.map(\.title) == ["Milk", "Eggs"] && shown[0].done && shown[1].isPending)
        p.setDone(true, item: shown[1].id, in: "L") // ticked before it was ever saved
        #expect(p.applied(to: [milk], list: "L").count == 1 && p.changes.count == 2)
    }

    @Test func pagesKeepWhatTheyLastLoaded() throws {
        let defaults = try #require(UserDefaults(suiteName: "WatchCacheTests"))
        defaults.removePersistentDomain(forName: "WatchCacheTests")
        defer { defaults.removePersistentDomain(forName: "WatchCacheTests") }
        let ours = KinwallClient(baseURL: URL(string: "https://kinwall.example")!, key: "k1")
        let chores = [ChoreDay(id: "c1", title: "Feed the dog", emoji: nil, memberId: "m1", points: 1, completed: false, completedBy: nil, checklist: nil)]
        WatchCache.save(chores, "chores", for: ours, defaults)
        let back: [ChoreDay]? = WatchCache.load("chores", for: ours, defaults)
        #expect(back == chores)
        let missing: [ChoreDay]? = WatchCache.load("nothing", for: ours, defaults)
        #expect(missing == nil)
    }

    @Test func pagesNeverShowAnotherFamilysOrAfterSignOut() throws {
        let defaults = try #require(UserDefaults(suiteName: "WatchCacheOwnerTests"))
        defaults.removePersistentDomain(forName: "WatchCacheOwnerTests")
        defer { defaults.removePersistentDomain(forName: "WatchCacheOwnerTests") }
        let ours = KinwallClient(baseURL: URL(string: "https://kinwall.example")!, key: "k1")
        let lists = ["Groceries"]
        WatchCache.save(lists, "lists", for: ours, defaults)
        let otherFamily: [String]? = WatchCache.load("lists", for: KinwallClient(baseURL: ours.baseURL, key: "k2"), defaults)
        #expect(otherFamily == nil, "another family's key on the same server")
        let again: [String]? = WatchCache.load("lists", for: ours, defaults)
        #expect(again == nil, "and the old family's pages went with the change")
        WatchCache.save(lists, "lists", for: ours, defaults)
        let otherServer: [String]? = WatchCache.load("lists", for: KinwallClient(baseURL: URL(string: "http://192.168.1.5:8080")!, key: "k1"), defaults)
        #expect(otherServer == nil)
        WatchCache.save(lists, "lists", for: ours, defaults)
        WatchCache.clear(defaults) // signed out
        let afterSignOut: [String]? = WatchCache.load("lists", for: ours, defaults)
        #expect(afterSignOut == nil)

        defaults.set(try JSONEncoder().encode(lists), forKey: "cache:lists") // kept by an earlier build, with no owner
        let legacy: [String]? = WatchCache.load("lists", for: ours, defaults)
        #expect(legacy == nil && defaults.data(forKey: "cache:lists") == nil, "an earlier build's pages can't be checked: dropped")
    }

    @Test func waitingChangesSurviveARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: "WatchExtrasTests"))
        defer { defaults.removePersistentDomain(forName: "WatchExtrasTests") }
        let client = KinwallClient(baseURL: URL(string: "https://ourfamily.example/")!, key: "watch-a")
        PendingListChanges.use(client.connection, defaults)
        var p = PendingListChanges.load(for: client, defaults)
        p.add("Eggs", to: "L")
        p.save(defaults)
        #expect(PendingListChanges.load(for: client, defaults) == p)
    }
}

// In ClientTests' serialized suite: the stub network is shared.
extension ClientTests {
    @MainActor @Test func flushKeepsChangesWhileOfflineAndDropsRefusedOnes() async throws {
        let name = "FlushChanges.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let client = KinwallClient(baseURL: base, key: "k", session: stubSession())
        PendingListChanges.use(client.connection, defaults)
        let queue = WatchListQueue(defaults)
        queue.setDone(true, item: "gone", in: "L", for: client)
        queue.setDone(true, item: "i2", in: "L", for: client)
        StubProtocol.seen = []
        StubProtocol.handler = { req in req.url!.path.hasSuffix("/gone") ? (404, Data(#"{"error":"not found"}"#.utf8)) : (200, Data("{}".utf8)) }
        let refused = await queue.flush(client)
        #expect(refused == ["not found"])
        #expect(queue.value(for: client).isEmpty && StubProtocol.seen.count == 2)

        queue.setDone(true, item: "i3", in: "L", for: client)
        let offline = URLSessionConfiguration.ephemeral
        offline.protocolClasses = [OfflineProtocol.self]
        await queue.flush(KinwallClient(baseURL: base, key: "k", session: URLSession(configuration: offline)))
        #expect(queue.value(for: client).changes == [.done(listId: "L", itemId: "i3", done: true)])
    }
}

final class OfflineProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

@Suite struct HandoffTests {
    @Test func watchPagesHandOffToTheirWebPage() {
        #expect(Handoff.link(.chores) == "family.kinwall.app:/open?to=chores")
        #expect(Handoff.link(.points) == "family.kinwall.app:/open?to=chores")
        #expect(Handoff.link(.checkIn, person: "m3") == "family.kinwall.app:/open?to=checkin&member=m3")
        #expect(Handoff.link(.checkIn) == "family.kinwall.app:/open?to=home")
        #expect(Handoff.link(.timers) == "family.kinwall.app:/open?to=home")
    }

    @Test func theIPhoneOpensOnlyItsOwnLinks() {
        let link = Handoff.link(.lists)
        #expect(Handoff.link(type: Handoff.activityType, userInfo: [Handoff.linkKey: link]) == link)
        #expect(Handoff.link(type: "other", userInfo: [Handoff.linkKey: link]) == nil)
        #expect(Handoff.link(type: Handoff.activityType, userInfo: [Handoff.linkKey: "https://example.com"]) == nil)
        #expect(Handoff.link(type: Handoff.activityType, userInfo: nil) == nil)
    }
}
