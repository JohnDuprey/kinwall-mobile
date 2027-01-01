import Foundation

let decoder = JSONDecoder()
for path in CommandLine.arguments.dropFirst() {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let fixture = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let raw = fixture["key"] as! [String: String]
    let key = PushKey(k: raw["k"] ?? "", secret: try binary(raw["privateKey"]!), auth: try binary(raw["auth"]!), created: 0)
    if let record = fixture["c"] as? String {
        let bytes = try key.open(record)
        precondition(String(decoding: bytes, as: UTF8.self) == fixture["expected"] as? String)
        continue
    }
    let box = try decoder.decode(PushBox.self, from: JSONSerialization.data(withJSONObject: fixture["sealed"]!))
    let now = fixture["now"] as! Int
    let message = try? key.message(box, now: now)
    if fixture["outcome"] as? String == "open" {
        let opened = try JSONSerialization.jsonObject(with: key.open(box.c)) as! NSDictionary
        precondition(opened.isEqual(fixture["expected"]!) && message != nil)
    } else { precondition(message == nil) }
}
let sample = PushKey.make()
let alert = try sample.message(sample.challenge())
precondition(alert.urgent)
let live = try sample.message(sample.challenge(live: true))
precondition(live.aps?.state.title == "Test")
// A card redrawn hours later still opens; delivery still expires.
let sent = try sample.challenge(live: true), later = Int(Date().timeIntervalSince1970) + 7200
precondition((try? sample.message(sent, now: later)) == nil)
let redrawn = try sample.message(sent, now: later, redraw: true)
precondition(redrawn.aps?.state.title == "Test")
var ring = PushRing(current: sample)
precondition(!ring.rotate(now: sample.created + 89 * 86400))
precondition(ring.rotate(now: sample.created + 90 * 86400))
let previous = try ring.key(sample.k, now: ring.current.created + 6 * 86400)
precondition(previous.k == sample.k)
precondition((try? ring.key(sample.k, now: ring.current.created + 7 * 86400)) == nil)
// Open server-shaped starts and updates using the production card decoder.
func medicineEnvelope(_ event: String, person: String?) throws -> KinwallActivityAttributes.ContentState {
    var attributes: [String: Any] = [
        "kind": "medication", "name": "Maya's medicine", "activity": "medication:fake:private",
        "endsAt": 850000000, "dose": ["medicationId": "fake", "date": "2027-01-01", "time": "12:00"]
    ]
    attributes["person"] = person
    let payload: [String: Any] = ["v": 1, "id": "fake", "at": 100, "exp": 3600, "type": "liveactivity", "server": "",
        "aps": ["event": event, "attributes": attributes, "content-state": ["title": "Maya", "count": 0, "done": false]]]
    let box = try sample.seal(JSONSerialization.data(withJSONObject: payload))
    var state = KinwallActivityAttributes.ContentState(title: "Kinwall")
    state.sealed = .init(v: box.v, k: box.k, c: box.c)
    return state
}
let neutral = KinwallActivityAttributes(kind: "sealed", name: "Kinwall")
let old = try medicineEnvelope("start", person: nil)
let oldOpened = neutral.opened(old) { PushRing(current: sample) }
precondition(oldOpened.attributes.person == nil && oldOpened.attributes.dose?.medicationId == "fake")
let person = String(repeating: "a", count: 64)
for event in ["start", "update"] {
    var state = try medicineEnvelope(event, person: person)
    state.status = "Saving…"
    state.busy = true
    let card = neutral.opened(state) { PushRing(current: sample) }
    precondition(card.attributes.person == person && card.attributes.dose == oldOpened.attributes.dose)
    precondition(card.state.title == "Maya" && card.state.status == "Saving…" && card.state.busy == true)
}
let local = try oldOpened.attributes.sealedMedicine(oldOpened.state, using: sample)
precondition(local.title == "Kinwall" && local.sealed != nil)
let localOpened = neutral.opened(local) { PushRing(current: sample) }
precondition(localOpened.attributes.dose == oldOpened.attributes.dose && localOpened.state.title == "Maya")
let keyless = neutral.opened(local) { nil }
precondition(keyless.attributes.dose == nil && keyless.state.title == KinwallActivityAttributes.closedTitle)
// The app's sweep ends only a card whose dose was saved, not one still saving or that failed.
typealias State = KinwallActivityAttributes.ContentState
precondition(State(title: "Maya", status: State.taken, busy: true).saysTaken)
for status in [nil, "Saving…", "Snoozing…", "Taken didn't save. Can't reach Kinwall right now."] {
    precondition(!State(title: "Maya", status: status, busy: status == nil ? nil : true).saysTaken)
}
print("Sealed push checks passed")
