import Foundation

/// 漂相信号分析：把漂尖纵坐标的时序数据转化为三种状态。
///
/// 坐标系说明：y 为屏幕归一化纵坐标，0 = 顶部，1 = 底部。
/// “下顿” = 漂尖短时间内持续向下（y 单向增大）；
/// “试探” = 漂尖周期性上下往复（正弦波动）。
final class BiteAnalyzer {

    enum BiteState: Equatable {
        case idle   // 稳定（仅环境水流扰动）
        case bob    // 反复上下（鱼口试探）→ 黄色提示
        case sink   // 下顿（正口）→ 红色警报，提竿
    }

    struct Sample {
        let t: TimeInterval
        let y: Double
    }

    private var samples: [Sample] = []
    private var lastSinkTrigger: TimeInterval = -10
    private var lastBobTrigger: TimeInterval = -10
    private let clock: () -> TimeInterval

    init(clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }) {
        self.clock = clock
    }

    /// 重新框选或状态切换后清空历史
    func reset() {
        samples.removeAll()
    }

    /// 推入一个新采样点，返回当前漂相状态
    /// - Parameters:
    ///   - y: 漂尖屏幕归一化纵坐标（0 = 顶部）
    ///   - sinkThreshold: 下顿触发阈值（2 秒内净位移，占屏高比例）
    ///   - bobThreshold: 试探触发幅度阈值（2.5 秒内波动幅度，占屏高比例）
    func push(y: Double, sinkThreshold: Double, bobThreshold: Double) -> BiteState {
        let now = clock()
        samples.append(Sample(t: now, y: y))
        samples.removeAll { now - $0.t > 3.0 }
        guard samples.count >= 8 else { return .idle }

        // ---- 下顿检测：2 秒窗口内持续单向向下 ----
        let recent = samples.filter { $0.t >= now - 2.0 }
        if let first = recent.first, let last = recent.last {
            let dy = last.y - first.y   // > 0 表示向下
            let deltas = zip(recent.dropFirst(), recent).map { $0.0.y - $0.1.y }
            let posFraction = deltas.isEmpty
                ? 0
                : Double(deltas.filter { $0 > 0 }.count) / Double(deltas.count)

            if now - lastSinkTrigger > 3.0, dy >= sinkThreshold, posFraction >= 0.72 {
                lastSinkTrigger = now
                lastBobTrigger = now
                samples.removeAll()
                return .sink
            }

            // ---- 试探检测：2.5 秒窗口内周期性上下波动 ----
            let bobWindow = samples.filter { now - $0.t <= 2.5 }
            if bobWindow.count >= 10, abs(dy) < sinkThreshold {
                let ys = bobWindow.map { $0.y }
                let amplitude = (ys.max() ?? 0) - (ys.min() ?? 0)
                let deltas2 = zip(bobWindow.dropFirst(), bobWindow).map { $0.0.y - $0.1.y }
                let deadband = bobThreshold * 0.15
                var signChanges = 0
                var prevSign = 0
                for d in deltas2 {
                    guard abs(d) > deadband else { continue }
                    let sign = d > 0 ? 1 : -1
                    if prevSign != 0, sign != prevSign { signChanges += 1 }
                    prevSign = sign
                }
                if now - lastBobTrigger > 4.0, signChanges >= 3, amplitude >= bobThreshold {
                    lastBobTrigger = now
                    return .bob
                }
            }
        }
        return .idle
    }
}
