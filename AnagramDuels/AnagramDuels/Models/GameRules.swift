import Foundation

/// The rules both the app and the server play by.
///
/// The bundled game_rules.json is the starting point. The server's copy replaces
/// it at launch, so scoring can be tuned without an app update.
nonisolated struct GameRules: Codable, Equatable, Sendable {
    let roundSeconds: Int
    let countdownSeconds: Int
    let seedWordLength: Int
    let minWordLength: Int
    /// Points by word length.
    let wordScores: [Int: Int]
    /// Share of a puzzle's target score needed for each star, lowest first.
    let starThresholds: [Double]
    let userSearchMinChars: Int

    func points(for word: String) -> Int {
        wordScores[word.count] ?? 0
    }

    func stars(score: Int, target: Int) -> Int {
        guard target > 0 else { return 0 }
        return starThresholds.count { Double(score) >= $0 * Double(target) }
    }
}
