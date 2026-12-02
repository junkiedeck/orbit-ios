import AVFoundation
import ARKit
import CoreMotion
import SceneKit
import SwiftUI
import UIKit
import simd

// ORBIT 3.0 #28 Room OS, #11 Holo Table and #12 Rose Hologram, on the phone. Live panels (pipeline, today's calls,
// money, missions), the business as a little solar system, and Rose herself go on real surfaces in Spatial. Saved
// with a Space, they come back where they were once ORBIT recognises the room. The math is in Core/RoomPlace.swift;
// SpatialRig places them and drives them (the Room OS extension at the end of SpatialRig.swift).

extension PlaceKind {
    var title: String {
        switch self {
        case .pipeline: return "Pipeline"
        case .calls: return "Today's calls"
        case .money: return "Money"
        case .missions: return "Missions"
        case .table: return "Holo Table"
        case .rose: return "Rose"
        }
    }

    var icon: String {
        switch self {
        case .pipeline: return "chart.bar.xaxis"
        case .calls: return "phone.arrow.up.right"
        case .money: return "dollarsign.circle"
        case .missions: return "flag.checkered"
        case .table: return "circle.hexagongrid"
        case .rose: return "sparkles"
        }
    }

    var line: String {
        switch self {
        case .pipeline: return "Leads at every stage and the next move, live on a wall."
        case .calls: return "The next businesses to call, on the door or by the desk."
        case .money: return "This month against the goal, the last 30 days and monthly plans."
        case .missions: return "Rose's missions as they run, and what's waiting for your OK."
        case .table: return "Your business as a solar system on a real table: leads are planets, won deals orbit closest, the last two weeks of money stand as towers. Drag or pinch it to spin it; tap a planet."
        case .rose: return "Rose stands on the desk. Tap her and talk; her voice comes from where she stands (with AirPods it stays put as you turn your head)."
        }
    }
}

// MARK: - What's live

struct RoomSnapshot: Equatable {
    struct Stage: Equatable {
        let label: String
        let count: Int
    }

    struct Call: Equatable {
        let name: String
        let detail: String
    }

    struct Mission: Equatable {
        let title: String
        let status: String
        let done: Int
        let total: Int
    }

    var stages: [Stage] = []
    var leads: [TableLayout.Lead] = []
    var notes: [String: String] = [:]          // lead name -> "Proposal sent · quiet 4 days · follow up"
    var next = ""                              // the hottest lead's next move
    var calls: [Call] = []
    var moneyOK = false
    var month: Double = 0
    var last30: Double = 0
    var mrr: Double = 0
    var daily: [Double] = []
    var missions: [Mission] = []
    var approvals = 0
    var problem: String? = nil
    var offline = false                        // the PC went quiet: these are the last numbers
    var at: Date? = nil

    /// The same numbers, whenever they were fetched.
    func sameData(_ o: RoomSnapshot) -> Bool {
        var a = self
        var b = o
        a.at = nil
        b.at = nil
        return a == b
    }

    /// Whole dollars, US style ("$1,648").
    static func dollars(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "en_US")
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v.isFinite ? v : 0)) ?? "$0"
    }
}

/// Fetches what the panels and the table show from Rose's PC, all four at once, at most once a minute (the rig asks).
@MainActor
final class RoomFeed {
    private(set) var snap = RoomSnapshot()
    private(set) var loading = false
    var onChange: ((RoomSnapshot) -> Void)?

    func refresh() {
        guard !loading else { return }
        loading = true
        Task {
            async let pipe = RoseAPI.json("/api/pipeline?all=1", timeout: 20)
            async let money = RoseAPI.json("/api/stripe", timeout: 30)
            async let queue = EarsAPI.call("/api/orbit/callqueue?n=8", timeout: 30)
            async let board = OrbitOS.missions()
            let p: [String: Any]? = try? await pipe
            let m: [String: Any]? = try? await money
            let q: [String: Any]? = try? await queue
            let b: MissionBoard? = try? await board
            var s: RoomSnapshot = Self.build(p, m, q, b)
            if s.problem != nil, snap.at != nil, snap.problem == nil {
                s = snap                               // the PC went quiet: keep the last numbers, marked offline
                s.offline = true
                s.at = Date()
            }
            loading = false
            let changed: Bool = snap.at == nil || !s.sameData(snap)
            snap = s
            if changed { onChange?(s) }                // panels are redrawn only when something on them changed
        }
    }

    static func build(_ pipe: [String: Any]?, _ money: [String: Any]?, _ queue: [String: Any]?,
                      _ board: MissionBoard?) -> RoomSnapshot {
        var s = RoomSnapshot()
        s.at = Date()
        if pipe == nil && money == nil && queue == nil && board == nil {
            s.problem = "Rose's PC didn't answer. This updates when it's back."
            return s
        }
        if let pipe {
            let counts = (pipe["counts"] as? [String: Any]) ?? [:]
            let n: (String) -> Int = { Int(EarsAPI.num(counts[$0])) }
            s.stages = [RoomSnapshot.Stage(label: "New", count: n("new") + n("researched")),
                        RoomSnapshot.Stage(label: "Contacted", count: n("contacted")),
                        RoomSnapshot.Stage(label: "Talking", count: n("conversation")),
                        RoomSnapshot.Stage(label: "Demo", count: n("demo")),
                        RoomSnapshot.Stage(label: "Proposal", count: n("proposal_sent")),
                        RoomSnapshot.Stage(label: "Won", count: n("won"))]
            for col in (pipe["columns"] as? [[String: Any]]) ?? [] {
                for l in (col["leads"] as? [[String: Any]]) ?? [] {
                    let name = EarsAPI.str(l["name"])
                    guard !name.isEmpty else { continue }
                    let hot = EarsAPI.flag(l["due"]) || EarsAPI.flag(l["stale"])
                    s.leads.append(TableLayout.Lead(name: name, stage: EarsAPI.str(l["stage"]), value: EarsAPI.num(l["value"]),
                                                    hot: hot))
                    var bits = [EarsAPI.str(l["label"])]
                    let days = Int(EarsAPI.num(l["days"]))
                    if days > 0 { bits.append("quiet \(days) \(days == 1 ? "day" : "days")") }
                    let action = EarsAPI.str(l["action"])
                    if !action.isEmpty { bits.append(action) }
                    s.notes[name] = bits.filter { !$0.isEmpty }.joined(separator: " · ")
                }
            }
            if let h = (pipe["hot"] as? [[String: Any]])?.first {
                let action = EarsAPI.str(h["action"])
                s.next = EarsAPI.str(h["name"]) + (action.isEmpty ? "" : ": " + action)
            }
        }
        if let money, EarsAPI.flag(money["ok"]) {
            s.moneyOK = true
            s.month = EarsAPI.num(money["month"])
            s.last30 = EarsAPI.num(money["last30"])
            s.mrr = EarsAPI.num(money["mrr"])
            s.daily = ((money["daily"] as? [Any]) ?? []).map { EarsAPI.num($0) }
        }
        if let queue {
            s.calls = ((queue["items"] as? [[String: Any]]) ?? []).prefix(5).compactMap { it in
                let name = EarsAPI.str(it["name"])
                guard !name.isEmpty else { return nil }
                let bits = [EarsAPI.str(it["trade"]), EarsAPI.str(it["city"])].filter { !$0.isEmpty }
                return RoomSnapshot.Call(name: name, detail: bits.joined(separator: " · "))
            }
        }
        if let board {
            s.missions = board.active.prefix(4).map {
                RoomSnapshot.Mission(title: $0.title, status: $0.status, done: $0.stepsDone, total: $0.stepsTotal)
            }
            s.approvals = board.approvals.count
        }
        return s
    }
}

// MARK: - Panel art (SwiftUI drawn into the panel's texture)

enum RoomPanelArt {
    static let size = CGSize(width: 440, height: 310)              // points; same shape as the 44 x 31 cm panel

    @MainActor
    static func image(_ kind: PlaceKind, _ s: RoomSnapshot) -> UIImage? {
        let r = ImageRenderer(content: RoomPanelView(kind: kind, snap: s))
        r.scale = 2.5
        r.isOpaque = false
        return r.uiImage
    }
}

struct RoomPanelView: View {
    let kind: PlaceKind
    let snap: RoomSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: kind.icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
                Text(kind.title.uppercased())
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Color.chromeText2)
                Spacer(minLength: 0)
                if snap.offline {
                    Text("PC OFFLINE")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.5)
                        .foregroundStyle(Color.chromeWarm)
                }
                Circle()
                    .fill(snap.at == nil ? Color.chromeText3
                          : (snap.problem == nil && !snap.offline ? Color.chromeOnline : Color.chromeWarm))
                    .frame(width: 7, height: 7)
            }
            if snap.at == nil {
                note("Connecting to Rose's PC…")
            } else if let p = snap.problem {
                note(p)
            } else {
                content
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: RoomPanelArt.size.width, height: RoomPanelArt.size.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.03).opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.chromeIce.opacity(0.55), lineWidth: 1.5))
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .pipeline: pipeline
        case .calls: calls
        case .money: money
        case .missions: missions
        case .table, .rose: EmptyView()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17))
            .foregroundStyle(Color.chromeText2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var pipeline: some View {
        let top = max(1, snap.stages.map { $0.count }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(snap.stages.indices, id: \.self) { i in
                let st = snap.stages[i]
                HStack(spacing: 10) {
                    Text(st.label)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText2)
                        .frame(width: 82, alignment: .leading)
                    GeometryReader { g in
                        Capsule()
                            .fill(st.label == "Won" ? Color.chromeOnline : Color.chromeIce)
                            .opacity(st.count == 0 ? 0.18 : 0.85)
                            .frame(width: max(6, g.size.width * CGFloat(st.count) / CGFloat(top)))
                    }
                    .frame(height: 10)
                    Text("\(st.count)")
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            if !snap.next.isEmpty {
                Text("Next: " + snap.next)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.chromeWarm)
                    .lineLimit(2)
                    .padding(.top, 4)
            }
        }
    }

    private var calls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if snap.calls.isEmpty {
                note("No calls queued. Scout a town in ORBIT to fill the list.")
            }
            ForEach(snap.calls.indices, id: \.self) { i in
                let c = snap.calls[i]
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(i + 1). " + c.name)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    if !c.detail.isEmpty {
                        Text(c.detail)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText3)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private var money: some View {
        let goal = MoneyPlan.monthGoal
        let share = goal > 0 ? min(1, snap.month / goal) : 0
        let days = Array(snap.daily.suffix(14))
        let best = max(1, days.max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            if !snap.moneyOK {
                note("Stripe didn't send numbers. Check the Stripe key on Rose's PC.")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(RoomSnapshot.dollars(snap.month))
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(Color.chromeText)
                    Text("this month of " + RoomSnapshot.dollars(goal))
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText3)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(Color.chromeOnline).frame(width: max(8, g.size.width * CGFloat(share)))
                    }
                }
                .frame(height: 10)
                Text("Last 30 days " + RoomSnapshot.dollars(snap.last30) + "  ·  Monthly plans " + RoomSnapshot.dollars(snap.mrr))
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText2)
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(days.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.chromeOnline.opacity(days[i] > 0 ? 0.9 : 0.2))
                            .frame(width: 14, height: max(3, 54 * CGFloat(days[i] / best)))
                    }
                }
                .frame(height: 56, alignment: .bottom)
            }
        }
    }

    private var missions: some View {
        VStack(alignment: .leading, spacing: 10) {
            if snap.missions.isEmpty {
                note("No missions running. Ask Rose for one.")
            }
            ForEach(snap.missions.indices, id: \.self) { i in
                let m = snap.missions[i]
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    Text("\(m.done)/\(max(m.total, m.done)) steps · " + m.status.replacingOccurrences(of: "_", with: " "))
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText3)
                }
            }
            if snap.approvals > 0 {
                Text("\(snap.approvals) waiting for your OK")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.chromeWarm)
            }
        }
    }
}

// MARK: - The things in the room (SceneKit)

enum RoomNodes {
    static let moneyGreen = UIColor(red: 0.55, green: 0.95, blue: 0.72, alpha: 1)

    /// A Room OS panel: a 44 x 31 cm plane facing +Z (the anchor turns it to face the room).
    static func panel() -> SCNNode {
        let plane = SCNPlane(width: CGFloat(PlaceMath.panelSize.x), height: CGFloat(PlaceMath.panelSize.y))
        plane.cornerRadius = 0.02
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(white: 0.03, alpha: 0.85)
        m.isDoubleSided = true
        plane.firstMaterial = m
        let n = SCNNode(geometry: plane)
        n.name = "orbit.place.panel"
        return n
    }

    static func setPanel(_ n: SCNNode, image: UIImage) {
        n.geometry?.firstMaterial?.diffuse.contents = image
    }

    static func ring(radius: Float, y: Float, color: UIColor, power: CGFloat, pipe: CGFloat) -> SCNNode {
        let t = SCNTorus(ringRadius: CGFloat(radius), pipeRadius: pipe)
        t.ringSegmentCount = 96
        t.pipeSegmentCount = 6
        t.firstMaterial = HoloStageArt.glow(color, power)
        let n = SCNNode(geometry: t)
        n.position = SCNVector3(0, y, 0)
        return n
    }

    static func halo(_ size: CGFloat, _ color: UIColor, _ power: CGFloat) -> SCNNode {
        let p = SCNPlane(width: size, height: size)
        p.firstMaterial = HoloStageArt.sprite(HoloStageArt.glowDisc, color, power)
        let n = SCNNode(geometry: p)
        let face = SCNBillboardConstraint()
        face.freeAxes = .all
        n.constraints = [face]
        n.renderingOrder = 5
        return n
    }

    private static func small(_ tag: SCNNode, _ k: Float) -> SCNNode {
        tag.scale = SCNVector3(k, k, k)
        return tag
    }

    // MARK: Holo Table

    static func table() -> SCNNode {
        let root = SCNNode()
        root.name = "orbit.place.table"
        let base = SCNCylinder(radius: CGFloat(TableLayout.rimRadius + 0.025), height: 0.002)
        base.radialSegmentCount = 72
        let bm = SCNMaterial()
        bm.lightingModel = .constant
        bm.diffuse.contents = UIColor(white: 0.02, alpha: 0.55)
        base.firstMaterial = bm
        let baseNode = SCNNode(geometry: base)
        baseNode.position = SCNVector3(0, 0.001, 0)
        root.addChildNode(baseNode)
        root.addChildNode(ring(radius: TableLayout.rimRadius + 0.025, y: 0.002, color: HoloStageArt.ice, power: 1.2,
                               pipe: 0.0012))

        let spin = SCNNode()
        spin.name = "orbit.table.spin"
        root.addChildNode(spin)
        for i in TableLayout.rings.indices {
            spin.addChildNode(ring(radius: TableLayout.ringRadius(i), y: TableLayout.planetHeight, color: HoloStageArt.ice,
                                   power: 0.35, pipe: 0.0004))
        }
        let sun = SCNSphere(radius: 0.02)
        sun.segmentCount = 32
        sun.firstMaterial = HoloStageArt.glow(.white, 1.6)
        let sunNode = SCNNode(geometry: sun)
        sunNode.position = SCNVector3(0, TableLayout.planetHeight, 0)
        sunNode.addChildNode(halo(0.14, HoloStageArt.ice, 0.9))
        spin.addChildNode(sunNode)
        let content = SCNNode()
        content.name = "orbit.table.content"
        spin.addChildNode(content)

        let caption = small(SpatialNodes.label("Holo Table · connecting", dim: true), 0.9)
        caption.name = "orbit.table.caption"
        caption.position = SCNVector3(0, 0.25, 0)
        root.addChildNode(caption)
        return root
    }

    static func planetColor(_ p: TableLayout.Planet) -> UIColor {
        if p.lead.hot { return SpatialNodes.warm }
        if p.ring == 0 { return moneyGreen }
        return HoloStageArt.mix(.white, HoloStageArt.ice, Float(p.ring) / Float(max(1, TableLayout.rings.count - 1)))
    }

    /// The planets, towers and missions for what's live now (rebuilt only when the numbers change).
    static func fillTable(_ root: SCNNode, _ s: RoomSnapshot) {
        guard let content = root.childNode(withName: "orbit.table.content", recursively: true) else { return }
        for c in content.childNodes { c.removeFromParentNode() }

        var rings: [Int: SCNNode] = [:]
        for p in TableLayout.planets(s.leads) {
            let holder: SCNNode
            if let r = rings[p.ring] {
                holder = r
            } else {
                // each ring turns slowly on its own, inner rings faster, like orbits
                let r = SCNNode()
                r.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 90 + Double(p.ring) * 40)))
                content.addChildNode(r)
                rings[p.ring] = r
                holder = r
            }
            let g = SCNSphere(radius: CGFloat(p.size))
            g.segmentCount = 16
            g.firstMaterial = HoloStageArt.glow(planetColor(p), p.lead.hot ? 1.6 : 1.0)
            let n = SCNNode(geometry: g)
            n.name = "orbit.planet|" + p.lead.name
            n.simdPosition = p.position
            if p.lead.hot || p.ring == 0 {
                let tag = small(SpatialNodes.label(p.lead.name, dim: !p.lead.hot), 0.55)
                tag.position = SCNVector3(0, p.size + 0.012, 0)
                n.addChildNode(tag)
            }
            holder.addChildNode(n)
        }

        let towers = TableLayout.towers(s.daily)
        let best = towers.max { $0.value < $1.value }
        for t in towers {
            let box = SCNBox(width: 0.014, height: CGFloat(t.height), length: 0.014, chamferRadius: 0.002)
            box.firstMaterial = HoloStageArt.glow(moneyGreen, t.value > 0 ? 1.1 : 0.4)
            let n = SCNNode(geometry: box)
            n.simdPosition = t.position + SIMD3<Float>(0, t.height / 2, 0)
            content.addChildNode(n)
            if let b = best, b.value > 0, t == b {
                let tag = small(SpatialNodes.label(RoomSnapshot.dollars(b.value), dim: false), 0.6)
                tag.position = SCNVector3(0, t.height / 2 + 0.02, 0)
                n.addChildNode(tag)
            }
        }

        let sats = TableLayout.satellites(s.missions.count)
        if !sats.isEmpty {
            let orbit = SCNNode()
            orbit.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 60)))
            for (i, p) in sats.enumerated() {
                let m = s.missions[i]
                let colour: UIColor = m.status == "done" ? .white
                    : (m.status.contains("approv") ? SpatialNodes.warm : HoloStageArt.ice)
                let g = SCNBox(width: 0.008, height: 0.008, length: 0.008, chamferRadius: 0.001)
                g.firstMaterial = HoloStageArt.glow(colour, 1.2)
                let n = SCNNode(geometry: g)
                n.simdPosition = p
                n.eulerAngles = SCNVector3(0.6, 0.6, 0)
                orbit.addChildNode(n)
            }
            content.addChildNode(orbit)
        }

        if let cap = root.childNode(withName: "orbit.table.caption", recursively: true) {
            let won = s.stages.last?.count ?? 0
            let text: String = s.problem != nil ? "Holo Table · PC offline"
                : "\(s.leads.count) leads · \(won) won · \(RoomSnapshot.dollars(s.month)) this month"
                    + (s.offline ? " · PC offline" : "")
            SpatialNodes.setLabelNode(cap, text: text, dim: true)
        }
    }

    // MARK: Rose

    static func rose() -> SCNNode {
        let root = SCNNode()
        root.name = "orbit.place.rose"
        let floor = SCNPlane(width: 0.22, height: 0.22)
        floor.firstMaterial = HoloStageArt.sprite(HoloStageArt.glowDisc, HoloStageArt.ice, 0.5)
        let floorNode = SCNNode(geometry: floor)
        floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        floorNode.position = SCNVector3(0, 0.002, 0)
        root.addChildNode(floorNode)

        let body = SCNNode()
        body.name = "orbit.rose.body"
        body.position = SCNVector3(0, 0.17, 0)
        root.addChildNode(body)
        let rise = SCNAction.moveBy(x: 0, y: 0.012, z: 0, duration: 2.6)
        rise.timingMode = .easeInEaseOut
        body.runAction(.repeatForever(.sequence([rise, rise.reversed()])))

        let shell = SCNSphere(radius: 0.06)
        shell.segmentCount = 48
        shell.firstMaterial = HoloStageArt.nebula(power: 1.5)
        let shellNode = SCNNode(geometry: shell)
        shellNode.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 30)))
        body.addChildNode(shellNode)

        let core = SCNSphere(radius: 0.012)
        core.segmentCount = 24
        core.firstMaterial = HoloStageArt.glow(.white, 2.4)
        let coreNode = SCNNode(geometry: core)
        coreNode.name = "orbit.rose.core"
        body.addChildNode(coreNode)

        let rim = SCNSphere(radius: 0.064)
        rim.segmentCount = 48
        rim.firstMaterial = HoloStageArt.rim(HoloStageArt.ice, 2.2)
        body.addChildNode(SCNNode(geometry: rim))

        for i in 0..<2 {
            let first: Bool = i == 0
            let radius: Float = first ? 0.085 : 0.1
            let tiltX: Float = first ? 0.5 : -0.35
            let tiltZ: Float = first ? 0.2 : -0.4
            let turn: CGFloat = first ? 2 * CGFloat.pi : -2 * CGFloat.pi
            let period: TimeInterval = first ? 14 : 19
            let r = ring(radius: radius, y: 0, color: HoloStageArt.ice, power: 0.9, pipe: 0.0009)
            r.eulerAngles = SCNVector3(tiltX, 0, tiltZ)
            let spinner = SCNNode()
            spinner.name = "orbit.rose.ring|" + (first ? "14" : "-19")      // seconds a turn; minus = the other way
            spinner.addChildNode(r)
            spinner.runAction(.repeatForever(.rotateBy(x: 0, y: turn, z: 0, duration: period)), forKey: "spin")
            body.addChildNode(spinner)
        }
        body.addChildNode(halo(0.32, HoloStageArt.ice, 0.55))

        let tag = SpatialNodes.label("Rose · tap to talk", dim: false)
        tag.name = "orbit.rose.label"
        tag.position = SCNVector3(0, 0.29, 0)
        root.addChildNode(tag)
        return root
    }

    static func setRose(_ root: SCNNode, mood: RoseSpot.Mood) {
        let text: String
        switch mood {
        case .idle: text = "Rose · tap to talk"
        case .listening: text = "Listening…"
        case .thinking: text = "Thinking…"
        case .speaking: text = "Rose · tap to stop"
        }
        if let tag = root.childNode(withName: "orbit.rose.label", recursively: true) {
            SpatialNodes.setLabelNode(tag, text: text, dim: mood == .idle)
        }
        if let core = root.childNode(withName: "orbit.rose.core", recursively: true) {
            core.removeAction(forKey: "mood")
            core.scale = SCNVector3(1, 1, 1)
            let beat: (CGFloat, Double)?
            switch mood {
            case .speaking: beat = (1.8, 0.22)
            case .listening: beat = (1.45, 0.6)
            case .thinking: beat = (1.3, 0.35)
            case .idle: beat = nil
            }
            if let b = beat {
                let grow = SCNAction.scale(to: b.0, duration: b.1)
                grow.timingMode = .easeInEaseOut
                let shrink = SCNAction.scale(to: 1, duration: b.1)
                shrink.timingMode = .easeInEaseOut
                core.runAction(.repeatForever(.sequence([grow, shrink])), forKey: "mood")
            }
        }
        // Her rings turn faster while she thinks or talks (SceneKit nodes have no speed: the spin is re-run).
        let ringSpeed: Double = mood == .thinking ? 4 : (mood == .speaking ? 2 : 1)
        let prefix = "orbit.rose.ring|"
        root.enumerateChildNodes { n, _ in
            guard let name = n.name, name.hasPrefix(prefix), let signed = Double(name.dropFirst(prefix.count)),
                  signed != 0 else { return }
            let turn: CGFloat = signed > 0 ? 2 * CGFloat.pi : -2 * CGFloat.pi
            n.removeAction(forKey: "spin")
            n.runAction(.repeatForever(.rotateBy(x: 0, y: turn, z: 0, duration: abs(signed) / ringSpeed)), forKey: "spin")
        }
    }
}

// MARK: - Rose's voice from where she stands

/// Tap Rose: she listens (on-device speech recognition when the phone has it), asks Rose's PC, and answers in her own
/// voice, played as a positional sound where she stands. With AirPods head tracking (when Motion is already allowed
/// for ORBIT) the rig turns the listener with the head, so her voice stays put in the room as you look around.
@MainActor
final class RoseSpot {
    enum Mood: Equatable {
        case idle, listening, thinking, speaking
    }

    private(set) var mood: Mood = .idle
    private(set) var words: String?
    var onChange: ((Mood, String?) -> Void)?
    var headRef: (heading: Double, yaw: Float)?

    private weak var voiceNode: SCNNode?
    private weak var view: SCNView?
    private var speech: LiveSpeech?
    private var heads: HeadTracker?
    private var heading: Double?
    private var player: SCNAudioPlayer?
    private var voiceFile: URL?
    private var asking = 0
    private var listenStarted: CFTimeInterval = 0

    var present: Bool { voiceNode != nil }

    /// The AirPods heading (degrees, + = right) while they're connected and sending it.
    var headHeading: Double? { heads?.connected == true ? heading : nil }

    func attach(_ node: SCNNode, view: SCNView) {
        voiceNode = node
        self.view = view
        // Never a surprise permission prompt here: head tracking only if Motion is already allowed (Ears asks for it).
        guard heads == nil, CMHeadphoneMotionManager.authorizationStatus() == .authorized else { return }
        let h = HeadTracker()
        guard h.supported else { return }
        h.onHeading = { [weak self] deg, _ in self?.heading = deg }
        h.start()
        heads = h
    }

    func detach() {
        halt()
        voiceNode = nil
        heads?.stop()
        heads = nil
        heading = nil
        headRef = nil
    }

    func tap() {
        switch mood {
        case .idle: listen()
        case .listening:
            speech?.stop()
            set(.idle, nil)
        case .thinking: break
        case .speaking:
            stopVoice()
            set(.idle, words)
        }
    }

    /// The caption's close button: clears what she said, and stops her if she's still at it.
    func dismiss() {
        asking += 1
        if mood == .listening { speech?.stop() }
        stopVoice()
        set(.idle, nil)
    }

    /// Stops listening and talking (the screen went away).
    func halt() {
        asking += 1
        speech?.stop()
        stopVoice()
        if mood != .idle || words != nil { set(.idle, nil) }
    }

    private func listen() {
        stopVoice()
        headRef = nil                                  // you face the phone now: head tracking starts from here
        let s: LiveSpeech = speech ?? LiveSpeech()
        speech = s
        s.onUtterance = { [weak self] text in self?.ask(text) }
        s.start(continuous: false, hints: ["Rose"])
        listenStarted = CACurrentMediaTime()
        set(.listening, nil)
    }

    /// Per frame from the rig: the words heard so far, and back to idle when listening ended with nothing said
    /// (LiveSpeech closes by itself after 8 quiet seconds, or at once with a problem such as no microphone access).
    func poll() {
        guard mood == .listening, let s = speech else { return }
        if s.listening {
            let heard: String = s.partial
            if !heard.isEmpty, heard != words { set(.listening, heard) }
        } else if CACurrentMediaTime() - listenStarted > 1.0 {
            set(.idle, s.problem)
        }
    }

    private func ask(_ text: String) {
        asking += 1
        let mine: Int = asking
        set(.thinking, "“" + text + "”")
        Task { [weak self] in
            let answer: String = await RoseAPI.say(text, wait: 25)
            let mp3: Data? = await RoseAPI.voice(answer)
            let file: URL? = await Task.detached(priority: .userInitiated) { mp3.flatMap { RoseVoiceFile.mono($0) } }.value
            guard let self, self.asking == mine else {
                if let file { try? FileManager.default.removeItem(at: file) }
                return
            }
            self.speak(answer, file)
        }
    }

    private func speak(_ text: String, _ file: URL?) {
        guard let node = voiceNode, let file, let source = SCNAudioSource(url: file) else {
            if let file { try? FileManager.default.removeItem(at: file) }
            set(.idle, text)                           // no voice: her words stay on screen
            return
        }
        source.isPositional = true
        source.shouldStream = false
        source.volume = 1
        source.load()
        stopVoice()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        if let v = view, !v.audioEngine.isRunning { try? v.audioEngine.start() }
        let p = SCNAudioPlayer(source: source)
        p.didFinishPlayback = { [weak self, weak p] in
            let done: SCNAudioPlayer? = p
            let me: RoseSpot? = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated { me?.finished(done) }
            }
        }
        player = p
        voiceFile = file
        node.addAudioPlayer(p)
        (p.audioNode as? AVAudioPlayerNode)?.renderingAlgorithm = .HRTFHQ   // 3D on headphones, not just left-right
        set(.speaking, text)
    }

    private func finished(_ p: SCNAudioPlayer?) {
        guard let p, p === player else { return }
        stopVoice()
        set(.idle, words)
    }

    private func stopVoice() {
        if let p = player { voiceNode?.removeAudioPlayer(p) }
        player = nil
        if let f = voiceFile { try? FileManager.default.removeItem(at: f) }
        voiceFile = nil
    }

    private func set(_ m: Mood, _ w: String?) {
        mood = m
        words = w
        onChange?(m, w)
    }
}

/// SceneKit only places mono sound in 3D: Rose's mp3 as a mono file in tmp (nil if it can't be read).
enum RoseVoiceFile {
    static func mono(_ mp3: Data) -> URL? {
        let dir = FileManager.default.temporaryDirectory
        let tag = String(UUID().uuidString.prefix(8))
        let src = dir.appendingPathComponent("rose-spot-\(tag).mp3")
        let dst = dir.appendingPathComponent("rose-spot-\(tag).caf")
        defer { try? FileManager.default.removeItem(at: src) }
        do {
            try mp3.write(to: src, options: .atomic)
            let input = try AVAudioFile(forReading: src)
            let format = input.processingFormat
            let frames = AVAudioFrameCount(input.length)
            guard frames > 0,
                  let inBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
                  let outBuf = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frames) else { return nil }
            try input.read(into: inBuf)
            let n = Int(inBuf.frameLength)
            let channels = Int(format.channelCount)
            guard n > 0, channels > 0, let i = inBuf.floatChannelData, let o = outBuf.floatChannelData else { return nil }
            for f in 0..<n {
                var sum: Float = 0
                for c in 0..<channels { sum += i[c][f] }
                o[0][f] = sum / Float(channels)
            }
            outBuf.frameLength = inBuf.frameLength
            let out = try AVAudioFile(forWriting: dst, settings: mono.settings, commonFormat: .pcmFormatFloat32,
                                      interleaved: false)
            try out.write(from: outBuf)
            return dst
        } catch {
            try? FileManager.default.removeItem(at: dst)
            return nil
        }
    }
}

/// A finger or a pinching hand turning the Holo Table.
struct SpatialTableGrab {
    enum Source: Equatable {
        case touch
        case hand(Handedness)
    }

    var source: Source
    var lastAngle: Float
    var lastT: Double
    var velocity: Float
}

// MARK: - The sheet

struct SpatialPlaceSheet: View {
    @ObservedObject var rig: SpatialRig
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let id: UUID
        let kind: PlaceKind
    }

    private static let panels: [PlaceKind] = [.pipeline, .calls, .money, .missions]
    private static let holos: [PlaceKind] = [.table, .rose]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    Text("Pin live pieces of ORBIT to real surfaces. Save the space in Spaces and they come back where you left them once ORBIT recognises the room.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                        .fixedSize(horizontal: false, vertical: true)
                    ChromeCaps("Room OS · live panels")
                        .padding(.top, 4)
                    ForEach(SpatialPlaceSheet.panels) { k in row(k) }
                    ChromeCaps("Holograms")
                        .padding(.top, 4)
                    ForEach(SpatialPlaceSheet.holos) { k in row(k) }
                    if !items.isEmpty {
                        ChromeCaps("In this room")
                            .padding(.top, 4)
                        ForEach(items) { item in placedRow(item) }
                    }
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var items: [Item] {
        rig.placed.map { Item(id: $0.key, kind: $0.value) }.sorted { $0.kind.rawValue < $1.kind.rawValue }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT Spatial")
                Text("Room OS")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }

    private func row(_ k: PlaceKind) -> some View {
        let here = rig.placed.values.contains(k)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: k.icon)
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(Color.chromeIce)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.06), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(k.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                Text(k.line)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ChromePill(title: here ? "Move" : "Place", trailing: nil, height: 32, fontSize: 13) {
                rig.beginPlacing(k)
                dismiss()
            }
            .accessibilityIdentifier("place." + k.rawValue)
        }
        .padding(12)
        .chromeGlass(radius: 16)
    }

    private func placedRow(_ item: Item) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.icon)
                .foregroundStyle(Color.chromeIce)
            Text(item.kind.title)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText)
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                rig.removePlace(item.id)
            } label: {
                Text("Remove")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.chromeWarm)
                    .frame(minWidth: 44, minHeight: 36)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .chromeGlass(radius: 14)
    }
}

/// What Rose heard and what she said, under the stage while she's busy or until it's closed.
struct SpatialRoseCaption: View {
    let mood: RoseSpot.Mood
    let words: String?
    let close: () -> Void

    private var title: String {
        switch mood {
        case .idle, .speaking: return "Rose"
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: mood == .listening ? "waveform" : "sparkles")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.chromeIce)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.5)
                    .foregroundStyle(Color.chromeText3)
                if let w = words, !w.isEmpty {
                    Text(w)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.chromeText2)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Rose's caption")
        }
        .padding(12)
        .chromeGlass(radius: 16)
    }
}
