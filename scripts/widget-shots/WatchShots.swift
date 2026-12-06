import SwiftUI
import WidgetKit

// Watch complications at a 46 mm face's sizes, into Documents/shots (rectangular, circular, inline).
private struct ShotFamilyKey: EnvironmentKey { static let defaultValue: WidgetFamily = .accessoryRectangular }
extension EnvironmentValues {
    var shotFamily: WidgetFamily { get { self[ShotFamilyKey.self] } set { self[ShotFamilyKey.self] = newValue } }
}
let sizes: [WidgetFamily: CGSize] = [.accessoryRectangular: CGSize(width: 172, height: 76), .accessoryCircular: CGSize(width: 50, height: 50), .accessoryInline: CGSize(width: 180, height: 22)]

@MainActor func shot<V: View>(_ name: String, _ family: WidgetFamily, @ViewBuilder _ view: () -> V) {
    let dir = URL.documentsDirectory.appending(path: "shots")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let size = sizes[family]!
    let framed = view().environment(\.shotFamily, family).environment(\.widgetRenderingMode, .fullColor)
        .frame(width: size.width, height: size.height)
        .overlay { Rectangle().strokeBorder(.red.opacity(0.5), lineWidth: 0.5) }
        .padding(8).background(.black).environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: framed); r.scale = 2
    guard let img = r.uiImage, let png = img.pngData() else { return }
    let tag = family == .accessoryRectangular ? "rect" : family == .accessoryCircular ? "circ" : "inline"
    try? png.write(to: dir.appending(path: "\(name)-\(tag)-watch.png"))
}

@main struct WatchShotsApp: App {
    var body: some Scene { WindowGroup { Text("Rendering…").task { await render(); exit(0) } } }
    @MainActor func render() async {
        let board = DemoFamily.board()
        let empty = Board(today: board.today, events: [], items: [], chores: [])
        for f: WidgetFamily in [.accessoryRectangular, .accessoryInline] {
            shot("NextEvent", f) { NextEventView(entry: BoardEntry(date: .now, board: board)) }
            shot("NextEvent-empty", f) { NextEventView(entry: BoardEntry(date: .now, board: empty)) }
        }
        for f: WidgetFamily in [.accessoryRectangular, .accessoryCircular, .accessoryInline] {
            shot("MedsDue", f) { MedsDueView(entry: MedsEntry(date: .now, doses: DemoFamily.dueDoses().doses)) }
            shot("MedsDue-none", f) { MedsDueView(entry: MedsEntry(date: .now, doses: [])) }
            shot("MedsDue-unknown", f) { MedsDueView(entry: MedsEntry(date: .now, doses: nil)) }
        }
        for f: WidgetFamily in [.accessoryCircular, .accessoryInline] {
            shot("Groceries", f) { GroceriesView(entry: GroceriesEntry(date: .now, open: 6)) }
            shot("Groceries-off", f) { GroceriesView(entry: GroceriesEntry(date: .now, open: nil, off: true)) }
        }
    }
}
