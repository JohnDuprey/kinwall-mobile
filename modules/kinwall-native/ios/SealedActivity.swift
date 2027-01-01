import Foundation

private struct LivePayload: Decodable {
    struct APS: Decodable {
        let attributes: KinwallActivityAttributes?
        let state: KinwallActivityAttributes.ContentState
        enum CodingKeys: String, CodingKey { case attributes, state = "content-state" }
    }
    let aps: APS
}

// Apple keeps the neutral attributes fixed. Save the start's real attributes in the
// shared Keychain for later updates that contain only content-state.
extension KinwallActivityAttributes {
    func opened(_ state: ContentState) -> (attributes: Self, state: ContentState) {
        guard kind == "sealed" || state.sealed != nil else { return (self, state) }
        let fallback = (attributes: Self(kind: "sealed", name: "Kinwall"), state: ContentState(title: "Open Kinwall to see this"))
        guard PushStore.liveEnabled else { return fallback }
        do {
            var original = self, current = state
            if let sealed = state.sealed {
                let box = PushBox(v: sealed.v, k: sealed.k, c: sealed.c)
                let key = try PushStore.key(box, live: true)
                guard try key.message(box, redraw: true).type == "liveactivity" else { return fallback }
                let payload = try JSONDecoder().decode(LivePayload.self, from: key.open(box.c)).aps
                current = payload.state
                if let attributes = payload.attributes { original = attributes }
            }
            if kind == "sealed", let id = activity {
                var starts: [String: Self] = (try? PushStore.load("starts")) ?? [:]
                if original.kind != "sealed" {
                    if starts.count >= 32, let oldest = starts.keys.first { starts.removeValue(forKey: oldest) }
                    starts[id] = original
                    try? PushStore.save(starts, "starts")
                } else if let cached = starts[id] { original = cached }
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
