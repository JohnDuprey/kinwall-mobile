import Foundation
import Testing
@testable import KinwallKit

/// The cases docs/share-ai-contract.md asks both platforms to test.
@Suite struct ShareScheduleReceiptTests {
    @Test func theGuessPromptAsksForSchedulesAndReceipts() {
        let p = Share.guessPrompt(text: "words")
        #expect(p.contains("For a schedule:\nTitle: the team's, class's or schedule's name, like U10 Soccer or Swim lessons\nEvent: one line for each game, practice, class or date on it: date | time | what | place, like Saturday, May 9, 2026 | 10:00 AM - 11:00 AM | Game vs Hawks | Riverside Field 2"))
        #expect(p.contains("For a receipt:\nStore: the store's or business's name\nDate: the date on the receipt as YYYY-MM-DD, like 2026-05-09\nTotal: the total paid as a number, like 42.17\nFor: what it was for in a few words, like Furnace filter or Oil change"))
        #expect(p.contains(#""Kind: event", "Kind: schedule" or "Kind: receipt", or "Kind: unsure""#))
        #expect(Share.guessPrompt(text: String(repeating: "x", count: 7000)).hasSuffix("\n" + String(repeating: "x", count: 6000)))
        #expect(Share.prompt(.receipt, text: "t")!.hasPrefix("This is text from a store receipt or a bill. Answer in exactly"))
        #expect(Share.prompt(.schedule, text: "t")!.hasPrefix("This is text from a team, class or activity schedule. Answer in exactly"))
    }

    @Test func aScheduleIsItsDatedEvents() throws {
        let answer = """
        Kind: schedule
        **Title:** U10 Soccer
        Event: Saturday, May 9, 2026 | 10:00 AM - 11:00 AM | Game vs Hawks | Riverside Field 2
        Event:  | 5:30 PM | Team photo |
        Event: Tuesday, May 12, 2026 | 5:30 PM | Practice |
        """
        let guess = try #require(Share.guess(answer))
        #expect(guess.kind == .schedule)
        let s = Share.schedule(guess.text)
        #expect(s.title == "U10 Soccer")
        #expect(s.events == [
            "Title: U10 Soccer: Game vs Hawks\nDate: Saturday, May 9, 2026\nTime: 10:00 AM - 11:00 AM\nPlace: Riverside Field 2",
            "Title: U10 Soccer: Practice\nDate: Tuesday, May 12, 2026\nTime: 5:30 PM",
        ])
        #expect(Share.schedule("Event: May 9").events == ["Title: Event\nDate: May 9"])
        #expect(Share.schedule(String(repeating: "Event: May 9 | | Game\n", count: 25)).events.count == 20)
    }

    @Test func aReceiptsTotalDateStoreAndWhat() {
        let r = Share.receipt("Kind: receipt\nStore: Hardware Barn\nDate: 2026-02-30\nTotal: $1,234.50\nFor: Furnace filter")
        #expect(r == .init(cents: 123450, date: nil, store: "Hardware Barn", what: "Furnace filter"))
        #expect(Share.receipt("Date: 2026-05-09").date == "2026-05-09")
        #expect(Share.receipt("Total: 0").cents == nil)
        #expect(Share.receipt("Total: 1000001").cents == nil)
        #expect(Share.receipt("Total: inf").cents == nil)
        #expect(Share.money(4217) == "$42.17" && Share.money(4200) == "$42")
        #expect(Share.upkeepLink(r)?.absoluteString == "family.kinwall.app:/open?to=upkeep&receipt=1&cost=123450&store=Hardware%20Barn&for=Furnace%20filter")
        #expect(Share.upkeepLink(.init())?.absoluteString == "family.kinwall.app:/open?to=upkeep&receipt=1")
    }

    @Test func withoutTheModelAReceiptIsReadFromItsWords() {
        let r = Share.receiptFromWords("HARDWARE BARN\n12 Elm Rd\n05/09/2026\nSUBTOTAL 39.00\nTAX 3.17\nTOTAL $42.17\nVISA")
        #expect(r.cents == 4217 && r.store == "HARDWARE BARN" && r.what == nil)
        #if canImport(Darwin)
        #expect(r.date == "2026-05-09")
        #endif
        #expect(Share.receiptFromWords("SUBTOTAL 39.00").cents == nil)
    }
}
