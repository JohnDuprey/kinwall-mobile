import Testing
@testable import KinwallKit

@Test func indexRefreshClearsOnlyWhenTheKeyIsDefinitelyRefused() async {
    for error in [APIError(status: 401, message: "Key refused"), .unreachable, .timedOut,
                  APIError(status: 403, message: "Forbidden"), APIError(status: 500, message: "Server error"),
                  APIError(status: 502, message: "Gateway error"), APIError(status: 503, message: "Unavailable"),
                  APIError(status: 504, message: "Gateway timeout")] {
        var cleared = false
        await SearchIndexRefresh.perform({ throw error }, clear: { cleared = true })
        #expect(cleared == (error.status == 401))
    }
}
