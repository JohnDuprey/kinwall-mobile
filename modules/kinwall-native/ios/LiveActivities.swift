import ActivityKit
import Foundation
import CryptoKit
import UIKit

/// The app's Live Activities (a cooking timer, a shopping trip, the next leave-by or start-prep
/// time, a medicine that's due), started, updated and ended from the web app's messages (src/liveActivities.ts, and
/// web/src/liveActivity.ts in the kinwall repo, which decides what they say). The server may
/// start one medicine card per person. The deployment target is iOS 17, so ActivityKit and its interactive buttons are always
/// there; Live Activities turned off in Settings make all of this a no-op.
@MainActor public enum LiveActivities {
    typealias Attributes = KinwallActivityAttributes
    private static let eventWork = EventActivityCoordinator()
    private static var medicineOwned = false
    private static var medicineSurvivors = Set<String>()
    private static var observed = Set<String>()
    private static var reportedMedicine: [String: (token: [String: Any], send: ([String: Any]) -> Void)] = [:]

    /// Apple push is only signed in with a paid team: the plugin sets KinwallPush when a build has
    /// the push entitlement (KINWALL_PUSH=1 at prebuild, docs/PLAN.md). Without it no tokens are asked for.
    nonisolated static var pushEnabled: Bool { Bundle.main.object(forInfoDictionaryKey: "KinwallPush") as? Bool ?? false }

    /// The web app's kind ("leaveBy") and the attributes' ("leave" or "prep").
    nonisolated static func group(_ kind: String) -> Set<String> { kind == "leaveBy" ? ["leave", "prep"] : [kind] }
    /// The kind's activities still on screen. A stale one (past its stale date: a timer that's up, a
    /// leave-by time that came) is still there too, as is an ended one waiting out its dismissal
    /// policy, so ending or replacing the kind ends them as well.
    static func onScreen(_ kind: String) -> [Activity<Attributes>] {
        Activity<Attributes>.activities.filter { group(kind).contains($0.opened.attributes.kind) && $0.activityState != .dismissed }
    }

    /// Cooking timers (their finishes, ms since 1970) whose activity the person took away: swiped
    /// off the Lock Screen, or Stop on the timer's alarm. A later payload with only these (the page
    /// catching up: "Done: Rice") doesn't bring it back; a timer that's new, or paused and resumed, does.
    private static var seenOff = Set<Double>()
    /// The timers in the last cooking payload: the ones a swiped-away activity was about.
    private static var lastTimers = Set<Double>()
    /// Activities the app ended itself, so their end isn't taken for a swipe.
    private static var endedHere = Set<String>()
    /// A timer that rang stays on the Lock Screen as "Done: Rice" this long, then iOS takes it away,
    /// even if cooking mode is never opened again.
    static let doneFor: TimeInterval = 5 * 60
    /// A shopping trip the page hasn't touched this long goes stale, and the next stale sweep ends it.
    nonisolated static let shoppingIdle: TimeInterval = 3 * 60 * 60

    private static func close(_ activity: Activity<Attributes>, _ content: ActivityContent<Attributes.ContentState>? = nil, after: Date? = nil) async {
        if activity.attributes.kind == "cooking" { endedHere.insert(activity.id) }
        forgetMedicineToken(activity.id)
        await activity.end(content, dismissalPolicy: after.map { .after($0) } ?? .immediate)
    }

    /// Starts the kind's activity, or updates the one showing. What an activity is about (its
    /// attributes) can't change, so another recipe, store or event ends the old one first.
    static func set(kind: String, json: String, colors: Attributes.Colors?, onToken: @escaping ([String: Any]) -> Void) async throws {
        if coalesced.contains(kind) {
            try await eventWork.perform { try await setActivity(kind: kind, json: json, colors: colors, onToken: onToken) }
        } else {
            try await setActivity(kind: kind, json: json, colors: colors, onToken: onToken)
        }
    }

    private static func setActivity(kind: String, json: String, colors: Attributes.Colors?, onToken: @escaping ([String: Any]) -> Void) async throws {
        if (kind == "medication" || kind == "event") && UIApplication.shared.applicationState != .active { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let (attributes, state, stale) = try content(kind: kind, json: json, colors: colors) else { return }
        if kind == "medication" {
            // No stale date, no new or changed card: the one that's up keeps its own limit.
            guard !medicineOwned, let stale, stale > .now else { return }
            try await setMedicine(attributes, state, stale, onToken)
            return
        }
        if kind == "event", let key = attributes.activity, UserDefaults.standard.bool(forKey: "dismissed:" + key) { return }
        var current: Activity<Attributes>?
        for activity in onScreen(kind).sorted(by: { $0.id < $1.id }) {
            if current == nil, activity.activityState != .ended, same(activity.opened.attributes, attributes) { current = activity }
            else { await close(activity) }
        }
        // A button's failure line outlasts the page's next update (ContentState.keepingFailure).
        let next = ActivityContent(state: state.keepingFailure(of: current?.opened.state), staleDate: stale)
        if kind == "cooking" {
            let timers = cookingTimers(json)
            lastTimers = timers
            // Rang: it says "Done" on the Lock Screen for a few minutes and goes, out of the Dynamic
            // Island now. Never started just to say so.
            if state.done { if let current { await close(current, next, after: .now.addingTimeInterval(doneFor)) }; return }
            if current == nil && timers.isSubset(of: seenOff) { return }
        }
        // A card the server started sealed keeps its attributes inside the sealed block: the page's
        // plain state would leave it unable to open. The server's own updates keep it current.
        if let current { if current.attributes.kind != "sealed" { await current.update(next) }; return }
        let push = pushEnabled && attributes.activity != nil
        let activity = try Activity.request(attributes: attributes, content: next, pushType: push ? .token : nil)
        if push { watchToken(activity, onToken) }
        if kind == "cooking" { watchSwipe(activity) }
        if kind == "event" { watchEventDismissal(activity) }
    }

    static func setMedicineOwnership(_ owned: Bool) async -> [String] {
        var retired: [String] = []
        try? await eventWork.perform {
            let enrolling = owned && !medicineOwned
            medicineOwned = owned
            if enrolling {
                for card in onScreen("medication") where card.opened.attributes.person == nil {
                    if let key = card.opened.attributes.activity { retired.append(key) }
                    await close(card)
                }
            }
            await coalesce("medication", preferred: nil)
        }
        return retired
    }

    private static func setMedicine(_ attributes: Attributes, _ state: Attributes.ContentState, _ stale: Date, _ onToken: @escaping ([String: Any]) -> Void) async throws {
        await coalesce("medication", preferred: nil)
        let cards = onScreen("medication").filter(running)
        if cards.contains(where: { serverMedicine($0) || $0.opened.attributes.person != nil }) { return }
        var current = cards.first { $0.opened.attributes.activity == attributes.activity }
        for card in cards where card.id != current?.id { await close(card) }
        // Upgrade a legacy local card before writing any new content onto it.
        if let card = current, card.attributes.kind != "sealed", card.attributes.dose != nil {
            await close(card)
            current = nil
        }
        if (try? PushStore.liveRing()) == nil { _ = PushStore.announcement(live: true) }
        let display = state.keepingFailure(of: current?.opened.state)
        let sealed = (try? PushStore.liveRing()).flatMap { try? attributes.sealedMedicine(display, using: $0.current) }
        let raw: Attributes
        if sealed != nil { raw = .init(kind: "sealed", name: "Kinwall", activity: Attributes.localMedicine) }
        else { raw = .init(kind: "medication", name: "Medicine", activity: attributes.activity) }
        let next = ActivityContent(state: sealed ?? .init(title: Attributes.closedTitle), staleDate: stale)
        if let card = current {
            if card.attributes.kind == raw.kind {
                await card.update(next)
                return
            }
            await close(card)
        }
        let push = pushEnabled && sealed != nil
        let card = try Activity.request(attributes: raw, content: next, pushType: push ? .token : nil)
        if push { watchToken(card, onToken) }
    }

    nonisolated private static func watchEventDismissal(_ activity: Activity<Attributes>) {
        Task { for await status in activity.activityStateUpdates where status == .dismissed {
            if let key = activity.opened.attributes.activity { UserDefaults.standard.set(true, forKey: "dismissed:" + key) }
            return
        } }
    }

    /// A cooking activity the person swiped away: its timers aren't shown again.
    private static func watchSwipe(_ activity: Activity<Attributes>) {
        Task {
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                if endedHere.remove(activity.id) == nil { seenOff.formUnion(lastTimers) }
                return
            }
        }
    }

    /// Stop on a cooking timer's alarm (CookingAlarms: its stop intent, which iOS runs in the app even
    /// while it's closed): the activity showing that timer goes now, and doesn't come back when the
    /// page next says it's done. `at`: the timer's finish, ms since 1970.
    public static func timerStopped(at: Double) async {
        seenOff.insert(at)
        for activity in onScreen("cooking") where activity.opened.state.date.map({ abs($0.timeIntervalSince1970 * 1000 - at) < 1000 }) ?? false {
            await close(activity)
        }
    }

    static func end(kind: String) async {
        if (kind == "medication" || kind == "event") && UIApplication.shared.applicationState != .active { return }
        if coalesced.contains(kind) {
            try? await eventWork.perform {
                if kind == "medication" && medicineOwned { return }
                for activity in onScreen(kind) where kind != "medication" || activity.opened.attributes.person == nil {
                    await close(activity)
                }
            }
        } else {
            for activity in onScreen(kind) { await close(activity) }
        }
    }

    static func endAll() async {
        try? await eventWork.perform {
            for activity in Activity<Attributes>.activities { await close(activity) }
        }
    }

    /// Ones the page can't end because the app wasn't open: a leave-by past its end, a cooking
    /// timer that rang half an hour ago, a shopping trip idle for `shoppingIdle`. Called when the app comes back and from background refresh.
    static func endStale(now: Date = .now) async {
        try? await eventWork.perform {
            await removeStale(now: now)
            await coalesce("medication", preferred: nil)
        }
    }

    private static func removeStale(now: Date) async {
        for activity in Activity<Attributes>.activities where activity.activityState == .active || activity.activityState == .stale {
            let a = activity.opened.attributes, s = activity.opened.state
            // A sealed card the app can't open either, with its key readable: it never will, and with
            // no update token the server can't end it. Opening Kinwall takes it away.
            let lost = activity.attributes.kind == "sealed" && s.title == Attributes.closedTitle && (try? PushStore.liveRing()) != nil
            let over = (s.event.flatMap { date($0.endsAt) }.map { $0 <= now } ?? false) || (a.endsAt.map { $0 <= now } ?? false) || (a.kind == "medication" && (activity.content.staleDate.map { $0 <= now } ?? false)) || (a.kind == "cooking" && (s.date.map { $0.addingTimeInterval(30 * 60) <= now } ?? false)) || (a.kind == "shopping" && (activity.content.staleDate.map { $0 <= now } ?? false))
            // A taken card the intent didn't get to end (the app closed in between) goes now.
            if over || lost || s.saysTaken { await close(activity) }
        }
    }

    /// With push (a paid team): the push-to-start token, and each leave-by activity's update token
    /// (ones the server started too), for the app to register with the server.
    nonisolated static func watchPush(_ onToken: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            try? await eventWork.perform { for kind in coalesced { await coalesce(kind, preferred: nil) } }
            guard pushEnabled else { return }
            if #available(iOS 17.2, *) {
                Task {
                    if let data = Activity<Attributes>.pushToStartToken { onToken(["kind": "start", "token": hex(data)]) }
                    for await data in Activity<Attributes>.pushToStartTokenUpdates { onToken(["kind": "start", "token": hex(data)]) }
                }
            }
            for activity in Activity<Attributes>.activities { watchToken(activity, onToken) }
            for await activity in Activity<Attributes>.activityUpdates { watchToken(activity, onToken) }
        }
    }

    /// Kinds the server can start by push while the app shows one too.
    nonisolated static let coalesced: Set<String> = ["event", "medication"]

    private static func running(_ card: Activity<Attributes>) -> Bool {
        card.activityState == .active || card.activityState == .stale
    }

    private static func serverMedicine(_ card: Activity<Attributes>) -> Bool {
        card.attributes.kind == "sealed" && card.attributes.activity != Attributes.localMedicine
    }

    /// Reconcile from the current inventory, never from the token callback's ordering.
    private static func coalesce(_ kind: String, preferred: String?) async {
        let cards = onScreen(kind)
        if kind == "medication" {
            let keep = EventActivityCoordinator.medicineKeepers(cards.map {
                let a = $0.opened.attributes
                return .init(id: $0.id, activity: a.activity, person: a.person, remote: serverMedicine($0),
                             running: running($0) && (a.endsAt ?? $0.content.staleDate ?? .distantFuture) > .now)
            }, preferred: medicineSurvivors)
            medicineSurvivors = keep
            for card in cards where running(card) && !keep.contains(card.id) { await close(card) }
            return
        }
        let keep = EventActivityCoordinator.keeper(cards.map {
            .init(id: $0.id, activity: $0.opened.attributes.activity, running: running($0) && !UserDefaults.standard.bool(forKey: "dismissed:" + ($0.opened.attributes.activity ?? "")))
        }, preferred: preferred)
        for card in cards where card.id != keep { await close(card) }
    }

    private static func forgetMedicineToken(_ id: String) {
        guard let old = reportedMedicine.removeValue(forKey: id) else { return }
        var discarded = old.token
        discarded["discarded"] = true
        discarded["token"] = ""
        old.send(discarded)
    }

    private static func watchToken(_ activity: Activity<Attributes>, _ onToken: @escaping ([String: Any]) -> Void) {
        let initial = activity.opened.attributes
        let mayBeMedicine = initial.kind == "medication" || initial.kind == "sealed"
        guard mayBeMedicine || initial.activity != nil, running(activity), observed.insert(activity.id).inserted else { return }
        if initial.kind == "event" { watchEventDismissal(activity) }

        func publish() async {
            try? await eventWork.perform {
                let before = activity.opened.attributes
                if coalesced.contains(before.kind) { await coalesce(before.kind, preferred: before.activity) }
                let a = activity.opened.attributes
                guard running(activity), let key = a.activity, let data = activity.pushToken else { return }
                var token: [String: Any] = ["kind": "update", "token": hex(data), "activity": key, "instance": activity.id]
                if let ends = a.endsAt { token["endsAt"] = ISO8601DateFormatter().string(from: ends) }
                if a.kind == "medication" {
                    if let old = reportedMedicine[activity.id]?.token,
                       old["token"] as? String == token["token"] as? String,
                       old["activity"] as? String == key { return }
                    forgetMedicineToken(activity.id)
                    reportedMedicine[activity.id] = (token, onToken)
                }
                onToken(token)
            }
        }
        Task {
            await publish()
            for await _ in activity.pushTokenUpdates { await publish() }
        }
        let changes = mayBeMedicine ? Task { for await _ in activity.contentUpdates { await publish() } } : nil
        Task {
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                changes?.cancel()
                observed.remove(activity.id)
                forgetMedicineToken(activity.id)
                return
            }
        }
    }

    nonisolated private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    nonisolated private static func same(_ a: Attributes, _ b: Attributes) -> Bool {
        a.kind == b.kind && a.name == b.name && a.listId == b.listId && a.eventId == b.eventId && a.activity == b.activity && (a.kind == "event" || a.colors == b.colors) && a.dose == b.dose
    }

    // MARK: - The web app's payloads (web/src/liveActivity.ts)

    private struct At: Decodable { let at: Double }
    private struct CookingTimers: Decodable { let endsAt: Double; let alarms: [At]? }
    /// The timer shown and every running one's finish.
    nonisolated private static func cookingTimers(_ json: String) -> Set<Double> {
        guard let p = try? JSONDecoder().decode(CookingTimers.self, from: Data(json.utf8)) else { return [] }
        return Set([p.endsAt] + (p.alarms ?? []).map(\.at))
    }
    /// `check`: a range's (web/src/liveActivity.ts); absent for a single time and from older pages.
    private struct Cooking: Decodable { let recipe: String; let timer: String; let step: String; let endsAt: Double; let done: Bool; let more: Int; let check: Check?; let timerId: Double?; let left: Double?; let nativeRevision: String? }
    private struct Check: Decodable { let at: Double }
    private struct Shopping: Decodable { let listId: String; let store: String; let left: Int; let next: Attributes.Entry?; let upcoming: [Attributes.Entry] }
    private struct Medication: Decodable { let medicationId: String; let date: String; let time: String; let label: String; let headline: String; let windowEndsAt: String; let stage: String; let named: Bool? }
    private struct LeaveBy: Decodable { let activity: String; let eventId: String; let title: String; let prep: Bool; let at: String; let endsAt: String; let headline: String; let urgent: String }

    nonisolated private static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    nonisolated static func content(kind: String, json: String, colors: Attributes.Colors?) throws -> (Attributes, Attributes.ContentState, Date?)? {
        let data = Data(json.utf8), decoder = JSONDecoder()
        switch kind {
        case "cooking":
            let p = try decoder.decode(Cooking.self, from: data)
            let ends = Date(timeIntervalSince1970: p.endsAt / 1000), check = p.check.map { Date(timeIntervalSince1970: $0.at / 1000) }
            // Stale at its end, even for a range: the activity counts to the end and says when to check.
            return (Attributes(kind: "cooking", name: p.recipe, colors: colors), .init(title: p.timer, detail: p.step, date: p.left == nil ? ends : nil, count: p.more, done: p.done, check: p.left == nil ? check : nil, timerId: p.timerId, timerEnd: p.endsAt, left: p.left, nativeRevision: p.nativeRevision), p.done || p.left != nil ? nil : ends)
        case "shopping":
            let p = try decoder.decode(Shopping.self, from: data)
            return (Attributes(kind: "shopping", name: p.store, listId: p.listId, colors: colors), .init(title: p.next?.title ?? "", detail: p.next?.aisle, count: p.left, itemId: p.next?.id, queue: p.upcoming), .now.addingTimeInterval(shoppingIdle))
        case "leaveBy":
            let p = try decoder.decode(LeaveBy.self, from: data)
            guard let at = date(p.at) else { return nil }
            let attributes = Attributes(kind: p.prep ? "prep" : "leave", name: p.title, eventId: p.eventId, activity: p.activity, endsAt: date(p.endsAt), colors: colors)
            return (attributes, .init(title: p.headline, detail: p.urgent, date: at), at)
        case "event":
            let p = try decoder.decode(Attributes.Event.self, from: data)
            guard let start = date(p.startsAt), let end = date(p.eventEndsAt), let until = date(p.endsAt) else { return nil }
            let lead = p.leadAt.flatMap { date($0) }
            let target = Date.now >= start ? end : lead.map { Date.now < $0 ? $0 : start } ?? start
            let headline = Date.now >= start ? "Ends in" : target == start ? "Starts in" : p.prep ? "Start prep in" : "Leave in"
            return (Attributes(kind: "event", name: "Event", eventId: p.eventId, activity: p.activity, colors: colors), .init(title: p.title, detail: headline, date: target, event: p), until)
        case "medication":
            // The label is the web app's own (generic unless the device opted into names): shown as is.
            let p = try decoder.decode(Medication.self, from: data)
            guard let until = date(p.windowEndsAt) else { return nil }
            let digest = SHA256.hash(data: Data("medication:\(p.medicationId):\(p.date):\(p.time):\(p.windowEndsAt)".utf8)).map { String(format: "%02x", $0) }.joined()
            let activity = "medication:\(digest):\(p.named == true ? "names" : "private")"
            let attributes = Attributes(kind: "medication", name: p.label, activity: activity, endsAt: until, colors: colors, dose: .init(medicationId: p.medicationId, date: p.date, time: p.time))
            return (attributes, .init(title: p.headline, detail: p.stage, date: until), until)
        default:
            return nil
        }
    }
}


private extension Activity where Attributes == KinwallActivityAttributes {
    var opened: (attributes: KinwallActivityAttributes, state: KinwallActivityAttributes.ContentState) {
        attributes.opened(content.state)
    }
}
