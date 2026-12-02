import SwiftUI

// ORBIT 3.0 #47 Halo: ORBIT's main tools hang in a ring around your head. Turn your head (AirPods head tracking) and
// Rose says what you're facing; nod to open it, shake to close Halo. Without AirPods, tap one. The focus rules
// (dwell, hysteresis, the gap between items) are HaloRing in Ears/Core, unit tested.

struct HaloView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var head = HeadTracker()
    @StateObject private var voice = EarSpeaker()
    @State private var ring = HaloRing(items: HaloRing.layout(HaloView.entries))
    @State private var focus: String?
    @State private var started = false

    static let entries: [(id: String, title: String)] = [
        (id: "deck", title: "Swipe Deck"),
        (id: "live", title: "Rose Live"),
        (id: "power", title: "Power Hour"),
        (id: "radio", title: "Radio Rose"),
        (id: "talk", title: "Talk Meter"),
    ]

    static let icons: [String: String] = ["deck": "rectangle.stack", "live": "waveform", "power": "bolt",
                                          "radio": "radio", "talk": "speedometer"]

    var body: some View {
        ZStack {
            EarsBackdrop()
            VStack(alignment: .leading, spacing: 16) {
                EarsHeader(caps: "Halo", title: "Look around") { close() }
                EarsNote(text: hint)
                GeometryReader { g in
                    dial(g.size)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let p = head.problem { EarsNote(text: p, warn: true) }
                HStack(spacing: 12) {
                    EarsButton(title: "Recenter", icon: "scope") { recenter() }
                    EarsButton(title: "Open", icon: "arrow.up.forward") { open(focus) }
                        .disabled(focus == nil)
                        .opacity(focus == nil ? 0.45 : 1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .onAppear { begin() }
        .onDisappear {
            head.stop()
            voice.stop()
        }
    }

    private var hint: String {
        if !head.supported { return "Tap a tool. With AirPods Pro in, just turn your head and nod." }
        if !head.connected { return "Put your AirPods in. Then turn your head to pick, nod to open, shake to close." }
        return "Turn your head to pick, nod to open, shake to close."
    }

    // MARK: the dial

    private func dial(_ size: CGSize) -> some View {
        let w: CGFloat = size.width
        let h: CGFloat = size.height
        let radius: CGFloat = min(w * 0.42, h * 0.8)
        let center = CGPoint(x: w / 2, y: h * 0.88)
        let facing: Double = ring.relative(head.heading)
        return ZStack {
            Circle()
                .trim(from: 0.5, to: 1)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                .frame(width: radius * 2, height: radius * 2)
                .position(center)
            ForEach(ring.items, id: \.id) { item in
                let d: Double = HaloRing.wrap(item.azimuth - facing)
                let a: Double = d * Double.pi / 180
                let p = CGPoint(x: center.x + CGFloat(sin(a)) * radius, y: center.y - CGFloat(cos(a)) * radius)
                tile(item, on: item.id == focus)
                    .position(p)
                    .opacity(abs(d) > 100 ? 0.25 : 1)
            }
            Image(systemName: "arrowtriangle.up.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeIce)
                .position(x: center.x, y: center.y - radius * 0.55)
            ChromeOrb(size: 54)
                .position(center)
        }
        .animation(.easeOut(duration: 0.12), value: facing)
    }

    private func tile(_ item: HaloRing.Item, on: Bool) -> some View {
        let label: String = "Open " + item.title
        return Button {
            open(item.id)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: HaloView.icons[item.id] ?? "circle")
                    .font(.system(size: on ? 24 : 19, weight: .light))
                Text(item.title)
                    .font(.system(size: on ? 13 : 11, weight: on ? .semibold : .regular))
            }
            .foregroundStyle(on ? Color.chromeIce : Color.chromeText2)
            .frame(width: 92, height: 74)
            .chromeGlass(radius: 20)
            .scaleEffect(on ? 1.12 : 1)
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }

    // MARK: head

    private func begin() {
        guard !started else { return }
        started = true
        head.publishHeading = true
        head.onHeading = { h, t in heading(h, t) }
        head.onGesture = { g in headGesture(g) }
        head.start()
        voice.volume = 0.8
        voice.rate = 0.55
    }

    private func heading(_ h: Double, _ t: Double) {
        if !head.running { return }
        let picked: String? = ring.update(heading: h, t: t)
        if let id = picked {
            focus = id
            Haptics.select()
            voice.stop()
            voice.say(ring.item(id)?.title ?? "")
        } else if ring.focused == nil && focus != nil {
            focus = nil
        }
    }

    private func headGesture(_ g: HeadGesture) {
        switch g {
        case .nod: open(focus)
        case .shake: close()
        }
    }

    private func recenter() {
        ring.recenter(heading: head.heading)
        focus = nil
        Haptics.select()
    }

    private func open(_ id: String?) {
        guard let id else { return }
        let route: OrbitRoute?
        switch id {
        case "deck": route = .deck
        case "live": route = .live
        case "power": route = .powerHour
        case "radio": route = .radio
        case "talk": route = .talk
        default: route = nil
        }
        guard let r = route else { return }
        Haptics.tap()
        head.stop()
        voice.stop()
        OrbitRouter.shared.route = r          // the shell closes Halo and opens the tool
    }

    private func close() {
        head.stop()
        voice.stop()
        dismiss()
    }
}
