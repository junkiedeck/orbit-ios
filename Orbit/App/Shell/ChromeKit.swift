import AVFoundation
import SwiftUI
import UIKit

// MARK: - ORBIT 2.0 "Obsidian Chrome": the design system
// North star: docs/reference/home-mockup.png (spec: docs/ORBIT-2.0.md). Black glass with a THIN bright rim (light
// catches the top-left and bottom-right edges), white type, SF Symbols, a cinematic looping video behind everything.
// 60 fps rules: no live blur except Apple's Liquid Glass (iOS 26+); no .shadow on anything that animates (glows are
// gradients); canvases redraw at 30 fps at most and stop when their screen is covered; one video layer at a time.

// MARK: Palette

extension Color {
    static let chromeVoid = Color.black
    static var chromeIce: Color { ChromeSkin.accent }                          // #9FC7FF, or the worn look's (3.0 #16)
    static let chromeOnline = Color(red: 0.298, green: 0.851, blue: 0.392)     // #4CD964
    static let chromeWarm = Color(red: 1.0, green: 0.71, blue: 0.40)           // offline, needs you
    static let chromeText = Color.white.opacity(0.95)
    static let chromeText2 = Color.white.opacity(0.6)
    static let chromeText3 = Color.white.opacity(0.4)
}

enum Chrome {
    /// The thin rim: white where light catches the top-left and bottom-right edges, almost gone along the sides.
    static let rim = LinearGradient(stops: [
        Gradient.Stop(color: Color.white.opacity(0.85), location: 0),
        Gradient.Stop(color: Color.white.opacity(0.08), location: 0.32),
        Gradient.Stop(color: Color.white.opacity(0.06), location: 0.68),
        Gradient.Stop(color: Color.white.opacity(0.5), location: 1),
    ], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// The soft sheen across the top of pre-iOS 26 glass (Liquid Glass lights itself).
    static let sheen = LinearGradient(colors: [Color.white.opacity(0.09), Color.white.opacity(0.0)],
                                      startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.5))

    /// Liquid Glass on iOS 26+ (default on). `-orbitGlass 0` at launch (or UserDefaults "orbitGlass" = false) uses the
    /// flat dark glass instead, to compare frame rates over the live background on the phone.
    static let liquidGlass: Bool = {
        let d = UserDefaults.standard
        return d.object(forKey: "orbitGlass") == nil ? true : d.bool(forKey: "orbitGlass")
    }()

    /// Progress fills: white into ice.
    static var fill: LinearGradient {            // computed: the accent changes with the worn look (3.0 #16)
        LinearGradient(colors: [Color.white, Color.chromeIce], startPoint: .leading, endPoint: .trailing)
    }

    /// The soft glow under a fill (a gradient band, never a shadow).
    static var glow: LinearGradient {
        LinearGradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.38), Color.chromeIce.opacity(0.0)],
                       startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Glass

/// Dark glass with the thin rim. iOS 26+: Apple's Liquid Glass tinted black. Before that: a black 55% body with a soft
/// top sheen (no blur, so the video behind keeps its 60 fps).
struct ChromeGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.chromeFlatGlass) private var flat

    @ViewBuilder
    func body(content: Content) -> some View {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), Chrome.liquidGlass, !flat {
            content
                .glassEffect(.regular.tint(Color.black.opacity(0.5)), in: shape)
                .overlay { shape.strokeBorder(Chrome.rim, lineWidth: 1).allowsHitTesting(false) }
        } else {
            content
                .background { ChromeGlassBody(shape: shape) }
                .overlay { shape.strokeBorder(Chrome.rim, lineWidth: 1).allowsHitTesting(false) }
        }
        #else
        content
            .background { ChromeGlassBody(shape: shape) }
            .overlay { shape.strokeBorder(Chrome.rim, lineWidth: 1).allowsHitTesting(false) }
        #endif
    }
}

private struct ChromeFlatGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Over live camera video the glass stays flat (the dark body + rim): Liquid Glass would re-sample the moving
    /// preview under every pane, every frame, on top of the camera and the vision models. The Lens sets it.
    var chromeFlatGlass: Bool {
        get { self[ChromeFlatGlassKey.self] }
        set { self[ChromeFlatGlassKey.self] = newValue }
    }
}

private struct ChromeGlassBody<S: Shape>: View {
    let shape: S

    var body: some View {
        ZStack {
            shape.fill(Color.black.opacity(0.55))
            shape.fill(Chrome.sheen)
        }
    }
}

/// For pieces that sit ON a glass card (pills, chips, icon wells): a plain dark fill and the rim, never glass on glass.
struct ChromeInset<S: InsettableShape>: ViewModifier {
    let shape: S
    var fill: Double = 0.35

    func body(content: Content) -> some View {
        content
            .background { shape.fill(Color.black.opacity(fill)) }
            .overlay { shape.strokeBorder(Chrome.rim, lineWidth: 0.8).allowsHitTesting(false) }
    }
}

extension View {
    func chromeGlass(radius: CGFloat = 20) -> some View {
        modifier(ChromeGlass(shape: RoundedRectangle(cornerRadius: radius, style: .continuous)))
    }

    func chromeGlassCapsule() -> some View {
        modifier(ChromeGlass(shape: Capsule(style: .continuous)))
    }

    func chromeGlassCircle() -> some View {
        modifier(ChromeGlass(shape: Circle()))
    }

    func chromeInset(radius: CGFloat, fill: Double = 0.35) -> some View {
        modifier(ChromeInset(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), fill: fill))
    }

    func chromeInsetCapsule(fill: Double = 0.35) -> some View {
        modifier(ChromeInset(shape: Capsule(style: .continuous), fill: fill))
    }

    func chromeInsetCircle(fill: Double = 0.35) -> some View {
        modifier(ChromeInset(shape: Circle(), fill: fill))
    }

    /// First appearance: fade and rise 12 pt, staggered by `index`.
    func chromeRise(_ shown: Bool, _ index: Int) -> some View {
        self.opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 12)
            .animation(.easeOut(duration: 0.55).delay(Double(index) * 0.06), value: shown)
    }
}

// MARK: - Zoom transitions (iOS 18+): a tile grows into its screen and the screen shrinks back into it.

extension View {
    @ViewBuilder
    func chromeZoomSource(_ id: String, in ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns {
            self.matchedTransitionSource(id: id, in: ns)
        } else {
            self
        }
    }

    @ViewBuilder
    func chromeZoomDestination(_ id: String?, in ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns, let id {
            self.navigationTransition(.zoom(sourceID: id, in: ns))
        } else {
            self
        }
    }
}

/// Press: sink to 0.97 (the action itself plays the haptic and the sound).
struct ChromePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Small pieces

/// A status dot with a soft halo (a radial gradient, not a shadow).
struct ChromeDot: View {
    var color: Color = .chromeOnline
    var size: CGFloat = 8

    var body: some View {
        let halo = RadialGradient(colors: [color.opacity(0.55), color.opacity(0.0)], center: .center,
                                  startRadius: 0, endRadius: size * 1.4)
        return ZStack {
            Circle().fill(halo).frame(width: size * 2.8, height: size * 2.8)
            Circle().fill(color).frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Small caps label ("SYSTEM STATUS").
struct ChromeCaps: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 8, weight: .medium))
            .tracking(0.6)
            .foregroundStyle(Color.chromeText2)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// A round glass button with an SF Symbol and an optional green status dot on its rim. 44 pt target.
struct ChromeCircleButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 38
    var dot = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: size * 0.42, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .frame(width: size, height: size)
                    .chromeGlassCircle()
                if dot {
                    ChromeDot(color: .chromeOnline, size: 7)
                }
            }
            .frame(width: max(44, size), height: max(44, size))
            .contentShape(Circle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }
}

/// A glass tile: an icon above a label.
struct ChromeTile: View {
    let icon: String
    let label: String
    var radius: CGFloat = 22
    var height: CGFloat = 64
    var iconSize: CGFloat = 21
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: iconSize, weight: .light))
                    .frame(height: iconSize + 4)
                Text(label)
                    .font(.system(size: 11.5, weight: .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(Color.white.opacity(0.9))
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: max(44, height))
            .chromeGlass(radius: radius)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }
}

/// A capsule button on a card ("View Details →").
struct ChromePill: View {
    let title: String
    var trailing: String? = "arrow.right"
    var height: CGFloat = 34
    var fontSize: CGFloat = 13.5
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 7) {
                Text(title)
                    .font(.system(size: fontSize, weight: .regular))
                    .lineLimit(1)
                if let t = trailing {
                    Image(systemName: t).font(.system(size: fontSize * 0.85, weight: .regular))
                }
            }
            .foregroundStyle(Color.chromeText)
            .padding(.horizontal, fontSize + 1)
            .frame(height: height)
            .chromeInsetCapsule()
            .padding(.vertical, max(0, (44 - height) / 2))        // a 44 pt target around the slimmer capsule
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(title)
    }
}

/// A small read-only chip ("● Live").
struct ChromeChip: View {
    let text: String
    var dot: Color? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let d = dot {
                ChromeDot(color: d, size: 6)
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.chromeText)
        }
        .padding(.horizontal, 9)
        .frame(height: 21)
        .chromeInsetCapsule(fill: 0.5)
    }
}

// MARK: - Progress

/// A thin track and a white-to-ice fill with a soft glow. `value: nil` = an indeterminate scanning sweep.
struct ChromeProgress: View {
    var value: Double? = nil
    var height: CGFloat = 3
    var running = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let v: CGFloat = CGFloat(min(1, max(0, value ?? 0.45)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.13)).frame(height: height)
                if value == nil && running && !reduceMotion {
                    ChromeSweep(width: w, height: height)
                } else {
                    ChromeFill(width: w * v, height: height)
                }
            }
            .frame(width: w, height: g.size.height, alignment: .leading)
        }
        .frame(height: height + 8)
        .accessibilityHidden(true)
    }
}

private struct ChromeFill: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            if width > 0.5 {
                Capsule().fill(Chrome.glow).frame(width: width + 8, height: height + 7).offset(x: -4)
                Capsule().fill(Chrome.fill).frame(width: width, height: height)
            }
        }
    }
}

/// The scanning sweep: one repeatForever offset (SwiftUI interpolates it; nothing re-evaluates a body per frame).
private struct ChromeSweep: View {
    let width: CGFloat
    let height: CGFloat
    @State private var on = false

    var body: some View {
        let seg: CGFloat = width * 0.38
        return ChromeFill(width: seg, height: height)
            .offset(x: on ? width - seg : 0)
            .onAppear {
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { on = true }
                }
            }
    }
}

// MARK: - Waveform (the ask bar)

/// Vertical bars mirrored about a centre line, tallest in the middle. `level` 0...1 drives it live (mic); nil breathes
/// idly. Redraws at 30 fps at most and stops when `running` is false.
struct ChromeWaveform: View {
    var level: CGFloat? = nil
    var bars = 64
    var running = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lv: Double = level.map { Double($0) } ?? -1
        let count: Int = bars
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !running || reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                ChromeWaveform.draw(&ctx, size: size, t: t, level: lv, bars: count)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, level: Double, bars: Int) {
        let n: Int = max(8, bars)
        let w: CGFloat = size.width
        let h: CGFloat = size.height
        guard w > 4, h > 2 else { return }
        let mid: CGFloat = h / 2
        let line = Path(CGRect(x: 0, y: mid - 0.25, width: w, height: 0.5))
        ctx.fill(line, with: .color(Color.white.opacity(0.16)))
        let pitch: CGFloat = w / CGFloat(n)
        let barW: CGFloat = max(1, min(1.6, pitch * 0.45))
        let idle: Bool = level < 0
        let lv: Double = idle ? 0.92 + 0.08 * sin(t * 1.3) : max(0.08, min(1, level))
        for i in 0..<n {
            let u: Double = (Double(i) + 0.5) / Double(n)
            let d: Double = (u - 0.5) * 2
            let env: Double = exp(-d * d * 2.6)
            let seed: Double = ChromeWaveform.noise(i)
            let speed: Double = 2.2 + seed * 2.6
            let wob: Double = 0.62 + 0.38 * sin(t * speed + seed * 6.28)
            let amp: Double = env * (0.3 + 0.7 * seed) * wob * lv
            let bh: CGFloat = max(1.5, CGFloat(amp) * h)
            let x: CGFloat = CGFloat(i) * pitch + (pitch - barW) / 2
            let r = CGRect(x: x, y: mid - bh / 2, width: barW, height: bh)
            let alpha: Double = 0.22 + 0.73 * env
            ctx.fill(Path(roundedRect: r, cornerRadius: barW / 2), with: .color(Color.white.opacity(alpha)))
        }
    }

    /// A fixed pseudo-random 0...1 per index (the bars keep their character from frame to frame).
    static func noise(_ i: Int) -> Double {
        let x: Double = sin(Double(i) * 12.9898 + 78.233) * 43758.5453
        return x - floor(x)
    }
}

// MARK: - EKG (system status)

/// A thin live heartbeat line that scrolls left. `flat` (offline) keeps only a faint tremor.
struct ChromeEKG: View {
    var running = true
    var flat = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isFlat: Bool = flat
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !running || reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                ChromeEKG.draw(&ctx, size: size, t: t, flat: isFlat)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, flat: Bool) {
        let w: CGFloat = size.width
        let h: CGFloat = size.height
        guard w > 4, h > 2 else { return }
        let base: CGFloat = h * 0.62
        let gain: Double = flat ? 0.08 : 1.0
        var path = Path()
        var x: CGFloat = 0
        while x <= w {
            let xd: Double = Double(x)
            let phase: Double = xd * 0.03 + t * 0.85
            let beat: Double = ChromeEKG.beat(phase)
            let hiss: Double = 0.07 * sin(xd * 1.9 + t * 11) * sin(xd * 0.23 - t * 2.3)
            let lift: CGFloat = CGFloat((beat + hiss) * gain) * h * 0.58
            let p = CGPoint(x: x, y: base - lift)
            if x == 0 {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
            x += 1
        }
        let fade = Gradient(stops: [
            Gradient.Stop(color: Color.white.opacity(0.0), location: 0),
            Gradient.Stop(color: Color.white.opacity(0.7), location: 0.22),
            Gradient.Stop(color: Color.white.opacity(0.92), location: 1),
        ])
        let shading = GraphicsContext.Shading.linearGradient(fade, startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
        ctx.stroke(path, with: shading, style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
    }

    /// One heartbeat per unit of phase: a small dip, the tall spike (its height varies beat to beat), a deep dip, a soft
    /// T wave, then flat.
    static func beat(_ phase: Double) -> Double {
        let n: Double = floor(phase)
        let p: Double = phase - n
        let k: Double = 0.55 + 0.45 * ChromeWaveform.noise(Int(n) & 1023)
        func lerp(_ a: Double, _ b: Double, _ p0: Double, _ p1: Double) -> Double {
            a + (b - a) * (p - p0) / (p1 - p0)
        }
        if p < 0.28 { return 0 }
        if p < 0.31 { return lerp(0, -0.15, 0.28, 0.31) }
        if p < 0.36 { return lerp(-0.15, k, 0.31, 0.36) }
        if p < 0.41 { return lerp(k, -0.42 * k, 0.36, 0.41) }
        if p < 0.45 { return lerp(-0.42 * k, 0, 0.41, 0.45) }
        if p < 0.56 { return 0 }
        if p < 0.63 { return lerp(0, 0.16, 0.56, 0.63) }
        if p < 0.70 { return lerp(0.16, 0, 0.63, 0.70) }
        return 0
    }
}

// MARK: - Reticle (vision)

/// Concentric rings and a crosshair, with one arc slowly circling while `running`.
struct ChromeReticle: View {
    var size: CGFloat = 46
    var running = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.8)
            Circle().stroke(Color.white.opacity(0.32), lineWidth: 0.8).padding(size * 0.17)
            Circle().stroke(Color.chromeIce.opacity(0.6), lineWidth: 0.9).padding(size * 0.33)
            Rectangle().fill(Color.white.opacity(0.28)).frame(width: size * 1.25, height: 0.6)
            Rectangle().fill(Color.white.opacity(0.28)).frame(width: 0.6, height: size * 1.25)
            ForEach(0..<4) { i in
                Capsule()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 1.2, height: size * 0.12)
                    .offset(y: -size * 0.5)
                    .rotationEffect(.degrees(Double(i) * 90))
            }
            Circle().fill(Color.white).frame(width: 2.6, height: 2.6)
            if running && !reduceMotion {
                ChromeSpinArc(size: size)
            } else {
                ChromeArc(size: size)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ChromeArc: View {
    let size: CGFloat

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.2)
            .stroke(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            .padding(size * 0.08)
    }
}

private struct ChromeSpinArc: View {
    let size: CGFloat
    @State private var spin = false

    var body: some View {
        ChromeArc(size: size)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                DispatchQueue.main.async {
                    withAnimation(.linear(duration: 5).repeatForever(autoreverses: false)) { spin = true }
                }
            }
    }
}

// MARK: - Marks and orbs

/// ORBIT's ring logo: two tilted chrome ellipses.
struct ChromeLogo: View {
    var size: CGFloat = 26

    var body: some View {
        let ring = LinearGradient(colors: [Color.white, Color.white.opacity(0.3), Color.chromeIce.opacity(0.85),
                                           Color.white.opacity(0.9)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        return ZStack {
            Ellipse()
                .stroke(ring, lineWidth: 1.7)
                .frame(width: size, height: size * 0.46)
                .rotationEffect(.degrees(-28))
            Ellipse()
                .stroke(ring, lineWidth: 0.9)
                .frame(width: size * 0.84, height: size * 0.62)
                .rotationEffect(.degrees(-16))
                .opacity(0.65)
            Circle()
                .fill(Color.white)
                .frame(width: 2.2, height: 2.2)
                .offset(x: -size * 0.32, y: size * 0.02)
        }
        .frame(width: size, height: size * 0.8)
        .accessibilityHidden(true)
    }
}

/// The tab bar's raised crystal: a dark glass sphere with an ice glint and a lens ring inside. Static gradients.
struct ChromeOrb: View {
    var size: CGFloat = 64

    var body: some View {
        let halo = RadialGradient(colors: [Color.chromeIce.opacity(0.30), Color.chromeIce.opacity(0.0)],
                                  center: .center, startRadius: size * 0.42, endRadius: size * 0.82)
        // dark glass lit from inside: a blue-white glow pooled low in the ball, deep black at the edges
        let glass = RadialGradient(colors: [Color(red: 0.42, green: 0.55, blue: 0.95), Color(red: 0.10, green: 0.13, blue: 0.30),
                                            Color(red: 0.02, green: 0.025, blue: 0.05), Color.black],
                                   center: UnitPoint(x: 0.5, y: 0.66), startRadius: 0, endRadius: size * 0.58)
        let rim = AngularGradient(gradient: Gradient(colors: [Color.white, Color.white.opacity(0.18), Color.chromeIce.opacity(0.75),
                                                              Color.white.opacity(0.9), Color.white.opacity(0.2), Color.white]),
                                  center: .center, angle: .degrees(-35))
        let shine = LinearGradient(colors: [Color.white.opacity(0.75), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: .bottom)
        return ZStack {
            Circle().fill(halo).frame(width: size * 1.6, height: size * 1.6)
            Circle().fill(glass)
            // the specular window across the top of the ball
            Ellipse()
                .fill(shine)
                .frame(width: size * 0.66, height: size * 0.2)
                .offset(y: -size * 0.29)
                .opacity(0.42)
                .blendMode(.screen)
            Circle().strokeBorder(rim, lineWidth: 1.5)
            Circle()
                .fill(Color.white)
                .frame(width: size * 0.06, height: size * 0.06)
                .offset(x: -size * 0.2, y: -size * 0.16)
            Circle()
                .fill(Color.white.opacity(0.85))
                .frame(width: size * 0.035, height: size * 0.035)
                .offset(x: size * 0.16, y: size * 0.2)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The ask bar's mic: a dark glass sphere with an ice rim of light.
struct ChromeMicOrb: View {
    var size: CGFloat = 52

    var body: some View {
        let halo = RadialGradient(colors: [Color.chromeIce.opacity(0.32), Color.chromeIce.opacity(0.0)],
                                  center: .center, startRadius: size * 0.42, endRadius: size * 0.78)
        let glass = RadialGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.20), Color.black],
                                   center: UnitPoint(x: 0.4, y: 0.35), startRadius: 1, endRadius: size * 0.6)
        let rim = AngularGradient(gradient: Gradient(colors: [Color.chromeIce, Color.white.opacity(0.25),
                                                              Color.chromeIce.opacity(0.9), Color.white,
                                                              Color.chromeIce.opacity(0.4), Color.chromeIce]),
                                  center: .center)
        return ZStack {
            Circle().fill(halo).frame(width: size * 1.55, height: size * 1.55)
            Circle().fill(glass)
            Circle().strokeBorder(rim, lineWidth: 1.4)
            Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1).padding(4)
            Image(systemName: "mic")
                .font(.system(size: size * 0.38, weight: .light))
                .foregroundStyle(Color.chromeText)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Background: a looping HEVC video, else a still, else a black gradient. Tilt parallax ±10 pt.

struct ChromeBackground: View {
    var video: String = "home_bg"
    var paused = false
    var parallax: CGFloat = 10
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let url: URL? = ChromeAssets.video(video)
        let playing: Bool = scenePhase == .active && !paused
        let amount: CGFloat = reduceMotion ? 0 : parallax
        let name: String = video
        return GeometryReader { g in
            let pad: CGFloat = amount + 2
            let w: CGFloat = g.size.width + pad * 2
            let h: CGFloat = g.size.height + pad * 2
            ChromeParallax(amount: amount) {
                ZStack {
                    ChromeStill(name: name)
                    if let url {
                        ChromeVideoLayer(url: url, playing: playing)
                    }
                }
                .frame(width: w, height: h)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .background(Color.black)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Moves its content against the phone's tilt. Only this view watches Tilt, so its 60 Hz updates redraw nothing else.
private struct ChromeParallax<Content: View>: View {
    let amount: CGFloat
    @ViewBuilder let content: () -> Content
    @ObservedObject private var tilt = Tilt.shared
    @State private var started = false

    var body: some View {
        let dx: CGFloat = -tilt.value.width * amount
        let dy: CGFloat = -tilt.value.height * amount
        return content()
            .offset(x: dx, y: dy)
            .onAppear {
                guard amount > 0, !started else { return }
                started = true
                Tilt.shared.start()
            }
            .onDisappear {
                guard started else { return }
                started = false
                Tilt.shared.stop()
            }
    }
}

/// A bundled still (asset catalog or a loose jpg/png in the bundle), else the black gradient.
struct ChromeStill: View {
    let name: String

    var body: some View {
        // Color.clear takes exactly the offered size; the image fills it and is clipped (a bare scaledToFill image
        // would grow its parent past the screen)
        Color.clear
            .overlay {
                if let img = ChromeAssets.image(name) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    ChromeVoidBackdrop()
                }
            }
            .clipped()
    }
}

/// The last fallback: black with a faint ice glow where the hero sits and a hairline beam.
struct ChromeVoidBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.055), Color.black, Color(red: 0.012, green: 0.016, blue: 0.03)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.chromeIce.opacity(0.12), Color.chromeIce.opacity(0.0)],
                           center: UnitPoint(x: 0.5, y: 0.27), startRadius: 4, endRadius: 230)
            LinearGradient(colors: [Color.white.opacity(0.0), Color.white.opacity(0.26), Color.white.opacity(0.0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 1)
        }
    }
}

/// Bundle lookups, cached (a missing file is looked for once).
enum ChromeAssets {
    private static var images: [String: UIImage] = [:]
    private static var missing: Set<String> = []

    /// Shape-shifter put on another look: find every file again.
    static func forget() {
        images.removeAll()
        missing.removeAll()
    }

    static func video(_ name: String) -> URL? {
        if let u = ChromeSkin.file(name, ext: "mp4") { return u }        // ORBIT 3.0 #16: the worn look's loop
        for ext in ["mp4", "mov", "m4v"] {
            if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        }
        return nil
    }

    static func image(_ name: String) -> UIImage? {
        if let i = images[name] { return i }
        if missing.contains(name) { return nil }
        var found: UIImage? = ChromeSkin.file(name, ext: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
            ?? UIImage(named: name)
        if found == nil {
            for ext in ["jpg", "jpeg", "png", "heic"] {
                if let p = Bundle.main.path(forResource: name, ofType: ext), let i = UIImage(contentsOfFile: p) {
                    found = i
                    break
                }
            }
        }
        if let f = found {
            images[name] = f
        } else {
            missing.insert(name)
        }
        return found
    }
}

/// AVQueuePlayer + AVPlayerLooper in an AVPlayerLayer (aspect fill, muted, no audio-session change, lets the screen sleep).
struct ChromeVideoLayer: UIViewRepresentable {
    let url: URL
    var playing: Bool

    func makeUIView(context: Context) -> ChromeVideoView {
        let v = ChromeVideoView()
        v.load(url)
        v.setPlaying(playing)
        return v
    }

    func updateUIView(_ v: ChromeVideoView, context: Context) {
        if v.url != url { v.load(url) }
        v.setPlaying(playing)
    }

    static func dismantleUIView(_ v: ChromeVideoView, coordinator: ()) {
        v.teardown()
    }
}

final class ChromeVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    private(set) var url: URL?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var readyWatch: NSKeyValueObservation?
    private var playing = false

    func load(_ u: URL) {
        teardown()
        url = u
        backgroundColor = .clear
        isUserInteractionEnabled = false
        alpha = 0                                  // the still underneath shows until the first frame is ready
        let item = AVPlayerItem(url: u)
        let q = AVQueuePlayer()
        q.isMuted = true
        q.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: q, templateItem: item)
        player = q
        guard let pl = layer as? AVPlayerLayer else { return }
        pl.videoGravity = .resizeAspectFill
        pl.player = q
        readyWatch = pl.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] l, _ in
            guard l.isReadyForDisplay else { return }
            Task { @MainActor in self?.reveal() }
        }
    }

    /// The first frame is ready: fade the video in over the still.
    private func reveal() {
        guard alpha < 1 else { return }
        UIView.animate(withDuration: 0.45) { self.alpha = 1 }
    }

    func setPlaying(_ on: Bool) {
        guard on != playing else { return }
        playing = on
        if on {
            player?.play()
        } else {
            player?.pause()
        }
    }

    func teardown() {
        readyWatch?.invalidate()
        readyWatch = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        (layer as? AVPlayerLayer)?.player = nil
        player = nil
        playing = false
    }
}
