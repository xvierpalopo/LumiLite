import CoreLocation
import Foundation

public actor BMKGClient {
    private let session: URLSession
    private let placeCacheKey = "lumi.bmkg.place.cache"
    private let cacheTTL: TimeInterval = 7 * 24 * 60 * 60
    private let maxCacheDistanceMeters: Double = 3000

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func resolveADM4(latitude: Double, longitude: Double) async -> BMKGPlaceCache? {
        if let cached = loadCachedPlace(), isCacheValid(cached, latitude: latitude, longitude: longitude) {
            return cached
        }

        guard let nominatim = await reverseGeocode(latitude: latitude, longitude: longitude),
              nominatim.address.countryCode?.lowercased() == "id" else {
            return nil
        }

        let addr = nominatim.address
        let provinceQuery = addr.state ?? ""
        let regencyQuery = addr.city ?? addr.county ?? addr.municipality ?? addr.region ?? ""
        let districtQuery = addr.cityDistrict ?? addr.suburb ?? addr.district ?? addr.town ?? ""
        let villageQuery = addr.village ?? addr.neighbourhood ?? addr.quarter ?? addr.hamlet ?? ""

        guard let provinces = await fetchWilayahList(urlString: "https://wilayah.id/api/provinces.json"),
              let prov = Self.bestMatch(query: provinceQuery, in: provinces) else {
            return nil
        }

        guard let regencies = await fetchWilayahList(urlString: "https://wilayah.id/api/regencies/\(prov.code).json"),
              let reg = Self.bestMatch(query: regencyQuery, in: regencies) ?? regencies.first else {
            return nil
        }

        guard let districts = await fetchWilayahList(urlString: "https://wilayah.id/api/districts/\(reg.code).json"),
              let dist = Self.bestMatch(query: districtQuery, in: districts) ?? districts.first else {
            return nil
        }

        guard let villages = await fetchWilayahList(urlString: "https://wilayah.id/api/villages/\(dist.code).json"),
              let vill = Self.bestMatch(query: villageQuery, in: villages) ?? villages.first else {
            return nil
        }

        let place = BMKGPlaceCache(
            adm4Code: vill.code,
            desa: vill.name,
            latitude: latitude,
            longitude: longitude,
            cachedAt: Date()
        )
        saveCachedPlace(place)
        return place
    }

    public func fetchForecast(adm4Code: String) async -> [BMKGForecastSlot] {
        var components = URLComponents(string: "https://api.bmkg.go.id/publik/prakiraan-cuaca")
        components?.queryItems = [URLQueryItem(name: "adm4", value: adm4Code)]
        guard let url = components?.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(BMKGResponse.self, from: data),
              let firstData = decoded.data.first else {
            return []
        }

        let flat = firstData.cuaca.flatMap { $0 }
        return flat.compactMap { raw -> BMKGForecastSlot? in
            guard let date = Self.parseBMKGDate(raw.datetime ?? raw.localDatetime) else { return nil }
            return BMKGForecastSlot(
                date: date,
                precipitation3hMM: raw.tp ?? 0,
                weatherCode: raw.weather ?? 0,
                descriptionEN: raw.weatherDescEn ?? ""
            )
        }
    }

    private func reverseGeocode(latitude: Double, longitude: Double) async -> NominatimResponse? {
        var components = URLComponents(string: "https://nominatim.openstreetmap.org/reverse")
        components?.queryItems = [
            URLQueryItem(name: "lat", value: String(format: "%.5f", latitude)),
            URLQueryItem(name: "lon", value: String(format: "%.5f", longitude)),
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "zoom", value: "14"),
            URLQueryItem(name: "accept-language", value: "id")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("LumiLite/1.0 (macOS; contact@lumilite.local)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(NominatimResponse.self, from: data)
    }

    private func fetchWilayahList(urlString: String) async -> [WilayahItem]? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(WilayahResponse.self, from: data) else {
            return nil
        }
        return decoded.data
    }

    private func isCacheValid(_ cached: BMKGPlaceCache, latitude: Double, longitude: Double) -> Bool {
        guard Date().timeIntervalSince(cached.cachedAt) < cacheTTL else { return false }
        let loc1 = CLLocation(latitude: cached.latitude, longitude: cached.longitude)
        let loc2 = CLLocation(latitude: latitude, longitude: longitude)
        return loc1.distance(from: loc2) <= maxCacheDistanceMeters
    }

    private func loadCachedPlace() -> BMKGPlaceCache? {
        guard let data = UserDefaults.standard.data(forKey: placeCacheKey) else { return nil }
        return try? JSONDecoder().decode(BMKGPlaceCache.self, from: data)
    }

    private func saveCachedPlace(_ place: BMKGPlaceCache) {
        if let data = try? JSONEncoder().encode(place) {
            UserDefaults.standard.set(data, forKey: placeCacheKey)
        }
    }

    private static func bestMatch(query: String, in items: [WilayahItem]) -> WilayahItem? {
        let normalizedQuery = normalizeAdminName(query)
        guard !normalizedQuery.isEmpty else { return nil }

        if let exact = items.first(where: { normalizeAdminName($0.name) == normalizedQuery }) {
            return exact
        }

        let queryTokens = Set(normalizedQuery.split(separator: " ").map(String.init))
        var bestItem: WilayahItem?
        var bestScore: Double = 0

        for item in items {
            let norm = normalizeAdminName(item.name)
            if norm.contains(normalizedQuery) || normalizedQuery.contains(norm) {
                let score = 0.85 + Double(min(norm.count, normalizedQuery.count)) / Double(max(norm.count, normalizedQuery.count, 1)) * 0.14
                if score > bestScore {
                    bestScore = score
                    bestItem = item
                }
                continue
            }
            let itemTokens = Set(norm.split(separator: " ").map(String.init))
            let overlap = queryTokens.intersection(itemTokens).count
            if overlap > 0 {
                let score = Double(overlap) / Double(max(queryTokens.count, itemTokens.count))
                if score > bestScore {
                    bestScore = score
                    bestItem = item
                }
            }
        }
        return bestScore >= 0.4 ? bestItem : nil
    }

    private static func normalizeAdminName(_ raw: String) -> String {
        var s = raw.lowercased()
            .replacingOccurrences(of: "daerah khusus ibukota ", with: "dki ")
            .replacingOccurrences(of: "daerah istimewa ", with: "di ")
        let prefixes = ["kota administrasi ", "kabupaten administrasi ", "kota ", "kabupaten ", "kab. ", "kecamatan ", "kec. ", "kelurahan ", "kel. ", "desa "]
        for prefix in prefixes where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        let cleaned = s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(cleaned)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func parseBMKGDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .current
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.date(from: raw)
    }
}

private struct NominatimResponse: Decodable {
    let address: NominatimAddress
}

private struct NominatimAddress: Decodable {
    let countryCode: String?
    let state: String?
    let city: String?
    let county: String?
    let municipality: String?
    let region: String?
    let cityDistrict: String?
    let suburb: String?
    let district: String?
    let town: String?
    let village: String?
    let neighbourhood: String?
    let quarter: String?
    let hamlet: String?

    enum CodingKeys: String, CodingKey {
        case countryCode = "country_code"
        case state, city, county, municipality, region
        case cityDistrict = "city_district"
        case suburb, district, town, village, neighbourhood, quarter, hamlet
    }
}

private struct WilayahResponse: Decodable {
    let data: [WilayahItem]
}

private struct WilayahItem: Decodable {
    let code: String
    let name: String
}

private struct BMKGResponse: Decodable {
    let data: [BMKGDataContainer]
}

private struct BMKGDataContainer: Decodable {
    let cuaca: [[BMKGRawSlot]]
}

private struct BMKGRawSlot: Decodable {
    let datetime: String?
    let localDatetime: String?
    let tp: Double?
    let weather: Int?
    let weatherDescEn: String?

    enum CodingKeys: String, CodingKey {
        case datetime
        case localDatetime = "local_datetime"
        case tp
        case weather
        case weatherDescEn = "weather_desc_en"
    }
}
