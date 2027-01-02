import ActivityKit
import Foundation

// The Live Activities' data, shared by the app (this module starts and updates them) and the
// widget extension (targets/widgets/LiveActivities.swift draws them; plugins/withKinwallNative.js
// compiles this same file into it). ActivityKit matches the two by the type's name, and the
// server's push (kinwall server/src/notify.ts runLiveActivities) sends this exact JSON, so keep all
// three in step. Dates in a content state decode as seconds since 2001 (Swift's default).

public struct KinwallActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Cooking: the timer's name. Shopping: the item to get now ("" when all done). Leave / prep: the headline.
        /// Medication: the web app's headline ("Time for Maya's medicine").
        struct Envelope: Codable, Hashable {
            let v: Int
            let k, c: String
        }
        var sealed: Envelope?
        public var title: String
        /// Cooking: "Step 3 · Simmer". Shopping: that item's aisle. Leave / prep: the "now" line.
        /// Medication: "due" or "late" (still inside its window).
        public var detail: String?
        /// Cooking: when the timer's up. Leave / prep: the leave-by or start-prep time. Medication: the
        /// end of its window.
        public var date: Date?
        /// Cooking: other timers running. Shopping: items left.
        public var count: Int
        /// Cooking: the timer rang.
        public var done: Bool
        /// Cooking, a range ("5–6 min"): when it's time to check. Nil for a single time, and in
        /// payloads from before ranges (KinwallKit CookingLine).
        public var check: Date?
        /// Shopping: the item to get now, then the few after it, so "Got it" can move on without the
        /// app's page and the activity can say what's after it.
        public var itemId: String?
        public var queue: [Entry]?
        public var event: Event?
        /// Cooking controls, absent in activities from older pages. Left is frozen milliseconds.
        public var timerId: Double?
        public var timerEnd: Double?
        public var left: Double?
        public var nativeRevision: String?
        /// What a button just did, in place of the line under the state until the next update
        /// ("Ticking off Milk…", "✓ Got Milk", or why it didn't save); never sent by the server.
        public var status: String?
        /// A button's save is running: no buttons, so it can't be sent twice.
        public var busy: Bool?
        /// A failure line stays through the page's own next update until then (keepingFailure);
        /// never sent by the server.
        public var statusUntil: Date?
        /// How long a button's failure line outlasts the page's updates: a button's wake reloads the
        /// app's page about 2 s later, and its update would wipe the reason before it could be read.
        public static let failureFor: TimeInterval = 60
        /// The status Taken leaves once the dose is saved: the card has nothing left to do.
        public static let taken = "💊 Marked as taken"
        public var saysTaken: Bool { status == Self.taken }

        /// The page's update, still saying why the last button's save failed while that's fresh and
        /// the activity is on the same item. A done line, or a later success, isn't kept.
        public func keepingFailure(of was: Self?, at now: Date = .now) -> Self {
            guard let was, status == nil, let until = was.statusUntil, now < until, was.itemId == itemId else { return self }
            var s = self
            s.status = was.status
            s.statusUntil = until
            return s
        }

        public init(title: String, detail: String? = nil, date: Date? = nil, count: Int = 0, done: Bool = false, itemId: String? = nil, queue: [Entry]? = nil, check: Date? = nil, event: Event? = nil, timerId: Double? = nil, timerEnd: Double? = nil, left: Double? = nil, nativeRevision: String? = nil, status: String? = nil, busy: Bool? = nil) {
            self.title = title; self.detail = detail; self.date = date; self.count = count; self.done = done; self.itemId = itemId; self.queue = queue
            self.check = check; self.event = event
            self.timerId = timerId; self.timerEnd = timerEnd; self.left = left; self.nativeRevision = nativeRevision
            self.status = status; self.busy = busy
        }
    }

    /// ISO strings match the server's schedule and remain mutable when an event is edited.
    public struct Event: Codable, Hashable {
        public var activity: String
        public var eventId: String
        public var occurrenceStart: String?
        public var title: String
        public var location: String?
        public var showAt: String
        public var startsAt: String
        public var endsAt: String
        public var eventEndsAt: String
        public var leadAt: String?
        public var prep: Bool
        public var link: URL? {
            var u = URLComponents(string: "family.kinwall.app:/open")!
            u.queryItems = [URLQueryItem(name: "to", value: "event"), URLQueryItem(name: "event", value: eventId), URLQueryItem(name: "at", value: startsAt)]
            return u.url
        }
    }

    public struct Entry: Codable, Hashable {
        public var id: String
        public var title: String
        public var aisle: String?
        /// Set only when the item is on the other list of a combined store trip (Groceries and
        /// Shopping); nil means the activity's own list, as older payloads always did.
        public var listId: String?
        public init(id: String, title: String, aisle: String?, listId: String? = nil) { self.id = id; self.title = title; self.aisle = aisle; self.listId = listId }
    }

    /// The family's colors when the app has them (its saved appearance), as #RRGGBB; nil draws Kinwall's.
    public struct Colors: Codable, Hashable {
        public var bg: String
        public var fg: String
        public var accent: String
        public init(bg: String, fg: String, accent: String) { self.bg = bg; self.fg = fg; self.accent = accent }
    }

    /// Medication: the dose Taken and Snooze mark (POST /api/medications/{id}/doses).
    public struct Dose: Codable, Hashable {
        public var medicationId: String
        public var date: String
        public var time: String
        public init(medicationId: String, date: String, time: String) { self.medicationId = medicationId; self.date = date; self.time = time }
    }

    /// "cooking", "shopping", "leave", "prep" or "medication".
    public var kind: String
    /// The recipe, the store, the event, or the medicine's label (the web app's, generic unless the
    /// device opted into names).
    public var name: String
    public var listId: String?
    public var eventId: String?
    /// Leave / prep: the server's name for it ("leaveBy:<event>@<start>"), so its push token is registered under it.
    public var activity: String?
    /// Leave / prep: when it should go (the event's start, or a few minutes after the time).
    public var endsAt: Date?
    public var colors: Colors?
    public var dose: Dose?
    /// Opaque grouping value sent only inside sealed medicine attributes.
    public var person: String?

    public init(kind: String, name: String, listId: String? = nil, eventId: String? = nil, activity: String? = nil, endsAt: Date? = nil, colors: Colors? = nil, dose: Dose? = nil, person: String? = nil) {
        self.kind = kind; self.name = name; self.listId = listId; self.eventId = eventId; self.activity = activity; self.endsAt = endsAt; self.colors = colors; self.dose = dose; self.person = person
    }
}
