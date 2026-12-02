import SwiftUI

// ORBIT 3.0 #29 Shield: the phone guards the PC that holds the business. Rose's PC watches Downloads, programs
// running for the first time, Windows Security's catches and her own actions waiting for an OK (send, spend, admin),
// and explains each in plain words here with the actions that fit. Nothing on the PC is deleted: quarantine is a
// folder there, and Put back undoes it. The PC side is jarvisx/orbit_shield.py (GET/POST /api/orbit/shield).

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

    /// True when the reply carried Shield's state (every successful answer does).
    private func apply(_ j: [String: Any]) -> Bool {
        guard j["alerts"] != nil || j["approvals"] != nil else { return false }
        on = j["on"] == nil || EarsAPI.flag(j["on"])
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

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Shield", title: "Guarding the PC") { dismiss() }
                    statusCard
                    if let p = shield.problem { EarsNote(text: p, warn: true) }
                    if let n = shield.note { EarsNote(text: n) }
                    if !shield.needs.isEmpty {
                        ChromeCaps("Needs you")
                        ForEach(shield.needs) { a in card(a) }
                    }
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
                if shield.busy == nil { await shield.load() }
            }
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
