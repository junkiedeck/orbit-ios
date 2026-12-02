import SwiftUI

// ORBIT 3.0 #1 Rose Live: a hands-free conversation with Rose. The user talks; a natural pause (shorter after a question,
// longer after "and" or "so") ends his turn; Claude's answer streams from the PC and Rose starts speaking at the end
// of the first sentence while the rest is still being written. Talking over her (with AirPods in) or tapping the orb
// cuts her off and she listens again. Backend: POST /api/orbit/live (server-sent events, jarvisx/orbit_live.py).

final class RoseLiveSession: ObservableObject {
    enum Phase { case idle, listening, thinking, speaking }

    struct Line: Identifiable, Equatable {
        let id = UUID()
        let me: Bool
        var text: String
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lines: [Line] = []
    @Published var problem: String?

    let ears = LiveSpeech()
    let voice = EarSpeaker()

    private var task: Task<Void, Never>?
    private var chunker = SentenceChunker()
    private var barge = BargeIn()
    private var history: [[String: String]] = []
    private var turn = UUID()

    func start() {
        guard phase == .idle else { return }
        problem = nil
        voice.useRose = EarSpeaker.roseVoice
        voice.onSpeaking = { [weak self] on in self?.speakingChanged(on) }
        ears.roomMic = false
        ears.endDelay = { TurnTiming.endDelay($0) }
        ears.onUtterance = { [weak self] text in self?.heard(text) }
        ears.onDecibels = { [weak self] db in
            DispatchQueue.main.async { self?.level(Double(db)) }
        }
        ears.start(continuous: true, hints: ["Rose", "ORBIT"])
        phase = .listening
        Haptics.tap()
    }

    func stop() {
        task?.cancel()
        task = nil
        turn = UUID()
        voice.stop()
        ears.stop()
        ears.onUtterance = nil
        ears.onDecibels = nil
        ears.endDelay = nil
        phase = .idle
    }

    /// Tapping the orb (or talking over her): Rose stops mid-sentence, the PC stops writing, and she listens.
    func interrupt() {
        guard phase == .thinking || phase == .speaking else { return }
        task?.cancel()
        task = nil
        turn = UUID()
        voice.stop()
        ears.mute(false)
        if let i = lines.indices.last, !lines[i].me, lines[i].text.isEmpty { lines.remove(at: i) }
        phase = .listening
        Haptics.select()
    }

    private func heard(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase != .idle, !t.isEmpty else { return }
        var question = t
        if phase == .thinking, let i = lines.lastIndex(where: { $0.me }), i == lines.count - 2,
           lines[lines.count - 1].text.isEmpty {
            // he kept going before Rose said a word: one longer question, asked again
            question = lines[i].text + " " + t
            task?.cancel()
            lines.removeLast()
            lines[i].text = question
        } else {
            if phase == .speaking { interrupt() }
            lines.append(Line(me: true, text: t))
        }
        ask(question)
    }

    private func ask(_ text: String) {
        task?.cancel()
        voice.stop()
        chunker = SentenceChunker()
        let mine = UUID()
        turn = mine
        phase = .thinking
        problem = nil
        lines.append(Line(me: false, text: ""))
        if lines.count > 60 { lines.removeFirst(lines.count - 60) }
        let past = history
        task = Task { [weak self] in
            do {
                let full = try await EarsAPI.live(text, history: past) { bit in self?.piece(bit, mine) }
                await MainActor.run { self?.done(text, full, mine) }
            } catch {
                if Task.isCancelled { return }
                let why = EarsAPI.message(error)
                await MainActor.run { self?.failed(why, mine) }
            }
        }
    }

    private func piece(_ s: String, _ mine: UUID) {
        guard turn == mine, let i = lines.indices.last, !lines[i].me else { return }
        lines[i].text += s
        for sentence in chunker.append(s) { voice.say(sentence) }
    }

    private func done(_ question: String, _ full: String, _ mine: UUID) {
        guard turn == mine else { return }
        for sentence in chunker.finish() { voice.say(sentence) }
        if let i = lines.indices.last, !lines[i].me, lines[i].text.isEmpty { lines[i].text = full }
        history.append(["q": question, "a": full])
        if history.count > 6 { history.removeFirst(history.count - 6) }
        task = nil
        if !voice.speaking { phase = .listening }
    }

    private func failed(_ why: String, _ mine: UUID) {
        guard turn == mine else { return }
        task = nil
        if let i = lines.indices.last, !lines[i].me, lines[i].text.isEmpty { lines.remove(at: i) }
        problem = why
        phase = .listening
        voice.say("I couldn't reach your PC.")
    }

    private func speakingChanged(_ on: Bool) {
        ears.mute(on)                      // never transcribe her own voice
        barge.reset()
        guard phase != .idle else { return }
        if on {
            phase = .speaking
        } else if phase == .speaking {
            phase = task == nil ? .listening : .thinking
        }
    }

    /// With AirPods in, the user's voice is far louder than Rose's leaking back: talking over her cuts her off.
    private func level(_ db: Double) {
        guard phase != .idle else { return }
        let speaking = phase == .speaking && ears.airpods
        if barge.level(db, t: EarsClock.now, speaking: speaking) { interrupt() }
    }
}

struct RoseLiveView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var live = RoseLiveSession()
    @AppStorage("earsRoseVoice") private var roseVoice = false

    var body: some View {
        ZStack {
            EarsBackdrop()
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Rose Live", title: "Just talk") { close() }
                orb
                EarsLevel(ears: live.ears, height: 36)
                EarsPartial(ears: live.ears)
                transcript
                if let p = live.problem { EarsNote(text: p, warn: true) }
                EarsMicProblem(ears: live.ears)
                controls
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .onDisappear { live.stop() }
    }

    private var status: String {
        switch live.phase {
        case .idle: return "Tap Start, then talk like you would to a person."
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        case .speaking: return "Talking. Tap to cut in."
        }
    }

    private var orb: some View {
        let label: String = live.phase == .speaking || live.phase == .thinking ? "Stop Rose and talk" : status
        return Button {
            if live.phase == .idle { live.start() } else { live.interrupt() }
        } label: {
            VStack(spacing: 10) {
                ChromeOrb(size: live.phase == .speaking ? 104 : 88)
                    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: live.phase == .speaking)
                Text(status)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText2)
            }
            .frame(maxWidth: .infinity, minHeight: 150)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(live.lines) { l in
                        bubble(l).id(l.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: live.lines) { _, new in
                guard let last = new.last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func bubble(_ l: RoseLiveSession.Line) -> some View {
        HStack {
            if l.me { Spacer(minLength: 40) }
            Text(l.text.isEmpty ? "…" : l.text)
                .font(.system(size: 15))
                .foregroundStyle(l.me ? Color.chromeText : Color.chromeIce)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .chromeGlass(radius: 18)
            if !l.me { Spacer(minLength: 40) }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                EarsRouteChip(ears: live.ears)
                Spacer()
                Toggle(isOn: $roseVoice) {
                    Text("Rose's own voice")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                }
                .toggleStyle(.switch)
                .tint(Color.chromeIce)
                .fixedSize()
                .onChange(of: roseVoice) { _, v in live.voice.useRose = v }
            }
            if live.phase == .idle {
                EarsButton(title: "Start talking", icon: "waveform") { live.start() }
            } else {
                EarsButton(title: "End", icon: "stop.fill", tint: Color.chromeWarm) { live.stop() }
            }
        }
    }

    private func close() {
        live.stop()
        dismiss()
    }
}
