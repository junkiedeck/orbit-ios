import SwiftUI

// ORBIT 3.0 #31 Whisper: a walk-in or a meeting with Rose in your ear. The iPhone's own mic hears the room; the AirPods
// only play, so nobody else hears her. Every few seconds of new talk, the Co-Pilot coach (POST /api/orbit/coach) reads
// the last two minutes and Rose whispers at most twelve words: the owner's name, the answer to an objection, the price,
// or "Ask for the sale now." Oregon law: everyone in the conversation is told first, so it starts only after that box
// is ticked. Nothing is saved.

final class WhisperSession: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var asking = false
    @Published private(set) var cue: CoachResult?
    @Published private(set) var whispers: [String] = []
    @Published var problem: String?

    let ears = LiveSpeech()
    let voice = EarSpeaker()

    private var timer: Timer?
    private var fresh = false                 // new words since the last look
    private var lastAsk = 0.0
    private var goal = ""

    func start(goal: String) {
        guard !running else { return }
        self.goal = goal
        problem = nil
        cue = nil
        whispers = []
        voice.useRose = false
        voice.volume = 0.6
        voice.rate = 0.56
        voice.onSpeaking = { [weak self] on in self?.ears.mute(on) }
        ears.roomMic = true
        ears.endDelay = nil
        ears.onUtterance = { [weak self] _ in
            self?.fresh = true
            self?.maybeAsk(urgent: false)
        }
        ears.clear()
        ears.start(continuous: true)
        running = true
        lastAsk = EarsClock.now
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.maybeAsk(urgent: false) }
        Haptics.tap()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        guard running else { return }
        ears.stop()
        ears.onUtterance = nil
        ears.roomMic = false
        ears.clear()
        voice.stop()
        running = false
    }

    /// "What do I say?" right now, without waiting for the next look.
    func askNow() {
        fresh = true
        maybeAsk(urgent: true)
    }

    private func maybeAsk(urgent: Bool) {
        guard running, fresh, !asking else { return }
        guard urgent || EarsClock.now - lastAsk >= 8 else { return }
        let transcript = ears.transcript(lastSeconds: 120)
        guard transcript.count >= 20 else { return }
        fresh = false
        asking = true
        lastAsk = EarsClock.now
        let g = goal
        Task { [weak self] in
            do {
                let r = try await OrbitOS.coach(transcript: transcript, goal: g, ask: "next", consent: true)
                await MainActor.run { self?.coached(r) }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.asking = false
                    self?.problem = why
                }
            }
        }
    }

    private func coached(_ r: CoachResult) {
        asking = false
        guard running else { return }
        problem = nil
        cue = r
        let w = r.whisper.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, w != whispers.last else { return }
        whispers.append(w)
        if whispers.count > 12 { whispers.removeFirst(whispers.count - 12) }
        if ears.airpods { voice.say(w) }          // never out loud on the speaker
    }
}

struct WhisperView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var whisper = WhisperSession()
    @State private var told = false
    @State private var goal = "Book a website project"

    var body: some View {
        ZStack {
            EarsBackdrop()
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Whisper", title: whisper.running ? "Rose is listening" : "Rose in your ear") { close() }
                if whisper.running { live } else { setup }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .onDisappear { whisper.stop() }
    }

    // MARK: before

    private var setup: some View {
        let toldLabel: String = told ? "Everyone has been told. Tap to undo." : "Tap once everyone here knows Rose is listening"
        return VStack(alignment: .leading, spacing: 14) {
            EarsNote(text: "Put your AirPods in and the phone face up between you. The phone hears the room; only you hear Rose.")
            VStack(alignment: .leading, spacing: 6) {
                ChromeCaps("What you want from this")
                TextField("Goal", text: $goal)
                    .font(.system(size: 16))
                    .foregroundStyle(Color.chromeText)
                    .padding(12)
                    .chromeInset(radius: 14)
            }
            Button {
                Haptics.select()
                told.toggle()
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: told ? "checkmark.square.fill" : "square")
                        .font(.system(size: 20))
                        .foregroundStyle(told ? Color.chromeOnline : Color.chromeText2)
                    Text("Everyone here knows Rose is listening. Oregon law: tell them first, every time.")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .chromeGlass(radius: 18)
            }
            .buttonStyle(ChromePress())
            .accessibilityLabel(toldLabel)
            Spacer()
            EarsRouteChip(ears: whisper.ears)
            EarsButton(title: "Start", icon: "ear") { whisper.start(goal: goal) }
                .disabled(!told)
                .opacity(told ? 1 : 0.4)
        }
    }

    // MARK: during

    private var live: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                ChromeCaps(whisper.asking ? "Rose is thinking" : "Rose whispered")
                Text(whisper.whispers.last ?? "Listening. She'll speak up when it helps.")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(whisper.whispers.isEmpty ? Color.chromeText2 : Color.chromeIce)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 24)
            if let c = whisper.cue {
                VStack(alignment: .leading, spacing: 8) {
                    if !c.title.isEmpty { ChromeCaps(c.title) }
                    ForEach(c.lines.prefix(3)) { l in
                        Text("“" + l.text + "”")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.chromeText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !c.caution.isEmpty { EarsNote(text: c.caution, warn: true) }
                }
            }
            Spacer()
            EarsLevel(ears: whisper.ears, height: 30)
            EarsPartial(ears: whisper.ears)
            if let p = whisper.problem { EarsNote(text: p, warn: true) }
            EarsMicProblem(ears: whisper.ears)
            HStack(spacing: 10) {
                EarsButton(title: "What do I say?", icon: "questionmark.bubble") { whisper.askNow() }
                EarsButton(title: "End", icon: "stop.fill", tint: Color.chromeWarm) { whisper.stop() }
            }
        }
    }

    private func close() {
        whisper.stop()
        dismiss()
    }
}
