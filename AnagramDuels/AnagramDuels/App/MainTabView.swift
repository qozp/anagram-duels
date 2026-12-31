import SwiftUI

struct MainTabView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app

        TabView(selection: $app.selectedTab) {
            Tab("Play", systemImage: "square.grid.3x2.fill", value: AppTab.play) {
                PlayView()
            }
            .badge(app.duelsToPlay)
            Tab("Profile", systemImage: "person.crop.circle", value: AppTab.profile) {
                ProfileView()
            }
        }
        .fullScreenCover(item: $app.activeGame, onDismiss: app.gamesChanged) { mode in
            GameScreen(mode: mode)
        }
    }
}
