import Foundation

// ORBIT 3.0 phase 3, Studio: what the phone knows about the camera products and how it talks to the PC
// (jarvisx/orbit_studio.py through the portal's /api/orbit/studio). The PC makes every page and video; nothing goes
// on the internet until the user confirms Publish.

enum StudioKind: String, CaseIterable, Identifiable {
    case proof, jobsnap, shelf, paper, repeatAfter = "repeat", director, shots, lot, tenmin, sign, listing, capture

    var id: String { rawValue }

    var title: String {
        switch self {
        case .proof: return "Proof"
        case .jobsnap: return "JobSnap"
        case .shelf: return "Shelf-to-Store"
        case .paper: return "Paper to Web"
        case .repeatAfter: return "Repeat-After-Me"
        case .director: return "Auto-Director"
        case .shots: return "Shot Caller"
        case .lot: return "Lot Shooter"
        case .tenmin: return "Ten-Minute Website"
        case .sign: return "Sign Mockup"
        case .listing: return "Listing Kit"
        case .capture: return "3D Capture"
        }
    }

    var icon: String {
        switch self {
        case .proof: return "wrench.and.screwdriver"
        case .jobsnap: return "square.split.2x1"
        case .shelf: return "cart"
        case .paper: return "doc.text.viewfinder"
        case .repeatAfter: return "person.wave.2"
        case .director: return "film"
        case .shots: return "video.badge.waveform"
        case .lot: return "car"
        case .tenmin: return "globe"
        case .sign: return "storefront"
        case .listing: return "house"
        case .capture: return "rotate.3d"
        }
    }

    /// One line: what it makes and who buys it.
    var pitch: String {
        switch self {
        case .proof: return "Photo of the worn part, the mechanic's words: a page the customer approves. Auto, plumbing, HVAC."
        case .jobsnap: return "Before and after, lined up with a ghost. The crew snaps on their own phones; it lands in their gallery."
        case .shelf: return "Film the shelves: products cut out, prices read, an online catalogue. You check it first."
        case .paper: return "Any paper menu or form becomes a live page. Menus get table QR codes; forms reach the owner."
        case .repeatAfter: return "The phone says a line, the owner repeats it: a clean 20-second ad in their own voice."
        case .director: return "Twenty seconds of footage becomes a steady, graded commercial cut to the beat, Rose's voiceover."
        case .shots: return "Rose calls the shots in your AirPods and rejects bad takes. A month of short videos."
        case .lot: return "Rose calls the angles, the phone reads the VIN, NHTSA fills the specs: a listing per car."
        case .tenmin: return "The owner talks for two minutes, you film twenty seconds and the sign: their finished site."
        case .sign: return "Their name as a real 3D sign (neon, letters, lightbox or A-frame) to see on their wall in AR."
        case .listing: return "Room-by-room photos made MLS-ready, a fair-housing-safe listing and a page. For realtors."
        case .capture: return "Walk around a room or a product for a minute: Rose's PC makes a 3D scene anyone can spin."
        }
    }

    /// The details asked before shooting.
    var fields: [StudioField] {
        let biz = StudioField(key: "business", label: "Business", hint: "Oak Street Tire")
        let phone = StudioField(key: "phone", label: "Their phone", hint: "555-0100", keyboard: .phone)
        let city = StudioField(key: "city", label: "Town", hint: "Springfield")
        let trade = StudioField(key: "trade", label: "What they do", hint: "tire shop")
        switch self {
        case .proof:
            return [biz, phone, StudioField(key: "email", label: "Shop email (optional)", hint: "", keyboard: .email),
                    StudioField(key: "notes", label: "What's wrong (or record the mechanic next)", hint: "")]
        case .jobsnap: return [biz, phone, city]
        case .shelf: return [biz, phone, city]
        case .paper:
            return [biz, phone, city, StudioField(key: "email", label: "Owner's email, for forms (optional)", hint: "",
                                                  keyboard: .email)]
        case .repeatAfter, .director, .shots: return [biz, trade, city, phone]
        case .lot: return [biz, phone, StudioField(key: "price", label: "Price", hint: "$8,900"),
                           StudioField(key: "notes", label: "Anything a buyer should know (optional)", hint: "")]
        case .tenmin: return [biz, trade, city, phone]
        case .sign:
            return [StudioField(key: "business", label: "What the sign says", hint: "Oak Street Tire"),
                    StudioField(key: "line2", label: "Second line (optional)", hint: "Open 7 days"),
                    StudioField(key: "style", label: "Style", hint: "",
                                choices: [("neon", "Neon"), ("letters", "Letters"), ("lightbox", "Lightbox"),
                                          ("aframe", "A-frame")]),
                    StudioField(key: "color", label: "Colour (optional: or from their storefront photo)", hint: "",
                                colour: true)]
        case .listing:
            return [StudioField(key: "business", label: "Agent or brokerage", hint: "Elm Street Realty"),
                    StudioField(key: "phone", label: "Agent's phone", hint: "555-0100", keyboard: .phone),
                    StudioField(key: "price", label: "Price", hint: "$425,000"),
                    StudioField(key: "notes", label: "Beds, baths, what's new (optional)", hint: "3 bed, 2 bath, new roof 2024")]
        case .capture:
            return [StudioField(key: "business", label: "What you're capturing", hint: "Oak Street Tire showroom")]
        }
    }
}

struct StudioField: Identifiable {
    enum Keyboard { case text, phone, email }
    let key: String
    let label: String
    let hint: String
    var keyboard: Keyboard = .text
    var choices: [(key: String, label: String)] = []     // pick one instead of typing (the first is the default)
    var colour = false                                   // a colour well; the value is "#rrggbb"
    var id: String { key }
}

struct StudioOutput: Identifiable {
    let name: String
    let kind: String
    let title: String
    var id: String { name }
}

struct StudioJob: Identifiable {
    let id: String
    let kind: StudioKind?
    let made: String
    let status: String
    let note: String
    let business: String
    let publicPath: String
    let email: String
    let created: Double
    let outputs: [StudioOutput]
    let actions: Int
    let raw: [String: Any]

    init(_ d: [String: Any]) {
        id = EarsAPI.str(d["id"])
        kind = StudioKind(rawValue: EarsAPI.str(d["kind"]))
        made = EarsAPI.str(d["made"])
        status = EarsAPI.str(d["status"])
        note = EarsAPI.str(d["note"])
        business = EarsAPI.str(d["business"])
        publicPath = EarsAPI.str(d["public"])
        email = EarsAPI.str(d["email"])
        created = EarsAPI.num(d["created"])
        if let list = d["outputs"] as? [[String: Any]] {
            outputs = list.map { StudioOutput(name: EarsAPI.str($0["name"]), kind: EarsAPI.str($0["kind"]),
                                              title: EarsAPI.str($0["title"])) }
            actions = (d["actions"] as? [[String: Any]])?.count ?? 0
        } else {
            outputs = []
            actions = Int(EarsAPI.num(d["actions"]))
        }
        raw = d
    }

    var working: Bool { status == "working" || status == "new" }
    var ready: Bool { status == "ready" }
    var failed: Bool { status == "failed" }
    var data: [String: Any] { raw["data"] as? [String: Any] ?? [:] }
    var page: StudioOutput? { outputs.first { $0.name == "page.html" } }
    var title: String {
        let t = EarsAPI.str(data["title"])
        let h = EarsAPI.str(data["headline"])
        return !t.isEmpty ? t : (!h.isEmpty ? h : (business.isEmpty ? made : business))
    }
}

struct StudioCrew: Identifiable {
    let business: String
    let path: String
    let expires: Double
    var id: String { path }
}

enum StudioAPI {
    static func url(_ path: String) -> URL? {
        guard let base = RoseStore.baseURL, !path.isEmpty else { return nil }
        return URL(string: base + path)
    }

    static func jobs() async throws -> (jobs: [StudioJob], crews: [StudioCrew]) {
        let d = try await EarsAPI.call("/api/orbit/studio", timeout: 20)
        let jobs = ((d["jobs"] as? [[String: Any]]) ?? []).map { StudioJob($0) }
        return (jobs, crews(d["crews"]))
    }

    static func job(_ id: String) async throws -> (job: StudioJob, preview: String, crews: [StudioCrew]) {
        let d = try await EarsAPI.call("/api/orbit/studio?id=\(id)", timeout: 20)
        return (StudioJob(d["job"] as? [String: Any] ?? [:]), EarsAPI.str(d["preview"]), crews(d["crews"]))
    }

    private static func crews(_ v: Any?) -> [StudioCrew] {
        ((v as? [[String: Any]]) ?? []).map {
            StudioCrew(business: EarsAPI.str($0["business"]), path: EarsAPI.str($0["path"]), expires: EarsAPI.num($0["exp"]))
        }
    }

    static func op(_ body: [String: Any], timeout: TimeInterval = 30) async throws -> [String: Any] {
        try await EarsAPI.call("/api/orbit/studio", body: body, timeout: timeout)
    }

    /// A new private job; returns its id.
    static func new(_ kind: StudioKind, _ fields: [String: String]) async throws -> String {
        var body: [String: Any] = ["op": "new", "kind": kind.rawValue]
        for (k, v) in fields { body[k] = v }
        let id = EarsAPI.str(try await op(body)["id"])
        if id.isEmpty { throw EarsAPI.Failure(message: "Rose's PC didn't start the job.") }
        return id
    }

    /// One captured file (a photo, a take, a voice note, prompts.json) into the job.
    static func upload(_ id: String, name: String, file: URL? = nil, data: Data? = nil, type: String) async throws {
        let q = "/api/orbit/studio/upload?id=\(id)&name=\(name)"
        let d = try await RoseAPI.send(q, file: file, data: data, type: type, timeout: 600)
        if !EarsAPI.flag(d["ok"]) {
            let e = EarsAPI.str(d["error"])
            throw EarsAPI.Failure(message: e.isEmpty ? "That file didn't reach your PC." : e)
        }
    }

    static func make(_ id: String, _ fields: [String: String] = [:]) async throws {
        var body: [String: Any] = ["op": "make", "id": id]
        for (k, v) in fields { body[k] = v }
        _ = try await op(body)
    }

    static func edit(_ id: String, _ data: [String: Any]) async throws {
        _ = try await op(["op": "edit", "id": id, "data": data])
    }

    /// Puts the page on the internet. Only ever called after the user confirms on screen.
    static func publish(_ id: String, emailOwner: Bool) async throws -> StudioJob {
        let d = try await op(["op": "publish", "id": id, "confirm": true, "email_owner": emailOwner,
                              "base": RoseStore.baseURL ?? ""])
        return StudioJob(d["job"] as? [String: Any] ?? [:])
    }

    static func unpublish(_ id: String) async throws {
        _ = try await op(["op": "unpublish", "id": id])
    }

    static func delete(_ id: String) async throws {
        _ = try await op(["op": "delete", "id": id])
    }

    /// Repeat-After-Me's lines.
    static func lines(_ fields: [String: String]) async throws -> [String] {
        var body: [String: Any] = ["op": "script", "kind": "repeat"]
        for (k, v) in fields { body[k] = v }
        return EarsAPI.strings(try await op(body, timeout: 90)["lines"])
    }

    /// Shot Caller's shot list.
    static func shots(_ fields: [String: String]) async throws -> [ShotPlan.Shot] {
        var body: [String: Any] = ["op": "script", "kind": "shots"]
        for (k, v) in fields { body[k] = v }
        let list = (try await op(body, timeout: 90)["shots"] as? [[String: Any]]) ?? []
        return list.map { ShotPlan.Shot(name: EarsAPI.str($0["name"]), say: EarsAPI.str($0["say"]),
                                        seconds: max(3, Int(EarsAPI.num($0["seconds"])))) }
    }

    static func crewLink(business: String, phone: String, city: String) async throws -> String {
        EarsAPI.str(try await op(["op": "crewlink", "business": business, "phone": phone, "city": city])["path"])
    }

    static func crewStop(_ path: String) async throws {
        _ = try await op(["op": "crewstop", "path": path])
    }
}
