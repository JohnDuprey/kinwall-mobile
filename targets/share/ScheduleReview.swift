import KinwallKit
import SwiftUI

/// A schedule the share sheet read (ShareViewController.checkSchedule, docs/share-ai-contract.md):
/// each event Kinwall read with a switch, on by default, and the calendar to add them to. Add saves
/// the switched-on ones one at a time (POST api/share with save); one that fails stays, switched on,
/// with Kinwall's reason under it, and the rest are saved.
struct ScheduleReview: View {
  let title: String
  let guessed: Bool
  let calendars: [Share.FamilyCalendar]
  let save: (Share.EventDraft, String) async -> Share.Outcome
  /// All switched-on rows saved: how many, of how many, and the first one saved.
  let finished: (Int, Int, Share.Result) -> Void
  let notSchedule: () -> Void
  let cancel: () -> Void

  struct Row: Identifiable {
    let id: Int
    let draft: Share.EventDraft
    var on = true, saved = false
    var error: String?
  }
  @State private var rows: [Row]
  @State private var calendarId: String
  @State private var working = false
  @State private var added = 0
  @State private var first: Share.Result?

  init(title: String, guessed: Bool, drafts: [Share.EventDraft], calendars: [Share.FamilyCalendar], save: @escaping (Share.EventDraft, String) async -> Share.Outcome,
       finished: @escaping (Int, Int, Share.Result) -> Void, notSchedule: @escaping () -> Void, cancel: @escaping () -> Void) {
    self.title = title; self.guessed = guessed; self.calendars = calendars; self.save = save
    self.finished = finished; self.notSchedule = notSchedule; self.cancel = cancel
    _rows = State(initialValue: drafts.enumerated().map { Row(id: $0.offset, draft: $0.element) })
    _calendarId = State(initialValue: calendars.first?.id ?? "")
  }

  private var toAdd: Int { rows.filter { $0.on && !$0.saved }.count }

  var body: some View {
    NavigationStack {
      List($rows) { $row in
        VStack(alignment: .leading, spacing: 2) {
          Toggle(isOn: $row.on) {
            VStack(alignment: .leading) {
              Text(row.draft.title ?? "Event")
              Text(when(row.draft)).font(.subheadline).foregroundStyle(.secondary)
            }
          }
          .disabled(row.saved || working)
          if row.saved { Label("Added", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
          if let error = row.error { Text(error).font(.caption).foregroundStyle(.red) }
        }
      }
      .safeAreaInset(edge: .bottom) { buttons }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button(action: cancel) { Image(systemName: "xmark") }.accessibilityLabel("Cancel").disabled(working)
        }
      }
    }
  }

  private var buttons: some View {
    VStack(spacing: 4) {
      HStack {
        Text("Calendar").foregroundStyle(.secondary)
        Spacer()
        Picker("Calendar", selection: $calendarId) { ForEach(calendars) { Text($0.name).tag($0.id) } }.pickerStyle(.menu)
      }
      .frame(minHeight: 44)
      Button { Task { await addAll() } } label: {
        Group { if working { ProgressView() } else { Text("Add \(toAdd) to calendar").bold() } }.frame(maxWidth: .infinity, minHeight: 44)
      }
      .buttonStyle(.borderedProminent)
      .tint(.kinwallAction)
      .foregroundStyle(.white)
      .disabled(working || toAdd == 0)
      if guessed { Button(action: notSchedule) { Text(Share.notLabel(.schedule)).frame(maxWidth: .infinity, minHeight: 44) }.disabled(working) }
    }
    .padding(.horizontal)
    .padding(.vertical, 8)
    .background(.bar)
  }

  private func addAll() async {
    working = true
    for i in rows.indices where rows[i].on && !rows[i].saved {
      switch await save(rows[i].draft, calendarId) {
      case .done(let r): rows[i].saved = true; rows[i].error = nil; added += 1; if first == nil { first = r }
      case .failed(let message): rows[i].error = message
      }
    }
    working = false
    if toAdd == 0, let first { finished(added, rows.count, first) }
  }

  /// "Sat, May 9 · 10:00 AM" on the household's clock; the day alone when it's all day.
  private func when(_ d: Share.EventDraft) -> String {
    guard let at = Share.pickerDate(d.date, d.time ?? "00:00") else { return "" }
    var day = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
    day.timeZone = Share.utc
    var time = Date.FormatStyle(date: .omitted, time: .shortened)
    time.timeZone = Share.utc
    return d.time == nil ? at.formatted(day) : "\(at.formatted(day)) · \(at.formatted(time))"
  }
}
