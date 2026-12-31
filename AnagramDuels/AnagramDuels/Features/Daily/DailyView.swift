import SwiftUI

/// Today's puzzle, your result, and how everyone did.
struct DailyView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    @State private var status: DailyStatus?
    @State private var nextPuzzleAt = Date.now
    @State private var entries: [LeaderboardEntry] = []
    @State private var friendsOnly = true
    @State private var loadError: AppError?

    var body: some View {
        Group {
            if let status {
                list(status)
            } else if !app.hasServerPlayer {
                // A guest before their first round. The server has nothing on them yet.
                List { Section { today(nil) } }
            } else if let loadError {
                RetryView(error: loadError) { await load() }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Daily Challenge")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: RefreshKey(
            player: app.profile?.id, games: app.gamesRevision, friendsOnly: friendsOnly, isActive: scenePhase == .active
        )) {
            if app.hasServerPlayer, scenePhase == .active { await load() }
        }
    }

    private func list(_ status: DailyStatus) -> some View {
        List {
            Section {
                today(status)
                NavigationLink(value: PlayRoute.dailyHistory) {
                    Label("Past puzzles", systemImage: "clock.arrow.circlepath")
                }
            }

            if !app.isSignedIn {
                Section {
                    AppleSignInButton().listRowBackground(Color.clear)
                } footer: {
                    Text("Sign in to join the leaderboard and keep your streak if you change phones.")
                }
            }

            Section {
                if app.isSignedIn {
                    Picker("Show", selection: $friendsOnly) {
                        Text("Friends").tag(true)
                        Text("Everyone").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                }

                if entries.isEmpty {
                    Text("Nobody has played yet today.").foregroundStyle(.secondary)
                }
                ForEach(entries) { LeaderboardRow(entry: $0) }
            } header: {
                Text("Today's leaderboard")
            }
        }
        .refreshable { await load() }
    }

    private func today(_ status: DailyStatus?) -> some View {
        VStack(spacing: Metrics.spacing) {
            Text(status?.puzzleDate.title ?? "Today's puzzle").font(.headline)
            if let status, status.streak > 0 {
                Label("\(status.streak)-day streak", systemImage: "flame.fill").foregroundStyle(.orange)
            }

            if let status, let round = status.round, round.isFinished {
                Text(round.score, format: .number)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(.tint)
                StarsView(
                    stars: app.rules.stars(score: round.score, target: status.targetScore),
                    maximum: app.rules.starThresholds.count
                )
                Text("Next puzzle in \(nextPuzzleAt, style: .relative)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("Same letters for everyone. You get one try.").foregroundStyle(.secondary)
                Button(status?.round == nil ? "Play today's puzzle" : "Resume") { app.activeGame = .daily }
                    .buttonStyle(.main)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.tightSpacing)
    }

    private func load() async {
        do {
            async let newStatus = app.api.dailyStatus()
            async let newEntries = app.api.dailyLeaderboard(friendsOnly: app.isSignedIn && friendsOnly)
            let (status, entries) = try await (newStatus, newEntries)
            self.status = status
            self.entries = entries
            nextPuzzleAt = .now + status.secondsUntilNext
            loadError = nil
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }
}

private struct RefreshKey: Hashable {
    let player: UUID?
    let games: Int
    let friendsOnly: Bool
    let isActive: Bool
}

private struct LeaderboardRow: View {
    let entry: LeaderboardEntry

    var body: some View {
        HStack {
            Text("\(entry.rank)")
                .foregroundStyle(.secondary)
                .frame(minWidth: Metrics.looseSpacing, alignment: .leading)
            VStack(alignment: .leading) {
                Text(entry.isMe ? "You" : entry.name)
                Text("^[\(entry.wordCount) word](inflect: true)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(entry.score, format: .number)
        }
        .monospacedDigit()
        .fontWeight(entry.isMe ? .bold : .regular)
        .accessibilityElement(children: .combine)
    }
}
