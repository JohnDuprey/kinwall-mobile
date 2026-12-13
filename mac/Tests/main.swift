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
check(AppPermission.allowed("org.example.school", local: ["org.example.school"]), "local exception")
check(!AppPermission.allowed(nil, local: []), "unknown app blocked")
check(!AppPermission.allowed("org.example.game", local: []), "all apps except allowlist")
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
print("\(checks) Mac checks passed")
