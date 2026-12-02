import SwiftUI
import WidgetKit

// ORBIT 2.0 "obsidian chrome" for the Home Screen, Lock Screen and Live Activities: true black, chrome silver and
// ice light (the holo names stay so every view follows), a crystal orb in orbital rings, a light beam, star dust,
// drawn with plain SwiftUI gradients so it is crisp at every size. Money stays gold.
// The extension can't see the app's code (Orbit/App/Holo), so the palette is redefined here (same values).

enum OrbitWidgetPalette {
    static let ink = Color(red: 0.0, green: 0.0, blue: 0.004)           // true black
    static let deep = Color(red: 0.030, green: 0.032, blue: 0.040)      // graphite (panel floor)
    static let blue = Color(red: 0.62, green: 0.78, blue: 1.0)          // ice blue (accent)
    static let violet = Color(red: 0.80, green: 0.85, blue: 0.95)       // chrome silver-ice (main tint)
    static let lilac = Color(red: 0.90, green: 0.93, blue: 1.0)         // soft white highlight
    static let ice = Color(red: 0.86, green: 0.92, blue: 1.0)           // white-blue light (text)
    static let magenta = Color(red: 0.70, green: 0.80, blue: 1.0)       // accent spark (ice)
    static let gold = Color(red: 0.851, green: 0.722, blue: 0.478)      // money only
    static let hot = Color(red: 1.0, green: 0.28, blue: 0.42)           // hot lead (same as the app's orbitHot)
    // older names, kept so nothing breaks: now holo hues
    static let ocean = blue
    static let sky = ice
    static let cyan = blue
    static let cream = ice
    static let warm = magenta

    /// The thin glass rim: white where light catches the top-left and bottom-right, almost gone along the sides.
    static let rim = LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.14), Color.white.opacity(0.06),
                                             Color.white.opacity(0.45)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)

    /// White-to-silver title light.
    static let title = LinearGradient(colors: [Color.white, Color(red: 0.86, green: 0.9, blue: 1.0),
                                               Color(red: 0.66, green: 0.72, blue: 0.84)], startPoint: .top, endPoint: .bottom)
}

/// The deep links ORBIT's router understands (same contract as the app).
enum OrbitWidgetLinks {
    static let powerHour = URL(string: "orbit://powerhour")!
    static let walkIn = URL(string: "orbit://walkin")!
    static let here = URL(string: "orbit://here")!
}

/// One fixed point of art: position (unit or size-relative), radius and opacity.
struct OrbitWidgetDot {
    let x: CGFloat
    let y: CGFloat
    let r: CGFloat
    let a: Double
}

enum OrbitWidgetArt {
    /// Star dust in unit coordinates of the widget (r in points).
    static let stars: [OrbitWidgetDot] = [
        OrbitWidgetDot(x: 0.5, y: 0.35, r: 1.0, a: 0.37),
        OrbitWidgetDot(x: 0.27, y: 0.65, r: 1.3, a: 0.49),
        OrbitWidgetDot(x: 0.73, y: 0.14, r: 1.0, a: 0.61),
        OrbitWidgetDot(x: 0.15, y: 0.45, r: 1.7, a: 0.73),
        OrbitWidgetDot(x: 0.62, y: 0.76, r: 0.8, a: 0.27),
        OrbitWidgetDot(x: 0.38, y: 0.24, r: 0.8, a: 0.39),
        OrbitWidgetDot(x: 0.85, y: 0.55, r: 1.0, a: 0.51),
        OrbitWidgetDot(x: 0.09, y: 0.86, r: 1.3, a: 0.63),
        OrbitWidgetDot(x: 0.56, y: 0.07, r: 1.0, a: 0.75),
        OrbitWidgetDot(x: 0.32, y: 0.38, r: 1.7, a: 0.3),
        OrbitWidgetDot(x: 0.79, y: 0.69, r: 0.8, a: 0.42),
        OrbitWidgetDot(x: 0.21, y: 0.18, r: 0.8, a: 0.54),
        OrbitWidgetDot(x: 0.68, y: 0.48, r: 1.0, a: 0.66),
        OrbitWidgetDot(x: 0.44, y: 0.79, r: 1.3, a: 0.78),
        OrbitWidgetDot(x: 0.91, y: 0.28, r: 1.0, a: 0.32),
        OrbitWidgetDot(x: 0.06, y: 0.59, r: 1.7, a: 0.44),
        OrbitWidgetDot(x: 0.53, y: 0.89, r: 0.8, a: 0.56),
        OrbitWidgetDot(x: 0.29, y: 0.11, r: 0.8, a: 0.68),
        OrbitWidgetDot(x: 0.76, y: 0.41, r: 1.0, a: 0.8),
        OrbitWidgetDot(x: 0.18, y: 0.72, r: 1.3, a: 0.35),
        OrbitWidgetDot(x: 0.65, y: 0.21, r: 1.0, a: 0.47),
        OrbitWidgetDot(x: 0.41, y: 0.52, r: 1.7, a: 0.59),
        OrbitWidgetDot(x: 0.88, y: 0.82, r: 0.8, a: 0.71),
        OrbitWidgetDot(x: 0.12, y: 0.31, r: 0.8, a: 0.83),
        OrbitWidgetDot(x: 0.59, y: 0.62, r: 1.0, a: 0.25),
        OrbitWidgetDot(x: 0.35, y: 0.93, r: 1.3, a: 0.37),
        OrbitWidgetDot(x: 0.82, y: 0.05, r: 1.0, a: 0.49),
        OrbitWidgetDot(x: 0.24, y: 0.36, r: 1.7, a: 0.61),
        OrbitWidgetDot(x: 0.71, y: 0.66, r: 0.8, a: 0.73),
        OrbitWidgetDot(x: 0.47, y: 0.15, r: 0.8, a: 0.28)
    ]

    /// Radar blips: offsets from the centre and radius, as fractions of the radar's diameter.
    static let blips: [OrbitWidgetDot] = [
        OrbitWidgetDot(x: 0.17, y: -0.21, r: 0.10, a: 1),
        OrbitWidgetDot(x: -0.25, y: -0.07, r: 0.10, a: 1),
        OrbitWidgetDot(x: 0.27, y: 0.15, r: 0.10, a: 1),
        OrbitWidgetDot(x: -0.09, y: 0.27, r: 0.10, a: 1),
        OrbitWidgetDot(x: 0.06, y: 0.09, r: 0.10, a: 1),
        OrbitWidgetDot(x: -0.29, y: 0.21, r: 0.10, a: 1)
    ]
}

// MARK: - Space

/// The holo void: night-to-void gradient, a violet nebula behind the orb, an electric-blue glow low on the other
/// side, a thin light beam through the orb and fixed star dust.
struct OrbitWidgetSpace: View {
    let glow: UnitPoint

    var body: some View {
        ZStack {
            LinearGradient(colors: [OrbitWidgetPalette.deep, OrbitWidgetPalette.ink], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [OrbitWidgetPalette.violet.opacity(0.34), OrbitWidgetPalette.violet.opacity(0)],
                           center: glow, startRadius: 4, endRadius: 190)
            RadialGradient(colors: [OrbitWidgetPalette.blue.opacity(0.18), OrbitWidgetPalette.blue.opacity(0)],
                           center: .bottomLeading, startRadius: 2, endRadius: 170)
            GeometryReader { g in
                OrbitWidgetBeam()
                    .frame(width: 70, height: g.size.height)
                    .position(x: g.size.width * glow.x, y: g.size.height / 2)
                ForEach(0..<OrbitWidgetArt.stars.count, id: \.self) { i in
                    OrbitWidgetStar(dot: OrbitWidgetArt.stars[i])
                        .position(x: g.size.width * OrbitWidgetArt.stars[i].x,
                                  y: g.size.height * OrbitWidgetArt.stars[i].y)
                }
            }
        }
    }
}

/// A thin vertical shaft of ice light with a soft violet halo (mood board: the beam through the core).
struct OrbitWidgetBeam: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(LinearGradient(colors: [OrbitWidgetPalette.violet.opacity(0), OrbitWidgetPalette.violet.opacity(0.26),
                                              OrbitWidgetPalette.violet.opacity(0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 44)
                .blur(radius: 14)
            Rectangle()
                .fill(LinearGradient(colors: [OrbitWidgetPalette.ice.opacity(0), OrbitWidgetPalette.ice.opacity(0.65),
                                              OrbitWidgetPalette.ice.opacity(0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 1)
        }
    }
}

struct OrbitWidgetStar: View {
    let dot: OrbitWidgetDot

    var body: some View {
        Circle()
            .fill(OrbitWidgetPalette.ice.opacity(dot.a))
            .frame(width: dot.r, height: dot.r)
    }
}

/// A tiny tracked HUD readout for the backdrop (mood board: the small monospaced labels on the glass).
struct OrbitWidgetEquation: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
            .tracking(1.6)
            .foregroundStyle(OrbitWidgetPalette.lilac.opacity(0.7))
            .lineLimit(1)
    }
}

// MARK: - Crystal orb (ORBIT's mark)

/// ORBIT's mark: a violet/ice crystal orb inside an orbital ring (passing in front of and behind it), a small ice
/// moon riding the ring and a glowing pedestal under it. `size` is the orb's diameter.
struct OrbitWidgetPlanet: View {
    let size: CGFloat

    var body: some View {
        let halo = RadialGradient(colors: [OrbitWidgetPalette.violet.opacity(0.5), OrbitWidgetPalette.blue.opacity(0.14),
                                           Color.clear],
                                  center: .center, startRadius: size * 0.3, endRadius: size * 0.95)
        return ZStack {
            Circle()
                .fill(halo)
                .frame(width: size * 1.9, height: size * 1.9)
            OrbitWidgetPedestal(size: size)
                .offset(y: size * 0.56)
            OrbitWidgetRing(size: size, front: false)
            OrbitWidgetCrystal(size: size)
            OrbitWidgetRing(size: size, front: true)
            OrbitWidgetSatellite(size: size)
                .offset(x: size * 0.78, y: size * 0.05)
                .rotationEffect(.degrees(OrbitWidgetRing.tilt))
        }
        .frame(width: size * 1.7, height: size * 1.2)
    }
}

/// The crystal itself: dark glass lit from the top left, a violet-blue nebula inside, a faint holo lattice,
/// a bright fresnel rim and a specular highlight.
struct OrbitWidgetCrystal: View {
    let size: CGFloat

    var body: some View {
        let glassFill = RadialGradient(colors: [OrbitWidgetPalette.ice, OrbitWidgetPalette.lilac, OrbitWidgetPalette.violet,
                                                OrbitWidgetPalette.deep, OrbitWidgetPalette.ink],
                                       center: UnitPoint(x: 0.36, y: 0.3), startRadius: 0, endRadius: size * 0.8)
        let nebula = AngularGradient(colors: [OrbitWidgetPalette.violet.opacity(0), OrbitWidgetPalette.magenta.opacity(0.6),
                                              OrbitWidgetPalette.blue.opacity(0.65), OrbitWidgetPalette.violet.opacity(0)],
                                     center: .center)
        let shade = LinearGradient(colors: [Color.clear, Color.clear, OrbitWidgetPalette.ink.opacity(0.72)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
        let shine = LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0)],
                                   startPoint: .top, endPoint: .bottom)
        let core = RadialGradient(colors: [Color.white, OrbitWidgetPalette.ice.opacity(0.55), Color.clear],
                                  center: .center, startRadius: 0, endRadius: size * 0.17)
        return ZStack {
            Circle().fill(glassFill)
            Ellipse()
                .fill(nebula)
                .frame(width: size * 0.92, height: size * 0.44)
                .rotationEffect(.degrees(-24))
                .blur(radius: max(1, size * 0.06))
                .blendMode(.screen)
            OrbitWidgetGrid(size: size)
            Circle().fill(shade)
            Circle()
                .fill(core)
                .frame(width: size * 0.34, height: size * 0.34)
                .offset(x: size * 0.03, y: size * 0.04)
            Ellipse()
                .fill(shine)
                .frame(width: size * 0.38, height: size * 0.2)
                .rotationEffect(.degrees(-28))
                .offset(x: size * -0.16, y: size * -0.25)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle().strokeBorder(OrbitWidgetPalette.rim, lineWidth: max(0.8, size * 0.026))
        )
        .shadow(color: OrbitWidgetPalette.violet.opacity(0.75), radius: size * 0.14)
    }
}

/// A faint holo lattice inside the crystal (meridians and parallels, tilted a little).
struct OrbitWidgetGrid: View {
    let size: CGFloat

    var body: some View {
        let line = OrbitWidgetPalette.lilac
        return ZStack {
            Ellipse()
                .stroke(line.opacity(0.22), lineWidth: 0.5)
                .frame(width: size * 0.42, height: size)
            Ellipse()
                .stroke(line.opacity(0.15), lineWidth: 0.5)
                .frame(width: size * 0.82, height: size)
            Ellipse()
                .stroke(line.opacity(0.22), lineWidth: 0.5)
                .frame(width: size, height: size * 0.2)
            Ellipse()
                .stroke(line.opacity(0.14), lineWidth: 0.5)
                .frame(width: size * 0.84, height: size * 0.16)
                .offset(y: size * -0.3)
            Ellipse()
                .stroke(line.opacity(0.14), lineWidth: 0.5)
                .frame(width: size * 0.84, height: size * 0.16)
                .offset(y: size * 0.3)
        }
        .rotationEffect(.degrees(14))
    }
}

/// The glowing base under the orb: a blue light pool and two bright pedestal rings.
struct OrbitWidgetPedestal: View {
    let size: CGFloat

    var body: some View {
        let pool = RadialGradient(colors: [OrbitWidgetPalette.blue.opacity(0.7), OrbitWidgetPalette.blue.opacity(0)],
                                  center: .center, startRadius: 0, endRadius: size * 0.66)
        return ZStack {
            Ellipse()
                .fill(pool)
                .frame(width: size * 1.35, height: size * 0.3)
            Ellipse()
                .stroke(Color.white.opacity(0.6), lineWidth: max(0.6, size * 0.012))
                .frame(width: size * 0.78, height: size * 0.15)
            Ellipse()
                .stroke(OrbitWidgetPalette.lilac.opacity(0.45), lineWidth: max(0.5, size * 0.01))
                .frame(width: size * 1.12, height: size * 0.22)
        }
    }
}

/// Half of an elliptical orbit: `front` is the near (lower) half, drawn over the orb; the rest goes behind it.
struct OrbitWidgetHalfOrbit: Shape {
    let front: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let steps = 48
        let rx = rect.width / 2
        let ry = rect.height / 2
        let shift: Double = front ? 0 : Double.pi
        for i in 0...steps {
            let t: Double = Double.pi * Double(i) / Double(steps) + shift
            let pt = CGPoint(x: rect.midX + rx * CGFloat(cos(t)), y: rect.midY + ry * CGFloat(sin(t)))
            if i == 0 {
                p.move(to: pt)
            } else {
                p.addLine(to: pt)
            }
        }
        return p
    }
}

/// The orbital ring: ice light fading into violet, brighter on the near side.
struct OrbitWidgetRing: View {
    static let tilt: Double = -16

    let size: CGFloat
    let front: Bool

    var body: some View {
        let light = LinearGradient(colors: [OrbitWidgetPalette.violet.opacity(front ? 0.5 : 0.18),
                                            Color.white.opacity(front ? 0.95 : 0.3),
                                            OrbitWidgetPalette.lilac.opacity(front ? 0.85 : 0.25),
                                            OrbitWidgetPalette.violet.opacity(front ? 0.4 : 0.12)],
                                   startPoint: .leading, endPoint: .trailing)
        return OrbitWidgetHalfOrbit(front: front)
            .stroke(light, style: StrokeStyle(lineWidth: max(1, size * 0.026), lineCap: .round))
            .frame(width: size * 1.6, height: size * 0.44)
            .shadow(color: OrbitWidgetPalette.violet.opacity(front ? 0.9 : 0.3), radius: max(1, size * 0.05))
            .rotationEffect(.degrees(OrbitWidgetRing.tilt))
    }
}

/// The small ice moon riding the ring.
struct OrbitWidgetSatellite: View {
    let size: CGFloat

    private var core: CGFloat { max(3, size * 0.1) }

    var body: some View {
        let moon = RadialGradient(colors: [Color.white, OrbitWidgetPalette.ice, OrbitWidgetPalette.blue],
                                  center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: core * 0.7)
        return Circle()
            .fill(moon)
            .frame(width: core, height: core)
            .shadow(color: OrbitWidgetPalette.ice, radius: core * 0.8)
    }
}

/// One-colour version of the mark for the Lock Screen (the system tints it): a crystal orb with a highlight in
/// its ring, and the moon accented.
struct OrbitWidgetGlyph: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            OrbitWidgetHalfOrbit(front: false)
                .stroke(Color.white.opacity(0.45), lineWidth: max(1, size * 0.03))
                .frame(width: size, height: size * 0.3)
                .rotationEffect(.degrees(-20))
            Circle()
                .fill(RadialGradient(colors: [Color.white, Color.white.opacity(0.55), Color.white.opacity(0.2)],
                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.32))
                .frame(width: size * 0.5, height: size * 0.5)
            Circle()
                .strokeBorder(Color.white, lineWidth: max(0.8, size * 0.02))
                .frame(width: size * 0.5, height: size * 0.5)
            OrbitWidgetHalfOrbit(front: true)
                .stroke(Color.white, lineWidth: max(1.2, size * 0.045))
                .frame(width: size, height: size * 0.3)
                .rotationEffect(.degrees(-20))
            Circle()
                .frame(width: size * 0.13, height: size * 0.13)
                .offset(x: size * 0.47, y: size * 0.05)
                .rotationEffect(.degrees(-20))
                .widgetAccentable()
        }
        .frame(width: size, height: size * 0.62)
    }
}

// MARK: - Radar (Walk-in)

/// Walk-in radar in holo glass: range rings, a violet-blue sweep, blips (the first `hot` light up) and you as an ice
/// crystal at the centre.
struct OrbitWidgetRadar: View {
    let size: CGFloat
    let hot: Int

    var body: some View {
        let sweep = AngularGradient(gradient: Gradient(colors: [OrbitWidgetPalette.blue.opacity(0),
                                                                OrbitWidgetPalette.violet.opacity(0),
                                                                OrbitWidgetPalette.lilac.opacity(0.55)]),
                                    center: .center, startAngle: .degrees(0), endAngle: .degrees(360))
        let you = RadialGradient(colors: [Color.white, OrbitWidgetPalette.ice, OrbitWidgetPalette.blue],
                                 center: .center, startRadius: 0, endRadius: size * 0.06)
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [OrbitWidgetPalette.violet.opacity(0.18), OrbitWidgetPalette.deep.opacity(0.4)],
                                     center: .center, startRadius: 0, endRadius: size * 0.5))
            Circle()
                .fill(sweep)
                .rotationEffect(.degrees(-60))
            Circle()
                .strokeBorder(OrbitWidgetPalette.rim, lineWidth: 1)
            Circle()
                .stroke(OrbitWidgetPalette.lilac.opacity(0.3), lineWidth: 0.7)
                .frame(width: size * 0.64, height: size * 0.64)
            Circle()
                .stroke(OrbitWidgetPalette.lilac.opacity(0.2), lineWidth: 0.6)
                .frame(width: size * 0.3, height: size * 0.3)
            ForEach(0..<OrbitWidgetArt.blips.count, id: \.self) { i in
                OrbitWidgetBlip(dot: OrbitWidgetArt.blips[i], size: size, lit: i < hot)
            }
            Circle()
                .fill(you)
                .frame(width: size * 0.11, height: size * 0.11)
                .shadow(color: OrbitWidgetPalette.ice, radius: 3)
        }
        .frame(width: size, height: size)
    }
}

struct OrbitWidgetBlip: View {
    let dot: OrbitWidgetDot
    let size: CGFloat
    let lit: Bool

    var body: some View {
        Circle()
            .fill(lit ? OrbitWidgetPalette.hot : OrbitWidgetPalette.lilac.opacity(0.4))
            .frame(width: size * dot.r, height: size * dot.r)
            .shadow(color: lit ? OrbitWidgetPalette.hot : Color.clear, radius: 3)
            .offset(x: size * dot.x, y: size * dot.y)
    }
}
