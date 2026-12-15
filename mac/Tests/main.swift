import Foundation

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message); checks += 1
}
let raw = """
{"enabled":true,"locked":false,"reason":"ready","validUntil":"2026-12-13T19:30:00Z","checkedAt":"2026-12-13T19:00:00Z","effectiveCutoff":"19:30","date":"2026-12-13","timezone":"UTC","start":"08:00","cutoff":"19:30","daySchedules":[null,null,null,null,null,null,null],"requiredChoreIds":null,"remaining":[],"enrolled":true,"enrollmentRevision":2}
"""
let d = try JSONDecoder().decode(MacDecision.self, from: Data(raw.utf8))
let sample = DecisionSample(decision: d, receivedAt: 100)
check(sample.state(at: 100).seconds == 1800, "server time anchors countdown")
check(sample.state(at: 700).seconds == 1200, "monotonic elapsed time")
check(sample.state(at: 1900).locked, "expiry locks without network")
check(sample.state(at: 100 + 86400).locked, "old chores never unlock tomorrow")
check(!sample.state(at: 100 + 12 * 3600).locked, "before tomorrow's start is free")
var bonus = d; bonus.reason = "bonus"; bonus.validUntil = "2026-12-13T20:00:00Z"; bonus.bonus = .init(until: "2026-12-13T20:00:00Z")
let extra = DecisionSample(decision: bonus, receivedAt: 100)
check(!extra.state(at: 100 + 2000).locked, "bonus crosses ordinary cutoff")
check(extra.state(at: 100 + 3600).locked, "bonus expiry locks locally")
var scheduled = d; scheduled.reason = "scheduled"; scheduled.validUntil = "2026-12-13T19:00:05Z"
check(DecisionSample(decision: scheduled, receivedAt: 0).state(at: 5).locked, "scheduled boundary requires chores")
var off = d; off.enabled = false
check(!DecisionSample(decision: off, receivedAt: 0).state(at: 100000).locked, "disabled stays off")
off = d; off.enrolled = false
check(!DecisionSample(decision: off, receivedAt: 0).state(at: 0).locked, "explicit unenrollment releases")
var invalid = d; invalid.checkedAt = "bad"
check(DecisionSample(decision: invalid, receivedAt: 0).state(at: 0).locked, "malformed dates fail closed")
var chores = d; chores.locked = true; chores.reason = "routine"; chores.remaining = [.init(title: "Tidy room", pending: true)]
check(DecisionSample(decision: chores, receivedAt: 0).state(at: 0).title.contains("1 chore"), "remaining chores copy")
let alice = LocalAccount(uid: 501, name: "maya", realName: "Maya", uuid: "A", admin: false)
let map = AccountMapping(uid: 501, accountUUID: "A", server: "https://example.invalid", memberID: "maya", allowlist: [])
check(map.manages(alice), "mapped standard account")
check(!map.manages(.init(uid: 501, name: "maya", realName: "Maya", uuid: "A", admin: true)), "promotion excludes admin")
check(!map.manages(.init(uid: 501, name: "leo", realName: "Leo", uuid: "B", admin: false)), "UID reuse cannot inherit mapping")
check(!map.manages(.init(uid: 502, name: "leo", realName: "Leo", uuid: "B", admin: false)), "other users untouched")
check(AppPermission.allowed("com.apple.finder", local: []), "Finder always allowed")
check(AppPermission.allowed("family.kinwall.app", local: []), "Kinwall always allowed")
// Apple re-signs TestFlight and App Store leaves; compare signing-info teams.
check(AppPermission.kinwallTeamAllowed("PPVX64R65G", helperTeam: "PPVX64R65G"), "TestFlight/App Store signing info with matching team is allowed")
check(!AppPermission.kinwallTeamAllowed("AAAAAAAAAA", helperTeam: "PPVX64R65G"), "wrong signing-info team is blocked")
check(!AppPermission.kinwallTeamAllowed(nil, helperTeam: "PPVX64R65G"), "missing signing-info team is blocked")
check(!AppPermission.kinwallTeamAllowed(nil, helperTeam: nil), "missing helper team cannot allow unsigned apps")
check(AppPermission.allowed("org.example.school", local: ["org.example.school"]), "local exception")
check(!AppPermission.allowed(nil, local: []), "unknown app blocked")
check(!AppPermission.allowed("org.example.game", local: []), "all apps except allowlist")
check(!HelperOperation.allowed("uninstall", admin: false), "standard account cannot uninstall")
check(HelperOperation.allowed("uninstall", admin: true), "administrator can uninstall")
check(!HelperOperation.allowed("unpair", admin: false) && HelperOperation.allowed("check", admin: false), "standard account only reads its own state")
check(WarningThresholds.crossed(previous: 601, current: 599) == [600], "ten minute warning")
check(WarningThresholds.crossed(previous: 301, current: 59) == [300, 60], "sleep skips thresholds")
check(WarningThresholds.crossed(previous: 59, current: 58).isEmpty, "no duplicate warning")
check(DecisionSample(decision: d, receivedAt: 0, restored: true).state(at: 0).locked, "reboot cannot recreate an earned grant")
check(DecisionSample(decision: bonus, receivedAt: 0, restored: true).state(at: 0).locked, "reboot cannot recreate bonus")
var scheduleOnly = d; scheduleOnly.requiredChoreIds = []
check(!DecisionSample(decision: scheduleOnly, receivedAt: 0, restored: true).state(at: 0).locked, "schedule-only calendar survives reboot")
var shortBonus = d; shortBonus.bonus = .init(until: "2026-12-13T22:00:00Z")
check(DecisionSample(decision: shortBonus, receivedAt: 0).state(at: 1800).locked, "bonus cannot exceed validUntil")
check(DecisionSample(decision: d, receivedAt: 100).state(at: 99).locked, "invalid clock anchor fails closed")
check(sample.state(at: 100 + 12 * 3600).title == "Free time is available", "expired grant does not show a zero countdown during next morning")

// Offline cache: the daemon keeps enforcing its last server decision without the network.
let checkedAt = MacDecision.instant(d.checkedAt)!
let cached = CachedDecision(decision: d, boot: "boot-1", receivedAt: 100, roundTrip: 0)
let encoded = try JSONEncoder().encode(cached)
let sameBoot = CachedDecision.decode(encoded)!.sample(boot: "boot-1", now: checkedAt, monotonic: 700)!
check(!sameBoot.state(at: 700).locked && sameBoot.state(at: 700).seconds == 1200, "daemon restart in the same boot keeps counting down offline")
check(sameBoot.state(at: 1900).locked, "daemon restart offline still locks at the cached expiry")
check(sameBoot.state(at: 100 + 86400).locked, "cached chores never unlock tomorrow offline")
let rebooted = CachedDecision.decode(encoded)!.sample(boot: "boot-2", now: checkedAt, monotonic: 5)!
check(rebooted.state(at: 5).locked && rebooted.state(at: 5).title != SessionState().title, "reboot offline keeps the cached calendar but no grant")
check(!rebooted.state(at: 5 + 12 * 3600).locked, "reboot offline still frees the morning before the routine")
check(CachedDecision.decode(encoded)!.sample(boot: nil, now: checkedAt, monotonic: 5)!.state(at: 5).locked, "unknown boot cannot restore a grant")
check(CachedDecision.decode(encoded)!.sample(boot: "boot-1", now: checkedAt, monotonic: 50)!.state(at: 50).locked, "an anchor from the future cannot restore a grant")
check(CachedDecision.decode(Data(raw.utf8))!.sample(boot: "boot-1", now: checkedAt, monotonic: 5)!.state(at: 5).locked, "cache from an older helper is a calendar-only restore")
check(CachedDecision.decode(Data("{}".utf8)) == nil, "unreadable cache is no cache")
check(SessionState().locked && SessionState().title == "Checking Free time…", "never fetched keeps the checking lock")
var fresh = d; fresh.checkedAt = "2026-12-13T19:10:00Z"
check(!DecisionSample(decision: fresh, receivedAt: 0).state(at: 0).locked, "reconnecting replaces a calendar-only restore with the fresh grant")

// The agent can't reach the daemon: keep a known countdown, lock anything else.
let counting = SessionState(locked: false, seconds: 600, title: "0:10 left", detail: "Free time ends at 19:30.")
let away = SessionState.unreachable(last: counting, elapsed: 120)
check(!away.locked && away.seconds == 480 && away.title == "0:08 left", "service outage keeps counting a known countdown")
check(SessionState.unreachable(last: counting, elapsed: 600).locked, "service outage locks at the known expiry")
check(SessionState.unreachable(last: counting, elapsed: -1).locked, "invalid elapsed time locks")
check(SessionState.unreachable(last: SessionState(locked: false, title: "Free time is available"), elapsed: 1).locked, "unknown expiry cannot extend an unlock")
let starting = SessionState(locked: false, seconds: 600, title: "Routine starts in 0:10")
check(SessionState.unreachable(last: starting, elapsed: 300).title == "Routine starts in 0:05", "routine start countdown keeps its words")
let choresLeft = SessionState(title: "2 chores left", detail: "Free time isn't earned yet", allowlist: ["org.example.school"])
check(SessionState.unreachable(last: choresLeft, elapsed: 30) == choresLeft, "a lock stays as it was instead of changing to checking")
check(SessionState.unreachable(last: counting, elapsed: 600).allowlist == counting.allowlist, "outage lock keeps allowed apps")

var simulation = SimulationScript()
check(simulation.state.locked && simulation.state.remaining.count == 2, "simulation begins with chores")
simulation.select(.waiting)
check(simulation.state.remaining.allSatisfy { $0.pending }, "waiting for approval stays locked")
simulation.select(.earned)
check(!simulation.state.locked && simulation.state.seconds == 660, "earned time begins at eleven minutes")
check(simulation.advance(realSeconds: 1) == [], "one second has no warning")
check(simulation.state.seconds == 659, "normal speed")
simulation.speed = 10
check(simulation.advance(realSeconds: 6) == [600], "ten times speed crosses ten minutes once")
check(simulation.advance(realSeconds: 0) == [], "no duplicate warning")
simulation.select(.bonus)
check(simulation.state.seconds == 1499, "bonus adds fifteen minutes to current countdown")
simulation.select(.warning10); simulation.speed = 60
check(simulation.advance(realSeconds: 0.5) == [600], "fractional elapsed time")
simulation.speed = 10
check(simulation.advance(realSeconds: 30) == [300], "changing speed preserves countdown")
simulation.speed = 60
check(simulation.advance(realSeconds: 4) == [60], "one minute warning")
check(simulation.advance(realSeconds: 1) == [] && simulation.state.locked, "expiry locks locally")
check(simulation.scenario == .ended, "expiry moves to ended scenario")
simulation.select(.bedtime)
check(simulation.state.locked && simulation.state.title == "Bedtime", "bedtime scenario")
simulation.select(.warning5)
check(simulation.advance(realSeconds: -5).isEmpty && simulation.state.seconds == 301, "backward elapsed time ignored")
check(simulation.advance(realSeconds: .infinity).isEmpty, "invalid elapsed time ignored")
simulation.select(.warning1)
check(simulation.advance(realSeconds: 1) == [60], "direct warning scenario starts above threshold")
check(simulation.advance(realSeconds: 1) == [] && simulation.state.locked, "accelerated expiry")
simulation.select(.earned); simulation.speed = 60
check(simulation.advance(realSeconds: 100) == [600, 300, 60] && simulation.state.locked, "delayed timer delivers crossings and expires")
simulation.select(.earned); simulation.speed = 999
_ = simulation.advance(realSeconds: 1)
check(simulation.state.seconds == 659, "unsupported speed falls back to normal")
check(SimulationScript.defaultAllowlist.contains("com.apple.Terminal") && SimulationScript.defaultAllowlist.contains("com.apple.dt.Xcode"), "tools allowed by default")

let appA = InstalledApp(identifier: "school.a", name: "Pages", path: "/Applications/Pages.app")
let appADuplicate = InstalledApp(identifier: "school.a", name: "Pages copy", path: "/other/Pages.app")
let appB = InstalledApp(identifier: "school.b", name: "Calculator", path: "/System/Applications/Calculator.app")
check(AppCatalog.merge([[appA], [appADuplicate, appB]]) == [appB, appA], "catalog deduplicates IDs and sorts by name")
check(AppCatalog.merge([[appA, appB]], search: "PAGES") == [appA], "catalog search ignores case")
var selection = AppSelection(ids: ["school.a", "missing.app"])
selection.add([appB])
check(selection.saved == ["missing.app", "school.a", "school.b"], "adding apps preserves old and unavailable choices")
selection.toggle("school.a")
check(selection.saved == ["missing.app", "school.b"], "checkbox can remove an exception")
selection.toggle("com.apple.finder")
check(!selection.saved.contains("com.apple.finder"), "always available apps cannot be toggled")
selection.add([appA, appA])
check(selection.saved == ["missing.app", "school.a", "school.b"], "adding duplicate apps is idempotent")
selection.copy(from: ["school.c", "com.apple.finder"])
check(selection.saved == ["missing.app", "school.a", "school.b", "school.c"], "copying another child adds choices without erasing current selection")
check(AppCatalog.searchRoots(home: "/Users/maya").contains("/Users/maya/Applications"), "catalog uses the selected child home")
check(!AppCatalog.searchRoots(home: nil).contains("/Applications/Applications"), "missing child home does not invent a directory")

var enforcement = ShieldEnforcement()
let lockedState = SimulationScript().state
var actions: [ShieldEnforcement.Action] = []
for _ in 0..<100 { actions += enforcement.evaluate(lockedState, foreground: .blocked(123)) }
check(actions.filter { $0 == .show }.count == 1, "unchanged activations show shield exactly once")
check(!actions.contains(.hide), "unchanged activations never hide shield")
check(actions.filter { $0 == .hideApp(123) }.count == 1, "duplicate activations do not repeatedly hide the same app")
check(enforcement.evaluate(lockedState, foreground: .own).isEmpty, "our activation does not reorder the shield")
check(enforcement.evaluate(lockedState, foreground: .allowed).isEmpty, "allowed fallback activation cannot tear down the shield")
check(enforcement.evaluate(lockedState, foreground: .blocked(123)) == [.hideApp(123)], "reopening a blocked app hides it without recreating the shield")
var changedState = lockedState; changedState.detail = "Waiting for a grown-up"
check(enforcement.evaluate(changedState, foreground: .own) == [.update], "content changes update in place")
check(enforcement.evaluate(changedState, foreground: .own).isEmpty, "same content needs no update")
var unlockedState = changedState; unlockedState.locked = false
check(enforcement.evaluate(unlockedState, foreground: .own) == [.hide], "unlock hides once")
check(enforcement.evaluate(unlockedState, foreground: .own).isEmpty, "repeated unlock is idempotent")
check(enforcement.requestShield(lockedState) == [.show], "manual Show shield works")
enforcement.dismiss()
check(enforcement.requestShield(lockedState) == [.show], "explicit allowed-app dismissal permits the next shield presentation")
// A lock edge must announce itself even while the child stays in an allowed app.
let foregrounds: [ShieldEnforcement.Foreground] = [.own, .kinwall, .finder(456), .allowed, .blocked(123), .none]
for scenario in [SimulationScript.Scenario.chores, .ended, .bedtime] {
    var script = SimulationScript(); script.select(scenario)
    let locked = script.state
    for foreground in foregrounds {
        for startsUnlocked in [false, true] {
            var machine = ShieldEnforcement()
            if startsUnlocked { check(machine.evaluate(unlockedState, foreground: foreground).isEmpty, "initial unlock stays clear") }
            let first = machine.evaluate(locked, foreground: foreground)
            let expected: [ShieldEnforcement.Action] = foreground == .blocked(123) ? [.hideApp(123), .show] : [.show]
            check(first == expected, "first lock shows for every foreground and lock reason")
            for _ in 0..<100 { check(machine.evaluate(locked, foreground: foreground).isEmpty, "locked polls do not re-show") }
            machine.dismiss() // Open Finder or an allowed-app button.
            for allowed in [ShieldEnforcement.Foreground.own, .kinwall, .finder(456), .allowed, .none] {
                check(machine.evaluate(locked, foreground: allowed).isEmpty, "dismissal lasts throughout the same lock")
            }
            var bedtime = locked; bedtime.title = "Bedtime"
            check(machine.evaluate(bedtime, foreground: .allowed).isEmpty, "a new locked title does not undo dismissal")
            check(machine.evaluate(locked, foreground: .blocked(123)) == [.hideApp(123), .show], "blocked app restores a dismissed shield")
            check(machine.evaluate(unlockedState, foreground: .allowed) == [.hide], "bonus time removes the shield")
            check(machine.evaluate(bedtime, foreground: foreground) == expected, "bonus expiry or bedtime announces a new lock")
            machine.dismiss()
            check(machine.evaluate(unlockedState, foreground: .allowed).isEmpty, "unlock after dismissal needs no hide")
            check(machine.evaluate(locked, foreground: foreground) == expected, "a dismissed lock rearms after unlock")
        }
    }
}
var bedtimeSimulation = SimulationScript()
var bedtimeEnforcement = ShieldEnforcement()
bedtimeSimulation.select(.earned)
_ = bedtimeEnforcement.evaluate(bedtimeSimulation.state, foreground: .own)
bedtimeSimulation.select(.ended)
check(bedtimeEnforcement.evaluate(bedtimeSimulation.state, foreground: .own) == [.show], "simulator expiry shows without a blocked app")
bedtimeSimulation.select(.bedtime)
check(bedtimeEnforcement.evaluate(bedtimeSimulation.state, foreground: .own) == [.update], "visible Free time over changes to Bedtime in place")
check(bedtimeEnforcement.evaluate(bedtimeSimulation.state, foreground: .own).isEmpty, "repeated bedtime does not redraw")

check(lockedState == SimulationScript().state, "shield equality is structural, not encoded JSON key order")
check(ShieldPreview.scenario(nil) == nil && ShieldPreview.scenario(SessionState()) == nil, "no live decision uses sample data")
check(ShieldPreview.scenario(SessionState(locked: false, title: "0:30 left")) == nil, "unlocked child shows no shield")
check(ShieldPreview.scenario(SessionState(managed: false, locked: true, title: "x")) == nil, "unmanaged account shows no shield")
var liveChores = SessionState(title: "2 chores left", detail: "Free time isn't earned yet",
    remaining: [.init(title: "Feed the cat", pending: true), .init(title: "Read", pending: false)], allowlist: ["org.example.school"])
check(ShieldPreview.scenario(liveChores) == .chores, "any open chore means chores left")
check(ShieldPreview.state(.chores, live: liveChores, allowlist: []) == liveChores, "matching scenario shows the child's real chores")
liveChores.remaining = [.init(title: "Feed the cat", pending: true)]
check(ShieldPreview.scenario(liveChores) == .waiting, "only approvals left means waiting")
check(ShieldPreview.scenario(SessionState(title: "Free time is over")) == .ended, "no chores locked means ended")
check(ShieldPreview.scenario(SessionState(title: "Bedtime")) == .bedtime, "bedtime")
let sampleEnded = ShieldPreview.state(.ended, live: liveChores, allowlist: ["org.example.school"])
check(sampleEnded.title == "Free time is over" && sampleEnded.remaining.isEmpty && sampleEnded.allowlist == ["org.example.school"], "other scenarios use samples with the child's allowed apps")
check(ShieldPreview.state(.chores, live: nil, allowlist: []).remaining.count == 2, "no child uses sample chores")
check(ShieldPreview.scenarios.allSatisfy { ShieldPreview.state($0, live: nil, allowlist: []).locked }, "every preview scenario is a shield")
var focus = ShieldEnforcement()
check(focus.keepBehindKinwall(lockedState) == [.backdrop], "opening Kinwall retains a backdrop while locked")
check(focus.evaluate(lockedState, foreground: .kinwall).isEmpty, "Kinwall stays above its backdrop")
check(focus.evaluate(lockedState, foreground: .own).isEmpty, "backdrop clicks do not raise the shield")
check(focus.evaluate(lockedState, foreground: .finder(456)) == [.hideApp(456)], "incidental Finder activation keeps the backdrop and hides Finder windows")
check(focus.visible && focus.behindKinwall, "Finder cannot dismiss the Kinwall backdrop")
check(focus.evaluate(lockedState, foreground: .kinwall).isEmpty, "Kinwall activation after Finder keeps the backdrop")
check(focus.evaluate(lockedState, foreground: .allowed) == [.hide], "intentional allowed app activation dismisses the backdrop")
_ = focus.keepBehindKinwall(lockedState)
focus.dismiss() // Open Finder explicitly dismisses before opening its window.
check(!focus.visible && !focus.behindKinwall && focus.evaluate(lockedState, foreground: .finder(456)).isEmpty, "explicit Open Finder leaves Finder usable")
_ = focus.keepBehindKinwall(lockedState)
check(focus.evaluate(lockedState, foreground: .blocked(123)) == [.hideApp(123), .show], "blocked apps restore the full shield")
_ = focus.keepBehindKinwall(lockedState)
check(focus.evaluate(unlockedState, foreground: .kinwall) == [.hide], "unlock removes the backdrop")
check(focus.keepBehindKinwall(unlockedState).isEmpty, "unlocked sessions never gain a backdrop")
print("\(checks) Mac checks passed")
