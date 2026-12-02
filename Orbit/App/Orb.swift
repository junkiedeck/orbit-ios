import CoreHaptics
import CoreMotion
import SwiftUI
import UIKit

/// Rose's orb, drawn every frame on the GPU (Shaders.metal). Pauses itself when not visible.
struct OrbView: View {
    var level: CGFloat = 0
    var energy: CGFloat = 0
    var tilt: CGSize = .zero
    var paused = false
    var fps: Double = 60
    /// Shaded at this fraction of full resolution, then scaled up: the plasma is soft, so 0.6 looks the same
    /// and costs ~1/3 of the GPU (measured on the 16e: 88% -> well under half).
    var quality: CGFloat = 0.6
    @State private var start = Date()

    var body: some View {
        GeometryReader { g in
            let w = g.size.width * quality, h = g.size.height * quality
            TimelineView(.animation(minimumInterval: fps >= 60 ? nil : 1.0 / fps, paused: paused)) { tl in
                let t = Float(tl.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 3600))
                Rectangle()
                    .fill(.white)
                    .colorEffect(ShaderLibrary.roseOrb(.float2(CGSize(width: w, height: h)), .float(t),
                                                       .float(Float(level)), .float2(tilt), .float(Float(energy))))
                    .frame(width: w, height: h)
            }
            .scaleEffect(1 / quality, anchor: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The Deck's living background.
struct AuroraView: View {
    var paused = false
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: true)) { tl in   // drawn once: a moving backdrop would
            // force every glass card above it to re-blur each frame (that was 90% GPU); the orb carries the motion
            let t = Float(tl.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 3600))
            GeometryReader { g in
                Rectangle().fill(.black).colorEffect(ShaderLibrary.roseAurora(.float2(g.size), .float(t)))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Phone tilt -> parallax and the orb's light (CoreMotion, 60 Hz, smoothed). Runs only while someone watches.
final class Tilt: ObservableObject {
    static let shared = Tilt()
    @Published var value: CGSize = .zero
    private let mm = CMMotionManager()
    private var users = 0

    func start() {
        users += 1
        guard users == 1, mm.isDeviceMotionAvailable else { return }
        mm.deviceMotionUpdateInterval = 1.0 / 60.0
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let a = m?.attitude else { return }
            let x = CGFloat(max(-0.6, min(0.6, a.roll))) / 0.6
            let y = CGFloat(max(-0.6, min(0.6, a.pitch - 0.6))) / 0.6       // phones are held tilted ~35 degrees
            let v = CGSize(width: self.value.width * 0.85 + x * 0.15, height: self.value.height * 0.85 + y * 0.15)
            if abs(v.width - self.value.width) + abs(v.height - self.value.height) > 0.002 { self.value = v }
        }
    }

    func stop() {
        users = max(0, users - 1)
        if users == 0 { mm.stopDeviceMotionUpdates() }
    }
}

/// Haptics that feel designed, not default.
enum Haptics {
    private static var engine: CHHapticEngine?

    static func ignite() {
        SoundFX.shared.play(.power, volume: 0.8)
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            return
        }
        do {
            if engine == nil {
                engine = try CHHapticEngine()
                engine?.isAutoShutdownEnabled = true
            }
            try engine?.start()
            let rise = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2)], relativeTime: 0, duration: 0.45)
            let curve = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 0.2), .init(relativeTime: 0.45, value: 1.0)], relativeTime: 0)
            let hit = CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.7)], relativeTime: 0.47)
            let player = try engine?.makePlayer(with: CHHapticPattern(events: [rise, hit], parameterCurves: [curve]))
            try player?.start(atTime: 0)
        } catch {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }

    static func tap() { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8); SoundFX.shared.play(.tap, volume: 0.55) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged(); SoundFX.shared.play(.tick, volume: 0.45) }
}

/// Cold-launch moment: the crystal orb ignites out of the void inside its light, "ROSE" resolves in ice and violet,
/// then the Deck. Under a second; tap skips. (ORBIT HOLO: no gold plasma, no animated blur.)
struct IntroView: View {
    var done: () -> Void
    @State private var grow = false
    @State private var title = false
    @State private var leave = false

    var body: some View {
        let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.45), Color.holoBlue.opacity(0.12), Color.clear],
                                  center: .center, startRadius: 40, endRadius: 260)
        let beam = LinearGradient(colors: [Color.holoIce.opacity(0.0), Color.holoIce.opacity(0.65), Color.holoIce.opacity(0.0)],
                                  startPoint: .top, endPoint: .bottom)
        return ZStack {
            Color.holoVoid.ignoresSafeArea()
            Rectangle()
                .fill(beam)
                .frame(width: 1.2)
                .ignoresSafeArea()
                .opacity(grow ? 0.8 : 0)
            Circle()
                .fill(halo)
                .frame(width: 520, height: 520)
                .opacity(grow ? 1 : 0)
            HoloOrbView(energy: grow ? 0.55 : 0.2, paused: leave)
                .frame(width: 240, height: 240)
                .overlay { Circle().strokeBorder(Holo.rim, lineWidth: 1).opacity(0.55) }
                .scaleEffect(grow ? 1 : 0.15)
                .opacity(grow ? 1 : 0)
            Text("ROSE")
                .font(.system(size: 15, weight: .light))
                .tracking(title ? 14 : 2)
                .foregroundStyle(Holo.title)
                .opacity(title ? 1 : 0)
                .offset(y: 190)
        }
        .opacity(leave ? 0 : 1)
        .scaleEffect(leave ? 1.08 : 1)
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .onAppear {
            Haptics.ignite()
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) { grow = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.2)) { title = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) { finish() }
        }
    }

    private func finish() {
        guard !leave else { return }
        withAnimation(.easeIn(duration: 0.28)) { leave = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { done() }
    }
}

/// Screen-edge light while Rose listens or talks (Shaders.metal edgeGlow). `on` fades it in and out.
struct EdgeGlow: View {
    var level: CGFloat
    var on: Bool
    @State private var start = Date()
    @State private var fade: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: fade == 0 && !on)) { tl in
            let t = Float(tl.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 3600))
            GeometryReader { g in
                Rectangle().fill(.white)
                    .colorEffect(ShaderLibrary.edgeGlow(.float2(g.size), .float(t), .float(Float(level)),
                                                        .float(47), .float(1)))
            }
        }
        .opacity(fade)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: on, initial: true) { _, v in withAnimation(.easeInOut(duration: 0.5)) { fade = v ? 1 : 0 } }
    }
}
