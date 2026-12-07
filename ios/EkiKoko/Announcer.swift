import AudioToolbox
import AVFoundation
import UIKit

/// iPhone自体の機能で知らせる: 振動と読み上げ。どちらも通信なしで動く
final class Announcer: NSObject, AVSpeechSynthesizerDelegate {
    enum SpeechMode: String, CaseIterable, Identifiable {
        case headphones // イヤホン接続時だけ (車内で周りに聞こえないように)
        case always
        case off
        var id: String { rawValue }
        var label: String {
            switch self {
            case .headphones: return "イヤホンのときだけ"
            case .always: return "いつも"
            case .off: return "読み上げない"
            }
        }
    }

    static let vibrateKey = "vibrate"
    static let speechKey = "speechMode"
    static let everyStationKey = "announceEveryStation"

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var vibrationEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.vibrateKey) as? Bool ?? true
    }

    var speechMode: SpeechMode {
        SpeechMode(rawValue: UserDefaults.standard.string(forKey: Self.speechKey) ?? "") ?? .headphones
    }

    var everyStation: Bool {
        UserDefaults.standard.bool(forKey: Self.everyStationKey)
    }

    /// 降りる直前の強い振動 (ポケットの中でも気づけるように3回)
    func vibrateForApproach() {
        guard vibrationEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.9) {
                AudioServicesPlayAlertSound(SystemSoundID(kSystemSoundID_Vibrate))
            }
        }
    }

    func speak(_ text: String) {
        let mode = speechMode
        guard mode != .off else { return }
        let session = AVAudioSession.sharedInstance()
        if mode == .headphones && !Self.headphonesConnected(session) { return }
        do {
            // 音楽を聴いていても、一瞬小さくして読み上げる
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
        } catch {
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        synthesizer.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func headphonesConnected(_ session: AVAudioSession = .sharedInstance()) -> Bool {
        let types: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .airPlay, .carAudio]
        return session.currentRoute.outputs.contains { types.contains($0.portType) }
    }
}
