import AVFoundation
import SwiftUI
import UIKit

// ORBIT 3.0 phase 3, Studio: one flow for every camera product. Details first, then a guided shoot (the steps below;
// Rose says the cues in the AirPods for Shot Caller and Lot Shooter and asks for another take when one is dark,
// blurry or shaky), then everything goes to Rose's PC, which makes the page or the videos. Nothing goes public here.

struct StudioStep: Identifiable {
    enum Mode { case photo, video, voice, take }

    let id = UUID()
    let name: String
    let say: String
    let mode: Mode
    var many = false          // several captures allowed; Next moves on
    var seconds = 0           // a take stops by itself after this long (0: when you stop it)
    var cue = false           // Rose says it in your AirPods
    var judge = false         // check light, focus and shake; ask for another
    var ghost: String? = nil  // show this earlier capture faded over the camera
    var optional = false
    var shot: ShotPlan.Shot? = nil
    var most = 0              // moves on by itself after this many (0: no limit)

    static func steps(for kind: StudioKind, shots: [ShotPlan.Shot]) -> [StudioStep] {
        switch kind {
        case .proof:
            return [StudioStep(name: "part", say: "Get close to the worn part: good light, fill the frame. Two or three photos.",
                               mode: .photo, many: true, judge: true),
                    StudioStep(name: "voice", say: "Now the mechanic says what's wrong, in their own words. About ten seconds.",
                               mode: .voice, optional: true)]
        case .jobsnap:
            return [StudioStep(name: "before", say: "Before the work starts: get the whole area in.", mode: .photo, judge: true),
                    StudioStep(name: "after", say: "Job done. Line it up with the faded before photo.", mode: .photo,
                               judge: true, ghost: "before")]
        case .shelf:
            return [StudioStep(name: "shelf", say: "Walk slowly along each shelf with the price tags in view. One take per shelf.",
                               mode: .video, many: true, judge: true),
                    StudioStep(name: "close", say: "Close-ups of anything special (optional).", mode: .photo, many: true,
                               optional: true)]
        case .paper:
            return [StudioStep(name: "paper", say: "Lay it flat and fill the frame, no shadows. One photo per page.",
                               mode: .photo, many: true, judge: true)]
        case .lot:
            return ShotPlan.lot.map { s in
                StudioStep(name: s.name, say: s.say, mode: .photo, cue: true, judge: s.name != "vin", shot: s)
            }
        case .director:
            return [StudioStep(name: "clip", say: "Film the business: the storefront, the work, people if they agree. "
                               + "Six seconds a take, three or four takes.", mode: .video, many: true, seconds: 6, judge: true)]
        case .shots:
            return shots.map { s in
                StudioStep(name: s.name, say: s.say, mode: .video, seconds: s.seconds, cue: true, judge: true, shot: s)
            }
        case .repeatAfter:
            return [StudioStep(name: "take", say: "Point the camera at the owner. The phone says each line out loud; "
                               + "they repeat it to the lens.", mode: .take)]
        case .tenmin:
            return [StudioStep(name: "owner", say: "Ask the owner what they do, who for, and why people pick them. "
                               + "Let them talk, up to two minutes.", mode: .voice),
                    StudioStep(name: "walk", say: "Twenty seconds of the place: walk slowly through it.", mode: .video,
                               seconds: 20, judge: true),
                    StudioStep(name: "sign", say: "Their sign, straight on (that's where their colours come from).",
                               mode: .photo)]
        case .sign:
            return [StudioStep(name: "storefront", say: "Their storefront, logo or current sign, straight on: the 3D sign "
                               + "takes its colour from it. Skip it if you picked a colour.", mode: .photo, judge: true,
                               optional: true)]
        case .listing:
            return ListingRooms.all.indices.map { i in
                let r = ListingRooms.all[i]
                return StudioStep(name: ListingRooms.step(i), say: r.say + " Up to \(ListingRooms.perRoom) photos.",
                                  mode: .photo, many: true, judge: true, optional: !r.required, most: ListingRooms.perRoom)
            }
        case .capture:
            return []                 // 3D Capture has its own recorder (HoloCapture.swift)
        }
    }
}

struct StudioCapture: Identifiable {
    let id = UUID()
    let name: String          // the file name Rose's PC gets
    let file: URL?
    let data: Data?
    let type: String
    var thumb: UIImage?
}

/// Runs only one closure once (a spoken prompt's end, or its time limit).
private final class StudioOnce {
    private var done = false
    func run(_ f: () -> Void) {
        guard !done else { return }
        done = true
        f()
    }
}

final class StudioShootModel: ObservableObject {
    @Published private(set) var index = 0
    @Published private(set) var captures: [StudioCapture] = []
    @Published private(set) var checking = false
    @Published private(set) var verdict: String?
    @Published private(set) var pending: StudioCapture?
    @Published private(set) var line: String?
    @Published private(set) var theirTurn = false
    @Published var vin = ""
    @Published var problem: String?

    let kind: StudioKind
    let steps: [StudioStep]
    let lines: [String]
    let camera = StudioCamera()
    let mic = StudioVoice()
    let voice = EarSpeaker()

    private var counts: [String: Int] = [:]
    private var timeline = PromptTimeline()
    private var takeStart = Date()
    private var takeOn = false
    private var takeToken = UUID()
    private var started = false
    private var pendingStep: StudioStep?
    private var ghostCache: (name: String, image: UIImage)?

    init(kind: StudioKind, shots: [ShotPlan.Shot], lines: [String]) {
        self.kind = kind
        self.lines = lines
        steps = StudioStep.steps(for: kind, shots: shots)
    }

    var step: StudioStep? { index < steps.count ? steps[index] : nil }
    var done: Bool { index >= steps.count }
    var needsCamera: Bool { steps.contains { $0.mode != .voice } }
    /// Every step can be skipped (the Sign Mockup's photo), so sending with nothing shot is fine.
    var emptyOK: Bool { steps.allSatisfy { $0.optional } }
    var takenHere: Int {
        guard let s = step else { return 0 }
        return counts[s.name] ?? 0
    }

    var ghost: UIImage? {
        guard let g = step?.ghost, let c = captures.first(where: { $0.name.hasPrefix(g + "-") }) else { return nil }
        if let hit = ghostCache, hit.name == c.name { return hit.image }
        guard let d = c.data, let img = UIImage(data: d) else { return nil }
        ghostCache = (c.name, img)
        return img
    }

    func begin() {
        guard !started else { return }
        started = true
        let stills: [StudioKind] = [.proof, .jobsnap, .paper, .lot, .sign, .listing]
        if needsCamera {
            camera.start(photos: stills.contains(kind), audio: kind == .repeatAfter, speaker: kind == .repeatAfter)
        }
        voice.useRose = false
        voice.rate = 0.5
        mic.onDone = { [weak self] url in self?.voiced(url) }
        announce()
    }

    func end() {
        takeOn = false
        voice.stop()
        if mic.recording { mic.stop() }
        camera.stop()
    }

    private func announce() {
        guard let s = step else {
            if kind == .shots || kind == .lot { voice.say("That's everything. Send it to the PC.") }
            return
        }
        if s.cue { voice.say(s.say) }
    }

    // MARK: the shutter (button, volume button or AirPods stem)

    func shutter() {
        guard let s = step, !checking, pending == nil else { return }
        switch s.mode {
        case .photo:
            snap(s)
        case .video:
            if camera.recording { camera.stopRecording() } else { film(s) }
        case .take:
            if camera.recording { stopTake() } else { startTake() }
        case .voice:
            if mic.recording { mic.stop() } else { mic.start() }
        }
    }

    private func fileName(_ s: StudioStep, ext: String) -> String {
        let n = (counts[s.name] ?? 0) + 1
        if let shot = s.shot, s.mode == .video { return ShotPlan.fileName(shot, take: n, ext: ext) }
        return "\(s.name)-\(n).\(ext)"
    }

    private func snap(_ s: StudioStep) {
        Haptics.tap()
        verdict = nil
        checking = true
        camera.photo { [weak self] data in
            guard let self else { return }
            guard let data else {
                self.checking = false
                self.problem = "That photo didn't take. Try again."
                return
            }
            let name = self.fileName(s, ext: "jpg")
            if s.name == "vin" { self.readVIN(data) }
            DispatchQueue.global(qos: .userInitiated).async {
                // Decoding a 12 MP photo to check it takes a moment: off the main thread.
                let thumb = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 160, height: 160))
                let p: [ShotQuality.Problem] = s.judge ? StudioCamera.judge(photo: data) : []
                DispatchQueue.main.async {
                    self.checking = false
                    let c = StudioCapture(name: name, file: nil, data: data, type: "image/jpeg", thumb: thumb)
                    if p.isEmpty { self.keep(c, s) } else { self.reject(c, p, s) }
                }
            }
        }
    }

    private func film(_ s: StudioStep) {
        Haptics.tap()
        verdict = nil
        let token = UUID()
        takeToken = token
        camera.record { [weak self] url in self?.filmed(s, url) }
        guard s.seconds > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(s.seconds)) { [weak self] in
            guard let self, self.takeToken == token, self.camera.recording else { return }
            self.camera.stopRecording()
        }
    }

    private func filmed(_ s: StudioStep, _ url: URL?) {
        guard let url else {
            problem = "That take didn't save. Try again."
            return
        }
        let c = StudioCapture(name: fileName(s, ext: "mov"), file: url, data: nil, type: "video/quicktime", thumb: nil)
        guard s.judge else {
            keep(c, s)
            return
        }
        checking = true
        Task { [weak self] in
            guard let self else { return }
            let p = await self.camera.judge(take: url)
            await MainActor.run {
                self.checking = false
                if p.isEmpty { self.keep(c, s) } else { self.reject(c, p, s) }
            }
        }
    }

    private func voiced(_ url: URL?) {
        guard let s = step, s.mode == .voice, let url else { return }
        let name = kind == .tenmin ? "owner.m4a" : "voice.m4a"
        captures.removeAll { $0.name == name }
        keep(StudioCapture(name: name, file: url, data: nil, type: "audio/mp4", thumb: nil), s)
    }

    private func keep(_ c: StudioCapture, _ s: StudioStep) {
        captures.append(c)
        counts[s.name] = (counts[s.name] ?? 0) + 1
        pending = nil
        pendingStep = nil
        if s.name != "vin" { verdict = "Got it." }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if s.cue && s.name != "vin" { voice.say("Got it.") }
        // A one-shot step moves on by itself (if it's still the one on screen), and so does one that has its most.
        if !s.many && s.mode != .take && step?.id == s.id {
            advance(clearing: false)
        } else if s.most > 0 && (counts[s.name] ?? 0) >= s.most && step?.id == s.id {
            advance(clearing: false)
        }
    }

    private func reject(_ c: StudioCapture, _ p: [ShotQuality.Problem], _ s: StudioStep) {
        pending = c
        pendingStep = s
        let say = ShotQuality.say(p)
        verdict = say
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        if s.cue { voice.say(say) }
    }

    func keepAnyway() {
        guard let c = pending, let s = pendingStep else { return }
        keep(c, s)
    }

    func again() {
        if let f = pending?.file { try? FileManager.default.removeItem(at: f) }
        pending = nil
        pendingStep = nil
        verdict = nil
    }

    /// Next or Skip from the screen: not while a take is rolling or being checked.
    func next() {
        guard !camera.recording, !mic.recording, !checking else { return }
        advance()
    }

    func advance(clearing: Bool = true) {
        pending = nil
        pendingStep = nil
        if index < steps.count { index += 1 }
        if clearing { verdict = nil }
        announce()
    }

    /// Every shot was skipped: back to the first step.
    func restart() {
        index = 0
        verdict = nil
        announce()
    }

    func removeLast() {
        guard let s = step, let i = captures.lastIndex(where: { $0.name.hasPrefix(s.name + "-") }) else { return }
        captures.remove(at: i)
        counts[s.name] = max(0, (counts[s.name] ?? 1) - 1)
    }

    // MARK: Lot Shooter's VIN

    private func readVIN(_ data: Data) {
        verdict = "Reading the VIN…"
        Task { [weak self] in
            let found = await StudioCamera.readVIN(data)
            await MainActor.run {
                guard let self else { return }
                if let found {
                    self.vin = found
                    self.verdict = "VIN \(found)"
                    self.voice.say("Got the VIN.")
                } else {
                    self.verdict = "I couldn't read the VIN. Type it below, or take it again closer."
                }
            }
        }
    }

    // MARK: Repeat-After-Me

    private func startTake() {
        Haptics.tap()
        timeline = PromptTimeline()
        takeOn = true
        verdict = nil
        line = nil
        let token = UUID()
        takeToken = token
        camera.onRecordingStarted = { [weak self] in self?.prompts(token) }
        camera.record { [weak self] url in self?.tookTake(url) }
    }

    private func stopTake() {
        takeOn = false
        voice.stop()
        camera.stopRecording()
    }

    private func prompts(_ token: UUID) {
        takeStart = Date()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self else { return }
            for l in self.lines {
                guard self.takeOn, self.takeToken == token else { return }
                self.line = l
                self.theirTurn = false
                self.timeline.begin(l, at: Date().timeIntervalSince(self.takeStart))
                await self.speak(l)
                self.timeline.end(at: Date().timeIntervalSince(self.takeStart))
                self.theirTurn = true
                let wait = PromptTimeline.listenTime(for: l)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            guard self.takeOn, self.takeToken == token else { return }
            self.takeOn = false
            self.camera.stopRecording()
        }
    }

    @MainActor private func speak(_ text: String) async {
        let once = StudioOnce()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            voice.onSpeaking = { on in
                if !on { once.run { c.resume() } }
            }
            voice.say(text)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { once.run { c.resume() } }
        }
        voice.onSpeaking = nil
    }

    private func tookTake(_ url: URL?) {
        takeOn = false
        line = nil
        theirTurn = false
        guard let url else {
            problem = "That take didn't save. Try again."
            return
        }
        let marks = timeline.json
        let promptData = (try? JSONSerialization.data(withJSONObject: marks)) ?? Data("[]".utf8)
        captures.removeAll { $0.name == "take.mov" || $0.name == "prompts.json" }
        captures.append(StudioCapture(name: "take.mov", file: url, data: nil, type: "video/quicktime", thumb: nil))
        captures.append(StudioCapture(name: "prompts.json", file: nil, data: promptData, type: "application/json", thumb: nil))
        counts["take"] = 1
        verdict = marks.count < lines.count ? "That take stopped early. Send it, or do it again."
                                            : "Got it. Send it, or do it again."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Sends the captures, then asks the PC to make it.
final class StudioSend: ObservableObject {
    @Published private(set) var note = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var busy = false
    @Published var problem: String?

    private var jobID: String?
    private var sent: Set<String> = []

    func send(kind: StudioKind, fields: [String: String], captures: [StudioCapture], done: @escaping (String) -> Void) {
        guard !busy else { return }
        busy = true
        problem = nil
        let known = jobID
        let already = sent
        Task { [weak self] in
            do {
                var id = known ?? ""
                if id.isEmpty {
                    await self?.show("Starting the job…", 0)
                    id = try await StudioAPI.new(kind, fields)
                    let made = id
                    await MainActor.run { self?.jobID = made }
                }
                for (i, c) in captures.enumerated() where !already.contains(c.name) {
                    await self?.show("Sending \(i + 1) of \(captures.count)…", Double(i) / Double(max(1, captures.count)))
                    try await StudioAPI.upload(id, name: c.name, file: c.file, data: c.data, type: c.type)
                    let name = c.name
                    await MainActor.run { _ = self?.sent.insert(name) }
                }
                await self?.show("Rose's PC is making it…", 1)
                try await StudioAPI.make(id, fields)
                let finished = id
                await MainActor.run {
                    self?.busy = false
                    done(finished)
                }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.busy = false
                    self?.problem = why
                }
            }
        }
    }

    @MainActor private func show(_ n: String, _ p: Double) {
        note = n
        progress = p
    }
}

// MARK: - The flow

struct StudioFlowView: View {
    let kind: StudioKind
    let finished: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var consent = false
    @State private var stage = 0                     // 0 details, 1 shoot, 2 send
    @State private var loading = false
    @State private var problem: String?
    @State private var shoot: StudioShootModel?
    @State private var holo: HoloCaptureRecorder?
    @State private var packed: [StudioCapture] = []    // 3D Capture's zip, kept for Try again
    @StateObject private var sender = StudioSend()

    var body: some View {
        ZStack {
            EarsBackdrop()
            if stage == 1, let r = holo {
                HoloCaptureView(rec: r, close: close, send: { sendWalk(r) })
            } else if stage == 1, let m = shoot {
                StudioShootView(model: m, close: close, send: { send(m) })
            } else if stage == 2 {
                sending
            } else {
                details
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: details

    private var needsConsent: Bool { kind == .tenmin || kind == .repeatAfter }

    private var canGo: Bool {
        let biz = (values["business"] ?? "").trimmingCharacters(in: .whitespaces)
        return !biz.isEmpty && (!needsConsent || consent) && !loading
    }

    private var details: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Studio", title: kind.title) { close() }
                EarsNote(text: kind.pitch)
                ForEach(kind.fields) { f in field(f) }
                if needsConsent { consentBox }
                if let p = problem { EarsNote(text: p, warn: true) }
                EarsButton(title: loading ? "Getting it ready…" : "Start shooting", icon: "camera") { go() }
                    .disabled(!canGo)
                    .opacity(canGo ? 1 : 0.4)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
    }

    @ViewBuilder private func field(_ f: StudioField) -> some View {
        if !f.choices.isEmpty {
            choiceField(f)
        } else if f.colour {
            colourField(f)
        } else {
            textField(f)
        }
    }

    private func textField(_ f: StudioField) -> some View {
        let binding = Binding<String>(get: { values[f.key] ?? "" }, set: { values[f.key] = $0 })
        return VStack(alignment: .leading, spacing: 6) {
            ChromeCaps(f.label)
            TextField(f.hint, text: binding)
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeText)
                .keyboardType(f.keyboard == .phone ? .phonePad : (f.keyboard == .email ? .emailAddress : .default))
                .textInputAutocapitalization(f.keyboard == .email ? .never : .words)
                .autocorrectionDisabled(f.keyboard != .text)
                .padding(12)
                .chromeInset(radius: 14)
        }
    }

    /// One of a few (the sign's style): the first is picked until you pick another.
    private func choiceField(_ f: StudioField) -> some View {
        let current: String = values[f.key] ?? f.choices.first?.key ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            ChromeCaps(f.label)
            HStack(spacing: 8) {
                ForEach(f.choices.indices, id: \.self) { i in
                    let c = f.choices[i]
                    let on = current == c.key
                    Button {
                        Haptics.select()
                        values[f.key] = c.key
                    } label: {
                        Text(c.label)
                            .font(.system(size: 14, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Color.black : Color.chromeText)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(on ? Color.chromeIce : Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .onAppear {
            if values[f.key] == nil, let first = f.choices.first { values[f.key] = first.key }
        }
    }

    /// A colour well. Untouched, nothing is sent and the PC takes the colour from the photo (or the style's own).
    private func colourField(_ f: StudioField) -> some View {
        let picked: String? = values[f.key]
        let binding = Binding<Color>(get: { StudioFlowView.color(hex: picked) ?? Color.chromeIce },
                                     set: { values[f.key] = StudioFlowView.hex($0) })
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps(f.label)
                Text(picked ?? "Not picked")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color.chromeText2)
            }
            Spacer()
            if picked != nil {
                Button("Clear") { values[f.key] = nil }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
            }
            ColorPicker(f.label, selection: binding, supportsOpacity: false)
                .labelsHidden()
        }
        .padding(12)
        .chromeInset(radius: 14)
    }

    static func color(hex: String?) -> Color? {
        guard let h = hex, h.count == 7, h.hasPrefix("#"), let n = UInt32(h.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double((n >> 16) & 0xff) / 255, green: Double((n >> 8) & 0xff) / 255, blue: Double(n & 0xff) / 255)
    }

    static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return HoloColor.hex(r: Double(r), g: Double(g), b: Double(b))
    }

    private var consentBox: some View {
        let text: String = kind == .tenmin
            ? "The owner agreed to be recorded, and to their words and footage going on their new site."
            : "The owner agreed to be filmed, and to the ad being used for their business."
        return Button {
            Haptics.select()
            consent.toggle()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: consent ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20))
                    .foregroundStyle(consent ? Color.chromeOnline : Color.chromeText2)
                Text(text)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 18)
        }
        .buttonStyle(ChromePress())
    }

    private func fields() -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in values {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out[k] = t }
        }
        return out
    }

    private func go() {
        problem = nil
        let f = fields()
        if kind == .shots || kind == .repeatAfter {
            loading = true
            Task {
                do {
                    var shots: [ShotPlan.Shot] = []
                    var lines: [String] = []
                    if kind == .shots { shots = try await StudioAPI.shots(f) } else { lines = try await StudioAPI.lines(f) }
                    let gotShots = shots
                    let gotLines = lines
                    await MainActor.run {
                        loading = false
                        if gotShots.isEmpty && gotLines.isEmpty {
                            problem = "Rose's PC didn't write the script. Try again."
                        } else {
                            shoot = StudioShootModel(kind: kind, shots: gotShots, lines: gotLines)
                            stage = 1
                        }
                    }
                } catch {
                    let why = EarsAPI.message(error)
                    await MainActor.run {
                        loading = false
                        problem = why
                    }
                }
            }
            return
        }
        if kind == .capture {
            holo = HoloCaptureRecorder()
            stage = 1
            return
        }
        shoot = StudioShootModel(kind: kind, shots: [], lines: [])
        stage = 1
    }

    // MARK: send

    private func send(_ m: StudioShootModel) {
        var f = fields()
        if kind == .lot, !m.vin.isEmpty { f["vin"] = m.vin }
        let caps = m.captures
        m.end()
        stage = 2
        sender.send(kind: kind, fields: f, captures: caps) { id in
            finished(id)
            dismiss()
        }
    }

    /// 3D Capture: pack the walk-around (frames, poses, seed points) as capture.zip, then the same send.
    private func sendWalk(_ r: HoloCaptureRecorder) {
        r.pack { url in
            guard let url else { return }
            let c = StudioCapture(name: "capture.zip", file: url, data: nil, type: "application/zip", thumb: r.thumb)
            r.stop()
            packed = [c]
            sendPacked()
        }
    }

    private func sendPacked() {
        stage = 2
        sender.send(kind: kind, fields: fields(), captures: packed) { id in
            holo?.cleanUp()
            finished(id)
            dismiss()
        }
    }

    private var sending: some View {
        VStack(alignment: .leading, spacing: 16) {
            EarsHeader(caps: "Studio", title: "Sending to your PC") { close() }
            ProgressView(value: sender.progress)
                .tint(Color.chromeIce)
            Text(sender.note)
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeText)
            if let p = sender.problem {
                EarsNote(text: p, warn: true)
                if !packed.isEmpty {
                    EarsButton(title: "Try again", icon: "arrow.clockwise") { sendPacked() }
                } else if let m = shoot {
                    EarsButton(title: "Try again", icon: "arrow.clockwise") { send(m) }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 18)
    }

    private func close() {
        shoot?.end()
        holo?.stop()
        holo?.cleanUp()
        dismiss()
    }
}

// MARK: - The shoot

struct StudioShootView: View {
    @ObservedObject var model: StudioShootModel
    let close: () -> Void
    let send: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.needsCamera {
                StudioPreview(camera: model.camera) { model.shutter() }
                    .ignoresSafeArea()
                if let g = model.ghost {
                    GeometryReader { geo in
                        Image(uiImage: g)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .opacity(0.38)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
            VStack(spacing: 12) {
                top
                Spacer()
                bottom
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .onAppear { model.begin() }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ChromeCaps(model.done ? "All shot" : "Step \(min(model.index + 1, model.steps.count)) of \(model.steps.count)")
                Spacer()
                StudioRecTime(camera: model.camera)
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
            Text(instruction)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
            if let l = model.line {
                let said: String = model.theirTurn ? "Their turn: “" + l + "”" : "Saying: “" + l + "”"
                Text(said)
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(model.theirTurn ? Color.chromeOnline : Color.chromeIce)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let v = model.verdict {
                Text(v)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(model.pending == nil ? Color.chromeOnline : Color.chromeWarm)
            }
            if model.checking {
                Text("Checking it…")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText2)
            }
            if let p = model.problem ?? model.camera.problem { EarsNote(text: p, warn: true) }
            StudioCameraAccess(camera: model.camera)
        }
        .padding(14)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.top, 6)
    }

    private var instruction: String {
        guard let s = model.step else { return "Done. Send it to your PC: it makes the page or the videos." }
        if s.mode == .take && model.lines.isEmpty { return "No lines yet." }
        return s.say
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: 12) {
            if model.kind == .lot && model.index > 0 {
                TextField("VIN", text: $model.vin)
                    .font(.system(size: 16, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled(true)
                    .foregroundStyle(Color.chromeText)
                    .padding(10)
                    .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            thumbs
            controls
        }
    }

    private var thumbs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.captures) { c in
                    ZStack {
                        if let t = c.thumb {
                            Image(uiImage: t).resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.12)
                            Image(systemName: c.type.hasPrefix("video") ? "film" : (c.type.hasPrefix("audio") ? "waveform" : "doc"))
                                .foregroundStyle(Color.chromeText2)
                        }
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .frame(height: model.captures.isEmpty ? 0 : 52)
    }

    @ViewBuilder private var controls: some View {
        if model.pending != nil {
            HStack(spacing: 10) {
                EarsButton(title: "Again", icon: "arrow.counterclockwise") { model.again() }
                EarsButton(title: "Keep it anyway", icon: "checkmark", tint: Color.chromeWarm) { model.keepAnyway() }
            }
        } else if model.done {
            if model.captures.isEmpty && !model.emptyOK {
                EarsButton(title: "Nothing shot yet: start over", icon: "arrow.counterclockwise") { model.restart() }
            } else {
                EarsButton(title: "Send it to your PC", icon: "paperplane.fill") { send() }
            }
        } else if let s = model.step {
            HStack(alignment: .center, spacing: 18) {
                StudioIdleOnly(camera: model.camera, mic: model.mic) { sideButton(s) }
                Spacer()
                if s.mode == .voice {
                    StudioMicButton(mic: model.mic) { model.shutter() }
                } else {
                    StudioShutter(camera: model.camera, video: s.mode != .photo) { model.shutter() }
                }
                Spacer()
                StudioIdleOnly(camera: model.camera, mic: model.mic) { nextButton(s) }
            }
        }
    }

    @ViewBuilder private func sideButton(_ s: StudioStep) -> some View {
        if model.takenHere > 0 && s.many {
            ChromePill(title: "Undo", trailing: "arrow.uturn.backward", height: 40, fontSize: 13) { model.removeLast() }
        } else {
            Color.clear.frame(width: 80, height: 40)
        }
    }

    @ViewBuilder private func nextButton(_ s: StudioStep) -> some View {
        if model.takenHere > 0 && (s.many || s.mode == .take) {
            ChromePill(title: "Next", trailing: "arrow.right", height: 40, fontSize: 13) { model.next() }
        } else if s.optional || s.cue {
            ChromePill(title: "Skip", trailing: "forward", height: 40, fontSize: 13) { model.next() }
        } else {
            Color.clear.frame(width: 80, height: 40)
        }
    }
}

/// Undo, Next and Skip hide while a take or a voice note is rolling.
struct StudioIdleOnly<Content: View>: View {
    @ObservedObject var camera: StudioCamera
    @ObservedObject var mic: StudioVoice
    @ViewBuilder let content: () -> Content

    var body: some View {
        if camera.recording || mic.recording {
            Color.clear.frame(width: 80, height: 40)
        } else {
            content()
        }
    }
}

/// The big round shutter: a still, or start and stop a take.
struct StudioShutter: View {
    @ObservedObject var camera: StudioCamera
    let video: Bool
    let action: () -> Void

    var body: some View {
        let label: String = video ? (camera.recording ? "Stop" : "Record") : "Take photo"
        return Button(action: action) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.9), lineWidth: 4).frame(width: 78, height: 78)
                if video && camera.recording {
                    RoundedRectangle(cornerRadius: 7).fill(Color.red).frame(width: 30, height: 30)
                } else {
                    Circle().fill(video ? Color.red : Color.white).frame(width: 64, height: 64)
                }
            }
        }
        .disabled(!camera.running)
        .opacity(camera.running ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

struct StudioMicButton: View {
    @ObservedObject var mic: StudioVoice
    let action: () -> Void

    var body: some View {
        let secs = Int(mic.seconds)
        let label: String = mic.recording ? "Stop recording, \(secs) seconds" : "Record"
        let idle: String = mic.file == nil ? "Tap to record" : "Recorded"
        let clock: String = mic.recording ? String(format: "%d:%02d", secs / 60, secs % 60) : idle
        return VStack(spacing: 6) {
            Button(action: action) {
                ZStack {
                    Circle().fill(mic.recording ? Color.red : Color.chromeIce.opacity(0.9)).frame(width: 78, height: 78)
                    Image(systemName: mic.recording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Color.black)
                }
            }
            .accessibilityLabel(label)
            Text(clock)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(Color.chromeText2)
            if let p = mic.problem { EarsNote(text: p, warn: true) }
        }
    }
}

struct StudioRecTime: View {
    @ObservedObject var camera: StudioCamera

    var body: some View {
        if camera.recording {
            Text(String(format: "● %.0f s", camera.elapsed))
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.red)
        }
    }
}

struct StudioCameraAccess: View {
    @ObservedObject var camera: StudioCamera

    var body: some View {
        if camera.access == .denied {
            EarsNote(text: "ORBIT can't use the camera. Turn it on in Settings, ORBIT, Camera.", warn: true)
        }
    }
}
