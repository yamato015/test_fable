import Foundation

/// 降りる駅の推測。これまでの乗車の記録 (乗った駅・曜日・時間帯・降りた駅) から、
/// 今いる駅と今の時間に合う「いつもの降りる駅」を選ぶ。記録は端末の中だけにある
struct Prediction {
    let line: RailLine
    let destination: Int
    /// 推測の理由 (例: 平日の夜、都立大学から乗ったときのいつもの駅)
    let reason: String
    /// 自動で出発してよいほど確か (同じ駅・近い時間帯の記録が2回以上)
    let confident: Bool

    var destinationName: String { line.stations[destination].name }
}

enum Predictor {
    static func predict(records: [TripRecord], origin: String?, now: Date = .now) -> Prediction? {
        guard let origin else { return nil }
        let calendar = Calendar.current
        let nowWeekend = calendar.isDateInWeekend(now)
        let nowHour = Double(calendar.component(.hour, from: now)) + Double(calendar.component(.minute, from: now)) / 60

        struct Tally { var score = 0.0; var matches = 0; var lineName = ""; var destinationName = "" }
        var tallies: [String: Tally] = [:]
        for record in records.prefix(120) where record.originName == origin && record.destinationName != origin {
            let hour = Double(calendar.component(.hour, from: record.startedAt))
                + Double(calendar.component(.minute, from: record.startedAt)) / 60
            var gap = abs(hour - nowHour)
            gap = min(gap, 24 - gap)
            let sameDayType = calendar.isDateInWeekend(record.startedAt) == nowWeekend
            let days = now.timeIntervalSince(record.startedAt) / 86_400
            var score = 1.0
            if gap <= 2 { score += 2 } else if gap <= 4 { score += 1 }
            if sameDayType { score += 1 }
            score += max(0, 1 - days / 60)
            let key = "\(record.lineName)|\(record.destinationName)"
            var tally = tallies[key] ?? Tally(lineName: record.lineName, destinationName: record.destinationName)
            tally.score += score
            if gap <= 2 && sameDayType { tally.matches += 1 }
            tallies[key] = tally
        }
        if let best = tallies.values.max(by: { $0.score < $1.score }),
           let line = LineStore.line(named: best.lineName),
           let destination = line.stations.firstIndex(where: { $0.name == best.destinationName }),
           line.stations.contains(where: { $0.name == origin }) {
            let reason = "\(dayLabel(nowWeekend))の\(timeLabel(nowHour))、\(origin)から乗ったときのいつもの駅"
            return Prediction(line: line, destination: destination, reason: reason, confident: best.matches >= 2)
        }

        // 今いる駅からの記録がなければ、一番よく降りる駅 (たぶん家の最寄り駅) を候補にする
        var counts: [String: Int] = [:]
        for record in records where record.arrivedAt != nil { counts[record.destinationName, default: 0] += 1 }
        guard let home = counts.max(by: { $0.value < $1.value }), home.value >= 2, home.key != origin,
              let to = RouteGraph.node(named: home.key), let from = RouteGraph.node(named: origin) else { return nil }
        // 同じ路線で行ければその路線、だめなら乗り換えの一番少ない経路
        for stop in LineStore.stationIndex[to].stops where stop.line.stations.contains(where: { $0.name == origin }) {
            return Prediction(line: stop.line, destination: stop.index,
                              reason: "一番よく降りる駅（\(home.key)）", confident: false)
        }
        guard let route = RouteGraph.candidates(from: from, to: to).first else { return nil }
        return Prediction(line: route, destination: route.stations.count - 1,
                          reason: "一番よく降りる駅（\(home.key)）", confident: false)
    }

    private static func dayLabel(_ weekend: Bool) -> String { weekend ? "休日" : "平日" }

    private static func timeLabel(_ hour: Double) -> String {
        switch hour {
        case 4..<11: return "朝"
        case 11..<16: return "昼"
        case 16..<22: return "夜"
        default: return "深夜"
        }
    }
}
