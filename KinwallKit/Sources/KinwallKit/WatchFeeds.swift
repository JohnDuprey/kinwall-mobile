import Foundation

// What the Watch's Points, Messages and Family pages read, beyond the Board and members.

/// GET /api/leaderboard: points, completions and streak per person for a period.
public struct LeaderboardEntry: Codable, Hashable, Sendable {
    public let memberId: String
    public let points: Int
    public let completed: Int
    public let streak: Int
}

/// GET /api/notifications: one note in the family's feed (the bell).
public struct FeedNote: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let at: String
    public let kind: String
    public let title: String
    public let body: String?
    public var date: Date? { ISO8601.parse(at) }
}

extension KinwallClient {
    public func leaderboard(period: String = "week") async throws -> [LeaderboardEntry] {
        try await send("GET", "api/leaderboard", query: [URLQueryItem(name: "period", value: period)])
    }
    public func notifications(limit: Int = 30) async throws -> [FeedNote] {
        try await send("GET", "api/notifications", query: [URLQueryItem(name: "limit", value: String(limit))])
    }
}

/// One line per person on the Watch's Family page: their next (or current) event today and
/// their chores left. Events nobody is tagged in are the family's and go on nobody's line.
public struct FamilyLine: Identifiable, Hashable, Sendable {
    public let member: Member
    public let event: BoardEvent?
    public let choresLeft: Int?
    public var id: String { member.id }
}

extension Board {
    public func familyLines(_ members: [Member], at now: Date = .now) -> [FamilyLine] {
        let left = events.filter { $0.date == today && ($0.allDay || ($0.endDate ?? .distantFuture) > now) }
            .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
        return members.map { m in
            let mine = left.filter { $0.memberIds.contains(m.id) }
            return FamilyLine(member: m, event: mine.first { !$0.allDay } ?? mine.first,
                              choresLeft: chores.first { $0.memberId == m.id }?.remaining)
        }
    }
}
