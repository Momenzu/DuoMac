import AVFoundation
import Vision

/// Works like a joystick: turn your head a little and the pointer drifts that way.
/// Look back to the middle and it stops.
final class HeadPointer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onMove: ((Double, Double) -> Void)?
    var onProblem: ((String) -> Void)?
    var speed = 1.0
    var flipX = false
    var flipY = false
    /// Opening your mouth for a moment clicks.
    var mouthClick = false
    var onOpenMouth: (() -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "duomac.head", qos: .userInitiated)
    private var ready = false
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var centre: (Double, Double)?
    private var gathered: [(Double, Double)] = []
    private var smooth = (0.0, 0.0)
    private var mouth = MouthClick()
    private var skipMouth = false
    private var mouthOpen = false

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            guard let self else { return }
            guard ok else { self.fail("Allow the camera for DuoMac in the Settings app"); return }
            self.queue.async {
                guard self.ready || self.configure() else { self.fail("The front camera isn't available"); return }
                self.centre = nil
                self.gathered = []
                self.smooth = (0, 0)
                self.mouth = MouthClick()
                self.mouthOpen = false
                self.session.startRunning()
            }
        }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    private func fail(_ text: String) { DispatchQueue.main.async { self.onProblem?(text) } }

    private func configure() -> Bool {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .vga640x480
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        ready = true
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let angle = rotation?.videoRotationAngleForHorizonLevelCapture,
           connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
            return
        }
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        try? VNImageRequestHandler(cmSampleBuffer: sample, orientation: .up).perform([request])
        let faces = request.results ?? []
        guard let face = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let yaw = face.yaw?.doubleValue, let pitch = face.pitch?.doubleValue else { return }

        guard let centre else {
            gathered.append((yaw, pitch))
            if gathered.count >= 45 {        // about a second and a half
                let half = gathered.suffix(25)
                self.centre = (half.map(\.0).reduce(0, +) / Double(half.count),
                               half.map(\.1).reduce(0, +) / Double(half.count))
            }
            return
        }
        // Opening your mouth tips your head, so the pointer waits a moment. Every other picture is enough.
        if mouthClick {
            skipMouth.toggle()
            if !skipMouth { mouthOpen = watchMouth(sample, face) }
            if mouthOpen { return }
        }
        smooth.0 += (yaw - centre.0 - smooth.0) * 0.3
        smooth.1 += (pitch - centre.1 - smooth.1) * 0.3
        func push(_ v: Double) -> Double {
            let dead = 0.07                  // about 4 degrees, so tremor doesn't move it
            guard abs(v) > dead else { return 0 }
            return (v > 0 ? 1 : -1) * pow(min(abs(v) - dead, 0.5), 1.4) * 130
        }
        let dx = push(smooth.0) * speed * (flipX ? -1 : 1)
        let dy = push(smooth.1) * speed * (flipY ? -1 : 1)
        guard dx != 0 || dy != 0 else { return }
        DispatchQueue.main.async { self.onMove?(dx, dy) }
    }

    /// Returns true while the pointer should wait.
    private func watchMouth(_ sample: CMSampleBuffer, _ face: VNFaceObservation) -> Bool {
        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = [face]
        try? VNImageRequestHandler(cmSampleBuffer: sample, orientation: .up).perform([request])
        var gap: Double?                     // as a share of the face's height
        if let lips = request.results?.first?.landmarks?.innerLips?.normalizedPoints, lips.count > 2,
           let top = lips.map(\.y).max(), let bottom = lips.map(\.y).min() { gap = Double(top - bottom) }
        let now = mouth.see(gap)
        if now.click { DispatchQueue.main.async { self.onOpenMouth?() } }
        return now.wait
    }
}
