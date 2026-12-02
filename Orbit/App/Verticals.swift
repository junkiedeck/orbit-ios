import Charts
import SwiftUI
import UIKit

// ORBIT HOLO (2026-11-28): X-Ray, Deal Analyzer and Markets on a still holo stage, with holo glass cards, crystal
// orb buttons and gauges that glow violet and ice. The shared helpers at the bottom (VerticalsStage,
// VerticalsOrbClose, verticalsCrystalCapsule) are used by the other re-skinned screens too.

// MARK: - Website X-Ray: what's wrong with a business's site, in plain English, mapped to what we actually sell.

struct XRayView: View {
    let name: String
    let url: String
    @Environment(\.dismiss) private var dismiss
    @State private var data: [String: Any]?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        ZStack {
            VerticalsStage(hero: .orb, tint: .holoBlue)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if loading { scanner } else if let e = error { errorCard(e) } else if let d = data { report(d) }
                }
                .padding(18)
            }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HoloLabel("Website X-Ray", tint: .holoIce)
                HoloTitle(name, size: 24)
                    .lineLimit(2)
                Text(url)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.holoLilac.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer()
            VerticalsOrbClose { dismiss() }
        }
    }

    /// A violet scan beam sweeping a wireframe page while the PC runs the test (30 fps, only while loading).
    private var scanner: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let w: CGFloat = size.width
                let h: CGFloat = size.height
                for i in 0..<9 {
                    let y: CGFloat = CGFloat(i) * h / 9 + 10
                    let width: CGFloat = w * (i % 3 == 0 ? 0.55 : 0.85)
                    let rect = CGRect(x: 16, y: y, width: width, height: i % 3 == 0 ? 18 : 8)
                    let bar = Path(roundedRect: rect, cornerRadius: 4)
                    ctx.fill(bar, with: .color(Color.holoLilac.opacity(0.10)))
                    ctx.stroke(bar, with: .color(Color.holoLilac.opacity(0.2)), lineWidth: 0.5)
                }
                let ly: CGFloat = CGFloat((sin(t * 1.6) + 1) / 2) * h
                let band = Gradient(colors: [Color.holoViolet.opacity(0), Color.holoViolet.opacity(0.3), Color.holoViolet.opacity(0)])
                ctx.fill(Path(CGRect(x: 0, y: ly - 28, width: w, height: 56)),
                         with: .linearGradient(band, startPoint: CGPoint(x: 0, y: ly - 28), endPoint: CGPoint(x: 0, y: ly + 28)))
                let beam = Gradient(colors: [Color.holoIce.opacity(0), Color.holoIce, Color.holoIce.opacity(0)])
                ctx.fill(Path(CGRect(x: 0, y: ly - 1, width: w, height: 2)),
                         with: .linearGradient(beam, startPoint: CGPoint(x: 0, y: ly), endPoint: CGPoint(x: w, y: ly)))
            }
        }
        .frame(height: 260)
        .holoGlass(20, tint: .holoBlue)
        .overlay(alignment: .bottom) {
            HoloLabel("Scanning speed, Google and trust", tint: .holoIce)
                .padding(14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scanning speed, Google and trust")
    }

    private func errorCard(_ e: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(e).font(.callout).foregroundStyle(Color.orbitWarm)
            Button { Task { await load() } } label: {
                Text("Try again")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .verticalsCrystalCapsule()
            }
            .buttonStyle(PressScale())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(18, tint: .orbitWarm)
    }

    private func report(_ d: [String: Any]) -> some View {
        let scores = d["scores"] as? [String: Any] ?? [:]
        let metrics = d["metrics"] as? [String: Any] ?? [:]
        let issues = d["issues"] as? [[String: Any]] ?? []
        let perf = scores["performance"] as? Int
        let seo = scores["seo"] as? Int
        let trust = scores["best_practices"] as? Int
        let secs = (metrics["lcp_s"] as? Double) ?? (metrics["speed_index_s"] as? Double)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                XRayGauge(label: "SPEED", value: perf)
                XRayGauge(label: "GOOGLE", value: seo)
                XRayGauge(label: "TRUST", value: trust)
            }
            .padding(.vertical, 14)
            .holoGlass(22, tint: .holoBlue)
            if let s = secs {
                Text(String(format: "Loads in %.1f s on a phone. Google wants under 2.5 s.", s))
                    .font(.callout).foregroundStyle(s > 2.5 ? Color.orbitHot : Color.holoIce)
            }
            if !issues.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HoloLabel("What's costing them customers", tint: .orbitHot)
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, i in
                        VStack(alignment: .leading, spacing: 2) {
                            Label {
                                Text(i["title"] as? String ?? "")
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orbitHot)
                            }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            if let det = i["detail"] as? String, !det.isEmpty {
                                Text(det).font(.caption).foregroundStyle(Color.holoIce.opacity(0.6)).padding(.leading, 28)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .holoGlass(18, tint: .holoMagenta)
            } else {
                Text("No big problems found. Pitch Google Profile and Google Boost instead of a new site.")
                    .font(.callout).foregroundStyle(Color.holoIce)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .holoGlass(18, tint: .holoBlue)
            }
            VStack(alignment: .leading, spacing: 8) {
                HoloLabel("What we'd fix")
                if (perf ?? 100) < 60 || (seo ?? 100) < 70 {
                    offer("Business Site", "$700 setup + $79/mo: fast, built for phones, set up for Google")
                }
                offer("Google Profile Setup", "$149 one-time: show up on Google Maps")
                offer("Google Boost", "$99/mo: stay on top of local search")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .holoGlass(18, tint: .holoViolet)
            Button { textReport(issues: issues, perf: perf) } label: {
                Label("Text them this report", systemImage: "message.fill")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(minHeight: 50)
                    .verticalsCrystalCapsule()
            }
            .buttonStyle(PressScale())
            Text((d["source"] as? String) == "pagespeed" ? "Source: Google PageSpeed Insights (mobile)."
                 : "Quick check by Rose's PC (Google's full test is busy right now).")
                .font(.caption2).foregroundStyle(Color.holoLilac.opacity(0.55))
        }
    }

    private func offer(_ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text(d).font(.caption).foregroundStyle(Color.roseGold.opacity(0.9))
        }
    }

    private func textReport(issues: [[String: Any]], perf: Int?) {
        let top = issues.prefix(3).compactMap { $0["title"] as? String }.joined(separator: "; ")
        var body = "Hi, it's Ethan with Umpqua Web Works. I ran a free check on your website"
        if let p = perf { body += " (speed score \(p)/100)" }
        body += top.isEmpty ? ". It looks solid!" : ". A few things are costing you customers: \(top)."
        body += " Happy to show you a quick fix: 541-315-5627"
        var ok = CharacterSet.urlQueryAllowed
        ok.remove(charactersIn: "&+=?#")
        if let u = URL(string: "sms:&body=" + (body.addingPercentEncoding(withAllowedCharacters: ok) ?? "")) {
            UIApplication.shared.open(u)
        }
    }

    private func load() async {
        await MainActor.run { loading = true; error = nil }
        var ok = CharacterSet.urlQueryAllowed
        ok.remove(charactersIn: "&+=?#")
        let q = url.addingPercentEncoding(withAllowedCharacters: ok) ?? url
        do {
            let j = try await RoseAPI.json("/api/orbit/xray?url=" + q, timeout: 120)
            await MainActor.run {
                loading = false
                if (j["ok"] as? Bool) == true { data = j } else { error = (j["error"] as? String) ?? "The X-ray didn't finish." }
            }
        } catch {
            await MainActor.run {
                loading = false
                self.error = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            }
        }
    }
}

/// A score as a crystal gauge: a violet-to-score-colour arc with a soft glow band around a small glass orb.
struct XRayGauge: View {
    let label: String
    let value: Int?
    @State private var shown = 0.0

    private var color: Color {
        guard let v = value else { return .white.opacity(0.4) }
        return v >= 80 ? .orbitGood : v >= 50 ? .orbitWarm : .orbitHot
    }

    var body: some View {
        let arc = AngularGradient(colors: [Color.holoViolet, color, Color.holoIce], center: .center)
        let end = CGFloat(shown)
        return VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.holoViolet.opacity(0.16), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: end)
                    .stroke(color.opacity(0.22), style: StrokeStyle(lineWidth: 15, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle()
                    .trim(from: 0, to: end)
                    .stroke(arc, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle()
                    .fill(Holo.orbFill(color))
                    .padding(13)
                Circle()
                    .strokeBorder(Holo.rim, lineWidth: 0.8)
                    .padding(13)
                Text(value.map { "\($0)" } ?? "–")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: 84, height: 84)
            HoloLabel(label)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value.map { "\($0) out of 100" } ?? "No score")
        .onAppear { withAnimation(.easeOut(duration: 1.1)) { shown = Double(value ?? 0) / 100 } }
    }
}

// MARK: - Deal Analyzer: the math on a house, flip or rent. ORBIT only does the math.

struct DealAnalyzerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var arv: Double = 260_000
    @State private var repairs: Double = 35_000
    @State private var price: Double = 150_000
    @State private var rent: Double = 1_850
    @State private var costs: Double = 380
    @State private var loan = true
    @State private var rate: Double = 7.5

    private var mao: Double { arv * 0.70 - repairs }
    private var flipProfit: Double { arv - price - repairs - arv * 0.10 }
    private var cashIn: Double { loan ? (price + repairs) * 0.20 + repairs * 0.8 : price + repairs }
    private var payment: Double {
        guard loan else { return 0 }
        let p = price * 0.80, r = rate / 100 / 12, n = 360.0
        return r > 0 ? p * r / (1 - pow(1 + r, -n)) : p / n
    }
    private var cashFlow: Double { rent - costs - rent * 0.10 - payment }
    private var capRate: Double { (rent - costs - rent * 0.10) * 12 / max(1, price + repairs) * 100 }
    private var coc: Double { cashFlow * 12 / max(1, cashIn) * 100 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    verdict
                    group("THE HOUSE") {
                        slider("After-repair value (ARV)", $arv, 50_000...800_000, 5_000)
                        slider("Repairs", $repairs, 0...200_000, 1_000)
                        slider("Asking / your price", $price, 20_000...700_000, 5_000)
                    }
                    group("FLIP OR WHOLESALE") {
                        row("Max offer (70% rule)", money(mao), mao >= price ? .orbitGood : .orbitHot)
                        row("Flip profit (after ~10% costs)", money(flipProfit), flipProfit > 0 ? .orbitGood : .orbitHot)
                        Text("70% rule: ARV × 0.70 − repairs. Offer at or under it to leave room for profit.")
                            .font(.caption).foregroundStyle(Color.holoIce.opacity(0.55))
                    }
                    group("RENT IT") {
                        slider("Monthly rent", $rent, 500...6_000, 25)
                        slider("Taxes + insurance / month", $costs, 0...2_000, 10)
                        Toggle("Loan: 20% down, 30 years", isOn: $loan)
                            .tint(.holoViolet)
                            .foregroundStyle(.white)
                        if loan { slider("Interest rate %", $rate, 3...12, 0.125, money: false) }
                        row("Cash flow / month (10% upkeep)", money(cashFlow), cashFlow > 0 ? .orbitGood : .orbitHot)
                        row("Cap rate", String(format: "%.1f%%", capRate), capRate >= 7 ? .orbitGood : .orbitWarm)
                        row("Cash-on-cash return", String(format: "%.1f%%", coc), coc >= 8 ? .orbitGood : .orbitWarm)
                    }
                    Text("Oregon law: wholesaling a home (selling your contract on it) needs Oregon Real Estate Agency registration (since July 1, 2025) or a broker license. ORBIT only does the math, it isn't legal or financial advice.")
                        .font(.caption).foregroundStyle(Color.orbitWarm).padding(14).holoGlass(16, tint: .orbitWarm)
                }
                .padding(18)
            }
            .background { VerticalsStage(hero: .orb, tint: .holoViolet) }
            .navigationTitle("Deal Analyzer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HoloLabel("Deal Analyzer", tint: .holoIce)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .tint(.holoLilac)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var verdict: some View {
        let good = price <= mao || cashFlow > 150
        let tint: Color = good ? .orbitGood : .orbitHot
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(Holo.orbFill(tint, active: true))
                Circle().strokeBorder(Holo.rim, lineWidth: 1)
                Image(systemName: good ? "checkmark.seal.fill" : "xmark.seal.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [Color.white, tint], startPoint: .top, endPoint: .bottom))
            }
            .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(good ? "THE NUMBERS WORK" : "PASS AT THIS PRICE")
                    .font(.headline).tracking(1)
                    .foregroundStyle(Holo.title)
                Text(good ? "Under the 70% max or it cash-flows." : "Offer \(money(mao)) or less, or find more rent.")
                    .font(.caption).foregroundStyle(Color.holoIce.opacity(0.75))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(20, tint: good ? .holoBlue : .orbitHot)
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HoloLabel(title)
            content()
        }
        .padding(16)
        .holoGlass(18)
    }

    private func slider(_ label: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, money isMoney: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline).foregroundStyle(Color.holoIce.opacity(0.8))
                Spacer()
                Text(isMoney ? money(v.wrappedValue) : String(format: "%.3g", v.wrappedValue))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isMoney ? Color.roseGold : Color.holoIce)
            }
            Slider(value: v, in: range, step: step).tint(.holoViolet)
        }
    }

    private func row(_ label: String, _ value: String, _ c: Color) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(Color.holoIce.opacity(0.8))
            Spacer()
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(c)
        }
    }

    private func money(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.maximumFractionDigits = 0
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: v)) ?? "$\(Int(v))"
    }
}

// MARK: - Markets: six market moons orbiting a crystal core. Paper money only.

struct MarketsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items: [[String: Any]] = []
    @State private var error: String?
    @State private var pick = 0

    var body: some View {
        ZStack {
            // the moons below are this screen's orb, so the stage keeps only its floor, rings, beam and stars
            VerticalsStage(hero: .none, tint: .holoBlue)
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            HoloLabel("Markets", tint: .holoIce)
                            Text("PAPER MONEY ONLY")
                                .font(.caption2.weight(.heavy)).tracking(2)
                                .foregroundStyle(Color.roseGold)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .holoGlass(12, tint: .roseGold)
                        }
                        Spacer()
                        VerticalsOrbClose { dismiss() }
                    }
                    moons.frame(height: 300)
                    if let e = error {
                        Text(e).font(.callout).foregroundStyle(Color.orbitWarm)
                    } else if items.indices.contains(pick) {
                        card(items[pick])
                    } else {
                        ProgressView().tint(.holoLilac)
                    }
                    Text("Learning and paper trading only. Nothing here is financial advice, and real money stays off.")
                        .font(.caption2).foregroundStyle(Color.holoLilac.opacity(0.55)).multilineTextAlignment(.center)
                }
                .padding(18)
            }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    /// The moons around a crystal core: green = trend up, red = trend down; size grows with the 30-day move.
    /// Tap the names to switch. 30 fps: the orbit is this screen's hero.
    private var moons: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                let t: Double = tl.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let halo = Gradient(colors: [Color.holoViolet.opacity(0.45), Color.holoViolet.opacity(0)])
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 80, y: c.y - 80, width: 160, height: 160)),
                             with: .radialGradient(halo, center: c, startRadius: 20, endRadius: 80))
                    let core = Gradient(colors: [Color.holoIce, Color.holoLilac, Color.holoViolet, Color.holoNight])
                    let lit = CGPoint(x: c.x - 10, y: c.y - 12)
                    let coreRect = CGRect(x: c.x - 34, y: c.y - 34, width: 68, height: 68)
                    ctx.fill(Path(ellipseIn: coreRect), with: .radialGradient(core, center: lit, startRadius: 0, endRadius: 46))
                    ctx.stroke(Path(ellipseIn: coreRect), with: .color(Color.white.opacity(0.55)), lineWidth: 1)
                    for (i, m) in items.enumerated() {
                        let r = CGFloat(70 + i * 18)
                        let a = t * (0.35 - Double(i) * 0.03) + Double(i) * 1.05
                        let p = CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r * 0.55)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.55, width: r * 2, height: r * 1.1)),
                                   with: .color(Color.holoLilac.opacity(i == pick ? 0.3 : 0.1)), lineWidth: 1)
                        let up = ((m["signal"] as? [String: Any])?["inTrade"] as? Bool) ?? false
                        let move = abs((m["change30d"] as? Double) ?? 0)
                        let rad = CGFloat(7 + min(10, move / 3)) * (i == pick ? 1.4 : 1)
                        let col: Color = up ? .orbitGood : .orbitHot
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad * 2, y: p.y - rad * 2, width: rad * 4, height: rad * 4)),
                                 with: .radialGradient(Gradient(colors: [col.opacity(0.45), .clear]), center: p, startRadius: 0, endRadius: rad * 2))
                        let moon = Gradient(colors: [Color.white, col, col.opacity(0.6)])
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
                                 with: .radialGradient(moon, center: CGPoint(x: p.x - rad * 0.3, y: p.y - rad * 0.3),
                                                       startRadius: 0, endRadius: rad * 1.3))
                        ctx.draw(Text(m["name"] as? String ?? "").font(.system(size: 9, weight: .semibold)).foregroundColor(Color.holoIce.opacity(0.85)),
                                 at: CGPoint(x: p.x, y: p.y + rad + 9))
                    }
                }
            }
            .accessibilityHidden(true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, m in
                        Button { Haptics.select(); pick = i } label: {
                            chip(m["name"] as? String ?? "", on: i == pick)
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func chip(_ name: String, on: Bool) -> some View {
        let text = Text(name)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
        if on {
            text.verticalsCrystalCapsule()
        } else {
            text.holoGlass(22, tint: .holoBlue)
        }
    }

    private func card(_ m: [String: Any]) -> some View {
        let spark = m["spark"] as? [Double] ?? []
        let sig = m["signal"] as? [String: Any] ?? [:]
        let up = (sig["inTrade"] as? Bool) ?? false
        let d1 = (m["change1d"] as? Double) ?? 0
        let d30 = (m["change30d"] as? Double) ?? 0
        let trend: Color = up ? .orbitGood : .orbitHot
        let line = LinearGradient(colors: [Color.holoViolet, trend], startPoint: .leading, endPoint: .trailing)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(m["name"] as? String ?? "").font(.title2.weight(.light)).foregroundStyle(Holo.title)
                Spacer()
                Text(String(format: "$%.2f", (m["price"] as? Double) ?? 0)).font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.roseGold)
            }
            HStack(spacing: 14) {
                Text(String(format: "1 day %+.1f%%", d1)).foregroundStyle(d1 >= 0 ? Color.orbitGood : Color.orbitHot)
                Text(String(format: "30 days %+.1f%%", d30)).foregroundStyle(d30 >= 0 ? Color.orbitGood : Color.orbitHot)
            }
            .font(.caption.monospacedDigit())
            if spark.count > 1 {
                Chart {
                    ForEach(Array(spark.enumerated()), id: \.offset) { i, v in
                        LineMark(x: .value("Week", i), y: .value("Price", v))
                            .foregroundStyle(line)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.catmullRom)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks { _ in
                        AxisGridLine().foregroundStyle(Color.holoLilac.opacity(0.14))
                        AxisValueLabel().foregroundStyle(Color.holoLilac.opacity(0.7))
                    }
                }
                .chartYScale(domain: (spark.min() ?? 0)...(spark.max() ?? 1))
                .frame(height: 120)
            }
            Label(sig["line"] as? String ?? "", systemImage: up ? "arrow.up.right.circle.fill" : "pause.circle.fill")
                .font(.subheadline).foregroundStyle(up ? Color.orbitGood : Color.orbitWarm)
            if let proof = sig["proof"] as? String, !proof.isEmpty {
                Text("Autopilot backtest 2021-26: \(proof) (paper)").font(.caption).foregroundStyle(Color.roseGold)
            }
        }
        .padding(16)
        .holoGlass(20, tint: up ? .holoBlue : .holoMagenta)
    }

    private func load() async {
        do {
            let j = try await RoseAPI.json("/api/orbit/markets", timeout: 60)
            await MainActor.run {
                items = j["markets"] as? [[String: Any]] ?? []
                error = items.isEmpty ? ((j["error"] as? String) ?? "No market data yet.") : nil
            }
        } catch {
            await MainActor.run { self.error = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer." }
        }
    }
}

// MARK: - ORBIT HOLO helpers shared by the re-skinned screens (Money, Crew, Brain Lab, Timelapse, X-Ray, Deals, Markets)

/// A still holo stage behind a scrolling screen (rendered once, zero ongoing cost) with a soft scrim so text stays
/// readable over it.
struct VerticalsStage: View {
    var hero: HoloHero = .orb
    var tint: Color = .holoViolet
    var camera: HoloStageCamera = .standard

    var body: some View {
        let scrim = LinearGradient(colors: [Color.holoVoid.opacity(0.1), Color.holoVoid.opacity(0.35), Color.holoVoid.opacity(0.7)],
                                   startPoint: .top, endPoint: .bottom)
        return ZStack {
            HoloStage(hero: hero, tint: tint, still: true, camera: camera)
            scrim
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The round glass close button (mood board: the small crystal orbs around the core). 44 pt target.
struct VerticalsOrbClose: View {
    var label: String = "Close"
    var size: CGFloat = 38
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                Circle().fill(Holo.orbFill(.holoViolet))
                Circle().strokeBorder(Holo.rim, lineWidth: 1)
                Circle()
                    .trim(from: 0.58, to: 0.86)
                    .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .padding(4)
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac], startPoint: .top, endPoint: .bottom))
            }
            .frame(width: size, height: size)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }
}

/// A lit crystal capsule for primary actions: violet-to-blue glass with a top sheen and the bright holo rim.
struct VerticalsCrystalCapsule: ViewModifier {
    var tint: Color = .holoViolet

    func body(content: Content) -> some View {
        let fill = LinearGradient(colors: [tint.opacity(0.9), Color.holoBlue.opacity(0.8)], startPoint: .leading, endPoint: .trailing)
        let sheen = LinearGradient(colors: [Color.white.opacity(0.3), Color.white.opacity(0)], startPoint: .top, endPoint: .center)
        return content
            .background {
                ZStack {
                    Capsule().fill(fill)
                    Capsule().fill(sheen)
                }
            }
            .overlay { Capsule().strokeBorder(Holo.rim, lineWidth: 1) }
    }
}

extension View {
    /// ORBIT HOLO primary action capsule (see VerticalsCrystalCapsule).
    func verticalsCrystalCapsule(_ tint: Color = .holoViolet) -> some View {
        modifier(VerticalsCrystalCapsule(tint: tint))
    }
}
