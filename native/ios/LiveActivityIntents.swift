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
        if let connection = try? SharedKeychain.widgetStore.load() {
            do { try await KinwallClient(connection).setDone(true, item: itemId, in: listId) } catch {
                // It stays on this item, saying so; Got it tries again.
                for activity in mine { await sayFailed(activity, WidgetTapNote.failure(error, doing: activity.content.state.title.isEmpty ? "Got it" : activity.content.state.title)) }
                return .result()
            }
        } else if (try? SharedKeychain.demoStore.load()) == nil {
            throw GotItError.signedOut
        } // the demo: its sample list just moves on
        for activity in mine {
            var s = activity.content.state
            let rest = Array((s.queue ?? []).drop { $0.id != itemId }.dropFirst())
            s.count = max(0, s.count - 1)
            s.itemId = rest.first?.id
            s.title = rest.first?.title ?? ""
            s.detail = rest.first?.aisle
            s.queue = rest
            await activity.update(ActivityContent(state: s, staleDate: nil))
        }
        return .result()
    }
}

/// A Live Activity button's save failed (docs/WIDGETS-AND-WATCH.md, Tap feedback): the activity
/// stays, its headline says what didn't save and why, and its buttons are there to try again.
func sayFailed(_ activity: Activity<KinwallActivityAttributes>, _ line: String) async {
    var s = activity.content.state
    s.title = line
    await activity.update(ActivityContent(state: s, staleDate: nil))
}

enum GotItError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    var localizedStringResource: LocalizedStringResource { "Open Kinwall to sign in first." }
}

// Taken and Snooze on the medicine Live Activity (targets/widgets/LiveActivities.swift): the dose is
// marked with the widgets' key, which belongs to the device's person, so the server lets a person's
// own phone mark only theirs. Both end the activity; the web app starts it again when a snooze runs out.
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
        let mine = Activity<KinwallActivityAttributes>.activities.filter { $0.attributes.dose == .init(medicationId: medicationId, date: date, time: time) }
        if let connection = try? SharedKeychain.widgetStore.load() {
            let dose = DueDose(medicationId: medicationId, memberId: "", date: date, time: time, dueAt: "", name: nil, dose: nil)
            do { try await KinwallClient(connection).mark(dose, action == "snooze" ? .snooze : .taken) } catch {
                // It stays, saying so, with Taken and Snooze there to try again.
                for activity in mine { await sayFailed(activity, WidgetTapNote.failure(error, doing: action == "snooze" ? "Snooze" : "Taken")) }
                return .result()
            }
        } else if (try? SharedKeychain.demoStore.load()) == nil {
            throw GotItError.signedOut
        } // the demo: nothing to save
        // Either way it goes: Taken is done, and after a snooze the web app starts it again when it's due.
        for activity in mine { await activity.end(nil, dismissalPolicy: .immediate) }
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
        if let connection = try? SharedKeychain.widgetStore.load() {
            let url = URL(string: "api/events/\(eventId)/follow", relativeTo: connection.baseURL)!
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            request.httpMethod = "PUT"
            request.setValue("Bearer \(connection.key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["enabled": false, "scope": "occurrence"]
            if !occurrenceStart.isEmpty { body["occurrenceStart"] = occurrenceStart }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw GotItError.signedOut }
        } else { throw GotItError.signedOut }
        for activity in Activity<KinwallActivityAttributes>.activities where activity.content.state.event?.eventId == eventId && (activity.content.state.event?.occurrenceStart ?? "") == occurrenceStart {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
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
