import Foundation

/// Handoff from the Watch to the iPhone: the Watch app advertises the page it's on, and Kinwall
/// shows up in the iPhone's app switcher to carry on there. The activity carries one of the app's
/// own links, which the iPhone app opens like a widget's (native/ios AppHooks.open, src/links.ts).
public enum Handoff {
    /// Also in the iPhone app's NSUserActivityTypes (app.json).
    public static let activityType = "family.kinwall.app.open"
    public static let linkKey = "link"

    /// The web app's page for a Watch page. Pages it has no page for open Home; Points opens Chores.
    public static func link(_ page: WatchDestination, person: String? = nil) -> String {
        let to: String
        switch page {
        case .chores, .points: to = "chores"
        case .lists: to = "lists"
        case .checkIn: to = person.map { "checkin&member=\($0)" } ?? "home"
        case .today, .timers, .medicines, .messages, .family: to = "home"
        }
        return "family.kinwall.app:/open?to=\(to)"
    }

    /// The link to open from a continued activity: only Handoff's own type, and only the app's own links.
    public static func link(type: String, userInfo: [AnyHashable: Any]?) -> String? {
        guard type == activityType, let link = userInfo?[linkKey] as? String, link.hasPrefix("family.kinwall.app:/open?") else { return nil }
        return link
    }
}
