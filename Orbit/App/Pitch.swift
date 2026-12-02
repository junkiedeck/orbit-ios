import ARKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import WebKit

// MARK: - SHOW MODE (the closer). Ethan walks in and turns the phone around. The owner sees their own new website
// glowing in a phone frame, a QR code to take it with them, the real plans with pay links, and a text-me-the-link
// button. The last page has a small "For you" panel where Ethan logs how the visit went (POST /api/call).
// Entry: PitchView(biz:siteURL:) presented full screen. PitchLink.preview(for:) runs the Site Studio quick build.

struct PitchView: View {
    let biz: Biz
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var page: Int? = 0
    @State private var shown = false

    // the preview site
    @State private var building = false
    @State private var buildNote: String?
    @State private var siteState = 0              // 0 loading, 1 showing, 2 failed
    @State private var reloadToken = 0
    @State private var fullSite = false
    @State private var showAR = false             // their new site floating on their own storefront

    // plans
    @State private var payPlan: PitchPlan?

    // Ethan's visit log
    @State private var logging: String?
    @State private var logNote: String?
    @State private var logOK = false
    @State private var logFailed: PitchOutcome?
    @State private var asking = false
    @State private var saidYes = false
    @State private var burstAt: Date?

    init(biz: Biz, siteURL: URL?) {
        self.biz = biz
        _url = State(initialValue: siteURL)
    }

    var body: some View {
        ZStack {
            PitchBackdrop(accent: accent, still: fullSite || payPlan != nil)     // fully covered: stop drawing it

            VStack(spacing: 0) {
                topBar
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        sitePage.containerRelativeFrame(.horizontal).id(0)
                        takePage.containerRelativeFrame(.horizontal).id(1)
                        plansPage.containerRelativeFrame(.horizontal).id(2)
                        nextPage.containerRelativeFrame(.horizontal).id(3)
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $page)
                .scrollIndicators(.hidden)
                tabs
            }
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.96)

            if fullSite, let u = url {
                fullScreenSite(u).transition(.opacity)
            }
            if let p = payPlan {
                PitchPayView(plan: p) {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { payPlan = nil }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let d = burstAt {
                PitchBurst(start: d).allowsHitTesting(false)
                PitchWelcome().allowsHitTesting(false)
            }
        }
        .background(Color.holoVoid.ignoresSafeArea())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onChange(of: page) { _, _ in Haptics.select() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true      // the owner is reading: don't let the screen lock
            SoundFX.shared.play(.swell, volume: 0.7)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            withAnimation(.easeOut(duration: 0.7)) { shown = true }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var accent: Color {
        switch page ?? 0 {
        case 1: return .holoViolet
        case 2: return .holoMagenta
        case 3: return .holoLilac
        default: return .holoBlue
        }
    }

    // MARK: chrome

    private var topBar: some View {
        HStack {
            HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 36) { dismiss() }
                .accessibilityLabel("Close show mode")
            Spacer()
            Text("UMPQUA WEB WORKS").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(4)
                .foregroundStyle(Holo.title)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in
                let on = (page ?? 0) == i
                Button { go(i) } label: {
                    Text(PitchPaint.tabNames[i].uppercased())
                        .font(.system(size: 11, weight: on ? Font.Weight.semibold : Font.Weight.regular, design: .monospaced))
                        .tracking(1.5)
                        .foregroundStyle(on ? Color.white : Color.holoIce.opacity(0.65))
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .pitchCrystal(Capsule(style: .continuous), tint: on ? .holoViolet : .holoBlue, lit: on)
                        .padding(.vertical, 5)                  // 44 pt tall to the finger
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
            }
        }
        .padding(.top, 1).padding(.bottom, 3)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: page)
    }

    private func header(_ kicker: String, _ title: String, sub: String) -> some View {
        VStack(spacing: 8) {
            Text(kicker).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(4)
                .foregroundStyle(Color.holoLilac)
            Text(title).font(.system(size: 32, weight: .ultraLight)).tracking(1).foregroundStyle(Holo.title)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
            Text(sub).font(.callout).foregroundStyle(Color.holoIce.opacity(0.65)).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
    }

    private func bigButton(_ title: String, _ icon: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(title, systemImage: icon).font(.headline)
                .foregroundStyle(filled ? Color.white : Color.holoIce)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .pitchCrystal(Capsule(style: .continuous), tint: filled ? .holoViolet : .holoBlue, lit: filled)
        }
        .buttonStyle(PressScale())
    }

    private func smallPill(_ title: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            act()
        } label: {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .pitchCrystal(Capsule(style: .continuous), tint: .holoBlue, lit: false)
        }
        .buttonStyle(PressScale())
    }

    // MARK: page 1: "Your new website" in a glowing phone

    private var sitePage: some View {
        GeometryReader { g in
            let w = max(120, min(g.size.width * 0.68, max(140, (g.size.height - 190) / 2.05)))
            VStack(spacing: 12) {
                VStack(spacing: 5) {
                    Text("PRESENTING").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(5)
                        .foregroundStyle(Color.holoLilac)
                    Text("Your new website").font(.system(size: 30, weight: .ultraLight)).tracking(1)
                        .foregroundStyle(Holo.title)
                    Text(biz.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.holoIce)
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 24)
                }
                PitchTilt {
                    PitchPhone(width: w, still: (page ?? 0) != 0 || fullSite || payPlan != nil) { screen }
                }
                siteActions
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    @ViewBuilder private var screen: some View {
        if let u = url {
            ZStack {
                PitchWeb(url: u, reload: reloadToken, onLoad: { ok in
                    withAnimation(.easeOut(duration: 0.6)) { siteState = ok ? 1 : 2 }
                })
                if siteState == 0 {
                    PitchConstruct(title: "Loading your site…").transition(.opacity)
                }
                if siteState == 2 {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 28, weight: .light)).foregroundStyle(Color.orbitWarm)
                        Text("The preview didn't load.").font(.callout.weight(.semibold)).foregroundStyle(.white)
                        Button {
                            siteState = 0
                            reloadToken += 1
                        } label: {
                            Text("Try again").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 18).padding(.vertical, 12)
                                .pitchCrystal(Capsule(style: .continuous), tint: .holoBlue)
                        }
                        .buttonStyle(PressScale())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.holoVoid.opacity(0.9))
                }
            }
            .task(id: "\(u.absoluteString)#\(reloadToken)") {
                // a heavy 3D site can be slow to report "finished": never leave the owner staring at the loader
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if siteState == 0 { withAnimation(.easeOut(duration: 0.6)) { siteState = 1 } }
            }
        } else if building {
            PitchConstruct(title: "Building \(biz.name)…")
        } else {
            buildPrompt
        }
    }

    private var buildPrompt: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "sparkles").font(.system(size: 34, weight: .light))
                .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac, Color.holoViolet],
                                                startPoint: .top, endPoint: .bottom))
            Text("Let's build it\nright now").font(.system(size: 22, weight: .ultraLight)).foregroundStyle(Holo.title)
                .multilineTextAlignment(.center)
            Text("Made from your real business info in seconds.").font(.caption).foregroundStyle(Color.holoIce.opacity(0.62))
                .multilineTextAlignment(.center)
            Button(action: build) {
                Label("Build it now", systemImage: "wand.and.stars").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .pitchCrystal(Capsule(style: .continuous), tint: .holoViolet)
            }
            .buttonStyle(PressScale())
            if let n = buildNote {
                Text(n).font(.caption2).foregroundStyle(Color.orbitHot).multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color.holoNight, Color.holoVoid], startPoint: .top, endPoint: .bottom))
    }

    private var siteActions: some View {
        HStack(spacing: 10) {
            if url != nil {
                smallPill("Full screen", "arrow.up.left.and.arrow.down.right") {
                    withAnimation(.easeInOut(duration: 0.35)) { fullSite = true }
                }
            }
            if url != nil, ARWorldTrackingConfiguration.isSupported {
                smallPill("On their building", "arkit") {
                    Haptics.ignite()
                    showAR = true
                }
            }
            smallPill("Take it with you", "qrcode") { go(1) }
        }
        .fullScreenCover(isPresented: $showAR) {
            if let u = url {
                StorefrontARView(siteURL: u, businessName: biz.name)
            }
        }
    }

    private func fullScreenSite(_ u: URL) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            PitchWeb(url: u)
                .ignoresSafeArea(edges: .bottom)
            HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 38) {
                withAnimation(.easeInOut(duration: 0.3)) { fullSite = false }
            }
            .padding(.leading, 10).padding(.top, 2)      // top-left: sites keep their Call button top-right
            .accessibilityLabel("Back to show mode")
        }
    }

    // MARK: page 2: take it with you (QR + text me the link)

    private var takePage: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            header("TAKE IT WITH YOU", "Open it on your phone", sub: "Point your camera at the code.")
            if let u = url {
                PitchQRCard(text: u.absoluteString, size: 220, accent: .holoBlue)
                    .padding(.vertical, 14)
                Text(u.host ?? "").font(.caption.monospaced()).foregroundStyle(Color.holoLilac.opacity(0.7)).lineLimit(1)
                VStack(spacing: 10) {
                    bigButton("Text me the link", "message.fill", filled: true) { textLink(to: "") }
                    if !biz.phone.isEmpty {
                        bigButton("Text it to \(biz.phone)", "bubble.left.fill", filled: false) { textLink(to: biz.phone) }
                    }
                }
                .padding(.horizontal, 28)
            } else {
                notBuilt
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var notBuilt: some View {
        VStack(spacing: 14) {
            Image(systemName: "qrcode").font(.system(size: 64, weight: .ultraLight))
                .foregroundStyle(LinearGradient(colors: [Color.holoIce.opacity(0.8), Color.holoViolet.opacity(0.5)],
                                                startPoint: .top, endPoint: .bottom))
            Text("Build the site first. The code shows up here.").font(.callout).foregroundStyle(Color.holoIce.opacity(0.72))
                .multilineTextAlignment(.center)
            bigButton(building ? "Building…" : "Build it now", "wand.and.stars", filled: true) { build() }
                .disabled(building)
                .padding(.horizontal, 40)
            if let n = buildNote {
                Text(n).font(.caption).foregroundStyle(Color.orbitHot).multilineTextAlignment(.center).padding(.horizontal, 30)
            }
        }
        .padding(.top, 20)
    }

    // MARK: page 3: plans (tap one -> its Stripe checkout as a big QR)

    private var plansPage: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                header("PICK YOUR PLAN", "Make it yours", sub: "Tap a plan, then pay securely from your own phone.")
                    .padding(.bottom, 4)
                ForEach(PitchPlan.all) { p in
                    Button { openPay(p) } label: { PitchPlanCard(plan: p) }
                        .buttonStyle(PressScale())
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
        }
    }

    // MARK: page 4: what happens next (owner) + "For you" (Ethan's visit log)

    private var nextPage: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 18) {
                header("WHAT HAPPENS NEXT", "Live in days, not months", sub: "Umpqua Web Works · Roseburg, OR")
                VStack(alignment: .leading, spacing: 16) {
                    step(1, "Pick your plan", "Pay securely from your own phone.")
                    step(2, "Send your photos and details", "We do the rest.")
                    step(3, "Go live and get found", "Customers find you and tap to call.")
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .holoGlass(22, tint: .holoViolet)
                .padding(.horizontal, 18)
                VStack(spacing: 4) {
                    Text("541-315-5627").font(.system(size: 26, weight: .ultraLight, design: .rounded)).tracking(1)
                        .foregroundStyle(Holo.title)
                    Text("umpquawebworks.com").font(.system(size: 14, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.holoLilac)
                }
                forYou
                    .padding(.horizontal, 18)
                    .padding(.top, 22)
            }
            .padding(.vertical, 16)
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            PitchStepOrb(number: n)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(detail).font(.subheadline).foregroundStyle(Color.holoIce.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var forYou: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HoloLabel("For you", tint: .holoLilac)
                Spacer()
                Text("How did the visit go?").font(.caption2).foregroundStyle(Color.holoIce.opacity(0.55))
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(PitchOutcome.all) { o in
                    Button { logVisit(o) } label: {
                        HStack(spacing: 6) {
                            if logging == o.key {
                                ProgressView().tint(o.color).controlSize(.small)
                            } else {
                                Image(systemName: o.icon).font(.caption.weight(.bold))
                            }
                            Text(o.label).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(o.color)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .pitchCrystal(RoundedRectangle(cornerRadius: 14, style: .continuous), tint: o.color, lit: false)
                    }
                    .buttonStyle(PressScale())
                    .disabled(logging != nil)
                }
            }
            if let n = logNote {
                Text(n).font(.footnote).foregroundStyle(logOK ? Color.orbitGood : Color.orbitWarm)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let o = logFailed {
                Button { askRose(o) } label: {
                    Label(asking ? "Rose is on it…" : "Ask Rose to add them and log it", systemImage: "sparkles")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.holoLilac)
                        .frame(minHeight: 44)
                }
                .disabled(asking)
            }
            if saidYes {
                Button { go(2) } label: {
                    Label("Take the deposit now", systemImage: "creditcard.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .pitchCrystal(Capsule(style: .continuous), tint: .holoMagenta)
                }
                .buttonStyle(PressScale())
            }
        }
        .padding(14)
        .holoGlass(20, tint: .holoBlue)
    }

    // MARK: actions

    private func go(_ i: Int) {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.88)) { page = i }
    }

    private func openLink(_ s: String) {
        guard let u = URL(string: s) else { return }
        Haptics.tap()
        UIApplication.shared.open(u)
    }

    /// Builder: Site Studio makes the preview site right here, then it loads into the phone frame.
    private func build() {
        guard !building else { return }
        building = true
        buildNote = nil
        Haptics.ignite()
        Task { @MainActor in
            let r = await PitchLink.build(biz)
            building = false
            if let u = r.url {
                siteState = 0
                withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { url = u }
                SoundFX.shared.play(.success)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                buildNote = r.error
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    /// Messages opens with the link filled in (no recipient, or the shop's number). Nothing is sent automatically.
    private func textLink(to phone: String) {
        guard let u = url else { return }
        let message = "Hi! Here's the preview of your new website from Umpqua Web Works: \(u.absoluteString)\n\nQuestions? Call 541-315-5627."
        let body = message.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        openLink("sms:\(digits)&body=\(body)")
    }

    private func openPay(_ p: PitchPlan) {
        SoundFX.shared.play(.vault, volume: 0.8)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { payPlan = p }
    }

    /// Ethan's visit log: Rose's /api/call. A walk-in Scout found usually isn't in the pipeline yet, so the business
    /// goes along as "lead" and the portal adds it first (workforce.log_call), then logs the visit.
    private func logVisit(_ o: PitchOutcome) {
        guard logging == nil else { return }
        logging = o.key
        logNote = nil
        logFailed = nil
        if o.key == "yes" { celebrate() } else { Haptics.tap() }
        let name = biz.name
        var lead: [String: Any] = ["trade": biz.kind.replacingOccurrences(of: "_", with: " "), "city": biz.town,
                                   "phone": biz.phone, "owner": biz.owner, "score": biz.score]
        if let why = biz.reasons.first { lead["why"] = why }
        var note = o.key == "not_interested" ? "Not interested (walk-in via ORBIT)" : "Walk-in via ORBIT"
        if o.key != "not_interested", let u = url { note += ". Preview: \(u.absoluteString)" }
        let body: [String: Any] = ["name": name, "outcome": o.key, "note": note, "lead": lead]
        Task { @MainActor in
            var ok = false
            let msg: String
            do {
                let j = try await RoseAPI.json("/api/call", body: body, timeout: 30)
                ok = (j["ok"] as? Bool) == true
                let added = (j["added"] as? Bool) == true
                msg = ok ? (added ? "Added \(name) to the pipeline and logged \"\(o.label)\"."
                                  : "Logged \"\(o.label)\" on Rose's board.")
                         : ((j["error"] as? String) ?? "Rose's PC didn't log it.")
            } catch {
                msg = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            }
            logging = nil
            logOK = ok
            withAnimation(.easeOut(duration: 0.3)) { logNote = msg }
            if ok {
                if o.key != "yes" { SoundFX.shared.play(.coin, volume: 0.5) }
            } else {
                logFailed = o
            }
        }
    }

    /// When /api/call still couldn't log it (e.g. the pipeline add failed), Rose adds it and logs it herself.
    private func askRose(_ o: PitchOutcome) {
        guard !asking else { return }
        asking = true
        Haptics.tap()
        var line = "Add this business to the pipeline as a new lead from an ORBIT walk-in, then log the visit. "
        line += "Business: \(biz.name), \(biz.kind.isEmpty ? "local business" : biz.kind) in \(biz.town.isEmpty ? "Oregon" : biz.town). "
        line += "Phone: \(biz.phone.isEmpty ? "unknown" : biz.phone). Website: \(biz.website.isEmpty ? "none" : biz.website). "
        line += "Visit outcome: \(o.label) (\(o.key)). "
        if let u = url { line += "Their preview site: \(u.absoluteString). " }
        line += "Reply in one short sentence."
        let text = line
        Task { @MainActor in
            // offline must read as a failure (amber, button stays), not as Rose's answer in green
            var ok = true
            let reply: String
            do {
                let a = try await RoseAPI.ask(text, wait: 30)
                reply = a.isEmpty ? "Rose is on it." : a
            } catch {
                ok = false
                reply = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            }
            asking = false
            logOK = ok
            if ok { logFailed = nil }
            withAnimation(.easeOut(duration: 0.3)) { logNote = reply }
        }
    }

    /// They said yes: crystal shards and coins everywhere.
    private func celebrate() {
        saidYes = true
        OrbitMusic.shared.win()
        Haptics.ignite()
        SoundFX.shared.play(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { SoundFX.shared.play(.coin) }
        let d = Date()
        withAnimation(.easeOut(duration: 0.2)) { burstAt = d }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_900_000_000)
            if burstAt == d { withAnimation(.easeOut(duration: 0.5)) { burstAt = nil } }
        }
    }
}

// MARK: - Site Studio quick build (shared: Integrate can call PitchLink.preview(for:) from anywhere).

enum PitchLink {
    /// Builds (or finds) the business's preview site and returns its link, nil if Rose's PC couldn't.
    static func preview(for biz: Biz) async -> URL? {
        await build(biz).url
    }

    /// Same URL rule as BizCard.build(): the public share link when there is one, else the portal base + relative url.
    static func build(_ biz: Biz) async -> (url: URL?, error: String?) {
        let j: [String: Any]
        do {
            j = try await RoseAPI.json("/api/studio/quick", body: ["name": biz.name, "town": biz.town, "website": biz.website],
                                       timeout: 90)
        } catch {
            return (nil, (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer.")
        }
        guard (j["ok"] as? Bool) == true else {
            return (nil, (j["error"] as? String) ?? "Site Studio couldn't build this one. Try again.")
        }
        let share = (j["share"] as? String) ?? ""
        let rel = (j["url"] as? String) ?? ""
        if !share.isEmpty, let u = URL(string: share) { return (u, nil) }
        if rel.hasPrefix("http"), let u = URL(string: rel) { return (u, nil) }
        if !rel.isEmpty, let base = RoseStore.baseURL {
            let path = rel.hasPrefix("/") ? rel : "/" + rel
            if let u = URL(string: base + path) { return (u, nil) }
        }
        return (nil, "Site Studio built it but sent no link.")
    }
}

// MARK: - What Umpqua Web Works sells (real prices and pay links only).

struct PitchPlan: Identifiable {
    let id: String
    let name: String
    let price: String
    let cadence: String
    let tagline: String
    let perks: [String]
    let ask: String
    let link: String
    let featured: Bool

    static let all: [PitchPlan] = [
        PitchPlan(id: "onetime", name: "Starter Site", price: "$500", cadence: "one-time",
                  tagline: "A simple site with no monthly bill",
                  perks: ["3-page mobile-first site", "Tap-to-call button + quote request form", "Live in about 3 business days"],
                  ask: "Tap to check out", link: "https://umpquawebworks.com/?buy=onetime", featured: false),
        PitchPlan(id: "starter", name: "Business Site", price: "$700", cadence: "setup + $79/mo",
                  tagline: "For businesses with no site or a placeholder",
                  perks: ["5 mobile pages + Google profile tune-up", "Quote form that texts you instantly",
                          "Hosting, backups and monthly edits"],
                  ask: "Start today with the $350 deposit", link: "https://umpquawebworks.com/?buy=starter", featured: true),
        PitchPlan(id: "pro", name: "Pro Site", price: "$1,500", cadence: "one-time",
                  tagline: "For trades where one job is worth $5,000+",
                  perks: ["Up to 8 pages: every service and town you cover", "Before-and-after project gallery",
                          "Google profile setup included"],
                  ask: "Start today with the $750 deposit", link: "https://umpquawebworks.com/?buy=pro", featured: false),
        PitchPlan(id: "gbp", name: "Google Profile Setup", price: "$149", cadence: "one-time",
                  tagline: "Get found on Google Maps",
                  perks: ["Create or claim your Google Business Profile", "Services, hours, photos and description",
                          "Verification walkthrough"],
                  ask: "Tap to check out", link: "https://umpquawebworks.com/?buy=gbp", featured: false),
    ]
}

struct PitchPlanCard: View {
    let plan: PitchPlan

    var body: some View {
        let accent: Color = plan.featured ? .holoLilac : .holoBlue
        VStack(alignment: .leading, spacing: 12) {
            if plan.featured {
                Text("RECOMMENDED").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(2.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .pitchCrystal(Capsule(style: .continuous), tint: .holoMagenta)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.name).font(.system(size: 21, weight: .light)).foregroundStyle(.white)
                    Text(plan.tagline).font(.caption).foregroundStyle(Color.holoIce.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(plan.price).font(.system(size: 30, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.roseGold)                  // money values stay gold
                        .fixedSize()
                    // the monthly part of a price must read in sunlight, not as fine print
                    Text(plan.cadence).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                        .fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(plan.perks, id: \.self) { perk in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(accent)
                        Text(perk).font(.footnote).foregroundStyle(Color.holoIce.opacity(0.88))
                    }
                }
            }
            HStack {
                Text(plan.ask.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1)
                    .foregroundStyle(accent)
                Spacer()
                Image(systemName: "qrcode").font(.body.weight(.semibold)).foregroundStyle(accent)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(24, tint: plan.featured ? .holoViolet : .holoBlue)
        .overlay {
            if plan.featured {
                // the recommended plan gets a second, brighter rim (static: these cards scroll, so no shadow)
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Holo.rim, lineWidth: 1.4)
            }
        }
    }
}

/// Full screen: one plan, its Stripe checkout as a big QR the owner scans with their own phone.
struct PitchPayView: View {
    let plan: PitchPlan
    var close: () -> Void

    var body: some View {
        ZStack {
            Color.holoVoid.opacity(0.96).ignoresSafeArea()
            RadialGradient(colors: [Color.holoViolet.opacity(0.32), Color.holoViolet.opacity(0.0)], center: .center,
                           startRadius: 10, endRadius: 440)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Button {
                        Haptics.tap()
                        close()
                    } label: {
                        Label("Plans", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.holoIce)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .pitchCrystal(Capsule(style: .continuous), tint: .holoBlue, lit: false)
                    }
                    .accessibilityLabel("Back to plans")
                    Spacer()
                }
                Spacer(minLength: 0)
                Text(plan.name.uppercased()).font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(4)
                    .foregroundStyle(Color.holoLilac)
                Text(plan.price).font(.system(size: 60, weight: .ultraLight, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, .roseGold], startPoint: .top, endPoint: .bottom))   // money: gold
                Text(plan.cadence).font(.callout).foregroundStyle(Color.holoIce.opacity(0.72))
                PitchQRCard(text: plan.link, size: 230, accent: .holoViolet)
                    .padding(.vertical, 16)
                Text(plan.ask).font(.headline).foregroundStyle(Color.holoLilac)
                Text("Point your phone's camera at the code to check out.").font(.callout)
                    .foregroundStyle(Color.holoIce.opacity(0.75)).multilineTextAlignment(.center)
                Button {
                    Haptics.tap()
                    if let u = URL(string: plan.link) { UIApplication.shared.open(u) }
                } label: {
                    Label("Open checkout", systemImage: "creditcard.fill").font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 26).padding(.vertical, 14)
                        .pitchCrystal(Capsule(style: .continuous), tint: .holoViolet)
                }
                .buttonStyle(PressScale())
                Label("Secure checkout by Stripe", systemImage: "lock.fill").font(.caption)
                    .foregroundStyle(Color.holoIce.opacity(0.5))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
    }
}

// MARK: - Visit outcomes (Rose's /api/call vocabulary).

struct PitchOutcome: Identifiable {
    let key: String
    let label: String
    let icon: String
    let color: Color
    var id: String { key }

    static let all: [PitchOutcome] = [
        PitchOutcome(key: "interested", label: "Interested", icon: "hand.thumbsup.fill", color: .orbitGood),
        PitchOutcome(key: "yes", label: "Said YES", icon: "star.fill", color: .holoMagenta),
        PitchOutcome(key: "callback", label: "Call back", icon: "clock.arrow.circlepath", color: .orbitWarm),
        PitchOutcome(key: "not_interested", label: "Not interested", icon: "hand.raised.fill", color: .orbitHot),
    ]
}

// MARK: - QR codes (crisp: scaled up as pixels, drawn without smoothing).

enum PitchQR {
    static func image(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct PitchQRCard: View {
    let text: String
    var size: CGFloat = 220
    var accent: Color = .holoBlue
    @State private var image: UIImage?
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // the glow breathes as a gradient halo's opacity (a re-blurred pulsing shadow cost frames)
        let halo = RadialGradient(colors: [accent.opacity(0.6), accent.opacity(0.0)], center: .center,
                                  startRadius: size * 0.36, endRadius: size * 0.8)
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white)
            if let image {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit().padding(16)
            } else {
                ProgressView().tint(Color.black)
            }
        }
        .frame(width: size, height: size)
        .background {
            halo.frame(width: size * 1.6, height: size * 1.6)
                .opacity(glow ? 1 : 0.45)
        }
        .overlay(PitchCorners().stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).padding(-12))
        .overlay(PitchCorners().stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, lineCap: .round)).padding(-12))
        .task(id: text) { image = PitchQR.image(text) }
        .onAppear {
            guard !reduceMotion else {
                glow = true
                return
            }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { glow = true }
        }
        .accessibilityLabel("QR code")
    }
}

/// Scanner-style corner brackets around a QR code.
struct PitchCorners: Shape {
    func path(in r: CGRect) -> Path {
        let l = min(r.width, r.height) * 0.16
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + l))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

// MARK: - The live preview site (WKWebView).

struct PitchWeb: UIViewRepresentable {
    let url: URL
    var reload: Int = 0
    var onLoad: (Bool) -> Void = { _ in }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLoad: (Bool) -> Void
        var url: URL?
        var reload = 0
        init(onLoad: @escaping (Bool) -> Void) { self.onLoad = onLoad }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let done = onLoad
            DispatchQueue.main.async { done(true) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            let ns = error as NSError
            // a redirect, a quick tap, or a load stopped by a policy decision (WebKit 102): not a failure
            if ns.code == NSURLErrorCancelled || (ns.domain == "WebKitErrorDomain" && ns.code == 102) { return }
            let done = onLoad
            DispatchQueue.main.async { done(false) }
        }

        /// Keep the owner on their preview. A Call / Text / Directions button (tel:, sms:, maps:) used to fail the load
        /// and flip the frame to "didn't load", and a link to another website left the frame with no way back.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let target = navigationAction.request.url else { return decisionHandler(.cancel) }
            let scheme = target.scheme?.lowercased() ?? ""
            if !["http", "https", "about", "blob", "data"].contains(scheme) { return decisionHandler(.cancel) }
            if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame != false,
               let h = target.host, h != url?.host {
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        /// A heavy 3D page can run the web process out of memory: load the preview again instead of a blank frame.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if let u = url { webView.load(URLRequest(url: u)) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onLoad: onLoad) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = context.coordinator
        w.isOpaque = false
        w.backgroundColor = .black
        w.scrollView.backgroundColor = .black
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.scrollView.showsHorizontalScrollIndicator = false
        context.coordinator.url = url
        context.coordinator.reload = reload
        w.load(URLRequest(url: url))
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {
        let c = context.coordinator
        c.onLoad = onLoad
        if c.url != url || c.reload != reload {
            c.url = url
            c.reload = reload
            w.load(URLRequest(url: url))
        }
    }

    static func dismantleUIView(_ w: WKWebView, coordinator: Coordinator) {
        w.stopLoading()
        w.navigationDelegate = nil
    }
}

// MARK: - The glowing phone the site lives in.

struct PitchPhone<Screen: View>: View {
    let width: CGFloat
    let still: Bool                 // off-screen or covered: the edge light stops drawing
    let screen: Screen

    init(width: CGFloat, still: Bool = false, @ViewBuilder screen: () -> Screen) {
        self.width = width
        self.still = still
        self.screen = screen()
    }

    var body: some View {
        let height = width * 2.05
        let radius = width * 0.17
        let bezel: CGFloat = 6
        let innerW = width - bezel * 2
        let innerH = height - bezel * 2
        // the phone leans with the real phone every frame: its glow is a gradient halo, not a re-blurred shadow
        let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.42), Color.holoBlue.opacity(0.14), Color.holoBlue.opacity(0.0)],
                                  center: .center, startRadius: 0, endRadius: height * 0.62)
        let shell = LinearGradient(colors: [Color(red: 0.17, green: 0.15, blue: 0.30), Color.holoVoid],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            halo
                .frame(width: height * 1.24, height: height * 1.24)
                .scaleEffect(x: 0.62, y: 1.0)
                .allowsHitTesting(false)
            PitchGlowRing(radius: radius + 7, still: still)
                .frame(width: width + 14, height: height + 14)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(shell)
                .frame(width: width, height: height)
            VStack(spacing: 0) {
                statusBar(innerW)
                screen.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: innerW, height: innerH)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: radius - bezel, style: .continuous))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Holo.rim, lineWidth: 1.2)
                .frame(width: width, height: height)
                .allowsHitTesting(false)
        }
        .frame(width: width + 14, height: height + 14)
    }

    private func statusBar(_ w: CGFloat) -> some View {
        ZStack {
            HStack(spacing: 4) {
                Text("9:41").font(.system(size: 11, weight: .semibold))
                Spacer()
                Image(systemName: "wifi").font(.system(size: 9, weight: .bold))
                Image(systemName: "battery.100").font(.system(size: 11))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, w * 0.09)
            Capsule().fill(Color.black)
                .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                .frame(width: w * 0.3, height: 18)
        }
        .frame(height: 30)
        .background(Color.holoVoid)
        .allowsHitTesting(false)
    }
}

/// A light running around the phone's edge, violet into ice: one gradient layer turning under a rim-shaped mask
/// (a repeat-forever rotation, so only a transform animates). Covered, off-screen or Reduce Motion: it holds still.
struct PitchGlowRing: View {
    let radius: CGFloat
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if still || reduceMotion {
                AngularGradient(colors: PitchPaint.ring, center: .center)
            } else {
                PitchGlowSpin()
            }
        }
        .mask {
            ZStack {
                shape.stroke(lineWidth: 12).opacity(0.22)
                shape.stroke(lineWidth: 2.5)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The turning light inside PitchGlowRing: a gradient square wider than the phone, spun by one repeat-forever animation.
private struct PitchGlowSpin: View {
    @State private var turn = false

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            let side: CGFloat = (w * w + h * h).squareRoot()
            AngularGradient(colors: PitchPaint.ring, center: .center)
                .frame(width: side, height: side)
                .rotationEffect(.degrees(turn ? 360 : 0))
                .position(x: w / 2, y: h / 2)
        }
        .onAppear {
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { turn = true }
        }
    }
}

/// A numbered crystal orb (the steps on "What happens next").
private struct PitchStepOrb: View {
    let number: Int

    var body: some View {
        let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.45), Color.holoViolet.opacity(0.0)], center: .center,
                                  startRadius: 10, endRadius: 26)
        ZStack {
            Circle().fill(halo).frame(width: 52, height: 52)
            Circle().fill(Holo.orbFill(.holoViolet, active: true))
            Circle().strokeBorder(Holo.rim, lineWidth: 1)
            Circle()
                .trim(from: 0.58, to: 0.86)
                .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .padding(3)
            Text("\(number)").font(.system(size: 16, weight: .light, design: .rounded)).foregroundStyle(.white)
        }
        .frame(width: 32, height: 32)
    }
}

/// The phone frame leans with the real phone (Tilt: CoreMotion, already running for Rose's orb).
struct PitchTilt<Content: View>: View {
    @ObservedObject private var tilt = Tilt.shared
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .rotation3DEffect(.degrees(Double(tilt.value.width) * 10), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(3), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .onAppear { Tilt.shared.start() }
            .onDisappear { Tilt.shared.stop() }
    }
}

/// While the site builds or loads: a wireframe page assembling itself under a scanning line.
struct PitchConstruct: View {
    let title: String
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
            let t = tl.date.timeIntervalSince(start)
            ZStack(alignment: .bottom) {
                Canvas { ctx, size in
                    PitchPaint.construct(&ctx, size: size, t: t)
                }
                VStack(spacing: 4) {
                    Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(Int(t)) S").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.5)
                        .foregroundStyle(Color.holoLilac)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 22)
            }
        }
        .background(Color.holoVoid)
    }
}

// MARK: - Backdrop: the holo stage rendered once (no hero: the client's site is the star) and a glow in the page's
// accent that eases between pages. Nothing here redraws per frame.

struct PitchBackdrop: View {
    var accent: Color
    var still = false

    var body: some View {
        ZStack {
            HoloStage(hero: .none, tint: .holoViolet, still: true, camera: .low)
            RadialGradient(colors: [accent.opacity(0.24), accent.opacity(0.0)], center: .top, startRadius: 0, endRadius: 560)
        }
        .animation(.easeInOut(duration: 0.8), value: accent)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - "Said YES": a shockwave and a fountain of crystal shards and gold coins.

struct PitchBurst: View {
    let start: Date

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSince(start)
            Canvas { ctx, size in
                PitchPaint.burst(&ctx, size: size, t: t)
            }
        }
        .ignoresSafeArea()
    }
}

struct PitchWelcome: View {
    @State private var on = false

    var body: some View {
        VStack(spacing: 8) {
            Text("WELCOME ABOARD").font(.system(size: 30, weight: .light)).tracking(on ? 7 : 1)
                .foregroundStyle(Holo.title)
            Text("UMPQUA WEB WORKS").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(4)
                .foregroundStyle(Color.holoLilac)
        }
        .scaleEffect(on ? 1 : 0.6)
        .opacity(on ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { on = true } }
    }
}

// MARK: - Procedural drawing (plain functions on GraphicsContext, no view state).

enum PitchPaint {
    static let tabNames = ["Site", "Take it", "Plans", "Next"]
    static let ring: [Color] = [Color.holoViolet, Color.holoIce, Color.holoBlue.opacity(0.05), Color.clear,
                                Color.holoLilac.opacity(0.4), Color.holoViolet]
    /// The YES fountain: crystal shards in the holo palette, with gold coins for the money.
    static let shards: [Color] = [Color.roseGold, Color.holoIce, Color.holoLilac, Color.holoViolet]

    /// Deterministic 0..<1 noise, so particles keep their places frame to frame.
    static func rnd(_ x: Double) -> Double {
        let s = sin(x * 12.9898 + 78.233) * 43758.5453
        return s - floor(s)
    }

    static func construct(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 60, h > 120 else { return }
        let pad = 14.0
        let top = 18.0
        let heroH = h * 0.30
        let col = (w - pad * 3) / 2
        let below = top + 40 + heroH
        let blocks: [CGRect] = [
            CGRect(x: pad, y: top, width: w * 0.34, height: 14),
            CGRect(x: w - pad - 58, y: top - 3, width: 58, height: 20),
            CGRect(x: pad, y: top + 32, width: w - pad * 2, height: heroH),
            CGRect(x: pad, y: below, width: w * 0.72, height: 15),
            CGRect(x: pad, y: below + 24, width: w * 0.5, height: 11),
            CGRect(x: pad, y: below + 50, width: col, height: 74),
            CGRect(x: pad * 2 + col, y: below + 50, width: col, height: 74),
            CGRect(x: pad, y: below + 136, width: w - pad * 2, height: 36),
        ]
        let cycle = t.truncatingRemainder(dividingBy: 5.5)
        for (i, r) in blocks.enumerated() {
            let k = min(1.0, max(0.0, cycle * 2.2 - Double(i) * 0.45))
            if k <= 0 { continue }
            let path = Path(roundedRect: r, cornerRadius: 6)
            ctx.fill(path, with: .color(Color.holoViolet.opacity(0.12 * k)))
            ctx.stroke(path, with: .color(Color.holoLilac.opacity(0.6 * k)), lineWidth: 1)
        }
        let y = (t * 0.32).truncatingRemainder(dividingBy: 1) * h
        let band = CGRect(x: 0, y: y - 30, width: w, height: 30)
        let fade = Gradient(colors: [Color.clear, Color.holoViolet.opacity(0.3)])
        ctx.fill(Path(band), with: .linearGradient(fade, startPoint: CGPoint(x: 0, y: y - 30), endPoint: CGPoint(x: 0, y: y)))
        ctx.fill(Path(CGRect(x: 0, y: y - 1, width: w, height: 2)), with: .color(Color.holoIce.opacity(0.9)))
    }

    static func burst(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        guard t >= 0, t < 2.8 else { return }
        let cx = Double(size.width) / 2
        let cy = Double(size.height) * 0.42
        let far = Double(max(size.width, size.height))

        // shockwave ring
        let k = min(1.0, t / 0.8)
        let rr = 30.0 + k * far * 0.75
        let wave = CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)
        let ringWidth = CGFloat(2.0 + 12.0 * (1.0 - k))
        ctx.stroke(Path(ellipseIn: wave), with: .color(Color.holoLilac.opacity(0.75 * (1.0 - k))), lineWidth: ringWidth)

        // shards and coins: fly out, fall, spin (the ellipse narrows and widens), fade
        ctx.blendMode = .plusLighter
        for i in 0..<140 {
            let d = Double(i)
            let life = 1.3 + rnd(d * 3.1 + 0.2) * 1.1
            if t > life { continue }
            let ang = rnd(d * 1.7 + 0.13) * Double.pi * 2
            let speed = 180.0 + rnd(d * 7.7 + 0.4) * 620.0
            let travel = speed * t * (1.0 - 0.35 * t / life)
            let x = cx + cos(ang) * travel
            let y = cy + sin(ang) * travel * 0.9 + 420.0 * t * t
            let fade = 1.0 - t / life
            let s = 2.5 + rnd(d * 9.4 + 0.7) * 5.5
            let spinRate = 5.0 + rnd(d * 4.2) * 9.0
            let spin = abs(cos(t * spinRate + d))
            let coinW = max(0.8, 2.0 * s * spin)
            let rect = CGRect(x: x - coinW / 2, y: y - s, width: coinW, height: 2.0 * s)
            let tint: Color = shards[i % shards.count]
            ctx.fill(Path(ellipseIn: rect), with: .color(tint.opacity(fade)))
        }
    }
}

// MARK: - Crystal surface for Show Mode's buttons, tabs and tags: a glass body lit from inside, a specular sheen and
// the bright holo rim (no shadow: the pages slide and the phone tilts).

private struct PitchCrystal<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color = .holoViolet
    var lit = true

    func body(content: Content) -> some View {
        let top: Color = tint.opacity(lit ? 0.62 : 0.16)
        let low: Color = Color.holoNight.opacity(lit ? 0.9 : 0.62)
        let fill = LinearGradient(colors: [top, low], startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(lit ? 0.22 : 0.1), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: .center)
        return content
            .background {
                ZStack {
                    shape.fill(fill)
                    shape.fill(sheen)
                }
            }
            .overlay { shape.strokeBorder(Holo.rim, lineWidth: lit ? 1.1 : 0.7) }
    }
}

private extension View {
    func pitchCrystal<S: InsettableShape>(_ shape: S, tint: Color = .holoViolet, lit: Bool = true) -> some View {
        modifier(PitchCrystal(shape: shape, tint: tint, lit: lit))
    }
}
