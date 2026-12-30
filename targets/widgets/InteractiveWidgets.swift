import SwiftUI
import WidgetKit
import AppIntents
import KinwallKit

// Interactive widgets (docs/WIDGETS-AND-WATCH.md): tick chores and list items off from the Home
// Screen. Their settings and actions live in WidgetIntents.swift.

// MARK: - Chores widget

struct ChoresEntry: NotedEntry {
    var date: Date
    let day: String
    let chores: [ChoreDay]
    let member: MemberEntity?
    let signedOut: Bool
    var demo = false
    /// The family turned chores off.
    var off = false
    var offline = false
    var failure: String? = nil
    /// What the last tap came to (WidgetTapNote).
    var note: WidgetTapNote?
    /// Chores ticked a moment ago: they stay in their rows while the done line shows (ListEntry.held).
    var held: Set<String> = []
    /// Smart Stack: a little while any are left (chores have no time of day to rise toward).
    var relevance: TimelineEntryRelevance? { TimelineEntryRelevance(score: off ? 0 : Float(chores.filter(\.isLeft).count)) }
}

struct ChoresProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ChoresEntry { ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: false) }
    func snapshot(for configuration: ChoresConfig, in context: Context) async -> ChoresEntry { await entry(configuration) }
    func timeline(for configuration: ChoresConfig, in context: Context) async -> Timeline<ChoresEntry> {
        Timeline(entries: heldInPlace(withNote("Chores", await entry(configuration))), policy: .after(.now.addingTimeInterval(30 * 60)))
    }
    func entry(_ config: ChoresConfig, store: ConnectionStore = SharedKeychain.widgetStore, session: URLSession = WidgetTapNote.session) async -> ChoresEntry {
        let client: KinwallClient?
        do { client = try widgetClient(store: store, session: session) }
        catch is KeychainError { return ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: false, offline: true) }
        catch { client = nil }
        let demo = client == nil && Demo.isOn // the demo family's sample chores (KinwallWidgets.swift)
        guard client != nil || demo else { return ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: true) }
        let settings = try? await client?.settings()
        if settings?.on.chores == false { return ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: false, off: true) }
        let tz = settings?.timezone
        let day = HouseholdDate.key(timezone: tz)
        let all: [ChoreDay]
        do {
            all = demo ? Demo.chores : lastRead("Chores.\(day)", try await client?.chores(on: day), from: store) ?? []
        } catch {
            if widgetReadIsOffline(error), let kept: [ChoreDay] = lastRead("Chores.\(day)", nil, from: store) { all = kept }
            else { return ChoresEntry(date: .now, day: day, chores: [], member: nil, signedOut: APIError.needsSignIn(error), offline: widgetReadIsOffline(error), failure: "Kinwall couldn't load chores. Try again later.") }
        }
        let mine: [ChoreDay]
        let member: MemberEntity?
        var person: Member?
        if !config.onlyAnyone, let id = config.member, id != MemberOptions.everyone { person = (demo ? Demo.members : try? await client?.members())?.first { $0.id == id && $0.isPerson } }
        if config.onlyAnyone {
            member = .anyone; mine = all.filter(\.isAnyone)
        } else if let m = person {
            member = MemberEntity(id: m.id, name: m.name, avatar: m.avatar)
            mine = all.filter { $0.memberId == m.id || (config.includeAnyone && $0.isAnyone) }
        } else {
            member = nil; mine = config.includeAnyone ? all : all.filter { !$0.isAnyone } // everyone
        }
        let held = WidgetTapNote.held() // ticked a moment ago: still sorted with the open ones (ChoresEntry.held)
        // Left first, then optional ones (no school today) not ticked, then ticked.
        let rank = { (c: ChoreDay) in c.isTicked && !held.contains("Chores:\(c.id):true") ? 2 : c.optional == true && !c.isTicked ? 1 : 0 }
        return ChoresEntry(date: .now, day: day, chores: mine.sorted { rank($0) < rank($1) }, member: member, signedOut: false, demo: demo)
    }
}

struct ChoresWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Chores", intent: ChoresConfig.self, provider: ChoresProvider()) { entry in
            ChoresView(entry: entry).modifier(DemoBadge(on: entry.demo)).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Chores")
        .description("Tick off today's chores. Set to a person, Anyone chores count for them; otherwise Kinwall asks who did it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ChoresView: View {
    let entry: ChoresEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.signedOut { ProblemView(problem: .signedOut) }
        else if let note = entry.note, note.failed, entry.failure != nil {
            TapNoteLine(note: note.checkingInKinwall(), problemLines: 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else if entry.offline { ProblemView(problem: .offline) } else if let failure = entry.failure { EmptyNote(icon: "exclamationmark.circle", text: failure) } else if entry.off { ProblemView(problem: .choresOff) } else {
            let limit = family == .systemLarge ? 8 : family == .systemMedium ? 6 : 3
            let left = entry.chores.filter(\.isLeft).count
            VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : family == .systemSmall ? 5 : 6) {
                HStack {
                    Text(entry.member.map { "\($0.avatar ?? "") \($0.name)".uppercased() } ?? "CHORES").font(.caption.weight(.heavy)).foregroundStyle(Palette.accent).lineLimit(1)
                    Spacer()
                    if !entry.chores.isEmpty {
                        Text(left == 0 ? "All done 🎉" : "\(left) left").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .invalidatableContent() // dimmed while a tap is saving
                    }
                }
                if entry.chores.isEmpty {
                    EmptyNote(icon: "checkmark.seal", text: "No chores today")
                } else {
                    TwoColumns(items: Array(entry.chores.prefix(limit - (entry.note == nil ? 0 : entry.note?.failed == true ? 2 : 1))), split: family == .systemMedium) { row($0) }
                    Spacer(minLength: 0)
                }
                if let note = entry.note { TapNoteLine(note: note, problemLines: 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Small, and medium in two columns: the chore's emoji is the checkbox, so the title gets the
    /// width (and two lines).
    private var compact: Bool { family == .systemSmall || (family == .systemMedium && entry.chores.count > 3) }

    /// "Optional" after the title on a day with no school, as the web shows it (a word, not a color).
    private func optionalTag(_ chore: ChoreDay) -> Text { chore.optional == true ? Text(" · Optional").foregroundStyle(.secondary) : Text("") }

    /// A chore's row, ticked or not: drawn from the Toggle's state, so a tap shows the tick at once.
    @ViewBuilder private func label(_ chore: ChoreDay, ticked: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            if compact {
                ZStack {
                    Circle().strokeBorder(ticked ? Color.green : Color.secondary.opacity(0.5), lineWidth: 1.5)
                        .background(Circle().fill(ticked ? Color.green : Color.clear))
                    if ticked { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white).transition(.scale.combined(with: .opacity)) }
                    else { Text(chore.emoji ?? "⭐").font(.footnote) }
                }
                .frame(width: 26, height: 26)
                (Text(chore.title) + optionalTag(chore)).font(.footnote.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                    .strikethrough(ticked).foregroundStyle(ticked ? .secondary : .primary)
            } else {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(ticked ? .green : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                (Text("\(chore.emoji ?? "⭐") \(chore.title)") + optionalTag(chore)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .strikethrough(ticked).foregroundStyle(ticked ? .secondary : .primary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }

    @ViewBuilder private func row(_ chore: ChoreDay) -> some View {
        let label = label(chore, ticked: chore.isTicked)
        // A person's widget credits them for Anyone chores. Without a person, an Anyone chore opens the
        // app to ask "Who did it?", and an unfinished checklist has to be finished there first.
        let person = entry.member?.isAnyone == false ? entry.member?.id : nil
        let needsApp = !chore.isTicked && ((chore.checklist.map { !$0.isFinished } ?? false) || (chore.isAnyone && person == nil))
        if entry.demo {
            Link(destination: URL(string: "family.kinwall.app:/open?to=chores")!) { label } // sample data: ticking happens in the demo itself
        } else if chore.isTicked && entry.held.contains("Chores:\(chore.id):true") {
            // Ticked a moment ago, held in place: a second tap here is the same tick, sent once.
            Button(intent: ToggleChoreIntent(choreId: chore.id, date: entry.day, done: true, creditTo: chore.credit(onWidgetOf: person), title: chore.title)) { label }.buttonStyle(.plain)
        } else if needsApp {
            Link(destination: URL(string: "family.kinwall.app:/open?to=chores&done=\(chore.id)")!) { label }
        } else {
            Toggle(isOn: chore.isTicked, intent: ToggleChoreIntent(choreId: chore.id, date: entry.day, done: !chore.isTicked, creditTo: chore.credit(onWidgetOf: person), title: chore.title)) { Text(chore.title) }
                .toggleStyle(TickToggleStyle { self.label(chore, ticked: $0) })
        }
    }
}

// MARK: - List widget

struct ListEntry: NotedEntry {
    var date: Date
    let list: ListDetail?
    let signedOut: Bool
    var demo = false
    /// The family turned lists off.
    var off = false
    var offline = false
    var failure: String? = nil
    /// What the last tap came to (WidgetTapNote).
    var note: WidgetTapNote?
    /// Items ticked a moment ago: they stay in their rows, ticked, while the done line shows, so
    /// the rows below don't move up under a quick second tap.
    var held: Set<String> = []
}

struct ListProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListEntry { ListEntry(date: .now, list: nil, signedOut: false) }
    func snapshot(for configuration: ListConfig, in context: Context) async -> ListEntry { await entry(configuration) }
    func timeline(for configuration: ListConfig, in context: Context) async -> Timeline<ListEntry> {
        Timeline(entries: heldInPlace(withNote("List", await entry(configuration))), policy: .after(.now.addingTimeInterval(30 * 60)))
    }
    func entry(_ config: ListConfig, store: ConnectionStore = SharedKeychain.widgetStore, session: URLSession = WidgetTapNote.session) async -> ListEntry {
        let client: KinwallClient?
        do { client = try widgetClient(store: store, session: session) }
        catch is KeychainError { return ListEntry(date: .now, list: nil, signedOut: false, offline: true) }
        catch { client = nil }
        if client == nil, Demo.isOn { return ListEntry(date: .now, list: Demo.groceries, signedOut: false, demo: true) }
        if client == nil { return ListEntry(date: .now, list: nil, signedOut: true) }
        if let client, await !client.features().lists { return ListEntry(date: .now, list: nil, signedOut: false, off: true) }
        var id = config.list
        if id == nil { // default: Groceries, kept for offline
            var groceries: String?
            if let client {
                do {
                    groceries = try await FamilyList.groceries(in: client.lists())?.id
                    if groceries == nil { return ListEntry(date: .now, list: nil, signedOut: false) }
                }
                catch {
                    guard widgetReadIsOffline(error), let kept: String = lastRead("List.default", nil as String?, from: store) else {
                        return failedListRead(error)
                    }
                    id = kept
                }
            }
            if id == nil { id = lastRead("List.default", groceries, from: store) }
        }
        guard let id else { return ListEntry(date: .now, list: nil, signedOut: false) }
        do {
            let detail = lastRead("List.\(id)", try await client?.list(id), from: store)
            return ListEntry(date: .now, list: detail, signedOut: false)
        } catch {
            if widgetReadIsOffline(error), let kept: ListDetail = lastRead("List.\(id)", nil, from: store) {
                return ListEntry(date: .now, list: kept, signedOut: false)
            }
            return failedListRead(error)
        }
    }
}

/// Proxy gateway errors mean the home server cannot be reached during a restart, too.
func widgetReadIsOffline(_ error: Error) -> Bool {
    APIError.isUnavailable(error)
}

private func failedListRead(_ error: Error) -> ListEntry {
    ListEntry(date: .now, list: nil, signedOut: APIError.needsSignIn(error), offline: widgetReadIsOffline(error),
              failure: (error as? APIError)?.status == 404
                ? "This list is no longer available. Choose another in Edit Widget."
                : "Kinwall couldn't load lists. Try again later.")
}

/// The rows held in place (WidgetTapNote.held) on the entry with the done line, not on the one after it.
func heldInPlace<Entry: HeldEntry>(_ entries: [Entry]) -> [Entry] {
    var entries = entries
    if !entries.isEmpty { entries[0].held = WidgetTapNote.held() }
    return entries
}
protocol HeldEntry { var held: Set<String> { get set } }
extension ListEntry: HeldEntry {}
extension ChoresEntry: HeldEntry {}

struct ListWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "List", intent: ListConfig.self, provider: ListProvider()) { entry in
            ListWidgetView(entry: entry).modifier(DemoBadge(on: entry.demo)).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("List")
        .description("Tick items off a list, like Groceries.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct ListWidgetView: View {
    let entry: ListEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.signedOut { ProblemView(problem: .signedOut) }
        else if let note = entry.note, note.failed, entry.failure != nil {
            TapNoteLine(note: note.checkingInKinwall(), problemLines: 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else if entry.offline { ProblemView(problem: .offline) } else if let failure = entry.failure { EmptyNote(icon: "exclamationmark.circle", text: failure) } else if entry.off { ProblemView(problem: .listsOff) } else if let list = entry.list {
            let open = list.items.filter { !$0.done || entry.held.contains("List:\($0.id):true") } // the rows
            let left = list.items.filter { !$0.done }.count
            let limit = (family == .systemLarge ? 9 : 6) - (entry.note == nil ? 0 : entry.note?.failed == true ? 2 : 1)
            VStack(alignment: .leading, spacing: family == .systemLarge ? 8 : 6) {
                HStack {
                    Text("\(list.list.emoji ?? "") \(list.list.name)".uppercased()).font(.caption.weight(.heavy)).foregroundStyle(Palette.accent).lineLimit(1)
                    Spacer()
                    Text(left == 0 ? "All done 🎉" : "\(left) left").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .invalidatableContent() // dimmed while a tap is saving
                }
                if open.isEmpty { EmptyNote(icon: "checkmark.circle", text: "Nothing left on \(list.list.name)") }
                TwoColumns(items: Array(open.prefix(limit)), split: family == .systemMedium) { item in
                    // Drawn from the Toggle's state, so a tap ticks it at once; the redraw then drops it.
                    let label = { (ticked: Bool) in
                        HStack(spacing: 8) {
                            Image(systemName: ticked ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(ticked ? .green : .secondary)
                                .contentTransition(.symbolEffect(.replace))
                            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1)
                                .strikethrough(ticked).foregroundStyle(ticked ? .secondary : .primary)
                            if let q = item.quantity, !q.isEmpty { Text(q).font(.caption).foregroundStyle(.secondary).lineLimit(1) } // gives way to the title
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(ticked ? .isSelected : [])
                    }
                    if entry.demo {
                        Link(destination: URL(string: "family.kinwall.app:/open?to=lists")!) { label(false) } // sample data: ticking happens in the demo itself
                    } else if item.done {
                        // Ticked a moment ago, held in place: a second tap here is the same tick, sent once.
                        Button(intent: ToggleItemIntent(listId: list.list.id, itemId: item.id, done: true, title: item.title)) { label(true) }.buttonStyle(.plain)
                    } else {
                        Toggle(isOn: false, intent: ToggleItemIntent(listId: list.list.id, itemId: item.id, done: true, title: item.title)) { Text(item.title) }
                            .toggleStyle(TickToggleStyle(label: label))
                    }
                }
                if open.count > limit { Text("+\(open.count - limit) more").font(.caption).foregroundStyle(.secondary) }
                if !open.isEmpty { Spacer(minLength: 0) }
                if let note = entry.note { TapNoteLine(note: note, problemLines: 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Choose a list: press and hold, then Edit Widget.").font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Rows down one column, or (medium, more than three) down two side by side, so a wide widget
/// uses its width. Balance the columns when a problem line leaves room for only four rows.
struct TwoColumns<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let split: Bool
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        if split && items.count > 3 {
            let middle = (items.count + 1) / 2
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) { ForEach(items.prefix(middle)) { row($0) } }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) { ForEach(items.dropFirst(middle)) { row($0) } }.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ForEach(items) { row($0) }
        }
    }
}
