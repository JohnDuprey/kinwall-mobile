import SwiftUI
import KinwallKit

// The Watch app's pages sit in a vertical TabView that builds them all up front, so .task and
// .onAppear run once, not each time a page is scrolled to. The app puts the page on screen in the
// environment, and a page reloads whenever it becomes that page.

extension EnvironmentValues {
    @Entry var watchPage: WatchDestination = .today
}

extension View {
    /// Runs `load` each time `page` is scrolled to (and on launch, if it's the first page).
    func whenShown(_ page: WatchDestination, load: @escaping () async -> Void) -> some View {
        modifier(WhenShown(page: page, load: load))
    }
}

/// A page's first load (nothing kept from last time): a spinner with words, since a bare spinner in
/// a List row can look like an empty row.
struct LoadingRow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().frame(width: 20)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

private struct WhenShown: ViewModifier {
    @Environment(\.watchPage) private var current
    let page: WatchDestination
    let load: () async -> Void
    func body(content: Content) -> some View {
        content.task(id: current == page) { if current == page { await load() } }
    }
}
