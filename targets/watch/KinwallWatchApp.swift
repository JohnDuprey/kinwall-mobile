import SwiftUI
import WatchConnectivity
import KinwallKit
import WidgetKit
import UserNotifications

/// The Watch app (M4, docs/WIDGETS-AND-WATCH.md): Today, My chores, Timers, Check-in, Take now, Lists,
/// Points, Messages and Family, plus haptic transition warnings (Transitions.swift). Its key comes from the
/// iPhone app over WatchConnectivity, or, on a Watch with no iPhone, from pairing with a code
/// (PairWatchView), and is kept in the Watch's own Keychain.
@main
struct KinwallWatchApp: App {
    @State private var link = PhoneLink()
    @State private var destination = WatchDestination.today
    @AppStorage("person") private var person = "" // chosen on My chores, or the Watch's own person

    var body: some Scene {
        WindowGroup {
            Group {
                if let connection = link.connection {
                    TabView(selection: $destination) {
                        TodayView(client: KinwallClient(connection)).tag(WatchDestination.today)
                        ChoresView(client: KinwallClient(connection)).tag(WatchDestination.chores)
                        TimersView(client: KinwallClient(connection)).tag(WatchDestination.timers)
                        CheckInView(client: KinwallClient(connection)).tag(WatchDestination.checkIn)
                        MedsView(client: KinwallClient(connection)).tag(WatchDestination.medicines)
                        ListsView(client: KinwallClient(connection)).tag(WatchDestination.lists)
                        PointsView(client: KinwallClient(connection)).tag(WatchDestination.points)
                        MessagesView(client: KinwallClient(connection)).tag(WatchDestination.messages)
                        FamilyView(client: KinwallClient(connection)).tag(WatchDestination.family)
                    }
                    .tabViewStyle(.verticalPage)
                    .environment(link)
                    .environment(\.watchPage, destination)
                    // Handoff: Kinwall in the iPhone's app switcher opens the same page there.
                    .userActivity(Handoff.activityType, element: Handoff.link(destination, person: person.isEmpty ? nil : person)) { page, activity in
                        activity.title = "Open in Kinwall"
                        activity.isEligibleForHandoff = true
                        activity.userInfo = [Handoff.linkKey: page]
                    }
                    .id(connection) // a new server, household or key starts fresh, including page state
                    .task { await Transitions.refresh(KinwallClient(connection)); Transitions.scheduleBackgroundRefresh() }
                } else {
                    NavigationStack {
                        ScrollView {
                            VStack(spacing: 8) {
                                Image(systemName: "iphone").font(.title2).foregroundStyle(.secondary)
                                Text("Open Kinwall on your iPhone to connect this Watch.").font(.footnote).multilineTextAlignment(.center)
                                NavigationLink("No iPhone? Set up with a code") { PairWatchView { link.use($0) } }
                                    .font(.footnote)
                            }
                            .padding()
                        }
                    }
                }
            }
            .onOpenURL { url in
                if let next = WatchDestination(url: url) { destination = next }
            }
            // A Live Activity tapped in the Smart Stack (Info.plist WKSupportsLiveActivityLaunchAttributeTypes)
            // comes as its link, above; only a timer's has none, so the system's own activity means Timers.
            .onContinueUserActivity(Self.liveActivityLaunch) { _ in destination = .timers }
        }
        // Transition warnings (Transitions.swift) are rescheduled here too, while the app is closed.
        .backgroundTask(.appRefresh(Transitions.refreshTask)) {
            if let connection = try? SharedKeychain.widgetStore.load() { await Transitions.refresh(KinwallClient(connection)) }
            await Transitions.scheduleBackgroundRefresh()
        }
    }

    private static var liveActivityLaunch: String {
        if #available(watchOS 11, *) { NSUserActivityTypeLiveActivity } else { "family.kinwall.app.none" }
    }

    init() {
        UNUserNotificationCenter.current().delegate = NotificationHandler.shared
        ChoreTimers.registerCategory()
    }
}

/// Receives the Watch's key from the iPhone app (src/sharedKey.ts, through modules/kinwall-native),
/// and the timers running in Kinwall on the iPhone (WatchBridge.send there), which it can pause and start.
@MainActor @Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    private(set) var connection: Connection?
    private(set) var phoneTimers: [PhoneTimer] = []
    private let store = SharedKeychain.widgetStore // shared with the complications

    override init() {
        super.init()
        do {
            connection = try store.load()
            PendingListChanges.use(connection)
        } catch is KeychainError { // locked: preserve this sign-in's unsent ticks
        } catch { PendingListChanges.clear() }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The iPhone's timers now, when it's in reach (the Timers page asks each time it's shown);
    /// otherwise the last list it sent stands.
    func requestTimers() async {
        guard WCSession.default.isReachable else { return }
        let reply: [String: Any]? = await withCheckedContinuation { done in
            WCSession.default.sendMessage(["timers": true], replyHandler: { done.resume(returning: $0) }, errorHandler: { _ in done.resume(returning: nil) })
        }
        if let data = reply?["timers"] as? Data { phoneTimers = (try? JSONDecoder().decode([PhoneTimer].self, from: data)) ?? phoneTimers }
    }

    struct PhoneUnreachable: LocalizedError { var errorDescription: String? { "Open Kinwall on your iPhone, then try again." } }

    /// What the iPhone sent, as plain values that can cross to the main actor.
    private struct Update: Sendable { let server: String?; let key: String?; let signedOut: Bool; let timers: Data? }
    private nonisolated static func update(_ context: [String: Any]) -> Update? {
        context.isEmpty ? nil : Update(server: context["server"] as? String, key: context["key"] as? String, signedOut: context["signedOut"] as? Bool == true, timers: context["timers"] as? Data)
    }

    /// Pause or Start a timer on the iPhone. The row changes at once (the round trip to the iPhone
    /// can take a second or more) and goes back if the iPhone can't be reached; the iPhone's next
    /// list replaces it either way. The message carries the timer as the iPhone last sent it, which
    /// its revision check expects.
    func setTimer(_ t: PhoneTimer, start: Bool) async throws {
        guard let i = phoneTimers.firstIndex(where: { $0.id == t.id }) else { return }
        let sent = phoneTimers[i]
        phoneTimers[i] = sent.toggled(start: start)
        do {
            guard WCSession.default.isReachable else { throw PhoneUnreachable() }
            let message: [String: Any] = ["timerId": sent.id, "start": start, "endsAt": sent.endsAt, "revision": sent.nativeRevision ?? ""]
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                WCSession.default.sendMessage(message, replyHandler: { _ in done.resume() }, errorHandler: { done.resume(throwing: $0) })
            }
        } catch {
            if let j = phoneTimers.firstIndex(where: { $0.id == t.id }) { phoneTimers[j] = sent }
            throw error
        }
    }

    /// A key from pairing with a code (a Watch with no iPhone).
    func use(_ next: Connection) {
        PendingListChanges.use(next)
        try? store.save(next); connection = next
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func apply(_ u: Update) {
        if let data = u.timers { phoneTimers = (try? JSONDecoder().decode([PhoneTimer].self, from: data)) ?? [] }
        if u.signedOut {
            PendingListChanges.clear()
            try? store.clear(); connection = nil; phoneTimers = []
            WatchCache.clear() // no page of this family stays on the Watch
            WidgetCenter.shared.reloadAllTimelines()
        } else if let server = u.server.flatMap(URL.init(string:)), let key = u.key {
            let next = Connection(baseURL: server, key: key)
            PendingListChanges.use(next)
            try? store.save(next); connection = next
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard let u = Self.update(session.receivedApplicationContext) else { return }
        Task { @MainActor in apply(u) }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let u = Self.update(context) else { return }
        Task { @MainActor in apply(u) }
    }
}
