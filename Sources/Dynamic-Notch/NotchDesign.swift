import SwiftUI

enum NotchDesign {
    static let panel = Color(white: 0.055)
    static let primaryText = Color(white: 0.97)
    static let secondaryText = Color(white: 0.76)
    static let card = Color.white.opacity(0.055)
    static let control = Color.white.opacity(0.10)
    static let separator = Color.white.opacity(0.10)
    static let focus = Color.accentColor
    static let accent = Color(red: 0.69, green: 0.80, blue: 1)

    static let calendar = Color(red: 1.0, green: 0.345, blue: 0.335)
    static let timer = Color(red: 1, green: 0.59, blue: 0.19)
    static let weather = Color(nsColor: .systemBlue)
    static let camera = Color(red: 0.72, green: 0.63, blue: 0.96)
    static let notes = Color(nsColor: .systemYellow)
    static let clipboard = Color(nsColor: .systemTeal)
    static let system = Color(nsColor: .systemGreen)

    static let cardRadius: CGFloat = 14
    static let controlRadius: CGFloat = 8
    static let inset: CGFloat = 14
    static let widgetSpacing: CGFloat = 8
    static let detailHeader: CGFloat = 25
    static let heading = Font.system(size: 13, weight: .semibold)
    static let panelTitle = Font.system(size: 14, weight: .semibold)
    static let caption = Font.system(size: 11, weight: .medium)
    static let supporting = Font.system(size: 11)
    static let action = Font.system(size: 11, weight: .semibold)
    static let symbol = Font.system(size: 11, weight: .semibold)
    static let dockSymbol = Font.system(size: 14, weight: .medium)
    static let reading = Font.system(size: 12, weight: .medium).monospacedDigit()
    static let routeMotion = NotchMotion.route
    static let selection = NotchMotion.selection
    static let lensMotion = Animation.spring(response: 0.30, dampingFraction: 0.93)

    static func playbackTint(_ artwork: NSColor?, fallback: Color, contrast: ColorSchemeContrast) -> Color {
        if contrast == .increased { return primaryText }
        return artwork.map(Color.init(nsColor:)) ?? fallback
    }
}

enum NotchSurfaceMode: Equatable {
    case glass, material, solid

    static var supportsGlass: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    static func resolve(prefersGlass: Bool, solid: Bool, supportsGlass: Bool = Self.supportsGlass) -> Self {
        if solid { return .solid }
        return prefersGlass && supportsGlass ? .glass : .material
    }
}

struct ItemRemovalButton: View {
    static let hitSize: CGFloat = 24
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(NotchDesign.primaryText)
                .frame(width: 18, height: 18)
                .notchGlass(in: Circle(), tint: .black.opacity(0.22))
                .frame(width: Self.hitSize, height: Self.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(radius: Self.hitSize / 2))
        .help(title)
        .accessibilityLabel(title)
    }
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
    @Environment(\.notchSurfaceMode) private var mode

    func body(content: Content) -> some View {
        if mode == .solid || reduceTransparency || contrast == .increased {
            content.background(NotchDesign.control, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.stroke(.white.opacity(0.28), lineWidth: 0.75).allowsHitTesting(false)
                    }
                }
        } else if #available(macOS 26, *), mode == .glass {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private struct NotchSurfaceModeKey: EnvironmentKey {
    static let defaultValue = NotchSurfaceMode.resolve(prefersGlass: true, solid: false)
}

extension EnvironmentValues {
    var notchSurfaceMode: NotchSurfaceMode {
        get { self[NotchSurfaceModeKey.self] }
        set { self[NotchSurfaceModeKey.self] = newValue }
    }
}
