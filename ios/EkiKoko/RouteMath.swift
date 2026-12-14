import CoreLocation
import Foundation

/// 路線上のどこにいるか。index は駅の番号を連続値にしたもの
/// (例: 2.4 = 駅2と駅3の間を4割進んだところ)
struct RoutePosition {
    let index: Double
    let offRouteMeters: Double
    let nearestStation: Int
    let nearestStationMeters: Double
}

/// 路線を駅と駅を結んだ折れ線として扱い、現在地をその上に投影する
struct RouteGeometry {
    let line: RailLine
    /// 環状線は先頭の駅を末尾にもう一度足して一周を表す
    private let points: [Station]
    private let cumulative: [Double]

    var stationCount: Int { line.stations.count }
    /// 折れ線上の index の最大値 (環状線なら駅数、それ以外は駅数-1)
    var maxIndex: Double { Double(points.count - 1) }

    init(line: RailLine) {
        self.line = line
        var pts = line.stations
        if line.loop, let first = pts.first { pts.append(first) }
        points = pts
        var total = 0.0
        var cum = [0.0]
        for i in 1..<pts.count {
            total += pts[i - 1].location.distance(from: pts[i].location)
            cum.append(total)
        }
        cumulative = cum
    }

    /// index の位置までの、路線の起点からの距離(m)
    func distance(at index: Double) -> Double {
        let clamped = min(max(index, 0), maxIndex)
        let i = min(Int(clamped.rounded(.down)), points.count - 2)
        let t = clamped - Double(i)
        return cumulative[i] + t * (cumulative[i + 1] - cumulative[i])
    }

    var totalLength: Double { cumulative.last ?? 0 }

    func position(of location: CLLocation) -> RoutePosition {
        var best = (index: 0.0, meters: Double.greatestFiniteMagnitude)
        for i in 0..<(points.count - 1) {
            let (t, meters) = project(location, points[i], points[i + 1])
            if meters < best.meters { best = (Double(i) + t, meters) }
        }
        var nearest = 0
        var nearestMeters = Double.greatestFiniteMagnitude
        for (i, station) in line.stations.enumerated() {
            let d = location.distance(from: station.location)
            if d < nearestMeters { nearest = i; nearestMeters = d }
        }
        return RoutePosition(
            index: best.index,
            offRouteMeters: best.meters,
            nearestStation: nearest,
            nearestStationMeters: nearestMeters
        )
    }

    /// 線分 a-b への投影。戻り値は (a からの割合 0...1, 線分までの距離m)
    private func project(_ p: CLLocation, _ a: Station, _ b: Station) -> (Double, Double) {
        let lat0 = a.la * .pi / 180
        let mx = 111_320 * cos(lat0)
        let my = 110_540.0
        let bx = (b.lo - a.lo) * mx, by = (b.la - a.la) * my
        let px = (p.coordinate.longitude - a.lo) * mx
        let py = (p.coordinate.latitude - a.la) * my
        let len2 = bx * bx + by * by
        let t = len2 > 0 ? min(max((px * bx + py * by) / len2, 0), 1) : 0
        let dx = px - t * bx, dy = py - t * by
        return (t, (dx * dx + dy * dy).squareRoot())
    }
}

/// 1回の乗車の計算。位置を受け取るたびに更新する(画面やロック画面とは独立)
struct TripEngine {
    let geometry: RouteGeometry
    let destination: Int

    /// +1 = 駅番号が増える向き, -1 = 減る向き
    private(set) var direction: Int
    private var loopMovement = 0.0
    private var lastIndex: Double?
    private(set) var startRemaining: Double?

    // --- 乗っている電車から学ぶ (時刻表がないので、急行・快速などは動きから見分ける) ---
    /// 走っているときの速さの平均 (m/s)。快特なら速く、各停なら遅くなる
    private var cruiseEstimate: Double = TripEngine.cruiseMetersPerSecond
    /// 駅に止まった数・通過した数 (止まる割合を出す)
    private var stoppedCount = 0
    private var passedCount = 0
    /// 今いる (200m圏の) 駅と、その中での一番遅い速さ・入った時刻
    private var currentStation: Int?
    private var slowestInStation: Double = .infinity
    private var enteredStationAt: Date?
    /// 同じ区間の前回の所要時間 (秒)。最初の目安に使う
    var previousSeconds: Double?
    private var startedAt: Date?
    /// 乗り始めたときの計算上の所要時間。実際にかかった時間と比べて、計算のずれを直す
    private var startRawEta: Double?

    struct Snapshot {
        let nextStation: Int
        let stationsLeft: Int
        let remainingMeters: Double
        let minutesLeft: Int
        let progress: Double
        let phase: TripAttributes.Phase
        let atStation: Int?
        let offRoute: Bool
        /// +1 = 駅番号が増える向きに走っている, -1 = 減る向き
        let direction: Int
        /// この位置から「1つ手前の駅を出る」までのおよその秒数 (位置が途切れたときの予備)
        let secondsToApproach: Double?
    }

    /// 実際の時間と計算のずれの比 (1より大きい = 計算より遅い電車)
    private(set) var paceFactor = 1.0

    static let atStationMeters = 200.0
    /// 1つ手前の駅からこれだけ離れたら「出発した」とみなす
    static let departedMeters = 300.0
    /// 駅と駅の間を走る平均の速さ (約72km/h)
    static let cruiseMetersPerSecond = 20.0
    /// 途中の駅1つあたりの停車と加減速の時間
    static let dwellSeconds = 45.0
    static let offRouteMeters = 1500.0

    init(line: RailLine, destination: Int) {
        geometry = RouteGeometry(line: line)
        self.destination = destination
        direction = 1
    }

    private var n: Int { geometry.stationCount }

    private func wrap(_ i: Int) -> Int { ((i % n) + n) % n }

    /// 止まる駅の割合。2駅以上見るまでは「全部止まる」とみなす
    private var stopRatio: Double {
        let seen = stoppedCount + passedCount
        guard seen >= 2 else { return 1 }
        return Double(stoppedCount) / Double(seen)
    }

    private mutating func learn(from location: CLLocation, at time: Date, atStation: Int?) {
        let speed = location.speed  // 取れないときは負の値
        if speed > 8 {
            // 時速約30km以上で走っているときだけ、速さの平均に入れる
            cruiseEstimate = cruiseEstimate * 0.9 + min(speed, 40) * 0.1
        }
        if atStation != currentStation {
            // 駅の範囲を出た: 止まったか通過したかを記録する
            if currentStation != nil, let entered = enteredStationAt {
                let stayed = time.timeIntervalSince(entered)
                if slowestInStation < 2 || stayed > 25 { stoppedCount += 1 } else { passedCount += 1 }
            }
            currentStation = atStation
            slowestInStation = .infinity
            enteredStationAt = atStation == nil ? nil : time
        }
        if atStation != nil, speed >= 0 { slowestInStation = min(slowestInStation, speed) }
    }

    mutating func update(with location: CLLocation, at time: Date) -> Snapshot {
        if startedAt == nil { startedAt = time }
        let pos = geometry.position(of: location)
        var f = pos.index
        if geometry.line.loop, f >= Double(n) { f -= Double(n) }

        // 向きを決める: 環状線は実際の動きから、それ以外は降りる駅の方向
        if geometry.line.loop {
            if let last = lastIndex {
                var delta = f - last
                if delta > Double(n) / 2 { delta -= Double(n) }
                if delta < -Double(n) / 2 { delta += Double(n) }
                loopMovement += delta
            }
            if abs(loopMovement) >= 0.3 {
                direction = loopMovement > 0 ? 1 : -1
            } else {
                // 動きが分かるまでは、降りる駅まで近い向きを仮に使う
                let forward = Double(wrap(destination)) - f
                let fwd = forward >= 0 ? forward : forward + Double(n)
                direction = fwd <= Double(n) / 2 ? 1 : -1
            }
        } else if abs(Double(destination) - f) > 0.05 {
            direction = Double(destination) > f ? 1 : -1
        }
        lastIndex = f

        let atStation = pos.nearestStationMeters < Self.atStationMeters ? pos.nearestStation : nil
        let base: Int
        if let s = atStation {
            base = s
        } else {
            base = direction > 0 ? Int(f.rounded(.down)) : Int(f.rounded(.up))
        }
        var stationsLeft = (destination - base) * direction
        if geometry.line.loop { stationsLeft = wrap(stationsLeft) }
        stationsLeft = max(stationsLeft, 0)
        let next = geometry.line.loop ? wrap(base + direction) : min(max(base + direction, 0), n - 1)

        let remaining = remainingMeters(from: f)
        if startRemaining == nil { startRemaining = remaining }

        // 到着までの目安: 走る時間 (平均時速72km) + 途中の駅に止まる時間 (1駅45秒)。
        // 以前は実測の速さが取れるまで時速35kmで計算しており、湘南新宿ラインの
        // 新宿→横浜(約30km)が約52分と出ていた (実際は約30分)。この式なら約30分になる
        learn(from: location, at: time, atStation: atStation)
        let stopsOnTheWay = max(stationsLeft - 1, 0)
        // 動きから学んだ速さと止まる割合で計算する
        let rawEta = remaining / cruiseEstimate + Double(stopsOnTheWay) * Self.dwellSeconds * stopRatio
        if startRawEta == nil { startRawEta = rawEta }
        // 実際にかかった時間と、計算上その間に進むはずだった時間の比で補正する。
        // 東横線の各停で「約22分」と出て実際は約38分だった (計算が速すぎた) ため
        var paceFactor = 1.0
        if let startRaw = startRawEta, let startedAt {
            let modelProgress = startRaw - rawEta
            if modelProgress > 180 {
                paceFactor = min(max(time.timeIntervalSince(startedAt) / modelProgress, 0.5), 2.5)
            }
        }
        self.paceFactor = paceFactor
        var etaSeconds = rawEta * paceFactor
        // 同じ区間に乗ったことがあり、まだ学びが足りないうちは、前回の所要時間を残りの距離で按分した値を使う
        if let previous = previousSeconds, let total = startRemaining, total > 0,
           paceFactor == 1.0 {
            etaSeconds = previous * (remaining / total)
        }

        // 路線から大きく離れているときは、線上に投影した位置が当てにならない
        // (遠くにいると路線の端=降りる駅に投影され、到着と誤判定するため)
        let offRoute = pos.offRouteMeters > Self.offRouteMeters
        // 到着は「降りる駅の近くにいる」ときだけ
        let arrived = !offRoute && atStation == destination
        // 「次で降ります」は、降りる駅の1つ手前の駅を「出てから」にする (車内の案内放送と同じ)。
        // 以前は1つ手前の駅の200m圏に入った時点で出しており、湘南新宿ラインで新川崎に
        // 着く前に「次は横浜」と通知していた
        let departedPrevious: Bool = {
            guard stationsLeft <= 1, atStation == nil else { return false }
            let previous = geometry.line.stations[geometry.line.loop ? wrap(base) : min(max(base, 0), n - 1)]
            return location.distance(from: previous.location) > Self.departedMeters
        }()
        let approaching = !offRoute && !arrived && departedPrevious
        let phase: TripAttributes.Phase = arrived ? .arrived : (approaching ? .approaching : .riding)
        let minutes = arrived ? 0 : max(1, Int((etaSeconds / 60).rounded(.up)))

        // 地下などで位置が届かなくなっても「次で降ります」を出せるよう、1つ手前の駅を
        // 出るまでのおよその秒数を出しておく (東横線の反町〜横浜は地下で、位置が途切れた)
        var secondsToApproach: Double? = nil
        if !arrived && !approaching && !offRoute && stationsLeft <= 2 && stationsLeft >= 1 {
            let previousIndex = geometry.line.loop ? wrap(destination - direction) : min(max(destination - direction, 0), n - 1)
            let previousToDestination = abs(geometry.distance(at: Double(destination)) - geometry.distance(at: Double(previousIndex)))
            let toPrevious = max(remaining - previousToDestination, 0)
            let stopAtPrevious = Self.dwellSeconds * stopRatio
            let seconds = (toPrevious + Self.departedMeters) / cruiseEstimate + stopAtPrevious
            secondsToApproach = seconds * paceFactor
        }
        let total = max(startRemaining ?? remaining, 1)

        return Snapshot(
            nextStation: arrived ? destination : next,
            stationsLeft: arrived ? 0 : max(stationsLeft, 1),
            remainingMeters: remaining,
            minutesLeft: minutes,
            progress: min(max(1 - remaining / total, 0), 1),
            phase: phase,
            atStation: atStation,
            offRoute: offRoute,
            direction: direction,
            secondsToApproach: secondsToApproach
        )
    }

    /// 現在の位置 f から降りる駅までの、進行方向に沿った距離(m)
    private func remainingMeters(from f: Double) -> Double {
        let dest = Double(destination)
        let here = geometry.distance(at: f)
        let there = geometry.distance(at: dest)
        if !geometry.line.loop { return abs(there - here) }
        let total = geometry.totalLength
        if direction > 0 {
            return there >= here ? there - here : total - here + there
        } else {
            return there <= here ? here - there : here + (total - there)
        }
    }
}
