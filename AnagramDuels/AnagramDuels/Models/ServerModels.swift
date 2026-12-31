import Foundation

// These mirror what Database/schema.sql returns. JSONDecoder.server turns
// snake_case into camelCase, so no coding keys are needed.

nonisolated enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

nonisolated struct Profile: Codable, Equatable, Sendable {
    let id: UUID
    var username: String
    var displayName: String?
    var themeMode: ThemeMode
    var notificationsEnabled: Bool
}

nonisolated enum Relationship: String, Codable, Sendable {
    case stranger = "none"
    case incoming, outgoing, friend, blocked
}

nonisolated struct Player: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let username: String
    let displayName: String?
    /// Missing when the player is only named as an opponent.
    let relationship: Relationship?

    var name: String { displayName ?? username }
}

/// A timed attempt that the server is keeping the clock for.
nonisolated struct ServerRound: Codable, Sendable {
    let id: UUID
    /// Missing after a round is saved: the app already has them.
    let letters: String?
    let words: [ScoredWord]
    let score: Int
    let elapsedSeconds: Double
    let isFinished: Bool
}

nonisolated struct Match: Codable, Identifiable, Sendable {
    nonisolated enum Status: String, Codable, Sendable {
        case active, completed, declined, canceled, expired
    }
    nonisolated enum MyState: String, Codable, Sendable {
        case notStarted = "not_started", playing, finished
    }
    nonisolated enum Outcome: String, Codable, Sendable {
        case won, lost, tied
    }

    let id: UUID
    let status: Status
    let isChallenger: Bool
    let opponent: Player
    let myState: MyState
    let opponentFinished: Bool
    let myScore: Int?
    /// Hidden by the server, like the fields below, until the match is completed.
    let opponentScore: Int?
    let outcome: Outcome?
    let createdAt: Date
    let expiresAt: Date
    let closedAt: Date?

    // Only in the match detail, not in the list.
    let myWords: [ScoredWord]?
    let opponentWords: [ScoredWord]?
    let seedWord: String?

    var isMyTurn: Bool { status == .active && myState != .finished }
}

/// The calendar day a daily puzzle belongs to. It is the same day for everyone, so it must
/// not shift with the phone's time zone.
nonisolated struct PuzzleDay: Codable, Hashable, Sendable {
    /// Midnight UTC on that day. Only for formatting.
    private let date: Date

    private static let format = Date.ISO8601FormatStyle.iso8601.year().month().day()

    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        date = try Date(text, strategy: Self.format)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(date.formatted(Self.format))
    }

    /// For example "December 31, 2026", in the player's language.
    var title: String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt))
    }
}

/// A finished daily puzzle.
nonisolated struct DailyResult: Codable, Hashable, Identifiable, Sendable {
    let puzzleDate: PuzzleDay
    let seedWord: String
    let words: [ScoredWord]
    let score: Int
    let targetScore: Int

    var id: PuzzleDay { puzzleDate }
}

nonisolated struct DailyStatus: Codable, Sendable {
    let puzzleDate: PuzzleDay
    let round: ServerRound?
    let targetScore: Int
    let streak: Int
    let secondsUntilNext: Double
}

nonisolated struct LeaderboardEntry: Codable, Identifiable, Sendable {
    let rank: Int
    let userId: UUID
    let username: String
    let displayName: String?
    let score: Int
    let wordCount: Int
    let isMe: Bool

    var id: UUID { userId }
    var name: String { displayName ?? username }
}

nonisolated struct PlayerStats: Codable, Sendable {
    let duelsPlayed: Int
    let duelsWon: Int
    let duelsTied: Int
    let winStreak: Int
    let bestWinStreak: Int
    let dailyPlayed: Int
    let dailyStreak: Int
    let bestDailyStreak: Int

    var duelsLost: Int { duelsPlayed - duelsWon - duelsTied }
}
