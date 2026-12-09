import SwiftUI

/// ウェブ版 (https://ekikoko.pages.dev/) と同じ配色: 青・白・濃紺
enum Theme {
    static let background = Color(hex: "#F1F6FF")
    static let text = Color(hex: "#182F3B")
    static let sub = Color(hex: "#5E727C")
    static let accent = Color(hex: "#145BE0")
    static let accentDeep = Color(hex: "#244DAB")
    static let line = Color(hex: "#DDE6E7")
    static let card = Color.white
    /// 濃紺の駅名パネル (上から下へ少し深くなる)
    static let panelTop = Color(hex: "#123866")
    static let panelBottom = Color(hex: "#0B1F3A")
    static let panelSub = Color(hex: "#9CC3FF")

    static var panelGradient: LinearGradient {
        LinearGradient(colors: [panelTop, panelBottom], startPoint: .top, endPoint: .bottom)
    }
}

/// 厚みのある面: 角丸・細い縁・下に落ちる影 (平面的にしない)
struct RaisedCard: ViewModifier {
    var fill: AnyShapeStyle = AnyShapeStyle(Theme.card)
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.6), lineWidth: 1)
                    .blendMode(.overlay)
            )
            .shadow(color: Color(hex: "#0B1F3A").opacity(0.14), radius: 14, x: 0, y: 8)
    }
}

extension View {
    func raisedCard(radius: CGFloat = 22) -> some View {
        modifier(RaisedCard(fill: AnyShapeStyle(Theme.card), radius: radius))
    }

    func raisedCard<S: ShapeStyle>(_ fill: S, radius: CGFloat = 22) -> some View {
        modifier(RaisedCard(fill: AnyShapeStyle(fill), radius: radius))
    }
}
