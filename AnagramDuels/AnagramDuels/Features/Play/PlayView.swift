import SwiftUI

/// The first tab: every way to play, one tap away.
struct PlayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    @State private var daily: DailyStatus?

    var body: some View {
        @Bindable var app = app

        NavigationStack(path: $app.playPath) {
            List {
                Section {
                    NavigationLink(value: PlayRoute.daily) {
                        ModeLabel(title: "Daily Challenge", detail: dailyDetail, systemImage: "calendar", color: .orange)
                    }
                }
                Section {
                    NavigationLink(value: PlayRoute.duels) {
                        ModeLabel(title: "Duels", detail: "Same letters, you against a friend", systemImage: "person.2.fill", color: .accentColor)
                    }
                    .badge(app.duelsToPlay)
                }
                Section {
                    Button { app.activeGame = .practice } label: {
                        ModeLabel(title: "Practice", detail: "Random letters, as often as you like", systemImage: "shuffle", color: .green)
                    }
                    .tint(.primary)
                }
            }
            .navigationTitle("Anagram Duels")
            .navigationDestination(for: PlayRoute.self) { route in
                switch route {
                case .daily: DailyView()
                case .dailyHistory: DailyHistoryView()
                case .dailyResult(let result): DailyResultView(result: result)
                case .duels: DuelsView()
                case .duel(let matchID): DuelDetailView(matchID: matchID).id(matchID)
                }
            }
        }
        // Refresh when signing in, after a game, and when coming back to the app.
        .task(id: RefreshKey(player: app.profile?.id, games: app.gamesRevision, isActive: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            await app.refreshDuelsToPlay()
            // If this fails, the row just keeps its general description.
            if app.hasServerPlayer {
                daily = try? await app.api.dailyStatus()
            } else {
                daily = nil
            }
        }
    }

    private var dailyDetail: LocalizedStringKey {
        guard let round = daily?.round, round.isFinished else {
            return "One puzzle a day, the same for everyone"
        }
        return "Done for today: \(round.score) points"
    }
}

private struct RefreshKey: Hashable {
    let player: UUID?
    let games: Int
    let isActive: Bool
}

private struct ModeLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let systemImage: String
    let color: Color

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(color)
        }
        .padding(.vertical, Metrics.tightSpacing)
    }
}
