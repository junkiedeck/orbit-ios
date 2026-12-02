import CoreML
import SwiftUI
import UIKit
import Vision

// ORBIT LENS: Count (2026-11-29). Counts things in a frozen frame, fully on device: the bundled YOLOv3-tiny (the same
// model and COCO labels the Objects tool uses) through VNCoreMLRequest at confidence >= 0.35, duplicate boxes of one
// object folded together. Thin ice corner brackets with numbered glass tags over the photo, a tally with per-class
// toggles that light that class up, and the total, big and thin. Rose counts whatever YOLO doesn't know.

struct LensCountTool: View {
    let image: UIImage
    let onClose: () -> Void
    let onAsk: LensAsk

    init(image: UIImage, onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.image = image
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case counting
        case ready
        case empty
        case noModel
    }

    @State private var phase: Phase = .counting
    @State private var still: UIImage? = nil
    @State private var items: [LensCountItem] = []
    @State private var focus: Set<String> = []
    @State private var toast: String? = nil

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                LensCountTopBar(title: "Count", status: status, onClose: onClose)
                GeometryReader { g in
                    let width: CGFloat = max(1, g.size.width - 32)
                    let maxH: CGFloat = min(460, max(240, g.size.height * 0.6))
                    let fitted: CGSize = LensCountTool.fit(still ?? image, width: width, maxHeight: maxH)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            photo(fitted)
                            panel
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
        .task { await count() }
    }

    private var status: String? {
        switch phase {
        case .counting: return "Counting"
        case .ready: return "\(items.count) found"
        case .empty: return "None"
        case .noModel: return "No model"
        }
    }

    // MARK: photo with the marks

    private func photo(_ size: CGSize) -> some View {
        let shown: UIImage = still ?? image
        let marks: [LensCountItem] = items
        let lit: Set<String> = focus
        let counting: Bool = phase == .counting
        let label: String = counting ? "The frozen frame, being counted" : "The frozen frame, \(marks.count) items marked"
        return ZStack {
            Image(uiImage: shown)
                .resizable()
                .frame(width: size.width, height: size.height)
            LensCountMarks(items: marks, focus: lit, size: size)
            if counting {
                LensCountSweep()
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

    // MARK: panel

    @ViewBuilder
    private var panel: some View {
        switch phase {
        case .counting:
            LensCountNote(icon: "number", title: "Counting",
                          message: "Finding and numbering everything ORBIT recognises, on device...", working: true)
        case .noModel:
            LensCountNote(icon: "exclamationmark.triangle", title: "Model unavailable",
                          message: "ORBIT's counting model didn't load on this iPhone. Rose can count it for you.")
        case .empty:
            LensCountNote(icon: "square.dashed", title: "Nothing found",
                          message: "ORBIT's on-device model knows 80 everyday things: people, bottles, cups, chairs, "
                              + "phones, cars, pets and more. Rose can count anything else.")
        case .ready:
            tally
        }
    }

    private var tally: some View {
        let groups: [LensCountGroup] = LensCountGroup.make(items)
        let picked: [LensCountItem] = items.filter { focus.contains($0.label) }
        let total: Int = focus.isEmpty ? items.count : picked.count
        let columns: [GridItem] = [GridItem(.adaptive(minimum: 112), spacing: 8)]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    ChromeCaps(focus.isEmpty ? "Total" : "Highlighted")
                    Text("\(total)")
                        .font(.system(size: 68, weight: .ultraLight))
                        .monospacedDigit()
                        .foregroundStyle(Color.chromeText)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    ChromeCaps("Kinds")
                    Text("\(groups.count)")
                        .font(.system(size: 30, weight: .thin))
                        .monospacedDigit()
                        .foregroundStyle(Color.chromeText2)
                }
                .padding(.bottom, 10)
            }
            .accessibilityElement(children: .combine)

            Text(LensCountGroup.line(groups))
                .font(.system(size: 13.5, weight: .light))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(groups) { gr in
                    LensCountChip(group: gr, picked: focus.contains(gr.label)) { toggle(gr.label) }
                }
            }

            HStack(spacing: 8) {
                Text("On device · YOLOv3-tiny · 80 everyday classes")
                    .font(.system(size: 11, weight: .light))
                    .foregroundStyle(Color.chromeText3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if !focus.isEmpty {
                    ChromePill(title: "Show all", trailing: "arrow.counterclockwise", height: 30, fontSize: 12.5) {
                        withAnimation(.easeOut(duration: 0.2)) { focus = [] }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 24)
    }

    // MARK: actions

    private var actions: some View {
        HStack(spacing: 10) {
            LensCountButton(icon: "doc.on.doc", title: "Copy", enabled: phase == .ready) { copy() }
                .frame(maxWidth: 124)
            LensCountButton(icon: "sparkles", title: "Ask Rose to count", primary: true) { ask() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func toggle(_ label: String) {
        Haptics.select()
        withAnimation(.easeOut(duration: 0.2)) {
            if focus.contains(label) {
                focus.remove(label)
            } else {
                focus.insert(label)
            }
        }
    }

    private func copy() {
        let groups: [LensCountGroup] = LensCountGroup.make(items)
        let text: String = "Counted with ORBIT Lens: \(items.count) items. " + LensCountGroup.line(groups)
        UIPasteboard.general.string = text
        SoundFX.shared.play(.click)
        toast = "Tally copied"
    }

    private func ask() {
        toast = "Asking Rose..."
        onAsk("Count every distinct item in this photo and list them with quantities.", still ?? image)
    }

    // MARK: work

    @MainActor
    private func count() async {
        phase = .counting
        SoundFX.shared.play(.scan, volume: 0.6)
        let upright: UIImage = LensToolsImage.uprightImage(image)
        still = upright
        let result: LensCountResult = await LensCountEngine.run(upright)
        guard result.modelLoaded else {
            phase = .noModel
            SoundFX.shared.play(.error)
            return
        }
        let found: [LensCountItem] = result.items
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            items = found
            phase = found.isEmpty ? .empty : .ready
        }
        SoundFX.shared.play(found.isEmpty ? .click : .detect)
    }
}

// MARK: - Results

struct LensCountItem: Identifiable, Equatable {
    let id: Int
    let number: Int
    let label: String
    let confidence: Double
    /// Normalized Vision coordinates (origin bottom-left) in the upright image.
    let rect: CGRect

    /// The model's COCO names, with the three squashed ones spaced out for display.
    static func pretty(_ label: String) -> String {
        switch label {
        case "diningtable": return "dining table"
        case "tvmonitor": return "tv monitor"
        case "pottedplant": return "potted plant"
        default: return label
        }
    }
}

struct LensCountGroup: Identifiable, Equatable {
    let label: String
    let count: Int

    var id: String { label }

    /// One group per class, most first (ties alphabetical).
    static func make(_ items: [LensCountItem]) -> [LensCountGroup] {
        var counts: [String: Int] = [:]
        for item in items {
            counts[item.label, default: 0] += 1
        }
        var groups: [LensCountGroup] = []
        for (label, n) in counts {
            groups.append(LensCountGroup(label: label, count: n))
        }
        return groups.sorted { (a: LensCountGroup, b: LensCountGroup) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a.label < b.label
        }
    }

    /// "3 bottle · 2 cup · 1 person"
    static func line(_ groups: [LensCountGroup]) -> String {
        let parts: [String] = groups.map { "\($0.count) \(LensCountItem.pretty($0.label))" }
        return parts.joined(separator: " · ")
    }
}

struct LensCountResult {
    let items: [LensCountItem]
    let modelLoaded: Bool
}

private struct LensCountRaw {
    let label: String
    let conf: Double
    let rect: CGRect
}

// MARK: - Detection (background queue)

enum LensCountEngine {
    static let minConfidence: Double = 0.35

    /// The bundled YOLO, loaded once on first use (the same file and setup LensAnalyzer uses).
    private static let model: VNCoreMLModel? = {
        guard let url = Bundle.main.url(forResource: "YOLOv3TinyInt8LUT", withExtension: "mlmodelc") else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: cfg) else { return nil }
        return try? VNCoreMLModel(for: ml)
    }()

    static func run(_ image: UIImage) async -> LensCountResult {
        await withCheckedContinuation { (cont: CheckedContinuation<LensCountResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: detect(image))
            }
        }
    }

    static func detect(_ image: UIImage) -> LensCountResult {
        guard let m = model else { return LensCountResult(items: [], modelLoaded: false) }
        guard let cg = LensToolsImage.upright(image) else { return LensCountResult(items: [], modelLoaded: true) }
        let request = VNCoreMLRequest(model: m)
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return LensCountResult(items: [], modelLoaded: true)
        }
        let observations: [VNRecognizedObjectObservation] = (request.results ?? []).compactMap {
            $0 as? VNRecognizedObjectObservation
        }
        var raw: [LensCountRaw] = []
        for o in observations {
            guard let top = o.labels.first else { continue }
            let c: Double = Double(top.confidence)
            guard c >= minConfidence else { continue }
            let r: CGRect = o.boundingBox.intersection(LensGeo.unit)
            guard !r.isNull, r.width > 0.002, r.height > 0.002 else { continue }
            raw.append(LensCountRaw(label: top.identifier, conf: c, rect: r))
        }
        let ordered: [LensCountRaw] = readingOrder(fold(raw))
        var items: [LensCountItem] = []
        for (i, d) in ordered.enumerated() {
            items.append(LensCountItem(id: i, number: i + 1, label: d.label, confidence: d.conf, rect: d.rect))
        }
        return LensCountResult(items: items, modelLoaded: true)
    }

    /// Strongest first; a weaker box that covers a kept one this much is the same object (any class at 0.72 IoU, the
    /// same class at 0.5), so one cup isn't counted as a cup and a bowl.
    private static func fold(_ raw: [LensCountRaw]) -> [LensCountRaw] {
        let strongest: [LensCountRaw] = raw.sorted { $0.conf > $1.conf }
        var kept: [LensCountRaw] = []
        for d in strongest {
            var duplicate = false
            for k in kept {
                let overlap: Double = LensGeo.iou(k.rect, d.rect)
                let sameLabel: Bool = k.label == d.label
                if overlap > 0.72 || (sameLabel && overlap > 0.5) {
                    duplicate = true
                    break
                }
            }
            if !duplicate { kept.append(d) }
        }
        return kept
    }

    /// Numbering order: rows from the top (Vision's y grows upward), left to right inside a row.
    private static func readingOrder(_ list: [LensCountRaw]) -> [LensCountRaw] {
        let byTop: [LensCountRaw] = list.sorted { $0.rect.midY > $1.rect.midY }
        var rows: [[LensCountRaw]] = []
        for d in byTop {
            if var last = rows.last, let anchor = last.first {
                let smaller: CGFloat = min(anchor.rect.height, d.rect.height)
                let tolerance: CGFloat = max(0.04, smaller * 0.5)
                if abs(anchor.rect.midY - d.rect.midY) <= tolerance {
                    last.append(d)
                    rows[rows.count - 1] = last
                    continue
                }
            }
            rows.append([d])
        }
        var out: [LensCountRaw] = []
        for row in rows {
            let sorted: [LensCountRaw] = row.sorted { $0.rect.minX < $1.rect.minX }
            out.append(contentsOf: sorted)
        }
        return out
    }
}

// MARK: - The marks: corner brackets (one Canvas) and numbered glass tags

private struct LensCountMarks: View {
    let items: [LensCountItem]
    let focus: Set<String>
    let size: CGSize

    var body: some View {
        let list: [LensCountItem] = items
        let lit: Set<String> = focus
        let box: CGSize = size
        return ZStack {
            Canvas { ctx, sz in
                LensCountMarks.draw(&ctx, size: sz, items: list, focus: lit)
            }
            ForEach(list) { item in
                LensCountTag(number: item.number, lit: lit.isEmpty || lit.contains(item.label))
                    .position(LensCountMarks.tagPoint(item.rect, in: box))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Normalized Vision rect (origin bottom-left) to view points (origin top-left).
    static func viewRect(_ n: CGRect, in size: CGSize) -> CGRect {
        let x: CGFloat = n.minX * size.width
        let y: CGFloat = (1 - n.maxY) * size.height
        let w: CGFloat = n.width * size.width
        let h: CGFloat = n.height * size.height
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The tag sits inside the top-left bracket; on a small box, just above it. Always on the photo.
    static func tagPoint(_ n: CGRect, in size: CGSize) -> CGPoint {
        let r: CGRect = viewRect(n, in: size)
        var x: CGFloat = r.minX + 13
        var y: CGFloat = r.minY + 13
        if r.width < 36 || r.height < 36 {
            x = r.minX + 4
            y = r.minY - 11
        }
        let cx: CGFloat = min(max(x, 12), max(12, size.width - 12))
        let cy: CGFloat = min(max(y, 12), max(12, size.height - 12))
        return CGPoint(x: cx, y: cy)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, items: [LensCountItem], focus: Set<String>) {
        for item in items {
            let r: CGRect = viewRect(item.rect, in: size)
            let picked: Bool = focus.contains(item.label)
            let lit: Bool = focus.isEmpty || picked
            if picked {
                let wash = Path(roundedRect: r, cornerRadius: 6)
                ctx.fill(wash, with: .color(Color.chromeIce.opacity(0.12)))
            }
            let color: Color = lit ? Color.chromeIce : Color.white.opacity(0.22)
            let width: CGFloat = picked ? 1.8 : 1.1
            let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            ctx.stroke(brackets(r), with: .color(color), style: style)
        }
    }

    /// Four corner brackets, each arm about a fifth of the box's short side.
    static func brackets(_ r: CGRect) -> Path {
        let short: CGFloat = min(r.width, r.height)
        let k: CGFloat = max(5, min(18, short * 0.22))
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

private struct LensCountTag: View {
    let number: Int
    let lit: Bool

    var body: some View {
        Text("\(number)")
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(lit ? Color.chromeText : Color.chromeText3)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .chromeInsetCapsule(fill: lit ? 0.62 : 0.4)
    }
}

/// A slow ice scan band over the photo while the model runs (one repeatForever offset, no per-frame redraw).
private struct LensCountSweep: View {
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

// MARK: - Chrome pieces

private struct LensCountTopBar: View {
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

private struct LensCountChip: View {
    let group: LensCountGroup
    let picked: Bool
    let action: () -> Void

    var body: some View {
        let name: String = LensCountItem.pretty(group.label)
        let traits: AccessibilityTraits = picked ? .isSelected : []
        return Button(action: action) {
            HStack(spacing: 7) {
                Text(name)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(picked ? Color.chromeIce : Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                Text("\(group.count)")
                    .font(.system(size: 13.5, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(picked ? Color.chromeIce : Color.chromeText2)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .chromeInsetCapsule(fill: picked ? 0.2 : 0.45)
            .overlay {
                if picked {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.chromeIce.opacity(0.8), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("\(name), \(group.count)")
        .accessibilityHint(picked ? "Highlighted. Double-tap to stop highlighting." : "Double-tap to highlight these in the photo.")
        .accessibilityAddTraits(traits)
    }
}

private struct LensCountButton: View {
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

/// Working / empty / error card in the obsidian glass.
private struct LensCountNote: View {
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
