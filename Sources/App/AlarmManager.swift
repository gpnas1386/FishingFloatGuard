import AVFoundation
import AudioToolbox
import UIKit

/// 报警管理：强提示音 + 重震动，循环提醒直到用户确认。
final class AlarmManager: ObservableObject {

    enum Kind: Equatable {
        case sink   // 下顿：红色强警报
        case bob    // 试探：黄色提示
    }

    @Published var active: Kind?

    private var player: AVAudioPlayer?
    private var repeatTimer: Timer?

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        if let url = Bundle.main.url(forResource: "beep", withExtension: "wav") {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
        }
    }

    /// 触发警报（同类型警报已激活时不重复触发）
    func trigger(_ kind: Kind) {
        guard active != kind else { return }
        stopAlarming()
        active = kind
        beep()
        vibrate()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: true) { [weak self] _ in
            self?.beep()
            self?.vibrate()
        }
    }

    /// 用户点击「知道了」后停止警报
    func acknowledge() {
        stopAlarming()
        active = nil
    }

    private func stopAlarming() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        player?.stop()
    }

    private func beep() {
        player?.currentTime = 0
        player?.play()
    }

    private func vibrate() {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.impactOccurred()
    }
}
