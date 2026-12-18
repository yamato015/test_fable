import CoreLocation
import Foundation
import MapKit

/// 「都道府県 → エリア (市区町村) → 駅」で降りる駅を選ぶためのデータ。
/// Resources/areas.json は tools/build_ios_areas.py で駅の住所から作る
enum AreaStore {
    struct Prefecture: Identifiable, Hashable {
        let name: String
        let groups: [Group]
        var id: String { name }
        var allStations: [LineStore.StationHit] { groups.flatMap { $0.areas.flatMap(\.stations) } }
    }

    struct Group: Identifiable, Hashable {
        /// 「23区」「横浜市」「そのほかの市町村」など
        let name: String
        let areas: [Area]
        var id: String { name }
    }

    struct Area: Identifiable, Hashable {
        let prefecture: String
        let name: String
        let stations: [LineStore.StationHit]
        var id: String { "\(prefecture)-\(name)" }

        static func == (a: Area, b: Area) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    private struct FilePrefecture: Decodable {
        let pref: String
        let groups: [FileGroup]
    }

    private struct FileGroup: Decodable {
        let name: String
        let areas: [FileArea]
    }

    private struct FileArea: Decodable {
        let name: String
        let stations: [FileStation]
    }

    /// ["駅名", 緯度, 経度]
    private struct FileStation: Decodable {
        let name: String
        let lat: Double
        let lng: Double

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            name = try container.decode(String.self)
            lat = try container.decode(Double.self)
            lng = try container.decode(Double.self)
        }
    }

    static let prefectures: [Prefecture] = {
        guard let url = Bundle.main.url(forResource: "areas", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode([FilePrefecture].self, from: data) else { return [] }

        // 駅名から、アプリの駅 (同じ場所の駅をまとめたもの) を引けるようにする
        var byName: [String: [LineStore.StationHit]] = [:]
        for hit in LineStore.stationIndex {
            byName[hit.name, default: []].append(hit)
        }

        func resolve(_ station: FileStation) -> LineStore.StationHit? {
            let location = CLLocation(latitude: station.lat, longitude: station.lng)
            if let same = byName[station.name]?.first(where: { $0.location.distance(from: location) < 600 }) {
                return same
            }
            // 名前が少し違う駅 (例: 押上 と 押上（スカイツリー前）) は、ほぼ同じ場所の駅を使う
            var best: LineStore.StationHit? = nil
            var bestMeters: Double = 150
            for hit in LineStore.stationIndex {
                let meters: Double = hit.location.distance(from: location)
                if meters < bestMeters {
                    bestMeters = meters
                    best = hit
                }
            }
            return best
        }

        var result: [Prefecture] = []
        for pref in file {
            var groups: [Group] = []
            for group in pref.groups {
                var areas: [Area] = []
                for area in group.areas {
                    var seen = Set<String>()
                    var stations: [LineStore.StationHit] = []
                    for station in area.stations {
                        guard let hit = resolve(station), !seen.contains(hit.id) else { continue }
                        seen.insert(hit.id)
                        stations.append(hit)
                    }
                    if !stations.isEmpty {
                        areas.append(Area(prefecture: pref.pref, name: area.name, stations: stations))
                    }
                }
                if !areas.isEmpty {
                    groups.append(Group(name: group.name, areas: areas))
                }
            }
            if !groups.isEmpty {
                result.append(Prefecture(name: pref.pref, groups: groups))
            }
        }
        return result
    }()

    /// 駅がすべて入る地図の範囲
    static func region(for stations: [LineStore.StationHit]) -> MKCoordinateRegion? {
        guard let first = stations.first else { return nil }
        var minLat = first.location.coordinate.latitude
        var maxLat = minLat
        var minLon = first.location.coordinate.longitude
        var maxLon = minLon
        for hit in stations {
            let c = hit.location.coordinate
            minLat = min(minLat, c.latitude)
            maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude)
            maxLon = max(maxLon, c.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.4, 0.015),
                                    longitudeDelta: max((maxLon - minLon) * 1.4, 0.015))
        return MKCoordinateRegion(center: center, span: span)
    }
}

extension LineStore.StationHit: Hashable {
    static func == (a: LineStore.StationHit, b: LineStore.StationHit) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
