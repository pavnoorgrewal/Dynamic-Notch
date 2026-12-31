import CoreLocation
import SwiftUI

enum WeatherDefaultsKey {
    static let unit = "Weather.unit"
    static let city = "Weather.city"
}

enum WeatherUnit: String, Codable, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case fahrenheit = "Fahrenheit"
    case celsius = "Celsius"

    var id: Self { self }

    var symbol: String {
        resolvedIsFahrenheit() ? "°F" : "°C"
    }

    var pickerTitle: String {
        switch self {
        case .automatic: "Automatic"
        case .fahrenheit: "Fahrenheit (°F)"
        case .celsius: "Celsius (°C)"
        }
    }

    func resolvedIsFahrenheit(locale: Locale = .current) -> Bool {
        switch self {
        case .automatic: locale.measurementSystem == .us
        case .fahrenheit: true
        case .celsius: false
        }
    }

    static func celsiusToFahrenheit(_ celsius: Double) -> Double {
        celsius * 9.0 / 5.0 + 32.0
    }

    static func fahrenheitToCelsius(_ fahrenheit: Double) -> Double {
        (fahrenheit - 32.0) * 5.0 / 9.0
    }

    /// Converts a canonical Celsius temperature into this display unit exactly once.
    func convert(celsius: Double, locale: Locale = .current) -> Double {
        resolvedIsFahrenheit(locale: locale) ? Self.celsiusToFahrenheit(celsius) : celsius
    }

    /// Formats a canonical Celsius temperature for display, rounding to nearest whole degree and avoiding "-0".
    func format(celsius: Double, includeUnit: Bool = true, locale: Locale = .current) -> String {
        let converted = convert(celsius: celsius, locale: locale)
        guard let rounded = Int(exactly: converted.rounded()) else { return "—" }
        let suffix = includeUnit ? (resolvedIsFahrenheit(locale: locale) ? "°F" : "°C") : "°"
        return "\(rounded)\(suffix)"
    }

    /// Formats wind speed stored canonically in km/h.
    func formatWind(kmh: Double, locale: Locale = .current) -> String {
        let usesImperial = resolvedIsFahrenheit(locale: locale)
        let speed = usesImperial ? kmh * 0.621371 : kmh
        guard let value = Int(exactly: speed.rounded()), value >= 0 else { return "—" }
        return "\(value) \(usesImperial ? "mph" : "km/h")"
    }
}

struct WeatherCondition: Equatable {
    let code: Int
    let isDay: Bool

    var title: String {
        switch code {
        case 0: isDay ? "Clear" : "Clear Night"
        case 1: isDay ? "Mostly Clear" : "Mostly Clear"
        case 2: "Partly Cloudy"
        case 3: "Overcast"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61, 63, 80, 81: "Rain"
        case 65, 66, 67, 82: "Heavy Rain"
        case 71...77, 85, 86: "Snow"
        case 95...99: "Thunderstorms"
        default: "Cloudy"
        }
    }

    var symbol: String {
        switch code {
        case 0: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61, 63, 80, 81: "cloud.rain.fill"
        case 65, 66, 67, 82: "cloud.heavyrain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    var primaryColor: Color {
        switch code {
        case 0:
            isDay ? Color(red: 1.0, green: 0.80, blue: 0.28) : Color(red: 0.68, green: 0.74, blue: 0.98)
        case 1, 2:
            Color(white: 0.95)
        case 3:
            Color(red: 0.78, green: 0.84, blue: 0.92)
        case 45, 48:
            Color(red: 0.76, green: 0.79, blue: 0.84)
        case 51...67, 80...82:
            Color(red: 0.45, green: 0.76, blue: 1.0)
        case 71...77, 85, 86:
            Color(red: 0.84, green: 0.93, blue: 1.0)
        case 95...99:
            Color(red: 0.66, green: 0.62, blue: 1.0)
        default:
            Color(red: 0.78, green: 0.84, blue: 0.92)
        }
    }

    var secondaryColor: Color {
        switch code {
        case 1, 2:
            isDay ? Color(red: 1.0, green: 0.78, blue: 0.26) : Color(red: 0.68, green: 0.74, blue: 0.98)
        case 51...67, 80...82:
            Color(red: 0.84, green: 0.92, blue: 1.0)
        case 95...99:
            Color(red: 1.0, green: 0.86, blue: 0.34)
        default:
            primaryColor.opacity(0.85)
        }
    }

    var usesPaletteRendering: Bool {
        switch code {
        case 1, 2, 51...67, 80...82, 95...99: true
        default: false
        }
    }
}

enum WeatherError: Error, Equatable {
    case offline
    case unavailable
    case invalidResponse
    case locationDenied
    case locationUnavailable
    case noMatchingCities
    case searchFailed

    var message: String {
        switch self {
        case .offline: "No internet connection."
        case .unavailable: "Weather service is temporarily unavailable."
        case .invalidResponse: "Received an unreadable weather response."
        case .locationDenied: "Location access is off. Enable it in System Settings or search for a city."
        case .locationUnavailable: "Couldn’t determine your current location."
        case .noMatchingCities: "No matching cities found."
        case .searchFailed: "Couldn’t search for that city right now."
        }
    }
}

@MainActor
final class WeatherStore: ObservableObject {
    @Published var searchText = ""
    @Published var showingSearch = false
    var showsSearchField: Bool { showingSearch || city == nil || !results.isEmpty }

    typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    struct City: Codable, Identifiable, Equatable {
        let id: Int
        let name: String
        let admin1: String?
        let country: String?
        let latitude: Double
        let longitude: Double

        var label: String {
            [name, admin1, country]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        }

        var regionLabel: String? {
            let parts = [admin1, country]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }
    }

    /// Canonical weather snapshot. All temperatures are stored in Celsius; wind speed is km/h.
    struct Current: Decodable, Equatable {
        let temperatureCelsius: Double
        let apparentCelsius: Double
        let humidityPercent: Int?
        let windSpeedKmh: Double?
        let weatherCode: Int
        let isDay: Bool

        enum CodingKeys: String, CodingKey {
            case temperatureCelsius = "temperature_2m"
            case apparentCelsius = "apparent_temperature"
            case humidityPercent = "relative_humidity_2m"
            case windSpeedKmh = "wind_speed_10m"
            case weatherCode = "weather_code"
            case isDay = "is_day"
        }

        init(temperatureCelsius: Double, apparentCelsius: Double, humidityPercent: Int? = nil,
             windSpeedKmh: Double? = nil, weatherCode: Int, isDay: Bool) {
            self.temperatureCelsius = temperatureCelsius
            self.apparentCelsius = apparentCelsius
            self.humidityPercent = humidityPercent
            self.windSpeedKmh = windSpeedKmh
            self.weatherCode = weatherCode
            self.isDay = isDay
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            temperatureCelsius = try container.decode(Double.self, forKey: .temperatureCelsius)
            apparentCelsius = try container.decodeIfPresent(Double.self, forKey: .apparentCelsius) ?? temperatureCelsius
            humidityPercent = try container.decodeIfPresent(Int.self, forKey: .humidityPercent)
            windSpeedKmh = try container.decodeIfPresent(Double.self, forKey: .windSpeedKmh)
            weatherCode = try container.decode(Int.self, forKey: .weatherCode)
            let dayFlag = try container.decodeIfPresent(Int.self, forKey: .isDay) ?? 1
            isDay = dayFlag == 1
        }

        var condition: WeatherCondition {
            WeatherCondition(code: weatherCode, isDay: isDay)
        }
    }

    struct Hour: Identifiable, Equatable {
        let time: Date
        let temperatureCelsius: Double
        let precipitationProbability: Int?
        let condition: WeatherCondition
        var id: Date { time }
    }

    struct Snapshot: Equatable {
        let current: Current
        let highCelsius: Double?
        let lowCelsius: Double?
        let sunrise: Date?
        let sunset: Date?
        let hours: [Hour]
        let timeZone: TimeZone
        let updatedAt: Date
    }

    private struct SearchResponse: Decodable { let results: [City]? }

    struct ForecastResponse: Decodable {
        struct Day: Decodable {
            let temperature_2m_max: [Double?]?
            let temperature_2m_min: [Double?]?
            let sunrise: [Double?]?
            let sunset: [Double?]?
        }

        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let is_day: [Int?]?
            let precipitation_probability: [Int?]?

            func upcoming(after reference: Date = .now, limit: Int = 12) -> [Hour] {
                let count = min(time.count, temperature_2m.count, weather_code.count)
                let floor = reference.addingTimeInterval(-3600)
                var items: [Hour] = []
                items.reserveCapacity(min(limit, count))
                for index in 0..<count {
                    let date = Date(timeIntervalSince1970: time[index])
                    guard date > floor,
                          let temperature = temperature_2m[index],
                          let code = weather_code[index] else { continue }
                    let daylight = is_day.flatMap { index < $0.count ? $0[index] : nil } ?? 1
                    let precip = precipitation_probability.flatMap { index < $0.count ? $0[index] : nil }
                    items.append(Hour(
                        time: date,
                        temperatureCelsius: temperature,
                        precipitationProbability: precip,
                        condition: WeatherCondition(code: code, isDay: daylight == 1)
                    ))
                    if items.count >= limit { break }
                }
                return items
            }
        }

        let current: Current
        let daily: Day?
        let hourly: Hourly?
        let timezone: String?
        let utc_offset_seconds: Int?

        func toSnapshot(now: Date = .now) -> Snapshot {
            let tz = timezone.flatMap(TimeZone.init(identifier:))
                ?? utc_offset_seconds.flatMap(TimeZone.init(secondsFromGMT:))
                ?? .current
            let high = daily?.temperature_2m_max?.first.flatMap { $0 }
            let low = daily?.temperature_2m_min?.first.flatMap { $0 }
            let sunrise = daily?.sunrise?.first.flatMap { $0 }.map(Date.init(timeIntervalSince1970:))
            let sunset = daily?.sunset?.first.flatMap { $0 }.map(Date.init(timeIntervalSince1970:))
            return Snapshot(
                current: current,
                highCelsius: high,
                lowCelsius: low,
                sunrise: sunrise,
                sunset: sunset,
                hours: hourly?.upcoming(after: now, limit: 12) ?? [],
                timeZone: tz,
                updatedAt: now
            )
        }
    }

    private let defaults: UserDefaults
    private let fetcher: DataFetcher
    private let nowProvider: () -> Date
    private var requestTask: Task<Void, Never>?
    private var requestGeneration = 0
    private var locationHelper: LocationResolver?
    private var locationRequest: UUID?

    @Published var unit: WeatherUnit {
        didSet {
            defaults.set(unit.rawValue, forKey: WeatherDefaultsKey.unit)
        }
    }
    @Published private(set) var city: City?
    @Published private(set) var current: Current?
    @Published private(set) var highCelsius: Double?
    @Published private(set) var lowCelsius: Double?
    @Published private(set) var sunrise: Date?
    @Published private(set) var sunset: Date?
    @Published private(set) var hours: [Hour] = []
    @Published private(set) var cityTimeZone: TimeZone = .current
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isShowingCachedData = false
    @Published private(set) var results: [City] = []
    @Published private(set) var busy = false
    @Published private(set) var searching = false
    @Published private(set) var locating = false
    @Published private(set) var error: WeatherError?

    var message: String? { error?.message }
    var isForecastStale: Bool {
        guard let lastUpdated, current != nil else { return false }
        return isShowingCachedData || nowProvider().timeIntervalSince(lastUpdated) >= 600
    }

    var temperatureRange: String? {
        guard let highCelsius, let lowCelsius else { return nil }
        return "H \(formatTemperature(celsius: highCelsius, includeUnit: false))  L \(formatTemperature(celsius: lowCelsius, includeUnit: false))"
    }

    var accessibilitySummary: String {
        guard let current else { return message ?? (city == nil ? "Choose a city" : "Weather unavailable") }
        return [formatTemperature(celsius: current.temperatureCelsius), current.condition.title,
                temperatureRange, isForecastStale ? "Last available forecast" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    init(defaults: UserDefaults = .standard,
         fetcher: @escaping DataFetcher = { request in try await URLSession.shared.data(for: request) },
         now: @escaping () -> Date = { .now }) {
        self.defaults = defaults
        self.fetcher = fetcher
        self.nowProvider = now
        let storedUnit = defaults.string(forKey: WeatherDefaultsKey.unit).flatMap(WeatherUnit.init(rawValue:))
        self.unit = storedUnit ?? .automatic
        self.city = defaults.data(forKey: WeatherDefaultsKey.city).flatMap { try? JSONDecoder().decode(City.self, from: $0) }
    }

    func syncPreferencesFromDefaults() {
        let resolved = defaults.string(forKey: WeatherDefaultsKey.unit).flatMap(WeatherUnit.init(rawValue:)) ?? .automatic
        if unit != resolved { unit = resolved }
    }

    func formatTemperature(celsius: Double, includeUnit: Bool = true, locale: Locale = .current) -> String {
        unit.format(celsius: celsius, includeUnit: includeUnit, locale: locale)
    }

    func formatWind(kmh: Double, locale: Locale = .current) -> String {
        unit.formatWind(kmh: kmh, locale: locale)
    }

    func clearSearch() {
        cancelSearch()
        results = []
        if error == .noMatchingCities || error == .searchFailed { error = nil }
    }

    func cancelSearch() {
        guard searching else { return }
        requestGeneration += 1
        requestTask?.cancel()
        searching = false
        busy = false
    }

    func clearCity() {
        cancelLocation()
        requestGeneration += 1
        requestTask?.cancel()
        city = nil
        current = nil
        highCelsius = nil
        lowCelsius = nil
        sunrise = nil
        sunset = nil
        hours = []
        lastUpdated = nil
        isShowingCachedData = false
        results = []
        error = nil
        searching = false
        busy = false
        defaults.removeObject(forKey: WeatherDefaultsKey.city)
    }

    func search(_ query: String) {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else { return }
        cancelLocation()
        requestGeneration += 1
        let generation = requestGeneration
        results = []
        error = nil
        busy = true
        searching = true
        requestTask?.cancel()
        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result: SearchResponse = try await self.fetch(
                    "https://geocoding-api.open-meteo.com/v1/search",
                    query: ["name": name, "count": "6", "format": "json"]
                )
                guard !Task.isCancelled, self.requestGeneration == generation else { return }
                self.results = result.results ?? []
                if self.results.isEmpty { self.error = .noMatchingCities }
            } catch {
                guard !Task.isCancelled, self.requestGeneration == generation else { return }
                self.error = Self.isOffline(error) ? .offline : .searchFailed
            }
            if self.requestGeneration == generation {
                self.searching = false
                self.busy = false
            }
        }
    }

    func select(_ city: City) {
        cancelLocation()
        requestGeneration += 1
        requestTask?.cancel()
        self.city = city
        results = []
        current = nil
        highCelsius = nil
        lowCelsius = nil
        sunrise = nil
        sunset = nil
        hours = []
        lastUpdated = nil
        isShowingCachedData = false
        error = nil
        busy = false
        if let data = try? JSONEncoder().encode(city) {
            defaults.set(data, forKey: WeatherDefaultsKey.city)
        }
        refresh(force: true)
    }

    func useCurrentLocation() {
        guard !locating else { return }
        clearSearch()
        error = nil
        locating = true
        let request = UUID()
        locationRequest = request
        let helper = LocationResolver { [weak self] outcome in
            Task { @MainActor in
                guard let self, self.locationRequest == request else { return }
                self.locating = false
                self.locationHelper = nil
                self.locationRequest = nil
                switch outcome {
                case .success(let city):
                    self.select(city)
                case .failure(let weatherError):
                    self.error = weatherError
                }
            }
        }
        locationHelper = helper
        helper.request()
    }

    func cancelLocation() {
        guard locationRequest != nil else { return }
        locationRequest = nil
        locationHelper?.cancel()
        locationHelper = nil
        locating = false
    }

    func refreshWhileVisible() async {
        while !Task.isCancelled {
            refresh()
            do { try await Task.sleep(for: .seconds(60)) }
            catch { return }
        }
    }

    func refresh(force: Bool = false) {
        guard let city else { return }
        let now = nowProvider()
        if !force {
            if busy { return }
            if let lastUpdated, now.timeIntervalSince(lastUpdated) < 600 { return }
        }
        requestGeneration += 1
        let generation = requestGeneration
        let targetCityID = city.id
        error = nil
        searching = false
        busy = true
        requestTask?.cancel()
        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result: ForecastResponse = try await self.fetch(
                    "https://api.open-meteo.com/v1/forecast",
                    query: [
                        "latitude": String(city.latitude),
                        "longitude": String(city.longitude),
                        // Always request canonical Celsius so views never risk double-converting Fahrenheit.
                        "temperature_unit": "celsius",
                        "wind_speed_unit": "kmh",
                        "current": "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day",
                        "daily": "temperature_2m_max,temperature_2m_min,sunrise,sunset",
                        "hourly": "temperature_2m,weather_code,is_day,precipitation_probability",
                        "forecast_days": "2",
                        "timezone": "auto",
                        "timeformat": "unixtime"
                    ]
                )
                guard !Task.isCancelled, self.requestGeneration == generation, self.city?.id == targetCityID else { return }
                self.apply(result.toSnapshot(now: self.nowProvider()))
            } catch let urlError as URLError {
                guard !Task.isCancelled, self.requestGeneration == generation, self.city?.id == targetCityID else { return }
                self.error = Self.isOffline(urlError) ? .offline : .unavailable
                if self.current != nil { self.isShowingCachedData = true }
            } catch is DecodingError {
                guard !Task.isCancelled, self.requestGeneration == generation, self.city?.id == targetCityID else { return }
                self.error = .invalidResponse
                if self.current != nil { self.isShowingCachedData = true }
            } catch {
                guard !Task.isCancelled, self.requestGeneration == generation, self.city?.id == targetCityID else { return }
                self.error = .unavailable
                if self.current != nil { self.isShowingCachedData = true }
            }
            if self.requestGeneration == generation { self.busy = false }
        }
    }

    func applySnapshot(_ snapshot: Snapshot, for city: City) {
        self.city = city
        apply(snapshot)
    }

    private func apply(_ snapshot: Snapshot) {
        current = snapshot.current
        highCelsius = snapshot.highCelsius
        lowCelsius = snapshot.lowCelsius
        sunrise = snapshot.sunrise
        sunset = snapshot.sunset
        hours = snapshot.hours
        cityTimeZone = snapshot.timeZone
        lastUpdated = snapshot.updatedAt
        isShowingCachedData = false
        error = nil
    }

    private static func isOffline(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return true
        default:
            return false
        }
    }

    private func fetch<T: Decodable>(_ endpoint: String, query: [String: String]) async throws -> T {
        var parts = URLComponents(string: endpoint)!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await fetcher(request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

private final class LocationResolver: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private let completion: (Result<WeatherStore.City, WeatherError>) -> Void
    private var requestedLocation = false
    private var finished = false

    init(completion: @escaping (Result<WeatherStore.City, WeatherError>) -> Void) {
        self.completion = completion
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func request() {
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            requestCoordinates()
        case .notDetermined:
            NSApp.activate()
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            finish(.failure(.locationDenied))
        @unknown default:
            finish(.failure(.locationUnavailable))
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            requestCoordinates()
        case .denied, .restricted:
            finish(.failure(.locationDenied))
        case .notDetermined:
            break
        @unknown default:
            finish(.failure(.locationUnavailable))
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.first else {
            finish(.failure(.locationUnavailable))
            return
        }
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            guard let self else { return }
            let placemark = placemarks?.first
            let name = placemark?.locality ?? placemark?.subAdministrativeArea ?? "Current Location"
            let id = Int((location.coordinate.latitude * 1000).rounded()) * 100_000
                + Int((location.coordinate.longitude * 1000).rounded())
            self.finish(.success(WeatherStore.City(
                id: id == 0 ? -1 : id,
                name: name,
                admin1: placemark?.administrativeArea,
                country: placemark?.country,
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied {
            finish(.failure(.locationDenied))
        } else {
            finish(.failure(.locationUnavailable))
        }
    }

    private func finish(_ result: Result<WeatherStore.City, WeatherError>) {
        guard !finished else { return }
        cancel()
        completion(result)
    }

    private func requestCoordinates() {
        guard !requestedLocation, !finished else { return }
        requestedLocation = true
        manager.requestLocation()
    }

    func cancel() {
        finished = true
        manager.delegate = nil
        geocoder.cancelGeocode()
    }
}

struct WeatherSymbolView: View {
    let condition: WeatherCondition
    let size: CGFloat

    var body: some View {
        Group {
            if condition.usesPaletteRendering {
                Image(systemName: condition.symbol)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(condition.primaryColor, condition.secondaryColor)
            } else {
                Image(systemName: condition.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(condition.primaryColor)
            }
        }
        .font(.system(size: size, weight: .medium))
        .accessibilityLabel(condition.title)
    }
}

struct NotchWeatherView: View {
    @ObservedObject var store: WeatherStore
    var dynamicWeather: DynamicWeatherStore?
    var openSettings: (() -> Void)?
    var embedded = false
    @Environment(\.notchMotionReduced) private var reduceMotion
    @FocusState private var searchFocused: Bool

    private var showsSearchField: Bool {
        store.showsSearchField
    }

    var body: some View {
        VStack(alignment: .leading, spacing: showsSearchField ? 4 : 8) {
            header

            if showsSearchField {
                searchBar
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let message = store.message {
                HStack(spacing: 5) {
                    Image(systemName: store.error == .offline ? "wifi.slash" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text(message).font(NotchDesign.supporting)
                }
                .foregroundStyle(store.error == .offline ? Color.white.opacity(0.68) : peach)
            }

            if !store.results.isEmpty {
                searchResults
            } else if let current = store.current, let city = store.city {
                currentHero(current: current, city: city)
                if !store.hours.isEmpty {
                    Rectangle().fill(.white.opacity(0.09)).frame(height: 0.5)
                    hourlyStrip
                }
                footer(current: current)
            } else if store.busy || store.locating {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(store.locating ? "Finding your location…" : store.searching ? "Searching cities…" : "Loading weather…")
                        .font(NotchDesign.supporting)
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, minHeight: 96)
            } else if store.city != nil {
                VStack(spacing: 8) {
                    Image(systemName: "cloud.slash")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("Weather unavailable")
                        .font(.system(size: 12.5, weight: .semibold))
                    Button("Retry") { store.refresh(force: true) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, minHeight: 96)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "cloud.sun.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white.opacity(0.92), Color(red: 1.0, green: 0.78, blue: 0.28))
                        .font(.system(size: 26))
                    Text("Choose a city")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Search above or use your current location.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, minHeight: 74)
            }

            if let dynamicWeather {
                DynamicWeatherQuickBar(store: dynamicWeather, openSettings: openSettings)
            }
        }
        .padding(embedded ? 11 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(EmbeddedCardModifier(enabled: embedded))
        .animation(reduceMotion ? nil : NotchMotion.selection, value: showsSearchField)
        .animation(reduceMotion ? nil : NotchMotion.selection, value: store.results.count)
        .task { await store.refreshWhileVisible() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "location.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(store.current?.condition.primaryColor ?? Color.white.opacity(0.65))
                Text(store.city?.name ?? "Choose location")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if store.isForecastStale, let updated = store.lastUpdated {
                    Text("Last updated \(updated, style: .relative) ago")
                        .font(NotchDesign.caption)
                        .foregroundStyle(NotchDesign.secondaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(.white.opacity(0.11), in: Capsule())
                }
            }
            Spacer(minLength: 4)
            headerButton("Use current location", symbol: store.locating ? "location.circle" : "location") {
                store.useCurrentLocation()
            }
            .disabled(store.locating)
            headerButton(showsSearchField ? "Close search" : "Search city",
                         symbol: showsSearchField && store.city != nil ? "xmark" : "magnifyingglass") {
                if showsSearchField && store.city != nil {
                    store.showingSearch = false
                    store.searchText = ""
                    store.clearSearch()
                } else {
                    store.showingSearch = true
                    searchFocused = true
                }
            }
            if store.city != nil {
                headerButton("Refresh weather", symbol: "arrow.clockwise") {
                    store.refresh(force: true)
                }
                .disabled(store.busy)
            }
        }
    }

    private func headerButton(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(paper)
                .frame(width: 22, height: 22)
                .background(.white.opacity(0.09), in: Circle())
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .accessibilityLabel(label)
        .help(label)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.55))
            ZStack(alignment: .leading) {
                if store.searchText.isEmpty {
                    Text("Search city…")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.50))
                        .allowsHitTesting(false)
                }
                TextField("", text: $store.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .focused($searchFocused)
                    .onSubmit(performSearch)
                    .accessibilityLabel("Search city")
            }
            if !store.searchText.isEmpty {
                Button {
                    store.searchText = ""
                    store.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
            }
            if store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                Button("Go", action: performSearch)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.18), in: Capsule())
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var searchResults: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(store.results) { candidate in
                    Button {
                        store.select(candidate)
                        store.searchText = ""
                        store.showingSearch = false
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(candidate.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if let region = candidate.regionLabel {
                                    Text(region)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.white.opacity(0.58))
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 152)
        .scrollIndicators(.hidden)
    }

    private func currentHero(current: WeatherStore.Current, city: WeatherStore.City) -> some View {
        HStack(alignment: .center, spacing: 12) {
            WeatherSymbolView(condition: current.condition, size: showsSearchField ? 29 : 38)
                .frame(width: showsSearchField ? 36 : 44, height: showsSearchField ? 32 : 42)
            Text(store.formatTemperature(celsius: current.temperatureCelsius))
                .font(.system(size: showsSearchField ? 30 : 38, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(current.condition.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                Text("Feels like \(store.formatTemperature(celsius: current.apparentCelsius))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .monospacedDigit()
                    .lineLimit(1)
                if let range = store.temperatureRange {
                    Text(range).font(NotchDesign.reading).foregroundStyle(NotchDesign.secondaryText)
                } else if let region = city.regionLabel {
                    Text(region)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, showsSearchField ? 3 : 10)
        .dynamicNotchCard()
    }

    private var hourlyStrip: some View {
        let showsPrecip = store.hours.contains { ($0.precipitationProbability ?? 0) >= 20 }
        return ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(store.hours) { hour in
                    let age = Date.now.timeIntervalSince(hour.time)
                    let isCurrent = (0..<3600).contains(age)
                    VStack(spacing: showsSearchField ? 3 : 4) {
                        Text(isCurrent ? "Now" : hourLabel(hour.time))
                            .font(.system(size: 9.5, weight: isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? paper : muted)
                            .lineLimit(1)
                        WeatherSymbolView(condition: hour.condition, size: 15)
                            .frame(height: 17)
                        if showsPrecip {
                            if let precip = hour.precipitationProbability, precip >= 20 {
                                Text("\(precip)%")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))
                                    .monospacedDigit()
                            } else {
                                Text(" ")
                                    .font(.system(size: 8.5))
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(store.formatTemperature(celsius: hour.temperatureCelsius, includeUnit: false))
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.95))
                    }
                    .frame(width: 44)
                    .padding(.vertical, showsSearchField ? 2 : 5)
                    .background(isCurrent ? NotchDesign.card : .clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollIndicators(.hidden)
    }

    private func footer(current: WeatherStore.Current) -> some View {
        let ref = store.lastUpdated ?? .now
        let solarEvent: (Date, String)? = {
            if let sunset = store.sunset, let sunrise = store.sunrise, ref >= sunrise && ref < sunset {
                return (sunset, "sunset.fill")
            }
            if let sunrise = store.sunrise { return (sunrise, "sunrise.fill") }
            if let sunset = store.sunset { return (sunset, "sunset.fill") }
            return nil
        }()
        return HStack(spacing: 10) {
            if let humidity = current.humidityPercent {
                Label("\(humidity)%", systemImage: "humidity.fill")
            }
            if let wind = current.windSpeedKmh {
                Label(store.formatWind(kmh: wind), systemImage: "wind")
            }
            if let solarEvent {
                Label(clockLabel(solarEvent.0), systemImage: solarEvent.1)
            }
            Spacer(minLength: 4)
            Link("Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
                .foregroundStyle(.white.opacity(0.50))
        }
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.62))
        .monospacedDigit()
        .lineLimit(1)
    }

    private func hourLabel(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .omitted, timeZone: store.cityTimeZone).hour(.defaultDigits(amPM: .abbreviated)))
    }

    private func clockLabel(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: store.cityTimeZone))
    }

    private func performSearch() {
        store.search(store.searchText)
    }
}

private struct EmbeddedCardModifier: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.dynamicNotchCard() }
        else { content }
    }
}

struct DynamicWeatherQuickBar: View {
    @ObservedObject var store: DynamicWeatherStore
    var openSettings: (() -> Void)?

    private static let quickPresets: [DynamicWeatherPreset] = [
        .rainyDay, .snowfall, .autumnBreeze, .goldenHour, .storm
    ]

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkles")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(store.isActive ? Color(red: 0.72, green: 0.86, blue: 1.0) : muted)
                .accessibilityHidden(true)

            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    chip(title: "Off", symbol: "slash.circle", active: !store.configuration.enabled, tint: .white) {
                        store.turnOff()
                    }
                    chip(title: "Sync", symbol: "location.fill",
                         active: store.configuration.enabled && store.configuration.syncWithLocalWeather,
                         tint: Color(red: 0.45, green: 0.78, blue: 1.0)) {
                        store.toggleSync()
                    }
                    ForEach(Self.quickPresets) { preset in
                        chip(title: preset.shortTitle, symbol: preset.symbol,
                             active: store.activePreset == preset,
                             tint: preset.accent) {
                            store.togglePreset(preset)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)

            if let openSettings {
                Button(action: openSettings) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(paper.opacity(0.86))
                        .frame(width: 22, height: 22)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(NotchButtonStyle(radius: 11))
                .help("Customize Dynamic Weather")
                .accessibilityLabel("Customize Dynamic Weather")
            }
        }
        .padding(.top, 2)
    }

    private func chip(title: String, symbol: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(active ? Color.white : Color.white.opacity(0.76))
            .padding(.horizontal, 7.5)
            .padding(.vertical, 4)
            .background(
                active ? tint.opacity(0.32) : Color.white.opacity(0.07),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(active ? tint.opacity(0.55) : Color.white.opacity(0.07), lineWidth: 0.65)
            }
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .accessibilityLabel("Dynamic Weather \(title)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
