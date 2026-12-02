import Combine
import CoreGraphics
import QuartzCore
import SwiftUI
import UIKit

// ORBIT LENS air gestures. The index fingertip is a One Euro smoothed cursor (view points). A quick pinch (closer
// than 0.25 of the hand's size, released past 0.38) clicks whatever is under it, pinch-and-hold drags the card,
// an open palm held 0.4 s opens the radial menu, a fist held 0.4 s dismisses. Every gesture has a touch twin.
// The state machine runs on the main thread; only the overlay observes `cursor`.

enum LensAirKind: Equatable {
    case idle, pinch, drag, palm, fist
}

/// Everything the cursor ring draws. Positions are view points (the camera layer's space).
struct LensCursor {
    var from = CGPoint.zero
    var to = CGPoint.zero
    var updated: Double = 0
    var seen = false                    // the fingertip is tracked
    var hand = false                    // a hand is in view at all
    var visibleSince: Double = 0
    var lostAt: Double?
    var kind: LensAirKind = .idle
    var fill: Double = 0                // how far a gesture is recognized (the ring fills)
    var acceptedAt: Double = -10        // the last accepted gesture (the ring contracts, "ACCEPTED")

    /// Samples arrive ~15 times a second; the ring glides between them.
    func point(at t: Double) -> CGPoint {
        LensGeo.mixPoint(from, to, LensGeo.ease((t - updated) / 0.08))
    }

    func alpha(at t: Double) -> Double {
        if seen { return LensGeo.clamp01((t - visibleSince) / 0.15) }
        guard let lost = lostAt else { return 0 }
        return 1 - LensGeo.clamp01((t - lost - 0.25) / 0.5)
    }

    /// Seen / recognized / accepted, for the chip next to the ring.
    func status(at t: Double) -> String {
        if t - acceptedAt < 0.6 { return "ACCEPTED" }
        switch kind {
        case .pinch: return "PINCH"
        case .drag: return "DRAG"
        case .palm: return fill >= 1 ? "MENU" : "PALM"
        case .fist: return fill >= 1 ? "DISMISS" : "FIST"
        case .idle: return fill > 0.55 ? "PINCH?" : "HAND"
        }
    }
}

final class LensAir: ObservableObject {
    @Published private(set) var cursor = LensCursor()
    private(set) var enabled = false

    // main-thread callbacks (set by the controller). Points are camera-layer points.
    var onClick: ((CGPoint) -> Void)?
    var onDragBegan: ((CGPoint) -> Bool)?           // true when something under the point was grabbed
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onPalm: ((CGPoint) -> Void)?
    var onFist: (() -> Void)?
    var onAccept: (() -> Void)?
    /// Image size + overlay flip -> the mapper for the current view.
    var mapper: ((CGSize, Bool) -> LensMapper)?

    static let pinchEnter: Double = 0.25
    static let pinchExit: Double = 0.38

    private var fx = LensOneEuro(minCutoff: 1.0, beta: 0.02)
    private var fy = LensOneEuro(minCutoff: 1.0, beta: 0.02)
    private var pinched = false
    private var pinchStart: Double = 0
    private var pinchPoint = CGPoint.zero
    private var armPoint: CGPoint?
    private var dragging = false
    private var holdSpent = false
    private var lastClick: Double = -10
    private var palmSince: Double?
    private var palmSeen: Double = 0
    private var palmFired = false
    private var fistSince: Double?
    private var fistSeen: Double = 0
    private var fistFired = false

    /// Main thread.
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        resetState()
    }

    private func resetState() {
        if dragging { onDragEnded?(cursor.to) }
        pinched = false
        dragging = false
        holdSpent = false
        armPoint = nil
        palmSince = nil
        fistSince = nil
        palmFired = false
        fistFired = false
        fx.reset()
        fy.reset()
        cursor = LensCursor()
    }

    /// Main thread: one hand-pose sample.
    func ingest(_ s: LensHandSample, imageSize: CGSize, flip: Bool) {
        guard enabled, let mapFn = mapper else { return }
        let now: Double = CACurrentMediaTime()
        var c = cursor
        c.hand = s.seen
        guard s.seen else {
            lose(&c, now)
            cursor = c
            return
        }
        let tipOK = s.tipConf >= 0.5
        if tipOK {
            let raw: CGPoint = mapFn(imageSize, flip).point(s.tip)
            let hidden: Bool
            if c.seen {
                hidden = false
            } else if let lost = c.lostAt {
                hidden = now - lost > 0.75
            } else {
                hidden = true
            }
            if hidden {
                fx.reset()
                fy.reset()
                c.visibleSince = now
            }
            let px: Double = fx.filter(Double(raw.x), at: s.t)
            let py: Double = fy.filter(Double(raw.y), at: s.t)
            let p = CGPoint(x: px, y: py)
            c.from = hidden ? p : c.point(at: now)
            c.to = p
            c.updated = now
            c.seen = true
            c.lostAt = nil
        } else if c.seen {
            c.seen = false                  // the fingertip isn't sure: freeze, don't guess
            c.lostAt = now
        }
        let at = c.to
        if tipOK {
            pinchStep(s, at, now, &c)
        } else if pinched {
            endPinch(at, now, &c, cancelled: true)
        }
        if !pinched { poseStep(s, at, now, &c) }
        cursor = c
    }

    private func lose(_ c: inout LensCursor, _ now: Double) {
        if c.seen {
            c.seen = false
            c.lostAt = now
        }
        if pinched {
            let at = c.to
            endPinch(at, now, &c, cancelled: true)
        }
        palmSince = nil
        fistSince = nil
        palmFired = false
        fistFired = false
        c.kind = .idle
        c.fill = 0
    }

    private func pinchStep(_ s: LensHandSample, _ p: CGPoint, _ now: Double, _ c: inout LensCursor) {
        let ratio: Double = s.pinch
        let enter: Double = LensAir.pinchEnter
        let exit: Double = LensAir.pinchExit
        if !pinched {
            if ratio < enter + 0.2 {
                if armPoint == nil { armPoint = p }        // the fingers are closing: keep where the cursor was
            } else {
                armPoint = nil
            }
            if ratio < enter && !s.fist {
                pinched = true
                pinchStart = now
                pinchPoint = armPoint ?? p
                dragging = false
                holdSpent = false
                c.kind = .pinch
                c.fill = 1
            } else if palmSince == nil && fistSince == nil {
                let top: Double = exit + 0.15
                let span: Double = max(0.05, top - enter)
                c.kind = .idle
                c.fill = LensGeo.clamp01((top - ratio) / span)
            }
            return
        }
        if ratio > exit {
            endPinch(p, now, &c, cancelled: false)
            return
        }
        if !dragging && !holdSpent {
            let moved: Double = LensGeo.dist(p, pinchPoint)
            if now - pinchStart >= 0.35 || moved > 26 {
                if onDragBegan?(pinchPoint) == true {
                    dragging = true
                    c.kind = .drag
                    SoundFX.shared.play(.grab, volume: 0.6)
                } else {
                    holdSpent = true            // nothing to drag here, and a hold isn't a click either
                }
            }
        }
        if dragging { onDragMoved?(p) }
    }

    private func endPinch(_ p: CGPoint, _ now: Double, _ c: inout LensCursor, cancelled: Bool) {
        let wasDragging = dragging
        let quick = now - pinchStart < 0.35
        let spent = holdSpent
        pinched = false
        dragging = false
        holdSpent = false
        armPoint = nil
        c.kind = .idle
        c.fill = 0
        if wasDragging {
            onDragEnded?(p)
            SoundFX.shared.play(.drop, volume: 0.6)
        } else if !cancelled && quick && !spent && now - lastClick >= 0.35 {
            lastClick = now
            c.acceptedAt = now
            onAccept?()
            onClick?(pinchPoint)
        }
    }

    private func poseStep(_ s: LensHandSample, _ p: CGPoint, _ now: Double, _ c: inout LensCursor) {
        if s.palm {
            palmSeen = now
            let since: Double = palmSince ?? now
            palmSince = since
            fistSince = nil
            fistFired = false
            let k: Double = (now - since) / 0.4
            c.kind = .palm
            c.fill = min(1, k)
            if k >= 1 && !palmFired {
                palmFired = true
                c.acceptedAt = now
                onAccept?()
                onPalm?(p)
            }
        } else if s.fist {
            fistSeen = now
            let since: Double = fistSince ?? now
            fistSince = since
            palmSince = nil
            palmFired = false
            let k: Double = (now - since) / 0.4
            c.kind = .fist
            c.fill = min(1, k)
            if k >= 1 && !fistFired {
                fistFired = true
                c.acceptedAt = now
                onAccept?()
                onFist?()
            }
        } else {
            if palmSince != nil && now - palmSeen > 0.15 {
                palmSince = nil
                palmFired = false
            }
            if fistSince != nil && now - fistSeen > 0.15 {
                fistSince = nil
                fistFired = false
            }
            if palmSince == nil && fistSince == nil && (c.kind == .palm || c.kind == .fist) {
                c.kind = .idle
                c.fill = 0
            }
        }
    }
}

// MARK: - Hit targets

/// Where every air-clickable element is, in global (screen) points. Elements report their frames as they lay out.
final class LensHitRegistry {
    private struct Entry {
        var rect: CGRect
        var z: Int
        var owner: UUID
    }

    private var entries: [String: Entry] = [:]

    func set(_ id: String, _ rect: CGRect, z: Int, owner: UUID) {
        entries[id] = Entry(rect: rect, z: z, owner: owner)
    }

    func remove(_ id: String, owner: UUID) {
        if entries[id]?.owner == owner { entries[id] = nil }
    }

    /// The topmost element under `p` (global points), a little forgiving at the edges.
    func hit(_ p: CGPoint) -> String? {
        var best: (id: String, z: Int, area: CGFloat)?
        for (id, e) in entries {
            guard e.rect.insetBy(dx: -8, dy: -8).contains(p) else { continue }
            let area: CGFloat = e.rect.width * e.rect.height
            if let b = best {
                if e.z < b.z { continue }
                if e.z == b.z && area >= b.area { continue }
            }
            best = (id: id, z: e.z, area: area)
        }
        return best?.id
    }
}

private struct LensAirTargetReporter: View {
    let id: String
    let registry: LensHitRegistry
    let z: Int
    @State private var owner = UUID()

    var body: some View {
        GeometryReader { g in
            let r: CGRect = g.frame(in: .global)
            Color.clear
                .onAppear { registry.set(id, r, z: z, owner: owner) }
                .onChange(of: r) { _, nr in registry.set(id, nr, z: z, owner: owner) }
                .onDisappear { registry.remove(id, owner: owner) }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// Makes this element clickable by an air pinch. Higher `z` wins.
    func lensAirTarget(_ id: String, _ registry: LensHitRegistry, z: Int = 1) -> some View {
        background { LensAirTargetReporter(id: id, registry: registry, z: z) }
    }
}
