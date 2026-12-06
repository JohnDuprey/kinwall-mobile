import Foundation
import Testing
@testable import KinwallKit

@Suite struct TimersTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func ms(_ d: Date) -> Double { d.timeIntervalSince1970 * 1000 }

    @Test func phoneTimersDecodeFromTheAppsState() throws {
        // CookingTimerState.Timer's JSON, with the fields the Watch doesn't read.
        let json = #"[{"id":1,"label":"Practice piano · 20 min","seconds":1200,"endsAt":1000600000,"done":false,"title":"Maya","key":"chore:c1","alarmTitle":"Time's up","alarmBody":"Maya"}]"#
        let t = try #require(try JSONDecoder().decode([PhoneTimer].self, from: Data(json.utf8)).first)
        #expect(t.name == "Practice piano" && t.choreId == "c1" && t.isRunning(at: now) && !t.isPaused)
        #expect(!t.isRunning(at: now.addingTimeInterval(601)))
    }

    @Test func aChoreRunsOneTimerAcrossWatchAndPhone() {
        var w = WatchTimers()
        let onPhone = PhoneTimer(id: 1, label: "Piano · 20 min", seconds: 1200, endsAt: ms(now) + 300_000, done: false, key: "chore:c1")
        #expect(w.start(choreId: "c1", title: "Piano", memberId: "m1", minutes: 20, phone: [onPhone], now: now) == nil)
        #expect(w.running("c1", phone: [onPhone], now: now) == .until(onPhone.endDate))
        let paused = PhoneTimer(id: 1, label: "Piano · 20 min", seconds: 1200, endsAt: ms(now), done: false, left: 90_000, key: "chore:c1")
        #expect(w.running("c1", phone: [paused], now: now) == .paused(90))

        let started = w.start(choreId: "c2", title: "Read", memberId: nil, minutes: 15, phone: [], now: now)
        #expect(started?.endsAt == now.addingTimeInterval(900))
        #expect(w.start(choreId: "c2", title: "Read", memberId: nil, minutes: 15, phone: [], now: now) == nil)
        // Once it has rung, Start works again; long-rung timers are dropped.
        #expect(w.start(choreId: "c2", title: "Read", memberId: nil, minutes: 15, phone: [], now: now.addingTimeInterval(4000)) != nil)
        #expect(w.timers.count == 1)
        w.remove("c2")
        #expect(w.timers.isEmpty)
    }

    @Test func pauseAndStartShowAtOnce() {
        let running = PhoneTimer(id: 1, label: "Rice", seconds: 600, endsAt: ms(now) + 90_000, done: false, nativeRevision: "r1")
        let paused = running.toggled(start: false, at: now)
        #expect(paused.isPaused && paused.left == 90_000 && paused.nativeRevision == "r1")
        let later = now.addingTimeInterval(300)
        let resumed = paused.toggled(start: true, at: later)
        #expect(resumed.isRunning(at: later) && resumed.endDate == later.addingTimeInterval(90))
        #expect(running.toggled(start: true, at: now) == running) // already running: nothing to do
    }

    @Test func durationsReadLikeTheWebApp() {
        #expect(durationLabel(minutes: 20) == "20 min")
        #expect(durationLabel(minutes: 90) == "1 hr 30 min")
        #expect(durationLabel(minutes: 120) == "2 hr")
        #expect(durationLabel(minutes: 0.5) == "30 sec")
        #expect(durationLabel(minutes: 1.5) == "1 min 30 sec")
    }

    @Test func choresCarryTheirTimer() throws {
        let json = #"{"id":"c1","title":"Piano","emoji":null,"memberId":"m1","points":5,"completed":false,"completedBy":null,"checklist":null,"timerMinutes":20}"#
        #expect(try JSONDecoder().decode(ChoreDay.self, from: Data(json.utf8)).timerMinutes == 20)
    }
}
