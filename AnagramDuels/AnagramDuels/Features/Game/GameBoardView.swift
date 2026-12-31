import SwiftUI

/// The board: clock and score on top, the word in the middle, the hand within thumb reach.
struct GameBoardView: View {
    let session: GameSession

    @Namespace private var tileSpace
    /// The tile being dragged. Clears itself when the finger lifts.
    @GestureState private var drag: HandDrag?
    @State private var handWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Metrics.looseSpacing) {
            header
            Spacer()
            switch session.phase {
            case .countdown(let seconds):
                countdown(seconds)
            case .playing, .finished:
                FeedbackView(feedback: session.feedback)
                wordRow
            }
            Spacer()
            handRow
            controls
        }
        .padding(Metrics.spacing)
        .frame(maxWidth: Metrics.contentMaxWidth)
        .animation(reduceMotion ? nil : Metrics.snappy, value: session.word)
        .animation(reduceMotion ? nil : Metrics.snappy, value: session.tiles)
        .sensoryFeedback(.selection, trigger: session.word.count)
        .sensoryFeedback(trigger: session.submissionCount) { _, _ in
            if case .accepted = session.feedback { .success } else { .error }
        }
        .task(id: session.submissionCount) {
            try? await Task.sleep(for: AppConfig.feedbackDuration)
            if !Task.isCancelled { session.clearFeedback() }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: Metrics.tightSpacing) {
            HStack {
                Label("\(session.secondsLeft)", systemImage: "timer")
                    .foregroundStyle(isUrgent ? Color.red : Color.primary)
                    .accessibilityLabel("\(session.secondsLeft) seconds left")
                Spacer()
                Text("^[\(session.foundWords.count) word](inflect: true)")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(session.score) pts")
                    .contentTransition(.numericText(value: Double(session.score)))
                    .animation(.default, value: session.score)
            }
            .font(.headline)
            .monospacedDigit()

            ProgressView(value: Double(session.secondsLeft), total: Double(session.rules.roundSeconds))
                .tint(isUrgent ? Color.red : Color.accentColor)
                .animation(.linear(duration: 1), value: session.secondsLeft)
                .accessibilityHidden(true)
        }
    }

    private var isUrgent: Bool {
        session.secondsLeft <= AppConfig.urgentSeconds
    }

    private func countdown(_ seconds: Int) -> some View {
        VStack {
            Text("Get ready").font(.title3).foregroundStyle(.secondary)
            Text("\(seconds)")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .contentTransition(.numericText(countsDown: true))
                .animation(.default, value: seconds)
        }
    }

    // MARK: - Tiles

    private var wordRow: some View {
        HStack(spacing: Metrics.tileSpacing) {
            ForEach(session.word) { tile in
                Button { session.remove(tile) } label: {
                    TileView(letter: tile.letter, style: .word)
                }
                .matchedGeometryEffect(id: tile.id, in: tileSpace)
                .accessibilityHint("Takes this letter out of the word")
            }
            ForEach(session.word.count..<session.tiles.count, id: \.self) { _ in
                TileView(letter: nil, style: .empty)
            }
        }
        .buttonStyle(.plain)
    }

    private var handRow: some View {
        HStack(spacing: Metrics.tileSpacing) {
            ForEach(session.tiles) { tile in
                ZStack {
                    TileView(letter: nil, style: .empty)
                    if session.phase != .playing {
                        // Same letters for everyone, revealed when the clock starts.
                        TileView(letter: nil)
                    } else if !session.isPlaced(tile) {
                        Button { session.place(tile) } label: {
                            TileView(letter: tile.letter)
                        }
                        .buttonStyle(.plain)
                        .matchedGeometryEffect(id: tile.id, in: tileSpace)
                        .accessibilityHint("Adds this letter to the word")
                        .scaleEffect(isDragged(tile) ? Metrics.tileDragScale : 1)
                        .offset(dragOffset(of: tile))
                        .highPriorityGesture(dragGesture(for: tile))
                        .animation(reduceMotion ? nil : Metrics.snappy, value: isDragged(tile))
                        // The tile under the finger must follow it exactly.
                        .transaction { if isDragged(tile) { $0.animation = nil } }
                    }
                }
                .zIndex(isDragged(tile) ? 1 : 0)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { handWidth = $0 }
        .onChange(of: drag) { _, drag in
            if let drag { session.move(drag.tile, to: targetIndex(of: drag)) }
        }
    }

    // MARK: - Dragging

    private func dragGesture(for tile: LetterTile) -> some Gesture {
        // Global, because the tile itself moves during the drag.
        DragGesture(minimumDistance: Metrics.tileDragDistance, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in
                let start = drag?.startIndex ?? session.tiles.firstIndex(of: tile) ?? 0
                drag = HandDrag(tile: tile, startIndex: start, translation: value.translation)
            }
    }

    private func isDragged(_ tile: LetterTile) -> Bool {
        drag?.tile == tile
    }

    /// Distance between the centers of two neighboring tiles.
    private var tileStep: CGFloat {
        max(1, (handWidth + Metrics.tileSpacing) / CGFloat(session.tiles.count))
    }

    private func targetIndex(of drag: HandDrag) -> Int {
        let steps = Int((drag.translation.width / tileStep).rounded())
        return min(max(drag.startIndex + steps, 0), session.tiles.count - 1)
    }

    /// Keeps the tile under the finger while its place in the row changes.
    private func dragOffset(of tile: LetterTile) -> CGSize {
        guard let drag, drag.tile == tile, let index = session.tiles.firstIndex(of: tile) else { return .zero }
        let moved = CGFloat(index - drag.startIndex) * tileStep
        return CGSize(width: drag.translation.width - moved, height: drag.translation.height)
    }

    private var controls: some View {
        HStack(spacing: Metrics.spacing) {
            Button("Shuffle", systemImage: "shuffle") { session.shuffle() }
            Button("Clear", systemImage: "delete.left") { session.clear() }
                .disabled(session.word.isEmpty)
            Button("Submit") { session.submit() }
                .buttonStyle(.main)
                .disabled(session.word.isEmpty)
                .keyboardShortcut(.defaultAction)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(session.phase != .playing)
    }
}

private struct HandDrag: Equatable {
    let tile: LetterTile
    /// Where the tile was when the drag began.
    let startIndex: Int
    let translation: CGSize
}

private struct FeedbackView: View {
    let feedback: GameSession.Feedback?

    var body: some View {
        Group {
            switch feedback {
            case .accepted(let points):
                Text("+\(points)").foregroundStyle(.green)
            case .rejected(let error):
                Text(error.message).foregroundStyle(.red)
            case nil:
                // Holds the space, so the tiles don't jump.
                Text(" ")
            }
        }
        .font(.title3.bold())
        .animation(.default, value: feedback)
    }
}
