import Foundation

struct LocalAccount: Codable, Equatable {
    let uid: UInt32
    let name: String
    let realName: String
    let uuid: String
    let admin: Bool
}
struct AccountMapping: Codable, Equatable {
    let uid: UInt32
    let accountUUID: String
    let server: String
    let memberID: String
    var allowlist: [String]
    func manages(_ account: LocalAccount) -> Bool {
        uid >= 501 && uid == account.uid && accountUUID == account.uuid && !account.admin
    }
}
struct MacDecision: Codable {
    struct Bonus: Codable { var until: String? }
    struct Chore: Codable, Equatable { let title: String; let pending: Bool }
    var enabled: Bool
    var locked: Bool
    var reason: String
    var validUntil: String
    var checkedAt: String
    var effectiveCutoff: String
    var date: String
    var timezone: String
    var start: String
    var cutoff: String
    var daySchedules: [RoutineHours?]?
    var requiredChoreIds: [String]?
    var remaining: [Chore]
    var enrolled: Bool?
    var enrollmentRevision: Int?
    var bonus: Bonus?
    var calendar: RoutineCalendar {
        .init(timezone: timezone, start: start, cutoff: cutoff, days: daySchedules ?? Array(repeating: nil, count: 7), scheduleOnly: requiredChoreIds == [])
    }
    static func instant(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
struct SessionState: Codable, Equatable {
    var managed: Bool = true
    var locked: Bool = true
    var seconds: Int = 0
    var title: String = "Checking Free time…"
    var detail: String = "Connect to Kinwall to check your routine."
    var remaining: [MacDecision.Chore] = []
    var allowlist: [String] = []
    var server: String = ""
    /// The agent can't reach the daemon. A countdown it already received keeps running to its
    /// known end and a lock stays as it was; an unlock with no known end locks.
    static func unreachable(last: SessionState, elapsed: TimeInterval) -> SessionState {
        if last.locked { return last }
        let left = Int(ceil(Double(last.seconds) - elapsed))
        if elapsed >= 0 && last.seconds > 0 && left > 0 {
            var state = last; state.seconds = left
            for words in ["Routine starts in %@", "%@ left"] where last.title == String(format: words, DecisionSample.countdown(last.seconds)) {
                state.title = String(format: words, DecisionSample.countdown(left))
            }
            return state
        }
        var state = SessionState(); state.allowlist = last.allowlist; state.server = last.server
        return state
    }
}
/// The daemon's root-only copy of the last server decision, so a restart offline keeps enforcing it.
/// The continuous-clock anchor is valid only in the boot that recorded it.
struct CachedDecision: Codable {
    var decision: MacDecision
    var boot: String?
    var receivedAt: TimeInterval?
    var roundTrip: TimeInterval?
    /// Files written by older helpers hold only the decision.
    static func decode(_ data: Data) -> CachedDecision? {
        (try? JSONDecoder().decode(CachedDecision.self, from: data))
            ?? (try? JSONDecoder().decode(MacDecision.self, from: data)).map { CachedDecision(decision: $0) }
    }
    func sample(boot current: String?, now: Date, monotonic: TimeInterval) -> DecisionSample? {
        if let boot, boot == current, let receivedAt, receivedAt <= monotonic {
            return .init(decision: decision, receivedAt: receivedAt, roundTrip: roundTrip ?? 0)
        }
        guard let checked = MacDecision.instant(decision.checkedAt) else { return nil }
        var restored = decision
        restored.checkedAt = ISO8601DateFormatter().string(from: max(checked, now))
        return .init(decision: restored, receivedAt: monotonic, restored: true)
    }
}
/// The production clock uses mach_continuous_time, which includes sleep. No Mac wall clock
/// participates in a live grant. An expired response can never be replayed as a new grant.
struct DecisionSample {
    let decision: MacDecision
    let receivedAt: TimeInterval
    var roundTrip: TimeInterval = 0
    var restored = false
    func state(at monotonic: TimeInterval) -> SessionState {
        var result = SessionState()
        result.remaining = decision.remaining
        guard decision.enrolled != false, decision.enabled else {
            result.locked = false; result.title = "No limits today"; result.detail = "Free time is available."; return result
        }
        guard monotonic >= receivedAt, let checked = MacDecision.instant(decision.checkedAt),
              let ordinaryEnd = MacDecision.instant(decision.validUntil), decision.calendar.isValid else { return result }
        let now = checked.addingTimeInterval(monotonic - receivedAt + max(0, roundTrip))
        // Bonus is optional. Only an unlocked authenticated decision can grant time.
        // Never extend beyond validUntil when a malformed bonus disagrees with the decision.
        let end = min(ordinaryEnd, decision.bonus?.until.flatMap(MacDecision.instant) ?? ordinaryEnd)
        let left = max(0, Int(ceil(end.timeIntervalSince(now))))
        if restored {
            // A reboot destroys the continuous-clock anchor. Keep the calendar, but never
            // recreate a chore/bonus grant from the adjustable wall clock.
            result.locked = decision.calendar.locked(at: now, decisionDate: "", decisionLocked: true, validUntil: now)
        } else if now < end {
            result.locked = decision.locked
        } else {
            // At a scheduled start, an old chore approval is not a grant for the new window.
            result.locked = decision.calendar.locked(at: now, decisionDate: decision.date,
                decisionLocked: decision.reason == "scheduled" || decision.locked, validUntil: ordinaryEnd)
        }
        result.seconds = left
        if result.locked {
            result.title = decision.reason == "routine" && now < end
                ? "\(decision.remaining.count) chore\(decision.remaining.count == 1 ? "" : "s") left" : "Free time is over"
            result.detail = decision.reason == "routine" && now < end
                ? "Free time isn't earned yet" : "Your allowed apps are still available."
        } else if now >= end || restored {
            result.title = "Free time is available"
            result.detail = "Check Kinwall for today's routine."
        } else if decision.reason == "scheduled" && now < end {
            result.title = "Routine starts in \(Self.countdown(left))"
            result.detail = "Your routine starts soon."
        } else {
            result.title = "\(Self.countdown(left)) left"
            result.detail = decision.reason == "bonus" ? "Enjoy your bonus Free time." : "Free time ends at \(decision.effectiveCutoff)."
        }
        return result
    }
    static func countdown(_ seconds: Int) -> String {
        let minutes = Int(ceil(Double(max(0, seconds)) / 60))
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}
enum AppPermission {
    /// Called only after validating Kinwall's Apple anchor and signing identifier.
    /// TestFlight/App Store signing leaves need not have our team's OU.
    static func kinwallTeamAllowed(_ team: String?, helperTeam: String?) -> Bool {
        guard let team, let helperTeam, !helperTeam.isEmpty else { return false }
        return team == helperTeam
    }
    static let always: Set<String> = ["family.kinwall.app", "family.kinwall.mac.helper", "com.apple.finder", "com.apple.loginwindow", "com.apple.systempreferences"]
    static func allowed(_ identifier: String?, local: [String]) -> Bool {
        guard let identifier else { return false }
        return always.contains(identifier) || local.contains(identifier)
    }
}
enum HelperOperation {
    /// Any signed-in account may ask about itself; everything else, uninstall included, needs an administrator.
    static func allowed(_ operation: String, admin: Bool) -> Bool { admin || operation == "state" || operation == "check" }
}
enum WarningThresholds {
    static func crossed(previous: Int, current: Int) -> [Int] {
        [600, 300, 60].filter { previous > $0 && current <= $0 && current > 0 }
    }
}
