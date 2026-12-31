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

    func testOnlyThreeWeatherKindsAndAccurateWeatherSync() {
        XCTAssertEqual(DynamicWeatherKind.allCases, [.rainy, .snowy, .autumn])
        XCTAssertEqual(DynamicWeatherKind.from(condition: WeatherCondition(code: 61, isDay: true)), .rainy)
        XCTAssertEqual(DynamicWeatherKind.from(condition: WeatherCondition(code: 53, isDay: false)), .rainy)
        XCTAssertEqual(DynamicWeatherKind.from(condition: WeatherCondition(code: 95, isDay: true)), .rainy)
        XCTAssertEqual(DynamicWeatherKind.from(condition: WeatherCondition(code: 73, isDay: true)), .snowy)
        XCTAssertNil(DynamicWeatherKind.from(condition: WeatherCondition(code: 0, isDay: true)))
        XCTAssertNil(DynamicWeatherKind.from(condition: WeatherCondition(code: 3, isDay: true)))
    }

    func testConfigurationValidationAndLegacyMixMigration() throws {
        XCTAssertTrue(DynamicWeatherConfiguration().isValid)
        XCTAssertFalse(DynamicWeatherConfiguration().pauseOnBattery)
        XCTAssertFalse(DynamicWeatherConfiguration(intensity: 1.5).isValid)
        XCTAssertFalse(DynamicWeatherConfiguration(intensity: -0.2).isValid)
        XCTAssertFalse(DynamicWeatherConfiguration(intensity: .nan).isValid)

        let legacyAutumn = Data(#"{"enabled":true,"mix":{"rain":0.1,"snow":0.0,"leaves":0.78,"fog":0.0,"sunlight":0.28,"wind":0.52}}"#.utf8)
        let decodedAutumn = try JSONDecoder().decode(DynamicWeatherConfiguration.self, from: legacyAutumn)
        XCTAssertTrue(decodedAutumn.enabled)
        XCTAssertEqual(decodedAutumn.kind, .autumn)
        XCTAssertEqual(decodedAutumn.intensity, 0.78, accuracy: 0.001)

        let legacySnow = Data(#"{"enabled":true,"mix":{"rain":0.1,"snow":0.72,"leaves":0.0}}"#.utf8)
        let decodedSnow = try JSONDecoder().decode(DynamicWeatherConfiguration.self, from: legacySnow)
        XCTAssertEqual(decodedSnow.kind, .snowy)
        XCTAssertEqual(decodedSnow.intensity, 0.72, accuracy: 0.001)
    }

    func testParticleLayoutsFillScreenAndHaveZeroWind() {
        let size = CGSize(width: 1440, height: 900)
        for kind in DynamicWeatherKind.allCases {
            let specs = DynamicWeatherLayoutBuilder.particles(
                kind: kind, size: size, intensity: 0.78, densityScale: 1.0, nearCameraDepth: true
            )
            XCTAssertGreaterThan(specs.count, 10)
            XCTAssertTrue(specs.allSatisfy { $0.x >= 0 && $0.x <= size.width })
            XCTAssertTrue(specs.allSatisfy { $0.duration > 0.5 && $0.phase >= 0 && $0.phase <= 1 })
            XCTAssertTrue(specs.allSatisfy { $0.opacity > 0.1 && $0.opacity <= 1.0 })
            if kind == .rainy {
                XCTAssertTrue(specs.allSatisfy { $0.spinRadians == 0 && !$0.flipsHorizontally })
            } else if kind == .autumn {
                XCTAssertTrue(specs.allSatisfy { $0.flipsHorizontally })
            }
        }
    }

    func testDensityScalesDownForBatteryAndEcoModes() {
        let ac = DynamicWeatherPerformance.automatic.densityScale(onBattery: false, lowPowerMode: false)
        let battery = DynamicWeatherPerformance.automatic.densityScale(onBattery: true, lowPowerMode: false)
        let lowPower = DynamicWeatherPerformance.automatic.densityScale(onBattery: true, lowPowerMode: true)
        let eco = DynamicWeatherPerformance.eco.densityScale(onBattery: false, lowPowerMode: false)
        XCTAssertEqual(ac, 1.0)
        XCTAssertLessThan(battery, ac)
        XCTAssertLessThan(lowPower, battery)
        XCTAssertLessThan(eco, ac)
    }

    func testSpritesRenderValidRetinaTextures() {
        XCTAssertGreaterThan(DynamicWeatherSprites.rainMid.height, DynamicWeatherSprites.rainFar.height)
        XCTAssertGreaterThan(DynamicWeatherSprites.rainNear.height, DynamicWeatherSprites.rainMid.height)
        XCTAssertGreaterThan(DynamicWeatherSprites.snowNearBokeh.width, DynamicWeatherSprites.snowCrystal.width)
        XCTAssertEqual(DynamicWeatherSprites.autumnLeaves.count, 6)
    }

    @MainActor
    func testStorePersistenceSelectionAndSync() async {
        let defaults = makeDefaults()
        let weather = WeatherStore(defaults: defaults)
        let store = DynamicWeatherStore(defaults: defaults, weather: weather)

        XCTAssertFalse(store.configuration.enabled)
        XCTAssertNil(store.activeKind)

        store.select(kind: .autumn)
        XCTAssertTrue(store.isActive)
        XCTAssertEqual(store.selectedManualKind, .autumn)

        let reloaded = DynamicWeatherStore(defaults: defaults, weather: weather)
        XCTAssertEqual(reloaded.selectedManualKind, .autumn)

        store.toggle(kind: .autumn)
        XCTAssertFalse(store.isActive)

        let city = WeatherStore.City(id: 1, name: "Portland", admin1: "OR", country: "US", latitude: 45.5, longitude: -122.6)
        weather.applySnapshot(
            .init(current: .init(temperatureCelsius: 8, apparentCelsius: 6, weatherCode: 61, isDay: true),
                  highCelsius: 10, lowCelsius: 5, sunrise: nil, sunset: nil, hours: [], timeZone: .current, updatedAt: .now),
            for: city
        )
        store.toggleSync()
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(store.activeKind, .rainy)

        weather.applySnapshot(
            .init(current: .init(temperatureCelsius: 22, apparentCelsius: 22, weatherCode: 0, isDay: true),
                  highCelsius: 25, lowCelsius: 14, sunrise: nil, sunset: nil, hours: [], timeZone: .current, updatedAt: .now),
            for: city
        )
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertNil(store.activeKind)
    }

    @MainActor
    func testSettingsArchiveRoundTripsDynamicWeatherAndRejectsInvalidIntensity() throws {
        let defaults = makeDefaults()
        let state = DynamicNotchState(defaults: defaults)
        state.dynamicWeather.select(kind: .snowy)
        state.dynamicWeather.configuration.intensity = 0.8
        state.dynamicWeather.configuration.layer = .desktopOnly

        let archive = SettingsArchive.capture(state)
        XCTAssertTrue(archive.isValid())

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dw-gpu-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(archive).write(to: url)

        state.dynamicWeather.reset()
        try SettingsArchive.read(url).apply(to: state)
        XCTAssertEqual(state.dynamicWeather.selectedManualKind, .snowy)
        XCTAssertEqual(state.dynamicWeather.configuration.intensity, 0.8, accuracy: 0.001)
        XCTAssertEqual(state.dynamicWeather.configuration.layer, .desktopOnly)

        var bad = archive
        bad.dynamicWeather?.intensity = 3.0
        XCTAssertFalse(bad.isValid())
    }
}
