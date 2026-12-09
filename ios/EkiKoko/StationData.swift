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

struct RailLine: Codable, Hashable, Identifiable {
    let name: String
    let kana: String
    let color: String
    let loop: Bool
    let stations: [Station]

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
        all.first { $0.name == name }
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
                if let i = hits.firstIndex(where: {
                    $0.name == station.name && $0.location.distance(from: station.location) < 600
                }) {
                    let old = hits[i]
                    hits[i] = StationHit(name: old.name, kana: old.kana, location: old.location,
                                         stops: old.stops + [(line, index)])
                } else {
                    hits.append(StationHit(name: station.name, kana: station.k,
                                           location: station.location, stops: [(line, index)]))
                }
            }
        }
        return hits
    }()

    /// 駅名・よみ(ひらがな/カタカナ)・ローマ字で探す。前方一致を先に並べる
    static func searchStations(_ query: String) -> [StationHit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let hira = q.applyingTransform(.hiraganaToKatakana, reverse: true) ?? q
        let lower = q.lowercased()
        func score(_ hit: StationHit) -> Int? {
            if hit.name.hasPrefix(q) || hit.kana.hasPrefix(hira) { return 0 }
            if hit.name.contains(q) || hit.kana.contains(hira) { return 1 }
            if hit.stops.contains(where: { $0.line.stations[$0.index].r.lowercased().hasPrefix(lower) }) { return 1 }
            return nil
        }
        return stationIndex
            .compactMap { hit in score(hit).map { (hit, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.name.count < $1.0.name.count }
            .prefix(30)
            .map(\.0)
    }
}
