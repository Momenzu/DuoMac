import Foundation
import ScreenCaptureKit
import VideoToolbox
import CoreMedia

/// Captures the main display, compresses it to HEVC, and hands frames to the connection.
final class ScreenSender: NSObject, SCStreamOutput, SCStreamDelegate {
    typealias Send = (FrameKind, Data, @escaping () -> Void) -> Void
    var onError: ((String) -> Void)?

    private let send: Send
    private let queue = DispatchQueue(label: "duomac.screen", qos: .userInteractive)
    // Everything below is touched only on `queue`.
    private var stream: SCStream?
    private var encoder: VTCompressionSession?
    private var sharp = true
    private var running = false
    private var wantKey = true
    private var inFlight = 0
    private var lastSets = Data()
    private var generation = 0
    private var latest: CVImageBuffer?
    private var unsent = false      // `latest` hasn't gone out yet

    init(send: @escaping Send) { self.send = send }

    func start() { queue.async { self.running = true; self.begin() } }

    func stop() {
        queue.async {
            self.running = false
            self.tearDown()
        }
    }

    func forceKeyframe() { queue.async { self.wantKey = true; self.lastSets = Data(); self.unsent = true; self.pump() } }

    func setSharp(_ on: Bool) {
        queue.async {
            guard on != self.sharp else { return }
            self.sharp = on
            if self.running { self.tearDown(); self.begin() }
        }
    }

    private func tearDown() {
        generation += 1
        stream?.stopCapture { _ in }
        stream = nil
        if let e = encoder { VTCompressionSessionInvalidate(e) }
        encoder = nil
        inFlight = 0
        latest = nil
        unsent = false
        wantKey = true
        lastSets = Data()
    }

    private func begin() {
        let mine = generation
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self else { return }
            self.queue.async {
                guard self.running, self.generation == mine else { return }
                guard let display = content?.displays.first(where: { $0.displayID == CGMainDisplayID() })
                        ?? content?.displays.first else {
                    self.fail(error, "Your Mac isn't sharing its screen. Open DuoMac Helper on the Mac and choose Allow Screen Recording.")
                    return
                }
                self.capture(display, mine)
            }
        }
    }

    private func capture(_ display: SCDisplay, _ mine: Int) {
        let mode = CGDisplayCopyDisplayMode(display.displayID)
        let nativeW = Double(mode?.pixelWidth ?? display.width), nativeH = Double(mode?.pixelHeight ?? display.height)
        let scale = min(1, (sharp ? 3840 : 1600) / nativeW)
        let w = Int(nativeW * scale) & ~1, h = Int(nativeH * scale) & ~1

        guard makeEncoder(w, h) else { fail(nil, "The Mac couldn't start its video encoder."); return }

        let config = SCStreamConfiguration()
        config.width = w
        config.height = h
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.minimumFrameInterval = CMTime(value: 1, timescale: sharp ? 60 : 30)
        config.showsCursor = true
        config.queueDepth = 5

        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                         configuration: config, delegate: self)
        do {
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        } catch {
            fail(error, "The Mac couldn't start sharing its screen.")
            return
        }
        stream = s
        s.startCapture { [weak self] error in
            guard let self, let error else { return }
            self.queue.async {
                if self.generation == mine { self.fail(error, "The Mac couldn't start sharing its screen.") }
            }
        }
    }

    /// Reports the problem and keeps trying, so the picture returns once the cause is fixed.
    private func fail(_ error: Error?, _ text: String) {
        if let error { NSLog("DuoMac screen: %@", error.localizedDescription) }
        onError?(text)
        tearDown()
        let mine = generation
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.running, self.generation == mine else { return }
            self.begin()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            if self.running, stream === self.stream { self.fail(error, "Screen sharing paused. Trying again.") }
        }
    }

    private func makeEncoder(_ w: Int, _ h: Int) -> Bool {
        var s: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard status == noErr, let s else { return false }
        func set(_ k: CFString, _ v: CFTypeRef) { VTSessionSetProperty(s, key: k, value: v) }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main_AutoLevel)
        set(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: sharp ? 20_000_000 : 3_000_000))
        set(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: sharp ? 60 : 30))
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: 10))
        VTCompressionSessionPrepareToEncodeFrames(s)
        encoder = s
        return true
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, stream === self.stream,
              let image = CMSampleBufferGetImageBuffer(sample) else { return }
        latest = image
        unsent = true
        pump()
    }

    /// Encodes the newest picture when the network has room. A slow link skips pictures here
    /// instead of building up delay, and the last one always arrives, even if the screen then goes still.
    private func pump() {
        guard unsent, inFlight < 3, let encoder, let image = latest else { return }
        unsent = false
        inFlight += 1
        let mine = generation
        let options = wantKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        wantKey = false
        let status = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: image, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            duration: .invalid, frameProperties: options, infoFlagsOut: nil
        ) { [weak self] status, _, out in
            guard let self else { return }
            self.queue.async {
                guard self.generation == mine else { return }
                guard status == noErr, let out else { self.inFlight -= 1; self.wantKey = true; return }
                self.ship(out, mine)
            }
        }
        if status != noErr { inFlight -= 1; wantKey = true }
    }

    private func ship(_ s: CMSampleBuffer, _ mine: Int) {
        let info = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: false) as? [[CFString: Any]]
        let key = !(info?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        if key, let f = CMSampleBufferGetFormatDescription(s) {
            let sets = Wire.packSets(Self.parameterSets(f))
            if sets != lastSets {
                lastSets = sets
                send(.videoFormat, sets) {}
            }
        }
        guard let block = CMSampleBufferGetDataBuffer(s) else { inFlight -= 1; return }
        let n = CMBlockBufferGetDataLength(block)
        var data = Data(count: n + 1)
        data[0] = key ? 1 : 0
        let copied = data.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: $0.baseAddress! + 1)
        }
        guard copied == noErr else { inFlight -= 1; return }
        send(.videoFrame, data) { [weak self] in
            guard let self else { return }
            self.queue.async { if self.generation == mine { self.inFlight -= 1; self.pump() } }
        }
    }

    private static func parameterSets(_ f: CMFormatDescription) -> [Data] {
        var count = 0
        CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
            f, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
            parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        return (0..<count).compactMap { i in
            var p: UnsafePointer<UInt8>?
            var n = 0
            let status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let p else { return nil }
            return Data(bytes: p, count: n)
        }
    }
}
