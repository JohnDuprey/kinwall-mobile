import SwiftUI
import WidgetKit
import KinwallKit
import AppIntents
import MapKit
import RelevanceKit

// Watch complications (docs/WIDGETS-AND-WATCH.md): Next event with the leave-by countdown,
// Chores left as a gauge, Take now (how many medicines are due), Energy, Groceries and Points this week. They read the Board with the Watch's key, which the Watch app keeps in
// the shared Keychain group (SharedKeychain.widgetStore). Next event and Take now set a relevance, so the
// Smart Stack brings them up before a leave-by time and while a dose is due.

@main
struct KinwallComplications: WidgetBundle {
    var body: some Widget {
        NextEventComplication()
        ChoresLeftComplication()
        MedsDueComplication()
        BatteryComplication()
        GroceriesComplication()
        PointsComplication()
        if #available(watchOS 26, *) { GroceriesAtTheStore() }
    }
}

struct BoardEntry: TimelineEntry {
    let date: Date
    let board: Board?
    /// The family turned chores off (the board then has none).
    var choresOff = false
    var next: BoardEvent? {
        guard let board else { return nil }
        let (now, next) = board.nowAndNext(at: date)
        return next ?? now
    }
    var choresLeft: (remaining: Int, total: Int) {
        (board?.chores.reduce(0) { $0 + $1.remaining } ?? 0, board?.chores.reduce(0) { $0 + $1.total } ?? 0)
    }
    /// The Smart Stack: rises over the hour before the next leave-by time (or start).
    var relevance: TimelineEntryRelevance? {
        guard let e = board?.nowAndNext(at: date).next, let at = e.leaveDate ?? e.startDate else { return nil }
        return TimelineEntryRelevance(score: Float(max(0, 60 - at.timeIntervalSince(date) / 60)))
    }
}

struct BoardProvider: TimelineProvider {
    func placeholder(in context: Context) -> BoardEntry { BoardEntry(date: .now, board: nil) }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        nonisolated(unsafe) let completion = completion // WidgetKit's callbacks may be called from any thread
        Task { completion(await load().first ?? BoardEntry(date: .now, board: nil)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        Task { completion(Timeline(entries: await load(), policy: .after(.now.addingTimeInterval(30 * 60)))) }
    }

    /// One fetch, then an entry whenever an event today starts or ends, so "next" rolls over on time.
    private func load() async -> [BoardEntry] {
        guard let connection = try? SharedKeychain.widgetStore.load() else { return [BoardEntry(date: .now, board: nil)] }
        let client = KinwallClient(connection)
        async let on = client.features()
        guard let fetched = try? await client.board(days: 1) else { return [BoardEntry(date: .now, board: nil)] }
        let features = await on
        let board = fetched.respecting(features)
        let now = Date.now
        let changes = board.events.filter { !$0.allDay }.flatMap { [$0.startDate, $0.endDate, $0.leaveDate, ($0.leaveDate ?? $0.startDate)?.addingTimeInterval(-30 * 60)] }.compactMap { $0 }
            .filter { $0 > now && $0 < now.addingTimeInterval(30 * 60) }
        return ([now] + Set(changes).sorted()).map { BoardEntry(date: $0, board: board, choresOff: !features.chores) }
    }
}

// MARK: - Next event

struct NextEventComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextEvent", provider: BoardProvider()) { entry in
            NextEventView(entry: entry).widgetURL(WatchDestination.todayURL).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next event")
        .description("What's next, and when to leave.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct NextEventView: View {
    let entry: BoardEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let e = entry.next
        switch family {
        case .accessoryInline:
            Text(e.map { "\($0.title) · \(time($0))" } ?? "Nothing more today")
        case .accessoryCorner:
            Image(systemName: "calendar")
                .widgetLabel { Text(e.map { "\($0.title) \(time($0))" } ?? "Free") }
        default:
            VStack(alignment: .leading, spacing: 1) {
                if let e {
                    Text(e.title).font(.headline).widgetAccentable().lineLimit(1)
                    Text(time(e)).font(.caption)
                    if let leave = e.leaveDate, leave > entry.date {
                        Text("🚗 leave in \(leave, style: .timer)").font(.caption).monospacedDigit()
                    }
                } else {
                    Text("Nothing more today").font(.headline)
                    Text("Enjoy the evening.").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func time(_ e: BoardEvent) -> String {
        guard let start = e.startDate else { return "All day" }
        return start.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Chores left

struct ChoresLeftComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ChoresLeft", provider: BoardProvider()) { entry in
            let c = entry.choresLeft
            Gauge(value: Double(c.total - c.remaining), in: 0...Double(max(c.total, 1))) {
                Image(systemName: "checkmark")
            } currentValueLabel: {
                Text(entry.choresOff ? "Off" : c.total == 0 ? "–" : "\(c.remaining)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetURL(WatchDestination.choresURL)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Chores left")
        .description("A ring that fills as the family's chores get done.")
        .supportedFamilies([.accessoryCircular])
    }
}

// MARK: - Meds due

/// How many doses are due now, never which medicines: a watch face is on show.
struct MedsEntry: TimelineEntry {
    let date: Date; let doses: [DueDose]?
    var count: Int? { doses?.count }
    /// The family has medicines off (reminders off, or the Health tracker off).
    var off = false
    /// The Smart Stack: up top while a dose is due.
    var relevance: TimelineEntryRelevance? { TimelineEntryRelevance(score: (count ?? 0) > 0 ? 100 : 0) }
}

struct MedsProvider: TimelineProvider {
    func placeholder(in context: Context) -> MedsEntry { MedsEntry(date: .now, doses: DemoFamily.dueDoses().doses) }
    func getSnapshot(in context: Context, completion: @escaping (MedsEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        nonisolated(unsafe) let completion = completion
        Task { completion(await load()) }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MedsEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        Task { completion(Timeline(entries: [await load()], policy: .after(.now.addingTimeInterval(15 * 60)))) }
    }
    private func load() async -> MedsEntry {
        guard let connection = try? SharedKeychain.widgetStore.load() else { return MedsEntry(date: .now, doses: nil) }
        let client = KinwallClient(connection)
        // Unread (offline) stays nil, "Open to refresh", never "Nothing due" (KinwallClient.dueNow).
        do {
            let due = try await client.dueNow()
            return MedsEntry(date: .now, doses: due?.doses.map(\.withoutMedicineNames) ?? [], off: due == nil)
        } catch { return MedsEntry(date: .now, doses: nil) }
    }
}

struct MedsDueComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MedsDue", provider: MedsProvider()) { entry in
            MedsDueView(entry: entry).widgetURL(WatchDestination.medicinesURL).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Take now")
        .description("Medicines due; tap to open Take now. Names stay off the watch face.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

struct MedsDueView: View {
    let entry: MedsEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let n = entry.count ?? 0
        switch family {
        case .accessoryRectangular:
            // Three lines like Next event: what it is, how many, and when the first one was due.
            VStack(alignment: .leading, spacing: 1) {
                Text("💊 Take now").font(.caption.weight(.semibold)).widgetAccentable()
                Text(entry.off ? "Medicine is off" : entry.count == nil ? "Open to refresh" : n == 0 ? "Nothing due" : n == 1 ? "1 due" : "\(n) due")
                    .font(.headline).lineLimit(1)
                if n > 0, let at = entry.doses?.first?.dueDate {
                    Text("since \(at.formatted(date: .omitted, time: .shortened))").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline: Text(entry.off ? "💊 Off" : entry.count == nil ? "💊 Open Take now" : n == 0 ? "💊 Nothing due" : "💊 \(n) due")
        case .accessoryCorner: Image(systemName: "pills.fill").widgetLabel { Text(entry.off ? "Off" : entry.count == nil ? "Open Take now" : n == 0 ? "None due" : "\(n) due") }
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "pills.fill").font(.caption)
                    Text(entry.off ? "Off" : entry.count == nil ? "–" : "\(n)").font(entry.off ? .caption.weight(.bold) : .title3.weight(.bold)).widgetAccentable()
                }
            }
        }
    }
}

// MARK: - Energy battery

/// The owner's energy battery as a gauge only: no reasons, no name (a watch face is on show).
/// Only on a person's own Watch; the server refuses anyone else.
struct BatteryLevelEntry: TimelineEntry {
    let date: Date; let level: Int?
    /// The family turned check-ins off (the battery comes from them).
    var off = false
}

struct BatteryLevelProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryLevelEntry { BatteryLevelEntry(date: .now, level: 62) }
    func getSnapshot(in context: Context, completion: @escaping (BatteryLevelEntry) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryLevelEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        Task {
            var level: Int?
            var off = false
            if let connection = try? SharedKeychain.widgetStore.load() {
                let client = KinwallClient(connection)
                off = await !client.features().checkIns
                if !off, let person = try? await client.me().person { level = (try? await client.battery(person))?.summary?.level }
            }
            completion(Timeline(entries: [BatteryLevelEntry(date: .now, level: level, off: off)], policy: .after(.now.addingTimeInterval(3 * 3600))))
        }
    }
}

struct BatteryComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Battery", provider: BatteryLevelProvider()) { entry in
            Gauge(value: Double(entry.level ?? 0), in: 0...100) { Image(systemName: "bolt.fill") } currentValueLabel: { Text(entry.level.map { "\($0)" } ?? (entry.off ? "Off" : "–")) }
                .gaugeStyle(.accessoryCircularCapacity)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Energy")
        .description("Your energy battery as a gauge. Only on your own Watch.")
        .supportedFamilies([.accessoryCircular])
    }
}

// MARK: - Groceries

/// The Groceries list's open count.
struct GroceriesEntry: TimelineEntry, Sendable {
    let date: Date
    let open: Int?
    var off = false
}

struct GroceriesProvider: TimelineProvider {
    func placeholder(in context: Context) -> GroceriesEntry { GroceriesEntry(date: .now, open: 6) }
    func getSnapshot(in context: Context, completion: @escaping (GroceriesEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        nonisolated(unsafe) let completion = completion
        Task { completion(await Self.load()) }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<GroceriesEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        Task { completion(Timeline(entries: [await Self.load()], policy: .after(.now.addingTimeInterval(30 * 60)))) }
    }
    static func load() async -> GroceriesEntry {
        guard let connection = try? SharedKeychain.widgetStore.load() else { return GroceriesEntry(date: .now, open: nil) }
        let client = KinwallClient(connection)
        if await !client.features().lists { return GroceriesEntry(date: .now, open: nil, off: true) }
        let list = (try? await client.lists()).flatMap(FamilyList.groceries(in:))
        return GroceriesEntry(date: .now, open: list?.openCount)
    }
}

struct GroceriesView: View {
    let entry: GroceriesEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let label = entry.off ? "Off" : entry.open.map(String.init) ?? "–"
        switch family {
        case .accessoryInline: Text(entry.off ? "🛒 Lists off" : entry.open.map { "🛒 \($0) to get" } ?? "🛒 Groceries")
        case .accessoryCorner: Image(systemName: "cart.fill").widgetLabel { Text(entry.off ? "Off" : entry.open.map { "\($0) to get" } ?? "Groceries") }
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "cart.fill").font(.caption)
                    Text(label).font(entry.off ? .caption.weight(.bold) : .title3.weight(.bold)).widgetAccentable()
                }
            }
        }
    }
}

struct GroceriesComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Groceries", provider: GroceriesProvider()) { entry in
            GroceriesView(entry: entry).widgetURL(WatchDestination.listsURL).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Groceries")
        .description("How many things are left on the grocery list.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

/// The same count in the Smart Stack, brought up at a grocery store (watchOS 26 relevant widgets,
/// no location permission needed: watchOS knows the kind of place).
@available(watchOS 26, *)
struct GroceriesAtTheStore: Widget {
    var body: some WidgetConfiguration {
        RelevanceConfiguration(kind: "GroceriesAtTheStore", provider: GroceriesRelevance()) { entry in
            GroceriesView(entry: entry).widgetURL(WatchDestination.listsURL).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Groceries at the store")
        .description("Comes up at the grocery store with what's left on the list.")
    }
}

@available(watchOS 26, *)
extension GroceriesEntry: RelevanceEntry {}

@available(watchOS 26, *)
struct GroceriesIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Groceries"
    init() {}
}

@available(watchOS 26, *)
struct GroceriesRelevance: RelevanceEntriesProvider {
    func relevance() async -> WidgetRelevance<GroceriesIntent> {
        guard let store = RelevantContext.location(category: .foodMarket) else { return WidgetRelevance([]) }
        return WidgetRelevance([WidgetRelevanceAttribute(configuration: GroceriesIntent(), context: store)])
    }
    func entry(configuration: GroceriesIntent, context: RelevanceEntriesProviderContext) async throws -> GroceriesEntry {
        context.isPreview ? placeholder(context: context) : await GroceriesProvider.load()
    }
    func placeholder(context: RelevanceEntriesProviderContext) -> GroceriesEntry { GroceriesEntry(date: .now, open: 6) }
}

// MARK: - Points this week

/// The Watch's person's points this week (a person's own Watch); on a shared Watch, the family's.
struct PointsEntry: TimelineEntry {
    let date: Date
    let points: Int?
    var off = false
}

struct PointsProvider: TimelineProvider {
    func placeholder(in context: Context) -> PointsEntry { PointsEntry(date: .now, points: 42) }
    func getSnapshot(in context: Context, completion: @escaping (PointsEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        nonisolated(unsafe) let completion = completion
        Task { completion(await load()) }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PointsEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        Task { completion(Timeline(entries: [await load()], policy: .after(.now.addingTimeInterval(30 * 60)))) }
    }
    private func load() async -> PointsEntry {
        guard let connection = try? SharedKeychain.widgetStore.load() else { return PointsEntry(date: .now, points: nil) }
        let client = KinwallClient(connection)
        if await !client.features().chores { return PointsEntry(date: .now, points: nil, off: true) }
        async let me = client.me()
        guard let members = try? await client.members() else { return PointsEntry(date: .now, points: nil) }
        if let person = try? await me.person, let m = members.first(where: { $0.id == person }) { return PointsEntry(date: .now, points: m.pointsWeek) }
        return PointsEntry(date: .now, points: members.reduce(0) { $0 + $1.pointsWeek })
    }
}

struct PointsComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PointsWeek", provider: PointsProvider()) { entry in
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "star.fill").font(.caption)
                    Text(entry.off ? "Off" : entry.points.map(String.init) ?? "–").font(entry.off ? .caption.weight(.bold) : .title3.weight(.bold)).widgetAccentable().minimumScaleFactor(0.6)
                }
            }
            .widgetURL(WatchDestination.pointsURL)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Points this week")
        .description("Your points this week. On a shared Watch, the family's.")
        .supportedFamilies([.accessoryCircular])
    }
}
