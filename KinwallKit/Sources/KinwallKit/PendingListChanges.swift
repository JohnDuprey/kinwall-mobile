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
        fileprivate var isAdd: Bool { if case .add = self { true } else { false } }
    }
    public fileprivate(set) var changes: [Change] = []
    fileprivate var owner: String?
    // Optional so queues from earlier versions still decode. Scoped and cleared with the queue.
    fileprivate var acceptsItemIDs: Bool?
    fileprivate var confirmed: [ListItem]?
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
        var rows = items
        for item in confirmed ?? [] where item.listId == listId && !rows.contains(where: { $0.id == item.id }) { rows.append(item) }
        var out = rows.map { item in
            for case let .done(l, i, done) in changes.reversed() where l == listId && i == item.id { return item.with(done: done) }
            return item
        }
        for case let .add(id, l, title) in changes where l == listId {
            // A read may already contain a POST whose reply was lost.
            if !out.contains(where: { UUID(uuidString: $0.id) == Self.itemUUID(id) }) {
                out.append(ListItem(id: id, listId: l, title: title))
            }
        }
        return out
    }

    /// Earlier builds already persisted a UUID with this UI-only prefix. Keep it across upgrades.
    fileprivate static func itemUUID(_ id: String) -> UUID? {
        UUID(uuidString: id.hasPrefix("pending-") ? String(id.dropFirst(8)) : id)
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
    private var sendingAdd: (owner: String, id: String)?
    private var refusalOwner: String?
    private var refusedByList: [String: [String]] = [:]
    private var settledOwner: String?
    private var settledByList: [String: Int] = [:]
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
    /// A fresh server read supersedes the POST receipts, including items deleted elsewhere.
    public func didRead(_ list: String, for client: KinwallClient) {
        var queue = value(for: client)
        queue.confirmed?.removeAll { $0.listId == list }
        queue.save(defaults); revision += 1
    }
    public func setDone(_ done: Bool, item: String, in list: String, for client: KinwallClient) {
        guard !isSending(item: item, for: client) else { return }
        var queue = value(for: client)
        queue.setDone(done, item: item, in: list); queue.save(defaults); revision += 1
    }
    /// A local add cannot be cancelled once its POST is in flight. The row is disabled until it returns.
    public func isSending(item: String, for client: KinwallClient) -> Bool {
        guard let sendingAdd, sendingAdd.owner == value(for: client).owner else { return false }
        return sendingAdd.id == item || PendingListChanges.itemUUID(sendingAdd.id) == UUID(uuidString: item)
    }
    /// Retained across concurrent or empty flushes, until dismissed.
    public func refusals(for client: KinwallClient, in list: String) -> [String] {
        guard let owner = value(for: client).owner, owner == refusalOwner else { return [] }
        return refusedByList[list] ?? []
    }
    public func dismissRefusal(for client: KinwallClient, in list: String) {
        guard value(for: client).owner == refusalOwner else { return }
        refusedByList.removeValue(forKey: list)
    }
    /// A page reloads when one of its sends settles, including a send started on another page.
    /// Enqueuing edits, reading rows and empty flushes do not advance this, so reads cannot loop.
    public func settledCount(for client: KinwallClient, in list: String) -> Int {
        guard let owner = value(for: client).owner, owner == settledOwner else { return 0 }
        return settledByList[list, default: 0]
    }
    @discardableResult public func flush(_ client: KinwallClient) async -> [String] {
        guard !sending else { return [] }
        sending = true
        defer { sending = false; sendingAdd = nil }
        var refused: [String] = []
        while let first = value(for: client).changes.first {
            guard let owner = value(for: client).owner else { break }
            if refusalOwner != owner { refusedByList = [:]; refusalOwner = owner }
            if case let .add(id, _, _) = first { sendingAdd = (owner, id) }
            do {
                switch first {
                case let .add(id, list, title):
                    guard let uuid = PendingListChanges.itemUUID(id) else { throw APIError.notSaved }
                    let item = try await client.addItem(title, to: list, id: uuid)
                    guard value(for: client).owner == owner else { break }
                    var latest = value(for: client)
                    latest.acceptsItemIDs = UUID(uuidString: item.id) == uuid
                    latest.confirmed = (latest.confirmed ?? []).filter { $0.id != item.id } + [item]
                    latest.save(defaults)
                case let .done(list, item, done): try await client.setDone(done, item: item, in: list)
                }
            } catch {
                guard value(for: client).owner == owner else { break }
                let uncertainOnOldServer = first.isAdd && value(for: client).acceptsItemIDs == false && (error as? APIError) != .unreachable
                if APIError.isUnavailable(error) && !uncertainOnOldServer { break }
                let reason = APIError.isUnavailable(error) ? APIError.notSaved.message
                    : (error as? LocalizedError)?.errorDescription ?? "Kinwall didn't save it."
                refused.append(reason)
                refusedByList[first.listId, default: []].append(reason)
            }
            sendingAdd = nil
            guard value(for: client).owner == owner else { break }
            var latest = value(for: client)
            latest.changes.removeAll { $0 == first }
            latest.save(defaults); revision += 1
            if settledOwner != owner { settledByList = [:]; settledOwner = owner }
            settledByList[first.listId, default: 0] += 1
        }
        return refused
    }
}
