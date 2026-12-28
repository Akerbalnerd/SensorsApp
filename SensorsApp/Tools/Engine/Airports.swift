import Foundation

struct Airport: Sendable, Identifiable, Equatable {
    /// The three letters on a boarding pass.
    var code: String
    var city: String
    var name: String
    /// Two letters.
    var country: String
    var latitude: Double
    var longitude: Double
    var timeZone: String

    var id: String { code }
    var place: (latitude: Double, longitude: Double) { (latitude, longitude) }
    /// Some remote airfields have no city.
    var shortName: String { city.isEmpty ? name : city }
    var countryName: String { Locale.current.localizedString(forRegionCode: country) ?? country }
}

/// Airports that have an IATA code, stored in the app so that they work without a connection.
struct Airports: Sendable {
    let all: [Airport]

    /// Reads one airport per line, with tabs between the fields.
    init(_ text: String) {
        all = text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 7, let latitude = Double(fields[4]), let longitude = Double(fields[5]) else { return nil }
            return Airport(code: fields[0], city: fields[1], name: fields[2], country: fields[3],
                           latitude: latitude, longitude: longitude, timeZone: fields[6])
        }
    }

    static func load() async -> Airports? {
        await Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: "Airports", withExtension: "tsv"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return Airports(text)
        }.value
    }

    subscript(code: String) -> Airport? { all.first { $0.code == code } }

    func nearest(to place: (latitude: Double, longitude: Double)) -> (airport: Airport, distance: Double)? {
        all.lazy.map { ($0, Globe.distance(from: place, to: $0.place)) }.min { $0.1 < $1.1 }
            .map { (airport: $0.0, distance: $0.1) }
    }

    /// An exact code comes first, then cities and names that start with the text, then those that contain it.
    func matching(_ search: String, limit: Int = 50) -> [Airport] {
        let text = Self.plain(search.trimmingCharacters(in: .whitespaces))
        guard !text.isEmpty else { return [] }
        var ranked: [[Airport]] = [[], [], []]
        for airport in all {
            let (city, name) = (Self.plain(airport.city), Self.plain(airport.name))
            if airport.code.lowercased() == text {
                ranked[0].append(airport)
            } else if city.hasPrefix(text) || name.hasPrefix(text) {
                ranked[1].append(airport)
            } else if city.contains(text) || name.contains(text) {
                ranked[2].append(airport)
            }
        }
        return Array(ranked.joined().prefix(limit))
    }

    /// Without capitals and accents, so that "sao" finds "São Paulo".
    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US")).lowercased()
    }
}
