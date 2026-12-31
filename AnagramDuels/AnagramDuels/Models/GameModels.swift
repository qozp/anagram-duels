import Foundation

nonisolated struct LetterTile: Identifiable, Equatable, Sendable {
    /// Position in the letters as dealt. Stays the same when the hand is shuffled.
    let id: Int
    let letter: Character
}

nonisolated struct ScoredWord: Codable, Hashable, Identifiable, Sendable {
    let word: String
    let points: Int

    var id: String { word }
}

nonisolated enum GameMode: Hashable, Identifiable {
    case practice
    case duel(matchID: UUID)
    case daily

    var id: Self { self }

    var title: String {
        switch self {
        case .practice: "Practice"
        case .duel: "Duel"
        case .daily: "Daily Challenge"
        }
    }

    /// Rounds the server times and scores. They can only be played once.
    var isServerRound: Bool {
        switch self {
        case .practice: false
        case .duel, .daily: true
        }
    }
}

nonisolated enum WordError: Equatable, Sendable {
    case tooShort(minimum: Int)
    case notAWord
    case alreadyFound

    var message: String {
        switch self {
        case .tooShort(let minimum): "At least \(minimum) letters"
        case .notAWord: "Not a word"
        case .alreadyFound: "Already found"
        }
    }
}

/// What the results screen shows.
struct RoundResult {
    let words: [ScoredWord]
    let score: Int
    /// Left empty for duels, where it would let the first player pass on answers.
    var missedWords: [String] = []
    var answerCount: Int?
    var foundFullWord = false
    /// Duels only.
    var match: Match?
}
