import Foundation
import Testing
@testable import KinwallKit

@Test func aFailedReloadPointsToKinwallAndKeepsTheNotesLifetime() {
    let note = WidgetTapNote(kind: "List", line: WidgetTapNote.failure(APIError.timedOut, doing: "Milk"), failed: true)
    let outside = note.checkingInKinwall()
    #expect(outside.line == "Milk may have saved. Check Kinwall before trying again.")
    #expect(outside.at == note.at && outside.shownUntil == note.shownUntil && outside.kind == note.kind && outside.failed)
    let refused = WidgetTapNote(kind: "List", line: "Milk didn't save. Kinwall said: This list is read-only.", failed: true)
    #expect(refused.checkingInKinwall() == refused)
}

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

    @Test func anOptionalChoreIsNeverLeftAndARequiredOneIs() throws {
        let decode = { (extra: String) in try JSONDecoder().decode(ChoreDay.self, from: Data(#"{"id":"c1","title":"Reading","emoji":null,"memberId":"m2","points":2,"completed":false,"completedBy":null,"checklist":null\#(extra)}"#.utf8)) }
        let optional = try decode(#","optional":true"#)
        #expect(!optional.isLeft && !optional.isTicked, "no school today: tickable, not left")
        #expect(optional.ticked(true).optional == true && optional.ticked(true).isTicked)
        #expect(try decode(#","optional":false"#).isLeft)
        #expect(try decode("").isLeft, "an older server without the field: left, as before")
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
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(15), in: defaults), "still saving at 15 s: not sent twice")
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(15), in: defaults) == ["List:i1:true"])
        WidgetTapNote.hold("List:i1:true", at: t.addingTimeInterval(19), in: defaults) // the save returned
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(24), in: defaults), "its done line is showing")
        #expect(WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(28), in: defaults))
    }

    @Test func aSaveWhoseProcessDiedLapses() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapHoldTests.died"))
        defaults.removePersistentDomain(forName: "WidgetTapHoldTests.died")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("List:i1:true", at: t, in: defaults)) // and never hears back
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(20), in: defaults))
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

    @Test func aSaveGivesUpWithinTheIntentsTimeAndItsClaimSoonAfter() {
        let session = WidgetTapNote.session.configuration
        #expect(session.timeoutIntervalForResource <= 20, "a widget's intent has only seconds to run")
        #expect(session.timeoutIntervalForRequest <= session.timeoutIntervalForResource)
        #expect(WidgetTapNote.savingFor > session.timeoutIntervalForResource, "a live save is never sent twice")
        #expect(WidgetTapNote.savingFor <= 30, "a save that died frees its row soon, not after two minutes")
    }

    @Test func aTapOnARowStillSavingSaysSo() throws {
        let defaults = try #require(UserDefaults(suiteName: "WidgetTapHoldTests.stillSaving"))
        defaults.removePersistentDomain(forName: "WidgetTapHoldTests.stillSaving")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("List:i1:true", at: t, in: defaults))
        #expect(WidgetTapNote.isSaving("List:i1:true", at: t.addingTimeInterval(5), in: defaults))
        #expect(WidgetTapNote.stillSaving("Milk") == "Still saving Milk…")
        WidgetTapNote.hold("List:i1:true", at: t.addingTimeInterval(6), in: defaults)
        #expect(!WidgetTapNote.isSaving("List:i1:true", at: t.addingTimeInterval(7), in: defaults), "saved: the double tap is just dropped")
        #expect(!WidgetTapNote.isSaving("List:i2:true", at: t.addingTimeInterval(7), in: defaults))
    }

    @Test func differentTapsOnOneThingSaveInTheOrderTapped() async throws {
        actor Log { var items: [String] = []; func add(_ s: String) { items.append(s) } }
        let line = TapLine(), log = Log()
        await line.enter("TakeNow:med1:2026-12-24:08:00") // Taken, still saving
        let snooze = Task { await line.enter("TakeNow:med1:2026-12-24:08:00"); await log.add("snooze"); await line.leave("TakeNow:med1:2026-12-24:08:00") }
        let other = Task { await line.enter("TakeNow:med2:2026-12-24:08:00"); await log.add("other dose"); await line.leave("TakeNow:med2:2026-12-24:08:00") }
        await other.value
        try await Task.sleep(for: .milliseconds(50))
        await log.add("taken")
        await line.leave("TakeNow:med1:2026-12-24:08:00")
        await snooze.value
        #expect(await log.items == ["other dose", "taken", "snooze"], "Snooze waits for Taken; another dose doesn't")
    }

    func fresh(_ name: String) throws -> UserDefaults {
        let d = try #require(UserDefaults(suiteName: name)); d.removePersistentDomain(forName: name); return d
    }

    @Test func aThenBThenAOnOneSubjectAllSaveWhenEachSavedQuickly() throws {
        let defaults = try fresh("WidgetTapHoldTests.abaFast")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("TakeNow:med1:2026-12-24:08:00:taken", subject: "TakeNow:med1:2026-12-24:08:00", at: t, in: defaults))
        WidgetTapNote.hold("TakeNow:med1:2026-12-24:08:00:taken", at: t.addingTimeInterval(0.5), in: defaults)
        #expect(WidgetTapNote.claim("TakeNow:med1:2026-12-24:08:00:snooze", subject: "TakeNow:med1:2026-12-24:08:00", at: t.addingTimeInterval(1), in: defaults))
        WidgetTapNote.hold("TakeNow:med1:2026-12-24:08:00:snooze", at: t.addingTimeInterval(1.5), in: defaults)
        #expect(WidgetTapNote.claim("TakeNow:med1:2026-12-24:08:00:taken", subject: "TakeNow:med1:2026-12-24:08:00", at: t.addingTimeInterval(2), in: defaults),
                "Taken again after Snooze is a new answer, not a double tap")
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(2.1), in: defaults) == ["TakeNow:med1:2026-12-24:08:00:taken"])
        #expect(!WidgetTapNote.claim("TakeNow:med1:2026-12-24:08:00:taken", subject: "TakeNow:med1:2026-12-24:08:00", at: t.addingTimeInterval(2.05), in: defaults),
                "a repeat of the latest is still a double tap")
    }

    @Test func aThenBThenAOnOneSubjectAllSaveWhileTheFirstIsStillOut() throws {
        let defaults = try fresh("WidgetTapHoldTests.abaSlow")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("CheckIn:m1:sleep:good", at: t, in: defaults)) // slow: still saving
        #expect(WidgetTapNote.claim("CheckIn:m1:sleep:poor", at: t.addingTimeInterval(1), in: defaults))
        #expect(WidgetTapNote.claim("CheckIn:m1:sleep:good", at: t.addingTimeInterval(2), in: defaults), "the third answer is sent, after the second")
        #expect(!WidgetTapNote.claim("CheckIn:m1:sleep:good", at: t.addingTimeInterval(2.04), in: defaults))
        #expect(WidgetTapNote.claim("CheckIn:m1:feelings:happy", at: t.addingTimeInterval(2.1), in: defaults), "another question isn't touched")
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(3), in: defaults) == ["CheckIn:m1:sleep:good", "CheckIn:m1:feelings:happy"])
    }

    @Test func anOverriddenSaveThatReturnsLateHoldsNothing() throws {
        let defaults = try fresh("WidgetTapHoldTests.superseded")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("Chores:c1:true", at: t, in: defaults))
        #expect(WidgetTapNote.claim("Chores:c1:false", at: t.addingTimeInterval(1), in: defaults))
        WidgetTapNote.hold("Chores:c1:true", at: t.addingTimeInterval(2), in: defaults) // the tick's answer arrives after the untick was tapped
        #expect(WidgetTapNote.held(at: t.addingTimeInterval(3), in: defaults) == ["Chores:c1:false"])
    }

    @Test func anEarlierASaveCannotReleaseTheLaterAClaim() throws {
        let defaults = try fresh("WidgetTapHoldTests.abaOwnership")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("CheckIn:m1:sleep:good", attempt: "first", at: t, in: defaults))
        #expect(WidgetTapNote.claim("CheckIn:m1:sleep:poor", attempt: "second", at: t.addingTimeInterval(1), in: defaults))
        #expect(WidgetTapNote.claim("CheckIn:m1:sleep:good", attempt: "third", at: t.addingTimeInterval(2), in: defaults))
        WidgetTapNote.hold("CheckIn:m1:sleep:good", attempt: "first", at: t.addingTimeInterval(15), in: defaults)
        WidgetTapNote.release("CheckIn:m1:sleep:good", attempt: "first", at: t.addingTimeInterval(16), in: defaults)
        #expect(WidgetTapNote.refresh("CheckIn:m1:sleep:good", attempt: "third", at: t.addingTimeInterval(29), in: defaults), "the first answer must leave the third tap claimed")
        #expect(!WidgetTapNote.claim("CheckIn:m1:sleep:good", at: t.addingTimeInterval(40), in: defaults), "the third tap is still saving, not another write")
    }

    @Test func aQueuedUndoClearsTheEarlierTicksOperationEvenWhenClaimedBeforeItStarted() throws {
        let defaults = try fresh("WidgetTapHoldTests.queuedUndo")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("Chores:c1:true", attempt: "first", at: t, in: defaults))
        #expect(WidgetTapNote.claim("Chores:c1:false", attempt: "undo", at: t.addingTimeInterval(1), in: defaults))
        #expect(WidgetTapNote.claim("Chores:c1:true", attempt: "third", at: t.addingTimeInterval(2), in: defaults))
        // The first save starts after the other taps were already claimed, then times out.
        _ = WidgetTapNote.refresh("Chores:c1:true", attempt: "first", at: t.addingTimeInterval(3), in: defaults)
        let first = WidgetTapNote.operation("Chores:c1:true", for: "2026-12-24", at: t.addingTimeInterval(3), in: defaults)
        WidgetTapNote.release("Chores:c1:true", attempt: "first", keepOperation: true, at: t.addingTimeInterval(23), in: defaults)
        _ = WidgetTapNote.refresh("Chores:c1:false", attempt: "undo", at: t.addingTimeInterval(24), in: defaults)
        WidgetTapNote.hold("Chores:c1:false", attempt: "undo", at: t.addingTimeInterval(25), in: defaults)
        #expect(WidgetTapNote.refresh("Chores:c1:true", attempt: "third", at: t.addingTimeInterval(26), in: defaults))
        #expect(WidgetTapNote.operation("Chores:c1:true", for: "2026-12-24", at: t.addingTimeInterval(26), in: defaults) != first,
                "the undo separates these ticks, even on the same day")
    }

    @Test func aQueuedTapKeepsItsClaimWhenItsTurnComes() throws {
        let defaults = try fresh("WidgetTapHoldTests.queued")
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WidgetTapNote.claim("List:i1:true", at: t, in: defaults))
        #expect(WidgetTapNote.refresh("List:i1:true", at: t.addingTimeInterval(25), in: defaults), "its turn, after another save on the item")
        #expect(!WidgetTapNote.claim("List:i1:true", at: t.addingTimeInterval(40), in: defaults), "still saving: not sent twice")
        #expect(WidgetTapNote.claim("List:i1:false", at: t.addingTimeInterval(41), in: defaults))
        #expect(!WidgetTapNote.refresh("List:i1:true", at: t.addingTimeInterval(42), in: defaults), "overridden by a later tap")
    }

    @Test func aSaveWithNoAnswerMaySaveAndItsRetryIsTheSameOperation() throws {
        let line = WidgetTapNote.failure(APIError.timedOut, doing: "Feed the fish")
        #expect(line == "Feed the fish may have saved. Check here before trying again.", "never claim it didn't save")
        #expect(WidgetTapNote.failure(APIError.unreachable, doing: "Feed the fish").contains("didn't save"), "no connection at all: it wasn't sent")
        #expect(APIError.noAnswer(URLError(.timedOut)) == .timedOut)
        #expect(APIError.noAnswer(URLError(.networkConnectionLost)) == .timedOut, "lost after sending: may have landed")
        #expect(APIError.noAnswer(URLError(.notConnectedToInternet)) == .unreachable)
        #expect(APIError.noAnswer(URLError(.cancelled)) == .timedOut, "the system ended the tap's time after it was sent")
        #expect(APIError.noAnswer(URLError(.badServerResponse)) == .timedOut)
        #expect(APIError.noAnswer(URLError(.cannotConnectToHost)) == .unreachable && APIError.noAnswer(URLError(.cannotFindHost)) == .unreachable, "never sent")

        let defaults = try fresh("WidgetTapHoldTests.operation")
        let first = WidgetTapNote.operation("Chores:c1:true", in: defaults)
        WidgetTapNote.release("Chores:c1:true", keepOperation: true, in: defaults) // timed out
        #expect(WidgetTapNote.operation("Chores:c1:true", in: defaults) == first, "the retry can't count twice")
        #expect(first.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil, "as the server accepts")
        WidgetTapNote.hold("Chores:c1:true", in: defaults)
        #expect(WidgetTapNote.operation("Chores:c1:true", in: defaults) != first, "saved: the next tick is a new one")
        let next = WidgetTapNote.operation("Chores:c1:true", in: defaults)
        WidgetTapNote.release("Chores:c1:true", in: defaults) // Kinwall said no
        #expect(WidgetTapNote.operation("Chores:c1:true", in: defaults) != next)
    }

    @Test func aKeptOperationIsOnlyForTheRetryThatDayWhileTheLineShows() throws {
        let defaults = try fresh("WidgetTapHoldTests.operationKept")
        let t = Date(timeIntervalSince1970: 1_000_000)
        let first = WidgetTapNote.operation("Chores:c1:true", for: "2026-12-24", at: t, in: defaults)
        WidgetTapNote.release("Chores:c1:true", keepOperation: true, at: t.addingTimeInterval(20), in: defaults) // timed out
        #expect(WidgetTapNote.operation("Chores:c1:true", for: "2026-12-24", at: t.addingTimeInterval(60), in: defaults) == first, "a retry while it says it may have saved")
        #expect(WidgetTapNote.operation("Chores:c1:true", for: "2026-12-25", at: t.addingTimeInterval(61), in: defaults) != first,
                "another day's tick is its own (Kinwall refuses a tick from another date)")
        let second = WidgetTapNote.operation("Chores:c1:true", for: "2026-12-24", at: t.addingTimeInterval(62), in: defaults)
        WidgetTapNote.release("Chores:c1:true", keepOperation: true, at: t.addingTimeInterval(80), in: defaults)
        #expect(WidgetTapNote.operation("Chores:c1:true", for: "2026-12-24", at: t.addingTimeInterval(80 + 6 * 60), in: defaults) != second,
                "later, a tick on an ongoing chore is a new one, not swallowed as the old")
    }
}
