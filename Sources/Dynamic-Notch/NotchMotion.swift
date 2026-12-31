import SwiftUI

/// Centralized motion policy inspired by Apple's Dynamic Island.
/// AppKit samples the window frame spring; SwiftUI transitions share matching curves and timings.
enum NotchMotion {
    /// Physical spring profiles for the AppKit notch frame.
    /// Frequency is ω = √k (rad/s); damping ratio ζ = c / (2ω).
    enum TransitionKind: Equatable {
        case hoverEnter
        case hoverExit
        case previewEnter
        case previewExit
        case expand
        case collapse
        case routeSwitch
        case calendarExpand
        case detailEnter
        case detailReturn
        case liveActivity

        var frequency: Double {
            switch self {
            case .hoverEnter: 32
            case .hoverExit: 28
            case .previewEnter: 24
            case .previewExit: 28
            case .expand: 24
            case .collapse: 29
            case .routeSwitch, .calendarExpand, .detailEnter: 22
            case .detailReturn: 25
            case .liveActivity: 25
            }
        }

        var minimumDuration: TimeInterval {
            switch self {
            case .hoverEnter: 0.14
            case .hoverExit: 0.16
            case .previewEnter: 0.24
            case .previewExit: 0.20
            case .expand, .detailEnter: 0.35
            case .collapse: 0.28
            case .routeSwitch, .calendarExpand: 0.32
            case .detailReturn: 0.30
            case .liveActivity: 0.16
            }
        }
    }

    static func transition(from previous: NotchPresentation, to next: NotchPresentation) -> TransitionKind {
        switch (previous, next) {
        case (.mediaPreview, .expanded), (.mediaPreview, .detail):
            return .expand
        case (.mediaPreview, _):
            return .previewExit
        case (_, .mediaPreview):
            return .previewEnter
        case (.expanded(let oldTab, _), .expanded(let newTab, _)):
            if oldTab == .agenda || newTab == .agenda { return .calendarExpand }
            return .routeSwitch
        case let (.detail(child), .detail(parent)) where child.parent == .detail(parent):
            return .detailReturn
        case (.expanded, .detail), (.detail, .detail):
            return .detailEnter
        case (.detail, .expanded):
            return .detailReturn
        case (.expanded, _), (.detail, _):
            return .collapse
        case (_, .expanded), (_, .detail):
            return .expand
        case (.hover, .idle), (.hover, .compact):
            return .hoverExit
        case (_, .hover):
            return .hoverEnter
        default:
            return .liveActivity
        }
    }

    // Matching SwiftUI curves for content, navigation, and controls.
    static let route = Animation.smooth(duration: 0.36)
    static let detailContent = AnyTransition.asymmetric(
        insertion: .opacity.animation(.smooth(duration: 0.23)),
        removal: .opacity.animation(.smooth(duration: 0.21))
    )
    static let monthSwitch = Animation.smooth(duration: 0.19)
    static let soundOutput = Animation.spring(response: 0.27, dampingFraction: 0.92)
    static let selection = Animation.spring(response: 0.28, dampingFraction: 0.90)
    static let itemRemoval = AnyTransition.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 0.94)))
    static let hover = Animation.easeOut(duration: 0.16)
    static let artwork = Animation.smooth(duration: 0.26)
    static let artworkFlipStart = Animation.easeOut(duration: 0.16)
    static let artworkFlipFinish = Animation.smooth(duration: 0.24)
    static let press = Animation.spring(response: 0.16, dampingFraction: 0.85)
    static let navigationPointerGrace: TimeInterval = 0.40

    static let maximumFrameStep: TimeInterval = 1 / 30
}

private struct NotchIsClosingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var notchIsClosing: Bool {
        get { self[NotchIsClosingKey.self] }
        set { self[NotchIsClosingKey.self] = newValue }
    }
}
