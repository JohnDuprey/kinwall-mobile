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
    public var shownUntil: Date { at.addingTimeInterval(failed ? 5 * 60 : 8) }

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
