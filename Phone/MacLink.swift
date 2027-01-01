import AVFoundation
import Combine
import Network
import CoreMedia

/// The encrypted connection to the Mac: sends input, receives video and messages.
final class MacLink: ObservableObject {
    enum Phase { case idle, connecting, connected, taken }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var pairing: Pairing?
    @Published private(set) var aspect = 1.6
    @Published private(set) var hasPicture = false

    let layer = AVSampleBufferDisplayLayer()
    var onMessage: ((ServerMessage) -> Void)?
    var sharp = true

    private let queue = DispatchQueue(label: "duomac.link", qos: .userInteractive)
    // Below: touched only on `queue`.
    private var attempts: [NWConnection] = []
    private var live: NWConnection?
    private var target: Pairing?
    private var wanted = false
    private var round = 0
    private var format: CMVideoFormatDescription?
    private var pings: DispatchSourceTimer?

    init() {
        layer.videoGravity = .resize
        if let d = Vault.load("pairing") { pairing = try? JSONDecoder().decode(Pairing.self, from: d) }
    }

    func setPairing(_ p: Pairing?) {
        disconnect()
        pairing = p
        Vault.save(p.flatMap { try? JSONEncoder().encode($0) }, "pairing")
        if p != nil { connect() }
    }

    func connect() {
        guard let pairing else { return }
        queue.async {
            guard !self.wanted else { return }
            self.target = pairing
            self.wanted = true
            self.dial()
        }
    }

    func disconnect() {
        queue.async {
            self.wanted = false
            self.closeAll()
            self.show(.idle)
        }
    }

    func send(_ m: ClientMessage) { queue.async { self.write(m) } }

    // MARK: Connecting

    private func show(_ p: Phase) {
        DispatchQueue.main.async {
            self.phase = p
            if p != .connected { self.hasPicture = false }
        }
    }

    private func closeAll() {
        round += 1
        pings?.cancel()
        pings = nil
        let old = attempts + [live].compactMap { $0 }
        attempts = []
        live = nil
        format = nil
        old.forEach { $0.cancel() }
        layer.sampleBufferRenderer.flush()
    }

    /// Tries every known address at once and keeps whichever answers first.
    private func dial() {
        guard wanted, let target else { return }
        closeAll()
        show(.connecting)
        let mine = round
        for host in target.hosts {
            let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: Wire.port)!,
                                 using: SecureLink.parameters(secret: target.secret))
            attempts.append(c)
            c.stateUpdateHandler = { [weak self, weak c] state in
                guard let self, let c, self.round == mine else { return }
                switch state {
                case .ready:
                    if self.live == nil { self.adopt(c) }
                case .failed, .cancelled:
                    if c === self.live { self.dial() }
                default: break
                }
            }
            c.start(queue: queue)
        }
        queue.asyncAfter(deadline: .now() + 9) { [weak self] in
            guard let self, self.round == mine, self.live == nil, self.wanted else { return }
            self.dial()
        }
    }

    private func adopt(_ c: NWConnection) {
        live = c
        attempts.filter { $0 !== c }.forEach { $0.cancel() }
        attempts = []
        var hello = ClientMessage(.hello)
        hello.sharp = sharp
        write(hello)
        receive(c)
        show(.connected)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in self?.write(ClientMessage(.ping)) }
        t.resume()
        pings = t
    }

    private func write(_ m: ClientMessage) {
        guard let live, let d = try? JSONEncoder().encode(m) else { return }
        live.send(content: Wire.frame(.client, d), completion: .contentProcessed { _ in })
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: Wire.headerSize, maximumLength: Wire.headerSize) { [weak self] data, _, _, error in
            guard let self, c === self.live else { return }
            guard error == nil, let data, let (kind, n) = Wire.parseHeader(data), n > 0 else { self.dial(); return }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] body, _, _, error in
                guard let self, c === self.live else { return }
                guard error == nil, let body, body.count == n else { self.dial(); return }
                self.take(kind, body)
                self.receive(c)
            }
        }
    }

    private func take(_ kind: FrameKind, _ body: Data) {
        switch kind {
        case .videoFormat: setFormat(Wire.unpackSets(body))
        case .videoFrame: showFrame(body)
        case .server:
            if let m = try? JSONDecoder().decode(ServerMessage.self, from: body) {
                if m.kind == .taken {      // another device has the Mac; wait to be asked
                    wanted = false
                    closeAll()
                    show(.taken)
                }
                DispatchQueue.main.async { self.onMessage?(m) }
            }
        case .client: break
        }
    }

    // MARK: Video

    private func setFormat(_ sets: [Data]) {
        guard !sets.isEmpty else { return }
        let copies = sets.map { s -> UnsafeMutablePointer<UInt8> in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: s.count)
            s.copyBytes(to: p, count: s.count)
            return p
        }
        defer { copies.forEach { $0.deallocate() } }
        var f: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
            allocator: nil, parameterSetCount: sets.count,
            parameterSetPointers: copies.map { UnsafePointer($0) }, parameterSetSizes: sets.map(\.count),
            nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &f)
        guard status == noErr, let f else { write(ClientMessage(.keyframe)); return }
        format = f
        let d = CMVideoFormatDescriptionGetDimensions(f)
        if d.height > 0 {
            let a = Double(d.width) / Double(d.height)
            DispatchQueue.main.async { self.aspect = a }
        }
    }

    private func showFrame(_ body: Data) {
        guard let format, body.count > 1 else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            if body.first != 1 { write(ClientMessage(.keyframe)); return }
        }
        let n = body.count - 1
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: n, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: n, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block else { return }
        let copied = body.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress! + 1, blockBuffer: block, offsetIntoDestination: 0, dataLength: n)
        }
        guard copied == noErr else { return }
        var sample: CMSampleBuffer?
        var size = n
        guard CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
            sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        renderer.enqueue(sample)
        DispatchQueue.main.async { if !self.hasPicture { self.hasPicture = true } }
    }
}
