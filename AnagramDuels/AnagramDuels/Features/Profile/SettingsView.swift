import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    @State private var error: AppError?
    @State private var isConfirmingDelete = false
    @State private var needsSystemPermission = false

    var body: some View {
        Form {
            if let profile = app.profile {
                Section {
                    Picker("Appearance", selection: setting(\.themeMode, of: profile)) {
                        ForEach(ThemeMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("Notifications", isOn: setting(\.notificationsEnabled, of: profile))
                        .onChange(of: profile.notificationsEnabled) { _, isOn in
                            if isOn { Task { needsSystemPermission = await !app.notifications.requestPermission() } }
                        }
                } footer: {
                    Text("Get told when it's your turn, when a duel ends, and when someone adds you.")
                }
            }
            Section {
                Button("Sign out") { Task { await app.signOut() } }
                Button("Delete account", role: .destructive) { isConfirmingDelete = true }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert($error)
        .alert("Notifications are off for Anagram Duels", isPresented: $needsSystemPermission) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            Button("Not now", role: .cancel) {}
        }
        .confirmationDialog("Delete your account?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { Task { await delete() } }
        } message: {
            Text("This permanently deletes your profile, friends, duels and progress.")
        }
    }

    /// A binding that saves the whole profile when one setting changes.
    private func setting<Value>(_ keyPath: WritableKeyPath<Profile, Value>, of profile: Profile) -> Binding<Value> {
        Binding {
            profile[keyPath: keyPath]
        } set: { newValue in
            var changed = profile
            changed[keyPath: keyPath] = newValue
            let updated = changed
            Task {
                do { try await app.updateProfile(updated) } catch { self.error = AppError(error) }
            }
        }
    }

    private func delete() async {
        do {
            try await app.deleteAccount()
        } catch {
            self.error = AppError(error)
        }
    }
}
