import SwiftUI

/// One letter tile. Purely visual: wrap it in a button to make it tappable.
struct TileView: View {
    enum Style {
        case hand, word
        /// The gap a tile leaves behind.
        case empty
    }

    let letter: Character?
    var style: Style = .hand

    @ScaledMetric private var letterSize = Metrics.tileLetterSize

    var body: some View {
        GeometryReader { proxy in
            let shape = RoundedRectangle(cornerRadius: proxy.size.width * Metrics.tileCornerRatio, style: .continuous)
            shape
                .fill(fill)
                .strokeBorder(border, lineWidth: Metrics.tileBorderWidth)
                .overlay {
                    if let letter {
                        Text(String(letter).uppercased())
                            .font(.system(size: min(letterSize, proxy.size.width * 0.6), weight: .bold, design: .rounded))
                            .foregroundStyle(style == .word ? Color.white : Color.primary)
                    }
                }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: Metrics.tileMaxSize)
    }

    private var fill: Color {
        switch style {
        case .hand: Color(.secondarySystemGroupedBackground)
        case .word: .accentColor
        case .empty: Color(.quaternarySystemFill)
        }
    }

    private var border: Color {
        switch style {
        case .hand: Color(.separator)
        case .word, .empty: .clear
        }
    }
}

/// A row of tiles spelling a word.
struct TileWord: View {
    let word: String

    var body: some View {
        HStack(spacing: Metrics.tileSpacing) {
            ForEach(Array(word.enumerated()), id: \.offset) { _, letter in
                TileView(letter: letter, style: .word)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(word)
    }
}

/// Earned stars out of the maximum.
struct StarsView: View {
    let stars: Int
    let maximum: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<maximum, id: \.self) { index in
                Image(systemName: index < stars ? "star.fill" : "star")
                    .foregroundStyle(index < stars ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stars) of \(maximum) stars")
    }
}

/// Words with their points, best first. Used as list rows.
struct WordRows: View {
    let words: [ScoredWord]

    var body: some View {
        ForEach(words.sorted { ($1.points, $0.word) < ($0.points, $1.word) }) { word in
            LabeledContent {
                Text(word.points, format: .number).monospacedDigit()
            } label: {
                Text(word.word.uppercased()).fontDesign(.rounded).fontWeight(.medium)
            }
        }
    }
}

struct MissedWordsSection: View {
    let words: [String]

    var body: some View {
        Section("Words you missed") {
            Text(words.map { $0.uppercased() }.joined(separator: "  "))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
        }
    }
}

/// Explains what went wrong and, if it could help, offers another try.
struct RetryView: View {
    let error: AppError
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("That didn't work", systemImage: "exclamationmark.triangle")
        } description: {
            Text(error.message)
        } actions: {
            if error.isTemporary {
                Button("Try again") { Task { await retry() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// The main action on a screen: full width and easy to hit.
struct MainButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle)
        .controlSize(.large)
    }
}

extension PrimitiveButtonStyle where Self == MainButtonStyle {
    static var main: MainButtonStyle { MainButtonStyle() }
}

extension View {
    /// Shows an error once, then clears it.
    func errorAlert(_ error: Binding<AppError?>) -> some View {
        alert(
            error.wrappedValue?.message ?? "",
            isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })
        ) {
            Button("OK", role: .cancel) {}
        }
    }
}
