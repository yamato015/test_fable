import CoreLocation
import Foundation

struct Station: Codable, Hashable, Identifiable {
    let n: String   // 駅名
    let k: String   // よみ
    let r: String   // ローマ字
    let la: Double
    let lo: Double

    var id: String { "\(n)-\(la)-\(lo)" }
    var name: String { n }
    var location: CLLocation { CLLocation(latitude: la, longitude: lo) }
}

/// 乗り換えを含む経路の1区間 (経路の駅の番号 from〜to を、この路線で行く)
struct RouteLeg: Codable, Hashable {
    let line: String
    let color: String
    let from: Int
    let to: Int
    /// 前の区間から直通運転でそのまま乗り入れる (乗り換え不要の電車がある)
    let throughService: Bool
}

struct RailLine: Codable, Hashable, Identifiable {
    let name: String
    let kana: String
    let color: String
    let loop: Bool
    let stations: [Station]
    /// 乗り換えを含む経路のときだけ入る (lines.json の路線は nil)
    var legs: [RouteLeg]? = nil
    /// 乗り換えを含む経路を、よく使う区間として保存するときの名前
    var routeKey: String? = nil

    var id: String { name }
    var displayName: String { TripText.lineName(name) }
}

/// 路線データ。tools/build_ios_data.mjs が stations.js から作る lines.json を読む
enum LineStore {
    static let all: [RailLine] = {
        guard
            let url = Bundle.main.url(forResource: "lines", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let lines = try? JSONDecoder().decode([RailLine].self, from: data)
        else { return [] }
        return lines
    }()

    static func line(named name: String) -> RailLine? {
        if name.hasPrefix(RouteGraph.savedPrefix) { return RouteGraph.route(savedName: name) }
        if name.hasPrefix(RouteGraph.throughPrefix) {
            return RouteGraph.throughLines.first { $0.routeKey == name }
        }
        return all.first { $0.name == name }
    }

    /// 現在地にいちばん近い駅と、その駅を通る路線 (3km以内に駅がなければ nil)
    static func nearby(_ location: CLLocation) -> (station: String, lines: [RailLine])? {
        var best: Station?
        var bestMeters = Double.greatestFiniteMagnitude
        for line in all {
            for station in line.stations {
                let d = location.distance(from: station.location)
                if d < bestMeters { best = station; bestMeters = d }
            }
        }
        guard let best, bestMeters < 3000 else { return nil }
        let lines = all.filter { line in
            line.stations.contains { $0.name == best.name && $0.location.distance(from: best.location) < 600 }
        }
        return (best.name, lines)
    }

    // MARK: 駅名で探す

    /// 同じ名前で近くにある駅をまとめた1件 (例: 新宿 = 中央線・山手線・小田急線…)
    struct StationHit: Identifiable {
        let name: String
        let kana: String
        let location: CLLocation
        /// この駅を通る路線と、その路線での駅の番号
        let stops: [(line: RailLine, index: Int)]
        var id: String { "\(name)-\(location.coordinate.latitude)" }
    }

    static let stationIndex: [StationHit] = {
        var hits: [StationHit] = []
        for line in all {
            for (index, station) in line.stations.enumerated() {
                let stop: (line: RailLine, index: Int) = (line: line, index: index)
                var found: Int? = nil
                for (i, hit) in hits.enumerated() {
                    let meters: Double = hit.location.distance(from: station.location)
                    // 同じ名前で近い駅、または名前が少し違ってもほぼ同じ場所の駅
                    // (例: 押上 と 押上（スカイツリー前）) を1つの駅として扱う
                    if (hit.name == station.name && meters < 600) || meters < 150 { found = i; break }
                }
                if let i = found {
                    let old: StationHit = hits[i]
                    var stops: [(line: RailLine, index: Int)] = old.stops
                    stops.append(stop)
                    hits[i] = StationHit(name: old.name, kana: old.kana, location: old.location, stops: stops)
                } else {
                    hits.append(StationHit(name: station.name, kana: station.k, location: station.location, stops: [stop]))
                }
            }
        }
        return hits
    }()

    /// 駅名・よみ(ひらがな/カタカナ)・ローマ字で探す。前方一致を先に並べる
    static func searchStations(_ query: String) -> [StationHit] {
        let q: String = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return [] }
        let hira: String = q.applyingTransform(.hiraganaToKatakana, reverse: true) ?? q
        let lower: String = q.lowercased()

        var prefixHits: [StationHit] = []
        var otherHits: [StationHit] = []
        for hit in stationIndex {
            if hit.name.hasPrefix(q) || hit.kana.hasPrefix(hira) {
                prefixHits.append(hit)
            } else if hit.name.contains(q) || hit.kana.contains(hira) || romajiMatches(hit, lower) {
                otherHits.append(hit)
            }
        }
        // 同じ優先度の中では、名前の短い(より一致している)駅を先に
        prefixHits.sort { (a: StationHit, b: StationHit) -> Bool in a.name.count < b.name.count }
        otherHits.sort { (a: StationHit, b: StationHit) -> Bool in a.name.count < b.name.count }
        return Array((prefixHits + otherHits).prefix(30))
    }

    private static func romajiMatches(_ hit: StationHit, _ lower: String) -> Bool {
        for stop in hit.stops {
            let romaji: String = stop.line.stations[stop.index].r.lowercased()
            if romaji.hasPrefix(lower) { return true }
        }
        return false
    }
}
