import ARKit
import AVFoundation
import CoreImage
import ImageIO
import QuickLook
import SceneKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import simd

// ORBIT 3.0 phase 5, #3 3D Capture: walk slowly around a room, a storefront or a product for about a minute. ARKit
// tracks where the phone is. Each time it has moved about 10 cm or turned 10 degrees (never while it moves too fast to
// be sharp, and only while tracking is good) a frame is saved with its pose, and ARKit's feature points are kept,
// coloured from the frames, as seed points. Send packs it all as capture.zip (images/, transforms.json, points.ply)
// for Rose's PC, which trains the 3D scene on its graphics card (jarvisx/orbit_holo.py). The math and the file
// formats are in Core/HoloCore.swift, unit tested on CI.

final class HoloCaptureRecorder: NSObject, ObservableObject, ARSessionDelegate {
    @Published private(set) var recording = false
    @Published private(set) var frames = 0
    @Published private(set) var seeds = 0
    @Published private(set) var covered: Set<Int> = []
    @Published private(set) var hint = HoloCaptureRecorder.firstHint
    @Published private(set) var warn = false
    @Published private(set) var packing = false
    @Published private(set) var thumb: UIImage?
    @Published var problem: String?

    static var supported: Bool { ARWorldTrackingConfiguration.isSupported }
    static let byteCap = 85_000_000           // the PC takes 95 MB; room for the rest of the zip
    private static let firstHint = "Stand back so it all fits, then press record."

    let session = ARSession()
    private let work = DispatchQueue(label: "orbit.holo.capture", qos: .userInitiated)
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let root: URL                     // tmp/holo-<id>/: capture/ inside, capture.zip beside it

    // main thread
    private var lastKept: simd_float4x4?
    private var lastSeen: (pose: simd_float4x4, t: TimeInterval)?
    private var writing = false
    private var running = false
    private var bytes = 0
    private var generation = 0

    // the work queue
    private var kept: [HoloFiles.Frame] = []
    private var bank = HoloSeeds()
    private var saved = (w: 0, h: 0)

    private var folder: URL { root.appendingPathComponent("capture", isDirectory: true) }

    override init() {
        let tmp = FileManager.default.temporaryDirectory
        // one walk-around at a time: anything an earlier one left behind goes
        if let old = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for u in old where u.lastPathComponent.hasPrefix("holo-") {
                try? FileManager.default.removeItem(at: u)
            }
        }
        root = tmp.appendingPathComponent("holo-" + UUID().uuidString, isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("images", isDirectory: true),
                                                 withIntermediateDirectories: true)
        session.delegate = self
        if !Self.supported { problem = "3D Capture needs an iPhone camera with ARKit; it can't run here." }
    }

    // MARK: the session

    private func config() -> ARWorldTrackingConfiguration {
        let cfg = ARWorldTrackingConfiguration()
        cfg.worldAlignment = .gravity                     // Y up, as Rose's PC expects
        return cfg
    }

    /// Starts the camera, or wakes it again without moving the world origin once frames are kept.
    func run() {
        guard Self.supported else { return }
        session.run(config(), options: frames == 0 ? [.resetTracking, .removeExistingAnchors] : [])
        running = true
    }

    func stop() {
        if recording { setRecording(false) }
        if running { session.pause() }
        running = false
    }

    /// The frames and the zip go once the job is sent or the flow is closed.
    func cleanUp() {
        let r = root
        work.async { try? FileManager.default.removeItem(at: r) }
    }

    func toggle() {
        guard running, !packing else { return }
        Haptics.tap()
        setRecording(!recording)
    }

    private func setRecording(_ on: Bool) {
        recording = on
        lockColour(on)
        if on {
            lastSeen = nil
            say(frames == 0 ? "Walk slowly all the way around it, keeping it in the middle." : coverageHint, warn: false)
        } else if frames >= HoloMath.minFrames {
            say("Paused. Send it, or press record to add more.", warn: false)
        } else {
            say("Paused. It needs \(HoloMath.minFrames) frames or more: keep going.", warn: false)
        }
    }

    func startOver() {
        guard !packing else { return }
        if recording { setRecording(false) }
        generation += 1
        frames = 0
        seeds = 0
        bytes = 0
        covered = []
        thumb = nil
        lastKept = nil
        problem = nil
        say(Self.firstHint, warn: false)
        let images = folder.appendingPathComponent("images", isDirectory: true)
        work.async { [weak self] in
            guard let self else { return }
            self.kept = []
            self.bank.clear()
            try? FileManager.default.removeItem(at: images)
            try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        }
        if running { session.run(config(), options: [.resetTracking, .removeExistingAnchors]) }
    }

    /// White balance holds still while recording, so the scene's colours match all the way round.
    private func lockColour(_ on: Bool) {
        guard let d = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        do {
            try d.lockForConfiguration()
            if on, d.isWhiteBalanceModeSupported(.locked) {
                d.whiteBalanceMode = .locked
            } else if !on, d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                d.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            d.unlockForConfiguration()
        } catch {}
    }

    private func say(_ s: String, warn w: Bool) {
        if hint != s { hint = s }
        if warn != w { warn = w }
    }

    private var coverageHint: String {
        covered.count >= HoloMath.slices
            ? "All the way round. Once more, higher or lower, makes it better. Or send it."
            : "Good. Keep going around: \(covered.count) of \(HoloMath.slices) sides."
    }

    // MARK: every camera frame (main thread)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let cam = frame.camera
        let now = cam.transform
        let t = frame.timestamp
        let before = lastSeen
        lastSeen = (now, t)
        guard recording else { return }
        switch cam.trackingState {
        case .normal:
            break
        case .limited(let why):
            switch why {
            case .excessiveMotion: say("Slower: it's losing its place.", warn: true)
            case .insufficientFeatures: say("Point at something with more detail.", warn: true)
            default: say("Finding its place: move the phone a little.", warn: true)
            }
            return
        case .notAvailable:
            say("Finding its place…", warn: true)
            return
        }
        if let b = before, HoloMath.tooFast(b.pose, now, dt: t - b.t) {
            say("Slower: fast moves blur.", warn: true)
            return
        }
        if frames >= HoloMath.maxFrames || bytes >= Self.byteCap {
            setRecording(false)
            say("That's plenty. Send it.", warn: false)
            return
        }
        guard !writing else { return }
        guard HoloMath.keep(last: lastKept, now: now) else {
            say(coverageHint, warn: false)
            return
        }
        writing = true
        lastKept = now
        if let h = HoloMath.heading(now), !covered.contains(h) { covered.insert(h) }
        say(coverageHint, warn: false)
        // Only what the write needs leaves this callback: holding the ARFrame itself stalls the camera.
        let pixels = frame.capturedImage
        let k = cam.intrinsics
        let points = frame.rawFeaturePoints?.points ?? []
        let ids = frame.rawFeaturePoints?.identifiers ?? []
        let gen = generation
        work.async { [weak self] in
            guard let self else { return }
            let r = self.write(pixels, k: k, pose: now, points: points, ids: ids)
            DispatchQueue.main.async {
                self.writing = false
                guard gen == self.generation else { return }
                guard let r else {
                    self.problem = "A frame didn't save. Keep going."
                    return
                }
                self.frames = r.frames
                self.seeds = r.seeds
                self.bytes += r.bytes
                if self.thumb == nil, let th = r.thumb { self.thumb = th }
            }
        }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        if recording { setRecording(false) }
        say("Paused. Press record to go on from where you stopped.", warn: true)
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        true                                              // frames are kept again only once it knows where it is
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        if recording { setRecording(false) }
        running = false
        problem = (error as? ARError)?.code == .cameraUnauthorized
            ? "ORBIT needs the camera for this: Settings, ORBIT, Camera."
            : "The camera stopped. Close this and start again."
    }

    // MARK: the work queue

    private struct Wrote {
        let frames: Int
        let seeds: Int
        let bytes: Int
        let thumb: UIImage?
    }

    /// Colours the feature points from this frame, saves it as a JPEG 1280 pixels on its long side (in the camera's
    /// own landscape orientation, which the pose and the intrinsics are for) and notes the pose.
    private func write(_ pb: CVPixelBuffer, k: simd_float3x3, pose: simd_float4x4, points: [simd_float3],
                       ids: [UInt64]) -> Wrote? {
        let fx = k[0][0], fy = k[1][1], cx = k[2][0], cy = k[2][1]
        colour(pb, pose: pose, fx: fx, fy: fy, cx: cx, cy: cy, points: points, ids: ids)
        let full = CIImage(cvPixelBuffer: pb)
        let long = max(full.extent.width, full.extent.height)
        guard long > 0 else { return nil }
        let s = min(1, 1280 / long)
        let w = Int((full.extent.width * s).rounded())
        let h = Int((full.extent.height * s).rounded())
        let small = s < 1 ? full.applyingFilter("CILanczosScaleTransform",
                                                parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1.0]) : full
        guard let cg = ci.createCGImage(small, from: CGRect(x: 0, y: 0, width: w, height: h)) else { return nil }
        let name = HoloFiles.frameName(kept.count + 1)
        let url = folder.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let sf = Float(s)
        kept.append(HoloFiles.Frame(file: name, pose: pose, fx: fx * sf, fy: fy * sf, cx: cx * sf, cy: cy * sf))
        saved = (w, h)
        let th = kept.count == 1 ? UIImage(cgImage: cg).preparingThumbnail(of: CGSize(width: 160, height: 120)) : nil
        return Wrote(frames: kept.count, seeds: bank.count, bytes: size, thumb: th)
    }

    /// Each feature point's colour where it lands in the full-size camera picture (Y'CbCr, two planes).
    private func colour(_ pb: CVPixelBuffer, pose: simd_float4x4, fx: Float, fy: Float, cx: Float, cy: Float,
                        points: [simd_float3], ids: [UInt64]) {
        guard !points.isEmpty, CVPixelBufferGetPlaneCount(pb) >= 2 else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let yp = CVPixelBufferGetBaseAddressOfPlane(pb, 0), let cp = CVPixelBufferGetBaseAddressOfPlane(pb, 1)
        else { return }
        let luma = yp.assumingMemoryBound(to: UInt8.self)
        let chroma = cp.assumingMemoryBound(to: UInt8.self)
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let cRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        let w = CVPixelBufferGetWidthOfPlane(pb, 0)
        let h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let cw = CVPixelBufferGetWidthOfPlane(pb, 1)
        let ch = CVPixelBufferGetHeightOfPlane(pb, 1)
        guard cw > 0, ch > 0 else { return }
        for i in 0..<min(points.count, ids.count) {
            guard let uv = HoloMath.project(points[i], cameraToWorld: pose, fx: fx, fy: fy, cx: cx, cy: cy,
                                            width: w, height: h) else { continue }
            let x = Int(uv.x)
            let y = Int(uv.y)
            let c = min(ch - 1, y / 2) * cRow + min(cw - 1, x / 2) * 2
            bank.add(id: ids[i], xyz: points[i], rgb: HoloMath.rgb(y: luma[y * yRow + x], cb: chroma[c], cr: chroma[c + 1]))
        }
    }

    /// transforms.json and points.ply beside the frames, then the folder as one zip; `done` gets nil on a problem
    /// (the reason is in `problem`).
    func pack(_ done: @escaping (URL?) -> Void) {
        guard !packing else { return }
        if recording { setRecording(false) }
        packing = true
        problem = nil
        work.async { [weak self] in
            guard let self else { return }
            var made: URL?
            var why = "Packing it up didn't work. Try again."
            let t = HoloFiles.transforms(self.kept, width: self.saved.w, height: self.saved.h)
            if self.kept.count < HoloMath.minFrames || t.isEmpty {
                why = "Not enough frames yet. Keep walking around it."
            } else {
                do {
                    try t.write(to: self.folder.appendingPathComponent("transforms.json"), options: .atomic)
                    try HoloFiles.ply(self.bank.all).write(to: self.folder.appendingPathComponent("points.ply"),
                                                           options: .atomic)
                    made = try self.zipped()
                } catch {
                    why = "Packing it up didn't work (\(error.localizedDescription)). Try again."
                }
            }
            let out = made, reason = why
            DispatchQueue.main.async {
                self.packing = false
                if out == nil { self.problem = reason }
                done(out)
            }
        }
    }

    /// iOS zips a folder for upload; the PC finds capture/images/… and capture/transforms.json inside.
    private func zipped() throws -> URL {
        let dest = root.appendingPathComponent("capture.zip")
        var made: URL?
        var copyError: Error?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [.forUploading], error: &coordError) { tmp in
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: tmp, to: dest)     // tmp goes away when this block returns
                made = dest
            } catch {
                copyError = error
            }
        }
        if let e = coordError { throw e }
        if let e = copyError { throw e }
        guard let out = made else { throw CocoaError(.fileWriteUnknown) }
        return out
    }
}

// MARK: - The screen

struct HoloCaptureView: View {
    @ObservedObject var rec: HoloCaptureRecorder
    let close: () -> Void
    let send: () -> Void
    @State private var confirmRestart = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if HoloCaptureRecorder.supported {
                HoloCaptureStage(rec: rec).ignoresSafeArea()
            }
            VStack(spacing: 12) {
                top
                Spacer()
                bottom
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }       // a minute's walk without touching it
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .confirmationDialog("Start the walk-around over?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Start over", role: .destructive) { rec.startOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The frames so far go.")
        }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ChromeCaps(rec.recording ? "Recording" : "3D Capture")
                Spacer()
                Text("\(rec.frames) frames · \(rec.seeds.formatted()) points")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.chromeText2)
                Button {
                    Haptics.tap()
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
            }
            HStack(alignment: .center, spacing: 14) {
                HoloCoverageRing(covered: rec.covered)
                Text(rec.hint)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(rec.warn ? Color.chromeWarm : Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if let p = rec.problem { EarsNote(text: p, warn: true) }
        }
        .padding(14)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, 6)
    }

    @ViewBuilder private var bottom: some View {
        if rec.packing {
            HStack(spacing: 10) {
                ProgressView().tint(Color.chromeIce)
                Text("Packing it up…")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.chromeText)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color.black.opacity(0.5), in: Capsule())
        } else {
            HStack(alignment: .center, spacing: 18) {
                if rec.frames > 0 && !rec.recording {
                    ChromePill(title: "Start over", trailing: "arrow.counterclockwise", height: 40, fontSize: 13) {
                        confirmRestart = true
                    }
                } else {
                    Color.clear.frame(width: 80, height: 40)
                }
                Spacer()
                recordButton
                Spacer()
                if rec.frames >= HoloMath.minFrames && !rec.recording {
                    ChromePill(title: "Send", trailing: "paperplane.fill", height: 40, fontSize: 13) { send() }
                } else {
                    Color.clear.frame(width: 80, height: 40)
                }
            }
        }
    }

    private var recordButton: some View {
        Button {
            rec.toggle()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 76, height: 76)
                if rec.recording {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.red)
                        .frame(width: 30, height: 30)
                } else {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 62, height: 62)
                }
            }
            .frame(width: 80, height: 80)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!HoloCaptureRecorder.supported)
        .opacity(HoloCaptureRecorder.supported ? 1 : 0.4)
        .accessibilityLabel(rec.recording ? "Pause" : "Record")
    }
}

/// The camera, live, under the walk-around's controls.
private struct HoloCaptureStage: UIViewRepresentable {
    let rec: HoloCaptureRecorder

    func makeCoordinator() -> HoloCaptureRecorder { rec }

    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.session = rec.session
        v.scene = SCNScene()
        v.automaticallyUpdatesLighting = false
        rec.run()
        return v
    }

    func updateUIView(_ v: ARSCNView, context: Context) {}

    static func dismantleUIView(_ v: ARSCNView, coordinator: HoloCaptureRecorder) {
        coordinator.stop()
    }
}

/// Twelve sides around the room or the product; each lights up once a frame faced that way.
struct HoloCoverageRing: View {
    let covered: Set<Int>

    var body: some View {
        let n = HoloMath.slices
        return ZStack {
            ForEach(0..<n, id: \.self) { i in
                Circle()
                    .trim(from: CGFloat(i) / CGFloat(n) + 0.012, to: CGFloat(i + 1) / CGFloat(n) - 0.012)
                    .stroke(covered.contains(i) ? Color.chromeOnline : Color.white.opacity(0.2),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
        }
        .rotationEffect(.degrees(-90))
        .frame(width: 54, height: 54)
        .accessibilityElement()
        .accessibilityLabel("\(covered.count) of \(n) sides filmed")
    }
}

// MARK: - AR Quick Look (#13 Sign Mockup)

/// Shows a USDZ in AR Quick Look at its real size (no pinch to resize), from whatever screen is on top. The sign's
/// file carries its anchoring: a wall sign sticks to a wall, the A-frame stands on the ground.
final class HoloQuickLook: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    private static var showing: HoloQuickLook?
    private let item: ARQuickLookPreviewItem

    private init(_ url: URL) {
        item = ARQuickLookPreviewItem(fileAt: url)
        item.allowsContentScaling = false
    }

    static func show(_ url: URL) {
        guard let top = topController() else { return }
        let s = HoloQuickLook(url)
        let ql = QLPreviewController()
        ql.dataSource = s
        ql.delegate = s
        showing = s                                       // the controller holds its data source weakly
        top.present(ql, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { item }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        HoloQuickLook.showing = nil
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }
}
