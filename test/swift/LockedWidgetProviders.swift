import Foundation
import KinwallKit

/// Executed by widget-shots on the iPhone simulator, against the real timeline providers.
func checkLockedWidgetProviders() async {
    struct Locked: ConnectionStore {
        func load() throws -> Connection? { throw KeychainError(status: -25308) }
        func save(_ connection: Connection) throws {}
        func clear() throws { preconditionFailure("A locked Keychain is not a sign-out") }
    }
    let connection = Connection(baseURL: URL(string: "https://ourfamily.example/")!, key: "fake-widgets-key")
    let cache = LastRead()
    let day = HouseholdDate.key(timezone: nil)
    _ = cache.value("Chores.\(day)", for: connection, Demo.chores)
    _ = cache.value("List.default", for: connection, "groceries")
    _ = cache.value("List.groceries", for: connection, Demo.groceries)
    defer { cache.clear() }
    let chores = await ChoresProvider().entry(ChoresConfig(), store: Locked())
    precondition(chores.offline && !chores.signedOut && chores.chores.isEmpty && chores.member == nil && !chores.demo)
    let defaultList = await ListProvider().entry(ListConfig(), store: Locked())
    precondition(defaultList.offline && !defaultList.signedOut && defaultList.list == nil && !defaultList.demo)
    let chosen = ListConfig()
    chosen.list = "groceries"
    let list = await ListProvider().entry(chosen, store: Locked())
    precondition(list.offline && !list.signedOut && list.list == nil && !list.demo)
    let keptChores: [ChoreDay]? = cache.value("Chores.\(day)", for: connection, nil)
    let keptList: ListDetail? = cache.value("List.groceries", for: connection, nil)
    precondition(keptChores?.count == Demo.chores.count && keptList?.list.id == Demo.groceries.list.id)
    cache.clear()
    let network = URLSessionConfiguration.ephemeral
    network.protocolClasses = [UnavailableWidgetNetwork.self]
    let offline = URLSession(configuration: network)
    let store = MemoryConnectionStore(connection)
    _ = cache.value("Chores.\(day)", for: connection, Demo.chores)
    _ = cache.value("List.default", for: connection, "groceries")
    _ = cache.value("List.groceries", for: connection, Demo.groceries)
    let cachedChores = await ChoresProvider().entry(ChoresConfig(), store: store, session: offline)
    precondition(!cachedChores.offline && cachedChores.chores.count == Demo.chores.count)
    let cachedList = await ListProvider().entry(ListConfig(), store: store, session: offline)
    precondition(!cachedList.offline && cachedList.list?.list.id == Demo.groceries.list.id)
    cache.clear()
    let missingChores = await ChoresProvider().entry(ChoresConfig(), store: store, session: offline)
    precondition(missingChores.offline && missingChores.chores.isEmpty)
    let missingDefault = await ListProvider().entry(ListConfig(), store: store, session: offline)
    precondition(missingDefault.offline && missingDefault.list == nil)
    let missingChosen = await ListProvider().entry(chosen, store: store, session: offline)
    precondition(missingChosen.offline && missingChosen.list == nil)
    network.protocolClasses = [EmptyWidgetNetwork.self]
    let online = URLSession(configuration: network)
    let emptyChores = await ChoresProvider().entry(ChoresConfig(), store: store, session: online)
    precondition(!emptyChores.offline && emptyChores.chores.isEmpty)
    let noLists = await ListProvider().entry(ListConfig(), store: store, session: online)
    precondition(!noLists.offline && noLists.list == nil)
    network.protocolClasses = [RefusedWidgetNetwork.self]
    let refused = URLSession(configuration: network)
    // A deleted list is not a connection failure, with or without previously cached rows.
    for cached in [false, true] {
        if cached { _ = cache.value("List.groceries", for: connection, Demo.groceries) }
        let deleted = await ListProvider().entry(chosen, store: store, session: refused)
        precondition(!deleted.offline && deleted.list == nil && deleted.failure == "This list is no longer available. Choose another in Edit Widget.")
    }
    let refusedChores = await ChoresProvider().entry(ChoresConfig(), store: store, session: refused)
    precondition(!refusedChores.offline && refusedChores.failure != nil)
    let refusedDefault = await ListProvider().entry(ListConfig(), store: store, session: refused)
    precondition(!refusedDefault.offline && refusedDefault.failure != nil)
    for protocolClass in [BrokenWidgetNetwork.self, GarbledWidgetNetwork.self] {
        network.protocolClasses = [protocolClass]
        let session = URLSession(configuration: network)
        let failedChores = await ChoresProvider().entry(ChoresConfig(), store: store, session: session)
        precondition(!failedChores.offline && failedChores.failure != nil)
        let failedList = await ListProvider().entry(chosen, store: store, session: session)
        precondition(!failedList.offline && failedList.failure != nil && failedList.list == nil)
    }
    precondition(!widgetReadIsOffline(APIError.notSaved))
    for protocolClass in [BadGatewayWidgetNetwork.self, RestartingWidgetNetwork.self, GatewayTimeoutWidgetNetwork.self] {
        network.protocolClasses = [protocolClass]
        let session = URLSession(configuration: network)
        for cached in [false, true] {
            cache.clear()
            if cached {
                _ = cache.value("Chores.\(day)", for: connection, Demo.chores)
                _ = cache.value("List.default", for: connection, "groceries")
                _ = cache.value("List.groceries", for: connection, Demo.groceries)
            }
            let chores = await ChoresProvider().entry(ChoresConfig(), store: store, session: session)
            precondition(chores.offline == !cached && chores.chores.count == (cached ? Demo.chores.count : 0))
            let list = await ListProvider().entry(chosen, store: store, session: session)
            precondition(list.offline == !cached && (list.list != nil) == cached)
            let defaultList = await ListProvider().entry(ListConfig(), store: store, session: session)
            precondition(defaultList.offline == !cached && (defaultList.list != nil) == cached)
        }
    }
    network.protocolClasses = [RevokedWidgetNetwork.self]
    let revoked = URLSession(configuration: network)
    let signedOutList = await ListProvider().entry(chosen, store: store, session: revoked)
    precondition(signedOutList.signedOut && !signedOutList.offline)
    let signedOutChores = await ChoresProvider().entry(ChoresConfig(), store: store, session: revoked)
    precondition(signedOutChores.signedOut && !signedOutChores.offline)
    // Collected by run.sh: a crash cannot silently count as successful screenshots.
    try! Data("passed".utf8).write(to: URL.documentsDirectory.appending(path: "locked-widget-providers-passed"))
}

class RefusedWidgetNetwork: URLProtocol, @unchecked Sendable {
    class var status: Int { 404 }
    class var body: String { #"{"error":"not found"}"# }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class BrokenWidgetNetwork: RefusedWidgetNetwork, @unchecked Sendable {
    override class var status: Int { 500 }
}
final class RevokedWidgetNetwork: RefusedWidgetNetwork, @unchecked Sendable {
    override class var status: Int { 401 }
}
final class BadGatewayWidgetNetwork: RefusedWidgetNetwork, @unchecked Sendable {
    override class var status: Int { 502 }
}
final class RestartingWidgetNetwork: RefusedWidgetNetwork, @unchecked Sendable {
    override class var status: Int { 503 }
}
final class GatewayTimeoutWidgetNetwork: RefusedWidgetNetwork, @unchecked Sendable {
    override class var status: Int { 504 }
}
final class GarbledWidgetNetwork: RefusedWidgetNetwork, @unchecked Sendable {
    override class var status: Int { 200 }
    override class var body: String { "garbled" }
}

final class UnavailableWidgetNetwork: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

final class EmptyWidgetNetwork: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
