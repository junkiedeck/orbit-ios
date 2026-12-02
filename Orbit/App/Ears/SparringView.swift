import SwiftUI

// ORBIT 3.0 #9 Sparring Partner: practice cold calls out loud before the real ones. Rose plays the owner (the next
// real businesses on the call list first, each with a mood and three objections, or a made-up shop); the user talks,
// she answers in the owner's voice, and she may hang up. Afterwards a straight score out of 100 with the five skills,
// the best line, the fix and a drill. Backend: /api/orbit/spar (jarvisx/orbit_live.py). Only the score is kept.

final class SparringModel: ObservableObject {
    enum Phase { case picking, ringing, listening, thinking, owner, scoring, scored }

    struct Persona: Identifiable, Equatable {
        let id: String
        let business: String
        let trade: String
        let owner: String
        let mood: String
        let how: String
        let objections: [String]
        let real: Bool
    }

    struct Line: Identifiable, Equatable {
        let id = UUID()
        let me: Bool
        let text: String
    }

    struct Score: Equatable {
        let score: Int
        let verdict: String
        let wouldBuy: Bool
        let skills: [String: Int]
        let best: String
        let fix: String
        let drill: String
        let history: [Int]
    }

    static let skillOrder = ["opening", "discovery", "value", "objections", "close"]

    @Published private(set) var personas: [Persona] = []
    @Published private(set) var picked: Persona?
    @Published private(set) var lines: [Line] = []
    @Published private(set) var phase: Phase = .picking
    @Published private(set) var score: Score?
    @Published private(set) var hungUp = false
    @Published var problem: String?

    let ears = LiveSpeech()
    let voice = EarSpeaker()

    private var raw: [String: [String: Any]] = [:]
    private var task: Task<Void, Never>?
    private var startedAt = Date()

    func load() async {
        do {
            let d = try await EarsAPI.call("/api/orbit/spar", timeout: 25)
            var list: [Persona] = []
            var store: [String: [String: Any]] = [:]
            for (i, p) in ((d["personas"] as? [[String: Any]]) ?? []).enumerated() {
                let id = EarsAPI.str(p["id"]).isEmpty ? "p\(i)" : EarsAPI.str(p["id"])
                list.append(Persona(id: id, business: EarsAPI.str(p["business"]), trade: EarsAPI.str(p["trade"]),
                                    owner: EarsAPI.str(p["owner"]), mood: EarsAPI.str(p["mood"]),
                                    how: EarsAPI.str(p["how"]), objections: EarsAPI.strings(p["objections"]),
                                    real: EarsAPI.flag(p["real"])))
                store[id] = p
            }
            let found = list
            let kept = store
            await MainActor.run {
                self.personas = found
                self.raw = kept
            }
        } catch {
            let why = EarsAPI.message(error)
            await MainActor.run { self.problem = why }
        }
    }

    /// Dial: the owner picks up, then it's the user's turn.
    func call(_ p: Persona) {
        picked = p
        lines = []
        score = nil
        hungUp = false
        problem = nil
        startedAt = Date()
        phase = .ringing
        voice.useRose = false
        voice.rate = 0.5
        voice.pitch = 0.88
        voice.onSpeaking = { [weak self] on in self?.speaking(on) }
        ears.roomMic = false
        ears.endDelay = { TurnTiming.endDelay($0) }
        ears.onUtterance = { [weak self] text in self?.heard(text) }
        ears.start(continuous: true)
        ownerTurn()
        Haptics.tap()
    }

    func hangUp() {
        guard picked != nil, phase != .scoring, phase != .scored, phase != .picking else { return }
        task?.cancel()
        task = nil
        voice.stop()
        ears.stop()
        ears.onUtterance = nil
        rate()
    }

    func again() {
        task?.cancel()
        voice.stop()
        ears.stop()
        phase = .picking
        picked = nil
        lines = []
        score = nil
    }

    func leave() {
        task?.cancel()
        voice.stop()
        ears.stop()
        ears.onUtterance = nil
    }

    private func heard(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, phase == .listening || phase == .thinking || phase == .ringing else { return }
        lines.append(Line(me: true, text: t))
        ownerTurn()
    }

    private func transcript() -> [[String: String]] {
        lines.map { ["who": $0.me ? "me" : "owner", "text": $0.text] }
    }

    private func ownerTurn() {
        guard let p = picked, let persona = raw[p.id] else { return }
        task?.cancel()
        if phase != .ringing { phase = .thinking }
        let body: [String: Any] = ["op": "line", "persona": persona, "transcript": transcript()]
        task = Task { [weak self] in
            do {
                let d = try await EarsAPI.call("/api/orbit/spar", body: body, timeout: 45)
                if Task.isCancelled { return }
                let said = EarsAPI.str(d["line"])
                let gone = EarsAPI.flag(d["hung_up"])
                await MainActor.run { self?.ownerSaid(said, hungUp: gone) }
            } catch {
                if Task.isCancelled { return }
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.problem = why
                    self?.phase = .listening
                }
            }
        }
    }

    private func ownerSaid(_ text: String, hungUp gone: Bool) {
        guard phase != .scoring, phase != .scored, phase != .picking else { return }
        task = nil
        if !text.isEmpty {
            lines.append(Line(me: false, text: text))
            phase = .owner
            voice.say(text)
        } else {
            phase = .listening
        }
        if gone {
            hungUp = true
            ears.stop()
            ears.onUtterance = nil
            if !voice.speaking { rate() }
        }
    }

    private func speaking(_ on: Bool) {
        ears.mute(on)
        guard !on else { return }
        if hungUp && phase == .owner {
            rate()
        } else if phase == .owner {
            phase = .listening
        }
    }

    private func rate() {
        guard let p = picked, let persona = raw[p.id] else { return }
        phase = .scoring
        let mine = lines.filter { $0.me }.map { $0.text }.joined(separator: " ")
        let theirs = lines.filter { !$0.me }.map { $0.text }.joined(separator: " ")
        let myWords = TalkMeter.words(mine).count
        let allWords = max(1, myWords + TalkMeter.words(theirs).count)
        let minutes = max(0.25, Date().timeIntervalSince(startedAt) / 60)
        let fillers = TalkMeter.fillers(mine).values.reduce(0, +)
        let talk: [String: Any] = ["share": Double(myWords) / Double(allWords), "wpm": Double(myWords) / minutes,
                                   "questions": TalkMeter.questions(mine), "fillers": fillers]
        let body: [String: Any] = ["op": "score", "persona": persona, "transcript": transcript(), "talk": talk]
        Task { [weak self] in
            do {
                let d = try await EarsAPI.call("/api/orbit/spar", body: body, timeout: 90)
                let sk = (d["skills"] as? [String: Any]) ?? [:]
                var skills: [String: Int] = [:]
                for k in SparringModel.skillOrder { skills[k] = Int(EarsAPI.num(sk[k])) }
                let hist = ((d["history"] as? [Any]) ?? []).map { Int(EarsAPI.num($0)) }
                let s = Score(score: Int(EarsAPI.num(d["score"])), verdict: EarsAPI.str(d["verdict"]),
                              wouldBuy: EarsAPI.flag(d["would_buy"]), skills: skills, best: EarsAPI.str(d["best"]),
                              fix: EarsAPI.str(d["fix"]), drill: EarsAPI.str(d["drill"]), history: hist)
                await MainActor.run {
                    self?.score = s
                    self?.phase = .scored
                }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.problem = why
                    self?.phase = .scored
                }
            }
        }
    }
}

struct SparringView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var spar = SparringModel()

    var body: some View {
        ZStack {
            EarsBackdrop()
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Sparring Partner", title: title) { close() }
                switch spar.phase {
                case .picking: picker
                case .scored: result
                default: callView
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .task { await spar.load() }
        .onDisappear { spar.leave() }
    }

    private var title: String {
        guard let p = spar.picked else { return "Practice a call" }
        return p.owner.isEmpty ? p.business : p.owner + " · " + p.business
    }

    // MARK: pick who to call

    private var picker: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                EarsNote(text: "Rose plays the owner. Talk like it's real: she may push back, or hang up.")
                if spar.personas.isEmpty && spar.problem == nil {
                    ProgressView().tint(Color.chromeIce).frame(maxWidth: .infinity, minHeight: 80)
                }
                ForEach(spar.personas) { p in
                    personaRow(p)
                }
                if let e = spar.problem { EarsNote(text: e, warn: true) }
            }
        }
    }

    private func personaRow(_ p: SparringModel.Persona) -> some View {
        let label: String = "Practice calling " + p.business
        return Button {
            spar.call(p)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(p.business)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                    Spacer()
                    ChromeChip(text: p.real ? "On your list" : "Practice", dot: p.real ? Color.chromeOnline : Color.chromeText3)
                }
                Text(about(p))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
                if !p.objections.isEmpty {
                    Text("Will push back on: " + p.objections.joined(separator: "; "))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 20)
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }

    private func about(_ p: SparringModel.Persona) -> String {
        var parts: [String] = []
        if !p.trade.isEmpty { parts.append(p.trade) }
        if !p.owner.isEmpty { parts.append("owner " + p.owner) }
        if !p.mood.isEmpty { parts.append("mood: " + p.mood) }
        return parts.joined(separator: " · ")
    }

    // MARK: the call

    private var status: String {
        switch spar.phase {
        case .ringing: return "Ringing…"
        case .listening: return "Your turn. Talk."
        case .thinking: return "…"
        case .owner: return spar.hungUp ? "They hung up." : "They're talking."
        case .scoring: return "Scoring your call…"
        default: return ""
        }
    }

    private var callView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ChromeChip(text: status, dot: spar.phase == .listening ? Color.chromeOnline : Color.chromeIce)
                Spacer()
                EarsRouteChip(ears: spar.ears)
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(spar.lines) { l in
                            HStack {
                                if l.me { Spacer(minLength: 40) }
                                Text(l.text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(l.me ? Color.chromeText : Color.chromeWarm)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .chromeGlass(radius: 18)
                                if !l.me { Spacer(minLength: 40) }
                            }
                            .id(l.id)
                        }
                    }
                }
                .onChange(of: spar.lines) { _, new in
                    guard let last = new.last else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .frame(maxHeight: .infinity)
            EarsLevel(ears: spar.ears, height: 28)
            EarsPartial(ears: spar.ears)
            if let e = spar.problem { EarsNote(text: e, warn: true) }
            EarsMicProblem(ears: spar.ears)
            if spar.phase == .scoring {
                ProgressView().tint(Color.chromeIce).frame(maxWidth: .infinity)
            } else {
                EarsButton(title: "Hang up and score me", icon: "phone.down.fill", tint: Color.chromeWarm) { spar.hangUp() }
            }
        }
    }

    // MARK: the score

    private var result: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let s = spar.score {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(s.score)")
                            .font(.system(size: 64, weight: .ultraLight))
                            .foregroundStyle(s.score >= 70 ? Color.chromeOnline : (s.score >= 45 ? Color.chromeIce : Color.chromeWarm))
                        Text("/ 100")
                            .font(.system(size: 17))
                            .foregroundStyle(Color.chromeText3)
                        Spacer()
                        ChromeChip(text: s.wouldBuy ? "They'd buy" : "Not yet", dot: s.wouldBuy ? Color.chromeOnline : Color.chromeWarm)
                    }
                    Text(s.verdict)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 8) {
                        ForEach(SparringModel.skillOrder, id: \.self) { k in
                            skillBar(k, s.skills[k] ?? 0)
                        }
                    }
                    .padding(14)
                    .chromeGlass(radius: 20)
                    callout("Your best line", s.best)
                    callout("Fix this next time", s.fix)
                    callout("Drill", s.drill)
                    if s.history.count > 1 { history(s.history) }
                }
                if let e = spar.problem { EarsNote(text: e, warn: true) }
                HStack(spacing: 10) {
                    if let p = spar.picked {
                        EarsButton(title: "Same owner again", icon: "arrow.clockwise") { spar.call(p) }
                    }
                    EarsButton(title: "Someone else", icon: "person.2") { spar.again() }
                }
            }
        }
    }

    private func skillBar(_ k: String, _ v: Int) -> some View {
        HStack(spacing: 10) {
            Text(k.capitalized)
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
                .frame(width: 92, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(Chrome.fill).frame(width: g.size.width * CGFloat(max(0, min(10, v))) / 10)
                }
            }
            .frame(height: 6)
            Text("\(v)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .frame(width: 22, alignment: .trailing)
        }
    }

    private func callout(_ caps: String, _ text: String) -> some View {
        Group {
            if !text.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ChromeCaps(caps)
                    Text(text)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func history(_ h: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("Your last scores")
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(h.enumerated()), id: \.offset) { pair in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(pair.offset == h.count - 1 ? Color.chromeIce : Color.white.opacity(0.25))
                        .frame(width: 16, height: max(4, CGFloat(pair.element) * 0.7))
                }
            }
            .frame(height: 72, alignment: .bottom)
        }
    }

    private func close() {
        spar.leave()
        dismiss()
    }
}
