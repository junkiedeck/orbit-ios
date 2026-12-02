import AVFoundation
import AVKit
import Speech
import SwiftUI
import UIKit
import Vision

// ORBIT 3.0 #44 Highlight Factory. Film a youth or high-school game from the stands (the ultra-wide sees the whole
// court) and mark the good plays as they happen: an AirPods Pro stem click, a volume button or the Mark button, then
// say the jersey number. When a recording stops, the phone keeps only the plays (a clip around each mark) and deletes
// the rest. It hears the number you said and reads numbers on jerseys (Speech and Vision, on the phone), you check
// them, and Rose's PC cuts a reel for each player and one for the team (Studio kind "highlights").
// Filming needs the school's or league's OK: the form asks who gave it before the camera starts, and the PC makes
// nothing without it. A reel goes only to that player's family, by hand. Nothing is posted or sold.

// MARK: - The game, as the phone keeps it

struct HighlightClip: Codable, Identifiable, Equatable {
    var file: String                // clip-01.mov
    var mark: Double                // seconds into the clip of its last mark: the play ends about a second later
    var length: Double
    var who: String                 // the numbers as the filmer typed or confirmed them: "23, 4"
    var heard: [String]             // said out loud after the mark
    var seen: [String]              // read on jerseys (suggestions)
    var checked: Bool               // heard and seen were looked for
    var id: String { file }
}

struct HighlightGame: Codable, Identifiable, Equatable {
    var id: String                  // game-20261202-183000, also its folder
    var sport: String
    var home: String
    var away: String
    var day: String                 // yyyy-MM-dd
    var permission: String          // who gave the OK to film
    var marks: [Double]             // seconds into the recording running now
    var parts: Int                  // recordings so far (each half can be its own)
    var clips: [HighlightClip]
    var made: Int                   // clips ever made, so a new one never reuses a name
    var job: String                 // the reels' Studio job on Rose's PC, once sent

    var title: String { "\(home.isEmpty ? "Home" : home) vs \(away.isEmpty ? "Away" : away)" }
}

// MARK: - Plays: windows, numbers, what was said, what's on the jerseys

private final class Once {
    private let lock = NSLock()
    private var done = false

    func run(_ f: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { f() }
    }
}

enum Plays {
    static let after: Double = 4                // seconds kept after a mark: time to say the number

    static let sports: [(key: String, label: String)] = [
        ("basketball", "Basketball"), ("volleyball", "Volleyball"), ("soccer", "Soccer"), ("football", "Football"),
        ("baseball", "Baseball"), ("softball", "Softball"), ("hockey", "Hockey"), ("wrestling", "Wrestling"),
        ("other", "Other"),
    ]

    /// Seconds kept before a mark: about one play of the sport.
    static func before(_ sport: String) -> Double {
        switch sport {
        case "basketball": return 8
        case "volleyball": return 7
        case "soccer": return 12
        default: return 10
        }
    }

    /// One window per play; marks close together share one, which runs to after its last mark.
    static func windows(_ marks: [Double], total: Double, before: Double,
                        after: Double) -> [(start: Double, end: Double, mark: Double)] {
        var out: [(start: Double, end: Double, mark: Double)] = []
        for raw in marks.sorted() {
            let m: Double = min(max(0, raw), total)         // a mark in the last instant before Stop still counts
            let start: Double = max(0, m - before)
            let end: Double = min(total, m + after)
            if let last = out.last, start < last.end {
                out[out.count - 1] = (start: last.start, end: max(last.end, end), mark: m)
            } else if end - start >= 1 {
                out.append((start: start, end: end, mark: m))
            }
        }
        return out
    }

    /// "#23" -> "23", "07" -> "7", "00" stays "00"; anything but a 1-2 digit number is nil.
    static func jersey(_ s: String) -> String? {
        let t: String = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard (1...2).contains(t.count), t.allSatisfy({ (c: Character) -> Bool in c.isASCII && c.isNumber }) else {
            return nil
        }
        if t == "00" { return "00" }
        return String(Int(t) ?? 0)
    }

    private static let ones: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// Jersey numbers in what someone said or typed: "23", "#4", "number 5", "twenty three", "double zero".
    static func numbers(in text: String) -> [String] {
        let words: [String] = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { (w: String) -> Bool in !w.isEmpty }
        var out: [String] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            let next: String = i + 1 < words.count ? words[i + 1] : ""
            var found: String?
            if let n = jersey(w) {
                found = n
            } else if w == "double" && (next == "zero" || next == "oh") {
                found = "00"
                i += 1
            } else if let t = tens[w] {
                if let o = ones[next], o >= 1, o <= 9 {
                    found = String(t + o)
                    i += 1
                } else {
                    found = String(t)
                }
            } else if let o = ones[w] {
                found = String(o)
            }
            if let f = found, !out.contains(f), out.count < 6 { out.append(f) }
            i += 1
        }
        return out
    }

    /// A stretch of a video into a new file. Re-encoded (HEVC 1080p) so the cut lands on the exact frame; passthrough
    /// when that preset can't be used.
    static func export(_ src: URL, into dest: URL, from: Double, until end: Double, preset: String,
                       type: AVFileType) async -> Bool {
        try? FileManager.default.removeItem(at: dest)
        guard let s = AVAssetExportSession(asset: AVURLAsset(url: src), presetName: preset) else { return false }
        s.outputURL = dest
        s.outputFileType = type
        s.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600),
                                  end: CMTime(seconds: end, preferredTimescale: 600))
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            s.exportAsynchronously {
                c.resume(returning: s.status == .completed)
            }
        }
    }

    static func clip(_ src: URL, into dest: URL, from: Double, until end: Double) async -> Bool {
        if await export(src, into: dest, from: from, until: end, preset: AVAssetExportPresetHEVC1920x1080, type: .mov) {
            return true
        }
        return await export(src, into: dest, from: from, until: end, preset: AVAssetExportPresetPassthrough, type: .mov)
    }

    /// A small still of the play, for the list.
    static func thumb(_ clip: URL, at t: Double, into dest: URL) async {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: clip))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        guard let cg = try? await gen.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image,
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.7) else { return }
        try? data.write(to: dest, options: .atomic)
    }

    /// The numbers the filmer said after the mark, heard on the phone (on-device recognition when it can).
    static func heard(_ clip: URL, from: Double, until end: Double) async -> [String] {
        guard end - from > 0.5, SFSpeechRecognizer.authorizationStatus() == .authorized,
              let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), rec.isAvailable else { return [] }
        let said = FileManager.default.temporaryDirectory.appendingPathComponent("said-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: said) }
        guard await export(clip, into: said, from: from, until: end, preset: AVAssetExportPresetAppleM4A, type: .m4a) else {
            return []
        }
        let req = SFSpeechURLRecognitionRequest(url: said)
        req.shouldReportPartialResults = false
        req.contextualStrings = ["number", "double zero"]
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        let text: String = await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            let once = Once()
            let task = rec.recognitionTask(with: req) { (r: SFSpeechRecognitionResult?, e: Error?) in
                if let r, r.isFinal {
                    once.run { c.resume(returning: r.bestTranscription.formattedString) }
                } else if e != nil {
                    once.run { c.resume(returning: "") }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                once.run {
                    task.cancel()
                    c.resume(returning: "")
                }
            }
        }
        return numbers(in: text)
    }

    /// Numbers on the players' shirts around the mark, read on the phone: the most-seen first, at most four.
    static func seen(_ clip: URL, at mark: Double) async -> [String] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: clip))
        gen.appliesPreferredTrackTransform = true
        var votes: [String: Int] = [:]
        for dt in [-1.2, -0.6, 0.0] {
            let at = CMTime(seconds: max(0, mark + dt), preferredTimescale: 600)
            guard let cg = try? await gen.image(at: at).image else { continue }
            for n in jerseys(cg) { votes[n, default: 0] += 1 }
        }
        let ranked: [(key: String, value: Int)] = votes.sorted { (a: (key: String, value: Int), b: (key: String, value: Int)) -> Bool in
            a.value != b.value ? a.value > b.value : a.key < b.key
        }
        return ranked.prefix(4).map { (p: (key: String, value: Int)) -> String in p.key }
    }

    /// The numbers in one frame: people first, then text on their bodies, so the scoreboard and banners don't count.
    static func jerseys(_ image: CGImage) -> [String] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        try? handler.perform([people])
        let boxes: [CGRect] = (people.results ?? [])
            .map { (o: VNHumanObservation) -> CGRect in o.boundingBox }
            .filter { (b: CGRect) -> Bool in b.height > 0.06 }
            .sorted { (a: CGRect, b: CGRect) -> Bool in a.height > b.height }
        var found: Set<String> = []
        for b in boxes.prefix(6) {
            let torso = CGRect(x: b.minX, y: b.minY + b.height * 0.3, width: b.width, height: b.height * 0.55)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if torso.isNull || torso.width < 0.005 || torso.height < 0.005 { continue }
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = false
            text.regionOfInterest = torso
            try? handler.perform([text])
            for o in text.results ?? [] {
                for c in o.topCandidates(2) where c.confidence >= 0.3 {
                    if let n = jersey(c.string) { found.insert(n) }
                }
            }
        }
        return Array(found)
    }
}

// MARK: - The camera

/// The back camera for a whole game: the ultra-wide when the phone has one, 1080p at 60 fps when it can (smooth
/// half-speed replays), HEVC, the game's own sound. The picture is level however the phone is held; a mark is a click
/// on an AirPods Pro stem, a volume button, or the Mark button. The app creates it, so its state changes on main.
final class GameCamera: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var running = false
    @Published private(set) var recording = false
    @Published private(set) var lens = ""
    @Published var problem: String?
    let session = AVCaptureSession()
    private(set) var began: Date?

    private let movieOut = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "orbit.highlights.camera")
    private var configured = false
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var done: ((URL?) -> Void)?

    func start() {
        let boot: () -> Void = { [weak self] in
            guard let self else { return }
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                self.queue.async { self.configure() }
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
        queue.async {
            if self.movieOut.isRecording { self.movieOut.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.running = false }
        }
    }

    private func configure() {
        if !configured {
            session.beginConfiguration()
            session.automaticallyConfiguresApplicationAudioSession = false
            let ultra = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
            let dev = ultra ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            var name = ""
            if let dev, let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) {
                session.addInput(input)
                let fast = GameCamera.sixty(dev)
                if !fast, session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
                DispatchQueue.main.async {              // read on main when a recording starts
                    self.rotation = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: nil)
                }
                name = (ultra != nil ? "Ultra wide" : "Wide") + (fast ? " · 60 fps" : " · 30 fps")
            }
            if session.canAddOutput(movieOut) { session.addOutput(movieOut) }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(input) {
                session.addInput(input)
            }
            session.commitConfiguration()
            if let c = movieOut.connection(with: .video) {
                let codecs: [AVVideoCodecType] = movieOut.availableVideoCodecTypes
                let pick: AVVideoCodecType? = [AVVideoCodecType.hevc, AVVideoCodecType.h264]
                    .first(where: { (t: AVVideoCodecType) -> Bool in codecs.contains(t) })
                if let codec = pick {
                    // Only keys the output lists, and compression settings never without the codec beside them
                    var settings: [String: Any] = [AVVideoCodecKey: codec]
                    if movieOut.supportedOutputSettingsKeys(for: c).contains(AVVideoCompressionPropertiesKey) {
                        settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: 9_000_000]   // ~65 MB a minute
                    }
                    movieOut.setOutputSettings(settings, for: c)
                }
                if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .standard }
            }
            configured = true
            let label = name
            DispatchQueue.main.async { self.lens = label }
        }
        StudioCamera.route(speaker: false)                  // the phone's own mic; any cue goes to the AirPods
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
        let seeing: Bool = session.inputs.contains { (i: AVCaptureInput) -> Bool in
            (i as? AVCaptureDeviceInput)?.device.hasMediaType(.video) ?? false
        }
        if seeing, !session.isRunning { session.startRunning() }
        let ok = seeing && session.isRunning
        DispatchQueue.main.async {
            self.running = ok
            if !ok {
                self.problem = seeing ? "The camera didn't start. Close other camera apps and try again."
                    : "This phone's back camera isn't available to ORBIT."
            }
        }
    }

    /// 1080p at 60 fps. False leaves the session's own 30 fps.
    static func sixty(_ dev: AVCaptureDevice) -> Bool {
        let fits: [AVCaptureDevice.Format] = dev.formats.filter { (f: AVCaptureDevice.Format) -> Bool in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let fast: Bool = f.videoSupportedFrameRateRanges.contains { (r: AVFrameRateRange) -> Bool in r.maxFrameRate >= 60 }
            return d.width == 1920 && d.height == 1080 && fast
        }
        guard let f = fits.first else { return false }
        do {
            try dev.lockForConfiguration()
        } catch {
            return false
        }
        dev.activeFormat = f
        dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
        dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 60)
        dev.unlockForConfiguration()
        return true
    }

    func record(to url: URL, _ done: @escaping (URL?) -> Void) {
        guard !recording else { return }
        recording = true
        began = nil
        let angle: CGFloat? = rotation?.videoRotationAngleForHorizonLevelCapture
        queue.async {
            guard self.session.isRunning, !self.movieOut.isRecording, self.session.outputs.contains(self.movieOut) else {
                DispatchQueue.main.async {
                    self.recording = false
                    done(nil)
                }
                return
            }
            self.done = done
            if let c = self.movieOut.connection(with: .video), let a = angle, c.isVideoRotationAngleSupported(a) {
                c.videoRotationAngle = a                    // level with the world: sideways makes a landscape video
            }
            self.movieOut.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stopRecording() {
        queue.async {
            if self.movieOut.isRecording { self.movieOut.stopRecording() }
        }
    }
}

extension GameCamera: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { self.began = Date() }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        var ok = error == nil
        if let e = error as NSError?, let fine = e.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool {
            ok = fine                                       // an interruption (a call, the app closing) still keeps it
        }
        let url: URL? = ok ? outputFileURL : nil
        queue.async {
            let done = self.done
            self.done = nil
            DispatchQueue.main.async {
                self.recording = false
                self.began = nil
                done?(url)
            }
        }
    }
}

/// The live picture, the whole frame (what is recorded), with the hardware marks: a volume button or an AirPods Pro
/// stem click.
struct GamePreview: UIViewRepresentable {
    let session: AVCaptureSession
    var mark: () -> Void

    final class Coordinator {
        var mark: () -> Void
        init(_ mark: @escaping () -> Void) { self.mark = mark }
    }

    func makeCoordinator() -> Coordinator { Coordinator(mark) }

    func makeUIView(context: Context) -> StudioPreviewUIView {
        let v = StudioPreviewUIView()
        v.backgroundColor = .black
        v.previewLayer?.videoGravity = .resizeAspect
        v.previewLayer?.session = session
        LensCamera.portrait(v.previewLayer?.connection)
        if #available(iOS 17.2, *) {
            let c = context.coordinator
            let press = AVCaptureEventInteraction { event in
                if event.phase == .ended { c.mark() }
            }
            v.addInteraction(press)
        }
        return v
    }

    func updateUIView(_ uiView: StudioPreviewUIView, context: Context) {
        context.coordinator.mark = mark
    }
}

// MARK: - The store

@MainActor
final class HighlightsStore: ObservableObject {
    enum Stage { case setup, filming, review }

    @Published private(set) var games: [HighlightGame] = []
    @Published private(set) var game: HighlightGame?
    @Published private(set) var stage: Stage = .setup
    @Published private(set) var step = ""
    @Published private(set) var busy = false
    @Published private(set) var jobs: [String: StudioJob] = [:]
    @Published private(set) var flash = 0               // counts marks, so the screen can blink
    @Published var problem: String?
    let camera = GameCamera()
    private var lastMark = Date.distantPast
    private var thumbs: [String: UIImage] = [:]

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let f = base.appendingPathComponent("highlights", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    static func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    func load() async {
        let names: [String] = (try? FileManager.default.contentsOfDirectory(atPath: Self.root.path)) ?? []
        var list: [HighlightGame] = []
        for n in names {
            let f = Self.folder(n).appendingPathComponent("game.json")
            guard let d = try? Data(contentsOf: f), let g = try? JSONDecoder().decode(HighlightGame.self, from: d) else {
                continue
            }
            list.append(g)
        }
        games = list.sorted { (a: HighlightGame, b: HighlightGame) -> Bool in a.id > b.id }
        await refreshJobs()
    }

    func refreshJobs() async {
        for g in games where !g.job.isEmpty {
            if let r = try? await StudioAPI.job(g.job), !r.job.id.isEmpty { jobs[g.job] = r.job }
        }
    }

    private func save(_ g: HighlightGame) {
        let dir = Self.folder(g.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(g) { try? d.write(to: dir.appendingPathComponent("game.json"), options: .atomic) }
        if let i = games.firstIndex(where: { (x: HighlightGame) -> Bool in x.id == g.id }) {
            games[i] = g
        } else {
            games.insert(g, at: 0)
        }
        if game?.id == g.id { game = g }
    }

    private static func now(_ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: Date())
    }

    private static func tidy(_ s: String, _ n: Int) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(n))
    }

    // MARK: filming

    func begin(sport: String, home: String, away: String, permission: String) {
        let g = HighlightGame(id: "game-" + Self.now("yyyyMMdd-HHmmss"), sport: sport, home: Self.tidy(home, 28),
                              away: Self.tidy(away, 28), day: Self.now("yyyy-MM-dd"),
                              permission: Self.tidy(permission, 120), marks: [], parts: 0, clips: [], made: 0, job: "")
        problem = nil
        game = g
        save(g)
        film()
    }

    func film() {
        guard game != nil else { return }
        problem = nil
        stage = .filming
        UIApplication.shared.isIdleTimerDisabled = true     // awake on the stand between plays
        camera.start()
    }

    func record() {
        guard var g = game, !camera.recording, camera.running, !busy else { return }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let free: Int64 = (try? base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        if free < 1_500_000_000 {
            problem = "The phone is almost full. Free up a few GB first: half a game takes about 2 GB until it's cut."
            return
        }
        problem = nil
        g.parts += 1
        g.marks = []
        save(g)
        let url = Self.folder(g.id).appendingPathComponent("part-\(g.parts).mov")
        UIApplication.shared.isIdleTimerDisabled = true
        camera.record(to: url) { [weak self] (saved: URL?) in
            Task { @MainActor in await self?.recorded(saved) }
        }
    }

    func mark() {
        guard var g = game, camera.recording, let began = camera.began else { return }
        let now = Date()
        guard now.timeIntervalSince(lastMark) > 1.2 else { return }      // one click, one mark
        lastMark = now
        g.marks.append(now.timeIntervalSince(began))
        save(g)
        flash += 1
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }

    func stopRecording() {
        camera.stopRecording()                              // recorded() follows
    }

    func toggle() {
        if camera.recording {
            stopRecording()
        } else {
            record()
        }
    }

    /// Done filming: back to the plays (or the form, when nothing was filmed).
    func doneFilming() {
        guard !camera.recording else { return }
        camera.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        stage = (game?.parts ?? 0) > 0 ? .review : .setup
    }

    /// A recording ended: keep a clip around each mark, then the recording goes.
    private func recorded(_ url: URL?) async {
        UIApplication.shared.isIdleTimerDisabled = false
        guard var g = game else { return }
        guard let url else {
            try? FileManager.default.removeItem(at: Self.folder(g.id).appendingPathComponent("part-\(g.parts).mov"))
            g.marks = []
            save(g)
            problem = "That recording didn't save, so its marks are gone. Record again."
            return
        }
        camera.stop()
        stage = .review
        busy = true
        defer {
            busy = false
            step = ""
        }
        let seconds: Double = (try? await AVURLAsset(url: url).load(.duration))?.seconds ?? 0
        let total: Double = seconds.isFinite ? seconds : 0
        if total <= 0, !g.marks.isEmpty {
            problem = "That recording couldn't be read. It's still on the phone: open this game again to try once more."
            return
        }
        let wins = Plays.windows(g.marks, total: total, before: Plays.before(g.sport), after: Plays.after)
        let dir = Self.folder(g.id)
        var made = g.made
        var fresh: [HighlightClip] = []
        var missed: [(start: Double, end: Double)] = []
        for (k, w) in wins.enumerated() {
            step = "Keeping play \(k + 1) of \(wins.count)…"
            let n = made + 1
            let name = String(format: "clip-%02d.mov", n)
            guard await Plays.clip(url, into: dir.appendingPathComponent(name), from: w.start, until: w.end) else {
                missed.append((start: w.start, end: w.end))
                continue
            }
            let c = HighlightClip(file: name, mark: w.mark - w.start, length: w.end - w.start, who: "", heard: [],
                                  seen: [], checked: false)
            await Plays.thumb(dir.appendingPathComponent(name), at: c.mark - 0.5,
                              into: dir.appendingPathComponent(String(format: "thumb-%02d.jpg", n)))
            fresh.append(c)
            made = n
        }
        var now: HighlightGame = g
        if let live = game, live.id == g.id { now = live }  // keeps numbers typed while the plays were cut
        now.clips.append(contentsOf: fresh)
        now.made = made
        now.marks = g.marks.filter { (m: Double) -> Bool in
            let at: Double = min(max(0, m), total)
            return missed.contains { (w: (start: Double, end: Double)) -> Bool in at >= w.start && at <= w.end }
        }
        save(now)
        if missed.isEmpty {
            try? FileManager.default.removeItem(at: url)    // only the plays are kept
            if wins.isEmpty { problem = "No plays were marked in that recording, so none of it was kept." }
        } else {
            problem = "\(missed.count) of the plays didn't save. Open this game again to try them again."
        }
        await read()
    }

    /// Who's in each play: the number said after the mark and numbers on jerseys, worked out on the phone.
    func read() async {
        guard let start = game else { return }
        let todo: [HighlightClip] = start.clips.filter { (c: HighlightClip) -> Bool in !c.checked }
        if todo.isEmpty { return }
        let was = busy
        busy = true
        defer {
            busy = was
            step = ""
        }
        let hear = await Self.speechAllowed()
        for (k, c) in todo.enumerated() {
            guard game?.id == start.id else { return }
            let url = Self.folder(start.id).appendingPathComponent(c.file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            step = "Reading play \(k + 1) of \(todo.count)…"
            var heard: [String] = []
            if hear { heard = await Plays.heard(url, from: c.mark + 0.3, until: c.length) }
            let seen: [String] = await Plays.seen(url, at: c.mark)
            guard var g = game, g.id == start.id,
                  let i = g.clips.firstIndex(where: { (x: HighlightClip) -> Bool in x.id == c.id }) else { continue }
            g.clips[i].heard = heard                        // onto the game as it is now: typed numbers stay
            g.clips[i].seen = seen
            if g.clips[i].who.isEmpty { g.clips[i].who = heard.joined(separator: ", ") }
            g.clips[i].checked = true
            save(g)
        }
    }

    static func speechAllowed() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                SFSpeechRecognizer.requestAuthorization { (s: SFSpeechRecognizerAuthorizationStatus) in
                    c.resume(returning: s == .authorized)
                }
            }
        default:
            return false
        }
    }

    // MARK: the plays

    func open(_ g: HighlightGame) {
        guard !busy else { return }
        problem = nil
        game = g
        stage = .review
        let left = Self.folder(g.id).appendingPathComponent("part-\(g.parts).mov")
        if !g.marks.isEmpty, FileManager.default.fileExists(atPath: left.path) {
            Task { await recorded(left) }                   // ORBIT closed while filming: keep that part's plays
        } else if g.job.isEmpty, g.clips.contains(where: { (c: HighlightClip) -> Bool in !c.checked }) {
            Task { await read() }                           // closed while the numbers were read: finish that
        }
    }

    func back() {
        guard !busy else { return }
        camera.stop()
        game = nil
        stage = .setup
    }

    func setWho(_ id: String, _ text: String) {
        guard var g = game, let i = g.clips.firstIndex(where: { (c: HighlightClip) -> Bool in c.id == id }) else { return }
        g.clips[i].who = String(text.prefix(40))
        save(g)
    }

    func add(_ number: String, to id: String) {
        guard let c = game?.clips.first(where: { (c: HighlightClip) -> Bool in c.id == id }) else { return }
        var list = Plays.numbers(in: c.who)
        if !list.contains(number) { list.append(number) }
        setWho(id, list.joined(separator: ", "))
    }

    /// A mis-mark: the play leaves the phone and, when the reels are made again, the reels.
    func drop(_ id: String) {
        guard var g = game, let i = g.clips.firstIndex(where: { (c: HighlightClip) -> Bool in c.id == id }) else { return }
        let dir = Self.folder(g.id)
        let file = g.clips[i].file
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(Self.thumbName(file)))
        g.clips.remove(at: i)
        save(g)
    }

    func clipURL(_ c: HighlightClip) -> URL? {
        guard let g = game else { return nil }
        let u = Self.folder(g.id).appendingPathComponent(c.file)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func thumbName(_ file: String) -> String {
        file.replacingOccurrences(of: "clip-", with: "thumb-").replacingOccurrences(of: ".mov", with: ".jpg")
    }

    func thumb(_ c: HighlightClip) -> UIImage? {
        guard let g = game else { return nil }
        let key = g.id + "/" + c.file
        if let t = thumbs[key] { return t }
        let name = Self.thumbName(c.file)
        guard let img = UIImage(contentsOfFile: Self.folder(g.id).appendingPathComponent(name).path) else { return nil }
        thumbs[key] = img
        return img
    }

    func remove(_ g: HighlightGame) {
        try? FileManager.default.removeItem(at: Self.folder(g.id))
        games.removeAll { (x: HighlightGame) -> Bool in x.id == g.id }
    }

    /// What the PC needs: the teams, the day, who gave the OK, and per clip its numbers and where the play ends.
    static func details(_ g: HighlightGame) throws -> Data {
        let clips: [[String: Any]] = g.clips.map { (c: HighlightClip) -> [String: Any] in
            ["file": c.file, "numbers": Plays.numbers(in: c.who), "end": c.mark + 1.0]
        }
        let body: [String: Any] = ["sport": g.sport, "home": g.home, "away": g.away, "date": g.day,
                                   "permission": g.permission, "clips": clips]
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// Sends the plays and who's in them; Rose's PC cuts the reels. Sending again (numbers fixed) makes them again.
    func send() async {
        guard var g = game, !busy, !g.clips.isEmpty else { return }
        busy = true
        problem = nil
        defer {
            busy = false
            step = ""
        }
        do {
            if g.job.isEmpty {
                step = "Starting the reels on your PC…"
                let started: [String: Any] = try await StudioAPI.op(["op": "new", "kind": "highlights", "title": g.title])
                let id = EarsAPI.str(started["id"])
                if id.isEmpty { throw EarsAPI.Failure(message: "Rose's PC didn't start the reels.") }
                g.job = id
                save(g)
            }
            let dir = Self.folder(g.id)
            for (i, c) in g.clips.enumerated() {
                let url = dir.appendingPathComponent(c.file)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }     // already on the PC
                step = "Sending play \(i + 1) of \(g.clips.count)…"
                try await StudioAPI.upload(g.job, name: c.file, file: url, type: "video/quicktime")
            }
            step = "Sending who's in each play…"
            let details: Data = try Self.details(g)
            try await StudioAPI.upload(g.job, name: "game.json", data: details, type: "application/json")
            step = "Rose is cutting the reels…"
            try await StudioAPI.make(g.job)
            for c in g.clips { try? FileManager.default.removeItem(at: dir.appendingPathComponent(c.file)) }
            Haptics.select()
            if let r = try? await StudioAPI.job(g.job), !r.job.id.isEmpty { jobs[g.job] = r.job }
        } catch {
            problem = EarsAPI.message(error)
        }
    }

    /// Checks on the reels while the PC is cutting them.
    func watch() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(6))
            if jobs.values.contains(where: { (j: StudioJob) -> Bool in j.working }) { await refreshJobs() }
        }
    }
}

// MARK: - Screens

struct HighlightsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = HighlightsStore()

    var body: some View {
        ZStack {
            EarsBackdrop()
            switch store.stage {
            case .setup:
                HighlightsSetup(store: store) { dismiss() }
            case .filming:
                HighlightsFilming(store: store, camera: store.camera)
            case .review:
                HighlightsReview(store: store)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await store.load()
            await store.watch()
        }
        .onDisappear {
            store.camera.stop()                             // a recording stops too; its marks wait in the game
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

/// The game, and the OK to film it. The camera stays off until someone with the say has said yes.
struct HighlightsSetup: View {
    private struct Ref: Identifiable {
        let id: String
    }

    @ObservedObject var store: HighlightsStore
    let close: () -> Void
    @State private var sport = "basketball"
    @State private var home = ""
    @State private var away = ""
    @State private var permission = ""
    @State private var familyOnly = false
    @State private var reels: Ref?
    @State private var removing: HighlightGame?

    init(store: HighlightsStore, close: @escaping () -> Void) {
        self.store = store
        self.close = close
    }

    private var ready: Bool {
        familyOnly && permission.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Highlight Factory", title: "Film a game", close: close)
                EarsNote(text: "Film from the stands with the phone sideways. When something good happens, click an AirPod, press a volume button or tap Mark, then say the number. Only the plays are kept, and Rose's PC cuts a reel for each player.")
                gameCard
                okCard
                ChromePill(title: "Start filming", trailing: "video", height: 44, fontSize: 15) {
                    store.begin(sport: sport, home: home, away: away, permission: permission)
                }
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
                .accessibilityIdentifier("highlights.start")
                if let p = store.problem { EarsNote(text: p, warn: true) }
                if !store.games.isEmpty { earlier }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 30)
        }
        .fullScreenCover(item: $reels) { r in
            StudioJobView(id: r.id)
        }
        .confirmationDialog("Delete this game from the phone?", isPresented: Binding<Bool>(
            get: { removing != nil }, set: { (on: Bool) in if !on { removing = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let g = removing { store.remove(g) }
                removing = nil
            }
        } message: {
            Text("Its plays and numbers go. Reels already on your PC stay there.")
        }
    }

    private var gameCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("The game")
            Picker("Sport", selection: $sport) {
                ForEach(Plays.sports, id: \.key) { s in
                    Text(s.label).tag(s.key)
                }
            }
            .pickerStyle(.menu)
            .tint(Color.chromeIce)
            field("Home team", text: $home)
            field("Away team", text: $away)
        }
        .padding(14)
        .chromeGlass(radius: 18)
    }

    private var okCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("The OK to film")
            TextField("", text: $permission, prompt: Text("Who said yes? The school, the league or the coach"))
                .textInputAutocapitalization(.words)
                .font(.system(size: 15))
                .foregroundStyle(Color.chromeText)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                .accessibilityIdentifier("highlights.permission")
            Toggle(isOn: $familyOnly) {
                Text("Each player's reel goes only to their own family")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText2)
            }
            .tint(Color.chromeIce)
            .accessibilityIdentifier("highlights.family")
            Text("Youth games need the school's or league's OK before anyone films. Nothing is posted or sold from here.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.chromeText3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .chromeGlass(radius: 18)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(label))
            .textInputAutocapitalization(.words)
            .font(.system(size: 15))
            .foregroundStyle(Color.chromeText)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("Games on this phone")
            ForEach(store.games) { g in
                gameRow(g)
            }
        }
    }

    private func status(_ g: HighlightGame) -> String {
        if let j = store.jobs[g.job] {
            if j.ready { return "Reels ready" }
            if j.failed { return "The reels didn't finish" }
            return "Rose is cutting the reels"
        }
        if !g.job.isEmpty { return "Sent to your PC" }
        if !g.marks.isEmpty { return "Plays still to keep" }
        return g.clips.isEmpty ? "No plays yet" : "\(g.clips.count) play\(g.clips.count == 1 ? "" : "s") to check"
    }

    private func gameRow(_ g: HighlightGame) -> some View {
        HStack(spacing: 10) {
            Button {
                store.open(g)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sportscourt")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.chromeIce)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: g.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.chromeText)
                            .lineLimit(1)
                        Text(verbatim: g.day + " · " + status(g))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.chromeText3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !g.job.isEmpty {
                Button {
                    reels = Ref(id: g.job)
                } label: {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.chromeIce)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Open the reels")
            }
            Button {
                removing = g
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText3)
                    .frame(width: 36, height: 40)
            }
            .accessibilityLabel("Delete this game")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .chromeGlass(radius: 14)
    }
}

/// Filming: the whole frame, a record button, and Mark. The labels turn with the phone (the screen stays portrait).
struct HighlightsFilming: View {
    @ObservedObject var store: HighlightsStore
    @ObservedObject var camera: GameCamera
    @State private var turn: Double = 0
    @State private var blink = false

    init(store: HighlightsStore, camera: GameCamera) {
        self.store = store
        self.camera = camera
    }

    var body: some View {
        ZStack {
            GamePreview(session: camera.session) { store.mark() }
                .ignoresSafeArea()
            Color.white
                .opacity(blink ? 0.16 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if let p = store.problem ?? camera.problem { problemLine(p) }
                bottomBar
            }
        }
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            turn = HighlightsFilming.angle(UIDevice.current.orientation, keeping: 0)
        }
        .onDisappear {
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) {
                turn = HighlightsFilming.angle(UIDevice.current.orientation, keeping: turn)
            }
        }
        .onChange(of: store.flash) { _, _ in
            blink = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                withAnimation(.easeOut(duration: 0.45)) { blink = false }
            }
        }
    }

    /// How far to turn a label so it reads upright on a phone held this way.
    static func angle(_ o: UIDeviceOrientation, keeping keep: Double) -> Double {
        switch o {
        case .portrait: return 0
        case .landscapeLeft: return 90
        case .landscapeRight: return -90
        default: return keep
        }
    }

    private var marks: Int { store.game?.marks.count ?? 0 }

    private var lensLine: String {
        if camera.access == .denied { return "Camera off for ORBIT: turn it on in Settings" }
        return camera.lens.isEmpty ? "Starting the camera…" : camera.lens
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if !camera.recording {
                ChromeCircleButton(icon: "chevron.down", label: "Done filming") { store.doneFilming() }
            }
            Spacer(minLength: 0)
            Text(verbatim: lensLine)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(0.45)))
                .rotationEffect(.degrees(turn))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func problemLine(_ p: String) -> some View {
        Text(verbatim: p)
            .font(.system(size: 13))
            .foregroundStyle(Color.chromeWarm)
            .multilineTextAlignment(.center)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.6)))
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 0) {
            recordButton
                .frame(maxWidth: .infinity)
            markButton
                .frame(maxWidth: .infinity)
            counter
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 18)
        .background(Color.black.opacity(0.45).ignoresSafeArea(edges: .bottom))
    }

    private var recordButton: some View {
        Button {
            store.toggle()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.9), lineWidth: 3)
                    .frame(width: 64, height: 64)
                RoundedRectangle(cornerRadius: camera.recording ? 6 : 26, style: .continuous)
                    .fill(Color.red)
                    .frame(width: camera.recording ? 26 : 52, height: camera.recording ? 26 : 52)
            }
        }
        .disabled(!camera.running || store.busy)
        .accessibilityLabel(camera.recording ? "Stop recording" : "Record")
        .accessibilityIdentifier("highlights.record")
    }

    private var markButton: some View {
        Button {
            store.mark()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .font(.system(size: 26))
                Text("Mark")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(camera.recording ? Color.black : Color.white.opacity(0.4))
            .frame(width: 84, height: 84)
            .background(Circle().fill(camera.recording ? Color.chromeIce : Color.white.opacity(0.12)))
            .rotationEffect(.degrees(turn))
        }
        .disabled(!camera.recording)
        .accessibilityIdentifier("highlights.mark")
    }

    private var counter: some View {
        VStack(spacing: 3) {
            Text(verbatim: "\(marks)")
                .font(.system(size: 26, weight: .light).monospacedDigit())
                .foregroundStyle(Color.white)
            Text(marks == 1 ? "play" : "plays")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.7))
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(verbatim: clock)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(camera.recording ? Color.red : Color.white.opacity(0.5))
            }
        }
        .rotationEffect(.degrees(turn))
    }

    private var clock: String {
        guard camera.recording, let b = camera.began else { return "--:--" }
        let s = Int(Date().timeIntervalSince(b))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The plays: check who's in each one, then send them for the reels.
struct HighlightsReview: View {
    private struct Ref: Identifiable {
        let id: String
    }

    private struct Playing: Identifiable {
        let id: String
        let url: URL
    }

    @ObservedObject var store: HighlightsStore
    @State private var reels: Ref?
    @State private var playing: Playing?
    @State private var dropping: HighlightClip?

    init(store: HighlightsStore) {
        self.store = store
    }

    private func play(_ c: HighlightClip, _ url: URL?) {
        guard let url else { return }
        playing = Playing(id: c.id, url: url)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                EarsHeader(caps: "Highlight Factory", title: store.game?.title ?? "The plays") { store.back() }
                if !store.step.isEmpty { working }
                if let p = store.problem { EarsNote(text: p, warn: true) }
                if let g = store.game {
                    if let j = store.jobs[g.job] { reelsRow(j) }
                    Text(verbatim: summary(g))
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVStack(spacing: 8) {
                        ForEach(Array(g.clips.enumerated()), id: \.element.id) { pair in
                            clipRow(pair.offset, pair.element)
                        }
                    }
                    actions(g)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $playing) { p in
            AvatarTakePlayer(url: p.url)
        }
        .fullScreenCover(item: $reels) { r in
            StudioJobView(id: r.id)
        }
        .confirmationDialog("Take this play out?", isPresented: Binding<Bool>(
            get: { dropping != nil }, set: { (on: Bool) in if !on { dropping = nil } }), titleVisibility: .visible) {
            Button("Take it out", role: .destructive) {
                if let c = dropping { store.drop(c.id) }
                dropping = nil
            }
        } message: {
            Text("It leaves the phone, and the reels when they're made again.")
        }
    }

    private var working: some View {
        HStack(spacing: 8) {
            ProgressView().tint(Color.chromeIce)
            Text(verbatim: store.step)
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
        }
    }

    private func summary(_ g: HighlightGame) -> String {
        let n = g.clips.count
        if n == 0 { return store.busy ? "" : "No plays yet. Film more and mark the good ones." }
        let named = g.clips.filter { (c: HighlightClip) -> Bool in !Plays.numbers(in: c.who).isEmpty }.count
        return "\(n) play\(n == 1 ? "" : "s"), \(named) with numbers. Check who's in each one: a play without a number still goes in the team's reel."
    }

    private func reelsLine(_ j: StudioJob) -> String {
        if j.ready { return "The reels are ready" }
        return j.failed ? "The reels didn't finish" : "Rose is cutting the reels"
    }

    private func reelsRow(_ j: StudioJob) -> some View {
        Button {
            reels = Ref(id: j.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: j.ready ? "play.rectangle.fill" : (j.failed ? "exclamationmark.triangle" : "film"))
                    .font(.system(size: 18))
                    .foregroundStyle(j.failed ? Color.chromeWarm : Color.chromeIce)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: reelsLine(j))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                    Text(verbatim: j.ready ? "Watch them, then send each family their own" : j.note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if j.working { ProgressView().tint(Color.chromeIce) }
            }
            .padding(12)
            .chromeGlass(radius: 14)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("highlights.reels")
    }

    private func clipRow(_ i: Int, _ c: HighlightClip) -> some View {
        let who = Binding<String>(get: { c.who }, set: { (v: String) in store.setWho(c.id, v) })
        let url: URL? = store.clipURL(c)
        return HStack(alignment: .top, spacing: 10) {
            Button {
                play(c, url)
            } label: {
                ZStack {
                    if let t = store.thumb(c) {
                        Image(uiImage: t)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.white.opacity(0.06)
                    }
                    if url != nil {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.white)
                            .shadow(radius: 3)
                    }
                }
                .frame(width: 104, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(url == nil)
            .accessibilityLabel("Play \(i + 1)")
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: String(format: "Play %d · %d s", i + 1, Int(c.length.rounded())))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.chromeText2)
                TextField("", text: who, prompt: Text("Who? 23, 4"))
                    .keyboardType(.numbersAndPunctuation)
                    .font(.system(size: 15).monospacedDigit())
                    .foregroundStyle(Color.chromeText)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                if !c.seen.isEmpty { seenRow(c) }
            }
            Button {
                dropping = c
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Take play \(i + 1) out")
            .disabled(store.busy)
        }
        .padding(10)
        .chromeGlass(radius: 14)
    }

    private func seenRow(_ c: HighlightClip) -> some View {
        HStack(spacing: 6) {
            Text("On jerseys:")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.chromeText3)
            ForEach(c.seen, id: \.self) { n in
                Button {
                    store.add(n, to: c.id)
                } label: {
                    Text(verbatim: "#" + n)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.chromeIce)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().stroke(Color.chromeIce.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actions(_ g: HighlightGame) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromePill(title: g.job.isEmpty ? "Make the reels" : "Make the reels again", trailing: "film.stack",
                       height: 44, fontSize: 15) {
                Task { await store.send() }
            }
            .disabled(g.clips.isEmpty || store.busy)
            .opacity(g.clips.isEmpty || store.busy ? 0.5 : 1)
            .accessibilityIdentifier("highlights.send")
            ChromePill(title: "Film more of this game", trailing: "video", height: 38, fontSize: 14) {
                store.film()
            }
            .disabled(store.busy)
            Text("A player's reel goes only to that player's family, sent by you. Rose's PC posts nothing.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.chromeText3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
    }
}
