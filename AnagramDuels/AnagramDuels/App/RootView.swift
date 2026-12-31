import SwiftUI

/// Decides between loading, welcome and the game itself.
struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.account {
            case .loading:
                ProgressView()
            case .signedOut:
                WelcomeView()
            case .guest, .signedIn:
                MainTabView()
            case .unavailable(let error):
                VStack(spacing: Metrics.spacing) {
                    RetryView(error: error) { await app.loadProfile() }
                    Button("Sign out", role: .destructive) {
                        Task { await app.signOut() }
                    }
                }
            }
        }
        .preferredColorScheme(app.profile?.themeMode.colorScheme)
        .task { await app.start() }
        .task { await app.observeSignOut() }
    }
}

extension ThemeMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}
