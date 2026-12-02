import AVFoundation
import SwiftUI
import UIKit
import Vision
import VisionKit

// ORBIT LENS: Live Text + codes. Apple's DataScannerViewController (its own camera) highlights text, phone numbers,
// links, emails and QR/barcodes live; tapping one opens a holo glass sheet of actions (copy, call, open, email,
// ask Rose, translate, save to Rose).

struct LensTextTool: View {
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

    @Environment(\.openURL) private var openURL
    @State private var phase: Phase = .checking
    @State private var active = false
    @State private var found = 0
    @State private var picked: LensTextItem? = nil
    @State private var toast: String? = nil

    var body: some View {
        ZStack {
            Color.holoVoid.ignoresSafeArea()

            switch phase {
            case .ready:
                LensTextScanner(active: active,
                                onTap: { item in pick(item) },
                                onCount: { n in if n != found { found = n } },
                                onFail: { why in fail(why) })
                    .ignoresSafeArea()
            case .checking:
                LensChromeStatus(icon: "text.viewfinder", title: "Starting Live Text",
                                 message: "Waking Apple's on-device text scanner...", tint: .holoBlue, working: true)
            case .unavailable(let why):
                LensChromeStatus(icon: "exclamationmark.triangle", title: "Live Text unavailable",
                                 message: why, tint: .holoMagenta)
            }

            // a soft top shade so the glass bar reads over bright scenes
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.holoVoid.opacity(0.75), Color.holoVoid.opacity(0.0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 170)
                Spacer(minLength: 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                LensChromeBar(title: "Live Text",
                              hint: "Tap any highlighted text, number, link or code.",
                              badge: found > 0 ? "\(found) found" : nil,
                              onClose: close)
                Spacer(minLength: 0)
            }

            if let item = picked {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { dismissSheet() }
                    .transition(.opacity)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    sheet(item)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: picked)
        .lensToolToast($toast)
        .onAppear { check() }
        .onDisappear { active = false }
    }

    // MARK: sheet

    private func sheet(_ item: LensTextItem) -> some View {
        let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                HoloLabel(item.isCode ? "Code" : "Text", tint: .holoIce)
                Spacer()
                Button {
                    Haptics.tap()
                    dismissSheet()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Hide actions")
            }
            Text(item.text)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.white)
                .lineLimit(7)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            LazyVGrid(columns: columns, spacing: 12) {
                HoloOrbButton(icon: "doc.on.doc", label: "Copy", tint: .holoBlue, size: 52) { copy(item) }
                if let phone = item.phone {
                    HoloOrbButton(icon: "phone.fill", label: "Call", tint: .holoBlue, size: 52) { call(phone) }
                }
                if let url = item.url {
                    HoloOrbButton(icon: "safari", label: "Open", tint: .holoBlue, size: 52) { open(url) }
                }
                if let email = item.email {
                    HoloOrbButton(icon: "envelope.fill", label: "Email", tint: .holoBlue, size: 52) { mail(email) }
                }
                HoloOrbButton(icon: "sparkles", label: "Ask Rose", tint: .holoMagenta, size: 52, active: true) {
                    ask("Explain this: " + item.text)
                }
                HoloOrbButton(icon: "character.bubble", label: "Translate", tint: .holoViolet, size: 52) {
                    ask("Translate to English and explain: " + item.text)
                }
                HoloOrbButton(icon: "tray.and.arrow.down.fill", label: "Save", tint: .holoViolet, size: 52) {
                    save(item.text)
                }
            }
        }
        .padding(18)
        .holoGlass(28, tint: .holoViolet, blur: true)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    // MARK: actions

    private func pick(_ item: LensTextItem) {
        Haptics.select()
        SoundFX.shared.play(.lock, volume: 0.7)
        picked = item
    }

    private func dismissSheet() {
        picked = nil
    }

    private func copy(_ item: LensTextItem) {
        UIPasteboard.general.string = item.text
        SoundFX.shared.play(.click)
        toast = "Copied"
    }

    private func call(_ phone: String) {
        let digits: String = phone.filter { "0123456789+".contains($0) }
        guard !digits.isEmpty, let url = URL(string: "tel:" + digits) else {
            toast = "That number can't be dialled."
            return
        }
        openURL(url)
    }

    private func open(_ url: URL) {
        openURL(url)
    }

    private func mail(_ email: String) {
        let clean: String = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "mailto:" + clean) else {
            toast = "That address can't be opened."
            return
        }
        openURL(url)
    }

    private func ask(_ question: String) {
        let q: String = LensToolsImage.clip(question, max: 1800)
        toast = "Asking Rose..."
        onAsk(q, nil)
    }

    private func save(_ text: String) {
        toast = "Saving to Rose..."
        Task { @MainActor in
            do {
                _ = try await OrbitOS.capture(kind: "text", text: text)
                SoundFX.shared.play(.done)
                toast = "Saved to Rose"
            } catch {
                SoundFX.shared.play(.error)
                toast = OrbitOS.explain(error)
            }
        }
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

    // MARK: availability (honest about why it can't run)

    private func check() {
        guard DataScannerViewController.isSupported else {
            phase = .unavailable("This iPhone can't run Apple's Live Text scanner (it needs an A12 Bionic or newer).")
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
                    phase = .unavailable("ORBIT needs the camera for Live Text. Allow it in Settings > ORBIT > Camera.")
                }
            }
        case .denied, .restricted:
            phase = .unavailable("ORBIT doesn't have camera access. Turn it on in Settings > ORBIT > Camera.")
        default:
            phase = .unavailable("The scanner isn't available right now. Screen Time or another app may be holding the camera.")
        }
    }
}

// MARK: - A tapped item and what it looks like (phone, link, email)

struct LensTextItem: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isCode: Bool
    let phone: String?
    let url: URL?
    let email: String?

    init?(_ item: RecognizedItem) {
        switch item {
        case .text(let t):
            let s: String = t.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return nil }
            self.init(text: s, isCode: false)
        case .barcode(let b):
            guard let payload = b.payloadStringValue, !payload.isEmpty else { return nil }
            self.init(text: payload, isCode: true)
        @unknown default:
            return nil
        }
    }

    init(text: String, isCode: Bool) {
        self.text = text
        self.isCode = isCode
        var phone: String? = nil
        var url: URL? = nil
        var email: String? = nil

        let lower: String = text.lowercased()
        if lower.hasPrefix("tel:") {
            phone = String(text.dropFirst(4))
        } else if lower.hasPrefix("mailto:") {
            let rest: String = String(text.dropFirst(7))
            email = rest.components(separatedBy: "?").first ?? rest
        }

        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber]
        if let detector = try? NSDataDetector(types: types.rawValue) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            let matches: [NSTextCheckingResult] = detector.matches(in: text, options: [], range: range)
            for m in matches {
                if m.resultType == .phoneNumber, phone == nil, let p = m.phoneNumber {
                    phone = p
                }
                if m.resultType == .link, let u = m.url {
                    let scheme: String = (u.scheme ?? "").lowercased()
                    if scheme == "mailto" {
                        if email == nil {
                            let raw: String = String(u.absoluteString.dropFirst(7))
                            email = raw.components(separatedBy: "?").first ?? raw
                        }
                    } else if scheme == "http" || scheme == "https" {
                        if url == nil { url = u }
                    }
                }
            }
        }
        self.phone = phone
        self.url = url
        self.email = email
    }
}

// MARK: - Apple's scanner

private struct LensTextScanner: UIViewControllerRepresentable {
    let active: Bool
    let onTap: (LensTextItem) -> Void
    let onCount: (Int) -> Void
    let onFail: (String) -> Void

    func makeCoordinator() -> LensTextScanLink { LensTextScanLink() }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let types: Set<DataScannerViewController.RecognizedDataType> = [.text(), .barcode()]
        let vc = DataScannerViewController(recognizedDataTypes: types,
                                           qualityLevel: .accurate,
                                           recognizesMultipleItems: true,
                                           isHighFrameRateTrackingEnabled: true,
                                           isPinchToZoomEnabled: true,
                                           isGuidanceEnabled: true,
                                           isHighlightingEnabled: true)
        vc.view.backgroundColor = .black
        let link = context.coordinator
        link.onTap = onTap
        link.onCount = onCount
        link.onFail = onFail
        vc.delegate = link
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        let link = context.coordinator
        link.onTap = onTap
        link.onCount = onCount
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
            vc.stopScanning()
        }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: LensTextScanLink) {
        if vc.isScanning { vc.stopScanning() }
        vc.delegate = nil
    }
}

final class LensTextScanLink: NSObject, DataScannerViewControllerDelegate {
    var onTap: (LensTextItem) -> Void = { _ in }
    var onCount: (Int) -> Void = { _ in }
    var onFail: (String) -> Void = { _ in }
    var starting = false

    func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
        guard let picked = LensTextItem(item) else { return }
        onTap(picked)
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                     allItems: [RecognizedItem]) {
        onCount(allItems.count)
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem],
                     allItems: [RecognizedItem]) {
        onCount(allItems.count)
    }

    func dataScanner(_ dataScanner: DataScannerViewController,
                     becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        onFail("The scanner stopped: \(error.localizedDescription)")
    }
}
