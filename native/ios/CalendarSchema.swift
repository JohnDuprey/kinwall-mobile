// iOS 27's calendar app schema (docs/WIDGETS-AND-WATCH.md, Siri): with it, Apple Intelligence's Siri
// hears "Add soccer Tuesday at 4 to Kinwall" or "Schedule the dentist for Maya on Friday at 3 in
// Kinwall" and hands us the title, times, people and place, and it can find the family's events
// ("When is Maya's dentist?") through the Spotlight semantic index (SemanticIndex below).
//
// A Kinwall calendar is a calendar, an event an event, and a family member an attendee (the
// event's people). The schema fixes every property and parameter; Kinwall events have no
// organizers, virtual location or attendee replies, so those are accepted and left out rather than
// guessed. A repeat Kinwall can't keep (more often than daily) is saved once (NewEvent.rrule).
//
// Like Add an event (FamilyIntents.swift) it uses the app's own sign-in when the phone has one (a
// grown-up's phone can add to every calendar), else the widgets' key (the calendars walls and kids
// may add to), and the server's rules for that key apply.
//
// The iOS 27 SDK (Xcode 27, Swift 6.4) has the schema; older Xcodes build the app without it.
#if compiler(>=6.4)
import AppIntents
import CoreSpotlight
import KinwallKit
import WidgetKit

@available(iOS 27.0, *)
@AppEnum(schema: .calendar.eventStatus)
enum KinwallEventStatus: String {
    case confirmed, tentative, cancelled
    static let caseDisplayRepresentations: [KinwallEventStatus: DisplayRepresentation] = [.confirmed: "Confirmed", .tentative: "Tentative", .cancelled: "Cancelled"]
}

@available(iOS 27.0, *)
@AppEnum(schema: .calendar.attendeeType)
enum KinwallAttendeeType: String {
    case person
    static let caseDisplayRepresentations: [KinwallAttendeeType: DisplayRepresentation] = [.person: "Person"]
}

@available(iOS 27.0, *)
@AppEnum(schema: .calendar.attendeeStatus)
enum KinwallAttendeeStatus: String {
    case accepted, declined, tentative
    static let caseDisplayRepresentations: [KinwallAttendeeStatus: DisplayRepresentation] = [.accepted: "Going", .declined: "Not going", .tentative: "Maybe"]
}

/// The schema requires it (for changing a repeating event); Kinwall's Siri only adds events.
@available(iOS 27.0, *)
@AppEnum(schema: .calendar.eventSpan)
enum KinwallEventSpan: String {
    case this, future, all
    static let caseDisplayRepresentations: [KinwallEventSpan: DisplayRepresentation] = [.this: "This event", .future: "This and later ones", .all: "Every one"]
}

/// Where an event is: Kinwall keeps a place as words.
@available(iOS 27.0, *)
@UnionValue
enum KinwallEventLocation { case text(String) }

/// A reminder before an event, in Kinwall's minutes-before.
@available(iOS 27.0, *)
@UnionValue
enum KinwallEventAlarm { case before(Duration) }

// MARK: - People

/// A family member, as an event's attendee ("with Maya", "for Sam"). Pets aren't offered (Member.isPerson).
@available(iOS 27.0, *)
@AppEntity(schema: .calendar.attendee)
struct KinwallAttendee {
    static let defaultQuery = KinwallAttendeeQuery()
    var id: String
    var person: IntentPerson
    var isAttendanceOptional: Bool
    var status: KinwallAttendeeStatus?
    var type: KinwallAttendeeType?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    var name: String { if case .displayName(let n) = person.name { n } else { "" } }

    init(_ m: Member) {
        id = m.id
        person = IntentPerson(identifier: .applicationDefined(m.id), name: .displayName(m.name), handle: nil)
        isAttendanceOptional = false; status = nil; type = .person
    }
}

@available(iOS 27.0, *)
struct KinwallAttendeeQuery: EntityStringQuery {
    func all() async throws -> [KinwallAttendee] {
        let members = DemoFamily.isOn ? DemoFamily.members : try await explained { try await eventsClient().members() }
        return members.filter(\.isPerson).map(KinwallAttendee.init)
    }
    func entities(for identifiers: [String]) async throws -> [KinwallAttendee] { try await all().filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [KinwallAttendee] {
        try await all().filter { $0.name.localizedCaseInsensitiveContains(string) || string.localizedCaseInsensitiveContains($0.name) }
    }
    func suggestedEntities() async throws -> [KinwallAttendee] { try await all() }
}

// MARK: - Calendars

/// One of the family's calendars in Kinwall (the ones from Google, Outlook or iCloud too).
@available(iOS 27.0, *)
@AppEntity(schema: .calendar.calendar)
struct KinwallCalendar {
    static let defaultQuery = KinwallCalendarQuery()
    var id: String
    var title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(_ c: Share.FamilyCalendar) { id = c.id; title = c.name }
}

/// The calendars this phone can add to, the family's default for new events first.
@available(iOS 27.0, *)
struct KinwallCalendarQuery: EntityStringQuery {
    func all() async throws -> [KinwallCalendar] {
        if DemoFamily.isOn { return [] }
        return try await explained { try await eventsClient().addableCalendars() }.map(KinwallCalendar.init)
    }
    func entities(for identifiers: [String]) async throws -> [KinwallCalendar] {
        if DemoFamily.isOn { return [] }
        // Every calendar, so an event on one this phone can't add to still says where it is.
        return try await explained { try await eventsClient().calendars() }.filter { identifiers.contains($0.id) }.map(KinwallCalendar.init)
    }
    func entities(matching string: String) async throws -> [KinwallCalendar] { try await all().filter { $0.title.localizedCaseInsensitiveContains(string) } }
    func suggestedEntities() async throws -> [KinwallCalendar] { try await all() }
    func defaultResult() async -> KinwallCalendar? { try? await all().first }
}

// MARK: - Events

/// An event on the family's Kinwall calendar (one occurrence of a repeating one, so its id is the
/// event's id and that occurrence's start: EventInstance.occurrenceId). Indexed in Spotlight
/// (SemanticIndex) so Siri and Spotlight can find it by what it's called.
@available(iOS 27.0, *)
@AppEntity(schema: .calendar.event)
struct KinwallEvent: IndexedEntity {
    static let defaultQuery = KinwallEventQuery()
    var id: String
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var calendar: KinwallCalendar
    var attendees: [KinwallAttendee]
    var organizers: [IntentPerson]
    var alarms: [KinwallEventAlarm]
    var location: KinwallEventLocation?
    var virtualLocation: URL?
    var note: AttributedString?
    var recurrence: Calendar.RecurrenceRule?
    var status: KinwallEventStatus?
    var travelTime: Duration?

    var displayRepresentation: DisplayRepresentation {
        let when = isAllDay ? startDate.formatted(.dateTime.weekday(.wide).month().day()) : startDate.formatted(.dateTime.weekday(.wide).month().day().hour().minute())
        return DisplayRepresentation(title: "\(title)", subtitle: "\(when)")
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.startDate = startDate
        set.endDate = endDate
        if case .text(let place) = location { set.namedLocation = place }
        set.participants = attendees.map(\.name)
        return set
    }

    /// `calendars` and `members` name the event's calendar and people; an unknown one is left out.
    init?(_ e: EventInstance, calendars: [Share.FamilyCalendar], members: [Member]) {
        guard let start = e.allDay ? Self.day(e.start) : e.startDate else { return nil }
        let end = (e.allDay ? e.end.flatMap { Self.day($0) }.map { $0.addingTimeInterval(-1) } : e.endDate) ?? start
        id = e.occurrenceId
        title = e.title
        startDate = start
        endDate = max(end, start)
        isAllDay = e.allDay
        calendar = KinwallCalendar(calendars.first { $0.id == e.calendarId } ?? Share.FamilyCalendar(id: e.calendarId ?? "", name: "Kinwall"))
        attendees = members.filter { e.memberIds.contains($0.id) && $0.isPerson }.map(KinwallAttendee.init)
        organizers = []
        alarms = (e.reminders ?? []).map { .before(.seconds($0 * 60)) }
        location = e.location.flatMap { $0.isEmpty ? nil : .text($0) }
        virtualLocation = nil
        note = e.description.flatMap { $0.isEmpty ? nil : AttributedString($0) }
        recurrence = nil
        status = .confirmed
        travelTime = e.travelMinutes.flatMap { $0 > 0 ? .seconds($0 * 60) : nil }
    }

    /// An all-day event's date on this phone's calendar, so "Friday" stays Friday wherever the phone is.
    private static func day(_ ymd: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(ymd.prefix(10)))
    }
}

/// What it takes to turn Kinwall's events into entities: the family's calendars, people and timezone.
@available(iOS 27.0, *)
struct EventContext {
    let kinwall: KinwallClient
    let calendars: [Share.FamilyCalendar]
    let members: [Member]
    let timeZone: TimeZone

    static func load(using client: KinwallClient? = nil) async throws -> EventContext? {
        if DemoFamily.isOn { return nil }
        let kinwall: KinwallClient
        if let client { kinwall = client } else { kinwall = try await eventsClient() }
        async let calendars = kinwall.calendars()
        async let members = kinwall.members()
        let tz = (try? await kinwall.settings().timezone).flatMap(TimeZone.init(identifier:)) ?? .current
        return EventContext(kinwall: kinwall, calendars: (try? await calendars) ?? [], members: (try? await members) ?? [], timeZone: tz)
    }

    func entity(_ e: EventInstance) -> KinwallEvent? { KinwallEvent(e, calendars: calendars, members: members) }

    /// The occurrence an entity id names: a repeating event's own occurrence, not the series' first.
    func occurrence(_ id: String) async -> EventInstance? {
        let (eventId, start) = EventInstance.occurrence(id)
        guard let start, let window = EventInstance.window(around: start) else { return try? await kinwall.event(eventId) }
        return (try? await kinwall.events(from: window.from, to: window.to)).flatMap { EventInstance.find(id, in: $0) }
    }

    /// The events from today through `days` ahead, soonest first.
    func upcoming(days: Int) async throws -> [KinwallEvent] {
        let from = Calendar.current.startOfDay(for: .now)
        let events = try await kinwall.events(from: from, to: from.addingTimeInterval(Double(days) * 86400))
        return events.compactMap(entity).sorted { $0.startDate < $1.startDate }
    }
}

@available(iOS 27.0, *)
struct KinwallEventQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [KinwallEvent] {
        guard let context = try await EventContext.load() else { return [] }
        var found: [KinwallEvent] = []
        for id in identifiers {
            if let e = await context.occurrence(id), let entity = context.entity(e) { found.append(entity) }
        }
        return found
    }
    func entities(matching string: String) async throws -> [KinwallEvent] {
        try await EventContext.load()?.upcoming(days: 60).filter { $0.title.localizedCaseInsensitiveContains(string) } ?? []
    }
    func suggestedEntities() async throws -> [KinwallEvent] { try await EventContext.load()?.upcoming(days: 7) ?? [] }
}

/// "Add soccer Tuesday at 4 to Kinwall": the family's default calendar unless another is named; as
/// long as the family's usual event length (Settings) unless Siri hears an end.
@available(iOS 27.0, *)
@AppIntent(schema: .calendar.createEvent)
struct CreateKinwallEventIntent {
    /// Writes to the family's Kinwall: only on an unlocked device (docs/WIDGETS-AND-WATCH.md, Locked iPhone).
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    var title: String
    var startDate: Date
    var endDate: Date?
    var isAllDay: Bool
    var calendar: KinwallCalendar
    var attendees: [KinwallAttendee]
    var location: KinwallEventLocation?
    var note: AttributedString?
    var recurrence: Calendar.RecurrenceRule?

    func perform() async throws -> some ReturnsValue<KinwallEvent> & ProvidesDialog {
        // Siri says it's added once this returns, so the demo throws and a real add waits for the event.
        guard let context = try await EventContext.load() else {
            throw KinwallIntentError.said("Kinwall is showing the demo, so nothing was saved. Sign in to your family in Kinwall first.")
        }
        let minutes = (try? await context.kinwall.settings())?.eventMinutes ?? 60
        var place: String?
        if case .text(let p) = location { place = p }
        var event = NewEvent(title: title, start: startDate, end: endDate, allDay: isAllDay, timeZone: context.timeZone, usualMinutes: minutes,
                             location: place, notes: note.map { String($0.characters) }, memberIds: attendees.map(\.id))
        if event.title.isEmpty { throw KinwallIntentError.said("What's the event called?") }
        event.calendarId = calendar.id.isEmpty ? nil : calendar.id
        event.rrule = recurrence.flatMap(NewEvent.rrule)
        let saved = try await explained { try await context.kinwall.createEvent(event) }
        WidgetCenter.shared.reloadAllTimelines()
        guard let entity = context.entity(saved) else { throw APIError.notSaved }
        try? await CSSearchableIndex.default().indexAppEntities([entity])
        let when = isAllDay ? entity.startDate.formatted(.dateTime.weekday(.wide).month(.wide).day()) : entity.startDate.formatted(.dateTime.weekday(.wide).month(.wide).day().hour().minute())
        var line = "Added \(entity.title) to \(entity.calendar.title) on \(when)."
        if recurrence != nil, event.rrule == nil { line += " Kinwall can't repeat it that often, so it's added once." }
        return .result(value: entity, dialog: IntentDialog(stringLiteral: line))
    }
}

// MARK: - Spotlight semantic index

/// The family's next four weeks of events and its lists, as App Intents entities in Spotlight's
/// semantic index, so Siri and Spotlight find them by meaning ("Maya's dentist", "the grocery list").
/// Refreshed when the app opens or comes back (at most every 10 minutes), and replaced each time
/// so deleted events go; a failed read keeps the last index except a refused key (401), which clears it.
/// Signed out or the demo: nothing is indexed. Sign-out clears it with the
/// rest of Kinwall's Spotlight items (modules/kinwall-native Spotlight.swift). Medicines and the
/// check-in are never indexed.
@available(iOS 27.0, *)
enum SemanticIndex {
    @MainActor private static var last: (owner: Connection, date: Date)?

    @MainActor static func refresh() {
        Task {
            let current = {
                if DemoFamily.isOn { return nil as Connection? }
                do { return try await eventsClient().connection }
                catch KinwallIntentError.signedOut { return nil }
            }
            let owner: Connection?
            do { owner = try await current() } catch { return }
            let index = CSSearchableIndex.default()
            let clear = {
                try? await index.deleteAppEntities(ofType: KinwallEvent.self)
                try? await index.deleteAppEntities(ofType: KinwallReminderList.self)
            }
            guard let owner else {
                _ = await SearchIndexRefresh.shared.perform(owner: nil, current: current, parts: [], clear: clear)
                last = nil
                return
            }
            if let last, last.owner == owner, Date.now.timeIntervalSince(last.date) < 600 { return }
            let client = KinwallClient(owner)
            let complete = await SearchIndexRefresh.shared.perform(owner: owner, current: current, parts: [{
                // Keep APIError status until the shared guard handles refusals.
                guard let context = try await EventContext.load(using: client) else { return {} }
                let events = try await context.upcoming(days: 28)
                return {
                    try? await index.deleteAppEntities(ofType: KinwallEvent.self)
                    if !events.isEmpty { try? await index.indexAppEntities(events) }
                }
            }, {
                let settings = try await client.settings()
                let lists = settings.on.lists ? try await client.lists().filter { !$0.archived } : []
                return {
                    try? await index.deleteAppEntities(ofType: KinwallReminderList.self)
                    try? await index.indexAppEntities(lists.map(KinwallReminderList.init))
                }
            }], clear: clear)
            if complete { last = (owner, .now) }
        }
    }
}

@available(iOS 27.0, *)
extension KinwallReminderList: IndexedEntity {}
#endif
