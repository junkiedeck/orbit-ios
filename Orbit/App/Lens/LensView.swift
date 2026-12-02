import AVFoundation
import SwiftUI
import UIKit

// MARK: - ORBIT LENS: the camera screen (2026-11-29, ORBIT 2.0 "obsidian chrome": a pro camera in black glass, white
// type and ice light; ChromeKit). Presented full screen (Home, Core, Siri, `-orbitRoute vision`); dismisses itself.
// The preview is always on screen; the root observes only the low-frequency controller, the overlay alone observes the
// analyzer, and HUD pieces observe only what they show (camera, stats, speech, deck), so taps stay instant.
// Layout: a slim glass status capsule + close (top), the reticle on the beam (centre), a glass control rail (right),
// and at the bottom the tool dock, the caps mode wheel, and thumbnail · crystal shutter · mic.

struct VisionView: View {
    @StateObject private var lc: LensController

    init() {
        self.init(mode: "scan")
    }

    /// mode: scan | read | guide | biz | track
    init(mode: String) {
        _lc = StateObject(wrappedValue: LensController(mode: mode))
    }

    var body: some View {
        LensStage(lc: lc)
    }
}

struct LensStage: View {
    @ObservedObject var lc: LensController
    @Environment(\.dismiss) private var dismiss
    @State private var cover = true
    @State private var booting = true

    var body: some View {
        ZStack {
            LensCameraLayers(lc: lc)
                .ignoresSafeArea()
            LensHUD(lc: lc, onClose: close)
            LensCardLayer(deck: lc.deck, lc: lc)
            if let c = lc.radial {
                LensRadialLayer(center: c, registry: lc.registry, onPick: { lc.radialPick($0) })
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
            Color.black
                .opacity(cover ? 1 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            if booting {
                LensBootFX(onDone: { booting = false })
                    .ignoresSafeArea()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .animation(.easeOut(duration: 0.2), value: lc.radial != nil)
        .onAppear {
            lc.appear()
            withAnimation(.easeOut(duration: 0.6).delay(0.15)) { cover = false }
        }
        .onDisappear { lc.disappear() }
        .onChange(of: lc.closeRequested) { _, v in if v { close() } }
        .fullScreenCover(item: $lc.sheet, onDismiss: { lc.sheetDismissed() }) { s in
            LensToolHost(sheet: s, lc: lc)
        }
        .environment(\.chromeFlatGlass, true)        // live video under the HUD (and its tools): flat glass
    }

    private func close() {
        lc.disappear()
        dismiss()
    }
}

// MARK: - Camera layers (full bleed)

struct LensCameraLayers: View {
    @ObservedObject var lc: LensController

    var body: some View {
        GeometryReader { g in
            ZStack {
                LensPreview(camera: lc.camera)
                if lc.tool == .filters {
                    LensFilterView(source: lc.camera.source, filter: lc.filter)
                        .allowsHitTesting(false)
                }
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in lc.tap(at: v.location) })
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { v in lc.pinchChanged(v.magnification) }
                            .onEnded { _ in lc.pinchEnded() }
                    )
                LensBeamLine()
                if lc.tool == .scan || lc.tool == .objects {
                    LensHorizon(level: lc.level)
                }
                LensReticle(tight: lc.locked || lc.phase.busy, busy: lc.phase.busy)
                LensScanFX(phase: lc.phase, started: lc.scanStarted, region: lc.scanRegion)
                LensOverlay(analyzer: lc.analyzer, air: lc.air, tool: lc.tool, registry: lc.registry,
                            onScanLock: { lc.scanLocked() })
                if let p = lc.focusPoint {
                    LensFocusRing(at: p).id("\(p.x),\(p.y)")
                }
            }
            .onAppear {
                lc.viewSize = g.size
                lc.rootOrigin = g.frame(in: .global).origin
            }
            .onChange(of: g.size) { _, s in
                lc.viewSize = s
                lc.rootOrigin = g.frame(in: .global).origin
            }
        }
    }
}

// MARK: - Boot

/// The Lens powering up (~1 s, once per open, over the black cover lifting): the viewfinder corners draw in, one scan
/// line sweeps down revealing the feed, "OPTICS ONLINE" fades through. Plain state-driven SwiftUI animations (shape
/// progress, offset, opacity), so nothing re-renders per frame; then the layer removes itself. The reticle assembles
/// itself alongside (LensReticle) and the HUD rises in. Reduce Motion skips it. (The controller already plays
/// SoundFX .visionOn on the first appear.)
struct LensBootFX: View {
    let onDone: () -> Void
    @State private var corners = false
    @State private var swept = false
    @State private var lineOn = false
    @State private var label = false
    @State private var faded = false
    @State private var started = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            let fw: CGFloat = max(0, w - 52)
            let fh: CGFloat = max(0, h - 132)
            ZStack(alignment: .topLeading) {
                LensCornerShape(arm: 30, progress: corners ? 1 : 0)
                    .stroke(Color.chromeIce.opacity(0.22), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .frame(width: fw, height: fh)
                    .offset(x: 26, y: 66)
                LensCornerShape(arm: 30, progress: corners ? 1 : 0)
                    .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: fw, height: fh)
                    .offset(x: 26, y: 66)
                LensBootLine(width: fw)
                    .offset(x: 26, y: swept ? 66 + fh - 64 : 66 - 64)
                    .opacity(lineOn ? 1 : 0)
                Text("OPTICS ONLINE")
                    .font(.system(size: 9.5, weight: .medium))
                    .tracking(2.6)
                    .foregroundStyle(Color.chromeIce)
                    .fixedSize()
                    .position(x: w / 2, y: h / 2 + 130)
                    .opacity(label ? 1 : 0)
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .opacity(faded ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { run() }
    }

    private func run() {
        guard !started else { return }
        started = true
        if reduceMotion {
            onDone()
            return
        }
        withAnimation(.easeOut(duration: 0.32)) { corners = true }
        withAnimation(.easeOut(duration: 0.1).delay(0.08)) { lineOn = true }
        withAnimation(.easeInOut(duration: 0.6).delay(0.08)) { swept = true }
        withAnimation(.easeOut(duration: 0.2).delay(0.25)) { label = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.56) {
            withAnimation(.easeIn(duration: 0.14)) { lineOn = false }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            withAnimation(.easeIn(duration: 0.26)) { faded = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { onDone() }
    }
}

/// The boot scan line: a white hairline with a soft ice trail above it, tick marks at both ends.
private struct LensBootLine: View {
    let width: CGFloat

    var body: some View {
        let trail = LinearGradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.16)], startPoint: .top,
                                   endPoint: .bottom)
        return VStack(spacing: 0) {
            Rectangle().fill(trail).frame(height: 64)
            Rectangle().fill(Color.white.opacity(0.92)).frame(height: 1)
        }
        .frame(width: width)
        .overlay(alignment: .bottom) {
            HStack {
                Rectangle().fill(Color.chromeIce).frame(width: 1, height: 10)
                Spacer(minLength: 0)
                Rectangle().fill(Color.chromeIce).frame(width: 1, height: 10)
            }
            .offset(y: 5)
        }
    }
}

// MARK: - HUD

struct LensHUD: View {
    @ObservedObject var lc: LensController
    let onClose: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(spacing: 8) {
            LensTopStrip(lc: lc, onClose: onClose)
                .chromeRise(shown, 0)
            if let t = lc.toast {
                LensToast(text: t)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            LensCameraProblem(camera: lc.camera)
            Spacer(minLength: 0)
            LensBottom(lc: lc)
                .chromeRise(shown, 2)
        }
        .overlay(alignment: .trailing) {
            // the rail floats over the feed (it never pushes the bottom stack around), a little above centre
            LensSideButtons(camera: lc.camera, lc: lc)
                .padding(.bottom, 170)
                .chromeRise(shown, 1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 2)
        .animation(.easeOut(duration: 0.22), value: lc.toast)
        .onAppear {
            guard !shown else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { shown = true }
        }
    }
}

/// The controller's one-line notes ("Locked on cup…").
struct LensToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13.5, weight: .regular))
            .foregroundStyle(Color.chromeText)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .chromeGlass(radius: 20)
            .allowsHitTesting(false)
    }
}

/// The slim status capsule: the ring logo, LENS | mode, the live readouts; the close button beside it.
struct LensTopStrip: View {
    @ObservedObject var lc: LensController
    let onClose: () -> Void

    var body: some View {
        let mode: String = lc.tool == .scan ? lc.scanMode.title : lc.tool.title.uppercased()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    ChromeLogo(size: 19)
                    Text("LENS")
                        .font(.system(size: 10.5, weight: .medium))
                        .tracking(2.2)
                        .foregroundStyle(Color.chromeText2)
                    Rectangle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 0.7, height: 12)
                    Text(mode)
                        .font(.system(size: 12, weight: .regular))
                        .tracking(1.6)
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                    Spacer(minLength: 6)
                    LensDiagChips(stats: lc.stats)
                }
                .padding(.leading, 12)
                .padding(.trailing, 14)
                .frame(height: 40)
                .chromeGlassCapsule()
                .accessibilityElement(children: .combine)
                ChromeCircleButton(icon: "xmark", label: "Close the Lens", size: 40, action: onClose)
                    .lensAirTarget("close", lc.registry, z: 2)
            }
            LensDiagAlerts(stats: lc.stats)
        }
    }
}

/// The live readouts in the status capsule: CAM fps · AI Hz · mic. What the phone is really doing.
struct LensDiagChips: View {
    @ObservedObject var stats: LensStats

    var body: some View {
        let ai: String = stats.aiOn ? "\(stats.aiHz)" : "OFF"
        let micOff: Bool = stats.mic == "Mic off"
        let micIcon: String = micOff ? "mic.slash" : (stats.mic == "AirPods" ? "airpods" : "mic")
        let aiSpoken: String = stats.aiOn ? "\(stats.aiHz) passes a second" : "off"
        let spoken: String = "Camera \(stats.camFPS) frames a second. AI " + aiSpoken + ". Microphone: " + stats.mic + "."
        return HStack(spacing: 8) {
            LensReadout(key: "CAM", value: "\(stats.camFPS)", unit: "FPS", warn: stats.camFPS == 0)
            LensReadout(key: "AI", value: ai, unit: stats.aiOn ? "HZ" : "", warn: false)
            Image(systemName: micIcon)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(micOff ? Color.chromeText3 : Color.chromeIce)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// One tiny caps readout: a dim key, a white value, a dim unit ("CAM 60 FPS").
struct LensReadout: View {
    let key: String
    let value: String
    var unit: String = ""
    var warn = false

    var body: some View {
        HStack(spacing: 3) {
            Text(key)
                .foregroundStyle(Color.chromeText3)
            Text(value)
                .foregroundStyle(warn ? Color.chromeWarm : Color.chromeText)
            if !unit.isEmpty {
                Text(unit)
                    .foregroundStyle(Color.chromeText3)
            }
        }
        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
        .tracking(0.8)
    }
}

/// Problems worth a glance (no frames, heat, the basic detector), as small warm glass chips under the capsule.
struct LensDiagAlerts: View {
    @ObservedObject var stats: LensStats

    var body: some View {
        let basic: Bool = stats.basic && stats.aiOn
        if stats.stalled || stats.hot || basic {
            HStack(spacing: 6) {
                if stats.stalled { chip("No frames · retrying") }
                if stats.hot { chip("Thermal · AI slowed") }
                if basic { chip("Basic AI") }
            }
            .padding(.leading, 4)
            .transition(.opacity)
        }
    }

    private func chip(_ text: String) -> some View {
        HStack(spacing: 6) {
            ChromeDot(color: .chromeWarm, size: 5)
            Text(text.uppercased())
                .font(.system(size: 9, weight: .medium))
                .tracking(1)
                .foregroundStyle(Color.chromeText)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .chromeGlassCapsule()
    }
}

/// Camera permission and camera problems, with a way out.
struct LensCameraProblem: View {
    @ObservedObject var camera: LensCamera

    var body: some View {
        let denied: Bool = camera.access == .denied
        if denied || camera.access == .unavailable {
            VStack(spacing: 12) {
                Image(systemName: denied ? "video.slash" : "camera")
                    .font(.system(size: 21, weight: .light))
                    .foregroundStyle(Color.chromeWarm)
                    .frame(width: 52, height: 52)
                    .chromeInsetCircle(fill: 0.45)
                Text(denied ? "Camera is off for ORBIT." : "This device has no camera ORBIT can use.")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .multilineTextAlignment(.center)
                if denied {
                    ChromePill(title: "Open Settings", trailing: "arrow.up.forward") {
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .chromeGlass(radius: 26)
        } else if let p = camera.problem {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.chromeWarm)
                Text(p)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    camera.start()
                } label: {
                    Text("Retry")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(Color.chromeIce)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .chromeInsetCapsule()
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ChromePress())
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .chromeGlass(radius: 22)
        }
    }
}

// MARK: - Side rail

/// One control on the rail: a light SF Symbol; on = ice with a small ring of light. 44 pt target.
struct LensRailButton: View {
    let icon: String
    var active = false
    let label: String
    let action: () -> Void

    var body: some View {
        let glow = RadialGradient(colors: [Color.chromeIce.opacity(0.3), Color.chromeIce.opacity(0.0)], center: .center,
                                  startRadius: 4, endRadius: 20)
        return Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                if active {
                    Circle().fill(glow).frame(width: 38, height: 38)
                    Circle().strokeBorder(Color.chromeIce.opacity(0.55), lineWidth: 0.8).frame(width: 33, height: 33)
                }
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(active ? Color.chromeIce : Color.chromeText)
            }
            .frame(width: 46, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

/// The right-edge rail: flip, torch, exposure, voice replies in one glass capsule; the lenses in another below.
struct LensSideButtons: View {
    @ObservedObject var camera: LensCamera
    @ObservedObject var lc: LensController

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                LensRailButton(icon: "arrow.triangle.2.circlepath.camera", label: "Flip camera") { lc.flip() }
                    .lensAirTarget("ctl.flip", lc.registry, z: 2)
                if camera.hasTorch {
                    LensRailButton(icon: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                                   active: camera.torchOn,
                                   label: camera.torchOn ? "Flashlight off" : "Flashlight on") { lc.toggleTorch() }
                        .lensAirTarget("ctl.torch", lc.registry, z: 2)
                }
                LensRailButton(icon: "sun.max", active: lc.showExposure || camera.bias != 0,
                               label: "Exposure") { lc.showExposure.toggle() }
                    .lensAirTarget("ctl.sun", lc.registry, z: 2)
                LensRailButton(icon: lc.voiceReplies ? "speaker.wave.2" : "speaker.slash", active: lc.voiceReplies,
                               label: lc.voiceReplies ? "Voice replies on" : "Voice replies off") {
                    lc.toggleVoiceReplies()
                }
                .lensAirTarget("ctl.voice", lc.registry, z: 2)
            }
            .padding(.vertical, 4)
            .chromeGlassCapsule()
            LensOpticPill(camera: camera, registry: lc.registry, onPick: { o in
                lc.camera.setOptic(o)
                lc.analyzer.clearAll()
            })
        }
    }
}

/// 0.5× / 1× / 2× as a vertical glass capsule (back camera only; 0.5× only when the phone has an ultra-wide). The
/// active lens is ringed in ice and shows the real zoom when a pinch moved it off the lens's own factor.
struct LensOpticPill: View {
    @ObservedObject var camera: LensCamera
    let registry: LensHitRegistry
    let onPick: (LensOptic) -> Void

    var body: some View {
        let list: [LensOptic] = Array(camera.optics.reversed())
        if !camera.front && !list.isEmpty {
            VStack(spacing: 0) {
                ForEach(list) { o in
                    let on: Bool = camera.optic == o
                    Button {
                        Haptics.select()
                        onPick(o)
                    } label: {
                        Text(on ? label(o) : short(o))
                            .font(.system(size: on ? 11 : 10.5, weight: on ? .medium : .regular).monospacedDigit())
                            .foregroundStyle(on ? Color.chromeIce : Color.chromeText2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: 32, height: 32)
                            .background {
                                if on { Circle().fill(Color.black.opacity(0.45)) }
                            }
                            .overlay {
                                if on { Circle().strokeBorder(Color.chromeIce.opacity(0.6), lineWidth: 0.8) }
                            }
                            .frame(width: 46, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ChromePress())
                    .lensAirTarget("optic." + o.rawValue, registry, z: 2)
                    .accessibilityLabel("Lens " + o.title)
                    .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : AccessibilityTraits())
                }
            }
            .padding(.vertical, 3)
            .chromeGlassCapsule()
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: camera.optic)
        }
    }

    /// The active lens shows the real zoom when a pinch moved it off the lens's own factor.
    private func label(_ o: LensOptic) -> String {
        let base: CGFloat = o == .tele ? 2 : 1
        if o == .ultra || abs(camera.zoom - base) < 0.05 { return o.title }
        return String(format: "%.1f×", Double(camera.zoom))
    }

    /// The idle lenses read like a pro camera's: ".5", "1", "2".
    private func short(_ o: LensOptic) -> String {
        let t: String = o.title.replacingOccurrences(of: "×", with: "")
        return t.hasPrefix("0.") ? String(t.dropFirst()) : t
    }
}

// MARK: - Bottom

struct LensBottom: View {
    @ObservedObject var lc: LensController

    var body: some View {
        VStack(spacing: 10) {
            LensHeard(speech: lc.speech)
            if lc.phase != .idle {
                LensPhasePill(phase: lc.phase, started: lc.scanStarted, onCancel: { lc.cancelScan() })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            if lc.showExposure {
                LensExposure(camera: lc.camera)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            LensDock(selected: lc.tool, registry: lc.registry, onPick: { lc.select($0) })
            context
                .frame(height: 44)
            HStack(alignment: .center, spacing: 0) {
                LensThumbCard(deck: lc.deck, registry: lc.registry, onOpen: { lc.reopenLast() })
                Spacer(minLength: 0)
                LensShutter(busy: lc.phase.busy, step: lc.phase.step, registry: lc.registry,
                            onTap: { lc.shutter() }, onLong: { lc.shutter(quick: true) })
                Spacer(minLength: 0)
                LensMicButton(speech: lc.speech, registry: lc.registry, action: { lc.toggleMic() })
            }
            .padding(.horizontal, 20)
        }
        .animation(.easeOut(duration: 0.2), value: lc.phase.busy)
        .animation(.easeOut(duration: 0.2), value: lc.phase == .idle)
        .animation(.easeOut(duration: 0.2), value: lc.tool)
        .animation(.easeOut(duration: 0.22), value: lc.showExposure)
    }

    private var modeItems: [LensWheelItem] {
        LensScanMode.allCases.map { m -> LensWheelItem in
            LensWheelItem(id: "mode." + m.rawValue, title: m.title)
        }
    }

    private var filterItems: [LensWheelItem] {
        LensFilter.allCases.map { f -> LensWheelItem in
            LensWheelItem(id: "filter." + f.rawValue, title: f.title.uppercased())
        }
    }

    /// The row above the shutter: SCAN's mode wheel, Vision FX's filter wheel, or the tool's own line.
    @ViewBuilder
    private var context: some View {
        switch lc.tool {
        case .scan:
            LensWheel(items: modeItems, selected: LensScanMode.allCases.firstIndex(of: lc.scanMode), slot: 70,
                      registry: lc.registry,
                      onPick: { i in lc.setScanMode(LensScanMode.allCases[i]) })
        case .filters:
            LensWheel(items: filterItems, selected: LensFilter.allCases.firstIndex(of: lc.filter), slot: 86,
                      registry: lc.registry,
                      onPick: { i in lc.filter = LensFilter.allCases[i] })
        case .body:
            postureButton
        case .objects:
            LensObjectCount(analyzer: lc.analyzer)
        case .air:
            Text("POINT · PINCH TO CLICK · HOLD TO DRAG · PALM = MENU · FIST = DISMISS")
                .font(.system(size: 9, weight: .medium))
                .tracking(1.1)
                .foregroundStyle(Color.chromeText2)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 24)
        default:
            ChromeCaps(lc.tool.title)
        }
    }

    private var postureButton: some View {
        Button {
            Haptics.select()
            lc.askPosture()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "figure.stand")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                Text("Ask Rose about my posture")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 34)
            .chromeGlassCapsule()
            .padding(.vertical, 5)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ChromePress())
        .lensAirTarget("body.ask", lc.registry, z: 2)
    }
}

/// One entry on a caps wheel. `id` doubles as its air-target id ("mode.read", "filter.night").
struct LensWheelItem: Identifiable {
    let id: String
    let title: String
}

/// The caps text wheel above the shutter (SCAN · READ · GUIDE · BIZ): the selected item slides to the centre, white and
/// marked with an ice dot, the rest dim. Tap an item or swipe the wheel; a haptic tick on each change.
struct LensWheel: View {
    let items: [LensWheelItem]
    let selected: Int?
    var slot: CGFloat = 70
    let registry: LensHitRegistry
    let onPick: (Int) -> Void

    var body: some View {
        let n: Int = items.count
        let sel: Int = selected ?? -1
        let mid: CGFloat = CGFloat(max(0, n - 1)) / 2
        let shift: CGFloat = sel >= 0 ? (mid - CGFloat(sel)) * slot : 0
        let edges = LinearGradient(stops: [
            Gradient.Stop(color: Color.black.opacity(0.0), location: 0),
            Gradient.Stop(color: Color.black, location: 0.2),
            Gradient.Stop(color: Color.black, location: 0.8),
            Gradient.Stop(color: Color.black.opacity(0.0), location: 1),
        ], startPoint: .leading, endPoint: .trailing)
        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                wheelButton(item, on: i == sel) { pick(i) }
            }
        }
        .fixedSize()
        .offset(x: shift)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 14).onEnded { v in swipe(v.translation.width) })
        .mask(edges)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: sel)
    }

    private func wheelButton(_ item: LensWheelItem, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: on ? .medium : .regular))
                    .tracking(1.8)
                    .foregroundStyle(on ? Color.chromeText : Color.chromeText3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Circle()
                    .fill(Color.chromeIce)
                    .frame(width: 3.5, height: 3.5)
                    .opacity(on ? 1 : 0)
            }
            .frame(width: slot, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .lensAirTarget(item.id, registry, z: 2)
        .accessibilityLabel(item.title.capitalized)
        .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    private func pick(_ i: Int) {
        guard i >= 0, i < items.count, i != selected else { return }
        Haptics.select()
        onPick(i)
    }

    private func swipe(_ dx: CGFloat) {
        guard abs(dx) > 24 else { return }
        let base: Int = selected ?? 0
        pick(dx < 0 ? base + 1 : base - 1)
    }
}

/// Exposure compensation as a pro camera's EV scale: drag the ruler under the fixed ice needle (ticks every 1/3 EV,
/// a soft tick in the hand at each step), read the value, reset to 0. VoiceOver adjusts it in 1/3 EV steps.
struct LensExposure: View {
    @ObservedObject var camera: LensCamera
    @State private var dragFrom: Float?
    @State private var lastStep = 0

    static let pxPerEV: CGFloat = 46

    var body: some View {
        let bias: Float = camera.bias
        let low: Double = Double(camera.biasLow)
        let high: Double = Double(max(camera.biasHigh, camera.biasLow + 0.1))
        let value: String = String(format: "%+.1f", Double(bias))
        let edges = LinearGradient(stops: [
            Gradient.Stop(color: Color.black.opacity(0.0), location: 0),
            Gradient.Stop(color: Color.black, location: 0.16),
            Gradient.Stop(color: Color.black, location: 0.84),
            Gradient.Stop(color: Color.black.opacity(0.0), location: 1),
        ], startPoint: .leading, endPoint: .trailing)
        return HStack(spacing: 10) {
            Image(systemName: "sun.max")
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(bias != 0 ? Color.chromeIce : Color.chromeText2)
            Canvas { ctx, size in
                LensExposure.drawScale(&ctx, size: size, bias: Double(bias), low: low, high: high)
            }
            .frame(height: 44)
            .mask(edges)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if dragFrom == nil { dragFrom = camera.bias }
                        let from: Float = dragFrom ?? camera.bias
                        let delta: Float = Float(v.translation.width / LensExposure.pxPerEV)
                        applyBias(from - delta)
                    }
                    .onEnded { _ in dragFrom = nil }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Exposure")
            .accessibilityValue(value + " EV")
            .accessibilityAdjustableAction { dir in
                var step: Float = 0
                switch dir {
                case .increment: step = 1.0 / 3.0
                case .decrement: step = -1.0 / 3.0
                default: break
                }
                if step != 0 { applyBias(camera.bias + step) }
            }
            Text(value)
                .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                .foregroundStyle(bias != 0 ? Color.chromeIce : Color.chromeText2)
                .frame(width: 34, alignment: .trailing)
                .accessibilityHidden(true)
            Button {
                Haptics.tap()
                camera.setBias(0)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .frame(width: 30, height: 30)
                    .chromeInsetCircle()
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(ChromePress())
            .accessibilityLabel("Reset exposure")
        }
        .padding(.leading, 16)
        .padding(.trailing, 2)
        .frame(height: 46)
        .chromeGlassCapsule()
    }

    private func applyBias(_ v: Float) {
        let low: Float = camera.biasLow
        let high: Float = max(camera.biasHigh, camera.biasLow + 0.1)
        let c: Float = min(high, max(low, v))
        camera.setBias(c)
        let step: Int = Int((c * 3).rounded())
        if step != lastStep {
            lastStep = step
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    static func drawScale(_ ctx: inout GraphicsContext, size: CGSize, bias: Double, low: Double, high: Double) {
        let w: CGFloat = size.width
        let h: CGFloat = size.height
        guard w > 10, h > 10 else { return }
        let mid: CGFloat = w / 2
        let cy: CGFloat = h / 2
        let px: Double = Double(LensExposure.pxPerEV)
        let first: Int = Int((low * 3).rounded(.up))
        let last: Int = Int((high * 3).rounded(.down))
        var minor = Path()
        var major = Path()
        if first <= last {
            for i in first...last {
                let ev: Double = Double(i) / 3.0
                let x: CGFloat = mid + CGFloat((ev - bias) * px)
                guard x > -2, x < w + 2 else { continue }
                if i % 3 == 0 {
                    major.move(to: CGPoint(x: x, y: cy - 7))
                    major.addLine(to: CGPoint(x: x, y: cy + 7))
                } else {
                    minor.move(to: CGPoint(x: x, y: cy - 3.5))
                    minor.addLine(to: CGPoint(x: x, y: cy + 3.5))
                }
            }
        }
        ctx.stroke(minor, with: .color(Color.white.opacity(0.35)), lineWidth: 0.8)
        ctx.stroke(major, with: .color(Color.white.opacity(0.8)), lineWidth: 1)
        // 0 EV: a small dot above its tick
        let zx: CGFloat = mid + CGFloat(-bias * px)
        if zx > 0 && zx < w {
            ctx.fill(Path(ellipseIn: CGRect(x: zx - 1.5, y: cy - 14, width: 3, height: 3)),
                     with: .color(Color.white.opacity(0.8)))
        }
        // the needle, fixed in the centre, with a soft band of light
        let band = Gradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.3), Color.chromeIce.opacity(0.0)])
        let bandRect = CGRect(x: mid - 6, y: cy - 13, width: 12, height: 26)
        ctx.fill(Path(bandRect), with: .linearGradient(band, startPoint: CGPoint(x: bandRect.minX, y: cy),
                                                       endPoint: CGPoint(x: bandRect.maxX, y: cy)))
        ctx.fill(Path(roundedRect: CGRect(x: mid - 0.75, y: cy - 13, width: 1.5, height: 26), cornerRadius: 0.75),
                 with: .color(Color.chromeIce))
    }
}

/// The tool dock: a snapping row of round glass buttons (icon + tiny caps label), built from LensTool.allCases so new
/// tools appear on their own; the active one sits centred, ringed in ice.
struct LensDock: View {
    let selected: LensTool
    let registry: LensHitRegistry
    let onPick: (LensTool) -> Void

    var body: some View {
        let edges = LinearGradient(stops: [
            Gradient.Stop(color: Color.black.opacity(0.0), location: 0),
            Gradient.Stop(color: Color.black, location: 0.1),
            Gradient.Stop(color: Color.black, location: 0.9),
            Gradient.Stop(color: Color.black.opacity(0.0), location: 1),
        ], startPoint: .leading, endPoint: .trailing)
        return GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(LensTool.allCases) { t in
                            LensDockButton(tool: t, on: t == selected) { onPick(t) }
                                .id(t.id)
                                .lensAirTarget("dock." + t.rawValue, registry, z: 2)
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, max(0, g.size.width / 2 - 31), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .onAppear { proxy.scrollTo(selected.id, anchor: .center) }
                .onChange(of: selected) { _, t in
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { proxy.scrollTo(t.id, anchor: .center) }
                }
            }
        }
        .frame(height: 72)
        .mask(edges)
    }
}

/// One dock button: a 44 pt glass circle with a light SF Symbol and a caps label; the active tool gets an ice ring
/// and a little light around it (a gradient, never a shadow).
struct LensDockButton: View {
    let tool: LensTool
    let on: Bool
    let action: () -> Void

    var body: some View {
        let halo = RadialGradient(colors: [Color.chromeIce.opacity(0.3), Color.chromeIce.opacity(0.0)], center: .center,
                                  startRadius: 18, endRadius: 31)
        return Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    if on {
                        Circle().fill(halo).frame(width: 62, height: 62)
                        Circle().strokeBorder(Color.chromeIce, lineWidth: 1.2).frame(width: 52, height: 52)
                    }
                    Image(systemName: tool.icon)
                        .font(.system(size: 17, weight: .light))
                        .foregroundStyle(on ? Color.white : Color.chromeText)
                        .frame(width: 44, height: 44)
                        .chromeGlassCircle()
                }
                .frame(width: 54, height: 54)
                Text(tool.title.uppercased())
                    .font(.system(size: 8, weight: on ? .medium : .regular))
                    .tracking(0.9)
                    .foregroundStyle(on ? Color.chromeText : Color.chromeText2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(tool.title)
        .accessibilityHint(tool.hint)
        .accessibilityAddTraits(on ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

// MARK: - Shutter

/// The shutter: a 78 pt glass ring with a chrome bezel around a dark crystal disc lit from inside. While Rose works the
/// crystal pulses brighter and a comet circles it; the ice ring tracks the real steps. Long-press = quick scan.
struct LensShutter: View {
    let busy: Bool
    let step: Int
    let registry: LensHitRegistry
    let onTap: () -> Void
    let onLong: () -> Void
    @State private var longFired = false

    var body: some View {
        let bezel = AngularGradient(gradient: Gradient(colors: [Color.white, Color.white.opacity(0.22),
                                                                Color.chromeIce.opacity(0.8), Color.white.opacity(0.9),
                                                                Color.white.opacity(0.18), Color.white]),
                                    center: .center, angle: .degrees(-35))
        let progress: CGFloat = CGFloat(min(5, max(0, step))) / 5.0
        return Button {
            if longFired {
                longFired = false
                return
            }
            Haptics.tap()
            onTap()
        } label: {
            ZStack {
                Color.clear
                    .frame(width: 78, height: 78)
                    .chromeGlassCircle()
                Circle()
                    .strokeBorder(bezel, lineWidth: 1.6)
                    .padding(3.5)
                LensCrystal(lit: busy)
                    .padding(9)
                if busy {
                    LensShutterPulse()
                        .padding(9)
                        .transition(.opacity)
                }
                if busy || step == 5 {
                    ZStack {
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(Color.chromeIce.opacity(0.25), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(Color.chromeIce, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    }
                    .rotationEffect(.degrees(-90))
                    .padding(1)
                    .animation(.easeOut(duration: 0.35), value: step)
                    .transition(.opacity)
                }
            }
            .frame(width: 78, height: 78)
            .frame(width: 84, height: 84)
            .contentShape(Circle())
        }
        .buttonStyle(LensShutterPress())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            longFired = true
            Haptics.select()
            onLong()
        })
        .animation(.easeOut(duration: 0.25), value: busy)
        .lensAirTarget("shutter", registry, z: 2)
        .accessibilityLabel(busy ? "Scanning" : "Scan")
        .accessibilityHint("Long-press for a quick scan of the live frame")
    }
}

/// The shutter sinks a little deeper than other buttons.
private struct LensShutterPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

/// A dark crystal disc lit from inside (ChromeOrb's glass, without its halo): blue-white light pooled low, black at the
/// edges, a specular window on top, a chrome rim and two glints. Static gradients; `lit` raises the inner light.
struct LensCrystal: View {
    var lit = false

    var body: some View {
        let glass = RadialGradient(colors: [Color(red: 0.42, green: 0.55, blue: 0.95), Color(red: 0.10, green: 0.13, blue: 0.30),
                                            Color(red: 0.02, green: 0.025, blue: 0.05), Color.black],
                                   center: UnitPoint(x: 0.5, y: 0.68), startRadius: 0, endRadius: 36)
        let rim = AngularGradient(gradient: Gradient(colors: [Color.white, Color.white.opacity(0.18), Color.chromeIce.opacity(0.75),
                                                              Color.white.opacity(0.9), Color.white.opacity(0.2), Color.white]),
                                  center: .center, angle: .degrees(-35))
        let shine = LinearGradient(colors: [Color.white.opacity(0.75), Color.white.opacity(0.0)], startPoint: .top,
                                   endPoint: .bottom)
        let core = RadialGradient(colors: [Color.chromeIce.opacity(0.55), Color.chromeIce.opacity(0.0)],
                                  center: UnitPoint(x: 0.5, y: 0.62), startRadius: 0, endRadius: 30)
        return GeometryReader { g in
            let s: CGFloat = min(g.size.width, g.size.height)
            ZStack {
                Circle().fill(glass)
                Circle().fill(core).opacity(lit ? 0.9 : 0.25)
                Ellipse()
                    .fill(shine)
                    .frame(width: s * 0.62, height: s * 0.2)
                    .offset(y: -s * 0.28)
                    .opacity(0.4)
                    .blendMode(.screen)
                Circle().strokeBorder(rim, lineWidth: 1.2)
                Circle()
                    .fill(Color.white)
                    .frame(width: s * 0.06, height: s * 0.06)
                    .offset(x: -s * 0.2, y: -s * 0.16)
                Circle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: s * 0.035, height: s * 0.035)
                    .offset(x: s * 0.16, y: s * 0.2)
            }
            .frame(width: s, height: s)
            .frame(width: g.size.width, height: g.size.height)
        }
        .animation(.easeOut(duration: 0.3), value: lit)
        .accessibilityHidden(true)
    }
}

/// While Rose works: the crystal's inner light breathes and a comet circles its rim (30 fps, only while busy).
struct LensShutterPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let comet = AngularGradient(gradient: Gradient(colors: [Color.chromeIce.opacity(0.0), Color.white]),
                                    center: .center, startAngle: .degrees(0), endAngle: .degrees(83))
        let glow = RadialGradient(colors: [Color.chromeIce.opacity(0.6), Color.chromeIce.opacity(0.0)],
                                  center: .center, startRadius: 0, endRadius: 30)
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            let breath: Double = reduceMotion ? 0.5 : 0.5 + 0.5 * sin(t * 4.2)
            let turn: Double = reduceMotion ? 0 : (t * 300).truncatingRemainder(dividingBy: 360)
            ZStack {
                Circle().fill(glow).opacity(0.15 + 0.45 * breath)
                Circle()
                    .trim(from: 0, to: 0.23)
                    .stroke(comet, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(turn))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The last scan, bottom-left: its photo in a small glass frame; tap to bring its card back.
struct LensThumbCard: View {
    @ObservedObject var deck: LensCardDeck
    let registry: LensHitRegistry
    let onOpen: () -> Void

    var body: some View {
        let last: LensRecord? = deck.history.first
        return Button {
            Haptics.tap()
            onOpen()
        } label: {
            ZStack {
                if let img = last?.thumb {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: last == nil ? "photo.on.rectangle.angled" : "sparkles")
                        .font(.system(size: 17, weight: .light))
                        .foregroundStyle(last == nil ? Color.chromeText3 : Color.chromeIce)
                }
            }
            .frame(width: 52, height: 52)
            .chromeGlass(radius: 14)
            .frame(width: 56, height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .disabled(last == nil)
        .opacity(last == nil ? 0.6 : 1)
        .lensAirTarget("thumb", registry, z: 2)
        .accessibilityLabel(last == nil ? "No scans yet" : "Last scan: " + (last?.title ?? ""))
    }
}

/// Voice commands (one utterance): the glass mic orb; while listening its rim brightens and a live waveform replaces
/// the glyph.
struct LensMicButton: View {
    @ObservedObject var speech: LiveSpeech
    let registry: LensHitRegistry
    let action: () -> Void

    var body: some View {
        let on: Bool = speech.listening
        return Button {
            Haptics.tap()
            action()
        } label: {
            LensMicOrb(listening: on, level: speech.level)
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(ChromePress())
        .lensAirTarget("ctl.mic", registry, z: 2)
        .accessibilityLabel(on ? "Stop listening" : "Voice command")
    }
}

/// ChromeMicOrb's dark glass sphere with an ice rim, with room for the live waveform.
struct LensMicOrb: View {
    let listening: Bool
    let level: CGFloat
    var size: CGFloat = 50

    var body: some View {
        let halo = RadialGradient(colors: [Color.chromeIce.opacity(listening ? 0.5 : 0.26), Color.chromeIce.opacity(0.0)],
                                  center: .center, startRadius: size * 0.42, endRadius: size * 0.8)
        let glass = RadialGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.20), Color.black],
                                   center: UnitPoint(x: 0.4, y: 0.35), startRadius: 1, endRadius: size * 0.6)
        let rim = AngularGradient(gradient: Gradient(colors: [Color.chromeIce, Color.white.opacity(0.25),
                                                              Color.chromeIce.opacity(0.9), Color.white,
                                                              Color.chromeIce.opacity(0.4), Color.chromeIce]),
                                  center: .center)
        return ZStack {
            Circle().fill(halo).frame(width: size * 1.5, height: size * 1.5)
            Circle().fill(glass)
            Circle().strokeBorder(rim, lineWidth: listening ? 1.8 : 1.3)
            Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1).padding(4)
            if listening {
                ChromeWaveform(level: level, bars: 12)
                    .frame(width: size * 0.58, height: size * 0.42)
            } else {
                Image(systemName: "mic")
                    .font(.system(size: size * 0.37, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.2), value: listening)
    }
}

/// What the mic is hearing right now, and any mic problem.
struct LensHeard: View {
    @ObservedObject var speech: LiveSpeech

    var body: some View {
        if speech.listening {
            let empty: Bool = speech.partial.isEmpty
            HStack(spacing: 9) {
                ChromeDot(color: .chromeIce, size: 6)
                Text(empty ? "Listening… say scan, read, measure, flip, or ask anything." : speech.partial)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(empty ? Color.chromeText2 : Color.chromeText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .chromeGlass(radius: 20)
            .allowsHitTesting(false)
        } else if let p = speech.problem {
            HStack(spacing: 8) {
                Image(systemName: "mic.slash")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.chromeWarm)
                Text(p)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .chromeGlass(radius: 18)
            .allowsHitTesting(false)
        }
    }
}

/// The real scan steps: capturing -> reading text (n lines) -> sending to Rose -> Rose analysing -> done in X s.
struct LensPhasePill: View {
    let phase: LensPhase
    let started: Date
    let onCancel: () -> Void

    var body: some View {
        let busy: Bool = phase.busy
        let done: Bool = isDone
        let failed: Bool = isFailed
        let dot: Color = failed ? Color.chromeWarm : (done ? Color.chromeOnline : Color.chromeIce)
        return HStack(spacing: 10) {
            ChromeDot(color: dot, size: 6)
            VStack(alignment: .leading, spacing: 2) {
                TimelineView(.periodic(from: started, by: 0.1)) { tl in
                    Text(label(tl.date))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .tracking(1.2)
                        .foregroundStyle(failed ? Color.chromeWarm : Color.chromeText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if busy || done {
                    ChromeProgress(value: busy ? nil : 1, height: 2)
                        .frame(width: 150)
                }
            }
            if busy {
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 26, height: 26)
                        .chromeInsetCircle()
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(ChromePress())
                .accessibilityLabel("Cancel the scan")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, busy ? 4 : 16)
        .frame(minHeight: 46)
        .chromeGlassCapsule()
    }

    private var isDone: Bool {
        if case .done = phase { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private func label(_ now: Date) -> String {
        let secs: Double = max(0, now.timeIntervalSince(started))
        switch phase {
        case .idle: return ""
        case .capturing: return "CAPTURING"
        case .reading: return "READING TEXT…"
        case .read(let lines, let codes):
            let c: String = codes > 0 ? " · \(codes) CODE\(codes == 1 ? "" : "S")" : ""
            return "READ \(lines) LINE\(lines == 1 ? "" : "S")" + c
        case .sending(let kb): return "SENDING TO ROSE · \(kb) KB"
        case .analysing: return String(format: "ROSE ANALYSING · %.1f s", secs)
        case .thinking: return String(format: "ROSE THINKING · %.1f s", secs)
        case .done(let s): return String(format: "DONE IN %.1f s", s)
        case .failed(let m): return m.uppercased()
        }
    }
}

// MARK: - Radial menu (open palm)

/// Glass circles around the palm, an ice ring and a fine dial; the centre closes it.
struct LensRadialLayer: View {
    let center: CGPoint
    let registry: LensHitRegistry
    let onPick: (String) -> Void
    @State private var shown = false

    private let items: [(key: String, icon: String, label: String)] = [
        (key: "scan", icon: "viewfinder", label: "Scan"),
        (key: "read", icon: "text.viewfinder", label: "Read"),
        (key: "objects", icon: "square.dashed.inset.filled", label: "Objects"),
        (key: "body", icon: "figure.arms.open", label: "Body"),
        (key: "flip", icon: "arrow.triangle.2.circlepath.camera", label: "Flip"),
        (key: "torch", icon: "flashlight.on.fill", label: "Torch")
    ]

    var body: some View {
        let shade = RadialGradient(colors: [Color.black.opacity(0.5), Color.black.opacity(0.0)], center: .center,
                                   startRadius: 40, endRadius: 160)
        let light = RadialGradient(colors: [Color.chromeIce.opacity(0.16), Color.chromeIce.opacity(0.0)], center: .center,
                                   startRadius: 4, endRadius: 110)
        return ZStack {
            Circle()
                .fill(shade)
                .frame(width: 320, height: 320)
                .position(center)
                .allowsHitTesting(false)
            Circle()
                .fill(light)
                .frame(width: 220, height: 220)
                .position(center)
                .allowsHitTesting(false)
            Circle()
                .stroke(Color.chromeIce.opacity(0.6), lineWidth: 0.9)
                .frame(width: 196, height: 196)
                .scaleEffect(shown ? 1 : 0.3)
                .position(center)
                .allowsHitTesting(false)
            LensTickShape(count: 60, majorEvery: 5, length: 2.5, majorLength: 6)
                .stroke(Color.white.opacity(0.32), lineWidth: 0.7)
                .frame(width: 244, height: 244)
                .rotationEffect(.degrees(shown ? 0 : -60))
                .opacity(shown ? 1 : 0)
                .position(center)
                .allowsHitTesting(false)
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                let a: Double = Double(i) / Double(items.count) * 2 * Double.pi - Double.pi / 2
                let r: CGFloat = shown ? 98 : 20
                let x: CGFloat = center.x + CGFloat(cos(a)) * r
                let y: CGFloat = center.y + CGFloat(sin(a)) * r
                LensRadialButton(icon: item.icon, label: item.label) { onPick(item.key) }
                    .lensAirTarget("radial." + item.key, registry, z: 10)
                    .position(x: x, y: y)
                    .opacity(shown ? 1 : 0)
            }
            LensRadialButton(icon: "xmark", label: nil, size: 40) { onPick("close") }
                .lensAirTarget("radial.close", registry, z: 10)
                .position(center)
        }
        .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { shown = true } }
    }
}

/// A round glass button for the radial menu, its caps label hanging under it (the circle stays centred on its spot).
struct LensRadialButton: View {
    let icon: String
    let label: String?
    var size: CGFloat = 50
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size * 0.36, weight: .light))
                .foregroundStyle(Color.chromeText)
                .frame(width: size, height: size)
                .chromeGlassCircle()
                .overlay(alignment: .bottom) {
                    if let label {
                        Text(label.uppercased())
                            .font(.system(size: 8, weight: .medium))
                            .tracking(1)
                            .foregroundStyle(Color.chromeText2)
                            .fixedSize()
                            .offset(y: 15)
                    }
                }
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Circle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label ?? "Close the menu")
    }
}

// MARK: - Tools presented over the Lens

struct LensToolHost: View {
    let sheet: LensSheet
    let lc: LensController

    var body: some View {
        switch sheet {
        case .text:
            LensTextTool(onClose: { lc.closeSheet() }, onAsk: { q, img in lc.ask(q, img) })
        case .measure:
            LensMeasureTool(onClose: { lc.closeSheet() })
        case .spatial:
            SpatialTool(onClose: { lc.closeSheet() })
        case .docs:
            LensDocsTool(onClose: { lc.closeSheet() }, onAsk: { q, img in lc.ask(q, img) })
        case .lookup(let img):
            LensLookUpTool(image: img, onClose: { lc.closeSheet() }, onAsk: { q, i in lc.ask(q, i) })
        case .lift(let img):
            LensLiftTool(image: img, onClose: { lc.closeSheet() }, onAsk: { q, i in lc.ask(q, i) })
        case .brand(let img):
            LensBrandTool(image: img, onClose: { lc.closeSheet() }, onAsk: { q, i in lc.ask(q, i) })
        case .translate:
            LensTranslateTool(onClose: { lc.closeSheet() }, onAsk: { q, img in lc.ask(q, img) })
        case .insight(let img):
            LensInsightTool(image: img, onClose: { lc.closeSheet() }, onAsk: { q, i in lc.ask(q, i) })
        case .count(let img):
            LensCountTool(image: img, onClose: { lc.closeSheet() }, onAsk: { q, i in lc.ask(q, i) })
        }
    }
}
