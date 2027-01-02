import SwiftUI
import AVFoundation
import NaturalLanguage

/// Joins everything up: the Mac, voice, head pointing, speech and hover-to-click.
/// Runs on the main queue.
final class Controller: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    let link = MacLink()
    let voice = VoiceEngine()
    let head = HeadPointer()
    let prefs = Prefs()
    let cursor = Cursor()

    /// Simulator only: shows the layouts without a Mac.
    @Published var demo = false
    @Published var offered: Pairing?
    @Published var caption = "Connecting to your Mac" { didSet { popCaption() } }
    /// Messages show briefly, then leave the whole screen to the Mac.
    @Published private(set) var captionShowing = true
    @Published var heard = ""
    @Published var mods: Set<String> = []
    @Published var dictating = false
    @Published var dragging = false
    /// True for dragging, false for highlighting. Only the wording differs.
    @Published var carrying = false
    @Published var headOn = false
    @Published var teaching: String?
    @Published var teachCount = 0
    /// Something like Send or Delete, waiting for a yes or no.
    @Published var asking: Question? {
        // While typing by voice, a yes or no must answer the question, not be typed.
        didSet { voice.dictating = dictating && asking == nil }
    }

    /// Numbers over everything that can be clicked.
    @Published private(set) var marks: [Mark] = []
    /// The part of the Mac's screen in view, from 0 to 1.
    var seen = CGRect(x: 0, y: 0, width: 1, height: 1)

    struct Question: Equatable {
        var name: String
        /// Where it is. Nil when it was asked for by name.
        var place: CGPoint?
    }

    /// The routine being carried out, so a Stop button can be shown.
    @Published private(set) var routine: String?
    /// Reading a page aloud, or getting ready to.
    @Published private(set) var reading = false
    private var readingTurn = 0
    private var page: AVSpeechUtterance?
    private var shortly = false
    private var rest = RestTimer()
    /// Seconds until help is asked for. Nil when it isn't counting.
    @Published private(set) var helpIn: Int?
    private var helpTurn = 0
    private var helpBegan = Date.distantPast
    private var helpText = ""
    private var helpWaiting = false      // Shortcuts hasn't answered yet
    private var playing = 0      // changes whenever a routine starts or must stop

    var pose = Pose.Kind.laptop

    private(set) var pointer: CGPoint {
        get { cursor.point }
        set { if newValue != cursor.point { cursor.point = newValue } }
    }
    private var dwellProgress: Double {
        get { cursor.dwell }
        set { if newValue != cursor.dwell { cursor.dwell = newValue } }
    }

    /// When the finger on a button went down.
    var touchDown = Date.distantPast
    private var lastTouch = (id: "", at: Date.distantPast)

    private let speaker = AVSpeechSynthesizer()
    private var lastUse = Date.distantPast
    private var utterance: AVSpeechUtterance?
    private var ticker: Timer?
    private var captionTimer: Timer?
    private var armed = false
    private var dropping = 0
    private var needsReading = false
    private var restPoint = CGPoint.zero
    private var restSince = Date()
    private var typed: [Int] = []
    private var lastPrint: VoicePrint?
    private var lastWasTaught = false
    private var teachQueue: [String] = []

    override init() {
        super.init()
        speaker.delegate = self
        link.onMessage = { [weak self] in self?.receive($0) }
        voice.onUtterance = { [weak self] in self?.utterance($0) }
        voice.onProblem = { [weak self] in self?.speak($0) }
        head.onMove = { [weak self] dx, dy in self?.move(dx, dy) }
        head.onProblem = { [weak self] in self?.speak($0); self?.setHead(false) }
        link.onUse = { [weak self] in
            guard let self else { return }
            self.lastUse = Date()
            self.rest.used(self.lastUse)
        }
        head.onOpenMouth = { [weak self] in
            guard let self, self.asking == nil, !self.voice.hearing else { return }
            self.click()
        }
        applyPrefs()
        popCaption()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
    }

    func applyPrefs() {
        voice.names = prefs.routines.map(\.name)
        voice.pause = prefs.pause
        voice.strictness = Float(prefs.strictness)
        head.speed = prefs.headSpeed
        head.flipX = prefs.headFlipX
        head.flipY = prefs.headFlipY
        head.mouthClick = prefs.mouthClick
        if link.sharp != prefs.sharp {
            link.sharp = prefs.sharp
            var m = ClientMessage(.quality)
            m.sharp = prefs.sharp
            link.send(m)
        }
    }

    func wake() { link.connect() }

    func sleep() {
        setHead(false)
        voice.stop()
        if helpIn != nil { helpTurn += 1; helpIn = nil }
        endRoutine()
        asking = nil
        marks = []
        dragging = false
        link.disconnect()
    }

    // MARK: Pairing

    @discardableResult
    func offer(link text: String) -> Bool {
        guard let p = Pairing(link: text) else { return false }
        offered = p
        return true
    }

    func acceptOffer() {
        if let offered { link.setPairing(offered) }
        offered = nil
    }

    // MARK: Steadier touch

    /// With Steadier touch on, skips brushes and accidental repeats. Always true otherwise.
    func accepts(_ id: String, timed: Bool = true) -> Bool {
        guard prefs.steady else { return true }
        let now = Date()
        if timed, now.timeIntervalSince(touchDown) < prefs.steadyHold { return false }
        guard now.timeIntervalSince(lastTouch.at) >= (id == lastTouch.id ? 0.35 : 0.12) else { return false }
        lastTouch = (id, now)
        return true
    }

    // MARK: Pointer and keys

    func move(_ dx: Double, _ dy: Double) {
        if demo {
            pointer = CGPoint(x: min(1, max(0, pointer.x + dx / 1500)), y: min(1, max(0, pointer.y + dy / 950)))
        }
        var m = ClientMessage(.move)
        m.dx = dx
        m.dy = dy
        link.send(m)
        pointerMoved()
    }

    func point(at p: CGPoint, click: Bool, right: Bool = false) {
        if dragging, click { drop(at: p); return }
        var m = ClientMessage(.point)
        m.dx = p.x
        m.dy = p.y
        link.send(m)
        guard click else { pointerMoved(); return }
        // Let the Mac finish moving the pointer, so the click lands in the new place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if right { self.rightClick() } else { self.click() }
        }
    }

    /// Says so aloud, because the menu that opens can be off to one side.
    func rightClick() {
        if dragging { letGo(); return }
        click(right: true)
        speak("Right click")
    }

    // MARK: Numbers

    func showNumbers(_ on: Bool) {
        guard on else { marks = []; speak("Numbers hidden"); return }
        var m = ClientMessage(.marks)
        m.area = [seen.minX, seen.minY, seen.width, seen.height]
        link.send(m)
        speak("Finding buttons")
    }

    func pick(_ n: Int) {
        guard !marks.isEmpty else { speak("Say show numbers first"); return }
        guard marks.indices.contains(n - 1) else { speak("There's no \(n)"); return }
        let m = marks[n - 1]
        speak(m.name.isEmpty ? "\(n)" : "\(n), \(m.name)")
        point(at: CGPoint(x: m.x, y: m.y), click: true)
    }

    /// With numbers showing, a tap only has to be near one.
    func nearest(to p: CGPoint, aspect: Double) -> CGPoint? {
        let far = { (m: Mark) in hypot(m.x - p.x, (m.y - p.y) / aspect) }
        guard let m = marks.min(by: { far($0) < far($1) }), far(m) < 0.06 else { return nil }
        return CGPoint(x: m.x, y: m.y)
    }

    func open(_ e: Errand) {
        marks = []
        var m = ClientMessage(.web)
        m.text = e.url
        m.key = e.browser
        link.send(m)
        speak(e.saying + ". Say show numbers to choose something")
    }

    // MARK: Call for help

    private var helper: String { prefs.helpName.isEmpty ? "your person" : prefs.helpName }

    func callForHelp(test: Bool = false) {
        guard helpIn == nil else { return }
        guard prefs.helpReady else { speak("Choose who to ask first, in settings, under Call for help"); return }
        endRoutine()
        helpText = test ? HelpCall.test : prefs.helpMessage.isEmpty ? HelpCall.usual : prefs.helpMessage
        // With a Send button to press, there is nothing to cancel.
        guard prefs.helpAlone else { writeHelp(); return }
        helpTurn += 1
        helpBegan = Date()
        speak("Asking \(helper) for help. Tap to cancel")
        count(5, helpTurn)
    }

    private func count(_ n: Int, _ mine: Int) {
        guard helpTurn == mine else { return }
        guard n > 0 else { helpIn = nil; sendHelp(); return }
        helpIn = n
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.count(n - 1, mine) }
    }

    func cancelHelp() {
        // A shaky second tap on Get help must not cancel it.
        guard helpIn != nil, Date().timeIntervalSince(helpBegan) > 1 else { return }
        helpTurn += 1
        helpIn = nil
        speak("Cancelled. Nothing was sent")
    }

    private func sendHelp() {
        if demo { speak("Practice: this would ask \(helper)"); return }
        guard let url = HelpCall.link(message: helpText) else { writeHelp(); return }
        helpWaiting = true
        UIApplication.shared.open(url) { opened in
            if !opened { self.helpWaiting = false; self.writeHelp() }
        }
    }

    /// The message, ready to go, with Apple's own Send button.
    private func writeHelp() {
        if demo { speak("Practice: a message to \(helper) would open"); return }
        let shown = MainActor.assumeIsolated {
            HelpMessage.show(to: HelpCall.number(prefs.helpNumber), text: helpText) { sent in
                self.speak(sent ? "Sent to \(self.helper)" : "It wasn't sent")
            }
        }
        speak(shown ? "Your message to \(helper) is ready. Tap Send" : "This device can't send messages")
    }

    func helpCame(back link: String) -> Bool {
        guard let worked = HelpCall.result(of: link) else { return false }
        guard helpWaiting else { return true }      // not something we asked for
        helpWaiting = false
        if worked { speak("Your message to \(helper) is on its way") }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.writeHelp() } }
        return true
    }

    /// Back in the app, but Shortcuts never said how it went.
    func checkHelp() {
        guard helpWaiting else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard self.helpWaiting, UIApplication.shared.applicationState == .active else { return }
            self.helpWaiting = false
            self.writeHelp()
        }
    }

    // MARK: Reading a page

    func readPage(short: Bool) {
        shortly = short
        readingTurn += 1
        let mine = readingTurn
        page = nil          // or the end of the last page would look like the end of this one
        link.send(ClientMessage(.page))
        speak(short ? "Looking at it" : "Getting the page")
        reading = true
        // Never leaves the Stop button up if the Mac doesn't answer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
            if self.readingTurn == mine, self.reading, self.page == nil { self.reading = false; self.speak("I couldn't get the page") }
        }
    }

    private func gotPage(_ text: String) {
        guard reading else { return }        // it was stopped
        readingTurn += 1
        let mine = readingTurn
        guard !text.isEmpty else { reading = false; speak("I couldn't find anything to read here"); return }
        guard shortly else { readAloud(text); return }
        guard Summary.ready else {
            readAloud("Summing up needs Apple Intelligence turned on, so here is how it starts. " + text.prefix(500))
            return
        }
        Task { @MainActor in
            let sum = await Summary.make(of: text)
            guard self.readingTurn == mine, self.reading else { return }
            self.readAloud(sum ?? "I couldn't sum it up, so here is how it starts. " + text.prefix(500))
        }
    }

    private func readAloud(_ text: String) {
        speak(text)
        page = utterance
        reading = true
    }

    func use(phrase: String) {
        guard prefs.phrasesType else { speak(phrase); return }
        guard link.phase == .connected || demo else { speak("Your Mac isn't connected"); return }
        type(phrase + " ")
        caption = "Typed: \(phrase)"
    }

    private func pointerMoved() {
        armed = true
        needsReading = true
    }

    func click(count: Int = 1, right: Bool = false) {
        if dragging { letGo(); return }
        armed = false
        dwellProgress = 0
        var m = ClientMessage(.click)
        m.count = count
        m.right = right
        m.careful = prefs.careful
        link.send(m)
        marks = []          // the screen is about to change
    }

    func hold(_ down: Bool) {
        dragging = down
        armed = false
        var m = ClientMessage(.button)
        m.down = down
        link.send(m)
    }

    /// Dragging and highlighting are the same to the Mac: the button stays down while you move.
    /// Slide or tap to move. Nothing has to be held on the phone.
    func highlight() {
        if dragging { letGo(); return }
        carrying = false
        hold(true)
        speak("Highlighting. Tap where it should end")
    }

    func grab() {
        if dragging { letGo(); return }
        carrying = true
        hold(true)
        speak("Dragging. Slide it, then tap Drop. Or tap where it should go")
    }

    func letGo() {
        guard dragging else { return }
        hold(false)
        speak(carrying ? "Dropped" : "Highlighted")
    }

    /// Travels there in small steps and pauses before letting go, as a hand would.
    /// Mac apps often ignore something that jumps straight to its destination.
    private func drop(at end: CGPoint) {
        let start = pointer, steps = 12
        dropping += 1
        let mine = dropping
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025 * Double(i)) {
                guard self.dragging, self.dropping == mine else { return }
                let t = Double(i) / Double(steps)
                var m = ClientMessage(.point)
                m.dx = start.x + (end.x - start.x) * t
                m.dy = start.y + (end.y - start.y) * t
                self.link.send(m)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025 * Double(steps) + 0.3) {
            if self.dropping == mine { self.letGo() }
        }
    }

    func scroll(_ dx: Double, _ dy: Double) {
        marks = []
        var m = ClientMessage(.scroll)
        m.dx = dx
        m.dy = dy
        link.send(m)
    }

    func press(_ key: String, mods extra: [String]? = nil) {
        marks = []
        var m = ClientMessage(.key)
        m.key = key
        m.mods = extra ?? Array(mods)
        link.send(m)
        typed = []
        if extra == nil { mods = [] }
        if prefs.speakKeys { speak(key) }
    }

    func toggle(mod: String) {
        if mods.contains(mod) { mods.remove(mod) } else { mods.insert(mod) }
    }

    func type(_ text: String) {
        var m = ClientMessage(.text)
        m.text = text
        link.send(m)
        typed.append(text.count)
    }

    func zoom(_ bigger: Bool) {
        prefs.zoom = min(12, max(1, prefs.zoom * (bigger ? 1.4 : 1 / 1.4)))
    }

    /// Folded halfway, the controls always have their own half, so there is nothing to hide.
    func showControls(_ on: Bool) {
        switch pose {
        case .open, .openWithControls: prefs.openControls = on
        case .closed, .closedWithControls: prefs.closedControls = on
        case .laptop, .book: speak("Open your iPhone flat for full screen")
        }
    }

    func readHere() { link.send(ClientMessage(.describe)) }

    /// Hover-to-click: after a move, resting in one place long enough clicks once.
    /// Said and shown, and nothing more: no button appears where a finger might be, and nothing is interrupted.
    private func suggestRest() {
        guard prefs.restOn else { rest.reset(); return }
        #if targetEnvironment(simulator)
        let minute = demo ? 1.0 : 60.0      // so it can be tried without waiting
        #else
        let minute = 60.0
        #endif
        let busy = voice.hearing || speaker.isSpeaking || reading || dragging || dictating || asking != nil || routine != nil || teaching != nil
            || Date().timeIntervalSince(lastUse) < 1.5
        if rest.due(Date(), every: prefs.restEvery * minute, busy: busy) {
            speak("You've been going for a while. Time for a little rest, if you'd like one")
        }
    }

    private func tick() {
        suggestRest()
        let drift = hypot(pointer.x - restPoint.x, pointer.y - restPoint.y)
        if drift > (prefs.steady ? 0.012 : 0.008) {     // a shaky hand still counts as resting
            restPoint = pointer
            restSince = Date()
        }
        let still = Date().timeIntervalSince(restSince)
        if needsReading, still > 0.45, !voice.hearing {
            needsReading = false
            if prefs.readPointer, !reading { readHere() }
        }
        let active = prefs.dwell && armed && !dragging && asking == nil && (link.phase == .connected || demo)
        let progress = active ? min(1, max(0, still - 0.3) / max(0.3, prefs.dwellTime)) : 0
        if abs(progress - dwellProgress) > 0.001 { dwellProgress = progress }
        if progress >= 1 { click() }
    }

    func setHead(_ on: Bool) {
        guard on != headOn else { return }
        headOn = on
        if on {
            speak("Look at the middle of the screen")
            head.start()
        } else {
            head.stop()
        }
    }

    // MARK: From the Mac

    private func receive(_ m: ServerMessage) {
        switch m.kind {
        case .cursor:
            pointer = CGPoint(x: m.x ?? 0.5, y: m.y ?? 0.5)
        case .status:
            if m.canCapture == false {
                speak("Your Mac needs permission to show its screen. Open DuoMac Helper on the Mac.")
            } else if m.canControl == false {
                speak("Your Mac needs permission to be controlled. Open DuoMac Helper on the Mac.")
            } else {
                caption = "Connected to \(m.text ?? "your Mac")"
            }
        case .spoken, .result:
            speak(m.text ?? "")
        case .confirm:
            endRoutine()          // it must not carry on past this
            let name = m.text ?? "this"
            if let x = m.x, let y = m.y { asking = Question(name: name, place: CGPoint(x: x, y: y)) }
            else { asking = Question(name: name, place: nil) }
            speak("Click \(name)? Yes or no")
        case .page:
            gotPage(m.text ?? "")
        case .marks:
            marks = m.marks ?? []
            speak(marks.isEmpty ? "I couldn't find any buttons here" : "Say a number, or tap near one")
        case .taken:
            asking = nil
            marks = []
            setHead(false)
            dragging = false
            speak("Your Mac is now in use on another device. Tap the screen to use it here.")
        }
    }

    // MARK: Asking first

    func answer(_ yes: Bool) {
        guard let q = asking else { return }
        asking = nil
        armed = false
        guard yes else { speak("Left it alone"); return }
        guard link.phase == .connected || demo else { speak("Your Mac isn't connected, so I didn't click it"); return }
        guard let place = q.place else {
            var m = ClientMessage(.press)
            m.text = q.name
            link.send(m)
            return
        }
        var go = ClientMessage(.point)
        go.dx = place.x
        go.dy = place.y
        link.send(go)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            self.link.send(ClientMessage(.click))
            self.speak("Clicked \(q.name)")
        }
    }

    // MARK: Hard days and routines

    func setHardDay(_ on: Bool) {
        prefs.setHardDay(on)
        applyPrefs()
        armed = false
        speak(on ? "Hard day is on. No automatic clicks." : "Your usual settings are back")
    }

    private func endRoutine() {
        playing += 1
        readingTurn += 1
        reading = false
        routine = nil
    }

    func stopEverything() {
        endRoutine()
        letGo()
        speak("Stopped")
    }

    func play(_ r: Routine) {
        playing += 1
        let mine = playing
        routine = r.name
        var wait = 0.3
        // For a routine that talks, the first thing people hear should be the words themselves.
        if !(r.steps.first ?? "").lowercased().hasPrefix("say ") { speak(r.name) }
        for step in r.steps.prefix(Routine.maxSteps) {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                guard self.playing == mine, Similarity.normalize(step) != "wait" else { return }
                self.run(step, dictating: false, inRoutine: true)
            }
            wait += Routine.pause(after: step)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            if self.playing == mine { self.routine = nil }
        }
    }

    // MARK: Messages

    /// Longer messages stay longer, so there is time to read them.
    private func popCaption() {
        captionShowing = true
        captionTimer?.invalidate()
        let time = min(10, 3 + Double(caption.count) * 0.07)
        captionTimer = Timer.scheduledTimer(withTimeInterval: time, repeats: false) { [weak self] _ in
            self?.captionShowing = false
        }
    }

    // MARK: Speaking

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        caption = text
        voice.muted = true     // so it doesn't listen to itself
        speaker.stopSpeaking(at: .immediate)
        // Otherwise the silent switch would silence it. Music from other apps carries on.
        let session = AVAudioSession.sharedInstance()
        if !voice.listening, session.category != .playback { try? session.setCategory(.playback, options: .mixWithOthers) }
        let u = AVSpeechUtterance(string: text)
        if let v = Self.voice(for: text) { u.voice = v }
        utterance = u
        u.rate = Float(prefs.speechRate)
        speaker.speak(u)
    }

    /// On a phone in another language, English words still get an English voice. Nil means the usual voice.
    private static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        guard let own = Locale.current.language.languageCode?.identifier, own != "en" else { return nil }
        let guess = NLLanguageRecognizer()
        guess.languageConstraints = [.english, NLLanguage(own)]
        guess.processString(text)
        return guess.dominantLanguage == .english ? AVSpeechSynthesisVoice(language: "en-US") : nil
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished(u); unmute() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished(u); unmute() }

    private func finished(_ u: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard u === self.page else { return }
            self.page = nil
            self.reading = false
        }
    }

    private func unmute() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if !self.speaker.isSpeaking { self.voice.muted = false }
        }
    }

    // MARK: Listening

    func toggleListening() {
        if voice.listening { voice.stop(); speak("Stopped listening") }
        else { voice.start(); speak("Listening") }
    }

    private func utterance(_ u: VoiceEngine.Utterance) {
        if let phrase = teaching { learn(u.print, phrase); return }
        lastPrint = u.print
        lastWasTaught = u.taught != nil
        if let taught = u.taught {
            heard = taught
            run(taught, dictating: false)
            return
        }
        guard !u.text.isEmpty else { return }
        heard = u.text
        run(voice.corrections.apply(u.text), dictating: dictating)
    }

    func run(_ phrase: String, dictating: Bool, inRoutine: Bool = false) {
        if helpIn != nil {
            switch VoiceCommand.parse(phrase, dictating: false) {
            case .cancel, .answer(false): cancelHelp()
            default: break          // it carries on, because a stray sound must not stop it
            }
            return
        }
        let asText = dictating && asking == nil
        // A routine can't start another, so none can go round forever.
        if !asText, !inRoutine, asking == nil, let r = Routine.named(phrase, in: prefs.routines) { play(r); return }
        var c = VoiceCommand.parse(phrase, dictating: asText)
        if case .unknown = c, let near = VoiceCommand.rescue(phrase) {
            // A guess is never good enough for "yes".
            if asking == nil || near != "yes" { c = VoiceCommand.parse(near, dictating: false) }
        }
        // "To" and "for" only mean 2 and 4 while numbers are showing.
        if !asText, asking == nil, !marks.isEmpty, let n = Mark.number(in: phrase, loosely: true) { c = .pick(n) }
        if asking != nil {
            switch c {
            case .answer(let yes): answer(yes)
            case .cancel: answer(false)
            case .stopListening: voice.stop(); speak("Stopped listening")
            default: speak("Say yes or no")
            }
            return
        }
        switch c {
        case .click(let n, let right): if right { rightClick() } else { click(count: n) }
        case .press(let name): sendText(.press, name)
        case .open(let name): sendText(.open, name)
        case .key(let k, let m): press(k, mods: m)
        case .type(let t): type(t + " ")
        case .scroll(let dx, let dy): scroll(dx, dy)
        case .move(let dx, let dy): move(dx, dy)
        case .zoom(let bigger): zoom(bigger)
        case .describe: readHere()
        case .controls(let on): showControls(on)
        case .dictation(let on):
            self.dictating = on
            voice.dictating = on && asking == nil
            speak(on ? "Typing what you say. Say stop typing when you're done." : "Commands")
        case .scratch:
            var m = ClientMessage(.erase)
            m.count = typed.popLast() ?? 0
            link.send(m)
        case .drag(let on):
            if !on { letGo() }
            else if !dragging { phrase.lowercased().contains("highlight") ? highlight() : grab() }
        case .hardDay(let on): setHardDay(on)
        case .say(let t): speak(t)
        case .whatHappened: link.send(ClientMessage(.changes))
        case .getHelp: callForHelp()
        case .numbers(let on): showNumbers(on)
        case .page(let short): readPage(short: short)
        case .phrases:
            prefs.pane = "phrases"
            showControls(true)
        case .pick(let n): pick(n)
        case .web(let e): open(e)
        case .answer: break          // nothing was asked
        case .cancel:
            stopEverything()
        case .softLight(let on):
            prefs.setGentle(on)
            speak(on ? "Softer light" : "Normal light")
        case .stopListening: voice.stop(); speak("Stopped listening")
        case .help:
            speak("Say click, then the name of a button. Open, then an app. Scroll down. Zoom in. Read this. Or start typing.")
        case .unknown(let t): speak("I heard \(t)")
        }
    }

    private func sendText(_ kind: ClientMessage.Kind, _ text: String) {
        var m = ClientMessage(kind)
        m.text = text
        if kind == .press { m.careful = prefs.careful }
        link.send(m)
    }

    /// "It heard this, I meant that." Also keeps the sound as an example of that command.
    func correct(to raw: String) {
        let meant = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCommand = VoiceCommand.fixedPhrases.contains(meant) || voice.book.count(meant) > 0
        if isCommand, let p = lastPrint { voice.add(p, to: meant) }
        // Never redefine a real command: "click" must go on meaning click.
        if lastWasTaught || VoiceCommand.fixedPhrases.contains(Similarity.normalize(heard)) {
            speak(isCommand ? "Saved. Teach me \(meant) a few more times so I don't mix them up"
                            : "Teach me that one in settings, so I can tell them apart")
            return
        }
        voice.learn(heard: heard, meant: meant)
        speak("Got it. Next time I'll know that means \(meant)")
    }

    // MARK: Teaching

    func teach(_ phrases: [String]) {
        teachQueue = phrases
        if !voice.listening { voice.start() }
        nextLesson()
    }

    func stopTeaching() {
        teachQueue = []
        teaching = nil
        voice.teaching = false
    }

    func skipLesson() { nextLesson() }

    private func nextLesson() {
        guard !teachQueue.isEmpty else {
            let was = teaching != nil
            stopTeaching()
            if was { speak("All done. I'll recognise those the way you say them.") }
            return
        }
        let phrase = teachQueue.removeFirst()
        teaching = phrase
        teachCount = 0
        voice.teaching = true
        speak("Say \(phrase), your way")
    }

    private func learn(_ print: VoicePrint?, _ phrase: String) {
        guard let print else { speak("I missed that. Try again"); return }
        voice.add(print, to: phrase)
        teachCount += 1
        if teachCount >= VoiceBook.examplesWanted { nextLesson() } else { speak("Again") }
    }
}
