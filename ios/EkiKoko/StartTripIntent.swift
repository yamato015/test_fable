import AppIntents

/// 「いつもの区間で乗車を始める」。ショートカットアプリ・Siri・Suicaのタッチ(取引オートメーション)から呼べる
struct StartLastTripIntent: AppIntent {
    static var title: LocalizedStringResource = "いつもの区間で乗車を始める"
    static var description = IntentDescription("いちばん最近使った区間で、ロック画面への表示と、降りる駅の手前の通知を始めます。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        TripManager.shared.startMostRecentRoute()
        return .result()
    }
}

struct EkiKokoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartLastTripIntent(),
            phrases: [
                "\(.applicationName)でいつもの電車",
                "\(.applicationName)で乗車開始",
            ],
            shortTitle: "いつもの区間で乗る",
            systemImageName: "tram.fill"
        )
    }
}
