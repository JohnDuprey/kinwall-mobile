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
    // Collected by run.sh: a crash cannot silently count as successful screenshots.
    try! Data("passed".utf8).write(to: URL.documentsDirectory.appending(path: "locked-widget-providers-passed"))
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
