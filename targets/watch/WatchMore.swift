import SwiftUI
import KinwallKit

// MARK: - Event details

/// An event from Today: when, who, and where (the place opens Maps).
struct EventDetailView: View {
    let event: BoardEvent
    let members: [Member]

    var body: some View {
        List {
            Text(event.title).font(.headline)
            if let start = event.startDate, let end = event.endDate {
                Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
            } else {
                Text("All day")
            }
            if let leave = event.leaveDate, leave > .now {
                Text("🚗 Leave by \(leave.formatted(date: .omitted, time: .shortened))")
            }
            let who = members.filter { event.memberIds.contains($0.id) }
            if !who.isEmpty {
                Text(who.map { "\($0.avatar ?? "") \($0.name)" }.joined(separator: ", ")).foregroundStyle(.secondary)
            }
            if let place = event.location, !place.isEmpty,
               let maps = URL(string: "https://maps.apple.com/?q=\(place.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") {
                Link(destination: maps) { Label(place, systemImage: "map").lineLimit(3) }
            }
        }
        .navigationTitle("Event")
    }
}

// MARK: - Points

/// This Watch's person's points this week, streak and what they have to spend.
struct PointsView: View {
    let client: KinwallClient
    @AppStorage("person") private var personId = "" // chosen on My chores
    @State private var member: Member?
    @State private var streak: Int?
    @State private var rewardsOn = true
    @State private var phase = WatchLoadPhase.loading
    @State private var off = false

    var body: some View {
        NavigationStack {
            List {
                if off {
                    Text("Chores are turned off in Kinwall.").foregroundStyle(.secondary)
                } else if phase == .loading && member == nil {
                    LoadingRow("Loading points…")
                } else if phase == .failed && member == nil {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                } else if let member {
                    stat("This week", "\(member.pointsWeek)", "star.fill")
                    if let streak { stat("Streak", streak == 1 ? "1 day" : "\(streak) days", "flame.fill") }
                    if rewardsOn { stat("To spend", "\(member.balance)", "gift.fill") }
                } else {
                    Text("Choose whose Watch this is on My chores.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle(member.map { "\($0.avatar ?? "") \($0.name)" } ?? "Points")
        }
        .whenShown(.points) { await load() }
        .refreshable { await load() }
    }

    private func stat(_ label: String, _ value: String, _ icon: String) -> some View {
        HStack {
            Label(label, systemImage: icon)
            Spacer()
            Text(value).font(.headline).monospacedDigit()
        }
    }

    private func load() async {
        phase = .loading
        phase = await WatchLoadPhase.completing {
            let settings = try? await client.settings()
            off = settings?.on.chores == false
            if off { return }
            rewardsOn = settings?.rewardsEnabled != false
            if personId.isEmpty, let mine = try? await client.me().person { personId = mine }
            async let m = client.members()
            async let board = client.leaderboard()
            member = try await m.first { $0.id == personId }
            streak = (try? await board)?.first { $0.memberId == personId }?.streak
        }
    }
}

// MARK: - Messages

/// The family's notification feed (the bell), newest first.
struct MessagesView: View {
    let client: KinwallClient
    @State private var notes: [FeedNote]?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if let notes {
                    if notes.isEmpty { Text("No messages").foregroundStyle(.secondary) }
                    ForEach(notes) { n in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.title).font(.headline).lineLimit(3)
                            if let body = n.body, !body.isEmpty { Text(body).font(.caption).lineLimit(4) }
                            if let at = n.date { Text(at, style: .relative).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                } else if failed {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                } else {
                    LoadingRow("Loading messages…")
                }
            }
            .navigationTitle("Messages")
        }
        .whenShown(.messages) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { notes = try await client.notifications(); failed = false } catch { failed = notes == nil }
    }
}

// MARK: - Family

/// Who has what today, one line per person.
struct FamilyView: View {
    let client: KinwallClient
    @State private var lines: [FamilyLine]?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if let lines {
                    if lines.isEmpty { Text("No family members yet. Add someone in Kinwall on your iPhone.").foregroundStyle(.secondary) }
                    ForEach(lines) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(line.member.avatar ?? "🙂") \(line.member.name)").font(.headline)
                            Text(line.event.map { e in "\(e.startDate?.formatted(date: .omitted, time: .shortened) ?? "All day") \(e.title)" } ?? "Nothing else today")
                                .font(.caption).lineLimit(2)
                            if let left = line.choresLeft {
                                Text(left == 0 ? "Chores done ✓" : left == 1 ? "1 chore left" : "\(left) chores left").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if failed {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                } else {
                    LoadingRow("Loading the family…")
                }
            }
            .navigationTitle("Family")
        }
        .whenShown(.family) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            async let on = client.features()
            async let m = client.members()
            let board = try await client.board(days: 1).respecting(await on)
            lines = board.familyLines(try await m)
            failed = false
        } catch { failed = lines == nil }
    }
}

// MARK: - Set up without an iPhone

/// A Watch with no iPhone (Apple's Family Setup, a child's Watch): it shows a code that a parent
/// approves in Kinwall, the same as a wall screen, and gets its own everyday-access key.
struct PairWatchView: View {
    let onPaired: (Connection) -> Void
    @State private var address = ""
    @State private var code: String?
    @State private var error: String?
    @State private var waiting: Task<Void, Never>?

    var body: some View {
        List {
            if let code {
                Text("On a parent's phone or computer, open Kinwall → Settings → Access → Add a device with a code, and enter this code:").font(.footnote)
                Text(code).font(.title2.weight(.bold)).monospacedDigit().frame(maxWidth: .infinity)
                Button("Start over") { waiting?.cancel(); self.code = nil }
            } else {
                TextField("Family or server address", text: $address)
                    .textContentType(.URL)
                    .onSubmit { start() }
                Button("Get a code") { start() }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle("Set up")
        .onDisappear { waiting?.cancel() }
    }

    private func start() {
        guard let url = ServerAddress.normalize(address) else { error = "That isn't a web address."; return }
        error = nil
        waiting?.cancel()
        waiting = Task {
            let pairing = Pairing(baseURL: url)
            do {
                let started = try await pairing.start()
                code = started.code
                let connection = try await pairing.waitForApproval(started)
                WKHaptic.play(.success)
                onPaired(connection)
            } catch is CancellationError {
            } catch let e as APIError where e.status == 404 {
                code = nil; error = "The code ran out. Get a new one."
            } catch {
                code = nil; self.error = (error as? LocalizedError)?.errorDescription ?? "Can't reach Kinwall right now."
            }
        }
    }
}
