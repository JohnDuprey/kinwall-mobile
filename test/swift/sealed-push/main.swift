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
print("Sealed push checks passed")
