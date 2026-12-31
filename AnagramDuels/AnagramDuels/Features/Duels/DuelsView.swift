import SwiftUI

/// All duels: the ones waiting for you first.
struct DuelsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    @State private var matches: [Match]?
    @State private var loadError: AppError?
    @State private var isChoosingFriend = false

    var body: some View {
        content
            .navigationTitle("Duels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if app.isSignedIn {
                    Button("New duel", systemImage: "plus") { isChoosingFriend = true }
                }
            }
            .sheet(isPresented: $isChoosingFriend) {
                NewDuelView { matchID in
                    isChoosingFriend = false
                    app.openDuel(matchID)
                }
            }
            // Reload when signing in, after a game, and when coming back to the app.
            .task(id: RefreshKey(player: app.profile?.id, games: app.gamesRevision, isActive: scenePhase == .active)) {
                if app.isSignedIn, scenePhase == .active { await load() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !app.isSignedIn {
            SignInPrompt(
                title: "Play against friends",
                systemImage: "person.2",
                message: "Sign in to challenge friends. You both get the same letters and play whenever you have a minute."
            )
        } else if let matches, matches.isEmpty {
            ContentUnavailableView {
                Label("No duels yet", systemImage: "person.2")
            } description: {
                Text("Challenge a friend. You both get the same letters.")
            } actions: {
                Button("New duel") { isChoosingFriend = true }.buttonStyle(.borderedProminent)
            }
        } else if let matches {
            list(of: matches)
        } else if let loadError {
            RetryView(error: loadError) { await load() }
        } else {
            ProgressView()
        }
    }

    private func list(of matches: [Match]) -> some View {
        List {
            section("Your turn", matches.filter(\.isMyTurn))
            section("Waiting for friends", matches.filter { $0.status == .active && !$0.isMyTurn })
            section("Finished", matches.filter { $0.status != .active })
        }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ matches: [Match]) -> some View {
        if !matches.isEmpty {
            Section(title) {
                ForEach(matches) { match in
                    NavigationLink(value: PlayRoute.duel(match.id)) { DuelRow(match: match) }
                }
            }
        }
    }

    private func load() async {
        do {
            let loaded = try await app.api.listMatches()
            matches = loaded
            loadError = nil
            app.duelsToPlay = loaded.count(where: \.isMyTurn)
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }
}

private struct RefreshKey: Hashable {
    let player: UUID?
    let games: Int
    let isActive: Bool
}

private struct DuelRow: View {
    let match: Match

    var body: some View {
        LabeledContent {
            if let mine = match.myScore, let theirs = match.opponentScore {
                Text("\(mine) – \(theirs)").monospacedDigit()
            }
        } label: {
            Text(match.opponent.name)
            Text(match.summary)
        }
    }
}

extension Match {
    /// One line saying where the duel stands.
    var summary: String {
        switch status {
        case .active:
            switch myState {
            case .finished: "They have until \(expiresAt.formatted(date: .abbreviated, time: .omitted))"
            case .playing: "Your clock is running!"
            case .notStarted: opponentFinished ? "They've played. Beat their score!" : "Play when you have a minute"
            }
        case .completed: outcome?.title ?? "Finished"
        case .declined: "Declined"
        case .canceled: "Canceled"
        case .expired: "Ran out of time"
        }
    }
}
