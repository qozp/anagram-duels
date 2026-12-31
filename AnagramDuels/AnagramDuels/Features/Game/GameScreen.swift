import SwiftUI

/// Covers the whole screen from the countdown to the results.
struct GameScreen: View {
    let mode: GameMode
    @Environment(AppModel.self) private var app

    @State private var model: GameModel?

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    GameStageView(model: model) { play($0) }
                        // A new round is a new view, with its own clock.
                        .id(ObjectIdentifier(model))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
        }
        .interactiveDismissDisabled()
        .onAppear { if model == nil { play(mode) } }
    }

    private func play(_ mode: GameMode) {
        model = GameModel(mode: mode, app: app)
    }
}

private struct GameStageView: View {
    let model: GameModel
    let playNext: (GameMode) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var isConfirmingExit = false

    var body: some View {
        content
            .navigationTitle(model.mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: close)
                }
                if isPlaying {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Finish", action: finishEarly)
                    }
                }
            }
            .confirmationDialog("End this round?", isPresented: $isConfirmingExit, titleVisibility: .visible) {
                Button("End round", role: .destructive) { model.endEarly() }
                Button("Keep playing", role: .cancel) {}
            } message: {
                Text("The words you've found so far will be your result. You can't play this round again.")
            }
            .task { await model.play() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { Task { await model.saveCheckpoint() } }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .loading:
            ProgressView()
        case .playing(let session):
            GameBoardView(session: session)
        case .saving:
            ProgressView("Saving your result…")
        case .saveFailed(let error):
            RetryView(error: error) { await model.finish() }
        case .finished(let result):
            ResultsView(mode: model.mode, result: result, playNext: playNext)
        case .failed(let error):
            RetryView(error: error) { await model.retryStart() }
        }
    }

    /// False during the countdown, when there is nothing to finish yet.
    private var isPlaying: Bool {
        if case .playing(let session) = model.stage { session.phase == .playing } else { false }
    }

    /// Goes to the results without waiting for the clock.
    private func finishEarly() {
        if model.mode.isServerRound {
            isConfirmingExit = true
        } else {
            model.endEarly()
        }
    }

    private func close() {
        if case .playing = model.stage, model.mode.isServerRound {
            isConfirmingExit = true
        } else {
            dismiss()
        }
    }
}
