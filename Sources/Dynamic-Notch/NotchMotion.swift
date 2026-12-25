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
            case .hoverEnter: 30.0      // ~195 ms settled (target 140–200 ms)
            case .hoverExit: 27.0       // ~217 ms settled (target 160–220 ms)
            case .previewEnter: 20.0    // ~270 ms settled (target 240–320 ms)
            case .previewExit: 24.0     // ~244 ms settled (target 200–280 ms)
            case .expand: 13.0          // ~375 ms settled (target 350–450 ms)
            case .collapse: 19.0        // ~308 ms settled (target 280–380 ms)
            case .routeSwitch: 15.0     // ~351 ms settled (target 320–420 ms)
            case .calendarExpand: 15.0  // ~345 ms settled (target 320–420 ms)
            case .detailEnter: 14.0
            case .detailReturn: 17.0
            case .liveActivity: 22.0    // ~240 ms settled
            }
        }

        var dampingRatio: Double {
            switch self {
            case .hoverEnter: 1.00
            case .hoverExit: 1.00
            case .previewEnter: 0.96
            case .previewExit: 1.00
            case .expand: 0.91          // Soft Dynamic Island settle (<0.2% overshoot)
            case .collapse: 1.00        // Clean critically damped tuck
            case .routeSwitch: 0.95
            case .calendarExpand: 0.94
            case .detailEnter: 0.94
            case .detailReturn: 0.97
            case .liveActivity: 0.95
            }
        }

        var preventsHorizontalContraction: Bool {
            self == .previewEnter || self == .hoverEnter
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
        insertion: .opacity.combined(with: .offset(y: 4)).animation(.easeOut(duration: 0.16).delay(0.07)),
        removal: .opacity.animation(.easeOut(duration: 0.10))
    )
    static let calendarRoute = Animation.smooth(duration: 0.36)
    static let monthSwitch = Animation.smooth(duration: 0.19)
    static let soundOutput = Animation.spring(response: 0.27, dampingFraction: 0.92)
    static let selection = Animation.spring(response: 0.28, dampingFraction: 0.90)
    static let hover = Animation.easeOut(duration: 0.16)
    static let artwork = Animation.smooth(duration: 0.26)
    static let press = Animation.spring(response: 0.16, dampingFraction: 0.85)
    static let navigationPointerGrace: TimeInterval = 0.40
    static let artworkGrace: Duration = .milliseconds(220)

    static let openingFrequency: CGFloat = CGFloat(TransitionKind.expand.frequency)
    static let closingFrequency: CGFloat = CGFloat(TransitionKind.collapse.frequency)
    static let maximumSpringTime: TimeInterval = 0.72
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
