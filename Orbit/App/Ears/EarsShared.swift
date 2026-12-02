import AVFoundation
import CoreMotion
import SwiftUI
import UIKit

// ORBIT 3.0 phase 2, "in your ears": the parts Rose Live, the Swipe Deck, Halo, Talk Meter, Sparring Partner, Whisper
// and Call Wingman share. The decisions (head gestures, turn timing, Halo focus, talk stats) live in Ears/Core as pure
// Swift with unit tests; this file connects them to the AirPods, the speaker and Rose's PC.

/// One clock for every ears feature: seconds since the phone started, never jumps.
enum EarsClock {
    static var now: Double { ProcessInfo.processInfo.systemUptime }
}

// MARK: - AirPods head tracking

/// Head tracking from AirPods Pro, AirPods Max and AirPods (3rd generation and later): nods and shakes for the
/// Swipe Deck, the heading for Halo. Nothing is recorded; the motion only feeds the gesture detector.
final class HeadTracker: NSObject, ObservableObject, CMHeadphoneMotionManagerDelegate {
    @Published private(set) var connected = false
    @Published private(set) var running = false
    @Published private(set) var heading: Double = 0          // degrees, + = turned right (only when publishHeading)
    @Published var problem: String?

    var onGesture: ((HeadGesture) -> Void)?
    /// Every motion update: (heading in degrees, + = right; EarsClock time). On the main thread.
    var onHeading: ((Double, Double) -> Void)?
    /// Halo draws the heading; the deck doesn't, so it isn't redrawn 60 times a second.
    var publishHeading = false

    private let manager = CMHeadphoneMotionManager()
    private var detector = HeadGestureDetector()

    override init() {
        super.init()
        manager.delegate = self
    }

    var supported: Bool { manager.isDeviceMotionAvailable }

    func start() {
        guard !running else { return }
        problem = nil
        guard manager.isDeviceMotionAvailable else {
            problem = "Head gestures need AirPods Pro, AirPods Max or AirPods (3rd generation or later)."
            return
        }
        let status = CMHeadphoneMotionManager.authorizationStatus()
        if status == .denied || status == .restricted {
            problem = "Motion & Fitness is off for ORBIT. Turn it on in Settings > ORBIT to use head gestures."
            return
        }
        detector.reset()
        running = true
        manager.startDeviceMotionUpdates(to: OperationQueue.main) { [weak self] motion, error in
            guard let self else { return }
            guard let m = motion else {
                if error != nil {
                    self.manager.stopDeviceMotionUpdates()
                    self.running = false
                    self.connected = false
                    self.problem = "ORBIT can't read your AirPods' motion. Check Settings > ORBIT > Motion & Fitness."
                }
                return
            }
            if !self.connected { self.connected = true }
            let a = m.attitude
            let h: Double = -a.yaw * 180 / Double.pi          // Core Motion's yaw grows to the left
            let t: Double = EarsClock.now
            if self.publishHeading { self.heading = h }
            self.onHeading?(h, t)
            if let g = self.detector.add(t: t, pitch: a.pitch, yaw: a.yaw) { self.onGesture?(g) }
        }
    }

    func stop() {
        guard running else { return }
        manager.stopDeviceMotionUpdates()
        running = false
        connected = false
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { self.connected = true }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async {
            self.connected = false
            self.detector.reset()
        }
    }
}

// MARK: - Speaking into the ear

/// Says sentences one after another, as they arrive: the iPhone voice (instant, on the phone) or Rose's own voice
/// from the PC (each sentence fetched while the one before it plays). `stop()` cuts it off mid-word.
final class EarSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published private(set) var speaking = false
    /// Lets a listening screen mute its recognizer while this talks.
    var onSpeaking: ((Bool) -> Void)?

    var useRose = false
    var volume: Float = 1
    var rate: Float = 0.52
    var pitch: Float = 1

    /// Ears setting: Rose's own voice from the PC (slower to start) instead of the iPhone voice.
    static var roseVoice: Bool {
        get { UserDefaults.standard.bool(forKey: "earsRoseVoice") }
        set { UserDefaults.standard.set(newValue, forKey: "earsRoseVoice") }
    }

    private struct Item {
        let text: String
        let audio: Task<Data?, Never>?
    }

    private let synth = AVSpeechSynthesizer()
    private var items: [Item] = []
    private var busy = false
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?
    private var token = UUID()

    override init() {
        super.init()
        synth.delegate = self
    }

    func say(_ text: String) {
        let t = SentenceChunker.speakable(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let short = String(t.prefix(600))
        var audio: Task<Data?, Never>?
        if useRose { audio = Task { await RoseAPI.voice(short) } }      // fetched now, while earlier ones play
        items.append(Item(text: short, audio: audio))
        setSpeaking(true)
        if !busy { next() }
    }

    func stop() {
        token = UUID()
        for it in items { it.audio?.cancel() }
        items.removeAll()
        player?.stop()
        player = nil
        utterance = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        busy = false
        setSpeaking(false)
    }

    private func next() {
        guard !items.isEmpty else {
            busy = false
            setSpeaking(false)
            return
        }
        busy = true
        let it = items.removeFirst()
        prepareSession()
        guard let job = it.audio else {
            speakLocal(it.text)
            return
        }
        let mine = token
        Task { [weak self] in
            let mp3 = await job.value
            await MainActor.run {
                guard let self, self.token == mine else { return }
                self.play(mp3, it.text)
            }
        }
    }

    private func play(_ mp3: Data?, _ text: String) {
        if let mp3, let p = try? AVAudioPlayer(data: mp3) {
            p.delegate = self
            p.volume = volume
            player = p
            if p.play() { return }
            player = nil
        }
        speakLocal(text)                       // the PC voice didn't come: say it with the iPhone voice
    }

    private func speakLocal(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.rate = rate
        u.pitchMultiplier = pitch
        u.volume = volume
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance = u
        synth.speak(u)
    }

    /// Never breaks a live microphone session; with nothing listening, speak over (and duck) other audio.
    private func prepareSession() {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playAndRecord {
            try? s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        }
        try? s.setActive(true)
    }

    private func setSpeaking(_ v: Bool) {
        guard speaking != v else { return }
        speaking = v
        onSpeaking?(v)
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            guard p === self.player else { return }
            self.player = nil
            self.next()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard u === self.utterance else { return }
            self.utterance = nil
            self.next()
        }
    }
}

// MARK: - Rose's PC

enum EarsAPI {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// GET, or POST when `body` is given. A reply that carries only an error is thrown as that error.
    static func call(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 30) async throws -> [String: Any] {
        let d = try await RoseAPI.json(path, body: body, timeout: timeout)
        if !flag(d["ok"]), let e = d["error"] as? String, !e.isEmpty {
            throw Failure(message: e == "not found" ? "Rose's PC needs a restart to turn this on." : e)
        }
        return d
    }

    /// Rose Live: Claude's answer in pieces as it is written. `piece` runs on the main thread, in order.
    static func live(_ text: String, history: [[String: String]], piece: @escaping (String) -> Void) async throws -> String {
        let lines = try await RoseAPI.lines("/api/orbit/live", body: ["text": text, "history": history])
        var full = ""
        for try await line in lines {
            guard line.hasPrefix("data:") else { continue }
            let json = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard let data = json.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            if let e = o["error"] as? String, !e.isEmpty { throw Failure(message: e) }
            if let s = o["d"] as? String, !s.isEmpty {
                full += s
                DispatchQueue.main.async { piece(s) }
            }
            if o["done"] != nil {
                let t = str(o["text"])
                return t.isEmpty ? full : t
            }
        }
        if full.isEmpty { throw Failure(message: "Rose didn't answer. Try again.") }
        return full
    }

    static func message(_ e: Error) -> String {
        (e as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer. Try again."
    }

    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    static func num(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        return Double(str(v)) ?? 0
    }

    static func flag(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        return (v as? NSNumber)?.boolValue ?? false
    }

    static func strings(_ v: Any?) -> [String] {
        ((v as? [Any]) ?? []).map { str($0) }.filter { !$0.isEmpty }
    }
}

// MARK: - Shared look

/// The top of every ears screen: caps label, big title, close.
struct EarsHeader: View {
    let caps: String
    let title: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps(caps)
                Text(title)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close", action: close)
        }
        .padding(.top, 6)
    }
}

/// The dark world every ears screen sits on.
struct EarsBackdrop: View {
    var body: some View {
        ZStack {
            ChromeStill(name: "home_bg")
                .ignoresSafeArea()
            Color.black.opacity(0.64)
                .ignoresSafeArea()
        }
    }
}

/// A short line of help or a problem, in the screen's quiet text style.
struct EarsNote: View {
    let text: String
    var warn = false

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(warn ? Color.chromeWarm : Color.chromeText2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The microphone's own problem (permission off, another app has it), when there is one.
struct EarsMicProblem: View {
    @ObservedObject var ears: LiveSpeech

    var body: some View {
        if let p = ears.problem {
            EarsNote(text: p, warn: true)
        }
    }
}

/// Where the sound is going: "AirPods Pro" or "iPhone mic".
struct EarsRouteChip: View {
    @ObservedObject var ears: LiveSpeech

    var body: some View {
        ChromeChip(text: ears.route, dot: ears.airpods ? Color.chromeOnline : Color.chromeText3)
    }
}

/// The mic level as a live waveform.
struct EarsLevel: View {
    @ObservedObject var ears: LiveSpeech
    var height: CGFloat = 44

    var body: some View {
        ChromeWaveform(level: ears.listening ? ears.level : 0, bars: 48, running: ears.listening)
            .frame(height: height)
    }
}

/// What is being said right now, under the waveform.
struct EarsPartial: View {
    @ObservedObject var ears: LiveSpeech

    var body: some View {
        Text(ears.partial.isEmpty ? " " : ears.partial)
            .font(.system(size: 15))
            .foregroundStyle(Color.chromeText2)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A big glass action button (start, end, send).
struct EarsButton: View {
    let title: String
    let icon: String
    var tint: Color = .chromeIce
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 54)
            .chromeGlassCapsule()
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(title)
    }
}
