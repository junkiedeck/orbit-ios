import AVFoundation
import CoreImage
import CoreLocation
import SwiftUI
import UIKit
import Vision

// ORBIT 3.0 phase 4 #14 Enhance: read a sign or a phone number across the street. Zoom in, tap Enhance: the phone
// takes a burst at the camera's full resolution (48 MP where the phone has it), reads the text in every frame and keeps
// what the frames agree on, and shows the sharpest frame. For signs and numbers only: faces are blurred in the picture
// and anything that looks like a licence plate is left out of the text.

final class EnhanceModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    @Published private(set) var access: StudioCamera.Access = .unknown
    @Published private(set) var ready = false
    @Published private(set) var working = false
    @Published private(set) var note = ""
    @Published private(set) var image: UIImage?
    @Published private(set) var lines: [String] = []
    @Published var zoom: CGFloat = 3
    @Published var problem: String?

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "orbit.enhance")
    private let photoOut = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var frames: [Data] = []
    private var burst = 0
    static let burstSize = 4

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
            boot()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    self?.access = ok ? .granted : .denied
                    if ok { self?.boot() }
                }
            }
        default:
            access = .denied
        }
    }

    func stop() {
        queue.async { [weak self] in self?.session.stopRunning() }
    }

    private func boot() {
        let z = zoom
        queue.async { [weak self] in
            guard let self else { return }
            if self.device == nil { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
            self.apply(z)
            DispatchQueue.main.async { self.ready = self.device != nil }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        if let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) {
            session.addInput(input)
            device = cam
        }
        if session.canAddOutput(photoOut) { session.addOutput(photoOut) }
        if let cam = device {
            let dims = cam.activeFormat.supportedMaxPhotoDimensions
            if let biggest = dims.max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
                photoOut.maxPhotoDimensions = biggest
            }
        }
        LensCamera.portrait(photoOut.connection(with: .video))
        session.commitConfiguration()
        if device == nil {
            DispatchQueue.main.async { self.problem = "The camera didn't start." }
        }
    }

    func setZoom(_ z: CGFloat) {
        queue.async { [weak self] in self?.apply(z) }
    }

    private func apply(_ z: CGFloat) {
        guard let cam = device, (try? cam.lockForConfiguration()) != nil else { return }
        cam.videoZoomFactor = max(1, min(z, min(cam.activeFormat.videoMaxZoomFactor, 10)))
        if cam.isFocusModeSupported(.continuousAutoFocus) { cam.focusMode = .continuousAutoFocus }
        cam.unlockForConfiguration()
    }

    // MARK: the burst

    func enhance() {
        guard ready, !working else { return }
        Haptics.tap()
        working = true
        problem = nil
        note = "Hold still: taking \(EnhanceModel.burstSize) frames…"
        image = nil
        lines = []
        frames = []
        burst = 0
        queue.async { [weak self] in self?.shoot() }
    }

    private func shoot() {
        let s = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        s.maxPhotoDimensions = photoOut.maxPhotoDimensions
        s.photoQualityPrioritization = .balanced
        photoOut.capturePhoto(with: s, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let d = photo.fileDataRepresentation() { frames.append(d) }
        burst += 1
        if burst < EnhanceModel.burstSize {
            shoot()
            return
        }
        let shot = frames
        DispatchQueue.main.async { self.note = "Reading the text…" }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = EnhanceModel.develop(shot)
            DispatchQueue.main.async { self?.finish(result.image, result.lines) }
        }
    }

    private func finish(_ image: UIImage?, _ read: [String]) {
        working = false
        self.image = image
        lines = read
        note = read.isEmpty ? "No text I could read. Zoom in more, or steady the phone on something." : ""
        if image == nil { problem = "The burst didn't come out. Try again." }
    }

    // MARK: developing the frames

    static func develop(_ frames: [Data]) -> (image: UIImage?, lines: [String]) {
        var vote = TextVote()
        var sharpest: (cg: CGImage, o: CGImagePropertyOrientation, score: Double)?
        for d in frames {
            guard let ui = UIImage(data: d), let cg = ui.cgImage else { continue }
            let o = orientation(ui.imageOrientation)
            let l = StudioCamera.luma(cg, width: 320)
            let score = ShotQuality.sharpness(l.pixels, width: l.width, height: l.height)
            if sharpest == nil || score > sharpest!.score { sharpest = (cg, o, score) }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: cg, orientation: o, options: [:]).perform([req])
            let read: [(String, Float)] = (req.results ?? []).compactMap { r -> (String, Float)? in
                guard let c = r.topCandidates(1).first else { return nil }
                return (c.string, c.confidence)
            }
            vote.add(read)
        }
        let lines = vote.result(minVotes: min(2, max(1, frames.count)), sure: 0.8)
            .filter { !HuntText.looksLikePlate($0) }
        guard let best = sharpest else { return (nil, lines) }
        return (render(best.cg, best.o), lines)
    }

    /// The sharpest frame, upright, faces blurred, sharpened a touch, at most 2400 px for the screen.
    static func render(_ cg: CGImage, _ o: CGImagePropertyOrientation) -> UIImage? {
        var img = CIImage(cgImage: cg).oriented(o)
        let extent = img.extent
        let faces = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, orientation: o, options: [:]).perform([faces])
        let found = faces.results ?? []
        if !found.isEmpty {
            let blurred = img.clampedToExtent().applyingGaussianBlur(sigma: 40).cropped(to: extent)
            for f in found {
                let r = VNImageRectForNormalizedRect(f.boundingBox, Int(extent.width), Int(extent.height))
                    .insetBy(dx: -30, dy: -30).offsetBy(dx: extent.minX, dy: extent.minY)
                img = blurred.cropped(to: r).composited(over: img)
            }
        }
        img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.4])
        let longest = max(extent.width, extent.height)
        if longest > 2400 {
            img = img.applyingFilter("CILanczosScaleTransform",
                                     parameters: [kCIInputScaleKey: 2400 / longest, kCIInputAspectRatioKey: 1.0])
        }
        guard let out = CIContext().createCGImage(img, from: img.extent) else { return nil }
        return UIImage(cgImage: out)
    }

    static func orientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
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

    // MARK: keeping it

    func saveLead() {
        let keep = lines
        let here = CLLocationManager().location?.coordinate
        Task { [weak self] in
            do {
                let r = try await HuntAPI.sight(keep, lat: here?.latitude, lon: here?.longitude, kind: "enhance")
                let said = r.kept ? (r.isNew ? "Saved as a street lead." : "Already saved: seen again.")
                                  : "Your lists already have them."
                await MainActor.run { self?.note = said }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run { self?.problem = why }
            }
        }
    }

    func again() {
        image = nil
        lines = []
        note = ""
        problem = nil
    }
}

struct EnhanceView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = EnhanceModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let img = model.image {
                result(img)
            } else {
                camera
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.zoom) { _, z in model.setZoom(z) }
    }

    private var camera: some View {
        ZStack {
            if model.access == .granted {
                HuntPreview(session: model.session).ignoresSafeArea()
            }
            VStack(spacing: 12) {
                top
                Spacer()
                if !model.note.isEmpty {
                    Text(model.note)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .padding(10)
                        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                zoomBar
                EarsButton(title: model.working ? "Enhancing…" : "Enhance", icon: "plus.magnifyingglass") {
                    model.enhance()
                }
                .disabled(!model.ready || model.working)
                .opacity(model.ready && !model.working ? 1 : 0.5)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ChromeCaps("Enhance")
                Spacer()
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
            }
            Text("Zoom in on the sign or the number, steady the phone, tap Enhance. Signs and numbers only: faces get blurred, plates are left out.")
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            if model.access == .denied {
                EarsNote(text: "ORBIT can't use the camera. Turn it on in Settings, ORBIT, Camera.", warn: true)
            }
            if let p = model.problem { EarsNote(text: p, warn: true) }
        }
        .padding(14)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, 6)
    }

    private var zoomBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "minus.magnifyingglass").foregroundStyle(Color.chromeText2)
            Slider(value: $model.zoom, in: 1...10)
                .tint(Color.chromeIce)
            Image(systemName: "plus.magnifyingglass").foregroundStyle(Color.chromeText2)
            Text(String(format: "%.1fx", Double(model.zoom)))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.chromeText)
                .frame(width: 46)
        }
        .padding(10)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func result(_ img: UIImage) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Enhance", title: "What it says") { dismiss() }
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                if model.lines.isEmpty {
                    EarsNote(text: model.note, warn: true)
                } else {
                    ForEach(model.lines, id: \.self) { l in line(l) }
                    EarsButton(title: "Save as a street lead", icon: "tray.and.arrow.down") { model.saveLead() }
                    if !model.note.isEmpty { EarsNote(text: model.note) }
                }
                if let p = model.problem { EarsNote(text: p, warn: true) }
                EarsButton(title: "Again", icon: "arrow.counterclockwise", tint: Color.chromeWarm) { model.again() }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .background(EarsBackdrop())
    }

    @ViewBuilder private func line(_ l: String) -> some View {
        let phone = HuntText.phones(in: l).first
        HStack(spacing: 10) {
            Text(l)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .textSelection(.enabled)
            Spacer()
            if let p = phone, let u = HuntAPI.call(p) {
                Link(destination: u) {
                    Image(systemName: "phone.fill")
                        .foregroundStyle(Color.chromeOnline)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Call " + p)
            }
        }
        .padding(12)
        .chromeGlass(radius: 14)
    }
}
