import ARKit
import Combine
import CoreLocation
import MapKit
import RealityKit
import SwiftUI
import UIKit
import WebKit
import simd

// MARK: - STOREFRONT: see the business before you walk in, then show the owner their new site on their own building.
//
//   StorefrontLookAround(coord:)                    Apple Look Around street-level imagery of a spot, in a glass frame.
//   StorefrontARView(siteURL:businessName:)         full-screen AR: their preview website hangs on their storefront as a
//                                                   glowing 1.2 m panel. Snap a photo and text it to the owner.
//
// The AR view needs NSCameraUsageDescription in Info.plist.

// MARK: - Look Around

private enum StorefrontLookPhase { case loading, ready, empty, failed }

/// Street-level imagery of one spot (Apple Look Around). Tap it to walk the block full screen.
struct StorefrontLookAround: View {
    let coord: CLLocationCoordinate2D
    let height: CGFloat
    @State private var scene: MKLookAroundScene?
    @State private var phase: StorefrontLookPhase = .loading
    @State private var attempt = 0

    init(coord: CLLocationCoordinate2D, height: CGFloat = 230) {
        self.coord = coord
        self.height = height
    }

    private var key: String { "\(coord.latitude),\(coord.longitude),\(attempt)" }

    var body: some View {
        ZStack {
            Color.holoVoid
            switch phase {
            case .loading:
                StorefrontLookShimmer()
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "binoculars.fill").font(.system(size: 22, weight: .light))
                                .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac],
                                                                startPoint: .top, endPoint: .bottom))
                            HoloLabel("Finding the street view", tint: .holoIce)
                        }
                    }
                    .transition(.opacity)
            case .ready:
                LookAroundPreview(initialScene: scene)
                    .id(key)
                    .overlay(alignment: .bottomLeading) { readyTag }
                    .transition(.opacity)
            case .empty:
                message(icon: "eye.slash", title: "No street view here",
                        detail: "Apple hasn't photographed this street yet. The satellite map still works.", retry: false)
            case .failed:
                message(icon: "binoculars", title: "Street view isn't available",
                        detail: "No imagery here, or no signal right now.", retry: true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(height - 10, 60))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { frameOverlay }
        .padding(5)
        .holoGlass(23, tint: phase == .ready ? .holoBlue : .holoViolet)
        .task(id: key) { await load() }
    }

    private var readyTag: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.orbitGood).frame(width: 6, height: 6)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5))
            Text("STREET VIEW").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(2)
                .foregroundStyle(Color.holoIce)
            Text("tap to walk the block").font(.system(size: 10, weight: .medium)).foregroundStyle(Color.holoIce.opacity(0.7))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.holoVoid.opacity(0.7), in: Capsule())
        .overlay(Capsule().strokeBorder(Holo.rim, lineWidth: 0.6))
        .padding(10)
        .allowsHitTesting(false)
    }

    /// The bright holo rim, plus ice viewfinder corners.
    private var frameOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Holo.rim, lineWidth: 1)
            StorefrontCorners()
                .stroke(Color.holoIce.opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .allowsHitTesting(false)
    }

    private func message(icon: String, title: String, detail: String, retry: Bool) -> some View {
        VStack(spacing: 8) {
            if height >= 170 {          // the 130 pt card on the city map has no room for it: the Try again button got clipped
                Image(systemName: icon).font(.system(size: 26, weight: .light))
                    .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac], startPoint: .top, endPoint: .bottom))
            }
            Text(title).font(.system(size: 17, weight: .light)).tracking(1).foregroundStyle(.white)
            Text(detail).font(.caption).foregroundStyle(Color.holoIce.opacity(0.7)).multilineTextAlignment(.center)
                .lineLimit(height >= 170 ? 3 : 2).minimumScaleFactor(0.85)
            if retry {
                Button {
                    Haptics.tap()
                    attempt += 1
                } label: {
                    Label("Try again", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .storefrontCrystal(Capsule(style: .continuous), tint: .holoBlue)
                }
                .buttonStyle(PressScale())
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 24)
        .transition(.opacity)
    }

    private func load() async {
        scene = nil
        phase = .loading
        let request = MKLookAroundSceneRequest(coordinate: coord)
        do {
            let found = try await request.scene
            guard !Task.isCancelled else { return }
            scene = found
            withAnimation(.easeOut(duration: 0.5)) { phase = found == nil ? .empty : .ready }
            if found != nil { SoundFX.shared.play(.whoosh, volume: 0.3) }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { phase = .failed }
        }
    }
}

/// Loading state: a holo street grid in perspective rushing toward you under a sweeping light band.
/// Only on screen for the second or two Look Around takes, and capped at 30 fps.
private struct StorefrontLookShimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let vp = CGPoint(x: w / 2, y: h * 0.42)
                var rays = Path()
                for i in 0...10 {
                    let x = w * CGFloat(i) / 10
                    rays.move(to: vp)
                    rays.addLine(to: CGPoint(x: x * 2 - w / 2, y: h))
                }
                ctx.stroke(rays, with: .color(Color.holoViolet.opacity(0.16)), lineWidth: 0.6)
                for i in 0..<8 {
                    let k = (Double(i) / 8 + t * 0.25).truncatingRemainder(dividingBy: 1)
                    let y = vp.y + (h - vp.y) * CGFloat(k * k)
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: w, y: y))
                    ctx.stroke(line, with: .color(Color.holoBlue.opacity(0.05 + 0.18 * k)), lineWidth: 0.6)
                }
                var horizon = Path()
                horizon.move(to: CGPoint(x: 0, y: vp.y))
                horizon.addLine(to: CGPoint(x: w, y: vp.y))
                ctx.stroke(horizon, with: .color(Color.holoLilac.opacity(0.45)), lineWidth: 0.8)
                let sx = CGFloat((t * 0.55).truncatingRemainder(dividingBy: 1)) * (w + 240) - 120
                ctx.fill(Path(CGRect(x: sx - 120, y: 0, width: 240, height: h)),
                         with: .linearGradient(Gradient(colors: [.clear, Color.holoIce.opacity(0.10), .clear]),
                                               startPoint: CGPoint(x: sx - 120, y: 0), endPoint: CGPoint(x: sx + 120, y: 0)))
            }
        }
    }
}

/// Four viewfinder corners.
private struct StorefrontCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let a = rect.insetBy(dx: 9, dy: 9)
        let l: CGFloat = 14
        var p = Path()
        p.move(to: CGPoint(x: a.minX, y: a.minY + l)); p.addLine(to: CGPoint(x: a.minX, y: a.minY)); p.addLine(to: CGPoint(x: a.minX + l, y: a.minY))
        p.move(to: CGPoint(x: a.maxX - l, y: a.minY)); p.addLine(to: CGPoint(x: a.maxX, y: a.minY)); p.addLine(to: CGPoint(x: a.maxX, y: a.minY + l))
        p.move(to: CGPoint(x: a.maxX, y: a.maxY - l)); p.addLine(to: CGPoint(x: a.maxX, y: a.maxY)); p.addLine(to: CGPoint(x: a.maxX - l, y: a.maxY))
        p.move(to: CGPoint(x: a.minX + l, y: a.maxY)); p.addLine(to: CGPoint(x: a.minX, y: a.maxY)); p.addLine(to: CGPoint(x: a.minX, y: a.maxY - l))
        return p
    }
}

// MARK: - AR: their new site, hanging on their storefront

/// Stand outside the business, point at the shopfront, tap: the preview site Rose built for them hangs there as a
/// glowing 1.2 m panel in a violet chrome frame. Pinch to resize, tap again to move it, then take a photo and text it to the owner.
struct StorefrontARView: View {
    let siteURL: URL
    let businessName: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var shot = StorefrontSnapshot()
    @State private var link = StorefrontARLink()
    @State private var placed = false
    @State private var captured: UIImage?
    @State private var shareURL: URL?
    @State private var flash = 0.0

    init(siteURL: URL, businessName: String) {
        self.siteURL = siteURL
        self.businessName = businessName
    }

    // without NSCameraUsageDescription in Info.plist iOS kills the app when the camera starts; fall back instead
    private var supported: Bool {
        ARWorldTrackingConfiguration.isSupported
            && Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if supported {
                StorefrontARStage(image: shot.image, caption: businessName, link: link, placed: $placed)
                    .ignoresSafeArea()
            } else {
                unsupported
            }
            Color.white.opacity(flash).ignoresSafeArea().allowsHitTesting(false)
            hud
        }
        .statusBarHidden()
        .preferredColorScheme(.dark)
        .onAppear { if supported { shot.take(siteURL) } }
        .onDisappear { shot.cancel() }
        .onChange(of: shot.image != nil) { _, ready in
            guard ready else { return }
            SoundFX.shared.play(.chimeUp, volume: 0.5)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    private var hud: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HoloLabel("Storefront AR", tint: .holoLilac)
                    Text(businessName).font(.system(size: 19, weight: .ultraLight)).tracking(1)
                        .foregroundStyle(Holo.title).lineLimit(1)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .holoGlass(16)
                Spacer(minLength: 12)
                HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 46) { dismiss() }
                    .accessibilityLabel("Close")
            }
            Spacer()
            bottom
        }
        .padding(16)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: placed)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: shot.failed)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: shot.image != nil)
    }

    @ViewBuilder private var bottom: some View {
        if !supported {
            EmptyView()
        } else if let img = captured {
            capturedCard(img)
        } else if shot.failed {
            failedCard
        } else if shot.image == nil {
            loadingCard
        } else {
            VStack(spacing: 16) {
                hint
                if placed { shutter }
            }
        }
    }

    private var hint: some View {
        // leave the GPU to the AR camera: the ping is a repeat-forever transform, not a per-frame timeline
        HStack(spacing: 10) {
            StorefrontPing()
            Text(placed ? "Tap to move it · pinch to resize" : "Point at their storefront · tap to place")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        }
        .padding(.leading, 10).padding(.trailing, 18).padding(.vertical, 8)
        .background(Color.holoVoid.opacity(0.62), in: Capsule())
        .overlay(Capsule().strokeBorder(Holo.rim, lineWidth: 0.7))
        .allowsHitTesting(false)
    }

    private var shutter: some View {
        Button {
            capture()
        } label: {
            let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.45), Color.holoViolet.opacity(0.0)],
                                      center: .center, startRadius: 30, endRadius: 62)
            let core = RadialGradient(colors: [Color.white, Color.holoIce, Color.holoLilac.opacity(0.9)],
                                      center: UnitPoint(x: 0.4, y: 0.32), startRadius: 1, endRadius: 34)
            ZStack {
                Circle().fill(halo).frame(width: 124, height: 124)
                Circle().fill(Color.holoNight.opacity(0.5)).frame(width: 78, height: 78)
                Circle().strokeBorder(Holo.rim, lineWidth: 2.5).frame(width: 78, height: 78)
                Circle().fill(core).frame(width: 58, height: 58)
                Circle().trim(from: 0.58, to: 0.86)
                    .stroke(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    .frame(width: 68, height: 68)
                Image(systemName: "camera.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.holoNight)
            }
            .frame(width: 78, height: 78)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Take a photo to send the owner")
        .transition(.scale.combined(with: .opacity))
    }

    private var loadingCard: some View {
        HStack(spacing: 14) {
            StorefrontSpinner()
            VStack(alignment: .leading, spacing: 3) {
                Text("Rendering the new site for \(businessName)").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .lineLimit(1)       // not "\(name)'s": "Bob's Tires's new site"
                Text("Point at their storefront while it loads").font(.caption).foregroundStyle(Color.holoIce.opacity(0.65))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .holoGlass(20)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private var failedCard: some View {
        VStack(spacing: 10) {
            Label("Their site didn't load", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.orbitWarm)
            Text("Rose's PC or the signal may be down.").font(.caption).foregroundStyle(Color.holoIce.opacity(0.7))
            Button {
                Haptics.tap()
                shot.retry(siteURL)
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .storefrontCrystal(Capsule(style: .continuous), tint: .holoBlue)
            }
            .buttonStyle(PressScale())
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .holoGlass(20, tint: .orbitWarm)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func capturedCard(_ img: UIImage) -> some View {
        VStack(spacing: 12) {
            Image(uiImage: img).resizable().scaledToFit()
                .frame(maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Holo.rim, lineWidth: 1))
            Text("Text this to the owner. Seeing it on their own building sells it.")
                .font(.footnote).foregroundStyle(Color.holoIce.opacity(0.8)).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                if let u = shareURL {
                    ShareLink(item: u, message: Text(shareMessage)) {
                        Label("Send it", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .storefrontCrystal(Capsule(style: .continuous), tint: .holoViolet)
                    }
                }
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { captured = nil }
                } label: {
                    Label("Back to AR", systemImage: "arkit")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoIce)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .storefrontCrystal(Capsule(style: .continuous), tint: .holoBlue, lit: false)
                }
                .buttonStyle(PressScale())
            }
        }
        .padding(16)
        .holoGlass(24, tint: .holoViolet)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var unsupported: some View {
        ZStack {
            HoloBackground(tint: .holoViolet, beam: true, stars: false)
            unsupportedPanel
        }
    }

    private var unsupportedPanel: some View {
        VStack(spacing: 14) {
            Image(systemName: "arkit").font(.system(size: 44, weight: .ultraLight))
                .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac, Color.holoViolet],
                                                startPoint: .top, endPoint: .bottom))
            Text("AR isn't available on this device").font(.system(size: 20, weight: .ultraLight)).tracking(1)
                .foregroundStyle(Holo.title)
                .multilineTextAlignment(.center)
            Text("Open their preview site instead and hand them the phone.").font(.footnote)
                .foregroundStyle(Color.holoIce.opacity(0.65)).multilineTextAlignment(.center)
            Link(destination: siteURL) {
                Label("Open their site", systemImage: "safari").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .storefrontCrystal(Capsule(style: .continuous), tint: .holoViolet)
            }
        }
        .padding(32)
    }

    private var shareMessage: String {
        "Here's \(businessName) with the website preview we made for you, right on your storefront. "
            + "Umpqua Web Works · 541-315-5627 · umpquawebworks.com"
    }

    private var fileName: String {
        let slug = String(businessName.filter { $0.isLetter || $0.isNumber }.prefix(40))
        return (slug.isEmpty ? "storefront" : slug) + "-new-site.jpg"
    }

    /// Camera flash, then the AR frame (street + their site) becomes a photo you can text.
    private func capture() {
        guard let v = link.view else { return }
        Haptics.tap()
        flash = 0.85
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            withAnimation(.easeOut(duration: 0.5)) { flash = 0 }
        }
        v.snapshot(saveToHDR: false) { img in
            guard let img else { return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            if let data = img.jpegData(compressionQuality: 0.9), (try? data.write(to: file, options: .atomic)) != nil {
                shareURL = file
            } else {
                shareURL = nil
            }
            SoundFX.shared.play(.success, volume: 0.7)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { captured = img }
        }
    }
}

/// Two counter-rotating arcs, violet and ice, over a soft halo. Repeat-forever rotations (only a transform
/// animates), not a per-frame timeline.
private struct StorefrontSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turn = false

    var body: some View {
        let outerSpin: Animation? = reduceMotion ? nil : Animation.linear(duration: 1.9).repeatForever(autoreverses: false)
        let innerSpin: Animation? = reduceMotion ? nil : Animation.linear(duration: 3.0).repeatForever(autoreverses: false)
        let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.4), Color.holoViolet.opacity(0.0)],
                                  center: .center, startRadius: 4, endRadius: 26)
        ZStack {
            Circle().trim(from: 0, to: 0.28)
                .stroke(Color.holoViolet, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(turn ? 360 : 0))
                .animation(outerSpin, value: turn)
            Circle().trim(from: 0, to: 0.18)
                .stroke(Color.holoIce, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(turn ? -360 : 0))
                .animation(innerSpin, value: turn)
                .padding(6)
        }
        .frame(width: 34, height: 34)
        .background { Circle().fill(halo).frame(width: 52, height: 52) }
        .onAppear { turn = true }
    }
}

/// The tap hint's ping: a ring rippling out of the hand (a repeat-forever transform, cheap next to the AR camera).
private struct StorefrontPing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var out = false

    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.holoLilac.opacity(0.85), lineWidth: 1.2)
                .frame(width: 18, height: 18)
                .scaleEffect(out ? 1.9 : 1)
                .opacity(out ? 0 : 0.9)
            Image(systemName: "hand.tap.fill").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: 34, height: 34)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { out = true }
        }
    }
}

/// Crystal surface for the AR screen's buttons: a lit glass body, a specular sheen and the bright holo rim.
private struct StorefrontCrystal<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color = .holoViolet
    var lit = true

    func body(content: Content) -> some View {
        let top: Color = tint.opacity(lit ? 0.62 : 0.18)
        let low: Color = Color.holoNight.opacity(lit ? 0.9 : 0.66)
        let fill = LinearGradient(colors: [top, low], startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(lit ? 0.2 : 0.1), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: .center)
        return content
            .background {
                ZStack {
                    shape.fill(fill)
                    shape.fill(sheen)
                }
            }
            .overlay { shape.strokeBorder(Holo.rim, lineWidth: lit ? 1.1 : 0.7) }
    }
}

private extension View {
    func storefrontCrystal<S: InsettableShape>(_ shape: S, tint: Color = .holoViolet, lit: Bool = true) -> some View {
        modifier(StorefrontCrystal(shape: shape, tint: tint, lit: lit))
    }
}

/// Lets the SwiftUI layer reach the live ARView (for the photo button).
final class StorefrontARLink {
    weak var view: ARView?
}

/// Renders the site offscreen at desktop width (1200 x 900, a shop-window 4:3) and keeps one image of its first screen.
@MainActor
final class StorefrontSnapshot: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var image: UIImage?
    @Published var failed = false
    private var web: WKWebView?
    private var watchdog: Task<Void, Never>?
    private var settle: Task<Void, Never>?

    static let viewport = CGSize(width: 1200, height: 900)

    func take(_ url: URL) {
        guard image == nil, web == nil else { return }
        failed = false
        let w = WKWebView(frame: CGRect(origin: CGPoint(x: -4000, y: 0), size: Self.viewport), configuration: WKWebViewConfiguration())
        w.navigationDelegate = self
        w.isOpaque = true
        w.backgroundColor = .black
        w.scrollView.contentInsetAdjustmentBehavior = .never
        // it must be in a window to render WebGL; park it off-screen
        if let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            win.addSubview(w)
        }
        web = w
        var req = URLRequest(url: url, timeoutInterval: 25)
        if let host = url.host, host == RoseStore.host, let key = RoseStore.key {
            req.setValue(key, forHTTPHeaderField: "X-Device")          // a portal-relative preview link
        }
        w.load(req)
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000_000)
            guard !Task.isCancelled, let self, self.image == nil else { return }
            self.fail()
        }
    }

    func retry(_ url: URL) {
        cancel()
        image = nil
        failed = false
        take(url)
    }

    func cancel() {
        watchdog?.cancel()
        watchdog = nil
        settle?.cancel()
        settle = nil
        web?.stopLoading()
        web?.navigationDelegate = nil
        web?.removeFromSuperview()
        web = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)      // let the 3D hero draw its first frames
            guard !Task.isCancelled, let self else { return }
            self.capture(webView)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lost(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        lost(error)
    }

    private func lost(_ error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }   // a redirect replaced the load, not a failure
        fail()
    }

    private func capture(_ w: WKWebView) {
        let cfg = WKSnapshotConfiguration()
        cfg.rect = CGRect(origin: .zero, size: Self.viewport)
        w.takeSnapshot(with: cfg) { [weak self] img, _ in
            guard let self else { return }
            if let img {
                self.finish(img)
            } else {
                self.fail()
            }
        }
    }

    private func finish(_ img: UIImage) {
        cancel()
        image = Self.shrink(img)
    }

    private func fail() {
        cancel()
        failed = true
    }

    /// A 3x snapshot is ~3600 px wide; 1600 px is plenty for a 1.2 m panel and keeps the texture light.
    private static func shrink(_ img: UIImage) -> UIImage {
        let maxW: CGFloat = 1600
        guard img.size.width > 0, img.size.width * img.scale > maxW else { return img }
        let size = CGSize(width: maxW, height: (maxW * img.size.height / img.size.width).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// The camera view. The AR session starts right away (so you can find their wall while the site renders).
private struct StorefrontARStage: UIViewRepresentable {
    let image: UIImage?
    let caption: String
    let link: StorefrontARLink
    @Binding var placed: Bool

    func makeCoordinator() -> StorefrontARDirector { StorefrontARDirector() }

    func makeUIView(context: Context) -> ARView {
        let v = ARView(frame: .zero)
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = [.horizontal, .vertical]
        cfg.environmentTexturing = .automatic                       // the chrome frame reflects the real street
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            cfg.frameSemantics.insert(.personSegmentationWithDepth)   // people walking past pass in front of the panel
        }
        v.session.run(cfg)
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
        let d = context.coordinator
        d.view = v
        d.image = image
        d.caption = caption
        d.onPlace = { placed = true }
        link.view = v
        v.addGestureRecognizer(UITapGestureRecognizer(target: d, action: #selector(StorefrontARDirector.tap(_:))))
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: d, action: #selector(StorefrontARDirector.pinch(_:))))
        return v
    }

    func updateUIView(_ v: ARView, context: Context) {
        context.coordinator.image = image
        context.coordinator.caption = caption
    }

    static func dismantleUIView(_ v: ARView, coordinator: StorefrontARDirector) {
        coordinator.stop()
        v.session.pause()
    }
}

/// Places and animates the panel: unfold on place, a gentle hover, a breathing glow and one scan-line sweep.
@MainActor
final class StorefrontARDirector: NSObject {
    weak var view: ARView?
    var image: UIImage?
    var caption = ""
    var onPlace: () -> Void = {}

    private var anchor: AnchorEntity?
    private var root: Entity?
    private var floater: Entity?
    private var halo: Entity?
    private var scan: Entity?
    private var builtFor: UIImage?
    private var panelHeight: Float = 0.9
    private var userScale: Float = 1
    private var pinchStart: Float = 1
    private var born: CFTimeInterval = 0
    private var ticker: CADisplayLink?

    private static let panelWidth: Float = 1.2
    private static let glowCore: CGFloat = 512
    private static let glowPad: CGFloat = 110

    @objc func tap(_ g: UITapGestureRecognizer) {
        guard let v = view, let img = image else { return }
        if root == nil || builtFor !== img {
            root = buildPanel(img)
            builtFor = img
        }
        guard let r = root else { return }

        let p = g.location(in: v)
        let cam = v.cameraTransform.translation
        var at = SIMD3<Float>(0, 0, 0)
        var facing = SIMD3<Float>(0, 0, 1)
        var onWall = false
        let wall = v.raycast(from: p, allowing: .existingPlaneGeometry, alignment: .vertical).first
        if let hit = wall ?? v.raycast(from: p, allowing: .estimatedPlane, alignment: .any).first {
            let m = hit.worldTransform
            at = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            let n = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)    // surface normal
            var toCam = cam - at
            toCam.y = 0
            if simd_length(n) > 0.001, abs(simd_normalize(n).y) < 0.5 {
                // a wall (their storefront): hang it flush, facing out toward you
                var flat = SIMD3<Float>(n.x, 0, n.z)
                if simd_length(flat) > 0.001, simd_length(toCam) > 0.001 {
                    flat = simd_normalize(flat)
                    let toward = simd_normalize(toCam)
                    if simd_dot(flat, toward) < 0 { flat = -flat }
                    facing = simd_dot(flat, toward) > 0.25 ? flat : toward
                } else {
                    facing = toCam
                }
                onWall = true
            } else {
                // the ground or a table: stand it up facing you, its foot 35 cm up
                facing = toCam
                at.y += panelHeight / 2 + 0.35
            }
        } else {
            // no surface found yet: hang it 1.8 m ahead at eye level
            let c = v.cameraTransform.matrix.columns.2
            var ahead = SIMD3<Float>(-c.x, 0, -c.z)
            if simd_length(ahead) < 0.001 { ahead = SIMD3<Float>(0, 0, -1) }
            ahead = simd_normalize(ahead)
            at = cam + ahead * 1.8
            facing = -ahead
        }
        if simd_length(facing) < 0.001 { facing = SIMD3<Float>(0, 0, 1) }
        facing = simd_normalize(facing)
        if onWall { at += facing * 0.06 }

        let first = anchor == nil
        anchor?.removeFromParent()
        r.removeFromParent()
        let a = AnchorEntity(world: at)
        r.position = .zero
        r.orientation = simd_quatf(angle: atan2(facing.x, facing.z), axis: SIMD3<Float>(0, 1, 0))
        r.scale = SIMD3<Float>(repeating: 0.01)
        a.addChild(r)
        v.scene.addAnchor(a)
        anchor = a
        var grown = r.transform
        grown.scale = SIMD3<Float>(repeating: userScale)
        r.move(to: grown, relativeTo: a, duration: 0.8, timingFunction: .easeOut)      // it unfolds into place
        born = CACurrentMediaTime()
        startTicker()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        SoundFX.shared.play(first ? .swell : .whoosh, volume: 0.7)
        onPlace()
    }

    @objc func pinch(_ g: UIPinchGestureRecognizer) {
        guard let r = root, anchor != nil else { return }
        switch g.state {
        case .began:
            pinchStart = userScale
        case .changed, .ended:
            userScale = min(max(pinchStart * Float(g.scale), 0.35), 3)
            r.scale = SIMD3<Float>(repeating: userScale)
        default:
            break
        }
    }

    @objc func step(_ l: CADisplayLink) {
        let t = Float(CACurrentMediaTime() - born)
        floater?.position.y = 0.025 * sin(t * 1.5)
        if let h = halo {
            let s = 1 + 0.035 * sin(t * 2.3)
            h.scale = SIMD3<Float>(s, s, 1)
        }
        if let sc = scan {
            let k = (t - 0.5) / 1.4                        // one sweep top to bottom once it has unfolded
            sc.isEnabled = k > 0 && k < 1
            if k > 0 && k < 1 { sc.position.y = panelHeight / 2 - k * panelHeight }
        }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        ticker = l
    }

    /// The site as a 1.2 m panel: soft violet/blue bloom behind, violet chrome frame, the page, an ice scan line, a name plate.
    private func buildPanel(_ img: UIImage) -> Entity {
        let w = Self.panelWidth
        let h = w * Float(img.size.height / max(img.size.width, 1))
        panelHeight = h
        let base = Entity()
        let float = Entity()
        base.addChild(float)

        let aspect = CGFloat(h / w)
        let coreH = (Self.glowCore * aspect).rounded()
        if let glow = Self.glowImage(aspect: aspect), let m = Self.texturedMaterial(glow, transparent: true) {
            let gw = w * Float((Self.glowCore + Self.glowPad * 2) / Self.glowCore)
            let gh = h * Float((coreH + Self.glowPad * 2) / max(coreH, 1))
            let e = ModelEntity(mesh: .generatePlane(width: gw, height: gh, cornerRadius: 0), materials: [m])
            e.position.z = -0.04
            float.addChild(e)
            halo = e
        } else {
            var soft = UnlitMaterial(color: UIColor(red: 0.56, green: 0.40, blue: 1, alpha: 1))
            soft.blending = .transparent(opacity: 0.18)
            let e = ModelEntity(mesh: .generatePlane(width: w + 0.24, height: h + 0.24, cornerRadius: 0.08), materials: [soft])
            e.position.z = -0.04
            float.addChild(e)
            halo = e
        }

        let chrome = SimpleMaterial(color: UIColor(red: 0.78, green: 0.74, blue: 1.0, alpha: 1), roughness: 0.15, isMetallic: true)
        let frame = ModelEntity(mesh: .generateBox(width: w + 0.03, height: h + 0.03, depth: 0.014, cornerRadius: 0.012),
                                materials: [chrome])
        frame.position.z = -0.009
        float.addChild(frame)

        if let cg = img.cgImage, let m = Self.texturedMaterial(cg, transparent: false) {
            float.addChild(ModelEntity(mesh: .generatePlane(width: w, height: h, cornerRadius: 0.012), materials: [m]))
        }

        var beam = UnlitMaterial(color: UIColor(red: 0.80, green: 0.89, blue: 1, alpha: 1))
        beam.blending = .transparent(opacity: 0.85)
        let line = ModelEntity(mesh: .generatePlane(width: w, height: 0.01, cornerRadius: 0.004), materials: [beam])
        line.position = SIMD3<Float>(0, h / 2, 0.004)
        line.isEnabled = false
        float.addChild(line)
        scan = line

        if let cap = Self.captionImage(caption), let m = Self.texturedMaterial(cap, transparent: true) {
            let ph = w * Float(cap.height) / Float(max(cap.width, 1))
            let plate = ModelEntity(mesh: .generatePlane(width: w, height: ph, cornerRadius: 0), materials: [m])
            plate.position = SIMD3<Float>(0, -(h / 2 + 0.05 + ph / 2), 0)
            float.addChild(plate)
        }

        floater = float
        return base
    }

    private static func texturedMaterial(_ cg: CGImage, transparent: Bool) -> UnlitMaterial? {
        guard let tex = try? TextureResource.generate(from: cg, options: .init(semantic: .color)) else { return nil }
        var m = UnlitMaterial()
        // a tint just under full alpha makes RealityKit use the texture's own alpha (soft glow edges, rounded plate)
        let tint: UIColor = transparent ? UIColor.white.withAlphaComponent(0.999) : UIColor.white
        m.color = .init(tint: tint, texture: .init(tex))
        if transparent { m.blending = .transparent(opacity: 1.0) }
        return m
    }

    /// A rounded rect blurred into a halo: electric blue outside, violet close in. The solid core hides behind the page.
    private static func glowImage(aspect: CGFloat) -> CGImage? {
        let core = CGSize(width: glowCore, height: (glowCore * aspect).rounded())
        let size = CGSize(width: core.width + glowPad * 2, height: core.height + glowPad * 2)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let c = ctx.cgContext
            let rect = CGRect(x: glowPad, y: glowPad, width: core.width, height: core.height)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 24).cgPath
            let blue = UIColor(red: 0.30, green: 0.52, blue: 1, alpha: 1)
            let violet = UIColor(red: 0.56, green: 0.40, blue: 1, alpha: 1)
            c.setShadow(offset: .zero, blur: glowPad * 0.9, color: blue.withAlphaComponent(0.9).cgColor)
            c.setFillColor(blue.withAlphaComponent(0.55).cgColor)
            c.addPath(path)
            c.fillPath()
            c.setShadow(offset: .zero, blur: glowPad * 0.35, color: violet.cgColor)
            c.setFillColor(violet.withAlphaComponent(0.6).cgColor)
            c.addPath(path)
            c.fillPath()
        }
        return img.cgImage
    }

    /// The name plate under the panel: their name, and who made it.
    private static func captionImage(_ name: String) -> CGImage? {
        let size = CGSize(width: 1200, height: 150)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let lilac = UIColor(red: 0.77, green: 0.68, blue: 1, alpha: 1)
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            let plate = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4), cornerRadius: 36)
            UIColor(red: 0.012, green: 0.012, blue: 0.035, alpha: 0.84).setFill()
            plate.fill()
            lilac.withAlphaComponent(0.9).setStroke()
            plate.lineWidth = 3
            plate.stroke()
            let center = NSMutableParagraphStyle()
            center.alignment = .center
            center.lineBreakMode = .byTruncatingTail
            let title: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 50, weight: .semibold),
                .foregroundColor: UIColor.white,
                .kern: 3,
                .paragraphStyle: center]
            let sub: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 22, weight: .semibold),
                .foregroundColor: lilac,
                .kern: 6,
                .paragraphStyle: center]
            (name.uppercased() as NSString).draw(in: CGRect(x: 40, y: 20, width: size.width - 80, height: 64), withAttributes: title)
            ("NEW WEBSITE PREVIEW  ·  UMPQUA WEB WORKS" as NSString)
                .draw(in: CGRect(x: 40, y: 94, width: size.width - 80, height: 36), withAttributes: sub)
        }
        return img.cgImage
    }
}
