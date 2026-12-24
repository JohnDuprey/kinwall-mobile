import Foundation
typealias State = KinwallActivityAttributes.ContentState
@main struct Checks {
 static func main() {
  let t = Date(timeIntervalSince1970: 1_000_000)
  var failed = State(title: "Milk", itemId: "i1", status: "Got it didn't save. Can't reach Kinwall right now, so try again.")
  failed.statusUntil = t.addingTimeInterval(State.failureFor)
  let page = State(title: "Milk", itemId: "i1") // the page's own update, 2 s after the button's wake
  let kept = page.keepingFailure(of: failed, at: t.addingTimeInterval(2))
  precondition(kept.status == failed.status && kept.statusUntil == failed.statusUntil, "the reason outlasts the page's next update")
  precondition(page.keepingFailure(of: failed, at: t.addingTimeInterval(State.failureFor)).status == nil, "gone once its time is up")
  precondition(State(title: "Eggs", itemId: "i2").keepingFailure(of: failed, at: t.addingTimeInterval(2)).status == nil, "another item: not kept")
  let saying = State(title: "Milk", itemId: "i1", status: "✓ Got Milk")
  precondition(saying.keepingFailure(of: failed, at: t.addingTimeInterval(2)).status == "✓ Got Milk", "a newer line wins")
  let done = State(title: "Milk", itemId: "i1", status: "✓ Got Milk") // a done line has no statusUntil
  precondition(page.keepingFailure(of: done, at: t.addingTimeInterval(1)).status == nil, "a done line isn't kept")
  precondition(page.keepingFailure(of: nil, at: t).status == nil)
  print("activity failure line checks passed")
 }
}
