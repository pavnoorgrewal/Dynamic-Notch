import Combine
import Foundation
import SwiftUI

enum DynamicWeatherKind: String, Codable, CaseIterable, Identifiable {
    case rainy = "Rainy"
    case snowy = "Snowy"
    case autumn = "Autumn"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .rainy: "cloud.rain.fill"
        case .snowy: "snowflake"
        case .autumn: "leaf.fill"
        }
    }

    var accent: Color {
        switch self {
        case .rainy: Color(red: 0.44, green: 0.76, blue: 1.0)
        case .snowy: Color(red: 0.86, green: 0.94, blue: 1.0)
        case .autumn: Color(red: 0.95, green: 0.52, blue: 0.22)
        }
    }

    /// Maps real Open-Meteo conditions to the three supported weather types (or nil when dry/clear).
    static func from(condition: WeatherCondition?) -> Self? {
        guard let condition else { return nil }
        switch condition.code {
        case 51...67, 80...82, 95...99:
            return .rainy
        case 71...77, 85, 86:
            return .snowy
        default:
            return nil
        }
    }
}

enum DynamicWeatherLayer: String, Codable, CaseIterable, Identifiable {
    case behindActiveWindow = "Behind Active Window"
    case desktopOnly = "Desktop Only"
    case aboveWindows = "Above Windows"

    var id: Self { self }

    var detail: String {
        switch self {
        case .behindActiveWindow: "Treats open windows like buildings — rain, snow, and leaves stay outside, gather on top, and reset with a gentle gust."
        case .desktopOnly: "Stays behind all open windows, directly over the desktop wallpaper."
        case .aboveWindows: "Falls smoothly across the entire screen from the top edge."
        }
    }
}

enum DynamicWeatherDisplays: String, Codable, CaseIterable, Identifiable {
    case activeDisplay = "Active Display"
    case allDisplays = "All Displays"

    var id: Self { self }
}

enum DynamicWeatherPerformance: String, Codable, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case eco = "Eco"
    case balanced = "Balanced"
    case full = "Full"

    var id: Self { self }

    /// Multiplier for GPU emitter birth rates so battery and Eco modes render fewer particles effortlessly.
    func densityScale(onBattery: Bool, lowPowerMode: Bool) -> Double {
        switch self {
        case .eco: 0.42
        case .balanced: 0.72
        case .full: 1.0
        case .automatic:
            lowPowerMode ? 0.32 : (onBattery ? 0.52 : 1.0)
        }
    }
}

struct DynamicWeatherConfiguration: Codable, Equatable {
    static let storageKey = "Notch.dynamicWeather.v1"

    var enabled = false
    var kind: DynamicWeatherKind = .rainy
    var intensity: Double = 0.78
    var syncWithLocalWeather = false
    var layer: DynamicWeatherLayer = .behindActiveWindow
    var displays: DynamicWeatherDisplays = .activeDisplay
    var performance: DynamicWeatherPerformance = .automatic
    var nearCameraDepth = true
    var pauseOnBattery = false
    var hideInFullscreen = true
    var hideFromCapture = true

    init(
        enabled: Bool = false,
        kind: DynamicWeatherKind = .rainy,
        intensity: Double = 0.78,
        syncWithLocalWeather: Bool = false,
        layer: DynamicWeatherLayer = .behindActiveWindow,
        displays: DynamicWeatherDisplays = .activeDisplay,
        performance: DynamicWeatherPerformance = .automatic,
        nearCameraDepth: Bool = true,
        pauseOnBattery: Bool = false,
        hideInFullscreen: Bool = true,
        hideFromCapture: Bool = true
    ) {
        self.enabled = enabled
        self.kind = kind
        self.intensity = intensity
        self.syncWithLocalWeather = syncWithLocalWeather
        self.layer = layer
        self.displays = displays
        self.performance = performance
        self.nearCameraDepth = nearCameraDepth
        self.pauseOnBattery = pauseOnBattery
        self.hideInFullscreen = hideInFullscreen
        self.hideFromCapture = hideFromCapture
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, kind, intensity, syncWithLocalWeather, layer, displays
        case performance, nearCameraDepth, pauseOnBattery, hideInFullscreen, hideFromCapture
        // Legacy v1 fields accepted strictly for seamless migration without resetting user preferences.
        case mix
    }

    private struct LegacyMix: Decodable {
        let rain: Double?
        let snow: Double?
        let leaves: Double?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        syncWithLocalWeather = try c.decodeIfPresent(Bool.self, forKey: .syncWithLocalWeather) ?? false
        layer = try c.decodeIfPresent(DynamicWeatherLayer.self, forKey: .layer) ?? .behindActiveWindow
        displays = try c.decodeIfPresent(DynamicWeatherDisplays.self, forKey: .displays) ?? .activeDisplay
        performance = try c.decodeIfPresent(DynamicWeatherPerformance.self, forKey: .performance) ?? .automatic
        nearCameraDepth = try c.decodeIfPresent(Bool.self, forKey: .nearCameraDepth) ?? true
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        hideInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? true
        hideFromCapture = try c.decodeIfPresent(Bool.self, forKey: .hideFromCapture) ?? true

        if let decodedKind = try c.decodeIfPresent(DynamicWeatherKind.self, forKey: .kind) {
            kind = decodedKind
            intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.78
        } else if let legacy = try c.decodeIfPresent(LegacyMix.self, forKey: .mix) {
            let rain = legacy.rain ?? 0
            let snow = legacy.snow ?? 0
            let leaves = legacy.leaves ?? 0
            if snow >= rain && snow >= leaves && snow > 0.05 {
                kind = .snowy
                intensity = min(1, max(0.15, snow))
            } else if leaves >= rain && leaves > 0.05 {
                kind = .autumn
                intensity = min(1, max(0.15, leaves))
            } else {
                kind = .rainy
                intensity = rain > 0.05 ? min(1, max(0.15, rain)) : 0.65
            }
        } else {
            kind = .rainy
            intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.78
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(kind, forKey: .kind)
        try c.encode(intensity, forKey: .intensity)
        try c.encode(syncWithLocalWeather, forKey: .syncWithLocalWeather)
        try c.encode(layer, forKey: .layer)
        try c.encode(displays, forKey: .displays)
        try c.encode(performance, forKey: .performance)
        try c.encode(nearCameraDepth, forKey: .nearCameraDepth)
        try c.encode(pauseOnBattery, forKey: .pauseOnBattery)
        try c.encode(hideInFullscreen, forKey: .hideInFullscreen)
        try c.encode(hideFromCapture, forKey: .hideFromCapture)
    }

    var isValid: Bool {
        intensity.isFinite && (0...1).contains(intensity)
    }

    func resolvedKind(for condition: WeatherCondition?) -> DynamicWeatherKind? {
        guard enabled, intensity > 0.01 else { return nil }
        if syncWithLocalWeather {
            return DynamicWeatherKind.from(condition: condition)
        }
        return kind
    }

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(Self.self, from: data),
              decoded.isValid else {
            return Self()
        }
        return decoded
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

@MainActor
final class DynamicWeatherStore: ObservableObject {
    @Published var configuration: DynamicWeatherConfiguration {
        didSet {
            guard configuration != oldValue else { return }
            var normalized = configuration
            if !normalized.intensity.isFinite {
                normalized.intensity = 0.65
            } else {
                normalized.intensity = min(1, max(0, normalized.intensity))
            }
            if normalized != configuration {
                configuration = normalized
                return
            }
            configuration.save(to: defaults)
            recomputeActiveKind()
        }
    }

    @Published private(set) var activeKind: DynamicWeatherKind?
    @Published var runtimePauseReason: String?

    private let defaults: UserDefaults
    private weak var weather: WeatherStore?
    private var weatherCancellable: AnyCancellable?

    init(defaults: UserDefaults = .standard, weather: WeatherStore? = nil) {
        self.defaults = defaults
        self.weather = weather
        self.configuration = DynamicWeatherConfiguration.load(from: defaults)
        if let weather {
            weatherCancellable = weather.$current
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.recomputeActiveKind()
                }
        }
        recomputeActiveKind()
    }

    var isActive: Bool {
        activeKind != nil && runtimePauseReason == nil
    }

    var selectedManualKind: DynamicWeatherKind? {
        (configuration.enabled && !configuration.syncWithLocalWeather) ? configuration.kind : nil
    }

    var statusSummary: String {
        if let runtimePauseReason { return runtimePauseReason }
        if !configuration.enabled { return "Off" }
        if configuration.syncWithLocalWeather {
            guard let city = weather?.city else { return "Waiting for city" }
            guard let current = weather?.current else { return "Syncing \(city.name)" }
            if let mapped = DynamicWeatherKind.from(condition: current.condition) {
                return "\(mapped.rawValue) (\(city.name))"
            }
            return "Clear in \(city.name)"
        }
        return configuration.kind.rawValue
    }

    func recomputeActiveKind() {
        activeKind = configuration.resolvedKind(for: weather?.current?.condition)
    }

    func syncFromDefaults() {
        configuration = DynamicWeatherConfiguration.load(from: defaults)
    }

    func turnOff() {
        configuration.enabled = false
    }

    func select(kind: DynamicWeatherKind) {
        var next = configuration
        next.enabled = true
        next.syncWithLocalWeather = false
        next.kind = kind
        if next.intensity < 0.15 { next.intensity = 0.65 }
        configuration = next
    }

    func toggle(kind: DynamicWeatherKind) {
        if selectedManualKind == kind {
            turnOff()
        } else {
            select(kind: kind)
        }
    }

    func toggleSync() {
        var next = configuration
        if next.enabled && next.syncWithLocalWeather {
            next.enabled = false
        } else {
            next.enabled = true
            next.syncWithLocalWeather = true
        }
        configuration = next
    }

    func reset() {
        configuration = DynamicWeatherConfiguration()
    }
}
