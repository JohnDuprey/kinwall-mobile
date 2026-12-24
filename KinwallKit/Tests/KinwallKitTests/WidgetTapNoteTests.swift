import Foundation
import Testing
@testable import KinwallKit

@Suite struct WidgetTapNoteTests {
    @Test func aNoteShowsOnlyOnItsWidgetAndOnlyForAWhile() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapNoteTests.show"))
        defaults.removePersistentDomain(forName: "WidgetTapNoteTests.show")
        let t = Date(timeIntervalSince1970: 1_000_000)
        WidgetTapNote.save(WidgetTapNote(kind: "List", line: "Ticked off Milk.", failed: false, at: t), in: defaults)
        #expect(WidgetTapNote.current("List", at: t.addingTimeInterval(3), in: defaults)?.line == "Ticked off Milk.")
        #expect(WidgetTapNote.current("Chores", at: t.addingTimeInterval(3), in: defaults) == nil)
        #expect(WidgetTapNote.current("List", at: t.addingTimeInterval(9), in: defaults) == nil) // a done line is a glance

        WidgetTapNote.save(WidgetTapNote(kind: "Chores", line: "Dishes didn't save.", failed: true, at: t), in: defaults)
        #expect(WidgetTapNote.current("Chores", at: t.addingTimeInterval(4 * 60), in: defaults)?.failed == true)
        #expect(WidgetTapNote.current("Chores", at: t.addingTimeInterval(6 * 60), in: defaults) == nil)
    }

    @Test func theNextTapReplacesTheLastNote() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapNoteTests.replace"))
        defaults.removePersistentDomain(forName: "WidgetTapNoteTests.replace")
        let t = Date(timeIntervalSince1970: 1_000_000)
        WidgetTapNote.save(WidgetTapNote(kind: "Chores", line: "Dishes didn't save.", failed: true, at: t), in: defaults)
        WidgetTapNote.save(WidgetTapNote(kind: "Chores", line: "Ticked off Bins.", failed: false, at: t.addingTimeInterval(1)), in: defaults)
        #expect(WidgetTapNote.current("Chores", at: t.addingTimeInterval(2), in: defaults)?.line == "Ticked off Bins.")
    }

    @Test func failuresSayWhyInPlainWords() {
        #expect(WidgetTapNote.failure(APIError(status: 403, message: "This device can only tick its own chores."), doing: "Dishes")
            == "Dishes didn't save. Kinwall said: This device can only tick its own chores.")
        #expect(WidgetTapNote.failure(APIError.unreachable, doing: "Milk") == "Milk didn't save. Can't reach Kinwall right now, so try again.")
        #expect(WidgetTapNote.failure(URLError(.notConnectedToInternet), doing: "Milk") == "Milk didn't save. Can't reach Kinwall right now, so try again.")
    }

    @Test func liveActivityButtonsSayWhatTheyreDoing() {
        #expect(WidgetTapNote.ticking("Dish soap") == "Ticking off Dish soap…")
        #expect(WidgetTapNote.got("Dish soap") == "✓ Got Dish soap")
        #expect(WidgetTapNote.saving == "Saving…" && WidgetTapNote.taken == "💊 Marked as taken")
    }
}

@Suite struct OptimisticChoreTests {
    @Test func aTapShowsTheChoreTickedOrNotAtOnce() throws {
        let json = #"{"id":"c1","title":"Dishes","emoji":null,"memberId":"m2","points":3,"completed":false,"completedBy":null,"checklist":null,"pending":true}"#
        let waiting = try JSONDecoder().decode(ChoreDay.self, from: Data(json.utf8))
        #expect(waiting.isTicked)
        #expect(!waiting.ticked(false).isTicked, "unticking clears a waiting OK too")
        let open = waiting.ticked(false)
        #expect(open.ticked(true).isTicked)
        #expect(open.ticked(true).title == "Dishes" && open.ticked(true).points == 3)
    }
}

@Suite struct WidgetTapHoldTests {
    @Test func aDoubleTapSavesOnceAndAnotherRowStillSaves() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapHoldTests.double"))
        defaults.removePersistentDomain(forName: "WidgetTapHoldTests.double")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("List:i1:true", at: t, in: defaults))
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(0.04), in: defaults), "the system's double tap: one write")
        #expect(WidgetTapNote.claim("List:i2:true", at: t.addingTimeInterval(0.4), in: defaults), "a quick tap on another row")
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(1), in: defaults) == ["List:i1:true", "List:i2:true"])
        WidgetTapNote.hold("List:i1:true", at: t.addingTimeInterval(0.5), in: defaults)
        #expect(WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(9), in: defaults), "free again once the done line has gone")
    }

    @Test func aSlowSaveStaysClaimedUntilItReturns() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapHoldTests.slow"))
        defaults.removePersistentDomain(forName: "WidgetTapHoldTests.slow")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("List:i1:true", at: t, in: defaults))
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(30), in: defaults), "still saving at 30 s: not sent twice")
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(30), in: defaults) == ["List:i1:true"])
        WidgetTapNote.hold("List:i1:true", at: t.addingTimeInterval(55), in: defaults) // the save returned
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(60), in: defaults), "its done line is showing")
        #expect(WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(64), in: defaults))
    }

    @Test func aSaveWhoseProcessDiedLapses() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapHoldTests.died"))
        defaults.removePersistentDomain(forName: "WidgetTapHoldTests.died")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("List:i1:true", at: t, in: defaults)) // and never hears back
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(90), in: defaults))
        #expect(WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(WidgetTapNote.savingFor + 1), in: defaults), "tappable again")
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(WidgetTapNote.savingFor + 1), in: defaults) == ["List:i1:true"], "the new tap's")
    }

    @Test func aTapThatDidntSaveCanBeTriedAgainAtOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapHoldTests.failed"))
        defaults.removePersistentDomain(forName: "WidgetTapHoldTests.failed")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("Chores:c1:true", at: t, in: defaults))
        WidgetTapNote.release("Chores:c1:true", in: defaults)
        #expect(WidgetTapNote.held(at: t, in: defaults).isEmpty)
        #expect(WidgetTapNote.claim("Chores:c1:true", at: t.addingTimeInterval(1), in: defaults))
    }
}
