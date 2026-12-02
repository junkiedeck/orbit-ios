import AVFoundation
import QuartzCore
import SwiftUI
import Translation
import UIKit
import VisionKit

// ORBIT LENS: Translate (2026-11-29). Live translation through the camera, on device. Apple's DataScanner (its own
// camera) reads the text; Apple's Translation framework (iOS 18+) translates each line into the target language
// (default: the phone's language) and ORBIT lays the translation over the original in dark glass labels. Freeze holds
// the current translation; the list keeps every line seen (original -> translated) with copy buttons. Before iOS 18,
// or when a pair can't be translated on device, Rose translates a still instead.

struct LensTranslateTool: View {
    let onClose: () -> Void
    let onAsk: LensAsk

    init(onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case checking
        case ready
        case unavailable(String)
    }

    @StateObject private var model = LensTranslateModel()
    @AppStorage("lensTranslateTarget") private var targetCode: String = ""
    @State private var phase: Phase = .checking
    @State private var active = false
    @State private var picking = false
    @State private var listing = false
    @State private var asking = false
    @State private var toast: String? = nil

    private var target: LensTranslateLanguage { LensTranslateLanguage.find(targetCode) }

    /// Apple's TranslationSession needs iOS 18.
    private var canTranslate: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }

    var body: some View {
        engine(stack)
            .preferredColorScheme(.dark)
            .lensToolToast($toast)
            .onAppear {
                check()
                loadSupport()
            }
            .onDisappear { active = false }
    }

    /// The translation engine rides on the whole screen (iOS 18+), so Apple's language-download sheet has a home.
    @ViewBuilder
    private func engine<V: View>(_ content: V) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(LensTranslateEngine(model: model, target: target.code))
        } else {
            content
        }
    }

    private var stack: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            camera
            shades
            VStack(spacing: 0) {
                topBar
                banner
                    .padding(.horizontal, 14)
                Spacer(minLength: 0)
                bottomBar
            }
            if picking {
                backdrop { closePicker() }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    pickerSheet
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if listing {
                backdrop { closeList() }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    listSheet
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: camera + labels

    @ViewBuilder
    private var camera: some View {
        switch phase {
        case .ready:
            ZStack {
                LensTranslateScanner(active: active && !model.frozen, model: model, onFail: { why in fail(why) })
                if model.frozen {
                    Color.black.opacity(0.3)
                        .allowsHitTesting(false)
                }
                LensTranslateLabels(feed: model.feed, model: model, showPending: canTranslate)
            }
            .ignoresSafeArea()
        case .checking:
            LensTranslateNote(icon: "character.bubble", title: "Starting the camera",
                              message: "Waking Apple's on-device text scanner...", working: true)
        case .unavailable(let why):
            LensTranslateNote(icon: "exclamationmark.triangle", title: "Camera unavailable", message: why)
        }
    }

    /// Soft top and bottom shades so the glass reads over bright scenes.
    private var shades: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Color.black.opacity(0.72), Color.black.opacity(0.0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 170)
            Spacer(minLength: 0)
            LinearGradient(colors: [Color.black.opacity(0.0), Color.black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 210)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: top

    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            ChromeCircleButton(icon: "xmark", label: "Close", action: close)
            VStack(alignment: .leading, spacing: 3) {
                ChromeCaps(model.busy ? "Translating..." : "ORBIT Lens")
                Text("TRANSLATE")
                    .font(.system(size: 15, weight: .light))
                    .tracking(2.6)
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            languagePill
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var languagePill: some View {
        Button {
            Haptics.tap()
            openPicker()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                Text(target.name)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(Color.chromeText2)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .chromeGlassCapsule()
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("Translating into \(target.name)")
        .accessibilityHint("Double-tap to choose another language.")
    }

    @ViewBuilder
    private var banner: some View {
        if phase == .ready {
            if !canTranslate {
                LensTranslateBanner(icon: "info.circle",
                                    text: "Live translation on device needs iOS 18. Rose can translate a still for you.",
                                    actionTitle: "Ask Rose to translate",
                                    action: { Task { await askRose() } })
            } else if let p = model.problem {
                LensTranslateBanner(icon: "exclamationmark.bubble",
                                    text: "Couldn't translate into \(target.name) on device (\(p)). It may already be in "
                                        + "\(target.name).",
                                    actionTitle: "Ask Rose to translate",
                                    action: { Task { await askRose() } })
            } else if model.frozen {
                LensTranslateBanner(icon: "snowflake", text: "Frozen. Open Lines to copy them, or tap Resume.")
            } else if model.history.isEmpty {
                LensTranslateBanner(icon: "text.viewfinder",
                                    text: "Point at text in any language. The \(target.name) appears right over it.")
            }
        }
    }

    // MARK: bottom

    private var bottomBar: some View {
        let live: Bool = phase == .ready
        return HStack(alignment: .top, spacing: 26) {
            LensTranslateRoundButton(icon: "list.bullet", label: "Lines", badge: model.history.count) { openList() }
            freezeButton
                .disabled(!live)
                .opacity(live ? 1 : 0.4)
            LensTranslateRoundButton(icon: "sparkles", label: "Ask Rose", enabled: live && !asking) {
                Task { await askRose() }
            }
        }
        .padding(.bottom, 16)
    }

    private var freezeButton: some View {
        let frozen: Bool = model.frozen
        let ring: Color = frozen ? Color.chromeIce.opacity(0.85) : Color.white.opacity(0.0)
        return Button {
            toggleFreeze()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: frozen ? "play.fill" : "snowflake")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(frozen ? Color.chromeIce : Color.chromeText)
                    .frame(width: 72, height: 72)
                    .chromeGlassCircle()
                    .overlay(Circle().strokeBorder(ring, lineWidth: 1.2).allowsHitTesting(false))
                Text(frozen ? "RESUME" : "FREEZE")
                    .font(.system(size: 9, weight: .medium))
                    .tracking(1.4)
                    .foregroundStyle(Color.chromeText2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(frozen ? "Resume live translation" : "Freeze the translation")
    }

    private func backdrop(_ tap: @escaping () -> Void) -> some View {
        Color.black.opacity(0.45)
            .ignoresSafeArea()
            .onTapGesture { tap() }
            .transition(.opacity)
            .accessibilityLabel("Close")
            .accessibilityAddTraits(.isButton)
    }

    // MARK: language picker

    private var pickerSheet: some View {
        let columns: [GridItem] = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        let options: [LensTranslateLanguage] = LensTranslateLanguage.options
        let current: String = target.code
        let blocked: Set<String> = model.unsupported
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    ChromeCaps("Translate into")
                    Text(target.name.uppercased())
                        .font(.system(size: 15, weight: .light))
                        .tracking(2.2)
                        .foregroundStyle(Color.chromeText)
                }
                Spacer(minLength: 4)
                ChromeCircleButton(icon: "chevron.down", label: "Close languages", size: 34) { closePicker() }
            }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(options) { lang in
                        LensTranslateLanguageChip(language: lang, picked: lang.code == current,
                                                  supported: !blocked.contains(lang.code)) { choose(lang) }
                    }
                }
            }
            .frame(maxHeight: 420)
            Text("Apple translates on device. Each language downloads once, the first time you use it.")
                .font(.system(size: 11, weight: .light))
                .foregroundStyle(Color.chromeText3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .chromeGlass(radius: 28)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    // MARK: list of every line

    private var listSheet: some View {
        let rows: [String] = Array(model.history.reversed())
        let done: [String: String] = model.translated
        let failed: Set<String> = model.failed
        let live: Bool = canTranslate
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    ChromeCaps("Into " + target.name)
                    Text(rows.count == 1 ? "1 LINE" : "\(rows.count) LINES")
                        .font(.system(size: 15, weight: .light))
                        .tracking(2.2)
                        .foregroundStyle(Color.chromeText)
                }
                Spacer(minLength: 4)
                if !rows.isEmpty {
                    ChromePill(title: "Copy all", trailing: "doc.on.doc", height: 30, fontSize: 12.5) { copyAll() }
                }
                ChromeCircleButton(icon: "chevron.down", label: "Close the list", size: 34) { closeList() }
            }
            if rows.isEmpty {
                Text("Nothing read yet. Point the camera at text and every line lands here.")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(rows, id: \.self) { original in
                            let note: String = LensTranslateTool.note(failed: failed.contains(original), live: live)
                            LensTranslateRow(original: original, translated: done[original], note: note) { text in
                                copy(text)
                            }
                        }
                    }
                }
                .frame(maxHeight: 440)
                HStack {
                    Spacer(minLength: 0)
                    ChromePill(title: "Clear list", trailing: "trash", height: 30, fontSize: 12.5) {
                        model.clearHistory()
                    }
                }
            }
        }
        .padding(18)
        .chromeGlass(radius: 28)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    /// What a list row says while it has no translation.
    static func note(failed: Bool, live: Bool) -> String {
        if !live { return "Needs iOS 18, or ask Rose" }
        if failed { return "Couldn't translate on device" }
        return "Translating..."
    }

    // MARK: actions

    private func openPicker() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { picking = true }
    }

    private func closePicker() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { picking = false }
    }

    private func openList() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { listing = true }
    }

    private func closeList() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { listing = false }
    }

    private func choose(_ lang: LensTranslateLanguage) {
        Haptics.select()
        targetCode = lang.code
        closePicker()
        toast = "Translating into " + lang.name
    }

    private func toggleFreeze() {
        Haptics.select()
        let on: Bool = !model.frozen
        model.setFrozen(on)
        SoundFX.shared.play(on ? .lock : .click, volume: 0.7)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        SoundFX.shared.play(.click)
        toast = "Copied"
    }

    private func copyAll() {
        let done: [String: String] = model.translated
        let rows: [String] = model.history.map { (original: String) -> String in
            if let t = done[original] { return original + " → " + t }
            return original
        }
        UIPasteboard.general.string = rows.joined(separator: "\n")
        SoundFX.shared.play(.click)
        toast = "All lines copied"
    }

    /// Grabs a still from Apple's scanner and hands it to Rose.
    @MainActor
    private func askRose() async {
        guard !asking else { return }
        asking = true
        let question: String = "Translate all the text in this image into \(target.name)."
        var still: UIImage? = nil
        if model.frozen {
            // go live again (the scanner only photographs while scanning) and give it a moment to restart
            model.setFrozen(false)
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if let vc = model.scanner {
            if !vc.isScanning { try? vc.startScanning() }
            still = try? await vc.capturePhoto()
        }
        asking = false
        guard let img = still else {
            toast = "ORBIT couldn't grab a still from the camera."
            SoundFX.shared.play(.error)
            return
        }
        SoundFX.shared.play(.capture, volume: 0.6)
        toast = "Asking Rose..."
        onAsk(question, img)
    }

    private func close() {
        active = false
        onClose()
    }

    private func fail(_ why: String) {
        active = false
        phase = .unavailable(why)
        SoundFX.shared.play(.error)
    }

    /// iOS 18: which picker languages Apple can't translate into on this iPhone (they're dimmed).
    private func loadSupport() {
        if #available(iOS 18.0, *) {
            let list: [LensTranslateLanguage] = LensTranslateLanguage.options
            let m: LensTranslateModel = model
            Task { @MainActor in
                let blocked: Set<String> = await LensTranslateSupport.unsupported(list)
                m.unsupported = blocked
            }
        }
    }

    // MARK: availability (honest about why it can't run)

    private func check() {
        guard DataScannerViewController.isSupported else {
            phase = .unavailable("This iPhone can't run Apple's live text scanner (it needs an A12 Bionic or newer).")
            return
        }
        if DataScannerViewController.isAvailable {
            phase = .ready
            active = true
            return
        }
        let status: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .notDetermined:
            Task { @MainActor in
                let granted: Bool = await AVCaptureDevice.requestAccess(for: .video)
                if granted && DataScannerViewController.isAvailable {
                    phase = .ready
                    active = true
                } else {
                    phase = .unavailable("ORBIT needs the camera to translate. Allow it in Settings > ORBIT > Camera.")
                }
            }
        case .denied, .restricted:
            phase = .unavailable("ORBIT doesn't have camera access. Turn it on in Settings > ORBIT > Camera.")
        default:
            phase = .unavailable("The scanner isn't available right now. Another app may be holding the camera.")
        }
    }
}

// MARK: - Languages

struct LensTranslateLanguage: Identifiable, Equatable {
    /// BCP-47, for Locale.Language(identifier:).
    let code: String
    let name: String
    let native: String

    var id: String { code }

    static let common: [LensTranslateLanguage] = [
        LensTranslateLanguage(code: "en", name: "English", native: "English"),
        LensTranslateLanguage(code: "es", name: "Spanish", native: "Español"),
        LensTranslateLanguage(code: "fr", name: "French", native: "Français"),
        LensTranslateLanguage(code: "de", name: "German", native: "Deutsch"),
        LensTranslateLanguage(code: "it", name: "Italian", native: "Italiano"),
        LensTranslateLanguage(code: "pt-BR", name: "Portuguese", native: "Português"),
        LensTranslateLanguage(code: "zh-Hans", name: "Chinese", native: "中文"),
        LensTranslateLanguage(code: "ja", name: "Japanese", native: "日本語"),
        LensTranslateLanguage(code: "ko", name: "Korean", native: "한국어"),
        LensTranslateLanguage(code: "ru", name: "Russian", native: "Русский"),
        LensTranslateLanguage(code: "ar", name: "Arabic", native: "العربية"),
        LensTranslateLanguage(code: "hi", name: "Hindi", native: "हिन्दी"),
        LensTranslateLanguage(code: "vi", name: "Vietnamese", native: "Tiếng Việt"),
        LensTranslateLanguage(code: "fil", name: "Tagalog", native: "Tagalog"),
    ]

    /// The phone's own language (its first preferred one), matched to the list, else built from the system.
    static let device: LensTranslateLanguage = {
        let first: String = Locale.preferredLanguages.first ?? "en"
        let code: String = Locale.Language(identifier: first).languageCode?.identifier ?? "en"
        if let hit = LensTranslateLanguage.common.first(where: { LensTranslateLanguage.base($0.code) == code }) {
            return hit
        }
        let name: String = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        let native: String = Locale(identifier: code).localizedString(forLanguageCode: code) ?? name
        return LensTranslateLanguage(code: code, name: name, native: native)
    }()

    /// The picker's list: the phone's language first when it isn't one of the common ones.
    static var options: [LensTranslateLanguage] {
        let mine: LensTranslateLanguage = device
        if common.contains(where: { $0.code == mine.code }) { return common }
        return [mine] + common
    }

    /// The saved choice, else the phone's language.
    static func find(_ code: String) -> LensTranslateLanguage {
        if !code.isEmpty, let hit = options.first(where: { $0.code == code }) { return hit }
        return device
    }

    /// "pt-BR" -> "pt"
    static func base(_ code: String) -> String {
        let parts: [Substring] = code.split(separator: "-")
        guard let first = parts.first else { return code }
        return String(first)
    }
}

@available(iOS 18.0, *)
enum LensTranslateSupport {
    /// Picker languages Apple can't translate into at all (probed from English; from Spanish for English itself).
    static func unsupported(_ list: [LensTranslateLanguage]) async -> Set<String> {
        let availability = LanguageAvailability()
        var out = Set<String>()
        for lang in list {
            let probe: String = LensTranslateLanguage.base(lang.code) == "en" ? "es" : "en"
            let source = Locale.Language(identifier: probe)
            let target = Locale.Language(identifier: lang.code)
            let status: LanguageAvailability.Status = await availability.status(from: source, to: target)
            if status == .unsupported { out.insert(lang.code) }
        }
        return out
    }
}

// MARK: - State

/// One text item the scanner sees, in the scanner view's points (the label layer shares its frame exactly).
struct LensTranslateLine: Identifiable, Equatable {
    let id: UUID
    let text: String
    let center: CGPoint
    let width: CGFloat
    let height: CGFloat
    /// Radians: the tilt of the text's top edge.
    let angle: Double
    let rows: Int

    init(id: UUID, text: String, bounds: RecognizedItem.Bounds) {
        self.id = id
        self.text = text
        let tl: CGPoint = bounds.topLeft
        let tr: CGPoint = bounds.topRight
        let br: CGPoint = bounds.bottomRight
        let bl: CGPoint = bounds.bottomLeft
        let cx: CGFloat = (tl.x + tr.x + br.x + bl.x) / 4
        let cy: CGFloat = (tl.y + tr.y + br.y + bl.y) / 4
        center = CGPoint(x: cx, y: cy)
        let top: CGFloat = LensTranslateLine.dist(tl, tr)
        let bottom: CGFloat = LensTranslateLine.dist(bl, br)
        let left: CGFloat = LensTranslateLine.dist(tl, bl)
        let right: CGFloat = LensTranslateLine.dist(tr, br)
        width = (top + bottom) / 2
        height = (left + right) / 2
        angle = atan2(Double(tr.y - tl.y), Double(tr.x - tl.x))
        rows = max(1, text.components(separatedBy: "\n").count)
    }

    static func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx: Double = Double(b.x - a.x)
        let dy: Double = Double(b.y - a.y)
        return CGFloat((dx * dx + dy * dy).squareRoot())
    }
}

/// What the scanner sees right now, up to ~15 updates a second. Only the label layer watches it.
final class LensTranslateFeed: ObservableObject {
    @Published var lines: [LensTranslateLine] = []
}

/// The tool's translation state. Main thread only (the scanner's delegate and SwiftUI both run there).
final class LensTranslateModel: ObservableObject {
    let feed = LensTranslateFeed()
    /// Original -> translation, for the current target language.
    @Published var translated: [String: String] = [:]
    /// Every distinct line seen this session, oldest first (at most 80).
    @Published var history: [String] = []
    @Published var busy = false
    @Published var problem: String? = nil
    @Published var frozen = false
    /// Bumps when there's new text to translate (the engine re-runs Apple's translation task).
    @Published var tick = 0
    /// Picker languages Apple can't translate into on this iPhone.
    @Published var unsupported: Set<String> = []
    /// Lines that didn't translate into the current target (not retried until the target changes).
    private(set) var failed: Set<String> = []
    weak var scanner: DataScannerViewController?

    private var known: Set<String> = []
    private var lastTake: Double = 0
    private var waiting: [RecognizedItem]? = nil
    private var scheduled = false
    private var run = 0

    /// The scanner's items. Positions publish at most ~15 times a second (the newest always lands); adds and removals
    /// land at once. Ignored while frozen.
    func take(_ items: [RecognizedItem], force: Bool) {
        guard !frozen else { return }
        let now: Double = CACurrentMediaTime()
        let gap: Double = 1.0 / 15.0
        if force || now - lastTake >= gap {
            apply(items, now)
            return
        }
        waiting = items
        guard !scheduled else { return }
        scheduled = true
        let delay: Double = max(0.01, gap - (now - lastTake))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            guard !self.frozen, let w = self.waiting else { return }
            self.apply(w, CACurrentMediaTime())
        }
    }

    private func apply(_ items: [RecognizedItem], _ now: Double) {
        lastTake = now
        waiting = nil
        var next: [LensTranslateLine] = []
        for item in items {
            guard case .text(let t) = item else { continue }
            let s: String = t.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard s.count >= 2, s.contains(where: { $0.isLetter }) else { continue }
            next.append(LensTranslateLine(id: item.id, text: s, bounds: item.bounds))
        }
        feed.lines = next
        note(next)
    }

    /// New distinct lines go into the history and wake the translator.
    private func note(_ lines: [LensTranslateLine]) {
        var added: [String] = []
        for l in lines where !known.contains(l.text) {
            known.insert(l.text)
            added.append(l.text)
        }
        guard !added.isEmpty else { return }
        var h: [String] = history
        h.append(contentsOf: added)
        if h.count > 80 { h.removeFirst(h.count - 80) }
        history = h
        if !busy { tick &+= 1 }
    }

    /// Up to `limit` lines still to translate: what's on screen first, then the newest of the history.
    func pending(limit: Int) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for l in feed.lines {
            if out.count >= limit { break }
            let t: String = l.text
            if translated[t] == nil && !failed.contains(t) && !seen.contains(t) {
                out.append(t)
                seen.insert(t)
            }
        }
        for t in history.reversed() {
            if out.count >= limit { break }
            if translated[t] == nil && !failed.contains(t) && !seen.contains(t) {
                out.append(t)
                seen.insert(t)
            }
        }
        return out
    }

    /// A new target language: forget the old translations (a pass still running for the old one is ignored).
    func retarget() {
        run &+= 1
        busy = false
        translated = [:]
        failed = []
        problem = nil
    }

    func setFrozen(_ on: Bool) {
        frozen = on
        waiting = nil
    }

    func clearHistory() {
        history = []
        known = []
    }

    /// One translation pass with the session Apple hands the engine: a batch of what's pending.
    @available(iOS 18.0, *)
    @MainActor
    func translate(using session: TranslationSession) async {
        let todo: [String] = pending(limit: 24)
        guard !todo.isEmpty else { return }
        run &+= 1
        let me: Int = run
        busy = true
        var requests: [TranslationSession.Request] = []
        for (i, t) in todo.enumerated() {
            requests.append(TranslationSession.Request(sourceText: t, clientIdentifier: String(i)))
        }
        var next: [String: String] = translated
        var problemText: String? = nil
        do {
            let responses: [TranslationSession.Response] = try await session.translations(from: requests)
            for r in responses {
                let index: Int = Int(r.clientIdentifier ?? "") ?? -1
                let key: String = (index >= 0 && index < todo.count) ? todo[index] : r.sourceText
                next[key] = r.targetText
            }
        } catch {
            problemText = error.localizedDescription
        }
        // the target changed (or the task was cancelled) while this ran: these results belong to nobody
        guard me == run, !Task.isCancelled else {
            if me == run { busy = false }
            return
        }
        for t in todo where next[t] == nil {
            failed.insert(t)
        }
        translated = next
        problem = problemText
        busy = false
        if !pending(limit: 1).isEmpty { tick &+= 1 }
    }
}

// MARK: - Apple's translation task (iOS 18+)

@available(iOS 18.0, *)
private struct LensTranslateEngine: ViewModifier {
    @ObservedObject var model: LensTranslateModel
    let target: String
    @State private var config: TranslationSession.Configuration? = nil

    func body(content: Content) -> some View {
        content
            .translationTask(config) { session in
                await model.translate(using: session)
            }
            .onAppear { reconfigure() }
            .onChange(of: target) { _, _ in reconfigure() }
            .onChange(of: model.tick) { _, _ in kick() }
    }

    /// A new session for the target (the source language is detected from the text).
    private func reconfigure() {
        model.retarget()
        let to = Locale.Language(identifier: target)
        config = TranslationSession.Configuration(source: nil, target: to)
    }

    /// New text and nothing running: re-run the translation task with the same languages.
    private func kick() {
        guard !model.busy, !model.pending(limit: 1).isEmpty else { return }
        if var c = config {
            c.invalidate()
            config = c
        } else {
            reconfigure()
        }
    }
}

// MARK: - Apple's scanner

private struct LensTranslateScanner: UIViewControllerRepresentable {
    let active: Bool
    let model: LensTranslateModel
    let onFail: (String) -> Void

    func makeCoordinator() -> LensTranslateScanLink { LensTranslateScanLink() }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let types: Set<DataScannerViewController.RecognizedDataType> = [.text()]
        let vc = DataScannerViewController(recognizedDataTypes: types,
                                           qualityLevel: .accurate,
                                           recognizesMultipleItems: true,
                                           isHighFrameRateTrackingEnabled: true,
                                           isPinchToZoomEnabled: true,
                                           isGuidanceEnabled: false,
                                           isHighlightingEnabled: false)
        vc.view.backgroundColor = .black
        let link = context.coordinator
        link.model = model
        link.onFail = onFail
        vc.delegate = link
        model.scanner = vc
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        let link = context.coordinator
        link.model = model
        link.onFail = onFail
        if active {
            guard !vc.isScanning, !link.starting else { return }
            link.starting = true
            // start once the scanner is on screen (next main-actor turn)
            Task { @MainActor in
                do {
                    try vc.startScanning()
                } catch {
                    link.onFail("The scanner couldn't start: \(error.localizedDescription)")
                }
                link.starting = false
            }
        } else if vc.isScanning {
            vc.stopScanning()           // Freeze: the preview holds its last frame, the labels hold theirs
        }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: LensTranslateScanLink) {
        if vc.isScanning { vc.stopScanning() }
        vc.delegate = nil
    }
}

final class LensTranslateScanLink: NSObject, DataScannerViewControllerDelegate {
    weak var model: LensTranslateModel?
    var onFail: (String) -> Void = { _ in }
    var starting = false

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                     allItems: [RecognizedItem]) {
        model?.take(allItems, force: true)
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem],
                     allItems: [RecognizedItem]) {
        model?.take(allItems, force: false)
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem],
                     allItems: [RecognizedItem]) {
        model?.take(allItems, force: true)
    }

    func dataScanner(_ dataScanner: DataScannerViewController,
                     becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        onFail("The scanner stopped: \(error.localizedDescription)")
    }
}

// MARK: - The translated labels over the text

private struct LensTranslateLabels: View {
    @ObservedObject var feed: LensTranslateFeed
    @ObservedObject var model: LensTranslateModel
    let showPending: Bool

    var body: some View {
        let lines: [LensTranslateLine] = feed.lines
        let done: [String: String] = model.translated
        let failed: Set<String> = model.failed
        let pendingOn: Bool = showPending
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(lines) { line in
                let t: String? = done[line.text]
                LensTranslateLabel(line: line, translation: t,
                                   pending: pendingOn && t == nil && !failed.contains(line.text))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)        // the Lines list is the accessible version
    }
}

private struct LensTranslateLabel: View {
    let line: LensTranslateLine
    let translation: String?
    let pending: Bool

    var body: some View {
        let w: CGFloat = max(40, line.width + 10)
        let h: CGFloat = max(20, line.height + 6)
        let rows: Int = max(1, line.rows)
        let perRow: CGFloat = line.height / CGFloat(rows)
        let size: CGFloat = min(26, max(10, perRow * 0.62))
        return ZStack {
            if let t = translation, LensTranslateLabel.differs(t, line.text) {
                Text(t)
                    .font(.system(size: size, weight: .regular))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(rows + 1)
                    .minimumScaleFactor(0.35)
                    .padding(.horizontal, 4)
                    .frame(width: w, height: h)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.8)))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Chrome.rim, lineWidth: 0.8))
            } else if pending {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.chromeIce.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: w, height: h)
            }
        }
        .rotationEffect(.radians(line.angle))
        .position(line.center)
    }

    /// A translation identical to the original (already in the target language) isn't worth covering it with.
    static func differs(_ a: String, _ b: String) -> Bool {
        let x: String = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let y: String = b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !x.isEmpty && x != y
    }
}

// MARK: - Chrome pieces

private struct LensTranslateBanner: View {
    let icon: String
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if let title = actionTitle, let act = action {
                ChromePill(title: title, trailing: "sparkles", height: 32, fontSize: 13) { act() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .chromeGlass(radius: 18)
    }
}

private struct LensTranslateRoundButton: View {
    let icon: String
    let label: String
    var badge: Int = 0
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 54, height: 54)
                        .chromeGlassCircle()
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Color.chromeText)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .chromeInsetCapsule(fill: 0.75)
                            .offset(x: 6, y: -4)
                    }
                }
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .medium))
                    .tracking(1.4)
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(1)
            }
            .frame(minWidth: 64, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(badge > 0 ? "\(label), \(badge)" : label)
    }
}

private struct LensTranslateLanguageChip: View {
    let language: LensTranslateLanguage
    let picked: Bool
    let supported: Bool
    let action: () -> Void

    var body: some View {
        let traits: AccessibilityTraits = picked ? .isSelected : []
        let caption: String = supported ? language.name : language.name + " · not available"
        return Button {
            action()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.native)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(picked ? Color.chromeIce : Color.chromeText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(caption)
                        .font(.system(size: 11, weight: .light))
                        .foregroundStyle(Color.chromeText3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 4)
                if picked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.chromeIce)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 52)
            .chromeInset(radius: 16, fill: picked ? 0.2 : 0.4)
            .overlay {
                if picked {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.chromeIce.opacity(0.8), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .disabled(!supported)
        .opacity(supported ? 1 : 0.45)
        .accessibilityLabel(supported ? language.name : language.name + ", not available on this iPhone")
        .accessibilityAddTraits(traits)
    }
}

private struct LensTranslateRow: View {
    let original: String
    let translated: String?
    let note: String
    let onCopy: (String) -> Void

    var body: some View {
        let missing: Bool = translated == nil
        let weight: Font.Weight = missing ? .light : .regular
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text(original)
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(Color.chromeText2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(Color.chromeIce)
                        .accessibilityHidden(true)
                    Text(translated ?? note)
                        .font(.system(size: 16, weight: weight))
                        .foregroundStyle(missing ? Color.chromeText3 : Color.chromeText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            LensTranslateIconButton(icon: "doc.on.doc", label: missing ? "Copy original" : "Copy translation") {
                onCopy(translated ?? original)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .chromeInset(radius: 16, fill: 0.35)
    }
}

private struct LensTranslateIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.chromeIce)
                .frame(width: 34, height: 34)
                .chromeInsetCircle(fill: 0.45)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }
}

/// Working / unavailable card in the obsidian glass.
private struct LensTranslateNote: View {
    let icon: String
    let title: String
    let message: String
    var working = false

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                if working {
                    ChromeReticle(size: 54, running: true)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 52, height: 52)
                        .chromeInsetCircle(fill: 0.4)
                }
            }
            .frame(width: 60, height: 60)
            Text(title.uppercased())
                .font(.system(size: 13, weight: .light))
                .tracking(2.2)
                .foregroundStyle(Color.chromeText)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(Color.chromeText2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if working {
                ChromeProgress(value: nil, height: 2)
                    .frame(maxWidth: 160)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .frame(maxWidth: 340)
        .chromeGlass(radius: 24)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}
