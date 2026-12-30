import AVFoundation
import Vision
import UIKit

/// 相机采集 + Vision 目标跟踪：锁定用户框选的漂尖区域，
/// 每帧输出漂尖的屏幕归一化纵坐标（0 = 顶部，1 = 底部）。
final class CameraService: NSObject, ObservableObject {

    let session = AVCaptureSession()

    @Published var isRunning = false
    @Published var permissionDenied = false

    /// 参数：屏幕归一化纵坐标（0 = 顶部）、视频坐标系中的跟踪框
    var onTrackUpdate: ((Double, CGRect) -> Void)?
    var onTrackingLost: (() -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.gpnas1386.float.session")
    private let videoQueue = DispatchQueue(label: "com.gpnas1386.float.video", qos: .userInteractive)
    private var lastObservation: VNRectangleObservation?
    private var pendingRect: CGRect?
    private var lastProcessTime: TimeInterval = 0
    /// 分析频率 15fps：省电、发热低，对漂相检测足够
    private let processingInterval: TimeInterval = 1.0 / 15.0
    /// 竖屏采集后视频宽高比（1080x1920）
    private static let videoAspect: CGFloat = 9.0 / 16.0

    // MARK: - 生命周期

    func requestAccessAndStart() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else {
                DispatchQueue.main.async { self.permissionDenied = true }
                return
            }
            self.configureSession()
            self.sessionQueue.async {
                if !self.session.isRunning { self.session.startRunning() }
                DispatchQueue.main.async { self.isRunning = true }
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }

    // MARK: - 框选与坐标换算

    /// 用户在屏幕上框选漂尖后调用。rect 为屏幕归一化坐标（原点左上）。
    func setTrackRect(screenRect: CGRect, screenSize: CGSize) {
        let videoRect = Self.screenToVideo(screenRect, screenSize: screenSize)
        videoQueue.async { [weak self] in
            self?.pendingRect = videoRect
            self?.lastObservation = nil
        }
    }

    /// 屏幕归一化（原点左上）→ 视频归一化（原点左下，Vision 坐标系）
    /// 相机画面按 resizeAspectFill 铺满屏幕，需处理宽高比裁切。
    static func screenToVideo(_ r: CGRect, screenSize: CGSize) -> CGRect {
        let screenAspect = screenSize.width / screenSize.height
        if screenAspect < videoAspect {
            // 屏幕比视频更“瘦”：视频左右裁切，纵向一一对应
            let visible = screenAspect / videoAspect
            let offset = (1 - visible) / 2
            return CGRect(x: offset + r.minX * visible,
                          y: 1 - r.maxY,
                          width: r.width * visible,
                          height: r.height)
        } else {
            // 屏幕比视频更“宽”：视频上下裁切
            let visible = videoAspect / screenAspect
            let offset = (1 - visible) / 2
            return CGRect(x: r.minX,
                          y: 1 - (offset + r.minY * visible) - r.height * visible,
                          width: r.width,
                          height: r.height * visible)
        }
    }

    /// 视频归一化（原点左下）→ 屏幕像素坐标（原点左上）
    static func videoToScreen(_ r: CGRect, screenSize: CGSize) -> CGRect {
        let screenAspect = screenSize.width / screenSize.height
        if screenAspect < videoAspect {
            let visible = screenAspect / videoAspect
            let offset = (1 - visible) / 2
            return CGRect(x: (r.minX - offset) / visible * screenSize.width,
                          y: (1 - r.maxY) * screenSize.height,
                          width: r.width / visible * screenSize.width,
                          height: r.height * screenSize.height)
        } else {
            let visible = videoAspect / screenAspect
            let offset = (1 - visible) / 2
            return CGRect(x: r.minX * screenSize.width,
                          y: ((1 - r.maxY) - offset) / visible * screenSize.height,
                          width: r.width * screenSize.width,
                          height: r.height / visible * screenSize.height)
        }
    }
}

// MARK: - 视频帧处理

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard t - lastProcessTime >= processingInterval else { return }
        lastProcessTime = t

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // 新框选：用归一化矩形构造初始观测，下一帧开始跟踪
        if let pending = pendingRect {
            pendingRect = nil
            lastObservation = VNRectangleObservation(boundingBox: pending)
            return
        }
        guard let observation = lastObservation else { return }

        let request = VNTrackObjectRequest(detectedObjectObservation: observation)
        request.trackingLevel = .accurate
        let handler = VNSequenceRequestHandler()
        do {
            try handler.perform([request], on: pixelBuffer, orientation: .up)
            if let result = request.results?.first as? VNRectangleObservation,
               result.confidence > 0.25 {
                lastObservation = result
                let screenY = 1.0 - Double(result.boundingBox.midY)
                DispatchQueue.main.async { [weak self] in
                    self?.onTrackUpdate?(screenY, result.boundingBox)
                }
            } else {
                lastObservation = nil
                DispatchQueue.main.async { [weak self] in self?.onTrackingLost?() }
            }
        } catch {
            lastObservation = nil
            DispatchQueue.main.async { [weak self] in self?.onTrackingLost?() }
        }
    }
}
