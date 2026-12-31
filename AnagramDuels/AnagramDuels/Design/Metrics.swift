import SwiftUI

/// Sizes and timings shared by all screens.
enum Metrics {
    static let spacing: CGFloat = 16
    static let tightSpacing: CGFloat = 8
    static let looseSpacing: CGFloat = 32

    static let tileSpacing: CGFloat = 8
    static let tileMaxSize: CGFloat = 72
    /// Corner radius as a share of the tile's size.
    static let tileCornerRatio: CGFloat = 0.2
    static let tileLetterSize: CGFloat = 30
    /// How far a finger moves before a tap becomes a drag.
    static let tileDragDistance: CGFloat = 8
    /// A dragged tile grows a little, so it looks picked up.
    static let tileDragScale: CGFloat = 1.1
    static let tileBorderWidth: CGFloat = 1.5

    static let cardCornerRadius: CGFloat = 16
    /// Keeps content readable on iPad.
    static let contentMaxWidth: CGFloat = 520
    static let buttonHeight: CGFloat = 50

    static let snappy = Animation.snappy(duration: 0.22)
}
