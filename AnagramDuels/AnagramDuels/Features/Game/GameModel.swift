import Foundation
import Observation

/// Takes one round from start to result: gets the letters, runs the clock, saves.
@Observable
final class GameModel {

    enum Stage {
        case loading
        case playing(GameSession)
        case saving
        /// The words are still here, so saving can be tried again.
        case saveFailed(AppError)
        case finished(RoundResult)
        case failed(AppError)
    }

    let mode: GameMode
    private(set) var stage: Stage = .loading

    private let app: AppModel
    private var session: GameSession?
    private var serverRoundID: UUID?

    init(mode: GameMode, app: AppModel) {
        self.mode = mode
        self.app = app
    }

    // MARK: - Playing

    func play() async {
        guard case .loading = stage else { return }
        do {
            let session = try await makeSession()
            self.session = session
            stage = .playing(session)
            let checkpoints = Task { await saveCheckpoints() }
            await session.run()
            checkpoints.cancel()
            if !Task.isCancelled { await finish() }
        } catch {
            if !error.isCancellation { stage = .failed(AppError(error)) }
        }
    }

    func retryStart() async {
        stage = .loading
        await play()
    }

    /// Ends the round early with the words found so far.
    func endEarly() {
        session?.finish()
    }

    private func makeSession() async throws -> GameSession {
        guard let content = app.content else {
            throw AppError(message: "The word list is still loading. Please try again.", isTemporary: true)
        }
        switch mode {
        case .practice:
            guard let seed = content.practiceSeeds.randomElement() else {
                throw AppError(message: "No practice words are available.")
            }
            return localSession(seed: seed, content: content)
        case .duel(let matchID):
            return try serverSession(try await app.api.startMatchRound(matchID: matchID), content: content)
        case .daily:
            try await app.ensureServerPlayer()
            return try serverSession(try await app.api.startDailyRound(), content: content)
        }
    }

    private func localSession(seed: String, content: GameContent) -> GameSession {
        GameSession(letters: content.dictionary.scramble(seed), rules: app.rules, dictionary: content.dictionary)
    }

    private func serverSession(_ round: ServerRound, content: GameContent) throws -> GameSession {
        guard let letters = round.letters else {
            throw AppError(message: "The letters didn't arrive. Please try again.", isTemporary: true)
        }
        serverRoundID = round.id
        return GameSession(
            letters: letters,
            rules: app.rules,
            dictionary: content.dictionary,
            foundWords: round.words,
            elapsed: .seconds(round.elapsedSeconds)
        )
    }

    // MARK: - Saving

    private func saveCheckpoints() async {
        while serverRoundID != nil, !Task.isCancelled {
            try? await Task.sleep(for: AppConfig.checkpointInterval)
            if !Task.isCancelled { await saveCheckpoint() }
        }
    }

    /// Stores the words so far, in case the app is closed before the round ends.
    func saveCheckpoint() async {
        guard case .playing(let session) = stage, let serverRoundID, !session.foundWords.isEmpty else { return }
        _ = try? await app.api.saveRound(id: serverRoundID, words: session.foundWords.map(\.word), isFinished: false)
    }

    func finish() async {
        guard let session else { return }
        switch mode {
        case .practice:
            stage = .finished(makeResult(session.foundWords, score: session.score, session: session))
        case .duel, .daily:
            await saveServerRound(session)
        }
    }

    private func saveServerRound(_ session: GameSession) async {
        guard let serverRoundID else { return }
        stage = .saving
        do {
            let saved = try await withRetries {
                try await self.app.api.saveRound(id: serverRoundID, words: session.foundWords.map(\.word), isFinished: true)
            }
            var result = makeResult(saved.words, score: saved.score, session: session)
            if case .duel(let matchID) = mode {
                // Only decides what the results say. The duel screen has it as well.
                result.match = try? await app.api.matchDetail(id: matchID)
            }
            stage = .finished(result)
        } catch {
            stage = .saveFailed(AppError(error))
        }
    }

    private func withRetries<T>(_ operation: () async throws -> T) async throws -> T {
        for delay in AppConfig.saveRetryDelays {
            do {
                return try await operation()
            } catch where AppError(error).isTemporary {
                try await Task.sleep(for: delay)
            }
        }
        return try await operation()
    }

    // MARK: - Results

    private func makeResult(_ words: [ScoredWord], score: Int, session: GameSession) -> RoundResult {
        var result = RoundResult(words: words, score: score)
        result.foundFullWord = words.contains { $0.word.count == session.letters.count }

        // After a duel the friend may still have to play, so don't reveal the answers.
        if case .duel = mode { return result }
        guard let content = app.content else { return result }
        let answers = content.dictionary.answers(in: session.letters, minLength: session.rules.minWordLength)
        let found = Set(words.map(\.word))
        result.answerCount = answers.count
        result.missedWords = Array(answers.filter { !found.contains($0) }.prefix(AppConfig.missedWordsShown))
        return result
    }
}
