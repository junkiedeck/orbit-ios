import SwiftUI
import UIKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// ORBIT LENS: Insight (2026-11-29). An instant on-device "what am I looking at" dossier for a frozen frame, no PC
// needed. Vision reads the still off the main thread: scene labels (VNClassifyImageRequest), text (accurate), barcodes,
// faces (a count only) and attention saliency (the main subject, bracketed on the photo). On iPhones with Apple
// Intelligence (iOS 26+), Apple's on-device Foundation Model turns that into a 2-3 sentence summary and three next
// steps, the "ORBIT Insight" card; everywhere else that card stays hidden. Rose is one tap away for the full answer.

struct LensInsightTool: View {
    let image: UIImage
    let onClose: () -> Void
    let onAsk: LensAsk

    init(image: UIImage, onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.image = image
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case reading
        case ready
        case empty
    }

    private enum Mind: Equatable {
        case off
        case thinking
        case done(LensInsightThought)
        case failed
    }

    @Environment(\.openURL) private var openURL
    @State private var phase: Phase = .reading
    @State private var mind: Mind = .off
    @State private var still: UIImage? = nil
    @State private var report = LensInsightReport()
    @State private var allText = false
    @State private var toast: String? = nil

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                LensInsightTopBar(title: "Insight", status: status, onClose: onClose)
                GeometryReader { g in
                    let width: CGFloat = max(1, g.size.width - 32)
                    let maxH: CGFloat = min(380, max(220, g.size.height * 0.46))
                    let fitted: CGSize = LensInsightTool.fit(still ?? image, width: width, maxHeight: maxH)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            photo(fitted)
                            content
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 18)
                    }
                }
                actions
            }
        }
        .preferredColorScheme(.dark)
        .lensToolToast($toast)
        .task { await analyze() }
    }

    private var status: String? {
        switch phase {
        case .reading: return "Reading"
        case .empty: return "Nothing found"
        case .ready:
            if mind == .thinking { return "Thinking" }
            return "On device"
        }
    }

    // MARK: photo with the subject bracketed

    private func photo(_ size: CGSize) -> some View {
        let shown: UIImage = still ?? image
        let subject: CGRect? = report.subject
        let reading: Bool = phase == .reading
        let label: String = subject == nil ? "The frozen frame" : "The frozen frame, its main subject bracketed"
        return ZStack {
            Image(uiImage: shown)
                .resizable()
                .frame(width: size.width, height: size.height)
            if let s = subject {
                LensInsightSubject(rect: s, size: size)
            }
            if reading {
                LensInsightSweep()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Chrome.rim, lineWidth: 1)
            .allowsHitTesting(false))
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    /// The photo's size on screen: the full width, unless that makes it taller than `maxHeight`.
    static func fit(_ image: UIImage, width: CGFloat, maxHeight: CGFloat) -> CGSize {
        let iw: CGFloat = max(1, image.size.width)
        let ih: CGFloat = max(1, image.size.height)
        var w: CGFloat = max(1, width)
        var h: CGFloat = w * ih / iw
        if h > maxHeight {
            h = maxHeight
            w = h * iw / ih
        }
        return CGSize(width: w, height: h)
    }

    // MARK: the dossier

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .reading:
            LensInsightNote(icon: "eye", title: "Reading the frame",
                            message: "Labels, text, codes, faces and the main subject, on device...", working: true)
        case .empty:
            LensInsightNote(icon: "eye.slash", title: "Nothing found",
                            message: "ORBIT couldn't read anything clear in this frame. Try closer, steadier or brighter, "
                                + "or ask Rose.")
        case .ready:
            if mind != .off {
                insightCard
            }
            if !report.labels.isEmpty {
                looksLike
            }
            if !report.lines.isEmpty {
                textFound
            }
            if !report.codes.isEmpty {
                codes
            }
            if report.faces > 0 {
                people
            }
        }
    }

    private var insightCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                    .accessibilityHidden(true)
                ChromeCaps("ORBIT Insight")
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                ChromeChip(text: "On device", dot: Color.chromeOnline)
            }
            switch mind {
            case .thinking:
                LensInsightShimmer()
            case .done(let thought):
                thoughtBody(thought)
            case .failed:
                Text("ORBIT couldn't think this frame through on device. Rose can.")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
            case .off:
                EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 22)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.chromeIce.opacity(0.32), lineWidth: 0.8)
            .allowsHitTesting(false))
    }

    private func thoughtBody(_ thought: LensInsightThought) -> some View {
        let steps: [String] = thought.actions
        return VStack(alignment: .leading, spacing: 12) {
            Text(thought.summary)
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ChromeCaps("Next")
                    ForEach(Array(steps.enumerated()), id: \.offset) { pair in
                        LensInsightStep(number: pair.offset + 1, text: pair.element) {
                            askStep(pair.element, summary: thought.summary)
                        }
                    }
                }
            }
        }
    }

    private var looksLike: some View {
        let labels: [LensInsightLabel] = report.labels
        return LensInsightSection(icon: "eye", title: "Looks like") {
            VStack(spacing: 8) {
                ForEach(labels) { l in
                    LensInsightLabelRow(label: l)
                }
            }
        }
    }

    private var textFound: some View {
        let lines: [LensInsightLine] = report.lines
        let shown: [LensInsightLine] = allText ? lines : Array(lines.prefix(8))
        let more: Int = max(0, lines.count - 8)
        let count: String = lines.count == 1 ? "1 line" : "\(lines.count) lines"
        return LensInsightSection(icon: "text.viewfinder", title: "Text found", trailing: count) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(shown) { line in
                    LensInsightTextRow(line: line) { url in open(url) }
                }
                HStack(spacing: 8) {
                    if more > 0 {
                        ChromePill(title: allText ? "Show less" : "Show \(more) more",
                                   trailing: allText ? "chevron.up" : "chevron.down", height: 30, fontSize: 12.5) {
                            withAnimation(.easeOut(duration: 0.25)) { allText.toggle() }
                        }
                    }
                    Spacer(minLength: 0)
                    ChromePill(title: "Copy text", trailing: "doc.on.doc", height: 30, fontSize: 12.5) {
                        copy(lines.map { $0.text }.joined(separator: "\n"), what: "Text")
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var codes: some View {
        let list: [LensInsightCode] = report.codes
        return LensInsightSection(icon: "qrcode.viewfinder", title: "Codes", trailing: "\(list.count)") {
            VStack(spacing: 8) {
                ForEach(list) { code in
                    LensInsightCodeRow(code: code,
                                       onOpen: { url in open(url) },
                                       onCopy: { copy(code.payload, what: "Code") })
                }
            }
        }
    }

    private var people: some View {
        let n: Int = report.faces
        return LensInsightSection(icon: "person.2", title: "People") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(n)")
                    .font(.system(size: 46, weight: .ultraLight))
                    .monospacedDigit()
                    .foregroundStyle(Color.chromeText)
                Text(n == 1 ? "face in view" : "faces in view")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(Color.chromeText2)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: actions

    private var actions: some View {
        HStack(spacing: 10) {
            LensInsightButton(icon: "doc.on.doc", title: "Copy all", enabled: phase == .ready) {
                copy(dossier(), what: "Dossier")
            }
            .frame(maxWidth: 140)
            LensInsightButton(icon: "sparkles", title: "Ask Rose", primary: true) { askRose() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func open(_ url: URL) {
        openURL(url)
    }

    private func copy(_ text: String, what: String) {
        UIPasteboard.general.string = text
        SoundFX.shared.play(.click)
        toast = "\(what) copied"
    }

    private func askRose() {
        toast = "Asking Rose..."
        onAsk("What is this? Explain it and tell me what I can do with it.", still ?? image)
    }

    private func askStep(_ step: String, summary: String) {
        let q: String = "About this photo (" + summary + "): help me with this: " + step
        toast = "Asking Rose..."
        onAsk(LensToolsImage.clip(q, max: 1200), still ?? image)
    }

    /// Everything on the page as plain text.
    private func dossier() -> String {
        var parts: [String] = ["ORBIT Lens insight"]
        if case .done(let t) = mind {
            parts.append(t.summary)
            if !t.actions.isEmpty {
                parts.append("Next: " + t.actions.joined(separator: "; "))
            }
        }
        if !report.labels.isEmpty {
            let l: [String] = report.labels.map { "\($0.name) \($0.percent)" }
            parts.append("Looks like: " + l.joined(separator: ", "))
        }
        if !report.lines.isEmpty {
            let t: [String] = report.lines.map { $0.text }
            parts.append("Text:\n" + t.joined(separator: "\n"))
        }
        if !report.codes.isEmpty {
            let c: [String] = report.codes.map { "\($0.kind): \($0.payload)" }
            parts.append("Codes:\n" + c.joined(separator: "\n"))
        }
        if report.faces > 0 {
            parts.append("Faces: \(report.faces)")
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: work

    @MainActor
    private func analyze() async {
        phase = .reading
        SoundFX.shared.play(.scan, volume: 0.6)
        let upright: UIImage = LensToolsImage.uprightImage(image)
        still = upright
        let r: LensInsightReport = await LensInsightVision.read(upright)
        let nothing: Bool = r.isEmpty
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
            report = r
            phase = nothing ? .empty : .ready
        }
        SoundFX.shared.play(nothing ? .click : .detect)
        guard !nothing, LensInsightMind.available else { return }
        withAnimation(.easeOut(duration: 0.3)) { mind = .thinking }
        SoundFX.shared.play(.think, volume: 0.45)
        let thought: LensInsightThought? = await LensInsightMind.think(r)
        withAnimation(.easeOut(duration: 0.35)) {
            if let t = thought {
                mind = .done(t)
            } else {
                mind = .failed
            }
        }
        if thought != nil { SoundFX.shared.play(.done, volume: 0.7) }
    }
}

// MARK: - What Vision found

struct LensInsightLabel: Identifiable, Equatable {
    let id: Int
    let name: String
    let confidence: Double

    var percent: String { "\(Int((confidence * 100).rounded()))%" }
}

/// Something ORBIT can open: a web link, a phone number (tel:) or an email address (mailto:).
struct LensInsightLink: Equatable {
    let url: URL
    let icon: String
    let label: String

    /// The first actionable thing in `text` (the same detectors Live Text uses). Any thread.
    static func find(_ text: String, isCode: Bool) -> LensInsightLink? {
        let item = LensTextItem(text: text, isCode: isCode)
        if let u = item.url {
            return LensInsightLink(url: u, icon: "safari", label: "Open link")
        }
        if let p = item.phone {
            let digits: String = p.filter { "0123456789+".contains($0) }
            if !digits.isEmpty, let u = URL(string: "tel:" + digits) {
                return LensInsightLink(url: u, icon: "phone", label: "Call " + p)
            }
        }
        if let e = item.email {
            let clean: String = e.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, let u = URL(string: "mailto:" + clean) {
                return LensInsightLink(url: u, icon: "envelope", label: "Email " + clean)
            }
        }
        return nil
    }
}

struct LensInsightLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let link: LensInsightLink?
}

struct LensInsightCode: Identifiable, Equatable {
    let id: Int
    let kind: String
    let payload: String
    let link: LensInsightLink?
}

struct LensInsightReport: Equatable {
    var labels: [LensInsightLabel] = []
    var lines: [LensInsightLine] = []
    var codes: [LensInsightCode] = []
    var faces: Int = 0
    /// The main subject (attention saliency), normalized Vision coordinates (origin bottom-left).
    var subject: CGRect? = nil

    var isEmpty: Bool { labels.isEmpty && lines.isEmpty && codes.isEmpty && faces == 0 }
}

private struct LensInsightTextHit {
    let text: String
    let box: CGRect
}

// MARK: - Vision (background queue, one request at a time so one failure can't sink the rest)

enum LensInsightVision {
    static func read(_ image: UIImage) async -> LensInsightReport {
        await withCheckedContinuation { (cont: CheckedContinuation<LensInsightReport, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: run(image))
            }
        }
    }

    static func run(_ image: UIImage) -> LensInsightReport {
        var out = LensInsightReport()
        guard let cg = LensToolsImage.upright(image) else { return out }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        out.labels = labels(handler)
        out.lines = lines(handler)
        out.codes = codes(handler)
        out.faces = faces(handler)
        out.subject = subject(handler)
        return out
    }

    /// Top 6 scene labels above 10%.
    private static func labels(_ handler: VNImageRequestHandler) -> [LensInsightLabel] {
        let request = VNClassifyImageRequest()
        guard (try? handler.perform([request])) != nil else { return [] }
        let all: [VNClassificationObservation] = (request.results ?? []).compactMap { $0 as? VNClassificationObservation }
        let strong: [VNClassificationObservation] = all
            .filter { $0.confidence > 0.1 }
            .sorted { $0.confidence > $1.confidence }
        var out: [LensInsightLabel] = []
        for (i, o) in strong.prefix(6).enumerated() {
            out.append(LensInsightLabel(id: i, name: pretty(o.identifier), confidence: Double(o.confidence)))
        }
        return out
    }

    /// Text lines in reading order (rows from the top, then left to right), at most 40.
    private static func lines(_ handler: VNImageRequestHandler) -> [LensInsightLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        guard (try? handler.perform([request])) != nil else { return [] }
        let obs: [VNRecognizedTextObservation] = (request.results ?? []).compactMap { $0 as? VNRecognizedTextObservation }
        var hits: [LensInsightTextHit] = []
        for o in obs {
            guard let best = o.topCandidates(1).first else { continue }
            let s: String = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, best.confidence >= 0.3 else { continue }
            hits.append(LensInsightTextHit(text: s, box: o.boundingBox))
        }
        let ordered: [LensInsightTextHit] = hits.sorted { (a: LensInsightTextHit, b: LensInsightTextHit) -> Bool in
            let dy: CGFloat = a.box.midY - b.box.midY
            if abs(dy) > 0.012 { return dy > 0 }
            return a.box.minX < b.box.minX
        }
        var out: [LensInsightLine] = []
        for (i, h) in ordered.prefix(40).enumerated() {
            out.append(LensInsightLine(id: i, text: h.text, link: LensInsightLink.find(h.text, isCode: false)))
        }
        return out
    }

    /// QR codes and barcodes, one row per distinct payload.
    private static func codes(_ handler: VNImageRequestHandler) -> [LensInsightCode] {
        let request = VNDetectBarcodesRequest()
        guard (try? handler.perform([request])) != nil else { return [] }
        let obs: [VNBarcodeObservation] = (request.results ?? []).compactMap { $0 as? VNBarcodeObservation }
        var seen = Set<String>()
        var out: [LensInsightCode] = []
        for o in obs {
            let raw: String = o.payloadStringValue ?? ""
            let p: String = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty, !seen.contains(p) else { continue }
            seen.insert(p)
            out.append(LensInsightCode(id: out.count, kind: kindName(o.symbology), payload: p,
                                       link: LensInsightLink.find(p, isCode: true)))
        }
        return out
    }

    private static func faces(_ handler: VNImageRequestHandler) -> Int {
        let request = VNDetectFaceRectanglesRequest()
        guard (try? handler.perform([request])) != nil else { return 0 }
        let obs: [VNFaceObservation] = (request.results ?? []).compactMap { $0 as? VNFaceObservation }
        return obs.count
    }

    /// Where the eye goes first. Skipped when it's basically the whole frame or a speck.
    private static func subject(_ handler: VNImageRequestHandler) -> CGRect? {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        guard (try? handler.perform([request])) != nil else { return nil }
        let obs: [VNSaliencyImageObservation] = (request.results ?? []).compactMap { $0 as? VNSaliencyImageObservation }
        var union: CGRect? = nil
        for s in obs {
            let objects: [VNRectangleObservation] = s.salientObjects ?? []
            for o in objects {
                let b: CGRect = o.boundingBox
                if let u = union {
                    union = u.union(b)
                } else {
                    union = b
                }
            }
        }
        guard let u = union else { return nil }
        let r: CGRect = u.intersection(LensGeo.unit)
        guard !r.isNull, r.width > 0.04, r.height > 0.04 else { return nil }
        guard r.width * r.height < 0.92 else { return nil }
        return r
    }

    /// "tennis_ball" -> "Tennis ball"
    static func pretty(_ identifier: String) -> String {
        let spaced: String = identifier.replacingOccurrences(of: "_", with: " ")
        guard let first = spaced.first else { return spaced }
        return String(first).uppercased() + String(spaced.dropFirst())
    }

    /// "VNBarcodeSymbologyEAN13" -> "EAN13"
    static func kindName(_ symbology: VNBarcodeSymbology) -> String {
        if symbology == .qr { return "QR" }
        let raw: String = symbology.rawValue
        let prefix: String = "VNBarcodeSymbology"
        let name: String = raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw
        return name.isEmpty ? "Code" : name
    }
}

// MARK: - ORBIT Insight (Apple's on-device Foundation Model)

struct LensInsightThought: Equatable {
    let summary: String
    let actions: [String]
}

/// Gate and glue for the on-device model. Available only on iOS 26+ iPhones with Apple Intelligence turned on and the
/// model downloaded; everything else hides the card.
enum LensInsightMind {
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return LensInsightBrain.ready
        }
        #endif
        return false
    }

    static func think(_ report: LensInsightReport) async -> LensInsightThought? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await LensInsightBrain.think(report)
        }
        #endif
        return nil
    }

    /// What Vision saw, kept small (the on-device model's context is about 4k tokens).
    static func prompt(_ r: LensInsightReport) -> String {
        var s: String = "One photo from the user's iPhone camera. On-device vision found:\n"
        if !r.labels.isEmpty {
            let l: [String] = r.labels.map { "\($0.name) (\($0.percent))" }
            s += "Scene labels: " + l.joined(separator: ", ") + "\n"
        }
        if !r.lines.isEmpty {
            let joined: String = r.lines.map { $0.text }.joined(separator: " | ")
            s += "Text in the photo: " + LensToolsImage.clip(joined, max: 700) + "\n"
        }
        if !r.codes.isEmpty {
            let c: [String] = r.codes.prefix(4).map { "\($0.kind): \($0.payload)" }
            s += "Codes: " + LensToolsImage.clip(c.joined(separator: " | "), max: 300) + "\n"
        }
        if r.faces > 0 {
            s += "Faces visible: \(r.faces)\n"
        }
        s += "\nReply in exactly this format and nothing else:\n"
        s += "SUMMARY: two or three short sentences on what the user is most likely looking at and what matters about it.\n"
        s += "1. a short, concrete next action\n2. a short, concrete next action\n3. a short, concrete next action"
        return s
    }

    /// "SUMMARY: ..." then numbered steps; any unlabeled lines before the steps count as the summary.
    static func parse(_ text: String) -> LensInsightThought? {
        let raw: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        var summary: [String] = []
        var actions: [String] = []
        let rows: [String] = raw.components(separatedBy: .newlines)
        for row in rows {
            let t: String = row.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if let s = step(t) {
                if actions.count < 3 { actions.append(s) }
                continue
            }
            var body: String = t.replacingOccurrences(of: "**", with: "")
            if body.uppercased().hasPrefix("SUMMARY:") {
                body = String(body.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            }
            if actions.isEmpty && !body.isEmpty { summary.append(body) }
        }
        let joined: String = summary.joined(separator: " ")
        guard !joined.isEmpty else { return nil }
        return LensInsightThought(summary: joined, actions: actions)
    }

    /// "1. Do this" / "2) Do that" / "- Do that" -> "Do this"; nil when the line isn't a step.
    private static func step(_ line: String) -> String? {
        let chars: [Character] = Array(line)
        guard chars.count > 2 else { return nil }
        var rest: String? = nil
        if chars[0].isNumber && (chars[1] == "." || chars[1] == ")") {
            rest = String(chars.dropFirst(2))
        } else if chars[0] == "-" || chars[0] == "•" || chars[0] == "*" {
            rest = String(chars.dropFirst(1))
        }
        guard let r = rest else { return nil }
        let clean: String = r.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : clean
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private enum LensInsightBrain {
    static var ready: Bool {
        SystemLanguageModel.default.availability == .available
    }

    static func think(_ report: LensInsightReport) async -> LensInsightThought? {
        let instructions: String = "You are ORBIT, the camera assistant in an iPhone app. You get what on-device vision "
            + "detected in one photo. Be brief and concrete. Only state what the detections support; when unsure, say "
            + "what it most likely is. No markdown."
        let session = LanguageModelSession(model: SystemLanguageModel.default, tools: [], instructions: instructions)
        let prompt: String = LensInsightMind.prompt(report)
        do {
            let response = try await session.respond(to: prompt)
            let text: String = response.content
            return LensInsightMind.parse(text)
        } catch {
            return nil
        }
    }
}
#endif

// MARK: - Photo marks

/// Ice corner brackets around the main subject, with a small SUBJECT tag. Fades in once.
private struct LensInsightSubject: View {
    let rect: CGRect
    let size: CGSize
    @State private var on = false

    var body: some View {
        let r: CGRect = LensInsightSubject.viewRect(rect, in: size)
        let tagX: CGFloat = min(max(r.minX + 34, 34), max(34, size.width - 34))
        let tagY: CGFloat = r.minY > 26 ? r.minY - 12 : min(r.minY + 14, max(14, size.height - 14))
        return ZStack {
            Canvas { ctx, _ in
                let style = StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                ctx.stroke(LensInsightSubject.brackets(r), with: .color(Color.chromeIce), style: style)
            }
            Text("SUBJECT")
                .font(.system(size: 8, weight: .medium))
                .tracking(1.2)
                .foregroundStyle(Color.chromeText)
                .padding(.horizontal, 7)
                .frame(height: 16)
                .chromeInsetCapsule(fill: 0.6)
                .position(x: tagX, y: tagY)
        }
        .frame(width: size.width, height: size.height)
        .opacity(on ? 1 : 0)
        .scaleEffect(on ? 1 : 1.04)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 0.45)) { on = true }
        }
    }

    static func viewRect(_ n: CGRect, in size: CGSize) -> CGRect {
        let x: CGFloat = n.minX * size.width
        let y: CGFloat = (1 - n.maxY) * size.height
        let w: CGFloat = n.width * size.width
        let h: CGFloat = n.height * size.height
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func brackets(_ r: CGRect) -> Path {
        let short: CGFloat = min(r.width, r.height)
        let k: CGFloat = max(8, min(26, short * 0.2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + k))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + k, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - k, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + k))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - k))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - k, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + k, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - k))
        return p
    }
}

/// A slow ice scan band while Vision reads the frame (one repeatForever offset, no per-frame redraw).
private struct LensInsightSweep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var down = false

    var body: some View {
        let band = LinearGradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.22),
                                           Color.white.opacity(0.5), Color.chromeIce.opacity(0.0)],
                                  startPoint: .top, endPoint: .bottom)
        return GeometryReader { g in
            let h: CGFloat = g.size.height
            ZStack(alignment: .top) {
                Color.black.opacity(0.25)
                band
                    .frame(height: 72)
                    .offset(y: down ? h - 36 : -36)
            }
            .frame(width: g.size.width, height: h, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) { down = true }
            }
        }
    }
}

/// Placeholder lines with a soft ice highlight gliding across while the model thinks.
private struct LensInsightShimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            LensInsightShimmerBar(fraction: 1.0, sweep: sweep)
            LensInsightShimmerBar(fraction: 0.9, sweep: sweep)
            LensInsightShimmerBar(fraction: 0.62, sweep: sweep)
            HStack(spacing: 8) {
                ChromeReticle(size: 16, running: !reduceMotion)
                Text("Thinking on device...")
                    .font(.system(size: 12, weight: .light))
                    .foregroundStyle(Color.chromeText2)
            }
            .padding(.top, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ORBIT is thinking on device")
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { sweep = true }
            }
        }
    }
}

private struct LensInsightShimmerBar: View {
    let fraction: CGFloat
    let sweep: Bool

    var body: some View {
        let glint = LinearGradient(colors: [Color.white.opacity(0.0), Color.chromeIce.opacity(0.35),
                                            Color.white.opacity(0.0)],
                                   startPoint: .leading, endPoint: .trailing)
        return GeometryReader { g in
            let w: CGFloat = max(1, g.size.width * fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                glint
                    .frame(width: w * 0.5)
                    .offset(x: sweep ? w : -w * 0.5)
            }
            .frame(width: w, height: 10)
            .clipShape(Capsule())
        }
        .frame(height: 10)
    }
}

// MARK: - Rows

private struct LensInsightLabelRow: View {
    let label: LensInsightLabel

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(label.name)
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(label.percent)
                    .font(.system(size: 12, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(Color.chromeText2)
            }
            ChromeProgress(value: label.confidence, height: 2, running: false)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .chromeInset(radius: 14, fill: 0.35)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label.name), \(label.percent)")
    }
}

private struct LensInsightTextRow: View {
    let line: LensInsightLine
    let onOpen: (URL) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(line.text)
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(Color.chromeText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let link = line.link {
                LensInsightIconButton(icon: link.icon, label: link.label) { onOpen(link.url) }
            }
        }
        .frame(minHeight: 28)
    }
}

private struct LensInsightCodeRow: View {
    let code: LensInsightCode
    let onOpen: (URL) -> Void
    let onCopy: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                ChromeChip(text: code.kind)
                if let link = code.link {
                    Button {
                        Haptics.tap()
                        onOpen(link.url)
                    } label: {
                        Text(code.payload)
                            .font(.system(size: 14, weight: .light, design: .monospaced))
                            .underline()
                            .foregroundStyle(Color.chromeIce)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(link.label)
                } else {
                    Text(code.payload)
                        .font(.system(size: 14, weight: .light, design: .monospaced))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let link = code.link {
                LensInsightIconButton(icon: link.icon, label: link.label) { onOpen(link.url) }
            }
            LensInsightIconButton(icon: "doc.on.doc", label: "Copy code") { onCopy() }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .chromeInset(radius: 16, fill: 0.35)
    }
}

private struct LensInsightStep: View {
    let number: Int
    let text: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Text("\(number)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.chromeIce)
                    .frame(width: 22, height: 22)
                    .chromeInsetCircle(fill: 0.45)
                Text(text)
                    .font(.system(size: 14.5, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.chromeText3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .chromeInset(radius: 14, fill: 0.3)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(text)
        .accessibilityHint("Asks Rose to help with this.")
    }
}

// MARK: - Chrome pieces

private struct LensInsightSection<Content: View>: View {
    let icon: String
    let title: String
    let trailing: String?
    let content: Content

    init(icon: String, title: String, trailing: String? = nil, @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.title = title
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                    .accessibilityHidden(true)
                ChromeCaps(title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 11, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(Color.chromeText3)
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 22)
    }
}

private struct LensInsightTopBar: View {
    let title: String
    let status: String?
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ChromeCircleButton(icon: "xmark", label: "Close", action: onClose)
            VStack(alignment: .leading, spacing: 3) {
                ChromeCaps("ORBIT Lens")
                Text(title.uppercased())
                    .font(.system(size: 15, weight: .light))
                    .tracking(2.6)
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let status {
                ChromeChip(text: status, dot: Color.chromeIce)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

private struct LensInsightIconButton: View {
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

private struct LensInsightButton: View {
    let icon: String
    let title: String
    var primary = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(primary ? Color.chromeIce : Color.chromeText)
                Text(title)
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .chromeGlassCapsule()
            .overlay {
                if primary {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.chromeIce.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ChromePress())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
    }
}

/// Working / empty card in the obsidian glass.
private struct LensInsightNote: View {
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
        .frame(maxWidth: .infinity)
        .chromeGlass(radius: 24)
        .accessibilityElement(children: .combine)
    }
}
