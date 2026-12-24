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

    /// A widget tap ("List:<item>:true") whose save started or finished a moment ago. A second tap
    /// writing the same thing (the system's double tap, or a quick second tap on a row kept in
    /// place) doesn't send it again; a tap on another row does. Free again once the done line goes.
    public static func claim(_ tap: String, at now: Date = .now, in defaults: UserDefaults = .standard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        var all = holds(defaults).filter { now.timeIntervalSince($0.value) < doneFor }
        if all[tap] != nil { return false }
        all[tap] = now
        defaults.set(try? JSONEncoder().encode(all), forKey: holdKey)
        return true
    }
    /// Holds a saved tap from now (a slow save's row stays in place for the whole done line).
    public static func hold(_ tap: String, at now: Date = .now, in defaults: UserDefaults = .standard) {
        lock.lock(); defer { lock.unlock() }
        var all = holds(defaults)
        all[tap] = now
        defaults.set(try? JSONEncoder().encode(all), forKey: holdKey)
    }
    /// A tap that didn't save: it can be tried again at once.
    public static func release(_ tap: String, in defaults: UserDefaults = .standard) {
        lock.lock(); defer { lock.unlock() }
        var all = holds(defaults)
        all[tap] = nil
        defaults.set(try? JSONEncoder().encode(all), forKey: holdKey)
    }
    /// The taps on hold now: their rows stay where they were, ticked, so the rows below don't
    /// move up under a second tap.
    public static func held(at now: Date = .now, in defaults: UserDefaults = .standard) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(holds(defaults).filter { $0.value <= now && now.timeIntervalSince($0.value) < doneFor }.keys)
    }

    private static let doneFor: TimeInterval = 8
    private static let holdKey = "kinwall.widgetTapHolds"
    private static let lock = NSLock()
    private static func holds(_ defaults: UserDefaults) -> [String: Date] {
        defaults.data(forKey: holdKey).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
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
