import SwiftUI
import UIKit

// MARK: - PROJECTS (ORBIT 2.0): missions, captures, decisions and the pipeline as chrome-glass lists.
// Every row opens the full screen it comes from.

struct ShellProjects: View {
    let show: (ShellScreen) -> Void

    @EnvironmentObject var model: OrbitModel
    @ObservedObject private var store = ShellProjectsStore.shared

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let f = store.failure {
                    Text(f)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.chromeWarm)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .chromeGlass(radius: 18)
                }
                ShellSection(title: "Missions", icon: "paperplane", action: { show(.missions) }) {
                    missionRows
                }
                ShellSection(title: "Captures", icon: "tray.and.arrow.down", action: { show(.capture) }) {
                    captureRows
                }
                ShellSection(title: "Decisions", icon: "checkmark.seal", action: { show(.decisions) }) {
                    decisionRows
                }
                pipelineCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 124)
        }
        .refreshable {
            await store.load(force: true)
            await model.refresh()
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task { await store.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Projects")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.chromeText)
            Text("What Rose is running, what you saved, what you decided.")
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText2)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: rows

    @ViewBuilder
    private var missionRows: some View {
        if store.missions.isEmpty {
            ShellEmptyRow(text: store.loaded ? "No missions yet. Start one from ORBIT Command." : "–")
        } else {
            ForEach(store.missions.indices, id: \.self) { i in
                let m: MissionInfo = store.missions[i]
                ShellRow(title: m.title.isEmpty ? m.goal : m.title,
                         subtitle: ShellProjects.missionStatus(m),
                         trailing: m.stepsTotal > 0 ? "\(m.stepsDone)/\(m.stepsTotal)" : "") { show(.missions) }
            }
        }
    }

    @ViewBuilder
    private var captureRows: some View {
        if store.captures.isEmpty {
            ShellEmptyRow(text: store.loaded ? "Nothing captured yet." : "–")
        } else {
            ForEach(store.captures.indices, id: \.self) { i in
                let c: CaptureItem = store.captures[i]
                ShellRow(title: ShellProjects.captureTitle(c),
                         subtitle: c.card?.summary ?? "",
                         trailing: ShellProjects.ago(c.t)) { show(.capture) }
            }
        }
    }

    @ViewBuilder
    private var decisionRows: some View {
        if store.decisions.isEmpty {
            ShellEmptyRow(text: store.loaded ? "No decisions logged yet." : "–")
        } else {
            ForEach(store.decisions.indices, id: \.self) { i in
                let d: Decision = store.decisions[i]
                ShellRow(title: d.decision,
                         subtitle: d.status.capitalized + (d.confidence.isEmpty ? "" : " · " + d.confidence + " confidence"),
                         trailing: ShellProjects.ago(d.t)) { show(.decisions) }
            }
        }
    }

    /// The pipeline at a glance (Rose's lead board), straight from OrbitModel.
    private var pipelineCard: some View {
        let known: Bool = model.online == true || !model.counts.isEmpty
        let leads: String = known ? "\(model.total)" : "–"
        let hot: String = known ? "\(model.hot.count)" : "–"
        let won: String = known ? "\(model.counts["won"] ?? 0)" : "–"
        return Button {
            Haptics.tap()
            show(.pipeline)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 9) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 14, weight: .light))
                    Text("Pipeline")
                        .font(.system(size: 15))
                    Spacer()
                    Text("Open")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.chromeText2)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.chromeText2)
                }
                .foregroundStyle(Color.chromeText)
                HStack(spacing: 0) {
                    stat(leads, "Leads")
                    stat(hot, "Hot")
                    stat(won, "Won")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("Pipeline: \(leads) leads, \(hot) hot, \(won) won.")
        .accessibilityHint("Opens the pipeline")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .light))
                .monospacedDigit()
                .foregroundStyle(Color.chromeText)
            ChromeCaps(label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: formatting

    static func missionStatus(_ m: MissionInfo) -> String {
        let s: String = m.status.replacingOccurrences(of: "_", with: " ")
        if m.needsYou { return "Needs your OK" }
        return s.isEmpty ? "Mission" : s.prefix(1).uppercased() + String(s.dropFirst())
    }

    static func captureTitle(_ c: CaptureItem) -> String {
        if let t = c.card?.title, !t.isEmpty { return t }
        return c.kind.isEmpty ? "Capture" : c.kind.capitalized
    }

    static func ago(_ t: Double) -> String {
        guard t > 0 else { return "" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: Date(timeIntervalSince1970: t), relativeTo: Date())
    }
}

/// A glass section: a header row that opens the full screen, then its rows.
private struct ShellSection<Content: View>: View {
    let title: String
    let icon: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.tap()
                action()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .light))
                    Text(title)
                        .font(.system(size: 15))
                    Spacer()
                    Text("Open")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.chromeText2)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.chromeText2)
                }
                .foregroundStyle(Color.chromeText)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(ChromePress())
            .accessibilityLabel("Open \(title)")
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
                .padding(.horizontal, 16)
            content()
        }
        .padding(.bottom, 6)
        .chromeGlass(radius: 22)
    }
}

private struct ShellRow: View {
    let title: String
    var subtitle: String = ""
    var trailing: String = ""
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.chromeText2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if !trailing.isEmpty {
                    Text(trailing)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Color.chromeText2)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.chromeText3)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
    }
}

private struct ShellEmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color.chromeText3)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
}

// MARK: - Projects data (shared, so switching tabs never blanks the lists)

@MainActor
final class ShellProjectsStore: ObservableObject {
    static let shared = ShellProjectsStore()

    @Published private(set) var missions: [MissionInfo] = []
    @Published private(set) var captures: [CaptureItem] = []
    @Published private(set) var decisions: [Decision] = []
    @Published private(set) var loaded = false
    @Published private(set) var failure: String?
    private var loadedAt = Date.distantPast
    private var loading = false

    func load(force: Bool = false) async {
        guard !loading else { return }
        guard force || Date().timeIntervalSince(loadedAt) > 20 else { return }
        guard RoseStore.isPaired else {
            failure = "Pair ORBIT with Rose's PC to see your projects."
            loaded = true
            return
        }
        loading = true
        loadedAt = Date()
        async let boardCall = OrbitOS.missions()
        async let capturesCall = OrbitOS.captures(limit: 4)
        async let decisionsCall = OrbitOS.decisions()
        let board: MissionBoard? = try? await boardCall
        let caps: [CaptureItem]? = try? await capturesCall
        let decs: DecisionPage? = try? await decisionsCall
        if let board {
            var seen = Set<String>()
            let all: [MissionInfo] = (board.active + board.recent).filter { seen.insert($0.id).inserted }
            missions = Array(all.prefix(4))
        }
        if let caps {
            captures = caps
        }
        if let decs {
            decisions = Array(decs.items.prefix(4))
        }
        let none: Bool = board == nil && caps == nil && decs == nil
        failure = none ? "Can't reach Rose's PC right now. Pull down to try again." : nil
        loaded = true
        loading = false
    }
}
