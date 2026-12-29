import AppKit
import SwiftUI

enum SettingsAppearance: String, Codable, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: Self { self }

    var appKit: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum NotchAccent: String, Codable, CaseIterable, Identifiable {
    case standard = "Default", blue = "Blue", purple = "Purple", orange = "Orange", mint = "Mint"
    var id: Self { self }
    var color: Color {
        switch self {
        case .standard: accent
        case .blue: .blue
        case .purple: .purple
        case .orange: .orange
        case .mint: .mint
        }
    }
}

enum NotchStartup: String, Codable, CaseIterable, Identifiable {
    case compact = "Start collapsed", expanded = "Open the default page", settings = "Open Settings"
    var id: Self { self }
}

enum NotchStartPage: String, Codable, CaseIterable, Identifiable {
    case home = "Home", library = "Widget Library", media = "Now Playing"
    case agenda = "Calendar", shelf = "File Shelf", clipboard = "Clipboard"
    var id: Self { self }
    var title: String { self == .shelf ? "Drop Box" : rawValue }
    var tab: DynamicNotchTab {
        switch self {
        case .home: .today
        case .library: .library
        case .media: .media
        case .agenda: .agenda
        case .shelf: .shelf
        case .clipboard: .clipboard
        }
    }
}

enum MediaSessionPolicy: String, Codable, CaseIterable, Identifiable {
    case keepPaused = "Keep the last session", playingOnly = "Show active playback only"
    var id: Self { self }
}

struct NotchExperience: Codable, Equatable {
    var appearance = SettingsAppearance.system
    var glass = true
    var transparency = 0.50
    var accent = NotchAccent.standard
    var compactWidth = 1.0
    var compactHeight = 1.0
    var startup = NotchStartup.compact
    var defaultPage = NotchStartPage.home
    var automaticHomeWidth = true
    var libraryLabels = true
    var hiddenWidgets: Set<DashboardWidget> = []
    var navigationGestures = true
    var reduceMotion = false
    var shelfOpensOnDrag = true
    var sessionPolicy = MediaSessionPolicy.keepPaused
    var hideInactiveHomeMedia: Bool?

    init() {}

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try fields.decodeIfPresent(SettingsAppearance.self, forKey: .appearance) ?? appearance
        glass = try fields.decodeIfPresent(Bool.self, forKey: .glass) ?? glass
        transparency = try fields.decodeIfPresent(Double.self, forKey: .transparency) ?? transparency
        accent = try fields.decodeIfPresent(NotchAccent.self, forKey: .accent) ?? accent
        compactWidth = try fields.decodeIfPresent(Double.self, forKey: .compactWidth) ?? compactWidth
        compactHeight = try fields.decodeIfPresent(Double.self, forKey: .compactHeight) ?? compactHeight
        startup = try fields.decodeIfPresent(NotchStartup.self, forKey: .startup) ?? startup
        defaultPage = try fields.decodeIfPresent(NotchStartPage.self, forKey: .defaultPage) ?? defaultPage
        automaticHomeWidth = try fields.decodeIfPresent(Bool.self, forKey: .automaticHomeWidth) ?? automaticHomeWidth
        libraryLabels = try fields.decodeIfPresent(Bool.self, forKey: .libraryLabels) ?? libraryLabels
        hiddenWidgets = try fields.decodeIfPresent(Set<DashboardWidget>.self, forKey: .hiddenWidgets) ?? hiddenWidgets
        navigationGestures = try fields.decodeIfPresent(Bool.self, forKey: .navigationGestures) ?? navigationGestures
        reduceMotion = try fields.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? reduceMotion
        shelfOpensOnDrag = try fields.decodeIfPresent(Bool.self, forKey: .shelfOpensOnDrag) ?? shelfOpensOnDrag
        sessionPolicy = try fields.decodeIfPresent(MediaSessionPolicy.self, forKey: .sessionPolicy) ?? sessionPolicy
        hideInactiveHomeMedia = try fields.decodeIfPresent(Bool.self, forKey: .hideInactiveHomeMedia)
    }

    var isValid: Bool {
        (0...1).contains(transparency) && (0.85...1.30).contains(compactWidth) &&
        (0.90...1.30).contains(compactHeight)
    }

    var accentColor: Color { accent.color }

    var animates: Bool { !reduceMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

enum VirtualNotchPosition: String, Codable, CaseIterable, Identifiable {
    case belowMenuBar = "Below the menu bar", atEdge = "At the display edge"
    var id: Self { self }
}

private struct NotchReducedMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var reduceNotchMotion: Bool {
        get { self[NotchReducedMotionKey.self] }
        set { self[NotchReducedMotionKey.self] = newValue }
    }

    var notchMotionReduced: Bool { reduceNotchMotion || accessibilityReduceMotion }
}
