import DeviceActivity
final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) { expire(activity) }
    override func intervalDidEnd(for activity: DeviceActivityName) { expire(activity) }
    // The demo's own expiry (RoutineDemo.swift) never runs a paired family's check, or the reverse.
    private func expire(_ activity: DeviceActivityName) { activity == RoutineDemo.monitor ? RoutineDemo.expire() : RoutineEnforcement.expire() }
}
