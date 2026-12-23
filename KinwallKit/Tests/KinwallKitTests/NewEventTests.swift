import Foundation
import Testing
@testable import KinwallKit

// What Siri's calendar schema sends to POST /api/events (NewEvent.swift).

@Suite struct NewEventTests {
    let ny = TimeZone(identifier: "America/New_York")!
    func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func timedEventsSendInstants() throws {
        let e = NewEvent(title: " Soccer ", start: at("2026-12-29T21:00:00Z"), end: at("2026-12-29T22:00:00Z"), allDay: false, timeZone: ny)
        #expect(e.title == "Soccer")
        #expect(e.start == "2026-12-29T21:00:00Z")
        #expect(e.end == "2026-12-29T22:00:00Z")
        #expect(e.allDay == false)
    }

    @Test func allDayEventsSendTheHouseholdsDaysWithAnExclusiveEnd() {
        // 11pm in New York on the 23rd is the 24th in UTC: the household's day counts.
        let one = NewEvent(title: "Trip", start: at("2026-12-24T04:00:00Z"), end: nil, allDay: true, timeZone: ny)
        #expect(one.start == "2026-12-23")
        #expect(one.end == "2026-12-24")
        // "March 8th to March 12th": Siri's end is the last day, so Kinwall's ends the day after.
        let span = NewEvent(title: "Vacation", start: at("2027-03-08T05:00:00Z"), end: at("2027-03-12T05:00:00Z"), allDay: true, timeZone: ny)
        #expect(span.start == "2027-03-08")
        #expect(span.end == "2027-03-13")
    }

    @Test func noEndIsTheFamilysUsualLength() {
        let e = NewEvent(title: "Dentist", start: at("2026-12-29T15:00:00Z"), end: nil, allDay: false, timeZone: ny, usualMinutes: 45)
        #expect(e.end == "2026-12-29T15:45:00Z")
        let backwards = NewEvent(title: "Dentist", start: at("2026-12-29T15:00:00Z"), end: at("2026-12-29T14:00:00Z"), allDay: false, timeZone: ny)
        #expect(backwards.end == "2026-12-29T16:00:00Z", "an end before the start is ignored")
    }

    @Test func emptyFieldsAreLeftOut() throws {
        let e = NewEvent(title: "Soccer", start: at("2026-12-29T21:00:00Z"), end: nil, allDay: false, timeZone: ny, location: "  ", notes: "", memberIds: [])
        let json = String(decoding: try JSONEncoder().encode(e), as: UTF8.self)
        #expect(!json.contains("location"))
        #expect(!json.contains("description"))
        #expect(!json.contains("memberIds"))
        #expect(!json.contains("rrule"))
    }

    @available(macOS 15.2, iOS 18.2, *)
    @Test func repeatsBecomeRules() {
        var weekly = Calendar.RecurrenceRule(calendar: .current, frequency: .weekly)
        weekly.weekdays = [.every(.tuesday)]
        #expect(NewEvent.rrule(weekly) == "FREQ=WEEKLY;BYDAY=TU")
        var every2 = Calendar.RecurrenceRule(calendar: .current, frequency: .daily, interval: 2, end: .afterOccurrences(5))
        #expect(NewEvent.rrule(every2) == "FREQ=DAILY;INTERVAL=2;COUNT=5")
        every2 = Calendar.RecurrenceRule(calendar: .current, frequency: .monthly, end: .afterDate(at("2027-06-30T12:00:00Z")))
        #expect(NewEvent.rrule(every2) == "FREQ=MONTHLY;UNTIL=20270630T120000Z")
        var thursdays = Calendar.RecurrenceRule(calendar: .current, frequency: .monthly)
        thursdays.weekdays = [.nth(2, .thursday)]
        #expect(NewEvent.rrule(thursdays) == "FREQ=MONTHLY;BYDAY=2TH")
        #expect(NewEvent.rrule(Calendar.RecurrenceRule(calendar: .current, frequency: .hourly)) == nil, "Kinwall repeats daily at most")
    }

    @Test func createdEventsDecode() throws {
        let json = ##"{"id":"e1","calendarId":"c1","title":"Soccer","start":"2026-12-29T21:00:00Z","end":"2026-12-29T22:00:00Z","allDay":false,"location":"Field 3","description":"Bring water","memberIds":["m2"],"color":"#fff","rrule":null,"occurrenceStart":null,"readOnly":false,"seriesId":null,"memberScope":"occurrence","categoryId":null,"categorySource":null,"reminders":[30],"reminderSource":"event","travelMinutes":15,"leaveAt":"2026-12-29T20:45:00Z","remindBeforeLeave":false,"busy":true}"##
        let e = try JSONDecoder().decode(EventInstance.self, from: Data(json.utf8))
        #expect(e.calendarId == "c1")
        #expect(e.end == "2026-12-29T22:00:00Z")
        #expect(e.description == "Bring water")
        #expect(e.travelMinutes == 15)
        #expect(e.endDate == at("2026-12-29T22:00:00Z"))
    }
}
