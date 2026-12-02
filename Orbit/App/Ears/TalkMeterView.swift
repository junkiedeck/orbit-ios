import SwiftUI
import UIKit

// ORBIT 3.0 #46 Talk Meter: how much of a conversation the user does the talking, his pace, filler words and questions,
// live. In a conversation the AirPods mic hears him far louder than the other person, which is how his talking is
// told apart (iOS gives an app one mic at a time). Practicing alone, everything heard is him. A quiet word in his ear
// when a stretch runs long ("Ask a question.") or he speeds up ("Slow down."). Only the numbers go to the PC, never
// the words. The rules are TalkMeter in Ears/Core, unit tested.

final class TalkSession: ObservableObject {
    @Published private(set) var summary = TalkSummary()
    @Published private(set) var running = false
    @Published private(set) var talking = false
    @Published private(set) var calibrating = false
    @Published private(set) var saved: [TalkRecord] = []
    @Published var notice: String?
    @Published var problem: String?
    @Published var mode: TalkMeter.Mode = .wearer

    let ears = LiveSpeech()
    let voice = EarSpeaker()

    private var meter = TalkMeter(mode: .wearer)
    private var startedAt = 0.0
    private var lastPublish = 0.0
    private var sample: [Double] = []
    private var calibrateUntil = 0.0

    struct TalkRecord: Identifiable, Equatable {
        let id = UUID()
        let share: Double
        let wpm: Int
    }

    func start() {
        guard !running else { return }
        meter = TalkMeter(mode: mode)
        summary = TalkSummary()
        notice = nil
        problem = nil
        startedAt = EarsClock.now
        voice.volume = 0.55
        voice.rate = 0.55
        voice.onSpeaking = { [weak self] on in self?.ears.mute(on) }
        ears.roomMic = false
        ears.onUtterance = { [weak self] text in self?.sentence(text) }
        ears.onDecibels = { [weak self] db in
            DispatchQueue.main.async { self?.level(Double(db)) }
        }
        ears.start(continuous: true)
        running = true
        Haptics.tap()
    }

    func stop() {
        guard running else { return }
        ears.stop()
        ears.onUtterance = nil
        ears.onDecibels = nil
        voice.stop()
        running = false
        talking = false
        calibrating = false
        summary = meter.summary
        save()
    }

    /// Learns how loud the user is in the AirPods mic: he talks for three seconds.
    func calibrate() {
        guard running, mode == .wearer else { return }
        sample = []
        calibrateUntil = EarsClock.now + 3
        calibrating = true
        Haptics.select()
    }

    private func level(_ db: Double) {
        guard running else { return }
        let t = EarsClock.now
        if calibrating {
            if t < calibrateUntil {
                sample.append(db)
            } else {
                calibrating = false
                let loud = sample.sorted().suffix(max(1, sample.count / 3))     // the loudest third: his voice
                if loud.count >= 8 {
                    meter.calibrate(myLevel: loud.reduce(0, +) / Double(loud.count))
                    notice = "Got your voice."
                } else {
                    notice = "Didn't hear you. Try again, talking normally."
                }
            }
        }
        if let a = meter.level(db, t: t) { alert(a) }
        let now = meter.run > 0
        if now != talking { talking = now }
        if t - lastPublish >= 0.25 {
            lastPublish = t
            summary = meter.summary
        }
    }

    private func sentence(_ text: String) {
        guard running else { return }
        if let a = meter.sentence(text, t: EarsClock.now) { alert(a) }
        summary = meter.summary
    }

    private func alert(_ a: TalkMeter.Alert) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        switch a {
        case .longTalk(let s):
            notice = "\(s) seconds straight. Ask them something."
            voice.say("Ask a question.")
        case .fast(let w):
            notice = "About \(w) words a minute. Slow down a little."
            voice.say("Slow down.")
        }
    }

    private func save() {
        let s = summary
        guard s.seconds >= 20 else { return }
        let body: [String: Any] = ["mode": mode.rawValue, "where": "talk",
                                   "summary": ["seconds": s.seconds, "share": s.share, "wpm": s.wpm, "words": s.words,
                                               "questions": s.questions, "fillers": s.fillerTotal, "longest": s.longest]]
        Task { [weak self] in
            guard let d = try? await EarsAPI.call("/api/orbit/talk", body: body, timeout: 20) else { return }
            let rows = ((d["sessions"] as? [[String: Any]]) ?? []).map {
                TalkRecord(share: EarsAPI.num($0["share"]), wpm: Int(EarsAPI.num($0["wpm"])))
            }
            await MainActor.run { self?.saved = rows }
        }
    }
}

struct TalkMeterView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var talk = TalkSession()

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Talk Meter", title: talk.running ? "Listening" : "How you talk") { close() }
                    if !talk.running { modePicker }
                    share
                    stats
                    if talk.running {
                        EarsLevel(ears: talk.ears, height: 30)
                        EarsRouteChip(ears: talk.ears)
                    }
                    if let n = talk.notice { EarsNote(text: n) }
                    if let p = talk.problem { EarsNote(text: p, warn: true) }
                    EarsMicProblem(ears: talk.ears)
                    if !talk.running && talk.summary.seconds > 0 { notes }
                    if !talk.saved.isEmpty && !talk.running { trend }
                    controls
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
        .preferredColorScheme(.dark)
        .onDisappear { talk.stop() }
    }

    private var modePicker: some View {
        Picker("Where", selection: $talk.mode) {
            Text("Conversation (AirPods)").tag(TalkMeter.Mode.wearer)
            Text("Practicing alone").tag(TalkMeter.Mode.solo)
        }
        .pickerStyle(.segmented)
    }

    private var share: some View {
        let s = talk.summary
        let pct: Int = Int((s.share * 100).rounded())
        let heard: Bool = s.mine + s.theirs > 0
        let label: String = heard ? "You talked \(pct) percent of the time" : "Nothing heard yet"
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.10), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: CGFloat(heard ? s.share : 0))
                    .stroke(pct > 65 ? Color.chromeWarm : Color.chromeIce, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.3), value: s.share)
                VStack(spacing: 2) {
                    Text(heard ? "\(pct)%" : "–")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.chromeText)
                    Text("you")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.chromeText3)
                }
            }
            .frame(width: 120, height: 120)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            VStack(alignment: .leading, spacing: 6) {
                Text(talk.talking ? "You're talking" : (talk.running ? "Listening" : "Ready"))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(talk.talking ? Color.chromeIce : Color.chromeText)
                EarsNote(text: talk.mode == .wearer
                         ? "Sweet spot: under 60%. Let them talk; ask questions."
                         : "Everything heard counts as you. Practice your pitch out loud.")
                if talk.running && talk.mode == .wearer {
                    ChromePill(title: talk.calibrating ? "Talk now…" : "Learn my voice", trailing: "waveform",
                               height: 32, fontSize: 13) { talk.calibrate() }
                        .disabled(talk.calibrating)
                }
            }
        }
        .padding(16)
        .chromeGlass(radius: 24)
    }

    private var stats: some View {
        let s = talk.summary
        let ranked: [(key: String, value: Int)] = s.fillers.sorted { $0.value > $1.value }
        let top: String = ranked.prefix(2).map { "\"\($0.key)\" ×\($0.value)" }.joined(separator: ", ")
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                stat("Words a minute", s.wpm > 0 ? "\(Int(s.wpm))" : "–", s.wpm >= 190 ? Color.chromeWarm : Color.chromeText)
                stat("Questions", "\(s.questions)", Color.chromeText)
            }
            HStack(spacing: 10) {
                stat("Longest stretch", s.longest > 0 ? "\(Int(s.longest)) s" : "–", s.longest >= 45 ? Color.chromeWarm : Color.chromeText)
                stat("Filler words", top.isEmpty ? "\(s.fillerTotal)" : top, Color.chromeText)
            }
        }
    }

    private func stat(_ name: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(Color.chromeText3)
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .padding(.horizontal, 14)
        .chromeGlass(radius: 18)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("How it went")
            ForEach(talk.summary.notes(), id: \.self) { n in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Color.chromeIce).frame(width: 5, height: 5).padding(.top, 7)
                    Text(n)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var trend: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("Your last sessions: share of talking")
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(talk.saved) { r in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(r.share > 0.65 ? Color.chromeWarm : Color.chromeIce)
                        .frame(width: 14, height: max(4, CGFloat(r.share) * 70))
                }
            }
            .frame(height: 72, alignment: .bottom)
        }
    }

    private var controls: some View {
        Group {
            if talk.running {
                EarsButton(title: "Stop and see how it went", icon: "stop.fill", tint: Color.chromeWarm) { talk.stop() }
            } else {
                EarsButton(title: "Start listening", icon: "speedometer") { talk.start() }
            }
        }
    }

    private func close() {
        talk.stop()
        dismiss()
    }
}
