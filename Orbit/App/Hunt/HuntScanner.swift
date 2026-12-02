import AVFoundation
import CoreLocation
import SwiftUI
import UIKit
import Vision

// ORBIT 3.0 phase 4: #6 Street Scanner and #45 Truck Spotter. The phone (in a hand, or a dash mount, hands off) reads
// text on the go about once a second with on-device recognition. A contractor licence number on a work truck is looked
// up and Rose says who it is in the AirPods; signs and new-business banners go to the PC with where they were seen and
// become street leads when the lists don't know them. Frames are never stored or sent; plate-like text is dropped.

final class HuntScanner: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                         CLLocationManagerDelegate {
    struct Entry: Identifiable {
        let id = UUID()
        let at: Date
        let text: String
        let truck: Bool
    }

    @Published private(set) var running = false
    @Published private(set) var access: StudioCamera.Access = .unknown
    @Published private(set) var log: [Entry] = []
    @Published private(set) var signs = 0
    @Published private(set) var banners = 0
    @Published private(set) var trucks = 0
    @Published private(set) var reading: [String] = []
    @Published var signsOn = true
    @Published var trucksOn = true
    @Published var problem: String?

    let session = AVCaptureSession()
    let voice = EarSpeaker()

    private let queue = DispatchQueue(label: "orbit.hunt.scanner")
    private let output = AVCaptureVideoDataOutput()
    private let lm = CLLocationManager()
    private var configured = false              // on `queue`
    private var lastRead = 0.0                  // on `queue`
    private var orientation: CGImagePropertyOrientation = .right
    private var gate = SightGate()
    private var ccbOnce = OnceEvery(600)
    private var here: CLLocation?

    // MARK: start and stop

    func start() {
        guard !running else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBest
        lm.requestWhenInUseAuthorization()
        lm.startUpdatingLocation()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(self, selector: #selector(turned),
                                               name: UIDevice.orientationDidChangeNotification, object: nil)
        turned()
        voice.rate = 0.5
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
        UIApplication.shared.isIdleTimerDisabled = false
        lm.stopUpdatingLocation()
        NotificationCenter.default.removeObserver(self, name: UIDevice.orientationDidChangeNotification, object: nil)
        guard running else { return }
        running = false
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        queue.async { [weak self] in self?.session.stopRunning() }
        voice.say("Scanner off: \(signs) new signs, \(banners) banners, \(trucks) trucks.")
    }

    private func boot() {
        running = true
        voice.say("Scanner on. Eyes on the road, I'll call them out.")
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func configure() {
        configured = true
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        if let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) {
            session.addInput(input)
            if (try? cam.lockForConfiguration()) != nil {
                if cam.isFocusModeSupported(.continuousAutoFocus) { cam.focusMode = .continuousAutoFocus }
                if cam.isAutoFocusRangeRestrictionSupported { cam.autoFocusRangeRestriction = .far }
                cam.unlockForConfiguration()
            }
        }
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        if session.inputs.isEmpty {
            DispatchQueue.main.async { self.problem = "The camera didn't start." }
        }
    }

    /// Which way up the text is: portrait in a hand, landscape in most dash mounts.
    @objc private func turned() {
        switch UIDevice.current.orientation {
        case .landscapeLeft: orientation = .up
        case .landscapeRight: orientation = .down
        case .portraitUpsideDown: orientation = .left
        case .portrait: orientation = .right
        default: break
        }
    }

    // MARK: reading

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastRead >= 0.9, let px = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastRead = now
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.minimumTextHeight = 0.015
        try? VNImageRequestHandler(cvPixelBuffer: px, orientation: orientation, options: [:]).perform([req])
        let lines: [String] = (req.results ?? []).compactMap { o -> String? in
            guard let c = o.topCandidates(1).first, c.confidence >= 0.4 else { return nil }
            return c.string
        }
        guard !lines.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.read(lines) }
    }

    private func read(_ raw: [String]) {
        guard running else { return }
        reading = Array(HuntText.clean(raw).prefix(5))
        let t = Date().timeIntervalSince1970
        let lat = here?.coordinate.latitude
        let lon = here?.coordinate.longitude
        if trucksOn {
            for n in HuntText.ccbNumbers(in: raw) {
                if ccbOnce.first(n, at: t) { lookUp(n, lat: lat, lon: lon) }
            }
        }
        guard signsOn else { return }
        let lines = HuntText.clean(raw)
        guard HuntText.worthSending(lines), gate.allow(lines, at: t) else { return }
        Task { [weak self] in
            guard let r = try? await HuntAPI.sight(lines, lat: lat, lon: lon, kind: "sign") else { return }
            await MainActor.run { self?.sighted(r.kept, r.isNew, r.say) }
        }
    }

    private func lookUp(_ n: String, lat: Double?, lon: Double?) {
        Task { [weak self] in
            do {
                let say = try await HuntAPI.ccb(n, lat: lat, lon: lon)
                await MainActor.run { self?.spoke(say) }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run { self?.problem = why }
            }
        }
    }

    private func spoke(_ say: String) {
        guard !say.isEmpty else { return }
        trucks += 1
        note(say, truck: true)
        voice.say(say)
    }

    private func sighted(_ kept: Bool, _ isNew: Bool, _ say: String) {
        guard kept, isNew, !say.isEmpty else { return }
        if say.contains("banner") { banners += 1 } else { signs += 1 }
        note(say, truck: false)
        voice.say(say)
    }

    private func note(_ text: String, truck: Bool) {
        log.insert(Entry(at: Date(), text: text, truck: truck), at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }

    // MARK: location

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 100 else { return }
        here = l
    }
}

/// The camera picture for Hunt's screens.
struct HuntPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> HuntPreviewView {
        let v = HuntPreviewView()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: HuntPreviewView, context: Context) {}
}

final class HuntPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

/// Street Scanner's screen: start it before you drive; no touching after that. Rose calls things out.
struct HuntScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var scanner = HuntScanner()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if scanner.access == .granted {
                HuntPreview(session: scanner.session).ignoresSafeArea()
            }
            VStack(spacing: 12) {
                header
                Spacer()
                feed
                stopButton
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .onAppear { scanner.start() }
        .onDisappear { scanner.stop() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ChromeCaps(scanner.running ? "Street Scanner · on" : "Street Scanner")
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
            HStack(spacing: 14) {
                count(scanner.signs, "new signs")
                count(scanner.banners, "banners")
                count(scanner.trucks, "trucks")
            }
            HStack(spacing: 10) {
                Toggle("Signs", isOn: $scanner.signsOn).toggleStyle(.button).tint(Color.chromeIce)
                Toggle("Trucks (CCB)", isOn: $scanner.trucksOn).toggleStyle(.button).tint(Color.chromeIce)
            }
            .font(.system(size: 13, weight: .semibold))
            if scanner.access == .denied {
                EarsNote(text: "ORBIT can't use the camera. Turn it on in Settings, ORBIT, Camera.", warn: true)
            }
            if let p = scanner.problem { EarsNote(text: p, warn: true) }
        }
        .padding(14)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, 6)
    }

    private func count(_ n: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(n)")
                .font(.system(size: 26, weight: .light, design: .rounded))
                .foregroundStyle(Color.chromeText)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.chromeText2)
        }
    }

    private var feed: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(scanner.log.prefix(4)) { e in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: e.truck ? "box.truck" : "signpost.right")
                        .foregroundStyle(e.truck ? Color.chromeWarm : Color.chromeIce)
                    Text(e.text)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if scanner.log.isEmpty {
                Text(scanner.reading.isEmpty ? "Point it at the street: signs, banners, work trucks."
                                             : "Reading: " + scanner.reading.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var stopButton: some View {
        EarsButton(title: "Stop", icon: "stop.fill", tint: Color.chromeWarm) {
            scanner.stop()
            dismiss()
        }
    }
}
