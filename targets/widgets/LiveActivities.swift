import ActivityKit
import AppIntents
import KinwallKit
import SwiftUI
import WidgetKit

// The Live Activities (modules/kinwall-native/ios/LiveActivities.swift starts them; the web app
// decides what they say): a cooking timer, a shopping trip, the next leave-by or start-prep
// time, and a medicine that's due, on the Lock Screen and in the Dynamic Island. Countdowns tick on their own
// (Text(timerInterval:)); when a timer or leave-by time passes, the activity goes stale and says
// "Done" or "Leave now" without an update.

struct ActivityCard {
    let attributes: KinwallActivityAttributes
    let state: KinwallActivityAttributes.ContentState
    let isStale: Bool
    init(_ raw: ActivityViewContext<KinwallActivityAttributes>) {
        let card = raw.attributes.opened(raw.state)
        attributes = card.attributes
        state = card.state
        isStale = raw.isStale
    }
}

struct KinwallLiveActivity: Widget {
    /// iOS 18 and later add a small layout (SmallActivity) for the Apple Watch Smart Stack (iOS 18)
    /// and the CarPlay Dashboard (iOS 26), which otherwise get a generic one.
    var body: some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            return Self.configuration { FamilyActivity(context: $0) }.supplementalActivityFamilies([.small])
        } else {
            return Self.configuration { LockScreenActivity(context: $0) }
        }
    }

    /// The Lock Screen view is the parameter: from iOS 18 it's one that also draws the small family.
    static func configuration(_ lockScreen: @escaping (ActivityCard) -> some View) -> some WidgetConfiguration {
        ActivityConfiguration(for: KinwallActivityAttributes.self) { raw in
            let context = ActivityCard(raw)
            Group {
                #if PUSH_PROBE
                if context.attributes.kind == "probe" { Text(PushProbe.result(context.state.title)) }
                else { lockScreen(context) }
                #else
                lockScreen(context)
                #endif
            }
                // The system's own background (light or dark with the phone) and text: the accent only
                // marks the countdown and the main button, as in the Dynamic Island.
                .activityBackgroundTint(nil)
                .widgetURL(context.s.event?.link ?? context.attributes.link)
        } dynamicIsland: { raw in
            let context = ActivityCard(raw)
            return DynamicIsland {
                // The leading region is narrow beside the camera: only the icon there, and what it's
                // about gets the island's full width below.
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.icon).font(.title3).padding(.leading, 4).dynamicTypeSize(...context.islandTextCap)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Trailing(context: context).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 110, alignment: .trailing)
                        .foregroundStyle(ActivityTheme.accentOnDark).padding(.trailing, 4).dynamicTypeSize(...context.islandTextCap)
                }
                DynamicIslandExpandedRegion(.bottom) { IslandBottom(context: context) }
            } compactLeading: {
                Text(context.attributes.icon)
            } compactTrailing: {
                Trailing(context: context).frame(maxWidth: 52).foregroundStyle(ActivityTheme.accentOnDark)
            } minimal: {
                Text(context.attributes.icon)
            }
            .widgetURL(context.s.event?.link ?? context.attributes.link)
            .keylineTint(ActivityTheme.accentOnDark)
        }
    }
}

/// The expanded Dynamic Island under the icon and countdown: the headline with what it's about under
/// it in one block, the cooking timer's button beside the block, then any other buttons.
struct IslandBottom: View {
    let context: ActivityCard
    /// The phone's own text size: the cap below applies to what's inside, not to this.
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    // A medicine's "+1 more" keeps its full width; the headline beside it wraps or shrinks.
                    // Taken: whose, and the line below says so.
                    if context.taken {
                        Text(context.attributes.name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    } else if context.attributes.kind == "medication" {
                        // One line: iOS cuts the island off at about 160 points, from the bottom, where the buttons are.
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(context.medicine.headline).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                            if let more = context.moreDoses { Text(more).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).fixedSize() }
                        }
                    } else {
                        Text(context.headline).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    // The recipe, store or event, unless the headline already says it (a medicine's says whose).
                    if context.attributes.kind != "medication", !context.headline.localizedCaseInsensitiveContains(context.attributes.name) {
                        Text(context.attributes.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let status = context.s.status { Text(status).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        // The island offers too little height and a medicine's failure would stay on one line.
                        .fixedSize(horizontal: false, vertical: context.attributes.kind == "medication") }
                    else if context.attributes.kind == "shopping" { ShoppingLineView(context: context).font(.subheadline).foregroundStyle(.secondary) }
                    else if let line = context.stepLine { Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                    else if context.attributes.kind == "medication", textSize <= .large { Text(context.medicationLine).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if context.attributes.kind == "cooking" { CookingTimerButton(context: context) }
            }
            if context.s.busy == true {} // a tap is saving: no buttons, so it can't be sent twice
            else if context.attributes.kind == "event" { EventStopButton(context: context) }
            else if context.attributes.kind == "shopping" { ShoppingButtons(context: context) }
            else if context.attributes.kind == "medication" { DoseButtons(context: context) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
        .dynamicTypeSize(...context.islandTextCap)
    }
}

@available(iOS 18.0, *)
struct FamilyActivity: View {
    let context: ActivityCard
    @Environment(\.activityFamily) private var family
    var body: some View {
        if family == .small { SmallActivity(context: context) } else { LockScreenActivity(context: context) }
    }
}

/// Watch and CarPlay: the icon and the countdown (or count), and the headline. A cooking timer keeps
/// its Pause/Start icon; medicine has no buttons (they don't fit), so a tap opens it instead. A
/// medicine stays the web app's headline, never its name. CarPlay disables interactive elements.
struct SmallActivity: View {
    let context: ActivityCard
    var body: some View {
        // The Lock Screen's layout cut down (as CarPlay shows a coffee order: "Starbucks / Got it!"):
        // the subject, then the state big, and a cooking timer's round button on the right.
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(context.attributes.icon).font(.footnote)
                    Text(context.subject)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(context.showsTrailing ? 1 : 2)
                        .minimumScaleFactor(context.showsTrailing ? 1 : 0.7)
                }
                ActivityState(context: context).font(.title2.weight(.semibold)).minimumScaleFactor(0.7)
                if let detail = context.s.status ?? context.detailLine { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if context.attributes.kind == "cooking" { CookingTimerButton(context: context, size: 40) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10) // CarPlay adds no inset of its own; match its Maps and music cards
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The big state: the countdown (or "Done", "Now", a paused timer's time left), or words when time
/// isn't the point.
struct ActivityState: View {
    let context: ActivityCard
    var body: some View {
        Group {
            if let words = context.stateWords { Text(words).foregroundStyle(.primary) }
            else { Trailing(context: context, alignment: .leading).foregroundStyle(ActivityTheme.accent) }
        }
        .lineLimit(1)
    }
}

/// The Lock Screen's actions as round icon buttons on the right (Taken and Snooze, Got it and Open,
/// Pause or Start, Stop showing), each with its words for VoiceOver.
struct RoundActions: View {
    let context: ActivityCard
    var body: some View {
        HStack(spacing: 10) {
            switch context.attributes.kind {
            case "cooking": CookingTimerButton(context: context, size: 48)
            case "medication":
                if let dose = context.attributes.dose {
                    Button(intent: MarkDoseActivityIntent(medicationId: dose.medicationId, date: dose.date, time: dose.time, action: "taken")) { round("checkmark", accent: true) }
                        .buttonStyle(.plain).accessibilityLabel("Taken")
                    Button(intent: MarkDoseActivityIntent(medicationId: dose.medicationId, date: dose.date, time: dose.time, action: "snooze")) { round("zzz", accent: false) }
                        .buttonStyle(.plain).accessibilityLabel("Snooze 10 minutes")
                }
            case "shopping":
                // On a combined trip the item can be on the other list: its entry carries that list's id.
                if let itemId = context.s.itemId, let listId = context.s.queue?.first(where: { $0.id == itemId })?.listId ?? context.attributes.listId {
                    Button(intent: GotItIntent(listId: listId, itemId: itemId)) { round("checkmark", accent: true) }
                        .buttonStyle(.plain).accessibilityLabel("Got it")
                }
                if let link = context.attributes.link { Link(destination: link) { round("cart", accent: false) }.accessibilityLabel("Open") }
            case "event":
                if let e = context.s.event {
                    Button(intent: StopEventActivityIntent(eventId: e.eventId, occurrenceStart: e.occurrenceStart ?? "")) { round("xmark", accent: false) }
                        .buttonStyle(.plain).accessibilityLabel("Stop showing")
                }
            default: EmptyView()
            }
        }
    }

    /// `accent`: the main action (accent circle); otherwise a neutral one, which a grey tint at low
    /// opacity would leave all but invisible on a dark Lock Screen.
    private func round(_ systemImage: String, accent: Bool) -> some View {
        Image(systemName: systemImage).font(.title3.weight(.semibold)).foregroundStyle(accent ? ActivityTheme.accent : Color.primary)
            .frame(width: 48, height: 48).background(Circle().fill(accent ? ActivityTheme.accent.opacity(0.22) : Color.primary.opacity(0.15)))
    }
}

// MARK: - Words

extension KinwallActivityAttributes {
    var icon: String { ["cooking": "⏲️", "shopping": "🛒", "leave": "🚗", "bus": "🚌", "prep": "🍳", "medication": "💊"][kind] ?? "📅" }
    /// Open: shopping mode for a trip, Home for a leave-by, the school bus, prep or medicine; the app as it was for cooking.
    var link: URL? {
        switch kind {
        case "shopping": listId.flatMap { URL(string: "family.kinwall.app:/open?to=lists/\($0)/shop") }
        case "leave", "bus", "prep", "medication": URL(string: "family.kinwall.app:/open?to=home")
        default: nil
        }
    }
}

extension ActivityCard {
    var s: KinwallActivityAttributes.ContentState { state }
    /// When a sealed card has no timing data, keep the title without a countdown or "Now".
    var showsTrailing: Bool { attributes.kind != "sealed" || s.date != nil || s.left != nil }
    /// Past its time: a timer that's up, a leave-by or start-prep time that has come.
    var due: Bool { s.left == nil && (isStale || s.done || (s.date.map { $0 <= .now } ?? false)) }
    /// A cooking timer's headline and countdown (KinwallKit CookingLine).
    var cooking: CookingLine { CookingLine(title: s.title, end: s.date, done: s.done, check: s.check, now: .now) }

    var headline: String {
        switch attributes.kind {
        case "cooking": s.left != nil ? "Paused: \(s.title)" : due ? "Done: \(s.title)" : cooking.headline
        case "shopping": s.count == 0 ? "All done at \(attributes.name)" : s.title.isEmpty ? "\(s.count) left" : s.title
        case "event", "sealed": s.title
        case "medication": s.title // the web app's headline ("Time for Maya's medicine")
        default: due ? (s.detail ?? "Time to go") : s.title
        }
    }

    var medicine: MedicineTitle { MedicineTitle(s.title) }
    /// A dose just marked, in the few seconds its card stays: no countdown and no "+1 more".
    var taken: Bool { attributes.kind == "medication" && s.saysTaken }
    var moreDoses: String? { taken ? nil : medicine.more }
    /// The expanded island can't grow with large text, so a medicine's stops here (the Lock Screen's doesn't).
    /// With a status line (why a save failed, in two lines) it stops at the default size.
    var islandTextCap: DynamicTypeSize { attributes.kind != "medication" ? .accessibility5 : s.status == nil ? .xLarge : .large }

    /// The small line over the subject: what kind of thing this is.
    var kindLine: String {
        switch attributes.kind {
        case "cooking": attributes.name // the recipe, or "Timer"
        case "shopping": "Shopping at"
        // Their other due doses go on this short line, where a long name or large text can't cut it off.
        case "medication": [attributes.name.localizedCaseInsensitiveCompare("Medicine") == .orderedSame ? "Reminder" : "Medicine", moreDoses].compactMap { $0 }.joined(separator: " · ")
        case "leave": due ? "Time to go" : "Leave for"
        case "prep": due ? "Time to start" : "Start prep for"
        case "bus": "School bus"
        case "event": s.detail ?? "Event" // "Starts in", "Ends in"
        default: attributes.name
        }
    }

    /// What it's about: the timer, the store, whose medicine, the event.
    var subject: String {
        switch attributes.kind {
        case "cooking": s.title // the timer: "Rice", "10 min"
        case "event", "sealed": s.title
        default: attributes.name
        }
    }

    /// The big state in words, for kinds where time isn't the point; nil shows the countdown.
    var stateWords: String? {
        switch attributes.kind {
        case "medication": taken ? "Taken" : s.detail == "late" ? "Still time" : "Due now"
        case "shopping": s.count == 0 ? "All done" : (s.title.isEmpty ? "\(s.count) left" : s.title)
        default: nil
        }
    }

    /// The one line under the state.
    var detailLine: String? {
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        switch attributes.kind {
        case "cooking": // paused or rung, a range's check words, then the step
            let state = s.left != nil ? "Paused" : due ? "Time's up" : s.check != nil ? cooking.headline : nil
            let line = [state, stepLine].compactMap { $0 }.joined(separator: " · ")
            return line.isEmpty ? nil : line
        case "medication": return (attributes.endsAt ?? s.date).map { "Take by \(time($0))" }
        case "leave": return due ? s.title : s.date.map { "Leave by \(time($0))" }
        case "prep": return due ? s.title : s.date.map { "Start by \(time($0))" }
        case "event": return s.event?.location
        case "shopping": return nil // ShoppingLineView
        case "sealed": return nil
        default: return s.title == attributes.name ? s.detail : s.title
        }
    }

    /// A cooking timer's step and how many others are running, under the recipe.
    var stepLine: String? {
        guard attributes.kind == "cooking" else { return nil }
        // A range's headline is its check words, so its name goes in front here.
        let line = [s.check == nil ? nil : s.title, s.detail, s.count > 0 ? "+\(s.count) more" : nil].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// Shopping: where the current item is, then what's after it (KinwallKit ShoppingLine). `detail`
    /// is the current item's aisle; the queue carries it first, then up to four after it.
    var shoppingLine: ShoppingLine {
        let after = (s.queue ?? []).drop { $0.id != s.itemId }.dropFirst().first
        return ShoppingLine(aisle: s.detail, next: after.map { ($0.title, $0.aisle) }, left: s.count)
    }

    /// Kind words only, never "missed": "Due now · still time until 8:00 PM", "Still time · until 8:00 PM".
    var medicationLine: String {
        let until = (attributes.endsAt ?? s.date).map { $0.formatted(date: .omitted, time: .shortened) } ?? ""
        return s.detail == "late" ? "Still time · until \(until)" : "Due now · still time until \(until)"
    }
}

/// The countdown, or what the activity counts.
struct Trailing: View {
    let context: ActivityCard
    /// A widget's live countdown fills its row, so it needs telling which edge to keep to.
    var alignment: TextAlignment = .trailing
    var body: some View {
        if context.taken {
        } else if context.attributes.kind == "shopping" {
            Text("\(context.s.count) left").monospacedDigit()
        } else if let left = context.s.left {
            Text(Duration.seconds(ceil(left / 1000)).formatted(.time(pattern: left >= 3_600_000 ? .hourMinuteSecond : .minuteSecond))).monospacedDigit()
        } else if let date = context.s.date, !context.due {
            Text(timerInterval: Date.now...max(date, .now), countsDown: true).monospacedDigit().multilineTextAlignment(alignment)
        } else if context.showsTrailing {
            Text(context.attributes.kind == "cooking" ? "Done" : "Now")
        }
    }
}

// MARK: - Lock Screen

struct LockScreenActivity: View {
    let context: ActivityCard
    var body: some View {
        // Laid out like the system's own activities (a coffee order, a ride): the icon, a small line
        // saying what this is and the subject; then the state big, one line under it, and round
        // action buttons on the right. The state is the countdown when time is the point, and words
        // when it isn't ("Due now", the item to get).
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                HStack(spacing: 10) {
                    Text(context.attributes.icon).font(.title2)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(context.kindLine).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                        Text(context.subject).font(.headline).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Reserve the mark and shopping count before truncating a long subject.
                // This header never changes the countdown or action row below it.
                HStack(spacing: 8) {
                    if context.attributes.kind == "shopping", context.s.count > 0 {
                        Text("\(context.s.count) left").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Image("KinwallMark")
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 22, height: 13)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                .fixedSize()
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    ActivityState(context: context).font(.system(size: 34, weight: .bold, design: .rounded))
                    // A tap's "Ticking off Milk…", "✓ Got Milk" or why it didn't save, in place of the usual line.
                    if let status = context.s.status { Text(status).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                    else if context.attributes.kind == "shopping" { ShoppingLineView(context: context).font(.subheadline).foregroundStyle(.secondary) }
                    else if let detail = context.detailLine { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if context.s.busy != true { RoundActions(context: context) }
            }
        }
        .padding(16)
    }
}

/// "Dairy · then Dishwasher tablets (Aisle 17)": only the next item's name gives way when it's long,
/// never where things are. Nothing once the trip is done.
struct ShoppingLineView: View {
    let context: ActivityCard
    var body: some View {
        let line = context.shoppingLine
        if context.s.count > 0, !line.text.isEmpty {
            HStack(spacing: 0) {
                Text(line.lead).layoutPriority(2)
                if !line.name.isEmpty { Text(line.name).truncationMode(.tail) }
                if !line.tail.isEmpty { Text(line.tail).layoutPriority(2) }
            }
            .lineLimit(1)
        }
    }
}

/// Taken and Snooze 10 min (MarkDoseActivityIntent, native/ios/LiveActivityIntents.swift).
struct DoseButtons: View {
    let context: ActivityCard
    var body: some View {
        if let dose = context.attributes.dose {
            HStack(spacing: 10) {
                Button(intent: MarkDoseActivityIntent(medicationId: dose.medicationId, date: dose.date, time: dose.time, action: "taken")) {
                    Label("Taken", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(ActivityTheme.accent)
                Button(intent: MarkDoseActivityIntent(medicationId: dose.medicationId, date: dose.date, time: dose.time, action: "snooze")) {
                    Label("Snooze 10 min", systemImage: "zzz").frame(maxWidth: .infinity)
                        .accessibilityLabel("Snooze 10 minutes")
                }
                .buttonStyle(.bordered).tint(.primary)
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}

/// Got it ticks the next item (GotItIntent, native/ios/LiveActivityIntents.swift); Open opens shopping mode.
struct ShoppingButtons: View {
    let context: ActivityCard
    var body: some View {
        HStack(spacing: 10) {
            // On a combined trip the item can be on the other list: its entry carries that list's id.
            if let itemId = context.s.itemId, let listId = context.s.queue?.first(where: { $0.id == itemId })?.listId ?? context.attributes.listId {
                Button(intent: GotItIntent(listId: listId, itemId: itemId)) {
                    Label("Got it", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(ActivityTheme.accent)
            }
            if let link = context.attributes.link {
                Link(destination: link) { Label("Open", systemImage: "cart").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).tint(.primary)
            }
        }
        .font(.subheadline.weight(.semibold))
    }
}

// MARK: - Colors

/// Kinwall's blue (Peacock), only as an accent on the system's background: the deep peacock
/// (10.9:1 on the light Lock Screen card), the sky blue (7.6:1 on the dark card, 9.4:1 on the black
/// Dynamic Island).
/// The family's colors (attributes.colors) still tint the cooking alarm, not the activity.
enum ActivityTheme {
    static let accent = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(accentOnDark) : UIColor(red: 0x12 / 255, green: 0x38 / 255, blue: 0x57 / 255, alpha: 1) })
    static let accentOnDark = Color(hex: "#6CB4EE")!
}

extension Color {
    init?(hex: String?) {
        guard let hex, hex.count == 7, hex.first == "#", let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

struct EventStopButton: View {
    let context: ActivityCard
    var body: some View {
        if let e = context.s.event {
            Button(intent: StopEventActivityIntent(eventId: e.eventId, occurrenceStart: e.occurrenceStart ?? "")) { Text("Stop showing") }.buttonStyle(.bordered)
        }
    }
}

struct CookingTimerButton: View {
    let context: ActivityCard
    /// 44 in the Dynamic Island; 56 on the Lock Screen; 40 in the small (Watch, CarPlay) card.
    var size: CGFloat = 44
    var body: some View {
        if !context.due, let id = context.s.timerId, let end = context.s.timerEnd {
            let paused = context.s.left != nil
            let intent = SetCookingTimerIntent(timerId: id, start: paused, endsAt: end, revision: context.s.nativeRevision ?? "")
            let label = Label(paused ? "Start" : "Pause", systemImage: paused ? "play.fill" : "pause.fill").labelStyle(.iconOnly)
            if size != 44 {
                // A drawn circle of exactly this size: the small card's (a bordered button keeps a wide
                // minimum on the Watch) and the Lock Screen's.
                Button(intent: intent) {
                    label.font(size > 44 ? .title2.weight(.semibold) : .body.weight(.semibold)).foregroundStyle(ActivityTheme.accent)
                        .frame(width: size, height: size).background(Circle().fill(ActivityTheme.accent.opacity(0.25)))
                }
                .buttonStyle(.plain)
            } else {
                Button(intent: intent) { label.frame(width: size, height: size) }
                    .buttonStyle(.bordered).tint(ActivityTheme.accent)
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}
