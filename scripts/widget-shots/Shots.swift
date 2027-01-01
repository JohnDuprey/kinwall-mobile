import SwiftUI
import WidgetKit

// Renders every widget view at real Home Screen and Lock Screen sizes into Documents/shots, then quits.
// The widget sources read \.shotFamily instead of \.widgetFamily (build.sh), so the family can be set here.

private struct ShotFamilyKey: EnvironmentKey { static let defaultValue: WidgetFamily = .systemSmall }
extension EnvironmentValues {
    var shotFamily: WidgetFamily { get { self[ShotFamilyKey.self] } set { self[ShotFamilyKey.self] = newValue } }
}

struct Device { let name: String; let small: CGFloat; let medium: CGSize; let large: CGSize; let margin: CGFloat }
let devices = [
    Device(name: "phone", small: 158, medium: CGSize(width: 338, height: 158), large: CGSize(width: 338, height: 354), margin: 16),
    Device(name: "phoneMax", small: 170, medium: CGSize(width: 364, height: 170), large: CGSize(width: 364, height: 382), margin: 16),
    Device(name: "pad", small: 155, medium: CGSize(width: 342, height: 155), large: CGSize(width: 342, height: 342), margin: 16),
]
let accessory: [WidgetFamily: CGSize] = [.accessoryCircular: CGSize(width: 72, height: 72), .accessoryRectangular: CGSize(width: 160, height: 72), .accessoryInline: CGSize(width: 234, height: 26)]

@MainActor func shot<V: View>(_ name: String, _ family: WidgetFamily, dark: Bool = false, @ViewBuilder _ view: () -> V) {
    let dir = URL.documentsDirectory.appending(path: "shots")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let isAccessory = accessory[family] != nil
    for d in isAccessory ? [devices[0]] : devices {
        let size: CGSize = accessory[family] ?? (family == .systemSmall ? CGSize(width: d.small, height: d.small) : family == .systemMedium ? d.medium : d.large)
        let content = view().environment(\.shotFamily, family).environment(\.widgetRenderingMode, isAccessory ? .vibrant : .fullColor)
        let framed = ZStack {
            if isAccessory { Color.clear } else { Color(.secondarySystemBackground) }
            content.padding(isAccessory ? 0 : d.margin).frame(width: size.width, height: size.height)
                .overlay { Rectangle().strokeBorder(.red.opacity(0.35), lineWidth: 0.5).padding(isAccessory ? 0 : d.margin) } // the content box
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: isAccessory ? 0 : 22, style: .continuous))
        .padding(12)
        .background(isAccessory ? Color(white: 0.15) : Color(white: dark ? 0.1 : 0.85))
        .environment(\.colorScheme, isAccessory || dark ? .dark : .light)
        let r = ImageRenderer(content: framed)
        r.scale = 2
        guard let png = r.uiImage?.pngData() else { continue }
        try? png.write(to: dir.appending(path: "\(name)-\(familyName(family))-\(isAccessory ? "lock" : d.name)\(dark ? "-dark" : "").png"))
    }
}
func familyName(_ f: WidgetFamily) -> String {
    switch f { case .systemSmall: "S"; case .systemMedium: "M"; case .systemLarge: "L"; case .accessoryCircular: "circ"; case .accessoryRectangular: "rect"; case .accessoryInline: "inline"; default: "x" }
}

/// A Live Activity on the Lock Screen (the phone's width less its margins, its own height) or in its
/// small layout (a Watch Smart Stack card / CarPlay).
@MainActor func activity(_ name: String, _ c: ShotContext) {
    let dir = URL.documentsDirectory.appending(path: "shots")
    for (tag, dark) in [("lock", false), ("lock-dark", true)] {
        let v = LockScreenActivity(context: c).frame(width: 361).fixedSize(horizontal: false, vertical: true)
            .background(Color(.systemBackground).opacity(0.85)).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(12).background(Color(white: dark ? 0.05 : 0.7)).environment(\.colorScheme, dark ? .dark : .light)
        let r = ImageRenderer(content: v); r.scale = 2
        if let png = r.uiImage?.pngData() { try? png.write(to: dir.appending(path: "LA\(name)-x-\(tag).png")) }
    }
    // The expanded Dynamic Island: a top row like the system's (icon, countdown), then IslandBottom.
    let island = VStack(spacing: 6) {
        HStack { Text(c.attributes.icon).font(.title3).padding(.leading, 4).dynamicTypeSize(...c.islandTextCap); Spacer(); Trailing(context: c).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 110, alignment: .trailing).foregroundStyle(ActivityTheme.accentOnDark).padding(.trailing, 4).dynamicTypeSize(...c.islandTextCap) }
        IslandBottom(context: c)
    }
    .padding(.horizontal, 18).padding(.vertical, 16).frame(width: 371)
    // A medicine's is also drawn at large text, cut at the 160 points iOS allows: its buttons must be whole.
    let medicine = c.attributes.kind == "medication"
    let sizes: [(String, DynamicTypeSize)] = [("island", .large)] + (medicine ? [("island_xxxl", .xxxLarge), ("island_ax5", .accessibility5)] : [])
    for (tag, size) in sizes {
        let cut = island.fixedSize(horizontal: false, vertical: true)
            .frame(height: medicine ? 160 : nil, alignment: .top)
            .background(.black).clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
            .padding(12).background(Color(white: 0.5)).environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, size)
        let ri = ImageRenderer(content: cut); ri.scale = 2
        if let png = ri.uiImage?.pngData() { try? png.write(to: dir.appending(path: "LA\(name)-x-\(tag).png")) }
    }
    let small = SmallActivity(context: c).frame(width: 170, height: 76).overlay { Rectangle().strokeBorder(.red.opacity(0.4), lineWidth: 0.5) }
        .background(Color(white: 0.12)).padding(12).background(.black).environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: small); r.scale = 2
    if let png = r.uiImage?.pngData() { try? png.write(to: dir.appending(path: "LA\(name)-x-small.png")) }
}

@main struct ShotsApp: App {
    var body: some Scene { WindowGroup { Text("Rendering…").task { await render(); exit(0) } } }

    @MainActor func render() async {
        try? FileManager.default.removeItem(at: URL.documentsDirectory.appending(path: "locked-widget-providers-passed"))
        await checkLockedWidgetProviders()
        let board = Sample.board
        let empty = Board(today: board.today, events: [], items: [], chores: [])
        let full = BoardEntry(date: .now, board: board, problem: nil, demo: true)
        for f: WidgetFamily in [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline] {
            shot("NowNext", f) { NowNextView(entry: full).modifier(DemoBadge(on: true)) }
            shot("NowNext-empty", f) { NowNextView(entry: BoardEntry(date: .now, board: empty, problem: nil)) }
            shot("NowNext-signedOut", f) { NowNextView(entry: BoardEntry(date: .now, board: nil, problem: .signedOut)) }
        }
        for f: WidgetFamily in [.systemMedium, .systemLarge] {
            shot("Today", f) { TodayView(entry: full).modifier(DemoBadge(on: true)) }
            shot("Today-empty", f) { TodayView(entry: BoardEntry(date: .now, board: empty, problem: nil)) }
            shot("Today-offline", f) { TodayView(entry: BoardEntry(date: .now, board: nil, problem: .offline)) }
        }
        shot("ChoresLeft", .accessoryCircular) { ChoresLeftView(entry: full) }
        for f: WidgetFamily in [.systemSmall, .systemMedium, .systemLarge] {
            shot("Chores", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: Demo.chores, member: nil, signedOut: false, demo: true)).modifier(DemoBadge(on: true)) }
            shot("Chores-done", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: [], member: nil, signedOut: false)) }
            shot("Chores-locked", f) { ChoresView(entry: ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: false, offline: true)) }
            shot("Chores-signedOut", f) { ChoresView(entry: ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: true)) }
            // Tap feedback (no demo badge, which real families never see): a chore ticked with its "saved" line, and a failed save rolled back.
            shot("Chores-tapped", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: Demo.chores.enumerated().map { $0.offset == 1 ? $0.element.ticked(true) : $0.element }, member: nil, signedOut: false, note: WidgetTapNote(kind: "Chores", line: "Ticked off \(Demo.chores[1].title).", failed: false))) }
            shot("Chores-failed", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: Demo.chores, member: nil, signedOut: false, note: WidgetTapNote(kind: "Chores", line: WidgetTapNote.failure(URLError(.notConnectedToInternet), doing: Demo.chores[1].title), failed: true))) }
            shot("Chores-timeout", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: Demo.chores, member: nil, signedOut: false, note: WidgetTapNote(kind: "Chores", line: WidgetTapNote.failure(APIError.timedOut, doing: Demo.chores[1].title), failed: true))) }
            shot("Chores-failedReload", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: [], member: nil, signedOut: false, failure: "Kinwall couldn't load chores. Try again later.", note: WidgetTapNote(kind: "Chores", line: "Practice piano didn't save. Kinwall said: The checklist is unfinished.", failed: true))) }
            shot("Chores-timeoutReload", f) { ChoresView(entry: ChoresEntry(date: .now, day: board.today, chores: [], member: nil, signedOut: false, offline: true, failure: "Kinwall could not load chores.", note: WidgetTapNote(kind: "Chores", line: WidgetTapNote.failure(APIError.timedOut, doing: "Practice piano"), failed: true))) }
            shot("Chores-off", f) { ChoresView(entry: ChoresEntry(date: .now, day: "", chores: [], member: nil, signedOut: false, off: true)) }
        }
        for f: WidgetFamily in [.systemMedium, .systemLarge] {
            shot("List", f) { ListWidgetView(entry: ListEntry(date: .now, list: Demo.groceries, signedOut: false, demo: true)).modifier(DemoBadge(on: true)) }
            shot("List-failed", f) { ListWidgetView(entry: ListEntry(date: .now, list: Demo.groceries, signedOut: false, note: WidgetTapNote(kind: "List", line: WidgetTapNote.failure(URLError(.notConnectedToInternet), doing: "Milk"), failed: true))) }
            shot("List-timeout", f) { ListWidgetView(entry: ListEntry(date: .now, list: Demo.groceries, signedOut: false, note: WidgetTapNote(kind: "List", line: WidgetTapNote.failure(APIError.timedOut, doing: "Milk"), failed: true))) }
            shot("List-failedReload", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: false, failure: "Kinwall couldn't load lists. Try again later.", note: WidgetTapNote(kind: "List", line: "Milk didn't save. Kinwall said: This list is read-only.", failed: true))) }
            shot("List-timeoutReload", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: false, offline: true, failure: "Kinwall could not load lists.", note: WidgetTapNote(kind: "List", line: WidgetTapNote.failure(APIError.timedOut, doing: "Milk"), failed: true))) }
            shot("List-signedOut", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: true)) }
            shot("List-locked", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: false, offline: true)) }
            shot("List-none", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: false)) }
            shot("List-deleted", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: false, failure: "This list is no longer available. Choose another in Edit Widget.")) }
            shot("List-off", f) { ListWidgetView(entry: ListEntry(date: .now, list: nil, signedOut: false, off: true)) }
        }
        shot("CheckIn", .systemMedium) { CheckInView(entry: CheckInEntry(date: .now, owner: .demo, check: Demo.tempCheck(), hidden: false)).modifier(DemoBadge(on: true)) }
        shot("CheckIn-shared", .systemMedium) { CheckInView(entry: CheckInEntry(date: .now, owner: .shared, check: nil, hidden: false)) }
        for f: WidgetFamily in [.systemSmall, .systemMedium, .accessoryCircular] {
            shot("Battery", f) { BatteryView(entry: BatteryEntry(date: .now, owner: .demo, battery: Demo.battery(), hidden: false)).modifier(DemoBadge(on: true)) }
            shot("Battery-shared", f) { BatteryView(entry: BatteryEntry(date: .now, owner: .shared, battery: nil, hidden: false)) }
        }
        for f: WidgetFamily in [.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline] {
            shot("TakeNow", f) { TakeNowView(entry: DosesEntry(date: .now, doses: Demo.dueDoses().doses, members: Demo.members, showNames: true, demo: true, hidden: false)).modifier(DemoBadge(on: true)) }
            shot("TakeNow-none", f) { TakeNowView(entry: DosesEntry(date: .now, doses: [], members: Demo.members, showNames: false, hidden: false)) }
            shot("TakeNow-offline", f) { TakeNowView(entry: DosesEntry(date: .now, doses: [], members: [], showNames: false, offline: true, hidden: false)) }
        }
        shot("Clock", .systemSmall) { StandByClockView(entry: ClockEntry(date: .now, next: board.nowAndNext(at: .now).next)) }
        shot("Clock-none", .systemSmall) { StandByClockView(entry: ClockEntry(date: .now, next: nil)) }
        shot("Clock-offline", .systemSmall) { StandByClockView(entry: ClockEntry(date: .now, next: nil, problem: .offline)) }
        shot("Clock-signedOut", .systemSmall) { StandByClockView(entry: ClockEntry(date: .now, next: nil, problem: .signedOut)) }
        shot("Today", .systemLarge, dark: true) { TodayView(entry: full).modifier(DemoBadge(on: true)) }

        typealias A = KinwallActivityAttributes
        let ms = { (d: Date) in d.timeIntervalSince1970 * 1000 }
        let soon = Date.now.addingTimeInterval(272)
        activity("cooking", ShotContext(attributes: A(kind: "cooking", name: "Tuesday Tacos"), state: .init(title: "Rice", detail: "Step 3 · Simmer", date: soon, count: 1, timerId: 1, timerEnd: ms(soon), nativeRevision: "r")))
        activity("cookingPaused", ShotContext(attributes: A(kind: "cooking", name: "Tuesday Tacos"), state: .init(title: "Rice", detail: "Step 3 · Simmer", date: soon, timerId: 1, timerEnd: ms(soon), left: 90_000, nativeRevision: "r")))
        activity("cookingDone", ShotContext(attributes: A(kind: "cooking", name: "Tuesday Tacos"), state: .init(title: "Rice", date: .now.addingTimeInterval(-30), done: true, timerId: 1, timerEnd: ms(.now), nativeRevision: "r")))
        activity("quickTimer", ShotContext(attributes: A(kind: "cooking", name: "Timer"), state: .init(title: "10 min", date: soon, timerId: 2, timerEnd: ms(soon), nativeRevision: "r")))
        let queue = [A.Entry(id: "i1", title: "Milk", aisle: "Dairy"), A.Entry(id: "i2", title: "Dishwasher tablets", aisle: "Aisle 17")]
        activity("shopping", ShotContext(attributes: A(kind: "shopping", name: "Market Basket", listId: "l1"), state: .init(title: "Milk", detail: "Dairy", count: 5, itemId: "i1", queue: queue)))
        // A tap's lines (LiveActivityIntents.swift): saving with no buttons, saved, and didn't save with the buttons back.
        let after = [A.Entry(id: "i2", title: "Dishwasher tablets", aisle: "Aisle 17")]
        activity("shoppingSaving", ShotContext(attributes: A(kind: "shopping", name: "Market Basket", listId: "l1"), state: .init(title: "Dishwasher tablets", detail: "Aisle 17", count: 4, itemId: "i2", queue: after, status: WidgetTapNote.ticking("Dish soap"), busy: true)))
        activity("shoppingGot", ShotContext(attributes: A(kind: "shopping", name: "Market Basket", listId: "l1"), state: .init(title: "Dishwasher tablets", detail: "Aisle 17", count: 4, itemId: "i2", queue: after, status: WidgetTapNote.got("Dish soap"))))
        activity("shoppingFailed", ShotContext(attributes: A(kind: "shopping", name: "Market Basket", listId: "l1"), state: .init(title: "Dish soap", detail: "Cleaning", count: 5, itemId: "i1", queue: [A.Entry(id: "i1", title: "Dish soap", aisle: "Cleaning")] + after, status: WidgetTapNote.failure(APIError.unreachable, doing: "Dish soap"))))
        activity("medicationSaving", ShotContext(attributes: A(kind: "medication", name: "Medicine", endsAt: .now.addingTimeInterval(3600), dose: .init(medicationId: "m1", date: "2026-12-05", time: "08:00")), state: .init(title: "Time for Maya's medicine", detail: "due", date: .now.addingTimeInterval(3600), status: WidgetTapNote.saving, busy: true)))
        activity("medicationMore", ShotContext(attributes: A(kind: "medication", name: "Maximiliana Alexandra's medicine", endsAt: .now.addingTimeInterval(3600), dose: .init(medicationId: "m1", date: "2026-12-05", time: "08:00")), state: .init(title: "Time for Maximiliana Alexandra's medicine · +2 more", detail: "due", date: .now.addingTimeInterval(3600))))
        activity("medicationMoreFailed", ShotContext(attributes: A(kind: "medication", name: "Maximiliana Alexandra's medicine", endsAt: .now.addingTimeInterval(3600), dose: .init(medicationId: "m1", date: "2026-12-05", time: "08:00")), state: .init(title: "Time for Maximiliana Alexandra's medicine · +2 more", detail: "due", date: .now.addingTimeInterval(3600), status: "Taken didn't save. Can't reach Kinwall right now.")))
        activity("medicationTaken", ShotContext(attributes: A(kind: "medication", name: "Medicine", endsAt: .now.addingTimeInterval(3600), dose: .init(medicationId: "m1", date: "2026-12-05", time: "08:00")), state: .init(title: "Time for Maya's medicine", detail: "due", date: .now.addingTimeInterval(3600), status: A.ContentState.taken, busy: true)))
        activity("shoppingDone", ShotContext(attributes: A(kind: "shopping", name: "Market Basket", listId: "l1"), state: .init(title: "", count: 0)))
        activity("leave", ShotContext(attributes: A(kind: "leave", name: "Soccer Practice", endsAt: .now.addingTimeInterval(1800)), state: .init(title: "Soccer Practice at 5:00 PM", detail: "Time to go", date: .now.addingTimeInterval(600))))
        activity("leaveDue", ShotContext(attributes: A(kind: "leave", name: "Soccer Practice", endsAt: .now.addingTimeInterval(1200)), state: .init(title: "Soccer Practice at 5:00 PM", detail: "Time to go", date: .now.addingTimeInterval(-60))))
        activity("prep", ShotContext(attributes: A(kind: "prep", name: "Tuesday Tacos", endsAt: .now.addingTimeInterval(3600)), state: .init(title: "Start Tuesday Tacos", detail: "Time to start", date: .now.addingTimeInterval(900))))
        activity("bus", ShotContext(attributes: A(kind: "bus", name: "Bus 12"), state: .init(title: "Bus 12 to Lincoln Elementary", detail: "At the stop", date: .now.addingTimeInterval(480))))
        let sealedUpdate = ShotContext(attributes: A(kind: "sealed", name: "Kinwall"), state: .init(title: "Soccer Practice", detail: "Time to go", date: .now.addingTimeInterval(-60)), isStale: true)
        precondition(sealedUpdate.subject == "Soccer Practice" && sealedUpdate.headline == "Soccer Practice")
        precondition(sealedUpdate.showsTrailing)
        activity("sealedUpdate", sealedUpdate)
        let sealedFallback = ShotContext(attributes: A(kind: "sealed", name: "Kinwall"), state: .init(title: "Open Kinwall to see this"))
        precondition(!sealedFallback.showsTrailing)
        activity("sealedFallback", sealedFallback)
        activity("medication", ShotContext(attributes: A(kind: "medication", name: "Medicine", endsAt: .now.addingTimeInterval(3600), dose: .init(medicationId: "m1", date: "2026-12-05", time: "08:00")), state: .init(title: "Time for Maya's medicine", detail: "due", date: .now.addingTimeInterval(3600))))
        activity("medicationLong", ShotContext(attributes: A(kind: "medication", name: "Maya's medicine with a very long reminder name", endsAt: soon, dose: .init(medicationId: "m1", date: "2026-12-05", time: "08:00")), state: .init(title: "Time for Maya's medicine", detail: "due", date: soon)))
        activity("shoppingLong", ShotContext(attributes: A(kind: "shopping", name: "Market Basket with a very long store name", listId: "l1"), state: .init(title: "Milk", detail: "Dairy", count: 125, itemId: "i1", queue: queue)))
        activity("freeTime", ShotContext(attributes: A(kind: "free-time", name: "Free time"), state: .init(title: "Maya's free time", date: soon)))
        let eventJSON = #"{"activity":"event:e1","eventId":"e1","title":"Piano Lesson","location":"Music Academy, 12 Main St","showAt":"2026-12-05T20:00:00Z","startsAt":"2026-12-05T21:00:00Z","endsAt":"2026-12-05T22:00:00Z","eventEndsAt":"2026-12-05T22:00:00Z","prep":false}"#
        if let ev = try? JSONDecoder().decode(A.Event.self, from: Data(eventJSON.utf8)) {
            activity("event", ShotContext(attributes: A(kind: "event", name: "Piano Lesson", eventId: "e1"), state: .init(title: "Piano Lesson", detail: "Starts in", date: .now.addingTimeInterval(1500), event: ev)))
        }
    }
}
