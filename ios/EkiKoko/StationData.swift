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
}
