import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var camera = CameraService()
    @StateObject private var alarm = AlarmManager()

    @State private var selectionMode = false
    @State private var dragRect: CGRect?          // 正在拖动的框（屏幕像素坐标）
    @State private var selectionRect: CGRect?     // 已框选的漂尖区域
    @State private var trackedRect: CGRect?       // 跟踪框实时位置
    @State private var biteState: BiteAnalyzer.BiteState = .idle
    @State private var trackingLost = false
    @State private var sinkThreshold: Double = 0.012
    @State private var bobThreshold: Double = 0.007

    private let analyzer = BiteAnalyzer()

    private var screenSize: CGSize { UIScreen.main.bounds.size }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreviewView(session: camera.session)
                .ignoresSafeArea()

            trackedBoxOverlay
            selectionLayer
            mainOverlay
            alarmBanner

            if camera.permissionDenied {
                Text("需要相机权限：请在系统设置中允许后重启本应用")
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .background(Color.red.opacity(0.8))
                    .cornerRadius(12)
            }
        }
        .statusBarHidden()
        .onAppear(perform: start)
        .onDisappear(perform: stop)
    }

    // MARK: - 启停

    private func start() {
        UIApplication.shared.isIdleTimerDisabled = true   // 钓鱼过程防息屏

        camera.onTrackUpdate = { screenY, videoBox in
            trackingLost = false
            trackedRect = CameraService.videoToScreen(videoBox, screenSize: screenSize)
            let newState = analyzer.push(y: screenY,
                                         sinkThreshold: sinkThreshold,
                                         bobThreshold: bobThreshold)
            biteState = newState
            switch newState {
            case .sink: alarm.trigger(.sink)
            case .bob:  alarm.trigger(.bob)
            case .idle: break
            }
        }
        camera.onTrackingLost = {
            trackingLost = true
            trackedRect = nil
        }
        camera.requestAccessAndStart()
    }

    private func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        camera.stop()
        alarm.acknowledge()
    }

    // MARK: - 状态条与控制区

    private var statusColor: Color {
        switch biteState {
        case .idle: return .green
        case .bob:  return .yellow
        case .sink: return .red
        }
    }

    private var statusText: String {
        switch biteState {
        case .idle: return "监测中"
        case .bob:  return "有口！试探中"
        case .sink: return "下顿！正口"
        }
    }

    private var mainOverlay: some View {
        VStack(spacing: 0) {
            statusBar
            Spacer()
            if selectionRect == nil && !selectionMode {
                Text("点击右上角「框选漂尖」，在画面中框住漂尖")
                    .font(.footnote)
                    .foregroundColor(.white.opacity(0.9))
                    .padding(10)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(10)
                    .padding(.bottom, 20)
            }
            controlPanel
        }
        .allowsHitTesting(true)
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 14, height: 14)
            Text(statusText)
                .font(.headline)
                .foregroundColor(.white)
            if trackingLost {
                Text("跟踪丢失")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
            Spacer()
            Button {
                selectionMode.toggle()
            } label: {
                Text(selectionMode ? "取消框选" : "框选漂尖")
                    .font(.subheadline.bold())
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.55))
    }

    private var controlPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Text("下顿阈值")
                    .font(.caption)
                    .foregroundColor(.white)
                Slider(value: $sinkThreshold, in: 0.005...0.04)
                Text(String(format: "%.3f", sinkThreshold))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)
                    .frame(width: 44, alignment: .trailing)
            }
            HStack {
                Text("试探阈值")
                    .font(.caption)
                    .foregroundColor(.white)
                Slider(value: $bobThreshold, in: 0.004...0.03)
                Text(String(format: "%.3f", bobThreshold))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)
                    .frame(width: 44, alignment: .trailing)
            }
            Text("阈值越低越灵敏；误报多就调高，漏口多就调低")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.7))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.55))
    }

    // MARK: - 框选层

    @ViewBuilder
    private var selectionLayer: some View {
        if selectionMode {
            Rectangle()
                .fill(Color.white.opacity(0.01))
                .ignoresSafeArea()
                .gesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { value in
                            dragRect = rect(from: value.startLocation, to: value.location)
                        }
                        .onEnded { value in
                            let r = rect(from: value.startLocation, to: value.location)
                            guard r.width > 8, r.height > 8 else {
                                dragRect = nil
                                return
                            }
                            dragRect = nil
                            selectionRect = r
                            analyzer.reset()
                            trackingLost = false
                            camera.setTrackRect(screenRect: normalized(r, in: screenSize),
                                                screenSize: screenSize)
                            selectionMode = false
                        }
                )
            if let r = dragRect ?? selectionRect {
                Rectangle()
                    .stroke(Color.yellow, lineWidth: 2)
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
            }
            VStack {
                Spacer()
                Text("拖动框住漂尖，松手开始跟踪")
                    .font(.footnote)
                    .foregroundColor(.yellow)
                    .padding(8)
                    .background(Color.black.opacity(0.6))
                    .cornerRadius(10)
                    .padding(.bottom, 130)
            }
        }
    }

    // MARK: - 跟踪框

    @ViewBuilder
    private var trackedBoxOverlay: some View {
        if let box = trackedRect {
            Rectangle()
                .stroke(Color.cyan, lineWidth: 2)
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
        }
    }

    // MARK: - 警报横幅

    @ViewBuilder
    private var alarmBanner: some View {
        if let kind = alarm.active {
            VStack(spacing: 18) {
                Text(kind == .sink ? "快提竿！鱼下顿了！" : "有口！鱼在试探，稳住！")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(kind == .sink ? .white : .black)
                    .multilineTextAlignment(.center)
                Button("知道了") {
                    alarm.acknowledge()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(30)
            .background(kind == .sink ? Color.red.opacity(0.85) : Color.yellow.opacity(0.9))
            .cornerRadius(20)
            .shadow(radius: 12)
        }
    }

    // MARK: - 工具函数

    private func rect(from: CGPoint, to: CGPoint) -> CGRect {
        CGRect(x: min(from.x, to.x), y: min(from.y, to.y),
               width: abs(from.x - to.x), height: abs(from.y - to.y))
    }

    private func normalized(_ r: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: r.minX / size.width, y: r.minY / size.height,
               width: r.width / size.width, height: r.height / size.height)
    }
}
