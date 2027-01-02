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
          {"id": "first", "title": "City weekend", "revision": 2, "startDate": "2027-06-10",
           "endDate": "2027-06-13", "group": null, "already": null},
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

    @Test func staleSavesRefreshChoicesAndKeepTypedName() throws {
        let initial = try preview(previewJSON)
        var review = Share.StayReview(initial)
        #expect(!review.hasEditedName)
        review.name = "Typed by Alex"
        #expect(review.hasEditedName)
        review.tripId = "first"
        #expect(Share.stayOutcome(status: 409, data: Data(), saving: true) == .tripChanged(.changed))
        review.refresh(try preview(previewJSON.replacingOccurrences(of: "\"revision\": 2", with: "\"revision\": 3")))
        #expect(review.trip?.id == "first")
        #expect(review.saveRequest?.stay?.revision == 3)
        #expect(review.name == "Typed by Alex")

        let deleted = Data(#"{"error":"Trip not found.","summary":"Trip not found."}"#.utf8)
        #expect(Share.stayOutcome(status: 404, data: deleted, saving: true) == .tripChanged(.deleted))
        #expect(Share.stayOutcome(status: 404, data: deleted) == .regular(.failed("Trip not found.")))
        let refreshed = try preview(previewJSON
            .replacingOccurrences(of: "\"id\": \"first\"", with: "\"id\": \"new\"")
            .replacingOccurrences(of: "\"suggestedTripId\": \"second\"", with: "\"suggestedTripId\": \"new\""))
        review.refresh(refreshed)
        #expect(review.name == "Typed by Alex")
        #expect(review.trip?.id == "new")
        #expect(review.saveRequest?.stay?.listing.name == "Typed by Alex")
        review.refresh(try preview(previewJSON.replacingOccurrences(of: #"(?s)"trips": \[.*?\]"#, with: #""trips": []"#, options: .regularExpression)))
        #expect(review.trip == nil)
        #expect(review.saveRequest == nil)
        #expect(review.name == "Typed by Alex")
    }

    @Test func listingLinkInsideSharedMessage() {
        let shared = "Check out this place in New England I found on Vrbo. https://vrbo.onelink.me/ItNz/mqau43q5 ."
        #expect(Share.onlyLink(shared) == nil)
        #expect(Share.listingLink(in: shared)?.absoluteString == "https://vrbo.onelink.me/ItNz/mqau43q5")
        #expect(Share.listingLink(in: "Look: https://www.airbnb.com/rooms/123456")?.host == "www.airbnb.com")
        #expect(Share.listingLink(in: "Party Saturday, details at https://example.org/party") == nil)
        #expect(Share.listingLink(in: "See https://notvrbo.com/1234567 and https://vrbo.com.example.org/1234567") == nil)
        #expect(Share.listingLink(in: "See https://someone@vrbo.com/1234567") == nil)
    }

    @Test func tripChangeNotices() {
        #expect(Share.StayTripChange.deleted.notice(hasTrip: true) == "That trip was deleted. Check the trip below before adding.")
        #expect(Share.StayTripChange.changed.notice(hasTrip: true) == "The trip changed. Check the trip and stay group before adding.")
        #expect(Share.StayTripChange.deleted.notice(hasTrip: false) == nil)
    }

    @Test func uneditedNameFollowsRefresh() throws {
        var review = Share.StayReview(try preview(previewJSON))
        review.name = "An edit"
        review.name = "Maple Cabin"
        #expect(!review.hasEditedName)
        review.refresh(try preview(previewJSON.replacingOccurrences(of: "Maple Cabin", with: "Maple Lodge")))
        #expect(review.name == "Maple Lodge")
        #expect(!review.hasEditedName)
    }

    @Test func tripDateLabels() throws {
        let locale = Locale(identifier: "en_US")
        let initial = try preview(previewJSON)
        #expect(initial.trips[0].dateLabel(locale: locale) == "Jun 10, 2027 – Jun 13, 2027")
        #expect(initial.trips[1].dateLabel(locale: locale) == nil)
        let sameDay = try preview(previewJSON.replacingOccurrences(of: "\"endDate\": \"2027-06-13\"", with: "\"endDate\": \"2027-06-10\""))
        #expect(sameDay.trips[0].dateLabel(locale: locale) == "Jun 10, 2027")
        let endOnly = try preview(previewJSON.replacingOccurrences(of: "\"startDate\": \"2027-06-10\"", with: "\"startDate\": null"))
        #expect(endOnly.trips[0].dateLabel(locale: locale) == "Jun 13, 2027")
        let startOnly = try preview(previewJSON.replacingOccurrences(of: "\"endDate\": \"2027-06-13\"", with: "\"endDate\": \"unknown\""))
        #expect(startOnly.trips[0].dateLabel(locale: locale) == "Jun 10, 2027")
    }

    @Test func refreshErrorNamesTheFailedAction() {
        let failure = Data(#"{"error":"Server is busy."}"#.utf8)
        #expect(Share.stayOutcome(status: 500, data: failure, refreshing: true) ==
            .regular(.failed("Couldn't refresh the trips: Server is busy.")))
        #expect(Share.stayOutcome(status: 500, data: failure, saving: true) ==
            .regular(.failed("Couldn't add it to Kinwall: Server is busy.")))
        let summarized = Data(#"{"error":"busy","summary":"Server is busy."}"#.utf8)
        #expect(Share.stayOutcome(status: 500, data: summarized, refreshing: true) ==
            .regular(.failed("Couldn't refresh the trips. Server is busy.")))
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
        #expect(Share.stayOutcome(status: 404, data: Data("Not Found".utf8), saving: true) ==
            .regular(.failed("This Kinwall can't take shares yet. Update it, then share again.")))
        let disabled = Data(#"{"error":"Trips is off.","summary":"Trips is off."}"#.utf8)
        #expect(Share.stayOutcome(status: 404, data: disabled, saving: true) == .regular(.failed("Trips is off.")))
    }

    @Test func concurrentDuplicate() {
        let saved = Data(#"{"kind":"stay","review":false,"summary":"This listing is already in Springfield trip.","link":"https://ours.example/#/trips","staySaved":{"tripId":"second","groupId":"old","stayId":"option","already":true}}"#.utf8)
        guard case .saved(let receipt, let summary) = Share.stayOutcome(status: 200, data: saved, saving: true) else {
            Issue.record("Expected the existing-stay confirmation"); return
        }
        #expect(receipt.already)
        #expect(summary == "This listing is already in Springfield trip.")
    }
}
