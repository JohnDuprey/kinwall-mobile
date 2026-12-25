import Foundation
import Observation

/// List ticks and adds made on the Watch while Kinwall can't be reached (a store with no signal),
/// kept on the Watch and sent in order once it's back in reach. Only "can't reach" keeps a change
/// waiting; one the server refuses is dropped, so a bad change can't block the rest.
public struct PendingListChanges: Codable, Equatable, Sendable {
    public enum Change: Codable, Equatable, Sendable {
        case add(id: String, listId: String, title: String)
        case done(listId: String, itemId: String, done: Bool)
        public var listId: String {
            switch self { case let .add(_, l, _), let .done(l, _, _): l }
        }
    }
    public fileprivate(set) var changes: [Change] = []
    fileprivate var owner: String?
    public init() {}

    public var isEmpty: Bool { changes.isEmpty }

    public mutating func add(_ title: String, to listId: String) {
        changes.append(.add(id: "pending-\(UUID().uuidString)", listId: listId, title: title))
    }

    /// The latest tick for an item replaces an earlier one. Ticking an item that's still waiting to
    /// be added drops the add (bought before it was ever saved).
    public mutating func setDone(_ done: Bool, item itemId: String, in listId: String) {
        if changes.contains(where: { if case .add(itemId, _, _) = $0 { true } else { false } }) {
            if done { changes.removeAll { if case .add(itemId, _, _) = $0 { true } else { false } } }
            return
        }
        changes.removeAll { if case .done(_, itemId, _) = $0 { true } else { false } }
        changes.append(.done(listId: listId, itemId: itemId, done: done))
    }

    /// A list's items as the Watch shows them: the server's, with waiting ticks and adds on top.
    public func applied(to items: [ListItem], list listId: String) -> [ListItem] {
        var out = items.map { item in
            for case let .done(l, i, done) in changes.reversed() where l == listId && i == item.id { return item.with(done: done) }
            return item
        }
        for case let .add(id, l, title) in changes where l == listId { out.append(ListItem(id: id, listId: l, title: title)) }
        return out
    }

    /// Sends the waiting changes in order. Stops at the first "can't reach" and keeps it and the rest.
    /// Returns why the server refused any it dropped.
    @discardableResult
    public mutating func flush(_ client: KinwallClient, _ defaults: UserDefaults = .standard) async -> [String] {
        var refused: [String] = []
        while let change = changes.first {
            // A page can finish an awaited request after sign-out or a new sign-in.
            if let owner, owner != client.connection.map(LastRead.owner) || owner != defaults.string(forKey: Self.ownerKey) { return refused }
            do {
                switch change {
                case let .add(_, listId, title): _ = try await client.addItem(title, to: listId)
                case let .done(listId, itemId, done): try await client.setDone(done, item: itemId, in: listId)
                }
            } catch let e as APIError where e.status == 0 { return refused } catch {
                refused.append((error as? LocalizedError)?.errorDescription ?? "Kinwall didn't save it.")
            }
            changes.removeFirst()
        }
        return refused
    }

    private static let key = "pendingListChanges"
    private static let ownerKey = "pendingListChangesFor"
    /// Call when the Watch's sign-in changes too: the same key keeps unsent ticks, a new one drops them.
    public static func use(_ connection: Connection?, _ defaults: UserDefaults = .standard) {
        guard let connection else { clear(defaults); return }
        let owner = LastRead.owner(connection)
        if defaults.string(forKey: ownerKey) == nil {
            var legacy = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
            legacy.owner = owner
            defaults.set(owner, forKey: ownerKey)
            legacy.save(defaults)
        } else if defaults.string(forKey: ownerKey) != owner {
            clear(defaults)
            defaults.set(owner, forKey: ownerKey)
        }
    }
    public static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: ownerKey)
    }
    public static func load(for client: KinwallClient, _ defaults: UserDefaults = .standard) -> PendingListChanges {
        guard let owner = client.connection.map(LastRead.owner),
              defaults.string(forKey: ownerKey) == owner else { return PendingListChanges() }
        var result = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        if let stored = result.owner, stored != owner { return Self() }
        result.owner = owner
        return result
    }
    public func save(_ defaults: UserDefaults = .standard) {
        guard let owner, defaults.string(forKey: Self.ownerKey) == owner else { return }
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

extension ListItem {
    init(id: String, listId: String, title: String) {
        self.init(id: id, listId: listId, title: title, notes: nil, quantity: nil, category: nil, memberId: nil, dueDate: nil, priority: nil, done: false)
    }
    func with(done: Bool) -> ListItem {
        ListItem(id: id, listId: listId, title: title, notes: notes, quantity: quantity, category: category, memberId: memberId, dueDate: dueDate, priority: priority, done: done)
    }
    /// Not yet saved on the server (PendingListChanges).
    public var isPending: Bool { id.hasPrefix("pending-") }
}

/// All Watch pages share one sender. Every edit reads the latest queue, and a completed send
/// removes only that exact change, preserving edits made while the request was in flight.
@MainActor @Observable public final class WatchListQueue {
    public static let shared = WatchListQueue()
    private var revision = 0
    private var sending = false
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func value(for client: KinwallClient) -> PendingListChanges {
        _ = revision
        return .load(for: client, defaults)
    }
    public func add(_ title: String, to list: String, for client: KinwallClient) {
        var queue = value(for: client)
        queue.add(title, to: list); queue.save(defaults); revision += 1
    }
    public func setDone(_ done: Bool, item: String, in list: String, for client: KinwallClient) {
        var queue = value(for: client)
        queue.setDone(done, item: item, in: list); queue.save(defaults); revision += 1
    }
    @discardableResult public func flush(_ client: KinwallClient) async -> [String] {
        guard !sending else { return [] }
        sending = true
        defer { sending = false }
        var refused: [String] = []
        while let first = value(for: client).changes.first {
            do {
                switch first {
                case let .add(_, list, title): _ = try await client.addItem(title, to: list)
                case let .done(list, item, done): try await client.setDone(done, item: item, in: list)
                }
            } catch let error as APIError where error.status == 0 { break }
            catch { refused.append((error as? LocalizedError)?.errorDescription ?? "Kinwall didn't save it.") }
            var latest = value(for: client)
            latest.changes.removeAll { $0 == first }
            latest.save(defaults); revision += 1
        }
        return refused
    }
}
