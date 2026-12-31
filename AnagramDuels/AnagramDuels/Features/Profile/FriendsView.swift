import SwiftUI

/// Find people, answer requests, manage friends and blocks.
struct FriendsView: View {
    @Environment(AppModel.self) private var app

    @State private var people: [Player]?
    @State private var results: [Player] = []
    @State private var query = ""
    @State private var loadError: AppError?
    @State private var actionError: AppError?
    /// Goes up after every change, to refresh the lists.
    @State private var changes = 0

    var body: some View {
        List {
            if isSearching {
                Section {
                    if results.isEmpty {
                        Text("No players found").foregroundStyle(.secondary)
                    }
                    ForEach(results) { row($0) }
                }
            } else if let people {
                section("Requests", people.filter { $0.relationship == .incoming })
                section("Friends", people.filter { $0.relationship == .friend })
                section("Waiting for an answer", people.filter { $0.relationship == .outgoing })
                section("Blocked", people.filter { $0.relationship == .blocked })
                if let username = app.profile?.username {
                    Section {
                        ShareLink(item: "Play me in Anagram Duels! My username is \(username).") {
                            Label("Share your username", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            } else if let loadError {
                RetryView(error: loadError) { changes += 1 }
            }
        }
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find players by username")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task(id: changes) { await load() }
        .task(id: SearchKey(query: query, changes: changes)) { await search() }
        .refreshable { await load() }
        .errorAlert($actionError)
    }

    private var isSearching: Bool {
        query.count >= app.rules.userSearchMinChars
    }

    // MARK: - Rows

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ players: [Player]) -> some View {
        if !players.isEmpty {
            Section(title) { ForEach(players) { row($0) } }
        }
    }

    private func row(_ player: Player) -> some View {
        HStack {
            PlayerLabel(player: player)
            Spacer()
            switch player.relationship {
            case .incoming:
                actionButton("Accept") { try await app.api.acceptFriendRequest(from: player.id) }
                    .buttonStyle(.borderedProminent)
            case .outgoing:
                Text("Requested").foregroundStyle(.secondary)
            case .friend:
                Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("Friend")
            case .blocked:
                actionButton("Unblock") { try await app.api.removeFriend(player.id) }
                    .buttonStyle(.bordered)
            case .stranger, nil:
                actionButton("Add") { try await app.api.sendFriendRequest(to: player.id) }
                    .buttonStyle(.bordered)
            }
            if player.relationship != .blocked {
                Menu("More", systemImage: "ellipsis") {
                    if let title = removeTitle(for: player) {
                        actionButton(title, role: .destructive) { try await app.api.removeFriend(player.id) }
                    }
                    actionButton("Block", role: .destructive) { try await app.api.blockPlayer(player.id) }
                }
                .labelStyle(.iconOnly)
            }
        }
        // Without this, tapping anywhere in a list row presses every button in it.
        .buttonStyle(.borderless)
    }

    private func removeTitle(for player: Player) -> LocalizedStringKey? {
        switch player.relationship {
        case .friend: "Remove friend"
        case .incoming: "Decline"
        case .outgoing: "Withdraw request"
        case .stranger, .blocked, nil: nil
        }
    }

    private func actionButton(
        _ title: LocalizedStringKey,
        role: ButtonRole? = nil,
        action: @escaping () async throws -> Void
    ) -> some View {
        Button(title, role: role) {
            Task {
                do {
                    try await action()
                } catch {
                    actionError = AppError(error)
                }
                changes += 1
            }
        }
    }

    // MARK: - Loading

    private func load() async {
        do {
            people = try await app.api.listFriends()
            loadError = nil
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }

    private func search() async {
        guard isSearching else {
            results = []
            return
        }
        do {
            // Typing another letter cancels this task, so only the last query is sent.
            try await Task.sleep(for: AppConfig.searchDelay)
            results = try await app.api.searchPlayers(query: query)
        } catch {
            if !error.isCancellation { actionError = AppError(error) }
        }
    }
}

private struct SearchKey: Hashable {
    let query: String
    let changes: Int
}
