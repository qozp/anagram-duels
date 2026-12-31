import Foundation

/// Word data that ships with the app. Built by Scripts/generate_content.py.
nonisolated struct GameContent: Sendable {
    let dictionary: WordDictionary
    /// Hidden words for practice rounds.
    let practiceSeeds: [String]

    /// Reading the word list takes a moment, so keep this off the main thread.
    @concurrent
    static func load(from bundle: Bundle = .main) async -> GameContent {
        GameContent(
            dictionary: WordDictionary(words: lines(in: "words", bundle: bundle)),
            practiceSeeds: lines(in: "seed_words", bundle: bundle)
        )
    }

    static func bundledRules(from bundle: Bundle = .main) -> GameRules {
        decode(GameRules.self, from: "game_rules", bundle: bundle)
    }

    // A missing or broken file is a build mistake, and the game cannot run without
    // it, so stop with a clear message. The unit tests load every file.

    private static func lines(in name: String, bundle: Bundle) -> [String] {
        String(decoding: data(name, "txt", bundle), as: UTF8.self)
            .split(separator: "\n")
            .map(String.init)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from name: String, bundle: Bundle) -> T {
        do {
            return try JSONDecoder.server.decode(type, from: data(name, "json", bundle))
        } catch {
            fatalError("\(name).json is not valid: \(error)")
        }
    }

    private static func data(_ name: String, _ fileExtension: String, _ bundle: Bundle) -> Data {
        guard let url = bundle.url(forResource: name, withExtension: fileExtension),
              let data = try? Data(contentsOf: url) else {
            fatalError("\(name).\(fileExtension) is missing from the app. Run Scripts/generate_content.py.")
        }
        return data
    }
}
