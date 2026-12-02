import SwiftUI

// MARK: - ORBIT Intelligence briefing: the day as a printed brief, plus the Reality Engine's real numbers.

struct BriefingView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var voice = OrbitVoice.shared

    @State private var brief: Briefing?
    @State private var loading = false
    @State private var fresh = false
    @State private var startedAt = Date()
    @State private var failure: String?
    @State private var note: String?
    @State private var job: Task<Void, Never>?
    @State private var spoke = false

    var body: some View {
        ZStack {
            // ORBIT HOLO: the screen stands on the 3D stage, rendered once (a still: zero ongoing cost)
            HoloStage(hero: .lotus, energy: 0.45, tint: .holoViolet, still: true, paused: false, camera: .low)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    masthead
                    controls
                    if let failure {
                        BriefErrorCard(message: failure, retry: { start(fresh: brief != nil) })
                    }
                    sections
                    priorities
                    BriefRealityPanel(reality: brief?.reality, loaded: brief != nil)
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 48)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if brief == nil && !loading { await load(fresh: false) }
        }
        .onDisappear {
            job?.cancel()
            if spoke && voice.speaking { voice.stop() }
        }
    }

    // MARK: masthead

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                HoloLabel("ORBIT INTELLIGENCE", tint: .holoLilac)
                Spacer(minLength: 8)
                BriefCloseButton { dismiss() }
            }
            Text(dateTitle)
                .font(.system(size: 40, weight: .ultraLight))
                .foregroundStyle(Holo.title)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text("Your day. Your objectives.")
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(.white.opacity(0.6))
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 0.5)
                .padding(.top, 4)
            Text(stamp)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    private var dateTitle: String {
        guard let brief, !brief.date.isEmpty else { return "–" }
        return brief.date
    }

    private var stamp: String {
        guard let brief else { return loading ? "PULLING THE BRIEF…" : "–" }
        let when = BriefFormat.time(brief.generatedAt)
        let source = brief.cached ? "CACHED" : "FRESH"
        if when.isEmpty { return source }
        return "GENERATED \(when) · \(source)"
    }

    // MARK: controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    start(fresh: true)
                } label: {
                    refreshLabel
                }
                .buttonStyle(PressScale())
                .disabled(loading)

                Button {
                    toggleSpeak()
                } label: {
                    speakLabel
                }
                .buttonStyle(PressScale())
                .disabled(brief == nil && !voice.speaking)

                Spacer(minLength: 0)
            }
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.orbitWarm)
            }
        }
    }

    private var refreshLabel: some View {
        HStack(spacing: 8) {
            if loading {
                ProgressView().controlSize(.small).tint(.holoLilac)
                Text(fresh ? "Rewriting" : "Loading")
                BriefElapsed(since: startedAt)
            } else {
                Image(systemName: "arrow.clockwise")
                Text("Refresh")
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.holoLilac)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .holoGlass(22, tint: .holoLilac)
    }

    private var speakLabel: some View {
        let on = voice.speaking
        let dim: Double = brief == nil && !on ? 0.4 : 1
        return HStack(spacing: 8) {
            Image(systemName: on ? "stop.fill" : "speaker.wave.2.fill")
            Text(on ? "Stop" : "Speak")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.holoMagenta.opacity(dim))
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .holoGlass(22, tint: .holoMagenta)
    }

    // MARK: the brief

    private var sections: some View {
        VStack(spacing: 14) {
            BriefSection(number: "01", title: "PRIMARY OBJECTIVE", text: brief?.objective, tint: .holoLilac)
            BriefSection(number: "02", title: "CRITICAL", text: brief?.critical, tint: .orbitHot)
            BriefSection(number: "03", title: "OPPORTUNITY", text: brief?.opportunity, tint: .orbitGood)
            BriefSection(number: "04", title: "STRATEGIC WARNING", text: brief?.warning, tint: .orbitWarm)
        }
    }

    private var priorities: some View {
        VStack(alignment: .leading, spacing: 14) {
            HoloLabel("TODAY'S 3 PRIORITIES", tint: .holoLilac)
            if let brief {
                if brief.priorities.isEmpty {
                    Text("No priorities came back with this briefing.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.45))
                } else {
                    ForEach(Array(brief.priorities.prefix(3).enumerated()), id: \.offset) { pair in
                        BriefPriorityRow(index: pair.offset + 1, text: pair.element)
                    }
                }
            } else {
                ForEach([1, 2, 3], id: \.self) { i in
                    BriefPriorityRow(index: i, text: nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .holoGlass(20, tint: .holoViolet)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 0.5)
            Text("EXECUTION IS THE DIFFERENCE.")
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                .tracking(3.5)
                .foregroundStyle(Color.holoLilac.opacity(0.9))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 10)
    }

    // MARK: actions

    private func start(fresh wantFresh: Bool) {
        guard !loading else { return }
        job?.cancel()
        job = Task { @MainActor in
            await load(fresh: wantFresh)
        }
    }

    @MainActor
    private func load(fresh wantFresh: Bool) async {
        loading = true
        fresh = wantFresh
        startedAt = Date()
        failure = nil
        note = nil
        defer { loading = false }
        do {
            let b = try await OrbitOS.briefing(fresh: wantFresh)
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.3)) {
                brief = b
            }
            if wantFresh { SoundFX.shared.play(.done) }
        } catch {
            if Task.isCancelled { return }
            SoundFX.shared.play(.error)
            failure = OrbitOS.explain(error)
        }
    }

    private func toggleSpeak() {
        Haptics.tap()
        note = nil
        if voice.speaking {
            voice.stop()
            return
        }
        guard let brief else { return }
        guard OrbitVoice.enabled else {
            note = "ORBIT's voice is off in Settings."
            return
        }
        let line = BriefFormat.speech(brief)
        guard !line.isEmpty else {
            note = "Nothing to read yet."
            return
        }
        spoke = true
        voice.say(line)
    }
}

// MARK: - Pieces

private struct BriefSection: View {
    let number: String
    let title: String
    let text: String?
    let tint: Color

    var body: some View {
        let empty = (text ?? "").isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(number)
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundStyle(tint)
                HoloLabel(title, tint: tint)
                Spacer(minLength: 0)
            }
            Text(shown)
                .font(.system(size: 17, weight: .regular))
                .lineSpacing(3)
                .foregroundStyle(Color.white.opacity(empty ? 0.35 : 0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .holoGlass(20, tint: tint)
    }

    /// "–" until the briefing arrives; an honest note when a section came back empty.
    private var shown: String {
        guard let text else { return "–" }
        return text.isEmpty ? "Nothing reported." : text
    }
}

private struct BriefPriorityRow: View {
    let index: Int
    let text: String?

    var body: some View {
        let label = index < 10 ? "0\(index)" : String(index)
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label)
                .font(.system(size: 22, weight: .ultraLight, design: .monospaced))
                .foregroundStyle(Color.holoLilac)
            Text(text ?? "–")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(Color.white.opacity(text == nil ? 0.35 : 0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct BriefStatItem: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

private struct BriefRealityPanel: View {
    let reality: Reality?
    let loaded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                HoloLabel("REALITY ENGINE", tint: .holoIce)
                Spacer(minLength: 8)
                Text(daysText)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(Color.orbitWarm)
            }
            money
            BriefBar(fraction: fraction)
            HStack {
                Text(gapText)
                Spacer(minLength: 8)
                Text(percentText)
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.6))
            grid
            basis
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .holoGlass(20, tint: .holoBlue)
    }

    private var money: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(BriefFormat.money(reality?.actual))
                .font(.system(size: 30, weight: .light, design: .monospaced))
                .foregroundStyle(Color.holoIce)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("of " + BriefFormat.money(reality?.target))
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    /// actual / target, capped to 0...1 for the bar.
    private var fraction: Double {
        guard let r = reality, r.target > 0, r.actual.isFinite, r.target.isFinite else { return 0 }
        let raw = r.actual / r.target
        return min(max(raw, 0), 1)
    }

    private var percentText: String {
        guard let r = reality, r.target > 0, r.actual.isFinite, r.target.isFinite else { return "–" }
        let pct = (r.actual / r.target * 100).rounded()
        guard pct.isFinite, abs(pct) < 1_000_000 else { return "–" }
        return "\(Int(pct))% OF TARGET"
    }

    private var gapText: String {
        guard let r = reality else { return "GAP –" }
        if r.target <= 0 { return "NO TARGET SET" }
        if r.gap <= 0 { return "TARGET MET" }
        return "GAP " + BriefFormat.money(r.gap)
    }

    private var daysText: String {
        guard let r = reality else { return "– DAYS LEFT" }
        return r.daysLeft == 1 ? "1 DAY LEFT" : "\(r.daysLeft) DAYS LEFT"
    }

    private var stats: [BriefStatItem] {
        let r = reality
        var out: [BriefStatItem] = []
        out.append(BriefStatItem(label: "LEADS", value: BriefFormat.count(r?.leads)))
        out.append(BriefStatItem(label: "HOT", value: BriefFormat.count(r?.hot)))
        out.append(BriefStatItem(label: "CALLS 7D", value: BriefFormat.count(r?.calls7d)))
        out.append(BriefStatItem(label: "TALKS 7D", value: BriefFormat.count(r?.talks7d)))
        out.append(BriefStatItem(label: "WON THIS MONTH", value: BriefFormat.count(r?.wonMonth)))
        out.append(BriefStatItem(label: "AVG DEAL", value: BriefFormat.money(r?.avgDeal)))
        out.append(BriefStatItem(label: "DEALS NEEDED", value: BriefFormat.count(r?.dealsNeeded)))
        out.append(BriefStatItem(label: "CALLS/DAY NEEDED", value: BriefFormat.count(r?.callsPerDayNeeded)))
        return out
    }

    private var grid: some View {
        let column = GridItem(.flexible(), spacing: 10, alignment: .topLeading)
        let columns: [GridItem] = Array(repeating: column, count: 4)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(stats) { item in
                BriefStat(item: item)
            }
        }
    }

    @ViewBuilder
    private var basis: some View {
        if let r = reality, !r.basis.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(r.basis.enumerated()), id: \.offset) { pair in
                    Text("· " + pair.element)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if loaded && reality == nil {
            Text("The Reality Engine sent no numbers with this briefing.")
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct BriefStat: View {
    let item: BriefStatItem

    var body: some View {
        let empty = item.value == "–"
        VStack(alignment: .leading, spacing: 4) {
            Text(item.value)
                .font(.system(size: 19, weight: .light, design: .monospaced))
                .foregroundStyle(Color.white.opacity(empty ? 0.35 : 1))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(item.label)
                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(Color.holoIce.opacity(0.85))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Actual vs target: a rose-gold fill on a dark track, never past 100%.
private struct BriefBar: View {
    let fraction: Double

    static let glowFill = LinearGradient(colors: [Color.holoViolet.opacity(0.8), Color.holoLilac, Color.white.opacity(0.95)],
                                         startPoint: .leading, endPoint: .trailing)

    var body: some View {
        GeometryReader { geo in
            let full: CGFloat = geo.size.width
            let minimum: CGFloat = fraction > 0 ? 6 : 0
            let width: CGFloat = max(minimum, full * CGFloat(fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                    .overlay(Capsule().strokeBorder(Color.holoLilac.opacity(0.25), lineWidth: 0.6))
                Capsule()
                    .fill(BriefBar.glowFill)
                    .frame(width: width)
            }
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("Progress to target")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// Real seconds since `since`, ticking once a second.
private struct BriefElapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text("\(seconds) s").monospacedDigit()
        }
    }
}

private struct BriefErrorCard: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Color.orbitWarm)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Haptics.tap()
                retry()
            } label: {
                Text("Retry")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(Color.orbitWarm, in: Capsule())
            }
            .buttonStyle(PressScale())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .holoGlass(16, tint: .orbitWarm)
    }
}

private struct BriefCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44)
                .background(Holo.orbFill(.holoViolet), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Close")
    }
}

private enum BriefFormat {
    static func count(_ n: Int?) -> String {
        guard let n else { return "–" }
        return n.formatted()
    }

    /// "$" + whole dollars with grouping; "–" until there's a real number.
    static func money(_ value: Double?) -> String {
        guard let value, value.isFinite, abs(value) < 1e12 else { return "–" }
        let whole = Int(value)
        return "$" + whole.formatted()
    }

    static let stampIn: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    static let stampOut: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()

    /// "2026-11-27T07:02:11" -> "7:02 AM" (the raw text if it isn't a timestamp).
    static func time(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s.count >= 19, let date = stampIn.date(from: String(s.prefix(19))) else { return s.uppercased() }
        return stampOut.string(from: date).uppercased()
    }

    /// The objective plus the three priorities, as sentences for ORBIT's voice.
    static func speech(_ b: Briefing) -> String {
        var parts: [String] = []
        let objective = b.objective.trimmingCharacters(in: .whitespacesAndNewlines)
        if !objective.isEmpty { parts.append("Primary objective. " + sentence(objective)) }
        let names = ["one", "two", "three"]
        for (i, raw) in b.priorities.prefix(3).enumerated() {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.isEmpty { continue }
            let name = i < names.count ? names[i] : String(i + 1)
            parts.append("Priority \(name). " + sentence(p))
        }
        return parts.joined(separator: " ")
    }

    private static func sentence(_ s: String) -> String {
        if s.hasSuffix(".") || s.hasSuffix("!") || s.hasSuffix("?") { return s }
        return s + "."
    }
}
