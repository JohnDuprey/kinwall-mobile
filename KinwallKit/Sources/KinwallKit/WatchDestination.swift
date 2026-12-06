import Foundation

/// Widget and Live Activity taps open the relevant Watch page; unknown links leave the current page alone.
public enum WatchDestination: Hashable, Sendable {
    case today, chores, timers, checkIn, medicines, lists, points, messages, family

    public init?(url: URL) {
        guard url.scheme == "family.kinwall.app", url.path == "/open",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let route = parts.queryItems?.first(where: { $0.name == "to" })?.value else { return nil }
        switch route {
        case "home", "event": self = .today // an event's Live Activity
        case _ where route.hasPrefix("lists/"): self = .lists // a shopping trip's Live Activity (lists/<id>/shop)
        case "chores": self = .chores
        case "checkin": self = .checkIn
        case "medications": self = .medicines
        case "lists": self = .lists
        case "timers": self = .timers
        case "points": self = .points
        case "notifications": self = .messages
        case "family": self = .family
        default: return nil
        }
    }

    public static let medicinesURL = URL(string: "family.kinwall.app:/open?to=medications")!
    public static let todayURL = URL(string: "family.kinwall.app:/open?to=home")!
    public static let choresURL = URL(string: "family.kinwall.app:/open?to=chores")!
    public static let listsURL = URL(string: "family.kinwall.app:/open?to=lists")!
    public static let pointsURL = URL(string: "family.kinwall.app:/open?to=points")!
}
