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
        return "\(what) didn't save. Can't reach Kinwall right now, so try again."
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
    public static func claim(_ tap: String, at now: Date = .now, in defaults: UserDefaults = .standard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if live(defaults, now)[tap] != nil { return false }
        var saving = dates(savingKey, defaults)
        saving[tap] = now
        set(saving, savingKey, defaults)
        return true
    }
    /// Its save returned: hold it from now (the row stays in place for the whole done line).
    public static func hold(_ tap: String, at now: Date = .now, in defaults: UserDefaults = .standard) {
        lock.lock(); defer { lock.unlock() }
        var saving = dates(savingKey, defaults), done = dates(holdKey, defaults)
        saving[tap] = nil; done[tap] = now
        set(saving, savingKey, defaults); set(done, holdKey, defaults)
    }
    /// A tap that didn't save: it can be tried again at once.
    public static func release(_ tap: String, in defaults: UserDefaults = .standard) {
        lock.lock(); defer { lock.unlock() }
        var saving = dates(savingKey, defaults), done = dates(holdKey, defaults)
        saving[tap] = nil; done[tap] = nil
        set(saving, savingKey, defaults); set(done, holdKey, defaults)
    }
    /// The taps saving or on hold now: their rows stay where they were, ticked, so the rows below
    /// don't move up under a second tap.
    public static func held(at now: Date = .now, in defaults: UserDefaults = .standard) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(live(defaults, now).filter { $0.value <= now }.keys)
    }

    private static let doneFor: TimeInterval = 8
    /// Longer than any save takes (URLSession gives up on a silent request after 60 s).
    static let savingFor: TimeInterval = 120
    private static let holdKey = "kinwall.widgetTapHolds"
    private static let savingKey = "kinwall.widgetTapSaving"
    private static let lock = NSLock()
    private static func dates(_ key: String, _ defaults: UserDefaults) -> [String: Date] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }
    private static func set(_ all: [String: Date], _ key: String, _ defaults: UserDefaults) {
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
