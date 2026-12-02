import SwiftUI
import UIKit

// MARK: - Mission Control: Rose's mission engine, live (every 4 s while this screen is up).
// Progress is exactly what the server reports: steps done / steps total, never an invented percentage.

@MainActor
final class MissionControlModel: ObservableObject {
    @Published var board: MissionBoard?
    @Published var error: String?
    @Published var loaded = false
    @Published var busy: Set<String> = []          // mission or approval ids with a request in flight
    @Published var line: String?
    @Published var lineOK = true
    @Published var starting = false

    /// The caller's .task cancels this when the screen goes away.
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        }
    }

    func refresh() async {
        do {
            let b = try await OrbitOS.missions()
            board = b
            error = nil
        } catch {
            if error is CancellationError { return }
            self.error = OrbitOS.explain(error)
        }
        loaded = true
    }

    func cancel(_ m: MissionInfo) { act("cancel", m.id) }

    func resume(_ m: MissionInfo) { act("resume", m.id) }

    private func act(_ action: String, _ id: String) {
        guard !id.isEmpty, !busy.contains(id) else { return }
        busy.insert(id)
        Task { [weak self] in
            do {
                try await OrbitOS.missionAction(action, id: id)
                guard let self else { return }
                self.busy.remove(id)
                self.say(action == "cancel" ? "Mission cancelled." : "Mission resumed.", ok: true)
                SoundFX.shared.play(.done, volume: 0.6)
                await self.refresh()
            } catch {
                guard let self else { return }
                self.busy.remove(id)
                if error is CancellationError { return }
                self.say(OrbitOS.explain(error), ok: false)
                SoundFX.shared.play(.error, volume: 0.6)
            }
        }
    }

    func decide(_ a: MissionApproval, approved: Bool) {
        guard !a.id.isEmpty, !busy.contains(a.id) else { return }
        busy.insert(a.id)
        Task { [weak self] in
            do {
                try await OrbitOS.decide(approval: a.id, approved: approved)
                guard let self else { return }
                self.busy.remove(a.id)
                self.say(approved ? "Approved. Rose carries on." : "Denied. Rose won't do that step.", ok: true)
                SoundFX.shared.play(approved ? .done : .stop, volume: 0.6)
                await self.refresh()
            } catch {
                guard let self else { return }
                self.busy.remove(a.id)
                if error is CancellationError { return }
                self.say(OrbitOS.explain(error), ok: false)
                SoundFX.shared.play(.error, volume: 0.6)
            }
        }
    }

    func start(_ goal: String) async -> Bool {
        let g = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !g.isEmpty, !starting else { return false }
        starting = true
        defer { starting = false }
        do {
            let id = try await OrbitOS.startMission(g)
            say((id.isEmpty || id == "0") ? "Mission started." : "Mission \(id) started.", ok: true)
            SoundFX.shared.play(.done, volume: 0.7)
            await refresh()
            return true
        } catch {
            if error is CancellationError { return false }
            say(OrbitOS.explain(error), ok: false)
            SoundFX.shared.play(.error, volume: 0.7)
            return false
        }
    }

    private func say(_ l: String, ok: Bool) {
        line = l
        lineOK = ok
    }
}

struct MissionsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = MissionControlModel()
    @State private var goal = ""
    @State private var detail: MissionInfo?
    @State private var confirmCancel: MissionInfo?
    @FocusState private var focused: Bool

    static let examples = [
        "Find 20 Douglas County businesses with outdated websites",
        "Draft a follow-up text for every hot lead",
        "List Roseburg restaurants with no online menu",
    ]

    var body: some View {
        ZStack {
            // ORBIT HOLO: the holographic brain on its pedestal, seen from above, rendered once (a still)
            HoloStage(hero: .brain, energy: 0.45, tint: .holoViolet, still: true, paused: detail != nil,
                      camera: .overhead)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    CoreScreenHeader(kicker: "MISSION CONTROL", title: "What Rose is working on") { dismiss() }
                    statusLine
                    if let e = model.error, model.board == nil {
                        CoreErrorCard(message: e) { Task { await model.refresh() } }
                    }
                    if let l = model.line {
                        Text(l).font(.footnote.weight(.semibold))
                            .foregroundStyle(model.lineOK ? Color.orbitGood : Color.orbitWarm)
                    }
                    approvalsSection
                    activeSection
                    newMission
                    recentSection
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
        .sheet(item: $detail) { m in
            MissionDetailView(id: m.id, title: m.title.isEmpty ? m.goal : m.title)
        }
        .confirmationDialog("Cancel this mission?",
                            isPresented: Binding(get: { confirmCancel != nil }, set: { if !$0 { confirmCancel = nil } }),
                            titleVisibility: .visible) {
            if let m = confirmCancel {
                Button("Cancel mission", role: .destructive) {
                    model.cancel(m)
                    confirmCancel = nil
                }
            }
            Button("Keep it running", role: .cancel) { confirmCancel = nil }
        } message: {
            Text(confirmCancel.map { $0.title.isEmpty ? $0.goal : $0.title } ?? "")
        }
        .task { await model.poll() }
    }

    // MARK: sections

    private var statusLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(statusColor).frame(width: 6, height: 6)
            Text(statusText).font(.footnote).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HoloLabel("LIVE · 4 S", tint: CoreStyle.silver)
        }
    }

    private var statusColor: Color {
        if model.error != nil { return .orbitHot }
        return model.loaded ? .orbitGood : CoreStyle.silver
    }

    private var statusText: String {
        if let e = model.error, model.board != nil { return "Couldn't refresh: " + e }
        if let b = model.board { return b.say.isEmpty ? "–" : b.say }
        if model.error != nil { return "Mission engine unreachable." }
        return "Checking Rose's mission engine…"
    }

    @ViewBuilder
    private var approvalsSection: some View {
        if let b = model.board, !b.approvals.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HoloLabel("NEEDS YOUR OK", tint: .orbitWarm)
                ForEach(b.approvals) { a in
                    MissionApprovalCard(approval: a, busy: model.busy.contains(a.id)) { ok in
                        Haptics.tap()
                        model.decide(a, approved: ok)
                    }
                }
            }
        }
    }

    private var activeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HoloLabel("ACTIVE")
            if let b = model.board {
                if b.active.isEmpty {
                    Text("Nothing running right now.").font(.footnote).foregroundStyle(.white.opacity(0.5))
                } else {
                    ForEach(Array(b.active.enumerated()), id: \.element.id) { i, m in
                        MissionCard(mission: m, busy: model.busy.contains(m.id),
                                    onCancel: { confirmCancel = m },
                                    onResume: { model.resume(m) },
                                    onOpen: { detail = m })
                            .modifier(MissionPanelTilt(index: i))
                    }
                }
            } else {
                Text("–").font(.footnote).foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private var newMission: some View {
        VStack(alignment: .leading, spacing: 10) {
            HoloLabel("NEW MISSION")
            HStack(spacing: 6) {
                TextField("", text: $goal, prompt: Text("Give Rose a goal…").foregroundColor(.white.opacity(0.4)))
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit { start() }
                    .foregroundStyle(.white)
                    .frame(minHeight: 44)
                Button { start() } label: {
                    if model.starting {
                        ProgressView().tint(.holoLilac).frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "flag.checkered").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(canStart ? Color.holoLilac : Color.white.opacity(0.25))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                }
                .disabled(!canStart)
                .accessibilityLabel("Start mission")
            }
            .padding(.leading, 14).padding(.trailing, 4)
            .holoGlass(18)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(MissionsView.examples, id: \.self) { ex in
                    Button {
                        Haptics.select()
                        goal = ex
                        focused = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").font(.caption).foregroundStyle(Color.holoLilac.opacity(0.7))
                            Text(ex).font(.footnote).foregroundStyle(.white.opacity(0.75))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .holoGlass(12, tint: .holoViolet, blur: false)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var canStart: Bool { !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.starting }

    @ViewBuilder
    private var recentSection: some View {
        if let b = model.board, !b.recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HoloLabel("RECENT", tint: CoreStyle.silver)
                ForEach(b.recent) { m in
                    Button {
                        Haptics.select()
                        detail = m
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: MissionPhaseStrip.icon(m.status)).font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(MissionPhaseStrip.tint(m.status)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.title.isEmpty ? m.goal : m.title).font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.9)).lineLimit(2).multilineTextAlignment(.leading)
                                Text(MissionsView.recentLine(m)).font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.35))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(minHeight: 52)
                        .holoGlass(14, tint: .holoViolet, blur: false)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the mission's steps and outputs")
                }
            }
        }
    }

    static func recentLine(_ m: MissionInfo) -> String {
        var parts: [String] = [m.status.uppercased()]
        if m.stepsTotal > 0 { parts.append("\(m.stepsDone)/\(m.stepsTotal) STEPS") }
        if !m.updated.isEmpty { parts.append(String(m.updated.prefix(16)).replacingOccurrences(of: "T", with: " ")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func start() {
        let g = goal
        guard canStart else { return }
        focused = false
        Haptics.tap()
        Task { @MainActor in
            if await model.start(g) { goal = "" }
        }
    }
}

/// One live mission: title, status, phase strip, steps with a progress ring, the event log, cancel / resume.
struct MissionCard: View {
    let mission: MissionInfo
    let busy: Bool
    let onCancel: () -> Void
    let onResume: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                MissionProgressRing(done: mission.stepsDone, total: mission.stepsTotal)
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 6) {
                    Text(mission.title.isEmpty ? mission.goal : mission.title).font(.headline).foregroundStyle(.white)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    CoreChip(text: mission.status.isEmpty ? "unknown" : mission.status, tint: MissionPhaseStrip.tint(mission.status))
                }
                Spacer(minLength: 0)
            }
            MissionPhaseStrip(status: mission.status)
            if !mission.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(mission.steps.enumerated()), id: \.offset) { _, s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: MissionCard.stepIcon(s.status)).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MissionCard.stepTint(s.status))
                            Text(s.title.isEmpty ? "Step \(s.n)" : s.title).font(.footnote)
                                .foregroundStyle(.white.opacity(s.status == "done" ? 0.6 : 0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if s.attempts > 1 {
                                Text("×\(s.attempts)").font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.orbitWarm)
                            }
                        }
                    }
                }
            }
            if !mission.error.isEmpty {
                Text(mission.error).font(.footnote).foregroundStyle(Color.orbitHot)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !mission.events.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(mission.events.suffix(5).enumerated()), id: \.offset) { _, e in
                        Text(MissionCard.logLine(e)).font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.holoVoid.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 10) {
                pill("Details", "list.bullet.rectangle", .holoLilac, action: onOpen)
                if canResume { pill("Resume", "play.fill", .orbitGood, action: onResume) }
                if canCancel { pill("Cancel", "xmark", .orbitHot, action: onCancel) }
                if busy { ProgressView().tint(.holoLilac) }
            }
            .disabled(busy)
        }
        .padding(14)
        .holoGlass(20)
        .overlay(alignment: .topTrailing) {
            MissionDataTrace(seed: mission.id, done: mission.stepsDone, total: mission.stepsTotal)
                .frame(width: 64, height: 22)
                .padding(.top, 12).padding(.trailing, 14)
        }
    }

    private var status: String { mission.status.lowercased() }
    private var canResume: Bool { status == "paused" || status == "failed" }
    private var canCancel: Bool { !["done", "cancelled", "canceled", "failed"].contains(status) }

    private func pill(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Label(title, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(tint)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(tint.opacity(0.1), in: Capsule())
                .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: 0.7))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
    }

    static func stepIcon(_ s: String) -> String {
        switch s.lowercased() {
        case "done": return "checkmark.circle.fill"
        case "running", "active", "verifying": return "circle.dotted"
        case "failed", "error": return "xmark.octagon.fill"
        case "skipped": return "arrow.uturn.forward.circle"
        case "waiting", "approval": return "hand.raised.fill"
        default: return "circle"
        }
    }

    static func stepTint(_ s: String) -> Color {
        switch s.lowercased() {
        case "done": return .orbitGood
        case "running", "active", "verifying": return .holoLilac
        case "failed", "error": return .orbitHot
        case "waiting", "approval": return .orbitWarm
        default: return Color.white.opacity(0.35)
        }
    }

    static func logLine(_ e: MissionEvent) -> String {
        var t = e.ts
        if let r = t.range(of: "T") { t = String(t[r.upperBound...]) }
        t = String(t.prefix(8))
        return [t, e.kind.uppercased(), e.text].filter { !$0.isEmpty }.joined(separator: "  ")
    }
}

/// PLANNING -> EXECUTING -> VERIFYING -> DELIVERED, mapped from the mission's status; failed, cancelled and paused
/// show as their own chip.
struct MissionPhaseStrip: View {
    let status: String

    static let phases = ["PLANNING", "EXECUTING", "VERIFYING", "DELIVERED"]

    static func index(_ status: String) -> Int? {
        switch status.lowercased() {
        case "planning", "queued", "replanning": return 0
        case "running": return 1
        case "verifying": return 2
        case "done": return 3
        default: return nil
        }
    }

    static func offTrack(_ status: String) -> String? {
        switch status.lowercased() {
        case "failed": return "FAILED"
        case "cancelled", "canceled": return "CANCELLED"
        case "paused": return "PAUSED"
        default: return nil
        }
    }

    static func tint(_ status: String) -> Color {
        switch status.lowercased() {
        case "planning", "queued", "replanning", "running", "verifying": return .holoLilac
        case "done": return .orbitGood
        case "failed": return .orbitHot
        case "paused": return .orbitWarm
        default: return CoreStyle.silver
        }
    }

    static func icon(_ status: String) -> String {
        switch status.lowercased() {
        case "done": return "checkmark.seal.fill"
        case "failed": return "xmark.octagon.fill"
        case "cancelled", "canceled": return "slash.circle"
        case "paused": return "pause.circle.fill"
        default: return "flag.checkered"
        }
    }

    var body: some View {
        let cur = MissionPhaseStrip.index(status)
        let off = MissionPhaseStrip.offTrack(status)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        ZStack {
                            Capsule().fill(glow(i, cur).opacity(0.5)).frame(height: 7)
                            Capsule().fill(fill(i, cur)).frame(height: 3)
                        }
                        .frame(height: 7)
                        Text(MissionPhaseStrip.phases[i]).font(.system(size: 8, weight: .heavy, design: .monospaced)).tracking(0.8)
                            .foregroundStyle(i == cur ? Color.holoIce : Color.white.opacity(0.4))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if let o = off {
                CoreChip(text: o, tint: MissionPhaseStrip.tint(status), filled: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Phase: " + (cur.map { MissionPhaseStrip.phases[$0].capitalized } ?? (off ?? status)))
    }

    /// The glow under each segment: the current phase blooms, finished phases keep a faint light.
    private func glow(_ i: Int, _ cur: Int?) -> Color {
        guard let c = cur else { return Color.clear }
        if c == 3 { return Color.orbitGood.opacity(0.6) }
        if i == c { return Color.holoViolet.opacity(0.95) }
        if i < c { return Color.holoViolet.opacity(0.35) }
        return Color.clear
    }

    private func fill(_ i: Int, _ cur: Int?) -> Color {
        guard let c = cur else { return Color.white.opacity(0.1) }
        if c == 3 { return Color.orbitGood }
        if i < c { return Color.holoLilac.opacity(0.55) }
        if i == c { return Color.holoLilac }
        return Color.white.opacity(0.1)
    }
}

/// steps_done / steps_total exactly as the server reports them; "–" when it reports no total.
struct MissionProgressRing: View {
    let done: Int
    let total: Int

    var body: some View {
        let p: Double = total > 0 ? min(1, Double(max(0, done)) / Double(total)) : 0
        return ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 4)
            Circle().trim(from: 0, to: CGFloat(p))
                .stroke(Color.holoViolet.opacity(0.3), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().trim(from: 0, to: CGFloat(p))
                .stroke(Color.holoLilac, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(total > 0 ? "\(done)/\(total)" : "–").font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.white).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total > 0 ? "\(done) of \(total) steps done" : "Step count not reported")
    }
}

struct MissionApprovalCard: View {
    let approval: MissionApproval
    let busy: Bool
    let decide: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CoreChip(text: approval.risk.isEmpty ? "risk not stated" : "risk: " + approval.risk,
                         tint: MissionApprovalCard.riskTint(approval.risk))
                Spacer(minLength: 0)
                if !approval.expires.isEmpty {
                    Text("EXPIRES " + String(approval.expires.prefix(16)).replacingOccurrences(of: "T", with: " "))
                        .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
                }
            }
            Text(approval.title.isEmpty ? "Rose needs your OK" : approval.title).font(.headline).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if !approval.summary.isEmpty {
                Text(approval.summary).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button { decide(false) } label: {
                    Text("Deny").font(.subheadline.weight(.semibold)).foregroundStyle(Color.orbitHot)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(Capsule().stroke(Color.orbitHot.opacity(0.6), lineWidth: 0.8))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScale())
                Button { decide(true) } label: {
                    Text("Approve").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.orbitGood, in: Capsule())
                }
                .buttonStyle(PressScale())
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)
        }
        .padding(14)
        .holoGlass(18, tint: .orbitWarm)
    }

    static func riskTint(_ r: String) -> Color {
        switch r.lowercased() {
        case "high": return .orbitHot
        case "medium": return .orbitWarm
        case "low": return .orbitGood
        default: return CoreStyle.silver
        }
    }
}

/// A mission in full: goal, steps with their outputs, and the event log (GET /api/orbit/mission).
struct MissionDetailView: View {
    let id: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var mission: MissionInfo?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        ZStack {
            CoreBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    CoreScreenHeader(kicker: "MISSION " + id, title: title.isEmpty ? "Mission" : title) { dismiss() }
                    if let m = mission {
                        content(m)
                    } else if let e = error {
                        CoreErrorCard(message: e) { Task { await load() } }
                    } else if loading {
                        HStack(spacing: 10) {
                            ProgressView().tint(.holoLilac)
                            Text("Loading the mission…").font(.footnote).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private func load() async {
        loading = true
        do {
            mission = try await OrbitOS.mission(id)
            error = nil
        } catch {
            if error is CancellationError { return }
            self.error = OrbitOS.explain(error)
        }
        loading = false
    }

    private func content(_ m: MissionInfo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                MissionProgressRing(done: m.stepsDone, total: m.stepsTotal).frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 6) {
                    CoreChip(text: m.status.isEmpty ? "unknown" : m.status, tint: MissionPhaseStrip.tint(m.status))
                    if !m.goal.isEmpty {
                        Text(m.goal).font(.subheadline).foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            MissionPhaseStrip(status: m.status)
            if !m.summary.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HoloLabel("RESULT", tint: .orbitGood)
                    Text(m.summary).font(.subheadline).foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            if !m.error.isEmpty {
                Text(m.error).font(.footnote).foregroundStyle(Color.orbitHot)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !m.steps.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HoloLabel("STEPS")
                    ForEach(Array(m.steps.enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: MissionCard.stepIcon(s.status)).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(MissionCard.stepTint(s.status))
                                Text(s.title.isEmpty ? "Step \(s.n)" : s.title).font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Text(s.status.uppercased()).font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(MissionCard.stepTint(s.status))
                            }
                            if !s.output.isEmpty {
                                Text(s.output.count > 900 ? String(s.output.prefix(900)) + "…" : s.output)
                                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.holoVoid.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
                .padding(14)
                .holoGlass(18)
            }
            if !m.events.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HoloLabel("EVENT LOG", tint: CoreStyle.silver)
                    ForEach(Array(m.events.suffix(30).enumerated()), id: \.offset) { _, e in
                        Text(MissionCard.logLine(e)).font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.holoVoid.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            let stamps: [String] = [m.created.isEmpty ? "" : "Created " + m.created, m.updated.isEmpty ? "" : "Updated " + m.updated]
            Text(stamps.filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption2).foregroundStyle(.white.opacity(0.4))
        }
    }
}

/// Mission cards as the brain's side panels (mood board): alternate cards lean in from the left and the right,
/// with a lit inner edge facing the centre. A fixed transform: nothing animates.
struct MissionPanelTilt: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        let left: Bool = index % 2 == 0
        let yaw: Double = left ? 7 : -7
        let anchor: UnitPoint = left ? .leading : .trailing
        let side: Alignment = left ? .trailing : .leading
        let gap: Edge.Set = left ? .trailing : .leading
        let edge = LinearGradient(colors: [Color.holoIce.opacity(0.0), Color.holoIce.opacity(0.85),
                                           Color.holoViolet.opacity(0.0)],
                                  startPoint: .top, endPoint: .bottom)
        return content
            .overlay(alignment: side) {
                ZStack {
                    Capsule().fill(Color.holoViolet.opacity(0.22)).frame(width: 6)
                    Capsule().fill(edge).frame(width: 1.5)
                }
                .padding(.vertical, 18)
                .allowsHitTesting(false)
            }
            .rotation3DEffect(.degrees(yaw), axis: (x: 0, y: 1, z: 0), anchor: anchor, perspective: 0.5)
            .padding(gap, 6)
    }
}

/// A small static data trace for a mission panel (the brain panel's graphs): a deterministic line from the
/// mission id, brightening up to the share of steps done. Drawn once; no timeline.
struct MissionDataTrace: View {
    let seed: String
    let done: Int
    let total: Int

    var body: some View {
        let share: Double = total > 0 ? min(1, Double(max(0, done)) / Double(total)) : 0
        let base: UInt64 = MissionDataTrace.hash(seed)
        return Canvas { ctx, size in
            let n = 18
            var path = Path()
            var lit = Path()
            var h: UInt64 = base
            let cut: Int = Int((Double(n - 1) * share).rounded())
            for i in 0..<n {
                h = h &* 6364136223846793005 &+ 1442695040888963407
                let r: Double = Double((h >> 33) % 1000) / 1000.0
                let x: CGFloat = size.width * CGFloat(i) / CGFloat(n - 1)
                let y: CGFloat = size.height * CGFloat(0.15 + 0.7 * r)
                let pt = CGPoint(x: x, y: y)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                if i <= cut {
                    if i == 0 { lit.move(to: pt) } else { lit.addLine(to: pt) }
                }
            }
            ctx.stroke(path, with: .color(Color.holoLilac.opacity(0.28)), lineWidth: 1)
            if cut > 0 {
                ctx.stroke(lit, with: .color(Color.holoViolet.opacity(0.35)), lineWidth: 3.5)
                ctx.stroke(lit, with: .color(Color.holoIce.opacity(0.95)), lineWidth: 1.1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func hash(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 {
            h = (h ^ UInt64(b)) &* 1099511628211
        }
        return h
    }
}
