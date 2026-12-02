import SwiftUI
import UIKit

// ORBIT HOLO (2026-11-28), recoloured for ORBIT 2.0 "obsidian chrome" (docs/ORBIT-2.0.md): true black, chrome
// silver and ice light, dark glass with thin bright rims. The colour NAMES stay (holoViolet is now the chrome
// silver-ice tint) so every screen built on this kit follows the new look.
// Every piece here is cheap enough to sit over a live camera: no full-screen blur, timelines capped at 30 fps
// unless a piece is the hero, and everything honours Reduce Motion.

// MARK: - Palette

extension Color {
    static let holoVoid = Color(red: 0.0, green: 0.0, blue: 0.004)         // true black
    static let holoNight = Color(red: 0.030, green: 0.032, blue: 0.040)    // graphite: panels' floor
    static let holoBlue = Color(red: 0.62, green: 0.78, blue: 1.0)         // #9FC7FF ice blue (accent)
    static let holoViolet = Color(red: 0.80, green: 0.85, blue: 0.95)      // chrome silver-ice (main tint)
    static let holoLilac = Color(red: 0.90, green: 0.93, blue: 1.0)        // soft white highlight
    static let holoIce = Color(red: 0.86, green: 0.92, blue: 1.0)          // white-blue light
    static let holoMagenta = Color(red: 0.70, green: 0.80, blue: 1.0)      // accent spark (ice)
}

enum Holo {
    /// The bright glass rim: white on the lit (top-left) edge, fading through lilac to a faint blue.
    static let rim = LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.14),
                                             Color.white.opacity(0.06), Color.white.opacity(0.45)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Title gradient: ice white into violet.
    static let title = LinearGradient(colors: [Color.white, Color(red: 0.86, green: 0.9, blue: 1.0),
                                               Color(red: 0.66, green: 0.72, blue: 0.84)],
                                      startPoint: .top, endPoint: .bottom)

    /// The light that sits inside a glass orb.
    static func orbFill(_ tint: Color, active: Bool = false) -> RadialGradient {
        RadialGradient(colors: [tint.opacity(active ? 0.62 : 0.30), Color.holoNight.opacity(0.92)],
                       center: UnitPoint(x: 0.5, y: 0.32), startRadius: 1, endRadius: 46)
    }
}

// MARK: - Glass

/// Holographic glass: a dark tinted body, a specular sheen on top, a bright gradient rim and a soft coloured shadow.
/// `blur: false` keeps it cheap over the live camera (no material blur of video every frame).
struct HoloGlass: ViewModifier {
    var radius: CGFloat = 22
    var tint: Color = .holoViolet
    var blur = false          // live blur re-renders every frame over animated backgrounds: opt in only

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let floorOpacity: Double = blur ? 0.40 : 0.66
        return content
            .background {
                ZStack {
                    if blur {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(LinearGradient(colors: [tint.opacity(0.07), Color.holoVoid.opacity(floorOpacity)],
                                              startPoint: .top, endPoint: .bottom))
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.0)],
                                              startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)))
                }
            }
            .overlay { shape.strokeBorder(Holo.rim, lineWidth: 0.8) }
    }
}

extension View {
    /// ORBIT HOLO glass card.
    func holoGlass(_ radius: CGFloat = 22, tint: Color = .holoViolet, blur: Bool = false) -> some View {
        modifier(HoloGlass(radius: radius, tint: tint, blur: blur))
    }

    /// A soft coloured glow around anything (two stacked shadows read as bloom).
    func holoGlow(_ color: Color = .holoViolet, radius: CGFloat = 12) -> some View {
        shadow(color: color.opacity(0.6), radius: radius * 0.6)
    }

    /// Parallax tilt with the phone (Tilt.shared must be started by the screen that shows it).
    func holoTilt(_ tilt: CGSize, amount: Double = 7) -> some View {
        rotation3DEffect(.degrees(Double(tilt.height) * -amount), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(Double(tilt.width) * amount), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
    }
}

// MARK: - Labels

/// Tiny tracked monospaced label (section titles, HUD readouts).
struct HoloLabel: View {
    let text: String
    var tint: Color = .holoLilac

    init(_ text: String, tint: Color = .holoLilac) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        // ORBIT 2.0: the same thin caps as ChromeCaps (SF Pro, not monospaced)
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .medium))
            .tracking(1.2)
            .foregroundStyle(tint.opacity(0.8))
    }
}

/// Big thin display title with the ice-to-violet gradient.
struct HoloTitle: View {
    let text: String
    var size: CGFloat = 30

    init(_ text: String, size: CGFloat = 30) {
        self.text = text
        self.size = size
    }

    var body: some View {
        // ORBIT 2.0: a light title in white-to-silver, no glow
        Text(text)
            .font(.system(size: size, weight: .light))
            .tracking(size > 24 ? 2 : 0.5)
            .foregroundStyle(Holo.title)
    }
}

// MARK: - Glass orb button (mood board: the round glass buttons around the core)

struct HoloOrbButton: View {
    let icon: String
    var label: String? = nil
    var tint: Color = .holoViolet
    var size: CGFloat = 54
    var active = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [tint.opacity(active ? 0.42 : 0.14), tint.opacity(0.0)],
                                             center: .center, startRadius: size * 0.36, endRadius: size * 0.85))
                        .frame(width: size * 1.6, height: size * 1.6)
                    HoloMarble(size: size, tint: tint, active: active)
                    Image(systemName: icon)
                        .font(.system(size: size * 0.36, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.95))
                }
                .frame(width: size, height: size)
                if let label {
                    Text(label.uppercased())
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundStyle(Color.white.opacity(active ? 0.95 : 0.7))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label ?? icon)
    }
}

/// A clear glass marble (mood board: the round glass buttons): almost transparent, a thin bright rim, light
/// pooling at the bottom like a lens, a specular crescent and a glint. On iOS 26+ it also gets Apple's real
/// refractive Liquid Glass ("clear" variant, made for vivid backgrounds).
struct HoloMarble: View {
    let size: CGFloat
    var tint: Color = .holoViolet
    var active = false

    var body: some View {
        let edgeTint: Double = active ? 0.34 : 0.12
        let marble = ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.025), tint.opacity(edgeTint)],
                                     center: UnitPoint(x: 0.5, y: 0.42), startRadius: size * 0.08, endRadius: size * 0.56))
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(active ? 0.55 : 0.30), tint.opacity(0.0)],
                                     center: UnitPoint(x: 0.5, y: 0.95), startRadius: 0, endRadius: size * 0.42))
            Circle()
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.12),
                                                      tint.opacity(0.75), Color.white.opacity(0.55)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.1)
            Circle()
                .trim(from: 0.56, to: 0.79)
                .stroke(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .padding(size * 0.075)
            Circle()
                .fill(Color.white.opacity(0.9))
                .frame(width: size * 0.065, height: size * 0.065)
                .offset(x: -size * 0.2, y: -size * 0.27)
        }
        .frame(width: size, height: size)
        return HoloMarbleGlass(content: marble)
    }
}

/// Liquid Glass behind the marble on iOS 26+ (the SDK is detected at compile time).
private struct HoloMarbleGlass<C: View>: View {
    let content: C

    var body: some View {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear, in: .circle)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - Dock (mood board: the glass control bar under the floating Earth)

struct HoloDock<Content: View>: View {
    var tint: Color = .holoViolet
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 6) { content() }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .holoGlass(30, tint: tint)
    }
}

// MARK: - Orbital rings (tilted ellipses with a travelling moon)

struct HoloRings: View {
    var count = 3
    var tint: Color = .holoViolet
    var speed: Double = 1
    var lineWidth: CGFloat = 1.2
    var paused = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused || reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate * speed
            GeometryReader { g in
                let d: CGFloat = min(g.size.width, g.size.height)
                ZStack {
                    ForEach(0..<count, id: \.self) { i in
                        HoloRing(index: i, time: t, diameter: d, tint: tint, lineWidth: lineWidth)
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct HoloRing: View {
    let index: Int
    let time: Double
    let diameter: CGFloat
    let tint: Color
    let lineWidth: CGFloat

    var body: some View {
        let k: Double = Double(index)
        let scale: CGFloat = 1.0 - CGFloat(k) * 0.12
        let tilt: Double = 66 + k * 8
        let yaw: Double = -18 + k * 24
        let spin: Double = (time * (14 + k * 9)).truncatingRemainder(dividingBy: 360)
        let size: CGFloat = diameter * scale
        let gradient = AngularGradient(colors: [tint.opacity(0.0), tint.opacity(0.9), Color.white.opacity(0.95),
                                                tint.opacity(0.4), tint.opacity(0.0)],
                                       center: .center)
        return ZStack {
            Circle()
                .stroke(gradient, lineWidth: lineWidth)
            Circle()
                .fill(Color.white)
                .frame(width: 5, height: 5)
                .shadow(color: tint, radius: 6)
                .offset(x: size / 2)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(spin))
        .rotation3DEffect(.degrees(tilt), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
        .rotationEffect(.degrees(yaw))
    }
}

// MARK: - Pedestal (the glowing base under the orb / Earth)

struct HoloPedestal: View {
    var tint: Color = .holoBlue
    var width: CGFloat = 300
    var paused = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused || reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            let pulse: Double = (t.truncatingRemainder(dividingBy: 2.6)) / 2.6
            ZStack {
                Ellipse()
                    .fill(RadialGradient(colors: [tint.opacity(0.55), tint.opacity(0.0)], center: .center,
                                         startRadius: 2, endRadius: width * 0.5))
                    .frame(width: width, height: width * 0.22)
                    .blur(radius: 8)
                ForEach(0..<4, id: \.self) { i in
                    let f: CGFloat = 0.32 + CGFloat(i) * 0.2
                    Ellipse()
                        .stroke(Color.white.opacity(0.55 - Double(i) * 0.12), lineWidth: i == 0 ? 1.4 : 0.8)
                        .frame(width: width * f, height: width * f * 0.22)
                }
                Ellipse()
                    .stroke(tint.opacity(0.8 * (1 - pulse)), lineWidth: 1.2)
                    .frame(width: width * (0.3 + 0.75 * CGFloat(pulse)), height: width * (0.3 + 0.75 * CGFloat(pulse)) * 0.22)
            }
            .frame(width: width, height: width * 0.3)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Background (void, nebula glow, star dust, optional light beam)

struct HoloBackground: View {
    var tint: Color = .holoViolet
    var beam = true
    var stars = true
    var center = UnitPoint(x: 0.5, y: 0.42)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.holoNight, Color.holoVoid], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [tint.opacity(0.10), tint.opacity(0.0)], center: center, startRadius: 10, endRadius: 420)
            RadialGradient(colors: [Color.holoBlue.opacity(0.06), Color.holoBlue.opacity(0.0)],
                           center: UnitPoint(x: 0.2, y: 0.9), startRadius: 10, endRadius: 360)
            if stars { HoloStarfield() }
            if beam { HoloBeam(tint: tint) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A thin vertical shaft of light with a soft volumetric halo (mood board: the beam through the core).
struct HoloBeam: View {
    var tint: Color = .holoViolet

    var body: some View {
        ZStack {
            Rectangle()
                .fill(LinearGradient(colors: [tint.opacity(0.0), tint.opacity(0.22), tint.opacity(0.0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 90)
                .blur(radius: 28)
            Rectangle()
                .fill(LinearGradient(colors: [Color.holoIce.opacity(0.0), Color.holoIce.opacity(0.7), Color.holoIce.opacity(0.0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 1.2)
        }
        .allowsHitTesting(false)
    }
}

/// Deterministic star dust that twinkles slowly (10 fps is plenty).
struct HoloStarfield: View {
    var count = 120
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                var seed: UInt64 = 0x2545F4914F6CDD1D
                for _ in 0..<count {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let x: CGFloat = CGFloat(Double((seed >> 33) % 10_000) / 10_000.0) * size.width
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let y: CGFloat = CGFloat(Double((seed >> 33) % 10_000) / 10_000.0) * size.height
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let phase: Double = Double((seed >> 33) % 1000) / 1000.0 * 6.283
                    let tw: Double = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 1.3 + phase))
                    let r: CGFloat = (seed >> 40) % 7 == 0 ? 1.4 : 0.8
                    let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(Color.holoIce.opacity(tw * 0.8)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Crystal orb (Metal shader, HoloShaders.metal)

/// The crystal core: a glass sphere with a moving violet-blue nebula inside, a bright fresnel rim and a specular
/// highlight. `energy` 0...1 brightens and speeds it (listening, thinking); `hue` -1...1 shifts it (red = error).
struct HoloOrbView: View {
    var energy: CGFloat = 0
    var hue: CGFloat = 0
    var paused = false
    var quality: CGFloat = 0.8          // crisper rim on the 460 ppi screen; still a fraction of full cost
    @State private var start = Date()

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width * quality
            let h: CGFloat = g.size.height * quality
            TimelineView(.animation(minimumInterval: nil, paused: paused)) { tl in
                let t: Float = Float(tl.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 3600))
                Rectangle()
                    .fill(Color.white)
                    .colorEffect(ShaderLibrary.holoOrb(.float2(CGSize(width: w, height: h)), .float(t),
                                                       .float(Float(energy)), .float(Float(hue))))
                    .frame(width: w, height: h)
            }
            .scaleEffect(1 / quality, anchor: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The full hero: crystal orb + orbital rings + pedestal + halo, as on the mood board.
struct HoloCore: View {
    var energy: CGFloat = 0
    var hue: CGFloat = 0
    var tint: Color = .holoViolet
    var pedestal = true
    var paused = false

    var body: some View {
        GeometryReader { g in
            let d: CGFloat = min(g.size.width, g.size.height)
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(0.35 + 0.3 * Double(energy)), tint.opacity(0.0)],
                                         center: .center, startRadius: d * 0.1, endRadius: d * 0.62))
                    .frame(width: d * 1.2, height: d * 1.2)
                // constant spin speed (a speed change would jump the angle); energy shows as brightness + scale
                HoloRings(count: 3, tint: tint, speed: 1, paused: paused)
                    .frame(width: d * 0.98, height: d * 0.98)
                    .scaleEffect(1.0 + 0.05 * energy)
                    .opacity(0.72 + 0.28 * Double(energy))
                    .animation(.easeInOut(duration: 0.6), value: energy)
                HoloOrbView(energy: energy, hue: hue, paused: paused)
                    .frame(width: d * 0.56, height: d * 0.56)
                if pedestal {
                    HoloPedestal(tint: .holoBlue, width: d * 0.95, paused: paused)
                        .offset(y: d * 0.5)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

// MARK: - Waveform (voice)

struct HoloWaveform: View {
    var level: CGFloat
    var tint: Color = .holoLilac
    var bars = 36
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let gap: CGFloat = size.width / CGFloat(bars)
                for i in 0..<bars {
                    let x: CGFloat = CGFloat(i) * gap + gap / 2
                    let center: Double = abs(Double(i) - Double(bars) / 2) / (Double(bars) / 2)
                    let wave: Double = 0.5 + 0.5 * sin(t * 6 + Double(i) * 0.55)
                    let amp: Double = (0.12 + Double(level) * 0.88) * (1 - center * 0.75) * (0.35 + 0.65 * wave)
                    let h: CGFloat = max(2, CGFloat(amp) * size.height)
                    let rect = CGRect(x: x - 1, y: (size.height - h) / 2, width: 2, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tint.opacity(0.4 + 0.6 * amp)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Liquid Glass (iOS 26+): Apple's real refractive glass when the SDK and the phone have it

/// Hero panels, docks and orb buttons: Apple's Liquid Glass on iOS 26+, ORBIT's holo glass otherwise.
/// (The iOS 26 SDK is detected at compile time through a framework that only it ships.)
struct HoloLiquid: ViewModifier {
    var radius: CGFloat = 24
    var tint: Color = .holoViolet

    @ViewBuilder
    func body(content: Content) -> some View {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(tint.opacity(0.18)).interactive(), in: .rect(cornerRadius: radius))
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Holo.rim, lineWidth: 0.6) }
        } else {
            content.holoGlass(radius, tint: tint)
        }
        #else
        content.holoGlass(radius, tint: tint)
        #endif
    }
}

extension View {
    /// Real glass on iOS 26+ (refraction, light), holo glass before that.
    func holoLiquid(_ radius: CGFloat = 24, tint: Color = .holoViolet) -> some View {
        modifier(HoloLiquid(radius: radius, tint: tint))
    }
}
