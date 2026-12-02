import SwiftUI
import UIKit

// MARK: - ORBIT COMMAND: one field for everything.
// Routing: (a) Hands commands run on the phone at once, (b) vision / mission / remember / capture go straight to
// their route, (c) anything else asks Rose's intelligence core with the chosen mode and context.

enum PaletteMode: String, CaseIterable, Identifiable {
    case auto, executive, engineer, learn, mission

    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
}

struct PaletteTurn: Identifiable {
    let id = UUID()
    let q: String
    let a: String
    let kind: String            // rose | agent | hands | mission | memory | capture | open
}

/// What the palette shows under the field.
struct PaletteResult {
    var query: String
    var think: ThinkResult? = nil
    var line: String = ""
    var ok = true
    var agent = false           // the answer came from Rose's full agent (RoseAPI.say), not the core
    var open: OSScreen? = nil   // a screen worth a button ("Open Missions")
}

@MainActor
final class PaletteModel: ObservableObject {
    static let contexts = ["chat", "project", "memory", "full"]

    @Published var mode: PaletteMode = .auto
    @Published var contextIndex = 2
    @Published var busy = false
    @Published var busySince: Date?
    @Published var busyLabel = ""
    @Published var result: PaletteResult?
    @Published var error: String?
    @Published var note: String?
    @Published var noteOK = true
    @Published var turns: [PaletteTurn] = []
    @Published var present: OSScreen?
    @Published var xray: CoreXRayTarget?
    @Published var closeRequested = false
    @Published private(set) var lastQuery = ""
    var fromCore = false
    private var job: Task<Void, Never>?

    var context: String {
        let i = max(0, min(PaletteModel.contexts.count - 1, contextIndex))
        return PaletteModel.contexts[i]
    }

    private var speak: Bool { UserDefaults.standard.bool(forKey: "orbitPaletteSpeak") }

    func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        lastQuery = text
        error = nil
        note = nil
        // (a) Hands: local, instant, no PC
        if let h = Hands.parse(text) {
            runHands(text, intent: h.intent, args: h.args, label: h.label)
            return
        }
        // (b) direct routes
        let low = text.lowercased()
        if low == "scan" || low.hasPrefix("scan ") || low == "vision" || low.contains("open vision") {
            open(.vision, for: text)
            return
        }
        if low.hasPrefix("generate my briefing") || low == "briefing" || low == "open briefing" || low == "open my briefing" {
            open(.briefing, for: text)
            return
        }
        if let goal = PaletteModel.missionGoal(text) {
            if goal.isEmpty {
                fail("What's the mission? Try \"mission: find 20 Roseburg businesses with old websites\".")
            } else {
                startMission(text, goal: goal)
            }
            return
        }
        if low.hasPrefix("remember ") {
            let fact = String(text.dropFirst(9)).trimmingCharacters(in: .whitespacesAndNewlines)
            remember(text, fact: fact)
            return
        }
        if low == "capture" || low.hasPrefix("capture ") {
            let rest = String(text.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty || rest.lowercased() == "an idea" {
                open(.capture, for: text)
            } else {
                capture(text, content: rest)
            }
            return
        }
        // (c) the intelligence core
        think(text)
    }

    func retryLast() {
        let q = lastQuery
        guard !q.isEmpty else { return }
        submit(q)
    }

    func cancel() {
        job?.cancel()
        job = nil
        busy = false
        busySince = nil
    }

    /// "mission: …", "start a mission …", "start mission …" -> the goal ("" when nothing follows). nil = not a mission.
    static func missionGoal(_ text: String) -> String? {
        let low = text.lowercased()
        let prefixes = ["mission:", "start a mission:", "start a mission", "start mission:", "start mission", "new mission:"]
        let junk = CharacterSet(charactersIn: ":,-").union(.whitespacesAndNewlines)
        for p in prefixes where low.hasPrefix(p) {
            return String(text.dropFirst(p.count)).trimmingCharacters(in: junk)
        }
        return nil
    }

    static func name(_ s: OSScreen) -> String {
        switch s {
        case .vision: return "Vision"
        case .core: return "the Core"
        case .palette: return "ORBIT Command"
        case .capture: return "Capture"
        case .missions: return "Missions"
        case .memory: return "Memory"
        case .decisions: return "Decisions"
        case .briefing: return "the briefing"
        case .copilot: return "Co-Pilot"
        }
    }

    // MARK: routes

    private func begin(_ label: String) {
        job?.cancel()
        busy = true
        busySince = Date()
        busyLabel = label
        result = nil
        SoundFX.shared.play(.think, volume: 0.45)
    }

    private func end() {
        busy = false
        busySince = nil
    }

    private func fail(_ message: String) {
        error = message
        result = nil
        SoundFX.shared.play(.error, volume: 0.7)
    }

    private func open(_ s: OSScreen, for text: String) {
        result = PaletteResult(query: text, line: "Opening " + PaletteModel.name(s) + ".", ok: true, open: s)
        turns.append(PaletteTurn(q: text, a: "Opened " + PaletteModel.name(s), kind: "open"))
        presentScreen(s)
    }

    private func runHands(_ text: String, intent: String, args: [String: JSONValue], label: String) {
        begin("On the phone · " + label)
        job = Task { [weak self] in
            let o = await Hands.run(intent, args)
            guard let self, !Task.isCancelled else { return }
            self.end()
            self.turns.append(PaletteTurn(q: text, a: o.line, kind: "hands"))
            self.showOutcome(o, for: text)
        }
    }

    private func think(_ text: String) {
        let ctx = context
        let m = mode.rawValue
        let past: [(q: String, a: String)] = turns.filter { $0.kind == "rose" }.suffix(6).map { (q: $0.q, a: $0.a) }
        begin("Asking Rose · context: " + ctx)
        job = Task { [weak self] in
            do {
                let r = try await OrbitOS.think(text, mode: m, context: ctx, history: past, where: "palette")
                guard let self, !Task.isCancelled else { return }
                self.end()
                self.result = PaletteResult(query: text, think: r, ok: true)
                self.turns.append(PaletteTurn(q: text, a: r.answer, kind: "rose"))
                SoundFX.shared.play(.done, volume: 0.7)
                if self.speak { OrbitVoice.shared.say(r.answer) }
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.end()
                self.fail(OrbitOS.explain(error))
            }
        }
    }

    private func startMission(_ text: String, goal: String) {
        begin("Starting a mission on Rose's PC")
        job = Task { [weak self] in
            do {
                let id = try await OrbitOS.startMission(goal)
                guard let self, !Task.isCancelled else { return }
                self.end()
                let line = (id.isEmpty || id == "0") ? "Mission started. It's in Missions." : "Mission \(id) started. It's in Missions."
                self.result = PaletteResult(query: text, line: line, ok: true, open: .missions)
                self.turns.append(PaletteTurn(q: text, a: line, kind: "mission"))
                SoundFX.shared.play(.done, volume: 0.7)
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.end()
                self.fail(OrbitOS.explain(error))
            }
        }
    }

    private func remember(_ text: String, fact: String) {
        guard !fact.isEmpty else {
            fail("Remember what? Try \"remember Bill's Tire opens at 8\".")
            return
        }
        begin("Saving to Rose's memory")
        job = Task { [weak self] in
            do {
                try await OrbitOS.memory("add", text: fact)
                guard let self, !Task.isCancelled else { return }
                self.end()
                let line = "Rose will remember: " + fact
                self.result = PaletteResult(query: text, line: line, ok: true, open: .memory)
                self.turns.append(PaletteTurn(q: text, a: line, kind: "memory"))
                SoundFX.shared.play(.done, volume: 0.7)
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.end()
                self.fail(OrbitOS.explain(error))
            }
        }
    }

    private func capture(_ text: String, content: String) {
        begin("Capturing")
        SoundFX.shared.play(.capture, volume: 0.6)
        job = Task { [weak self] in
            do {
                let r = try await OrbitOS.capture(kind: "text", text: content)
                guard let self, !Task.isCancelled else { return }
                self.end()
                let title = r.card?.title ?? ""
                var line = title.isEmpty ? "Captured." : "Captured: " + title
                if let mid = r.memoryID { line += " Saved to memory #\(mid)." }
                self.result = PaletteResult(query: text, line: line, ok: true, open: .capture)
                self.turns.append(PaletteTurn(q: text, a: line, kind: "capture"))
                SoundFX.shared.play(.done, volume: 0.7)
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.end()
                self.fail(OrbitOS.explain(error))
            }
        }
    }

    /// The same text to Rose's full agent (the portal's /api/siri): slower, can act on the PC, plain answer.
    func askAgent() {
        let text = lastQuery
        guard !text.isEmpty, !busy else { return }
        error = nil
        begin("Asking Rose (full agent)")
        job = Task { [weak self] in
            let a = await RoseAPI.say(text, wait: 40)
            guard let self, !Task.isCancelled else { return }
            self.end()
            self.result = PaletteResult(query: text, line: a, ok: true, agent: true)
            self.turns.append(PaletteTurn(q: text, a: a, kind: "agent"))
            SoundFX.shared.play(.done, volume: 0.7)
            if self.speak { OrbitVoice.shared.say(a) }
        }
    }

    // MARK: actions from Rose's answers

    func perform(_ a: OSAction) {
        Task { [weak self] in
            let o = await ActionRunner.perform(a)
            guard let self else { return }
            self.apply(o)
        }
    }

    private func apply(_ o: ActionOutcome) {
        switch o {
        case .show(let s):
            presentScreen(s)
        case .xray(let name, let url):
            xray = CoreXRayTarget(name: name, url: url)
        case .ask(let q):
            submit(q)
        case .done(let l):
            note = l
            noteOK = true
            SoundFX.shared.play(.done, volume: 0.6)
        case .failed(let l):
            note = l
            noteOK = false
            SoundFX.shared.play(.error, volume: 0.6)
        }
    }

    private func showOutcome(_ o: ActionOutcome, for text: String) {
        switch o {
        case .done(let l):
            result = PaletteResult(query: text, line: l, ok: true)
            SoundFX.shared.play(.done, volume: 0.6)
        case .failed(let l):
            result = PaletteResult(query: text, line: l, ok: false)
            SoundFX.shared.play(.error, volume: 0.6)
        case .show(let s):
            presentScreen(s)
        case .xray(let name, let url):
            xray = CoreXRayTarget(name: name, url: url)
        case .ask(let q):
            submit(q)
        }
    }

    func presentScreen(_ s: OSScreen) {
        switch s {
        case .palette:
            note = "You're already in ORBIT Command."
            noteOK = true
        case .core where fromCore:
            closeRequested = true
        default:
            present = s
        }
    }
}

struct CommandPaletteView: View {
    var fromCore: Bool
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PaletteModel()
    @StateObject private var speech = LiveSpeech()
    @AppStorage("orbitPaletteSpeak") private var speak = false
    @State private var text = ""
    @State private var showHelp = false
    @FocusState private var focused: Bool

    init(fromCore: Bool = false) {
        self.fromCore = fromCore
    }

    static let suggestions: [String] = [
        "Analyze my business right now",
        "What should I do in the next 45 minutes?",
        "Start a mission: find 20 Douglas County businesses with outdated websites",
        "Capture an idea",
        "Search memory for …",
        "Open Vision",
        "Generate my briefing",
        "Remind me to call Bill's Tire tomorrow",
    ]

    var body: some View {
        ZStack {
            // ORBIT 2.0: Command opens from Home's ask bar, so it stands in Home's world, dimmed for reading
            ChromeStill(name: "home_bg")
                .ignoresSafeArea()
                .accessibilityHidden(true)
            LinearGradient(colors: [Color.black.opacity(0.45), Color.black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                CoreScreenHeader(kicker: "ORBIT COMMAND", title: "What do you need?") { close() }
                    .padding(.horizontal, 16).padding(.top, 14)
                inputBar.padding(.horizontal, 16).padding(.top, 12)
                if speech.listening || speech.problem != nil { micLine.padding(.horizontal, 20).padding(.top, 6) }
                controls.padding(.top, 8)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        if model.busy { busyCard }
                        if let e = model.error {
                            CoreErrorCard(message: e) { model.retryLast() }
                            agentButton
                        }
                        if let r = model.result { resultCard(r) }
                        if model.result == nil && !model.busy && model.error == nil { suggestionsList }
                        if !model.turns.isEmpty { historyList }
                        helpSection
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .sheet(item: $model.xray) { x in XRayView(name: x.name, url: x.url) }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $model.present) { s in CoreScreenView(screen: s) }
        .onChange(of: model.closeRequested) { _, v in
            if v { close() }
        }
        .task {
            model.fromCore = fromCore
            try? await Task.sleep(nanoseconds: 350_000_000)
            focused = true
        }
        .onDisappear {
            speech.onUtterance = nil
            speech.stop()
        }
    }

    // MARK: input

    private var inputBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "command").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.holoIce)
            TextField("", text: $text, prompt: Text("Ask, command, capture…").foregroundColor(.white.opacity(0.4)))
                .focused($focused)
                .submitLabel(.go)
                .onSubmit { send() }
                .foregroundStyle(.white)
                .frame(minHeight: 44)
            Button { toggleMic() } label: {
                Image(systemName: speech.listening ? "waveform" : "mic.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(speech.listening ? Color.red : Color.holoLilac)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(speech.listening ? "Stop listening" : "Speak a command")
            Button { send() } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(canSend ? Color.holoLilac : Color.white.opacity(0.25))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(!canSend)
            .accessibilityLabel("Run")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .holoLiquid(26, tint: .holoBlue)
        .background {
            // the glass command bar lights up while typing: a halo ring, not a shadow
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.holoBlue.opacity(focused ? 0.35 : 0.0), lineWidth: 4)
                .padding(-2)
        }
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.busy }

    private var micLine: some View {
        HStack(spacing: 6) {
            if speech.listening {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text(speech.partial.isEmpty ? "Listening…" : speech.partial)
                    .font(.footnote).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
            } else if let p = speech.problem {
                Text(p).font(.footnote).foregroundStyle(Color.orbitWarm).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PaletteMode.allCases) { m in modeChip(m) }
                }
                .padding(.horizontal, 16)
            }
            PaletteContextTrack(index: $model.contextIndex, stops: PaletteModel.contexts)
                .padding(.horizontal, 16)
        }
    }

    private func modeChip(_ m: PaletteMode) -> some View {
        let on = model.mode == m
        return Button {
            Haptics.select()
            model.mode = m
        } label: {
            Text(m.label).font(.system(size: 11, weight: .medium)).tracking(1.4)
                .foregroundStyle(on ? Color.white : Color.chromeText2)
                .padding(.horizontal, 14).frame(minHeight: 34)
                .chromeInsetCapsule(fill: 0.35)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Mode " + m.rawValue)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: results

    private var busyCard: some View {
        HStack(spacing: 10) {
            ProgressView().tint(.holoLilac)
            Text(model.busyLabel).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
            Spacer(minLength: 4)
            if let s = model.busySince {
                CoreElapsed(since: s).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.holoLilac)
            }
            Button {
                Haptics.tap()
                model.cancel()
            } label: {
                Image(systemName: "stop.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Stop waiting")
        }
        .padding(.leading, 14).padding(.vertical, 4)
        .chromeGlass(radius: 16)
    }

    private func resultTitle(_ r: PaletteResult) -> String {
        if r.agent { return "ROSE · FULL AGENT · PLAIN ANSWER" }
        if let t = r.think { return "ROSE · " + t.mode.uppercased() + " MODE" }
        return r.ok ? "DONE" : "COULDN'T DO IT"
    }

    private func resultCard(_ r: PaletteResult) -> some View {
        let tint: Color = r.ok ? (r.agent ? Color.holoMagenta : Color.holoViolet) : Color.orbitWarm
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ChromeCaps(resultTitle(r))
                Spacer(minLength: 4)
                if let t = r.think, t.seconds > 0 {
                    Text(CoreFormat.seconds(t.seconds)).font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Button {
                    Haptics.select()
                    speak.toggle()
                    if speak { OrbitVoice.shared.say(r.think?.answer ?? r.line) } else { OrbitVoice.shared.stop() }
                } label: {
                    Image(systemName: speak ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(speak ? Color.holoLilac : Color.white.opacity(0.5))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(speak ? "Speak answers: on" : "Speak answers: off")
            }
            Text("\u{201C}" + r.query + "\u{201D}").font(.footnote).foregroundStyle(.white.opacity(0.5)).lineLimit(3)
            if let t = r.think {
                Text(t.answer.isEmpty ? "Rose sent no answer text." : t.answer)
                    .font(.system(size: 19, weight: .regular)).foregroundStyle(Color.holoIce)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !t.detail.isEmpty {
                    Text(t.detail).font(.subheadline).foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !t.claims.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(t.claims) { c in ClaimRow(claim: c) }
                    }
                }
                ActionButtons(actions: t.actions) { a in model.perform(a) }
                if let n = model.note {
                    Text(n).font(.footnote).foregroundStyle(model.noteOK ? Color.orbitGood : Color.orbitWarm)
                }
                ActivityTrail(steps: t.activity)
            } else {
                Text(r.line).font(.system(size: 17, weight: .regular, design: .default))
                    .foregroundStyle(r.agent ? Color.holoIce : Color.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let s = r.open {
                    Button {
                        Haptics.tap()
                        model.presentScreen(s)
                    } label: {
                        Label("Open " + PaletteModel.name(s), systemImage: "arrow.up.forward.app")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoLilac)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .chromeInsetCapsule(fill: 0.35)
                    }
                    .buttonStyle(PressScale())
                }
                if let n = model.note {
                    Text(n).font(.footnote).foregroundStyle(model.noteOK ? Color.orbitGood : Color.orbitWarm)
                }
            }
            if !r.agent { agentButton }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.holoVoid.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .chromeGlass(radius: 22)
        .background { PaletteGhostPanes(tint: tint) }
        .rotation3DEffect(.degrees(4), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
        .padding(.top, 16)
    }

    private var agentButton: some View {
        Button {
            Haptics.tap()
            model.askAgent()
        } label: {
            Label("Ask Rose (full agent)", systemImage: "person.wave.2.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(Color.holoMagenta)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .chromeInsetCapsule(fill: 0.35)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .disabled(model.busy || model.lastQuery.isEmpty)
        .accessibilityHint("Sends the same words to Rose's full agent on the PC")
    }

    private var suggestionsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("TRY")
            ForEach(CommandPaletteView.suggestions, id: \.self) { s in
                Button { pick(s) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: CommandPaletteView.icon(for: s)).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.holoLilac.opacity(0.85)).frame(width: 20)
                        Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.88))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.white.opacity(0.3))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .chromeGlass(radius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
            }
        }
    }

    static func icon(for s: String) -> String {
        let l = s.lowercased()
        if l.hasPrefix("start a mission") { return "flag.checkered" }
        if l.hasPrefix("capture") { return "tray.and.arrow.down.fill" }
        if l.hasPrefix("search memory") { return "brain.head.profile" }
        if l.hasPrefix("open vision") { return "viewfinder" }
        if l.contains("briefing") { return "doc.text.fill" }
        if l.hasPrefix("remind") { return "bell.fill" }
        return "sparkles"
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("THIS SESSION")
            ForEach(Array(model.turns.reversed())) { t in
                Button {
                    Haptics.select()
                    text = t.q
                    focused = true
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.q).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                        Text(t.a).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .chromeGlass(radius: 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Puts this back in the field")
            }
        }
    }

    private var helpSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.select()
                showHelp.toggle()
            } label: {
                HStack {
                    ChromeCaps("WHAT HANDS DOES ON THE PHONE")
                    Spacer()
                    Image(systemName: showHelp ? "chevron.up" : "chevron.down").font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showHelp {
                ForEach(Hands.abilities, id: \.self) { a in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "hand.tap.fill").font(.system(size: 10)).foregroundStyle(Color.holoLilac.opacity(0.8))
                        Text(a).font(.caption).foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Anything else goes to Rose's intelligence core.").font(.caption2).foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    // MARK: doing

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !model.busy else { return }
        Haptics.tap()
        text = ""
        model.submit(t)
    }

    private func pick(_ s: String) {
        Haptics.tap()
        if s.hasSuffix("…") {
            text = String(s.dropLast()).trimmingCharacters(in: .whitespaces) + " "
            focused = true
            return
        }
        model.submit(s)
    }

    private func toggleMic() {
        Haptics.tap()
        if speech.listening {
            speech.stop()
            return
        }
        focused = false
        OrbitVoice.shared.stop()
        let m = model
        speech.onUtterance = { heard in m.submit(heard) }
        speech.start(continuous: false, hints: ["Rose", "ORBIT", "mission", "remember", "capture", "briefing"])
    }

    private func close() {
        speech.onUtterance = nil
        speech.stop()
        model.cancel()
        dismiss()
    }
}

/// Two fainter panes of glass stacked behind an answer card, receding upward (mood board panels 6 and 8).
struct PaletteGhostPanes: View {
    let tint: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            shape.fill(tint.opacity(0.05))
                .overlay(shape.strokeBorder(Holo.rim, lineWidth: 0.6))
                .opacity(0.45)
                .scaleEffect(x: 0.86, y: 1, anchor: .top)
                .offset(y: -16)
            shape.fill(tint.opacity(0.08))
                .overlay(shape.strokeBorder(Holo.rim, lineWidth: 0.7))
                .opacity(0.7)
                .scaleEffect(x: 0.93, y: 1, anchor: .top)
                .offset(y: -8)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// CHAT -> PROJECT -> MEMORY -> FULL: how much of Ethan's world Rose may read for this answer.
struct PaletteContextTrack: View {
    @Binding var index: Int
    let stops: [String]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
                Button {
                    Haptics.select()
                    index = i
                } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            HStack(spacing: 0) {
                                Rectangle().fill(i == 0 ? Color.clear : lineColor(i)).frame(height: 1.5)
                                Rectangle().fill(i == stops.count - 1 ? Color.clear : lineColor(i + 1)).frame(height: 1.5)
                            }
                            Circle()
                                .fill(i <= index ? Color.holoLilac : Color(white: 0.25))
                                .frame(width: i == index ? 14 : 9, height: i == index ? 14 : 9)
                                .background {
                                    Circle()
                                        .fill(RadialGradient(colors: [Color.holoLilac.opacity(i == index ? 0.55 : 0.0),
                                                                      Color.holoLilac.opacity(0.0)],
                                                             center: .center, startRadius: 2, endRadius: 14))
                                        .frame(width: 28, height: 28)
                                }
                        }
                        .frame(height: 16)
                        Text(s.uppercased()).font(.system(size: 9, weight: .medium)).tracking(1)
                            .foregroundStyle(i == index ? Color.white : Color.white.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context")
        .accessibilityValue(stops.indices.contains(index) ? stops[index] : "")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: index = min(stops.count - 1, index + 1)
            case .decrement: index = max(0, index - 1)
            default: break
            }
        }
    }

    private func lineColor(_ k: Int) -> Color {
        k <= index ? Color.holoLilac.opacity(0.7) : Color.white.opacity(0.12)
    }
}
