import SwiftUI

/// アプリアイコン「到着の帯」と同じ配色: クリームの地・アイコンの青・ミント・濃紺の文字
enum Theme {
    static let background = Color(hex: "#FFF9EA")
    static let text = Color(hex: "#10264F")
    static let sub = Color(hex: "#5B6782")
    /// アイコンの青。「降りる駅」「次で降ります」など、知らせたいところだけに使う
    static let accent = Color(hex: "#174CB0")
    /// アイコンのミント。青の上に載せる文字と、折れた帯
    static let mint = Color(hex: "#75DECE")
    /// 罫線
    static let line = Color(hex: "#E6DFCC")
    /// 入力欄など、地より一段明るい面
    static let card = Color.white
    /// ロック画面の乗車中の地 (濃紺)
    static let panelBottom = Color(hex: "#10264F")
    static let panelSub = mint
}

/// 平らな面: 白地に細い罫線。影は付けない (大事なところは色の帯で示す)
struct RaisedCard: ViewModifier {
    var fill: AnyShapeStyle = AnyShapeStyle(Theme.card)
    var radius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: min(radius, 12), style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: min(radius, 12), style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 1)
            )
    }
}

extension View {
    func raisedCard(radius: CGFloat = 12) -> some View {
        modifier(RaisedCard(fill: AnyShapeStyle(Theme.card), radius: radius))
    }

    func raisedCard<S: ShapeStyle>(_ fill: S, radius: CGFloat = 12) -> some View {
        modifier(RaisedCard(fill: AnyShapeStyle(fill), radius: radius))
    }
}

/// アイコンの「折れた帯」。青い面の下端に付けて、降りる合図にする
struct ChevronBand: View {
    var height: CGFloat = 56

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            var blue = Path()
            blue.move(to: CGPoint(x: 0, y: 0))
            blue.addLine(to: CGPoint(x: w, y: 0))
            blue.addLine(to: CGPoint(x: w, y: h * 0.12))
            blue.addLine(to: CGPoint(x: w / 2, y: h))
            blue.addLine(to: CGPoint(x: 0, y: h * 0.12))
            blue.closeSubpath()
            context.fill(blue, with: .color(Theme.accent))

            var mint = Path()
            mint.move(to: CGPoint(x: 0, y: 0))
            mint.addLine(to: CGPoint(x: w / 2, y: h * 0.66))
            mint.addLine(to: CGPoint(x: w, y: 0))
            mint.addLine(to: CGPoint(x: w, y: h * 0.15))
            mint.addLine(to: CGPoint(x: w / 2, y: h * 0.86))
            mint.addLine(to: CGPoint(x: 0, y: h * 0.15))
            mint.closeSubpath()
            context.fill(mint, with: .color(Theme.mint))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
