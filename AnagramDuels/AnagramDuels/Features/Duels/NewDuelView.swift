import SwiftUI

/// Pick a friend and the duel exists. No further steps.
struct NewDuelView: View {
    let onCreated: (UUID) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var friends: [Player]?
    @State private var loadError: AppError?
    @State private var actionError: AppError?
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            Group {
                if let friends, friends.isEmpty {
                    ContentUnavailableView {
                        Label("Add a friend first", systemImage: "person.badge.plus")
                    } description: {
                        Text("Duels are between friends.")
                    } actions: {
                        NavigationLink("Find friends") { FriendsView() }.buttonStyle(.borderedProminent)
                    }
                } else if let friends {
                    List(friends) { friend in
                        Button { Task { await challenge(friend) } } label: { PlayerLabel(player: friend) }
                            .tint(.primary)
                    }
                    .disabled(isCreating)
                } else if let loadError {
                    RetryView(error: loadError) { await load() }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Challenge a friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await load() }
            .errorAlert($actionError)
        }
    }

    private func load() async {
        do {
            friends = try await app.api.listFriends().filter { $0.relationship == .friend }
            loadError = nil
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }

    private func challenge(_ friend: Player) async {
        isCreating = true
        defer { isCreating = false }
        do {
            let matchID = try await app.api.createMatch(opponentID: friend.id)
            // The first challenge is when "tell me when they've played" makes sense.
            await app.notifications.requestPermission()
            onCreated(matchID)
        } catch {
            actionError = AppError(error)
        }
    }
}

struct PlayerLabel: View {
    let player: Player

    var body: some View {
        VStack(alignment: .leading) {
            Text(player.name)
            if player.displayName != nil {
                Text("@\(player.username)").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
