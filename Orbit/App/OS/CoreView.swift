import AVFoundation
import SwiftUI
import UIKit

// MARK: - Intelligence Core: the hub of ORBIT OS (a fullScreenCover from Home).
// The orb is Rose's mind. Tap it for a command, hold it to talk, swipe up for missions, swipe down for commands,
// double-tap to capture. Every number around it comes from Rose's PC, "–" until it answers.

/// What Core has open on top of itself.
enum CoreCover: Identifiable {
    case os(OSScreen), rose

    var id: String {
        switch self {
        case .os(let s): return "os-" + s.rawValue
        case .rose: return "rose"
        }
    }
}

@MainActor
final class CoreModel: ObservableObject {
    enum Phase: Equatable { case idle, thinking, error(String) }

    @Published var phase: Phase = .idle
    @Published var online: Bool?                    // nil until the first ping answers
    @Published var mission: MissionInfo?
    @Published var briefing: Briefing?
    @Published var briefError: String?
    @Published var heard = ""
    @Published var answer: ThinkResult?
    @Published var thinkingSince: Date?
    @Published var line: String?

    private var history: [(q: String, a: String)] = []
    private var asking: Task<Void, Never>?
    private var lastQuestion = ""

    /// Online flag + the current mission, every 15 s while Core is on screen (the caller's .task cancels it).
    func monitor() async {
        while !Task.isCancelled {
            let ok = await RoseAPI.ping()
            if Task.isCancelled { return }
            online = ok
            if ok {
                if let board = try? await OrbitOS.missions() { mission = board.active.first }
            } else {
                mission = nil                       // an unreachable PC has no "current" mission to show
            }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
        }
    }

    func loadBriefing() async {
        briefError = nil
        do {
            briefing = try await OrbitOS.briefing()
        } catch {
            if error is CancellationError { return }
            briefError = OrbitOS.explain(error)
        }
    }

    func think(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        lastQuestion = q
        heard = q
        answer = nil
        line = nil
        phase = .thinking
        thinkingSince = Date()
        SoundFX.shared.play(.think, volume: 0.5)
        asking?.cancel()
        let past = history
        asking = Task { [weak self] in
            do {
                let r = try await OrbitOS.think(q, mode: "auto", context: "memory", history: past, where: "core")
                guard let self, !Task.isCancelled else { return }
                self.finish(q, r)
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.fail(OrbitOS.explain(error))
            }
        }
    }

    private func finish(_ q: String, _ r: ThinkResult) {
        answer = r
        phase = .idle
        thinkingSince = nil
        history.append((q: q, a: r.answer))
        if history.count > 6 { history.removeFirst(history.count - 6) }
        SoundFX.shared.play(.done, volume: 0.7)
        OrbitVoice.shared.say(r.answer)
    }

    private func fail(_ message: String) {
        phase = .error(message)
        thinkingSince = nil
        SoundFX.shared.play(.error, volume: 0.7)
    }

    func retry() {
        guard !lastQuestion.isEmpty else { return }
        think(lastQuestion)
    }

    func clearAnswer() {
        answer = nil
        heard = ""
        if case .error = phase { phase = .idle }
        OrbitVoice.shared.stop()
    }

    func cancelAll() {
        asking?.cancel()
        asking = nil
        if phase == .thinking { phase = .idle }
        thinkingSince = nil
    }

    var errorText: String? {
        if case .error(let e) = phase { return e }
        return nil
    }
}

struct CoreView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var model = CoreModel()
    @StateObject private var speech = LiveSpeech()
    @State private var cover: CoreCover?
    @State private var palette = false
    @State private var xray: CoreXRayTarget?
    // gesture bookkeeping (one DragGesture reads tap, double-tap, hold and swipes)
    @State private var pressAt: Date?
    @State private var pressToken = UUID()
    @State private var pressMove: CGSize = .zero
    @State private var talking = false
    @State private var lastTap: Date?
    @State private var tapToken = UUID()
    @State private var lift: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            // ORBIT HOLO: the 3D crystal orb stands in the middle of the FULL screen (HoloStage .standard centres its
            // hero), so the ring of glass buttons is laid out around the full-screen centre, not the safe area's.
            let safeTop: CGFloat = g.safeAreaInsets.top
            let fullH: CGFloat = g.size.height + safeTop + g.safeAreaInsets.bottom
            let cy: CGFloat = fullH * 0.5 - safeTop
            let roomy: Bool = g.size.height >= 740
            let panelRoom: CGFloat = roomy ? 214 : 110
            let rx: CGFloat = max(108, min((g.size.width - 100) / 2, 150))
            let ryUp: CGFloat = cy - 122 - 37
            let ryDown: CGFloat = g.size.height - panelRoom - 64 - 37 - cy
            let ryFit: CGFloat = min(rx * 1.05, min(ryUp, ryDown))
            let ry: CGFloat = max(84, ryFit)
            let inner: CGFloat = max(132, 2 * min(rx, ry) - 78)
            ZStack(alignment: .top) {
                stage
                VStack(spacing: 0) {
                    topBar
                    clock.padding(.top, 4)
                    Spacer(minLength: 4)
                    infoPanel(roomy: roomy)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .frame(width: g.size.width, height: g.size.height)
                .sheet(item: $xray) { x in XRayView(name: x.name, url: x.url) }

                hud(rx: rx, ry: ry, inner: inner)
                    .overlay(alignment: .bottom) {
                        // the status hangs just under the ring (its top on the ring's bottom edge)
                        statusLine
                            .padding(.horizontal, 16)
                            .alignmentGuide(.bottom) { d in d[.top] }
                    }
                    .position(x: g.size.width / 2, y: cy)

                if let r = model.answer {
                    VStack {
                        Spacer()
                        answerCard(r)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: model.answer != nil)
            .sheet(isPresented: $palette) { CommandPaletteView(fromCore: true) }
        }
        .background(Color.holoVoid.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $cover) { c in coverView(c) }
        .task { await model.monitor() }
        .task { await model.loadBriefing() }
        .onDisappear {
            stopListening()
        }
    }

    /// The one live 3D stage: the crystal orb on its pedestal, full screen. It pauses under any cover or sheet.
    private var stage: some View {
        let hidden: Bool = cover != nil || palette || xray != nil
        return ZStack {
            HoloStage(hero: .orb, energy: stageEnergy, tint: coreTint, paused: hidden, camera: .standard)
            TimelineView(.everyMinute) { ctx in
                // after 9 pm the room dims a touch (re-evaluated once a minute, nothing animates)
                Color.black.opacity(CoreView.isNight(ctx.date) ? 0.22 : 0)
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// How alive the orb is: the mic level while listening, 0.6 thinking, embers on error.
    private var stageEnergy: CGFloat {
        switch mood {
        case .listening: return max(0.25, min(1, speech.level))
        case .thinking: return 0.6
        case .error: return 0.08
        case .idle: return model.mission?.running == true ? 0.3 : 0.14
        }
    }

    /// The colour of the whole Core follows Rose's state: violet idle, electric blue listening, magenta thinking.
    private var coreTint: Color {
        switch mood {
        case .listening: return .holoBlue
        case .thinking: return .holoMagenta
        case .error: return .orbitHot
        case .idle: return .holoViolet
        }
    }

    static func isNight(_ d: Date) -> Bool {
        let h = Calendar.current.component(.hour, from: d)
        return h >= 21 || h < 6
    }

    @ViewBuilder
    private func coverView(_ c: CoreCover) -> some View {
        switch c {
        case .os(let s): CoreScreenView(screen: s)
        case .rose: VoiceView()
        }
    }

    // MARK: top

    private var topBar: some View {
        HStack {
            CoreFloat(yaw: 8, delay: 0.4) { onlinePill }
            Spacer()
            CoreCloseButton { close() }
        }
    }

    private var onlinePill: some View {
        let on = model.online
        let color: Color = on == true ? .orbitGood : (on == false ? .orbitHot : CoreStyle.silver)
        let text: String = on == true ? "INTELLIGENCE ONLINE" : (on == false ? "INTELLIGENCE OFFLINE" : "CONNECTING…")
        return HStack(spacing: 7) {
            ZStack {
                Circle().fill(RadialGradient(colors: [color.opacity(0.55), color.opacity(0.0)], center: .center,
                                             startRadius: 1, endRadius: 8))
                    .frame(width: 16, height: 16)
                Circle().fill(color).frame(width: 6, height: 6)
            }
            Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.8).foregroundStyle(color)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .holoGlass(17, tint: color, blur: false)
        .accessibilityElement(children: .combine)
    }

    private var clock: some View {
        CoreFloat(pitch: -8, delay: 1.1) {
            TimelineView(.everyMinute) { ctx in
                VStack(spacing: 3) {
                    HoloLabel(CoreFormat.day(ctx.date), tint: .holoIce)
                    Text(CoreFormat.clock(ctx.date))
                        .font(.system(size: 30, weight: .ultraLight)).monospacedDigit()
                        .tracking(2)
                        .foregroundStyle(Holo.title)
                }
                .padding(.horizontal, 24).padding(.vertical, 8)
                .holoLiquid(22, tint: .holoBlue)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: the core

    private var mood: CoreOrbStage.Mood {
        if speech.listening { return .listening }
        switch model.phase {
        case .thinking: return .thinking
        case .error: return .error
        case .idle: return speech.problem != nil ? .error : .idle
        }
    }

    /// The circular HUD: faint HUD ellipses, the crystal core in the middle, a ring of glass buttons around it.
    private func hud(rx: CGFloat, ry: CGFloat, inner: CGFloat) -> some View {
        let items: [CoreRingItem] = ringItems
        let n: Double = Double(items.count)
        return ZStack {
            CoreHUDRings(rx: rx, ry: ry)
            coreArea(inner)
            ZStack {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    let a: Double = (Double(i) + 0.5) / n * 2 * Double.pi - Double.pi / 2
                    let x: CGFloat = rx * CGFloat(cos(a))
                    let y: CGFloat = ry * CGFloat(sin(a))
                    HoloOrbButton(icon: item.icon, label: item.label, tint: item.tint, size: 48, action: item.action)
                        .offset(x: x, y: y)
                }
            }
            .modifier(CoreBob(delay: 0.2))      // ONE drift for the whole ring (eight separate ones cost frames)
        }
        .frame(maxWidth: .infinity)
        .frame(height: ry * 2 + 74)
    }

    private var ringItems: [CoreRingItem] {
        [
            CoreRingItem(label: "Vision", icon: "viewfinder", tint: .holoBlue) { open(.vision) },
            CoreRingItem(label: "Capture", icon: "tray.and.arrow.down.fill", tint: .holoIce) { open(.capture) },
            CoreRingItem(label: "Missions", icon: "flag.checkered", tint: .holoViolet) { open(.missions) },
            CoreRingItem(label: "Memory", icon: "brain.head.profile", tint: .holoLilac) { open(.memory) },
            CoreRingItem(label: "Briefing", icon: "doc.text.fill", tint: .holoBlue) { open(.briefing) },
            CoreRingItem(label: "Decisions", icon: "archivebox.fill", tint: .holoViolet) { open(.decisions) },
            CoreRingItem(label: "Co-Pilot", icon: "person.2.wave.2.fill", tint: .holoMagenta) { open(.copilot) },
            CoreRingItem(label: "Rose", icon: "waveform", tint: .holoMagenta) {
                stopListening()
                cover = .rose
            },
        ]
    }

    private func coreArea(_ inner: CGFloat) -> some View {
        // the gesture lives on this fixed frame; only the stage inside follows the finger (no feedback loop)
        ZStack {
            CoreOrbStage(mood: mood, level: speech.level, missionRunning: model.mission?.running == true,
                         paused: cover != nil, size: inner)
                .offset(y: lift)
        }
            .frame(width: inner, height: inner)
            .contentShape(Circle())
            .gesture(coreGesture)
            .accessibilityElement()
            .accessibilityLabel("Intelligence core")
            .accessibilityHint("Opens ORBIT Command. Hold to talk to Rose. Swipe up for missions. Double-tap to capture.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openPalette() }
            .accessibilityAction(named: Text("Talk to Rose")) { cover = .rose }
            .accessibilityAction(named: Text("Missions")) { open(.missions) }
            .accessibilityAction(named: Text("Capture")) { open(.capture) }
    }

    private var coreGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in pressChanged(v.translation) }
            .onEnded { v in pressEnded(v.translation) }
    }

    private func pressChanged(_ t: CGSize) {
        if pressAt == nil {
            pressAt = Date()
            pressMove = .zero
            let tok = UUID()
            pressToken = tok
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard pressToken == tok, pressAt != nil, !talking else { return }
                let moved: CGFloat = (pressMove.width * pressMove.width + pressMove.height * pressMove.height).squareRoot()
                guard moved < 14 else { return }
                beginTalk()
            }
        }
        pressMove = t
        if !talking && !reduceMotion {
            lift = max(-40, min(40, t.height * 0.25))
        }
    }

    private func pressEnded(_ t: CGSize) {
        pressToken = UUID()                         // a hold that hasn't fired yet never will
        let held: TimeInterval = pressAt.map { Date().timeIntervalSince($0) } ?? 0
        pressAt = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { lift = 0 }
        if talking {
            endTalk()
            return
        }
        let dx = t.width
        let dy = t.height
        if abs(dy) > 60 && abs(dy) > abs(dx) {
            if dy < 0 { open(.missions) } else { openPalette() }
            return
        }
        let moved: CGFloat = (dx * dx + dy * dy).squareRoot()
        guard moved < 14, held < 0.6 else { return }
        tapped()
    }

    /// A single tap waits 0.3 s to see whether a second one follows.
    private func tapped() {
        let now = Date()
        if let last = lastTap, now.timeIntervalSince(last) < 0.3 {
            lastTap = nil
            tapToken = UUID()
            open(.capture)
            return
        }
        lastTap = now
        let tok = UUID()
        tapToken = tok
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard tapToken == tok else { return }
            lastTap = nil
            openPalette()
        }
    }

    /// Push-to-talk: command mode, one utterance, straight to Rose's core.
    private func beginTalk() {
        talking = true
        Haptics.select()
        OrbitVoice.shared.stop()
        model.clearAnswer()
        let m = model
        speech.onUtterance = { text in m.think(text) }
        speech.start(continuous: false, hints: ["Rose", "ORBIT", "mission", "Umpqua Web Works", "Roseburg", "Douglas County"])
    }

    /// Let go: give the recognizer half a second to catch the last word, then send what it heard.
    /// Nothing heard yet: command mode keeps listening and closes itself after a pause.
    private func endTalk() {
        talking = false
        guard speech.listening else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard speech.listening, !talking else { return }
            let heard = speech.partial.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty else { return }
            speech.onUtterance = nil
            speech.stop()
            model.think(heard)
        }
    }

    private func stopListening() {
        speech.onUtterance = nil
        speech.stop()
        talking = false
    }

    // MARK: status under the core

    private var statusLine: some View {
        VStack(spacing: 4) {
            if speech.listening {
                HoloWaveform(level: speech.level, tint: .holoIce)
                    .frame(width: 220, height: 30)
                HStack(spacing: 6) {
                    ZStack {
                        Circle().fill(RadialGradient(colors: [Color.red.opacity(0.6), Color.red.opacity(0.0)],
                                                     center: .center, startRadius: 1, endRadius: 7))
                            .frame(width: 14, height: 14)
                        Circle().fill(Color.red).frame(width: 6, height: 6)
                    }
                    HoloLabel("LISTENING · " + speech.route, tint: .holoIce)
                }
                if !speech.partial.isEmpty {
                    Text("\u{201C}" + speech.partial + "\u{201D}")
                        .font(.footnote).foregroundStyle(Color.holoIce.opacity(0.9))
                        .lineLimit(2).multilineTextAlignment(.center)
                }
            } else if model.phase == .thinking, let since = model.thinkingSince {
                HStack(spacing: 6) {
                    HoloLabel("ROSE IS THINKING · CONTEXT: MEMORY ·", tint: .holoLilac)
                    CoreElapsed(since: since)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.holoIce)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .holoGlass(14, tint: .holoMagenta)
                if !model.heard.isEmpty {
                    Text("\u{201C}" + model.heard + "\u{201D}")
                        .font(.footnote).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            } else if let e = model.errorText {
                HStack(spacing: 10) {
                    Text(e).font(.footnote).foregroundStyle(Color.orbitHot).lineLimit(2)
                    Button {
                        Haptics.tap()
                        model.retry()
                    } label: {
                        Text("Retry").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .coreHoloCapsule(.orbitHot)
                    }
                    .buttonStyle(PressScale())
                }
            } else if let p = speech.problem {
                Text(p).font(.footnote).foregroundStyle(Color.orbitWarm).lineLimit(2).multilineTextAlignment(.center)
            } else if let l = model.line {
                Text(l).font(.footnote).foregroundStyle(Color.holoIce.opacity(0.8)).lineLimit(2).multilineTextAlignment(.center)
            } else {
                HoloLabel("TAP · HOLD TO TALK · SWIPE UP FOR MISSIONS", tint: Color.holoIce.opacity(0.7))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: around the core

    /// Floating holo glass panels leaning toward the core (mood board panels 6 and 8). Small phones keep the two
    /// cards and drop the priorities pane so the ring never collides with them.
    private func infoPanel(roomy: Bool) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                CoreFloat(yaw: 12, delay: 0.2) { missionCard }
                CoreFloat(yaw: -12, delay: 0.9) { gapCard }
            }
            if roomy {
                CoreFloat(pitch: 12, delay: 1.5) { prioritiesCard }
            }
        }
    }

    private var missionCard: some View {
        Button { open(.missions) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HoloLabel("MISSION", tint: .holoLilac)
                if let m = model.mission {
                    Text(m.title.isEmpty ? m.goal : m.title)
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(m.stepsTotal > 0 ? "\(m.status.uppercased()) · \(m.stepsDone)/\(m.stepsTotal)" : m.status.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.holoIce.opacity(0.9))
                } else {
                    Text(model.online == true ? "No mission running" : "–")
                        .font(.footnote).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .padding(11)
            .holoGlass(16, tint: .holoViolet, blur: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityHint("Opens Mission Control")
    }

    private var gapCard: some View {
        Button { open(.briefing) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HoloLabel("REALITY GAP", tint: .holoIce)
                if let r = model.briefing?.reality, r.target > 0 {
                    Text(CoreFormat.money(r.gap))
                        .font(.system(size: 18, weight: .light, design: .rounded)).foregroundStyle(Holo.title)
                    Text("\(CoreFormat.money(r.actual)) of \(CoreFormat.money(r.target)) · \(r.daysLeft) d left")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Text("–").font(.system(size: 18, weight: .light, design: .rounded))
                        .foregroundStyle(Color.holoIce.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .padding(11)
            .holoGlass(16, tint: .holoBlue, blur: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityHint("Opens the briefing")
    }

    private var prioritiesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HoloLabel("TODAY'S PRIORITIES", tint: .holoLilac)
            if let b = model.briefing, !b.priorities.isEmpty {
                ForEach(Array(b.priorities.prefix(3).enumerated()), id: \.offset) { i, p in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("0\(i + 1)").font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundStyle(Color.holoLilac)
                        Text(p).font(.footnote).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
                    }
                }
            } else if let e = model.briefError {
                HStack(spacing: 10) {
                    Text(e).font(.caption).foregroundStyle(Color.orbitWarm).lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        Haptics.tap()
                        Task { await model.loadBriefing() }
                    } label: {
                        Text("Retry").font(.caption.weight(.semibold)).foregroundStyle(Color.orbitWarm)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .coreHoloCapsule(.orbitWarm, lit: false)
                    }
                    .buttonStyle(PressScale())
                }
            } else {
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 8) {
                        Text("0\(i + 1)").font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundStyle(Color.holoLilac.opacity(0.5))
                        Text("–").font(.footnote).foregroundStyle(.white.opacity(0.4))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .holoGlass(16, tint: .holoBlue, blur: false)
    }

    // MARK: the answer to a push-to-talk question

    private func answerCard(_ r: ThinkResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HoloLabel("ROSE · ANSWER", tint: .holoLilac)
                if r.seconds > 0 {
                    Text(CoreFormat.seconds(r.seconds)).font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                Button {
                    Haptics.tap()
                    OrbitVoice.shared.stop()
                } label: {
                    Image(systemName: "speaker.slash.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Stop speaking")
                CoreCloseButton { model.clearAnswer() }
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if !model.heard.isEmpty {
                        Text("\u{201C}" + model.heard + "\u{201D}").font(.footnote).foregroundStyle(.white.opacity(0.55))
                    }
                    Text(r.answer.isEmpty ? "Rose sent no answer text." : r.answer)
                        .font(.system(size: 19, weight: .regular, design: .serif))
                        .foregroundStyle(Color.holoIce)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if !r.detail.isEmpty {
                        Text(r.detail).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(r.claims) { c in ClaimRow(claim: c) }
                    ActionButtons(actions: r.actions) { a in run(a) }
                    ActivityTrail(steps: r.activity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
        }
        .padding(14)
        .background(Color.holoVoid.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .holoLiquid(22, tint: .holoViolet)
        .background {
            // a second pane of glass behind the answer: layered panels, as on the mood board
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.holoViolet.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Holo.rim, lineWidth: 0.6))
                .opacity(0.6)
                .scaleEffect(x: 0.92, y: 1, anchor: .top)
                .offset(y: -10)
                .allowsHitTesting(false)
        }
    }

    // MARK: opening things

    private func run(_ a: OSAction) {
        Task { @MainActor in
            let o = await ActionRunner.perform(a)
            handle(o)
        }
    }

    private func handle(_ o: ActionOutcome) {
        switch o {
        case .show(let s):
            open(s)
        case .xray(let name, let url):
            xray = CoreXRayTarget(name: name, url: url)
        case .ask(let q):
            model.clearAnswer()
            model.think(q)
        case .done(let l):
            model.line = l
            SoundFX.shared.play(.done, volume: 0.6)
        case .failed(let l):
            model.line = l
            SoundFX.shared.play(.error, volume: 0.6)
        }
    }

    private func open(_ s: OSScreen) {
        stopListening()
        switch s {
        case .palette:
            openPalette()
        case .core:
            model.line = "You're in the Core."
        case .capture:
            SoundFX.shared.play(.capture, volume: 0.7)
            cover = .os(.capture)
        default:
            cover = .os(s)
        }
    }

    private func openPalette() {
        stopListening()
        SoundFX.shared.play(.palette, volume: 0.7)
        palette = true
    }

    private func close() {
        stopListening()
        OrbitVoice.shared.stop()
        model.cancelAll()
        dismiss()
    }
}

/// The core's glass lens over the 3D orb (the orb itself is the HoloStage behind Core): a halo in Rose's colour,
/// a crystal rim that swells with the mic and follows the finger, a mission ring, a red ring when Rose is hurt.
/// Nothing here runs a timeline: it only redraws when its inputs change.
struct CoreOrbStage: View {
    enum Mood: Equatable { case idle, listening, thinking, error }

    let mood: Mood
    let level: CGFloat
    let missionRunning: Bool
    let paused: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lit: Double = Double(orbEnergy)
        let haloTop: Double = 0.08 + 0.22 * lit
        let halo = RadialGradient(colors: [tint.opacity(haloTop), tint.opacity(0.0)],
                                  center: .center, startRadius: size * 0.22, endRadius: size * 0.62)
        let heard: CGFloat = mood == .listening && !reduceMotion ? min(1, max(0, level)) : 0
        let swell: CGFloat = 1 + 0.08 * heard
        return ZStack {
            Circle()
                .fill(halo)
                .frame(width: size * 1.24, height: size * 1.24)
            Circle()
                .strokeBorder(Holo.rim, lineWidth: 0.8)
                .opacity(0.30 + 0.45 * lit)
                .frame(width: size * 0.9, height: size * 0.9)
                .scaleEffect(swell)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: heard)
            if missionRunning {
                // a running mission: a dashed blue orbit just outside the lens
                Circle()
                    .stroke(Color.holoBlue.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 7]))
                    .frame(width: size * 1.06, height: size * 1.06)
            }
            if mood == .error {
                Circle().stroke(Color.orbitHot.opacity(0.75), lineWidth: 1.2)
                    .frame(width: size * 0.64, height: size * 0.64)
                Circle().stroke(Color.orbitHot.opacity(0.18), lineWidth: 5)
                    .frame(width: size * 0.64, height: size * 0.64)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    private var orbEnergy: CGFloat {
        switch mood {
        case .listening: return 0.9
        case .thinking: return 0.6
        case .idle: return missionRunning ? 0.3 : 0.14
        case .error: return 0.06
        }
    }

    private var tint: Color {
        switch mood {
        case .listening: return .holoBlue
        case .thinking: return .holoMagenta
        case .idle: return .holoViolet
        case .error: return .orbitHot
        }
    }
}

/// A running mission: a few small lights orbit the core on a tilted ring.
struct CoreParticles: View {
    let t: Double

    var body: some View {
        Canvas { ctx, size in
            let cx = Double(size.width) / 2
            let cy = Double(size.height) / 2
            let rx = Double(size.width) / 2 * 0.92
            let ry = rx * 0.36
            for i in 0..<6 {
                let speed: Double = 0.5 + Double(i % 3) * 0.12
                let a: Double = t * speed + Double(i) * (Double.pi / 3)
                let x: Double = cx + cos(a) * rx
                let y: Double = cy + sin(a) * ry
                let front: Bool = sin(a) > 0
                let r: Double = front ? 2.6 : 1.6
                let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                let dot: Color = i % 2 == 0 ? Color.holoIce : Color.holoLilac
                ctx.fill(Path(ellipseIn: rect), with: .color(dot.opacity(front ? 0.95 : 0.4)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CoreTile: View {
    let label: String
    let icon: String
    var tint: Color = .holoLilac
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
                    .frame(height: 20)
                Text(label).font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .holoGlass(14, tint: tint, blur: false)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label.capitalized)
    }
}

/// One glass button on the ring around the core.
struct CoreRingItem {
    let label: String
    let icon: String
    let tint: Color
    let action: () -> Void
}

/// The HUD behind the radial menu (mood board panel 2): a dashed track through the buttons, an inner ring, a halo.
struct CoreHUDRings: View {
    let rx: CGFloat
    let ry: CGFloat

    var body: some View {
        let inner = LinearGradient(colors: [Color.holoIce.opacity(0.30), Color.holoViolet.opacity(0.04),
                                            Color.holoBlue.opacity(0.24)],
                                   startPoint: .top, endPoint: .bottom)
        let track = AngularGradient(colors: [Color.holoIce.opacity(0.0), Color.holoIce.opacity(0.55),
                                             Color.holoViolet.opacity(0.25), Color.holoBlue.opacity(0.0),
                                             Color.holoLilac.opacity(0.45), Color.holoIce.opacity(0.0)],
                                    center: .center)
        return ZStack {
            Ellipse()
                .stroke(Color.holoBlue.opacity(0.06), lineWidth: 12)
                .frame(width: rx * 2 + 28, height: ry * 2 + 28)
            Ellipse()
                .stroke(track, lineWidth: 1)
                .frame(width: rx * 2 + 28, height: ry * 2 + 28)
            Ellipse()
                .stroke(Color.holoLilac.opacity(0.22), style: StrokeStyle(lineWidth: 0.8, dash: [2, 5]))
                .frame(width: rx * 2, height: ry * 2)
            Ellipse()
                .stroke(inner, lineWidth: 0.8)
                .frame(width: max(20, rx * 2 - 66), height: max(20, ry * 2 - 66))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A gentle drift for the glass buttons around the core (still under Reduce Motion).
struct CoreBob: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    func body(content: Content) -> some View {
        let dy: CGFloat = reduceMotion ? 0 : (up ? -3 : 3)
        return content
            .offset(y: dy)
            .onAppear {
                guard !reduceMotion, !up else { return }
                withAnimation(.easeInOut(duration: 2.6 + delay * 0.3).repeatForever(autoreverses: true).delay(delay)) {
                    up = true
                }
            }
    }
}

/// A Core panel floating in 3D (mood board panels 6 and 8): a fixed lean toward the core. No Tilt observer and no
/// per-panel animation: the live 3D stage behind carries the motion, the panels stay cheap. (`delay` is kept for
/// callers; it no longer staggers anything.)
struct CoreFloat<Content: View>: View {
    var yaw: Double
    var pitch: Double
    var delay: Double
    let content: Content

    init(yaw: Double = 0, pitch: Double = 0, delay: Double = 0, @ViewBuilder content: () -> Content) {
        self.yaw = yaw
        self.pitch = pitch
        self.delay = delay
        self.content = content()
    }

    var body: some View {
        content
            .rotation3DEffect(.degrees(yaw), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
            .rotation3DEffect(.degrees(pitch), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.55)
    }
}

/// ORBIT HOLO capsule: a tinted glass body, a bright rim and a soft bloom (replaces flat filled capsules).
struct CoreHoloCapsule: ViewModifier {
    var tint: Color = .holoViolet
    var lit = true

    func body(content: Content) -> some View {
        // ORBIT 2.0: dark glass with the thin chrome rim; a lit (primary) capsule carries a faint ice wash
        let wash: Double = lit ? 0.16 : 0.0
        let floor: Double = lit ? 0.5 : 0.42
        let fill = LinearGradient(colors: [Color.chromeIce.opacity(wash), Color.black.opacity(floor)],
                                  startPoint: .top, endPoint: .bottom)
        let rimWidth: CGFloat = lit ? 1.0 : 0.8
        return content
            .background { Capsule().fill(fill) }
            .overlay { Capsule().strokeBorder(Chrome.rim, lineWidth: rimWidth) }
    }
}

extension View {
    /// Glass capsule for primary and secondary actions on ORBIT OS screens.
    func coreHoloCapsule(_ tint: Color = .holoViolet, lit: Bool = true) -> some View {
        modifier(CoreHoloCapsule(tint: tint, lit: lit))
    }
}

// MARK: - Shared ORBIT OS pieces (every OS screen uses these)

/// Opens any ORBIT OS screen by its OSScreen value (Core, the palette and Rose's actions all use it).
struct CoreScreenView: View {
    let screen: OSScreen

    var body: some View {
        switch screen {
        case .vision: VisionView()
        case .core: CoreView()
        case .palette: CommandPaletteView()
        case .capture: CaptureView()
        case .missions: MissionsView()
        case .memory: MemoryView()
        case .decisions: DecisionsView()
        case .briefing: BriefingView()
        case .copilot: CoPilotView()
        }
    }
}

struct CoreXRayTarget: Identifiable {
    let id = UUID()
    let name: String
    let url: String
}

enum CoreStyle {
    static let obsidian = Color.holoVoid
    static let panel = Color.holoNight
    static let silver = Color(red: 0.76, green: 0.80, blue: 0.92)     // ice-silver, tuned to the holo palette
}

enum CoreFormat {
    private static let moneyF: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.locale = Locale(identifier: "en_US")
        f.maximumFractionDigits = 0
        return f
    }()

    private static let intF: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    private static let clockF: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "h:mm a"
        return f
    }()

    private static let dayF: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE, MMMM d"
        return f
    }()

    private static let relF: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static func money(_ v: Double) -> String {
        guard v.isFinite else { return "–" }
        return moneyF.string(from: NSNumber(value: v)) ?? String(format: "$%.0f", v)
    }

    static func number(_ v: Int) -> String { intF.string(from: NSNumber(value: v)) ?? String(v) }

    static func clock(_ d: Date) -> String { clockF.string(from: d) }

    static func day(_ d: Date) -> String { dayF.string(from: d).uppercased() }

    /// "3 hr. ago" from epoch seconds; "" when the server sent no time.
    static func ago(_ epoch: Double) -> String {
        guard epoch > 0 else { return "" }
        return relF.localizedString(for: Date(timeIntervalSince1970: epoch), relativeTo: Date())
    }

    static func seconds(_ s: Double) -> String { String(format: "%.1f s", s) }
}

/// The holo void for sheets and fallbacks: a soft nebula and star dust drawn ONCE (no twinkle timeline), the beam
/// only where asked; `dim` at night. Full OS screens stand on a HoloStage instead.
struct CoreBackdrop: View {
    var tint: Color = .holoViolet
    var dim = false
    var beam = false

    var body: some View {
        ZStack {
            HoloBackground(tint: tint, beam: beam, stars: false, center: UnitPoint(x: 0.5, y: 0.16))
            CoreStarDust()
            if dim {
                Color.black.opacity(0.25).ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Deterministic star dust drawn once: a Canvas with no timeline only redraws when its size changes.
struct CoreStarDust: View {
    var count = 90

    var body: some View {
        Canvas { ctx, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            for _ in 0..<count {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let x: CGFloat = CGFloat(Double((seed >> 33) % 10_000) / 10_000.0) * size.width
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let y: CGFloat = CGFloat(Double((seed >> 33) % 10_000) / 10_000.0) * size.height
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let a: Double = 0.2 + Double((seed >> 33) % 1000) / 1000.0 * 0.6
                let r: CGFloat = (seed >> 40) % 7 == 0 ? 1.3 : 0.7
                let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(Color.holoIce.opacity(a)))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CoreCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            // ORBIT 2.0: the same round chrome-glass button as the shell's
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.chromeText)
                .frame(width: 38, height: 38)
                .chromeGlassCircle()
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Close")
    }
}

/// Kicker + title + close, the top of every OS screen.
struct CoreScreenHeader: View {
    let kicker: String
    let title: String
    var tint: Color = .holoLilac
    let close: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                ChromeCaps(kicker)
                // ORBIT 2.0 header: thin caps kicker over a light title (no glow: this header scrolls)
                Text(title)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            CoreCloseButton(action: close)
        }
    }
}

/// An honest error, word for word from the server or the network, with a Retry when one makes sense.
struct CoreErrorCard: View {
    let message: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(Color.orbitWarm)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                Button {
                    Haptics.tap()
                    retry()
                } label: {
                    Text("Retry").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 22).frame(minHeight: 44)
                        .coreHoloCapsule(.orbitWarm)
                }
                .buttonStyle(PressScale())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .holoGlass(18, tint: .orbitWarm)
    }
}

struct CoreChip: View {
    let text: String
    var tint: Color = .holoLilac
    var filled = false

    var body: some View {
        let top: Double = filled ? 0.55 : 0.16
        let fill = LinearGradient(colors: [tint.opacity(top), Color.holoVoid.opacity(0.5)], startPoint: .top, endPoint: .bottom)
        let rim = LinearGradient(colors: [Color.white.opacity(0.6), tint.opacity(0.5)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
        return Text(text.uppercased())
            .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.4)
            .foregroundStyle(filled ? Color.white : tint)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background { Capsule().fill(fill) }
            .overlay { Capsule().strokeBorder(rim, lineWidth: 0.7) }
            .lineLimit(1)
    }
}

/// Real elapsed seconds since `since`, ticking once a second.
struct CoreElapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(since)))
            Text("\(s) s").monospacedDigit()
        }
    }
}
