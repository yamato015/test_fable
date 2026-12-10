import CoreLocation
import Foundation

/// 乗り換えを含む経路を探す。駅をつなぐ線路の網の上で、かかる時間が一番短い経路を選ぶ。
/// 時刻表は使わないので、時間はおおよその目安 (走行・停車・乗り換えの合計)。
enum RouteGraph {
    static let savedPrefix = "経路:"

    /// 直通運転している路線の組 (この駅では乗り換えなしで行ける電車がある)
    private static let throughPairs: [(String, String)] = [
        ("京急本線", "都営浅草線"),
        ("都営浅草線", "京成押上線"),
        ("東急東横線", "東京メトロ副都心線"),
        ("東急田園都市線", "東京メトロ半蔵門線"),
        ("小田急小田原線", "東京メトロ千代田線"),
    ]

    /// 直通運転する路線を1本につないだ「直通の路線」(例: 京急本線・都営浅草線)。
    /// 接続駅で、それぞれの路線の長い側どうしをつなぐ (京急は浦賀側、浅草線は押上側)
    static let throughLines: [RailLine] = {
        let all = LineStore.all
        var result: [RailLine] = []
        for (aName, bName) in throughPairs {
            guard let a = all.first(where: { $0.name == aName }),
                  let b = all.first(where: { $0.name == bName }) else { continue }
            // 接続駅 = 両方の路線にある駅のうち、ほぼ同じ場所にあるもの
            var junction: (Int, Int)? = nil
            for (i, sa) in a.stations.enumerated() {
                if let j = b.stations.firstIndex(where: { $0.location.distance(from: sa.location) < 300 }) {
                    junction = (i, j)
                    break
                }
            }
            guard let found = junction else { continue }
            let ia = found.0
            let ib = found.1
            // A: 接続駅で終わる長い側 / B: 接続駅から始まる長い側
            let aPart: [Station] = ia >= a.stations.count - 1 - ia
                ? Array(a.stations[0...ia])
                : Array(a.stations[ia...].reversed())
            let bPart: [Station] = b.stations.count - 1 - ib >= ib
                ? Array(b.stations[(ib + 1)...])
                : Array(b.stations[..<ib].reversed())
            guard !bPart.isEmpty else { continue }
            let stations = aPart + bPart
            let junctionIndex = aPart.count - 1
            let legs = [
                RouteLeg(line: a.name, color: a.color, from: 0, to: junctionIndex, throughService: false),
                RouteLeg(line: b.name, color: b.color, from: junctionIndex, to: stations.count - 1, throughService: true),
            ]
            let name = "\(TripText.lineName(a.name))・\(TripText.lineName(b.name))"
            result.append(RailLine(name: name, kana: a.kana + b.kana, color: a.color, loop: false,
                                   stations: stations, legs: legs, routeKey: "\(throughPrefix)\(a.name)+\(b.name)"))
        }
        return result
    }()

    static let throughPrefix = "直通:"

    private static let transferSeconds = 300.0
    private static let throughTransferSeconds = 30.0

    private struct Edge {
        let to: Int
        let line: Int
        let seconds: Double
    }

    /// 駅 (LineStore.stationIndex の番号) ごとの、隣の駅へのつながり
    private static let graph: (edges: [[Edge]], nodeOfStop: [String: Int]) = {
        let hits = LineStore.stationIndex
        var nodeOfStop: [String: Int] = [:]
        for (node, hit) in hits.enumerated() {
            for stop in hit.stops { nodeOfStop["\(stop.line.name)#\(stop.index)"] = node }
        }
        var edges: [[Edge]] = Array(repeating: [], count: hits.count)
        for (lineIndex, line) in LineStore.all.enumerated() {
            let count = line.stations.count
            let last = line.loop ? count : count - 1
            for i in 0..<last {
                let j = (i + 1) % count
                guard let a = nodeOfStop["\(line.name)#\(i)"], let b = nodeOfStop["\(line.name)#\(j)"] else { continue }
                let meters: Double = line.stations[i].location.distance(from: line.stations[j].location)
                let seconds: Double = meters / TripEngine.cruiseMetersPerSecond + TripEngine.dwellSeconds
                edges[a].append(Edge(to: b, line: lineIndex, seconds: seconds))
                edges[b].append(Edge(to: a, line: lineIndex, seconds: seconds))
            }
        }
        return (edges, nodeOfStop)
    }()

    private static func isThrough(_ a: String, _ b: String) -> Bool {
        throughPairs.contains { ($0.0 == a && $0.1 == b) || ($0.0 == b && $0.1 == a) }
    }

    static func node(named name: String, near location: CLLocation? = nil) -> Int? {
        let hits = LineStore.stationIndex
        var best: Int? = nil
        var bestMeters = Double.greatestFiniteMagnitude
        for (i, hit) in hits.enumerated() where hit.name == name {
            let meters: Double = location.map { hit.location.distance(from: $0) } ?? 0
            if meters < bestMeters { best = i; bestMeters = meters }
        }
        return best
    }

    /// 候補の経路: 「乗り換えが一番少ない経路」と「一番速い経路」、今いる駅を通る路線ごとの
    /// 乗り換えが少ない経路。時刻表なしでは急行などを考えられず速さの比較が不確かなので、
    /// 1つに決めず選んでもらう。乗り換えの少ない順に並べる
    static func candidates(from: Int, to: Int) -> [RailLine] {
        var results: [RailLine] = []
        var seen = Set<String>()
        func add(_ line: RailLine?) {
            guard let line, let legs = line.legs else { return }
            let key = legs.map(\.line).joined(separator: ">")
            if seen.insert(key).inserted { results.append(line) }
        }
        add(route(from: from, to: to, fewestTransfers: true))
        add(route(from: from, to: to, fewestTransfers: false))
        for stop in LineStore.stationIndex[from].stops {
            add(route(from: from, to: to, firstLine: stop.line.name, fewestTransfers: true))
        }
        return results.sorted { transfers($0) < transfers($1) }.prefix(4).map { $0 }
    }

    /// 実際に電車を乗り換える回数 (直通運転は数えない)
    static func transfers(_ line: RailLine) -> Int {
        guard let legs = line.legs else { return 0 }
        return legs.dropFirst().filter { !$0.throughService }.count
    }

    /// 経路の短い説明 (例: 京急本線 → 都営浅草線 ・ 乗り換えなし（直通）)
    static func summary(_ line: RailLine) -> String {
        let count = transfers(line)
        let hasThrough = line.legs?.contains(where: \.throughService) ?? false
        let note: String
        if count == 0 {
            note = hasThrough ? "乗り換えなし（直通）" : "乗り換えなし"
        } else {
            note = "乗り換え\(count)回"
        }
        return "\(line.displayName) ・ \(note)"
    }

    /// from駅からto駅への経路を、乗り換えを含む1本の「仮の路線」として返す
    /// fewestTransfers: 乗り換えを強く避ける / firstLine: 最初に乗る路線を固定する
    static func route(from: Int, to: Int, firstLine: String? = nil, fewestTransfers: Bool = false) -> RailLine? {
        guard from != to else { return nil }
        let lines = LineStore.all
        let (edges, _) = graph
        let transferCost = fewestTransfers ? 3600.0 : transferSeconds
        // 状態 = (駅, その駅に着いた路線)。乗り換えに時間がかかることを表すため路線も持つ
        struct State: Hashable { let node: Int; let line: Int }
        var best: [State: Double] = [:]
        var previous: [State: State] = [:]
        var queue = MinQueue()
        for edge in edges[from] {
            if let firstLine, lines[edge.line].name != firstLine { continue }
            let state = State(node: edge.to, line: edge.line)
            if edge.seconds < best[state, default: .infinity] {
                best[state] = edge.seconds
                previous[state] = State(node: from, line: edge.line)
                queue.push(state.node, state.line, edge.seconds)
            }
        }
        var goal: State? = nil
        while let item = queue.pop() {
            let (node, line, cost) = item
            let state = State(node: node, line: line)
            if cost > best[state, default: .infinity] { continue }
            if node == to { goal = state; break }
            for edge in edges[node] {
                var add = edge.seconds
                if edge.line != line {
                    add += isThrough(lines[line].name, lines[edge.line].name) ? throughTransferSeconds : transferCost
                }
                let next = State(node: edge.to, line: edge.line)
                let total = cost + add
                if total < best[next, default: .infinity] {
                    best[next] = total
                    previous[next] = state
                    queue.push(next.node, next.line, total)
                }
            }
        }
        guard let goal else { return nil }

        // 経路をたどり直して、駅の並びと区間 (路線ごと) を作る
        var path: [State] = []
        var cursor: State? = goal
        while let c = cursor {
            path.append(c)
            if c.node == from { break }
            cursor = previous[c]
        }
        path.reverse()

        let hits = LineStore.stationIndex
        var stations: [Station] = []
        var legs: [RouteLeg] = []
        for (i, state) in path.enumerated() {
            let line = lines[state.line]
            let stop = hits[state.node].stops.first { $0.line.name == line.name } ?? hits[state.node].stops[0]
            stations.append(stop.line.stations[stop.index])
            if i == 0 { continue }
            if let lastLeg = legs.last, lastLeg.line == line.name {
                legs[legs.count - 1] = RouteLeg(line: lastLeg.line, color: lastLeg.color, from: lastLeg.from,
                                                to: i, throughService: lastLeg.throughService)
            } else {
                let through = legs.last.map { isThrough($0.line, line.name) } ?? false
                legs.append(RouteLeg(line: line.name, color: line.color, from: i - 1, to: i, throughService: through))
            }
        }
        guard stations.count >= 2, let first = legs.first else { return nil }
        // 直通運転でつながる区間は「・」、乗り換えは「→」でつなぐ (例: 京急本線・都営浅草線)
        var name = ""
        for (i, leg) in legs.enumerated() {
            if i > 0 { name += leg.throughService ? "・" : " → " }
            name += TripText.lineName(leg.line)
        }
        // よく使う区間として保存するときの名前 (出発駅>到着駅>路線>路線…)
        let key = ([stations[0].name, stations[stations.count - 1].name] + legs.map(\.line)).joined(separator: ">")
        return RailLine(name: name, kana: "", color: first.color, loop: false, stations: stations,
                        legs: legs, routeKey: savedPrefix + key)
    }

    /// 保存した経路 (経路:上大岡>宝町>京急本線>都営浅草線) を作り直す。同じ路線の並びの候補を選ぶ
    static func route(savedName: String) -> RailLine? {
        let body = savedName.dropFirst(savedPrefix.count)
        let parts = body.split(separator: ">").map(String.init)
        guard parts.count >= 2, let a = node(named: parts[0]), let b = node(named: parts[1]) else { return nil }
        let wanted = Array(parts.dropFirst(2))
        let options = candidates(from: a, to: b)
        return options.first { ($0.legs ?? []).map(\.line) == wanted } ?? options.first
    }
}

/// 経路探索用の小さな優先度つきキュー (かかる時間の短い順に取り出す)
private struct MinQueue {
    private var items: [(node: Int, line: Int, cost: Double)] = []

    mutating func push(_ node: Int, _ line: Int, _ cost: Double) {
        items.append((node, line, cost))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            if items[parent].cost <= items[child].cost { break }
            items.swapAt(parent, child)
            child = parent
        }
    }

    mutating func pop() -> (Int, Int, Double)? {
        guard !items.isEmpty else { return nil }
        let top = items[0]
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let left = parent * 2 + 1, right = left + 1
                var smallest = parent
                if left < items.count, items[left].cost < items[smallest].cost { smallest = left }
                if right < items.count, items[right].cost < items[smallest].cost { smallest = right }
                if smallest == parent { break }
                items.swapAt(parent, smallest)
                parent = smallest
            }
        }
        return (top.node, top.line, top.cost)
    }
}
