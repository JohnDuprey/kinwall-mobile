import SwiftUI
import KinwallKit
import WidgetKit

// MARK: - Today

/// Now & Next with the live countdown, then the rest of today.
struct TodayView: View {
    let client: KinwallClient
    @State private var board: Board?
    @State private var members: [Member] = []
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if let board {
                    let (now, next) = board.nowAndNext(at: .now)
                    if let now { NavigationLink { EventDetailView(event: now, members: members) } label: { row("NOW", now) } }
                    if let next { NavigationLink { EventDetailView(event: next, members: members) } label: { row("NEXT", next) } }
                    if now == nil && next == nil { Text("Nothing more today").foregroundStyle(.secondary) }
                    let later = board.events.filter { $0.date == board.today && $0.id != now?.id && $0.id != next?.id && ($0.allDay || ($0.endDate ?? .distantFuture) > .now) }
                    if !later.isEmpty {
                        Section("Later today") {
                            ForEach(later) { e in
                                NavigationLink { EventDetailView(event: e, members: members) } label: {
                                    VStack(alignment: .leading) {
                                        Text(e.title).font(.headline).lineLimit(2)
                                        Text(e.allDay ? "All day" : (e.startDate ?? .now).formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else if failed {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                } else {
                    LoadingRow("Loading today…")
                }
            }
            .navigationTitle("Today")
        }
        .whenShown(.today) { await load() }
        .refreshable { await load() }
    }

    private func row(_ label: String, _ e: BoardEvent) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2.weight(.heavy)).foregroundStyle(Color.kinwallAccent)
            Text(e.title).font(.headline).lineLimit(2)
            if label == "NOW", let end = e.endDate {
                Text("ends in \(end, style: .timer)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else if let leave = e.leaveDate, leave > .now {
                Text("🚗 leave in \(leave, style: .timer)").font(.caption.weight(.semibold)).monospacedDigit()
            } else {
                Text(e.allDay ? "All day" : (e.startDate ?? .now).formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Opens with today's board from last time (WatchCache), then refreshes it.
    private func load() async {
        if board == nil, let cached: Board = WatchCache.load("today", for: client), cached.today == HouseholdDate.key(timezone: nil) {
            board = cached
            members = WatchCache.load("members", for: client) ?? []
        }
        async let m = client.members()
        do {
            let fresh = try await client.board(days: 1)
            board = fresh; failed = false
            WatchCache.save(fresh, "today", for: client)
        } catch { failed = board == nil }
        members = (try? await m) ?? members
        WatchCache.save(members, "members", for: client)
    }
}

// MARK: - My chores

/// This Watch's person's chores for today (plus Anyone chores, credited to them). Tap to tick off.
struct ChoresView: View {
    let client: KinwallClient
    @Environment(PhoneLink.self) private var link
    @State private var timers = WatchTimers.load()
    @AppStorage("person") private var personId = "" // chosen on the Watch; "" = not chosen yet
    @State private var members: [Member] = []
    @State private var chores: [ChoreDay] = []
    @State private var day = ""
    @State private var phase = WatchLoadPhase.loading
    @State private var off = false // the family turned chores off
    @State private var saving: Set<String> = [] // ticks sent, not answered yet
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            List {
                if let saveError { Label(saveError, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red) }
                if off {
                    Text("Chores are turned off in Kinwall.").foregroundStyle(.secondary)
                } else if phase == .loading && members.isEmpty { // a reload keeps the list on screen
                    LoadingRow("Loading chores…")
                } else if phase == .failed {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                } else if members.isEmpty {
                    Text("No family members yet. Add someone in Kinwall on your iPhone.").foregroundStyle(.secondary)
                } else if personId.isEmpty || !members.contains(where: { $0.id == personId }) {
                    Section("Whose Watch is this?") {
                        ForEach(members) { m in
                            Button("\(m.avatar ?? "🙂") \(m.name)") { personId = m.id; Task { await load() } }
                        }
                    }
                } else {
                    let rank = { (c: ChoreDay) in c.isTicked ? 2 : c.optional == true ? 1 : 0 } // left, optional (no school today), done
                    let mine = chores.filter { $0.memberId == personId || $0.isAnyone }.sorted { rank($0) < rank($1) }
                    let top = mine.first { $0.isLeft && !needsSteps($0) }?.id
                    if mine.isEmpty { Text("No chores today 🎉").foregroundStyle(.secondary) }
                    ForEach(mine) { chore in
                        choreRow(chore).primaryTap(chore.id == top)
                        timerRow(chore)
                    }
                    Section {
                        Button("Not you? Change person") { personId = "" }.font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(members.first { $0.id == personId }.map { "\($0.avatar ?? "") \($0.name)" } ?? "Chores")
        }
        .whenShown(.chores) { timers = WatchTimers.load(); await load() } // timers: Mark done or Cancel on the Timers page
        .refreshable { await load() }
    }

    /// A timed chore's timer: the time left while it runs (here or on the iPhone), else Start.
    @ViewBuilder private func timerRow(_ chore: ChoreDay) -> some View {
        if let minutes = chore.timerMinutes, minutes > 0 {
            switch timers.running(chore.id, phone: link.phoneTimers) {
            case .until(let end):
                Label { Text(timerInterval: Date.now...max(end, .now), countsDown: true).monospacedDigit() } icon: { Image(systemName: "timer") }
                    .foregroundStyle(Color.kinwallAccent).padding(.leading, 24)
            case .paused(let left):
                Label("Paused · \(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))) left", systemImage: "pause.circle")
                    .foregroundStyle(.secondary).padding(.leading, 24)
            case nil:
                if !chore.isTicked {
                    Button {
                        if let t = timers.start(choreId: chore.id, title: chore.title, memberId: chore.memberId ?? personId, minutes: minutes, phone: link.phoneTimers) {
                            timers.save(); ChoreTimers.schedule(t); WKHaptic.play(.start)
                        }
                    } label: { Label("Start · \(durationLabel(minutes: minutes))", systemImage: "play.fill") }
                        .padding(.leading, 24)
                }
            }
        }
    }

    private func needsSteps(_ chore: ChoreDay) -> Bool { !chore.isTicked && (chore.checklist.map { !$0.isFinished } ?? false) }

    /// A chore with steps left opens them (the server won't tick it until they're done); the rest tick off.
    @ViewBuilder private func choreRow(_ chore: ChoreDay) -> some View {
        if needsSteps(chore), let cl = chore.checklist {
            NavigationLink {
                ListItemsView(client: client, listId: cl.listId, name: chore.title, member: chore.memberId ?? personId)
                    .onDisappear { Task { await load() } }
            } label: {
                HStack {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                    VStack(alignment: .leading) {
                        Text("\(chore.emoji ?? "⭐") \(chore.title)").lineLimit(2)
                        Text("☑ \(cl.done)/\(cl.total) steps").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            Button { Task { await toggle(chore) } } label: {
                HStack {
                    Image(systemName: chore.isTicked ? "checkmark.circle.fill" : "circle").foregroundStyle(chore.isTicked ? .green : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading) {
                        Text("\(chore.emoji ?? "⭐") \(chore.title)").lineLimit(2).strikethrough(chore.isTicked)
                        if chore.optional == true { Text("Optional").font(.caption2).foregroundStyle(.secondary) }
                    }
                    if saving.contains(chore.id) { Spacer(); ProgressView().frame(width: 16) }
                }
            }
            .disabled(saving.contains(chore.id))
        }
    }

    /// Ticks at once (with a haptic), then saves; if Kinwall says no, the tick goes back and the reason shows.
    private func toggle(_ chore: ChoreDay) async {
        let on = !chore.isTicked
        WKHaptic.play(on ? .success : .click)
        saveError = nil
        saving.insert(chore.id)
        withAnimation { chores = chores.map { $0.id == chore.id ? $0.ticked(on) : $0 } }
        do {
            if on { try await client.complete(chore: chore.id, on: day, by: chore.memberId ?? personId) } // Anyone chores count for this Watch's person
            else { try await client.uncomplete(chore: chore.id, on: day) }
        } catch {
            WKHaptic.play(.failure)
            withAnimation { chores = chores.map { $0.id == chore.id ? chore : $0 } }
            saveError = WidgetTapNote.failure(error, doing: chore.title)
        }
        saving.remove(chore.id)
        await load()
    }

    /// What My chores keeps between launches (WatchCache): today's list, shown at once, then refreshed.
    private struct Kept: Codable { let day: String; let timezone: String?; let members: [Member]; let chores: [ChoreDay] }

    private func load() async {
        if members.isEmpty, let kept: Kept = WatchCache.load("chores", for: client), kept.day == HouseholdDate.key(timezone: kept.timezone) {
            (day, members, chores) = (kept.day, kept.members, kept.chores)
        }
        phase = .loading
        members = members.filter(\.isPerson) // before the first await: an older cache may hold a pet
        phase = await WatchLoadPhase.completing {
            let settings = try? await client.settings()
            off = settings?.on.chores == false
            if off { return }
            day = HouseholdDate.key(timezone: settings?.timezone)
            // A person's own Watch (a kid's paired Watch, or one following its iPhone's person) needn't ask.
            if personId.isEmpty, let mine = try? await client.me().person { personId = mine }
            async let m = client.members()
            async let c = client.chores(on: day)
            (members, chores) = try await (m, c)
            members = members.filter(\.isPerson)
            WatchCache.save(Kept(day: day, timezone: settings?.timezone, members: members, chores: chores), "chores", for: client)
        }
        if phase == .failed && !members.isEmpty { phase = .loaded } // offline: keep showing what's kept
    }
}

// MARK: - Check-in

/// The whole daily check-in on the owner's Watch, one question at a time as TempCheck.step asks:
/// sleep, feelings, today's goal, then in the evening the goal check and "How drained?". Last
/// night's evening questions come first while they're still open (until noon), with a skip.
/// Health data: only with a key that belongs to them; a shared Watch says so. Typing is dictation or Scribble.
struct CheckInView: View {
    let client: KinwallClient
    @State private var person: String?
    @State private var check: TempCheck?
    @State private var lastNight: TempCheck? // last night's, while its evening questions are open
    @State private var phase = WatchLoadPhase.loading
    @State private var shared = false
    @State private var off = false // the family turned check-ins off
    @State private var saveError: String?
    // Feelings and the goal, as they're being answered
    @State private var picked: [String] = []
    @State private var otherFeeling = ""
    @State private var goal = ""
    @State private var helped = ""
    @State private var hindered = ""
    @State private var nextTime = ""

    var body: some View {
        NavigationStack {
            List {
                if off {
                    Text("Check-ins are turned off in Kinwall.").foregroundStyle(.secondary)
                } else if phase == .loading && check == nil {
                    LoadingRow("Loading your check-in…")
                } else if phase == .failed && check == nil {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                } else if shared {
                    Text("Check-in is only on a person's own Watch.").foregroundStyle(.secondary)
                } else if let lastNight, let person, [.followup, .drained].contains(lastNight.step) {
                    step(lastNight, person, date: lastNight.date)
                    Button("Skip last night") { send(person, TempCheckAnswer(lastNightSkipped: true), date: lastNight.date) }.foregroundStyle(.secondary)
                    if let saveError { Text(saveError).font(.footnote).foregroundStyle(.red) }
                } else if let check, let person {
                    step(check, person)
                    if let saveError { Text(saveError).font(.footnote).foregroundStyle(.red) }
                } else {
                    LoadingRow("Loading your check-in…")
                }
            }
            .navigationTitle("Check-in")
        }
        .whenShown(.checkIn) { await load() }
    }

    @ViewBuilder private func step(_ check: TempCheck, _ person: String, date: String? = nil) -> some View {
        let choices = TempCheck.feelingChoices(custom: check.custom ?? [], limit: 8)
        switch check.step {
        case .sleep:
            Section("How did you sleep?") {
                ForEach(TempCheck.sleepAnswers, id: \.key) { a in
                    Button("\(a.emoji) \(a.label)") { send(person, TempCheckAnswer(sleep: a.key)) }
                }
            }
        case .feelings:
            Section("How are you feeling?") {
                ForEach(choices + picked.filter { !choices.contains($0) }, id: \.self) { f in
                    Button {
                        if let i = picked.firstIndex(of: f) { picked.remove(at: i) } else { picked.append(f) }
                    } label: {
                        Label(f.capitalized, systemImage: picked.contains(f) ? "checkmark.circle.fill" : "circle")
                    }
                }
                TextField("Something else", text: $otherFeeling)
                    .onSubmit {
                        let f = otherFeeling.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !f.isEmpty && !picked.contains(f) { picked.append(f) }
                        otherFeeling = ""
                    }
            }
            Button("Done") { send(person, TempCheckAnswer(feelings: picked)) }.disabled(picked.isEmpty)
        case .goal:
            Section("Goal for today?") {
                TextField("A goal", text: $goal)
                Button("Save goal") { send(person, TempCheckAnswer(goal: goal)) }
                    .disabled(goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("No goal today") { send(person, TempCheckAnswer(goalSkipped: true)) }.foregroundStyle(.secondary)
            }
        case .followup:
            Section {
                ForEach(TempCheck.followupAnswers, id: \.key) { a in
                    Button(a.label) { send(person, TempCheckAnswer(followup: .init(outcome: a.key, helped: helped, hindered: hindered, next: nextTime)), date: date) }
                }
            } header: {
                VStack(alignment: .leading) {
                    Text(date == nil ? "Did you finish your goal?" : "Last night: did you finish your goal?")
                    if let g = check.goal { Text(g).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            Section("Notes, if you like") {
                TextField("What helped?", text: $helped)
                TextField("What got in the way?", text: $hindered)
                TextField("Next time…", text: $nextTime)
            }
        case .drained:
            Section(date == nil ? "How drained do you feel?" : "Last night: how drained did you feel?") {
                ForEach(TempCheck.drainedAnswers, id: \.key) { a in
                    Button("\(a.emoji) \(a.label)") { send(person, TempCheckAnswer(drained: a.key), date: date) }
                }
            }
        case .done: Label("Checked in", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .off: Text("Check-in is off for you. A parent turns it on under Temp check in Kinwall.").foregroundStyle(.secondary)
        }
    }

    private func send(_ person: String, _ answer: TempCheckAnswer, date: String? = nil) {
        Task {
            do {
                try await client.answer(person, answer, date: date)
                saveError = nil
                picked = []; goal = ""; helped = ""; hindered = ""; nextTime = ""
                WKHaptic.play(.success)
            } catch {
                saveError = (error as? LocalizedError)?.errorDescription ?? "Kinwall didn't save it."
                WKHaptic.play(.failure)
            }
            await load()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func load() async {
        phase = .loading
        phase = await WatchLoadPhase.completing {
            shared = false
            off = await !client.features().checkIns
            if off { return }
            let me = try await client.me()
            guard let id = me.person else { shared = true; person = nil; check = nil; lastNight = nil; return }
            let loaded = try await client.tempCheck(id)
            lastNight = if let ln = loaded.lastNight, ln.pending { try? await client.tempCheck(id, date: ln.date) } else { nil }
            person = id
            check = loaded
        }
    }
}

// MARK: - Take now

/// Medicines due now, with Taken and Snooze (10 minutes). What the server shares with the Watch's
/// key: a person's own Watch sees their names; a shared one "Medicine". Hidden while none are due.
struct MedsView: View {
    let client: KinwallClient
    @State private var due: DueDoses?
    @State private var members: [Member] = []
    @State private var off = false // medicines off (reminders off, or the Health tracker off)
    @State private var failed = false // Kinwall couldn't be read: never "Nothing due"
    @State private var saving: String? // the dose being marked
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            List {
                if let saveError { Label(saveError, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red) }
                if off {
                    Text("Medicine is turned off in Kinwall.").foregroundStyle(.secondary)
                } else if failed {
                    Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                } else if let due {
                    if due.doses.isEmpty { Text("Nothing due right now").foregroundStyle(.secondary) }
                    ForEach(due.doses) { d in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(members.first { $0.id == d.memberId }.map { "\($0.avatar ?? "") \($0.name)" } ?? "Someone").font(.headline)
                            Text([d.name, d.dose].compactMap { $0 }.joined(separator: " ").isEmpty ? "Medicine" : [d.name, d.dose].compactMap { $0 }.joined(separator: " "))
                                .font(.caption).foregroundStyle(.secondary)
                            if saving == d.id {
                                ProgressView().frame(maxWidth: .infinity)
                            } else {
                                HStack {
                                    Button("Taken") { Task { await mark(d, .taken) } }.tint(.green)
                                    Button("Snooze") { Task { await mark(d, .snooze) } }
                                }
                                .buttonStyle(.bordered).font(.footnote)
                            }
                        }
                    }
                } else {
                    LoadingRow("Checking medicines…")
                }
            }
            .navigationTitle("💊 Take now")
        }
        .whenShown(.medicines) { await load() }
    }

    /// The row shows it's saving, then goes once Kinwall has it; if not, it stays with the reason.
    private func mark(_ d: DueDose, _ action: KinwallClient.DoseAction) async {
        WKHaptic.play(.click)
        saveError = nil
        saving = d.id
        do {
            try await client.mark(d, action)
            WKHaptic.play(.success)
            withAnimation { due = due.map { DueDoses(names: $0.names, doses: $0.doses.filter { $0.id != d.id }) } }
        } catch {
            WKHaptic.play(.failure)
            saveError = WidgetTapNote.failure(error, doing: action == .snooze ? "Snooze" : "Taken")
        }
        saving = nil
        await load()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func load() async {
        async let m = client.members()
        do {
            let d = try await client.dueNow()
            off = d == nil; due = d; failed = false
        } catch { failed = true; off = false; due = nil } // not off: unknown until it reads again
        members = (try? await m) ?? members
    }
}

// MARK: - Lists

/// The family's lists; big rows to tick off while shopping, and dictation to add.
struct ListsView: View {
    let client: KinwallClient
    @State private var state = WatchListsState.loading

    var body: some View {
        NavigationStack {
            List {
                switch state {
                case .off: Text("Lists are turned off in Kinwall.").foregroundStyle(.secondary)
                case .loading: LoadingRow("Loading lists…")
                case .failed: Text("Can't reach Kinwall right now").foregroundStyle(.secondary)
                case .loaded:
                    if state.isEmpty { Text("No lists yet").foregroundStyle(.secondary) }
                }
                ForEach(state.lists) { l in
                    NavigationLink {
                        ListItemsView(client: client, listId: l.id, name: l.name)
                    } label: {
                        HStack {
                            Text("\(l.emoji ?? "📝") \(l.name)").lineLimit(1)
                            Spacer()
                            Text("\(l.openCount)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Lists")
        }
        .whenShown(.lists) { await load() }
    }

    private func load() async {
        if state.isLoading, let kept: [FamilyList] = WatchCache.load("lists", for: client) { state = .loaded(kept) } // last time's, then refreshed
        await WatchListQueue.shared.flush(client)
        if await !client.features().lists { state = .off; return }
        do {
            let lists = try await client.lists()
            state = .loaded(lists)
            WatchCache.save(lists, "lists", for: client)
        } catch { if state.lists.isEmpty { state = .failed } }
    }
}

/// A list's items (or a chore's steps, only the ones for `member` and unassigned, as the server
/// counts them). Ticks and adds go through PendingListChanges, so they work with no signal and
/// are sent once Kinwall is back in reach; the last items seen are kept for opening offline.
struct ListItemsView: View {
    let client: KinwallClient
    let listId: String
    let name: String
    var member: String? = nil
    @State private var items: [ListItem] = []
    @State private var readNumber = 0
    private let queue = WatchListQueue.shared
    private var pending: PendingListChanges { queue.value(for: client) }
    @State private var newItem = ""
    private var addError: String? {
        let reasons = queue.refusals(for: client, in: listId)
        return reasons.isEmpty ? nil : reasons.joined(separator: "\n")
    }

    init(client: KinwallClient, listId: String, name: String, member: String? = nil) {
        self.client = client; self.listId = listId; self.name = name; self.member = member
    }

    var body: some View {
        let shown = pending.applied(to: items, list: listId).filter { member == nil || $0.memberId == nil || $0.memberId == member }
        let top = shown.first { !$0.done }?.id
        List {
            if member == nil {
                TextField("Add an item", text: $newItem) // dictation or Scribble
                    .onSubmit { Task { await add() } }
            }
            if let addError {
                Text(addError).font(.footnote).foregroundStyle(.red)
                Button("Dismiss") { queue.dismissRefusal(for: client, in: listId) }
            }
            ForEach(shown.sorted { !$0.done && $1.done }) { item in
                Button {
                    Task { await toggle(item) }
                } label: {
                    HStack {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle").foregroundStyle(item.done ? .green : .secondary)
                        Text(item.quantity.map { "\(item.title) · \($0)" } ?? item.title).strikethrough(item.done).lineLimit(2)
                    }
                    .padding(.vertical, 4) // big targets for a quick tap in the store
                }
                .disabled(queue.isSending(item: item.id, for: client))
                .primaryTap(item.id == top)
            }
            if pending.changes.contains(where: { $0.listId == listId }) {
                Label("Saved on this Watch. It syncs when Kinwall is back in reach.", systemImage: "icloud.slash").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(name)
        .task { await load() }
        .onChange(of: queue.settledCount(for: client, in: listId)) { _, _ in
            Task { await load(flush: false) }
        }
    }

    private func toggle(_ item: ListItem) async {
        WKHaptic.play(.click)
        queue.setDone(!item.done, item: item.id, in: listId, for: client)
        await sync()
    }

    private func add() async {
        let title = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        newItem = ""
        queue.add(title, to: listId, for: client)
        await sync()
    }

    /// Saves the change on the Watch first, then tries to send everything waiting.
    private func sync() async {
        let refused = await queue.flush(client)
        if !refused.isEmpty { WKHaptic.play(.failure) }
        await load(flush: false)
    }

    private func load(flush: Bool = true) async {
        readNumber += 1
        let read = readNumber
        if flush { await queue.flush(client) }
        guard read == readNumber else { return }
        let cacheKey = "list:\(listId)"
        let detail = try? await client.list(listId)
        // A read started before another page's send must not replace the newer rows afterward.
        guard read == readNumber else { return }
        if let detail {
            items = detail.items
            queue.didRead(listId, for: client)
            UserDefaults.standard.set(try? JSONEncoder().encode(detail.items), forKey: cacheKey)
        } else if items.isEmpty, let data = UserDefaults.standard.data(forKey: cacheKey), let cached = try? JSONDecoder().decode([ListItem].self, from: data) {
            items = cached
        }
    }
}

import WatchKit
enum WKHaptic {
    static func play(_ type: WKHapticType) { WKInterfaceDevice.current().play(type) }
}

extension View {
    /// Double tap (Series 9, Ultra 2 and later, watchOS 11) taps this row: the top chore or list item.
    @ViewBuilder func primaryTap(_ on: Bool) -> some View {
        if on, #available(watchOS 11, *) { handGestureShortcut(.primaryAction) } else { self }
    }
}
