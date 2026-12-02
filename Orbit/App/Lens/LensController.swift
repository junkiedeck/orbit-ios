import AVFoundation
import Combine
import CoreLocation
import CoreMotion
import Foundation
import QuartzCore
import SwiftUI
import UIKit

// ORBIT LENS controller: the low-frequency brain the root view observes (tool, scan phase, presentations). The
// camera, analyzer, air gestures, card deck, stats and level are separate objects so each one only re-renders the
// small view that shows it. Everything here runs on the main thread.

/// SCAN's sub-modes (sent to Rose as the vision mode).
enum LensScanMode: String, CaseIterable, Identifiable {
    case scan, read, guide, biz

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }

    var tint: Color {
        switch self {
        case .scan: return .holoViolet
        case .read: return .holoBlue
        case .guide: return .orbitGood
        case .biz: return .roseGold
        }
    }
}

/// Where a scan really is. Every step is a real event; nothing here is a guessed percentage.
enum LensPhase: Equatable {
    case idle
    case capturing
    case reading
    case read(lines: Int, codes: Int)
    case sending(kb: Int)
    case analysing
    case thinking
    case done(seconds: Double)
    case failed(String)

    var busy: Bool {
        switch self {
        case .capturing, .reading, .read, .sending, .analysing, .thinking: return true
        default: return false
        }
    }

    /// 1...5 for the shutter ring (capturing, reading, sending, analysing, done).
    var step: Int {
        switch self {
        case .idle, .failed: return 0
        case .capturing: return 1
        case .reading, .read: return 2
        case .sending: return 3
        case .analysing, .thinking: return 4
        case .done: return 5
        }
    }
}

/// Tools presented full screen over the Lens.
enum LensSheet: Identifiable {
    case text, measure, docs, translate, spatial
    case lookup(UIImage)
    case lift(UIImage)
    case brand(UIImage)
    case insight(UIImage)
    case count(UIImage)

    var id: String {
        switch self {
        case .text: return "text"
        case .measure: return "measure"
        case .spatial: return "spatial"
        case .docs: return "docs"
        case .lookup: return "lookup"
        case .lift: return "lift"
        case .brand: return "brand"
        case .translate: return "translate"
        case .insight: return "insight"
        case .count: return "count"
        }
    }
}

struct LensXRay: Identifiable {
    let id = UUID()
    let name: String
    let url: String
}

/// One answer card: from a Vision scan (Rose or phone-only) or from a think.
struct LensRecord: Identifiable {
    let id = UUID()
    let scanID: String
    let title: String
    let category: String
    let answer: String
    let observed: [String]
    let claims: [Claim]
    let text: [String]
    let steps: [GuideStep]
    let safety: String
    let biz: VisionBiz?
    let actions: [OSAction]
    let bizActions: [OSAction]
    let activity: [String]
    let seconds: Double
    let model: String
    let local: Bool
    let thumb: UIImage?
    let mode: String
    let question: String

    init(card: VisionCard, thumb: UIImage?, mode: String, local: Bool, clientSeconds: Double, question: String) {
        scanID = card.scanID
        title = card.title
        category = card.category
        answer = card.answer
        observed = card.observed
        claims = card.claims
        text = card.textFound
        steps = card.steps
        safety = card.safety
        biz = card.biz
        actions = card.actions
        bizActions = LensRecord.bizActions(card)
        activity = card.activity
        seconds = card.seconds > 0 ? card.seconds : clientSeconds
        model = card.model
        self.local = local
        self.thumb = thumb
        self.mode = mode
        self.question = question
    }

    init(think r: ThinkResult, question: String, clientSeconds: Double) {
        scanID = ""
        title = question.isEmpty ? "Rose" : String(question.prefix(80))
        category = "answer"
        answer = r.detail.isEmpty ? r.answer : r.answer + "\n\n" + r.detail
        observed = []
        claims = r.claims
        text = []
        steps = []
        safety = ""
        biz = nil
        actions = r.actions
        bizActions = []
        activity = r.activity
        seconds = r.seconds > 0 ? r.seconds : clientSeconds
        model = ""
        local = false
        thumb = nil
        mode = "ask"
        self.question = question
    }

    var accent: Color {
        if let m = LensScanMode(rawValue: mode) { return m.tint }
        return .holoLilac
    }

    static func bizActions(_ card: VisionCard) -> [OSAction] {
        guard let b = card.biz else { return [] }
        let kinds = Set(card.actions.map { $0.kind })
        let name = b.name.isEmpty ? "this business" : b.name
        var out: [OSAction] = []
        if !b.website.isEmpty && !kinds.contains("xray") {
            out.append(OSAction(kind: "xray", label: "X-Ray their site",
                                payload: ["url": .string(b.website), "name": .string(name)], level: 0))
        }
        if !b.phone.isEmpty && !kinds.contains("call") {
            out.append(OSAction(kind: "call", label: "Call " + name,
                                payload: ["phone": .string(b.phone), "name": .string(name)], level: 2))
        }
        return out
    }
}

/// The answer cards. Observed only by the card layer and the thumbnail.
final class LensCardDeck: ObservableObject {
    @Published private(set) var current: LensRecord?
    @Published private(set) var history: [LensRecord] = []
    @Published var collapsed = false
    @Published var offset: CGSize = .zero
    @Published var line: String?
    @Published var xray: LensXRay?

    func present(_ r: LensRecord) {
        history.insert(r, at: 0)
        if history.count > 24 { history.removeLast(history.count - 24) }
        line = nil
        offset = .zero
        collapsed = false
        current = r
    }

    func show(_ r: LensRecord) {
        line = nil
        collapsed = false
        current = r
    }

    func close() {
        current = nil
        line = nil
        offset = .zero
    }

    func collapse() { if current != nil { collapsed = true } }
    func expand() { collapsed = false }

    func action(_ key: String) -> OSAction? {
        guard let r = current else { return nil }
        return (r.actions + r.bizActions).first { $0.id.uuidString == key }
    }

    /// Keeps the dragged card mostly on screen.
    func clamp(in size: CGSize) {
        let maxX: CGFloat = size.width * 0.35
        let minY: CGFloat = -size.height * 0.45
        let maxY: CGFloat = size.height * 0.2
        let x: CGFloat = max(-maxX, min(maxX, offset.width))
        let y: CGFloat = max(minY, min(maxY, offset.height))
        offset = CGSize(width: x, height: y)
    }
}

/// Honest diagnostics for the HUD chips, updated once a second.
final class LensStats: ObservableObject {
    @Published var camFPS = 0
    @Published var aiHz = 0
    @Published var aiOn = false
    @Published var hot = false
    @Published var basic = false
    @Published var mic = "iPhone mic"
    @Published var stalled = false
}

/// The horizon from CoreMotion gravity (SCAN and OBJECTS only).
final class LensLevel: ObservableObject {
    @Published private(set) var angle: Double = 0         // degrees the phone is rolled clockwise
    @Published private(set) var usable = false
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 15.0
        motion.startDeviceMotionUpdates(to: OperationQueue.main) { [weak self] m, _ in
            guard let self, let g = m?.gravity else { return }
            let ok = abs(g.z) < 0.8
            let a: Double = atan2(g.x, -g.y) * 180.0 / Double.pi
            if ok != self.usable { self.usable = ok }
            if abs(a - self.angle) >= 0.25 { self.angle = a }
        }
    }

    func stop() {
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
        if usable { usable = false }
    }
}

struct LensOfflineNote {
    let status: String
    let card: String
    let spoken: String
}

final class LensController: ObservableObject {
    @Published private(set) var tool: LensTool = .scan
    @Published private(set) var scanMode: LensScanMode = .scan
    @Published private(set) var phase: LensPhase = .idle
    @Published private(set) var scanStarted = Date()
    @Published private(set) var scanRegion: CGRect?             // camera-layer rect being scanned (a lock crop)
    @Published private(set) var locked = false
    @Published var filter: LensFilter = .none
    @Published var sheet: LensSheet?
    @Published private(set) var toast: String?
    @Published private(set) var radial: CGPoint?
    @Published private(set) var focusPoint: CGPoint?
    @Published var showExposure = false
    @Published private(set) var voiceReplies = false
    @Published private(set) var closeRequested = false

    let camera = LensCamera()
    let analyzer = LensAnalyzer()
    let air = LensAir()
    let deck = LensCardDeck()
    let stats = LensStats()
    let level = LensLevel()
    let speech = LiveSpeech()
    let registry = LensHitRegistry()

    /// The camera layer's size and its global origin (set by the stage).
    var viewSize = CGSize(width: 390, height: 844)
    var rootOrigin = CGPoint.zero

    static let voiceKey = "lensVoiceReplies"

    private var active = false
    private var greeted = false
    private var serial = 0
    private var scanTask: Task<Void, Never>?
    private var settleWork: DispatchWorkItem?
    private var toastWork: DispatchWorkItem?
    private var radialWork: DispatchWorkItem?
    private var ticker: Timer?
    private var startedAt = Date()
    private var restartedAt = Date.distantPast
    private var lastDetectSound: Double = 0
    private var autoFront = false
    private var freezing = false
    private var pinchBase: CGFloat?
    private var dragAnchor: CGPoint?
    private var dragStart = CGSize.zero
    private var netOverhead: Double?

    /// A tool to open as soon as the camera is up (Home's tool picker); nil = the plain Lens.
    private var pendingTool: LensTool?

    init(mode: String, tool startTool: LensTool? = nil) {
        pendingTool = startTool
        let m = mode.lowercased()
        if m == "track" || m == "objects" {
            tool = .objects
        } else if let s = LensScanMode(rawValue: m) {
            scanMode = s
        }
        voiceReplies = (UserDefaults.standard.object(forKey: LensController.voiceKey) as? Bool) ?? speech.airpods
        wire()
    }

    deinit {
        ticker?.invalidate()
        scanTask?.cancel()
    }

    private func wire() {
        let a = analyzer
        camera.onFrame = { [weak a] pb, flip in a?.offer(pb, flip: flip) }
        analyzer.onHand = { [weak self] s, size, flip in self?.air.ingest(s, imageSize: size, flip: flip) }
        analyzer.onNewObject = { [weak self] in self?.newObject() }
        analyzer.onLockChanged = { [weak self] on in self?.lockChanged(on) }
        air.mapper = { [weak self] img, flip in
            LensMapper(view: self?.viewSize ?? CGSize(width: 390, height: 844), image: img, flipX: flip)
        }
        air.onClick = { [weak self] p in self?.airClick(p) }
        air.onDragBegan = { [weak self] p in self?.airDragBegan(p) ?? false }
        air.onDragMoved = { [weak self] p in self?.airDragMoved(p) }
        air.onDragEnded = { [weak self] _ in self?.airDragEnded() }
        air.onPalm = { [weak self] p in self?.openRadial(at: p) }
        air.onFist = { [weak self] in self?.airFist() }
        air.onAccept = { SoundFX.shared.play(.click, volume: 0.6) }
        speech.onUtterance = { [weak self] text in self?.handleVoice(text) }
    }

    // MARK: lifecycle

    func appear() {
        active = true
        startedAt = Date()
        camera.start()
        applyAIMode()
        applyLevel()
        air.setEnabled(tool == .air)
        OrbitVoice.shared.onSpeaking = { [weak self] on in self?.speech.mute(on) }
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        if !greeted {
            greeted = true
            SoundFX.shared.play(.visionOn, volume: 0.7)
            flash(tool == .scan ? scanHint : tool.hint)
            if scanMode == .biz { warmNearby() }
            if tool == .body { enterBody() }
        }
        if let t = pendingTool {
            pendingTool = nil
            // still tools freeze the newest frame: give the camera a moment to deliver some
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.active else { return }
                self.select(t)
            }
        }
    }

    func disappear() {
        active = false
        camera.stop()
        analyzer.setMode(.off)
        air.setEnabled(false)
        level.stop()
        speech.stop()
        OrbitVoice.shared.onSpeaking = nil
        ticker?.invalidate()
        ticker = nil
    }

    func requestClose() {
        OrbitVoice.shared.stop()
        closeRequested = true
    }

    private func tick() {
        let age: Double = camera.source.age
        let fps: Int = age > 1.5 ? 0 : Int(camera.fps.rounded())
        if stats.camFPS != fps { stats.camFPS = fps }
        let on = active && sheet == nil && aiMode != .off
        if stats.aiOn != on { stats.aiOn = on }
        let hz: Int = on ? Int(analyzer.hz.rounded()) : 0
        if stats.aiHz != hz { stats.aiHz = hz }
        let hot = analyzer.isHot || ProcessInfo.processInfo.thermalState == .serious
            || ProcessInfo.processInfo.thermalState == .critical
        if stats.hot != hot { stats.hot = hot }
        let basic = analyzer.basic
        if stats.basic != basic { stats.basic = basic }
        let mic = speech.airpods ? "AirPods" : (speech.listening ? speech.route : "Mic off")
        if stats.mic != mic { stats.mic = mic }
        // watchdog: granted, wanted, but no frames for a while -> start again (at most every 6 s)
        let stalled = active && sheet == nil && camera.access == .granted && age > 2.5
            && Date().timeIntervalSince(startedAt) > 2.5
        if stats.stalled != stalled { stats.stalled = stalled }
        if stalled && Date().timeIntervalSince(restartedAt) > 6 {
            restartedAt = Date()
            camera.start()
        }
    }

    // MARK: tools

    private var aiMode: LensAIMode {
        switch tool {
        case .scan, .objects: return .objects
        case .air: return .hands
        case .body: return .body
        default: return .off
        }
    }

    private func applyAIMode() {
        analyzer.setMode(active && sheet == nil ? aiMode : .off)
    }

    private func applyLevel() {
        if active && (tool == .scan || tool == .objects) { level.start() } else { level.stop() }
    }

    private var scanHint: String {
        switch scanMode {
        case .scan: return LensTool.scan.hint
        case .read: return "READ: Rose reads the text out and explains it."
        case .guide: return "GUIDE: Rose walks you through it, step by step."
        case .biz: return "BIZ: point at a storefront. Rose scores the business."
        }
    }

    func select(_ t: LensTool) {
        if t.ownCamera {
            openOwnCamera(t)
            return
        }
        if t.usesStill {
            openStill(t)
            return
        }
        guard t != tool else { return }
        let old = tool
        tool = t
        if old == .body && autoFront {
            autoFront = false
            camera.flip(toFront: false)
            analyzer.clearAll()
        }
        if t == .body { enterBody() }
        if t != .objects && t != .scan && t != .air { analyzer.release() }
        if t == .filters && filter == .none { filter = .night }
        air.setEnabled(t == .air)
        if t != .air { radial = nil }
        applyAIMode()
        applyLevel()
        flash(t == .scan ? scanHint : t.hint)
    }

    private func enterBody() {
        if !camera.front {
            autoFront = true
            camera.flip(toFront: true)
            analyzer.clearAll()
        }
    }

    func setScanMode(_ m: LensScanMode) {
        if tool != .scan { select(.scan) }
        guard m != scanMode else { return }
        scanMode = m
        flash(scanHint)
        if m == .biz { warmNearby() }
    }

    /// BIZ: warm Rose's nearby-business cache from the last known fix, so the first BIZ scan answers faster.
    private func warmNearby() {
        guard let here = LensScanWork.knownLocation() else { return }
        let lat = here.lat
        let lon = here.lon
        Task { _ = try? await RoseAPI.json("/api/studio/nearby?lat=\(lat)&lon=\(lon)&r=350", timeout: 30) }
    }

    private func openOwnCamera(_ t: LensTool) {
        analyzer.setMode(.off)
        speech.stop()
        camera.stop()                       // Apple's scanners and ARKit need the camera
        switch t {
        case .text: sheet = .text
        case .measure: sheet = .measure
        case .spatial: sheet = .spatial
        case .translate: sheet = .translate
        default: sheet = .docs
        }
    }

    private func openStill(_ t: LensTool) {
        guard !freezing else { return }
        freezing = true
        SoundFX.shared.play(.capture, volume: 0.6)
        flash("Freezing the frame…")
        let front = camera.front
        Task { @MainActor [weak self] in
            guard let self else { return }
            var still: UIImage?
            if !front, let photo = await self.stillPhoto(timeout: 1.6) {
                still = await LensScanWork.run { () -> UIImage? in
                    guard let cg = LensScanWork.upright(photo, maxSide: 2400) else { return nil }
                    return UIImage(cgImage: cg)
                }
            }
            if still == nil { still = self.camera.source.snapshot() }
            self.freezing = false
            guard let img = still else {
                self.flash("The camera hasn't sent a frame yet. Try again.")
                return
            }
            self.analyzer.setMode(.off)
            switch t {
            case .lookup: self.sheet = .lookup(img)
            case .lift: self.sheet = .lift(img)
            case .insight: self.sheet = .insight(img)
            case .count: self.sheet = .count(img)
            default: self.sheet = .brand(img)
            }
        }
    }

    func closeSheet() { sheet = nil }

    /// The presented tool closed (fullScreenCover onDismiss).
    func sheetDismissed() {
        if active { camera.start() }
        applyAIMode()
    }

    /// A tool asks Rose: a scan when it has an image, a think otherwise.
    func ask(_ question: String, _ image: UIImage?) {
        sheet = nil
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            if let image, q.count <= 1400 {
                self.scan(question: q, image: image)
            } else if !q.isEmpty {
                // long text (a scanned document) goes as text: image questions are capped at 1,500 characters
                self.think(q)
            }
        }
    }

    // MARK: camera controls

    func flip(toFront: Bool? = nil) {
        autoFront = false
        camera.flip(toFront: toFront)
        analyzer.clearAll()
        SoundFX.shared.play(.click, volume: 0.5)
    }

    func toggleTorch() { camera.setTorch(!camera.torchOn) }

    func cycleOptic() {
        let list = camera.optics
        guard !list.isEmpty, !camera.front else { return }
        let i = list.firstIndex(of: camera.optic) ?? 0
        let next = list[(i + 1) % list.count]
        camera.setOptic(next)
        analyzer.clearAll()
        flash("Lens " + next.title)
    }

    func pinchChanged(_ scale: CGFloat) {
        let base: CGFloat = pinchBase ?? camera.zoomExact
        if pinchBase == nil { pinchBase = base }
        camera.setZoom(base * scale)
    }

    func pinchEnded() { pinchBase = nil }

    func toggleVoiceReplies() {
        voiceReplies.toggle()
        UserDefaults.standard.set(voiceReplies, forKey: LensController.voiceKey)
        if !voiceReplies { OrbitVoice.shared.stop() }
        flash(voiceReplies ? "Rose will speak her answers." : "Answers stay silent.")
    }

    func toggleMic() {
        if speech.listening {
            speech.stop()
            return
        }
        OrbitVoice.shared.stop()
        speech.start(continuous: false, hints: ["scan", "read", "guide", "biz", "live text", "measure", "night vision",
                                                "thermal", "lift", "look up", "brand", "body", "air", "flip",
                                                "flashlight", "zoom in", "zoom out", "close", "objects", "Rose"])
    }

    /// A tap on the camera: lock onto the box under it, or focus there.
    func tap(at p: CGPoint) {
        if radial != nil {
            radial = nil
            return
        }
        if tool == .scan || tool == .objects || tool == .air, let b = box(at: p) {
            lockOn(b)
            return
        }
        if locked {
            analyzer.release()
            return
        }
        camera.focus(at: p)
        focusPoint = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            guard let self, self.focusPoint == p else { return }
            self.focusPoint = nil
        }
    }

    private func box(at p: CGPoint) -> LensBox? {
        let f = analyzer.frame
        let m = LensMapper(view: viewSize, image: f.imageSize, flipX: f.flipX)
        let now: Double = CACurrentMediaTime()
        var best: LensBox?
        var bestArea: CGFloat = .greatestFiniteMagnitude
        for b in f.boxes {
            let r = m.rect(b.rect(at: now))
            guard r.insetBy(dx: -12, dy: -12).contains(p) else { continue }
            let area: CGFloat = r.width * r.height
            if area < bestArea {
                bestArea = area
                best = b
            }
        }
        return best
    }

    private func lockOn(_ b: LensBox) {
        analyzer.lockOn(b)
        SoundFX.shared.play(.lock, volume: 0.7)
        Haptics.select()
        flash("Locked on " + b.label + ". Tap \"Scan this\" or the shutter.")
    }

    private func lockChanged(_ on: Bool) {
        if locked != on { locked = on }
    }

    private func newObject() {
        guard tool == .objects else { return }
        let now: Double = CACurrentMediaTime()
        guard now - lastDetectSound >= 2.5 else { return }
        lastDetectSound = now
        SoundFX.shared.play(.detect, volume: 0.45)
    }

    // MARK: shutter, scan, think

    func shutter(quick: Bool = false) {
        switch tool {
        case .body: askPosture()
        case .text, .measure, .docs, .lookup, .lift, .brand: select(tool)
        default: scan(quick: quick)
        }
    }

    func scanLocked() { scan() }

    func askPosture() {
        scan(question: "Describe my posture in this frame (how I'm standing or sitting) and give one or two practical adjustments. Only describe what's visible: no health, emotion or identity claims.",
             mode: .scan, quick: true)
    }

    func cancelScan() {
        serial += 1
        scanTask?.cancel()
        scanRegion = nil
        setPhase(.idle)
    }

    private func setPhase(_ p: LensPhase) {
        if phase != p { phase = p }
    }

    private func alive(_ mine: Int) -> Bool { mine == serial && !Task.isCancelled }

    /// The full scan: still -> on-device OCR + barcodes -> Rose -> card. `quick` uses the live frame.
    func scan(question: String = "", mode m: LensScanMode? = nil, image: UIImage? = nil, quick: Bool = false) {
        let useMode = m ?? scanMode
        serial += 1
        let mine = serial
        scanTask?.cancel()
        settleWork?.cancel()
        radial = nil
        scanStarted = Date()
        setPhase(.capturing)
        SoundFX.shared.play(quick ? .capture : .scan, volume: 0.7)

        let f = analyzer.frame
        var region: CGRect?
        var selected = ""
        if image == nil, let l = f.lock, l.lostAt == nil {
            let r = LensGeo.clampUnit(LensGeo.expand(l.rect(at: CACurrentMediaTime()), by: 0.25))
            region = r
            selected = l.label
            scanRegion = LensMapper(view: viewSize, image: f.imageSize, flipX: f.flipX).rect(r)
        } else {
            scanRegion = nil
        }
        let ranked = f.boxes.sorted { $0.conf > $1.conf }
        let labels: [(label: String, conf: Double)] = Array(ranked.prefix(12)).map { b -> (label: String, conf: Double) in
            (label: b.label, conf: b.conf)
        }
        let observedLocal: [String] = Array(ranked.prefix(6)).map { b -> String in
            let level: String = b.conf >= 0.7 ? "high" : (b.conf >= 0.5 ? "medium" : "low")
            return "On-device detector: \(b.label) (\(level) confidence)"
        }
        let front = camera.front
        let fast = quick
        let cropRegion: CGRect? = region
        let selectedLabel: String = selected
        scanTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // 1. the image
            var shot: CGImage?
            if let image {
                shot = await LensScanWork.run { LensScanWork.upright(image, maxSide: 2400) }
            } else if let cropRegion, let pb = self.camera.source.latest() {
                shot = await LensScanWork.run { LensScanWork.crop(pb, region: cropRegion) }
            } else if !fast && !front, let photo = await self.stillPhoto(timeout: 2.5) {
                shot = await LensScanWork.run { LensScanWork.upright(photo, maxSide: 2400) }
            }
            if shot == nil, let pb = self.camera.source.latest() {
                shot = await LensScanWork.run { LensScanWork.crop(pb, region: LensGeo.unit) }
            }
            guard self.alive(mine) else { return }
            guard let img = shot else {
                self.fail("The camera hasn't sent a frame yet. Try again.", mine)
                return
            }
            let thumb: UIImage = await LensScanWork.run { LensScanWork.thumb(img) }

            // 2. on-device reading
            self.setPhase(.reading)
            let codes: [LensCode] = await LensScanWork.run { LensScanWork.readCodes(img) }
            let lines: [String] = await LensScanWork.run { LensScanWork.readText(img, fast: fast) }
            guard self.alive(mine) else { return }
            self.setPhase(.read(lines: lines.count, codes: codes.count))
            let packed: Data? = await LensScanWork.run { LensScanWork.jpeg(img) }
            guard self.alive(mine) else { return }
            guard let jpeg = packed else {
                self.fail("Couldn't pack the photo for Rose. Try again.", mine)
                return
            }

            // 3. Rose
            var hints = VisionHints()
            hints.labels = labels
            hints.ocr = lines
            hints.codes = codes.map { $0.payload }
            hints.selected = selectedLabel
            hints.camera = front ? "front" : "back"
            if useMode == .biz, let here = LensScanWork.knownLocation() {
                hints.lat = here.lat
                hints.lon = here.lon
            }
            self.setPhase(.sending(kb: max(1, jpeg.count / 1024)))
            let sent = Date()
            let wait: Double = self.sendEstimate(bytes: jpeg.count)
            let switcher = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, !Task.isCancelled, self.serial == mine else { return }
                if case .sending = self.phase { self.setPhase(.analysing) }
            }
            do {
                let card = try await OrbitOS.vision(jpeg: jpeg, question: question, mode: useMode.rawValue, hints: hints)
                switcher.cancel()
                guard self.alive(mine) else { return }
                let client: Double = Date().timeIntervalSince(sent)
                if card.seconds > 0 { self.learn(client - card.seconds) }
                self.setPhase(.done(seconds: card.seconds > 0 ? card.seconds : client))
                self.deck.present(LensRecord(card: card, thumb: thumb, mode: useMode.rawValue, local: false,
                                             clientSeconds: client, question: question))
                SoundFX.shared.play(.done, volume: 0.8)
                self.speak(card.answer)
            } catch {
                switcher.cancel()
                guard self.alive(mine), !(error is CancellationError) else { return }
                let note = LensController.offlineNote(error)
                var observed = observedLocal
                for c in codes.prefix(4) { observed.append(c.kind + ": " + c.payload) }
                if !lines.isEmpty { observed.append("\(lines.count) line\(lines.count == 1 ? "" : "s") of text read on the phone") }
                if observed.isEmpty { observed.append("The phone didn't recognize anything on its own.") }
                let first: String = ranked.first?.label ?? ""
                let title: String = !selectedLabel.isEmpty ? selectedLabel.capitalized : (first.isEmpty ? "On-device scan" : first.capitalized)
                let card = VisionCard(localTitle: title, observed: observed, text: lines, note: note.card)
                self.setPhase(.failed(note.status))
                self.deck.present(LensRecord(card: card, thumb: thumb, mode: useMode.rawValue, local: true,
                                             clientSeconds: Date().timeIntervalSince(sent), question: question))
                SoundFX.shared.play(.error, volume: 0.7)
                self.speak(note.spoken, rose: false)
            }
            self.scanRegion = nil
            self.settleLater()
        }
    }

    /// Ask Rose without a picture (a tool's follow-up, or an action's "ask").
    func think(_ q: String) {
        serial += 1
        let mine = serial
        scanTask?.cancel()
        settleWork?.cancel()
        scanStarted = Date()
        setPhase(.thinking)
        SoundFX.shared.play(.think, volume: 0.3)
        let started = Date()
        scanTask = Task { @MainActor [weak self] in
            do {
                let r = try await OrbitOS.think(q)
                guard let self, self.alive(mine) else { return }
                let client: Double = Date().timeIntervalSince(started)
                self.setPhase(.done(seconds: r.seconds > 0 ? r.seconds : client))
                self.deck.present(LensRecord(think: r, question: q, clientSeconds: client))
                SoundFX.shared.play(.done, volume: 0.8)
                self.speak(r.answer)
                self.settleLater()
            } catch {
                guard let self, self.alive(mine), !(error is CancellationError) else { return }
                self.setPhase(.failed(OrbitOS.explain(error)))
                SoundFX.shared.play(.error, volume: 0.7)
                self.settleLater()
            }
        }
    }

    /// A full-quality still with a deadline (nil when the photo output didn't deliver in time).
    private func stillPhoto(timeout: Double) async -> UIImage? {
        await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            let once = LensOnce()
            camera.capturePhoto { img in
                if once.claim() { cont.resume(returning: img) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                if once.claim() { cont.resume(returning: nil) }
            }
        }
    }

    private func fail(_ message: String, _ mine: Int) {
        guard mine == serial else { return }
        setPhase(.failed(message))
        scanRegion = nil
        SoundFX.shared.play(.error, volume: 0.7)
        settleLater()
    }

    private func settleLater() {
        settleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.phase.busy else { return }
            self.setPhase(.idle)
        }
        settleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: w)
    }

    /// When to say "Rose analysing" instead of "sending": OrbitOS has no upload callback, so this uses the network
    /// time measured on the previous scan (client time minus Rose's own seconds); the first scan guesses from size.
    private func sendEstimate(bytes: Int) -> Double {
        if let o = netOverhead { return max(0.25, min(4, o)) }
        let guess: Double = Double(bytes) / 200_000.0 + 0.25
        return max(0.3, min(4, guess))
    }

    private func learn(_ overhead: Double) {
        guard overhead.isFinite, overhead > 0 else { return }
        if let o = netOverhead { netOverhead = o * 0.5 + overhead * 0.5 } else { netOverhead = overhead }
    }

    static func offlineNote(_ error: Error) -> LensOfflineNote {
        if let f = error as? RoseAPI.Failure {
            switch f {
            case .offline:
                return LensOfflineNote(status: "Rose's PC is offline · phone-only card",
                                       card: "Rose's PC was offline, so this card only shows what the phone saw on its own.",
                                       spoken: "Rose's PC is offline. Here is what the phone saw.")
            case .notPaired:
                return LensOfflineNote(status: "Not paired with Rose's PC · phone-only card",
                                       card: "ORBIT isn't paired with Rose's PC, so this card only shows what the phone saw on its own.",
                                       spoken: "ORBIT isn't paired with Rose's PC yet.")
            case .rejected, .server:
                break
            }
        }
        let why = OrbitOS.explain(error)
        return LensOfflineNote(status: "Rose's PC couldn't finish · phone-only card",
                               card: why + " This card only shows what the phone saw on its own.",
                               spoken: "Rose's PC couldn't finish that scan.")
    }

    private func speak(_ text: String, rose: Bool = true) {
        guard voiceReplies, !text.isEmpty else { return }
        OrbitVoice.shared.say(String(text.prefix(600)), rose: rose)
    }

    // MARK: card

    func reopenLast() {
        guard let r = deck.history.first else { return }
        deck.show(r)
    }

    func putOnDesk() {
        guard let r = deck.current, !r.scanID.isEmpty else {
            deck.line = "Only cards from Rose's PC can go on the desk."
            return
        }
        let id = r.scanID
        let title = r.title
        Task { await OrbitOS.push(kind: "show", title: title, data: ["scan_id": id]) }
        deck.line = "Sent to Rose's desk."
        SoundFX.shared.play(.done, volume: 0.5)
    }

    func run(_ a: OSAction) {
        Task { @MainActor [weak self] in
            let outcome = await ActionRunner.perform(a)
            guard let self else { return }
            switch outcome {
            case .xray(let name, let url):
                self.deck.xray = LensXRay(name: name, url: url)
            case .ask(let q):
                self.think(q)
            case .show(let s):
                self.deck.line = s == .vision ? "You're already in the Lens." : "Open \(s.rawValue.capitalized) from ORBIT Core."
            case .done(let s):
                self.deck.line = s
                self.speak(s, rose: false)
            case .failed(let s):
                self.deck.line = s
            }
        }
    }

    // MARK: voice

    func handleVoice(_ raw: String) {
        switch LensVoiceParser.parse(raw) {
        case .scan:
            if tool != .scan && tool != .objects { select(.scan) }
            scan()
        case .mode(let m, let q):
            let sm = LensScanMode(rawValue: m) ?? .scan
            setScanMode(sm)
            scan(question: q, mode: sm)
        case .tool(let t):
            select(t)
        case .filter(let f):
            filter = f
            select(.filters)
        case .flip(let f):
            flip(toFront: f)
        case .torch(let on):
            camera.setTorch(on ?? !camera.torchOn)
        case .zoom(let zoomIn):
            let k: CGFloat = zoomIn ? 1.6 : 1.0 / 1.6
            camera.setZoom(camera.zoomExact * k)
        case .close:
            requestClose()
        case .question(let q):
            if tool != .scan && tool != .objects && tool != .body { select(.scan) }
            scan(question: q)
        }
    }

    // MARK: air

    private func global(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + rootOrigin.x, y: p.y + rootOrigin.y) }

    private func airClick(_ p: CGPoint) {
        if let id = registry.hit(global(p)) {
            perform(target: id)
            return
        }
        if radial != nil {
            radial = nil
            return
        }
        if let b = box(at: p) { lockOn(b) }
    }

    private func airDragBegan(_ p: CGPoint) -> Bool {
        guard deck.current != nil, let id = registry.hit(global(p)), id.hasPrefix("card.") else { return false }
        dragAnchor = p
        dragStart = deck.offset
        return true
    }

    private func airDragMoved(_ p: CGPoint) {
        guard let a = dragAnchor else { return }
        let w: CGFloat = dragStart.width + p.x - a.x
        let h: CGFloat = dragStart.height + p.y - a.y
        deck.offset = CGSize(width: w, height: h)
    }

    private func airDragEnded() {
        dragAnchor = nil
        deck.clamp(in: viewSize)
    }

    private func airFist() {
        if radial != nil {
            radial = nil
        } else if deck.current != nil && !deck.collapsed {
            deck.collapse()
        } else if deck.current != nil {
            deck.close()
        } else if locked {
            analyzer.release()
        } else {
            flash("Fist: nothing open to dismiss.")
        }
    }

    func openRadial(at p: CGPoint) {
        let x: CGFloat = max(110, min(viewSize.width - 110, p.x))
        let y: CGFloat = max(170, min(viewSize.height - 230, p.y))
        radial = CGPoint(x: x, y: y)
        SoundFX.shared.play(.grab, volume: 0.5)
        radialWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.radial = nil }
        radialWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    func radialPick(_ key: String) {
        radial = nil
        switch key {
        case "scan": shutter()
        case "read": setScanMode(.read)
        case "objects": select(.objects)
        case "body": select(.body)
        case "flip": flip()
        case "torch": toggleTorch()
        default: break
        }
    }

    /// Runs whatever an air pinch clicked (the same thing a tap on it does).
    func perform(target id: String) {
        if id.hasPrefix("dock.") {
            if let t = LensTool(rawValue: String(id.dropFirst(5))) { select(t) }
            return
        }
        if id.hasPrefix("mode.") {
            if let m = LensScanMode(rawValue: String(id.dropFirst(5))) { setScanMode(m) }
            return
        }
        if id.hasPrefix("filter.") {
            if let f = LensFilter(rawValue: String(id.dropFirst(7))) { filter = f }
            return
        }
        if id.hasPrefix("radial.") {
            radialPick(String(id.dropFirst(7)))
            return
        }
        if id.hasPrefix("optic.") {
            if let o = LensOptic(rawValue: String(id.dropFirst(6))) { camera.setOptic(o) }
            return
        }
        if id.hasPrefix("card.act.") {
            guard let a = deck.action(String(id.dropFirst(9))) else { return }
            if a.sensitive {
                deck.line = "Tap \"\(a.label)\" with a finger to confirm. Calls and texts always need a touch."
            } else {
                run(a)
            }
            return
        }
        if id.hasPrefix("hist.") {
            let key = String(id.dropFirst(5))
            if let r = deck.history.first(where: { $0.id.uuidString == key }) { deck.show(r) }
            return
        }
        switch id {
        case "shutter": shutter()
        case "close": requestClose()
        case "ctl.flip": flip()
        case "ctl.torch": toggleTorch()
        case "ctl.lens": cycleOptic()
        case "ctl.mic": toggleMic()
        case "ctl.voice": toggleVoiceReplies()
        case "ctl.sun": showExposure.toggle()
        case "thumb": reopenLast()
        case "card.close": deck.close()
        case "card.collapse": deck.collapse()
        case "card.expand": deck.expand()
        case "card.desk": putOnDesk()
        case "lock.scan": scanLocked()
        case "body.ask": askPosture()
        default: break
        }
    }

    // MARK: toast

    func flash(_ s: String) {
        toast = s
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: w)
    }
}
