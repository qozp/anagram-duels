import AuthenticationServices
import SwiftUI

/// Sign in with Apple, including progress and errors. Used wherever an account is needed.
struct AppleSignInButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var isWorking = false
    @State private var error: AppError?

    var body: some View {
        SignInWithAppleButton(.continue) { request in
            app.prepareSignIn(request)
        } onCompletion: { result in
            Task { await complete(result) }
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        // The system button only picks up a new style when it is rebuilt.
        .id(colorScheme)
        .frame(height: Metrics.buttonHeight)
        .frame(maxWidth: Metrics.contentMaxWidth)
        .opacity(isWorking ? 0.5 : 1)
        .overlay { if isWorking { ProgressView() } }
        .disabled(isWorking)
        .errorAlert($error)
    }

    private func complete(_ result: Result<ASAuthorization, any Error>) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await app.completeSignIn(result)
        } catch {
            self.error = AppError(error)
        }
    }
}

/// Shown to guests in place of features that need an account.
struct SignInPrompt: View {
    let title: LocalizedStringKey
    let systemImage: String
    let message: LocalizedStringKey

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            AppleSignInButton()
        }
    }
}
