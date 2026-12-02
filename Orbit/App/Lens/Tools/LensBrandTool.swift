import CoreGraphics
import SwiftUI
import UIKit

// ORBIT LENS: Brand. Pulls a business's brand palette from the frozen frame (their sign, menu, truck, storefront):
// downscale to 64x64, k-means (k = 6, 8 iterations, deterministic seeds) on device, near-duplicates merged, sorted by
// how much of the image each colour covers. Big glowing swatches (hex, RGB, %), a computed WCAG contrast note, and
// one tap to copy, save to Rose, or ask Rose for a site colour scheme that fits.

struct LensBrandTool: View {
    let image: UIImage
    let onClose: () -> Void
    let onAsk: LensAsk

    init(image: UIImage, onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.image = image
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case working
        case ready
        case empty
    }

    @State private var phase: Phase = .working
    @State private var swatches: [LensBrandSwatch] = []
    @State private var toast: String? = nil

    var body: some View {
        ZStack {
            HoloBackground(tint: .holoViolet, beam: false)
            VStack(spacing: 0) {
                LensChromeBar(title: "Brand", hint: hint, badge: phase == .ready ? "\(swatches.count) colours" : nil,
                              blur: true, onClose: onClose)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 210)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Holo.rim, lineWidth: 0.8))
                            .shadow(color: Color.holoViolet.opacity(0.3), radius: 14)
                        switch phase {
                        case .working:
                            LensChromeStatus(icon: "paintpalette", title: "Reading the colours",
                                             message: "Clustering the frame on device...", working: true)
                                .frame(maxWidth: .infinity)
                        case .empty:
                            LensChromeStatus(icon: "paintpalette", title: "No palette",
                                             message: "ORBIT couldn't read colours from this frame. Try again in better light.",
                                             tint: .holoMagenta)
                                .frame(maxWidth: .infinity)
                        case .ready:
                            palette
                            contrast
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 24)
                }
                if phase == .ready {
                    actions
                }
            }
        }
        .lensToolToast($toast)
        .task { await extract() }
    }

    private var hint: String {
        switch phase {
        case .working: return "Pulling the brand palette from this frame..."
        case .ready: return "Tap a swatch to copy its hex."
        case .empty: return "No colours found."
        }
    }

    // MARK: palette

    private var palette: some View {
        let columns: [GridItem] = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return VStack(alignment: .leading, spacing: 10) {
            HoloLabel("Palette", tint: .holoLilac)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(swatches) { s in
                    LensBrandSwatchTile(swatch: s) { copyHex(s) }
                }
            }
        }
    }

    private var contrast: some View {
        VStack(alignment: .leading, spacing: 10) {
            HoloLabel("Contrast (WCAG)", tint: .holoLilac)
            ForEach(Array(swatches.prefix(2))) { s in
                LensBrandContrastRow(swatch: s)
            }
            Text("AA needs 4.5:1 for body text, 3:1 for large text. AAA needs 7:1.")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(20, tint: .holoBlue)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            LensChromeAction(icon: "tray.and.arrow.down.fill", title: "Save palette to Rose", tint: .holoBlue) {
                savePalette()
            }
            LensChromeAction(icon: "sparkles", title: "Ask Rose for a site scheme", tint: .holoMagenta, prominent: true) {
                askScheme()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: work

    @MainActor
    private func extract() async {
        phase = .working
        let found: [LensBrandSwatch] = await LensBrandPalette.extract(image)
        swatches = found
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            phase = found.isEmpty ? .empty : .ready
        }
        SoundFX.shared.play(found.isEmpty ? .error : .done)
    }

    private func copyHex(_ s: LensBrandSwatch) {
        UIPasteboard.general.string = s.hex
        Haptics.select()
        SoundFX.shared.play(.click)
        toast = "Copied \(s.hex)"
    }

    private func savePalette() {
        let hexes: String = swatches.map { $0.hex }.joined(separator: " ")
        let text: String = "Brand palette seen with ORBIT Lens: " + hexes
        toast = "Saving to Rose..."
        Task { @MainActor in
            do {
                _ = try await OrbitOS.capture(kind: "text", text: text)
                SoundFX.shared.play(.done)
                toast = "Palette saved to Rose"
            } catch {
                SoundFX.shared.play(.error)
                toast = OrbitOS.explain(error)
            }
        }
    }

    private func askScheme() {
        let list: String = swatches.map { "\($0.hex) (\($0.percent))" }.joined(separator: ", ")
        let question: String = "Here's a brand palette from a business I'm looking at: " + list
            + ". Suggest a website color scheme and fonts that fit it."
        toast = "Asking Rose..."
        onAsk(question, image)
    }
}

// MARK: - Swatch tile

private struct LensBrandSwatchTile: View {
    let swatch: LensBrandSwatch
    let onTap: () -> Void

    var body: some View {
        let ink: Color = swatch.prefersWhiteText ? Color.white : Color.black
        return Button {
            onTap()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Spacer(minLength: 0)
                Text(swatch.hex)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                Text(swatch.rgbText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .opacity(0.8)
                HStack(spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(ink.opacity(0.2))
                            Capsule().fill(ink.opacity(0.75))
                                .frame(width: max(4, g.size.width * CGFloat(swatch.share)))
                        }
                    }
                    .frame(height: 4)
                    Text(swatch.percent)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
            }
            .foregroundStyle(ink)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(swatch.color))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Holo.rim, lineWidth: 0.9))
            .shadow(color: swatch.color.opacity(0.75), radius: 6)
            .shadow(color: swatch.color.opacity(0.45), radius: 16)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("\(swatch.hex), \(swatch.percent) of the image. Tap to copy.")
    }
}

// MARK: - Contrast row

private struct LensBrandContrastRow: View {
    let swatch: LensBrandSwatch

    var body: some View {
        let white: Double = swatch.contrastWithWhite
        let black: Double = swatch.contrastWithBlack
        let best: Double = max(white, black)
        let useWhite: Bool = white >= black
        let note: String = "White text \(LensBrandSwatch.ratio(white)) · black text \(LensBrandSwatch.ratio(black))"
        let verdict: String = "Use \(useWhite ? "white" : "black") text: \(LensBrandSwatch.grade(best))"
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(swatch.color)
                HStack(spacing: 2) {
                    Text("Aa").foregroundStyle(Color.white)
                    Text("Aa").foregroundStyle(Color.black)
                }
                .font(.system(size: 13, weight: .bold))
            }
            .frame(width: 62, height: 44)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Holo.rim, lineWidth: 0.8))
            VStack(alignment: .leading, spacing: 3) {
                Text(swatch.hex)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white)
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.75))
                Text(verdict)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(best >= 4.5 ? Color.holoIce : Color.holoMagenta)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - A palette colour

struct LensBrandSwatch: Identifiable, Equatable {
    let id: Int
    let r: Double
    let g: Double
    let b: Double
    /// Share of the image, 0...1.
    let share: Double

    var color: Color { Color(red: r, green: g, blue: b) }

    private var r255: Int { Int((r * 255).rounded()) }
    private var g255: Int { Int((g * 255).rounded()) }
    private var b255: Int { Int((b * 255).rounded()) }

    var hex: String { "#" + Self.hex2(r255) + Self.hex2(g255) + Self.hex2(b255) }
    var rgbText: String { "RGB \(r255), \(g255), \(b255)" }

    var percent: String {
        let p: Double = share * 100
        if p >= 9.5 { return "\(Int(p.rounded()))%" }
        return String(format: "%.1f%%", p)
    }

    /// WCAG 2 relative luminance.
    var luminance: Double {
        0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b)
    }

    var contrastWithWhite: Double { Self.contrast(1.0, luminance) }
    var contrastWithBlack: Double { Self.contrast(luminance, 0.0) }
    var prefersWhiteText: Bool { contrastWithWhite >= contrastWithBlack }

    static func linear(_ c: Double) -> Double {
        c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func contrast(_ lighter: Double, _ darker: Double) -> Double {
        let hi: Double = max(lighter, darker)
        let lo: Double = min(lighter, darker)
        return (hi + 0.05) / (lo + 0.05)
    }

    static func ratio(_ v: Double) -> String { String(format: "%.1f:1", v) }

    static func grade(_ v: Double) -> String {
        if v >= 7 { return "AAA" }
        if v >= 4.5 { return "AA" }
        if v >= 3 { return "AA large text only" }
        return "fails WCAG"
    }

    static func hex2(_ v: Int) -> String {
        let clamped: Int = min(255, max(0, v))
        let s: String = String(clamped, radix: 16, uppercase: true)
        return s.count < 2 ? "0" + s : s
    }
}

// MARK: - k-means palette (background queue)

enum LensBrandPalette {
    static let side = 64
    static let k = 6
    static let iterations = 8
    /// Colours closer than this (RGB distance, 0...1 per channel) count as the same brand colour.
    static let mergeDistance: Float = 0.12
    /// Clusters smaller than this share of the image are noise, not brand.
    static let minShare: Double = 0.005

    static func extract(_ image: UIImage) async -> [LensBrandSwatch] {
        await withCheckedContinuation { (cont: CheckedContinuation<[LensBrandSwatch], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: compute(image))
            }
        }
    }

    static func compute(_ image: UIImage) -> [LensBrandSwatch] {
        guard let cg = LensToolsImage.upright(image) else { return [] }
        let samples: [SIMD3<Float>] = pixels(cg)
        guard samples.count >= k else { return [] }

        var centers: [SIMD3<Float>] = seeds(samples)
        var assignment = [Int](repeating: 0, count: samples.count)
        for _ in 0..<iterations {
            assign(samples, centers, &assignment)
            var sums = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 0), count: k)
            var counts = [Int](repeating: 0, count: k)
            for (i, s) in samples.enumerated() {
                let c: Int = assignment[i]
                sums[c] += s
                counts[c] += 1
            }
            for c in 0..<k where counts[c] > 0 {
                centers[c] = sums[c] / Float(counts[c])
            }
        }
        assign(samples, centers, &assignment)
        var counts = [Int](repeating: 0, count: k)
        for a in assignment { counts[a] += 1 }

        // biggest first, near-duplicates folded into the colour they repeat
        let order: [Int] = (0..<k).sorted { counts[$0] > counts[$1] }
        var kept: [(center: SIMD3<Float>, count: Int)] = []
        for c in order where counts[c] > 0 {
            var merged = false
            for j in 0..<kept.count where distance(kept[j].center, centers[c]) < mergeDistance {
                kept[j].count += counts[c]
                merged = true
                break
            }
            if !merged { kept.append((center: centers[c], count: counts[c])) }
        }

        let total: Double = Double(samples.count)
        var out: [LensBrandSwatch] = []
        for (i, item) in kept.enumerated() {
            let share: Double = Double(item.count) / total
            guard share >= minShare else { continue }
            let col: SIMD3<Float> = item.center
            out.append(LensBrandSwatch(id: i, r: Double(min(max(col.x, 0), 1)), g: Double(min(max(col.y, 0), 1)),
                                       b: Double(min(max(col.z, 0), 1)), share: share))
        }
        return out.sorted { $0.share > $1.share }
    }

    /// The frame drawn into a 64x64 RGBA8 bitmap; opaque pixels as 0...1 RGB.
    private static func pixels(_ cg: CGImage) -> [SIMD3<Float>] {
        var raw = [UInt8](repeating: 0, count: side * side * 4)
        let space: CGColorSpace = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn: Bool = raw.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space, bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(side * side)
        var i = 0
        while i + 3 < raw.count {
            if raw[i + 3] > 200 {
                let r: Float = Float(raw[i]) / 255
                let g: Float = Float(raw[i + 1]) / 255
                let b: Float = Float(raw[i + 2]) / 255
                out.append(SIMD3<Float>(r, g, b))
            }
            i += 4
        }
        return out
    }

    /// Deterministic seeds: the mean colour, then repeatedly the sample farthest from every seed so far (maximin),
    /// which reliably catches small accent colours (a logo, a sign) that a random start can miss.
    private static func seeds(_ samples: [SIMD3<Float>]) -> [SIMD3<Float>] {
        var mean = SIMD3<Float>(0, 0, 0)
        for s in samples { mean += s }
        mean = mean / Float(samples.count)
        var out: [SIMD3<Float>] = [mean]
        var nearest = [Float](repeating: Float.greatestFiniteMagnitude, count: samples.count)
        while out.count < k {
            let last: SIMD3<Float> = out[out.count - 1]
            var far = 0
            var farD: Float = -1
            for (i, s) in samples.enumerated() {
                let d: Float = distance2(s, last)
                if d < nearest[i] { nearest[i] = d }
                if nearest[i] > farD {
                    farD = nearest[i]
                    far = i
                }
            }
            out.append(samples[far])
        }
        return out
    }

    private static func assign(_ samples: [SIMD3<Float>], _ centers: [SIMD3<Float>], _ assignment: inout [Int]) {
        for (i, s) in samples.enumerated() {
            var best = 0
            var bestD: Float = Float.greatestFiniteMagnitude
            for (c, center) in centers.enumerated() {
                let d: Float = distance2(s, center)
                if d < bestD {
                    bestD = d
                    best = c
                }
            }
            assignment[i] = best
        }
    }

    private static func distance2(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let d: SIMD3<Float> = a - b
        return d.x * d.x + d.y * d.y + d.z * d.z
    }

    private static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        distance2(a, b).squareRoot()
    }
}
