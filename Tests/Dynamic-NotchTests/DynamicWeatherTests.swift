import CoreGraphics
import Foundation
import XCTest
@testable import DynamicNotch

final class DynamicWeatherTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "DynamicWeatherTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testMixValidationClampingAndPresets() {
        XCTAssertTrue(DynamicWeatherMix.zero.isEmpty)
        XCTAssertTrue(DynamicWeatherMix.zero.isValid)
        XCTAssertFalse(DynamicWeatherMix(rain: 1.4).isValid)
        XCTAssertFalse(DynamicWeatherMix(snow: -0.1).isValid)
        XCTAssertFalse(DynamicWeatherMix(leaves: .nan).isValid)

        let clamped = DynamicWeatherMix(rain: 2.0, snow: -0.5, leaves: 0.7, fog: .infinity, sunlight: 0.3, wind: 0.8).clamped()
        XCTAssertEqual(clamped.rain, 1.0)
        XCTAssertEqual(clamped.snow, 0.0)
        XCTAssertEqual(clamped.leaves, 0.7)
        XCTAssertEqual(clamped.fog, 0.0)
        XCTAssertEqual(clamped.sunlight, 0.3)
        XCTAssertEqual(clamped.wind, 0.8)

        for preset in DynamicWeatherPreset.allCases {
            XCTAssertTrue(preset.mix.isValid)
            XCTAssertFalse(preset.mix.isEmpty)
        }
        XCTAssertGreaterThan(DynamicWeatherPreset.rainyDay.mix.rain, 0.5)
        XCTAssertGreaterThan(DynamicWeatherPreset.snowfall.mix.snow, 0.5)
        XCTAssertGreaterThan(DynamicWeatherPreset.autumnBreeze.mix.leaves, 0.5)
        XCTAssertGreaterThan(DynamicWeatherPreset.goldenHour.mix.sunlight, 0.5)
    }

    func testLocalWeatherMappingAndInvertMode() {
        let sunny = DynamicWeatherMix.from(condition: WeatherCondition(code: 0, isDay: true))
        XCTAssertGreaterThan(sunny.sunlight, 0.5)
        XCTAssertEqual(sunny.rain, 0)

        let sunnyInverted = DynamicWeatherMix.from(condition: WeatherCondition(code: 0, isDay: true), invert: true)
        XCTAssertGreaterThan(sunnyInverted.rain, 0.5)
        XCTAssertEqual(sunnyInverted.sunlight, 0)

        let rainy = DynamicWeatherMix.from(condition: WeatherCondition(code: 61, isDay: true))
        XCTAssertGreaterThan(rainy.rain, 0.5)

        let rainyInverted = DynamicWeatherMix.from(condition: WeatherCondition(code: 61, isDay: true), invert: true)
        XCTAssertGreaterThan(rainyInverted.sunlight, 0.6)
        XCTAssertEqual(rainyInverted.rain, 0)

        let snowy = DynamicWeatherMix.from(condition: WeatherCondition(code: 73, isDay: true))
        XCTAssertGreaterThan(snowy.snow, 0.6)

        let foggy = DynamicWeatherMix.from(condition: WeatherCondition(code: 45, isDay: true))
        XCTAssertGreaterThan(foggy.fog, 0.6)

        let storm = DynamicWeatherMix.from(condition: WeatherCondition(code: 95, isDay: true))
        XCTAssertEqual(storm.rain, 1.0)
        XCTAssertGreaterThan(storm.wind, 0.7)
    }

    func testPerformanceBudgetsScaleDownOnBatteryAndLowPower() {
        let ac = DynamicWeatherPerformance.automatic.resolvedBudget(onBattery: false, lowPowerMode: false)
        let battery = DynamicWeatherPerformance.automatic.resolvedBudget(onBattery: true, lowPowerMode: false)
        let lowPower = DynamicWeatherPerformance.automatic.resolvedBudget(onBattery: true, lowPowerMode: true)
        XCTAssertEqual(ac.fps, 60)
        XCTAssertLessThan(battery.fps, ac.fps)
        XCTAssertLessThan(battery.particleScale, ac.particleScale)
        XCTAssertLessThan(lowPower.fps, battery.fps)
        XCTAssertLessThan(lowPower.particleScale, battery.particleScale)
    }

    func testSimulationSettlesRainSnowAndLeavesOnShelvesAndShedsWhenMoved() {
        var sim = DynamicWeatherSimulation(seed: 42)
        let size = CGSize(width: 1200, height: 800)
        let shelf = WeatherWindowShelf(id: 1001, windowID: 10, minX: 200, maxX: 900, topY: 220, bottomY: 640, isFocused: true)

        // Heavy combined rain, snow, and leaves so every edge interaction occurs deterministically.
        let mix = DynamicWeatherMix(rain: 1.0, snow: 1.0, leaves: 1.0, fog: 0.3, sunlight: 0.4, wind: 0.3)
        for _ in 0..<420 {
            sim.step(
                dt: 1.0 / 60.0,
                mix: mix,
                size: size,
                visibleShelves: [shelf],
                pointer: nil,
                pointerVelocity: .zero,
                settleOnWindows: true,
                cursorInteraction: true,
                nearCameraDepth: true,
                particleScale: 1.0,
                reduceMotion: false
            )
        }

        XCTAssertEqual(sim.fade, 1.0, accuracy: 0.01)
        XCTAssertFalse(sim.rainDrops.isEmpty)
        XCTAssertFalse(sim.snowFlakes.isEmpty)
        XCTAssertFalse(sim.fallingLeaves.isEmpty)
        XCTAssertFalse(sim.dustMotes.isEmpty)

        let acc = sim.shelves[shelf.id]
        XCTAssertNotNil(acc)
        XCTAssertGreaterThan(acc?.wetLevel ?? 0, 0)
        XCTAssertGreaterThan(acc?.snowHeights.max() ?? 0, 0.2)
        XCTAssertLessThanOrEqual(acc?.snowHeights.max() ?? 0, DynamicWeatherSimulation.maxSnowHeight)
        XCTAssertFalse(acc?.settledLeaves.isEmpty ?? true)

        // Moving the window sheds snow puffs and releases settled leaves.
        let movedShelf = WeatherWindowShelf(id: 1001, windowID: 10, minX: 260, maxX: 960, topY: 310, bottomY: 730, isFocused: true)
        let leavesBeforeMove = sim.fallingLeaves.count
        let settledBeforeMove = acc?.settledLeaves.count ?? 0
        sim.step(
            dt: 1.0 / 60.0,
            mix: mix,
            size: size,
            visibleShelves: [movedShelf],
            pointer: nil,
            pointerVelocity: .zero,
            settleOnWindows: true,
            cursorInteraction: true,
            nearCameraDepth: true,
            particleScale: 1.0,
            reduceMotion: false
        )
        XCTAssertTrue(sim.shelves[shelf.id]?.settledLeaves.isEmpty ?? true)
        XCTAssertEqual(sim.shelves[shelf.id]?.snowHeights.max() ?? 0, 0)
        XCTAssertGreaterThanOrEqual(sim.fallingLeaves.count, leavesBeforeMove + settledBeforeMove - 2)

        // Turning weather off fades out smoothly and frees particle arrays.
        for _ in 0..<80 {
            sim.step(
                dt: 1.0 / 60.0,
                mix: .zero,
                size: size,
                visibleShelves: [],
                pointer: nil,
                pointerVelocity: .zero,
                settleOnWindows: false,
                cursorInteraction: false,
                nearCameraDepth: false,
                particleScale: 1.0,
                reduceMotion: false
            )
        }
        XCTAssertEqual(sim.fade, 0)
        XCTAssertTrue(sim.rainDrops.isEmpty)
        XCTAssertTrue(sim.snowFlakes.isEmpty)
        XCTAssertTrue(sim.fallingLeaves.isEmpty)
        XCTAssertTrue(sim.shelves.isEmpty)
    }

    @MainActor
    func testStorePersistencePresetsAndWeatherSync() async {
        let defaults = makeDefaults()
        let weather = WeatherStore(defaults: defaults)
        let store = DynamicWeatherStore(defaults: defaults, weather: weather)

        XCTAssertFalse(store.configuration.enabled)
        XCTAssertTrue(store.activeMix.isEmpty)

        store.apply(preset: .autumnBreeze)
        XCTAssertTrue(store.isActive)
        XCTAssertEqual(store.activePreset, .autumnBreeze)

        // Persists across recreation.
        let reloaded = DynamicWeatherStore(defaults: defaults, weather: weather)
        XCTAssertEqual(reloaded.activePreset, .autumnBreeze)

        // Sync follows local weather condition & invert mode.
        let city = WeatherStore.City(id: 1, name: "Seattle", admin1: "WA", country: "US", latitude: 47.6, longitude: -122.3)
        let rainSnapshot = WeatherStore.Snapshot(
            current: .init(temperatureCelsius: 10, apparentCelsius: 8, weatherCode: 61, isDay: true),
            highCelsius: 12, lowCelsius: 7, sunrise: nil, sunset: nil, hours: [], timeZone: .current, updatedAt: .now
        )
        weather.applySnapshot(rainSnapshot, for: city)
        store.toggleSync()
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(store.configuration.syncWithLocalWeather)
        XCTAssertGreaterThan(store.activeMix.rain, 0.5)

        store.configuration.invertLocalWeather = true
        XCTAssertGreaterThan(store.activeMix.sunlight, 0.6)
        XCTAssertEqual(store.activeMix.rain, 0)

        // Dragging a slider switches out of sync into manual mix.
        store.setMixComponent(\.snow, to: 0.8)
        XCTAssertFalse(store.configuration.syncWithLocalWeather)
        XCTAssertEqual(store.activeMix.snow, 0.8)
    }

    @MainActor
    func testSettingsArchiveRoundTripsDynamicWeatherAndAcceptsLegacyArchives() throws {
        let defaults = makeDefaults()
        let state = DynamicNotchState(defaults: defaults)
        state.dynamicWeather.apply(preset: .snowfall)
        state.dynamicWeather.configuration.layer = .desktopOnly
        state.dynamicWeather.configuration.displays = .allDisplays
        state.dynamicWeather.configuration.pauseOnBattery = true

        let archive = SettingsArchive.capture(state)
        XCTAssertTrue(archive.isValid())

        let data = try JSONEncoder().encode(archive)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dw-archive-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)

        state.dynamicWeather.reset()
        XCTAssertFalse(state.dynamicWeather.configuration.enabled)

        try SettingsArchive.read(url).apply(to: state)
        XCTAssertEqual(state.dynamicWeather.activePreset, .snowfall)
        XCTAssertEqual(state.dynamicWeather.configuration.layer, .desktopOnly)
        XCTAssertEqual(state.dynamicWeather.configuration.displays, .allDisplays)
        XCTAssertTrue(state.dynamicWeather.configuration.pauseOnBattery)

        // Legacy archive without dynamicWeather remains valid and resets gracefully.
        var legacy = archive
        legacy.dynamicWeather = nil
        XCTAssertTrue(legacy.isValid())
        legacy.apply(to: state)
        XCTAssertFalse(state.dynamicWeather.configuration.enabled)

        // Invalid mix rejected.
        var bad = archive
        bad.dynamicWeather?.mix.rain = 5.0
        XCTAssertFalse(bad.isValid())
    }
}
