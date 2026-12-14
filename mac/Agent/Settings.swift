import AppKit
import SwiftUI

final class SettingsModel: ObservableObject {
    let client: ServiceClient
    @Published var appPicker: AllowedAppsRequest?
    @Published var pickerUID: UInt32?
    @Published var accounts: [LocalAccount] = []
    @Published var mappings: [AccountMapping] = []
    @Published var server = ""
    @Published var message = ""
    @Published var code = ""
    @Published var busy = false
    @Published var selected: UInt32?
    var polling: Timer?
    let shield = ShieldController()
    init(client: ServiceClient) { self.client = client; load() }
    func perform(_ command: Command, completion: ((Response) -> Void)? = nil) {
        busy = true
        client.call(command) { [weak self] response in
            guard let self else { return }; self.busy = false
            if let error = response.error { self.message = error; self.polling?.invalidate(); self.polling = nil }
            else { if let message = response.message { self.message = message }; completion?(response) }
        }
    }
    func load() {
        perform(.init(operation: "list")) { [weak self] response in
            self?.accounts = response.accounts ?? []; self?.mappings = response.mappings ?? []
        }
    }
    func pair(_ uid: UInt32) {
        polling?.invalidate(); selected = uid
        perform(.init(operation: "begin", uid: uid, server: server)) { [weak self] response in
            guard let self else { return }; self.code = response.code ?? ""
            self.polling = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                guard let self, !self.busy else { return }
                self.perform(.init(operation: "poll", uid: uid)) { response in
                    if response.code == nil { self.polling?.invalidate(); self.polling = nil; self.code = ""; self.load() }
                }
            }
        }
    }
    func chooseApps(_ mapping: AccountMapping) {
        let account = accounts.first { $0.uid == mapping.uid }
        pickerUID = mapping.uid
        appPicker = AllowedAppsRequest(title: "Allowed apps for \(account?.realName ?? "this child")",
            home: account.flatMap { NSHomeDirectoryForUser($0.name) }, selected: mapping.allowlist,
            copySources: mappings.filter { other in other.uid != mapping.uid && accounts.contains { $0.uid == other.uid && !$0.admin } }.map { other in
                .init(name: accounts.first { $0.uid == other.uid }?.realName ?? "another child", ids: other.allowlist)
            })
    }
    func saveApps(_ ids: [String]) {
        guard let uid = pickerUID else { return }
        appPicker = nil; pickerUID = nil
        perform(.init(operation: "allowlist", uid: uid, allowlist: ids)) { [weak self] _ in self?.load() }
    }
    /// Shows the shield on every display, as the child sees it. Hides, enforces and sends nothing.
    func preview(_ mapping: AccountMapping?, scenario: SimulationScript.Scenario? = nil) {
        guard let mapping else { showPreview(nil, scenario: scenario, allowlist: []); return }
        client.call(.init(operation: "preview", uid: mapping.uid)) { [weak self] response in
            self?.showPreview(response.state, scenario: scenario, allowlist: mapping.allowlist)
        }
    }
    func showPreview(_ live: SessionState?, scenario: SimulationScript.Scenario?, allowlist: [String]) {
        let state = ShieldPreview.state(scenario ?? ShieldPreview.scenario(live) ?? .chores, live: live, allowlist: allowlist)
        shield.show(state, openFinder: {}, openAllowedApp: { _ in },
                    closePreview: { [weak self] in self?.shield.hide() }, openKinwall: {})
    }
    func unpair(_ mapping: AccountMapping) {
        let alert = NSAlert(); alert.messageText = "Unpair this account?"
        alert.informativeText = "Kinwall will stop managing this Mac account and revoke its paired device key."
        alert.addButton(withTitle: "Unpair"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform(.init(operation: "unpair", uid: mapping.uid)) { [weak self] _ in self?.load() }
    }
    func uninstall() {
        let alert = NSAlert(); alert.alertStyle = .critical; alert.messageText = "Uninstall Kinwall Helper?"
        alert.informativeText = "Every paired child account is unpaired and its device key is revoked in Kinwall. If Kinwall can't be reached, the keys stay listed in Kinwall Settings → Family for you to remove later.\n\nThe helper app, its background service, its saved settings and keys are removed from this Mac, and Free time stops being enforced for every account."
        alert.addButton(withTitle: "Uninstall"); alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform(.init(operation: "uninstall")) { response in
            let done = NSAlert(); done.messageText = "Kinwall Helper was removed"
            done.informativeText = response.message ?? ""
            done.runModal(); NSApp.terminate(nil)
        }
    }
}
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Free time on this Mac").font(.title2.bold())
            Text("Pair each child's standard Mac account as their own kid device. Manage chores and schedules in Kinwall.").fixedSize(horizontal: false, vertical: true)
            TextField("Kinwall server address", text: $model.server).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(model.mappings.filter { mapping in !model.accounts.contains { $0.uid == mapping.uid } }, id: \.uid) { mapping in
                        Text("Removed Mac account (\(mapping.uid))").font(.headline)
                        Button("Unpair removed account…", role: .destructive) { model.unpair(mapping) }
                        Divider()
                    }
                    ForEach(model.accounts, id: \.uid) { account in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(account.realName) (\(account.name))").font(.headline)
                            if let mapping = model.mappings.first(where: { $0.uid == account.uid }) {
                                Text(account.admin ? "Excluded: this account is now an administrator." : "Paired · \(mapping.server)")
                                if !account.admin {
                                    AllowedAppsSummary(ids: mapping.allowlist)
                                    Button("Edit allowed apps…") { model.chooseApps(mapping) }
                                    Button("Use essential apps only") {
                                        model.perform(.init(operation: "allowlist", uid: mapping.uid, allowlist: [])) { _ in model.load() }
                                    }
                                    PreviewButton { model.preview(mapping, scenario: $0) }
                                }
                                Button("Unpair account…", role: .destructive) { model.unpair(mapping) }
                            } else if account.admin {
                                Text("Administrator · not managed").foregroundStyle(.secondary)
                            } else {
                                Button("Pair account") { model.pair(account.uid) }.disabled(!model.code.isEmpty)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }
            }
            if !model.code.isEmpty { Text(model.code).font(.system(size: 32, weight: .semibold, design: .monospaced)).textSelection(.enabled) }
            if !model.message.isEmpty { Text(model.message).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.updatesFrequently) }
            if model.busy { ProgressView().controlSize(.small) }
            Text("Finder, System Settings, Kinwall and this helper always stay available. Allowed apps stay on this Mac; they are never uploaded.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Refresh accounts") { model.load() }
                if !model.accounts.contains(where: { account in !account.admin && model.mappings.contains { $0.uid == account.uid } }) {
                    PreviewButton { model.preview(nil, scenario: $0) }
                }
                Spacer()
                // Only closes this window. The service keeps enforcing Free time.
                Button("Quit Kinwall Helper") { NSApp.terminate(nil) }
                    .help("Closes settings. Children's Free time stays on.")
            }
            Divider()
            HStack {
                Text("Quitting closes settings only. Children's Free time stays on.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Uninstall Kinwall Helper…", role: .destructive) { model.uninstall() }.foregroundStyle(.red)
            }
        }.padding(24).frame(minWidth: 540, minHeight: 600).disabled(model.busy)
        .sheet(item: $model.appPicker) { request in
            AllowedAppsPicker(request: request, save: model.saveApps, cancel: { model.appPicker = nil; model.pickerUID = nil })
        }
    }
}
/// Click for what the child sees now; the menu shows each message with sample chores.
struct PreviewButton: View {
    let preview: (SimulationScript.Scenario?) -> Void
    var body: some View {
        Menu("Preview lock screen") {
            ForEach(ShieldPreview.scenarios) { scenario in Button(scenario.label) { preview(scenario) } }
        } primaryAction: { preview(nil) }.fixedSize()
    }
}
