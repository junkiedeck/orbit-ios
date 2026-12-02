import SwiftUI

// ORBIT 3.0 #23 Roseburg in a Box: a simulated Douglas County, built on Rose's PC from real local businesses, to try a
// price or an opening line on before anyone says it to a real owner. Tests run overnight on the PC's own model (free,
// offline). Everything here is SIMULATED, the screen always says so, and every real call in the lead tracker checks it.

@MainActor
final class TownModel: ObservableObject {
    struct Bar: Identifiable, Equatable {
        let key: String
        let words: String
        let n: Int
        var id: String { key }
    }

    struct Trade: Identifiable, Equatable {
        let trade: String
        let pct: Int
        let good: Int
        let of: Int
        var id: String { trade }
    }

    struct Sample: Identifiable, Equatable {
        let id: Int
        let who: String
        let said: String
        let outcome: String
    }

    struct Result: Equatable {
        let owners: Int
        let pct: Int
        let good: Int
        let interest: Double
        let unclear: Int
        let outcomes: [Bar]
        let objections: [Bar]
        let trades: [Trade]
        let samples: [Sample]
        let newGood: Int
        let newOf: Int
    }

    struct Test: Identifiable, Equatable {
        let id: String
        let text: String
        let kind: String           // line | price
        let status: String         // queued | running | done | failed
        let done: Int
        let of: Int
        let error: String
        let result: Result?
    }

    @Published var tests: [Test] = []
    @Published var owners = 0
    @Published var townLine = ""
    @Published var townNote = ""
    @Published var calibration = ""
    @Published var price = ""
    @Published var runsAt = "2:30 AM"
    @Published var building = false
    @Published var problem: String? = nil
    @Published var note: String? = nil
    @Published var busy = false
    @Published var loaded = false

    func load() async {
        do {
            apply(try await RoseAPI.json("/api/orbit/town", timeout: 12))
        } catch {
            problem = EarsAPI.message(error)
        }
        loaded = true
    }

    @discardableResult
    func send(_ body: [String: Any]) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let j = try await RoseAPI.json("/api/orbit/town", body: body, timeout: 15)
            apply(j)
            if (j["ok"] as? Bool) == true {
                problem = nil
                let n: String = EarsAPI.str(j["note"])
                note = n.isEmpty ? nil : n
                Haptics.select()
                return true
            }
            let err: String = EarsAPI.str(j["error"])
            problem = err.isEmpty ? "Rose's PC said no." : err
        } catch {
            problem = EarsAPI.message(error)
        }
        return false
    }

    /// Takes the PC's answer. One without tests (the PC couldn't read its own) only says what went wrong.
    private func apply(_ j: [String: Any]) {
        guard let list = j["tests"] as? [[String: Any]] else {
            let err: String = EarsAPI.str(j["error"])
            if !err.isEmpty { problem = err }
            return
        }
        tests = list.map { (d: [String: Any]) -> Test in TownModel.test(d) }
        let town: [String: Any] = j["town"] as? [String: Any] ?? [:]
        owners = Int(EarsAPI.num(town["owners"]))
        townLine = TownModel.townLine(town)
        townNote = EarsAPI.str(town["note"])
        let cal: [String: Any] = j["calibration"] as? [String: Any] ?? [:]
        calibration = EarsAPI.str(cal["words"])
        let house: [String: Any] = j["house"] as? [String: Any] ?? [:]
        price = EarsAPI.str(house["price"])
        let at: String = EarsAPI.str(j["runs_at"])
        runsAt = at.isEmpty ? "2:30 AM" : at
        building = EarsAPI.flag(j["building"])
    }

    static func townLine(_ t: [String: Any]) -> String {
        let n = Int(EarsAPI.num(t["owners"]))
        guard n > 0 else { return "" }
        let pairs: [[Any]] = t["trades"] as? [[Any]] ?? []
        let common: [String] = pairs.prefix(3).map { (p: [Any]) -> String in
            EarsAPI.str(p.first) + " (" + String(Int(EarsAPI.num(p.last))) + ")"
        }
        var s = "\(n) owners built from real Douglas County businesses."
        if !common.isEmpty { s += " Most common: " + common.joined(separator: ", ") + "." }
        let fresh = Int(EarsAPI.num(t["new"]))
        if fresh > 0 { s += " \(fresh) registered with the state last month." }
        return s
    }

    static func test(_ d: [String: Any]) -> Test {
        let p: [String: Any] = d["progress"] as? [String: Any] ?? [:]
        let r: Result? = (d["result"] as? [String: Any]).map { (x: [String: Any]) -> Result in TownModel.result(x) }
        return Test(id: EarsAPI.str(d["id"]), text: EarsAPI.str(d["text"]), kind: EarsAPI.str(d["kind"]),
                    status: EarsAPI.str(d["status"]), done: Int(EarsAPI.num(p["done"])), of: Int(EarsAPI.num(p["of"])),
                    error: EarsAPI.str(d["error"]), result: r)
    }

    static func bars(_ v: Any?) -> [Bar] {
        (v as? [[String: Any]] ?? []).map { (b: [String: Any]) -> Bar in
            Bar(key: EarsAPI.str(b["key"]), words: EarsAPI.str(b["words"]), n: Int(EarsAPI.num(b["n"])))
        }
    }

    static func result(_ r: [String: Any]) -> Result {
        let trades: [Trade] = (r["trades"] as? [[String: Any]] ?? []).map { (t: [String: Any]) -> Trade in
            Trade(trade: EarsAPI.str(t["trade"]), pct: Int(EarsAPI.num(t["pct"])), good: Int(EarsAPI.num(t["good"])),
                  of: Int(EarsAPI.num(t["of"])))
        }
        var samples: [Sample] = []
        for (i, s) in (r["samples"] as? [[String: Any]] ?? []).enumerated() {
            samples.append(Sample(id: i, who: EarsAPI.str(s["who"]), said: EarsAPI.str(s["said"]),
                                  outcome: EarsAPI.str(s["outcome"])))
        }
        let fresh: [String: Any] = r["new"] as? [String: Any] ?? [:]
        return Result(owners: Int(EarsAPI.num(r["owners"])), pct: Int(EarsAPI.num(r["pct"])),
                      good: Int(EarsAPI.num(r["good"])), interest: EarsAPI.num(r["interest"]),
                      unclear: Int(EarsAPI.num(r["unclear"])), outcomes: bars(r["outcomes"]),
                      objections: bars(r["objections"]), trades: trades, samples: samples,
                      newGood: Int(EarsAPI.num(fresh["good"])), newOf: Int(EarsAPI.num(fresh["of"])))
    }
}

struct TownView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = TownModel()
    @State private var line = ""
    @State private var open: Set<String> = []          // results showing what the owners said

    private static let ideas: [String] = ["$500 and $40 a month", "$700, then $79 a month", "$0 down, $99 a month",
                                          "Can I text you a free preview of your new site?",
                                          "Hi, I'm a web designer here in Roseburg. Who handles your website?"]

    private var waiting: [TownModel.Test] {
        model.tests.filter { (t: TownModel.Test) -> Bool in t.status == "queued" || t.status == "running" }
    }

    private var finished: [TownModel.Test] {
        model.tests.filter { (t: TownModel.Test) -> Bool in t.status == "done" || t.status == "failed" }
    }

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Roseburg in a Box", title: "Test a pitch") { dismiss() }
                    simulated
                    askCard
                    if let p = model.problem { EarsNote(text: p, warn: true) }
                    if let n = model.note { EarsNote(text: n) }
                    if !waiting.isEmpty {
                        ChromeCaps("Tonight")
                        ForEach(waiting) { t in waitingRow(t) }
                    }
                    if !finished.isEmpty {
                        ChromeCaps("Results")
                        ForEach(finished) { t in resultCard(t) }
                    }
                    Text("The town lives on Rose's PC and runs on its own model, free and offline. Its owners are simulated from real local businesses (trade, town, years licensed, website or not), and every real call in the lead tracker checks how well it guesses.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { await model.load() }
        }
        .preferredColorScheme(.dark)
        .task {
            await model.load()
            while !Task.isCancelled {                          // a test running now: watch it count up
                try? await Task.sleep(for: .seconds(10))
                if model.building || model.tests.contains(where: { $0.status == "running" }) { await model.load() }
            }
        }
    }

    private var simulated: some View {
        let words: String = model.calibration.isEmpty
            ? "Simulated owners, not real ones: treat every result as an educated guess." : model.calibration
        let town: String = !model.townLine.isEmpty ? model.townLine
            : (model.building ? "Building the town from real local businesses…" : "")
        return VStack(alignment: .leading, spacing: 8) {
            Text("SIMULATED")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Color.black)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Capsule().fill(Color.chromeWarm))
                .accessibilityIdentifier("town.simulated")
            Text(words)
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("town.status")
            if !town.isEmpty {
                Text(town)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.townNote.isEmpty { EarsNote(text: model.townNote, warn: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var askCard: some View {
        let who: String = model.owners > 0 ? "\(model.owners) simulated owners" : "The simulated owners"
        return VStack(alignment: .leading, spacing: 10) {
            Text("Say a line or a price. \(who) hear it tonight at \(model.runsAt).")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
            TextField("", text: $line, prompt: Text("“$500 and $40 a month”, or your opening line")
                        .foregroundColor(Color.chromeText3), axis: .vertical)
                .lineLimit(2...5)
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeText)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                .accessibilityIdentifier("town.line")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TownView.ideas, id: \.self) { idea in
                        Button(idea) { line = idea }
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText2)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
            }
            ChromePill(title: model.busy ? "Asking the PC…" : "Test it tonight", trailing: "moon.stars", height: 44,
                       fontSize: 15) { submit() }
                .disabled(model.busy || line.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                .accessibilityIdentifier("town.test")
            if !model.price.isEmpty {
                Text("A price is heard after the house opener and “what does it cost?”. The price now: \(model.price).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.chromeText3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func waitingRow(_ t: TownModel.Test) -> some View {
        let running: Bool = t.status == "running"
        let detail: String = running ? (t.of > 0 ? "Running now: \(t.done) of \(t.of) owners" : "Running now")
                                     : "Tonight at \(model.runsAt)"
        let label: String = "Delete this test"
        return HStack(spacing: 12) {
            Image(systemName: t.kind == "price" ? "dollarsign.circle" : "text.bubble")
                .font(.system(size: 17))
                .foregroundStyle(Color.chromeIce)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.text)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(3)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
            }
            Spacer(minLength: 0)
            if running {
                ProgressView().tint(Color.chromeIce)
            } else {
                Button {
                    Task { await model.send(["op": "delete", "id": t.id]) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(label)
                .disabled(model.busy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .chromeGlass(radius: 12)
    }

    private func resultCard(_ t: TownModel.Test) -> some View {
        let title: String = t.kind == "price" ? "Price: \(t.text)" : "“\(t.text)”"
        let label: String = "Delete this result"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    Task { await model.send(["op": "delete", "id": t.id]) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(label)
                .disabled(model.busy)
            }
            if let r = t.result {
                headline(r)
                outcomeBar(r)
                legend(r)
                if !r.objections.isEmpty { list("Top objections", TownView.rows(r.objections)) }
                if !r.trades.isEmpty { list("By trade", TownView.rows(r.trades)) }
                samples(t, r)
            } else {
                EarsNote(text: t.error.isEmpty ? "This test didn't finish." : t.error, warn: true)
            }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func headline(_ r: TownModel.Result) -> some View {
        let fresh: String = r.newOf > 0 ? " · new businesses \(r.newGood) of \(r.newOf)" : ""
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(r.pct)%")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.chromeIce)
            VStack(alignment: .leading, spacing: 2) {
                Text("of \(r.owners) simulated owners wanted more")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText)
                Text(String(format: "Interest %.1f of 10", r.interest) + fresh)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
            }
        }
    }

    private func outcomeBar(_ r: TownModel.Result) -> some View {
        let sum: Int = r.outcomes.reduce(0) { (s: Int, o: TownModel.Bar) -> Int in s + o.n }
        let total = CGFloat(max(1, sum))
        return GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(r.outcomes) { o in
                    Rectangle()
                        .fill(TownView.color(o.key))
                        .frame(width: g.size.width * CGFloat(o.n) / total)
                }
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
    }

    private func legend(_ r: TownModel.Result) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(r.outcomes.reversed())) { o in
                HStack(spacing: 8) {
                    Circle()
                        .fill(TownView.color(o.key))
                        .frame(width: 8, height: 8)
                    Text(o.words)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText2)
                    Spacer(minLength: 0)
                    Text("\(o.n)")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Color.chromeText2)
                }
            }
        }
    }

    private func list(_ caps: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ChromeCaps(caps)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    Text(row.0)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.chromeText)
                    Spacer(minLength: 0)
                    Text(row.1)
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(Color.chromeText2)
                }
            }
        }
    }

    private func samples(_ t: TownModel.Test, _ r: TownModel.Result) -> some View {
        let shown: Bool = open.contains(t.id)
        return VStack(alignment: .leading, spacing: 8) {
            if !r.samples.isEmpty {
                Button {
                    open.formSymmetricDifference([t.id])
                } label: {
                    HStack(spacing: 6) {
                        Text(shown ? "Hide what they said" : "What they said (\(r.samples.count))")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeIce)
                        Image(systemName: shown ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.chromeIce)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if shown {
                    ForEach(r.samples) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: TownView.capitalized(s.who) + " · " + s.outcome)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.chromeText3)
                            Text(verbatim: "“\(s.said)”")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.chromeText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if r.unclear > 0 {
                Text("\(r.unclear) answer\(r.unclear == 1 ? " was" : "s were") unclear and aren't counted.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.chromeText3)
            }
        }
    }

    static func rows(_ bars: [TownModel.Bar]) -> [(String, String)] {
        bars.map { (b: TownModel.Bar) -> (String, String) in (b.words, String(b.n)) }
    }

    static func rows(_ trades: [TownModel.Trade]) -> [(String, String)] {
        trades.map { (t: TownModel.Trade) -> (String, String) in (t.trade, "\(t.good) of \(t.of) (\(t.pct)%)") }
    }

    static func capitalized(_ s: String) -> String {
        guard let first = s.first else { return s }
        return String(first).uppercased() + String(s.dropFirst())
    }

    static func color(_ key: String) -> Color {
        switch key {
        case "yes_meeting": return Color.chromeIce
        case "wants_info": return Color.chromeIce.opacity(0.55)
        case "maybe_later": return Color.white.opacity(0.28)
        case "not_interested": return Color.chromeWarm.opacity(0.55)
        default: return Color.chromeWarm
        }
    }

    private func submit() {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 3, !model.busy else { return }
        Task {
            if await model.send(["op": "test", "text": t]) { line = "" }
        }
    }
}
