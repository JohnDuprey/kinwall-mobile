import SwiftUI
import WidgetKit
import KinwallKit

// The widgets (docs/WIDGETS-AND-WATCH.md): Now & Next, Today, a Chores-left ring, Chores and List
// (InteractiveWidgets.swift), Take now and the StandBy clock (MoreWidgets.swift), the Live Activities,
// and the Controls (Controls.swift).
// They read the Board with the widgets' own everyday-access key (SharedKeychain.widgetStore).

@main
struct KinwallWidgets: WidgetBundle {
    var body: some Widget {
        NowNextWidget()
        TodayWidget()
        ChoresLeftWidget()
        ChoresWidget()
        ListWidget()
        TakeNowWidget()
        StandByClockWidget()
        KinwallLiveActivity()
        KinwallHealthWidgets().body
        if #available(iOS 18.0, *) { KinwallControls().body }
    }
}

// MARK: - Data

struct BoardEntry: TimelineEntry {
    let date: Date
    let board: Board?
    let problem: Problem?
    /// The demo family's sample data (Demo), marked with DemoBadge.
    var demo = false
    /// The family turned chores off (the board then has none).
    var choresOff = false
    enum Problem { case signedOut, offline, choresOff, listsOff, checkInsOff, medicineOff }

    var nowNext: (now: BoardEvent?, next: BoardEvent?) { board?.nowAndNext(at: date) ?? (nil, nil) }
    var todayEvents: [BoardEvent] {
        guard let board else { return [] }
        return board.events.filter { $0.date == board.today && ($0.allDay || ($0.endDate ?? .distantFuture) > date) }
    }
    var choresLeft: (remaining: Int, total: Int) {
        (board?.chores.reduce(0) { $0 + $1.remaining } ?? 0, board?.chores.reduce(0) { $0 + $1.total } ?? 0)
    }
    /// Smart Stack: rises over the hour before the next leave-by time (or start), highest once it's time to go.
    var relevance: TimelineEntryRelevance? {
        guard let next = nowNext.next, let at = next.leaveDate ?? next.startDate else { return nil }
        return TimelineEntryRelevance(score: Float(max(0, 60 - at.timeIntervalSince(date) / 60)))
    }
}

struct BoardProvider: TimelineProvider {
    func placeholder(in context: Context) -> BoardEntry { BoardEntry(date: .now, board: Sample.board, problem: nil) }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        let fallback = placeholder(in: context)
        nonisolated(unsafe) let completion = completion // WidgetKit's callbacks may be called from any thread
        Task { completion(await load().first ?? fallback) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion // WidgetKit's callbacks may be called from any thread
        Task {
            let entries = await load()
            // Fetch again in 30 minutes; the entries in between roll Now & Next over on their own.
            completion(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    /// One fetch, then an entry at every moment today's picture changes (an event starting or
    /// ending), so Now & Next stays right between fetches without touching the network.
    private func load() async -> [BoardEntry] {
        var board: Board
        var demo = false
        var features = Features()
        if let connection = try? SharedKeychain.widgetStore.load() {
            let client = KinwallClient(connection)
            async let on = client.features()
            guard let fetched = try? await client.board(days: 7) else { return [BoardEntry(date: .now, board: nil, problem: .offline)] }
            features = await on
            board = fetched.respecting(features) // no chores or due items the family turned off
            // The Kinwall Focus filter's "Only my reminders": this person's events and family ones.
            if let focus = FocusSettings.current() { board = Board(today: board.today, events: board.events.filter { focus.shows($0.memberIds) }, items: board.items, chores: board.chores) }
        } else if Demo.isOn {
            board = Sample.board; demo = true
        } else {
            return [BoardEntry(date: .now, board: nil, problem: widgetKeyUnreadable ? .offline : .signedOut)]
        }
        let now = Date.now
        let changes = board.events.filter { !$0.allDay && $0.date == board.today }
            .flatMap { [$0.startDate, $0.endDate, $0.leaveDate, ($0.leaveDate ?? $0.startDate)?.addingTimeInterval(-30 * 60)] }.compactMap { $0 } // and when relevance rises
            .filter { $0 > now && $0 < now.addingTimeInterval(30 * 60) }
        return ([now] + Set(changes).sorted()).map { BoardEntry(date: $0, board: board, problem: nil, demo: demo, choresOff: !features.chores) }
    }
}

// MARK: - Look

enum Palette {
    static let accent = Color(red: 0xA5 / 255, green: 0x61 / 255, blue: 0x3F / 255) // Peach's accent, deepened for text
    static func member(_ hex: String?) -> Color {
        guard let hex, hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return .secondary }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

extension BoardEvent {
    var timeText: String {
        guard let start = startDate else { return "All day" }
        return start.formatted(date: .omitted, time: .shortened)
    }
}

/// Signed out, offline, or a widget for something the family turned off in Kinwall's settings.
struct ProblemView: View {
    let problem: BoardEntry.Problem
    var body: some View {
        let (icon, text) = switch problem {
        case .signedOut: ("person.crop.circle.badge.questionmark", "Open Kinwall to sign in")
        case .offline: ("wifi.slash", "Can't reach Kinwall right now")
        case .choresOff: ("moon.zzz", "Chores are turned off in Kinwall")
        case .listsOff: ("moon.zzz", "Lists are turned off in Kinwall")
        case .checkInsOff: ("moon.zzz", "Check-ins are turned off in Kinwall")
        case .medicineOff: ("moon.zzz", "Medicine is turned off in Kinwall")
        }
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Nothing to show under a widget's header ("No chores today."): centered in the space that's left.
struct EmptyNote: View {
    let icon: String
    let text: String
    var detail: String? = nil
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
            Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Now & Next

struct NowNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowNext", provider: BoardProvider()) { entry in
            NowNextView(entry: entry).modifier(DemoBadge(on: entry.demo)).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Now & Next")
        .description("What's on now, what's next, and when to leave.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct NowNextView: View {
    let entry: BoardEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let (now, next) = entry.nowNext
        switch family {
        case .accessoryInline:
            if entry.problem == .signedOut { Text("Open Kinwall to sign in") } else if let next { Text("\(next.title) · \(next.timeText)") } else { Text("Nothing more today") }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if entry.problem == .signedOut {
                    Text("Kinwall").font(.headline).widgetAccentable()
                    Text("Open Kinwall to sign in").font(.caption)
                } else if let next {
                    Text(next.title).font(.headline).widgetAccentable().lineLimit(1)
                    Text(next.timeText).font(.caption)
                    if let leave = next.leaveDate, leave > entry.date { Text("🚗 leave in \(leave, style: .timer)").font(.caption).monospacedDigit() }
                } else {
                    Text("Nothing more today").font(.headline)
                }
            }
        default:
            if let problem = entry.problem { ProblemView(problem: problem) } else if now == nil && next == nil {
                EmptyNote(icon: "calendar", text: "Nothing more today", detail: "Enjoy the evening.")
            } else if family == .systemMedium {
                // Medium: Now and Next side by side, centered top to bottom.
                HStack(alignment: .top, spacing: 12) {
                    if let now { row(label: "NOW", event: now, strong: true).frame(maxWidth: .infinity, alignment: .leading) }
                    if now != nil && next != nil { Divider() }
                    if let next { row(label: "NEXT", event: next, strong: true).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let now { row(label: "NOW", event: now, strong: true) }
                    if let next { row(label: "NEXT", event: next, strong: now == nil) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(label: String, event: BoardEvent, strong: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2.weight(.heavy)).foregroundStyle(Palette.accent)
            Text(event.title).font(strong ? .headline : .subheadline.weight(.semibold)).lineLimit(2)
            if label == "NOW", let end = event.endDate {
                Text("ends in \(end, style: .timer)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else if let leave = event.leaveDate, leave > entry.date {
                Text("🚗 leave in \(leave, style: .timer)").font(.caption.weight(.semibold)).monospacedDigit()
            } else {
                Text(event.timeText).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Today

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: BoardProvider()) { entry in
            TodayView(entry: entry).modifier(DemoBadge(on: entry.demo)).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Today's plans and how many chores are left.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TodayView: View {
    let entry: BoardEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let problem = entry.problem { ProblemView(problem: problem) } else {
            let large = family == .systemLarge
            let chores = entry.board?.chores ?? []
            VStack(alignment: .leading, spacing: 6) {
                Text("TODAY").font(.caption.weight(.heavy)).foregroundStyle(Palette.accent)
                if large {
                    // Large: the day's events from the top, each person's chores along the bottom.
                    events(7)
                    if !chores.isEmpty {
                        Divider().padding(.vertical, 2)
                        ForEach(chores.prefix(4), id: \.memberId) { choreRow($0) }
                    }
                } else {
                    // Medium: events on the left, each person's chores on the right.
                    HStack(alignment: .top, spacing: 12) {
                        events(3)
                        if !chores.isEmpty {
                            Divider()
                            VStack(alignment: .leading, spacing: 6) { ForEach(chores.prefix(4), id: \.memberId) { choreRow($0) } }
                                .frame(width: 112)
                        }
                    }
                }
            }
            .padding(.bottom, large && entry.demo ? 14 : 0) // clear of the Demo badge
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private func events(_ limit: Int) -> some View {
        let events = entry.todayEvents.prefix(limit)
        if events.isEmpty {
            EmptyNote(icon: "calendar", text: Board.nothingLeftLine(earlier: entry.board?.earlierToday(at: entry.date) ?? 0))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(events) { e in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(Palette.member(e.color)).frame(width: 4, height: 28)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(e.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(e.timeText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func choreRow(_ c: Board.ChoreProgress) -> some View {
        HStack(spacing: 6) {
            Text(c.avatar ?? "🌟").font(.caption)
            Text(c.name ?? "Anyone").font(.caption.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Text(c.remaining == 0 ? "done ✓" : "\(c.remaining) left").font(.caption).foregroundStyle(.secondary).fixedSize()
        }
    }
}

// MARK: - Chores left (Lock Screen)

struct ChoresLeftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ChoresLeft", provider: BoardProvider()) { entry in
            ChoresLeftView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Chores left")
        .description("A ring that fills as the family's chores get done.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct ChoresLeftView: View {
    let entry: BoardEntry
    var body: some View {
        let c = entry.choresLeft
        Gauge(value: Double(c.total - c.remaining), in: 0...Double(max(c.total, 1))) {
            Image(systemName: "checkmark")
        } currentValueLabel: {
            Text(entry.choresOff ? "Off" : c.total == 0 ? "–" : "\(c.remaining)")
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }
}

// MARK: - Sample data (widget gallery, and the demo family)

/// The demo family's sample data lives in KinwallKit (DemoFamily), shared with Siri and the Controls.
typealias Demo = DemoFamily

/// "Our Family · Demo" in the corner of Home Screen widgets showing the demo family.
struct DemoBadge: ViewModifier {
    let on: Bool
    @Environment(\.widgetFamily) private var family
    @ViewBuilder func body(content: Content) -> some View {
        if on, [.systemSmall, .systemMedium, .systemLarge].contains(family) {
            content.overlay(alignment: .bottomTrailing) {
                Text(family == .systemSmall ? "Demo" : "Our Family · Demo").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
        } else { content }
    }
}

enum Sample {
    static var board: Board { DemoFamily.board() }
}
