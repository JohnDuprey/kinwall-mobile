import SwiftUI

/// One timer on the Timers page, laid out like its Live Activity: what it is, the countdown big
/// under it, and one round button beside them. Running: `end`; paused: `left`; rung: neither.
struct TimerRow: View {
    struct Action { let label: String; let systemImage: String; let tint: Color; let run: () -> Void }
    let name: String
    var detail: String? = nil
    var end: Date? = nil
    var left: TimeInterval? = nil
    var action: Action? = nil

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.headline).lineLimit(2)
                Group {
                    if let left {
                        Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond))).foregroundStyle(.secondary)
                    } else if let end, end > .now {
                        Text(timerInterval: Date.now...end, countsDown: true).foregroundStyle(Color.kinwallAccent)
                    } else {
                        Text("Time's up").foregroundStyle(Color.kinwallAccent)
                    }
                }
                .font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if let detail, !detail.isEmpty { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                // Drawn here, not .bordered: watchOS's bordered buttons won't go below a wide minimum.
                Button(action: action.run) {
                    Image(systemName: action.systemImage).font(.body.weight(.semibold)).foregroundStyle(action.tint)
                        .frame(width: 40, height: 40).background(Circle().fill(action.tint.opacity(0.25)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action.label)
            }
        }
        .padding(.vertical, 2)
    }
}

extension Color {
    /// The Watch app's accent: the Live Activities' blue on dark (ActivityTheme.accentOnDark in
    /// targets/widgets/LiveActivities.swift), so a timer looks the same in the app and the Smart Stack.
    static let kinwallAccent = Color(red: 0x6C / 255, green: 0xB4 / 255, blue: 0xEE / 255)
}
