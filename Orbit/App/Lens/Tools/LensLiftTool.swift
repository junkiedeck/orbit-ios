import CoreImage
import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

// ORBIT LENS: Lift. Vision's foreground instance mask (iOS 17, on device) cuts the subject out of the frozen frame;
// it then floats as a hologram over a glowing pedestal: a slow 3D sway you can spin with a drag, scanlines, a
// blue/magenta chromatic edge, glow and a subtle flicker. Save it (PNG), copy it, share it or ask Rose about it.

struct LensLiftTool: View {
    let image: UIImage
    let onClose: () -> Void
    let onAsk: LensAsk

    init(image: UIImage, onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.image = image
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case lifting
        case lifted
        case empty
        case failed(String)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .lifting
    @State private var cutout: UIImage? = nil
    @State private var png: Data? = nil
    @State private var spin: Double = 0
    @State private var dragSpin: Double = 0
    @State private var toast: String? = nil
    @State private var attempt = 0

    var body: some View {
        ZStack {
            HoloBackground(tint: .holoViolet, beam: true, center: UnitPoint(x: 0.5, y: 0.46))

            VStack(spacing: 0) {
                LensChromeBar(title: "Lift", hint: hint, badge: phase == .lifted ? "Hologram" : nil,
                              badgeTint: .holoMagenta, blur: true, onClose: onClose)
                Spacer(minLength: 0)
                stage
                Spacer(minLength: 0)
                actions
            }
        }
        .lensToolToast($toast)
        .task(id: attempt) { await lift() }
    }

    private var hint: String {
        switch phase {
        case .lifting: return "Finding the subject on device..."
        case .lifted: return "Drag to spin it. Save, copy, share or ask Rose."
        case .empty: return "No subject found in this frame."
        case .failed: return "The lift didn't work this time."
        }
    }

    // MARK: stage

    @ViewBuilder private var stage: some View {
        switch phase {
        case .lifting:
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 300, maxHeight: 360)
                    .opacity(0.3)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                LensChromeStatus(icon: "lasso.and.sparkles", title: "Lifting the subject",
                                 message: "Apple's Vision model is separating what's in front.", working: true)
            }
        case .lifted:
            if let cut = cutout {
                LensLiftHologram(image: cut, spin: spin + dragSpin, animate: !reduceMotion)
                    .frame(maxWidth: .infinity)
                    .frame(height: 430)
                    .contentShape(Rectangle())
                    .gesture(spinGesture)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        case .empty:
            LensChromeStatus(icon: "questionmark.circle", title: "No subject found",
                             message: "Vision couldn't separate a subject from the background. Get closer to one object, with some space behind it, and try again.",
                             tint: .holoMagenta)
        case .failed(let why):
            LensChromeStatus(icon: "exclamationmark.triangle", title: "Lift failed", message: why, tint: .holoMagenta)
        }
    }

    private var spinGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                dragSpin = Double(v.translation.width) * 0.6
            }
            .onEnded { v in
                spin += Double(v.translation.width) * 0.6
                dragSpin = 0
                Haptics.select()
            }
    }

    // MARK: actions

    @ViewBuilder private var actions: some View {
        if phase == .lifted, let cut = cutout {
            HStack(alignment: .top, spacing: 16) {
                HoloOrbButton(icon: "square.and.arrow.down", label: "Save PNG", tint: .holoBlue) { saveToPhotos(cut) }
                HoloOrbButton(icon: "doc.on.doc", label: "Copy", tint: .holoBlue) { copy(cut) }
                if let data = png {
                    ShareLink(item: LensLiftPNG(data: data),
                              preview: SharePreview("ORBIT hologram", image: Image(uiImage: cut))) {
                        LensChromeOrbFace(icon: "square.and.arrow.up", label: "Share", tint: .holoBlue)
                    }
                    .buttonStyle(PressScale())
                }
                HoloOrbButton(icon: "sparkles", label: "Ask Rose", tint: .holoMagenta, active: true) {
                    toast = "Asking Rose..."
                    onAsk("What is this object?", cut)
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .holoGlass(30, tint: .holoViolet)
            .padding(.bottom, 14)
        } else if phase != .lifting {
            HStack(spacing: 12) {
                LensChromeAction(icon: "arrow.clockwise", title: "Try again", tint: .holoBlue) {
                    attempt += 1
                }
                LensChromeAction(icon: "sparkles", title: "Ask Rose", tint: .holoMagenta, prominent: true) {
                    toast = "Asking Rose..."
                    onAsk("What is this object?", image)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }

    @MainActor
    private func lift() async {
        phase = .lifting
        cutout = nil
        png = nil
        let outcome: LensLiftEngine.Outcome = await LensLiftEngine.run(image)
        switch outcome {
        case .cutout(let ui, let data):
            cutout = ui
            png = data
            withAnimation(.spring(response: 0.6, dampingFraction: 0.72)) { phase = .lifted }
            SoundFX.shared.play(.done)
        case .empty:
            phase = .empty
            SoundFX.shared.play(.error)
        case .failed(let why):
            phase = .failed(why)
            SoundFX.shared.play(.error)
        }
    }

    private func copy(_ cut: UIImage) {
        UIPasteboard.general.image = cut
        SoundFX.shared.play(.click)
        toast = "Cutout copied"
    }

    private func saveToPhotos(_ cut: UIImage) {
        // a PNG-backed image keeps the transparent background
        let pngImage: UIImage = png.flatMap { UIImage(data: $0) } ?? cut
        toast = "Saving to Photos..."
        let saver = LensLiftPhotoSaver()
        saver.save(pngImage) { error in
            if let error {
                SoundFX.shared.play(.error)
                toast = "Couldn't save: \(error.localizedDescription). Check Settings > ORBIT > Photos."
            } else {
                SoundFX.shared.play(.capture)
                toast = "Saved to Photos"
            }
        }
    }
}

// MARK: - The hologram

private struct LensLiftHologram: View {
    let image: UIImage
    let spin: Double
    let animate: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animate)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            let sway: Double = animate ? sin(t * 0.5) * 22 : 0
            let bob: CGFloat = animate ? CGFloat(sin(t * 1.1)) * 7 : 0
            let flicker: Double = LensLiftHologram.flicker(t, animate: animate)
            ZStack(alignment: .bottom) {
                LensLiftCone()
                    .fill(LinearGradient(colors: [Color.holoBlue.opacity(0.0), Color.holoBlue.opacity(0.24)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 300, height: 340)
                    .blur(radius: 7)
                    .padding(.bottom, 44)
                HoloPedestal(tint: .holoBlue, width: 290, paused: !animate)
                LensLiftFigure(image: image, time: t)
                    .rotation3DEffect(.degrees(sway + spin), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                    .offset(y: bob)
                    .opacity(flicker)
                    .padding(.bottom, 78)
            }
        }
    }

    /// A gentle shimmer plus rare quick dips, like a projector catching.
    static func flicker(_ t: Double, animate: Bool) -> Double {
        guard animate else { return 1 }
        let slot: Int64 = Int64(t * 12)
        var h: UInt64 = UInt64(bitPattern: slot) &* 0x9E37_79B9_7F4A_7C15
        h ^= h >> 29
        let r: Double = Double(h % 1000) / 1000.0
        let dip: Double = r > 0.965 ? 0.6 : 1.0
        let shimmer: Double = 0.93 + 0.07 * sin(t * 9.0)
        return dip * shimmer
    }
}

private struct LensLiftFigure: View {
    let image: UIImage
    let time: Double

    var body: some View {
        let base = Image(uiImage: image).resizable().scaledToFit()
        return ZStack {
            base
                .colorMultiply(Color(red: 0.84, green: 0.9, blue: 1.0))
            base
                .colorMultiply(Color.holoBlue)
                .opacity(0.35)
                .offset(x: -3)
                .blendMode(.screen)
            base
                .colorMultiply(Color.holoMagenta)
                .opacity(0.35)
                .offset(x: 3)
                .blendMode(.screen)
            LensLiftScanlines(time: time)
                .mask { base }
                .blendMode(.screen)
        }
        .compositingGroup()
        .holoGlow(.holoViolet, radius: 16)
        .frame(maxWidth: 270, maxHeight: 290)
    }
}

/// Thin horizontal lines drifting down, plus one brighter band (masked to the subject by the caller).
private struct LensLiftScanlines: View {
    let time: Double

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 3
            let drift: CGFloat = CGFloat((time * 10).truncatingRemainder(dividingBy: Double(gap)))
            var lines = Path()
            var y: CGFloat = -gap + drift
            while y < size.height {
                lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.8))
                y += gap
            }
            ctx.fill(lines, with: .color(Color.holoIce.opacity(0.22)))
            let travel: Double = (time * 0.3).truncatingRemainder(dividingBy: 1.0)
            let bandY: CGFloat = CGFloat(travel) * (size.height + 60) - 30
            let band = CGRect(x: 0, y: bandY, width: size.width, height: 28)
            let gradient = Gradient(colors: [Color.holoIce.opacity(0.0), Color.holoIce.opacity(0.38),
                                             Color.holoIce.opacity(0.0)])
            ctx.fill(Path(band), with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: band.minY),
                                                       endPoint: CGPoint(x: 0, y: band.maxY)))
        }
        .allowsHitTesting(false)
    }
}

/// The light cone rising from the pedestal.
private struct LensLiftCone: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX - r.width * 0.16, y: r.maxY))
        p.addLine(to: CGPoint(x: r.midX + r.width * 0.16, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Vision (background queue)

enum LensLiftEngine {
    enum Outcome {
        case cutout(UIImage, Data)
        case empty
        case failed(String)
    }

    static func run(_ image: UIImage) async -> Outcome {
        await withCheckedContinuation { (cont: CheckedContinuation<Outcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: work(image))
            }
        }
    }

    private static func work(_ image: UIImage) -> Outcome {
        guard let cg = LensToolsImage.upright(image) else { return .failed("ORBIT couldn't read that frame.") }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return .failed("Vision couldn't run: \(error.localizedDescription)")
        }
        guard let observation = request.results?.first else { return .empty }
        let instances: IndexSet = observation.allInstances
        guard !instances.isEmpty else { return .empty }
        do {
            let buffer: CVPixelBuffer = try observation.generateMaskedImage(ofInstances: instances, from: handler,
                                                                             croppedToInstancesExtent: true)
            let ci = CIImage(cvPixelBuffer: buffer)
            guard let out = LensFrameSource.ciContext.createCGImage(ci, from: ci.extent) else {
                return .failed("ORBIT couldn't render the cutout.")
            }
            let ui = UIImage(cgImage: out)
            guard let data = ui.pngData() else { return .failed("ORBIT couldn't encode the cutout.") }
            return .cutout(ui, data)
        } catch {
            return .failed("Vision couldn't cut it out: \(error.localizedDescription)")
        }
    }
}

// MARK: - Share + Photos

/// The cutout as a PNG for ShareLink (keeps the transparent background).
struct LensLiftPNG: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in item.data }
    }
}

/// UIImageWriteToSavedPhotosAlbum reports back through a selector; this keeps itself alive until it does.
final class LensLiftPhotoSaver: NSObject {
    private var done: ((Error?) -> Void)?
    private var keepAlive: LensLiftPhotoSaver?

    func save(_ picture: UIImage, done: @escaping (Error?) -> Void) {
        self.done = done
        keepAlive = self
        let selector: Selector = #selector(LensLiftPhotoSaver.image(_:didFinishSavingWithError:contextInfo:))
        UIImageWriteToSavedPhotosAlbum(picture, self, selector, nil)
    }

    @objc func image(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer) {
        let callback = done
        done = nil
        keepAlive = nil
        DispatchQueue.main.async { callback?(error) }
    }
}
