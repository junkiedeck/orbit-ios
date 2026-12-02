import Combine
import Metal
import SceneKit
import SwiftUI
import UIKit

// ORBIT HOLO STAGE (2026-11-28): the cinematic 3D stage as a real-time SceneKit renderer. HDR bloom, a glossy
// reflective floor, glowing pedestal rings, a volumetric beam, star dust, chromatic fringe and vignette, and a
// procedural hero (HoloStageWorld.swift; textures, materials and meshes in HoloStageArt.swift).
// 60 fps with 2x MSAA at the screen's native scale; scenes are built once per hero and cached; nothing runs Swift
// per frame (motion is SCNActions, node.speed and particles; tilt parallax arrives through Combine).
// still: one offscreen frame (4x MSAA) shown as an image, zero ongoing GPU. paused / app inactive: no rendering.

/// What stands on the stage.
enum HoloHero: String, CaseIterable {
    case orb        // crystal nebula orb in orbital rings (Core, Rose)
    case diamond    // faceted crystal octahedron (Decisions, brand moments)
    case lotus      // glowing crystal lotus (Briefing)
    case brain      // holographic neural sphere with firing pulses (Missions, thinking)
    case galaxy     // spiral galaxy of particles (Memory)
    case portal     // concentric ring tunnel + light beam (Capture, transitions)
    case mic        // listening orb with sound rings (Rose voice, Co-Pilot)
    case none       // floor, rings, beam and stars only
}

/// Camera framing presets.
enum HoloStageCamera {
    case standard   // hero centred, floor and pedestal visible
    case low        // hero higher, more floor (dashboards with panels at the bottom)
    case close      // hero large (intro, voice)
    case overhead   // looking down at the pedestal rings (list screens' header)
}

/// The cinematic 3D stage: reflective floor, glowing pedestal rings, light beam, stars, HDR bloom and the hero.
/// still: render once and show the image (zero ongoing cost, for list screens). paused: stop rendering.
struct HoloStage: View {
    var hero: HoloHero = .orb
    var energy: CGFloat = 0
    var tint: Color = .holoViolet
    var still = false
    var paused = false
    var camera: HoloStageCamera = .standard

    init(hero: HoloHero = .orb, energy: CGFloat = 0, tint: Color = .holoViolet, still: Bool = false,
         paused: Bool = false, camera: HoloStageCamera = .standard) {
        self.hero = hero
        self.energy = energy
        self.tint = tint
        self.still = still
        self.paused = paused
        self.camera = camera
    }

    var body: some View {
        Group {
            if still {
                // the still stage is the backdrop of the text screens (Missions, Memory, Decisions, Briefing,
                // Capture, Command): a veil keeps the hologram behind the words instead of glaring through them
                HoloStageStillView(hero: hero, energy: energy, tint: tint, camera: camera)
                    .overlay(Color.black.opacity(0.4))
            } else {
                HoloStageLiveView(hero: hero, energy: energy, tint: tint, paused: paused, camera: camera)
            }
        }
        .background(Color.holoVoid)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Live renderer

private struct HoloStageLiveView: View {
    let hero: HoloHero
    let energy: CGFloat
    let tint: Color
    let paused: Bool
    let camera: HoloStageCamera
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            HoloStageRenderer(hero: hero, energy: energy, tint: tint, paused: paused, camera: camera,
                              size: g.size, reduceMotion: reduceMotion)
        }
    }
}

private struct HoloStageRenderer: UIViewRepresentable {
    let hero: HoloHero
    let energy: CGFloat
    let tint: Color
    let paused: Bool
    let camera: HoloStageCamera
    let size: CGSize
    let reduceMotion: Bool

    func makeCoordinator() -> HoloStageLiveRig {
        HoloStageLiveRig()
    }

    func makeUIView(context: Context) -> HoloStageSCNView {
        let v = HoloStageSCNView(frame: .zero, options: nil)
        HoloStageArt.configure(v)
        let rig = context.coordinator
        rig.attach(v, hero: hero, camera: camera, size: size, reduceMotion: reduceMotion)
        let center = NotificationCenter.default
        rig.observe(resign: center.publisher(for: UIApplication.willResignActiveNotification),
                    active: center.publisher(for: UIApplication.didBecomeActiveNotification))
        rig.update(hero: hero, energy: energy, tint: UIColor(tint), paused: paused, camera: camera, size: size)
        return v
    }

    func updateUIView(_ v: HoloStageSCNView, context: Context) {
        context.coordinator.update(hero: hero, energy: energy, tint: UIColor(tint), paused: paused, camera: camera,
                                   size: size)
    }

    static func dismantleUIView(_ v: HoloStageSCNView, coordinator: HoloStageLiveRig) {
        coordinator.detach()
    }
}

/// SCNView that renders at the screen's native pixel scale.
final class HoloStageSCNView: SCNView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.screen {
            contentScaleFactor = screen.nativeScale
        }
    }
}

/// Owns one live stage: which cached world it shows, play/pause (incl. app inactive), tilt parallax.
final class HoloStageLiveRig {
    private weak var view: SCNView?
    private var world: HoloStageWorld?
    private var camera: HoloStageCamera = .standard
    private var size: CGSize = .zero
    private var paused = false
    private var appActive = true
    private var tiltOn = false
    private var reduceMotion = false
    private var bag = Set<AnyCancellable>()

    func attach(_ v: SCNView, hero: HoloHero, camera: HoloStageCamera, size: CGSize, reduceMotion: Bool) {
        view = v
        self.size = size
        self.reduceMotion = reduceMotion
        use(hero, camera: camera)
        guard !reduceMotion else { return }
        Tilt.shared.$value
            .sink { [weak self] t in self?.world?.setParallax(t) }
            .store(in: &bag)
    }

    func observe(resign: NotificationCenter.Publisher, active: NotificationCenter.Publisher) {
        resign
            .sink { [weak self] _ in self?.setAppActive(false) }
            .store(in: &bag)
        active
            .sink { [weak self] _ in self?.setAppActive(true) }
            .store(in: &bag)
    }

    func update(hero: HoloHero, energy: CGFloat, tint: UIColor, paused: Bool, camera: HoloStageCamera, size: CGSize) {
        if world?.hero != hero {
            use(hero, camera: camera)
        } else if camera != self.camera {
            self.camera = camera
            world?.setCamera(camera, animated: true)
        }
        if size != self.size {
            self.size = size
            world?.fit(size)
        }
        world?.apply(energy: energy, tint: tint)
        self.paused = paused
        refresh()
    }

    func detach() {
        bag.removeAll()
        if tiltOn {
            tiltOn = false
            Tilt.shared.stop()
        }
        view?.isPlaying = false
        view?.scene = nil
        if let w = world { HoloStageWorld.release(w) }
        world = nil
    }

    private func use(_ hero: HoloHero, camera: HoloStageCamera) {
        if let old = world {
            view?.scene = nil
            HoloStageWorld.release(old)
        }
        let w = HoloStageWorld.acquire(hero)
        w.prepare(camera: camera, drift: !reduceMotion)
        w.fit(size)
        world = w
        self.camera = camera
        view?.scene = w.scene
        view?.pointOfView = w.camNode
    }

    private func setAppActive(_ active: Bool) {
        appActive = active
        refresh()
    }

    private func refresh() {
        let live: Bool = !paused && appActive && world != nil
        if let v = view, v.isPlaying != live {
            v.rendersContinuously = live
            v.isPlaying = live
        }
        if live && !tiltOn && !reduceMotion {
            tiltOn = true
            Tilt.shared.start()
        } else if !live && tiltOn {
            tiltOn = false
            Tilt.shared.stop()
        }
    }
}

// MARK: - Still mode (one offscreen frame, cached)

private struct HoloStageStillView: View {
    let hero: HoloHero
    let energy: CGFloat
    let tint: Color
    let camera: HoloStageCamera
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { g in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                        .transition(.opacity)
                } else {
                    HoloBackground(tint: tint)
                }
            }
            .task(id: stillKey(g.size)) { await render(g.size) }
        }
    }

    private func stillKey(_ size: CGSize) -> String {
        let c: SIMD4<Float> = HoloStageArt.components(UIColor(tint))
        let tintKey = "\(Int(c.x * 255)),\(Int(c.y * 255)),\(Int(c.z * 255))"
        let sizeKey = "\(Int(size.width))x\(Int(size.height))@\(Int(displayScale * 10))"
        return "\(hero.rawValue)|\(String(describing: camera))|\(sizeKey)|\(tintKey)|\(Int(energy * 10))"
    }

    private func render(_ size: CGSize) async {
        guard size.width >= 2, size.height >= 2 else { return }
        let scale: CGFloat = max(1, displayScale)
        let px = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let img: UIImage? = await HoloStageStill.render(hero: hero, camera: camera, tint: UIColor(tint), energy: energy,
                                                        pixels: px, key: stillKey(size))
        guard !Task.isCancelled, let img else { return }
        withAnimation(.easeOut(duration: 0.35)) { image = img }
    }
}

enum HoloStageStill {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 6
        return c
    }()
    private static let queue = DispatchQueue(label: "orbit.holostage.still", qos: .userInitiated)

    static func render(hero: HoloHero, camera: HoloStageCamera, tint: UIColor, energy: CGFloat, pixels: CGSize,
                       key: String) async -> UIImage? {
        let k = key as NSString
        if let hit = HoloStageStill.cache.object(forKey: k) { return hit }
        return await withCheckedContinuation { (done: CheckedContinuation<UIImage?, Never>) in
            HoloStageStill.queue.async {
                if let hit = HoloStageStill.cache.object(forKey: k) {
                    done.resume(returning: hit)
                    return
                }
                let img: UIImage? = HoloStageStill.snapshot(hero: hero, camera: camera, tint: tint, energy: energy,
                                                            pixels: pixels)
                if let img { HoloStageStill.cache.setObject(img, forKey: k) }
                done.resume(returning: img)
            }
        }
    }

    /// A fresh (uncached) world rendered once offscreen at the native pixel size.
    private static func snapshot(hero: HoloHero, camera: HoloStageCamera, tint: UIColor, energy: CGFloat,
                                 pixels: CGSize) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let world = HoloStageWorld(hero: hero, still: true)
        world.prepare(camera: camera, drift: false)
        world.fit(pixels)
        world.apply(energy: energy, tint: tint)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = world.scene
        renderer.pointOfView = world.camNode
        return renderer.snapshot(atTime: 1.5, with: pixels, antialiasingMode: .multisampling4X)
    }
}

// MARK: - Intro

/// The opening sequence (replaces the old cinema intro). Calls onDone when finished or tapped.
/// 4.5 s: out of black, the camera flies through the portal's ring tunnel (bloom spikes at the beam), a white flash,
/// the crystal orb on its pedestal, then ORBIT with a light glint. Reduce Motion: a short fade to the orb.
struct HoloIntroView: View {
    let onDone: () -> Void

    init(onDone: @escaping () -> Void) {
        self.onDone = onDone
    }

    @State private var director = HoloStageIntroDirector()
    @State private var veil: Double = 1
    @State private var flash: Double = 0
    @State private var titleOn = false
    @State private var glint = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.holoVoid
            GeometryReader { g in
                HoloStageIntroScene(director: director, size: g.size)
            }
            Color.black.opacity(veil)
                .allowsHitTesting(false)
            Color.white.opacity(flash)
                .allowsHitTesting(false)
            VStack(spacing: 12) {
                Spacer()
                titleView
                HoloLabel("INTELLIGENCE ONLINE")
                    .opacity(titleOn ? 1 : 0)
                    .offset(y: titleOn ? 0 : 8)
            }
            .padding(.bottom, 120)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task { await run() }
    }

    private var titleView: some View {
        HoloTitle("ORBIT", size: 46)
            .overlay {
                GeometryReader { g in
                    let w: CGFloat = g.size.width
                    LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(0.95), Color.white.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: w * 0.42)
                        .offset(x: glint ? w * 1.1 : -w * 0.5)
                }
                .mask {
                    Text("ORBIT")
                        .font(.system(size: 46, weight: .ultraLight))
                        .tracking(6)
                }
            }
            .opacity(titleOn ? 1 : 0)
            .scaleEffect(titleOn ? 1 : 0.94)
    }

    private func run() async {
        if reduceMotion {
            director.reveal(animated: false)
            SoundFX.shared.play(.visionOn, volume: 0.7)
            withAnimation(.easeOut(duration: 0.6)) { veil = 0 }
            withAnimation(.easeOut(duration: 0.6).delay(0.25)) { titleOn = true }
            guard await hold(1.7) else { return }
            finish()
            return
        }
        SoundFX.shared.play(.visionOn, volume: 0.8)
        withAnimation(.easeOut(duration: 0.45)) { veil = 0 }
        guard await hold(0.3) else { return }
        director.fly(2.0)
        SoundFX.shared.play(.scan, volume: 0.7)
        guard await hold(1.86) else { return }
        withAnimation(.easeIn(duration: 0.1)) { flash = 1 }
        guard await hold(0.12) else { return }
        director.reveal(animated: true)
        SoundFX.shared.play(.done, volume: 0.9)
        withAnimation(.easeOut(duration: 0.8)) { flash = 0 }
        guard await hold(0.3) else { return }
        withAnimation(.easeOut(duration: 0.7)) { titleOn = true }
        withAnimation(.easeInOut(duration: 1.1).delay(0.25)) { glint = true }
        guard await hold(1.92) else { return }
        finish()
    }

    /// Waits; false if the view went away or the intro was skipped.
    private func hold(_ seconds: Double) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return !Task.isCancelled && !director.isFinished
    }

    private func finish() {
        guard director.finishOnce() else { return }
        onDone()
    }
}

private struct HoloStageIntroScene: UIViewRepresentable {
    let director: HoloStageIntroDirector
    let size: CGSize

    func makeCoordinator() -> HoloStageIntroDirector {
        director
    }

    func makeUIView(context: Context) -> HoloStageSCNView {
        let v = HoloStageSCNView(frame: .zero, options: nil)
        HoloStageArt.configure(v)
        v.isUserInteractionEnabled = false
        context.coordinator.attach(v, size: size)
        return v
    }

    func updateUIView(_ v: HoloStageSCNView, context: Context) {
        context.coordinator.fit(size)
    }

    static func dismantleUIView(_ v: HoloStageSCNView, coordinator: HoloStageIntroDirector) {
        coordinator.teardown()
    }
}

/// Runs the intro's 3D: the portal world for the flight, the orb world for the reveal (both from the cache).
final class HoloStageIntroDirector {
    private weak var view: SCNView?
    private var portal: HoloStageWorld?
    private var orb: HoloStageWorld?
    private var finished = false
    private var pendingReveal: Bool?     // reveal asked for before the view existed

    var isFinished: Bool { finished }

    func attach(_ v: SCNView, size: CGSize) {
        guard portal == nil else { return }
        view = v
        defer {
            if let animated = pendingReveal {
                pendingReveal = nil
                reveal(animated: animated)
            }
        }
        let p = HoloStageWorld.acquire(.portal)
        let o = HoloStageWorld.acquire(.orb)
        p.prepare(camera: .standard, drift: false)
        p.apply(energy: 0.4, tint: HoloStageArt.violet)
        p.introStart()
        o.prepare(camera: .close, drift: false)
        o.apply(energy: 0.6, tint: HoloStageArt.violet)
        p.fit(size)
        o.fit(size)
        portal = p
        orb = o
        v.scene = p.scene
        v.pointOfView = p.camNode
        v.prepare([o.scene], completionHandler: nil)     // compile the orb's shaders during the flight
        v.rendersContinuously = true
        v.isPlaying = true
    }

    func fit(_ size: CGSize) {
        portal?.fit(size)
        orb?.fit(size)
    }

    func fly(_ duration: Double) {
        portal?.introFly(duration)
    }

    func reveal(animated: Bool) {
        guard let v = view, let o = orb else {
            pendingReveal = animated
            return
        }
        o.prepare(camera: .close, drift: true)
        if animated { o.introReveal() }
        v.scene = o.scene
        v.pointOfView = o.camNode
    }

    /// True the first time only, so onDone fires once.
    func finishOnce() -> Bool {
        if finished { return false }
        finished = true
        return true
    }

    func teardown() {
        view?.isPlaying = false
        view?.scene = nil
        if let p = portal { HoloStageWorld.release(p) }
        if let o = orb { HoloStageWorld.release(o) }
        portal = nil
        orb = nil
    }
}
