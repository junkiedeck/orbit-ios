import SwiftUI
import UIKit
import Vision
import VisionKit

// ORBIT LENS: Docs. Apple's document camera (its own camera, edge detection, multi-page) scans documents, receipts
// and business cards; Vision reads every page on device; the pages and text show in holo glass, ready to send to
// Rose (summary + key facts), copy, or save to Rose's memory. Cancel in the camera closes the tool.

struct LensDocsTool: View {
    let onClose: () -> Void
    let onAsk: LensAsk

    init(onClose: @escaping () -> Void, onAsk: @escaping LensAsk) {
        self.onClose = onClose
        self.onAsk = onAsk
    }

    private enum Phase: Equatable {
        case scanning
        case reading
        case done
        case failed(String)
    }

    @State private var phase: Phase = .scanning
    @State private var pages: [UIImage] = []
    @State private var texts: [String] = []
    @State private var reading = 0
    @State private var selected = 0
    @State private var toast: String? = nil

    var body: some View {
        ZStack {
            if phase == .scanning && VNDocumentCameraViewController.isSupported {
                LensDocsCamera(onScan: { images in receive(images) },
                               onCancel: { onClose() },
                               onFail: { why in fail(why) })
                    .ignoresSafeArea()
            } else {
                HoloBackground(tint: .holoBlue, beam: false)
                VStack(spacing: 0) {
                    LensChromeBar(title: "Docs", hint: hint, badge: badge, blur: true, onClose: onClose)
                    content
                }
            }
        }
        .lensToolToast($toast)
    }

    private var hint: String {
        switch phase {
        case .scanning: return "The document scanner isn't supported on this device."
        case .reading: return "Reading page \(reading) of \(pages.count) on device..."
        case .done:
            let words: Int = fullText.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
            let pageWord: String = pages.count == 1 ? "page" : "pages"
            return "\(pages.count) \(pageWord) · \(words) words read on device"
        case .failed: return "The scan didn't work."
        }
    }

    private var badge: String? {
        switch phase {
        case .reading: return "Reading"
        case .done: return fullText.isEmpty ? "No text" : "Ready"
        default: return nil
        }
    }

    // MARK: content

    @ViewBuilder private var content: some View {
        switch phase {
        case .scanning:
            Spacer(minLength: 0)
            LensChromeStatus(icon: "doc.viewfinder", title: "Scanner unavailable",
                             message: "Apple's document camera isn't available on this device.", tint: .holoMagenta)
            Spacer(minLength: 0)
        case .failed(let why):
            Spacer(minLength: 0)
            LensChromeStatus(icon: "exclamationmark.triangle", title: "Scan failed", message: why, tint: .holoMagenta)
            Spacer(minLength: 0)
            LensChromeAction(icon: "doc.viewfinder", title: "Scan again", tint: .holoBlue) { rescan() }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        case .reading, .done:
            pageStrip
                .padding(.top, 12)
            textPanel
                .padding(.horizontal, 14)
                .padding(.top, 12)
            if phase == .done {
                actions
            } else {
                Spacer(minLength: 0).frame(height: 90)
            }
        }
    }

    private var pageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(pages.enumerated()), id: \.offset) { pair in
                    let i: Int = pair.offset
                    let on: Bool = i == selected
                    Button {
                        Haptics.select()
                        selected = i
                    } label: {
                        Image(uiImage: pair.element)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 132)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(on ? AnyShapeStyle(Color.holoIce) : AnyShapeStyle(Holo.rim),
                                              lineWidth: on ? 1.6 : 0.8))
                            .shadow(color: (on ? Color.holoBlue : Color.holoViolet).opacity(on ? 0.8 : 0.3),
                                    radius: on ? 12 : 6)
                            .overlay(alignment: .bottomTrailing) {
                                Text("\(i + 1)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.white)
                                    .padding(5)
                                    .background(Circle().fill(Color.holoNight.opacity(0.85)))
                                    .padding(6)
                            }
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel("Page \(i + 1)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(height: 150)
    }

    private var textPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HoloLabel(pages.count > 1 ? "Text · page \(selected + 1)" : "Text", tint: .holoIce)
                Spacer()
                if phase == .reading {
                    ProgressView()
                        .tint(Color.holoLilac)
                        .scaleEffect(0.8)
                }
            }
            ScrollView {
                Text(pageText)
                    .font(.system(size: 15))
                    .foregroundStyle(pageTextIsPlaceholder ? Color.white.opacity(0.55) : Color.white)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .holoGlass(24, tint: .holoBlue)
    }

    private var pageTextIsPlaceholder: Bool {
        guard selected < texts.count else { return true }
        return texts[selected].isEmpty
    }

    private var pageText: String {
        guard selected < texts.count else { return "Reading..." }
        let t: String = texts[selected]
        if !t.isEmpty { return t }
        if phase == .reading && selected >= reading - 1 { return "Reading..." }
        return "No text found on this page. Rose can still look at the image."
    }

    private var actions: some View {
        HStack(alignment: .top, spacing: 18) {
            HoloOrbButton(icon: "doc.viewfinder", label: "Rescan", tint: .holoBlue) { rescan() }
            HoloOrbButton(icon: "doc.on.doc", label: "Copy", tint: .holoBlue) { copyText() }
            HoloOrbButton(icon: "tray.and.arrow.down.fill", label: "Save", tint: .holoViolet) { saveToRose() }
            HoloOrbButton(icon: "sparkles", label: "Ask Rose", tint: .holoMagenta, size: 62, active: true) { askRose() }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .holoGlass(30, tint: .holoViolet)
        .padding(.vertical, 14)
    }

    /// Every page's text, with page markers when there's more than one.
    private var fullText: String {
        var parts: [String] = []
        for (i, t) in texts.enumerated() where !t.isEmpty {
            parts.append(texts.count > 1 ? "[Page \(i + 1)]\n\(t)" : t)
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: flow

    private func receive(_ images: [UIImage]) {
        guard !images.isEmpty else {
            onClose()
            return
        }
        SoundFX.shared.play(.capture)
        pages = images
        texts = Array(repeating: "", count: images.count)
        selected = 0
        reading = 1
        phase = .reading
        Task { @MainActor in
            await readAll(images)
        }
    }

    @MainActor
    private func readAll(_ images: [UIImage]) async {
        for (i, img) in images.enumerated() {
            reading = i + 1
            let text: String = await LensDocsOCR.read(img)
            guard i < texts.count, pages.count == images.count else { return }   // rescanned meanwhile
            texts[i] = text
        }
        phase = .done
        SoundFX.shared.play(fullText.isEmpty ? .error : .done)
    }

    private func fail(_ why: String) {
        phase = .failed(why)
        SoundFX.shared.play(.error)
    }

    private func rescan() {
        pages = []
        texts = []
        selected = 0
        reading = 0
        phase = .scanning
    }

    private func copyText() {
        let t: String = fullText
        guard !t.isEmpty else {
            toast = "No text to copy."
            return
        }
        UIPasteboard.general.string = t
        SoundFX.shared.play(.click)
        toast = "Text copied"
    }

    private func saveToRose() {
        let t: String = fullText
        guard !t.isEmpty else {
            toast = "No text to save."
            return
        }
        toast = "Saving to Rose..."
        Task { @MainActor in
            do {
                _ = try await OrbitOS.capture(kind: "text", text: t)
                SoundFX.shared.play(.done)
                toast = "Saved to Rose"
            } catch {
                SoundFX.shared.play(.error)
                toast = OrbitOS.explain(error)
            }
        }
    }

    private func askRose() {
        let excerpt: String = LensToolsImage.clip(fullText, max: 4000)
        let question: String = "Summarize this document and pull out names, numbers, dates and next steps:\n\n" + excerpt
        toast = "Asking Rose..."
        onAsk(question, pages.first)
    }
}

// MARK: - Apple's document camera

private struct LensDocsCamera: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    let onCancel: () -> Void
    let onFail: (String) -> Void

    func makeCoordinator() -> LensDocsCameraLink { LensDocsCameraLink() }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        let link = context.coordinator
        link.onScan = onScan
        link.onCancel = onCancel
        link.onFail = onFail
        vc.delegate = link
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {
        let link = context.coordinator
        link.onScan = onScan
        link.onCancel = onCancel
        link.onFail = onFail
    }
}

final class LensDocsCameraLink: NSObject, VNDocumentCameraViewControllerDelegate {
    var onScan: ([UIImage]) -> Void = { _ in }
    var onCancel: () -> Void = {}
    var onFail: (String) -> Void = { _ in }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                      didFinishWith scan: VNDocumentCameraScan) {
        var images: [UIImage] = []
        let count: Int = scan.pageCount
        for i in 0..<count {
            images.append(scan.imageOfPage(at: i))
        }
        onScan(images)
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        onCancel()
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        onFail("The document camera failed: \(error.localizedDescription)")
    }
}

// MARK: - Vision text recognition (background queue)

enum LensDocsOCR {
    static func read(_ image: UIImage) async -> String {
        await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: recognize(image))
            }
        }
    }

    private static func recognize(_ image: UIImage) -> String {
        guard let cg = LensToolsImage.upright(image) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let observations: [VNRecognizedTextObservation] = request.results ?? []
        let lines: [String] = observations.compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }
}
