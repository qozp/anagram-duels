import SwiftUI

struct ResultsView: View {
    let mode: GameMode
    let result: RoundResult
    let playNext: (GameMode) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section { summary }

            if !result.words.isEmpty {
                Section("Your words") { WordRows(words: result.words) }
            }
            if !result.missedWords.isEmpty {
                MissedWordsSection(words: result.missedWords)
            }
        }
        .safeAreaInset(edge: .bottom) { actions }
    }

    private var summary: some View {
        VStack(spacing: Metrics.tightSpacing) {
            Text(headline).font(.title2.bold())
            Text(result.score, format: .number)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(.tint)
            if let detail {
                Text(detail).foregroundStyle(.secondary)
            }
            if result.foundFullWord {
                Label("You used every letter!", systemImage: "crown.fill")
                    .foregroundStyle(.orange)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.tightSpacing)
    }

    private var headline: String {
        if let outcome = result.match?.outcome { return outcome.title }
        return result.words.isEmpty ? "No words this time" : "Round over"
    }

    private var detail: String? {
        if let match = result.match {
            if let opponentScore = match.opponentScore {
                return "\(match.opponent.name) scored \(opponentScore.formatted())."
            }
            return "Waiting for \(match.opponent.name) to play."
        }
        if let answerCount = result.answerCount {
            return "You found \(result.words.count) of \(answerCount) words."
        }
        return nil
    }

    private var actions: some View {
        VStack(spacing: Metrics.tightSpacing) {
            switch mode {
            case .practice:
                Button("New letters") { playNext(.practice) }.buttonStyle(.main)
                Button("Done") { dismiss() }.controlSize(.large)
            case .duel, .daily:
                Button("Done") { dismiss() }.buttonStyle(.main)
            }
        }
        .padding(Metrics.spacing)
        .frame(maxWidth: Metrics.contentMaxWidth)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

extension Match.Outcome {
    var title: String {
        switch self {
        case .won: "You won!"
        case .lost: "You lost"
        case .tied: "It's a tie"
        }
    }
}
