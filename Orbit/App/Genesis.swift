import CoreLocation
import SwiftUI
import UIKit
import WebKit

// ORBIT 3.0 #22 Genesis: "make me a quote calculator for fence jobs" becomes a new tile in about half a minute, with
// no rebuild. Rose's PC writes the tool as one small web page; ORBIT keeps it on the phone and runs it walled off from
// the internet, with a few hooks (window.orbit): ask Rose, a location fix, a camera still, haptics and the tool's own
// saved data. Anything bigger goes on the overnight build list instead, and waits for Ship it.

/// The Genesis tools, kept on the phone so their tiles open offline, and what Rose's PC is writing. The Apps grid
/// reads it too, so it isn't main-actor isolated; its methods are.
final class GenesisStore: ObservableObject {
    struct Tool: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        let icon: String
        let ask: String
    }

    struct Queued: Identifiable, Equatable {
        let id: String
        let ask: String
        let words: String
    }

    static let shared = GenesisStore()
    private static let key = "orbit.genesis.tools"

    @Published private(set) var tools: [Tool] = GenesisStore.saved()
    @Published private(set) var making: String? = nil          // what Rose is writing now
    @Published private(set) var lastKind = ""                   // tool | big | error
    @Published private(set) var lastText = ""
    @Published private(set) var lastID = ""
    @Published private(set) var queued: [Queued] = []
    @Published private(set) var loaded = false
    @Published private(set) var busy = false
    @Published var problem: String? = nil
    private var syncing = false

    /// The PC's list: new tools are downloaded, deleted ones dropped. Offline, the phone keeps what it has.
    @MainActor
    func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let j = try await RoseAPI.json("/api/orbit/genesis", timeout: 10)
            let err: String = EarsAPI.str(j["error"])
            problem = err.isEmpty ? nil : err
            await apply(j)
        } catch {
            problem = EarsAPI.message(error)
        }
        loaded = true
    }

    @MainActor
    func make(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        await post(["op": "make", "text": t])
    }

    @MainActor
    func delete(_ tool: Tool) async {
        await post(["op": "delete", "id": tool.id])
    }

    @MainActor
    private func post(_ body: [String: Any]) async {
        busy = true
        defer { busy = false }
        do {
            let j = try await RoseAPI.json("/api/orbit/genesis", body: body, timeout: 15)
            if (j["ok"] as? Bool) == true {
                problem = nil
                Haptics.select()
            } else {
                let err: String = EarsAPI.str(j["error"])
                problem = err.isEmpty ? "Rose's PC said no." : err
            }
            await apply(j)
        } catch {
            problem = EarsAPI.message(error)
        }
    }

    /// Takes the PC's answer. One without a list (the PC couldn't read its own) changes nothing here.
    @MainActor
    private func apply(_ j: [String: Any]) async {
        guard let list = j["tools"] as? [[String: Any]] else { return }
        making = (j["making"] as? [String: Any]).map { (m: [String: Any]) -> String in EarsAPI.str(m["text"]) }
        let last: [String: Any] = j["last"] as? [String: Any] ?? [:]
        lastKind = EarsAPI.str(last["kind"])
        lastText = EarsAPI.str(last["text"])
        lastID = EarsAPI.str(last["id"])
        var q: [Queued] = []
        for d in j["queued"] as? [[String: Any]] ?? [] {
            q.append(Queued(id: EarsAPI.str(d["id"]), ask: EarsAPI.str(d["ask"]), words: EarsAPI.str(d["words"])))
        }
        queued = q
        var next: [Tool] = []
        for d in list {
            let id = EarsAPI.str(d["id"])
            guard let f = GenesisStore.file(id) else { continue }
            if !FileManager.default.fileExists(atPath: f.path) {
                guard let data = try? await RoseAPI.data("/api/orbit/genesis/file?id=\(id)", timeout: 30) else { continue }
                try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard (try? data.write(to: f, options: .atomic)) != nil else { continue }
            }
            next.append(Tool(id: id, name: EarsAPI.str(d["name"]), icon: EarsAPI.str(d["icon"]), ask: EarsAPI.str(d["ask"])))
        }
        prune(keeping: Set(list.map { (d: [String: Any]) -> String in EarsAPI.str(d["id"]) }))
        if next != tools {
            tools = next
            if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: GenesisStore.key) }
        }
    }

    /// Pages and saved data of tools the PC no longer has.
    @MainActor
    private func prune(keeping ids: Set<String>) {
        guard let dir = GenesisStore.folder,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for n in names where n.hasSuffix(".html") || n.hasSuffix(".json") {
            let id: String = (n as NSString).deletingPathExtension
            if ids.contains(id) { continue }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
        }
    }

    // MARK: pieces

    static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("genesis", isDirectory: true)
    }

    static func file(_ id: String) -> URL? {
        guard safe(id) else { return nil }
        return folder?.appendingPathComponent(id + ".html")
    }

    static func html(_ id: String) -> String? {
        guard let f = file(id) else { return nil }
        return try? String(contentsOf: f, encoding: .utf8)
    }

    /// A tool's own saved data (orbit.get / orbit.set): JSON values by key, in a file beside its page.
    static func loadData(_ id: String) -> [String: String] {
        guard safe(id), let f = folder?.appendingPathComponent(id + ".json"), let d = try? Data(contentsOf: f),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: String] else { return [:] }
        return j
    }

    static func saveData(_ id: String, _ values: [String: String]) -> Bool {
        guard safe(id), let f = folder?.appendingPathComponent(id + ".json"),
              let d = try? JSONSerialization.data(withJSONObject: values) else { return false }
        return (try? d.write(to: f, options: .atomic)) != nil
    }

    /// Ids the PC makes: lowercase letters, digits and dashes, usable as a web host name.
    static func safe(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 63 && !id.hasPrefix("-") && !id.hasSuffix("-")
            && id.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    /// Each tool is its own web origin, so tools can't read each other's data. Never fetched (.invalid).
    static func origin(_ id: String) -> URL? {
        safe(id) ? URL(string: "https://\(id).genesis.invalid/") : nil
    }

    static func symbol(_ name: String) -> String {
        UIImage(systemName: name) != nil ? name : "wand.and.stars"
    }

    /// window.orbit, put in the page before its own scripts run.
    static func shim(accent: String) -> String {
        let a: String = ChromeSkin.color(accent) != nil ? accent : "#9FC7FF"
        return """
        (function () {
          var call = function (op, args) {
            return window.webkit.messageHandlers.orbit.postMessage(Object.assign({ op: op }, args || {}));
          };
          window.orbit = {
            ask: function (text) { return call("ask", { text: String(text == null ? "" : text) }); },
            location: function () { return call("location"); },
            photo: function () { return call("photo"); },
            haptic: function (kind) { return call("haptic", { kind: String(kind || "light") }); },
            get: function (key) {
              return call("get", { key: String(key) }).then(function (v) { return v == null ? null : JSON.parse(v); });
            },
            set: function (key, value) {
              return call("set", { key: String(key), value: JSON.stringify(value === undefined ? null : value) });
            }
          };
          document.documentElement.style.setProperty("--orbit-accent", "\(a)");
        })();
        """
    }

    private static func saved() -> [Tool] {
        if UserDefaults.standard.bool(forKey: "orbitUITest") { return uiTestTools() }
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Tool].self, from: data)) ?? []
    }

    /// UI tests only (`-orbitUITest 1`, never on the phone): one built-in tool, so the simulator crawl opens a real page
    /// and checks the bridge (saved data, haptics) and the no-network policy end to end.
    private static func uiTestTools() -> [Tool] {
        let id = "uitest-bridge"
        guard let f = file(id) else { return [] }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? Data(uiTestPage.utf8).write(to: f, options: .atomic)) != nil else { return [] }
        return [Tool(id: id, name: "Bridge check", icon: "checkmark.seal", ask: "The simulator's bridge check")]
    }

    private static let uiTestPage = """
    <!DOCTYPE html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'none'">
    <style>body{margin:0;padding:24px;background:#000;color:#F2F4F8;font:17px -apple-system,sans-serif}</style></head>
    <body><p id="s">Checking the bridge</p>
    <script>
    (async function () {
      var s = document.getElementById("s"), blocked = false;
      document.addEventListener("securitypolicyviolation", function () { blocked = true; });
      try {
        await window.orbit.set("check", { n: 41 });
        var v = await window.orbit.get("check");
        await window.orbit.haptic("light");
        try { await fetch("https://check.genesis.invalid/x"); } catch (e) {}
        await new Promise(function (r) { setTimeout(r, 300); });
        s.textContent = !v || v.n !== 41 ? "Bridge broken: saved data" : (blocked ? "Bridge OK" : "Bridge broken: network open");
      } catch (e) {
        s.textContent = "Bridge broken: " + e.message;
      }
    })();
    </script></body></html>
    """
}

// MARK: - The Genesis screen

struct GenesisView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = GenesisStore.shared
    @State private var words = ""
    @State private var open: GenesisStore.Tool? = nil
    @State private var doomed: GenesisStore.Tool? = nil

    private static let ideas: [String] = ["A quote calculator for fence jobs", "A mileage log", "A tip splitter",
                                          "A site-visit checklist", "A cold-call opener picker"]

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Genesis", title: "Make a tool") { dismiss() }
                    makeCard
                    if let p = store.problem { EarsNote(text: p, warn: true) }
                    if store.making == nil && !store.lastText.isEmpty { lastCard }
                    if !store.tools.isEmpty {
                        ChromeCaps("Your tools")
                        ForEach(store.tools) { t in row(t) }
                    }
                    if !store.queued.isEmpty {
                        ChromeCaps("Tonight's builds")
                        ForEach(store.queued) { q in queuedRow(q) }
                    }
                    Text("Rose writes each tool as one small web page that runs inside ORBIT, offline and walled off from the internet. A tool can ask Rose, use your location, take a photo and keep its own data. Anything bigger goes on the overnight build list, and nothing new reaches your phone until you tap Ship it.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { await store.sync() }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $open) { t in GenesisToolView(id: t.id) }
        .confirmationDialog("Delete this tool and what it saved?", isPresented: Binding(get: { doomed != nil },
                                                                                       set: { if !$0 { doomed = nil } }),
                            titleVisibility: .visible, presenting: doomed) { t in
            Button("Delete \(t.name)", role: .destructive) { Task { await store.delete(t) } }
        }
        .task {
            await store.sync()
            while !Task.isCancelled {                          // while Rose writes, check every 2 s
                try? await Task.sleep(for: .seconds(2))
                if store.making != nil { await store.sync() }
            }
        }
    }

    private var headline: String {
        if let m = store.making { return "Rose is writing “\(m)”…" }
        return store.loaded ? "Say what you need: a new tile in about half a minute." : "Checking the PC…"
    }

    private var makeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(headline)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("genesis.status")
                Spacer(minLength: 0)
                if store.making != nil { ProgressView().tint(Color.chromeIce) }
            }
            TextField("", text: $words, prompt: Text("a quote calculator for fence jobs").foregroundColor(Color.chromeText3))
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeText)
                .submitLabel(.go)
                .onSubmit { make() }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                .accessibilityIdentifier("genesis.words")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(GenesisView.ideas, id: \.self) { idea in
                        Button(idea) { words = idea }
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText2)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
            }
            ChromePill(title: store.busy ? "Asking the PC…" : "Make it", trailing: "wand.and.stars", height: 44, fontSize: 15) {
                make()
            }
            .disabled(store.busy || store.making != nil || words.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("genesis.make")
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var lastCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            EarsNote(text: store.lastText, warn: store.lastKind == "error")
            if store.lastKind == "tool", let t = store.tools.first(where: { $0.id == store.lastID }) {
                ChromePill(title: "Open " + t.name, trailing: "arrow.up.forward", height: 40, fontSize: 14) { open = t }
            }
        }
    }

    private func row(_ t: GenesisStore.Tool) -> some View {
        let label: String = "Delete " + t.name
        return HStack(spacing: 12) {
            Image(systemName: GenesisStore.symbol(t.icon))
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.chromeIce)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                if !t.ask.isEmpty {
                    Text(t.ask)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button {
                doomed = t
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText3)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(label)
            .disabled(store.busy)
            ChromePill(title: "Open", trailing: nil, height: 36, fontSize: 13) { open = t }
                .frame(width: 84)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .chromeGlass(radius: 12)
    }

    private func queuedRow(_ q: GenesisStore.Queued) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(q.ask)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText)
                .lineLimit(2)
            Text(q.words)
                .font(.system(size: 12))
                .foregroundStyle(Color.chromeText3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .chromeGlass(radius: 12)
    }

    private func make() {
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !store.busy, store.making == nil else { return }
        Task {
            await store.make(t)
            if store.making != nil { words = "" }
        }
    }
}

// MARK: - One tool, running

/// A Genesis tool, full screen: its page in a walled-off web view with ORBIT's hooks.
struct GenesisToolView: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = GenesisStore.shared
    @StateObject private var camera = GenesisCamera()
    @State private var html: String?
    @State private var looked = false

    init(id: String) {
        self.id = id
        _html = State(initialValue: GenesisStore.html(id))
    }

    var body: some View {
        let tool: GenesisStore.Tool? = store.tools.first(where: { $0.id == id })
        let close: String = "Close"
        let missing: String = looked ? "This tool isn't on the phone, and Rose's PC doesn't have it either. Open Genesis to see your tools."
                                     : "Getting this tool from Rose's PC…"
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: GenesisStore.symbol(tool?.icon ?? ""))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
                Text(tool?.name ?? "Tool")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
                    .accessibilityIdentifier("genesis.tool")
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.chromeText2)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(close)
            }
            .padding(.horizontal, 16)
            if let page = html {
                GenesisWeb(id: id, html: page, camera: camera)
            } else {
                Spacer()
                Text(missing)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText2)
                    .multilineTextAlignment(.center)
                    .padding(24)
                Spacer()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $camera.open, onDismiss: { camera.finish(nil) }) {
            CaptureCameraPicker(onImage: { camera.finish($0) }, onClose: { camera.finish(nil) })
                .ignoresSafeArea()
        }
        .task {
            guard html == nil else { return }                  // a link to a tool Rose just made: fetch it first
            await store.sync()
            html = GenesisStore.html(id)
            looked = true
        }
    }
}

/// The camera a tool asked for (orbit.photo): one still, sent back as a JPEG data URL, or null.
final class GenesisCamera: ObservableObject {
    @Published var open = false
    private var waiting: ((String?) -> Void)? = nil

    deinit { waiting?(nil) }                                   // WebKit needs every question answered

    func ask(_ reply: @escaping (String?) -> Void) {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { reply(nil); return }
        waiting?(nil)
        waiting = reply
        open = true
    }

    func finish(_ img: UIImage?) {
        let reply = waiting
        waiting = nil
        open = false
        reply?(img.flatMap { GenesisCamera.jpeg($0) })
    }

    static func jpeg(_ img: UIImage) -> String? {
        let longest: CGFloat = max(img.size.width, img.size.height)
        let scale: CGFloat = longest > 1280 ? 1280 / longest : 1
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = small.jpegData(compressionQuality: 0.72) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }
}

/// One location fix for orbit.location().
final class GenesisLocator: NSObject, CLLocationManagerDelegate {
    private let lm = CLLocationManager()
    private var waiting: [(Any?, String?) -> Void] = []

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    deinit { answer(nil, "The tool closed.") }                // WebKit needs every question answered

    func fix(_ reply: @escaping (Any?, String?) -> Void) {
        switch lm.authorizationStatus {
        case .denied, .restricted:
            reply(nil, "Location is off for ORBIT. Turn it on in Settings.")
        case .notDetermined:
            waiting.append(reply)
            lm.requestWhenInUseAuthorization()
        default:
            waiting.append(reply)
            lm.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        guard !waiting.isEmpty else { return }
        switch m.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: m.requestLocation()
        case .denied, .restricted: answer(nil, "Location is off for ORBIT. Turn it on in Settings.")
        default: break
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        let fix: [String: Double] = ["lat": l.coordinate.latitude, "lon": l.coordinate.longitude,
                                     "accuracy": l.horizontalAccuracy]
        answer(fix, nil)
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        answer(nil, "Couldn't get a location fix. Try again in the open.")
    }

    private func answer(_ value: Any?, _ error: String?) {
        let all = waiting
        waiting = []
        for r in all { r(value, error) }
    }
}

/// A tool's page in a WKWebView: its own origin, no navigation away from it, no network (the page carries the PC's
/// Content-Security-Policy), and window.orbit for the hooks.
struct GenesisWeb: UIViewRepresentable {
    let id: String
    let html: String
    let camera: GenesisCamera

    final class Coordinator: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        let id: String
        let html: String
        let camera: GenesisCamera
        let locator = GenesisLocator()

        init(id: String, html: String, camera: GenesisCamera) {
            self.id = id
            self.html = html
            self.camera = camera
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            let body: [String: Any] = message.body as? [String: Any] ?? [:]
            let op: String = EarsAPI.str(body["op"])
            switch op {
            case "haptic":
                switch EarsAPI.str(body["kind"]) {
                case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
                case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
                default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                replyHandler(true, nil)
            case "get":
                replyHandler(GenesisStore.loadData(id)[EarsAPI.str(body["key"])], nil)
            case "set":
                var values: [String: String] = GenesisStore.loadData(id)
                values[EarsAPI.str(body["key"])] = EarsAPI.str(body["value"])
                let used: Int = values.reduce(0) { (n: Int, e: (key: String, value: String)) -> Int in
                    n + e.key.count + e.value.count
                }
                if used > 1_000_000 {
                    replyHandler(nil, "This tool's saved data is full.")
                } else if GenesisStore.saveData(id, values) {
                    replyHandler(true, nil)
                } else {
                    replyHandler(nil, "Couldn't save on the phone.")
                }
            case "ask":
                let text: String = EarsAPI.str(body["text"])
                Task { @MainActor in
                    let answer = await RoseAPI.say(text, wait: 45)
                    replyHandler(answer, nil)
                }
            case "location":
                locator.fix(replyHandler)
            case "photo":
                camera.ask { replyHandler($0, nil) }
            default:
                replyHandler(nil, "ORBIT has no " + op + ".")
            }
        }

        /// Only the tool's own page loads: links and forms that lead anywhere else are dropped.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            let mine: Bool = url?.host != nil && url?.host == GenesisStore.origin(id)?.host
            let kind = navigationAction.navigationType
            let ok: Bool = mine && (kind == .other || kind == .reload || url?.fragment != nil)
            decisionHandler(ok ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.loadHTMLString(html, baseURL: GenesisStore.origin(id))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(id: id, html: html, camera: camera) }

    func makeUIView(context: Context) -> WKWebView {
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: GenesisStore.shim(accent: ChromeSkin.current?.accent ?? ""),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "orbit")
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = ucc
        cfg.allowsInlineMediaPlayback = true
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = context.coordinator
        w.isOpaque = false
        w.backgroundColor = .black
        w.scrollView.backgroundColor = .black
        w.scrollView.showsHorizontalScrollIndicator = false
        w.loadHTMLString(html, baseURL: GenesisStore.origin(id))
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {}

    static func dismantleUIView(_ w: WKWebView, coordinator: Coordinator) {
        w.stopLoading()
        w.navigationDelegate = nil
        w.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}
