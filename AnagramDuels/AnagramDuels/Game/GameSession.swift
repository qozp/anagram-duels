import Foundation
import Observation

/// One round on the board: the tiles, the word being built, the clock, the score.
/// Knows nothing about screens, saving or the server.
@Observable
final class GameSession {

    nonisolated enum Phase: Equatable {
        case countdown(Int)
        case playing
        case finished
    }

    nonisolated enum Feedback: Equatable {
        case accepted(points: Int)
        case rejected(WordError)
    }

    private(set) var phase: Phase
    private(set) var secondsLeft: Int
    /// The hand, in the order shown.
    private(set) var tiles: [LetterTile]
    /// The word being built, in order.
    private(set) var word: [LetterTile] = []
    private(set) var foundWords: [ScoredWord] = []
    private(set) var feedback: Feedback?
    /// Goes up with every submitted word, so repeated feedback still animates.
    private(set) var submissionCount = 0

    let rules: GameRules
    /// The letters as dealt, lowercase.
    let letters: String

    private let dictionary: WordDictionary
    private let startedAt: ContinuousClock.Instant
    private let now: () -> ContinuousClock.Instant

    var score: Int { foundWords.reduce(0) { $0 + $1.points } }

    /// - Parameters:
    ///   - foundWords: Words from earlier in the same round, when resuming it.
    ///   - elapsed: How long ago the round started, including the countdown.
    ///   - now: Replaced in tests.
    init(
        letters: String,
        rules: GameRules,
        dictionary: WordDictionary,
        foundWords: [ScoredWord] = [],
        elapsed: Duration = .zero,
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        let letters = letters.lowercased()
        self.letters = letters
        self.rules = rules
        self.dictionary = dictionary
        self.foundWords = foundWords
        self.now = now
        startedAt = now() - elapsed
        tiles = letters.enumerated().map { LetterTile(id: $0.offset, letter: $0.element) }
        phase = .countdown(rules.countdownSeconds)
        secondsLeft = rules.roundSeconds
        tick()
    }

    // MARK: - Clock

    /// Runs until time is up or the task is cancelled.
    func run() async {
        while phase != .finished && !Task.isCancelled {
            try? await Task.sleep(for: AppConfig.clockInterval)
            tick()
        }
    }

    /// Works out the phase from the real time that has passed. Counting ticks would
    /// drift, and would stop while the app is in the background.
    func tick() {
        guard phase != .finished else { return }
        let elapsed = (now() - startedAt) / .seconds(1)
        let untilStart = Double(rules.countdownSeconds) - elapsed
        let untilEnd = untilStart + Double(rules.roundSeconds)

        if untilStart > 0 {
            set(\.phase, to: .countdown(Int(untilStart.rounded(.up))))
        } else if untilEnd > 0 {
            set(\.phase, to: .playing)
            set(\.secondsLeft, to: Int(untilEnd.rounded(.up)))
        } else {
            finish()
        }
    }

    func finish() {
        set(\.secondsLeft, to: 0)
        word = []
        phase = .finished
    }

    /// Writing an unchanged value would still redraw the screen.
    private func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<GameSession, Value>, to value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    // MARK: - Building a word

    func isPlaced(_ tile: LetterTile) -> Bool {
        word.contains(tile)
    }

    func place(_ tile: LetterTile) {
        guard phase == .playing, !isPlaced(tile) else { return }
        word.append(tile)
    }

    func remove(_ tile: LetterTile) {
        guard phase == .playing else { return }
        word.removeAll { $0 == tile }
    }

    func clear() {
        guard phase == .playing else { return }
        word = []
    }

    /// Moves a tile to another place in the hand. The others close up around it.
    func move(_ tile: LetterTile, to index: Int) {
        guard phase == .playing, let current = tiles.firstIndex(of: tile), tiles.indices.contains(index),
              current != index else { return }
        var reordered = tiles
        reordered.insert(reordered.remove(at: current), at: index)
        tiles = reordered
    }

    func shuffle() {
        guard phase == .playing else { return }
        tiles.shuffle()
    }

    func submit() {
        guard phase == .playing, !word.isEmpty else { return }
        let candidate = String(word.map(\.letter))
        submissionCount += 1
        word = []

        if let error = check(candidate) {
            feedback = .rejected(error)
            return
        }
        let points = rules.points(for: candidate)
        foundWords.append(ScoredWord(word: candidate, points: points))
        feedback = .accepted(points: points)
    }

    func clearFeedback() {
        feedback = nil
    }

    private func check(_ candidate: String) -> WordError? {
        if candidate.count < rules.minWordLength { return .tooShort(minimum: rules.minWordLength) }
        if foundWords.contains(where: { $0.word == candidate }) { return .alreadyFound }
        if !dictionary.contains(candidate) { return .notAWord }
        return nil
    }
}
