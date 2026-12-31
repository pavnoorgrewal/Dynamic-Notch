import AppKit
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

    func testAmbientParticleLayoutsFillScreenWithLushVolume() {
        let size = CGSize(width: 1440, height: 900)
        let rain = DynamicWeatherLayoutBuilder.particles(
            kind: .rainy, size: size, intensity: 0.78, densityScale: 1.0, nearCameraDepth: true
        )
        let snow = DynamicWeatherLayoutBuilder.particles(
            kind: .snowy, size: size, intensity: 0.78, densityScale: 1.0, nearCameraDepth: true
        )
        let autumn = DynamicWeatherLayoutBuilder.particles(
            kind: .autumn, size: size, intensity: 0.78, densityScale: 1.0, nearCameraDepth: true
        )
        XCTAssertGreaterThanOrEqual(rain.count, 240)
        XCTAssertGreaterThanOrEqual(snow.count, 160)
        XCTAssertGreaterThanOrEqual(autumn.count, 50)
        XCTAssertTrue(rain.allSatisfy { $0.spinRadians == 0 && !$0.flipsHorizontally })
        XCTAssertTrue(autumn.allSatisfy { $0.flipsHorizontally })
        XCTAssertEqual(Set(autumn.map(\.spriteIndex)).count, DynamicWeatherSprites.autumnLeaves.count)

        let spans = WeatherWindowInspector.visibleSpans(
            minX: 100, maxX: 900, testY: 300,
            occluders: [CGRect(x: 350, y: 200, width: 200, height: 300)]
        )
        XCTAssertEqual(spans, [100...350, 550...900])

    }

    func testDefaultIntensityMatchesOriginalStartingVolume() {
        XCTAssertEqual(DynamicWeatherConfiguration().intensity, 0.78, accuracy: 0.001)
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
    func testDynamicWeatherHasItsOwnRouteAndDoesNotChangeSavedLayouts() throws {
        let defaults = makeDefaults()
        let state = DynamicNotchState(defaults: defaults)
        let original = state.homeLayout
        XCTAssertFalse(original.contains(.dynamicWeather))
        XCTAssertTrue(DashboardWidget.visibleCases.contains(.dynamicWeather))

        state.setOnHome(.weather, included: true)
        state.setOnHome(.dynamicWeather, included: true)
        XCTAssertTrue(state.homeLayout.isValid)
        XCTAssertFalse(state.dynamicWeather.configuration.enabled)
        XCTAssertEqual(NotchDetail(widget: .weather), .weather)
        XCTAssertEqual(NotchDetail(widget: .dynamicWeather), .dynamicWeather)
        XCTAssertEqual(NotchPage.allCases, [.home, .dropBox])
        state.showDetail(.dynamicWeather)
        XCTAssertEqual(state.detail, .dynamicWeather)
        XCTAssertTrue(state.goBack())
        XCTAssertNil(state.detail)

        state.dynamicWeather.select(kind: .snowy)
        state.setOnHome(.weather, included: false)
        let reloaded = DynamicNotchState(defaults: defaults)
        XCTAssertTrue(reloaded.homeLayout.contains(.dynamicWeather))
        XCTAssertFalse(reloaded.homeLayout.contains(.weather))
        XCTAssertEqual(reloaded.dynamicWeather.selectedManualKind, .snowy)
        reloaded.setOnHome(.dynamicWeather, included: false)
        XCTAssertTrue(reloaded.dynamicWeather.isActive)
    }

    func testOverlappingWindowsExposeOnlyReachableRoofAndSideSegments() throws {
        let windows = [
            window(id: 11, rect: CGRect(x: 80, y: 120, width: 300, height: 320)),
            window(id: 12, rect: CGRect(x: 100, y: 200, width: 480, height: 380))
        ]
        let scene = WeatherWindowInspector.inspect(
            windows, displayBounds: CGRect(x: 0, y: 0, width: 1000, height: 700),
            finderPID: nil, windowManagerPID: nil
        )
        let rear = try XCTUnwrap(scene.buildings.last)
        XCTAssertEqual(rear.visibleRoofSpans, [380...571])
        XCTAssertEqual(rear.visibleLeftSpans, [126...260])
        XCTAssertEqual(rear.visibleRightSpans, [126...492])
        let intoGap = WeatherContactPhysics.firstImpact(from: CGPoint(x: 440, y: 610), to: CGPoint(x: 445, y: 440),
                                                        on: scene.buildings)
        XCTAssertEqual(intoGap?.windowID, 12)
        let intoFront = WeatherContactPhysics.firstImpact(from: CGPoint(x: 160, y: 610), to: CGPoint(x: 150, y: 440),
                                                          on: scene.buildings)
        XCTAssertEqual(intoFront?.windowID, 11)
        XCTAssertNil(WeatherContactPhysics.firstImpact(from: CGPoint(x: 160, y: 550), to: CGPoint(x: 160, y: 440),
                                                       on: scene.buildings))
    }

    @MainActor
    func testWindowMotionPreservesSettledSnowAndClosingReleasesIt() throws {
        let host = DynamicWeatherHostView(frame: CGRect(x: 0, y: 0, width: 650, height: 530))
        host.layout()
        host.configure(kind: .snowy, intensity: 1, densityScale: 1, nearCameraDepth: true, showBuildingEffects: true)
        let first = building(id: 3, x: 90, y: 100)
        host.updateBuildings([first], clipParticles: true)
        for frame in 0..<225 { host.stepContacts(at: Double(frame) / 30) }

        let root = try XCTUnwrap(host.layer)
        let roofContainer = try XCTUnwrap(root.sublayers?[1])
        let roof = try XCTUnwrap(roofContainer.sublayers?.first)
        let shape = try XCTUnwrap(roof.sublayers?.first as? CAShapeLayer)
        let originalPath = try XCTUnwrap(shape.path)
        XCTAssertGreaterThan(originalPath.boundingBox.height, 0)
        let moved = building(id: 3, x: 143, y: 114)
        host.updateBuildings([moved], clipParticles: true)
        XCTAssertTrue(roofContainer.sublayers?.first === roof)
        XCTAssertEqual(roof.position, moved.rect.origin)
        XCTAssertEqual(shape.path?.boundingBox, originalPath.boundingBox)

        let flightContainer = try XCTUnwrap(root.sublayers?.first?.sublayers?.last)
        let before = flightContainer.sublayers?.count ?? 0
        host.updateBuildings([], clipParticles: true)
        XCTAssertTrue(roofContainer.sublayers?.isEmpty ?? true)
        XCTAssertGreaterThan(flightContainer.sublayers?.count ?? 0, before)
    }

    @MainActor
    func testRainRunoffLayerSurvivesDragAndSideMaskFollowsOcclusion() throws {
        let host = DynamicWeatherHostView(frame: CGRect(x: 0, y: 0, width: 650, height: 530))
        host.layout()
        host.configure(kind: .rainy, intensity: 1, densityScale: 1, nearCameraDepth: false, showBuildingEffects: true)
        host.updateBuildings([building(id: 9, x: 90, y: 100)], clipParticles: true)
        for frame in 0..<255 { host.stepContacts(at: Double(frame) / 30) }

        let roofContainer = try XCTUnwrap(host.layer?.sublayers?[1])
        let roof = try XCTUnwrap(roofContainer.sublayers?.first)
        let leftEdge = try XCTUnwrap(roof.sublayers?[1])
        let rightEdge = try XCTUnwrap(roof.sublayers?[2])
        XCTAssertGreaterThan((leftEdge.sublayers?.count ?? 0) + (rightEdge.sublayers?.count ?? 0), 0)

        let next = building(id: 9, x: 138, y: 130, blockedAt: 210)
        host.updateBuildings([next], clipParticles: true)
        XCTAssertTrue(roofContainer.sublayers?.first === roof)
        XCTAssertEqual(roof.position, next.rect.origin)
        let mask = try XCTUnwrap((leftEdge.mask as? CAShapeLayer)?.path)
        XCTAssertTrue(mask.contains(CGPoint(x: 6, y: 70)))
        XCTAssertFalse(mask.contains(CGPoint(x: 6, y: 102)))

        let activeDrops = (leftEdge.sublayers ?? []) + (rightEdge.sublayers ?? [])
        let airborne = try XCTUnwrap(host.layer?.sublayers?.first?.sublayers?.last)
        host.updateBuildings([], clipParticles: true)
        XCTAssertTrue(activeDrops.contains { $0.superlayer === airborne })
    }

    func testFastWindowReversalCanShedSnowButResizingDoesNotImpartVelocity() {
        var motion = WeatherWindowMotion(at: 0)
        let start = CGRect(x: 200, y: 140, width: 410, height: 220)
        let forward = start.offsetBy(dx: 22, dy: 0)
        XCTAssertNil(motion.move(from: start, to: forward, at: 0.041))
        XCTAssertGreaterThan(motion.velocity(at: 0.05).dx, 280)
        let reversed = forward.offsetBy(dx: -18, dy: 0)
        XCTAssertEqual(motion.move(from: forward, to: reversed, at: 0.079), 1)
        XCTAssertLessThan(abs(motion.velocity(at: 0.85).dx), 5)
        let resized = CGRect(x: reversed.minX, y: reversed.minY, width: 450, height: 243)
        XCTAssertNil(motion.move(from: reversed, to: resized, at: 0.9))
        XCTAssertEqual(motion.velocity(at: 0.92), .zero)
    }

    func testDetachedWaterKeepsMomentumAndFallsFasterThanSnow() {
        var snow = WeatherReleasedMotion(material: .snow, point: CGPoint(x: 0, y: 600),
                                         velocity: CGVector(dx: 85, dy: 0), delay: 0.10)
        snow.advance(seconds: 0.06, wind: 0)
        XCTAssertFalse(snow.isVisible)
        XCTAssertEqual(snow.point, CGPoint(x: 0, y: 600))
        snow.advance(seconds: 0.24, wind: 0)
        XCTAssertGreaterThan(snow.point.x, 10)
        XCTAssertLessThan(snow.point.y, 600)
        XCTAssertGreaterThan(snow.point.y, 585)

        var water = WeatherReleasedMotion(material: .water, point: CGPoint(x: 0, y: 600),
                                          velocity: CGVector(dx: 85, dy: -175))
        for _ in 0..<9 { water.advance(seconds: 1.0 / 30, wind: 0) }
        XCTAssertLessThan(water.point.y, 535)
        XCTAssertLessThan(water.velocity.dy, -175)
        XCTAssertGreaterThan(water.point.x, 18)
    }

    func testRunoffAcceleratesConsistentlyAcrossFrameRates() {
        var slowerFrames = WeatherEdgeFlow(amount: 0.15, speed: 15)
        var fasterFrames = slowerFrames
        for _ in 0..<11 { slowerFrames.advance(seconds: 0.04, windowVelocity: .zero) }
        for _ in 0..<22 { fasterFrames.advance(seconds: 0.02, windowVelocity: .zero) }
        XCTAssertEqual(slowerFrames.distance, fasterFrames.distance, accuracy: 0.0001)
        XCTAssertEqual(slowerFrames.speed, fasterFrames.speed, accuracy: 0.0001)
        XCTAssertGreaterThan(slowerFrames.speed, 100)
    }

    @MainActor
    func testSnowFromClosingWindowCanSettleOnTheWindowBelow() throws {
        let host = DynamicWeatherHostView(frame: CGRect(x: 0, y: 0, width: 650, height: 530))
        host.layout()
        host.configure(kind: .snowy, intensity: 1, densityScale: 1, nearCameraDepth: true, showBuildingEffects: true)

        let upper = building(id: 54, x: 100, y: 242)
        let lower = building(id: 55, x: 100, y: 76)
        host.updateBuildings([upper], clipParticles: true, at: 0)
        for frame in 0..<245 { host.stepContacts(at: Double(frame) / 30) }
        // Stop supplying fresh snow so the new roof can only receive the released deposit.
        host.configure(kind: .snowy, intensity: 0, densityScale: 1, nearCameraDepth: true, showBuildingEffects: true)
        for frame in 245..<365 { host.stepContacts(at: Double(frame) / 30) }
        host.updateBuildings([lower], clipParticles: true, at: 365.0 / 30)
        for frame in 365..<450 { host.stepContacts(at: Double(frame) / 30) }

        let roofContainer = try XCTUnwrap(host.layer?.sublayers?[1])
        let receiver = try XCTUnwrap(roofContainer.sublayers?.first)
        let shape = try XCTUnwrap(receiver.sublayers?.first as? CAShapeLayer)
        XCTAssertEqual(receiver.position, lower.rect.origin)
        XCTAssertGreaterThan(shape.path?.boundingBox.height ?? 0, 0.15)
    }

    @MainActor
    func testForecastRefreshesWithoutAWeatherViewAndExpiresStaleData() async throws {
        let defaults = makeDefaults()
        let city = WeatherStore.City(id: 45, name: "Test City", admin1: nil, country: nil, latitude: 0, longitude: 0)
        let now = Date()
        let initial = WeatherStore(defaults: defaults, fetcher: { _ in throw URLError(.notConnectedToInternet) })
        initial.select(city)
        let weather = WeatherStore(defaults: defaults, fetcher: { request in
            let data = Data(#"{"current":{"temperature_2m":4,"weather_code":61,"wind_speed_10m":22,"wind_direction_10m":270,"rain":0.8,"showers":0.2,"is_day":0}}"#.utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (data, response)
        }, now: { now })
        let store = DynamicWeatherStore(defaults: defaults, weather: weather)
        store.setMode(.forecast)
        for _ in 0..<30 where store.activeKind == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.activeKind, .rainy)
        XCTAssertEqual(weather.current?.rainMillimeters, 1)
        XCTAssertGreaterThan(store.atmosphere.wind, 0)
        XCTAssertFalse(store.atmosphere.daylight)
        XCTAssertEqual(store.statusSummary, "Rain · Test City")

        weather.applySnapshot(
            .init(current: .init(temperatureCelsius: 0, apparentCelsius: -2, weatherCode: 73, isDay: false),
                  highCelsius: nil, lowCelsius: nil, sunrise: nil, sunset: nil, hours: [],
                  timeZone: .current, updatedAt: now.addingTimeInterval(-1_800)),
            for: city
        )
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertNil(store.activeKind)
        XCTAssertEqual(store.statusSummary, "Waiting for a fresh forecast · Test City")
        store.setMode(.manual)
        XCTAssertEqual(store.activeKind, .rainy)
        store.presentationPaused = true
        XCTAssertFalse(store.isActive)
    }

    private func window(id: Int, rect: CGRect) -> [String: Any] {
        [kCGWindowNumber as String: id, kCGWindowLayer as String: 0,
         kCGWindowOwnerPID as String: pid_t(100_000), kCGWindowBounds as String: rect.dictionaryRepresentation]
    }

    private func building(id: Int, x: CGFloat, y: CGFloat, blockedAt: CGFloat? = nil) -> WeatherBuilding {
        let rect = CGRect(x: x, y: y, width: 390, height: 215)
        return WeatherBuilding(windowID: id, rect: rect,
                               visibleRoofSpans: [(rect.minX + 10)...(rect.maxX - 10)],
                               visibleLeftSpans: [(rect.minY + 5)...(blockedAt ?? rect.maxY - 7)],
                               visibleRightSpans: [(rect.minY + 5)...(rect.maxY - 7)])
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
