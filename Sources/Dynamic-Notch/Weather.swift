import SwiftUI

@MainActor
final class WeatherStore: ObservableObject {
    struct City: Codable, Identifiable {
        let id: Int
        let name: String
        let admin1: String?
        let country: String?
        let latitude: Double
        let longitude: Double

        var label: String {
            [name, admin1, country].compactMap { $0 }.joined(separator: ", ")
        }
    }

    struct Current: Decodable {
        let temperature_2m: Double
        let apparent_temperature: Double
        let weather_code: Int
        let is_day: Int

        var conditions: (title: String, icon: String) {
            switch weather_code {
            case 0: (is_day == 1 ? "Clear" : "Clear night", is_day == 1 ? "sun.max" : "moon.stars")
            case 1...2: ("Partly cloudy", is_day == 1 ? "cloud.sun" : "cloud.moon")
            case 3: ("Overcast", "cloud")
            case 45, 48: ("Fog", "cloud.fog")
            case 51...67, 80...82: ("Rain", "cloud.rain")
            case 71...77, 85...86: ("Snow", "cloud.snow")
            case 95...99: ("Thunderstorms", "cloud.bolt.rain")
            default: ("Current conditions", "cloud")
            }
        }
    }

    struct Hour: Identifiable {
        let time: Date
        let temperature: Double
        let conditions: Current
        var id: Date { time }
    }

    private struct SearchResponse: Decodable { let results: [City]? }
    private struct ForecastResponse: Decodable {
        struct Day: Decodable {
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
        }

        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let is_day: [Int?]

            var next: [Hour] {
                let count = min(time.count, temperature_2m.count, weather_code.count, is_day.count)
                return (0..<count).compactMap { index in
                    let date = Date(timeIntervalSince1970: time[index])
                    guard date >= .now, let temperature = temperature_2m[index],
                          let code = weather_code[index], let daylight = is_day[index] else { return nil }
                    return Hour(time: date, temperature: temperature,
                                conditions: Current(temperature_2m: temperature, apparent_temperature: temperature,
                                                    weather_code: code, is_day: daylight))
                }
            }
        }

        let current: Current
        let daily: Day?
        let hourly: Hourly?
        let timezone: String?
    }

    private let defaults: UserDefaults
    private var request: Task<Void, Never>?
    private var fetchedAt: Date?
    @Published private(set) var city: City?
    @Published private(set) var current: Current?
    @Published private(set) var high: Double?
    @Published private(set) var low: Double?
    @Published private(set) var hours: [Hour] = []
    @Published private(set) var cityTimeZone: TimeZone = .current
    @Published private(set) var results: [City] = []
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    let fahrenheit = Locale.current.measurementSystem == .us

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        city = defaults.data(forKey: "Weather.city").flatMap { try? JSONDecoder().decode(City.self, from: $0) }
    }

    func search(_ query: String) {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else { return }
        results = []
        message = nil
        busy = true
        request?.cancel()
        request = Task {
            do {
                let result: SearchResponse = try await fetch("https://geocoding-api.open-meteo.com/v1/search",
                                                             query: ["name": name, "count": "5"])
                guard !Task.isCancelled else { return }
                results = result.results ?? []
                if results.isEmpty { message = "No matching cities." }
            } catch {
                if !Task.isCancelled { message = "Couldn’t search for that city." }
            }
            if !Task.isCancelled { busy = false }
        }
    }

    func select(_ city: City) {
        self.city = city
        results = []
        current = nil
        high = nil
        low = nil
        hours = []
        fetchedAt = nil
        if let data = try? JSONEncoder().encode(city) { defaults.set(data, forKey: "Weather.city") }
        refresh(force: true)
    }

    func refresh(force: Bool = false) {
        guard let city, force || (!busy && (fetchedAt.map { Date().timeIntervalSince($0) >= 600 } ?? true)) else { return }
        message = nil
        busy = true
        request?.cancel()
        request = Task {
            do {
                let result: ForecastResponse = try await fetch("https://api.open-meteo.com/v1/forecast", query: [
                    "latitude": String(city.latitude), "longitude": String(city.longitude),
                    "current": "temperature_2m,apparent_temperature,weather_code,is_day",
                    "daily": "temperature_2m_max,temperature_2m_min",
                    "timezone": "auto", "forecast_days": "2", "timeformat": "unixtime",
                    "hourly": "temperature_2m,weather_code,is_day",
                    "temperature_unit": fahrenheit ? "fahrenheit" : "celsius"
                ])
                guard !Task.isCancelled else { return }
                current = result.current
                high = result.daily?.temperature_2m_max.first ?? nil
                low = result.daily?.temperature_2m_min.first ?? nil
                hours = Array((result.hourly?.next ?? []).prefix(6))
                cityTimeZone = result.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
                fetchedAt = .now
            } catch {
                if !Task.isCancelled { message = "Couldn’t refresh the weather." }
            }
            if !Task.isCancelled { busy = false }
        }
    }

    private func fetch<T: Decodable>(_ endpoint: String, query: [String: String]) async throws -> T {
        var parts = URLComponents(string: endpoint)!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

struct NotchWeatherView: View {
    @ObservedObject var store: WeatherStore
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                TextField("Search a city", text: $query).textFieldStyle(.roundedBorder).onSubmit(search)
                Action("Search", icon: "magnifyingglass", action: search)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
                if store.city != nil {
                    IconAction("Refresh weather", icon: "arrow.clockwise") { store.refresh(force: true) }
                }
            }
            if let message = store.message {
                Text(message).foregroundStyle(peach).font(.system(size: 11))
            }
            if !store.results.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.results) { city in
                            Button {
                                store.select(city)
                                query = ""
                            } label: {
                                HStack {
                                    Text(city.label).font(.system(size: 12)).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 10))
                                }
                                .padding(6).background(raised, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if let current = store.current, let city = store.city {
                HStack(spacing: 12) {
                    Image(systemName: current.conditions.icon)
                        .font(.system(size: 31, weight: .light)).foregroundStyle(accent)
                    Text(temperature(current.temperature_2m))
                        .font(.system(size: 34, weight: .medium, design: .rounded))
                        .monospacedDigit()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(city.label).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(current.conditions.title + " · Feels like " + temperature(current.apparent_temperature))
                            .font(.system(size: 11)).foregroundStyle(muted)
                        if let high = store.high, let low = store.low {
                            Text("H \(temperature(high))  L \(temperature(low))")
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(muted)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                if !store.hours.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(store.hours) { hour in
                            VStack(spacing: 3) {
                                Text(hour.time, format: Date.FormatStyle(date: .omitted, time: .omitted,
                                                                          timeZone: store.cityTimeZone).hour())
                                    .foregroundStyle(muted)
                                Image(systemName: hour.conditions.conditions.icon).foregroundStyle(accent)
                                    .accessibilityLabel(hour.conditions.conditions.title)
                                Text(temperature(hour.temperature))
                            }.font(.system(size: 9, weight: .medium)).frame(maxWidth: .infinity)
                        }
                    }.padding(.vertical, 4)
                }
            } else {
                EmptyNotice(icon: "cloud.sun", title: store.busy ? "Loading weather…" : "Local forecast",
                            detail: "Search for a city to display current conditions.")
            }
            Link("Weather by Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
                .font(.system(size: 10))
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicNotchCard()
        .task { store.refresh() }
    }

    private func search() { store.search(query) }

    private func temperature(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + (store.fahrenheit ? "°F" : "°C")
    }
}
