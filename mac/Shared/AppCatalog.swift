import Foundation

struct InstalledApp: Identifiable, Equatable {
    var identifier: String
    var name: String
    var path: String?
    var id: String { identifier }
}
enum AppCatalog {
    static let essentials = ["com.apple.finder", "com.apple.systempreferences", "family.kinwall.app", "family.kinwall.mac.helper"]
    static let suggested: Set<String> = ["com.apple.iWork.Pages", "com.apple.iWork.Keynote", "com.apple.iWork.Numbers", "com.apple.Notes", "com.apple.calculator", "com.apple.Dictionary", "com.apple.Preview"]
    static func searchRoots(home: String?) -> [String] {
        ["/Applications", "/System/Applications", "/Applications/Utilities"] + (home.map { [$0 + "/Applications"] } ?? [])
    }
    /// First occurrence wins, so scanning system roots before a child home is deterministic.
    static func merge(_ lists: [[InstalledApp]], search: String = "") -> [InstalledApp] {
        var seen = Set<String>()
        return lists.flatMap { $0 }.filter { !$0.identifier.isEmpty && seen.insert($0.identifier).inserted }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted {
                let comparison = $0.name.localizedCaseInsensitiveCompare($1.name)
                return comparison == .orderedSame ? $0.identifier < $1.identifier : comparison == .orderedAscending
            }
    }
}
struct AppSelection {
    private(set) var ids: Set<String>
    init(ids: [String]) { self.ids = Set(ids).subtracting(AppPermission.always) }
    var saved: [String] { ids.sorted() }
    mutating func toggle(_ id: String) {
        guard !AppPermission.always.contains(id) else { return }
        if !ids.insert(id).inserted { ids.remove(id) }
    }
    mutating func add(_ apps: [InstalledApp]) { copy(from: apps.map(\.identifier)) }
    mutating func copy(from other: [String]) { ids.formUnion(Set(other).subtracting(AppPermission.always)) }
}
