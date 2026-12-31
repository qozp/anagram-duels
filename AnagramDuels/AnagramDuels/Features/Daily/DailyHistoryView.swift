import SwiftUI

/// Every daily puzzle this player has finished, newest first.
struct DailyHistoryView: View {
    @Environment(AppModel.self) private var app
    @State private var results: [DailyResult]?
    @State private var loadError: AppError?

    var body: some View {
        Group {
            if let results, results.isEmpty {
                ContentUnavailableView(
                    "No puzzles yet",
                    systemImage: "calendar",
                    description: Text("Daily puzzles you finish show up here.")
                )
            } else if let results {
                List(results) { result in
                    NavigationLink(value: PlayRoute.dailyResult(result)) { row(result) }
                }
                .refreshable { await load() }
            } else if let loadError {
                RetryView(error: loadError) { await load() }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Past puzzles")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func row(_ result: DailyResult) -> some View {
        LabeledContent {
            Text(result.score, format: .number).monospacedDigit()
        } label: {
            Text(result.puzzleDate.title)
            StarsView(
                stars: app.rules.stars(score: result.score, target: result.targetScore),
                maximum: app.rules.starThresholds.count
            )
            .font(.caption)
        }
    }

    private func load() async {
        do {
            results = try await app.api.dailyHistory()
            loadError = nil
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }
}

/// One past puzzle: the hidden word, your words, and the ones you missed.
struct DailyResultView: View {
    let result: DailyResult

    @Environment(AppModel.self) private var app
    @State private var missedWords: [String] = []

    var body: some View {
        List {
            Section {
                VStack(spacing: Metrics.spacing) {
                    TileWord(word: result.seedWord)
                    Text(result.score, format: .number)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(.tint)
                    StarsView(
                        stars: app.rules.stars(score: result.score, target: result.targetScore),
                        maximum: app.rules.starThresholds.count
                    )
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Metrics.tightSpacing)
            }
            Section("Your words") {
                if result.words.isEmpty {
                    Text("No words").foregroundStyle(.secondary)
                }
                WordRows(words: result.words)
            }
            if !missedWords.isEmpty {
                MissedWordsSection(words: missedWords)
            }
        }
        .navigationTitle(result.puzzleDate.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.content == nil) { findMissedWords() }
    }

    private func findMissedWords() {
        guard let content = app.content else { return }
        let found = Set(result.words.map(\.word))
        missedWords = content.dictionary
            .answers(in: result.seedWord, minLength: app.rules.minWordLength)
            .filter { !found.contains($0) }
    }
}
