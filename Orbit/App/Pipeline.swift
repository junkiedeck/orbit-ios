import SwiftUI

// MARK: - The pipeline: every lead's stage as a glowing flow, and the hot ones with the next move.
// ORBIT HOLO: a still galaxy stage behind the list, crystal stage orbs joined by light, holo glass lead cards.

struct PipelineView: View {
    @EnvironmentObject var model: OrbitModel
    @Environment(\.dismiss) private var dismiss

    // Same stage names as Rose's lead board (jarvisx/pipeline.py LABEL), so the cards below read the same.
    private let stages: [(key: String, label: String)] = [("new", "New"), ("researched", "Researched"), ("contacted", "Called"),
                                                          ("conversation", "Talking"), ("demo", "Meeting"),
                                                          ("proposal_sent", "Proposal"), ("won", "Paid")]

    var body: some View {
        NavigationStack {
            ScrollView {
                // Lazy: with all=1 the board can hold hundreds of new leads, each a glass card.
                LazyVStack(alignment: .leading, spacing: 22) {
                    header
                    flow
                    if !model.hot.isEmpty {
                        HoloLabel("Close these first", tint: .orbitHot)
                        ForEach(model.hot) { LeadCard(l: $0) }
                    }
                    let rest = model.leads.filter { l in !model.hot.contains { $0.name == l.name } }
                    if !rest.isEmpty {
                        HoloLabel("Everyone else", tint: .holoLilac)
                        ForEach(rest) { LeadCard(l: $0) }
                    }
                    if model.leads.isEmpty {
                        if model.online == nil {
                            HStack(spacing: 10) {
                                ProgressView().tint(Color.holoLilac)
                                Text("Loading the pipeline from Rose's PC…").font(.callout).foregroundStyle(Color.holoIce.opacity(0.75))
                            }
                            .padding(14)
                            .holoGlass(18)
                        } else {
                            Text(model.online == false ? "Rose's PC didn't answer. Pull down to try again." :
                                    "No leads yet. Scout a town from the globe and add the best ones.")
                                .font(.callout).foregroundStyle(Color.holoIce.opacity(0.75))
                                .padding(14)
                                .holoGlass(18)
                        }
                    }
                }
                .padding(18)
            }
            .refreshable { await model.refresh() }
            .background { HoloStage(hero: .galaxy, still: true, camera: .overhead).ignoresSafeArea() }
            .navigationTitle("Pipeline")
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .task { await model.refresh() }
    }

    /// Title row: the screen name in holo type and a crystal Done orb (the system bar is hidden).
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HoloLabel("ORBIT · Lead board")
                HoloTitle("Pipeline", size: 30)
            }
            Spacer(minLength: 8)
            HoloOrbButton(icon: "checkmark", label: "Done", tint: .holoBlue, size: 44) { dismiss() }
        }
        .padding(.top, 6)
    }

    /// New -> Paid as a row of crystal stage orbs joined by a light line.
    private var flow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: model.total == 1 ? "1 lead in play" : "\(model.total) leads in play")
                .font(.system(size: 28, weight: .ultraLight)).foregroundStyle(Holo.title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(stages.enumerated()), id: \.offset) { i, s in
                        let n: Int = model.counts[s.key] ?? 0
                        let c: Color = s.key == "won" ? .orbitGood : (n > 0 ? .holoBlue : .holoLilac)
                        VStack(spacing: 8) {
                            PipelineStageOrb(count: n, tint: c, lit: n > 0)
                            Text(s.label.uppercased())
                                .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                                .foregroundStyle(Color.holoIce.opacity(n > 0 ? 0.85 : 0.5))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(width: 70)
                        if i < stages.count - 1 {
                            Rectangle()
                                .fill(LinearGradient(colors: [Color.holoLilac.opacity(0.65), Color.holoBlue.opacity(0.08)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: 18, height: 1).offset(y: -12)
                        }
                    }
                }
                .padding(.vertical, 12)          // room for the orb halos (the scroll view clips)
            }
        }
        .padding(16)
        .holoGlass(22)
    }
}

/// One stage count as a crystal orb: a lit core when leads sit there, a dark glass bead when empty.
private struct PipelineStageOrb: View {
    let count: Int
    let tint: Color
    let lit: Bool
    var size: CGFloat = 48

    var body: some View {
        let halo = RadialGradient(colors: [tint.opacity(0.42), tint.opacity(0.0)], center: .center,
                                  startRadius: size * 0.3, endRadius: size * 0.72)
        ZStack {
            if lit {
                Circle().fill(halo).frame(width: size * 1.45, height: size * 1.45)
            }
            Circle().fill(Holo.orbFill(tint, active: lit))
            Circle().strokeBorder(Holo.rim, lineWidth: 1)
            Circle()
                .trim(from: 0.58, to: 0.86)
                .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .padding(size * 0.09)
            Text("\(count)")
                .font(.system(size: 20, weight: .light, design: .rounded).monospacedDigit())
                .foregroundStyle(lit ? Color.white : Color.holoIce.opacity(0.45))
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }
}

private struct LeadCard: View {
    let l: Lead

    private var quiet: String? {
        guard let d = l.days, d >= 0 else { return nil }
        return d == 0 ? "touched today" : d == 1 ? "1 day quiet" : "\(d) days quiet"
    }

    var body: some View {
        let tint: Color = l.stage == "won" ? .orbitGood : .orbitWarm
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HoloLabel(l.label, tint: tint)
                Spacer()
                if let q = quiet {
                    Text(q.uppercased()).font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1)
                        .foregroundStyle(Color.holoIce.opacity(0.55))
                }
            }
            Text(l.name).font(.system(size: 19, weight: .light)).foregroundStyle(.white)
            Text([l.trade, l.city].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption)
                .foregroundStyle(Color.holoIce.opacity(0.6))
            if !l.action.isEmpty {
                Label(l.action, systemImage: "arrow.right.circle.fill").font(.callout).foregroundStyle(Color.holoLilac)
            }
            let dial = l.phone.filter { $0.isNumber || $0 == "+" }
            if !dial.isEmpty, let u = URL(string: "tel:" + dial) {
                Link(destination: u) {
                    Label("Call \(l.phone)", systemImage: "phone.fill").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .pipelineCrystal(Capsule(style: .continuous), tint: .orbitGood)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(20, tint: tint)
    }
}

/// Crystal surface for the pipeline's buttons: a lit glass body, a specular sheen and the bright holo rim.
private struct PipelineCrystal<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color = .holoViolet

    func body(content: Content) -> some View {
        let fill = LinearGradient(colors: [tint.opacity(0.55), Color.holoNight.opacity(0.9)], startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(0.2), Color.white.opacity(0.0)], startPoint: .top, endPoint: .center)
        return content
            .background {
                ZStack {
                    shape.fill(fill)
                    shape.fill(sheen)
                }
            }
            .overlay { shape.strokeBorder(Holo.rim, lineWidth: 1) }
    }
}

private extension View {
    func pipelineCrystal<S: InsettableShape>(_ shape: S, tint: Color = .holoViolet) -> some View {
        modifier(PipelineCrystal(shape: shape, tint: tint))
    }
}
