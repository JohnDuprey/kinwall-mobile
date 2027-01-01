import Foundation

private struct LivePayload: Decodable {
    struct APS: Decodable {
        let attributes: KinwallActivityAttributes?
        let state: KinwallActivityAttributes.ContentState
        enum CodingKeys: String, CodingKey { case attributes, state = "content-state" }
    }
    let aps: APS
}

// Apple keeps the neutral attributes fixed, so the server seals the card's real attributes into
// every start, update and end. Nothing is saved while drawing. Without them, only the title shows.
extension KinwallActivityAttributes {
    static let closedTitle = "Open Kinwall to see this"
    public func opened(_ state: ContentState) -> (attributes: Self, state: ContentState) {
        guard kind == "sealed" || state.sealed != nil else { return (self, state) }
        let fallback = (attributes: Self(kind: "sealed", name: "Kinwall"), state: ContentState(title: Self.closedTitle))
        guard PushStore.liveEnabled else { return fallback }
        do {
            var original = self, current = state
            if let sealed = state.sealed {
                let box = PushBox(v: sealed.v, k: sealed.k, c: sealed.c)
                let key = try PushStore.key(box, live: true)
                guard try key.message(box, redraw: true).type == "liveactivity" else { return fallback }
                let payload = try JSONDecoder().decode(LivePayload.self, from: key.open(box.c)).aps
                current = payload.state
                // A button's own line and busy mark, set on this phone beside the sealed block.
                current.status = state.status
                current.statusUntil = state.statusUntil
                current.busy = state.busy
                // A card the app started keeps its own attributes (and the family's colors).
                if kind == "sealed", let attributes = payload.attributes { original = attributes }
            }
            if original.kind == "sealed" {
                // Updates carry a display title even when the start's kind and actions are unavailable.
                guard state.sealed != nil, !current.title.isEmpty else { return fallback }
                return (fallback.attributes, current)
            }
            return (original, current)
        } catch { return fallback }
    }
}
