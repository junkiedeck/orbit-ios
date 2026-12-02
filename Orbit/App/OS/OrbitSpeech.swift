import AVFoundation
import Speech
import SwiftUI

/// Live on-device speech for ORBIT Vision voice commands, the Co-Pilot and voice capture.
/// - command mode: one utterance, delivered after a short pause, then the mic closes.
/// - continuous mode: every finished sentence is delivered and kept (with its time) until `clear()`.
/// Nothing is recorded to disk; audio buffers go only to Apple's recognizer (on-device when the phone supports it).
final class LiveSpeech: NSObject, ObservableObject {
    struct Segment: Identifiable, Hashable {
        let id = UUID()
        let t: Date
        let text: String
    }

    @Published private(set) var partial = ""                 // what is being said right now
    @Published private(set) var segments: [Segment] = []     // finished sentences (continuous mode)
    @Published private(set) var level: CGFloat = 0           // 0...1 mic loudness, for the waveform
    @Published private(set) var listening = false
    @Published private(set) var route = "iPhone mic"
    @Published private(set) var airpods = false
    @Published private(set) var onDevice = false
    @Published var problem: String?

    /// Command mode: the whole utterance once. Continuous mode: each finished sentence.
    var onUtterance: ((String) -> Void)?
    /// ORBIT 3.0 ears: the mic level in dBFS for every buffer, on the audio thread (Talk Meter, cutting in on Rose).
    var onDecibels: ((Float) -> Void)?
    /// ORBIT 3.0 ears: how long a pause ends a sentence in continuous mode, from what was said so far (TurnTiming).
    var endDelay: ((String) -> TimeInterval)?
    /// ORBIT 3.0 Whisper: the iPhone's own mic hears the room while the AirPods only play (set before start).
    var roomMic = false

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var token = UUID()
    private var silence: Timer?
    private var keepAlive: Timer?
    private var continuous = false
    private var muted = false
    private var retries = 0
    private var hints: [String] = []
    private var taskStarted = Date()
    private var failures = 0

    override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(engineChanged), name: .AVAudioEngineConfigurationChange, object: nil)
        updateRoute()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Asks for speech + microphone permission (once); `done(true)` on the main thread when both are granted.
    static func authorize(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                DispatchQueue.main.async { done(false) }
                return
            }
            AVAudioApplication.requestRecordPermission { ok in
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    /// Start listening. `hints` are words the recognizer should expect (names, "scan", product words).
    func start(continuous: Bool, hints: [String] = []) {
        self.continuous = continuous
        self.hints = hints
        problem = nil
        LiveSpeech.authorize { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.problem = "Microphone or speech recognition is off for ORBIT. Turn both on in Settings > ORBIT."
                return
            }
            self.begin()
        }
    }

    /// Stop listening (keeps the finished segments).
    func stop() {
        silence?.invalidate()
        keepAlive?.invalidate()
        token = UUID()
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        stopEngine()
        if listening { SoundFX.shared.release() }
        listening = false
        level = 0
        partial = ""
    }

    /// While ORBIT itself talks: stop feeding the recognizer so it never transcribes its own voice.
    func mute(_ on: Bool) {
        guard muted != on else { return }
        muted = on
        if !on && listening { newTask() }        // a fresh task drops anything half-heard while muted
    }

    func clear() {
        segments.removeAll()
        partial = ""
    }

    /// The last `seconds` of the conversation (finished sentences plus what is being said now).
    func transcript(lastSeconds seconds: TimeInterval) -> String {
        let cut = Date().addingTimeInterval(-seconds)
        var lines = segments.filter { $0.t >= cut }.map { $0.text }
        if !partial.isEmpty { lines.append(partial) }
        return lines.joined(separator: "\n")
    }

    // MARK: engine

    private func begin() {
        stopEngine()
        SoundFX.shared.holdForMic()
        let s = AVAudioSession.sharedInstance()
        do {
            let room: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP, .duckOthers]
            let ears: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth, .duckOthers]
            try s.setCategory(.playAndRecord, mode: .spokenAudio, options: roomMic ? room : ears)
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let mic = roomMic ? s.availableInputs?.first(where: { $0.portType == .builtInMic }) : nil
            try? s.setPreferredInput(mic)
        } catch {
            retries += 1
            if retries <= 3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.begin() }
            } else {
                retries = 0
                SoundFX.shared.release()
                problem = "Another app has the microphone (orange dot). Close it and try again."
            }
            return
        }
        updateRoute()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // While iOS switches audio routes the mic can report a 0 Hz format; installing a tap then would crash.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            retries += 1
            engine = AVAudioEngine()
            if retries <= 4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.begin() }
            } else {
                retries = 0
                SoundFX.shared.release()
                problem = "Couldn't start the microphone. Try again."
            }
            return
        }
        retries = 0
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            guard let self else { return }
            if !self.muted { self.request?.append(buf) }
            guard let ch = buf.floatChannelData?[0] else { return }
            let n = Int(buf.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += ch[i] * ch[i] }
            let rms = sqrt(sum / Float(max(n, 1)))
            self.onDecibels?(20 * log10(max(rms, 0.000_000_1)))
            let v = min(1, CGFloat(rms) * 12)
            DispatchQueue.main.async { self.level = self.level * 0.6 + v * 0.4 }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            SoundFX.shared.release()
            problem = "Couldn't start the microphone. Try again."
            return
        }
        listening = true
        newTask()
        keepAlive?.invalidate()
        keepAlive = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.checkAge() }
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    private func newTask() {
        guard let rec = recognizer, rec.isAvailable else {
            stop()
            problem = "Speech recognition isn't available right now (it needs a moment after a restart, or a connection)."
            return
        }
        let mine = UUID()
        token = mine
        task?.cancel()
        request?.endAudio()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if !hints.isEmpty { req.contextualStrings = hints }
        if rec.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true          // faster and private
            onDevice = true
        } else {
            onDevice = false
        }
        request = req
        taskStarted = Date()
        partial = ""
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async { self?.handle(result, error, mine) }
        }
        if !continuous { arm(8) }                            // nothing said at all: close after 8 s
    }

    private func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?, _ mine: UUID) {
        guard mine == token, listening else { return }
        if let r = result {
            failures = 0
            let text = r.bestTranscription.formattedString
            partial = text
            if r.isFinal { finish(text) } else { arm(continuous ? (endDelay?(text) ?? 1.6) : 1.25) }
        } else if error != nil {
            failures += 1
            if !partial.isEmpty { finish(partial) }
            else if continuous && failures < 6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self, self.listening, self.token == mine else { return }
                    self.newTask()
                }
            } else {
                stop()
                if failures >= 6 { problem = "Speech recognition keeps stopping. Tap the mic to try again." }
            }
        }
    }

    private func arm(_ secs: TimeInterval) {
        silence?.invalidate()
        silence = Timer.scheduledTimer(withTimeInterval: secs, repeats: false) { [weak self] _ in
            guard let self, self.listening else { return }
            if !self.partial.isEmpty { self.finish(self.partial) }
            else if !self.continuous { self.stop() }
        }
    }

    private func finish(_ text: String) {
        silence?.invalidate()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partial = ""
        if continuous {
            if !t.isEmpty {
                segments.append(Segment(t: Date(), text: t))
                if segments.count > 400 { segments.removeFirst(100) }
                onUtterance?(t)
            }
            newTask()
        } else {
            stop()
            if !t.isEmpty { onUtterance?(t) }
        }
    }

    /// Recognition tasks have a time limit: roll over to a fresh one before Apple ends it.
    private func checkAge() {
        guard listening, continuous, Date().timeIntervalSince(taskStarted) > 50 else { return }
        if partial.isEmpty { newTask() } else { finish(partial) }
    }

    @objc private func routeChanged(_ n: Notification) {
        DispatchQueue.main.async { self.updateRoute() }
    }

    @objc private func engineChanged(_ n: Notification) {
        guard (n.object as? AVAudioEngine) === engine else { return }
        DispatchQueue.main.async {
            guard self.listening else { return }
            // AirPods connected or left mid-session: the mic format changed, so rebuild the engine on the new route
            let keep = self.segments
            self.stop()
            self.engine = AVAudioEngine()
            self.segments = keep
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.begin() }
        }
    }

    private func updateRoute() {
        let r = AVAudioSession.sharedInstance().currentRoute
        let input = r.inputs.first
        let out = r.outputs.first
        let bt: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE]
        airpods = bt.contains(input?.portType ?? .builtInMic) || bt.contains(out?.portType ?? .builtInSpeaker)
        if let i = input {
            route = i.portType == .builtInMic ? "iPhone mic" : i.portName
        } else {
            route = "No microphone"
        }
    }
}

/// ORBIT speaking: Rose's own voice from the PC when it's reachable, the iPhone voice otherwise.
final class OrbitVoice: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = OrbitVoice()

    @Published private(set) var speaking = false
    /// Lets a listening screen mute its mic while ORBIT talks.
    var onSpeaking: ((Bool) -> Void)?

    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()
    private var token = UUID()

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "orbitSpeak") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "orbitSpeak") }
    }

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Say a short line. `rose: false` skips the PC (instant, iPhone voice) for tiny confirmations.
    func say(_ text: String, rose: Bool = true) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.enabled, !t.isEmpty else { return }
        stop()
        let mine = UUID()
        token = mine
        setSpeaking(true)
        Task { [weak self] in
            let mp3: Data? = rose ? await RoseAPI.voice(String(t.prefix(600))) : nil
            await MainActor.run {
                guard let self, self.token == mine else { return }
                self.play(mp3, t)
            }
        }
    }

    func stop() {
        token = UUID()
        player?.stop()
        player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        setSpeaking(false)
    }

    private func play(_ mp3: Data?, _ text: String) {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playAndRecord {         // never break a live microphone session
            try? s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        }
        try? s.setActive(true)
        if let mp3, let p = try? AVAudioPlayer(data: mp3) {
            p.delegate = self
            player = p
            p.play()
            return
        }
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.52
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.speak(u)
    }

    private func setSpeaking(_ v: Bool) {
        guard speaking != v else { return }
        speaking = v
        onSpeaking?(v)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { self.setSpeaking(false) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.setSpeaking(false) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.setSpeaking(false) }
    }
}
