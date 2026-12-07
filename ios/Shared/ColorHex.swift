import SwiftUI

extension Color {
    /// "#F15A22" のような16進の色 (路線の公式カラー)
    init(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: text).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

enum TripText {
    static func minutes(_ value: Int) -> String {
        value <= 0 ? "まもなく" : "約\(value)分"
    }

    /// 「JR中央本線(東京～塩尻)」→「JR中央本線」
    static func lineName(_ name: String) -> String {
        name.replacingOccurrences(of: "\\([^()]*～[^()]*\\)", with: "", options: .regularExpression)
    }
}
