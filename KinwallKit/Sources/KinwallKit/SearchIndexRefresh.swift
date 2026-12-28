/// Serializes semantic-index refreshes and checks the credential around every mutation.
@MainActor public final class SearchIndexRefresh {
    public static let shared = SearchIndexRefresh()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    public init() {}

    /// Each read returns a write, so a failed part leaves only its own previous index intact.
    public func perform(owner: Connection?, current: () async throws -> Connection?,
                        parts: [() async throws -> (() async -> Void)],
                        clear: () async -> Void) async -> Bool {
        if busy { await withCheckedContinuation { waiting.append($0) } }
        busy = true
        defer {
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
        func matches() async -> Bool {
            do { return try await current() == owner } catch { return false }
        }
        guard await matches() else { return false }
        guard owner != nil else { await clear(); return false }
        var complete = true
        for read in parts {
            guard await matches() else { return false }
            do {
                let write = try await read()
                guard await matches() else { return false }
                await write()
                // Sign-out can clear Spotlight while an awaited write is in flight. Clean up
                // before the next serialized refresh is allowed to write the new family.
                guard await matches() else { await clear(); return false }
            } catch let error as APIError where error.status == 401 {
                if await matches() { await clear() }
                return false
            } catch { complete = false }
        }
        return complete
    }
}
