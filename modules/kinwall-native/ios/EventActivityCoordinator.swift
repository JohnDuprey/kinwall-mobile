import Foundation

/// The main actor can re-enter while ActivityKit is ending or updating a card. Keep event
/// starts, updates, and cleanup in one queue, including activities delivered by Apple push.
@MainActor final class EventActivityCoordinator {
    private var pending: Task<Void, Never>?

    func perform(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        let previous = pending
        let next = Task { @MainActor in
            await previous?.value
            try await operation()
        }
        pending = Task { _ = try? await next.value }
        try await next.value
    }

    struct Candidate {
        let id: String
        let activity: String?
        let running: Bool
    }

    /// ActivityKit enumeration order is unspecified. Every callback must pick the same live
    /// instance, and an ended card still visible on the Lock Screen must never be kept.
    static func keeper(_ candidates: [Candidate], preferred: String?) -> String? {
        let running = candidates.filter { $0.running }
        let matching = preferred.map { key in running.filter { $0.activity == key } } ?? running
        return (matching.isEmpty ? running : matching).map(\.id).sorted().first
    }

    struct Medicine {
        let id: String
        let activity: String?
        let person: String?
        let remote: Bool
        let running: Bool
    }

    /// A legacy card has no person. Once grouped cards arrive, it cannot safely coexist
    /// with them. A legacy-only phone keeps one card and can match a repeat by dose ID.
    static func medicineKeepers(_ cards: [Medicine], preferred: Set<String> = []) -> Set<String> {
        let running = cards.filter(\.running)
        let grouped = Dictionary(grouping: running.compactMap { card in
            card.person.map { (person: $0, card: card) }
        }, by: { $0.person })
        let groups = grouped.isEmpty ? [running] : grouped.values.map { $0.map { $0.card } }
        return Set(groups.compactMap { group in
            group.sorted { a, b in
                if a.remote != b.remote { return a.remote }
                if preferred.contains(a.id) != preferred.contains(b.id) { return preferred.contains(a.id) }
                if a.activity != b.activity { return (a.activity ?? "") < (b.activity ?? "") }
                return a.id < b.id
            }.first?.id
        })
    }
}
