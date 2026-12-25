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
    // Collected by run.sh: a crash cannot silently count as successful screenshots.
    try! Data("passed".utf8).write(to: URL.documentsDirectory.appending(path: "locked-widget-providers-passed"))
}
