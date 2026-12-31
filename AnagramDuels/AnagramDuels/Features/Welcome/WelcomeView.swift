import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: Metrics.looseSpacing) {
            Spacer()
            TileWord(word: "DUEL")
            VStack(spacing: Metrics.tightSpacing) {
                Text("Anagram Duels").font(.largeTitle.bold())
                Text("Six letters. One minute. Find more words than your friends.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: Metrics.spacing) {
                AppleSignInButton()
                Button("Play as guest") { app.continueAsGuest() }
                    .controlSize(.large)
                Text("Guests can practice and play the Daily Challenge. Sign in to duel friends.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(Metrics.spacing)
        .frame(maxWidth: Metrics.contentMaxWidth)
    }
}
