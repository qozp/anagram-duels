import SwiftUI

struct DuelDetailView: View {
    let matchID: UUID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var match: Match?
    @State private var loadError: AppError?
    @State private var actionError: AppError?

    var body: some View {
        Group {
            if let match {
                detail(match)
            } else if let loadError {
                RetryView(error: loadError) { await load() }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(match.map { "vs \($0.opponent.name)" } ?? "Duel")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.gamesRevision) { await load() }
        .errorAlert($actionError)
    }

    private func detail(_ match: Match) -> some View {
        List {
            Section { scoreboard(match) }

            if let seedWord = match.seedWord {
                Section("The letters") {
                    TileWord(word: seedWord).frame(maxWidth: .infinity)
                }
            }
            if let words = match.myWords {
                Section("Your words") { wordList(words) }
            }
            if let words = match.opponentWords {
                Section("\(match.opponent.name)'s words") { wordList(words) }
            }
        }
        .refreshable { await load() }
        .safeAreaInset(edge: .bottom) {
            if match.isMyTurn { actions(match) }
        }
    }

    private func scoreboard(_ match: Match) -> some View {
        VStack(spacing: Metrics.spacing) {
            Text(match.outcome?.title ?? match.summary)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            HStack {
                scoreColumn("You", score: match.myScore, isHidden: false)
                scoreColumn(match.opponent.name, score: match.opponentScore, isHidden: match.opponentFinished)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.tightSpacing)
    }

    private func scoreColumn(_ name: String, score: Int?, isHidden: Bool) -> some View {
        VStack {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            if let score {
                Text(score, format: .number).font(.system(.title, design: .rounded, weight: .bold))
            } else if isHidden {
                Image(systemName: "eye.slash").font(.title).accessibilityLabel("Hidden until you've both played")
            } else {
                Text("–").font(.title).accessibilityLabel("Not played yet")
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func wordList(_ words: [ScoredWord]) -> some View {
        if words.isEmpty {
            Text("No words").foregroundStyle(.secondary)
        } else {
            WordRows(words: words)
        }
    }

    private func actions(_ match: Match) -> some View {
        VStack(spacing: Metrics.tightSpacing) {
            Button(match.myState == .playing ? "Resume" : "Play now") {
                app.activeGame = .duel(matchID: match.id)
            }
            .buttonStyle(.main)
            if match.myState == .notStarted {
                Button(match.isChallenger ? "Cancel duel" : "Decline", role: .destructive) {
                    Task { await close(match) }
                }
            }
        }
        .padding(Metrics.spacing)
        .frame(maxWidth: Metrics.contentMaxWidth)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func load() async {
        do {
            match = try await app.api.matchDetail(id: matchID)
            loadError = nil
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }

    private func close(_ match: Match) async {
        do {
            try await app.api.closeMatch(id: match.id)
            app.gamesChanged()
            dismiss()
        } catch {
            actionError = AppError(error)
        }
    }
}
