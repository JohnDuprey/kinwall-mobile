import ActivityKit
import AppIntents
import KinwallKit
#if canImport(KinwallNative)
internal import KinwallNative // the app: KinwallActivityAttributes comes from the native module
#endif

// "Got it" on the shopping trip's Live Activity, and Taken / Snooze on a medicine's (below) (targets/widgets/LiveActivities.swift). Compiled into
// the app and the widget extension (plugins/withKinwallNative.js): the button needs the type there,
// and iOS may run it in either process (in the iOS 27 Simulator it runs in the extension, which can
// update the activity too), so both copies do the whole job.
//
// It ticks the item with the widgets' own everyday-access key from the shared Keychain group
// (KinwallKit SharedKeychain), which a free Personal Team signs, so no App Group and no waiting
// for the app's page. Then it moves the activity on to the next item it carries (up to five; the
// page sends a fresh list when it's next open). Signed out, it fails and Open is the way in.

struct GotItIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Got it"
    static let isDiscoverable = false
    @Parameter(title: "List") var listId: String
    @Parameter(title: "Item") var itemId: String
    init() {}
    init(listId: String, itemId: String) { self.listId = listId; self.itemId = itemId }

    func perform() async throws -> some IntentResult {
        let mine = Activity<KinwallActivityAttributes>.activities.filter { $0.attributes.kind == "shopping" && $0.content.state.itemId == itemId } // listId may be the other list's
        let connection = try? SharedKeychain.widgetStore.load()
        if connection == nil, (try? SharedKeychain.demoStore.load()) == nil { throw GotItError.signedOut } // the demo: its sample list just moves on
        // It moves on to the next item at once, without its buttons while it saves (docs/WIDGETS-AND-WATCH.md, Tap feedback).
        let before = mine.map { $0.content.state }
        let what = before.first.map { $0.title.isEmpty ? "it" : $0.title } ?? "it"
        for activity in mine {
            var s = activity.content.state
            let rest = Array((s.queue ?? []).drop { $0.id != itemId }.dropFirst())
            s.count = max(0, s.count - 1)
            s.itemId = rest.first?.id
            s.title = rest.first?.title ?? ""
            s.detail = rest.first?.aisle
            s.queue = rest
            s.status = WidgetTapNote.ticking(what)
            s.statusUntil = nil
            s.busy = true
            await activity.update(ActivityContent(state: s, staleDate: nil))
        }
        if let connection {
            do { try await KinwallClient(connection).setDone(true, item: itemId, in: listId) } catch {
                // The item comes back, saying so; Got it tries again.
                for (activity, s) in zip(mine, before) { await sayFailed(activity, s, WidgetTapNote.failure(error, doing: what == "it" ? "Got it" : what)) }
                return .result()
            }
        }
        for activity in mine {
            var s = activity.content.state
            s.status = WidgetTapNote.got(what)
            s.statusUntil = nil
            s.busy = nil
            await activity.update(ActivityContent(state: s, staleDate: nil))
        }
        return .result()
    }
}

/// A Live Activity button's save failed (docs/WIDGETS-AND-WATCH.md, Tap feedback): the activity
/// goes back to how it was before the tap, says what didn't save and why, and its buttons are
/// there to try again.
func sayFailed(_ activity: Activity<KinwallActivityAttributes>, _ before: KinwallActivityAttributes.ContentState, _ line: String) async {
    var s = before
    s.status = line
    s.statusUntil = .now.addingTimeInterval(KinwallActivityAttributes.ContentState.failureFor) // through the page's own next update
    s.busy = nil
    await activity.update(ActivityContent(state: s, staleDate: nil))
}

/// A Live Activity button was tapped: it says so at once, without its buttons while it saves.
func saySaving(_ activity: Activity<KinwallActivityAttributes>, _ line: String) async {
    var s = activity.content.state
    s.status = line
    s.statusUntil = nil
    s.busy = true
    await activity.update(ActivityContent(state: s, staleDate: nil))
}

enum GotItError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    var localizedStringResource: LocalizedStringResource { "Open Kinwall to sign in first." }
}

// Taken and Snooze on the medicine Live Activity (targets/widgets/LiveActivities.swift): the dose is
// marked with the widgets' key, which belongs to the device's person, so the server lets a person's
// own phone mark only theirs. Both end the activity; a snoozed card can return when the dose is due again.
struct MarkDoseActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark a dose"
    /// Writes to the family's Kinwall: only on an unlocked device (docs/WIDGETS-AND-WATCH.md, Locked iPhone).
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = false
    @Parameter(title: "Medicine") var medicationId: String
    @Parameter(title: "Date") var date: String
    @Parameter(title: "Time") var time: String
    @Parameter(title: "Action") var action: String
    init() {}
    init(medicationId: String, date: String, time: String, action: String) { self.medicationId = medicationId; self.date = date; self.time = time; self.action = action }

    func perform() async throws -> some IntentResult {
        let tuple = KinwallActivityAttributes.Dose(medicationId: medicationId, date: date, time: time)
        func matches(_ card: Activity<KinwallActivityAttributes>) -> Bool {
            card.attributes.opened(card.content.state).attributes.dose == tuple
        }
        let mine = Activity<KinwallActivityAttributes>.activities.filter(matches)
        let connection = try? SharedKeychain.widgetStore.load()
        if connection == nil, (try? SharedKeychain.demoStore.load()) == nil { throw GotItError.signedOut } // the demo: nothing to save
        for activity in mine where matches(activity) {
            var state = activity.content.state
            state.status = action == "snooze" ? "Snoozing…" : WidgetTapNote.saving
            state.statusUntil = nil
            state.busy = true
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
        if let connection {
            let dose = DueDose(medicationId: medicationId, memberId: "", date: date, time: time, dueAt: "", name: nil, dose: nil)
            do { try await KinwallClient(connection).mark(dose, action == "snooze" ? .snooze : .taken) } catch {
                // It comes back, saying so, with Taken and Snooze there to try again.
                for activity in mine where matches(activity) {
                    var state = activity.content.state
                    state.status = WidgetTapNote.failure(error, doing: action == "snooze" ? "Snooze" : "Taken")
                    state.statusUntil = .now.addingTimeInterval(KinwallActivityAttributes.ContentState.failureFor)
                    state.busy = nil
                    await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
                }
                return .result()
            }
        }
        // Snooze clears only this dose's card until it's due again.
        if action == "snooze" {
            for activity in mine where matches(activity) { await activity.end(nil, dismissalPolicy: .immediate) }
            return .result()
        }
        // iOS takes an ended activity out of the Dynamic Island at once, so Taken is shown first and the
        // card ended 2 seconds later. Nothing here holds up another card's buttons. The near stale date
        // lets the app's sweep take the card away if this is cut short (so does the server's own end).
        var shown: [(Activity<KinwallActivityAttributes>, ActivityContent<KinwallActivityAttributes.ContentState>)] = []
        for activity in mine where matches(activity) {
            var s = activity.content.state
            s.status = KinwallActivityAttributes.ContentState.taken
            s.statusUntil = nil
            // No buttons while it stays: the card just read may predate "Saving…".
            s.busy = true
            let content = ActivityContent(state: s, staleDate: .now.addingTimeInterval(4))
            await activity.update(content)
            shown.append((activity, content))
        }
        try? await Task.sleep(for: .seconds(2)) // cancelled: end it now
        // Already ended by the server's push: ending again leaves it ended. The Lock Screen keeps it 2 more seconds.
        for (activity, content) in shown { await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(2))) }
        return .result()
    }
}

#if canImport(KinwallNative)
// Stop on a cooking timer's alarm (iOS 26 AlarmKit, modules/kinwall-native CookingAlarms.swift):
// iOS runs it in the app, even while it's closed, so the timer's Live Activity goes with the alarm
// instead of waiting for the page. App only: AlarmKit runs a stop intent in the app's process.
struct StopCookingTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop a cooking timer"
    static let isDiscoverable = false
    @Parameter(title: "Finish") var at: Double
    init() {}
    init(at: Double) { self.at = at }

    func perform() async throws -> some IntentResult {
        await LiveActivities.timerStopped(at: at)
        return .result()
    }
}
#endif

/// Stops this occurrence on the person's phones; never edits or cancels the calendar event.
struct StopEventActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop showing"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Event") var eventId: String
    @Parameter(title: "Occurrence") var occurrenceStart: String
    init() {}
    init(eventId: String, occurrenceStart: String) { self.eventId = eventId; self.occurrenceStart = occurrenceStart }
    func perform() async throws -> some IntentResult {
        let mine = Activity<KinwallActivityAttributes>.activities.filter {
            let event = $0.attributes.opened($0.content.state).state.event // sealed cards carry it inside
            return event?.eventId == eventId && (event?.occurrenceStart ?? "") == occurrenceStart
        }
        if let connection = try? SharedKeychain.widgetStore.load() {
            let before = mine.map { $0.content.state }
            for activity in mine { await saySaving(activity, WidgetTapNote.saving) }
            let url = URL(string: "api/events/\(eventId)/follow", relativeTo: connection.baseURL)!
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            request.httpMethod = "PUT"
            request.setValue("Bearer \(connection.key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["enabled": false, "scope": "occurrence"]
            if !occurrenceStart.isEmpty { body["occurrenceStart"] = occurrenceStart }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.notSaved }
            } catch {
                for (activity, s) in zip(mine, before) { await sayFailed(activity, s, WidgetTapNote.failure(error, doing: "Stop showing")) }
                return .result()
            }
        } else { throw GotItError.signedOut }
        for activity in mine { await activity.end(nil, dismissalPolicy: .immediate) }
        return .result()
    }
}

/// LiveActivityIntent executes in the app process without opening its UI. The widget target
/// carries the same parameter metadata; the native module exists in the app target only.
struct SetCookingTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or start a timer"
    static let isDiscoverable = false
    @Parameter(title: "Timer") var timerId: Double
    @Parameter(title: "Start") var start: Bool
    @Parameter(title: "Finish") var endsAt: Double
    @Parameter(title: "Revision") var revision: String
    init() {}
    init(timerId: Double, start: Bool, endsAt: Double, revision: String) {
        self.timerId = timerId; self.start = start; self.endsAt = endsAt; self.revision = revision
    }
    func perform() async throws -> some IntentResult {
        #if canImport(KinwallNative)
        try await CookingTimerControls.change(id: timerId, start: start, expectedEnd: endsAt, expectedRevision: revision)
        #endif
        return .result()
    }
}
