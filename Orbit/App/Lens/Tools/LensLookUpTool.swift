import SwiftUI
import UIKit
import VisionKit

// ORBIT LENS: Visual Look Up on a frozen frame. Apple's ImageAnalyzer reads the still on device; an
// ImageAnalysisInteraction on the image view gives the system Look Up (the ⓘ), Live Text selection, data detectors
// and subject lift (long-press the subject). Rose can be asked about the whole frame.

struct LensLookUpTool: View {
    let image: UIImage
    let onClose: () -> Void
    let onAsk: LensAsk

    init(image: UIImage, onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.image = image
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case analyzing
        case ready(String)
        case failed(String)
        case unsupported
    }

    @State private var phase: Phase = .analyzing
    @State private var still: UIImage? = nil
    @State private var analysis: ImageAnalysis? = nil
    @State private var generation = 0
    @State private var toast: String? = nil

    var body: some View {
        ZStack {
            HoloBackground(tint: .holoViolet, beam: false)

            VStack(spacing: 0) {
                LensChromeBar(title: "Look Up", hint: hint, badge: badge, blur: true, onClose: onClose)
                LensLookUpCanvas(image: still ?? image, analysis: analysis, generation: generation)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        if phase == .analyzing {
                            LensLookUpSweep()
                                .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Holo.rim, lineWidth: 0.8)
                        .allowsHitTesting(false))
                    .shadow(color: Color.holoViolet.opacity(0.35), radius: 18)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                footer
            }
        }
        .lensToolToast($toast)
        .task { await analyze() }
    }

    private var hint: String {
        switch phase {
        case .analyzing: return "Analyzing on device..."
        case .ready(let line): return line
        case .failed: return "Analysis failed. You can still ask Rose."
        case .unsupported: return "Look Up isn't supported on this iPhone."
        }
    }

    private var badge: String? {
        switch phase {
        case .analyzing: return "Analyzing"
        case .ready: return "Ready"
        case .failed: return "Error"
        case .unsupported: return nil
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            switch phase {
            case .failed(let why):
                Text(why)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.holoMagenta)
                    .multilineTextAlignment(.center)
            case .unsupported:
                Text("Apple's image analysis needs an A12 Bionic or newer. Rose can still look at it for you.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            default:
                EmptyView()
            }
            LensChromeAction(icon: "sparkles", title: "Ask Rose about this", tint: .holoMagenta, prominent: true) {
                toast = "Asking Rose..."
                onAsk("What is this? Tell me what matters.", still ?? image)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    @MainActor
    private func analyze() async {
        guard ImageAnalyzer.isSupported else {
            phase = .unsupported
            return
        }
        phase = .analyzing
        let upright: UIImage = LensToolsImage.uprightImage(image)
        still = upright
        guard let cg = upright.cgImage else {
            phase = .failed("ORBIT couldn't read that frame.")
            return
        }
        let analyzer = ImageAnalyzer()
        let types: ImageAnalyzer.AnalysisTypes = [.text, .visualLookUp, .machineReadableCode]
        let config = ImageAnalyzer.Configuration(types)
        do {
            let result: ImageAnalysis = try await analyzer.analyze(cg, orientation: .up, configuration: config)
            analysis = result
            generation += 1
            let lookUp: Bool = result.hasResults(for: .visualLookUp)
            let text: Bool = result.hasResults(for: .text)
            let code: Bool = result.hasResults(for: .machineReadableCode)
            var line = "Tap the ⓘ or lift the subject"
            if !lookUp {
                line = text || code
                    ? "No Look Up match. Select the text or lift the subject."
                    : "No Look Up match. Long-press the subject to lift it, or ask Rose."
            }
            phase = .ready(line)
            SoundFX.shared.play(lookUp ? .detect : .click)
        } catch {
            phase = .failed("Apple's analysis failed: \(error.localizedDescription)")
            SoundFX.shared.play(.error)
        }
    }
}

// MARK: - The image view with Apple's interaction

private struct LensLookUpCanvas: UIViewRepresentable {
    let image: UIImage
    let analysis: ImageAnalysis?
    let generation: Int

    func makeCoordinator() -> LensLookUpLink { LensLookUpLink() }

    func makeUIView(context: Context) -> UIImageView {
        let v = UIImageView(image: image)
        v.contentMode = .scaleAspectFit
        v.isUserInteractionEnabled = true
        v.backgroundColor = UIColor(red: 0.012, green: 0.012, blue: 0.035, alpha: 1)
        v.clipsToBounds = true
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        v.setContentHuggingPriority(.defaultLow, for: .vertical)
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let interaction = ImageAnalysisInteraction()
        interaction.preferredInteractionTypes = .automatic
        v.addInteraction(interaction)
        context.coordinator.interaction = interaction
        return v
    }

    func updateUIView(_ v: UIImageView, context: Context) {
        if v.image !== image { v.image = image }
        let link = context.coordinator
        guard link.generation != generation else { return }
        link.generation = generation
        guard let interaction = link.interaction else { return }
        interaction.analysis = analysis
        interaction.preferredInteractionTypes = .automatic
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        let w: CGFloat = proposal.width ?? 320
        let h: CGFloat = proposal.height ?? 420
        return CGSize(width: w, height: h)
    }
}

final class LensLookUpLink {
    var interaction: ImageAnalysisInteraction?
    var generation = 0
}

/// A slow scan line sweeping the frame while Apple analyzes it.
private struct LensLookUpSweep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            let phase: Double = (t * 0.45).truncatingRemainder(dividingBy: 1.0)
            GeometryReader { g in
                let y: CGFloat = CGFloat(phase) * g.size.height
                ZStack(alignment: .top) {
                    Color.holoVoid.opacity(0.25)
                    LinearGradient(colors: [Color.holoBlue.opacity(0.0), Color.holoBlue.opacity(0.35),
                                            Color.holoIce.opacity(0.85), Color.holoBlue.opacity(0.0)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 70)
                        .offset(y: y - 35)
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .top)
            }
        }
    }
}
