import AVFoundation
import UIKit
import Speech
import SwiftUI

/// Hands-free Rose: opens listening, stops when you stop talking, answers out loud in Rose's own voice.
/// Bound to the Action Button through the "Talk to Rose" shortcut.
final class VoiceSession: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    enum Phase: Equatable { case idle, listening, thinking, speaking, error(String) }

    @Published var phase: Phase = .idle
    @Published var heard = ""
    @Published var answer = ""
    @Published var level: CGFloat = 0

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Timer?
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()
    private var finished = false
    private var closed = false
    private var speakToken = UUID()
    private var sendToken = UUID()             // hush() voids a reply that's still on its way
    private var chunks: [Task<Data?, Never>] = []   // her reply's voice, one sentence group per task, fetched in parallel
    private var chunkIndex = 0
    private var micRetries = 0
    private var fmtRetries = 0                  // mic format not ready yet (route switching)
    private var meter: Timer?
    private var newTurn = false
    var handsFree = true                       // typed requests: no auto-listen afterwards

    override init() {
        super.init()
        synth.delegate = self
    }

    private var prompt: String?

    func start(prompt: String? = nil) {
        self.prompt = prompt
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.phase = .error("Allow Speech Recognition for Rose in Settings.")
                    return
                }
                AVAudioApplication.requestRecordPermission { ok in
                    DispatchQueue.main.async {
                        if !ok {
                            self.phase = .error("Allow the microphone for Rose in Settings.")
                        } else if let p = self.prompt {
                            self.prompt = nil
                            self.send(p)                    // a mission chip: straight to work, no greeting
                        } else {
                            self.greet()
                        }
                    }
                }
            }
        }
    }

    /// "Yes, boss?" then listening, like answering a call.
    func greet() {
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .spokenAudio,
                                                         options: [.defaultToSpeaker, .allowBluetooth])
        try? AVAudioSession.sharedInstance().setActive(true)
        phase = .thinking
        let tok = UUID()
        sendToken = tok
        Task {
            let d = await RoseAPI.greeting()
            await MainActor.run { if self.sendToken == tok { self.speak("Yes, boss?", d, greeting: true) } }
        }
    }

    func listen() {
        stopAudio()
        SoundFX.shared.holdForMic()                    // effects engine steps aside so the mic can start
        finished = false                               // her last answer stays on screen while she listens
        newTurn = true
        let s = AVAudioSession.sharedInstance()
        NotificationCenter.default.post(name: .roseVoiceNeedsMic, object: nil)   // the web page lets go of the mic
        try? s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
        if (try? s.setActive(true, options: .notifyOthersOnDeactivation)) == nil {
            micRetries += 1
            if micRetries <= 3 {                       // the page / a call may need a moment to release it
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.listen() }
            } else {
                // usually a call or Snapchat/Instagram holding it (the orange dot): say what to do, not just what broke
                SoundFX.shared.release()
                phase = .error("Another app has the mic (orange dot). Close it, or type to Rose instead.")
            }
            return
        }
        micRetries = 0
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if recognizer?.supportsOnDeviceRecognition == true { req.requiresOnDeviceRecognition = true }   // faster, private
        request = req
        // No microphone route at all (a simulator without audio input, a disconnected headset): starting the engine
        // would abort the app inside AudioToolbox instead of throwing. Say so instead.
        guard AVAudioSession.sharedInstance().isInputAvailable else {
            SoundFX.shared.release()
            phase = .error("No microphone is available right now. Type to Rose instead.")
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // The mic can report a 0 Hz / 0-channel format for a moment while iOS switches audio routes; installing a tap
        // then throws an Objective-C exception (the app would crash). Retry shortly instead.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fmtRetries += 1
            engine.stop()
            engine = AVAudioEngine()                   // a fresh engine reads the mic format after the route switch
            if fmtRetries <= 4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.listen() }
            } else {
                fmtRetries = 0
                SoundFX.shared.release()
                phase = .error("Couldn't start the microphone. Tap Talk to try again, or type to Rose.")
            }
            return
        }
        fmtRetries = 0
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            self?.request?.append(buf)
            guard let ch = buf.floatChannelData?[0] else { return }
            var sum: Float = 0
            let n = Int(buf.frameLength)
            for i in 0..<n { sum += ch[i] * ch[i] }
            let rms = sqrt(sum / Float(max(n, 1)))
            DispatchQueue.main.async { self?.level = min(1, CGFloat(rms) * 12) }
        }
        engine.prepare()
        do { try engine.start() } catch {
            SoundFX.shared.release()
            phase = .error("Couldn't start the microphone.")
            return
        }
        phase = .listening
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let r = result {
                    if self.newTurn { self.newTurn = false; self.answer = "" }   // you started a new question
                    self.heard = r.bestTranscription.formattedString
                    self.armSilence(r.isFinal ? 0.1 : 1.4)
                } else if error != nil, self.heard.isEmpty, self.phase == .listening {
                    self.armSilence(0.1)
                }
            }
        }
        armSilence(7)                                  // nothing said at all: give up after 7 s
    }

    private func armSilence(_ secs: TimeInterval) {
        silence?.invalidate()
        silence = Timer.scheduledTimer(withTimeInterval: secs, repeats: false) { [weak self] _ in self?.done() }
    }

    /// Stop listening and send what was heard.
    func done() {
        guard !finished else { return }
        SoundFX.shared.release()
        SoundFX.shared.play(.chimeDown, volume: 0.6)
        finished = true
        silence?.invalidate()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        level = 0
        let text = newTurn ? "" : heard.trimmingCharacters(in: .whitespacesAndNewlines)   // silence: nothing new to send
        guard !text.isEmpty else {
            phase = .idle
            return
        }
        send(text)
    }

    func send(_ text: String) {
        heard = text
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .spokenAudio,
                                                         options: [.defaultToSpeaker, .allowBluetooth])
        try? AVAudioSession.sharedInstance().setActive(true)
        phase = .thinking
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let tok = UUID()
        sendToken = tok
        Task {
            let reply = await RoseAPI.say(text, wait: 12)
            // Her real voice takes ~3 s per sentence on the PC (15 s+ for a paragraph, which used to time out and fall
            // back to the robot voice). So: split into sentence groups, fetch them all at once, play the first the
            // moment it's ready while the rest finish behind it. A slow piece is retried, never swapped for the robot.
            let fetches = Self.voiceChunks(reply).map { part in
                Task<Data?, Never> {
                    if let d = await RoseAPI.voice(part) { return d }
                    return await RoseAPI.voice(part)
                }
            }
            await MainActor.run {
                if self.sendToken == tok { self.speakChunks(reply, fetches) } else { fetches.forEach { $0.cancel() } }
            }
        }
    }

    /// Sentence groups for the voice: a short first piece (so she starts fast), then ~220-character groups.
    static func voiceChunks(_ text: String) -> [String] {
        var sentences: [String] = []
        var cur = ""
        for ch in text.prefix(1800) {
            cur.append(ch)
            if ".!?".contains(ch) {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { sentences.append(t) }
                cur = ""
            }
        }
        let tail = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }
        var out: [String] = []
        var group = ""
        for (i, sn) in sentences.enumerated() {
            let limit = out.isEmpty ? 90 : 220          // first piece short: her first word comes sooner
            if group.isEmpty {
                group = sn
            } else if group.count + sn.count + 1 <= limit {
                group += " " + sn
            } else {
                out.append(group)
                group = sn
            }
            if i == 0 && out.isEmpty && group.count >= 40 { out.append(group); group = "" }
        }
        if !group.isEmpty { out.append(group) }
        return out.isEmpty ? [String(text.prefix(300))] : out
    }

    private func speakChunks(_ text: String, _ fetches: [Task<Data?, Never>]) {
        answer = text
        SoundFX.shared.play(.bell, volume: 0.35)
        phase = .speaking
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let token = UUID()
        speakToken = token
        chunks.forEach { $0.cancel() }
        chunks = fetches
        chunkIndex = 0
        playChunk(0, token)
    }

    private func playChunk(_ i: Int, _ token: UUID) {
        guard speakToken == token, phase == .speaking, !closed else { return }
        guard i < chunks.count else { chunks = []; spokeDone(); return }
        chunkIndex = i
        let fetch = chunks[i]
        Task {
            let d = await fetch.value
            await MainActor.run {
                guard self.speakToken == token, self.phase == .speaking, self.chunkIndex == i else { return }
                guard let d, let p = try? AVAudioPlayer(data: d) else { self.nextChunk(after: i, token); return }   // skip a dead piece, never the robot
                p.isMeteringEnabled = true
                p.delegate = self
                self.player = p
                p.play()
                self.startMeter()
                // don't trust the finished callback alone
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, p.duration) + 0.5) { [weak self] in
                    self?.nextChunk(after: i, token)
                }
            }
        }
    }

    private func nextChunk(after i: Int, _ token: UUID) {
        guard speakToken == token, chunkIndex == i, phase == .speaking else { return }
        if let pl = player, pl.isPlaying { return }        // still talking: the delegate or the timer will come back
        playChunk(i + 1, token)
    }

    private func startMeter() {
        meter?.invalidate()
        meter = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] t in
            guard let self, let pl = self.player, pl.isPlaying, self.phase == .speaking else {
                if self?.player?.isPlaying != true { self?.level = 0 }
                if self?.phase != .speaking { t.invalidate() }
                return
            }
            pl.updateMeters()
            let db = pl.averagePower(forChannel: 0)          // her voice drives the orb
            self.level = CGFloat(max(0, min(1, (db + 42) / 42)))
        }
    }

    private func speak(_ text: String, _ mp3: Data?, greeting: Bool = false) {
        chunks = []
        if !greeting { answer = text; SoundFX.shared.play(.bell, volume: 0.35) }
        phase = .speaking
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let token = UUID()
        speakToken = token
        var secs: Double
        if let mp3, let p = try? AVAudioPlayer(data: mp3) {
            p.isMeteringEnabled = true
            p.play()
            player = p
            p.delegate = self
            secs = p.duration
            meter?.invalidate()
            meter = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] t in
                guard let self, let pl = self.player, pl.isPlaying, self.phase == .speaking else {
                    t.invalidate()
                    self?.level = 0
                    return
                }
                pl.updateMeters()
                let db = pl.averagePower(forChannel: 0)          // her voice drives the orb
                self.level = CGFloat(max(0, min(1, (db + 42) / 42)))
            }
        } else {
            secs = 0.6                                   // her voice didn't load: the words are on screen, no robot voice
        }
        // don't trust the "finished" callbacks alone: move on when the audio should be over
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.6, secs) + 0.35) { [weak self] in
            if self?.speakToken == token { self?.spokeDone() }
        }
    }

    /// Like a real conversation: when Rose finishes talking she listens again (7 s of silence ends it).
    private func spokeDone() {
        guard phase == .speaking, !closed else { return }
        phase = .thinking
        Task {
            await InboxStore.shared.refresh()            // runs any phone action Rose just queued (opens it)
            await MainActor.run {
                guard self.phase == .thinking else { return }      // hushed meanwhile: stay quiet
                // UI-test runs (simulator crawl) never auto-listen: the simulator's audio unit times out switching from
                // speech back to recording and aborts the app (crash report 2026-12-02, AURemoteIO::Start RPC timeout).
                if Date().timeIntervalSince1970 - InboxStore.shared.lastActionAt < 3 || !self.handsFree
                    || UserDefaults.standard.bool(forKey: "orbitUITest") {
                    self.phase = .idle                     // we left for Messages/Maps/etc: don't listen
                } else {
                    self.listen()
                }
            }
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            if self.chunks.isEmpty { self.spokeDone() } else { self.nextChunk(after: self.chunkIndex, self.speakToken) }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.spokeDone() }
    }

    func stopAudio() {
        player?.stop()
        synth.stopSpeaking(at: .immediate)
    }

    /// Stop Rose right now: her voice cuts off, any reply still on its way is dropped, and she doesn't start listening.
    func hush() {
        SoundFX.shared.release()
        chunks.forEach { $0.cancel() }
        chunks = []
        sendToken = UUID()
        speakToken = UUID()
        meter?.invalidate()
        stopAudio()
        level = 0
        phase = .idle
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        SoundFX.shared.play(.stop)
    }

    /// Undo cancel(): a typed request or follow-up chip continues the same conversation.
    func reopen() {
        closed = false
    }

    func cancel() {
        SoundFX.shared.release()
        closed = true
        finished = true
        silence?.invalidate()
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        task?.cancel()
        stopAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct VoiceView: View {
    var prompt: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var s = VoiceSession()

    @State private var typing = false
    @State private var typed = ""
    @FocusState private var fieldFocus: Bool

    var body: some View {
        ZStack {
            // ORBIT 2.0: Rose's listening chamber, a 60 fps Blender loop (art/orbit_render.py --hero voice): an
            // obsidian pedestal under the beam, chrome orbit rings around the spot where her orb floats, the
            // planet's lit edge below. Her orb itself is drawn here, so it can answer her voice.
            ChromeBackground(video: "voice_bg", parallax: 8)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                topBar
                stateHeader
                    .padding(.top, hasAnswer ? 0 : 14)
                wave
                orb
                    .frame(height: hasAnswer ? 112 : 236)
                StatusLine(text: status, shimmer: s.phase == .thinking)
                answerPanel
                if hasAnswer && s.phase != .thinking && s.phase != .speaking { followUps }
                bottomBar
            }
            .padding(.horizontal, 22).padding(.bottom, 10)
        }
        .background(Color.holoVoid.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: hasAnswer)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: typing)
        .onAppear { s.start(prompt: prompt) }
        .onDisappear { s.cancel() }
    }

    private var hasAnswer: Bool { !s.answer.isEmpty }

    /// The stage follows Rose: her voice level while she listens or talks, 0.6 while she thinks.
    private var stageEnergy: CGFloat {
        switch s.phase {
        case .listening, .speaking: return max(0.2, min(1, s.level))
        case .thinking: return 0.6
        case .idle: return 0.15
        case .error: return 0.08
        }
    }

    private var stageTint: Color {
        switch s.phase {
        case .listening: return .holoBlue
        case .thinking: return .holoMagenta
        case .speaking: return .holoLilac
        case .idle: return .holoViolet
        case .error: return .orbitHot
        }
    }

    private var stateTitle: String {
        switch s.phase {
        case .listening: return "Listening\u{2026}"
        case .thinking: return "Thinking\u{2026}"
        case .speaking: return "Speaking"
        case .idle, .error: return "Rose"
        }
    }

    private var topBar: some View {
        let dot: Color = s.phase == .listening ? Color.red : Color.holoLilac
        return HStack {
            HStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [dot.opacity(0.55), dot.opacity(0.0)], center: .center,
                                             startRadius: 1, endRadius: 8))
                        .frame(width: 16, height: 16)
                    Circle().fill(dot).frame(width: 7, height: 7)
                }
                HoloLabel("ROSE", tint: .holoIce)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .holoGlass(17, tint: .holoViolet)
            .accessibilityElement(children: .combine)
            Spacer()
            CoreCloseButton {
                s.cancel()
                dismiss()
            }
        }
    }

    /// "Listening…" in the thin ice-to-violet display type.
    private var stateHeader: some View {
        HoloTitle(stateTitle, size: hasAnswer ? 24 : 32)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }

    /// The wide waveform while Rose listens (the only timeline on this screen); a still light line otherwise.
    @ViewBuilder
    private var wave: some View {
        let h: CGFloat = hasAnswer ? 36 : 64
        if s.phase == .listening {
            HoloWaveform(level: s.level, tint: .holoIce, bars: 60)
                .frame(maxWidth: .infinity)
                .frame(height: h)
                .transition(.opacity)
        } else {
            let line = LinearGradient(colors: [Color.holoIce.opacity(0.0), stageTint.opacity(0.75),
                                               Color.white.opacity(0.85), stageTint.opacity(0.75),
                                               Color.holoIce.opacity(0.0)],
                                      startPoint: .leading, endPoint: .trailing)
            Capsule()
                .fill(line)
                .frame(height: 1.5)
                .frame(maxWidth: .infinity)
                .frame(height: h)
                .accessibilityHidden(true)
        }
    }

    private var followUps: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                followUp("Do it", "checkmark", "Yes boss, go ahead and do it.")
                followUp("Tell me more", "text.magnifyingglass", "Tell me more about that, still short.")
                followUp("Put it in my inbox", "tray.and.arrow.down", "Put that in my Rose inbox so I can act on it later.")
                followUp("Text it to me", "message", "Write that up as a short text I can send, in my inbox.")
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func followUp(_ t: String, _ icon: String, _ say: String) -> some View {
        Button {
            Haptics.select()
            s.cancel()
            s.reopen()
            s.send(say)
        } label: {
            Label(t, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(Color.holoIce)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .coreHoloCapsule(.holoLilac, lit: false)
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if typing {
                TextField("Ask Rose anything…", text: $typed, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($fieldFocus)
                    .submitLabel(.send)
                    .onSubmit(sendTyped)
                    .foregroundStyle(Color.white)
                    .tint(Color.holoLilac)
                    .padding(.horizontal, 16).padding(.vertical, 13)
                    .holoGlass(22, tint: .holoViolet)
                Button(action: sendTyped) {
                    VoiceGlassCircle(icon: "arrow.up", tint: .holoLilac, size: 48, lit: true)
                }
                .buttonStyle(PressScale())
                .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send")
            } else {
                Button(action: tapMain) {
                    Label(mainTitle, systemImage: mainIcon)
                        .font(.headline).foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                        .holoLiquid(28, tint: stageTint)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScale())
            }
            Button {
                Haptics.select()
                typing.toggle()
                s.handsFree = !typing
                if typing { s.cancel(); s.reopen(); fieldFocus = true } else { fieldFocus = false }
            } label: {
                VoiceGlassCircle(icon: typing ? "mic.fill" : "keyboard", tint: .holoViolet, size: 52, lit: false)
            }
            .buttonStyle(PressScale())
            .accessibilityLabel(typing ? "Talk instead" : "Type instead")
        }
    }

    private func sendTyped() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        typed = ""
        fieldFocus = false
        Haptics.tap()
        s.reopen()
        s.send(t)
    }

    /// What Rose heard and what she answered, on a pane of liquid glass that hugs the text and scrolls when long.
    @ViewBuilder
    private var answerPanel: some View {
        if s.heard.isEmpty && s.answer.isEmpty {
            Spacer(minLength: 0)
        } else {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    if !s.heard.isEmpty {
                        Text("\u{201C}\(s.heard)\u{201D}")
                            .font(.callout).foregroundStyle(Color.holoIce.opacity(0.68))
                            .multilineTextAlignment(.center)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if !s.answer.isEmpty {
                        RevealText(text: s.answer)
                            .font(.system(size: 22, weight: .regular, design: .serif))
                            .foregroundStyle(Color.holoIce)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(Color.holoVoid.opacity(0.45), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .holoLiquid(24, tint: .holoViolet)
                .padding(.vertical, 2)
            }
            .transition(.opacity)
        }
    }

    /// The big mic: a crystal glass orb standing on the 3D pedestal. Tap it to talk, finish or stop Rose.
    private var orb: some View {
        let d: CGFloat = hasAnswer ? 78 : 124
        let live: Bool = s.phase == .listening || s.phase == .speaking
        let lvl: CGFloat = live && !reduceMotion ? min(1, max(0, s.level)) : 0
        let haloTop: Double = 0.34 + 0.34 * Double(lvl)
        let halo = RadialGradient(colors: [stageTint.opacity(haloTop), stageTint.opacity(0.0)],
                                  center: .center, startRadius: d * 0.3, endRadius: d * 0.98)
        let icon = LinearGradient(colors: [Color.white, Color.holoIce, stageTint], startPoint: .top, endPoint: .bottom)
        return ZStack {
            Circle()
                .fill(halo)
                .frame(width: d * 2, height: d * 2)
            Circle()
                .strokeBorder(Holo.rim, lineWidth: 0.8)
                .frame(width: d * 1.24, height: d * 1.24)
                .opacity(0.32 + 0.5 * Double(lvl))
                .scaleEffect(1 + 0.1 * lvl)
            // a crystal ball lit from inside: the state's light pooled low, deep black at the edges
            Circle()
                .fill(RadialGradient(colors: [stageTint.opacity(0.55 + 0.35 * Double(lvl)),
                                              Color(red: 0.10, green: 0.13, blue: 0.30),
                                              Color(red: 0.02, green: 0.025, blue: 0.05), Color.black],
                                     center: UnitPoint(x: 0.5, y: 0.66), startRadius: 0, endRadius: d * 0.58))
                .frame(width: d, height: d)
            Circle()
                .fill(LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.0)],
                                     startPoint: .top, endPoint: .center))
                .frame(width: d, height: d)
            Circle()
                .strokeBorder(Holo.rim, lineWidth: 1.1)
                .frame(width: d, height: d)
            Circle()
                .trim(from: 0.58, to: 0.86)
                .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: d * 0.84, height: d * 0.84)
            Image(systemName: orbIcon)
                .font(.system(size: d * 0.32, weight: .medium))
                .foregroundStyle(icon)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Circle())
        .onTapGesture { tapMain() }
        .accessibilityElement()
        .accessibilityLabel(s.phase == .speaking || s.phase == .thinking ? "Stop Rose" : "Talk to Rose")
        .accessibilityAddTraits(.isButton)
        .animation(.easeOut(duration: 0.08), value: s.level)
    }

    private var orbIcon: String {
        switch s.phase {
        case .speaking, .thinking: return "stop.fill"
        default: return "mic.fill"
        }
    }

    private var status: String {
        switch s.phase {
        case .idle: return s.answer.isEmpty ? "Tap to talk" : "Tap to ask again"
        case .listening: return "Listening"
        case .thinking: return "Rose is on it"
        case .speaking: return "Tap Rose to stop"
        case .error(let e): return e
        }
    }

    private var mainTitle: String {
        switch s.phase {
        case .listening: return "Done"
        case .speaking: return "Stop"
        case .thinking: return "Stop"
        default: return "Talk"
        }
    }

    private var mainIcon: String {
        switch s.phase {
        case .listening: return "checkmark"
        case .speaking, .thinking: return "stop.fill"
        default: return "mic.fill"
        }
    }

    private func tapMain() {
        switch s.phase {
        case .listening: s.done()
        case .speaking, .thinking: s.hush()
        default: s.listen()
        }
    }
}

/// A round crystal button face for Rose's voice bar (halo, glass body, rim, specular arc). Purely visual: the
/// Button around it owns the action, the haptic and the accessibility label.
struct VoiceGlassCircle: View {
    let icon: String
    var tint: Color = .holoViolet
    var size: CGFloat = 52
    var lit = false

    var body: some View {
        let haloTop: Double = lit ? 0.45 : 0.22
        let halo = RadialGradient(colors: [tint.opacity(haloTop), tint.opacity(0.0)], center: .center,
                                  startRadius: size * 0.3, endRadius: size * 0.8)
        return ZStack {
            Circle().fill(halo).frame(width: size * 1.5, height: size * 1.5)
            Circle().fill(Holo.orbFill(tint, active: lit))
            Circle().strokeBorder(Holo.rim, lineWidth: 0.9)
            Circle()
                .trim(from: 0.58, to: 0.86)
                .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .padding(size * 0.09)
            Image(systemName: icon)
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(Color.holoIce)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}

extension Notification.Name {
    static let roseVoiceNeedsMic = Notification.Name("roseVoiceNeedsMic")
}


/// Rose's words arrive one by one, like she's saying them.
struct RevealText: View {
    var text: String
    @State private var shown = 0
    @State private var timer: Timer?

    var body: some View {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        Text(words.prefix(shown).joined(separator: " "))
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.18), value: shown)
            .onAppear { run(words.count) }
            .onChange(of: text) { _, _ in shown = 0; run(text.split(separator: " ").count) }
            .onDisappear { timer?.invalidate() }
    }

    private func run(_ n: Int) {
        timer?.invalidate()
        let step = n > 80 ? 0.025 : 0.055
        timer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { t in
            if shown >= n { t.invalidate() } else { shown += 1 }
        }
    }
}

/// Status line in the HUD voice (tiny, tracked, monospaced lilac); a light sweeps across it while Rose works.
struct StatusLine: View {
    var text: String
    var shimmer: Bool
    @State private var x: CGFloat = -1

    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2.5)
            .foregroundStyle(Color.holoLilac)
            .multilineTextAlignment(.center)
            .overlay {
                if shimmer {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.4)
                            .offset(x: x * g.size.width)
                    }
                    .mask(Text(text.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2.5)
                        .multilineTextAlignment(.center))
                    .onAppear {
                        x = -0.4
                        withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { x = 1.0 }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: text)
    }
}
