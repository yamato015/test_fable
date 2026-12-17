import Foundation
import SwiftData

/// よく使う区間 (例: 帰りの「中央線快速 → 荻窪」)。乗るたびに自動で保存・更新する
@Model
final class SavedRoute {
    var lineName: String
    var destinationIndex: Int
    var destinationName: String
    var lastUsed: Date
    var useCount: Int

    init(lineName: String, destinationIndex: Int, destinationName: String) {
        self.lineName = lineName
        self.destinationIndex = destinationIndex
        self.destinationName = destinationName
        lastUsed = .now
        useCount = 0
    }
}

/// 乗車の記録。たまると「この区間は前回◯分」が分かる
@Model
final class TripRecord {
    var lineName: String
    var destinationName: String
    var startedAt: Date
    var arrivedAt: Date?
    /// 乗った駅 (降りる駅の推測に使う。以前の記録には無い)
    var originName: String?

    init(lineName: String, destinationName: String, originName: String? = nil, startedAt: Date = .now) {
        self.lineName = lineName
        self.destinationName = destinationName
        self.originName = originName
        self.startedAt = startedAt
    }

    var minutes: Int? {
        guard let arrivedAt else { return nil }
        return max(1, Int((arrivedAt.timeIntervalSince(startedAt) / 60).rounded()))
    }
}
