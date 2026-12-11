import MessageUI
import SwiftUI
import UIKit

/// 問題の報告。サーバーは使わず、本人が内容を確認してメール(または共有)で送る
struct ReportView: View {
    enum Category: String, CaseIterable, Identifiable {
        case early = "お知らせが早すぎた"
        case late = "お知らせが遅すぎた・来なかった"
        case wrongStation = "駅や路線が違った"
        case time = "「あと何分」がずれていた"
        case other = "その他・要望"
        var id: String { rawValue }
    }

    @EnvironmentObject private var tripManager: TripManager
    @Environment(\.dismiss) private var dismiss
    @State private var category: Category
    @State private var detail = ""
    @State private var includeLog = true
    @State private var showMail = false

    static let address = "ekikoko.app@gmail.com"

    init(category: Category) {
        _category = State(initialValue: category)
    }

    private var hasLog: Bool { !tripManager.reportLog.isEmpty }

    private var bodyText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        var lines = [
            "【種類】\(category.rawValue)",
            "【内容】",
            detail.isEmpty ? "（なし）" : detail,
            "",
            "アプリ \(version) / iOS \(UIDevice.current.systemVersion)",
        ]
        if includeLog && hasLog {
            lines += ["", "【乗車の記録】", tripManager.reportLog]
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("どんなことがありましたか") {
                    Picker("種類", selection: $category) {
                        ForEach(Category.allCases) { Text($0.rawValue).tag($0) }
                    }
                    TextField("気づいたこと（例: 新川崎に着く前に通知が来た）", text: $detail, axis: .vertical)
                        .lineLimit(3...8)
                }
                if hasLog {
                    Section {
                        Toggle("乗車の記録を含める", isOn: $includeLog)
                        if includeLog {
                            Text(tripManager.reportLog)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(12)
                        }
                    } footer: {
                        Text("路線・駅名・お知らせを出した時刻が入ります。原因を調べるのに役立ちます。位置の座標は入りません。")
                    }
                }
                Section {
                    if MFMailComposeViewController.canSendMail() {
                        Button("メールで送る") { showMail = true }
                    } else {
                        ShareLink(item: bodyText, subject: Text("エキココへの報告"), message: Text("\(Self.address) 宛てに送ってください")) {
                            Text("送る（メール・LINEなど）")
                        }
                    }
                } footer: {
                    Text("送信前に、内容をご自身で確認できます。勝手に送られることはありません。")
                }
            }
            .navigationTitle("問題を報告")
            .toolbar { Button("閉じる") { dismiss() } }
            .sheet(isPresented: $showMail) {
                MailView(recipient: Self.address, subject: "エキココへの報告: \(category.rawValue)", body: bodyText) {
                    showMail = false
                    dismiss()
                }
                .ignoresSafeArea()
            }
        }
    }
}

/// iPhoneのメールの作成画面
struct MailView: UIViewControllerRepresentable {
    let recipient: String
    let subject: String
    let body: String
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients([recipient])
        controller.setSubject(subject)
        controller.setMessageBody(body, isHTML: false)
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish()
        }
    }
}

/// 到着後の一言アンケート。「早すぎた・遅すぎた」なら報告の画面を開く
struct ArrivalFeedbackCard: View {
    @EnvironmentObject private var tripManager: TripManager
    let onReport: (ReportView.Category) -> Void

    init(onReport: @escaping (ReportView.Category) -> Void) {
        self.onReport = onReport
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("前回の降りる駅のお知らせは？")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Button {
                    tripManager.askArrivalFeedback = false
                } label: {
                    Image(systemName: "xmark").foregroundStyle(Theme.sub)
                }
                .accessibilityLabel("閉じる")
            }
            HStack(spacing: 8) {
                choice("ちょうど良い") {
                    let key = "feedbackGood"
                    UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
                    tripManager.askArrivalFeedback = false
                }
                choice("早すぎた") { onReport(.early) }
                choice("遅すぎた") { onReport(.late) }
            }
        }
        .padding(18)
        .raisedCard(radius: 20)
    }

    private func choice(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
    }
}
