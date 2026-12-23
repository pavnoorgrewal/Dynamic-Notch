import SwiftUI

/// SwiftUI transitions accompany the frame spring. The frame itself is sampled by AppKit.
enum NotchMotion {
    static let route = Animation.smooth(duration: 0.23)
    static let selection = Animation.snappy(duration: 0.25, extraBounce: 0.01)
    static let hover = Animation.easeOut(duration: 0.13)
    static let artwork = Animation.smooth(duration: 0.24)
    static let press = Animation.easeOut(duration: 0.10)
    static let artworkGrace: Duration = .milliseconds(220)

    static let openingFrequency: CGFloat = 25
    static let closingFrequency: CGFloat = 31
    static let maximumSpringTime: TimeInterval = 0.46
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
