import Foundation
import Testing
@testable import KinwallKit

// Siri's index names each occurrence of a repeating event (CalendarSchema.swift, KinwallEvent.id).

@Suite struct EventOccurrenceTests {
    func at(_ id: String, _ start: String, allDay: Bool = false) -> EventInstance {
        EventInstance(id: id, title: "Soccer", start: start, allDay: allDay, location: nil, memberIds: [], reminders: nil, leaveAt: nil, remindBeforeLeave: false)
    }

    @Test func occurrencesOfOneSeriesGetTheirOwnIds() throws {
        let week = [at("ev1", "2026-12-29T21:00:00.000Z"), at("ev1", "2027-01-05T21:00:00.000Z"), at("ev2", "2027-01-05T21:00:00.000Z")]
        #expect(Set(week.map(\.occurrenceId)).count == 3)
        let second = week[1].occurrenceId
        #expect(EventInstance.occurrence(second).id == "ev1")
        #expect(EventInstance.occurrence(second).start == "2027-01-05T21:00:00.000Z")
        #expect(EventInstance.find(second, in: week) == week[1])
        let window = try #require(EventInstance.window(around: "2027-01-05T21:00:00.000Z"))
        #expect(window.from < ISO8601DateFormatter().date(from: "2027-01-05T21:00:00Z")!)
        #expect(window.to > ISO8601DateFormatter().date(from: "2027-01-05T21:00:00Z")!)
    }

    @Test func allDayOccurrencesAndPlainIds() throws {
        let day = at("ev3", "2027-01-05", allDay: true)
        #expect(EventInstance.occurrence(day.occurrenceId).start == "2027-01-05")
        #expect(EventInstance.window(around: "2027-01-05") != nil)
        #expect(EventInstance.occurrence("ev3").id == "ev3")
        #expect(EventInstance.occurrence("ev3").start == nil)
    }
}
