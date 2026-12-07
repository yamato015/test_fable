import ActivityKit
import CoreLocation
import Foundation
import UserNotifications

/// 乗車中の状態。位置の受け取り、ロック画面(ライブアクティビティ)の更新、通知を担当する。
/// 位置情報は端末の中だけで使い、どこにも送らない。
final class TripManager: NSObject, ObservableObject, CLLocationManagerDelegate {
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

    /// 前回の乗車 (毎日の通勤で、ワンタップで始められるように)
    @Published private(set) var lastTrip: (line: String, destination: Int)?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 25
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        if let name = UserDefaults.standard.string(forKey: "lastLine") {
            lastTrip = (name, UserDefaults.standard.integer(forKey: "lastDestination"))
        }
    }

    // MARK: 開始・終了

    func start(line: RailLine, destination: Int) {
        stop()
        engine = TripEngine(line: line, destination: destination)
        trip = Trip(line: line, destination: destination, snapshot: nil)
        notifiedApproach = false
        arrivedAt = nil
        UserDefaults.standard.set(line.name, forKey: "lastLine")
        UserDefaults.standard.set(destination, forKey: "lastDestination")
        lastTrip = (line.name, destination)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        beginLocationUpdates()
        startActivity(line: line, destination: destination)
    }

    /// keepOnLockScreen: 到着時は「到着」の表示をしばらくロック画面に残す
    func stop(keepOnLockScreen: Bool = false) {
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

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if trip != nil { beginLocationUpdates() }
        if authorization == .denied || authorization == .restricted {
            message = "位置情報が許可されていません。設定アプリ →「エキココ」→「位置情報」で「使用中のみ」を選んでください。"
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard var engine, var trip else { return }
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
        // 地下などで一時的に取れないことはある。止めずに待つ
    }

    // MARK: 状態に応じた処理

    private func handle(_ snapshot: TripEngine.Snapshot, trip: Trip) {
        let destinationName = trip.line.stations[trip.destination].name
        if snapshot.phase == .approaching && !notifiedApproach {
            notifiedApproach = true
            notify(title: "次は \(destinationName)", body: "降りる準備をしてください（\(TripText.minutes(snapshot.minutesLeft))）")
        }
        updateActivity(snapshot, trip: trip, alert: snapshot.phase == .approaching && lastActivityState?.phase != .approaching)

        if snapshot.phase == .arrived {
            if arrivedAt == nil { arrivedAt = Date() }
            // 到着してしばらくしたら終える (電池を使い続けないように)
            if let arrivedAt, Date().timeIntervalSince(arrivedAt) > 60 { stop(keepOnLockScreen: true) }
        }
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "ekikoko.approach", content: content, trigger: nil)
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
                    title: "次で降ります",
                    body: LocalizedStringResource(stringLiteral: destination),
                    sound: .default
                ))
            } else {
                await activity.update(content)
            }
        }
    }
}
