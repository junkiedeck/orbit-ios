import PhotosUI
import SwiftUI
import UIKit

// MARK: - Universal Capture: say it, type it, snap it or paste it. Rose turns it into a card and files it.

enum CaptureMode: String, CaseIterable, Identifiable {
    case voice, text, photo, link

    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
}

@MainActor
final class CaptureModel: ObservableObject {
    @Published var sending = false
    @Published var sendStart: Date?
    @Published var result: CaptureResult?
    @Published var error: String?
    @Published var sent = 0                         // bumps on every success (the view clears its inputs)
    @Published var recent: [CaptureItem] = []
    @Published var recentError: String?
    @Published var recentLoaded = false
    private var job: Task<Void, Never>?

    func send(kind: String, text: String, url: String, jpeg: Data?) {
        guard !sending else { return }
        sending = true
        sendStart = Date()
        error = nil
        result = nil
        SoundFX.shared.play(.capture, volume: 0.8)
        job = Task { [weak self] in
            do {
                let r = try await OrbitOS.capture(kind: kind, text: text, url: url, jpeg: jpeg)
                guard let self, !Task.isCancelled else { return }
                self.sending = false
                self.sendStart = nil
                self.result = r
                self.sent += 1
                SoundFX.shared.play(.done, volume: 0.7)
                await self.loadRecent()
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.sending = false
                self.sendStart = nil
                self.error = OrbitOS.explain(error)
                SoundFX.shared.play(.error, volume: 0.7)
            }
        }
    }

    func loadRecent() async {
        do {
            recent = try await OrbitOS.captures(limit: 30)
            recentError = nil
        } catch {
            if error is CancellationError { return }
            recentError = OrbitOS.explain(error)
        }
        recentLoaded = true
    }

    func cancel() {
        job?.cancel()
        job = nil
        sending = false
        sendStart = nil
    }
}

struct CaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CaptureModel()
    @StateObject private var speech = LiveSpeech()
    @State private var mode: CaptureMode = .voice
    @State private var voiceText = ""
    @State private var typed = ""
    @State private var link = ""
    @State private var note = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var jpeg: Data?
    @State private var photoError: String?
    @State private var showCamera = false
    @State private var linkChecked = false
    @State private var openRecent: String?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            // ORBIT HOLO: the screen stands on the 3D stage, rendered once (a still: zero ongoing cost)
            HoloStage(hero: .portal, energy: 0.45, tint: .holoBlue, still: true, paused: showCamera, camera: .low)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    CoreScreenHeader(kicker: "UNIVERSAL CAPTURE", title: "Get it out of your head.") { close() }
                    segments
                    inputArea
                    sendButton
                    if model.sending, let s = model.sendStart { sendingRow(s) }
                    if let e = model.error { CoreErrorCard(message: e) { send() } }
                    if let r = model.result { resultCard(r) }
                    recentSection
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showCamera) {
            CaptureCameraPicker(onImage: { img in usePhoto(img) }, onClose: { showCamera = false })
                .ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in loadPicked(item) }
        .onChange(of: mode) { _, m in modeChanged(m) }
        .onChange(of: model.sent) { _, _ in clearInputs() }
        .task { await model.loadRecent() }
        .onDisappear {
            speech.onUtterance = nil
            speech.stop()
        }
    }

    // MARK: mode

    private var segments: some View {
        HStack(spacing: 4) {
            ForEach(CaptureMode.allCases) { m in
                Button {
                    Haptics.select()
                    mode = m
                } label: {
                    Text(m.label).font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(1.4)
                        .foregroundStyle(mode == m ? Color.black : Color.white.opacity(0.7))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(mode == m ? Color.holoLilac : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(m.rawValue.capitalized)
                .accessibilityAddTraits(mode == m ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 0.6))
    }

    @ViewBuilder
    private var inputArea: some View {
        switch mode {
        case .voice: voiceInput
        case .text: textInput
        case .photo: photoInput
        case .link: linkInput
        }
    }

    private var voiceInput: some View {
        VStack(spacing: 14) {
            Button { toggleVoice() } label: {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [(speech.listening ? Color.red : Color.holoViolet).opacity(0.42),
                                                      Color.holoViolet.opacity(0.0)],
                                             center: .center, startRadius: 40, endRadius: 82))
                        .frame(width: 164, height: 164)
                    Circle().fill(Holo.orbFill(speech.listening ? Color.red : Color.holoViolet, active: speech.listening))
                    Circle().strokeBorder(Holo.rim, lineWidth: 1)
                    Circle().stroke(speech.listening ? Color.red : Color.holoLilac.opacity(0.6), lineWidth: 1.5)
                        .scaleEffect(speech.listening ? 1 + speech.level * 0.25 : 1)
                    Image(systemName: speech.listening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(speech.listening ? Color.red : Color.holoIce)
                }
                .frame(width: 96, height: 96)
                .contentShape(Circle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel(speech.listening ? "Stop listening" : "Start talking")
            Text(voiceHint).font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
            if speech.listening && !speech.partial.isEmpty {
                Text(speech.partial).font(.body).foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !voiceText.isEmpty && !speech.listening {
                TextField("", text: $voiceText, axis: .vertical)
                    .lineLimit(2...8)
                    .focused($focused)
                    .foregroundStyle(.white)
                    .padding(12)
                    .holoGlass(14, tint: .holoViolet, blur: false)
            }
            if let p = speech.problem {
                Text(p).font(.footnote).foregroundStyle(Color.orbitWarm).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .holoGlass(20)
    }

    private var voiceHint: String {
        if speech.listening { return "Listening · " + speech.route }
        return voiceText.isEmpty ? "Tap and say it. ORBIT stops when you pause." : "Fix any wrong words, then send."
    }

    private var textInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: $typed, prompt: Text("An idea, a lead, a task, an expense…").foregroundColor(.white.opacity(0.4)),
                      axis: .vertical)
                .lineLimit(3...10)
                .focused($focused)
                .foregroundStyle(.white)
                .padding(14)
                .holoGlass(16, tint: .holoViolet, blur: false)
            Text("Rose files it as an idea, task, lead, note, expense, contact, reminder or decision.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private var photoInput: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let img = photo {
                Image(uiImage: img).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button {
                            Haptics.tap()
                            photo = nil
                            jpeg = nil
                            pickerItem = nil
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.black.opacity(0.55), in: Circle())
                        }
                        .padding(6)
                        .accessibilityLabel("Remove photo")
                    }
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(photo == nil ? "Choose photo" : "Choose another", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoLilac)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .coreHoloCapsule(.holoLilac, lit: false)
                        .overlay(Capsule().stroke(Color.holoLilac.opacity(0.45), lineWidth: 0.7))
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        Haptics.tap()
                        speech.stop()
                        showCamera = true
                    } label: {
                        Label("Camera", systemImage: "camera.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoLilac)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .coreHoloCapsule(.holoLilac, lit: false)
                            .overlay(Capsule().stroke(Color.holoLilac.opacity(0.45), lineWidth: 0.7))
                    }
                    .buttonStyle(PressScale())
                }
            }
            TextField("", text: $note, prompt: Text("What is it? (optional)").foregroundColor(.white.opacity(0.4)),
                      axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .foregroundStyle(.white)
                .padding(12)
                .holoGlass(14, tint: .holoViolet, blur: false)
            if let e = photoError {
                Text(e).font(.footnote).foregroundStyle(Color.orbitWarm)
            }
        }
    }

    private var linkInput: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(Color.holoLilac)
                TextField("", text: $link, prompt: Text("https://…").foregroundColor(.white.opacity(0.4)))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .foregroundStyle(.white)
                    .frame(minHeight: 44)
                if !link.isEmpty {
                    Button {
                        Haptics.tap()
                        link = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Clear link")
                }
            }
            .padding(.leading, 14)
            .holoGlass(16, tint: .holoViolet, blur: false)
            if !link.isEmpty && CaptureView.validURL(link) == nil {
                Text("That doesn't look like a web address yet.").font(.caption).foregroundStyle(Color.orbitWarm)
            }
            TextField("", text: $note, prompt: Text("Why it matters (optional)").foregroundColor(.white.opacity(0.4)),
                      axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .foregroundStyle(.white)
                .padding(12)
                .holoGlass(14, tint: .holoViolet, blur: false)
        }
    }

    // MARK: send

    private var canSend: Bool {
        if model.sending { return false }
        switch mode {
        case .voice: return !clean(voiceText).isEmpty && !speech.listening
        case .text: return !clean(typed).isEmpty
        case .photo: return jpeg != nil
        case .link: return CaptureView.validURL(link) != nil
        }
    }

    private var sendButton: some View {
        Button { send() } label: {
            Label(model.sending ? "Sending to Rose…" : "Capture", systemImage: "tray.and.arrow.down.fill")
                .font(.headline).foregroundStyle(canSend ? Color.white : Color.white.opacity(0.4))
                .frame(maxWidth: .infinity, minHeight: 52)
                .coreHoloCapsule(.holoViolet, lit: canSend)
        }
        .buttonStyle(PressScale())
        .disabled(!canSend)
    }

    private func sendingRow(_ since: Date) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(.holoLilac)
            Text("Rose is reading it").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            Spacer()
            CoreElapsed(since: since).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.holoLilac)
        }
        .padding(14)
        .holoGlass(16)
    }

    private func send() {
        guard canSend else { return }
        Haptics.tap()
        focused = false
        switch mode {
        case .voice: model.send(kind: "voice", text: clean(voiceText), url: "", jpeg: nil)
        case .text: model.send(kind: "text", text: clean(typed), url: "", jpeg: nil)
        case .photo: model.send(kind: "photo", text: clean(note), url: "", jpeg: jpeg)
        case .link: model.send(kind: "link", text: clean(note), url: CaptureView.validURL(link) ?? "", jpeg: nil)
        }
    }

    private func clearInputs() {
        voiceText = ""
        typed = ""
        link = ""
        note = ""
        photo = nil
        jpeg = nil
        pickerItem = nil
    }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A usable https address, or nil. "example.com" becomes "https://example.com".
    static func validURL(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let low = t.lowercased()
        if !low.hasPrefix("http://") && !low.hasPrefix("https://") { t = "https://" + t }
        guard let u = URL(string: t), let host = u.host, host.contains(".") else { return nil }
        return u.absoluteString
    }

    // MARK: result

    private func resultCard(_ r: CaptureResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HoloLabel("CAPTURED", tint: .orbitGood)
            if let c = r.card {
                CaptureCardView(card: c)
            } else {
                Text("Saved. Rose sent no card for it.").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            if let mid = r.memoryID {
                Label("Saved to memory #\(mid)", systemImage: "brain.head.profile")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.orbitGood)
            }
            ActivityTrail(steps: r.activity, tint: .orbitGood)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .holoGlass(20, tint: .orbitGood)
    }

    // MARK: recent

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HoloLabel("RECENT CAPTURES", tint: CoreStyle.silver)
                Spacer()
                Button {
                    Haptics.tap()
                    Task { await model.loadRecent() }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Refresh recent captures")
            }
            if !model.recentLoaded {
                Text("–").font(.footnote).foregroundStyle(.white.opacity(0.4))
            } else if let e = model.recentError, model.recent.isEmpty {
                CoreErrorCard(message: e) { Task { await model.loadRecent() } }
            } else if model.recent.isEmpty {
                Text("Nothing captured yet.").font(.footnote).foregroundStyle(.white.opacity(0.5))
            } else {
                ForEach(model.recent) { item in recentRow(item) }
            }
        }
    }

    private func recentRow(_ item: CaptureItem) -> some View {
        let isOpen = openRecent == item.captureID
        let title = item.card?.title ?? ""
        let type = item.card?.type ?? item.kind
        let sub: String = [type, CoreFormat.ago(item.t)].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.select()
                openRecent = isOpen ? nil : item.captureID
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: CaptureView.kindIcon(item.kind)).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CaptureCardView.tint(type)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title.isEmpty ? "Capture" : title).font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                        Text(sub.uppercased()).font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer(minLength: 4)
                    if item.card != nil {
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.caption)
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen, let c = item.card {
                CaptureCardView(card: c)
            }
        }
        .padding(12)
        .holoGlass(14, tint: .holoViolet, blur: false)
    }

    static func kindIcon(_ k: String) -> String {
        switch k {
        case "voice": return "waveform"
        case "photo": return "photo"
        case "link": return "link"
        default: return "text.alignleft"
        }
    }

    // MARK: doing

    private func modeChanged(_ m: CaptureMode) {
        if m != .voice && speech.listening {
            speech.onUtterance = nil
            speech.stop()
        }
        // A copied link is the likely thing to capture. hasURLs never shows iOS's paste prompt; reading the URL can.
        if m == .link && link.isEmpty && !linkChecked {
            linkChecked = true
            if UIPasteboard.general.hasURLs, let u = UIPasteboard.general.url {
                link = u.absoluteString
            }
        }
    }

    private func toggleVoice() {
        Haptics.tap()
        if speech.listening {
            let heard = clean(speech.partial)
            speech.onUtterance = nil
            speech.stop()
            appendVoice(heard)
            return
        }
        focused = false
        OrbitVoice.shared.stop()
        speech.onUtterance = { heard in appendVoice(heard) }
        speech.start(continuous: false, hints: ["Umpqua Web Works", "Roseburg", "Douglas County", "lead", "idea", "remind"])
    }

    private func appendVoice(_ t: String) {
        let s = clean(t)
        guard !s.isEmpty else { return }
        voiceText = voiceText.isEmpty ? s : voiceText + " " + s
    }

    private func loadPicked(_ item: PhotosPickerItem?) {
        guard let item else { return }
        photoError = nil
        Task { @MainActor in
            do {
                guard let data = try await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
                    photoError = "That photo couldn't be read. Try another one."
                    return
                }
                usePhoto(img)
            } catch {
                photoError = "That photo couldn't be loaded (it may still be downloading from iCloud)."
            }
        }
    }

    private func usePhoto(_ img: UIImage) {
        guard let d = CaptureJPEG.make(img) else {
            photoError = "Couldn't prepare that photo."
            return
        }
        jpeg = d
        photo = UIImage(data: d) ?? img
        photoError = nil
    }

    private func close() {
        speech.onUtterance = nil
        speech.stop()
        model.cancel()
        dismiss()
    }
}

/// The card Rose made from a capture: type, title, summary, fields, links, next steps and claims.
struct CaptureCardView: View {
    let card: CaptureCard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoreChip(text: card.type, tint: CaptureCardView.tint(card.type), filled: true)
            if !card.title.isEmpty {
                Text(card.title).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !card.summary.isEmpty {
                Text(card.summary).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !card.fields.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(card.fields.keys.sorted(), id: \.self) { k in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(k.replacingOccurrences(of: "_", with: " ").uppercased())
                                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                .foregroundStyle(CoreStyle.silver.opacity(0.7))
                                .frame(width: 92, alignment: .leading)
                            Text(CaptureCardView.value(card.fields[k])).font(.footnote).foregroundStyle(.white.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(10)
                .holoGlass(12, tint: .holoViolet, blur: false)
            }
            if !card.links.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(card.links, id: \.self) { l in CoreChip(text: l, tint: .holoLilac) }
                }
            }
            if !card.nextSteps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HoloLabel("NEXT STEPS")
                    ForEach(Array(card.nextSteps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1)").font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .foregroundStyle(Color.holoLilac)
                            Text(s).font(.footnote).foregroundStyle(.white.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !card.claims.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(card.claims) { c in ClaimRow(claim: c) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func value(_ v: JSONValue?) -> String {
        guard let v else { return "–" }
        if let s = v.string { return s.isEmpty ? "–" : s }
        switch v {
        case .array(let a):
            let parts = a.compactMap { $0.string }
            return parts.isEmpty ? "–" : parts.joined(separator: ", ")
        case .object(let o):
            let parts: [String] = o.keys.sorted().compactMap { k -> String? in
                guard let s = o[k]?.string else { return nil }
                return k + ": " + s
            }
            return parts.isEmpty ? "–" : parts.joined(separator: " · ")
        default:
            return "–"
        }
    }

    static func tint(_ type: String) -> Color {
        switch type.lowercased() {
        case "lead", "contact": return .orbitGood
        case "expense": return .holoIce
        case "task", "reminder": return .orbitWarm
        case "decision": return CoreStyle.silver
        default: return .holoLilac
        }
    }
}

/// Photos go up as a JPEG no bigger than 1600 px on the long side and under the 4 MB capture limit.
@MainActor
enum CaptureJPEG {
    static func make(_ img: UIImage, maxSide: CGFloat = 1600) -> Data? {
        let w = img.size.width * img.scale
        let h = img.size.height * img.scale
        guard w > 0, h > 0 else { return nil }
        let k = min(1, maxSide / max(w, h))
        let size = CGSize(width: max(1, (w * k).rounded()), height: max(1, (h * k).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let out = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        var q: CGFloat = 0.82
        var data = out.jpegData(compressionQuality: q)
        while let d = data, d.count > 4_000_000, q > 0.35 {
            q -= 0.15
            data = out.jpegData(compressionQuality: q)
        }
        return data
    }
}

/// The camera, wrapped (UIImagePickerController): one photo, then it closes.
struct CaptureCameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage, onClose: onClose) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage) -> Void
        let onClose: () -> Void

        init(onImage: @escaping (UIImage) -> Void, onClose: @escaping () -> Void) {
            self.onImage = onImage
            self.onClose = onClose
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { onImage(img) }
            onClose()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onClose()
        }
    }
}
