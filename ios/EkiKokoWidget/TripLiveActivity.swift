import ActivityKit
import SwiftUI
import WidgetKit

/// ロック画面とダイナミックアイランドの表示
struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripAttributes.self) { context in
            LockScreenTripView(context: context)
                .activityBackgroundTint(context.state.phase == .riding ? Theme.panelBottom : Theme.accent)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let color = Color(hex: context.attributes.lineColorHex)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("次は").font(.caption2).foregroundStyle(.secondary)
                        Text(context.state.nextStation).font(.headline).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(context.attributes.destination)まで").font(.caption2).foregroundStyle(.secondary)
                        Text(headline(context.state)).font(.headline).foregroundStyle(color)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: context.state.progress).tint(color)
                }
            } compactLeading: {
                Circle().fill(color).frame(width: 10, height: 10)
            } compactTrailing: {
                Text(context.state.phase == .approaching ? "次" : compactTime(context.state))
                    .font(.caption.bold())
            } minimal: {
                Circle().fill(color).frame(width: 10, height: 10)
            }
        }
    }

    private func headline(_ state: TripAttributes.ContentState) -> String {
        switch state.phase {
        case .approaching: return "次で降ります"
        case .arrived: return "着きました"
        case .riding: return TripText.minutes(state.minutesLeft)
        }
    }

    private func compactTime(_ state: TripAttributes.ContentState) -> String {
        state.minutesLeft > 0 ? "\(state.minutesLeft)分" : "--"
    }
}

struct LockScreenTripView: View {
    let context: ActivityViewContext<TripAttributes>

    private var color: Color { Color(hex: context.attributes.lineColorHex) }

    var body: some View {
        let state = context.state
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(state.phase == .riding ? color : Theme.mint).frame(width: 6)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(context.attributes.lineName).font(.caption.bold())
                    Spacer()
                    if context.isStale {
                        Text("位置を確認中").font(.caption2).foregroundStyle(.white.opacity(0.7))
                    } else {
                        // 端末の言語が英語でも、表示はアプリに合わせて日本語にする
                        (Text(state.updatedAt, style: .relative) + Text("前の位置"))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                            .environment(\.locale, Locale(identifier: "ja_JP"))
                    }
                }
                switch state.phase {
                case .approaching:
                    Text("次で降ります").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.mint)
                    Text(context.attributes.destination).font(.system(size: 34, weight: .black))
                case .arrived:
                    Text("着きました").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.mint)
                    Text(context.attributes.destination).font(.system(size: 34, weight: .black))
                case .riding:
                    Text("\(context.attributes.destination)まで").font(.caption.bold()).foregroundStyle(Theme.panelSub)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(TripText.minutes(state.minutesLeft)).font(.system(size: 32, weight: .black))
                        if state.stationsLeft > 0 {
                            Text("あと\(state.stationsLeft)駅").font(.subheadline.bold())
                        }
                        Text("目安").font(.caption2).foregroundStyle(.white.opacity(0.6))
                    }
                    Text("次は \(state.nextStation)").font(.subheadline)
                }
                ProgressView(value: state.progress).tint(state.phase == .riding ? color : Theme.mint)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}
