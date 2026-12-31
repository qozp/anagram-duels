import Foundation

/// The words the game accepts.
nonisolated struct WordDictionary: Sendable {
    private let words: Set<String>

    init(words: some Sequence<String>) {
        self.words = Set(words)
    }

    func contains(_ word: String) -> Bool {
        words.contains(word)
    }

    /// Every word that can be made from the letters, longest first.
    func answers(in letters: String, minLength: Int) -> [String] {
        words
            .filter { $0.count >= minLength && $0.count <= letters.count && Self.canForm($0, from: letters) }
            .sorted { ($1.count, $0) < ($0.count, $1) }
    }

    static func canForm(_ word: String, from letters: String) -> Bool {
        var remaining = Array(letters)
        for letter in word {
            guard let index = remaining.firstIndex(of: letter) else { return false }
            remaining.remove(at: index)
        }
        return true
    }

    /// Shuffles a word's letters so they don't spell an answer straight away.
    func scramble(_ word: String) -> String {
        let maxAttempts = 50
        var result = word
        for _ in 0..<maxAttempts where contains(result) {
            result = String(word.shuffled())
        }
        return result
    }
}
