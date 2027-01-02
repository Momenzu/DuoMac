import AVFoundation
import Combine
import Speech

/// Listens, decides when you've started and finished, checks your own taught phrases first,
/// and falls back to Apple's speech recognition for everything else.
final class VoiceEngine: ObservableObject {
    struct Utterance {
        var print: VoicePrint?
        var taught: String?
        var text: String
    }

    @Published private(set) var listening = false
    @Published private(set) var hearing = false
    @Published private(set) var book = VoiceBook()
    @Published private(set) var corrections = Corrections()

    var onUtterance: ((Utterance) -> Void)?
    var onProblem: ((String) -> Void)?

    /// Names of routines, so Apple's recognition expects them.
    var names: [String] = [] { didSet { if names != oldValue { share() } } }
    var pause = 1.5 { didSet { let v = pause; queue.async { self.pauseLength = v } } }
    var strictness: Float = 0.5 { didSet { let v = strictness; queue.async { self.strict = v } } }
    var muted = false { didSet { let v = muted; queue.async { self.isMuted = v; if v { self.discard() } } } }
    var dictating = false { didSet { let v = dictating; queue.async { self.isDictating = v } } }
    var teaching = false { didSet { let v = teaching; queue.async { self.isTeaching = v } } }

    private let engine = AVAudioEngine()
    /// Commands are in English. Typing by voice uses the language of the phone.
    private static let english = Locale.current.language.languageCode == .english
    private let commands = english ? SFSpeechRecognizer() : SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let writing = SFSpeechRecognizer()
    private let queue = DispatchQueue(label: "duomac.voice", qos: .userInitiated)
    private let format = AVAudioFormat(standardFormatWithSampleRate: VoicePrint.rate, channels: 1)!
    private var observers: [NSObjectProtocol] = []

    // Below: touched only on `queue`.
    private var pauseLength = 1.5
    private var strict: Float = 0.5
    private var isMuted = false, isDictating = false, isTeaching = false
    private var knownBook = VoiceBook()
    private var hints: [String] = []
    private var noise: Float = 0.003
    private var recent: [Float] = []         // a little sound from before speech began
    private var speech: [Float] = []
    private var speaking = false
    private var loudRun = 0
    private var quiet = 0.0
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var turn = 0

    private static let alwaysHeard: Set<String> = ["call for help", "stop typing", "stop listening", "scratch that", "new line"]

    init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            book = s.book
            corrections = s.corrections
        }
        share()
        let center = NotificationCenter.default
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let self, self.listening else { return }
                if name == AVAudioSession.interruptionNotification,
                   (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    == AVAudioSession.InterruptionType.began.rawValue { return }
                // Starting up also announces a change; only restart if it really stopped.
                if self.engine.isRunning { return }
                self.stop()
                self.start()
            })
        }
    }

    // MARK: What it has learned

    private struct Saved: Codable { var book: VoiceBook; var corrections: Corrections }

    private static var file: URL {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "voice.json")
    }

    func add(_ print: VoicePrint, to phrase: String) { book.add(print, to: phrase); save() }
    func forget(_ phrase: String) { book.forget(phrase); save() }
    func learn(heard: String, meant: String) { corrections.learn(heard: heard, meant: meant); save() }
    func learn(all new: Corrections) {
        for (heard, meant) in new.pairs { corrections.learn(heard: heard, meant: meant) }
        save()
    }
    func unlearn(_ heard: String) { corrections.forget(heard); save() }

    private func save() {
        share()
        var url = Self.file
        guard let d = try? JSONEncoder().encode(Saved(book: book, corrections: corrections)) else { return }
        do {
            try d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try url.setResourceValues(v)
        } catch {
            onProblem?("I couldn't save what I learned")
        }
    }

    private func share() {
        let b = book, h = Array((names + corrections.pairs.values + VoiceCommand.fixedPhrases).prefix(100))
        queue.async { self.knownBook = b; self.hints = h }
    }

    // MARK: Starting and stopping

    func start() {
        guard !listening else { return }
        listening = true
        AVAudioApplication.requestRecordPermission { [weak self] ok in
            SFSpeechRecognizer.requestAuthorization { _ in
                DispatchQueue.main.async {
                    guard let self, self.listening else { return }
                    if ok { self.run() } else {
                        self.listening = false
                        self.onProblem?("Allow the microphone for DuoMac in the Settings app")
                    }
                }
            }
        }
    }

    func stop() {
        listening = false
        hearing = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        queue.async { self.discard() }
    }

    private func run() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
            let input = engine.inputNode
            let native = input.outputFormat(forBus: 0)
            guard native.sampleRate > 0, native.channelCount > 0,
                  let converter = AVAudioConverter(from: native, to: format) else {
                listening = false
                onProblem?("The microphone isn't available")
                return
            }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: native) { [weak self] buffer, _ in
                self?.convert(buffer, converter)
            }
            engine.prepare()
            try engine.start()
        } catch {
            listening = false
            onProblem?("The microphone couldn't start")
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter) {
        let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let p = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
        queue.async { self.hear(samples) }
    }

    // MARK: Finding where speech starts and ends

    private func hear(_ s: [Float]) {
        guard !isMuted else { return }
        let level = (s.reduce(Float(0)) { $0 + $1 * $1 } / Float(s.count)).squareRoot()
        if speaking {
            speech += s
            feed(s)
            quiet = level < max(noise * 2, 0.004) ? quiet + Double(s.count) / VoicePrint.rate : 0
            let length = Double(speech.count) / VoicePrint.rate
            if quiet >= pauseLength { finish() }
            else if length > 45 { noise = max(level * 0.6, noise); finish() }
        } else {
            recent += s
            let keep = Int(VoicePrint.rate * 0.5)
            if recent.count > keep { recent.removeFirst(recent.count - keep) }
            if level > max(noise * 3, 0.007) {
                loudRun += 1
                if loudRun >= 2 { begin() }
            } else {
                loudRun = 0
                noise = noise * 0.95 + level * 0.05
            }
        }
    }

    private func begin() {
        turn += 1
        speaking = true
        quiet = 0
        loudRun = 0
        speech = recent
        text = ""
        DispatchQueue.main.async { self.hearing = true }
        guard !isTeaching, let recognizer = isDictating ? writing : commands, recognizer.isAvailable,
              SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.contextualStrings = hints
        r.addsPunctuation = isDictating
        r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request = r
        let mine = turn
        task = recognizer.recognitionTask(with: r) { [weak self] result, error in
            guard let self else { return }
            self.queue.async {
                guard self.turn == mine else { return }
                if let result { self.text = result.bestTranscription.formattedString }
                if result?.isFinal == true || error != nil, !self.speaking { self.deliver(mine) }
            }
        }
        feed(speech)
    }

    private func feed(_ s: [Float]) {
        guard let request, !s.isEmpty,
              let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.count)) else { return }
        b.frameLength = AVAudioFrameCount(s.count)
        s.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
        request.append(b)
    }

    private var pending: Utterance?

    private func finish() {
        speaking = false
        recent = []
        DispatchQueue.main.async { self.hearing = false }
        let short = Double(speech.count) / VoicePrint.rate < 8 + pauseLength
        let print = short ? VoicePrint(samples: speech) : nil
        speech = []
        let mine = turn
        var u = Utterance(print: print, taught: nil, text: "")
        if !isTeaching, let print {
            u.taught = knownBook.match(print, strictness: strict, only: isDictating ? Self.alwaysHeard : nil)
        }
        pending = u
        if isTeaching || u.taught != nil || request == nil {
            deliver(mine)
        } else {
            request?.endAudio()
            queue.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.deliver(mine) }
        }
    }

    private func deliver(_ which: Int) {
        guard which == turn, var u = pending else { return }
        u.text = text
        discard()
        DispatchQueue.main.async { self.onUtterance?(u) }
    }

    private func discard() {
        turn += 1
        pending = nil
        speaking = false
        speech = []
        recent = []
        loudRun = 0
        task?.cancel()
        task = nil
        request = nil
        DispatchQueue.main.async { if self.hearing { self.hearing = false } }
    }
}
