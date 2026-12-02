import ARKit
import SceneKit
import SwiftUI
import UIKit

// ORBIT SPATIAL: the Lens tool. ARKit world tracking on its own camera, detected surfaces as hairlines, the live
// feature-point cloud, a 3D hand skeleton from Vision, pins you place by tap or by pinching in the air and move by
// dragging or pinch-and-carry, and a HUD of measured numbers. Visual grammar: solid = tracked, dim = estimated.

struct SpatialTool: View {
    let onClose: () -> Void

    @StateObject private var rig = SpatialRig()
    @State private var hudOpen = true
    @State private var showSpaces = false
    @State private var showFind = false
    @State private var showPlace = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if SpatialRig.supported {
                SpatialStage(rig: rig)
                    .ignoresSafeArea()
                if let a = rig.findArrow, let t = rig.findTarget {
                    SpatialFindPointerView(pointer: a, name: t.name)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            } else {
                LensChromeStatus(icon: "move.3d", title: "AR unavailable",
                                 message: "Spatial needs ARKit world tracking, which this device doesn't support.",
                                 tint: .chromeWarm)
            }

            VStack(spacing: 0) {
                LensChromeBar(title: "Spatial", hint: rig.trackingText,
                              badge: rig.trackingOK ? "Tracking" : "Limited",
                              badgeTint: rig.trackingOK ? Color.chromeIce : Color.chromeWarm,
                              onClose: close)
                HStack {
                    SpatialHUD(stats: rig.stats, open: hudOpen)
                        .onTapGesture {
                            Haptics.select()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { hudOpen.toggle() }
                        }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 8) {
                        ChromeCircleButton(icon: "square.stack.3d.up", label: "Spaces", size: 42,
                                           dot: rig.spaceName != nil && rig.relocText == "Recognised") {
                            showSpaces = true
                        }
                        if let r = rig.relocText, let name = rig.spaceName {
                            ChromeChip(text: "\(name) · \(r.lowercased())",
                                       dot: r == "Recognised" ? .chromeOnline : .chromeWarm)
                        }
                        ChromeCircleButton(icon: "magnifyingglass", label: "Find", size: 42, dot: rig.findOn) {
                            showFind = true
                        }
                        if let t = rig.findTarget {
                            Button {
                                Haptics.tap()
                                rig.showFound(nil)
                            } label: {
                                ChromeChip(text: "Finding \(t.name.lowercased()) · done", dot: .chromeOnline)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Stop finding \(t.name)")
                        }
                        ChromeCircleButton(icon: "rectangle.3.group", label: "Place", size: 42, dot: !rig.placed.isEmpty) {
                            showPlace = true
                        }
                        if let k = rig.placing {
                            Button {
                                Haptics.tap()
                                rig.cancelPlacing()
                            } label: {
                                ChromeChip(text: "Placing \(k.title) · cancel", dot: .chromeIce)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cancel placing \(k.title)")
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                Spacer(minLength: 0)
                if rig.roseMood != .idle || rig.roseWords != nil {
                    SpatialRoseCaption(mood: rig.roseMood, words: rig.roseWords) { rig.dismissRose() }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
                legend
                controls
            }
        }
        .environment(\.chromeFlatGlass, true)
        .lensToolToast($rig.toast)
        .sheet(isPresented: $showSpaces) {
            SpatialSpacesSheet(rig: rig)
        }
        .sheet(isPresented: $showFind) {
            SpatialFindSheet(rig: rig)
        }
        .sheet(isPresented: $showPlace) {
            SpatialPlaceSheet(rig: rig)
        }
        .preferredColorScheme(.dark)
        .onAppear { rig.resume() }
        .onDisappear { rig.pause() }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            SpatialLegendItem(style: .solid, text: "tracked")
            SpatialLegendItem(style: .dim, text: "estimated")
            if rig.recording {
                HStack(spacing: 5) {
                    ChromeDot(color: .chromeWarm, size: 6)
                    Text("REC")
                        .font(.system(size: 9.5, weight: .medium))
                        .tracking(1)
                        .foregroundStyle(Color.chromeWarm)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .chromeInsetCapsule(fill: 0.45)
        .padding(.bottom, 10)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 8) {
            SpatialButton(icon: "arrow.uturn.backward", label: "Undo", enabled: rig.pinCount > 0) { rig.undo() }
            SpatialButton(icon: rig.handsOn ? "hand.raised" : "hand.raised.slash", label: "Hands",
                          active: rig.handsOn) { rig.toggleHands() }
            SpatialButton(icon: rig.recording ? "stop.circle" : "record.circle", label: rig.recording ? "Stop" : "Record",
                          active: rig.recording, warm: rig.recording, size: 62) { rig.toggleRecording() }
            SpatialButton(icon: "circle.dotted", label: "Points", active: rig.pointsOn) { rig.togglePoints() }
            SpatialButton(icon: "cube.transparent", label: "Depth", active: rig.depthOn) { rig.toggleDepth() }
            SpatialButton(icon: "trash", label: "Clear", enabled: rig.pinCount + rig.lockCount > 0) { rig.clear() }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
    }

    private func close() {
        rig.pause()
        onClose()
    }
}

// MARK: - HUD

/// Measured numbers, refreshed 4× a second. Estimated values are dimmed and say "est.".
struct SpatialHUD: View {
    let stats: SpatialStats
    let open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ChromeDot(color: stats.tracking == "normal" ? .chromeOnline : .chromeWarm, size: 5)
                Text("SPATIAL · LIVE")
                    .font(.system(size: 9, weight: .medium))
                    .tracking(1.4)
                    .foregroundStyle(Color.chromeText2)
                Text(String(format: "%.0f fps", stats.arFPS))
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(Color.chromeText)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(Color.chromeText3)
            }
            if open {
                row("ar", String(format: "%.0f fps · render %.0f", stats.arFPS, stats.renderFPS))
                row("track", "\(stats.tracking) · map \(stats.mapping)")
                row("world", "\(stats.featurePoints) pts · \(stats.planes) planes · \(stats.pins) pins")
                row("vision", stats.handHz > 0 ? String(format: "%.0f Hz · ", stats.handHz) + stats.handLat : "off")
                if stats.handHz > 0 { row("age", stats.handAge) }
                row("hands", stats.hands == 0 ? "none" : "\(stats.hands) · \(stats.gesture)")
                row("locks", stats.locks == "none" ? "none" : stats.locks + " · " + stats.lockLat)
                row("depth", stats.depth, estimated: !stats.depthReady)
                if let d = stats.handDistance {
                    row("reach", String(format: "≈%.2f m est.", d) + (stats.handModel.map { String(format: " · depth %.2f m", $0) } ?? ""), estimated: true)
                }
                row("device", String(format: "%@ · load %@ · %.0f MB", stats.thermal, stats.load, stats.memoryMB))
                if let r = stats.recording {
                    row("rec", r)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: open ? 250 : nil, alignment: .leading)
        .chromeGlass(radius: 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Tap to \(open ? "collapse" : "expand") the live numbers")
    }

    private func row(_ key: String, _ value: String, estimated: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key.uppercased())
                .font(.system(size: 8, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Color.chromeText3)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                .foregroundStyle(estimated ? Color.chromeText3 : Color.chromeText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

private struct SpatialLegendItem: View {
    enum Style { case solid, dim }
    let style: Style
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .strokeBorder(Color.chromeIce.opacity(style == .solid ? 0.95 : 0.4), lineWidth: 1.2)
                .frame(width: 9, height: 9)
            Text(text.uppercased())
                .font(.system(size: 8.5, weight: .medium))
                .tracking(1)
                .foregroundStyle(style == .solid ? Color.chromeText : Color.chromeText3)
        }
    }
}

private struct SpatialButton: View {
    let icon: String
    let label: String
    var active = false
    var enabled = true
    var warm = false
    var size: CGFloat = 50
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: size * 0.36, weight: .regular))
                    .foregroundStyle(warm ? Color.chromeWarm : (active ? Color.chromeIce : Color.chromeText))
                    .frame(width: size, height: size)
                    .chromeGlassCircle()
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .medium))
                    .tracking(1)
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(1)
            }
            .frame(minWidth: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

// MARK: - The AR view

private struct SpatialStage: UIViewRepresentable {
    let rig: SpatialRig

    func makeCoordinator() -> SpatialRig { rig }

    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.automaticallyUpdatesLighting = false
        v.rendersContinuously = true
        v.preferredFramesPerSecond = 60
        v.antialiasingMode = .multisampling4X
        let coach = ARCoachingOverlayView()
        coach.session = v.session
        coach.goal = .anyPlane
        coach.activatesAutomatically = true
        coach.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(coach)
        NSLayoutConstraint.activate([coach.topAnchor.constraint(equalTo: v.topAnchor),
                                     coach.bottomAnchor.constraint(equalTo: v.bottomAnchor),
                                     coach.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                                     coach.trailingAnchor.constraint(equalTo: v.trailingAnchor)])
        context.coordinator.attach(v)
        return v
    }

    func updateUIView(_ v: ARSCNView, context: Context) {}

    static func dismantleUIView(_ v: ARSCNView, coordinator: SpatialRig) {
        coordinator.pause()
        v.session.pause()
    }
}
