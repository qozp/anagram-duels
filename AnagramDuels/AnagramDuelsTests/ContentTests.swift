import Foundation
import Testing
@testable import AnagramDuels

/// Checks the bundled files, so a bad export fails here and not in someone's hand.
struct ContentTests {
    private let rules = GameContent.bundledRules()

    @Test func everyPracticeSeedIsPlayable() async {
        let content = await GameContent.load()
        #expect(!content.practiceSeeds.isEmpty)
        for seed in content.practiceSeeds {
            #expect(seed.count == rules.seedWordLength && content.dictionary.contains(seed), "\(seed)")
        }
    }

    @Test func everyWordLengthHasAScore() {
        for length in rules.minWordLength...rules.seedWordLength {
            #expect((rules.wordScores[length] ?? 0) > 0)
        }
    }

    @Test func starsFollowTheThresholds() {
        #expect(rules.stars(score: 0, target: 1000) == 0)
        #expect(rules.stars(score: 1000, target: 1000) == rules.starThresholds.count)
        #expect(rules.stars(score: 500, target: 0) == 0)
    }

    /// Retries must end before the server stops accepting the round.
    @Test func savingFitsInTheGracePeriod() throws {
        let url = try #require(Bundle.main.url(forResource: "game_rules", withExtension: "json"))
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let grace = try #require(json?["submit_grace_seconds"] as? Int)
        #expect(AppConfig.saveRetryDelays.reduce(.zero, +) < .seconds(grace))
    }
}

struct WordDictionaryTests {
    private let dictionary = WordDictionary(words: ["listen", "silent", "tin", "in", "tee"])

    @Test func findsAnswersLongestFirst() {
        #expect(dictionary.answers(in: "listen", minLength: 3) == ["listen", "silent", "tin"])
    }

    @Test func lettersAreNotReused() {
        #expect(!WordDictionary.canForm("tee", from: "listen"))
    }

    @Test func scramblingHidesTheAnswer() {
        for _ in 1...100 {
            let letters = dictionary.scramble("listen")
            #expect(letters.sorted() == "listen".sorted())
            #expect(!dictionary.contains(letters))
        }
    }
}

struct ServerModelTests {
    /// Copied from real output of match_detail().
    @Test func decodesAMatch() throws {
        let json = """
        {"id": "7d4c1f0e-0f5e-4c53-9a4e-2f1f3a0f6b11", "status": "completed", "outcome": "won",
         "my_score": 900, "my_state": "finished", "opponent": {"id": "00000000-0000-0000-0000-00000000000a",
         "username": "ann_1", "display_name": null}, "closed_at": 1798735000.12, "created_at": 1798734000.5,
         "expires_at": 1799338800, "is_challenger": false, "opponent_score": 300, "opponent_finished": true,
         "my_words": [{"word": "tea", "points": 300}], "opponent_words": [], "seed_word": "people"}
        """
        let match = try JSONDecoder.server.decode(Match.self, from: Data(json.utf8))
        #expect(match.outcome == .won)
        #expect(match.opponent.name == "ann_1")
        #expect(match.isMyTurn == false)
        #expect(match.createdAt == Date(timeIntervalSince1970: 1798734000.5))
    }

    /// Copied from real output of daily_history().
    @Test func aPuzzleKeepsItsDateInEveryTimeZone() throws {
        let json = """
        {"score": 300, "words": [{"word": "tea", "points": 300}], "seed_word": "people",
         "puzzle_date": "2026-12-31", "target_score": 11400}
        """
        let result = try JSONDecoder.server.decode(DailyResult.self, from: Data(json.utf8))
        #expect(result.puzzleDate.title.contains("31"))
        #expect(result.puzzleDate.title.contains("2026"))
        let encoded = try JSONEncoder().encode(result.puzzleDate)
        #expect(String(decoding: encoded, as: UTF8.self) == "\"2026-12-31\"")
    }
}
