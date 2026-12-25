import Foundation

/// What a widget's last tap came to, for its next redraw (docs/WIDGETS-AND-WATCH.md, Tap feedback):
/// a short "done" line ("Ticked off Milk."), or what went wrong after the tick was taken back. The
/// widget extension keeps it in its own defaults: the tap's intent and the widget's timeline both
/// run there, so no App Group is needed.
public struct WidgetTapNote: Codable, Equatable, Sendable {
    public let kind: String
    public let line: String
    public let failed: Bool
    public let at: Date

    public init(kind: String, line: String, failed: Bool, at: Date = .now) {
        self.kind = kind; self.line = line; self.failed = failed; self.at = at
    }

    /// A done line only needs a glance; a problem stays long enough to be seen on the next look.
    public var shownUntil: Date { at.addingTimeInterval(failed ? 5 * 60 : Self.doneFor) }

    /// The words for a tap that didn't save: the server's own reason, else (no answer) a plain retry.
    public static func failure(_ error: Error, doing what: String) -> String {
        if let e = error as? APIError, e.status != 0 { return "\(what) didn't save. Kinwall said: \(e.message)" }
        if let e = error as? APIError, e == .timedOut { return "\(what) may have saved. Check here before trying again." }
        return "\(what) didn't save. Can't reach Kinwall right now, so try again."
    }

    /// Without rows after a failed reload, "here" cannot show whether the save landed.
    public func checkingInKinwall() -> Self {
        guard failed, line.hasSuffix(" may have saved. Check here before trying again.") else { return self }
        return Self(kind: kind, line: line.replacingOccurrences(of: "Check here before trying again.", with: "Check Kinwall before trying again."), failed: failed, at: at)
    }

    /// A Live Activity button's lines, the moment it's tapped and once it has saved (as Android's
    /// Live Updates say them).
    public static func ticking(_ what: String) -> String { "Ticking off \(what)…" }
    public static func got(_ what: String) -> String { "✓ Got \(what)" }
    public static let saving = "Saving…"
    public static let taken = "💊 Marked as taken"

    // MARK: Taps on hold

    /// A widget tap ("List:<item>:true") that is saving, or saved a moment ago. A second tap
    /// writing the same thing (the system's double tap, or a quick second tap on a row kept in
    /// place) doesn't send it again; a tap on another row does. It stays claimed until its save
    /// returns (hold or release), however slow, and is free again once the done line goes. A save
    /// whose process died never returns: its claim lapses after `savingFor`.
    ///
    /// `tap` is `subject:value` (`subject` defaults to all before the last colon). A tap claims its
    /// subject: the subject's other values are dropped, so only a repeat of the latest value is a
    /// double tap, and a, b, a on one thing sends all three. Each save supplies its own `attempt`,
    /// so the first a's answer cannot release or hold the later a's claim.
    public static func claim(_ tap: String, subject: String? = nil, attempt: String = "", at now: Date = .now, in defaults: UserDefaults = .standard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if live(defaults, now)[tap] != nil { return false }
        let others = { (key: String) in key != tap && key.hasPrefix((subject ?? Self.subject(of: tap)) + ":") }
        var saving = dates(savingKey, defaults).filter { !others($0.key) }
        saving[tap] = now
        set(saving, savingKey, defaults)
        var attempts = attemptIDs(defaults).filter { !others($0.key) }
        attempts[tap] = attempt; set(attempts, attemptsKey, defaults)
        set(dates(holdKey, defaults).filter { !others($0.key) }, holdKey, defaults)
        set(operations(defaults).filter { !others($0.key) }, operationsKey, defaults)
        return true
    }
    /// A tap's turn came after waiting for the saves before it (TapLine): its claim starts again,
    /// so it can't lapse while it waited. False when a later tap on the same thing took over.
    public static func refresh(_ tap: String, attempt: String = "", at now: Date = .now, in defaults: UserDefaults = .standard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        // A queued opposite tap may have been claimed before the earlier save made its id.
        // Drop those ids again at the start of the save, so undo then tick is a new operation.
        set(operations(defaults).filter { $0.key == tap || !$0.key.hasPrefix(Self.subject(of: tap) + ":") }, operationsKey, defaults)
        var saving = dates(savingKey, defaults)
        guard saving[tap] != nil, attemptIDs(defaults)[tap] == attempt else { return false }
        saving[tap] = now
        set(saving, savingKey, defaults)
        return true
    }
    /// Its save returned: hold it from now (the row stays in place for the whole done line),
    /// unless a later tap on the same thing took over meanwhile.
    public static func hold(_ tap: String, attempt: String = "", at now: Date = .now, in defaults: UserDefaults = .standard) {
        lock.lock(); defer { lock.unlock() }
        var saving = dates(savingKey, defaults), done = dates(holdKey, defaults), ops = operations(defaults)
        ops[tap] = nil; set(ops, operationsKey, defaults)
        guard saving[tap] != nil, attemptIDs(defaults)[tap] == attempt else { return }
        saving[tap] = nil; done[tap] = now
        set(saving, savingKey, defaults); set(done, holdKey, defaults)
    }
    /// A tap that didn't save: it can be tried again at once. `keepOperation` when it may have
    /// saved (no answer), so trying again is the same operation.
    public static func release(_ tap: String, attempt: String = "", keepOperation: Bool = false, at now: Date = .now, in defaults: UserDefaults = .standard) {
        lock.lock(); defer { lock.unlock() }
        var saving = dates(savingKey, defaults), done = dates(holdKey, defaults), ops = operations(defaults)
        if attemptIDs(defaults)[tap] == attempt { saving[tap] = nil; done[tap] = nil }
        if keepOperation { ops[tap]?.at = now } else { ops[tap] = nil }
        set(saving, savingKey, defaults); set(done, holdKey, defaults); set(ops, operationsKey, defaults)
    }
    /// The id the tap's save is sent with (a chore's `operationId`): the same until it saves or
    /// Kinwall turns it down, so a retry after no answer can't count twice. Only for a retry of
    /// the same `day`'s tick while the "may have saved" line shows: after that, a tick on an
    /// ongoing chore is a new one, not the old one again.
    public static func operation(_ tap: String, for day: String = "", at now: Date = .now, in defaults: UserDefaults = .standard) -> String {
        lock.lock(); defer { lock.unlock() }
        var ops = operations(defaults)
        if let kept = ops[tap], kept.day == day, now.timeIntervalSince(kept.at) < keptFor { return kept.id }
        let id = UUID().uuidString
        ops[tap] = Operation(id: id, day: day, at: now)
        set(ops, operationsKey, defaults)
        return id
    }
    static func subject(of tap: String) -> String { tap.lastIndex(of: ":").map { String(tap[..<$0]) } ?? tap }
    /// The taps saving or on hold now: their rows stay where they were, ticked, so the rows below
    /// don't move up under a second tap.
    public static func held(at now: Date = .now, in defaults: UserDefaults = .standard) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(live(defaults, now).filter { $0.value <= now }.keys)
    }

    /// A tap on a row whose save is still out: said, not silently dropped.
    public static func isSaving(_ tap: String, at now: Date = .now, in defaults: UserDefaults = .standard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return dates(savingKey, defaults)[tap].map { now.timeIntervalSince($0) < savingFor } ?? false
    }
    public static func stillSaving(_ what: String) -> String { "Still saving \(what)…" }

    /// The widgets' requests: a widget's intent has only seconds to run, so a silent server is
    /// given up on well inside that, and the tap then says it may have saved.
    public static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 20
        return URLSession(configuration: c)
    }()

    private static let doneFor: TimeInterval = 8
    /// Longer than any save takes (`session` gives up after 20 s), so a live save is never sent
    /// twice, and short, so the row of a save whose process died is tappable again soon.
    static let savingFor: TimeInterval = 30
    private static let holdKey = "kinwall.widgetTapHolds"
    private static let savingKey = "kinwall.widgetTapSaving"
    private static let attemptsKey = "kinwall.widgetTapAttempts"
    private static func attemptIDs(_ defaults: UserDefaults) -> [String: String] {
        defaults.data(forKey: attemptsKey).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    private static let operationsKey = "kinwall.widgetTapOperations"
    private struct Operation: Codable { let id: String; let day: String; var at: Date }
    private static let keptFor: TimeInterval = 5 * 60 // as long as the failure line shows
    private static func operations(_ defaults: UserDefaults) -> [String: Operation] {
        defaults.data(forKey: operationsKey).flatMap { try? JSONDecoder().decode([String: Operation].self, from: $0) } ?? [:]
    }
    private static let lock = NSLock()
    private static func dates(_ key: String, _ defaults: UserDefaults) -> [String: Date] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }
    private static func set<V: Encodable>(_ all: [String: V], _ key: String, _ defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
    }
    /// Saving (within savingFor) or saved (within doneFor).
    private static func live(_ defaults: UserDefaults, _ now: Date) -> [String: Date] {
        dates(holdKey, defaults).filter { now.timeIntervalSince($0.value) < doneFor }
            .merging(dates(savingKey, defaults).filter { now.timeIntervalSince($0.value) < savingFor }) { a, _ in a }
    }

    private static let key = "kinwall.widgetTapNotes"

    /// Keeps this note, replacing the widget's last one.
    public static func save(_ note: WidgetTapNote, in defaults: UserDefaults = .standard) {
        var all = load(defaults).filter { $0.kind != note.kind && $0.shownUntil > note.at }
        all.append(note)
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
    }

    /// The widget's note while it's still showing.
    public static func current(_ kind: String, at now: Date = .now, in defaults: UserDefaults = .standard) -> WidgetTapNote? {
        load(defaults).first { $0.kind == kind && $0.at <= now && now < $0.shownUntil }
    }

    private static func load(_ defaults: UserDefaults) -> [WidgetTapNote] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([WidgetTapNote].self, from: $0) } ?? []
    }
}

/// Saves on one thing (a chore, an item, a check-in question, a dose) one after another, in the
/// order tapped: Taken then Snooze, or two answers to one question, never land the wrong way
/// round. Saves on different things don't wait for each other.
/// ponytail: in-process only (one widget extension process runs a widget's taps); a cross-process
/// lock if taps ever save from more than one process at once.
public actor TapLine {
    public static let shared = TapLine()
    private var busy: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    public init() {}

    /// Waits for the saves already in line for `subject`.
    public func enter(_ subject: String) async {
        if busy.insert(subject).inserted { return }
        await withCheckedContinuation { waiting[subject, default: []].append($0) }
    }
    /// The save on `subject` returned: the next in line goes.
    public func leave(_ subject: String) {
        if var line = waiting[subject], !line.isEmpty {
            line.removeFirst().resume()
            waiting[subject] = line.isEmpty ? nil : line
        } else {
            busy.remove(subject)
        }
    }
}
