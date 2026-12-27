import Foundation
import XCTest
@testable import DynamicNotch

final class WeatherTests: XCTestCase {
    private actor RequestTracker {
        private(set) var urls: [URL] = []
        private var handlers: [(URLRequest) async throws -> (Data, URLResponse)] = []
        private var defaultHandler: ((URLRequest) async throws -> (Data, URLResponse))?

        func setDefault(_ handler: @escaping (URLRequest) async throws -> (Data, URLResponse)) {
            defaultHandler = handler
        }

        func recordAndHandle(_ request: URLRequest) async throws -> (Data, URLResponse) {
            if let url = request.url { urls.append(url) }
            if let defaultHandler { return try await defaultHandler(request) }
            throw URLError(.notConnectedToInternet)
        }

        var count: Int { urls.count }
        var lastURL: URL? { urls.last }
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "WeatherTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func httpOK(_ url: URL) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    }

    private func sampleForecastJSON(
        tempC: Double = 18.8889,
        apparentC: Double = 14.4444,
        highC: Double = 19.4444,
        lowC: Double = 4.4444,
        code: Int = 3,
        isDay: Int = 1,
        timezone: String = "America/Los_Angeles",
        baseUnix: TimeInterval = 1_766_606_400
    ) -> Data {
        let payload: [String: Any] = [
            "timezone": timezone,
            "utc_offset_seconds": -28800,
            "current": [
                "temperature_2m": tempC,
                "apparent_temperature": apparentC,
                "relative_humidity_2m": 62,
                "wind_speed_10m": 12.87,
                "weather_code": code,
                "is_day": isDay
            ],
            "daily": [
                "temperature_2m_max": [highC, highC + 1],
                "temperature_2m_min": [lowC, lowC - 1],
                "sunrise": [baseUnix - 25_200],
                "sunset": [baseUnix + 10_800]
            ],
            "hourly": [
                "time": (0..<6).map { baseUnix + Double($0) * 3600 },
                "temperature_2m": [tempC, tempC + 0.5, tempC - 0.5, tempC - 3.5, tempC - 5.5, tempC - 6.5],
                "weather_code": [3, 3, 2, 61, 61, 0],
                "is_day": [1, 1, 1, 0, 0, 0],
                "precipitation_probability": [5, 10, 25, 70, 60, 0]
            ]
        ]
        return try! JSONSerialization.data(withJSONObject: payload)
    }

    func testTemperatureConversionsAndNoDoubleConversion() {
        XCTAssertEqual(WeatherUnit.celsiusToFahrenheit(0), 32, accuracy: 0.001)
        XCTAssertEqual(WeatherUnit.celsiusToFahrenheit(20), 68, accuracy: 0.001)
        XCTAssertEqual(WeatherUnit.celsiusToFahrenheit(100), 212, accuracy: 0.001)
        XCTAssertEqual(WeatherUnit.celsiusToFahrenheit(-40), -40, accuracy: 0.001)
        XCTAssertEqual(WeatherUnit.fahrenheitToCelsius(32), 0, accuracy: 0.001)
        XCTAssertEqual(WeatherUnit.fahrenheitToCelsius(66), 18.8889, accuracy: 0.001)

        // Reproduce the reported 66°F vs 151° bug: 66°F stored canonically in Celsius must render 66°F once.
        let canonical = WeatherUnit.fahrenheitToCelsius(66)
        XCTAssertEqual(WeatherUnit.fahrenheit.format(celsius: canonical), "66°F")
        XCTAssertNotEqual(WeatherUnit.fahrenheit.format(celsius: canonical), "151°F")
        XCTAssertEqual(WeatherUnit.celsius.format(celsius: canonical), "19°C")

        // Negative, freezing, and extreme heat.
        XCTAssertEqual(WeatherUnit.fahrenheit.format(celsius: -10), "14°F")
        XCTAssertEqual(WeatherUnit.celsius.format(celsius: -10), "-10°C")
        XCTAssertEqual(WeatherUnit.fahrenheit.format(celsius: 0), "32°F")
        XCTAssertEqual(WeatherUnit.celsius.format(celsius: 0), "0°C")
        XCTAssertEqual(WeatherUnit.fahrenheit.format(celsius: 45), "113°F")
        XCTAssertEqual(WeatherUnit.celsius.format(celsius: 45), "45°C")
        XCTAssertEqual(WeatherUnit.fahrenheit.format(celsius: 18.8889, includeUnit: false), "66°")
        XCTAssertEqual(WeatherUnit.fahrenheit.formatWind(kmh: 16.0934), "10 mph")
        XCTAssertEqual(WeatherUnit.celsius.formatWind(kmh: 16.0934), "16 km/h")
        XCTAssertEqual(WeatherUnit.fahrenheit.format(celsius: 1e100), "—")
    }

    func testConditionSymbolsAndTitles() {
        XCTAssertEqual(WeatherCondition(code: 0, isDay: true).symbol, "sun.max.fill")
        XCTAssertEqual(WeatherCondition(code: 0, isDay: false).symbol, "moon.stars.fill")
        XCTAssertEqual(WeatherCondition(code: 2, isDay: true).symbol, "cloud.sun.fill")
        XCTAssertEqual(WeatherCondition(code: 2, isDay: false).symbol, "cloud.moon.fill")
        XCTAssertEqual(WeatherCondition(code: 3, isDay: true).symbol, "cloud.fill")
        XCTAssertEqual(WeatherCondition(code: 45, isDay: true).symbol, "cloud.fog.fill")
        XCTAssertEqual(WeatherCondition(code: 61, isDay: true).symbol, "cloud.rain.fill")
        XCTAssertEqual(WeatherCondition(code: 65, isDay: true).symbol, "cloud.heavyrain.fill")
        XCTAssertEqual(WeatherCondition(code: 73, isDay: true).symbol, "cloud.snow.fill")
        XCTAssertEqual(WeatherCondition(code: 95, isDay: true).symbol, "cloud.bolt.rain.fill")
        XCTAssertEqual(WeatherCondition(code: 3, isDay: true).title, "Overcast")
    }

    @MainActor
    func testRefreshAlwaysRequestsCelsiusAndUnitSwitchDoesNotRefetch() async {
        let baseUnix: TimeInterval = 1_766_606_400
        let fixedNow = Date(timeIntervalSince1970: baseUnix)
        let tracker = RequestTracker()
        let data = sampleForecastJSON(tempC: WeatherUnit.fahrenheitToCelsius(66), baseUnix: baseUnix)
        await tracker.setDefault { request in
            (data, self.httpOK(request.url!))
        }

        let defaults = makeDefaults()
        let store = WeatherStore(
            defaults: defaults,
            fetcher: { try await tracker.recordAndHandle($0) },
            now: { fixedNow }
        )
        let city = WeatherStore.City(id: 5368361, name: "Los Angeles", admin1: "California",
                                     country: "United States", latitude: 34.05, longitude: -118.24)
        store.select(city)
        for _ in 0..<25 where store.current == nil {
            try? await Task.sleep(for: .milliseconds(20))
        }

        let firstCount = await tracker.count
        XCTAssertEqual(firstCount, 1)
        let url = await tracker.lastURL
        let query = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "temperature_unit" }?.value, "celsius")
        XCTAssertEqual(query.first { $0.name == "wind_speed_unit" }?.value, "kmh")
        XCTAssertEqual(store.cityTimeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(store.hours.count, 6)
        XCTAssertEqual(store.hours[3].precipitationProbability, 70)

        store.unit = .fahrenheit
        XCTAssertEqual(store.formatTemperature(celsius: store.current!.temperatureCelsius), "66°F")
        store.unit = .celsius
        XCTAssertEqual(store.formatTemperature(celsius: store.current!.temperatureCelsius), "19°C")
        // Switching units updates immediately without issuing another network request.
        let secondCount = await tracker.count
        XCTAssertEqual(secondCount, 1)
    }

    @MainActor
    func testPartialPayloadDecodingAndOfflineCachedRetention() async {
        let baseUnix: TimeInterval = 1_766_606_400
        let fixedNow = Date(timeIntervalSince1970: baseUnix)
        let minimalJSON = """
        {
          "current": { "temperature_2m": 20.0, "weather_code": 0 },
          "timezone": "Asia/Tokyo"
        }
        """.data(using: .utf8)!

        let decoded = try! JSONDecoder().decode(WeatherStore.ForecastResponse.self, from: minimalJSON)
        let snapshot = decoded.toSnapshot(now: fixedNow)
        XCTAssertEqual(snapshot.current.temperatureCelsius, 20.0)
        XCTAssertEqual(snapshot.current.apparentCelsius, 20.0)
        XCTAssertTrue(snapshot.current.isDay)
        XCTAssertEqual(snapshot.timeZone.identifier, "Asia/Tokyo")
        XCTAssertNil(snapshot.highCelsius)
        XCTAssertTrue(snapshot.hours.isEmpty)

        // Now verify offline refresh retains cached snapshot instead of blanking or fabricating 0°.
        let store = WeatherStore(
            defaults: makeDefaults(),
            fetcher: { _ in throw URLError(.notConnectedToInternet) },
            now: { fixedNow }
        )
        let city = WeatherStore.City(id: 1, name: "Tokyo", admin1: nil, country: "Japan", latitude: 35.68, longitude: 139.69)
        store.applySnapshot(snapshot, for: city)
        store.refresh(force: true)
        for _ in 0..<25 where store.error == nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(store.error, .offline)
        XCTAssertTrue(store.isShowingCachedData)
        XCTAssertEqual(store.current?.temperatureCelsius, 20.0)
    }

    @MainActor
    func testStaleCityResponseCannotOverwriteNewerSelection() async {
        let baseUnix: TimeInterval = 1_766_606_400
        let fixedNow = Date(timeIntervalSince1970: baseUnix)
        let cityA = WeatherStore.City(id: 1, name: "Slow City", admin1: nil, country: "US", latitude: 10, longitude: 10)
        let cityB = WeatherStore.City(id: 2, name: "Fast City", admin1: nil, country: "JP", latitude: 35, longitude: 139)
        let slowData = sampleForecastJSON(tempC: 10, timezone: "America/New_York", baseUnix: baseUnix)
        let fastData = sampleForecastJSON(tempC: 25, timezone: "Asia/Tokyo", baseUnix: baseUnix)

        let store = WeatherStore(
            defaults: makeDefaults(),
            fetcher: { request in
                if request.url?.absoluteString.contains("latitude=10") == true {
                    try await Task.sleep(for: .milliseconds(160))
                    return (slowData, self.httpOK(request.url!))
                }
                return (fastData, self.httpOK(request.url!))
            },
            now: { fixedNow }
        )

        store.select(cityA)
        try? await Task.sleep(for: .milliseconds(20))
        store.select(cityB)
        try? await Task.sleep(for: .milliseconds(240))

        XCTAssertEqual(store.city?.id, cityB.id)
        XCTAssertEqual(store.current?.temperatureCelsius, 25)
        XCTAssertEqual(store.cityTimeZone.identifier, "Asia/Tokyo")
    }

    func testRemovedWidgetsExcludedAndMigratedSafely() throws {
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.agents))
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.shortcuts))
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.tools))
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.month))
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.focus))

        let legacyLibrary = DashboardLayout(pages: [
            [
                .init(widget: .media),
                .init(widget: .agents),
                .init(widget: .tools),
                .init(widget: .weather),
                .init(widget: .shortcuts),
                .init(widget: .camera)
            ],
            [], []
        ])
        let loadedLibrary = DashboardLayout.load(try JSONEncoder().encode(legacyLibrary))
        XCTAssertEqual(loadedLibrary.pages[0].map(\.widget), [.media, .weather, .camera])

        let legacyHome = HomeLayouts(layouts: [
            HomeLayout(name: "Custom", columns: [
                [.init(widget: .media, size: .regular)],
                [.init(widget: .agents, size: .regular)],
                [.init(widget: .shortcuts, size: .small), .init(widget: .camera, size: .small)],
                [.init(widget: .tools, size: .regular)],
                [.init(widget: .weather, size: .regular)]
            ])
        ], selected: UUID())
        var fixed = legacyHome
        fixed.selected = fixed.layouts[0].id
        let loadedHome = HomeLayouts.load(try JSONEncoder().encode(fixed), legacy: .standard)
        XCTAssertEqual(loadedHome.current.columns.map { $0.map(\.widget) }, [
            [.media], [.camera], [.weather]
        ])
        XCTAssertTrue(loadedHome.isValid)
    }

    @MainActor
    func testClosingSearchDiscardsLateCityResults() async throws {
        let tracker = RequestTracker()
        let data = Data(#"{"results":[{"id":123,"name":"Oslo","latitude":59.91,"longitude":10.75}]}"#.utf8)
        await tracker.setDefault { request in
            try? await Task.sleep(for: .milliseconds(130))
            return (data, self.httpOK(request.url!))
        }
        let store = WeatherStore(defaults: makeDefaults(), fetcher: { try await tracker.recordAndHandle($0) })
        store.search("Oslo")
        XCTAssertTrue(store.searching)
        for _ in 0..<30 {
            if await tracker.count > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        store.clearSearch()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertFalse(store.searching)
        XCTAssertFalse(store.busy)
        XCTAssertTrue(store.results.isEmpty)
        XCTAssertNil(store.city)
    }

    @MainActor
    func testSettingsArchiveRoundTripsWeatherUnit() {
        let suite = "WeatherArchiveTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let state = DynamicNotchState(defaults: defaults)
        state.weather.unit = .celsius
        let archive = SettingsArchive.capture(state)
        XCTAssertTrue(archive.isValid())

        state.weather.unit = .fahrenheit
        archive.apply(to: state)
        XCTAssertEqual(state.weather.unit, .celsius)
    }
}
