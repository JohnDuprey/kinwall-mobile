import Foundation
import Testing
@testable import KinwallKit

@MainActor @Suite struct SearchIndexRefreshTests {
    let owner = Connection(baseURL: URL(string: "https://ourfamily.example")!, key: "fake-key")

    @Test func clearsOnlyWhenTheCurrentKeyIsDefinitelyRefused() async {
        for status in [0, 401, 403, 500, 502, 503, 504] {
            var cleared = false
            _ = await SearchIndexRefresh().perform(owner: owner, current: { owner }, parts: [{
                throw APIError(status: status, message: "Test refusal")
            }], clear: { cleared = true })
            #expect(cleared == (status == 401))
        }
    }

    @Test(arguments: [false, true]) func signOutDuringReadOrWriteLeavesAnEmptyIndex(duringWrite: Bool) async {
        var current: Connection? = owner
        var index = ["Old event"]
        _ = await SearchIndexRefresh().perform(owner: owner, current: { current }, parts: [{
            if !duringWrite { current = nil; index = [] }
            return {
                if duringWrite { current = nil; index = [] }
                index = ["Late old event"]
            }
        }], clear: { index = [] })
        #expect(index.isEmpty)
    }

    @Test func replacedKeysRefusalCannotClearTheNewFamily() async {
        var current: Connection? = owner
        var index = ["New family event"]
        _ = await SearchIndexRefresh().perform(owner: owner, current: { current }, parts: [{
            current = Connection(baseURL: owner.baseURL, key: "replacement-key")
            throw APIError(status: 401, message: "Old key refused")
        }], clear: { index = [] })
        #expect(index == ["New family event"])
    }

    @Test func listsFailureStillRemovesDeletedEvents() async {
        var events = ["Deleted event"]
        var lists = ["Groceries"]
        let complete = await SearchIndexRefresh().perform(owner: owner, current: { owner }, parts: [{
            return { events = [] }
        }, {
            throw APIError(status: 403, message: "Lists forbidden")
        }], clear: { events = []; lists = [] })
        #expect(!complete)
        #expect(events.isEmpty)
        #expect(lists == ["Groceries"])
    }

    @Test func overlappingRefreshWaitsForStaleWriteCleanup() async {
        let guarder = SearchIndexRefresh()
        var current: Connection? = owner
        let replacement = Connection(baseURL: owner.baseURL, key: "replacement-key")
        var index = ["Old event"]
        var next: Task<Bool, Never>?
        _ = await guarder.perform(owner: owner, current: { current }, parts: [{
            return {
                current = replacement
                next = Task { await guarder.perform(owner: replacement, current: { current }, parts: [{
                    return { index = ["New event"] }
                }], clear: { index = [] }) }
                await Task.yield()
                index = ["Late old event"]
            }
        }], clear: { index = [] })
        #expect(await next?.value == true)
        #expect(index == ["New event"])
    }
}
