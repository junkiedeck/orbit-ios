import QuartzCore
import SwiftUI
import UIKit

// ORBIT LENS overlay (2026-11-29, ORBIT 2.0 "obsidian chrome"): the only views that observe the analyzer (and the air
// cursor). Objects are thin white corner brackets with a small dark-glass label chip; the lock is brighter ice
// brackets that breathe around the object, a turning tick ring and a "LOCKED" chip; hand, body and face are hairline
// ice skeletons with small nodes. All of it is one Canvas inside a TimelineView, gliding between analysis passes at
// display rate. Everything else here is light decoration over the live feed (beam, reticle, level, scan, focus).

struct LensOverlay: View {
    @ObservedObject var analyzer: LensAnalyzer
    @ObservedObject var air: LensAir
    let tool: LensTool
    let registry: LensHitRegistry
    let onScanLock: () -> Void

    var body: some View {
        let f = analyzer.frame
        let c = air.cursor
        let showHand = tool == .air
        let idle = f.isEmpty && !(showHand && (c.seen || c.lostAt != nil || c.hand))
        GeometryReader { g in
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: idle)) { _ in
                    Canvas { ctx, size in
                        let now: Double = CACurrentMediaTime()
                        let m = LensMapper(view: size, image: f.imageSize, flipX: f.flipX)
                        LensDraw.boxes(&ctx, f, m, now: now, bounds: size)
                        if let l = f.lock { LensDraw.lock(&ctx, l, m, now: now, bounds: size) }
                        if !f.body.isEmpty { LensDraw.body(&ctx, f.body, m) }
                        if !f.face.isEmpty { LensDraw.face(&ctx, f.face, m) }
                        if showHand && !f.hand.isEmpty { LensDraw.hand(&ctx, f.hand, m, now: now) }
                        if showHand { LensDraw.cursor(&ctx, c, now: now, bounds: size) }
                    }
                }
                .allowsHitTesting(false)
                if let l = f.lock, l.lostAt == nil, tool == .scan || tool == .objects || tool == .air {
                    lockChip(l, LensMapper(view: g.size, image: f.imageSize, flipX: f.flipX), g.size)
                }
            }
        }
    }

    /// "Scan this cup": a glass capsule under the locked object.
    private func lockChip(_ l: LensLock, _ m: LensMapper, _ size: CGSize) -> some View {
        let r = m.rect(l.to)
        let x: CGFloat = max(96, min(size.width - 96, r.midX))
        let y: CGFloat = max(120, min(size.height - 300, r.maxY + 30))
        return Button(action: onScanLock) {
            HStack(spacing: 7) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                Text("Scan this " + l.label)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.chromeText2)
            }
            .padding(.horizontal, 15)
            .frame(height: 38)
            .chromeGlassCapsule()
            .padding(.vertical, 3)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ChromePress())
        .lensAirTarget("lock.scan", registry, z: 3)
        .position(x: x, y: y)
        .accessibilityLabel("Scan the locked " + l.label)
    }
}

// MARK: - Drawing

enum LensDraw {
    static func brackets(_ r: CGRect, len: CGFloat) -> Path {
        var p = Path()
        let l: CGFloat = min(len, r.width * 0.35, r.height * 0.35)
        p.move(to: CGPoint(x: r.minX, y: r.minY + l))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }

    /// A crisp hairline over a faint dark under-stroke, so it reads on bright and dark scenes alike (no blur, no shadow).
    static func line(_ ctx: inout GraphicsContext, _ path: Path, _ color: Color, width: CGFloat, alpha: Double) {
        ctx.stroke(path, with: .color(Color.black.opacity(0.26 * alpha)),
                   style: StrokeStyle(lineWidth: width + 1.6, lineCap: .round, lineJoin: .round))
        ctx.stroke(path, with: .color(color.opacity(0.95 * alpha)),
                   style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    /// A small dark-glass chip: "CUP" in white and "92%" in the accent, its bottom-left at `p` (kept on screen).
    static func chip(_ ctx: inout GraphicsContext, _ text: String, value: String, at p: CGPoint, accent: Color,
                     alpha: Double, bounds: CGSize) {
        let main = ctx.resolve(Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .tracking(0.9)
            .foregroundStyle(Color.white.opacity(0.95 * alpha)))
        let side = ctx.resolve(Text(value)
            .font(.system(size: 9.5, weight: .regular))
            .tracking(0.4)
            .foregroundStyle(accent.opacity(alpha)))
        let limit = CGSize(width: 220, height: 24)
        let ms: CGSize = main.measure(in: limit)
        let vs: CGSize = value.isEmpty ? .zero : side.measure(in: limit)
        let gap: CGFloat = value.isEmpty ? 0 : 6
        let h: CGFloat = max(ms.height, vs.height) + 8
        let w: CGFloat = ms.width + gap + vs.width + 16
        var x: CGFloat = p.x
        var y: CGFloat = p.y - h - 5
        x = max(4, min(bounds.width - w - 4, x))
        if y < 4 { y = p.y + 5 }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let shape = Path(roundedRect: rect, cornerRadius: h / 2)
        ctx.fill(shape, with: .color(Color.black.opacity(0.58 * alpha)))
        let sheen = Gradient(colors: [Color.white.opacity(0.10 * alpha), Color.white.opacity(0.0)])
        ctx.fill(shape, with: .linearGradient(sheen, startPoint: CGPoint(x: rect.midX, y: rect.minY),
                                              endPoint: CGPoint(x: rect.midX, y: rect.midY)))
        let rim = Gradient(stops: [
            Gradient.Stop(color: Color.white.opacity(0.7 * alpha), location: 0),
            Gradient.Stop(color: Color.white.opacity(0.08 * alpha), location: 0.4),
            Gradient.Stop(color: Color.white.opacity(0.4 * alpha), location: 1),
        ])
        ctx.stroke(shape, with: .linearGradient(rim, startPoint: CGPoint(x: rect.minX, y: rect.minY),
                                                endPoint: CGPoint(x: rect.maxX, y: rect.maxY)), lineWidth: 0.7)
        ctx.draw(main, at: CGPoint(x: rect.minX + 8, y: rect.midY), anchor: .leading)
        if !value.isEmpty {
            ctx.draw(side, at: CGPoint(x: rect.minX + 8 + ms.width + gap, y: rect.midY), anchor: .leading)
        }
    }

    /// Detected objects: thin corner brackets (white when the detector is sure, ice when it isn't) and a label chip.
    static func boxes(_ ctx: inout GraphicsContext, _ f: LensFrame, _ m: LensMapper, now: Double, bounds: CGSize) {
        let lockedID: Int? = f.lock?.boxID
        for b in f.boxes {
            if b.id == lockedID { continue }
            let r = m.rect(b.rect(at: now))
            guard r.width > 6, r.height > 6 else { continue }
            let born: Double = LensGeo.clamp01((now - b.updated + 0.11) / 0.25)
            let alpha: Double = max(0.35, born)
            let sure: Bool = b.conf >= 0.6
            let tone: Color = sure ? Color.white : Color.chromeIce
            let side: CGFloat = min(r.width, r.height)
            let len: CGFloat = max(8, min(18, side * 0.22))
            line(&ctx, brackets(r, len: len), tone, width: sure ? 1.2 : 1.0, alpha: alpha * (sure ? 1.0 : 0.75))
            let pct = Int((b.conf * 100).rounded())
            chip(&ctx, b.label.uppercased(), value: "\(pct)%", at: CGPoint(x: r.minX, y: r.minY), accent: .chromeIce,
                 alpha: alpha, bounds: bounds)
        }
    }

    /// The selected object: ice corners converge from a wider frame and breathe, fine white corners hug the object, a
    /// tick ring turns at its centre, "LOCKED · CUP".
    static func lock(_ ctx: inout GraphicsContext, _ l: LensLock, _ m: LensMapper, now: Double, bounds: CGSize) {
        let r = m.rect(l.rect(at: now))
        guard r.width > 4, r.height > 4 else { return }
        let age: Double = now - l.started
        let k: Double = LensGeo.ease(age / 0.35)
        let breathe: Double = 0.5 + 0.5 * sin(age * 3.2)
        let grow: CGFloat = CGFloat(1 - k) * 28 + 4 + CGFloat(breathe) * 3
        let shown = r.insetBy(dx: -grow, dy: -grow)
        let fade: Double
        if let lost = l.lostAt {
            fade = 1 - LensGeo.clamp01((now - lost) / 0.5)
        } else {
            fade = l.shaky ? 0.55 : 1
        }
        let isLost: Bool = l.lostAt != nil
        let accent: Color = isLost ? Color.chromeWarm : Color.chromeIce
        let outer = brackets(shown, len: 22)
        ctx.stroke(outer, with: .color(accent.opacity(0.2 * fade)),
                   style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        line(&ctx, outer, accent, width: 1.6, alpha: fade)
        line(&ctx, brackets(r, len: 9), Color.white, width: 0.8, alpha: fade * 0.7)
        let d: CGFloat = max(22, min(56, min(r.width, r.height) * 0.42))
        let center = CGPoint(x: r.midX, y: r.midY)
        tickRing(&ctx, center: center, radius: d / 2, angle: now * 0.9, color: accent, alpha: 0.8 * fade)
        let dot = Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))
        ctx.fill(dot, with: .color(Color.white.opacity(0.95 * fade)))
        let word: String = isLost ? "LOST" : (l.shaky ? "HOLDING" : "LOCKED")
        chip(&ctx, word, value: l.label.uppercased(), at: CGPoint(x: shown.minX, y: shown.minY), accent: accent,
             alpha: fade, bounds: bounds)
    }

    /// A ring of 24 fine ticks (every sixth longer) turned to `angle` radians, inside a hairline circle.
    static func tickRing(_ ctx: inout GraphicsContext, center c: CGPoint, radius: CGFloat, angle: Double, color: Color,
                         alpha: Double) {
        var ticks = Path()
        let n: Int = 24
        for i in 0..<n {
            let a: Double = angle + Double(i) / Double(n) * 2 * Double.pi
            let major: Bool = i % 6 == 0
            let inner: CGFloat = radius - (major ? 5 : 2.5)
            let ca: CGFloat = CGFloat(cos(a))
            let sa: CGFloat = CGFloat(sin(a))
            ticks.move(to: CGPoint(x: c.x + ca * inner, y: c.y + sa * inner))
            ticks.addLine(to: CGPoint(x: c.x + ca * radius, y: c.y + sa * radius))
        }
        ctx.stroke(ticks, with: .color(color.opacity(alpha)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        let ringR: CGFloat = radius + 3
        let ring = Path(ellipseIn: CGRect(x: c.x - ringR, y: c.y - ringR, width: ringR * 2, height: ringR * 2))
        ctx.stroke(ring, with: .color(Color.white.opacity(0.28 * alpha)), lineWidth: 0.6)
    }

    /// The hand, as a hairline ice wireframe: small ice joints, white fingertips with a breathing ring.
    static func hand(_ ctx: inout GraphicsContext, _ joints: [CGPoint?], _ m: LensMapper, now: Double) {
        guard joints.count == LensSkeleton.handOrder.count else { return }
        let pts: [CGPoint?] = joints.map { j -> CGPoint? in
            guard let j else { return nil }
            return m.point(j)
        }
        var bones = Path()
        for (a, b) in LensSkeleton.handBones {
            guard let p = pts[a], let q = pts[b] else { continue }
            bones.move(to: p)
            bones.addLine(to: q)
        }
        ctx.stroke(bones, with: .color(Color.chromeIce.opacity(0.16)),
                   style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        ctx.stroke(bones, with: .color(Color.chromeIce.opacity(0.92)),
                   style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        let pulse: CGFloat = CGFloat(0.5 + 0.5 * sin(now * 4))
        var nodes = Path()
        var tips = Path()
        var halos = Path()
        for (i, p) in pts.enumerated() {
            guard let p else { continue }
            if LensSkeleton.tips.contains(i) {
                tips.addEllipse(in: CGRect(x: p.x - 2.6, y: p.y - 2.6, width: 5.2, height: 5.2))
                let h: CGFloat = 6 + pulse * 2
                halos.addEllipse(in: CGRect(x: p.x - h, y: p.y - h, width: h * 2, height: h * 2))
            } else {
                nodes.addEllipse(in: CGRect(x: p.x - 1.7, y: p.y - 1.7, width: 3.4, height: 3.4))
            }
        }
        ctx.stroke(halos, with: .color(Color.chromeIce.opacity(0.5)), lineWidth: 0.7)
        ctx.fill(nodes, with: .color(Color.chromeIce))
        ctx.fill(tips, with: .color(Color.white))
    }

    /// The body: hairline ice bones, small white joints in thin ice rings.
    static func body(_ ctx: inout GraphicsContext, _ joints: [CGPoint?], _ m: LensMapper) {
        guard joints.count == LensSkeleton.bodyOrder.count else { return }
        let pts: [CGPoint?] = joints.map { j -> CGPoint? in
            guard let j else { return nil }
            return m.point(j)
        }
        var bones = Path()
        for (a, b) in LensSkeleton.bodyBones {
            guard let p = pts[a], let q = pts[b] else { continue }
            bones.move(to: p)
            bones.addLine(to: q)
        }
        ctx.stroke(bones, with: .color(Color.chromeIce.opacity(0.16)),
                   style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        ctx.stroke(bones, with: .color(Color.chromeIce.opacity(0.9)),
                   style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
        var nodes = Path()
        var rings = Path()
        for p in pts {
            guard let p else { continue }
            nodes.addEllipse(in: CGRect(x: p.x - 2.4, y: p.y - 2.4, width: 4.8, height: 4.8))
            rings.addEllipse(in: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11))
        }
        ctx.stroke(rings, with: .color(Color.chromeIce.opacity(0.4)), lineWidth: 0.7)
        ctx.fill(nodes, with: .color(Color.white))
    }

    /// The face: a fine ice mesh with pin-point nodes.
    static func face(_ ctx: inout GraphicsContext, _ lines: [[CGPoint]], _ m: LensMapper) {
        var mesh = Path()
        var dots = Path()
        for line in lines {
            let pts: [CGPoint] = line.map { m.point($0) }
            guard let first = pts.first else { continue }
            mesh.move(to: first)
            for p in pts.dropFirst() { mesh.addLine(to: p) }
            for p in pts { dots.addEllipse(in: CGRect(x: p.x - 0.9, y: p.y - 0.9, width: 1.8, height: 1.8)) }
        }
        ctx.stroke(mesh, with: .color(Color.chromeIce.opacity(0.14)),
                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        ctx.stroke(mesh, with: .color(Color.chromeIce.opacity(0.7)),
                   style: StrokeStyle(lineWidth: 0.6, lineCap: .round, lineJoin: .round))
        ctx.fill(dots, with: .color(Color.white.opacity(0.85)))
    }

    /// The fingertip ring: fills as a gesture is recognized, contracts when one is accepted.
    static func cursor(_ ctx: inout GraphicsContext, _ c: LensCursor, now: Double, bounds: CGSize) {
        let a: Double = c.alpha(at: now)
        guard a > 0.01 else { return }
        let p = c.point(at: now)
        let since: Double = now - c.acceptedAt
        let squeeze: CGFloat = since < 0.3 ? CGFloat(0.65 + 0.35 * (since / 0.3)) : 1
        let r: CGFloat = 20 * squeeze
        let ringRect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        let accepted = since < 0.6
        let accent: Color = accepted ? Color.chromeOnline : (c.kind == .fist ? Color.chromeWarm : Color.chromeIce)
        ctx.stroke(Path(ellipseIn: ringRect), with: .color(Color.black.opacity(0.25 * a)), lineWidth: 2.4)
        ctx.stroke(Path(ellipseIn: ringRect), with: .color(Color.white.opacity(0.45 * a)), lineWidth: 0.8)
        if c.fill > 0.02 {
            var arc = Path()
            arc.addArc(center: p, radius: r, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * c.fill),
                       clockwise: false)
            ctx.stroke(arc, with: .color(accent.opacity(0.22 * a)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            ctx.stroke(arc, with: .color(accent.opacity(a)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Color.white.opacity(a)))
        chip(&ctx, c.status(at: now), value: "", at: CGPoint(x: p.x + r + 6, y: p.y + 8), accent: accent, alpha: a,
             bounds: bounds)
    }
}

// MARK: - Shapes

/// Four L-shaped corners on the edges of the rect. `progress` 0...1 grows the arms out of the corners (the draw-in).
struct LensCornerShape: Shape {
    var arm: CGFloat
    var progress: CGFloat = 1

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(arm, progress) }
        set {
            arm = newValue.first
            progress = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let k: CGFloat = max(0, min(1, progress))
        let l: CGFloat = min(arm, rect.width * 0.45, rect.height * 0.45) * k
        var p = Path()
        guard l > 0.1 else { return p }
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

/// A dial of fine radial ticks around the rect's inscribed circle; every `majorEvery`-th tick is longer.
struct LensTickShape: Shape {
    var count: Int = 72
    var majorEvery: Int = 6
    var length: CGFloat = 3.5
    var majorLength: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer: CGFloat = min(rect.width, rect.height) / 2
        let n: Int = max(4, count)
        for i in 0..<n {
            let a: Double = Double(i) / Double(n) * 2 * Double.pi - Double.pi / 2
            let major: Bool = majorEvery > 0 && i % majorEvery == 0
            let inner: CGFloat = outer - (major ? majorLength : length)
            let ca: CGFloat = CGFloat(cos(a))
            let sa: CGFloat = CGFloat(sin(a))
            p.move(to: CGPoint(x: c.x + ca * inner, y: c.y + sa * inner))
            p.addLine(to: CGPoint(x: c.x + ca * outer, y: c.y + sa * outer))
        }
        return p
    }
}

// MARK: - Decoration

/// The vertical light beam through the centre (the Home mockup's beam), a hairline that parts around the crosshair.
struct LensBeamLine: View {
    var body: some View {
        let beam = LinearGradient(stops: [
            Gradient.Stop(color: Color.white.opacity(0.0), location: 0),
            Gradient.Stop(color: Color.white.opacity(0.14), location: 0.28),
            Gradient.Stop(color: Color.white.opacity(0.34), location: 0.44),
            Gradient.Stop(color: Color.white.opacity(0.0), location: 0.468),
            Gradient.Stop(color: Color.white.opacity(0.0), location: 0.532),
            Gradient.Stop(color: Color.white.opacity(0.34), location: 0.56),
            Gradient.Stop(color: Color.white.opacity(0.14), location: 0.72),
            Gradient.Stop(color: Color.white.opacity(0.0), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        let haze = LinearGradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.05),
                                           Color.chromeIce.opacity(0.0)],
                                  startPoint: .leading, endPoint: .trailing)
        return ZStack {
            Rectangle().fill(haze).frame(width: 36)
            Rectangle().fill(beam).frame(width: 0.75)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The centre reticle: thin corner brackets, a fine crosshair and a slowly turning tick dial. Locked or while Rose is
/// working it tightens and lights up in ice; an inner pair of arcs spins. It assembles itself when the Lens opens
/// (corners draw in, the dial spins up into place).
struct LensReticle: View {
    let tight: Bool
    var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var booted = false

    var body: some View {
        let lit: Bool = tight || busy
        let side: CGFloat = lit ? 172 : 214
        let cornerTone: Color = lit ? Color.chromeIce : Color.white.opacity(0.78)
        return ZStack {
            LensCornerShape(arm: lit ? 18 : 24, progress: booted ? 1 : 0)
                .stroke(Color.black.opacity(0.22), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .frame(width: side, height: side)
            LensCornerShape(arm: lit ? 18 : 24, progress: booted ? 1 : 0)
                .stroke(cornerTone, style: StrokeStyle(lineWidth: lit ? 1.3 : 1, lineCap: .round))
                .frame(width: side, height: side)
            LensReticleDial(lit: lit, spinning: !reduceMotion)
                .frame(width: 112, height: 112)
                .scaleEffect(lit ? 0.78 : 1)
                .rotationEffect(.degrees(booted || reduceMotion ? 0 : -120))
                .scaleEffect(booted ? 1 : 0.6)
                .opacity(booted ? 1 : 0)
            LensCrosshair(lit: lit)
        }
        .frame(width: 220, height: 220)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.72), value: lit)
        .onAppear {
            guard !booted else { return }
            if reduceMotion {
                booted = true
            } else {
                withAnimation(.spring(response: 0.62, dampingFraction: 0.78).delay(0.12)) { booted = true }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The dial: a hairline circle, 72 fine ticks turning slowly, and (lit) two ice arcs spinning the other way.
private struct LensReticleDial: View {
    let lit: Bool
    let spinning: Bool

    var body: some View {
        let tickTone: Color = lit ? Color.chromeIce.opacity(0.85) : Color.white.opacity(0.42)
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(lit ? 0.3 : 0.16), lineWidth: 0.6)
                .padding(10)
            LensSpinning(period: 48, clockwise: true, on: spinning) {
                LensTickShape(count: 72, majorEvery: 6, length: 3, majorLength: 7)
                    .stroke(tickTone, style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
            }
            if lit {
                LensSpinning(period: 2.6, clockwise: false, on: spinning) {
                    ZStack {
                        Circle()
                            .trim(from: 0.02, to: 0.2)
                            .stroke(Color.chromeIce, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                        Circle()
                            .trim(from: 0.52, to: 0.7)
                            .stroke(Color.chromeIce, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    }
                    .padding(17)
                }
                .transition(.opacity)
            }
        }
    }
}

/// Turns its content forever (one repeatForever rotation: SwiftUI interpolates it, no body runs per frame).
struct LensSpinning<Content: View>: View {
    let period: Double
    var clockwise = true
    var on = true
    @ViewBuilder let content: () -> Content
    @State private var spin = false

    var body: some View {
        let turn: Double = clockwise ? 360 : -360
        return content()
            .rotationEffect(.degrees(spin ? turn : 0))
            .onAppear {
                guard on, !spin else { return }
                DispatchQueue.main.async {
                    withAnimation(.linear(duration: period).repeatForever(autoreverses: false)) { spin = true }
                }
            }
    }
}

/// A fine crosshair with an open centre and a pin-point dot.
private struct LensCrosshair: View {
    let lit: Bool

    var body: some View {
        let tone: Color = lit ? Color.chromeIce : Color.white.opacity(0.85)
        return ZStack {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(tone)
                    .frame(width: 0.9, height: 8)
                    .offset(y: -10)
                    .rotationEffect(.degrees(Double(i) * 90))
            }
            Circle().fill(tone).frame(width: 2.6, height: 2.6)
        }
        .frame(width: 32, height: 32)
    }
}

/// The level: two hairlines either side of the reticle that turn against the phone's roll and light ice when level.
struct LensHorizon: View {
    @ObservedObject var level: LensLevel

    var body: some View {
        let isLevel: Bool = abs(level.angle) < 1.0
        let tone: Color = isLevel ? Color.chromeIce : Color.white
        let alpha: Double = isLevel ? 0.95 : 0.4
        return HStack(spacing: 236) {
            Rectangle()
                .fill(LinearGradient(colors: [tone.opacity(0.0), tone.opacity(alpha)], startPoint: .leading,
                                     endPoint: .trailing))
                .frame(width: 42, height: 1)
            Rectangle()
                .fill(LinearGradient(colors: [tone.opacity(alpha), tone.opacity(0.0)], startPoint: .leading,
                                     endPoint: .trailing))
                .frame(width: 42, height: 1)
        }
        .rotationEffect(.degrees(-level.angle))
        .opacity(level.usable ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: level.angle)
        .animation(.easeOut(duration: 0.2), value: isLevel)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The scan in progress: a fine grid that fills in at each real step, ice corners, and a sweep line with a soft trail.
struct LensScanFX: View {
    let phase: LensPhase
    let started: Date
    let region: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if phase.busy {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tl in
                let t: Double = tl.date.timeIntervalSince(started)
                Canvas { ctx, size in
                    LensScanFX.draw(&ctx, size: size, t: t, step: phase.step, region: region)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, step: Int, region: CGRect?) {
        let area: CGRect = region ?? CGRect(origin: .zero, size: size).insetBy(dx: 22, dy: 120)
        guard area.width > 8, area.height > 8 else { return }
        let reveal: Double = min(1, Double(step) / 4.0)
        let yEnd: CGFloat = area.minY + area.height * CGFloat(reveal)
        // the grid, revealed further at each real step
        var grid = Path()
        let cell: CGFloat = 30
        var x: CGFloat = area.minX
        while x <= area.maxX {
            grid.move(to: CGPoint(x: x, y: area.minY))
            grid.addLine(to: CGPoint(x: x, y: yEnd))
            x += cell
        }
        var y: CGFloat = area.minY
        while y <= yEnd {
            grid.move(to: CGPoint(x: area.minX, y: y))
            grid.addLine(to: CGPoint(x: area.maxX, y: y))
            y += cell
        }
        ctx.stroke(grid, with: .color(Color.white.opacity(0.07)), lineWidth: 0.5)
        LensDraw.line(&ctx, LensDraw.brackets(area, len: 28), Color.chromeIce, width: 1.2, alpha: 0.9)
        // the sweep: a bright hairline with a soft trail above it
        let period: Double = step >= 3 ? 1.1 : 1.6
        let k: Double = (t / period).truncatingRemainder(dividingBy: 1)
        let ly: CGFloat = area.minY + area.height * CGFloat(k)
        let trail = CGRect(x: area.minX, y: ly - 46, width: area.width, height: 46)
        let fade = Gradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.16)])
        ctx.fill(Path(trail), with: .linearGradient(fade, startPoint: CGPoint(x: 0, y: trail.minY),
                                                    endPoint: CGPoint(x: 0, y: trail.maxY)))
        ctx.fill(Path(CGRect(x: area.minX, y: ly - 1.5, width: area.width, height: 3)),
                 with: .color(Color.chromeIce.opacity(0.3)))
        ctx.fill(Path(CGRect(x: area.minX, y: ly - 0.5, width: area.width, height: 1)),
                 with: .color(Color.white.opacity(0.95)))
    }
}

/// Where a tap focused: ice corners that settle in, with a pin-point centre.
struct LensFocusRing: View {
    let at: CGPoint
    @State private var shown = false

    var body: some View {
        ZStack {
            LensCornerShape(arm: 12, progress: 1)
                .stroke(Color.black.opacity(0.22), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
            LensCornerShape(arm: 12, progress: 1)
                .stroke(Color.chromeIce, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(Color.chromeIce.opacity(0.22), lineWidth: 0.6)
            Circle().fill(Color.chromeIce).frame(width: 3, height: 3)
        }
        .frame(width: 68, height: 68)
        .scaleEffect(shown ? 1 : 1.4)
        .opacity(shown ? 1 : 0)
        .position(at)
        .onAppear { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { shown = true } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// OBJECTS: how many things the phone is tracking right now (its own tiny view: it updates with the analyzer).
struct LensObjectCount: View {
    @ObservedObject var analyzer: LensAnalyzer

    var body: some View {
        let f = analyzer.frame
        let n = f.boxes.count
        let word: String = f.basic ? "SHAPES" : (n == 1 ? "OBJECT" : "OBJECTS")
        let lockText: String? = {
            guard let l = f.lock, l.lostAt == nil else { return nil }
            return "LOCKED " + l.label.uppercased()
        }()
        return HStack(spacing: 7) {
            ChromeDot(color: n > 0 ? Color.chromeOnline : Color.white.opacity(0.4), size: 5)
            Text("\(n) \(word)")
                .foregroundStyle(Color.chromeText)
            if let lockText {
                Text("·").foregroundStyle(Color.chromeText3)
                Text(lockText)
                    .foregroundStyle(Color.chromeIce)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .tracking(1.2)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .chromeGlassCapsule()
        .accessibilityElement(children: .combine)
    }
}
