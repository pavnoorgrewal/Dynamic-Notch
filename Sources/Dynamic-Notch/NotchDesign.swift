import SwiftUI

enum NotchDesign {
    static let panel = Color(white: 0.055)
    static let card = Color.white.opacity(0.065)
    static let cardRadius: CGFloat = 14
    static let inset: CGFloat = 14
    static let widgetSpacing: CGFloat = 8
    static let detailHeader: CGFloat = 25
    static let heading = Font.system(size: 13, weight: .semibold)
    static let caption = Font.system(size: 11, weight: .medium)
    static let symbol = Font.system(size: 11, weight: .semibold)
    static let reading = Font.system(size: 12, weight: .medium).monospacedDigit()
    static let routeMotion = NotchMotion.route
    static let selection = NotchMotion.selection
}

extension View {
    func notchGlass<S: Shape>(in shape: S, tint: Color = .clear, interactive: Bool = false) -> some View {
        modifier(NotchGlassSurface(shape: shape, tint: tint, interactive: interactive))
    }
}

private struct NotchGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notchGlassEnabled) private var enabled

    func body(content: Content) -> some View {
        if #available(macOS 26, *), enabled && !reduceTransparency && contrast != .increased {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else if enabled && !reduceTransparency && contrast != .increased {
            content.background(.ultraThinMaterial, in: shape)
        } else {
            content.background(Color(white: contrast == .increased ? 0.18 : 0.13), in: shape)
        }
    }
}

private struct NotchGlassEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var notchGlassEnabled: Bool {
        get { self[NotchGlassEnabledKey.self] }
        set { self[NotchGlassEnabledKey.self] = newValue }
    }
}
