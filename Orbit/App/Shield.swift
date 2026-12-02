import SwiftUI

// ORBIT 3.0 #29 Shield: the phone guards the PC that holds the business. Rose's PC watches Downloads, programs
// running for the first time, Windows Security's catches and her own actions waiting for an OK (send, spend, admin),
// and explains each in plain words here with the actions that fit. Nothing on the PC is deleted: quarantine is a
// folder there, and Put back undoes it. The PC side is jarvisx/orbit_shield.py (GET/POST /api/orbit/shield).
// Voice approvals: read 3 lines once, then answer Rose's approvals out loud; a yes counts only in the taught voice
// (jarvisx/orbit_voiceprint.py, POST /api/orbit/shield/voice). Recordings are deleted on both sides.

struct ShieldAlert: Identifiable, Equatable {
    let id: String
    let kind: String          // download, program, defender, approval
    let title: String
    let plain: String
    let risk: String          // high, medium, info
    let status: String        // new, kept, quarantined, restored, known, closed, done, gone
    let at: String
    let path: String
    let site: String

    init(_ j: [String: Any]) {
        id = EarsAPI.str(j["id"])
        kind = EarsAPI.str(j["kind"])
        title = EarsAPI.str(j["title"])
        plain = EarsAPI.str(j["plain"])
        risk = EarsAPI.str(j["risk"])
        status = EarsAPI.str(j["status"])
        at = EarsAPI.str(j["at"])
        path = EarsAPI.str(j["path"])
        site = EarsAPI.str(j["site"])
    }

    var needsYou: Bool { status == "new" }

    var icon: String {
        switch kind {
        case "download": return "arrow.down.circle"
        case "program": return "app.badge"
        case "defender": return "shield.lefthalf.filled"
        case "approval": return "hand.raised"
        default: return "exclamationmark.shield"
        }
    }

    var statusWords: String {
        switch status {
        case "kept": return "Kept"
        case "quarantined": return "In quarantine"
        case "restored": return "Put back"
        case "known": return "Known"
        case "closed": return "Closed"
        case "done": return "Seen"
        case "gone": return "Gone"
        default: return ""
        }
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        f.timeZone = .current                            // the PC writes its local time, without a zone
        return f
    }()

    /// "Dec 2, 5:04 AM" from the PC's ISO time; "" when it has none.
    var when: String {
        guard let d = Self.iso.date(from: String(at.prefix(19))) else { return "" }
        return d.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

/// Where voice approvals stand on the PC: taught or not, and the next line to read.
struct ShieldVoice: Equatable {
    let enrolled: Bool
    let samples: Int
    let needed: Int
    let model: Bool
    let nextLine: String

    init(_ j: [String: Any]) {
        enrolled = EarsAPI.flag(j["enrolled"])
        samples = Int(EarsAPI.num(j["samples"]))
        needed = max(1, Int(EarsAPI.num(j["needed"])))
        model = EarsAPI.flag(j["model"])
        nextLine = EarsAPI.str(j["next_line"])
    }
}

@MainActor
final class ShieldModel: ObservableObject {
    @Published private(set) var on = true
    @Published private(set) var say = ""
    @Published private(set) var needs: [ShieldAlert] = []
    @Published private(set) var earlier: [ShieldAlert] = []
    @Published private(set) var problem: String? = nil
    @Published private(set) var note: String? = nil
    @Published private(set) var busy: String? = nil       // the alert (or op) being sent
    @Published private(set) var loaded = false
    @Published private(set) var voice: ShieldVoice? = nil   // nil until the PC says

    func load() async {
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/shield", timeout: 15)
            if !apply(j) { problem = "Rose's PC didn't send Shield. Restart Rose's portal if this stays." }
        } catch {
            problem = "Couldn't reach Rose's PC. Shield runs there."
        }
        loaded = true
    }

    func act(_ op: String, id: String? = nil, on: Bool? = nil) async {
        var body: [String: Any] = ["op": op]
        if let id { body["id"] = id }
        if let on { body["on"] = on }
        busy = id ?? op
        defer { busy = nil }
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/shield", body: body, timeout: 20)
            _ = apply(j)
            let err: String = EarsAPI.str(j["error"])
            let said: String = EarsAPI.str(j["note"])
            problem = err.isEmpty ? nil : err
            note = err.isEmpty && !said.isEmpty ? said : nil
            if err.isEmpty { Haptics.select() }
        } catch {
            problem = "Couldn't reach Rose's PC. Nothing changed."
            note = nil
        }
    }

    /// One recording to the PC's voiceprint: op enroll (a line read to teach it), answer (a spoken yes or no to one of
    /// Rose's approvals) or forget (no recording). The recording is deleted here once it has been sent.
    func sendVoice(_ op: String, id: String? = nil, file: URL?) async {
        var path: String = "/api/orbit/shield/voice?op=" + op
        if let id, let q = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&id=" + q }
        busy = id ?? op
        defer {
            busy = nil
            if let file { try? FileManager.default.removeItem(at: file) }
        }
        do {
            let j: [String: Any] = try await RoseAPI.send(path, file: file, data: file == nil ? Data() : nil,
                                                          type: "audio/mp4", timeout: 60)
            if op == "answer" { await load() }                    // answered or not, show the approvals as they are now
            if j["needed"] != nil { voice = ShieldVoice(j) }
            let err: String = EarsAPI.str(j["error"])
            var said: [String] = []
            let n: String = EarsAPI.str(j["note"])
            if !n.isEmpty { said.append(n) }
            let heard: String = EarsAPI.str(j["heard"])
            if !heard.isEmpty { said.append("I heard \u{201C}" + heard + "\u{201D}.") }
            problem = err.isEmpty ? nil : err
            note = err.isEmpty && !said.isEmpty ? said.joined(separator: " ") : nil
            if err.isEmpty { Haptics.select() }
        } catch {
            problem = "Couldn't reach Rose's PC. Nothing changed."
            note = nil
        }
    }

    /// True when the reply carried Shield's state (every successful answer does).
    private func apply(_ j: [String: Any]) -> Bool {
        guard j["alerts"] != nil || j["approvals"] != nil else { return false }
        on = j["on"] == nil || EarsAPI.flag(j["on"])
        if let v = j["voice"] as? [String: Any] { voice = ShieldVoice(v) }
        say = EarsAPI.str(j["say"])
        let waiting: [ShieldAlert] = ((j["approvals"] as? [[String: Any]]) ?? []).map { ShieldAlert($0) }
        let alerts: [ShieldAlert] = ((j["alerts"] as? [[String: Any]]) ?? []).map { ShieldAlert($0) }
        needs = waiting + alerts.filter { $0.needsYou }
        earlier = alerts.filter { !$0.needsYou }
        problem = nil
        return true
    }
}

struct ShieldView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var shield = ShieldModel()
    @StateObject private var mic = StudioVoice()          // Studio's recorder: an m4a from the phone's own mic
    @State private var micFor: String? = nil              // what it's recording for: an approval's id, or "enroll"
    @State private var forgetting = false

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Shield", title: "Guarding the PC") { dismiss() }
                    statusCard
                    if let p = shield.problem ?? mic.problem { EarsNote(text: p, warn: true) }
                    if let n = shield.note { EarsNote(text: n) }
                    if !shield.needs.isEmpty {
                        ChromeCaps("Needs you")
                        ForEach(shield.needs) { a in card(a) }
                    }
                    voiceCard
                    if !shield.earlier.isEmpty {
                        ChromeCaps("Earlier")
                        ForEach(shield.earlier.prefix(40)) { a in row(a) }
                    }
                    Text("Shield runs on Rose's PC: it watches Downloads, programs running for the first time and Windows Security, and asks you before Rose sends, spends or changes the PC. Quarantine moves a file to a folder there; nothing is deleted.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { await shield.load() }
        }
        .preferredColorScheme(.dark)
        .task {
            await shield.load()
            while !Task.isCancelled {                         // Rose's approvals only wait about 3 minutes
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { break }
                if shield.busy == nil && !mic.recording { await shield.load() }
            }
        }
        .onDisappear {
            mic.onDone = { url in if let url { try? FileManager.default.removeItem(at: url) } }   // leaving sends nothing
            if mic.recording { mic.stop() }
        }
        .confirmationDialog("Forget your voice?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Forget my voice", role: .destructive) { Task { await shield.sendVoice("forget", file: nil) } }
        } message: {
            Text("Voice approvals stop until you read the 3 lines again. The Approve and Deny buttons keep working.")
        }
    }

    private var statusCard: some View {
        let calm: Bool = shield.needs.isEmpty
        return HStack(spacing: 14) {
            Image(systemName: !shield.on ? "shield.slash" : (calm ? "checkmark.shield" : "exclamationmark.shield"))
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(!shield.on ? Color.chromeText3 : (calm ? Color.chromeOnline : Color.chromeWarm))
                .frame(width: 38)
            Text(shield.loaded ? (shield.say.isEmpty ? "Waiting for Rose's PC…" : shield.say) : "Checking the PC…")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("shield.status")
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { shield.on }, set: { v in Task { await shield.act("on", on: v) } }))
                .labelsHidden()
                .tint(Color.chromeIce)
                .disabled(!shield.loaded || shield.busy != nil)
                .accessibilityLabel("Shield on")
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func card(_ a: ShieldAlert) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: a.icon)
                    .font(.system(size: 18))
                    .foregroundStyle(a.risk == "high" ? Color.chromeWarm : Color.chromeIce)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                    if !a.when.isEmpty {
                        Text(a.when)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.chromeText3)
                    }
                }
            }
            Text(a.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            if !a.path.isEmpty {
                Text(a.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.chromeText3)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            actions(a)
        }
        .padding(14)
        .chromeGlass(radius: 16)
        .opacity(shield.busy == a.id ? 0.55 : 1)
    }

    @ViewBuilder private func actions(_ a: ShieldAlert) -> some View {
        HStack(spacing: 8) {
            switch a.kind {
            case "approval":
                pill("Approve", a, "approve")
                pill("Deny", a, "deny")
            case "download":
                pill("Quarantine", a, "quarantine")
                pill("Keep", a, "keep")
            case "program":
                pill("Close it", a, "close")
                pill("It's mine", a, "mine")
            default:
                pill("Got it", a, "dismiss")
            }
        }
        if a.kind == "approval", shield.voice?.enrolled == true {
            micPill(a.id, idle: "Say yes or no")
        }
    }

    /// Tap to record, tap again (or wait) to send: 5 seconds for an answer, 12 for a line that teaches it.
    private func micPill(_ target: String, idle: String) -> some View {
        let live: Bool = mic.recording && micFor == target
        return ChromePill(title: live ? "Listening\u{2026} tap to send" : idle, trailing: live ? "stop.fill" : "mic.fill",
                          height: 36, fontSize: 13.5) {
            record(target)
        }
        .disabled(shield.busy != nil || (mic.recording && !live))
        .accessibilityIdentifier(target == "enroll" ? "shield.teach" : "shield.voice")
    }

    private func record(_ target: String) {
        if mic.recording {
            if micFor == target { mic.stop() }
            return
        }
        micFor = target
        mic.problem = nil
        mic.limit = target == "enroll" ? 12 : 5
        mic.onDone = { url in
            micFor = nil
            guard let url else { return }
            Task {
                if target == "enroll" {
                    await shield.sendVoice("enroll", file: url)
                } else {
                    await shield.sendVoice("answer", id: target, file: url)
                }
            }
        }
        mic.start()
    }

    /// Voice approvals: read 3 lines once, then answer Rose's approvals out loud. Shown once the PC says where it stands.
    @ViewBuilder private var voiceCard: some View {
        if let v = shield.voice {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .font(.system(size: 18))
                        .foregroundStyle(v.enrolled ? Color.chromeOnline : Color.chromeIce)
                        .frame(width: 24)
                    Text(v.enrolled ? "Voice approvals are on" : "Approve by voice")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.chromeText)
                }
                Text(v.enrolled
                     ? "Answer Rose's approvals out loud: a yes counts only in your voice, and a no from anyone stops it. A good recording of you could still pass, so the buttons stay the sure way."
                     : "Read 3 short lines so Shield knows your voice. Then you can answer Rose's approvals out loud, and a yes counts only from you. Recordings aren't kept, here or on the PC.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
                if v.enrolled {
                    ChromePill(title: "Forget my voice", trailing: nil, height: 32, fontSize: 12.5) { forgetting = true }
                        .disabled(shield.busy != nil || mic.recording)
                } else if !v.model {
                    EarsNote(text: "The voice model isn't on Rose's PC yet.", warn: true)
                } else if !v.nextLine.isEmpty {
                    ChromeCaps("Line \(min(v.samples + 1, v.needed)) of \(v.needed)")
                    Text("\u{201C}" + v.nextLine + "\u{201D}")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                    micPill("enroll", idle: "Record this line")
                }
            }
            .padding(14)
            .chromeGlass(radius: 16)
        }
    }

    private func pill(_ title: String, _ a: ShieldAlert, _ op: String) -> some View {
        ChromePill(title: title, trailing: nil, height: 36, fontSize: 13.5) {
            Task { await shield.act(op, id: a.id) }
        }
        .disabled(shield.busy != nil)
        .accessibilityIdentifier("shield." + op)
    }

    private func row(_ a: ShieldAlert) -> some View {
        HStack(spacing: 10) {
            Image(systemName: a.icon)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText3)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Text([a.statusWords, a.when].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.chromeText3)
            }
            Spacer(minLength: 0)
            if a.status == "quarantined" {
                ChromePill(title: "Put back", trailing: nil, height: 30, fontSize: 12) {
                    Task { await shield.act("restore", id: a.id) }
                }
                .disabled(shield.busy != nil)
            }
        }
        .padding(.vertical, 4)
    }
}
