import ActivityKit
import Foundation

/// ロック画面・ダイナミックアイランドに出す「乗車中」の情報。
/// アプリ本体とウィジェット(ライブアクティビティ)の両方で使う。
struct TripAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case riding      // 走行中
        case approaching // 次で降りる
        case arrived     // 到着
    }

    struct ContentState: Codable, Hashable {
        var nextStation: String
        var stationsLeft: Int
        var minutesLeft: Int
        /// 乗り始めから降りる駅までの進み具合 (0...1)
        var progress: Double
        var phase: Phase
        /// 最後に位置を受け取った時刻 (「何秒前の位置か」を出すため)
        var updatedAt: Date
    }

    var lineName: String
    var lineColorHex: String
    var destination: String
}
