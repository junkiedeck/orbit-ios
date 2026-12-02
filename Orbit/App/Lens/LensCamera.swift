import AVFoundation
import Combine
import CoreMedia
import QuartzCore
import SwiftUI
import UIKit

// ORBIT LENS camera. One AVCaptureSession configured and run on its own serial queue, 720p portrait BGRA frames on
// a separate video queue (mirrored for the front camera), every frame into the LensFrameSource, a photo output for
// full-quality stills, plus torch, zoom, lenses, tap-to-focus and exposure bias. Start/stop carry a generation
// number so a late stop can never undo a newer start. Only low-frequency state is published (on main).

/// Camera permission and availability.
enum LensCamAccess: Equatable {
    case unknown, granted, denied, unavailable
}

/// The back lenses the Lens offers: 0.5× only when the phone has an ultra-wide (the 16e doesn't).
enum LensOptic: String, CaseIterable, Identifiable {
    case ultra, wide, tele

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ultra: return "0.5×"
        case .wide: return "1×"
        case .tele: return "2×"
        }
    }
}

final class LensCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                        AVCapturePhotoCaptureDelegate {
    @Published private(set) var access: LensCamAccess = .unknown
    @Published private(set) var front = false
    @Published private(set) var torchOn = false
    @Published private(set) var hasTorch = false
    @Published private(set) var zoom: CGFloat = 1                 // rounded to 0.1 for the HUD
    @Published private(set) var optic: LensOptic = .wide
    @Published private(set) var optics: [LensOptic] = [.wide, .tele]
    @Published private(set) var bias: Float = 0
    @Published private(set) var biasLow: Float = -2
    @Published private(set) var biasHigh: Float = 2
    @Published var problem: String?

    let session = AVCaptureSession()
    let source = LensFrameSource()
    /// Set by the preview (main thread): turns a tap into a focus point and gets its connection rotated.
    weak var previewLayer: AVCaptureVideoPreviewLayer?
    /// The exact zoom factor (main thread).
    private(set) var zoomExact: CGFloat = 1
    /// Rose's Eye leaves the camera on for hours on a stand: set before start() to keep the preset's format at 10 fps
    /// instead of 60, so the phone stays cool.
    var steady = false

    private let sessionQueue = DispatchQueue(label: "orbit.lens.session")
    private let videoQueue = DispatchQueue(label: "orbit.lens.video", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let lock = NSLock()

    // guarded by lock
    private var generation = 0
    private var wantRun = false
    private var sink: ((CVPixelBuffer, Bool) -> Void)?
    private var bufferMirrored = false
    private var frontLive = false
    private var fpsCount = 0
    private var fpsStart: Double = 0
    private var fpsNow: Double = 0
    private var photoWaiters: [Int64: (UIImage?) -> Void] = [:]

    // session queue only
    private var input: AVCaptureDeviceInput?
    private var device: AVCaptureDevice?
    private var configured = false
    private var outputsAdded = false

    // main thread only
    private var zoomLo: CGFloat = 1
    private var zoomHi: CGFloat = 8
    private var wantFront = false
    private var wantOptic: LensOptic = .wide
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        let nc = NotificationCenter.default
        let runtime = NSNotification.Name("AVCaptureSessionRuntimeErrorNotification")
        let interrupted = NSNotification.Name("AVCaptureSessionWasInterruptedNotification")
        let ended = NSNotification.Name("AVCaptureSessionInterruptionEndedNotification")
        observers.append(nc.addObserver(forName: runtime, object: session, queue: .main) { [weak self] _ in
            self?.runtimeError()
        })
        observers.append(nc.addObserver(forName: interrupted, object: session, queue: .main) { [weak self] _ in
            self?.problem = "The camera paused: a call or another app is using it."
        })
        observers.append(nc.addObserver(forName: ended, object: session, queue: .main) { [weak self] _ in
            self?.problem = nil
        })
        let ultra = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        optics = ultra ? [.ultra, .wide, .tele] : [.wide, .tele]
    }

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    /// Video queue: called with every frame after it went into `source`. `flip` is true only when the front camera's
    /// frames couldn't be mirrored, so the overlay must mirror x itself.
    var onFrame: ((CVPixelBuffer, Bool) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return sink
        }
        set {
            lock.lock()
            sink = newValue
            lock.unlock()
        }
    }

    /// Measured camera frames per second (any thread).
    var fps: Double {
        lock.lock()
        defer { lock.unlock() }
        return fpsNow
    }

    // MARK: lifecycle (main thread)

    /// Ask for the camera the first time, then run it.
    func start() {
        let g = bump(run: true)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
            boot(g)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.access = ok ? .granted : .denied
                    if ok { self.boot(g) }
                }
            }
        default:
            access = .denied
        }
    }

    /// Stop the frames (the configuration stays, so the next start is quick). Releases the camera for other tools.
    func stop() {
        let g = bump(run: false)
        sessionQueue.async { [weak self] in
            guard let self, self.isCurrent(g) else { return }
            self.torchOffLocked()
            if self.session.isRunning { self.session.stopRunning() }
            self.source.clear()
            DispatchQueue.main.async { self.torchOn = false }
        }
    }

    private func bump(run: Bool) -> Int {
        lock.lock()
        generation += 1
        wantRun = run
        let g = generation
        lock.unlock()
        return g
    }

    private func isCurrent(_ g: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return g == generation
    }

    private var shouldRun: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wantRun
    }

    private func boot(_ g: Int) {
        let f = wantFront
        let o = wantOptic
        sessionQueue.async { [weak self] in
            guard let self, self.isCurrent(g) else { return }
            var ok = self.configured
            if !ok { ok = self.configure(front: f, optic: o) }
            if ok && !self.session.isRunning { self.session.startRunning() }
            let live = self.session.isRunning
            DispatchQueue.main.async {
                self.fixPreviewRotation()
                if ok && !live && self.problem == nil {
                    self.problem = "The camera didn't start. Another app may be using it."
                }
            }
        }
    }

    private func runtimeError() {
        problem = "The camera hit an error. Restarting it…"
        guard shouldRun else { return }
        let g = bump(run: true)
        sessionQueue.async { [weak self] in
            guard let self, self.isCurrent(g) else { return }
            if !self.session.isRunning { self.session.startRunning() }
            let live = self.session.isRunning
            DispatchQueue.main.async { if live { self.problem = nil } }
        }
    }

    /// Back <-> front (nil flips).
    func flip(toFront: Bool? = nil) {
        let next = toFront ?? !front
        guard next != wantFront else { return }
        wantFront = next
        reconfigure()
    }

    /// 0.5× / 1× / 2× (back camera only).
    func setOptic(_ o: LensOptic) {
        guard !wantFront, optics.contains(o) else { return }
        wantOptic = o
        reconfigure()
    }

    private func reconfigure() {
        let f = wantFront
        let o = wantOptic
        source.clear()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let ok = self.configure(front: f, optic: o)
            if ok && self.shouldRun && !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.fixPreviewRotation() }
        }
    }

    // MARK: controls (main thread)

    func setTorch(_ on: Bool) {
        sessionQueue.async { [weak self] in
            guard let self, let d = self.device, d.hasTorch else { return }
            var lit = false
            var failed = false
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                if on && d.isTorchModeSupported(.on) {
                    try d.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                } else {
                    d.torchMode = .off
                }
                lit = d.torchMode == .on
            } catch {
                failed = true
            }
            DispatchQueue.main.async {
                self.torchOn = lit
                if failed { self.problem = "The flashlight is busy right now." }
            }
        }
    }

    /// Clamped to what the lens allows (8× at most).
    func setZoom(_ factor: CGFloat) {
        let z: CGFloat = max(zoomLo, min(zoomHi, factor))
        zoomExact = z
        let shown: CGFloat = (z * 10).rounded() / 10
        if shown != zoom { zoom = shown }
        sessionQueue.async { [weak self] in
            guard let d = self?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                let lo: CGFloat = d.minAvailableVideoZoomFactor
                let hi: CGFloat = d.maxAvailableVideoZoomFactor
                d.videoZoomFactor = max(lo, min(hi, z))
            } catch {}
        }
    }

    /// `p` is in the preview's own coordinates (the preview fills the Lens).
    func focus(at p: CGPoint) {
        guard let layer = previewLayer else { return }
        let dp: CGPoint = layer.captureDevicePointConverted(fromLayerPoint: p)
        guard dp.x >= 0, dp.x <= 1, dp.y >= 0, dp.y <= 1 else { return }
        sessionQueue.async { [weak self] in
            guard let d = self?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                if d.isFocusPointOfInterestSupported {
                    d.focusPointOfInterest = dp
                    if d.isFocusModeSupported(.autoFocus) {
                        d.focusMode = .autoFocus
                    } else if d.isFocusModeSupported(.continuousAutoFocus) {
                        d.focusMode = .continuousAutoFocus
                    }
                }
                if d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = dp
                    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                }
            } catch {}
        }
    }

    /// Exposure compensation in EV, clamped to the device's range.
    func setBias(_ value: Float) {
        let v: Float = max(biasLow, min(biasHigh, value))
        bias = v
        sessionQueue.async { [weak self] in
            guard let d = self?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                d.setExposureTargetBias(v, completionHandler: nil)
            } catch {}
        }
    }

    /// Main thread: makes the preview's connection portrait (call after the session changed).
    func fixPreviewRotation() {
        LensCamera.portrait(previewLayer?.connection)
    }

    static func portrait(_ c: AVCaptureConnection?) {
        guard let c, c.isVideoRotationAngleSupported(90), c.videoRotationAngle != 90 else { return }
        c.videoRotationAngle = 90
    }

    /// Caps the frame rate at `fps` when the format allows it (a camera left running for hours stays cool).
    static func slow(_ dev: AVCaptureDevice, fps: Int32) {
        let rate: Double = Double(fps)
        let ok: Bool = dev.activeFormat.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= rate && rate <= $0.maxFrameRate
        }
        guard ok, (try? dev.lockForConfiguration()) != nil else { return }
        let d = CMTime(value: 1, timescale: fps)
        dev.activeVideoMinFrameDuration = d
        dev.activeVideoMaxFrameDuration = d
        dev.unlockForConfiguration()
    }

    // MARK: stills

    /// A full-quality still (nil when the photo output can't take one right now). `done` runs on main.
    func capturePhoto(_ done: @escaping (UIImage?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.isRunning, self.session.outputs.contains(self.photoOutput),
                  let c = self.photoOutput.connection(with: .video), c.isEnabled, c.isActive else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            let settings: AVCapturePhotoSettings
            if self.photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            let maxDims: CMVideoDimensions = self.photoOutput.maxPhotoDimensions
            if maxDims.width > 0 && maxDims.height > 0 { settings.maxPhotoDimensions = maxDims }
            self.lock.lock()
            self.photoWaiters[settings.uniqueID] = done
            self.lock.unlock()
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id: Int64 = photo.resolvedSettings.uniqueID
        lock.lock()
        let waiter = photoWaiters.removeValue(forKey: id)
        lock.unlock()
        var img: UIImage?
        if error == nil, let data = photo.fileDataRepresentation() { img = UIImage(data: data) }
        let result = img
        DispatchQueue.main.async { waiter?(result) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        lock.lock()
        let waiter = photoWaiters.removeValue(forKey: resolvedSettings.uniqueID)
        lock.unlock()
        if let waiter { DispatchQueue.main.async { waiter(nil) } }
    }

    // MARK: session queue

    private func torchOffLocked() {
        guard let d = device, d.hasTorch, d.torchMode != .off else { return }
        do {
            try d.lockForConfiguration()
            d.torchMode = .off
            d.unlockForConfiguration()
        } catch {}
    }

    /// Builds the input for (front, optic) and the two outputs (once). False when there's no usable camera.
    /// The best 60 fps format: closest to 1920x1080 (never below 1280x720), then the largest still it can take.
    static func format60(_ dev: AVCaptureDevice) -> AVCaptureDevice.Format? {
        var best: AVCaptureDevice.Format?
        var bestKey: (Int, Int) = (Int.max, 0)
        for f in dev.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let w: Int = Int(dims.width)
            let h: Int = Int(dims.height)
            guard w >= 1280, h >= 720 else { continue }
            guard f.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 60 }) else { continue }
            let sizeOff: Int = abs(w * h - 1920 * 1080)
            var photoArea: Int = 0
            for d in f.supportedMaxPhotoDimensions {
                let area: Int = Int(d.width) * Int(d.height)
                if area > photoArea { photoArea = area }
            }
            if sizeOff < bestKey.0 || (sizeOff == bestKey.0 && photoArea > bestKey.1) {
                best = f
                bestKey = (sizeOff, photoArea)
            }
        }
        return best
    }

    private func configure(front useFront: Bool, optic o: LensOptic) -> Bool {
        let position: AVCaptureDevice.Position = useFront ? .front : .back
        let type: AVCaptureDevice.DeviceType = (!useFront && o == .ultra) ? .builtInUltraWideCamera : .builtInWideAngleCamera
        let picked: AVCaptureDevice? = AVCaptureDevice.default(type, for: .video, position: position)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
        guard let dev = picked else {
            let none = AVCaptureDevice.default(for: .video) == nil
            DispatchQueue.main.async {
                if none {
                    self.access = .unavailable
                } else {
                    self.problem = useFront ? "This phone has no front camera ORBIT can use." : "The back camera isn't available."
                }
            }
            return false
        }
        session.beginConfiguration()
        if device?.uniqueID != dev.uniqueID {
            torchOffLocked()
            if let old = input {
                session.removeInput(old)
                input = nil
                device = nil
            }
            guard let inp = try? AVCaptureDeviceInput(device: dev), session.canAddInput(inp) else {
                session.commitConfiguration()
                DispatchQueue.main.async { self.problem = "The camera is busy. Close other camera apps and try again." }
                return false
            }
            session.addInput(inp)
            input = inp
            device = dev
        }
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }
        if !outputsAdded {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            outputsAdded = true
        }
        var mirrors = false
        if let c = videoOutput.connection(with: .video) {
            if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }          // portrait buffers
            if c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = useFront
                mirrors = useFront
            }
        }
        if let pc = photoOutput.connection(with: .video), pc.isVideoRotationAngleSupported(90) {
            pc.videoRotationAngle = 90
        }
        // 60 fps (Ethan: "it needs to run 60 FPS"): the presets stop at 30, so pick a 1080p (or 720p) format that
        // runs at 60 and, among those, the one that takes the biggest stills (4K-class scans)
        if !steady, let f = LensCamera.format60(dev) {
            if session.canSetSessionPreset(.inputPriority) { session.sessionPreset = .inputPriority }
            do {
                try dev.lockForConfiguration()
                dev.activeFormat = f
                let d60 = CMTime(value: 1, timescale: 60)
                dev.activeVideoMinFrameDuration = d60
                dev.activeVideoMaxFrameDuration = d60
                dev.unlockForConfiguration()
            } catch {
                // keep the preset's 30 fps format
            }
        } else if steady {
            LensCamera.slow(dev, fps: 10)
        }
        session.commitConfiguration()
        configured = true

        // the largest still this format can take (setting an unsupported size would raise)
        var best: CMVideoDimensions?
        for d in dev.activeFormat.supportedMaxPhotoDimensions {
            if let b = best {
                let area: Int = Int(d.width) * Int(d.height)
                let bestArea: Int = Int(b.width) * Int(b.height)
                if area > bestArea { best = d }
            } else {
                best = d
            }
        }
        if let b = best, session.outputs.contains(photoOutput) { photoOutput.maxPhotoDimensions = b }

        var lo: CGFloat = 1
        var hi: CGFloat = 8
        var z: CGFloat = 1
        do {
            try dev.lockForConfiguration()
            defer { dev.unlockForConfiguration() }
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            lo = dev.minAvailableVideoZoomFactor
            hi = min(dev.maxAvailableVideoZoomFactor, 8)
            let want: CGFloat = (!useFront && o == .tele) ? 2 : 1
            z = max(lo, min(hi, want))
            dev.videoZoomFactor = z
            dev.setExposureTargetBias(0, completionHandler: nil)
        } catch {}
        let torch = dev.hasTorch
        let bLo: Float = dev.minExposureTargetBias
        let bHi: Float = dev.maxExposureTargetBias
        let usedOptic: LensOptic = useFront ? .wide : (dev.deviceType == .builtInUltraWideCamera ? .ultra : (o == .tele ? .tele : .wide))
        lock.lock()
        bufferMirrored = mirrors
        frontLive = useFront
        lock.unlock()
        DispatchQueue.main.async {
            self.front = useFront
            self.optic = usedOptic
            self.hasTorch = torch
            self.torchOn = false
            self.zoomLo = lo
            self.zoomHi = max(lo, hi)
            self.zoomExact = z
            self.zoom = (z * 10).rounded() / 10
            self.biasLow = max(-3, bLo)
            self.biasHigh = min(3, bHi)
            self.bias = 0
            self.problem = nil
        }
        return true
    }

    // MARK: AVCaptureVideoDataOutputSampleBufferDelegate (video queue)

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now: Double = CACurrentMediaTime()
        lock.lock()
        let mirrored = bufferMirrored
        let flip = frontLive && !bufferMirrored
        let s = sink
        if fpsStart == 0 { fpsStart = now }
        fpsCount += 1
        let span: Double = now - fpsStart
        if span >= 1 {
            fpsNow = Double(fpsCount) / span
            fpsCount = 0
            fpsStart = now
        }
        lock.unlock()
        source.put(pb, mirrored: mirrored)
        s?(pb, flip)
    }
}

// MARK: - Preview

/// A UIView whose layer IS the camera preview.
final class LensPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        LensCamera.portrait(previewLayer?.connection)
    }
}

/// The live camera, aspect-filled edge to edge. The session is assigned once; nothing ever hides it.
struct LensPreview: UIViewRepresentable {
    let camera: LensCamera

    func makeUIView(context: Context) -> LensPreviewUIView {
        let v = LensPreviewUIView()
        v.backgroundColor = .black
        v.previewLayer?.videoGravity = .resizeAspectFill
        v.previewLayer?.session = camera.session
        camera.previewLayer = v.previewLayer
        LensCamera.portrait(v.previewLayer?.connection)
        return v
    }

    func updateUIView(_ uiView: LensPreviewUIView, context: Context) {}
}
