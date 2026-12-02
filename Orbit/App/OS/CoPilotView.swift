import AVFoundation
import SwiftUI
import UIKit

// MARK: - Conversation Co-Pilot: live cues for an in-person sales visit.
// Consent first, every session. Nothing is saved; "Log this visit" files a short summary, never the transcript.

struct CoPilotProspect {
    var name: String
    var category: String
    var notes: String
}

@MainActor
final class CoPilotModel: ObservableObject {
    @Published var cue: CoachResult?
    @Published var cueAsk = ""
    @Published var asking = false
    @Published var askStart: Date?
    @Published var error: String?
    @Published var picked: UUID?
    @Published var logging = false
    @Published var logLine: String?
    @Published var logOK = true
    var lastCueAt = Date()
    private var lastRequest: (ask: String, transcript: String, goal: String, prospect: [String: String], consent: Bool)?
    private var job: Task<Void, Never>?
    private var logJob: Task<Void, Never>?

    func coach(ask: String, transcript: String, goal: String, prospect: [String: String], consent: Bool) {
        guard !asking else { return }
        asking = true
        askStart = Date()
        error = nil
        lastCueAt = Date()
        lastRequest = (ask: ask, transcript: transcript, goal: goal, prospect: prospect, consent: consent)
        SoundFX.shared.play(.think, volume: 0.4)
        job = Task { [weak self] in
            do {
                let r = try await OrbitOS.coach(transcript: transcript, goal: goal, prospect: prospect, ask: ask, consent: consent)
                guard let self, !Task.isCancelled else { return }
                self.asking = false
                self.askStart = nil
                self.cue = r
                self.cueAsk = ask
                self.picked = nil
                SoundFX.shared.play(.done, volume: 0.5)
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.asking = false
                self.askStart = nil
                self.error = OrbitOS.explain(error)
                SoundFX.shared.play(.error, volume: 0.5)
            }
        }
    }

    func retry() {
        guard let r = lastRequest else { return }
        coach(ask: r.ask, transcript: r.transcript, goal: r.goal, prospect: r.prospect, consent: r.consent)
    }

    /// Files a short visit summary through Capture. The raw transcript only goes to the coach route (to summarize it).
    func logVisit(transcript: String, goal: String, prospect: CoPilotProspect, consent: Bool) {
        guard !logging else { return }
        logging = true
        logLine = nil
        let dict: [String: String] = ["name": prospect.name, "category": prospect.category, "notes": prospect.notes]
        let existing: CoachResult? = cueAsk == "summary" ? cue : nil
        logJob = Task { [weak self] in
            var summary: CoachResult? = existing
            if summary == nil && !transcript.isEmpty {
                summary = try? await OrbitOS.coach(transcript: transcript, goal: goal, prospect: dict, ask: "summary", consent: consent)
            }
            let text = CoPilotModel.visitText(prospect: prospect, goal: goal, summary: summary)
            do {
                let r = try await OrbitOS.capture(kind: "text", text: text)
                guard let self, !Task.isCancelled else { return }
                self.logging = false
                let title = r.card?.title ?? ""
                self.logLine = title.isEmpty ? "Visit logged." : "Visit logged: " + title
                self.logOK = true
                SoundFX.shared.play(.done, volume: 0.6)
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.logging = false
                self.logLine = OrbitOS.explain(error)
                self.logOK = false
                SoundFX.shared.play(.error, volume: 0.6)
            }
        }
    }

    static func visitText(prospect: CoPilotProspect, goal: String, summary: CoachResult?) -> String {
        var lines: [String] = []
        let who = prospect.name.isEmpty ? "a prospect" : prospect.name
        let kind = prospect.category.isEmpty ? "" : " (" + prospect.category + ")"
        lines.append("Visit log: " + who + kind + ".")
        if !goal.isEmpty { lines.append("Goal: " + goal + ".") }
        if let s = summary {
            if !s.title.isEmpty { lines.append("Summary: " + s.title + ".") }
            if !s.approach.isEmpty { lines.append("Next move: " + s.approach) }
            if !s.unresolved.isEmpty { lines.append("Open questions: " + s.unresolved.joined(separator: "; ")) }
        }
        if !prospect.notes.isEmpty { lines.append("Notes: " + prospect.notes) }
        return lines.joined(separator: "\n")
    }

    func reset() {
        cue = nil
        cueAsk = ""
        error = nil
        picked = nil
        logLine = nil
        lastCueAt = Date()
    }

    func cancel() {
        job?.cancel()
        logJob?.cancel()
        job = nil
        logJob = nil
        asking = false
        askStart = nil
        logging = false
    }
}

struct CoPilotView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CoPilotModel()
    @StateObject private var speech = LiveSpeech()
    @State private var consent: Bool?                // nil until the gate is answered (every session)
    @State private var name: String
    @State private var category: String
    @State private var notes: String
    @State private var goal = "Close a website project"
    @State private var micSince: Date?
    @State private var autoCues = false
    @State private var holding = false
    @State private var releaseToken = UUID()

    init(prospect: CoPilotProspect? = nil) {
        _name = State(initialValue: prospect?.name ?? "")
        _category = State(initialValue: prospect?.category ?? "")
        _notes = State(initialValue: prospect?.notes ?? "")
    }

    var body: some View {
        ZStack {
            // ORBIT HOLO: the listening orb; live (energy = mic level) only while the mic is open, a still otherwise
            HoloStage(hero: .mic, energy: speech.listening ? max(0.2, min(1, speech.level)) : 0.3,
                      tint: speech.listening ? Color.holoBlue : Color.holoMagenta, still: !speech.listening,
                      camera: .low)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if let c = consent {
                session(c)
            } else {
                gate
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: speech.listening) { _, on in micSince = on ? Date() : nil }
        .task(id: autoCues) { await autoLoop() }
        .onDisappear { endSession() }
    }

    // MARK: consent gate (not skippable)

    private var gate: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                HoloLabel("CONVERSATION CO-PILOT", tint: .holoMagenta)
                Spacer()
                CoreCloseButton { close() }
            }
            Spacer(minLength: 0)
            Image(systemName: "hand.raised.fill").font(.system(size: 34)).foregroundStyle(Color.holoMagenta)
            HoloTitle("Ask first.", size: 34)
            Text("Oregon law (ORS 165.540) requires telling everyone in an in-person conversation before a device listens. Ask: \u{201C}Mind if my assistant takes notes?\u{201D}")
                .font(.body).foregroundStyle(.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Text("Nothing is saved. The mic stops when you leave this screen.")
                .font(.footnote).foregroundStyle(.white.opacity(0.5))
            Spacer(minLength: 0)
            Button { begin(consent: true) } label: {
                Label("They said yes: listen to the conversation", systemImage: "ear")
                    .font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .coreHoloCapsule(.holoMagenta)
            }
            .buttonStyle(PressScale())
            Button { begin(consent: false) } label: {
                Label("Whisper mode: only my voice", systemImage: "mic.fill")
                    .font(.headline).foregroundStyle(Color.holoMagenta).multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .coreHoloCapsule(.holoViolet, lit: false)
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScale())
        }
        .padding(20)
    }

    // MARK: session

    private func session(_ c: Bool) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HoloLabel(c ? "CO-PILOT · LISTENING (CONSENT GIVEN)" : "CO-PILOT · WHISPER MODE", tint: .holoMagenta)
                    Spacer()
                    CoreCloseButton { close() }
                }
                if speech.listening { liveBar }
                if let p = speech.problem {
                    Text(p).font(.footnote).foregroundStyle(Color.orbitWarm)
                }
                micControls(c)
                prospectCard
                transcriptCard(c)
                askButtons
                if model.asking, let s = model.askStart {
                    HStack(spacing: 10) {
                        ProgressView().tint(.holoMagenta)
                        Text("Reading the conversation").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        Spacer()
                        CoreElapsed(since: s).font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.holoMagenta)
                    }
                    .padding(14).holoGlass(16, tint: .holoMagenta)
                }
                if let e = model.error { CoreErrorCard(message: e) { model.retry() } }
                if let r = model.cue { cueCard(r) }
                Toggle(isOn: $autoCues) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto cues").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text("Asks for a cue every ~25 s of new talk.").font(.caption).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .tint(.holoMagenta)
                .frame(minHeight: 44)
                logSection
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var liveBar: some View {
        HStack(spacing: 10) {
            Circle().fill(Color.red).frame(width: 8, height: 8)
            Text("LIVE").font(.system(size: 11, weight: .heavy, design: .monospaced)).foregroundStyle(Color.red)
            if let s = micSince {
                CoPilotTimer(since: s).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
            }
            HoloWaveform(level: speech.level, tint: .holoMagenta, bars: 18)
                .frame(width: 60, height: 22)
            Text(speech.route).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                speech.stop()
            } label: {
                Text("Stop").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .coreHoloCapsule(.red)
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Stop the microphone")
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 4)
        .holoGlass(16, tint: .red)
    }

    @ViewBuilder
    private func micControls(_ c: Bool) -> some View {
        if c {
            if !speech.listening {
                Button {
                    Haptics.tap()
                    startMic()
                } label: {
                    Label("Listen to the conversation", systemImage: "ear")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .coreHoloCapsule(.holoMagenta)
                }
                .buttonStyle(PressScale())
            }
        } else {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [(speech.listening ? Color.red : Color.holoMagenta).opacity(0.4),
                                                      Color.holoMagenta.opacity(0.0)],
                                             center: .center, startRadius: 34, endRadius: 72))
                        .frame(width: 144, height: 144)
                    Circle().fill(Holo.orbFill(speech.listening ? Color.red : Color.holoMagenta, active: speech.listening))
                    Circle().strokeBorder(Holo.rim, lineWidth: 1)
                    Circle().stroke(speech.listening ? Color.red : Color.holoMagenta.opacity(0.7), lineWidth: 1.5)
                    Image(systemName: speech.listening ? "waveform" : "mic.fill").font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(speech.listening ? Color.red : Color.holoMagenta)
                }
                .frame(width: 84, height: 84)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in pressWhisper() }
                        .onEnded { _ in releaseWhisper() }
                )
                .accessibilityElement()
                .accessibilityLabel(speech.listening ? "Stop listening" : "Hold to whisper")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    if speech.listening { speech.stop() } else { startMic() }
                }
                Text("Hold and quietly say what they said. Only your voice is heard.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var prospectCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HoloLabel("PROSPECT", tint: .holoMagenta)
            CoPilotField(prompt: "Business name", text: $name)
            CoPilotField(prompt: "Category (tire shop, salon…)", text: $category)
            CoPilotField(prompt: "Notes", text: $notes)
            HoloLabel("GOAL", tint: .holoMagenta).padding(.top, 4)
            CoPilotField(prompt: "Goal", text: $goal)
        }
        .padding(14)
        .holoGlass(18, tint: .holoMagenta)
    }

    private func transcriptCard(_ c: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HoloLabel("LIVE TRANSCRIPT", tint: CoreStyle.silver)
            if speech.segments.isEmpty && speech.partial.isEmpty {
                Text(c ? "Nothing heard yet." : "Hold the mic and say what they said.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.45))
            } else {
                ForEach(speech.segments.suffix(8)) { s in
                    Text(s.text).font(.footnote).foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !speech.partial.isEmpty {
                    Text(speech.partial).font(.footnote).foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.holoVoid.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var askButtons: some View {
        let cols: [GridItem] = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: cols, spacing: 8) {
            askButton("WHAT SHOULD I SAY?", "text.bubble.fill", "next", primary: true)
            askButton("OBJECTION", "shield.lefthalf.filled", "objection", primary: false)
            askButton("SUMMARY", "list.bullet", "summary", primary: false)
            askButton("OPEN QUESTIONS", "questionmark.bubble.fill", "questions", primary: false)
        }
    }

    private func askButton(_ title: String, _ icon: String, _ ask: String, primary: Bool) -> some View {
        Button { askFor(ask) } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundStyle(primary ? Color.black : Color.holoMagenta)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(primary ? Color.holoMagenta : Color.holoMagenta.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.holoMagenta.opacity(0.5), lineWidth: 0.7))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScale())
        .disabled(model.asking)
    }

    private func cueCard(_ r: CoachResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HoloLabel("CUE", tint: .holoMagenta)
                Spacer()
                if r.seconds > 0 {
                    Text(CoreFormat.seconds(r.seconds)).font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            Text(r.title.isEmpty ? "Cue" : r.title).font(.title3.weight(.semibold)).foregroundStyle(.white)
            if !r.detected.isEmpty {
                Text("\u{201C}" + r.detected + "\u{201D}").font(.subheadline).italic()
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !r.approach.isEmpty {
                Text(r.approach).font(.subheadline.weight(.medium)).foregroundStyle(Color.holoIce)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(orderedLines(r)) { l in
                CoPilotLineCard(line: l, picked: model.picked == l.id) { tapLine(l) }
            }
            if !r.lines.isEmpty {
                Text(speech.airpods ? "Tap a line to hear it in your AirPods." : "Tap a line to mark it. Connect AirPods to hear it.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.45))
            }
            if !r.unresolved.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HoloLabel("STILL UNANSWERED", tint: CoreStyle.silver)
                    ForEach(Array(r.unresolved.enumerated()), id: \.offset) { _, q in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "questionmark.circle").font(.caption).foregroundStyle(CoreStyle.silver)
                            Text(q).font(.footnote).foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !r.caution.isEmpty {
                Label(r.caution, systemImage: "exclamationmark.triangle.fill").font(.footnote)
                    .foregroundStyle(Color.orbitWarm)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .holoGlass(20, tint: .holoMagenta)
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { logVisit() } label: {
                Label(model.logging ? "Logging the visit…" : "Log this visit", systemImage: "square.and.pencil")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoLilac)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(Capsule().stroke(Color.holoLilac.opacity(0.6), lineWidth: 0.8))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScale())
            .disabled(model.logging)
            Text("Files a short summary in Capture. The transcript itself is never saved.")
                .font(.caption2).foregroundStyle(.white.opacity(0.45))
            if let l = model.logLine {
                Text(l).font(.footnote.weight(.semibold)).foregroundStyle(model.logOK ? Color.orbitGood : Color.orbitWarm)
            }
        }
    }

    // MARK: doing

    private var prospectDict: [String: String] { ["name": name, "category": category, "notes": notes] }

    private var goalText: String {
        let g = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        return g.isEmpty ? "Close a website project" : g
    }

    private func begin(consent c: Bool) {
        Haptics.tap()
        speech.clear()
        model.reset()
        consent = c
        let s = speech
        OrbitVoice.shared.onSpeaking = { [weak s] on in s?.mute(on) }      // never transcribe ORBIT's own voice
        if c { startMic() }
    }

    private func startMic() {
        OrbitVoice.shared.stop()
        var hints = ["website", "price", "Google", "Umpqua Web Works", "monthly"]
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { hints.append(n) }
        speech.onUtterance = nil
        speech.start(continuous: true, hints: hints)
    }

    private func pressWhisper() {
        guard !holding else { return }
        holding = true
        releaseToken = UUID()
        if !speech.listening {
            Haptics.select()
            startMic()
        }
    }

    /// Let go: keep listening ~1.8 s so the last sentence finishes, then close the mic.
    private func releaseWhisper() {
        holding = false
        let tok = UUID()
        releaseToken = tok
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard releaseToken == tok, !holding else { return }
            speech.stop()
        }
    }

    private func askFor(_ ask: String) {
        Haptics.tap()
        model.coach(ask: ask, transcript: speech.transcript(lastSeconds: 120), goal: goalText,
                    prospect: prospectDict, consent: consent ?? false)
    }

    private func orderedLines(_ r: CoachResult) -> [CoachLine] {
        let order = ["direct", "consultative", "confident"]
        return r.lines.sorted { a, b in
            let ia = order.firstIndex(of: a.style.lowercased()) ?? 9
            let ib = order.firstIndex(of: b.style.lowercased()) ?? 9
            return ia < ib
        }
    }

    private func tapLine(_ l: CoachLine) {
        Haptics.select()
        model.picked = l.id
        if speech.airpods { OrbitVoice.shared.say(l.text, rose: false) }
    }

    private func logVisit() {
        Haptics.tap()
        let p = CoPilotProspect(name: name, category: category, notes: notes)
        model.logVisit(transcript: speech.transcript(lastSeconds: 120), goal: goalText, prospect: p, consent: consent ?? false)
    }

    /// Auto cues: every ~25 s of new talk since the last cue, ask for the next line.
    private func autoLoop() async {
        guard autoCues else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if Task.isCancelled { return }
            guard autoCues, speech.listening, !model.asking else { continue }
            let since = model.lastCueAt
            let fresh = speech.segments.filter { $0.t > since }
            if let first = fresh.first, Date().timeIntervalSince(first.t) >= 25 {
                askFor("next")
            }
        }
    }

    private func endSession() {
        speech.onUtterance = nil
        speech.stop()
        speech.clear()
        OrbitVoice.shared.onSpeaking = nil
        OrbitVoice.shared.stop()
        model.cancel()
    }

    private func close() {
        endSession()
        dismiss()
    }
}

/// One suggested line, big enough to read at a glance mid-conversation.
struct CoPilotLineCard: View {
    let line: CoachLine
    let picked: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                Text(line.style.uppercased()).font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.6)
                    .foregroundStyle(picked ? Color.holoMagenta : Color.holoMagenta.opacity(0.7))
                Text(line.text).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(picked ? Color.holoMagenta.opacity(0.16) : Color.white.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(picked ? Color.holoMagenta : Color.white.opacity(0.1), lineWidth: picked ? 1.5 : 0.6))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScale())
    }
}

struct CoPilotField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundColor(.white.opacity(0.35)))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .holoGlass(12, tint: .holoViolet, blur: false)
    }
}

/// mm:ss since the mic opened.
struct CoPilotTimer: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(since)))
            let m = s / 60
            let r = s % 60
            Text("\(m):" + (r < 10 ? "0" : "") + "\(r)").monospacedDigit()
        }
    }
}
