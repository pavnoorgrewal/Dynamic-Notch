import Combine
import Foundation
import SwiftUI

enum DynamicWeatherLayer: String, Codable, CaseIterable, Identifiable {
    case behindActiveWindow = "Behind Active Window"
    case desktopOnly = "Desktop Only"
    case aboveWindows = "Above Windows"

    var id: Self { self }

    var detail: String {
        switch self {
        case .behindActiveWindow: "Falls behind the focused app while settling on visible window edges."
        case .desktopOnly: "Stays gently on the desktop wallpaper behind all open windows."
        case .aboveWindows: "Drifts across the entire display from the notch edge."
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

    func resolvedBudget(onBattery: Bool, lowPowerMode: Bool) -> (fps: Double, particleScale: Double) {
        switch self {
        case .eco:
            (30, 0.45)
        case .balanced:
            (45, 0.72)
        case .full:
            (60, 1.0)
        case .automatic:
            if lowPowerMode { (24, 0.35) }
            else if onBattery { (30, 0.58) }
            else { (60, 1.0) }
        }
    }
}

struct DynamicWeatherMix: Codable, Equatable {
    var rain: Double = 0
    var snow: Double = 0
    var leaves: Double = 0
    var fog: Double = 0
    var sunlight: Double = 0
    var wind: Double = 0

    static let zero = Self()

    var isValid: Bool {
        [rain, snow, leaves, fog, sunlight, wind].allSatisfy { $0.isFinite && (0...1).contains($0) }
    }

    var isEmpty: Bool {
        rain <= 0.005 && snow <= 0.005 && leaves <= 0.005 && fog <= 0.005 && sunlight <= 0.005
    }

    func clamped() -> Self {
        func clamp(_ value: Double) -> Double {
            guard value.isFinite else { return 0 }
            return min(1, max(0, value))
        }
        return Self(
            rain: clamp(rain),
            snow: clamp(snow),
            leaves: clamp(leaves),
            fog: clamp(fog),
            sunlight: clamp(sunlight),
            wind: clamp(wind)
        )
    }

    var summary: String {
        var parts: [String] = []
        if rain > 0.05 { parts.append(rain >= 0.75 ? "Heavy rain" : "Rain") }
        if snow > 0.05 { parts.append(snow >= 0.75 ? "Heavy snow" : "Snow") }
        if leaves > 0.05 { parts.append("Leaves") }
        if fog > 0.05 { parts.append("Fog") }
        if sunlight > 0.05 { parts.append("Sunlight") }
        if parts.isEmpty { return "Clear" }
        if wind > 0.55 { parts.append("Windy") }
        return parts.joined(separator: " · ")
    }

    static func from(condition: WeatherCondition?, invert: Bool = false) -> Self {
        guard let condition else { return .zero }
        if invert {
            switch condition.code {
            case 0, 1:
                return condition.isDay
                    ? Self(rain: 0.65, snow: 0, leaves: 0.18, fog: 0.30, sunlight: 0, wind: 0.28)
                    : Self(rain: 0, snow: 0.48, leaves: 0, fog: 0.18, sunlight: 0, wind: 0.14)
            case 2, 3, 45, 48:
                return Self(rain: 0, snow: 0, leaves: 0.12, fog: 0, sunlight: 0.68, wind: 0.14)
            case 51...67, 80...82, 95...99:
                return Self(rain: 0, snow: 0, leaves: 0.15, fog: 0, sunlight: 0.76, wind: 0.12)
            case 71...77, 85, 86:
                return Self(rain: 0, snow: 0, leaves: 0.38, fog: 0, sunlight: 0.65, wind: 0.22)
            default:
                return Self(rain: 0, snow: 0, leaves: 0, fog: 0, sunlight: 0.55, wind: 0.10)
            }
        }

        switch condition.code {
        case 0:
            return condition.isDay
                ? Self(sunlight: 0.62, wind: 0.10)
                : Self(fog: 0.10, wind: 0.08)
        case 1, 2:
            return condition.isDay
                ? Self(fog: 0.10, sunlight: 0.38, wind: 0.18)
                : Self(fog: 0.18, wind: 0.12)
        case 3:
            return Self(fog: 0.42, wind: 0.22)
        case 45, 48:
            return Self(fog: 0.78, wind: 0.10)
        case 51...57:
            return Self(rain: 0.34, fog: 0.28, wind: 0.18)
        case 61, 63, 80, 81:
            return Self(rain: 0.68, fog: 0.34, wind: 0.34)
        case 65, 66, 67, 82:
            return Self(rain: 0.94, fog: 0.50, wind: 0.56)
        case 71...77, 85, 86:
            return Self(snow: 0.72, fog: 0.24, wind: 0.28)
        case 95...99:
            return Self(rain: 1.0, fog: 0.56, wind: 0.80)
        default:
            return Self(fog: 0.24, wind: 0.14)
        }
    }
}

enum DynamicWeatherPreset: String, Codable, CaseIterable, Identifiable {
    case rainyDay = "Rainy Day"
    case snowfall = "Snowfall"
    case autumnBreeze = "Autumn Breeze"
    case goldenHour = "Golden Hour"
    case storm = "Storm"
    case winterMix = "Winter Mix"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .rainyDay: "cloud.rain.fill"
        case .snowfall: "snowflake"
        case .autumnBreeze: "leaf.fill"
        case .goldenHour: "sun.max.fill"
        case .storm: "cloud.bolt.rain.fill"
        case .winterMix: "cloud.sleet.fill"
        }
    }

    var shortTitle: String {
        switch self {
        case .rainyDay: "Rain"
        case .snowfall: "Snow"
        case .autumnBreeze: "Leaves"
        case .goldenHour: "Sun"
        case .storm: "Storm"
        case .winterMix: "Mix"
        }
    }

    var accent: Color {
        switch self {
        case .rainyDay: Color(red: 0.44, green: 0.76, blue: 1.0)
        case .snowfall: Color(red: 0.86, green: 0.94, blue: 1.0)
        case .autumnBreeze: Color(red: 0.96, green: 0.54, blue: 0.24)
        case .goldenHour: Color(red: 1.0, green: 0.80, blue: 0.30)
        case .storm: Color(red: 0.66, green: 0.60, blue: 1.0)
        case .winterMix: Color(red: 0.66, green: 0.84, blue: 0.98)
        }
    }

    var mix: DynamicWeatherMix {
        switch self {
        case .rainyDay:
            DynamicWeatherMix(rain: 0.68, fog: 0.28, wind: 0.24)
        case .snowfall:
            DynamicWeatherMix(snow: 0.72, fog: 0.14, wind: 0.26)
        case .autumnBreeze:
            DynamicWeatherMix(leaves: 0.78, sunlight: 0.28, wind: 0.52)
        case .goldenHour:
            DynamicWeatherMix(leaves: 0.14, sunlight: 0.82, wind: 0.16)
        case .storm:
            DynamicWeatherMix(rain: 1.0, fog: 0.52, wind: 0.82)
        case .winterMix:
            DynamicWeatherMix(rain: 0.38, snow: 0.56, fog: 0.26, wind: 0.34)
        }
    }
}

struct DynamicWeatherConfiguration: Codable, Equatable {
    static let storageKey = "Notch.dynamicWeather.v1"

    var enabled = false
    var syncWithLocalWeather = false
    var invertLocalWeather = false
    var mix = DynamicWeatherPreset.rainyDay.mix
    var layer: DynamicWeatherLayer = .behindActiveWindow
    var displays: DynamicWeatherDisplays = .activeDisplay
    var performance: DynamicWeatherPerformance = .automatic
    var settleOnWindows = true
    var cursorInteraction = true
    var nearCameraDepth = true
    var pauseOnBattery = false
    var hideInFullscreen = true
    var hideFromCapture = true

    var isValid: Bool { mix.isValid }

    func effectiveMix(for condition: WeatherCondition?) -> DynamicWeatherMix {
        guard enabled else { return .zero }
        if syncWithLocalWeather {
            return DynamicWeatherMix.from(condition: condition, invert: invertLocalWeather).clamped()
        }
        return mix.clamped()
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
            normalized.mix = normalized.mix.clamped()
            if normalized != configuration {
                configuration = normalized
                return
            }
            configuration.save(to: defaults)
            recomputeActiveMix()
        }
    }

    @Published private(set) var activeMix: DynamicWeatherMix = .zero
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
                    self?.recomputeActiveMix()
                }
        }
        recomputeActiveMix()
    }

    var isActive: Bool {
        configuration.enabled && !activeMix.isEmpty && runtimePauseReason == nil
    }

    var activePreset: DynamicWeatherPreset? {
        guard configuration.enabled, !configuration.syncWithLocalWeather else { return nil }
        let target = configuration.mix.clamped()
        return DynamicWeatherPreset.allCases.first { preset in
            let p = preset.mix
            return abs(p.rain - target.rain) < 0.02
                && abs(p.snow - target.snow) < 0.02
                && abs(p.leaves - target.leaves) < 0.02
                && abs(p.fog - target.fog) < 0.02
                && abs(p.sunlight - target.sunlight) < 0.02
                && abs(p.wind - target.wind) < 0.02
        }
    }

    var statusSummary: String {
        if let runtimePauseReason { return runtimePauseReason }
        if !configuration.enabled { return "Off" }
        if configuration.syncWithLocalWeather {
            guard let city = weather?.city else { return "Waiting for city" }
            guard weather?.current != nil else { return "Syncing \(city.name)" }
            let base = activeMix.summary
            return configuration.invertLocalWeather ? "\(base) (Inverted)" : "\(base) (\(city.name))"
        }
        return activeMix.summary
    }

    func recomputeActiveMix() {
        activeMix = configuration.effectiveMix(for: weather?.current?.condition)
    }

    func syncFromDefaults() {
        configuration = DynamicWeatherConfiguration.load(from: defaults)
    }

    func turnOff() {
        configuration.enabled = false
    }

    func apply(preset: DynamicWeatherPreset) {
        var next = configuration
        next.enabled = true
        next.syncWithLocalWeather = false
        next.mix = preset.mix
        configuration = next
    }

    func togglePreset(_ preset: DynamicWeatherPreset) {
        if activePreset == preset && configuration.enabled {
            turnOff()
        } else {
            apply(preset: preset)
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

    func toggleEnabled() {
        var next = configuration
        next.enabled.toggle()
        configuration = next
    }

    func setMixComponent(_ keyPath: WritableKeyPath<DynamicWeatherMix, Double>, to value: Double) {
        var next = configuration
        next.syncWithLocalWeather = false
        next.mix[keyPath: keyPath] = min(1, max(0, value))
        if !next.mix.isEmpty && !next.enabled {
            next.enabled = true
        }
        configuration = next
    }

    func reset() {
        configuration = DynamicWeatherConfiguration()
    }
}
