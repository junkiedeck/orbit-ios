import AVFoundation
import SwiftUI
import UIKit

// MARK: - Brain Lab: 60-second money math lessons in the "genius equation edit" style, narrated by Rose.
// Pick a glowing card; the player builds the equation term by term, draws the graph live, ticks on every beat
// and lands a punchline number that counts up. Rose's voice comes from the PC (cached on the phone after the
// first play); without it the lesson runs on captions alone.

/// Entry point: the lesson picker.
struct BrainLabView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pick: BrainLabPick?
    @State private var shown = false
    @State private var shimmer = false
    @AppStorage("brainlab.done") private var doneList = ""

    init() {}

    private var doneIDs: Set<Int> { Set(doneList.split(separator: ",").compactMap { Int($0) }) }

    private var goalLine: String {
        let calls = BrainLabFmt.whole(BrainLabMath.callsPerDay)
        let goal = BrainLabFmt.money(BrainLabMath.mrrGoal)
        return "\(calls) calls a day · 3 paying clients · \(goal) MRR by Feb 28"
    }

    var body: some View {
        ZStack {
            // ORBIT HOLO: the still stage with the crystal lotus (rendered once; nothing redraws behind the cards)
            VerticalsStage(hero: .lotus, tint: .holoViolet)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    header
                    ForEach(BrainLabCatalog.all.indices, id: \.self) { i in
                        card(BrainLabCatalog.all[i], i)
                    }
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
        }
        .fullScreenCover(item: $pick) { p in BrainLabPlayer(startIndex: p.id) }
        .preferredColorScheme(.dark)
        .onAppear {
            shown = true
            // one beam of light sweeps the cards once (a forever shimmer kept every masked card redrawing)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                withAnimation(.easeInOut(duration: 1.6)) { shimmer = true }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Spacer()
                VerticalsOrbClose(label: "Close Brain Lab") { dismiss() }
            }
            // the stage's crystal lotus shows through here (the old per-frame hero canvas is gone)
            Color.clear
                .frame(height: 70)
                .accessibilityHidden(true)
            HoloTitle("BRAIN LAB", size: 34)
            Text("60-second money math. Narrated by Rose.")
                .font(.subheadline)
                .foregroundStyle(Color.holoIce.opacity(0.7))
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            HoloLabel("The goals")
            Text(goalLine)
                .font(.footnote)
                .foregroundStyle(Color.holoIce.opacity(0.72))
                .multilineTextAlignment(.center)
        }
        .padding(.top, 10)
    }

    private func card(_ l: BrainLabLesson, _ i: Int) -> some View {
        let done = doneIDs.contains(l.id)
        return Button {
            Haptics.tap()
            SoundFX.shared.play(.whoosh, volume: 0.6)
            pick = BrainLabPick(id: i)
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [l.tint.opacity(0.45), l.tint.opacity(0)],
                                                 center: .center, startRadius: 10, endRadius: 40))
                        .frame(width: 80, height: 80)
                    Circle().fill(Holo.orbFill(l.tint, active: true))
                    Circle().strokeBorder(Holo.rim, lineWidth: 1)
                    Circle()
                        .trim(from: 0.58, to: 0.86)
                        .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .padding(5)
                    Image(systemName: l.icon)
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(LinearGradient(colors: [Color.white, l.tint], startPoint: .top, endPoint: .bottom))
                }
                .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(String(format: "%02d", l.id))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(l.tint)
                        if l.graph == .funnel {
                            Text("START HERE")
                                .font(.system(size: 9, weight: .heavy))
                                .tracking(1.5)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .verticalsCrystalCapsule(.holoMagenta)
                        }
                        if done {
                            Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(Color.holoIce)
                        }
                    }
                    Text(l.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(l.preview)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(l.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(l.punchText(l.punch))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(MoneyGold.face)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    ZStack {
                        Circle().fill(Holo.orbFill(l.tint, active: true))
                        Circle().strokeBorder(Holo.rim, lineWidth: 0.8)
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 32, height: 32)
                }
                .frame(maxWidth: 92, alignment: .trailing)
            }
            .padding(16)
            .overlay {
                LinearGradient(colors: [.clear, Color.holoIce.opacity(0.14), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 90)
                    .offset(x: shimmer ? 320 : -320)
                    .opacity(shimmer ? 0 : 1)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .holoGlass(24, tint: l.tint)
        }
        .buttonStyle(PressScale())
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 28)
        .animation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.07 * Double(i)), value: shown)
    }
}

/// Which lesson the picker opened (index into BrainLabCatalog.all).
struct BrainLabPick: Identifiable {
    let id: Int
}

// MARK: - The player: one lesson, full screen.

struct BrainLabPlayer: View {
    let startIndex: Int
    @Environment(\.dismiss) private var dismiss
    @StateObject private var director = BrainLabDirector()
    @Namespace private var ns

    var body: some View {
        let lesson = director.lesson
        ZStack {
            // still stage (floor, rings, beam, stars) + the lesson's colour; only the lesson itself animates
            VerticalsStage(hero: .none, tint: .holoViolet)
            RadialGradient(colors: [lesson.tint.opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.3),
                           startRadius: 10, endRadius: 460)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            if director.stage == .intro || director.stage == .idle {
                intro(lesson)
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            } else {
                lessonBody(lesson)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { director.skip() }
        .animation(.easeInOut(duration: 0.6), value: director.stage)
        .onAppear {
            if director.stage == .idle { director.start(startIndex) }
        }
        .onDisappear { director.close() }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
    }

    // MARK: title card

    private func intro(_ l: BrainLabLesson) -> some View {
        VStack(spacing: 16) {
            HStack {
                Spacer()
                closeButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            Spacer()
            BrainLabIntroOrb(icon: l.icon, tint: l.tint)
                .frame(width: 140, height: 140)
            HoloLabel("Lesson " + String(format: "%02d", l.id), tint: l.tint)
            Text(l.title)
                .font(.system(size: 34, weight: .ultraLight))
                .multilineTextAlignment(.center)
                .foregroundStyle(Holo.title)
                .matchedGeometryEffect(id: "title", in: ns)
                .padding(.horizontal, 24)
            Text(l.hook)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.holoIce.opacity(0.7))
                .padding(.horizontal, 32)
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                Text(director.voiceNote)
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .tracking(1.6)
            .foregroundStyle(director.loadedCount > 0 ? Color.holoLilac : Color.white.opacity(0.5))
            .padding(.bottom, 34)
        }
    }

    // MARK: the lesson itself

    private func lessonBody(_ l: BrainLabLesson) -> some View {
        let b = l.beats[min(max(0, director.beat), l.beats.count - 1)]
        return VStack(spacing: 0) {
            topBar(l)
            Spacer(minLength: 10)
            BrainLabEquation(lesson: l, revealed: director.revealed, freshFrom: director.freshFrom)
                .padding(.horizontal, 16)
            Spacer(minLength: 10)
            ZStack {
                BrainLabGraph(kind: l.graph, tween: director.graph)
                    .opacity(director.punchAt == nil ? 1 : 0.28)
                    .blur(radius: director.punchAt == nil ? 0 : 2)
                if let s = director.punchAt {
                    BrainLabPunch(lesson: l, start: s)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(height: 220)
            .overlay {
                if let s = director.landed {
                    BrainLabBurst(start: s).frame(width: 700, height: 700)
                }
            }
            .padding(.horizontal, 10)
            Spacer(minLength: 10)
            caption(l, b)
            footer(l)
        }
    }

    private func topBar(_ l: BrainLabLesson) -> some View {
        VStack(spacing: 12) {
            BrainLabProgress(count: l.beats.count, beat: director.beat, active: director.stage == .beat,
                             finished: director.stage == .done, start: director.beatStart,
                             length: director.beatLength, tint: l.tint)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HoloLabel("Brain Lab · " + String(format: "%02d", l.id), tint: l.tint)
                    Text(l.title)
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(Holo.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .matchedGeometryEffect(id: "title", in: ns)
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    Image(systemName: director.voiceOn ? "waveform" : "captions.bubble")
                    Text(director.voiceOn ? "ROSE" : "CAPTIONS")
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1)
                .foregroundStyle(director.voiceOn ? Color.holoLilac : Color.white.opacity(0.55))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .holoGlass(12, tint: .holoViolet)
                closeButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private func caption(_ l: BrainLabLesson, _ b: BrainLabBeat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text(String(format: "%02d", director.beat + 1))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background {
                        ZStack {
                            Circle().fill(Holo.orbFill(l.tint, active: true))
                            Circle().strokeBorder(Holo.rim, lineWidth: 0.8)
                        }
                    }
                Text(b.caption)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .id(director.beat)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            BrainLabSubtitle(text: b.line, start: director.beatStart, length: director.beatLength)
        }
        .padding(16)
        .holoGlass(22, tint: l.tint)
        .padding(.horizontal, 14)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: director.beat)
    }

    @ViewBuilder
    private func footer(_ l: BrainLabLesson) -> some View {
        if director.stage == .done {
            VStack(spacing: 10) {
                HoloLabel("Lesson complete", tint: .holoIce)
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        director.start(director.index)
                    } label: {
                        chip("Replay", "arrow.counterclockwise", filled: false, tint: l.tint)
                    }
                    .buttonStyle(PressScale())
                    if director.index + 1 < BrainLabCatalog.all.count {
                        Button {
                            Haptics.tap()
                            director.start(director.index + 1)
                        } label: {
                            chip("Next lesson", "arrow.right", filled: true, tint: l.tint)
                        }
                        .buttonStyle(PressScale())
                    } else {
                        Button {
                            Haptics.tap()
                            director.close()
                            dismiss()
                        } label: {
                            chip("All lessons", "square.grid.2x2", filled: true, tint: l.tint)
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            HoloLabel("Tap anywhere to skip", tint: Color.holoLilac.opacity(0.6))
                .padding(.top, 14)
                .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func chip(_ t: String, _ icon: String, filled: Bool, tint: Color) -> some View {
        let label = Label(t, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        if filled {
            label.verticalsCrystalCapsule()          // violet primary action (light lesson tints would wash out white text)
        } else {
            label.holoGlass(26, tint: tint)
        }
    }

    private var closeButton: some View {
        VerticalsOrbClose(label: "Close lesson") {
            director.close()
            dismiss()
        }
    }
}

// MARK: - Director: runs the beats, Rose's voice, sounds and haptics.

@MainActor
final class BrainLabDirector: ObservableObject {
    enum Stage: Equatable { case idle, intro, beat, done }

    @Published private(set) var index = 0
    @Published private(set) var stage: Stage = .idle
    @Published private(set) var beat = 0
    @Published private(set) var revealed = 0
    @Published private(set) var freshFrom = 0
    @Published private(set) var graph = BrainLabTween(from: 0, to: 0, start: Date(), duration: 0.1)
    @Published private(set) var beatStart = Date()
    @Published private(set) var beatLength: Double = 4
    @Published private(set) var punchAt: Date?
    @Published private(set) var landed: Date?
    @Published private(set) var voiceOn = false
    @Published private(set) var loadedCount = 0
    @Published private(set) var failedCount = 0

    private var voices: [Int: Data] = [:]
    private var failed: Set<Int> = []
    private var runner: Task<Void, Never>?
    private var player: AVAudioPlayer?          // strong reference while Rose speaks
    private var skipping = false
    private var gen = 0                          // bumps on every start/stop so stale work drops out

    var lesson: BrainLabLesson { BrainLabCatalog.all[index] }

    var voiceNote: String {
        if loadedCount > 0 { return "NARRATED BY ROSE" }
        if failedCount >= lesson.beats.count { return "CAPTIONS ONLY · ROSE'S PC IS OFFLINE" }
        return "ROSE IS WARMING UP…"
    }

    func start(_ i: Int) {
        halt()
        gen += 1
        let g = gen
        index = max(0, min(BrainLabCatalog.all.count - 1, i))
        beat = 0
        revealed = 0
        freshFrom = 0
        graph = BrainLabTween(from: 0, to: 0, start: Date(), duration: 0.1)
        punchAt = nil
        landed = nil
        voiceOn = false
        voices = [:]
        failed = []
        loadedCount = 0
        failedCount = 0
        skipping = false
        stage = .intro
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        fetchVoices(g)
        runner = Task { [weak self] in await self?.run(g) }
    }

    /// Tap: hurry the current beat (or the title card) along.
    func skip() {
        guard stage == .intro || stage == .beat else { return }
        skipping = true
        player?.stop()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Leaving the player: stop everything and give the audio back to other apps.
    func close() {
        halt()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func halt() {
        gen += 1
        runner?.cancel()
        runner = nil
        player?.stop()
        player = nil
    }

    private func alive(_ g: Int) -> Bool { gen == g && !Task.isCancelled }

    /// Every beat's line is fetched at once (cached on disk after the first time), so Rose is ready when the beat is.
    private func fetchVoices(_ g: Int) {
        for (i, b) in lesson.beats.enumerated() {
            let line = b.line
            Task { [weak self] in
                let d = await BrainLabVoice.load(line)
                guard let self, self.gen == g else { return }
                if let d {
                    self.voices[i] = d
                    self.loadedCount += 1
                } else {
                    self.failed.insert(i)
                    self.failedCount += 1
                }
            }
        }
    }

    private func run(_ g: Int) async {
        SoundFX.shared.play(.swell, volume: 0.55)
        await pause(2.4, g)
        skipping = false
        let beats = lesson.beats
        for i in beats.indices {
            guard alive(g) else { return }
            await play(i, beats[i], g)
        }
        guard alive(g) else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { stage = .done }
        SoundFX.shared.play(.success, volume: 0.6)
        markDone(lesson.id)
    }

    private func play(_ i: Int, _ b: BrainLabBeat, _ g: Int) async {
        // Give Rose's voice a moment to arrive; if her PC is clearly offline, don't wait at all.
        let budget: Double = (voices.isEmpty && !failed.isEmpty) ? 0 : (i == 0 ? 3.0 : 1.5)
        let asked = Date()
        while alive(g) && !skipping && voices[i] == nil && !failed.contains(i) && Date().timeIntervalSince(asked) < budget {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard alive(g) else { return }
        skipping = false

        let now = Date()
        var length = Self.readTime(b.line)
        var spoken = false
        player?.stop()
        player = nil
        if let d = voices[i], let p = try? AVAudioPlayer(data: d) {
            p.prepareToPlay()
            if p.play() {
                player = p
                spoken = true
                length = max(1.6, p.duration + 0.5)
            }
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
            stage = .beat
            beat = i
            freshFrom = revealed
            voiceOn = spoken
        }
        beatStart = now
        beatLength = length
        Haptics.select()
        let drawFor: Double = b.punch ? 1.0 : min(5.0, max(1.2, length * 0.7))
        graph = BrainLabTween(from: graph.value(at: now), to: b.graph, start: now, duration: drawFor)
        if b.punch {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { punchAt = now.addingTimeInterval(0.2) }
            SoundFX.shared.play(.whoosh, volume: 0.6)
        }

        // the equation builds term by term, one tick per glyph
        while revealed < b.reveal && alive(g) && !skipping {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { revealed += 1 }
            SoundFX.shared.play(.tick, volume: 0.5, pitch: 1 + Float(revealed % 5) * 0.08)
            try? await Task.sleep(nanoseconds: 170_000_000)
        }
        guard alive(g) else { return }
        if revealed != b.reveal {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { revealed = b.reveal }
        }

        if b.punch, let s = punchAt {
            await pause(s.addingTimeInterval(BrainLabMath.punchCount).timeIntervalSinceNow, g)
            guard alive(g) else { return }
            land()
        }
        await pause(length - Date().timeIntervalSince(now), g)
    }

    /// The punchline lands: the count finishes, coins ring, the phone kicks.
    private func land() {
        let full = Date().addingTimeInterval(-BrainLabMath.punchCount)
        if let s = punchAt, s > full { punchAt = full }
        landed = Date()
        SoundFX.shared.play(.coin)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func pause(_ secs: Double, _ g: Int) async {
        guard secs > 0 else { return }
        let end = Date().addingTimeInterval(secs)
        while alive(g) && !skipping && Date() < end {
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    private func markDone(_ id: Int) {
        let key = "brainlab.done"
        var ids = Set((UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").compactMap { Int($0) })
        ids.insert(id)
        UserDefaults.standard.set(ids.sorted().map { String($0) }.joined(separator: ","), forKey: key)
    }

    /// Captions-only pacing when Rose's voice isn't there.
    static func readTime(_ s: String) -> Double {
        let words = Double(s.split(separator: " ").count)
        return max(3.2, words * 0.36 + 1.2)
    }
}

/// Rose's narration: fetched from the PC once, then played from the phone's cache (works offline after that).
enum BrainLabVoice {
    static func file(_ line: String) -> URL {
        var h: UInt64 = 0xcbf29ce484222325
        for b in line.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("brainlab-v1-" + String(h, radix: 16) + ".mp3")
    }

    static func load(_ line: String) async -> Data? {
        let f = file(line)
        if let d = try? Data(contentsOf: f), d.count > 500 { return d }
        guard let d = await RoseAPI.voice(line) else { return nil }
        try? d.write(to: f, options: .atomic)
        return d
    }
}

// MARK: - Lessons

enum BrainLabGraphKind { case ltv, funnel, snowball, compound, doubling }

struct BrainLabToken {
    enum Kind { case money, variable, op, result, unit }
    let text: String
    let kind: Kind
    let row: Int
    var sup = false

    var color: Color {
        switch kind {
        case .money, .result: return Color.roseGold
        case .variable: return Color.orbitCyan
        case .op: return Color.white.opacity(0.75)
        case .unit: return Color.white.opacity(0.55)
        }
    }

    var scale: CGFloat {
        if sup { return 0.55 }
        switch kind {
        case .result: return 1.18
        case .unit: return 0.45
        default: return 1
        }
    }

    var weight: Font.Weight {
        switch kind {
        case .op: return .ultraLight
        case .variable: return .light
        case .money: return .regular
        case .result: return .semibold
        case .unit: return .medium
        }
    }
}

struct BrainLabBeat {
    let caption: String
    let line: String          // what Rose says
    let reveal: Int           // equation glyphs visible once this beat has built
    let graph: Double         // graph progress at the end of this beat (meaning depends on the graph)
    var punch = false
}

struct BrainLabLesson: Identifiable {
    enum Style { case money, cents, whole }
    let id: Int
    let title: String
    let hook: String
    let icon: String
    let tint: Color
    let preview: String
    let tokens: [BrainLabToken]
    let beats: [BrainLabBeat]
    let graph: BrainLabGraphKind
    let punch: Double
    let style: Style
    let punchSuffix: String
    let punchNote: String

    /// The punchline as shown while it counts up (never shows the final figure early).
    func punchText(_ v: Double) -> String {
        let arrived = v >= punch
        switch style {
        case .money:
            return BrainLabFmt.money(arrived ? punch : v.rounded(.down)) + punchSuffix
        case .cents:
            return BrainLabFmt.money(arrived ? punch : (v * 100).rounded(.down) / 100, cents: true) + punchSuffix
        case .whole:
            return BrainLabFmt.whole(arrived ? punch : v.rounded(.down)) + punchSuffix
        }
    }
}

/// Every number in Brain Lab comes from here (real UWW prices and goals); results are computed, never typed in.
enum BrainLabMath {
    // Business Site: $700 setup + $79/mo
    static let setup: Double = 700
    static let monthly: Double = 79
    static let months: Double = 24
    static var ltv: Double { setup + monthly * months }
    // the call math
    static let callsPerDay: Double = 20
    static let callDays: Double = 5
    static let yesRate: Double = 0.02        // realistic for cold calls to small trades; Ethan can tune it
    static var calls: Double { callsPerDay * callDays }
    static var yes: Double { (calls * yesRate).rounded() }
    // MRR snowball
    static let snowMonths: Double = 12
    static var mrr: Double { monthly * snowMonths }
    static let mrrGoal: Double = 500
    static var clientsForGoal: Int { Int((mrrGoal / monthly).rounded(.up)) }
    // compound interest
    static let principal: Double = 1000
    static let apr: Double = 0.08
    static let perYear: Double = 12
    static let years: Double = 10
    static func compound(_ t: Double) -> Double { principal * pow(1 + apr / perYear, perYear * t) }
    static var grown: Double { compound(years) }
    // rule of 72
    static let rateLow: Double = 8
    static let rateHigh: Double = 12
    static var doubleLow: Double { 72 / rateLow }
    static var doubleHigh: Double { 72 / rateHigh }
    // how long the punchline counts up
    static let punchCount: Double = 1.8
}

enum BrainLabFmt {
    private static let usd0: NumberFormatter = make(.currency, 0)
    private static let usd2: NumberFormatter = make(.currency, 2)
    private static let num0: NumberFormatter = make(.decimal, 0)

    private static func make(_ style: NumberFormatter.Style, _ digits: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = style
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        return f
    }

    static func money(_ v: Double, cents: Bool = false) -> String {
        let f = cents ? usd2 : usd0
        return f.string(from: NSNumber(value: v)) ?? ("$" + String(Int(v)))
    }

    static func whole(_ v: Double) -> String {
        num0.string(from: NSNumber(value: v)) ?? String(Int(v))
    }
}

enum BrainLabCatalog {
    static let all: [BrainLabLesson] = [worth(), callMath(), snowball(), compound(), rule72()]

    private static func tk(_ s: String, _ k: BrainLabToken.Kind, _ row: Int, sup: Bool = false) -> BrainLabToken {
        BrainLabToken(text: s, kind: k, row: row, sup: sup)
    }

    private static func worth() -> BrainLabLesson {
        let setupS = BrainLabFmt.money(BrainLabMath.setup)
        let monthlyS = BrainLabFmt.money(BrainLabMath.monthly)
        let monthsS = BrainLabFmt.whole(BrainLabMath.months)
        let ltvS = BrainLabFmt.money(BrainLabMath.ltv)
        let tokens: [BrainLabToken] = [
            tk("LTV", .variable, 0), tk("=", .op, 0), tk("setup", .money, 0), tk("+", .op, 0),
            tk("monthly", .money, 0), tk("×", .op, 0), tk("months", .variable, 0),
            tk(setupS, .money, 1), tk("+", .op, 1), tk(monthlyS, .money, 1), tk("×", .op, 1), tk(monthsS, .variable, 1),
            tk("=", .op, 2), tk(ltvS, .result, 2)
        ]
        let beats: [BrainLabBeat] = [
            BrainLabBeat(caption: "One client pays you twice.",
                         line: "What is one website client really worth, boss? More than the first check. They pay you twice.",
                         reveal: 3, graph: 0),
            BrainLabBeat(caption: "LTV = setup + monthly × months",
                         line: "Lifetime value equals the setup fee, plus the monthly fee times how many months they stay.",
                         reveal: 7, graph: 0),
            BrainLabBeat(caption: "Business Site setup: " + setupS,
                         line: "A Business Site is " + setupS + " to set up. That lands on day one.",
                         reveal: 8, graph: 0.04),
            BrainLabBeat(caption: "\(monthlyS) a month × \(monthsS) months",
                         line: "Then \(monthlyS) a month. Keep them two years, and that's \(monthsS) more payments.",
                         reveal: 12, graph: 1),
            BrainLabBeat(caption: "From one yes.",
                         line: "\(setupS) plus \(monthlyS) times \(monthsS) is \(ltvS). From one yes.",
                         reveal: 14, graph: 1, punch: true)
        ]
        return BrainLabLesson(id: 1, title: "What one website client is worth",
                              hook: "Why every yes is worth way more than the first check.",
                              icon: "dollarsign.circle", tint: .holoLilac,
                              preview: "LTV = setup + monthly × months",
                              tokens: tokens, beats: beats, graph: .ltv,
                              punch: BrainLabMath.ltv, style: .money, punchSuffix: "",
                              punchNote: "ONE BUSINESS SITE CLIENT · " + monthsS + " MONTHS")
    }

    private static func callMath() -> BrainLabLesson {
        let perDay = BrainLabFmt.whole(BrainLabMath.callsPerDay)
        let days = BrainLabFmt.whole(BrainLabMath.callDays)
        let calls = BrainLabFmt.whole(BrainLabMath.calls)
        let pct = BrainLabFmt.whole(BrainLabMath.yesRate * 100) + "%"
        let yes = BrainLabFmt.whole(BrainLabMath.yes)
        let tokens: [BrainLabToken] = [
            tk(perDay, .variable, 0), tk("calls", .unit, 0), tk("×", .op, 0), tk(days, .variable, 0), tk("days", .unit, 0),
            tk("=", .op, 0), tk(calls, .variable, 0),
            tk(calls, .variable, 1), tk("×", .op, 1), tk(pct, .variable, 1), tk("=", .op, 1), tk(yes, .result, 1),
            tk("clients", .unit, 1)
        ]
        let beats: [BrainLabBeat] = [
            BrainLabBeat(caption: perDay + " calls a day",
                         line: "Here's the call math. " + perDay + " calls a day.",
                         reveal: 2, graph: 0.18),
            BrainLabBeat(caption: "× \(days) days = \(calls) calls",
                         line: "\(days) days a week. That's \(calls) calls.",
                         reveal: 7, graph: 0.36),
            BrainLabBeat(caption: "Most say no. Some talk.",
                         line: "Most won't pick up. Some will talk to you. That's normal.",
                         reveal: 7, graph: 0.7),
            BrainLabBeat(caption: "\(pct) say yes = \(yes) clients",
                         line: "If just \(pct) say yes, that's \(yes) new clients. Every single week.",
                         reveal: 13, graph: 1),
            BrainLabBeat(caption: "Calls are the whole game.",
                         line: "Calls are the whole game, boss. Zero calls means zero clients. " + perDay + " a day, starting today.",
                         reveal: 13, graph: 1, punch: true)
        ]
        return BrainLabLesson(id: 2, title: "The call math",
                              hook: "The only math that fills the pipeline.",
                              icon: "phone.arrow.up.right", tint: .holoMagenta,
                              preview: "\(perDay) × \(days) = \(calls) calls → \(pct) yes",
                              tokens: tokens, beats: beats, graph: .funnel,
                              punch: BrainLabMath.yes, style: .whole, punchSuffix: " clients",
                              punchNote: "EVERY WEEK · FROM " + calls + " CALLS AT " + pct)
    }

    private static func snowball() -> BrainLabLesson {
        let monthlyS = BrainLabFmt.money(BrainLabMath.monthly)
        let n = BrainLabFmt.whole(BrainLabMath.snowMonths)
        let mrrS = BrainLabFmt.money(BrainLabMath.mrr)
        let need = String(BrainLabMath.clientsForGoal)
        let goalS = BrainLabFmt.money(BrainLabMath.mrrGoal)
        let tokens: [BrainLabToken] = [
            tk("MRR", .variable, 0), tk("=", .op, 0), tk("clients", .variable, 0), tk("×", .op, 0), tk(monthlyS, .money, 0),
            tk(n, .variable, 1), tk("×", .op, 1), tk(monthlyS, .money, 1), tk("=", .op, 1), tk(mrrS, .result, 1),
            tk("/mo", .unit, 1)
        ]
        let beats: [BrainLabBeat] = [
            BrainLabBeat(caption: "MRR: money every month",
                         line: "M R R means monthly recurring revenue. Money that shows up every month.",
                         reveal: 1, graph: 0),
            BrainLabBeat(caption: "Each Business Site = +" + monthlyS + "/mo",
                         line: "Every Business Site client adds " + monthlyS + " a month.",
                         reveal: 5, graph: 1 / BrainLabMath.snowMonths),
            BrainLabBeat(caption: "Add one client a month",
                         line: "Add just one new client a month. By month \(need), you pass the \(goalS) a month goal.",
                         reveal: 5, graph: Double(BrainLabMath.clientsForGoal) / BrainLabMath.snowMonths),
            BrainLabBeat(caption: "\(n) months → \(n) clients",
                         line: "Keep going for \(n) months, and \(n) clients are paying you.",
                         reveal: 9, graph: 1),
            BrainLabBeat(caption: "The snowball.",
                         line: "That's " + mrrS + " every month, before you make a single new sale. That's the snowball.",
                         reveal: 11, graph: 1, punch: true)
        ]
        return BrainLabLesson(id: 3, title: "MRR snowball",
                              hook: "Recurring revenue stacks up while you sleep.",
                              icon: "chart.bar.fill", tint: .holoBlue,
                              preview: "MRR = clients × " + monthlyS,
                              tokens: tokens, beats: beats, graph: .snowball,
                              punch: BrainLabMath.mrr, style: .money, punchSuffix: "/mo",
                              punchNote: need + " CLIENTS CLEARS THE " + goalS + "/MO GOAL")
    }

    private static func compound() -> BrainLabLesson {
        let p = BrainLabFmt.money(BrainLabMath.principal)
        let r = String(format: "%.2f", BrainLabMath.apr)
        let n = BrainLabFmt.whole(BrainLabMath.perYear)
        let nt = BrainLabFmt.whole(BrainLabMath.perYear * BrainLabMath.years)
        let pct = BrainLabFmt.whole(BrainLabMath.apr * 100) + "%"
        let yrs = BrainLabFmt.whole(BrainLabMath.years)
        let a = BrainLabFmt.money(BrainLabMath.grown, cents: true)
        let tokens: [BrainLabToken] = [
            tk("A", .money, 0), tk("=", .op, 0), tk("P", .money, 0), tk("(1 +", .op, 0), tk("r/n", .variable, 0),
            tk(")", .op, 0), tk("nt", .variable, 0, sup: true),
            tk(p, .money, 1), tk("(1 +", .op, 1), tk(r + "/" + n, .variable, 1), tk(")", .op, 1), tk(nt, .variable, 1, sup: true),
            tk("=", .op, 2), tk(a, .result, 2)
        ]
        let beats: [BrainLabBeat] = [
            BrainLabBeat(caption: "Money that earns money",
                         line: "Compound interest is money that earns its own money.",
                         reveal: 1, graph: 0),
            BrainLabBeat(caption: "A = P(1 + r/n)^nt",
                         line: "Here's the formula. A equals P, times one plus r over n, to the power of n times t.",
                         reveal: 7, graph: 0),
            BrainLabBeat(caption: "\(p) at \(pct), monthly",
                         line: "Put in \(p) at \(pct) a year, compounded \(n) times a year.",
                         reveal: 11, graph: 0.25),
            BrainLabBeat(caption: "\(yrs) years = \(nt) rounds",
                         line: "Leave it alone for \(yrs) years. That's \(nt) rounds of growth.",
                         reveal: 12, graph: 1),
            BrainLabBeat(caption: "More than double. Zero work.",
                         line: "It grows to " + a + ". More than double, and you didn't lift a finger.",
                         reveal: 14, graph: 1, punch: true)
        ]
        return BrainLabLesson(id: 4, title: "Compound interest",
                              hook: "How money grows while you do nothing.",
                              icon: "chart.line.uptrend.xyaxis", tint: .holoIce,
                              preview: "A = P(1 + r/n)^nt",
                              tokens: tokens, beats: beats, graph: .compound,
                              punch: BrainLabMath.grown, style: .cents, punchSuffix: "",
                              punchNote: "\(p) AT \(pct) FOR \(yrs) YEARS, COMPOUNDED MONTHLY")
    }

    private static func rule72() -> BrainLabLesson {
        let lo = BrainLabFmt.whole(BrainLabMath.rateLow)
        let hi = BrainLabFmt.whole(BrainLabMath.rateHigh)
        let dLo = BrainLabFmt.whole(BrainLabMath.doubleLow)
        let dHi = BrainLabFmt.whole(BrainLabMath.doubleHigh)
        let tokens: [BrainLabToken] = [
            tk("years", .variable, 0), tk("=", .op, 0), tk("72", .money, 0), tk("÷", .op, 0), tk("rate", .variable, 0),
            tk("72", .money, 1), tk("÷", .op, 1), tk(lo, .variable, 1), tk("=", .op, 1), tk(dLo, .result, 1), tk("yrs", .unit, 1),
            tk("72", .money, 2), tk("÷", .op, 2), tk(hi, .variable, 2), tk("=", .op, 2), tk(dHi, .result, 2), tk("yrs", .unit, 2)
        ]
        let beats: [BrainLabBeat] = [
            BrainLabBeat(caption: "When does money double?",
                         line: "Want to know how fast your money doubles? Use the rule of 72.",
                         reveal: 0, graph: 0),
            BrainLabBeat(caption: "Years = 72 ÷ rate",
                         line: "Years to double equals 72, divided by the interest rate.",
                         reveal: 5, graph: 0),
            BrainLabBeat(caption: "\(lo)% → \(dLo) years",
                         line: "At \(lo) percent, 72 divided by \(lo) is \(dLo). Your money doubles in \(dLo) years.",
                         reveal: 11, graph: 1),
            BrainLabBeat(caption: "\(hi)% → \(dHi) years",
                         line: "At \(hi) percent, it's \(dHi) years. Higher rate, way less waiting.",
                         reveal: 17, graph: 2),
            BrainLabBeat(caption: "Do it in your head.",
                         line: "No calculator needed. Just 72, divided by the rate.",
                         reveal: 17, graph: 2, punch: true)
        ]
        return BrainLabLesson(id: 5, title: "Rule of 72",
                              hook: "The two-second shortcut to doubling your money.",
                              icon: "hourglass", tint: .holoViolet,
                              preview: "years = 72 ÷ rate",
                              tokens: tokens, beats: beats, graph: .doubling,
                              punch: BrainLabMath.doubleLow, style: .whole, punchSuffix: " years",
                              punchNote: "TO DOUBLE AT \(lo)% · \(dHi) YEARS AT \(hi)%")
    }
}

// MARK: - Pieces of the player

/// A value easing from one number to another over time (read every frame by the graph).
struct BrainLabTween {
    var from: Double
    var to: Double
    var start: Date
    var duration: Double

    func value(at d: Date) -> Double {
        let k = min(1, max(0, d.timeIntervalSince(start) / max(0.01, duration)))
        if k >= 1 { return to }
        let e: Double = k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2
        return from + (to - from) * e
    }
}

/// The equation: glyphs fly in term by term; money glows gold, the variables glow cyan.
struct BrainLabEquation: View {
    let lesson: BrainLabLesson
    let revealed: Int
    let freshFrom: Int

    var body: some View {
        let rows = Array(Set(lesson.tokens.map { $0.row })).sorted()
        VStack(spacing: 10) {
            ForEach(rows, id: \.self) { r in
                ViewThatFits(in: .horizontal) {
                    line(r, 36)
                    line(r, 29)
                    line(r, 23)
                    line(r, 17)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func line(_ r: Int, _ size: CGFloat) -> some View {
        let idx = lesson.tokens.indices.filter { lesson.tokens[$0].row == r }
        return HStack(alignment: .firstTextBaseline, spacing: size * 0.2) {
            ForEach(idx, id: \.self) { i in
                BrainLabGlyph(token: lesson.tokens[i], size: size, shown: i < revealed,
                              fresh: i >= freshFrom && i < revealed)
            }
        }
        .padding(.vertical, 4)
    }
}

struct BrainLabGlyph: View {
    let token: BrainLabToken
    let size: CGFloat
    let shown: Bool
    let fresh: Bool

    var body: some View {
        let c = token.color
        Text(token.text)
            .font(.system(size: size * token.scale, weight: token.weight, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(fresh ? AnyShapeStyle(LinearGradient(colors: [Color.white, c], startPoint: .top, endPoint: .bottom))
                             : AnyShapeStyle(c))
            .shadow(color: c.opacity(fresh ? 0.9 : 0.6), radius: 7)
            .fixedSize()
            .offset(y: token.sup ? -size * 0.42 : 0)
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 1.8)
            .blur(radius: shown ? 0 : 10)
            .offset(y: shown ? 0 : -14)
    }
}

struct BrainLabGraph: View {
    let kind: BrainLabGraphKind
    let tween: BrainLabTween

    var body: some View {
        // runs for the whole lesson: 30 fps is plenty for the graph and leaves the frame budget to the rest
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            let p = tween.value(at: tl.date)
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                BrainLabPainter.draw(kind, ctx, size: size, p: p, t: t)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The punchline: counts up with an ease-out, then holds.
struct BrainLabPunch: View {
    let lesson: BrainLabLesson
    let start: Date
    @State private var settled = false           // the count has landed: hold the last frame instead of redrawing

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: settled)) { tl in
            let k = min(1, max(0, tl.date.timeIntervalSince(start) / BrainLabMath.punchCount))
            let e: Double = 1 - pow(1 - k, 4)
            let v: Double = k >= 1 ? lesson.punch : lesson.punch * e
            VStack(spacing: 8) {
                Text(lesson.punchText(v))
                    .font(.system(size: 60, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(LinearGradient(colors: [.white, Color.roseGold], startPoint: .top, endPoint: .bottom))
                    .background {
                        Ellipse()
                            .fill(RadialGradient(colors: [Color.roseGold.opacity(0.32), Color.holoViolet.opacity(0.12), Color.clear],
                                                 center: .center, startRadius: 4, endRadius: 140))
                            .frame(width: 300, height: 150)
                    }
                    .scaleEffect(CGFloat(1 + 0.1 * sin(k * Double.pi)))
                Text(lesson.punchNote)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(Color.holoIce.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 18)
        }
        .task(id: start) {
            settled = false
            let left = BrainLabMath.punchCount + 0.1 - Date().timeIntervalSince(start)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(min(left, 10) * 1_000_000_000)) }
            if !Task.isCancelled { settled = true }
        }
    }
}

/// Gold coins and a shock ring when the punchline lands.
struct BrainLabBurst: View {
    let start: Date
    @State private var over = false              // the burst lasts 1.8 s; after that the 700 pt Canvas goes away

    var body: some View {
        ZStack {
            if !over {
                TimelineView(.animation) { tl in
                    let e = tl.date.timeIntervalSince(start)
                    Canvas { ctx, size in
                        BrainLabPainter.burst(ctx, size: size, e: e)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: start) {
            over = false
            let left = 1.9 - Date().timeIntervalSince(start)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(min(left, 10) * 1_000_000_000)) }
            if !Task.isCancelled { over = true }
        }
    }
}

/// Rose's line as a TikTok-style subtitle: words light up as she says them.
struct BrainLabSubtitle: View {
    let text: String
    let start: Date
    let length: Double
    @State private var allLit = false            // every word is lit: stop ticking until the next beat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: allLit)) { tl in
            let words = text.split(separator: " ").map { String($0) }
            let k = min(1, max(0, tl.date.timeIntervalSince(start) / max(0.5, length - 0.6)))
            let n = min(words.count, Int((Double(words.count) * k).rounded(.up)))
            let lit = words.prefix(n).joined(separator: " ")
            let dim = words.dropFirst(n).joined(separator: " ")
            let gap = (lit.isEmpty || dim.isEmpty) ? "" : " "
            let said: Text = Text(lit + gap).foregroundColor(Color.white.opacity(0.92))
            let coming: Text = Text(dim).foregroundColor(Color.white.opacity(0.28))
            let sentence: Text = said + coming
            sentence
                .font(.system(size: 15, weight: .medium))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        }
        .task(id: [start.timeIntervalSinceReferenceDate, length]) {
            allLit = false
            let left = max(0.5, length - 0.6) + 0.1 - Date().timeIntervalSince(start)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(min(left, 60) * 1_000_000_000)) }
            if !Task.isCancelled { allLit = true }
        }
    }
}

/// Story-style beat progress across the top.
struct BrainLabProgress: View {
    let count: Int
    let beat: Int
    let active: Bool
    let finished: Bool
    let start: Date
    let length: Double
    let tint: Color

    var body: some View {
        // Only the running beat's bar moves; on the "lesson complete" screen every bar is full and still.
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { tl in
            let k = min(1, max(0, tl.date.timeIntervalSince(start) / max(0.1, length)))
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    let f: Double = (finished || i < beat) ? 1 : ((i == beat && active) ? k : 0)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.holoViolet.opacity(0.18))
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.6), Color.white], startPoint: .leading, endPoint: .trailing))
                                .frame(width: g.size.width * CGFloat(f))
                        }
                    }
                    .frame(height: 3)
                }
            }
        }
    }
}

/// The lesson's title orb (ORBIT HOLO): a crystal orb with the lesson's icon inside a turning ring of light.
/// One rotation animation, no timeline and no shadow.
struct BrainLabIntroOrb: View {
    let icon: String
    let tint: Color
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ring = AngularGradient(colors: [tint, Color.clear, Color.holoIce.opacity(0.8), Color.clear, tint], center: .center)
        let halo = RadialGradient(colors: [tint.opacity(0.4), tint.opacity(0)], center: .center, startRadius: 20, endRadius: 80)
        return ZStack {
            Circle().fill(halo).frame(width: 180, height: 180)
            Circle()
                .stroke(ring, lineWidth: 1.5)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(reduceMotion ? nil : Animation.linear(duration: 4.5).repeatForever(autoreverses: false), value: spin)
            Circle()
                .fill(Holo.orbFill(tint, active: true))
                .padding(26)
            Circle()
                .strokeBorder(Holo.rim, lineWidth: 1)
                .padding(26)
            Image(systemName: icon)
                .font(.system(size: 38, weight: .ultraLight))
                .foregroundStyle(LinearGradient(colors: [Color.white, tint], startPoint: .top, endPoint: .bottom))
        }
        .onAppear { spin = true }
        .accessibilityHidden(true)
    }
}

/// Deep-space backdrop: drifting stars and faint math glyphs.
struct BrainLabStarfield: View {
    var tint: Color = .orbitCyan
    var paused = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                BrainLabPainter.stars(ctx, size: size, t: t, tint: tint)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Stable pseudo-random numbers (same particle, same place, every frame).
enum BrainLabRand {
    static func unit(_ i: Int, _ salt: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43_758.5453
        return v - v.rounded(.down)
    }
}

// MARK: - Drawing (Canvas)

enum BrainLabPainter {
    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }

    static func plot(_ size: CGSize) -> CGRect {
        CGRect(x: 40, y: 18, width: max(20, size.width - 56), height: max(20, size.height - 46))
    }

    static func draw(_ kind: BrainLabGraphKind, _ ctx: GraphicsContext, size: CGSize, p: Double, t: Double) {
        switch kind {
        case .ltv: ltv(ctx, plot(size), p: p, t: t)
        case .funnel: funnel(ctx, CGRect(x: 8, y: 6, width: max(20, size.width - 16), height: max(20, size.height - 12)), p: p, t: t)
        case .snowball: snowball(ctx, plot(size), p: p, t: t)
        case .compound: compound(ctx, plot(size), p: p, t: t)
        case .doubling: doubling(ctx, plot(size), p: p, t: t)
        }
    }

    // MARK: helpers

    static func dot(_ ctx: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)), with: .color(color))
    }

    static func label(_ ctx: GraphicsContext, _ s: String, _ at: CGPoint, _ color: Color,
                      size: CGFloat = 10, weight: Font.Weight = .bold, anchor: UnitPoint = .center) {
        let text = Text(s).font(.system(size: size, weight: weight, design: .rounded)).foregroundColor(color)
        ctx.draw(text, at: at, anchor: anchor)
    }

    static func hLine(_ ctx: GraphicsContext, _ r: CGRect, _ y: CGFloat, _ color: Color) {
        var line = Path()
        line.move(to: CGPoint(x: r.minX, y: y))
        line.addLine(to: CGPoint(x: r.maxX, y: y))
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
    }

    static func glow(_ ctx: GraphicsContext, _ path: Path, _ color: Color, width: CGFloat) {
        var halo = ctx
        halo.addFilter(.blur(radius: width * 2.4))
        halo.stroke(path, with: .color(color.opacity(0.9)),
                    style: StrokeStyle(lineWidth: width * 2.4, lineCap: .round, lineJoin: .round))
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    static func axes(_ ctx: GraphicsContext, _ r: CGRect) {
        var grid = Path()
        for k in 0...4 {
            let y = r.minY + r.height * CGFloat(k) / 4
            grid.move(to: CGPoint(x: r.minX, y: y))
            grid.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        ctx.stroke(grid, with: .color(Color.white.opacity(0.05)), lineWidth: 1)
        var frame = Path()
        frame.move(to: CGPoint(x: r.minX, y: r.minY))
        frame.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        frame.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        ctx.stroke(frame, with: .color(Color.orbitCyan.opacity(0.35)), lineWidth: 1)
    }

    static func fillDown(_ ctx: GraphicsContext, _ path: Path, _ r: CGRect, _ color: Color) {
        let g = Gradient(colors: [color.opacity(0.42), color.opacity(0.02)])
        ctx.fill(path, with: .linearGradient(g, startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
    }

    static func trace(_ x0: Double, _ x1: Double, steps: Int, _ f: (Double) -> CGPoint) -> Path {
        var out = Path()
        out.move(to: f(x0))
        let n = max(1, steps)
        for s in 1...n {
            out.addLine(to: f(x0 + (x1 - x0) * Double(s) / Double(n)))
        }
        return out
    }

    static func head(_ ctx: GraphicsContext, _ at: CGPoint, t: Double) {
        let pulse = CGFloat(5 + 2 * sin(t * 6))
        dot(ctx, at, pulse + 3, Color.roseGold.opacity(0.25))
        dot(ctx, at, 3.5, Color.white)
    }

    // MARK: 1) lifetime value: the setup jump, then a payment every month

    static func ltv(_ ctx: GraphicsContext, _ r: CGRect, p: Double, t: Double) {
        axes(ctx, r)
        let setup = BrainLabMath.setup
        let monthly = BrainLabMath.monthly
        let months = BrainLabMath.months
        let top = BrainLabMath.ltv * 1.1
        func pt(_ m: Double, _ v: Double) -> CGPoint {
            CGPoint(x: r.minX + r.width * CGFloat(m / months), y: r.maxY - r.height * CGFloat(v / top))
        }
        let axis = Color.white.opacity(0.45)
        label(ctx, "0", CGPoint(x: r.minX, y: r.maxY + 12), axis)
        label(ctx, BrainLabFmt.whole(months / 2), CGPoint(x: r.midX, y: r.maxY + 12), axis)
        label(ctx, BrainLabFmt.whole(months) + " MO", CGPoint(x: r.maxX, y: r.maxY + 12), axis, anchor: .trailing)
        let rise = clamp(p / 0.04)
        guard rise > 0 else { return }
        let xEnd = months * clamp(p)
        var v = setup * rise
        var line = Path()
        line.move(to: pt(0, 0))
        line.addLine(to: pt(0, v))
        var coins: [CGPoint] = []
        var m: Double = 1
        while m <= xEnd + 0.0001 && m <= months {
            line.addLine(to: pt(m, v))
            v = setup + monthly * m
            line.addLine(to: pt(m, v))
            coins.append(pt(m, v))
            m += 1
        }
        line.addLine(to: pt(xEnd, v))
        var area = line
        area.addLine(to: pt(xEnd, 0))
        area.closeSubpath()
        fillDown(ctx, area, r, Color.roseGold)
        let sy = pt(0, setup * rise).y
        hLine(ctx, r, sy, Color.orbitCyan.opacity(0.5))
        label(ctx, "SETUP " + BrainLabFmt.money(setup), CGPoint(x: r.maxX, y: sy - 9), Color.orbitCyan, anchor: .trailing)
        glow(ctx, line, Color.roseGold, width: 2)
        for c in coins { dot(ctx, c, 2, Color.roseCream) }
        let tip = pt(xEnd, v)
        head(ctx, tip, t: t)
        let right = xEnd > months * 0.6
        let lx: CGFloat = tip.x + (right ? -8 : 8)
        let anchor: UnitPoint = right ? .trailing : .leading
        label(ctx, BrainLabFmt.money(v), CGPoint(x: lx, y: tip.y - 14), Color.roseGold, size: 13, anchor: anchor)
    }

    // MARK: 2) the call funnel: calls -> talks -> yes

    static func funnel(_ ctx: GraphicsContext, _ r: CGRect, p: Double, t: Double) {
        let fw: CGFloat = r.width * 0.6
        let cx: CGFloat = r.minX + fw / 2 + 8
        let bandH: CGFloat = r.height * 0.25
        let gap: CGFloat = r.height * 0.045
        let third: CGFloat = bandH + gap
        let widths: [CGFloat] = [1.0, 0.62, 0.32, 0.16]
        let alphas: [Double] = [clamp(p / 0.18), clamp((p - 0.36) / 0.3), clamp((p - 0.7) / 0.3)]
        let colors: [Color] = [Color.orbitCyan, Color(red: 0.55, green: 0.7, blue: 1.0), Color.roseGold]

        for k in 0..<3 where alphas[k] > 0 {
            let a = alphas[k]
            let y0 = r.minY + CGFloat(k) * third
            let w0 = fw * widths[k]
            let w1 = fw * widths[k + 1]
            var band = Path()
            band.move(to: CGPoint(x: cx - w0 / 2, y: y0))
            band.addLine(to: CGPoint(x: cx + w0 / 2, y: y0))
            band.addLine(to: CGPoint(x: cx + w1 / 2, y: y0 + bandH))
            band.addLine(to: CGPoint(x: cx - w1 / 2, y: y0 + bandH))
            band.closeSubpath()
            let g = Gradient(colors: [colors[k].opacity(0.32 * a), colors[k].opacity(0.06 * a)])
            ctx.fill(band, with: .linearGradient(g, startPoint: CGPoint(x: cx, y: y0), endPoint: CGPoint(x: cx, y: y0 + bandH)))
            glow(ctx, band, colors[k].opacity(0.85 * a), width: 1.2)
        }

        // people falling through: most drop out at the top, some talk, a few gold ones make it to yes
        for i in 0..<66 {
            let gold = i % 20 == 0
            let talker = !gold && i % 4 == 1
            let limit: Double = gold ? 1.0 : (talker ? 0.6 : 0.28)
            let speed = 0.12 + 0.1 * BrainLabRand.unit(i, 2)
            var s = (t * speed + BrainLabRand.unit(i, 1)).truncatingRemainder(dividingBy: 1)
            if s < 0 { s += 1 }
            if s > limit { continue }
            let bi = min(2, Int(s * 3))
            if alphas[bi] <= 0 { continue }
            let y = r.minY + third * 3 * CGFloat(s)
            let local = min(1, max(0, (y - r.minY - CGFloat(bi) * third) / bandH))
            let lw = widths[bi] + (widths[bi + 1] - widths[bi]) * local
            let x = cx + (CGFloat(BrainLabRand.unit(i, 3)) - 0.5) * fw * lw * 0.8
            var fade: Double = 1
            if limit < 1 { fade = clamp((limit - s) / 0.06) }
            let a = alphas[bi] * fade
            let at = CGPoint(x: x, y: y)
            if gold {
                dot(ctx, at, 7, Color.roseGold.opacity(0.2 * a))
                dot(ctx, at, 3, Color.roseGold.opacity(a))
            } else {
                dot(ctx, at, 1.7, Color.orbitCyan.opacity(a))
            }
        }

        let lx = r.minX + fw + 26
        if alphas[0] > 0 {
            var shown = BrainLabMath.callsPerDay * clamp(p / 0.18)
            if p > 0.18 {
                shown = BrainLabMath.callsPerDay + (BrainLabMath.calls - BrainLabMath.callsPerDay) * clamp((p - 0.18) / 0.18)
            }
            let y = r.minY + bandH * 0.4
            label(ctx, BrainLabFmt.whole(shown.rounded()), CGPoint(x: lx, y: y), Color.orbitCyan.opacity(alphas[0]), size: 26, anchor: .leading)
            label(ctx, "CALLS", CGPoint(x: lx, y: y + 21), Color.white.opacity(0.6 * alphas[0]), anchor: .leading)
        }
        if alphas[1] > 0 {
            let y = r.minY + third + bandH * 0.5
            label(ctx, "TALKS", CGPoint(x: lx, y: y), Color.white.opacity(0.85 * alphas[1]), size: 15, anchor: .leading)
        }
        if alphas[2] > 0 {
            let y = r.minY + third * 2 + bandH * 0.4
            let yes = (BrainLabMath.yes * alphas[2]).rounded()
            label(ctx, BrainLabFmt.whole(yes), CGPoint(x: lx, y: y), Color.roseGold.opacity(alphas[2]), size: 26, anchor: .leading)
            label(ctx, "YES · " + BrainLabFmt.whole(BrainLabMath.yesRate * 100) + "%", CGPoint(x: lx, y: y + 21),
                  Color.white.opacity(0.6 * alphas[2]), anchor: .leading)
            let coins = Int(yes)
            let cy = r.minY + third * 3 + 4
            for j in 0..<coins {
                let x = cx + (CGFloat(j) - CGFloat(max(0, coins - 1)) / 2) * 15
                dot(ctx, CGPoint(x: x, y: cy), 9, Color.roseGold.opacity(0.2))
                dot(ctx, CGPoint(x: x, y: cy), 5, Color.roseGold)
            }
        }
    }

    // MARK: 3) MRR snowball: one $79 layer per client, stacking month after month

    static func snowball(_ ctx: GraphicsContext, _ r: CGRect, p: Double, t: Double) {
        axes(ctx, r)
        let months = BrainLabMath.snowMonths
        let m = BrainLabMath.monthly
        let top = BrainLabMath.mrr * 1.12
        func pt(_ x: Double, _ v: Double) -> CGPoint {
            CGPoint(x: r.minX + r.width * CGFloat(x / months), y: r.maxY - r.height * CGFloat(v / top))
        }
        let axis = Color.white.opacity(0.45)
        label(ctx, "MONTH 1", CGPoint(x: r.minX, y: r.maxY + 12), axis, anchor: .leading)
        label(ctx, BrainLabFmt.whole(months), CGPoint(x: r.maxX, y: r.maxY + 12), axis, anchor: .trailing)
        let xEnd = months * clamp(p)
        let clients: Int = xEnd <= 0 ? 0 : min(Int(months), Int((xEnd - 0.000001).rounded(.up)))
        let hit = clients >= BrainLabMath.clientsForGoal
        let goalColor: Color = hit ? Color.orbitGood : Color.orbitCyan
        let gy = pt(0, BrainLabMath.mrrGoal).y
        hLine(ctx, r, gy, goalColor.opacity(0.6))
        let goalText = (hit ? "GOAL HIT · " : "GOAL · ") + BrainLabFmt.money(BrainLabMath.mrrGoal) + "/mo"
        label(ctx, goalText, CGPoint(x: r.minX + 6, y: gy - 9), goalColor, anchor: .leading)
        guard clients > 0 else { return }
        var outline = Path()
        outline.move(to: pt(0, 0))
        for k in 0..<clients {
            let x0 = Double(k)
            let a = pt(x0, m * Double(k + 1))
            let b = pt(xEnd, m * Double(k))
            let rect = CGRect(x: a.x, y: a.y, width: max(0, b.x - a.x), height: max(0, b.y - a.y))
            let bright: Double = k % 2 == 0 ? 0.85 : 0.55
            let g = Gradient(colors: [Color.roseGold.opacity(bright), Color.orbitWarm.opacity(bright * 0.5)])
            ctx.fill(Path(rect), with: .linearGradient(g, startPoint: CGPoint(x: rect.minX, y: rect.minY),
                                                       endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
            outline.addLine(to: pt(x0, m * Double(k)))
            outline.addLine(to: pt(x0, m * Double(k + 1)))
        }
        let mrr = m * Double(clients)
        outline.addLine(to: pt(xEnd, mrr))
        glow(ctx, outline, Color.roseGold, width: 2)
        let tip = pt(xEnd, mrr)
        head(ctx, tip, t: t)
        let right = xEnd > months * 0.5
        let lx: CGFloat = tip.x + (right ? -8 : 8)
        let anchor: UnitPoint = right ? .trailing : .leading
        label(ctx, BrainLabFmt.money(mrr) + "/mo", CGPoint(x: lx, y: tip.y - 24), Color.roseGold, size: 14, anchor: anchor)
        let who = String(clients) + (clients == 1 ? " CLIENT" : " CLIENTS")
        label(ctx, who, CGPoint(x: lx, y: tip.y - 9), Color.white.opacity(0.6), anchor: anchor)
    }

    // MARK: 4) compound interest: A = P(1 + r/n)^(nt), drawn year by year

    static func compound(_ ctx: GraphicsContext, _ r: CGRect, p: Double, t: Double) {
        axes(ctx, r)
        let years = BrainLabMath.years
        let principal = BrainLabMath.principal
        let top = BrainLabMath.grown * 1.12
        func pt(_ x: Double, _ v: Double) -> CGPoint {
            CGPoint(x: r.minX + r.width * CGFloat(x / years), y: r.maxY - r.height * CGFloat(v / top))
        }
        let axis = Color.white.opacity(0.45)
        label(ctx, "0", CGPoint(x: r.minX, y: r.maxY + 12), axis)
        label(ctx, BrainLabFmt.whole(years / 2), CGPoint(x: r.midX, y: r.maxY + 12), axis)
        label(ctx, BrainLabFmt.whole(years) + " YRS", CGPoint(x: r.maxX, y: r.maxY + 12), axis, anchor: .trailing)
        let py = pt(0, principal).y
        hLine(ctx, r, py, Color.orbitCyan.opacity(0.5))
        label(ctx, "YOU PUT IN " + BrainLabFmt.money(principal), CGPoint(x: r.maxX, y: py + 11), Color.orbitCyan, anchor: .trailing)
        let xEnd = years * clamp(p)
        guard xEnd > 0 else { return }
        let start = pt(0, principal)
        let end = pt(xEnd, 0)
        ctx.fill(Path(CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)),
                 with: .color(Color.orbitCyan.opacity(0.1)))
        let curve = trace(0, xEnd, steps: max(2, Int(xEnd * 12))) { x in pt(x, BrainLabMath.compound(x)) }
        var growth = curve
        growth.addLine(to: pt(xEnd, principal))
        growth.addLine(to: pt(0, principal))
        growth.closeSubpath()
        fillDown(ctx, growth, r, Color.roseGold)
        glow(ctx, curve, Color.roseGold, width: 2.2)
        let v = BrainLabMath.compound(xEnd)
        let tip = pt(xEnd, v)
        head(ctx, tip, t: t)
        let right = xEnd > years * 0.6
        let lx: CGFloat = tip.x + (right ? -8 : 8)
        let anchor: UnitPoint = right ? .trailing : .leading
        label(ctx, BrainLabFmt.money(v, cents: true), CGPoint(x: lx, y: tip.y - 14), Color.roseGold, size: 13, anchor: anchor)
    }

    // MARK: 5) rule of 72: growth at 8% and 12%, and where each one doubles

    static func doubling(_ ctx: GraphicsContext, _ r: CGRect, p: Double, t: Double) {
        axes(ctx, r)
        let span: Double = 12
        let lo: Double = 0.8
        let hi: Double = 4.0
        func pt(_ x: Double, _ v: Double) -> CGPoint {
            CGPoint(x: r.minX + r.width * CGFloat(x / span), y: r.maxY - r.height * CGFloat((v - lo) / (hi - lo)))
        }
        let axis = Color.white.opacity(0.45)
        label(ctx, "0", CGPoint(x: r.minX, y: r.maxY + 12), axis)
        label(ctx, BrainLabFmt.whole(span) + " YRS", CGPoint(x: r.maxX, y: r.maxY + 12), axis, anchor: .trailing)
        let y1 = pt(0, 1).y
        let y2 = pt(0, 2).y
        label(ctx, "1×", CGPoint(x: r.minX - 6, y: y1), Color.white.opacity(0.5), anchor: .trailing)
        label(ctx, "2×", CGPoint(x: r.minX - 6, y: y2), Color.roseGold, size: 12, anchor: .trailing)
        hLine(ctx, r, y2, Color.roseGold.opacity(0.55))
        label(ctx, "DOUBLED", CGPoint(x: r.maxX, y: y2 - 9), Color.roseGold, anchor: .trailing)

        let lines: [(Double, Double, Color, Double)] = [
            (BrainLabMath.rateLow, clamp(p), Color.orbitCyan, BrainLabMath.doubleLow),
            (BrainLabMath.rateHigh, clamp(p - 1), Color.roseGold, BrainLabMath.doubleHigh)
        ]
        for (rate, k, color, yearsToDouble) in lines {
            guard k > 0 else { continue }
            let xEnd = span * k
            let growth = 1 + rate / 100
            let curve = trace(0, xEnd, steps: max(2, Int(xEnd * 10))) { x in pt(x, pow(growth, x)) }
            glow(ctx, curve, color, width: 2)
            let tip = pt(xEnd, pow(growth, xEnd))
            dot(ctx, tip, 3.5, Color.white)
            let right = xEnd > span * 0.8
            let lx: CGFloat = tip.x + (right ? -8 : 8)
            let anchor: UnitPoint = right ? .trailing : .leading
            label(ctx, BrainLabFmt.whole(rate) + "%", CGPoint(x: lx, y: tip.y - 12), color, size: 12, anchor: anchor)
            // the rule's answer, marked where the curve reaches 2x
            if xEnd >= yearsToDouble {
                let a = clamp((xEnd - yearsToDouble) / 0.8)
                let mark = pt(yearsToDouble, 2)
                var drop = Path()
                drop.move(to: mark)
                drop.addLine(to: CGPoint(x: mark.x, y: r.maxY))
                ctx.stroke(drop, with: .color(color.opacity(0.6 * a)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                dot(ctx, mark, 9, color.opacity(0.25 * a))
                dot(ctx, mark, 4.5, color.opacity(a))
                label(ctx, BrainLabFmt.whole(yearsToDouble) + " YRS", CGPoint(x: mark.x, y: r.maxY - 10), color.opacity(a), size: 11)
            }
        }
    }

    // MARK: backdrop, hero and burst

    static func stars(_ ctx: GraphicsContext, size: CGSize, t: Double, tint: Color) {
        let w = Double(size.width)
        let h = Double(size.height)
        for i in 0..<70 {
            let fx = BrainLabRand.unit(i, 11)
            let fy = BrainLabRand.unit(i, 12)
            let sp = 0.004 + 0.01 * BrainLabRand.unit(i, 13)
            var y = (fy - t * sp).truncatingRemainder(dividingBy: 1)
            if y < 0 { y += 1 }
            let x = fx * w + sin(t * 0.3 + Double(i)) * 6
            let twinkle = 0.3 + 0.7 * abs(sin(t * (0.5 + fx) + Double(i)))
            let rad = 0.5 + 1.4 * BrainLabRand.unit(i, 14)
            let c: Color = i % 6 == 0 ? Color.roseGold : tint
            dot(ctx, CGPoint(x: x, y: y * h), CGFloat(rad), c.opacity(0.15 + 0.5 * twinkle))
        }
        let glyphs = ["∑", "π", "∫", "%", "$", "×", "√", "∞", "÷", "Δ", "=", "e"]
        for i in 0..<14 {
            let fx = BrainLabRand.unit(i, 21)
            let fy = BrainLabRand.unit(i, 22)
            let sp = 0.006 + 0.006 * BrainLabRand.unit(i, 23)
            var y = (fy - t * sp).truncatingRemainder(dividingBy: 1)
            if y < 0 { y += 1 }
            let s = 14 + 20 * BrainLabRand.unit(i, 24)
            let a = 0.05 + 0.07 * abs(sin(t * 0.4 + Double(i)))
            let c: Color = i % 3 == 0 ? Color.roseGold : tint
            let glyph = Text(glyphs[i % glyphs.count]).font(.system(size: CGFloat(s), weight: .ultraLight)).foregroundColor(c.opacity(a))
            ctx.draw(glyph, at: CGPoint(x: fx * w, y: y * h))
        }
    }

    static func rotate(_ x: Double, _ y: Double, _ a: Double, _ c: CGPoint) -> CGPoint {
        CGPoint(x: Double(c.x) + x * cos(a) - y * sin(a), y: Double(c.y) + x * sin(a) + y * cos(a))
    }

    static func hero(_ ctx: GraphicsContext, size: CGSize, t: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        dot(ctx, c, 34, Color.orbitCyan.opacity(0.08))
        dot(ctx, c, 18, Color.orbitCyan.opacity(0.14))
        let rx: Double = 66
        let ry: Double = 18
        for k in 0..<3 {
            let tilt = Double(k) * Double.pi / 3
            var ring = Path()
            for s in 0...60 {
                let a = Double(s) / 60 * 2 * Double.pi
                let q = rotate(rx * cos(a), ry * sin(a), tilt, c)
                if s == 0 { ring.move(to: q) } else { ring.addLine(to: q) }
            }
            ctx.stroke(ring, with: .color(Color.orbitCyan.opacity(0.22)), lineWidth: 0.8)
            let a = t * (0.9 + 0.35 * Double(k)) + Double(k) * 2
            let q = rotate(rx * cos(a), ry * sin(a), tilt, c)
            let col: Color = k == 1 ? Color.roseGold : Color.orbitCyan
            dot(ctx, q, 7, col.opacity(0.25))
            dot(ctx, q, 3, col)
        }
        var halo = ctx
        halo.addFilter(.blur(radius: 8))
        halo.draw(Text("∑").font(.system(size: 34, weight: .ultraLight)).foregroundColor(Color.orbitCyan), at: c)
        ctx.draw(Text("∑").font(.system(size: 34, weight: .ultraLight)).foregroundColor(Color.white), at: c)
    }

    static func burst(_ ctx: GraphicsContext, size: CGSize, e: Double) {
        guard e >= 0, e < 1.8 else { return }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let fade = 1 - e / 1.8
        if e < 0.7 {
            let rr = CGFloat(30 + 360 * e)
            let ring = Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
            ctx.stroke(ring, with: .color(Color.roseGold.opacity(0.7 * (1 - e / 0.7))), lineWidth: 2)
        }
        for i in 0..<48 {
            let ang = BrainLabRand.unit(i, 31) * 2 * Double.pi
            let sp = 110 + 240 * BrainLabRand.unit(i, 32)
            let d = sp * e * (1 - 0.22 * e)
            let x = Double(c.x) + cos(ang) * d
            let y = Double(c.y) + sin(ang) * d + 90 * e * e
            let rad = 1.4 + 2.6 * BrainLabRand.unit(i, 33)
            let col: Color = i % 4 == 0 ? Color.roseCream : Color.roseGold
            dot(ctx, CGPoint(x: x, y: y), CGFloat(rad), col.opacity(fade))
        }
    }
}
