import ActivityKit
import CoreLocation
import Foundation
import SwiftData
import UserNotifications

/// 乗車中の状態。位置の受け取り、ロック画面(ライブアクティビティ)の更新、通知を担当する。
/// 位置情報は端末の中だけで使い、どこにも送らない。
final class TripManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// アプリ本体とショートカット(Suicaのタッチなど)から同じものを使う
    static let shared = TripManager()

    struct Trip {
        let line: RailLine
        let destination: Int
        var snapshot: TripEngine.Snapshot?
    }

    @Published private(set) var trip: Trip?
    @Published private(set) var lastFix: Date?
    @Published private(set) var authorization: CLAuthorizationStatus
    @Published var message: String?

    private let manager = CLLocationManager()
    private var engine: TripEngine?
    private var activity: Activity<TripAttributes>?
    private var lastActivityState: TripAttributes.ContentState?
    private var lastActivityUpdate = Date.distantPast
    private var notifiedApproach = false
    private var arrivedAt: Date?
    private var lastAnnouncedNext: Int?
    /// 乗り換えの案内をした駅 (同じ駅で何度も知らせない)
    private var notifiedTransfers: Set<Int> = []
    private let announcer = Announcer()
    /// 位置が途切れても「次で降ります」を出すための見張り (乗車中だけ動く)
    private var approachWatch: Timer?

    /// SwiftData の保存先 (EkiKokoApp で設定する)
    var context: ModelContext?
    private var record: TripRecord?
    // MARK: 報告用の乗車の記録 (端末内だけに残し、本人が「送る」を押したときだけメールに入る)
    @Published private(set) var lastTripLog: String = UserDefaults.standard.string(forKey: "lastTripLog") ?? ""
    /// 到着後に「お知らせはちょうど良かった？」と聞く
    @Published var askArrivalFeedback = false
    private var logLines: [String] = []
    private var lastLoggedKey = ""
    private var loggedOffRoute = false

    /// 報告に入れる記録: 乗車中ならその乗車の記録、そうでなければ直前の乗車の記録
    var reportLog: String { logLines.isEmpty ? lastTripLog : logLines.joined(separator: "\n") }

    private func log(_ text: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        logLines.append("\(time) \(text)")
    }

    /// この区間の前回の所要時間 (記録があれば)
    @Published private(set) var previousMinutes: Int?

    /// 乗る前: 今いる駅と、その駅を通る路線 (ホーム画面の「今いる駅から選ぶ」)
    @Published private(set) var nearbyStation: String?
    /// 今いる駅までの距離 (駅の中・ホームにいるかの判断に使う)
    @Published private(set) var nearbyMeters: Double?
    /// 推測した「いつもの降りる駅」(ホーム画面の候補)
    @Published private(set) var suggestion: Prediction?
    /// 自動で出発したときの説明 (乗車中の画面に「変える」と一緒に出す)
    @Published var autoStartNote: String?
    /// 自動で出発するのは、アプリを開いてから1回だけ (止めたあとに勝手に始め直さない)
    private var autoStartUsed = false
    /// ショートカット・Suicaから起動したときは、今いる駅が分かり次第、推測で出発する
    private var startWhenLocated = false
    @Published private(set) var nearbyLines: [RailLine] = []
    @Published private(set) var locating = false
    private var pendingLocate = false

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 25
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    // MARK: 開始・終了

    func start(line: RailLine, destination: Int) {
        stop()
        engine = TripEngine(line: line, destination: destination)
        trip = Trip(line: line, destination: destination, snapshot: nil)
        notifiedApproach = false
        arrivedAt = nil
        lastAnnouncedNext = nil
        notifiedTransfers = []
        logLines = []
        lastLoggedKey = ""
        loggedOffRoute = false
        startApproachWatch()
        log("開始: \(line.displayName) / 降りる駅 \(line.stations[destination].name) / 今いる駅 \(nearbyStation ?? "不明")")
        saveRoute(line: line, destination: destination)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        beginLocationUpdates()
        startActivity(line: line, destination: destination)
    }

    /// keepOnLockScreen: 到着時は「到着」の表示をしばらくロック画面に残す
    func stop(keepOnLockScreen: Bool = false) {
        autoStartNote = nil
        approachWatch?.invalidate()
        approachWatch = nil
        if !logLines.isEmpty {
            log(keepOnLockScreen ? "終了（到着）" : "終了")
            lastTripLog = logLines.joined(separator: "\n")
            UserDefaults.standard.set(lastTripLog, forKey: "lastTripLog")
            logLines = []
        }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        if let activity, let state = lastActivityState {
            let policy: ActivityUIDismissalPolicy = keepOnLockScreen
                ? .after(Date().addingTimeInterval(5 * 60)) : .immediate
            Task { await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: policy) }
        }
        activity = nil
        lastActivityState = nil
        engine = nil
        trip = nil
        record = nil
        previousMinutes = nil
    }

    /// いちばん最近使った区間で始める (ショートカット・Siri・Suicaのタッチから)
    func startMostRecentRoute() {
        startWhenLocated = false
        var descriptor = FetchDescriptor<SavedRoute>(sortBy: [SortDescriptor(\.lastUsed, order: .reverse)])
        descriptor.fetchLimit = 1
        guard
            let route = try? context?.fetch(descriptor).first,
            let line = LineStore.line(named: route.lineName),
            line.stations.indices.contains(route.destinationIndex)
        else {
            message = "まだ乗った区間がありません。一度アプリで路線と降りる駅を選んでください。"
            return
        }
        start(line: line, destination: route.destinationIndex)
    }

    // MARK: 保存 (SwiftData)

    private func saveRoute(line: RailLine, destination: Int) {
        guard let context else { return }
        let name = line.routeKey ?? line.name
        let index = destination
        let destinationName = line.stations[destination].name
        let descriptor = FetchDescriptor<SavedRoute>(
            predicate: #Predicate { $0.lineName == name && $0.destinationIndex == index }
        )
        let route = (try? context.fetch(descriptor).first) ?? {
            let created = SavedRoute(lineName: name, destinationIndex: index, destinationName: destinationName)
            context.insert(created)
            return created
        }()
        route.lastUsed = .now
        route.useCount += 1

        let history = FetchDescriptor<TripRecord>(
            predicate: #Predicate { $0.lineName == name && $0.destinationName == destinationName },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        previousMinutes = (try? context.fetch(history))?.compactMap(\.minutes).first
        // 前回の所要時間を、最初の「あと何分」の目安にする (急行などで各停の計算とずれるため)
        if let previousRecord = (try? context.fetch(history))?.first(where: { $0.arrivedAt != nil }),
           let arrived = previousRecord.arrivedAt {
            engine?.previousSeconds = arrived.timeIntervalSince(previousRecord.startedAt)
        }

        let newRecord = TripRecord(lineName: name, destinationName: destinationName, originName: nearbyStation)
        context.insert(newRecord)
        record = newRecord
        try? context.save()
    }

    private func beginLocationUpdates() {
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return }
        // 画面を消してもポケットに入れても位置を受け取り続ける (乗車中だけ)
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    // MARK: CLLocationManagerDelegate

    // MARK: 乗る前に今いる駅を探す

    func locateNearbyStation() {
        guard trip == nil, !locating else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            pendingLocate = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locating = true
            manager.requestLocation()
        default:
            break
        }
    }

    private func updateNearby(with location: CLLocation) {
        locating = false
        guard let found = LineStore.nearby(location) else {
            nearbyStation = nil
            nearbyLines = []
            suggestion = nil
            if startWhenLocated {
                startWhenLocated = false
                startMostRecentRoute()
            }
            return
        }
        nearbyStation = found.station
        nearbyLines = found.lines
        nearbyMeters = LineStore.stationIndex.first { $0.name == found.station }
            .map { $0.location.distance(from: location) }
        updateSuggestion()
    }

    // MARK: 降りる駅の推測

    private func allRecords() -> [TripRecord] {
        let descriptor = FetchDescriptor<TripRecord>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        return (try? context?.fetch(descriptor)) ?? []
    }

    private func updateSuggestion() {
        guard trip == nil else { return }
        suggestion = Predictor.predict(records: allRecords(), origin: nearbyStation)
        guard let suggestion else {
            if startWhenLocated {
                startWhenLocated = false
                startMostRecentRoute()
            }
            return
        }
        let atStation = (nearbyMeters ?? .infinity) < 300
        if startWhenLocated || (suggestion.confident && atStation && !autoStartUsed) {
            startWhenLocated = false
            autoStartUsed = true
            autoStartNote = "いつもの「\(suggestion.destinationName)」で始めました（\(suggestion.reason)）"
            start(line: suggestion.line, destination: suggestion.destination)
        }
    }

    /// ショートカット・Siri・Suicaのタッチから: 推測で出発する (推測できなければ最後の区間)
    func startPredictedRoute() {
        guard trip == nil else { return }
        let status = manager.authorizationStatus
        guard status == .notDetermined || status == .authorizedWhenInUse || status == .authorizedAlways else {
            startMostRecentRoute()
            return
        }
        startWhenLocated = true
        locateNearbyStation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if trip != nil { beginLocationUpdates() }
        if pendingLocate, authorization == .authorizedWhenInUse || authorization == .authorizedAlways {
            pendingLocate = false
            locateNearbyStation()
        }
        if authorization == .denied || authorization == .restricted {
            message = "位置情報が許可されていません。設定アプリ →「エキココ」→「位置情報」で「使用中のみ」を選んでください。"
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard var engine, var trip else {
            // 乗っていないとき: ホーム画面用に今いる駅を探しただけ
            if let location = locations.last { updateNearby(with: location) }
            return
        }
        for location in locations {
            // 誤差が大きすぎる位置は使わない (駅を取り違えるため)
            guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 300 else { continue }
            let snapshot = engine.update(with: location, at: location.timestamp)
            trip.snapshot = snapshot
            lastFix = location.timestamp
        }
        self.engine = engine
        self.trip = trip
        guard let snapshot = trip.snapshot else { return }
        handle(snapshot, trip: trip)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 地下などで一時的に取れないことはある。乗車中は止めずに待つ
        locating = false
        if startWhenLocated {
            startWhenLocated = false
            startMostRecentRoute()
        }
    }

    // MARK: 状態に応じた処理

    /// 地下・トンネルで位置が届かないまま「1つ手前の駅を出たはず」の時刻を過ぎたら、
    /// 推定で「次で降ります」を出す。位置が戻れば通常の判定に戻る
    private func startApproachWatch() {
        approachWatch?.invalidate()
        approachWatch = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, let trip = self.trip, let snapshot = trip.snapshot,
                  !self.notifiedApproach, let seconds = snapshot.secondsToApproach,
                  let lastFix = self.lastFix else { return }
            let silent = Date().timeIntervalSince(lastFix)
            guard silent > 20, silent > seconds + 10 else { return }
            self.notifiedApproach = true
            let destinationName = trip.line.stations[trip.destination].name
            self.notify(title: "まもなく \(destinationName)", body: "次で降ります（電波が届かないため、時間から推定しています）")
            self.announcer.vibrateForApproach()
            self.announcer.speak("まもなく、\(destinationName)です。降りる準備をしてください。")
            self.log("お知らせ1: 次で降ります（位置が\(Int(silent))秒途切れたため推定）")
        }
    }

    private func handle(_ snapshot: TripEngine.Snapshot, trip: Trip) {
        let destinationName = trip.line.stations[trip.destination].name
        let stations = trip.line.stations
        let key = "\(snapshot.atStation ?? -1)-\(snapshot.nextStation)-\(snapshot.phase.rawValue)"
        if key != lastLoggedKey {
            lastLoggedKey = key
            let at = snapshot.atStation.map { stations[$0].name } ?? "駅の間"
            log("\(at) / 次 \(stations[snapshot.nextStation].name) / あと\(snapshot.stationsLeft)駅 約\(snapshot.minutesLeft)分 / \(snapshot.phase.rawValue)")
        }
        if snapshot.offRoute && !loggedOffRoute {
            loggedOffRoute = true
            log("路線から1.5km以上離れた")
        }
        if snapshot.phase == .approaching && !notifiedApproach {
            notifiedApproach = true
            notify(title: "次は \(destinationName)", body: "降りる準備をしてください（\(TripText.minutes(snapshot.minutesLeft))）")
            log("お知らせ1: 次で降ります")
            announcer.vibrateForApproach()
            announcer.speak("次は、\(destinationName)です。降りる準備をしてください。")
        } else if snapshot.phase == .riding, announcer.everyStation,
                  snapshot.atStation == nil, lastAnnouncedNext != snapshot.nextStation {
            // 駅を出るたびに「次は◯◯」 (設定でオンにしたときだけ)
            if lastAnnouncedNext != nil {
                announcer.speak("次は、\(trip.line.stations[snapshot.nextStation].name)。")
            }
        }
        if snapshot.atStation == nil { lastAnnouncedNext = snapshot.nextStation }

        // 乗り換えの駅の1つ手前を出たら知らせる (直通の電車ならそのまま乗っていてよい)
        if let legs = trip.line.legs, snapshot.atStation == nil, snapshot.phase == .riding {
            // 直通運転の駅 (例: 京急→浅草線の泉岳寺) は乗り換えではないので、何も知らせない
            for leg in legs.dropFirst() where !leg.throughService && leg.from == snapshot.nextStation && !notifiedTransfers.contains(leg.from) {
                notifiedTransfers.insert(leg.from)
                let station = trip.line.stations[leg.from].name
                let next = TripText.lineName(leg.line)
                let body = "\(next)に乗り換えます。"
                notify(title: "次は \(station)", body: body)
                announcer.vibrateForApproach()
                announcer.speak("次は、\(station)です。\(body)")
            }
        }
        let newPhase = snapshot.phase != lastActivityState?.phase
        updateActivity(snapshot, trip: trip, alert: newPhase && (snapshot.phase == .approaching || snapshot.phase == .arrived))

        if snapshot.phase == .arrived {
            if arrivedAt == nil {
                arrivedAt = Date()
                // 2段目のお知らせ: 降りる駅に着いた
                notify(title: "\(destinationName)に着きました", body: "降りる駅です。お忘れ物のないように。", id: "ekikoko.arrival")
                log("お知らせ2: 着きました")
                askArrivalFeedback = true
                announcer.vibrateForApproach()
                announcer.speak("\(destinationName)に着きました。")
                // 実際に乗って移動したときだけ所要時間として残す (乗車開始が駅の近くでなかった等を除く)
                if let record, Date().timeIntervalSince(record.startedAt) >= 120 {
                    record.arrivedAt = Date()
                    try? context?.save()
                }
            }
            // 到着してしばらくしたら終える (電池を使い続けないように)
            if let arrivedAt, Date().timeIntervalSince(arrivedAt) > 60 { stop(keepOnLockScreen: true) }
        }
    }

    private func notify(title: String, body: String, id: String = "ekikoko.approach") {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: ライブアクティビティ (ロック画面・ダイナミックアイランド)

    private func startActivity(line: RailLine, destination: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            message = "ロック画面への表示がオフです。設定アプリ →「エキココ」→「ライブアクティビティ」をオンにしてください。"
            return
        }
        let attributes = TripAttributes(
            lineName: line.displayName,
            lineColorHex: line.color,
            destination: line.stations[destination].name
        )
        let state = TripAttributes.ContentState(
            nextStation: "位置を確認中",
            stationsLeft: 0,
            minutesLeft: 0,
            progress: 0,
            phase: .riding,
            updatedAt: Date()
        )
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(90)),
                pushType: nil
            )
            lastActivityState = state
        } catch {
            message = "ロック画面に表示できませんでした: \(error.localizedDescription)"
        }
    }

    private func updateActivity(_ snapshot: TripEngine.Snapshot, trip: Trip, alert: Bool) {
        guard let activity else { return }
        let state = TripAttributes.ContentState(
            nextStation: trip.line.stations[snapshot.nextStation].name,
            stationsLeft: snapshot.stationsLeft,
            minutesLeft: snapshot.minutesLeft,
            progress: snapshot.progress,
            phase: snapshot.phase,
            updatedAt: lastFix ?? Date()
        )
        // 変化が小さいときは更新回数を抑える (電池とOSの更新制限のため)
        let changed = lastActivityState.map {
            $0.nextStation != state.nextStation || $0.stationsLeft != state.stationsLeft ||
                $0.minutesLeft != state.minutesLeft || $0.phase != state.phase ||
                abs($0.progress - state.progress) > 0.03
        } ?? true
        guard changed || alert || Date().timeIntervalSince(lastActivityUpdate) > 20 else { return }
        lastActivityState = state
        lastActivityUpdate = Date()
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(90))
        let destination = trip.line.stations[trip.destination].name
        Task {
            if alert {
                await activity.update(content, alertConfiguration: AlertConfiguration(
                    title: state.phase == .arrived ? "着きました" : "次で降ります",
                    body: LocalizedStringResource(stringLiteral: destination),
                    sound: .default
                ))
            } else {
                await activity.update(content)
            }
        }
    }
}
