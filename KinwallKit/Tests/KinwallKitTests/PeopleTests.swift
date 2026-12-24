import Testing
@testable import KinwallKit

@Suite struct ChoreCreditTests {
    func chore(member: String?, by: String?) -> ChoreDay {
        ChoreDay(id: "c1", title: "Feed the fish", emoji: nil, memberId: member, points: 1, completed: by != nil, completedBy: by, checklist: nil)
    }

    @Test func aTickedChoreKeepsWhoDidIt() {
        #expect(chore(member: "leo", by: "maya").credit(onWidgetOf: "leo") == "maya", "Maya helped Leo: a second tap doesn't move it to Leo")
        #expect(chore(member: nil, by: "sam").credit(onWidgetOf: "alex") == "sam", "an Anyone chore Sam did stays Sam's")
    }

    @Test func anOpenChoreGoesToItsPersonElseTheWidgets() {
        #expect(chore(member: "leo", by: nil).credit(onWidgetOf: "alex") == "leo")
        #expect(chore(member: nil, by: nil).credit(onWidgetOf: "alex") == "alex")
        #expect(chore(member: nil, by: nil).credit(onWidgetOf: nil) == nil)
    }
}

@Suite struct FamilyPointsTests {
    @Test func theFamilysWeekCountsPeopleNotPets() {
        var biscuit = Member(id: "p1", name: "Biscuit", color: "#000", avatar: "🐶", pointsToday: 0, pointsWeek: 7, balance: 0)
        biscuit.kind = "pet"
        let members = [Member(id: "m1", name: "Maya", color: "#000", avatar: nil, pointsToday: 0, pointsWeek: 30, balance: 0),
                       Member(id: "m2", name: "Leo", color: "#000", avatar: nil, pointsToday: 0, pointsWeek: 12, balance: 0), biscuit]
        #expect(Member.familyPointsWeek(members) == 42)
    }
}
