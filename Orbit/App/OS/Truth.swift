import SwiftUI
import UIKit

// The truth protocol, drawn the same way everywhere: Vision cards, Ask answers, captures, the briefing.
// Colors are muted on purpose so "unknown" is as readable as "verified" (honesty is the feature, not a warning).
// ORBIT HOLO: the five colours stay distinct but are tuned to the violet/ice palette, drawn as glass capsules.

extension Truth {
    var label: String {
        switch self {
        case .verified: return "VERIFIED"
        case .corroborated: return "CORROBORATED"
        case .estimate: return "ESTIMATE"
        case .inference: return "INFERENCE"
        case .unknown: return "UNKNOWN"
        }
    }

    var color: Color {
        switch self {
        case .verified: return Color(red: 0.42, green: 0.95, blue: 0.74)       // mint-ice
        case .corroborated: return Color(red: 0.42, green: 0.70, blue: 1.0)    // electric blue
        case .estimate: return Color(red: 1.0, green: 0.78, blue: 0.42)        // amber
        case .inference: return Color(red: 0.80, green: 0.56, blue: 1.0)       // violet
        case .unknown: return Color(red: 0.64, green: 0.66, blue: 0.76)        // cool grey
        }
    }

    var icon: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .corroborated: return "checkmark.circle.fill"
        case .estimate: return "plusminus.circle.fill"
        case .inference: return "lightbulb.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    /// What the label means, for the long-press explainer.
    var meaning: String {
        switch self {
        case .verified: return "Seen directly or backed by a reliable source."
        case .corroborated: return "Several independent sources agree."
        case .estimate: return "Calculated from incomplete information."
        case .inference: return "A reasonable reading, not an established fact."
        case .unknown: return "Not enough information to say."
        }
    }
}

struct TruthBadge: View {
    let truth: Truth
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: truth.icon).font(.system(size: compact ? 9 : 10, weight: .bold))
            if !compact {
                Text(truth.label).font(.system(size: 9, weight: .heavy, design: .monospaced)).tracking(0.8)
            }
        }
        .foregroundStyle(truth.color)
        .padding(.horizontal, compact ? 5 : 8).padding(.vertical, 3)
        .truthCapsule(truth.color, glow: !compact)
        .accessibilityLabel(truth.label.capitalized + ". " + truth.meaning)
    }
}

/// One claim: the badge, the sentence, and where it came from when the server said.
struct ClaimRow: View {
    let claim: Claim

    var body: some View {
        let edge = LinearGradient(colors: [claim.truth.color.opacity(0.9), claim.truth.color.opacity(0.15)],
                                  startPoint: .top, endPoint: .bottom)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            TruthBadge(truth: claim.truth, compact: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(claim.text).font(.subheadline).foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                if !claim.source.isEmpty {
                    Text(claim.source).font(.caption2).foregroundStyle(Color.holoIce.opacity(0.5)).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) {
            // a thin lit edge in the claim's truth colour, with a soft halo strip (no shadow pass)
            ZStack {
                Capsule().fill(claim.truth.color.opacity(0.16)).frame(width: 6)
                Capsule().fill(edge).frame(width: 2)
            }
        }
        .contextMenu {
            Text(claim.truth.label + ": " + claim.truth.meaning)
            Button("Copy") { UIPasteboard.general.string = claim.text }
        }
    }
}

/// "What Rose actually did": only steps the server reports, in order. Never invented progress.
struct ActivityTrail: View {
    let steps: [String]
    var tint: Color = .holoLilac

    var body: some View {
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(tint)
                            .frame(width: 15, height: 15)
                            .truthCapsule(tint, glow: true)
                        Text(s).font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.holoIce.opacity(0.6)).lineLimit(2)
                    }
                }
            }
            .padding(10)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.08), Color.holoVoid.opacity(0.45)],
                                         startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.holoLilac.opacity(0.22), lineWidth: 0.6)
            }
        }
    }
}

/// Rose's suggested actions as buttons. Level 2 (calls, texts, sending, deleting) asks first, every time.
struct ActionButtons: View {
    let actions: [OSAction]
    let onAction: (OSAction) -> Void
    @State private var confirm: OSAction?

    var body: some View {
        if !actions.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(actions) { a in
                    Button {
                        Haptics.tap()
                        if a.sensitive { confirm = a } else { onAction(a) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: ActionButtons.icon(a.kind)).font(.system(size: 11, weight: .bold))
                            Text(a.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        }
                        .foregroundStyle(ActionButtons.tint(a))
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .truthCapsule(ActionButtons.tint(a), glow: true)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressScale())
                }
            }
            .confirmationDialog(confirm?.label ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                                titleVisibility: .visible) {
                if let a = confirm {
                    Button(a.label) { onAction(a); confirm = nil }
                }
                Button("Cancel", role: .cancel) { confirm = nil }
            } message: {
                Text("This acts outside ORBIT. Nothing happens unless you confirm.")
            }
        }
    }

    /// Level 2 actions stay warm so they read as "asks first"; everything else is holo lilac.
    static func tint(_ a: OSAction) -> Color { a.sensitive ? Color.orbitWarm : Color.holoLilac }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "open": return "arrow.up.forward.app"
        case "mission": return "flag.checkered"
        case "capture", "remember": return "tray.and.arrow.down.fill"
        case "hands": return "hand.tap.fill"
        case "call": return "phone.fill"
        case "text": return "message.fill"
        case "scout": return "scope"
        case "xray": return "waveform.path.ecg.rectangle"
        case "pipeline": return "chart.bar.xaxis"
        case "guide": return "list.number"
        default: return "sparkles"
        }
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(maxW, widest), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// A section title in the ORBIT voice: tiny, tracked, monospaced.
struct OSLabel: View {
    let text: String
    var tint: Color = .holoLilac

    init(_ text: String, tint: Color = .holoLilac) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(2.4)
            .foregroundStyle(tint.opacity(0.92))
    }
}

/// ORBIT HOLO glass capsule for the truth pieces: a dark crystal body, a specular top sheen, a bright gradient rim
/// and, when lit, a thin outer halo ring (a stroke, not a shadow: no offscreen pass, safe over the live 3D stage).
struct TruthCapsule: ViewModifier {
    let tint: Color
    var glow = true

    func body(content: Content) -> some View {
        let fill = LinearGradient(colors: [tint.opacity(0.22), Color.holoNight.opacity(0.62), Color.holoVoid.opacity(0.70)],
                                  startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: .center)
        let rim = LinearGradient(colors: [Color.white.opacity(0.70), tint.opacity(0.60), Color.holoIce.opacity(0.18)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
        let halo: Double = glow ? 0.22 : 0.0
        return content
            .background {
                ZStack {
                    Capsule().fill(fill)
                    Capsule().fill(sheen)
                }
            }
            .overlay { Capsule().strokeBorder(rim, lineWidth: 0.7) }
            .background { Capsule().stroke(tint.opacity(halo), lineWidth: 3).padding(-1.5) }
    }
}

extension View {
    func truthCapsule(_ tint: Color, glow: Bool = true) -> some View {
        modifier(TruthCapsule(tint: tint, glow: glow))
    }
}
