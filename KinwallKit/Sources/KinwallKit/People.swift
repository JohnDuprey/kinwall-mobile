extension ChoreDay {
    /// Who a widget's tick credits: whoever already did it (a second tap on a ticked row doesn't
    /// move it to someone else), else the chore's person, else the widget's (Anyone chores).
    public func credit(onWidgetOf person: String?) -> String? { completedBy ?? memberId ?? person }
}

extension Member {
    /// The family's points this week (the Watch's points complication): its people's, never a pet's.
    public static func familyPointsWeek(_ members: [Member]) -> Int { members.filter(\.isPerson).reduce(0) { $0 + $1.pointsWeek } }
}
