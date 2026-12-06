import Foundation

/// A timer running in Kinwall on the iPhone (web/src/timers.ts, as the app's native layer keeps it
/// in CookingTimerState), mirrored on the Watch over WatchConnectivity. Times are ms since 1970.
public struct PhoneTimer: Codable, Identifiable, Hashable, Sendable {
    public let id: Double
    public let label: String
    public let seconds: Double
    public let endsAt: Double
    public let done: Bool
    /// Set while paused: ms to go.
    public let left: Double?
    public let title: String?
    public let detail: String?
    /// Where it was started: "chore:<id>" for a chore's timer.
    public let key: String?
    public let nativeRevision: String?

    public init(id: Double, label: String, seconds: Double, endsAt: Double, done: Bool, left: Double? = nil, title: String? = nil, detail: String? = nil, key: String? = nil, nativeRevision: String? = nil) {
        self.id = id; self.label = label; self.seconds = seconds; self.endsAt = endsAt; self.done = done
        self.left = left; self.title = title; self.detail = detail; self.key = key; self.nativeRevision = nativeRevision
    }

    /// "Practice piano · 20 min" → "Practice piano".
    public var name: String { String(label.components(separatedBy: " · ")[0]) }
    public var endDate: Date { Date(timeIntervalSince1970: endsAt / 1000) }
    public var isPaused: Bool { !done && left != nil }
    /// Running and not yet rung at `now` (the phone marks it done only once the page notices).
    public func isRunning(at now: Date = .now) -> Bool { !done && left == nil && endDate > now }
    public var choreId: String? { key.flatMap { $0.hasPrefix("chore:") ? String($0.dropFirst(6)) : nil } }

    /// What the Watch shows the moment Pause or Start is tapped, before the iPhone confirms (the
    /// iPhone's next list replaces it): paused keeps the time left, started counts it down from now.
    public func toggled(start: Bool, at now: Date = .now) -> PhoneTimer {
        let nowMs = (now.timeIntervalSince1970 * 1000).rounded()
        if start, let left { return PhoneTimer(id: id, label: label, seconds: seconds, endsAt: nowMs + left, done: false, left: nil, title: title, detail: detail, key: key, nativeRevision: nativeRevision) }
        if !start, left == nil { return PhoneTimer(id: id, label: label, seconds: seconds, endsAt: endsAt, done: false, left: max(0, endsAt - nowMs), title: title, detail: detail, key: key, nativeRevision: nativeRevision) }
        return self
    }
}

/// A chore's timer started on the Watch. It rings on the Watch (a notification with Mark done).
public struct WatchTimer: Codable, Identifiable, Hashable, Sendable {
    public let choreId: String
    public let title: String
    /// Who it's for: gets the points when it's marked done.
    public let memberId: String?
    public let endsAt: Date
    public var id: String { choreId }
    public init(choreId: String, title: String, memberId: String?, endsAt: Date) {
        self.choreId = choreId; self.title = title; self.memberId = memberId; self.endsAt = endsAt
    }
}

/// The Watch's chore timers, kept in its UserDefaults.
public struct WatchTimers: Codable, Equatable, Sendable {
    public private(set) var timers: [WatchTimer] = []
    public init() {}

    /// Starts a chore's timer, unless one is already running for it here or on the iPhone.
    /// Timers that rang more than an hour ago are dropped, and so is this chore's last one.
    @discardableResult
    public mutating func start(choreId: String, title: String, memberId: String?, minutes: Double, phone: [PhoneTimer], now: Date = .now) -> WatchTimer? {
        timers.removeAll { $0.endsAt < now.addingTimeInterval(-3600) }
        guard minutes > 0, running(choreId, phone: phone, now: now) == nil else { return nil }
        timers.removeAll { $0.choreId == choreId } // one that already rang
        let timer = WatchTimer(choreId: choreId, title: title, memberId: memberId, endsAt: now.addingTimeInterval(minutes * 60))
        timers.append(timer)
        return timer
    }

    public mutating func remove(_ choreId: String) { timers.removeAll { $0.choreId == choreId } }

    /// A chore's timer that hasn't rung yet, here or on the iPhone (a paused one counts): the end
    /// date, or the time left while paused.
    public enum Running: Equatable, Sendable { case until(Date), paused(TimeInterval) }
    public func running(_ choreId: String, phone: [PhoneTimer], now: Date = .now) -> Running? {
        if let t = timers.first(where: { $0.choreId == choreId && $0.endsAt > now }) { return .until(t.endsAt) }
        guard let p = phone.first(where: { $0.choreId == choreId && ($0.isPaused || $0.isRunning(at: now)) }) else { return nil }
        return p.left.map { .paused($0 / 1000) } ?? .until(p.endDate)
    }

    private static let key = "watchTimers"
    public static func load(_ defaults: UserDefaults = .standard) -> WatchTimers {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? WatchTimers()
    }
    public func save(_ defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// 20 → "20 min", 90 → "1 hr 30 min", 0.5 → "30 sec" (web/src/timers.ts durationLabel).
public func durationLabel(minutes: Double) -> String {
    let secs = Int((minutes * 60).rounded())
    if secs < 60 { return "\(secs) sec" }
    if secs < 3600 && secs % 60 != 0 { return "\(secs / 60) min \(secs % 60) sec" }
    let total = Int((Double(secs) / 60).rounded()), h = total / 60, m = total % 60
    return h > 0 ? (m > 0 ? "\(h) hr \(m) min" : "\(h) hr") : "\(m) min"
}
