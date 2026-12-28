/// A failed refresh keeps the last search index, unless the server definitely refused the key.
/// Keep the original APIError until this boundary; user-facing intent errors lose its status.
public enum SearchIndexRefresh {
    public static func perform(_ refresh: () async throws -> Void, clear: () async -> Void) async {
        do { try await refresh() }
        catch let error as APIError where error.status == 401 { await clear() }
        catch { /* Offline, timeouts and server errors keep the last successful index. */ }
    }
}
