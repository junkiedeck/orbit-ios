import AVFoundation
import CoreImage
import CoreMotion
import ImageIO
import SwiftUI
import UIKit

// ORBIT 3.0 #25 Rose's Eye: this phone on a stand gives Rose sight. While Eye is on and this screen is open, it sends
// one small picture every 6 seconds to Rose's PC, which looks with its own detector and drops it: how long you've sat,
// a box that showed up (the package), and on request the tasks on a whiteboard (read by the PC's own vision model;
// only the ones you tick become tasks). Nothing is saved and nothing goes to the cloud. The camera is ORBIT Vision's
// (LensCamera) in its steady 10 fps mode, so a phone left on for hours stays cool. The PC side is jarvisx/orbit_eye.py
// (GET/POST /api/orbit/eye, raw /api/orbit/eye/frame and /api/orbit/eye/whiteboard).

struct EyeNotice: Identifiable, Equatable {
    let id: String
    let kind: String          // sit, package
    let text: String
    let at: String

    var icon: String { kind == "package" ? "shippingbox" : "figure.stand" }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        f.timeZone = .current                            // the PC writes its local time, without a zone
        return f
    }()

    var when: String {
        guard let d = Self.iso.date(from: String(at.prefix(19))) else { return "" }
        return d.formatted(date: .omitted, time: .shortened)
    }
}

@MainActor
final class EyeModel: ObservableObject {
    @Published private(set) var on = false
    @Published private(set) var sit = 180
    @Published private(set) var packages = true
    @Published private(set) var say = ""
    @Published private(set) var watching = false
    @Published private(set) var noticed: [EyeNotice] = []
    @Published private(set) var heard: String? = nil        // the last thing Eye said out loud
    @Published private(set) var problem: String? = nil
    @Published private(set) var note: String? = nil
    @Published private(set) var busy = false
    @Published private(set) var loaded = false
    @Published private(set) var reading = false
    @Published private(set) var board: [String] = []        // tasks read off the whiteboard
    @Published var picked: Set<String> = []

    func load() async {
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/eye", timeout: 15)
            if apply(j) {
                problem = nil
            } else {
                problem = "Rose's PC didn't send Eye. Restart Rose's portal if this stays."
            }
        } catch {
            problem = "Couldn't reach Rose's PC. Eye runs there."
        }
        loaded = true
    }

    func set(_ change: [String: Any]) async {
        var body: [String: Any] = change
        body["op"] = "set"
        busy = true
        defer { busy = false }
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/eye", body: body, timeout: 15)
            _ = apply(j)
            let err: String = EarsAPI.str(j["error"])
            problem = err.isEmpty ? nil : err
            if err.isEmpty { Haptics.select() }
        } catch {
            problem = "Couldn't reach Rose's PC. Nothing changed."
        }
    }

    /// One frame to the PC. Answers what to say out loud ("" for nothing), or nil when nothing came back.
    func send(_ jpeg: Data, moved: Bool) async -> String? {
        do {
            let path: String = "/api/orbit/eye/frame" + (moved ? "?moved=1" : "")
            let j: [String: Any] = try await RoseAPI.send(path, data: jpeg, type: "image/jpeg", timeout: 20)
            if j["on"] != nil && !EarsAPI.flag(j["on"]) {          // switched off, here or on the PC
                on = false
                watching = false
                say = "Eye is off."
                return nil
            }
            let err: String = EarsAPI.str(j["error"])
            problem = err.isEmpty ? nil : err
            watching = err.isEmpty
            let status: String = EarsAPI.str(j["status"])
            if !status.isEmpty { say = status }
            let said: String = EarsAPI.str(j["say"])
            if !said.isEmpty { heard = said }
            return said
        } catch {
            problem = "Couldn't reach Rose's PC. Eye keeps trying."
            watching = false
            return nil
        }
    }

    func readBoard(_ jpeg: Data) async {
        reading = true
        defer { reading = false }
        do {
            let j: [String: Any] = try await RoseAPI.send("/api/orbit/eye/whiteboard", data: jpeg, type: "image/jpeg",
                                                          timeout: 95)
            let err: String = EarsAPI.str(j["error"])
            if !err.isEmpty {
                problem = err
                note = nil
                return
            }
            board = EarsAPI.strings(j["tasks"])
            picked = Set(board)
            problem = nil
            note = EarsAPI.str(j["note"])
        } catch {
            problem = "Couldn't reach Rose's PC to read the board."
        }
    }

    func addPicked() async {
        let list: [String] = board.filter { picked.contains($0) }
        guard !list.isEmpty else { return }
        let body: [String: Any] = ["op": "add_tasks", "tasks": list]
        busy = true
        defer { busy = false }
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/eye", body: body, timeout: 20)
            _ = apply(j)
            let err: String = EarsAPI.str(j["error"])
            if err.isEmpty {
                note = EarsAPI.str(j["note"])
                problem = nil
                board = []
                picked = []
                Haptics.select()
            } else {
                problem = err
            }
        } catch {
            problem = "Couldn't reach Rose's PC. Nothing was added."
        }
    }

    func fail(_ text: String) {
        problem = text
    }

    func dropBoard() {
        board = []
        picked = []
    }

    /// True when the reply carried Eye's state.
    private func apply(_ j: [String: Any]) -> Bool {
        guard j["on"] != nil else { return false }
        on = EarsAPI.flag(j["on"])
        sit = Int(EarsAPI.num(j["sit"]))
        packages = j["packages"] == nil || EarsAPI.flag(j["packages"])
        say = EarsAPI.str(j["say"])
        watching = EarsAPI.flag(j["watching"])
        let raw: [[String: Any]] = (j["noticed"] as? [[String: Any]]) ?? []
        var list: [EyeNotice] = []
        for (i, n) in raw.enumerated() {
            let at: String = EarsAPI.str(n["at"])
            list.append(EyeNotice(id: "\(i)-\(at)", kind: EarsAPI.str(n["kind"]), text: EarsAPI.str(n["text"]), at: at))
        }
        noticed = list
        loaded = true
        return true
    }
}

/// The camera's latest frame as an upright JPEG, made in memory and never written anywhere.
enum EyeFrames {
    /// `turn` stands the portrait frame up the way the phone stands; a mirrored (front camera) frame is flipped back
    /// so writing reads the right way round. The longest side ends up at most `side`.
    static func jpeg(_ pb: CVPixelBuffer, mirrored: Bool, turn: CGImagePropertyOrientation, side: CGFloat,
                     quality: CGFloat) -> Data? {
        var img: CIImage = CIImage(cvPixelBuffer: pb).oriented(turn)
        if mirrored { img = img.oriented(.upMirrored) }
        let long: CGFloat = max(img.extent.width, img.extent.height)
        if long > side {
            let s: CGFloat = side / long
            img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let key = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return LensFrameSource.ciContext.jpegRepresentation(of: img, colorSpace: space, options: [key: quality])
    }
}

/// Which way the phone stands (from gravity, so it works under rotation lock) and whether it was picked up or nudged
/// (then the PC looks at the room afresh, so a moved view isn't taken for a new box). Any thread.
final class EyeMotion {
    private let manager = CMMotionManager()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var bumped = false
    private var last: CGImagePropertyOrientation = .up

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 0.2
        manager.startDeviceMotionUpdates(to: queue) { [weak self] d, _ in
            guard let self, let a = d?.userAcceleration else { return }
            if (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot() > 0.12 {
                self.lock.lock()
                self.bumped = true
                self.lock.unlock()
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }

    /// True once after the phone moved.
    func takeMoved() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let m: Bool = bumped
        bumped = false
        return m
    }

    /// How to turn the camera's portrait frames upright: the phone's top pointing left or right, or upside down.
    var turn: CGImagePropertyOrientation {
        lock.lock()
        defer { lock.unlock() }
        guard let g = manager.deviceMotion?.gravity, abs(g.z) < 0.85 else { return last }   // flat: keep the last
        if abs(g.x) > abs(g.y) {
            last = g.x < 0 ? .left : .right
        } else {
            last = g.y < 0 ? .up : .down
        }
        return last
    }
}

struct EyeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var eye = EyeModel()
    @StateObject private var cam = LensCamera()
    @StateObject private var speaker = EarSpeaker()
    @State private var motion = EyeMotion()
    @State private var cameraOn = false
    @State private var dim = false
    @State private var lastTouch = Date()
    @State private var brightness: CGFloat? = nil

    private static let sits: [Int] = [0, 60, 120, 180, 240]

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Rose's Eye", title: "Sight for Rose") { dismiss() }
                    statusCard
                    if let p = eye.problem ?? cameraProblem { EarsNote(text: p, warn: true) }
                    if let n = eye.note { EarsNote(text: n) }
                    if cameraOn { previewCard }
                    settingsCard
                    boardCard
                    if !eye.noticed.isEmpty {
                        ChromeCaps("Noticed")
                        ForEach(eye.noticed) { n in noticeRow(n) }
                    }
                    Text("Rose's Eye works while this screen is open on a phone on a stand: plug it in, and it dims itself. Every 6 seconds Rose's PC looks at one small picture with its own detector and drops it; nothing is saved and nothing goes to the cloud. Turning Eye off forgets everything it noticed.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { await eye.load() }
            .simultaneousGesture(TapGesture().onEnded { lastTouch = Date() })
            if dim { dimmed }
        }
        .preferredColorScheme(.dark)
        .task {
            speaker.useRose = EarSpeaker.roseVoice
            await eye.load()
            var loadedAt = Date()
            while !Task.isCancelled {                          // a frame every 6 s while Eye is on
                camera(eye.on)
                if eye.on && !eye.reading { await sendFrame() }
                if Date().timeIntervalSince(loadedAt) > 60 {
                    await eye.load()
                    loadedAt = Date()
                }
                if eye.on && cameraOn && !dim && Date().timeIntervalSince(lastTouch) > 45 {
                    dim = true
                    setDim(true)
                }
                try? await Task.sleep(for: .seconds(6))
            }
        }
        .onChange(of: eye.on) { _, v in camera(v) }
        .onDisappear {
            camera(false)
            speaker.stop()
        }
    }

    private var cameraProblem: String? {
        guard cameraOn else { return nil }
        switch cam.access {
        case .denied: return "Allow the camera for ORBIT in Settings so Rose's Eye can see."
        case .unavailable: return "This phone's camera isn't available right now."
        default: return cam.problem
        }
    }

    private var statusCard: some View {
        HStack(spacing: 14) {
            Image(systemName: eye.on ? "eye" : "eye.slash")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(!eye.on ? Color.chromeText3 : (eye.watching ? Color.chromeOnline : Color.chromeWarm))
                .frame(width: 38)
            Text(eye.loaded ? (eye.say.isEmpty ? "Waiting for Rose's PC…" : eye.say) : "Checking the PC…")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("eye.status")
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { eye.on }, set: { v in Task { await eye.set(["on": v]) } }))
                .labelsHidden()
                .tint(Color.chromeIce)
                .disabled(!eye.loaded || eye.busy)
                .accessibilityLabel("Rose's Eye on")
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var previewCard: some View {
        ZStack(alignment: .bottomTrailing) {
            LensPreview(camera: cam)
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            ChromeCircleButton(icon: "arrow.triangle.2.circlepath.camera", label: "Flip camera", size: 40) {
                cam.flip()
            }
            .padding(10)
        }
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChromeCaps("Sit reminder")
            Picker("Sit reminder", selection: Binding(get: { eye.sit }, set: { v in Task { await eye.set(["sit": v]) } })) {
                ForEach(Self.sits, id: \.self) { m in
                    Text(m == 0 ? "Off" : "\(m / 60) h").tag(m)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!eye.loaded || eye.busy)
            Toggle(isOn: Binding(get: { eye.packages }, set: { v in Task { await eye.set(["packages": v]) } })) {
                Text("Tell me when a box shows up")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText)
            }
            .tint(Color.chromeIce)
            .disabled(!eye.loaded || eye.busy)
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var boardCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.chromeIce)
                    .frame(width: 24)
                Text("Whiteboard to tasks")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
            }
            Text("Point the camera at the board and read it. Rose's PC reads it with its own vision model, and you pick which tasks to keep.")
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            ChromePill(title: eye.reading ? "Reading the board…" : "Read the whiteboard", trailing: "text.viewfinder",
                       height: 36, fontSize: 13.5) {
                Task { await readBoard() }
            }
            .disabled(eye.reading || eye.busy)
            .accessibilityIdentifier("eye.board")
            if !eye.board.isEmpty {
                ForEach(eye.board, id: \.self) { t in taskRow(t) }
                HStack(spacing: 8) {
                    ChromePill(title: "Add \(eye.picked.count) to Rose's tasks", trailing: nil, height: 36, fontSize: 13.5) {
                        Task { await eye.addPicked() }
                    }
                    .disabled(eye.picked.isEmpty || eye.busy)
                    .accessibilityIdentifier("eye.add")
                    ChromePill(title: "Clear", trailing: nil, height: 36, fontSize: 13.5) { eye.dropBoard() }
                }
            }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func taskRow(_ t: String) -> some View {
        let on: Bool = eye.picked.contains(t)
        return Button {
            if on { eye.picked.remove(t) } else { eye.picked.insert(t) }
            Haptics.tap()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(on ? Color.chromeOnline : Color.chromeText3)
                Text(t)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
    }

    private func noticeRow(_ n: EyeNotice) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: n.icon)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText3)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(n.text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
                if !n.when.isEmpty {
                    Text(n.when)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.chromeText3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private var dimmed: some View {
        Color.black
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    Text(eye.heard ?? eye.say)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.35))
                        .multilineTextAlignment(.center)
                    Text("Rose's Eye is watching. Tap to wake.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.2))
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 40)
            }
            .contentShape(Rectangle())
            .onTapGesture { wake() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Wake Rose's Eye")
    }

    // MARK: camera, frames, screen

    private func camera(_ run: Bool) {
        guard run != cameraOn else { return }
        cameraOn = run
        if run {
            cam.steady = true                                  // hours on a stand: 10 fps, not Vision's 60
            cam.start()
            motion.start()
            UIApplication.shared.isIdleTimerDisabled = true
            lastTouch = Date()
        } else {
            cam.stop()
            motion.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            if dim { wake() }
        }
    }

    private func sendFrame() async {
        guard cam.access == .granted, let pb = cam.source.latest() else { return }
        let mirrored: Bool = cam.source.mirrored
        let turn: CGImagePropertyOrientation = motion.turn
        let moved: Bool = motion.takeMoved()
        let jpeg: Data? = await Task.detached(priority: .utility) {
            EyeFrames.jpeg(pb, mirrored: mirrored, turn: turn, side: 960, quality: 0.6)
        }.value
        guard let jpeg else { return }
        if let said = await eye.send(jpeg, moved: moved), !said.isEmpty {
            speaker.say(said)
            if dim { wake() }                                  // show it too
            await eye.load()                                   // and list it under Noticed
        }
    }

    /// One sharp frame of the board (the camera starts for it if Eye is off, and stops after).
    private func readBoard() async {
        let wasOn: Bool = cameraOn
        camera(true)
        var tries: Int = 0
        while cam.source.latest() == nil && tries < 10 && cam.access != .denied {   // a cold camera needs a moment
            try? await Task.sleep(for: .milliseconds(500))
            tries += 1
        }
        if !wasOn { try? await Task.sleep(for: .seconds(1)) }                       // let the exposure settle
        let frame: CVPixelBuffer? = cam.source.latest()
        let mirrored: Bool = cam.source.mirrored
        let turn: CGImagePropertyOrientation = motion.turn
        var jpeg: Data? = nil
        if let frame {
            jpeg = await Task.detached(priority: .userInitiated) {
                EyeFrames.jpeg(frame, mirrored: mirrored, turn: turn, side: 1600, quality: 0.85)
            }.value
        }
        if !wasOn && !eye.on { camera(false) }
        guard let jpeg else {
            eye.fail(cam.access == .denied ? "Allow the camera for ORBIT in Settings so Rose's Eye can see."
                                           : "The camera didn't give a picture yet. Try again.")
            return
        }
        await eye.readBoard(jpeg)
    }

    private func wake() {
        lastTouch = Date()
        dim = false
        setDim(false)
    }

    private func setDim(_ on: Bool) {
        guard let screen = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.screen
        else { return }
        if on {
            if brightness == nil { brightness = screen.brightness }
            screen.brightness = 0.02
        } else if let b = brightness {
            screen.brightness = b
            brightness = nil
        }
    }
}
