import Foundation

private struct LivePayload: Codable {
    struct APS: Codable {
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
    static let localMedicine = "local-medicine"

    /// Use the same envelope for a foreground card so its labels and dose never enter
    /// ActivityKit's fixed attributes or unprotected content.
    func sealedMedicine(_ state: ContentState, using key: PushKey) throws -> ContentState {
        struct Message: Encodable {
            let v = 1, id = UUID().uuidString, type = "liveactivity", server = ""
            let at: Int, exp: Int
            let aps: LivePayload.APS
        }
        let now = Int(Date().timeIntervalSince1970)
        let box = try key.seal(JSONEncoder().encode(Message(at: now, exp: now + 3600, aps: .init(attributes: self, state: state))))
        var neutral = ContentState(title: "Kinwall")
        neutral.sealed = .init(v: box.v, k: box.k, c: box.c)
        neutral.status = state.status
        neutral.statusUntil = state.statusUntil
        return neutral
    }

    public func opened(_ state: ContentState) -> (attributes: Self, state: ContentState) {
        opened(state, ring: PushStore.liveRing)
    }

    func opened(_ state: ContentState, ring: () throws -> PushRing?) -> (attributes: Self, state: ContentState) {
        guard kind == "sealed" || state.sealed != nil else { return (self, state) }
        let fallback = (attributes: Self(kind: "sealed", name: "Kinwall"), state: ContentState(title: Self.closedTitle))
        guard PushStore.liveEnabled else { return fallback }
        do {
            var original = self, current = state
            if let sealed = state.sealed {
                let box = PushBox(v: sealed.v, k: sealed.k, c: sealed.c)
                guard let stored = try ring() else { return fallback }
                let key = try stored.key(box.k)
                guard try key.message(box, redraw: true).type == "liveactivity" else { return fallback }
                let payload = try JSONDecoder().decode(LivePayload.self, from: key.open(box.c)).aps
                current = payload.state
                // A button's own line and busy mark, set on this phone beside the sealed block.
                current.status = state.status
                current.statusUntil = state.statusUntil
                current.busy = state.busy
                // A card the app started keeps its own attributes (and the family's colors).
                if kind == "sealed", let attributes = payload.attributes { original = attributes }
                // A formerly local single card can be adopted by a sealed server update.
                if kind == "medication", let person = payload.attributes?.person { original.person = person }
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
