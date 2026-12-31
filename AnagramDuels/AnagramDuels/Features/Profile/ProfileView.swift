import SwiftUI

struct ProfileView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                if let profile = app.profile {
                    SignedInProfileView(profile: profile)
                } else {
                    SignInPrompt(
                        title: "Playing as guest",
                        systemImage: "person.crop.circle",
                        message: "Sign in to duel friends and join the daily leaderboard. Your streak comes with you."
                    )
                    .toolbar {
                        Button("Leave guest mode") { app.leaveGuestMode() }
                    }
                }
            }
            .navigationTitle("Profile")
        }
    }
}

private struct SignedInProfileView: View {
    let profile: Profile

    @Environment(AppModel.self) private var app
    @State private var stats: PlayerStats?
    @State private var loadError: AppError?

    var body: some View {
        List {
            Section {
                NavigationLink { EditProfileView(profile: profile) } label: {
                    VStack(alignment: .leading) {
                        Text(profile.displayName ?? profile.username).font(.title3.bold())
                        Text("@\(profile.username)").foregroundStyle(.secondary)
                    }
                }
                NavigationLink { FriendsView() } label: { Label("Friends", systemImage: "person.2") }
                NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
            }
            if let stats {
                Section("Duels") {
                    LabeledContent("Played", value: stats.duelsPlayed, format: .number)
                    LabeledContent("Won – Lost – Tied", value: "\(stats.duelsWon) – \(stats.duelsLost) – \(stats.duelsTied)")
                    LabeledContent("Win streak", value: stats.winStreak, format: .number)
                    LabeledContent("Best win streak", value: stats.bestWinStreak, format: .number)
                }
                Section("Daily Challenge") {
                    LabeledContent("Played", value: stats.dailyPlayed, format: .number)
                    LabeledContent("Current streak", value: stats.dailyStreak, format: .number)
                    LabeledContent("Best streak", value: stats.bestDailyStreak, format: .number)
                }
            } else if let loadError {
                Section { Text(loadError.message).foregroundStyle(.secondary) }
            }
        }
        .task(id: app.gamesRevision) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            stats = try await app.api.fetchStats()
            loadError = nil
        } catch {
            if !error.isCancellation { loadError = AppError(error) }
        }
    }
}

private struct EditProfileView: View {
    let profile: Profile

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var username: String
    @State private var isSaving = false
    @State private var error: AppError?

    init(profile: Profile) {
        self.profile = profile
        _displayName = State(initialValue: profile.displayName ?? "")
        _username = State(initialValue: profile.username)
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $displayName)
                    .textContentType(.givenName)
            }
            Section {
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: username) { _, new in username = new.lowercased() }
            } header: {
                Text("Username")
            } footer: {
                Text("Friends find you by this. \(AppConfig.usernameLength.lowerBound)–\(AppConfig.usernameLength.upperBound) letters, numbers or underscores.")
            }
        }
        .navigationTitle("Edit profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(!isValid || isSaving || edited == profile)
            }
        }
        .errorAlert($error)
    }

    private var edited: Profile {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        var edited = profile
        edited.displayName = name.isEmpty ? nil : name
        edited.username = username
        return edited
    }

    private var isValid: Bool {
        AppConfig.usernameLength.contains(username.count)
            && username.wholeMatch(of: /[a-z0-9_]+/) != nil
            && (edited.displayName?.count ?? 0) <= AppConfig.displayNameMaxLength
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await app.updateProfile(edited)
            dismiss()
        } catch {
            self.error = AppError(error)
        }
    }
}
