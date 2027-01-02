import Foundation
import Testing
@testable import KinwallKit

struct ShareStayTests {
    private let url = "https://www.vrbo.com/12345"
    private let previewJSON = """
    {
      "kind": "stay", "review": true, "summary": "Add to a trip", "link": "https://ours.example/#/trips",
      "stay": {
        "listing": {
          "name": "Maple Cabin", "kind": "rental", "sourceUrl": "https://www.vrbo.com/12345",
          "resolvedUrl": "https://www.vrbo.com/12345", "sleeps": 4,
          "price": {"amountMinor": 15000, "currency": "USD", "basis": null, "fees": "unknown",
                    "observedOn": "2027-01-01", "context": "As published on the listing."}
        },
        "read": false, "checkIn": "2027-06-10", "checkOut": "2027-06-13", "suggestedTripId": "second",
        "trips": [
          {"id": "first", "title": "City weekend", "revision": 2, "group": null, "already": null},
          {"id": "second", "title": "Springfield trip", "revision": 4,
           "group": {"id": "old", "label": "Springfield"}, "already": {"id": "option", "groupId": "old"}}
        ]
      }
    }
    """

    private func preview(_ json: String) throws -> Share.StayPreview {
        guard case .preview(let preview, _) = Share.stayOutcome(status: 200, data: Data(json.utf8)) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return preview
    }

    @Test func previewAndChoice() throws {
        let preview = try preview(previewJSON)
        var review = Share.StayReview(preview)
        #expect(review.trip?.id == "second")
        #expect(review.trip?.already?.id == "option")
        #expect(review.saveRequest == nil)
        review.tripId = "first"
        review.name = " "
        #expect(review.saveRequest == nil)
        review.name = "  Maple Lodge  "
        let request = try #require(review.saveRequest)
        let body = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        let stay = try #require(body["stay"] as? [String: Any])
        let listing = try #require(stay["listing"] as? [String: Any])
        #expect(body["shareStay"] as? Bool == true)
        #expect(body["save"] as? Bool == true)
        #expect(body["preview"] == nil)
        #expect(stay["tripId"] as? String == "first")
        #expect(stay["revision"] as? Int == 2)
        #expect(stay["groupId"] is NSNull)
        #expect(listing["name"] as? String == "Maple Lodge")
        #expect(listing["sourceUrl"] as? String == url)
        #expect(listing["resolvedUrl"] as? String == url)
        #expect(preview.listing.price?.basis == nil)
        #expect(preview.listing.sleeps == 4)
        #expect(preview.listing.price?.formattedAmount(locale: Locale(identifier: "en_US")) == "$150.00")
    }

    @Test func refreshKeepsTypedNameAndUsesCurrentChoices() throws {
        let initial = try preview(previewJSON)
        var review = Share.StayReview(initial)
        review.name = "Typed by Alex"
        review.tripId = "first"
        let refreshed = try preview(previewJSON.replacingOccurrences(of: "\"id\": \"first\"", with: "\"id\": \"new\""))
        review.refresh(refreshed)
        #expect(review.name == "Typed by Alex")
        #expect(review.trip?.id == "second")
        #expect(review.saveRequest == nil)
        review.refresh(try preview(previewJSON.replacingOccurrences(of: #"(?s)"trips": \[.*?\]"#, with: #""trips": []"#, options: .regularExpression)))
        #expect(review.trip == nil)
        #expect(review.saveRequest == nil)
        #expect(review.name == "Typed by Alex")
    }

    @Test func capabilityAndOlderServer() throws {
        let before = Share.Request(url: url, preview: true)
        let plain = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(before)) as? [String: Any])
        #expect(plain["shareStay"] == nil)
        let preview = Share.Request(url: url, text: "Maple Cabin", preview: true, shareStay: true)
        let enabled = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(preview)) as? [String: Any])
        #expect(enabled["shareStay"] as? Bool == true)
        #expect(enabled["text"] as? String == "Maple Cabin")
        let old = Data(#"{"kind":"recipe","review":true,"summary":"Ready to add","link":"https://ours.example/#/meals","preview":{"title":"Pie","lines":[],"token":"abc"}}"#.utf8)
        guard case .regular(.done(let result)) = Share.stayOutcome(status: 200, data: old) else {
            Issue.record("Expected the existing recipe preview"); return
        }
        #expect(result.preview?.title == "Pie")
        #expect(preview.saving(result).shareStay == nil)
        let failure = Data(#"{"error":"Recipe page answered 403.","summary":"Recipe page answered 403."}"#.utf8)
        #expect(Share.stayOutcome(status: 502, data: failure) == .regular(.failed("Recipe page answered 403.")))
    }

    @Test func conflictAndConcurrentDuplicate() {
        #expect(Share.stayOutcome(status: 409, data: Data(), saving: true) == .changed)
        let saved = Data(#"{"kind":"stay","review":false,"summary":"This listing is already in Springfield trip.","link":"https://ours.example/#/trips","staySaved":{"tripId":"second","groupId":"old","stayId":"option","already":true}}"#.utf8)
        guard case .saved(let receipt, let summary) = Share.stayOutcome(status: 200, data: saved, saving: true) else {
            Issue.record("Expected the existing-stay confirmation"); return
        }
        #expect(receipt.already)
        #expect(summary == "This listing is already in Springfield trip.")
    }
}
