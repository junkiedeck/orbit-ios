import AVFoundation
import CoreHaptics
import SwiftUI
import UIKit

/// ORBIT 2.0 launch moment. With `intro.mp4` in the bundle (a 4 s Blender film, art/orbit_render.py --hero intro):
/// out of black the camera flies in from deep space around the sphere, the beam ignites in a flare burst at 1.53 s,
/// and the shot settles exactly on the first frame of `home_bg` (the Home background, paused underneath, takes over).
/// The intro sound (SoundFX .intro) and a haptic score start the moment the film does; the ORBIT wordmark resolves
/// as the camera settles. A tap skips. Without the film, or with Reduce Motion, the drawn version plays instead.
struct ShellIntro: View {
    var onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let film = ChromeAssets.video("intro"), !reduceMotion {
            ShellIntroFilm(url: film, onDone: onDone)
        } else {
            ShellIntroDrawn(onDone: onDone)
        }
    }
}

extension Notification.Name {
    /// Settings -> "Play the intro now".
    static let orbitReplayIntro = Notification.Name("orbitReplayIntro")
}

/// The intro plays on launch unless Settings turned it off (UserDefaults "orbitIntroOn", default on) or a screenshot
/// run passed `-orbitNoIntro 1`.
enum ShellIntroPrefs {
    static var enabled: Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: "orbitNoIntro") { return false }
        return d.object(forKey: "orbitIntroOn") as? Bool ?? true
    }
}

// MARK: - The film

private struct ShellIntroFilm: View {
    let url: URL
    var onDone: () -> Void
    @State private var started = false
    @State private var mark = false
    @State private var markOut = false
    @State private var finished = false

    private static let ignite: Double = 92.0 / 60.0         // frame 93 of the film

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                ShellIntroPlayer(url: url, onStart: begin, onEnd: finish)
                ShellWordmark(on: mark && !markOut, settled: mark)
                    .position(x: g.size.width / 2, y: g.size.height * 0.5)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ORBIT")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double-tap to skip the intro")
        .task {
            // the film should be rolling within moments; if it never starts, don't hold the app
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !started { finish() }
        }
    }

    private func begin() {
        guard !started, !finished else { return }
        started = true
        SoundFX.shared.play(.intro, volume: 0.95)
        ShellIntroHaptics.play(ignite: ShellIntroFilm.ignite)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.25) {
            guard !finished else { return }
            withAnimation(.easeOut(duration: 0.6)) { mark = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.45) {
            guard !finished else { return }
            withAnimation(.easeIn(duration: 0.45)) { markOut = true }
        }
    }

    private func skip() {
        ShellIntroHaptics.stop()
        SoundFX.shared.holdForMic()       // stops whatever is playing (the intro score)
        SoundFX.shared.release()
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onDone()
    }
}

/// "ORBIT" over "PERSONAL INTELLIGENCE OS": thin, widely tracked, closing its tracking as it appears.
private struct ShellWordmark: View {
    var on: Bool
    var settled: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text("ORBIT")
                .font(.system(size: 30, weight: .ultraLight))
                .tracking(settled ? 14 : 30)
            Text("PERSONAL INTELLIGENCE OS")
                .font(.system(size: 10, weight: .medium))
                .tracking(4)
                .opacity(0.55)
        }
        .foregroundStyle(Color.white)
        .opacity(on ? 1 : 0)
        .allowsHitTesting(false)
    }
}

/// Plays the film once (muted, aspect fill) and holds its last frame. `onStart` fires when frames are really moving.
private struct ShellIntroPlayer: UIViewRepresentable {
    let url: URL
    var onStart: () -> Void
    var onEnd: () -> Void

    func makeUIView(context: Context) -> ShellIntroPlayerView {
        let v = ShellIntroPlayerView()
        v.start(url: url, onStart: onStart, onEnd: onEnd)
        return v
    }

    func updateUIView(_ v: ShellIntroPlayerView, context: Context) {}

    static func dismantleUIView(_ v: ShellIntroPlayerView, coordinator: ()) {
        v.stop()
    }
}

final class ShellIntroPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    private var player: AVPlayer?
    private var statusWatch: NSKeyValueObservation?
    private var endWatch: NSObjectProtocol?
    private var didStart = false

    func start(url: URL, onStart: @escaping () -> Void, onEnd: @escaping () -> Void) {
        backgroundColor = .black
        isUserInteractionEnabled = false
        let p = AVPlayer(url: url)
        p.isMuted = true
        p.preventsDisplaySleepDuringVideoPlayback = false
        p.actionAtItemEnd = .pause                  // hold the last frame: it IS the first frame of the Home loop
        player = p
        if let pl = layer as? AVPlayerLayer {
            pl.videoGravity = .resizeAspectFill
            pl.player = p
        }
        statusWatch = p.observe(\.timeControlStatus, options: [.new]) { [weak self] pl, _ in
            guard pl.timeControlStatus == .playing else { return }
            Task { @MainActor in
                guard let self, !self.didStart else { return }
                self.didStart = true
                onStart()
            }
        }
        endWatch = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem,
                                                          queue: .main) { _ in
            onEnd()
        }
        p.play()
    }

    func stop() {
        statusWatch?.invalidate()
        statusWatch = nil
        if let e = endWatch {
            NotificationCenter.default.removeObserver(e)
        }
        endWatch = nil
        player?.pause()
        (layer as? AVPlayerLayer)?.player = nil
        player = nil
    }
}

/// The intro's haptic score: a rumble that builds toward the ignition, the hit, its fall, the wordmark's tick.
enum ShellIntroHaptics {
    private static var engine: CHHapticEngine?
    private static var player: CHHapticPatternPlayer?

    static func play(ignite: Double) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                engine = try CHHapticEngine()
                engine?.isAutoShutdownEnabled = true
            }
            try engine?.start()
            let rumble = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.5),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.12)],
                relativeTime: 0.1, duration: max(0.2, ignite - 0.1))
            let rise = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 0.08), .init(relativeTime: max(0.2, ignite - 0.1), value: 0.9)],
                relativeTime: 0.1)
            let hit = CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.75)], relativeTime: ignite)
            let tail = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.6),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)],
                relativeTime: ignite + 0.02, duration: 0.8)
            let fall = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 1.0), .init(relativeTime: 0.75, value: 0.05), .init(relativeTime: 0.8, value: 1.0)],
                relativeTime: ignite + 0.02)
            let tick = CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.4),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.9)], relativeTime: 2.35)
            let pattern = try CHHapticPattern(events: [rumble, hit, tail, tick], parameterCurves: [rise, fall])
            player = try engine?.makePlayer(with: pattern)
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }

    static func stop() {
        try? player?.stop(atTime: CHHapticTimeImmediate)
        player = nil
    }
}

// MARK: - The drawn version (no film in the bundle, or Reduce Motion)

/// Out of the black a hairline of light draws down and charges at the sphere; the charge lands (Haptics.ignite) and
/// the world opens outward from the sphere while the wordmark resolves. About 1.9 s; Reduce Motion simply fades.
private struct ShellIntroDrawn: View {
    var onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var beam: CGFloat = 0
    @State private var charge: CGFloat = 0
    @State private var reveal: CGFloat = 0
    @State private var mark = false
    @State private var markOut = false
    @State private var finished = false

    private let focus = UnitPoint(x: 0.5, y: 0.235)     // where the sphere sits in home_bg

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            let fx: CGFloat = w * focus.x
            let fy: CGFloat = h * focus.y
            let far: CGFloat = sqrt(w * w + h * h)
            ZStack {
                IntroCurtain(radius: reveal * far, center: focus, feather: 170)
                Rectangle()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.0), Color.white.opacity(0.95)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 1.5, height: max(1, fy * beam))
                    .position(x: fx, y: fy * beam / 2)
                    .opacity(Double(1 - reveal))
                Circle()
                    .fill(RadialGradient(colors: [Color.white, Color.holoIce.opacity(0.35), Color.clear],
                                         center: .center, startRadius: 0, endRadius: 60))
                    .frame(width: 120, height: 120)
                    .scaleEffect(0.2 + charge * 0.8)
                    .opacity(Double(charge) * Double(1 - reveal * 0.7))
                    .position(x: fx, y: fy)
                ShellWordmark(on: mark && !markOut, settled: mark)
                    .position(x: fx, y: h * 0.5)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ORBIT")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double-tap to skip the intro")
        .task { await run() }
    }

    @MainActor
    private func run() async {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.5)) { reveal = 1 }
            try? await Task.sleep(nanoseconds: 550_000_000)
            finish()
            return
        }
        Haptics.ignite()
        withAnimation(.easeIn(duration: 0.42)) { beam = 1 }
        withAnimation(.easeIn(duration: 0.45)) { charge = 1 }
        try? await Task.sleep(nanoseconds: 450_000_000)
        if Task.isCancelled || finished { return }
        withAnimation(.easeOut(duration: 1.15)) { reveal = 1 }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled || finished { return }
        withAnimation(.easeOut(duration: 0.55)) { mark = true }
        try? await Task.sleep(nanoseconds: 850_000_000)
        if Task.isCancelled || finished { return }
        withAnimation(.easeIn(duration: 0.3)) { markOut = true }
        try? await Task.sleep(nanoseconds: 320_000_000)
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onDone()
    }
}

/// Black, with a soft-edged hole that grows from `center` (radius animates).
private struct IntroCurtain: View, Animatable {
    var radius: CGFloat
    var center: UnitPoint
    var feather: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    var body: some View {
        if radius < 1 {
            Color.black
        } else {
            Color.black.mask {
                RadialGradient(colors: [Color.clear, Color.black], center: center,
                               startRadius: max(0, radius - feather), endRadius: radius)
            }
        }
    }
}
