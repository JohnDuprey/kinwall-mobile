import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity

// Try the demo on a real iPhone or iPad. The demo uses individual authorization so one device
// plays both the grown-up and the child. It has its own store, monitor and "demo." keys, so it never
// reads or changes a paired family's routine state, and leaving the demo resets all of it.
// Compiled into the app's native module and the monitor extension.
enum RoutineDemo {
    static let store = ManagedSettingsStore(named: .init("kinwall.demo"))
    static let monitor = DeviceActivityName("kinwall.demo.expiry")
    private static var defaults: UserDefaults { RoutineEnforcement.defaults }
    private static let keys = ["demo.active", "demo.enabled", "demo.granted", "demo.locked", "demo.appMode", "demo.until", "demo.scheduled", "demo.selection", "demo.allowedSelection"]
    static var active: Bool { defaults.bool(forKey: "demo.active") }
    static var locked: Bool { defaults.bool(forKey: "demo.locked") }
    static var selection: FamilyActivitySelection {
        get { defaults.data(forKey: "demo.selection").flatMap { try? JSONDecoder().decode(FamilyActivitySelection.self, from: $0) } ?? FamilyActivitySelection() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "demo.selection") }
    }
    static var allowedSelection: FamilyActivitySelection {
        get { defaults.data(forKey: "demo.allowedSelection").flatMap { try? JSONDecoder().decode(FamilyActivitySelection.self, from: $0) } ?? FamilyActivitySelection() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "demo.allowedSelection") }
    }
    static var hasChoices: Bool { defaults.data(forKey: "demo.selection") != nil }
    /** Marks the demo as started; `granted` records that the demo itself asked Apple, so leaving can undo it. */
    static func start(granted: Bool) {
        defaults.set(true, forKey: "demo.active")
        if granted { defaults.set(true, forKey: "demo.granted") }
    }
    static func shield() {
        let allowed = allowedSelection.applicationTokens
        if defaults.string(forKey: "demo.appMode") == "all" {
            store.shield.applications = nil
            store.shield.applicationCategories = .all(except: allowed)
        } else {
            let selected = selection, paused = selected.applicationTokens.subtracting(allowed)
            store.shield.applications = paused.isEmpty ? nil : paused
            store.shield.applicationCategories = selected.categoryTokens.isEmpty ? nil : .specific(selected.categoryTokens, except: allowed)
        }
        defaults.set(true, forKey: "demo.locked")
    }
    static func clear() { store.clearAllSettings(); defaults.set(false, forKey: "demo.locked") }
    /** The monitor's callback at the end of Free time (bonus included) or bedtime. Routine mode off never pauses. */
    static func expire() {
        guard active, defaults.bool(forKey: "demo.enabled") else { return }
        if let until = defaults.object(forKey: "demo.until") as? Date, until > Date() { return }
        shield()
    }
    static func apply(enabled: Bool, locked: Bool, until: Date, appMode: String) throws {
        defaults.set(true, forKey: "demo.active")
        defaults.set(appMode, forKey: "demo.appMode")
        defaults.set(until, forKey: "demo.until")
        defaults.set(enabled, forKey: "demo.enabled")
        let center = DeviceActivityCenter()
        if !enabled { center.stopMonitoring([monitor]); defaults.removeObject(forKey: "demo.scheduled"); clear(); return }
        if locked || until <= Date() { shield(); return }
        // As for a real family: the expiry is installed before apps unlock, or they stay paused.
        do {
            if defaults.object(forKey: "demo.scheduled") as? Date != until || !center.activities.contains(monitor) {
                var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                let parts: Set<Calendar.Component> = [.timeZone, .year, .month, .day, .hour, .minute, .second]
                try center.startMonitoring(monitor, during: DeviceActivitySchedule(intervalStart: calendar.dateComponents(parts, from: until),
                    intervalEnd: calendar.dateComponents(parts, from: until.addingTimeInterval(16 * 60)), repeats: false))
                defaults.set(until, forKey: "demo.scheduled")
            }
            clear()
        } catch { shield(); throw error }
    }
    /** Leaving the demo: every demo restriction, monitor and key goes. Returns whether the demo asked Apple for approval. */
    static func reset() -> Bool {
        guard keys.contains(where: { defaults.object(forKey: $0) != nil }) else { return false }
        let granted = defaults.bool(forKey: "demo.granted")
        DeviceActivityCenter().stopMonitoring([monitor])
        store.clearAllSettings()
        for key in keys { defaults.removeObject(forKey: key) }
        return granted
    }
}
