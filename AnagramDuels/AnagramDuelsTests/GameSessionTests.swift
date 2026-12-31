import Foundation
import Testing
@testable import AnagramDuels

/// A clock the tests move by hand.
private final class TestClock {
    var now = ContinuousClock.now

    func advance(_ seconds: Double) {
        now += .seconds(seconds)
    }
}

struct GameSessionTests {
    private let clock = TestClock()
    private let rules = GameContent.bundledRules()
    private let dictionary = WordDictionary(words: ["tin", "listen", "silent", "tee"])

    private func makeSession(found: [ScoredWord] = [], elapsed: Duration = .zero) -> GameSession {
        GameSession(
            letters: "NTLISE", rules: rules, dictionary: dictionary,
            foundWords: found, elapsed: elapsed, now: { [clock] in clock.now }
        )
    }

    private func startedSession() -> GameSession {
        makeSession(elapsed: .seconds(rules.countdownSeconds))
    }

    private func spell(_ word: String, in session: GameSession) {
        for letter in word {
            if let tile = session.tiles.first(where: { $0.letter == letter && !session.isPlaced($0) }) {
                session.place(tile)
            }
        }
    }

    @Test func movesFromCountdownToPlayingToFinished() {
        let session = makeSession()
        #expect(session.phase == .countdown(rules.countdownSeconds))

        clock.advance(Double(rules.countdownSeconds))
        session.tick()
        #expect(session.phase == .playing)
        #expect(session.secondsLeft == rules.roundSeconds)

        clock.advance(Double(rules.roundSeconds))
        session.tick()
        #expect(session.phase == .finished)
        #expect(session.secondsLeft == 0)
    }

    @Test func timeKeepsRunningWhileTheAppIsAway() {
        let session = startedSession()
        clock.advance(25)
        session.tick()
        #expect(session.secondsLeft == rules.roundSeconds - 25)
    }

    @Test func resumesWithEarlierWordsAndTime() {
        let earlier = [ScoredWord(word: "tin", points: 300)]
        let session = makeSession(found: earlier, elapsed: .seconds(rules.countdownSeconds + 40))
        #expect(session.phase == .playing)
        #expect(session.secondsLeft == rules.roundSeconds - 40)
        #expect(session.score == 300)
    }

    @Test func acceptedWordScoresAndClearsTheRow() {
        let session = startedSession()
        spell("tin", in: session)
        session.submit()
        #expect(session.foundWords.map(\.word) == ["tin"])
        #expect(session.score == rules.wordScores[3])
        #expect(session.word.isEmpty)
    }

    @Test func rejectedWordsClearTheRow() {
        let session = startedSession()
        spell("nit", in: session)
        session.submit()
        #expect(session.feedback == .rejected(.notAWord))
        #expect(session.word.isEmpty)
        #expect(session.foundWords.isEmpty)

        spell("t", in: session)
        session.submit()
        #expect(session.feedback == .rejected(.tooShort(minimum: rules.minWordLength)))
    }

    @Test func aWordOnlyCountsOnce() {
        let session = startedSession()
        for _ in 1...2 {
            spell("tin", in: session)
            session.submit()
        }
        #expect(session.feedback == .rejected(.alreadyFound))
        #expect(session.foundWords.count == 1)
    }

    @Test func aTileCanOnlyBeUsedOnce() {
        let session = startedSession()
        spell("tee", in: session)
        #expect(session.word.map(\.letter) == ["t", "e"])
    }

    @Test func finishingEarlyKeepsTheWords() {
        let session = startedSession()
        spell("tin", in: session)
        session.submit()
        session.finish()
        #expect(session.phase == .finished)
        #expect(session.foundWords.map(\.word) == ["tin"])
    }

    @Test func nothingHappensOutsideTheRound() {
        let session = makeSession()
        spell("tin", in: session)
        #expect(session.word.isEmpty)

        session.finish()
        spell("tin", in: session)
        session.submit()
        #expect(session.foundWords.isEmpty)
    }

    @Test func movingATileReordersTheHand() {
        let session = startedSession()
        session.move(session.tiles[0], to: 2)
        #expect(session.tiles.map(\.id) == [1, 2, 0, 3, 4, 5])
        session.move(session.tiles[5], to: 0)
        #expect(session.tiles.map(\.id) == [5, 1, 2, 0, 3, 4])
        // Outside the hand: nothing happens.
        session.move(session.tiles[0], to: 6)
        #expect(session.tiles.map(\.id) == [5, 1, 2, 0, 3, 4])
    }

    @Test func shufflingKeepsTheTilesAndTheWord() {
        let session = startedSession()
        spell("tin", in: session)
        let word = session.word
        let ids = Set(session.tiles.map(\.id))
        session.shuffle()
        #expect(Set(session.tiles.map(\.id)) == ids)
        #expect(session.word == word)
    }
}
