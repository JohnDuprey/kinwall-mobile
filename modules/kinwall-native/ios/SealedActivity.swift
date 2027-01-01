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
// TEST BRANCH ONLY: the card says why it stayed closed. Codes only, never keys, ids, names or text.
// N1 no encrypted part · F1 app group missing · F2 key file missing · F3 <n> not readable ·
// F4 not a key ring · K3 different key id · D1 decryption failed · M1 type · M2 size · M3 time ·
// R1 details not readable · S1 start details missing.
private struct Stopped: Error { let code: String }

private struct Header: Decodable { let v, at, exp: Int; let type: String }

private func unsealed(_ box: PushBox) throws -> Data {
    let stored: PushRing?
    do { stored = try PushStore.liveRing() }
    catch PushError.noGroup { throw Stopped(code: "F1") }
    catch PushError.unreadable(let number) { throw Stopped(code: "F3 \(number)") }
    catch { throw Stopped(code: "F4") }
    guard let ring = stored else { throw Stopped(code: "F2") }
    guard let key = try? ring.key(box.k) else { throw Stopped(code: "K3") }
    guard let data = try? key.open(box.c) else { throw Stopped(code: "D1") }
    // The same checks as before; only a refusal is looked at again to name it.
    if box.v == 1, let message = try? key.message(box, redraw: true), message.type == "liveactivity" { return data }
    guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Stopped(code: "R1") }
    if box.v != 1 || header.v != 1 || header.type != "liveactivity" { throw Stopped(code: "M1") }
    if ![512, 1024, 2048].contains(data.count) { throw Stopped(code: "M2") }
    if header.exp <= header.at { throw Stopped(code: "M3") }
    throw Stopped(code: "R1")
}

// Apple keeps the neutral attributes fixed, so the server seals the card's real attributes into
// every start, update and end. Nothing is saved while drawing. Without them, only the title shows.
extension KinwallActivityAttributes {
    static let closedTitle = "Open Kinwall to see this"
    public func opened(_ state: ContentState) -> (attributes: Self, state: ContentState) {
        guard kind == "sealed" || state.sealed != nil else {
            // The server's neutral update for a card the app started, with nothing sealed in it.
            var bare = state
            if state.title == "Kinwall", state.detail == nil, state.date == nil { bare.status = "Code N1" }
            return (self, bare)
        }
        func closed(_ code: String?) -> (attributes: Self, state: ContentState) {
            (Self(kind: "sealed", name: "Kinwall"), ContentState(title: Self.closedTitle, status: code.map { "Code " + $0 }))
        }
        guard PushStore.liveEnabled else { return closed(nil) }
        do {
            var original = self, current = state
            if let sealed = state.sealed {
                let data = try unsealed(PushBox(v: sealed.v, k: sealed.k, c: sealed.c))
                let payload = try JSONDecoder().decode(LivePayload.self, from: data).aps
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
                guard state.sealed != nil else { return closed("N1") }
                guard !current.title.isEmpty else { return closed("S1") }
                current.status = "Code S1"
                return (Self(kind: "sealed", name: "Kinwall"), current)
            }
            return (original, current)
        } catch let stopped as Stopped { return closed(stopped.code) }
        catch { return closed("R1") }
    }
}
