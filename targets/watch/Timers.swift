import SwiftUI
import UserNotifications
import WatchKit
import KinwallKit

// MARK: - Timers page

/// The timers running in Kinwall on the iPhone (cooking, quick and chore timers), with Pause and
/// Start sent back to it, and the chore timers started on this Watch, with Mark done and Cancel.
struct TimersView: View {
    let client: KinwallClient
    @Environment(PhoneLink.self) private var link
    @State private var mine = WatchTimers.load()
    @State private var error: String?

    var body: some View {
        // Ones that rang over 10 minutes ago drop off (the iPhone may not have said since).
        let phone = link.phoneTimers.filter { $0.isPaused || $0.endDate > .now.addingTimeInterval(-600) }
        let watch = mine.timers.filter { $0.endsAt > .now.addingTimeInterval(-600) }
        NavigationStack {
            List {
                if phone.isEmpty && watch.isEmpty {
                    Text("No timers running. Start one on a chore, or in Kinwall on your iPhone.").foregroundStyle(.secondary)
                }
                if !phone.isEmpty {
                    Section("On your iPhone") {
                        ForEach(phone) { t in phoneRow(t) }
                    }
                }
                if !watch.isEmpty {
                    Section("On this Watch") {
                        ForEach(watch) { t in watchRow(t) }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .navigationTitle("Timers")
        }
        .onAppear { mine = WatchTimers.load() }
    }

    private func phoneRow(_ t: PhoneTimer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t.name).font(.headline).lineLimit(2)
            if let sub = [t.title, t.detail].compactMap({ $0 }).joined(separator: " · ").nilIfEmpty { Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            if let left = t.left, !t.done {
                Text(Duration.seconds(left / 1000).formatted(.time(pattern: .minuteSecond))).font(.title3).monospacedDigit().foregroundStyle(.secondary)
                Button { Task { await set(t, start: true) } } label: { Label("Start", systemImage: "play.fill") }
            } else if t.isRunning() {
                Text(timerInterval: Date.now...t.endDate, countsDown: true).font(.title3).monospacedDigit().foregroundStyle(.orange)
                Button { Task { await set(t, start: false) } } label: { Label("Pause", systemImage: "pause.fill") }
            } else {
                Text("Time's up").font(.title3).foregroundStyle(.orange)
            }
        }
    }

    private func watchRow(_ t: WatchTimer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t.title).font(.headline).lineLimit(2)
            if t.endsAt > .now {
                Text(timerInterval: Date.now...t.endsAt, countsDown: true).font(.title3).monospacedDigit().foregroundStyle(.orange)
            } else {
                Text("Time's up").font(.title3).foregroundStyle(.orange)
            }
            HStack {
                Button("Mark done") { Task { await markDone(t) } }.tint(.green)
                Button("Cancel") { cancel(t) }
            }
            .buttonStyle(.bordered).font(.footnote)
        }
    }

    private func set(_ t: PhoneTimer, start: Bool) async {
        do { try await link.setTimer(t, start: start); error = nil; WKHaptic.play(.click) }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Open Kinwall on your iPhone, then try again."; WKHaptic.play(.failure) }
    }

    private func markDone(_ t: WatchTimer) async {
        do { try await ChoreTimers.markDone(t, client: client); error = nil; WKHaptic.play(.success) }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? "Kinwall didn't save it."; WKHaptic.play(.failure) }
        cancel(t)
    }

    private func cancel(_ t: WatchTimer) {
        mine.remove(t.choreId); mine.save()
        ChoreTimers.unschedule(t.choreId)
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

// MARK: - Ringing

/// A chore timer started on the Watch rings as a local notification ("Time's up: Practice piano")
/// with Mark done, like the web app's timer offers for a chore.
enum ChoreTimers {
    static let prefix = "ct:"
    static let category = "choreTimer"
    static let done = "done"

    static func registerCategory() {
        let mark = UNNotificationAction(identifier: done, title: "Mark done", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: category, actions: [mark], intentIdentifiers: [])])
    }

    static func schedule(_ t: WatchTimer) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "Time's up: \(t.title)"
            content.body = "Mark it done when it's finished."
            content.sound = .default
            content.categoryIdentifier = category
            content.userInfo = ["choreId": t.choreId, "memberId": t.memberId ?? ""]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, t.endsAt.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + t.choreId, content: content, trigger: trigger))
        }
    }

    static func unschedule(_ choreId: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [prefix + choreId])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [prefix + choreId])
    }

    /// Ticks the chore for today, credited to whoever the timer was for.
    static func markDone(_ t: WatchTimer, client: KinwallClient) async throws {
        let day = HouseholdDate.key(timezone: (try? await client.settings())?.timezone)
        _ = try await client.complete(chore: t.choreId, on: day, by: t.memberId)
    }

    /// Mark done on the notification itself.
    static func handle(_ response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard response.actionIdentifier == done, let choreId = info["choreId"] as? String,
              let connection = try? SharedKeychain.widgetStore.load() else { return }
        var timers = WatchTimers.load()
        let member = (info["memberId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let t = timers.timers.first { $0.choreId == choreId } ?? WatchTimer(choreId: choreId, title: "", memberId: member, endsAt: .now)
        try? await markDone(t, client: KinwallClient(connection))
        timers.remove(choreId); timers.save()
    }
}
