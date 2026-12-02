import AVFoundation
import AVKit
import CoreMotion
import SwiftUI
import UIKit
import Vision

// ORBIT 3.0 phase 3, Studio's camera: stills and takes for the camera products. The shutter is the on-screen button,
// a volume button, or a click on an AirPods Pro 2 stem (iOS 26 sends those to apps that use AVCaptureEventInteraction).
// After a take it looks at a middle frame (light, focus) and how much the phone turned while it ran (ShotQuality in
// Studio/Core), so Rose can say "again" before anyone leaves. Takes record the phone's own mic; Rose's cues go to the
// AirPods unless `speaker` is set (Repeat-After-Me plays its prompts out loud for the person on camera).

final class StudioCamera: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var running = false
    @Published private(set) var recording = false
    @Published private(set) var elapsed: Double = 0
    @Published var problem: String?

    let session = AVCaptureSession()
    /// When the file really started (the Repeat-After-Me timeline counts from here).
    var onRecordingStarted: (() -> Void)?

    private let photoOut = AVCapturePhotoOutput()
    private let movieOut = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "orbit.studio.camera")
    private let motion = CMMotionManager()
    private var configured = false
    private var audioAdded = false
    private var photoDone: ((Data?) -> Void)?
    private var movieDone: ((URL?) -> Void)?
    private var tick: Timer?
    private var began = Date()
    private(set) var rates: [Double] = []

    /// photos: full-resolution stills (no takes). audio: takes record sound. speaker: prompts play out loud.
    func start(photos: Bool, audio: Bool, speaker: Bool = false) {
        let boot: () -> Void = { [weak self] in
            guard let self else { return }
            if audio {
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    self.queue.async { self.configure(photos: photos, audio: true, speaker: speaker) }
                }
            } else {
                self.queue.async { self.configure(photos: photos, audio: false, speaker: speaker) }
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
            boot()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    self?.access = ok ? .granted : .denied
                    if ok { boot() }
                }
            }
        default:
            access = .denied
        }
    }

    func stop() {
        tick?.invalidate()
        tick = nil
        motion.stopGyroUpdates()
        queue.async {
            if self.movieOut.isRecording { self.movieOut.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.running = false }
        }
    }

    private func configure(photos: Bool, audio: Bool, speaker: Bool) {
        if !configured {
            session.beginConfiguration()
            session.automaticallyConfiguresApplicationAudioSession = false
            let preset: AVCaptureSession.Preset = photos ? .photo : .hd1920x1080
            session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .high
            if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
               let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) {
                session.addInput(input)
            }
            if session.canAddOutput(photoOut) { session.addOutput(photoOut) }
            if !photos, session.canAddOutput(movieOut) { session.addOutput(movieOut) }
            session.commitConfiguration()
            configured = true
        }
        if audio, !audioAdded, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic) {
            session.beginConfiguration()
            if session.canAddInput(input) {
                session.addInput(input)
                audioAdded = true
            }
            session.commitConfiguration()
        }
        StudioCamera.route(speaker: speaker)
        LensCamera.portrait(photoOut.connection(with: .video))
        LensCamera.portrait(movieOut.connection(with: .video))
        // Takes go through Cloudflare, which refuses uploads over 100 MB: HEVC (half the size) and a hard cap.
        if let c = movieOut.connection(with: .video), movieOut.availableVideoCodecTypes.contains(.hevc) {
            movieOut.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: c)
        }
        movieOut.maxRecordedFileSize = 90_000_000
        if !session.isRunning { session.startRunning() }
        let ok = session.isRunning
        DispatchQueue.main.async {
            self.running = ok
            if !ok { self.problem = "The camera didn't start. Close other camera apps and try again." }
        }
    }

    /// Takes use the phone's own mic. Cues go to the AirPods (only you hear them), or out loud with `speaker`.
    static func route(speaker: Bool) {
        let s = AVAudioSession.sharedInstance()
        let opts: AVAudioSession.CategoryOptions = speaker ? [.defaultToSpeaker] : [.defaultToSpeaker, .allowBluetoothA2DP]
        try? s.setCategory(.playAndRecord, mode: .videoRecording, options: opts)
        try? s.setActive(true)
        if let mic = s.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? s.setPreferredInput(mic)
        }
    }

    // MARK: stills

    func photo(_ done: @escaping (Data?) -> Void) {
        queue.async {
            guard self.session.isRunning, self.photoDone == nil else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            self.photoDone = done
            let jpeg = self.photoOut.availablePhotoCodecTypes.contains(.jpeg)
            let settings = jpeg ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                                : AVCapturePhotoSettings()
            self.photoOut.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: takes

    func record(_ done: @escaping (URL?) -> Void) {
        guard !recording else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).mov")
        rates = []
        began = Date()
        elapsed = 0
        recording = true
        startMotion()
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.elapsed = Date().timeIntervalSince(self.began)
        }
        queue.async {
            guard self.session.isRunning, !self.movieOut.isRecording,
                  self.session.outputs.contains(self.movieOut) else {
                DispatchQueue.main.async {
                    self.finished()
                    done(nil)
                }
                return
            }
            self.movieDone = done
            LensCamera.portrait(self.movieOut.connection(with: .video))
            self.movieOut.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stopRecording() {
        queue.async {
            if self.movieOut.isRecording { self.movieOut.stopRecording() }
        }
    }

    private func finished() {
        tick?.invalidate()
        tick = nil
        motion.stopGyroUpdates()
        recording = false
    }

    private func startMotion() {
        guard motion.isGyroAvailable else { return }
        motion.gyroUpdateInterval = 1.0 / 30
        motion.startGyroUpdates(to: .main) { [weak self] d, _ in
            guard let r = d?.rotationRate else { return }
            self?.rates.append((r.x * r.x + r.y * r.y + r.z * r.z).squareRoot())
        }
    }

    // MARK: checks

    /// Is this take usable? A middle frame for light and focus, the gyro for shake.
    func judge(take url: URL) async -> [ShotQuality.Problem] {
        let shake = ShotQuality.shake(rates)
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 320, height: 320)
        let seconds = ((try? await asset.load(.duration)) ?? .zero).seconds
        let at = CMTime(seconds: seconds.isFinite ? max(0, seconds / 2) : 0, preferredTimescale: 600)
        guard let frame = try? await gen.image(at: at).image else {
            return ShotQuality.problems(brightness: 128, sharpness: nil, shake: shake)
        }
        let l = StudioCamera.luma(frame)
        return ShotQuality.problems(brightness: ShotQuality.brightness(l.pixels),
                                    sharpness: ShotQuality.sharpness(l.pixels, width: l.width, height: l.height),
                                    shake: shake)
    }

    /// Is this still usable? (light and focus)
    static func judge(photo jpeg: Data) -> [ShotQuality.Problem] {
        guard let cg = UIImage(data: jpeg)?.cgImage else { return [] }
        let l = luma(cg)
        return ShotQuality.problems(brightness: ShotQuality.brightness(l.pixels),
                                    sharpness: ShotQuality.sharpness(l.pixels, width: l.width, height: l.height),
                                    shake: nil)
    }

    /// An 8-bit grayscale copy about 320 px wide.
    static func luma(_ cg: CGImage, width: Int = 320) -> (pixels: [UInt8], width: Int, height: Int) {
        let w = max(3, min(width, cg.width))
        let h = max(3, Int(Double(cg.height) * Double(w) / Double(max(1, cg.width))))
        var px = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if ok { return (px, w, h) }
        return ([], 0, 0)
    }

    /// The VIN in a photo of the windshield plate or the door sticker, read on the phone (nothing leaves it).
    static func readVIN(_ jpeg: Data) async -> String? {
        guard let img = UIImage(data: jpeg), let cg = img.cgImage else { return nil }
        let orientation = cgOrientation(img.imageOrientation)
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = false
                let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
                try? handler.perform([req])
                let lines: [String] = (req.results ?? []).flatMap { obs in obs.topCandidates(3).map { $0.string } }
                cont.resume(returning: VIN.best(in: lines))
            }
        }
    }

    private static func cgOrientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

extension StudioCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var jpeg: Data?
        if error == nil, let d = photo.fileDataRepresentation() {
            jpeg = d.starts(with: [0xFF, 0xD8]) ? d : UIImage(data: d)?.jpegData(compressionQuality: 0.9)
        }
        let result = jpeg
        queue.async {
            let done = self.photoDone
            self.photoDone = nil
            DispatchQueue.main.async { done?(result) }
        }
    }
}

extension StudioCamera: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.began = Date()
            self.onRecordingStarted?()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        var ok = error == nil
        if let e = error as NSError?, let fine = e.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool {
            ok = fine
        }
        let url: URL? = ok ? outputFileURL : nil
        queue.async {
            let done = self.movieDone
            self.movieDone = nil
            DispatchQueue.main.async {
                self.finished()
                done?(url)
            }
        }
    }
}

// MARK: - Preview

final class StudioPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        LensCamera.portrait(previewLayer?.connection)
    }
}

/// The live camera, aspect-filled, with the hardware shutters (a volume button, an AirPods Pro 2 stem click).
struct StudioPreview: UIViewRepresentable {
    let camera: StudioCamera
    var shutter: () -> Void

    final class Coordinator {
        var shutter: () -> Void
        init(_ shutter: @escaping () -> Void) { self.shutter = shutter }
    }

    func makeCoordinator() -> Coordinator { Coordinator(shutter) }

    func makeUIView(context: Context) -> StudioPreviewUIView {
        let v = StudioPreviewUIView()
        v.backgroundColor = .black
        v.previewLayer?.videoGravity = .resizeAspectFill
        v.previewLayer?.session = camera.session
        LensCamera.portrait(v.previewLayer?.connection)
        if #available(iOS 17.2, *) {
            let c = context.coordinator
            let press = AVCaptureEventInteraction { event in
                if event.phase == .ended { c.shutter() }
            }
            v.addInteraction(press)
        }
        return v
    }

    func updateUIView(_ uiView: StudioPreviewUIView, context: Context) {
        context.coordinator.shutter = shutter
    }
}

/// Records a voice note (Proof's ten seconds, the Ten-Minute Website's two minutes) with the phone's own mic.
final class StudioVoice: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var recording = false
    @Published private(set) var seconds: Double = 0
    @Published private(set) var file: URL?
    @Published var problem: String?

    private var recorder: AVAudioRecorder?
    private var tick: Timer?
    var limit: Double = 150
    /// The finished recording (nil if it failed).
    var onDone: ((URL?) -> Void)?

    func start() {
        AVAudioApplication.requestRecordPermission { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                guard ok else {
                    self.problem = "Allow the microphone for ORBIT in Settings to record."
                    return
                }
                self.begin()
            }
        }
    }

    private func begin() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try? s.setActive(true)
        if let mic = s.availableInputs?.first(where: { $0.portType == .builtInMic }) { try? s.setPreferredInput(mic) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 44_100,
                                       AVNumberOfChannelsKey: 1,
                                       AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        guard let r = try? AVAudioRecorder(url: url, settings: settings) else {
            problem = "The microphone didn't start."
            return
        }
        r.delegate = self
        recorder = r
        file = nil
        seconds = 0
        _ = r.record(forDuration: limit)
        recording = true
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, let r = self.recorder else { return }
            self.seconds = r.currentTime
        }
    }

    func stop() {
        recorder?.stop()
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let url = recorder.url
        DispatchQueue.main.async {
            self.tick?.invalidate()
            self.tick = nil
            self.recording = false
            self.file = flag ? url : nil
            if !flag { self.problem = "That recording didn't save. Try again." }
            self.onDone?(flag ? url : nil)
        }
    }
}
