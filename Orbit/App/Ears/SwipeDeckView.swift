import SwiftUI
import UIKit

// ORBIT 3.0 #2 Swipe Deck and #33 Nod to Send: everything the workforce finished and Rose needs a yes on, as one stack
// of cards. Swipe right = yes (send, approve, ship), left = no (skip, deny, drop). A right swipe that sends an email
// waits 4 seconds with Undo before it goes. With AirPods in, Nod to Send reads each card into your ear: nod for yes,
// shake for no, and shake again in the 4 seconds to stop a send. Backend: /api/orbit/deck (jarvisx/orbit_deck.py).

struct DeckCard: Identifiable, Equatable {
    let id: String
    let source: String
    let kind: String
    let title: String
    let body: String
    let to: String
    let lead: String
    let agent: String
    let right: String
    let left: String
    let sends: Bool

    init(_ d: [String: Any]) {
        id = EarsAPI.str(d["id"])
        source = EarsAPI.str(d["source"])
        kind = EarsAPI.str(d["kind"])
        title = EarsAPI.str(d["title"])
        body = EarsAPI.str(d["body"])
        to = EarsAPI.str(d["to"])
        lead = EarsAPI.str(d["lead"])
        agent = EarsAPI.str(d["agent"])
        let r = EarsAPI.str(d["right"])
        let l = EarsAPI.str(d["left"])
        right = r.isEmpty ? "Yes" : r
        left = l.isEmpty ? "No" : l
        sends = EarsAPI.flag(d["sends"])
    }

    var from: String {
        switch source {
        case "draft": return agent.isEmpty ? "Draft" : agent + " · " + kind
        case "mission": return "Mission step"
        default: return "Rose"
        }
    }

    /// What Rose says in Nod to Send.
    var spoken: String {
        var parts: [String] = []
        if source == "draft" {
            parts.append(kind == "email" ? "Email" : kind.capitalized)
            if !lead.isEmpty { parts.append("for " + lead) }
        }
        parts.append(title + ".")
        let words = body.split(separator: " ").prefix(45).joined(separator: " ")
        if !words.isEmpty { parts.append("It says: " + words + (body.count > words.count ? "…" : "")) }
        parts.append("Nod to \(right.lowercased()), shake to \(left.lowercased()).")
        return parts.joined(separator: " ")
    }
}

final class SwipeDeckModel: ObservableObject {
    struct Pending: Equatable {
        let card: DeckCard
        let until: Date
    }

    @Published private(set) var cards: [DeckCard] = []
    @Published private(set) var loading = false
    @Published private(set) var loaded = false
    @Published private(set) var pending: Pending?
    @Published var note: String?
    @Published var problem: String?

    private var pendingTask: Task<Void, Never>?
    static let undoSeconds: Double = 4

    func load() async {
        await MainActor.run {
            loading = true
            problem = nil
        }
        do {
            let d = try await EarsAPI.call("/api/orbit/deck", timeout: 25)
            let list = ((d["cards"] as? [[String: Any]]) ?? []).map(DeckCard.init).filter { !$0.id.isEmpty }
            await MainActor.run {
                // a card swiped while this loaded (or waiting out its undo) stays gone
                let gone = Set([pending?.card.id].compactMap { $0 })
                cards = list.filter { !gone.contains($0.id) }
                loading = false
                loaded = true
            }
        } catch {
            let why = EarsAPI.message(error)
            await MainActor.run {
                problem = why
                loading = false
                loaded = true
            }
        }
    }

    /// right = yes. A send waits out the undo window first; everything else goes now.
    func swipe(_ card: DeckCard, right: Bool) {
        cards.removeAll { $0.id == card.id }
        if right && card.sends {
            if let p = pending { commit(p.card, right: true) }      // a second send while one waits: the first goes now
            pendingTask?.cancel()
            pending = Pending(card: card, until: Date().addingTimeInterval(SwipeDeckModel.undoSeconds))
            let id = card.id
            pendingTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(SwipeDeckModel.undoSeconds * 1_000_000_000))
                if Task.isCancelled { return }
                await MainActor.run { self?.flush(id) }
            }
            return
        }
        commit(card, right: right)
    }

    func undo() {
        pendingTask?.cancel()
        pendingTask = nil
        guard let p = pending else { return }
        pending = nil
        cards.insert(p.card, at: 0)
        note = "Stopped. Nothing was sent."
        Haptics.select()
    }

    /// Leaving the screen sends what is waiting (the swipe was the yes; Undo had its 4 seconds).
    func flushNow() {
        guard let p = pending else { return }
        flush(p.card.id)
    }

    private func flush(_ id: String) {
        guard let p = pending, p.card.id == id else { return }
        pendingTask?.cancel()
        pendingTask = nil
        pending = nil
        commit(p.card, right: true)
    }

    private func commit(_ card: DeckCard, right: Bool) {
        let body: [String: Any] = ["id": card.id, "choice": right ? "right" : "left"]
        Task { [weak self] in
            do {
                let r = try await RoseAPI.json("/api/orbit/deck", body: body, timeout: 60)
                await MainActor.run { self?.done(card, r) }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run { self?.failed(card, why) }
            }
        }
    }

    private func done(_ card: DeckCard, _ r: [String: Any]) {
        let ok = EarsAPI.flag(r["ok"])
        let said = EarsAPI.str(r["note"])
        note = said.isEmpty ? EarsAPI.str(r["error"]) : said
        if !ok && !EarsAPI.flag(r["gone"]) {
            if !cards.contains(where: { $0.id == card.id }) { cards.insert(card, at: 0) }   // didn't go: keep it
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        let copy = EarsAPI.str(r["copy"])
        if !copy.isEmpty { UIPasteboard.general.string = copy }
        let open = EarsAPI.str(r["open"])
        if !open.isEmpty, let u = URL(string: open) { UIApplication.shared.open(u) }
        let dial = EarsAPI.str(r["dial"])
        if !dial.isEmpty, let u = URL(string: "tel://" + dial) { UIApplication.shared.open(u) }
        if !copy.isEmpty && open.isEmpty && dial.isEmpty { note = (note ?? "") + " Copied: paste it where it goes." }
    }

    private func failed(_ card: DeckCard, _ why: String) {
        if !cards.contains(where: { $0.id == card.id }) { cards.insert(card, at: 0) }
        problem = why
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

struct SwipeDeckView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var deck = SwipeDeckModel()
    @StateObject private var head = HeadTracker()
    @StateObject private var voice = EarSpeaker()
    @State private var drag: CGSize = .zero
    @State private var nodMode = false
    @State private var readID: String?

    var body: some View {
        ZStack {
            EarsBackdrop()
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Swipe Deck", title: deck.cards.isEmpty ? "All clear" : "\(deck.cards.count) waiting") { close() }
                nodBar
                stack
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .task { await deck.load() }
        .onDisappear {
            deck.flushNow()
            head.stop()
            voice.stop()
        }
        .onChange(of: deck.cards.first?.id) { _, _ in readTop() }
    }

    // MARK: the cards

    private var stack: some View {
        ZStack {
            if deck.cards.isEmpty {
                empty
            }
            ForEach(Array(deck.cards.prefix(3).enumerated().reversed()), id: \.element.id) { pair in
                let i: Int = pair.offset
                let c: DeckCard = pair.element
                card(c, top: i == 0)
                    .scaleEffect(1 - CGFloat(i) * 0.04)
                    .offset(y: CGFloat(i) * 14)
                    .offset(i == 0 ? drag : .zero)
                    .rotationEffect(.degrees(i == 0 ? Double(drag.width / 22) : 0))
                    .opacity(i == 2 ? 0.6 : 1)
                    .allowsHitTesting(i == 0)
                    .gesture(swipeGesture(c))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: deck.cards.map { $0.id })
    }

    private func card(_ c: DeckCard, top: Bool) -> some View {
        let lean: CGFloat = top ? drag.width : 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                ChromeChip(text: c.from, dot: c.sends ? Color.chromeWarm : Color.chromeIce)
                Spacer()
                if lean > 40 { stamp(c.right, Color.chromeOnline) }
                if lean < -40 { stamp(c.left, Color.chromeWarm) }
            }
            Text(c.title)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
            if !c.to.isEmpty || !c.lead.isEmpty {
                Text([c.lead, c.to].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
            }
            ScrollView(.vertical, showsIndicators: false) {
                Text(c.body.isEmpty ? " " : c.body)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.chromeText2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            HStack(spacing: 10) {
                ChromePill(title: c.left, trailing: "xmark", height: 40, fontSize: 14) { choose(c, right: false) }
                Spacer()
                ChromePill(title: c.right, trailing: c.sends ? "paperplane" : "checkmark", height: 40, fontSize: 14) {
                    choose(c, right: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: 460, alignment: .topLeading)
        .chromeGlass(radius: 26)
    }

    private func stamp(_ text: String, _ color: Color) -> some View {
        Text(text.uppercased())
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .overlay(Capsule().stroke(color, lineWidth: 1.5))
    }

    private func swipeGesture(_ c: DeckCard) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in drag = v.translation }
            .onEnded { v in
                let x: CGFloat = v.translation.width + v.predictedEndTranslation.width * 0.25
                if abs(x) > 120 {
                    choose(c, right: x > 0)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { drag = .zero }
                }
            }
    }

    private func choose(_ c: DeckCard, right: Bool) {
        Haptics.select()
        if right && c.sends {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        withAnimation(.easeIn(duration: 0.18)) { drag = CGSize(width: right ? 600 : -600, height: 0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            drag = .zero
            deck.swipe(c, right: right)
            if nodMode && right && c.sends {
                voice.say("Sending in \(Int(SwipeDeckModel.undoSeconds)) seconds. Shake to stop.")
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: deck.loading ? "hourglass" : "checkmark.circle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.chromeIce)
            Text(deck.loading ? "Getting your cards…" : (deck.loaded ? "Nothing is waiting for you." : " "))
                .font(.system(size: 15))
                .foregroundStyle(Color.chromeText2)
            if !deck.loading {
                ChromePill(title: "Check again", trailing: "arrow.clockwise", height: 34, fontSize: 13) {
                    Task { await deck.load() }
                }
            }
        }
    }

    // MARK: undo, notes, Nod to Send

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let p = deck.pending {
                HStack(spacing: 10) {
                    ProgressView().tint(Color.chromeIce)
                    Text("Sending to \(p.card.to.isEmpty ? p.card.lead : p.card.to)…")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    Spacer()
                    ChromePill(title: "Undo", trailing: "arrow.uturn.backward", height: 36, fontSize: 14) {
                        deck.undo()
                        if nodMode { voice.say("Stopped.") }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .chromeGlass(radius: 18)
            }
            if let n = deck.note, !n.isEmpty { EarsNote(text: n) }
            if let p = deck.problem { EarsNote(text: p, warn: true) }
            if let p = head.problem { EarsNote(text: p, warn: true) }
        }
    }

    private var nodBar: some View {
        let label: String = nodMode ? "Turn off Nod to Send" : "Turn on Nod to Send"
        let hint: String = nodMode
            ? (head.connected ? "Nod for yes, shake for no." : "Waiting for your AirPods…")
            : "AirPods in? Nod to send, shake to skip."
        return Button {
            setNod(!nodMode)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "airpodspro")
                    .font(.system(size: 16))
                    .foregroundStyle(nodMode ? Color.chromeIce : Color.chromeText2)
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
                Spacer()
                Text(nodMode ? "On" : "Off")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(nodMode ? Color.chromeIce : Color.chromeText3)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .chromeGlassCapsule()
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }

    private func setNod(_ on: Bool) {
        nodMode = on
        Haptics.select()
        if on {
            head.onGesture = { g in headGesture(g) }
            head.start()
            readID = nil
            readTop()
        } else {
            head.stop()
            voice.stop()
        }
    }

    private func headGesture(_ g: HeadGesture) {
        guard nodMode else { return }
        if deck.pending != nil && g == .shake {
            deck.undo()
            voice.say("Stopped.")
            return
        }
        guard let top = deck.cards.first else {
            if g == .shake { voice.say("Nothing left.") }
            return
        }
        voice.stop()
        choose(top, right: g == .nod)
    }

    private func readTop() {
        guard nodMode, let top = deck.cards.first, top.id != readID else {
            if nodMode && deck.cards.isEmpty && deck.loaded && readID != "" {
                readID = ""
                voice.say("That's everything. Nothing is waiting.")
            }
            return
        }
        readID = top.id
        voice.say(top.spoken)
    }

    private func close() {
        deck.flushNow()
        head.stop()
        voice.stop()
        dismiss()
    }
}
