import SwiftUI
import UIKit

// MARK: - ORBIT 3.0 #0: shake to report a problem.
// Shake the phone anywhere in ORBIT: it grabs the screen, the last things the app did (BugTrail) and a note from
// Ethan, and sends them to the PC (/api/orbit/bug -> biz/orbit/bugs/<id>/), where the fixer picks them up.
// Crashes arrive on their own: the PC copies ORBIT's crash reports off the phone whenever it's plugged in
// (tools/orbit_ios.py pull_crashes).

extension Notification.Name {
    static let orbitShake = Notification.Name("orbitShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .orbitShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

/// The last 80 things ORBIT did ("open radio", "PC /api/orbit/feed: offline"), sent with a bug report.
enum BugTrail {
    private static let lock = NSLock()
    private static var items: [String] = []
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func add(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        items.append(clock.string(from: Date()) + " " + String(text.prefix(160)))
        if items.count > 80 { items.removeFirst(items.count - 80) }
    }

    static func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

/// Puts the report sheet over whatever is on screen (sheets and covers included), once at a time.
final class BugReporter: NSObject, UIAdaptivePresentationControllerDelegate {
    static let shared = BugReporter()
    private var open = false

    private final class Holder {
        weak var vc: UIViewController?
    }

    func present() {
        guard !open else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }),
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        let shot = BugReporter.snapshot(window)
        BugTrail.add("shake: report a problem")
        open = true
        let holder = Holder()
        let view = BugReportView(shot: shot, trail: BugTrail.snapshot()) { [weak self] in
            holder.vc?.dismiss(animated: true)
            self?.open = false
        }
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .pageSheet
        host.presentationController?.delegate = self
        holder.vc = host
        top.present(host, animated: true)
    }

    /// Swiped down instead of Close.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        open = false
    }

    private static func snapshot(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }
}

struct BugReportView: View {
    let shot: UIImage?
    let trail: [String]
    let close: () -> Void

    @State private var note = ""
    @State private var withShot = true
    @State private var sending = false
    @State private var result: String?
    @State private var failed = false
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    TextField("What went wrong? (optional)", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                        .font(.system(size: 17))
                        .foregroundStyle(Color.chromeText)
                        .focused($typing)
                        .padding(14)
                        .chromeGlass(radius: 18)
                    if let shot {
                        HStack(alignment: .top, spacing: 14) {
                            Image(uiImage: shot)
                                .resizable()
                                .scaledToFit()
                                .frame(height: 220)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .opacity(withShot ? 1 : 0.3)
                                .accessibilityLabel("The screen when you shook the phone")
                            VStack(alignment: .leading, spacing: 10) {
                                Toggle("Send the screen", isOn: $withShot)
                                    .tint(Color.chromeIce)
                                    .foregroundStyle(Color.chromeText)
                                Text("Turn it off if something private is showing.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.chromeText2)
                            }
                        }
                    }
                    Text("Also sent: the last \(trail.count) things ORBIT did, so the fix starts from what happened.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                    sendButton
                    if let result {
                        Text(result)
                            .font(.system(size: 15))
                            .foregroundStyle(failed ? Color.chromeWarm : Color.chromeOnline)
                    }
                }
                .padding(20)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT")
                Text("Report a problem")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { close() }
        }
    }

    private var sendButton: some View {
        Button {
            send()
        } label: {
            HStack(spacing: 8) {
                if sending {
                    ProgressView().tint(Color.chromeText)
                } else {
                    Image(systemName: "paperplane")
                }
                Text(sending ? "Sending…" : "Send to the PC")
            }
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color.chromeText)
            .frame(maxWidth: .infinity, minHeight: 52)
            .chromeGlass(radius: 26)
        }
        .buttonStyle(ChromePress())
        .disabled(sending)
        .accessibilityLabel("Send the report to the PC")
    }

    private func send() {
        guard !sending else { return }
        Haptics.tap()
        typing = false
        sending = true
        failed = false
        result = nil
        let info = Bundle.main.infoDictionary ?? [:]
        let build = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        var body: [String: Any] = ["note": note.trimmingCharacters(in: .whitespacesAndNewlines), "trail": trail,
                                   "build": build,
                                   "device": "\(UIDevice.current.model) iOS \(UIDevice.current.systemVersion)"]
        if withShot, let jpg = shot?.jpegData(compressionQuality: 0.55) {
            body["screen_b64"] = jpg.base64EncodedString()
        }
        Task {
            do {
                let r = try await RoseAPI.json("/api/orbit/bug", body: body, timeout: 30)
                await MainActor.run {
                    sending = false
                    if let id = r["id"] as? String {
                        result = "Sent. It's on the PC as \(id)."
                        Haptics.select()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { close() }
                    } else {
                        failed = true
                        result = (r["error"] as? String) ?? "The PC didn't save it. Try again."
                    }
                }
            } catch {
                await MainActor.run {
                    sending = false
                    failed = true
                    result = (error as? LocalizedError)?.errorDescription ?? "Couldn't send it. Try again."
                }
            }
        }
    }
}
