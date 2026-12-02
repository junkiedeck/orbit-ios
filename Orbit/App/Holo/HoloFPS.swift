import QuartzCore
import SwiftUI
import UIKit

/// The real frame rate, measured with CADisplayLink (shown only with the launch argument `-orbitFPS 1`, or when
/// UserDefaults "orbitFPS" is true). Used to prove 60 fps on the phone instead of guessing.
final class OrbitFPSCounter: ObservableObject {
    @Published private(set) var fps: Int = 0
    @Published private(set) var worstMs: Int = 0
    private var link: CADisplayLink?
    private var frames = 0
    private var started: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var worst: CFTimeInterval = 0

    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ l: CADisplayLink) {
        let now: CFTimeInterval = l.timestamp
        if started == 0 { started = now; last = now; return }
        worst = max(worst, now - last)
        last = now
        frames += 1
        if now - started >= 1 {
            fps = Int((Double(frames) / (now - started)).rounded())
            worstMs = Int((worst * 1000).rounded())
            frames = 0
            started = now
            worst = 0
        }
    }
}

/// Put anywhere (Home's root does): when the meter is switched on it installs its own window above everything,
/// so it stays visible over full-screen covers (Core, Lens, Rose) and never takes a touch.
struct OrbitFPSMeter: View {
    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onAppear { OrbitFPSOverlay.installIfNeeded() }
    }
}

/// The meter's own top-level window (alert level, touch-transparent).
enum OrbitFPSOverlay {
    private static var window: UIWindow?

    @MainActor
    static func installIfNeeded() {
        guard window == nil, UserDefaults.standard.bool(forKey: "orbitFPS") else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = OrbitPassthroughWindow(windowScene: scene)
        w.windowLevel = UIWindow.Level.alert + 1
        w.backgroundColor = .clear
        let host = UIHostingController(rootView: OrbitFPSMeterContent())
        host.view.backgroundColor = .clear
        w.rootViewController = host
        w.isHidden = false
        window = w
    }
}

/// A window that never takes touches (they fall through to the app below).
final class OrbitPassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

struct OrbitFPSMeterContent: View {
    @StateObject private var counter = OrbitFPSCounter()

    var body: some View {
        Text("\(counter.fps) FPS · worst \(counter.worstMs) ms")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(counter.fps >= 58 ? Color.green : (counter.fps >= 45 ? Color.yellow : Color.red))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.black.opacity(0.7), in: Capsule())
            .padding(.top, 52).padding(.trailing, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .allowsHitTesting(false)
            .onAppear { counter.start() }
            .onDisappear { counter.stop() }
    }
}
