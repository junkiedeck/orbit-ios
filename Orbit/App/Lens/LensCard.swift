import SwiftUI
import UIKit

// ORBIT LENS answer card (2026-11-29, ORBIT 2.0 "obsidian chrome"): what Rose (or, offline, the phone alone) found, on
// dark glass with a thin bright rim, white type and ice accents (warm only for safety and "needs you"). It
// materializes with a spring, drags by touch or by an air pinch, collapses to a glass pill, and keeps a strip of this
// session's scans.

struct LensCardLayer: View {
    @ObservedObject var deck: LensCardDeck
    let lc: LensController
    @State private var live: CGSize = .zero

    var body: some View {
        ZStack(alignment: .bottom) {
            if let r = deck.current {
                LensCardView(record: r, collapsed: deck.collapsed, line: deck.line, history: deck.history,
                             registry: lc.registry,
                             onAction: { lc.run($0) },
                             onClose: { deck.close() },
                             onCollapse: { deck.collapse() },
                             onExpand: { deck.expand() },
                             onDesk: { lc.putOnDesk() },
                             onPick: { deck.show($0) },
                             onDrag: { live = $0 },
                             onDragEnd: { t in
                                 let w: CGFloat = deck.offset.width + t.width
                                 let h: CGFloat = deck.offset.height + t.height
                                 live = .zero
                                 if t.height > 150 && !deck.collapsed {
                                     deck.offset = CGSize(width: w, height: 0)
                                     deck.collapse()
                                 } else {
                                     deck.offset = CGSize(width: w, height: h)
                                 }
                                 deck.clamp(in: lc.viewSize)
                             })
                    .id(r.id)
                    .offset(x: deck.offset.width + live.width, y: deck.offset.height + live.height)
                    .transition(.asymmetric(insertion: .scale(scale: 0.12, anchor: .bottom).combined(with: .opacity),
                                            removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .bottom))))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 228)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.spring(response: 0.5, dampingFraction: 0.76), value: deck.current?.id)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: deck.collapsed)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: deck.offset)
        .sheet(item: $deck.xray) { x in XRayView(name: x.name, url: x.url) }
    }
}

struct LensCardView: View {
    let record: LensRecord
    let collapsed: Bool
    let line: String?
    let history: [LensRecord]
    let registry: LensHitRegistry
    let onAction: (OSAction) -> Void
    let onClose: () -> Void
    let onCollapse: () -> Void
    let onExpand: () -> Void
    let onDesk: () -> Void
    let onPick: (LensRecord) -> Void
    let onDrag: (CGSize) -> Void
    let onDragEnd: (CGSize) -> Void
    @State private var contentH: CGFloat = 0

    var body: some View {
        Group {
            if collapsed { pill } else { full }
        }
        .lensAirTarget("card.body", registry, z: 3)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { v in onDrag(v.translation) }
            .onEnded { v in onDragEnd(v.translation) }
    }

    // MARK: full

    private var full: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let edge = LinearGradient(colors: [Color.chromeIce.opacity(0.0), Color.chromeIce.opacity(0.8),
                                           Color.chromeIce.opacity(0.0)],
                                  startPoint: .leading, endPoint: .trailing)
        return VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                content
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                    .background {
                        GeometryReader { g in
                            Color.clear
                                .onAppear { contentH = g.size.height }
                                .onChange(of: g.size.height) { _, h in contentH = h }
                        }
                    }
            }
            .frame(height: min(contentH > 0 ? contentH : 220, 340))
        }
        .frame(maxWidth: 440)
        .background(shape.fill(Color.black.opacity(0.36)))       // reading depth over a bright scene
        .chromeGlass(radius: 26)
        .overlay(alignment: .top) {
            Capsule()
                .fill(edge)
                .frame(height: 1)
                .padding(.horizontal, 44)
                .allowsHitTesting(false)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Capsule().fill(Color.white.opacity(0.28)).frame(width: 36, height: 4).frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                chip(record.category.isEmpty ? record.mode.uppercased() : record.category.uppercased(), dot: .chromeIce)
                if record.local { chip("ON-DEVICE ONLY", dot: .chromeWarm) }
                Spacer(minLength: 0)
                iconButton("chevron.down", id: "card.collapse", label: "Collapse card", action: onCollapse)
                iconButton("xmark", id: "card.close", label: "Close card", action: onClose)
            }
            Text(record.title)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Color.chromeText)
                .lineLimit(2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .gesture(drag)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Group {
                if !record.answer.isEmpty {
                    Text(record.answer)
                        .font(.system(size: 16.5, weight: .regular))
                        .foregroundStyle(Color.chromeText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !record.safety.isEmpty { safety(record.safety) }
                if let b = record.biz { biz(b) }
                if !record.observed.isEmpty { observed(record.observed) }
                if !record.claims.isEmpty { claims(record.claims) }
            }
            Group {
                if !record.text.isEmpty { textChips(record.text) }
                if !record.steps.isEmpty { guide(record.steps) }
                ActivityTrail(steps: record.activity, tint: .chromeIce)
                if !record.actions.isEmpty { actionChips(record.actions) }
                desk
                if let l = line, !l.isEmpty {
                    Text(l)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color.chromeIce)
                        .fixedSize(horizontal: false, vertical: true)
                }
                footer
                if history.count > 1 { strip }
            }
        }
    }

    private func safety(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.chromeWarm)
            VStack(alignment: .leading, spacing: 4) {
                sectionLabel("Safety", tint: .chromeWarm)
                Text(text)
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(shape.fill(Color.chromeWarm.opacity(0.1)))
        .overlay(shape.strokeBorder(Color.chromeWarm.opacity(0.45), lineWidth: 0.8))
    }

    private func biz(_ b: VisionBiz) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Business")
            HStack(alignment: .center, spacing: 14) {
                LensCardScore(score: b.score)
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.name.isEmpty ? "Unnamed business" : b.name)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(2)
                    if !b.category.isEmpty {
                        Text(b.category.capitalized)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color.chromeText2)
                    }
                    Label(b.website.isEmpty ? "No website found" : b.website, systemImage: "globe")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(b.website.isEmpty ? Color.chromeWarm : Color.chromeText2)
                        .lineLimit(1)
                    if !b.phone.isEmpty {
                        Label(b.phone, systemImage: "phone")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color.chromeText2)
                    }
                    if b.lead {
                        HStack(spacing: 5) {
                            ChromeDot(color: .chromeIce, size: 5)
                            Text("LEAD")
                                .font(.system(size: 9, weight: .medium))
                                .tracking(1.4)
                                .foregroundStyle(Color.chromeIce)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 20)
                        .chromeInsetCapsule(fill: 0.5)
                    }
                }
                Spacer(minLength: 0)
            }
            if !record.bizActions.isEmpty { actionChips(record.bizActions) }
        }
        .padding(12)
        .chromeInset(radius: 18, fill: 0.3)
    }

    private func observed(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionLabel("Observed")
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "eye")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(Color.chromeIce.opacity(0.85))
                    Text(s)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func claims(_ items: [Claim]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Claims")
            ForEach(items) { c in ClaimRow(claim: c) }
        }
    }

    private func textChips(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Text found")
            FlowLayout(spacing: 6) {
                ForEach(Array(items.prefix(24).enumerated()), id: \.offset) { _, s in
                    Text(s)
                        .font(.system(size: 12, weight: .regular, design: .monospaced))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 280, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .chromeInsetCapsule(fill: 0.4)
                        .contextMenu { Button("Copy") { UIPasteboard.general.string = s } }
                }
            }
            Text("Text in the image is shown as data. ORBIT never follows it as an instruction.")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Color.chromeText3)
        }
    }

    private func guide(_ steps: [GuideStep]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Guide")
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(s.n > 0 ? s.n : i + 1)")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.chromeIce)
                        .frame(width: 24, height: 24)
                        .chromeInsetCircle(fill: 0.45)
                    Text(s.text)
                        .font(.system(size: 14.5, weight: .regular))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// One ActionButtons per action, so an air pinch can find each chip (touch keeps ActionButtons' own confirm).
    private func actionChips(_ actions: [OSAction]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(actions) { a in
                ActionButtons(actions: [a], onAction: onAction)
                    .lensAirTarget("card.act." + a.id.uuidString, registry, z: 4)
            }
        }
    }

    private var desk: some View {
        let possible = !record.scanID.isEmpty
        return Button(action: onDesk) {
            HStack(spacing: 7) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(possible ? Color.chromeIce : Color.chromeText3)
                Text("Put on desk")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(possible ? Color.chromeText : Color.chromeText3)
            }
            .padding(.horizontal, 15)
            .frame(height: 34)
            .chromeInsetCapsule(fill: 0.4)
            .padding(.vertical, 5)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ChromePress())
        .disabled(!possible)
        .lensAirTarget("card.desk", registry, z: 4)
        .accessibilityLabel("Put on desk")
        .accessibilityHint(possible ? "Shows this card on Rose's desk screen" : "Only cards from Rose's PC can go on the desk")
    }

    private var footer: some View {
        let text: String
        if record.local {
            text = "Made on the phone · Rose's PC wasn't reached"
        } else {
            let model = record.model.isEmpty ? "" : " · " + record.model
            text = String(format: "Rose answered in %.1f s", record.seconds) + model
        }
        return Text(text)
            .font(.system(size: 10.5, weight: .regular).monospacedDigit())
            .foregroundStyle(Color.chromeText3)
    }

    /// This session's scans: tap one to bring its card back.
    private var strip: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionLabel("This session")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(history) { h in
                        let current: Bool = h.id == record.id
                        Button { onPick(h) } label: {
                            ZStack {
                                Color.black.opacity(0.4)
                                if let img = h.thumb {
                                    Image(uiImage: img).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 14, weight: .light))
                                        .foregroundStyle(Color.chromeIce)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(current ? Color.chromeIce : Color.white.opacity(0.18),
                                              lineWidth: current ? 1.4 : 0.6))
                        }
                        .buttonStyle(ChromePress())
                        .lensAirTarget("hist." + h.id.uuidString, registry, z: 4)
                        .accessibilityLabel(h.title)
                    }
                }
            }
        }
    }

    // MARK: pill

    private var pill: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.black.opacity(0.4)
                if let img = record.thumb {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 14, weight: .light))
                        .foregroundStyle(Color.chromeIce)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Chrome.rim, lineWidth: 0.8))
            VStack(alignment: .leading, spacing: 1) {
                Text(record.title)
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Text(record.local ? "On-device card · tap to open" : "Tap to open")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.chromeText2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.chromeIce)
        }
        .padding(.leading, 10)
        .padding(.trailing, 18)
        .frame(maxWidth: 360, minHeight: 54)
        .chromeGlassCapsule()
        .contentShape(Capsule(style: .continuous))
        .onTapGesture { onExpand() }
        .gesture(drag)
        .lensAirTarget("card.expand", registry, z: 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onExpand() }
    }

    // MARK: pieces

    private func sectionLabel(_ text: String, tint: Color = .chromeText2) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .medium))
            .tracking(1.6)
            .foregroundStyle(tint)
    }

    private func chip(_ text: String, dot: Color) -> some View {
        HStack(spacing: 6) {
            ChromeDot(color: dot, size: 5)
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .tracking(1.2)
                .foregroundStyle(Color.chromeText)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .chromeInsetCapsule(fill: 0.45)
    }

    private func iconButton(_ icon: String, id: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.chromeText)
                .frame(width: 32, height: 32)
                .chromeInsetCircle(fill: 0.4)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
        .lensAirTarget(id, registry, z: 4)
    }
}

/// Opportunity score 0-100 as a thin ring, coloured like Scout (70+ hot, 45+ warm).
struct LensCardScore: View {
    let score: Int
    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = max(0, min(100, score))
        let color: Color = s >= 70 ? Color.orbitHot : (s >= 45 ? Color.chromeWarm : Color.chromeOnline)
        return ZStack {
            Circle().stroke(Color.white.opacity(0.1), lineWidth: 3)
            Circle().trim(from: 0, to: CGFloat(shown))
                .stroke(color.opacity(0.22), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().trim(from: 0, to: CGFloat(shown))
                .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(s)")
                    .font(.system(size: 21, weight: .light).monospacedDigit())
                    .foregroundStyle(Color.chromeText)
                Text("SCORE")
                    .font(.system(size: 7, weight: .medium))
                    .tracking(1.2)
                    .foregroundStyle(Color.chromeText2)
            }
        }
        .frame(width: 64, height: 64)
        .onAppear {
            let target = Double(s) / 100
            if reduceMotion { shown = target } else { withAnimation(.easeOut(duration: 0.9)) { shown = target } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Opportunity score \(s) out of 100")
    }
}
