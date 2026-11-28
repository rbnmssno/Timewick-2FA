import SwiftUI
import AVFoundation
import Vision

// Capture runs on a serial queue. Permission is requested only after the user enters Scan.
final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Made on the main thread when Scan opens, so a launch without scanning never builds a capture session.
    private(set) lazy var session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.timewick.camera")
    @Published var problem: String?
    var onScan: ((String) -> Void)?
    private var requestID = UUID()
    private var configured = false
    private var lastFrame = -Double.infinity
    private let frames = DispatchQueue(label: "app.timewick.camera.frames", qos: .userInitiated)
    private var last: (String, Date)?

    func start(onScan: @escaping (String) -> Void) {
        self.onScan = onScan
        _ = session
        let id = UUID()
        requestID = id
        problem = nil
        last = nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: activate()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.requestID == id else { return }
                    if granted { self.activate() } else { self.permissionDenied() }
                }
            }
        default: permissionDenied()
        }
    }

    private func permissionDenied() {
        problem = "Allow camera access in System Settings, or go back to choose an image."
    }

    private func activate() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                let success = self.configure()
                self.session.commitConfiguration()
                guard success else {
                    DispatchQueue.main.async { self.problem = "Camera unavailable. Go back to choose or paste a QR image." }
                    return
                }
                self.configured = true
            }
            self.session.startRunning()
        }
    }

    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { session.removeInput(input); return false }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: frames)
        return true
    }

    func stop() {
        requestID = UUID()
        onScan = nil
        last = nil
        queue.async { [weak self] in
            guard let self, self.configured, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFrame >= 0.2, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        lastFrame = now
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        guard (try? VNImageRequestHandler(cvPixelBuffer: pixels).perform([request])) != nil else { return }
        let values = (request.results ?? []).compactMap(\.payloadStringValue)
        guard !values.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let scan = self.onScan else { return }
            for value in values {
                if let last = self.last, last.0 == value && Date().timeIntervalSince(last.1) < 1.5 { continue }
                self.last = (value, Date())
                scan(value)
                if self.onScan == nil { break }
            }
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    final class Preview: NSView {
        let preview = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            preview.videoGravity = .resizeAspectFill
            layer?.addSublayer(preview)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); preview.frame = bounds }
    }
    func makeNSView(context: Context) -> Preview {
        let view = Preview(frame: .zero)
        view.preview.session = session
        return view
    }
    func updateNSView(_ view: Preview, context: Context) {}
}
