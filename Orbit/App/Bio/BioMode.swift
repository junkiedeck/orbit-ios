import AVFoundation
import SwiftUI
import UIKit
import Vision

// ORBIT 3.0 #17 Bio Mode: before a call, a rough pulse from the front camera (20 seconds of looking at the screen),
// how wound up it is against your own calm pulse, and a 60 s breathing reset that shows the before and after.
// The maths is in Bio/Core/BioCore.swift (tested by CI). The camera runs only while it measures, frames are never
// saved, and nothing leaves the phone: only the numbers are kept, on this phone. Rough, not medical.

/// The front camera at 30 fps for Bio Mode: finds the face five times a second and averages the colour of the cheeks
/// and nose in every frame.
final class BioCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Access: Equatable { case unknown, granted, denied, unavailable }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var face = false
    @Published private(set) var seconds: Double = 0
    @Published private(set) var reading: BioReading? = nil

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "orbit.bio.camera")
    private var live = false                 // main thread: stale updates from the camera are dropped after stop()
    // capture queue only:
    private var device: AVCaptureDevice?
    private var configured = false
    private var running = false
    private var locked = false
    private var samples = BioSamples()
    private var box: CGRect?
    private var misses = 0
    private var frames = 0
    private var faceSince: Double?

    func start() {
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil else {
            access = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    self.access = ok ? .granted : .denied
                    if ok { self.run() }
                }
            }
        default:
            access = .denied
        }
    }

    func stop() {
        live = false
        face = false
        seconds = 0
        reading = nil
        queue.async {
            guard self.running else { return }
            self.running = false
            self.session.stopRunning()
            self.hold(false)
            self.reset()
        }
    }

    private func run() {
        live = true
        queue.async {
            if !self.configured { self.configured = self.configure() }
            guard self.configured else {
                DispatchQueue.main.async { self.access = .unavailable }
                return
            }
            guard !self.running else { return }
            self.reset()
            self.running = true
            self.session.startRunning()
        }
    }

    private func reset() {
        samples.clear()
        box = nil
        misses = 0
        frames = 0
        faceSince = nil
    }

    private func configure() -> Bool {
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: dev) else { return false }
        let out = AVCaptureVideoDataOutput()
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        guard session.canAddInput(input), session.canAddOutput(out) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        session.addOutput(out)
        if let c = out.connection(with: .video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        session.commitConfiguration()
        if (try? dev.lockForConfiguration()) != nil {           // a steady 30 fps (no slowing down in dim light)
            let ok: Bool = dev.activeFormat.videoSupportedFrameRateRanges.contains {
                $0.minFrameRate <= 30 && 30 <= $0.maxFrameRate
            }
            if ok {
                let d = CMTime(value: 1, timescale: 30)
                dev.activeVideoMinFrameDuration = d
                dev.activeVideoMaxFrameDuration = d
            }
            dev.unlockForConfiguration()
        }
        device = dev
        return true
    }

    /// Holds the exposure and white balance still once they've settled on the face: the camera's own adjusting would
    /// look like a heartbeat.
    private func hold(_ on: Bool) {
        guard let dev = device, on != locked, (try? dev.lockForConfiguration()) != nil else { return }
        if on {
            if dev.isExposureModeSupported(.locked) { dev.exposureMode = .locked }
            if dev.isWhiteBalanceModeSupported(.locked) { dev.whiteBalanceMode = .locked }
        } else {
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            if dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                dev.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        }
        dev.unlockForConfiguration()
        locked = on
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard running, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let t: Double = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        frames += 1
        if frames % 6 == 1 {                                     // the face, five times a second
            if let f = BioCamera.findFace(pb) {
                box = f
                misses = 0
            } else {
                misses += 1
                if misses >= 2 { box = nil }
            }
        }
        if let f = box {
            if faceSince == nil { faceSince = t }
            if !locked, let since = faceSince, t - since > 1.5 {
                hold(true)
                samples.clear()
            }
            if locked, let c = BioCamera.skin(pb, face: f) { samples.add(BioSample(t: t, r: c.r, g: c.g, b: c.b)) }
        } else {
            faceSince = nil
            samples.clear()
        }
        if frames % 15 == 0 { publish() }                         // twice a second
    }

    private func publish() {
        let found = box != nil
        let secs = samples.seconds
        let r = samples.reading
        DispatchQueue.main.async {
            guard self.live else { return }
            self.face = found
            self.seconds = secs
            self.reading = r
        }
    }

    /// The biggest face in a portrait frame, in pixels from the top left.
    static func findFace(_ pb: CVPixelBuffer) -> CGRect? {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil, let faces = request.results else { return nil }
        let biggest = faces.max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
        guard let b = biggest?.boundingBox else { return nil }
        let w = CGFloat(CVPixelBufferGetWidth(pb))
        let h = CGFloat(CVPixelBufferGetHeight(pb))
        return CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
    }

    /// The average colour of a band across the cheeks and nose (below the eyes, above the mouth), every other pixel.
    static func skin(_ pb: CVPixelBuffer, face f: CGRect) -> (r: Double, g: Double, b: Double)? {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let width = CVPixelBufferGetWidth(pb)
        let height = CVPixelBufferGetHeight(pb)
        let row = CVPixelBufferGetBytesPerRow(pb)
        let x0 = max(0, Int(f.minX + f.width * 0.2))
        let x1 = min(width, Int(f.minX + f.width * 0.8))
        let y0 = max(0, Int(f.minY + f.height * 0.45))
        let y1 = min(height, Int(f.minY + f.height * 0.72))
        guard x1 - x0 >= 4, y1 - y0 >= 4 else { return nil }
        let px = base.assumingMemoryBound(to: UInt8.self)
        var r = 0
        var g = 0
        var b = 0
        var n = 0
        var y = y0
        while y < y1 {
            var i = y * row + x0 * 4
            let stop = y * row + x1 * 4
            while i < stop {                                      // BGRA
                b += Int(px[i])
                g += Int(px[i + 1])
                r += Int(px[i + 2])
                n += 1
                i += 8
            }
            y += 2
        }
        guard n > 0 else { return nil }
        return (Double(r) / Double(n), Double(g) / Double(n), Double(b) / Double(n))
    }
}

/// The front camera's picture, mirrored like a selfie, for framing your face.
struct BioPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> LensPreviewUIView {
        let v = LensPreviewUIView()
        v.backgroundColor = .black
        v.previewLayer?.videoGravity = .resizeAspectFill
        v.previewLayer?.session = session
        LensCamera.portrait(v.previewLayer?.connection)
        return v
    }

    func updateUIView(_ uiView: LensPreviewUIView, context: Context) {}
}

/// The readings (the last 30) and your calm pulse, kept on this phone only.
final class BioLog: ObservableObject {
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var at: Date
        var bpm: Double
        var after: Bool               // taken right after the breathing reset
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var calm: Double? = nil
    private static let key = "orbit.bio.log"
    private static let calmKey = "orbit.bio.calm"

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: BioLog.key), let e = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = e
        }
        let c = d.double(forKey: BioLog.calmKey)
        calm = c > 0 ? c : nil
    }

    func add(_ bpm: Double, after: Bool) {
        entries.insert(Entry(at: Date(), bpm: bpm, after: after), at: 0)
        if entries.count > 30 { entries.removeLast(entries.count - 30) }
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: BioLog.key) }
    }

    func setCalm(_ bpm: Double) {
        calm = bpm
        UserDefaults.standard.set(bpm, forKey: BioLog.calmKey)
    }
}

struct BioView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var cam = BioCamera()
    @StateObject private var log = BioLog()
    @State private var mode: Mode = .idle
    @State private var began = Date()
    @State private var latest: Double? = nil          // this visit's last good reading
    @State private var before: Double? = nil          // the reading before the breathing reset
    @State private var note: String? = nil
    @State private var inhaling = true

    enum Mode: Equatable {
        case idle
        case measuring(after: Bool)
        case breathing
    }

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Bio Mode", title: "Before the call") { dismiss() }
                    if mode == .breathing { breathCard } else { pulseCard }
                    if let p = cameraProblem { EarsNote(text: p, warn: true) }
                    if let n = note { EarsNote(text: n) }
                    actions
                    if !log.entries.isEmpty {
                        ChromeCaps("Lately")
                        ForEach(Array(log.entries.prefix(6))) { e in entryRow(e) }
                    }
                    Text("Rough, not medical. The camera sees your skin's colour change a tiny bit with each heartbeat, so sit still in good light and don't talk while it reads. The camera is on only while it measures, frames are never saved, and nothing leaves this phone: only the numbers are kept, here.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
        .task(id: mode) { await follow(mode) }
        .onDisappear { cam.stop() }
    }

    private var measuring: Bool {
        if case .measuring = mode { return true }
        return false
    }

    private var cameraProblem: String? {
        switch cam.access {
        case .denied: return "Allow the camera for ORBIT in Settings so Bio Mode can read your pulse."
        case .unavailable: return "This phone's front camera isn't available right now."
        default: return nil
        }
    }

    private var headline: String {
        if measuring {
            if !cam.face { return "Finding you…" }
            if let r = cam.reading, r.sure { return "\(Int(r.bpm.rounded())) bpm" }
            return "Reading…"
        }
        if let b = latest { return "\(Int(b)) bpm" }
        return "Your pulse"
    }

    private var subline: String {
        if measuring {
            if !cam.face { return "Hold the phone at eye level and look at the screen." }
            let left = Int((BioPulse.window - cam.seconds).rounded(.up))
            if left > 0 { return "Hold still and don't talk: \(left) s." }
            return "Still noisy: keep still and face the light."
        }
        if let b = latest { return BioStress.words(b, calm: log.calm) }
        return "Look at the screen for 20 seconds and Bio Mode reads your pulse, roughly."
    }

    private var pulseCard: some View {
        HStack(spacing: 16) {
            ZStack {
                if measuring {
                    BioPreview(session: cam.session)
                        .clipShape(Circle())
                } else {
                    Circle().fill(Color.white.opacity(0.04))
                    Image(systemName: "heart")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Color.chromeWarm)
                }
                Circle()
                    .trim(from: 0, to: measuring ? min(1, cam.seconds / BioPulse.window) : 0)
                    .stroke(Color.chromeIce, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: cam.seconds)
            }
            .frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 6) {
                Text(headline)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .accessibilityIdentifier("bio.status")
                Text(subline)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var breathCard: some View {
        TimelineView(.animation) { ctx in
            let p = BioBreath.phase(at: ctx.date.timeIntervalSince(began))
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    Circle()
                        .fill(RadialGradient(colors: [Color.chromeIce.opacity(0.55), Color.chromeIce.opacity(0.06)],
                                             center: .center, startRadius: 4, endRadius: 110))
                        .scaleEffect(p.scale)
                    Text(p.inhaling ? "Breathe in" : "Breathe out")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Color.chromeText)
                        .accessibilityIdentifier("bio.breath")
                }
                .frame(width: 220, height: 220)
                Text("\(p.secondsLeft) s left · in for 4, out for 6")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
        .chromeGlass(radius: 16)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if mode == .idle {
                ChromePill(title: "Read my pulse", trailing: "heart.text.square") {
                    note = nil
                    mode = .measuring(after: false)
                }
                .accessibilityIdentifier("bio.read")
                ChromePill(title: "Breathe 60 s", trailing: "wind") { startBreathing() }
                    .accessibilityIdentifier("bio.breathe")
                if let b = latest {
                    ChromePill(title: log.calm == b ? "Saved as your calm" : "This is my calm", trailing: "checkmark") {
                        log.setCalm(b)
                        Haptics.select()
                    }
                }
            } else {
                ChromePill(title: "Stop", trailing: "xmark") { mode = .idle }
                    .accessibilityIdentifier("bio.stop")
            }
        }
    }

    private func entryRow(_ e: BioLog.Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: e.after ? "wind" : "heart")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(Color.chromeText2)
                .frame(width: 22)
            Text("\(Int(e.bpm)) bpm" + (e.after ? " after breathing" : ""))
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText)
            Spacer(minLength: 0)
            Text(e.at.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 12))
                .foregroundStyle(Color.chromeText3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .chromeGlass(radius: 12)
    }

    private func startBreathing() {
        note = nil
        before = latest ?? log.entries.first(where: { Date().timeIntervalSince($0.at) < 600 })?.bpm
        began = Date()
        inhaling = true
        mode = .breathing
    }

    private func finish(_ bpm: Double, after: Bool) {
        let b = bpm.rounded()
        log.add(b, after: after)
        latest = b
        if after, let was = before {
            let drop = Int(was - b)
            note = drop > 0 ? "Before \(Int(was)), after \(Int(b)): down \(drop) beats a minute."
                            : "Before \(Int(was)), after \(Int(b)). Slow breaths still steady the voice."
        }
        before = nil
        Haptics.tap()
        mode = .idle
    }

    /// Measuring waits for a clean 20 s reading (50 s at most); breathing runs its 60 s with the camera already
    /// reading, then measures, so the after shows up right away.
    @MainActor
    private func follow(_ m: Mode) async {
        switch m {
        case .idle:
            cam.stop()
        case .measuring(let after):
            cam.start()
            let start = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                if cam.access == .denied || cam.access == .unavailable {
                    mode = .idle
                    return
                }
                if let r = cam.reading, r.sure, r.seconds >= BioPulse.window - 0.5 {
                    finish(r.bpm, after: after)
                    return
                }
                if Date().timeIntervalSince(start) > 50 {
                    note = "Couldn't get a clean read. Sit still facing a window or a lamp, don't talk, and try again."
                    mode = .idle
                    return
                }
            }
        case .breathing:
            cam.start()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                let p = BioBreath.phase(at: Date().timeIntervalSince(began))
                if p.done {
                    mode = .measuring(after: true)
                    return
                }
                if p.inhaling != inhaling {
                    inhaling = p.inhaling
                    Haptics.select()
                }
            }
        }
    }
}
