import SwiftUI
import WidgetKit
import AppIntents
import KinwallKit

// The App Intents behind the interactive widgets (docs/WIDGETS-AND-WATCH.md): their settings
// (whose chores, which list), the people and lists to pick from, and the tick-off actions.
// Only in the widget extension. Compiled into the app as well, the app's copy of ChoresScope
// shadowed this one and the widget read "One person" back as the whole family.

func widgetClient(store: ConnectionStore = SharedKeychain.widgetStore, session: URLSession = WidgetTapNote.session) throws -> KinwallClient {
    guard let connection = try store.load() else { LastRead().clear(); throw WidgetError.signedOut } // signed out: no rows kept
    return KinwallClient(connection, session: session)
}
/// The widgets' key couldn't be read just now (before the first unlock after a restart): they
/// show "Can't reach Kinwall" without private rows, not "Open Kinwall to sign in".
var widgetKeyUnreadable: Bool { SharedKeychain.widgetStore.isUnreadable }
enum WidgetError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    var localizedStringResource: LocalizedStringResource { "Open Kinwall to sign in first." }
}

// MARK: - Entities for configuration

/// A person on a Chores widget. Its settings use only strings and switches: a custom AppEntity
/// or AppEnum saved in a widget's settings came back empty (the whole family) when read.
struct MemberEntity {
    let id: String
    let name: String
    let avatar: String?
    /// Stands in for "Anyone chores" in the widget's header and credit logic.
    static let anyone = MemberEntity(id: "__anyone", name: "Anyone", avatar: "🌟")
    var isAnyone: Bool { id == Self.anyone.id }
}
/// The people to pick from on a Chores widget, saved by id, after "Everyone" (saved as is, so
/// the default reads well before the list loads).
struct MemberOptions: DynamicOptionsProvider {
    static let everyone = "Everyone"
    func results() async throws -> ItemCollection<String> {
        let members = Demo.isOn ? Demo.members : ((try? await widgetClient().members()) ?? [])
        return ItemCollection {
            ItemSection(items: [IntentItem(Self.everyone, title: "Everyone")])
            ItemSection(items: members.filter(\.isPerson).map { IntentItem($0.id, title: "\($0.avatar.map { "\($0) " } ?? "")\($0.name)") })
        }
    }
    func defaultResult() async -> String? { Self.everyone }
}

/// The lists to pick from on a List widget, saved by id (a plain string, like the Chores widget's person).
struct ListOptions: DynamicOptionsProvider {
    func results() async throws -> ItemCollection<String> {
        let lists = Demo.isOn ? [Demo.groceries.list] : try await widgetClient().lists().filter { !$0.archived }
        return ItemCollection { ItemSection(items: lists.map { IntentItem($0.id, title: "\($0.emoji.map { "\($0) " } ?? "")\($0.name)") }) }
    }
}

struct ChoresConfig: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Whose chores"
    static let description = IntentDescription("Show everyone's chores, one person's, or only Anyone chores. Anyone chores ticked on a person's widget count for them.")
    @Parameter(title: "Person", optionsProvider: MemberOptions()) var member: String?
    @Parameter(title: "Include Anyone chores", default: true) var includeAnyone: Bool
    @Parameter(title: "Only Anyone chores", default: false) var onlyAnyone: Bool

    // Only Anyone chores makes the person and the Anyone toggle moot, so they hide.
    static var parameterSummary: some ParameterSummary {
        When(\.$onlyAnyone, .equalTo, true) {
            Summary("Chores") { \.$onlyAnyone }
        } otherwise: {
            Summary("Chores for \(\.$member)") { \.$includeAnyone; \.$onlyAnyone }
        }
    }
}

struct ListConfig: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Which list"
    static let description = IntentDescription("Tick items off a list, like Groceries.")
    @Parameter(title: "List", optionsProvider: ListOptions()) var list: String?
}

// MARK: - Actions

struct ToggleChoreIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick off a chore"
    /// Writes to the family's Kinwall: only on an unlocked device (docs/WIDGETS-AND-WATCH.md, Locked iPhone).
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = false
    @Parameter(title: "Chore") var choreId: String
    @Parameter(title: "Date") var date: String
    @Parameter(title: "Done") var done: Bool
    @Parameter(title: "Credit") var creditTo: String?
    @Parameter(title: "Title") var title: String?
    init() {}
    init(choreId: String, date: String, done: Bool, creditTo: String?, title: String) {
        self.choreId = choreId; self.date = date; self.done = done; self.creditTo = creditTo; self.title = title
    }
    func perform() async throws -> some IntentResult {
        let name = title ?? "That chore"
        await noting("Chores", name, on: "Chores:\(choreId)", value: "\(done)", done: done ? "Ticked off \(name)." : "\(name) isn't ticked anymore.") {
            let client = try widgetClient()
            if done { try await client.complete(chore: choreId, on: date, by: creditTo, operationId: WidgetTapNote.operation("Chores:\(choreId):true", for: date)) } else { try await client.uncomplete(chore: choreId, on: date) }
        }
        return .result()
    }
}

struct ToggleItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick off a list item"
    /// Writes to the family's Kinwall: only on an unlocked device (docs/WIDGETS-AND-WATCH.md, Locked iPhone).
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = false
    @Parameter(title: "List") var listId: String
    @Parameter(title: "Item") var itemId: String
    @Parameter(title: "Done") var done: Bool
    @Parameter(title: "Title") var title: String?
    init() {}
    init(listId: String, itemId: String, done: Bool, title: String) { self.listId = listId; self.itemId = itemId; self.done = done; self.title = title }
    func perform() async throws -> some IntentResult {
        let name = title ?? "That item"
        await noting("List", name, on: "List:\(itemId)", value: "\(done)", done: "Ticked off \(name).") { try await widgetClient().setDone(done, item: itemId, in: listId) }
        return .result()
    }
}

// MARK: - Tap feedback

/// A widget tap's save (docs/WIDGETS-AND-WATCH.md, Tap feedback). The tap's Toggle shows the tick
/// at once and iOS dims what's waiting (invalidatableContent) while this runs; then the widget
/// redraws from Kinwall with a short "done" line, or, when the save failed, with the tick taken
/// back (Kinwall's own state) and the reason under it. Never throws: the reason is the answer.
/// `subject` names what it writes to and `value` what it writes: the same tap again while that one
/// is on hold (a double tap) isn't sent, and says "Still saving…" while the first is still out; a
/// different tap on the same subject (Taken, then Snooze) takes the subject over (a, b, a sends
/// all three) and waits for the one before (TapLine). With no answer in time it may have saved:
/// the note says so, and a retry reuses the operation id.
func noting(_ kind: String, _ what: String, on subject: String, value: String, done: String, _ save: () async throws -> Void) async {
    let tap = "\(subject):\(value)", attempt = UUID().uuidString
    guard WidgetTapNote.claim(tap, subject: subject, attempt: attempt) else {
        if WidgetTapNote.isSaving(tap) { WidgetTapNote.save(WidgetTapNote(kind: kind, line: WidgetTapNote.stillSaving(what), failed: false)) }
        return
    }
    await TapLine.shared.enter(subject)
    _ = WidgetTapNote.refresh(tap, attempt: attempt) // its turn: the wait doesn't count against its claim
    do {
        try await save()
        WidgetTapNote.hold(tap, attempt: attempt)
        WidgetTapNote.save(WidgetTapNote(kind: kind, line: done, failed: false))
    } catch {
        WidgetTapNote.release(tap, attempt: attempt, keepOperation: (error as? APIError) == .timedOut) // may have saved: a retry is the same operation
        WidgetTapNote.save(WidgetTapNote(kind: kind, line: WidgetTapNote.failure(error, doing: what), failed: true))
    }
    await TapLine.shared.leave(subject)
}

/// The widget's entry now, with its tap note while there is one, then again without it once the
/// note's time is up, so a "done" line goes away by itself.
func withNote<Entry: NotedEntry>(_ kind: String, _ entry: Entry) -> [Entry] {
    guard let note = WidgetTapNote.current(kind) else { return [entry] }
    var now = entry, later = entry
    now.note = note
    later.date = note.shownUntil
    return [now, later]
}

/// An entry of a widget with tap actions.
protocol NotedEntry: TimelineEntry {
    var date: Date { get set }
    var note: WidgetTapNote? { get set }
}

/// The line under a widget after a tap: a check and what was done, or a warning and why it didn't
/// save. Words and an icon, so color isn't the only signal.
struct TapNoteLine: View {
    let note: WidgetTapNote
    var problemLines = 2
    var body: some View {
        Label(note.line, systemImage: note.failed ? "exclamationmark.triangle.fill" : note.line.hasSuffix("…") ? "hourglass" /* Still saving… */ : "checkmark.circle.fill")
            .font(.caption2.weight(.semibold)).lineLimit(note.failed ? problemLines : 2).minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            .foregroundStyle(note.failed ? Color.red : Color.green)
            .transition(.push(from: .bottom))
    }
}

/// A Toggle whose look comes from its state: iOS flips `isOn` the moment it's tapped, before the
/// intent runs, so the row shows the tick at once.
struct TickToggleStyle<Label: View>: ToggleStyle {
    @ViewBuilder let label: (Bool) -> Label
    func makeBody(configuration: Configuration) -> some View { label(configuration.isOn) }
}


/// `fresh` when Kinwall answered (and kept), else this sign-in's last answer for `key` (LastRead):
/// offline, a tap that didn't save still shows the rows, back as they were, under its line.
func lastRead<T: Codable>(_ key: String, _ fresh: T?, from store: ConnectionStore = SharedKeychain.widgetStore) -> T? {
    LastRead().value(key, from: store, fresh)
}
