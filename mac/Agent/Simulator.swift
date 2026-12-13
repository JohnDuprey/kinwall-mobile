import AppKit
import SwiftUI

final class SimulatorModel: ObservableObject {
    @Published var script = SimulationScript()
    @Published var banner = "Open another app to try the lock, or choose Show shield."
    @Published var appPicker: AllowedAppsRequest?
    var changed: (() -> Void)?
    var showShield: (() -> Void)?
    var end: (() -> Void)?
    func select(_ scenario: SimulationScript.Scenario) {
        script.select(scenario)
        banner = scenario == .bonus ? "15 minutes of bonus Free time added." : scenario.label
        changed?()
    }
    func editApps() {
        appPicker = .init(title: "Allowed apps for Maya", home: NSHomeDirectory(), selected: script.allowlist,
                          copySources: [.init(name: "Leo", ids: ["com.apple.Preview"])])
    }
    func saveApps(_ ids: [String]) {
        script.allowlist = ids; appPicker = nil; changed?()
    }

}

struct SimulatorView: View {
    @ObservedObject var model: SimulatorModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Simulator").font(.title2.bold())
                Text("Try Maya's Free time on this Mac. Only apps in your own session can hide; your documents stay open.")
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Scenario", selection: Binding(get: { model.script.scenario }, set: { model.select($0) })) {
                    ForEach(SimulationScript.Scenario.allCases) { Text($0.label).tag($0) }
                }
                Picker("Countdown speed", selection: $model.script.speed) {
                    Text("1×").tag(1); Text("10×").tag(10); Text("60×").tag(60)
                }.pickerStyle(.segmented)
                Text("\(model.script.state.title)").font(.title3.bold()).monospacedDigit()
                Text(model.script.state.detail).foregroundStyle(.secondary)
                Label(model.banner, systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.updatesFrequently)
                Divider()
                Text("Allowed apps").font(.headline)
                Text("Finder, System Settings, Kinwall and this helper always stay available. Choose any other apps to keep available here.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                AllowedAppsSummary(ids: model.script.allowlist)
                Button("Edit allowed apps…") { model.editApps() }
                HStack {
                    Button("Show shield") { model.showShield?() }.disabled(!model.script.state.locked)
                    Spacer()
                    Button("End simulation") { model.end?() }.keyboardShortcut("q", modifiers: [.command, .option])
                }
                Text("On the shield, press Esc or ⌘⌥Q to end and restore hidden apps. At 60×, one minute passes each second. Choose a warning to try it immediately.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(24)
        }.frame(minWidth: 500, minHeight: 620).background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $model.appPicker) { request in
            AllowedAppsPicker(request: request, save: model.saveApps, cancel: { model.appPicker = nil })
        }
    }
}
