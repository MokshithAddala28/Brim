import SwiftUI

/// The forecast in the Calendar tab, from open-meteo.com: free, no account, no key. Off until switched on.
/// The city is typed in, so Brim never asks for this Mac's location. It asks for a forecast only when the
/// Calendar tab opens, at most every half hour, and sends the city's position rounded to about a kilometre.
final class Weather: ObservableObject {
    static let shared = Weather()

    struct City: Codable, Equatable, Identifiable {
        var name: String, region: String
        var latitude: Double, longitude: Double
        var id: String { "\(latitude),\(longitude)" }
        var full: String { region.isEmpty ? name : "\(name), \(region)" }
    }

    enum Sky: Equatable {
        case clear, someClouds, cloudy, fog, drizzle, rain, showers, snow, storm

        /// The World Meteorological Organization's numbers for the weather.
        init(code: Int) {
            switch code {
            case 0: self = .clear
            case 1, 2: self = .someClouds
            case 45, 48: self = .fog
            case 51...57: self = .drizzle
            case 61...67: self = .rain
            case 71...77, 85, 86: self = .snow
            case 80...82: self = .showers
            case 95...99: self = .storm
            default: self = .cloudy
            }
        }
        var symbol: String {
            switch self {
            case .clear: return "sun.max.fill"
            case .someClouds: return "cloud.sun.fill"
            case .cloudy: return "cloud.fill"
            case .fog: return "cloud.fog.fill"
            case .drizzle: return "cloud.drizzle.fill"
            case .rain: return "cloud.rain.fill"
            case .showers: return "cloud.heavyrain.fill"
            case .snow: return "cloud.snow.fill"
            case .storm: return "cloud.bolt.rain.fill"
            }
        }
        var words: String {
            switch self {
            case .clear: return "Sunny"
            case .someClouds: return "Some clouds"
            case .cloudy: return "Cloudy"
            case .fog: return "Foggy"
            case .drizzle: return "Drizzle"
            case .rain: return "Rain"
            case .showers: return "Showers"
            case .snow: return "Snow"
            case .storm: return "Thunderstorms"
            }
        }
    }

    /// Temperatures are in °C; `degrees` shows them the way this Mac does.
    struct Day: Equatable {
        var date: String // "2026-12-31", in the city's own time
        var sky: Sky
        var high: Double, low: Double
        /// Chance of rain or snow, 0 to 100.
        var chance = 0
        /// Only for today.
        var now: Double?

        /// What to do about it, rather than more numbers.
        var advice: String {
            switch sky {
            case .storm: return "Stormy, stay cosy"
            case .snow: return "Snow! Boots on"
            case .rain, .showers: return "Take an umbrella"
            case .drizzle: return chance >= 40 ? "Take an umbrella" : "A little drizzle"
            default: break
            }
            if chance >= 60 { return "Maybe an umbrella" }
            if high >= 32 { return "Hot, drink water" }
            if high <= 3 { return "Wrap up warm" }
            return sky.words
        }
    }

    @Published private(set) var days: [Day] = []
    /// Cities found for what was typed in Settings; nil before searching.
    @Published private(set) var found: [City]?
    @Published private(set) var isSearching = false
    @Published private(set) var failed = false

    private(set) var fetched = Date.distantPast
    private var place: City?

    /// How a request is sent; the self-test puts its own answers here, so tests never go online.
    var send: (URLRequest, @escaping (Data?, Int) -> Void) -> Void = { request, done in
        if SelfTest.isActive { return }
        Weather.session.dataTask(with: request) { data, response, _ in
            done(data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }.resume()
    }

    /// No cookies, nothing saved to disk.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 12
        return URLSession(configuration: c)
    }()

    /// The forecast for a day of the calendar, if it reaches that far.
    func day(_ d: Date) -> Day? {
        guard !days.isEmpty else { return nil }
        let key = Self.key(d)
        return days.first { $0.date == key }
    }

    /// Gets the forecast if there isn't a fresh one. `nil`: weather is off, so forget it.
    func refresh(_ city: City?, at now: Date = Date()) {
        guard let city else {
            place = nil; fetched = .distantPast
            if !days.isEmpty { days = [] }
            return
        }
        if city != place { place = city; fetched = .distantPast; days = [] }
        guard now.timeIntervalSince(fetched) > 30 * 60 else { return }
        let before = fetched
        fetched = now // one request at a time
        ask(Self.forecast(city)) { [weak self] data, code in
            guard let self, self.place == city else { return }
            if code == 200, let d = Self.read(data) {
                withAnimation(.easeOut(duration: 0.2)) { self.days = d }
            } else {
                self.fetched = before // offline: try again next time the tab opens
            }
        }
    }

    func search(_ typed: String) {
        let name = typed.trimmingCharacters(in: .whitespaces)
        guard name.count > 1, !isSearching else { return }
        isSearching = true; failed = false
        ask(Self.lookUp(name)) { [weak self] data, code in
            guard let self else { return }
            self.isSearching = false
            self.failed = code != 200
            self.found = code == 200 ? Self.cities(data) : nil
        }
    }

    func forgetSearch() { found = nil; failed = false }

    private func ask(_ url: URL?, _ done: @escaping (Data?, Int) -> Void) {
        guard let url else { done(nil, 0); return }
        var r = URLRequest(url: url)
        r.setValue("Brim (a notch app for the Mac)", forHTTPHeaderField: "User-Agent")
        send(r) { data, code in DispatchQueue.main.async { done(data, code) } }
    }

    // MARK: Requests and answers

    static func forecast(_ c: City) -> URL? {
        url("https://api.open-meteo.com/v1/forecast", [
            ("latitude", String(format: "%.2f", c.latitude)), ("longitude", String(format: "%.2f", c.longitude)),
            ("current", "temperature_2m,weather_code"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            ("timezone", "auto"), ("forecast_days", "14")])
    }

    static func lookUp(_ name: String) -> URL? {
        url("https://geocoding-api.open-meteo.com/v1/search", [("name", name), ("count", "4"), ("language", "en"), ("format", "json")])
    }

    private static func url(_ base: String, _ query: [(String, String)]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c?.url
    }

    private struct Reply: Decodable {
        struct Now: Decodable { var time: String, temperature_2m: Double?, weather_code: Int? }
        struct Daily: Decodable {
            var time: [String]
            var weather_code: [Int?], temperature_2m_max: [Double?], temperature_2m_min: [Double?]
            var precipitation_probability_max: [Double?]?
        }
        var current: Now?
        var daily: Daily
    }

    static func read(_ data: Data?) -> [Day]? {
        guard let r = data.flatMap({ try? JSONDecoder().decode(Reply.self, from: $0) }) else { return nil }
        let d = r.daily
        var out: [Day] = []
        for (i, date) in d.time.enumerated() {
            guard i < d.weather_code.count, i < d.temperature_2m_max.count, i < d.temperature_2m_min.count,
                  let code = d.weather_code[i], let high = d.temperature_2m_max[i], let low = d.temperature_2m_min[i] else { continue }
            var chance = 0.0
            if let all = d.precipitation_probability_max, i < all.count { chance = all[i] ?? 0 }
            var day = Day(date: date, sky: Sky(code: code), high: high, low: low, chance: Int(chance))
            if let n = r.current, n.time.hasPrefix(date) { day.now = n.temperature_2m }
            out.append(day)
        }
        return out.isEmpty ? nil : out
    }

    private struct Places: Decodable {
        struct Place: Decodable { var name: String, latitude: Double, longitude: Double, admin1: String?, country: String? }
        var results: [Place]?
    }

    static func cities(_ data: Data?) -> [City] {
        let all = data.flatMap { try? JSONDecoder().decode(Places.self, from: $0) }?.results ?? []
        return all.map { p in
            City(name: p.name, region: [p.admin1, p.country].compactMap { $0 }.filter { $0 != p.name }.joined(separator: ", "), latitude: p.latitude, longitude: p.longitude)
        }
    }

    // MARK: Showing it

    private static func key(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// "46°" or "8°", as this Mac is set up.
    static func degrees(_ celsius: Double, locale: Locale = .current) -> String {
        let f = MeasurementFormatter()
        f.locale = locale
        f.unitOptions = .temperatureWithoutUnit
        f.numberFormatter.maximumFractionDigits = 0
        let s = f.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
        return s == "-0°" ? "0°" : s
    }

    /// Self-test only.
    func loadSample(_ city: City?) {
        place = city
        let skies: [(Sky, Double, Double, Int)] = [(.someClouds, 11, 4, 10), (.rain, 9, 5, 90), (.snow, 1, -4, 80), (.clear, 3, -5, 0), (.storm, 14, 8, 95)]
        days = skies.enumerated().map { i, s in
            Day(date: Self.key(Calendar.current.date(byAdding: .day, value: i, to: Date()) ?? Date()), sky: s.0, high: s.1, low: s.2, chance: s.3, now: i == 0 ? 8 : nil)
        }
        fetched = Date()
    }
}
