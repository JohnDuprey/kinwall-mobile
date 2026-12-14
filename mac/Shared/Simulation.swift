import Foundation

/// Local sample data only. No account, IPC, network, or persisted policy participates.
struct SimulationScript {
    enum Scenario: String, CaseIterable, Identifiable {
        case chores, waiting, earned, bonus, warning10, warning5, warning1, ended, bedtime
        var id: String { rawValue }
        var label: String {
            switch self {
            case .chores: return "Chores left"
            case .waiting: return "Waiting for a grown-up"
            case .earned: return "Free time earned"
            case .bonus: return "Bonus time added (+15)"
            case .warning10: return "10-minute warning"
            case .warning5: return "5-minute warning"
            case .warning1: return "1-minute warning"
            case .ended: return "Free time ended"
            case .bedtime: return "Bedtime"
            }
        }
    }
    static let defaultAllowlist = ["com.apple.finder", "family.kinwall.app", "com.apple.Terminal", "com.apple.dt.Xcode"]
    private(set) var scenario: Scenario = .chores
    private var remaining: Double = 0
    var speed = 1
    var allowlist = defaultAllowlist
    var state: SessionState {
        var state = SessionState(allowlist: allowlist)
        switch scenario {
        case .chores:
            state.title = "2 chores left"; state.detail = "Free time isn't earned yet"
            state.remaining = [.init(title: "Put away your laundry", pending: false), .init(title: "Clear the table", pending: false)]
        case .waiting:
            state.title = "1 chore left"; state.detail = "Free time isn't earned yet"
            state.remaining = [.init(title: "Clear the table", pending: true)]
        case .ended:
            state.title = "Free time is over"; state.detail = "Your allowed apps are still available."
        case .bedtime:
            state.title = "Bedtime"; state.detail = "Time to rest. Your allowed apps are still available."
        default:
            state.locked = false; state.seconds = max(0, Int(ceil(remaining)))
            state.title = "\(DecisionSample.countdown(state.seconds)) left"
            state.detail = scenario == .bonus ? "Enjoy your bonus Free time." : "Free time ends at 19:00."
        }
        return state
    }
    mutating func select(_ next: Scenario) {
        switch next {
        case .earned: remaining = 660
        case .bonus: remaining = (state.locked ? 660 : remaining) + 900
        case .warning10: remaining = 601
        case .warning5: remaining = 301
        case .warning1: remaining = 61
        default: remaining = 0
        }
        scenario = next
    }
    /// Elapsed monotonic time, scaled once. Selecting a scenario resets its warning crossings.
    mutating func advance(realSeconds: Double) -> [Int] {
        guard !state.locked, realSeconds.isFinite, realSeconds > 0 else { return [] }
        let previous = state.seconds
        remaining = max(0, remaining - realSeconds * Double([1, 10, 60].contains(speed) ? speed : 1))
        let seconds = Int(ceil(remaining))
        // Keep all warnings when a delayed timer crosses several thresholds, including expiry.
        let warnings = WarningThresholds.crossed(previous: previous, current: max(1, seconds))
        if seconds == 0 { scenario = .ended }
        return warnings
    }
}

/// The administrator's lock screen preview. Reads a child's live state; never changes it.
enum ShieldPreview {
    static let scenarios: [SimulationScript.Scenario] = [.chores, .waiting, .ended, .bedtime]
    /// What the child's shield shows now, or nil when no shield is up or no decision is known yet.
    static func scenario(_ live: SessionState?) -> SimulationScript.Scenario? {
        guard let live, live.managed, live.locked, live.title != SessionState().title else { return nil }
        if live.title == "Bedtime" { return .bedtime }
        if live.remaining.isEmpty { return .ended }
        return live.remaining.allSatisfy(\.pending) ? .waiting : .chores
    }
    /// The live state when it matches the chosen scenario, otherwise sample chores.
    static func state(_ scenario: SimulationScript.Scenario, live: SessionState?, allowlist: [String]) -> SessionState {
        if let live, self.scenario(live) == scenario { return live }
        var script = SimulationScript(); script.allowlist = allowlist; script.select(scenario)
        return script.state
    }
}
