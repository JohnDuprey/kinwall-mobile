import AppKit
import SwiftUI

struct AllowedAppsRequest: Identifiable {
    struct CopySource: Identifiable {
        var name: String
        var ids: [String]
        var id = UUID()
    }
    var id = UUID()
    var title: String
    var home: String?
    var selected: [String]
    var copySources: [CopySource] = []
}

enum InstalledApps {
    static func entry(at url: URL) -> InstalledApp? {
        guard url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        return .init(identifier: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), path: url.path)
    }
    static func resolve(_ identifier: String) -> InstalledApp {
        let url = identifier == "family.kinwall.mac.helper" ? Bundle.main.bundleURL : NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
        if let url, let entry = entry(at: url) { return entry }
        let name = ["com.apple.finder": "Finder", "com.apple.systempreferences": "System Settings", "family.kinwall.app": "Kinwall", "family.kinwall.mac.helper": "Kinwall Helper"][identifier]
        return .init(identifier: identifier, name: name ?? "Unavailable app (\(identifier))", path: nil)
    }
    static func scan(home: String?) -> [InstalledApp] {
        let lists = AppCatalog.searchRoots(home: home).map { root -> [InstalledApp] in
            guard let paths = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
            return paths.compactMap { ($0 as? URL).flatMap(entry) }
        }
        return AppCatalog.merge(lists)
    }
    static func icon(_ app: InstalledApp) -> NSImage {
        app.path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }
}

struct AllowedAppsSummary: View {
    let ids: [String]
    var body: some View {
        let apps = AppCatalog.merge([ids.filter { !AppPermission.always.contains($0) }.map(InstalledApps.resolve)])
        VStack(alignment: .leading, spacing: 6) {
            if apps.isEmpty { Text("Essential apps only").foregroundStyle(.secondary) }
            ForEach(Array(apps.prefix(4))) { app in
                HStack(spacing: 8) {
                    Image(nsImage: InstalledApps.icon(app)).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                    Text(app.name)
                }
            }
            if apps.count > 4 { Text("+\(apps.count - 4) more").foregroundStyle(.secondary) }
        }
    }
}

struct AllowedAppsPicker: View {
    let request: AllowedAppsRequest
    let save: ([String]) -> Void
    let cancel: () -> Void
    @State private var selection: AppSelection
    @State private var catalog: [InstalledApp]
    @State private var search = ""
    init(request: AllowedAppsRequest, catalog: [InstalledApp]? = nil, save: @escaping ([String]) -> Void, cancel: @escaping () -> Void) {
        self.request = request; self.save = save; self.cancel = cancel
        _selection = State(initialValue: AppSelection(ids: request.selected))
        _catalog = State(initialValue: AppCatalog.merge([catalog ?? InstalledApps.scan(home: request.home), request.selected.map(InstalledApps.resolve)]))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(request.title).font(.title2.bold())
            Text("Choose apps to keep available while Free time is locked. Changes stay on this Mac.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Search apps", text: $search).textFieldStyle(.roundedBorder).accessibilityLabel("Search apps")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Always available").font(.headline)
                    ForEach(AppCatalog.essentials.map(InstalledApps.resolve)) { app in row(app, always: true) }
                    Divider()
                    let apps = AppCatalog.merge([catalog], search: search).filter { !AppPermission.always.contains($0.identifier) }
                    let suggested = apps.filter { AppCatalog.suggested.contains($0.identifier) }
                    if !suggested.isEmpty {
                        Text("Suggested").font(.headline)
                        ForEach(suggested) { app in row(app) }
                        Divider()
                    }
                    Text("Installed apps").font(.headline)
                    ForEach(apps.filter { !AppCatalog.suggested.contains($0.identifier) }) { app in row(app) }
                    if apps.isEmpty { Text("No apps match your search. Try another name or add an app below.").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
            }
            Text("\(selection.ids.count) selected, plus always available apps").font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Add other app…", action: addOther)
                if !request.copySources.isEmpty {
                    Menu("Copy from…") {
                        ForEach(request.copySources) { source in
                            Button("Copy from \(source.name)") {
                                selection.copy(from: source.ids)
                                catalog = AppCatalog.merge([catalog, source.ids.map(InstalledApps.resolve)])
                            }
                        }
                    }
                }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(selection.saved) }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 600, height: 650).background(Color(nsColor: .windowBackgroundColor))
    }
    @ViewBuilder func row(_ app: InstalledApp, always: Bool = false) -> some View {
        if always {
            HStack(spacing: 10) {
                Toggle(app.name, isOn: .constant(true)).labelsHidden().toggleStyle(.checkbox).disabled(true).accessibilityLabel(app.name)
                appLabel(app)
            }
        } else {
            Toggle(isOn: Binding(get: { selection.ids.contains(app.identifier) }, set: { _ in selection.toggle(app.identifier) })) {
                appLabel(app)
            }.toggleStyle(.checkbox)
        }
    }
    func appLabel(_ app: InstalledApp) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: InstalledApps.icon(app)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            Text(app.name)
            if app.path == nil && !AppPermission.always.contains(app.identifier) { Text("Not installed").font(.callout).foregroundStyle(.secondary) }
        }.frame(minHeight: 32)
    }
    func addOther() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Add apps to the current selection. Existing choices stay selected."
        panel.begin { response in
            guard response == .OK else { return }
            let apps = panel.urls.compactMap(InstalledApps.entry)
            catalog = AppCatalog.merge([catalog, apps]); selection.add(apps)
        }
    }
}
