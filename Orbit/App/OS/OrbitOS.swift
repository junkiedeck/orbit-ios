import Foundation

// ORBIT OS: the typed client for Rose's /api/orbit/* routes (contract: docs/OS-API.md).
// Every model decodes leniently (missing or odd fields fall back to empty values), so a server change can never
// crash a screen. Errors come back as plain sentences the UI can show as-is.

// MARK: - Truth protocol

enum Truth: String, CaseIterable, Hashable {
    case verified, corroborated, estimate, inference, unknown

    init(raw: String) { self = Truth(rawValue: raw.lowercased().trimmingCharacters(in: .whitespaces)) ?? .unknown }
}

// MARK: - Any JSON value (action payloads, capture fields, feed data)

enum JSONValue: Codable, Hashable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "yes" : "no"
        default: return nil
        }
    }

    var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    var bool: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var array: [JSONValue] {
        if case .array(let a) = self { return a }
        return []
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    /// For JSONSerialization (request bodies).
    var any: Any {
        switch self {
        case .string(let s): return s
        case .number(let n): return n
        case .bool(let b): return b
        case .object(let o): return o.mapValues { $0.any }
        case .array(let a): return a.map { $0.any }
        case .null: return NSNull()
        }
    }
}

// MARK: - Lenient decoding helpers

extension KeyedDecodingContainer {
    func str(_ k: Key, _ d: String = "") -> String { (try? decodeIfPresent(String.self, forKey: k)) ?? d }
    func num(_ k: Key, _ d: Double = 0) -> Double { (try? decodeIfPresent(Double.self, forKey: k)) ?? d }
    func int(_ k: Key, _ d: Int = 0) -> Int {
        if let v = try? decodeIfPresent(Double.self, forKey: k) { return Int(v) }
        return d
    }
    func flag(_ k: Key, _ d: Bool = false) -> Bool { (try? decodeIfPresent(Bool.self, forKey: k)) ?? d }
    func list<T: Decodable>(_ t: T.Type, _ k: Key) -> [T] { (try? decodeIfPresent([T].self, forKey: k)) ?? [] }
    func strings(_ k: Key) -> [String] {
        let raw = (try? decodeIfPresent([JSONValue].self, forKey: k)) ?? []
        return raw.compactMap { $0.string }.filter { !$0.isEmpty }
    }
    func object(_ k: Key) -> [String: JSONValue] { (try? decodeIfPresent([String: JSONValue].self, forKey: k)) ?? [:] }
}

// MARK: - Shared shapes

struct Claim: Decodable, Hashable, Identifiable {
    let id: UUID
    let text: String
    let truth: Truth
    let source: String

    init(text: String, truth: Truth, source: String = "") {
        id = UUID()
        self.text = text
        self.truth = truth
        self.source = source
    }

    private enum K: String, CodingKey { case text, truth, source }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = UUID()
        text = c.str(.text)
        truth = Truth(raw: c.str(.truth))
        source = c.str(.source)
    }
}

/// Something Rose suggests doing. level 0 read-only, 1 reversible, 2 sensitive: the app always confirms level 2.
struct OSAction: Decodable, Hashable, Identifiable {
    let id: UUID
    let kind: String
    let label: String
    let payload: [String: JSONValue]
    let level: Int

    init(kind: String, label: String, payload: [String: JSONValue] = [:], level: Int = 0) {
        id = UUID()
        self.kind = kind
        self.label = label
        self.payload = payload
        self.level = level
    }

    private enum K: String, CodingKey { case kind, label, payload, level }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = UUID()
        kind = c.str(.kind)
        label = c.str(.label)
        payload = c.object(.payload)
        level = c.int(.level)
    }

    /// Calls, texts and anything level 2 need an explicit yes.
    var sensitive: Bool { level >= 2 || kind == "call" || kind == "text" }

    func str(_ key: String) -> String { payload[key]?.string ?? "" }
}

// MARK: - Think (command palette / core)

struct ThinkResult: Decodable {
    let answer: String
    let detail: String
    let claims: [Claim]
    let actions: [OSAction]
    let activity: [String]
    let mode: String
    let seconds: Double

    private enum K: String, CodingKey { case answer, detail, claims, actions, activity, mode, seconds }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        answer = c.str(.answer)
        detail = c.str(.detail)
        claims = c.list(Claim.self, .claims)
        actions = c.list(OSAction.self, .actions)
        activity = c.strings(.activity)
        mode = c.str(.mode, "auto")
        seconds = c.num(.seconds)
    }
}

// MARK: - Vision

struct GuideStep: Decodable, Hashable, Identifiable {
    var id: Int { n }
    let n: Int
    let text: String

    private enum K: String, CodingKey { case n, text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        n = c.int(.n)
        text = c.str(.text)
    }
}

struct VisionBiz: Decodable, Hashable {
    let name: String
    let category: String
    let score: Int
    let website: String
    let phone: String
    let lead: Bool

    private enum K: String, CodingKey { case name, category, score, website, phone, lead }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        name = c.str(.name)
        category = c.str(.category)
        score = c.int(.score)
        website = c.str(.website)
        phone = c.str(.phone)
        lead = c.flag(.lead)
    }
}

struct VisionCard: Decodable, Identifiable {
    var id: String { scanID.isEmpty ? title : scanID }
    let scanID: String
    let title: String
    let category: String
    let answer: String
    let observed: [String]
    let claims: [Claim]
    let textFound: [String]
    let steps: [GuideStep]
    let safety: String
    let biz: VisionBiz?
    let actions: [OSAction]
    let activity: [String]
    let seconds: Double
    let model: String

    private enum K: String, CodingKey {
        case scanID = "scan_id", title, category, answer, observed, claims, textFound = "text_found", steps, safety, biz
        case actions, activity, seconds, model
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        scanID = c.str(.scanID)
        title = c.str(.title, "Scan")
        category = c.str(.category)
        answer = c.str(.answer)
        observed = c.strings(.observed)
        claims = c.list(Claim.self, .claims)
        textFound = c.strings(.textFound)
        steps = c.list(GuideStep.self, .steps)
        safety = c.str(.safety)
        biz = try? c.decodeIfPresent(VisionBiz.self, forKey: .biz)
        actions = c.list(OSAction.self, .actions)
        activity = c.strings(.activity)
        seconds = c.num(.seconds)
        model = c.str(.model)
    }

    /// A card built on the phone alone (Rose's PC unreachable): only what the phone itself measured.
    init(localTitle: String, observed: [String], text: [String], note: String) {
        scanID = ""
        title = localTitle
        category = "on-device"
        answer = note
        self.observed = observed
        claims = [Claim(text: note, truth: .unknown)]
        textFound = text
        steps = []
        safety = ""
        biz = nil
        actions = []
        activity = ["On-device only: Rose's PC wasn't reachable"]
        seconds = 0
        model = "on-device"
    }
}

/// What the phone already knows about the frame, sent along as hints (never treated as truth by the server).
struct VisionHints {
    var labels: [(label: String, conf: Double)] = []
    var ocr: [String] = []
    var codes: [String] = []
    var selected: String = ""
    var lat: Double? = nil
    var lon: Double? = nil
    var camera: String = "back"

    var json: [String: Any] {
        let ls: [[String: Any]] = labels.prefix(12).map { l -> [String: Any] in ["label": l.label, "conf": (l.conf * 100).rounded() / 100] }
        var o: [String: Any] = ["labels": ls,
                                "ocr": Array(ocr.prefix(40)), "codes": Array(codes.prefix(8)), "selected": selected,
                                "camera": camera]
        if let lat, let lon { o["lat"] = lat; o["lon"] = lon }
        return o
    }
}

struct ScanItem: Decodable, Identifiable {
    var id: String { scanID }
    let scanID: String
    let t: Double
    let title: String
    let category: String
    let answer: String
    let mode: String
    let claims: [Claim]

    private enum K: String, CodingKey { case scanID = "scan_id", t, title, category, answer, mode, claims }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        scanID = c.str(.scanID)
        t = c.num(.t)
        title = c.str(.title)
        category = c.str(.category)
        answer = c.str(.answer)
        mode = c.str(.mode)
        claims = c.list(Claim.self, .claims)
    }
}

// MARK: - Capture

struct CaptureCard: Decodable, Hashable {
    let type: String
    let title: String
    let summary: String
    let fields: [String: JSONValue]
    let links: [String]
    let nextSteps: [String]
    let claims: [Claim]

    private enum K: String, CodingKey { case type, title, summary, fields, links, nextSteps = "next_steps", claims }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        type = c.str(.type, "note")
        title = c.str(.title)
        summary = c.str(.summary)
        fields = c.object(.fields)
        links = c.strings(.links)
        nextSteps = c.strings(.nextSteps)
        claims = c.list(Claim.self, .claims)
    }
}

struct CaptureResult: Decodable {
    let card: CaptureCard?
    let memoryID: Int?
    let captureID: String
    let activity: [String]

    private enum K: String, CodingKey { case card, saved, activity }
    private enum S: String, CodingKey { case memoryID = "memory_id", captureID = "capture_id" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        card = try? c.decodeIfPresent(CaptureCard.self, forKey: .card)
        activity = c.strings(.activity)
        if let s = try? c.nestedContainer(keyedBy: S.self, forKey: .saved) {
            memoryID = (try? s.decodeIfPresent(Int.self, forKey: .memoryID)) ?? nil
            captureID = s.str(.captureID)
        } else {
            memoryID = nil
            captureID = ""
        }
    }
}

struct CaptureItem: Decodable, Identifiable {
    var id: String { captureID }
    let captureID: String
    let t: Double
    let kind: String
    let card: CaptureCard?

    private enum K: String, CodingKey { case captureID = "capture_id", t, kind, card }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        captureID = c.str(.captureID)
        t = c.num(.t)
        kind = c.str(.kind)
        card = try? c.decodeIfPresent(CaptureCard.self, forKey: .card)
    }
}

// MARK: - Co-Pilot

struct CoachLine: Decodable, Hashable, Identifiable {
    let id: UUID
    let style: String
    let text: String

    private enum K: String, CodingKey { case style, text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = UUID()
        style = c.str(.style, "direct")
        text = c.str(.text)
    }
}

struct CoachResult: Decodable {
    let title: String
    let detected: String
    let approach: String
    let lines: [CoachLine]
    let unresolved: [String]
    let caution: String
    let whisper: String                    // ORBIT 3.0 Whisper: at most 12 words for his ear ("" = keep listening)
    let seconds: Double

    private enum K: String, CodingKey { case cue, lines, unresolved, caution, whisper, seconds }
    private enum Q: String, CodingKey { case title, detected, approach }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        if let q = try? c.nestedContainer(keyedBy: Q.self, forKey: .cue) {
            title = q.str(.title)
            detected = q.str(.detected)
            approach = q.str(.approach)
        } else {
            title = ""
            detected = ""
            approach = ""
        }
        lines = c.list(CoachLine.self, .lines)
        unresolved = c.strings(.unresolved)
        caution = c.str(.caution)
        whisper = c.str(.whisper)
        seconds = c.num(.seconds)
    }
}

// MARK: - Briefing + Reality Engine

struct Reality: Decodable, Hashable {
    let target: Double
    let actual: Double
    let gap: Double
    let daysLeft: Int
    let leads: Int
    let hot: Int
    let calls7d: Int
    let talks7d: Int
    let wonMonth: Int
    let avgDeal: Double
    let dealsNeeded: Int
    let callsPerDayNeeded: Int
    let basis: [String]

    private enum K: String, CodingKey {
        case target, actual, gap, daysLeft = "days_left", leads, hot, calls7d = "calls_7d", talks7d = "talks_7d"
        case wonMonth = "won_month", avgDeal = "avg_deal", dealsNeeded = "deals_needed"
        case callsPerDayNeeded = "calls_per_day_needed", basis
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        target = c.num(.target)
        actual = c.num(.actual)
        gap = c.num(.gap)
        daysLeft = c.int(.daysLeft)
        leads = c.int(.leads)
        hot = c.int(.hot)
        calls7d = c.int(.calls7d)
        talks7d = c.int(.talks7d)
        wonMonth = c.int(.wonMonth)
        avgDeal = c.num(.avgDeal)
        dealsNeeded = c.int(.dealsNeeded)
        callsPerDayNeeded = c.int(.callsPerDayNeeded)
        basis = c.strings(.basis)
    }
}

struct Briefing: Decodable {
    let date: String
    let objective: String
    let critical: String
    let opportunity: String
    let warning: String
    let priorities: [String]
    let reality: Reality?
    let generatedAt: String
    let cached: Bool

    private enum K: String, CodingKey {
        case date, objective, critical, opportunity, warning, priorities, reality, generatedAt = "generated_at", cached
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        date = c.str(.date)
        objective = c.str(.objective)
        critical = c.str(.critical)
        opportunity = c.str(.opportunity)
        warning = c.str(.warning)
        priorities = c.strings(.priorities)
        reality = try? c.decodeIfPresent(Reality.self, forKey: .reality)
        generatedAt = c.str(.generatedAt)
        cached = c.flag(.cached)
    }
}

// MARK: - Memory

struct MemoryItem: Decodable, Identifiable, Hashable {
    let id: Int
    let text: String
    let kind: String
    let source: String
    let importance: Double
    let created: String
    let updated: String
    let uses: Int

    private enum K: String, CodingKey { case id, text, kind, source, importance, created, updated, uses }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.int(.id)
        text = c.str(.text)
        kind = c.str(.kind, "fact")
        source = c.str(.source)
        importance = c.num(.importance, 0.5)
        created = c.str(.created)
        updated = c.str(.updated)
        uses = c.int(.uses)
    }
}

struct MemoryPage: Decodable {
    let items: [MemoryItem]
    let total: Int
    let byKind: [String: Int]

    private enum K: String, CodingKey { case items, stats }
    private enum S: String, CodingKey { case total, byKind = "by_kind" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        items = c.list(MemoryItem.self, .items)
        if let s = try? c.nestedContainer(keyedBy: S.self, forKey: .stats) {
            total = s.int(.total)
            byKind = ((try? s.decodeIfPresent([String: Double].self, forKey: .byKind)) ?? [:]).mapValues { Int($0) }
        } else {
            total = items.count
            byKind = [:]
        }
    }
}

// MARK: - Decisions (Black Box)

struct Decision: Decodable, Identifiable, Hashable {
    let id: String
    let t: Double
    let decision: String
    let reasoning: String
    let assumptions: [String]
    let expected: String
    let confidence: String
    let alternatives: [String]
    let reviewOn: String
    let outcome: String
    let lesson: String
    let status: String

    private enum K: String, CodingKey {
        case id, t, decision, reasoning, assumptions, expected, confidence, alternatives, reviewOn = "review_on"
        case outcome, lesson, status
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.str(.id)
        t = c.num(.t)
        decision = c.str(.decision)
        reasoning = c.str(.reasoning)
        assumptions = c.strings(.assumptions)
        expected = c.str(.expected)
        confidence = c.str(.confidence, "medium")
        alternatives = c.strings(.alternatives)
        reviewOn = c.str(.reviewOn)
        outcome = c.str(.outcome)
        lesson = c.str(.lesson)
        status = c.str(.status, "open")
    }
}

struct DecisionPage: Decodable {
    let items: [Decision]
    let due: [String]

    private enum K: String, CodingKey { case items, due }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        items = c.list(Decision.self, .items)
        due = c.strings(.due)
    }
}

private struct DecisionEnvelope: Decodable {
    let item: Decision?
    private enum K: String, CodingKey { case item }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        item = try? c.decodeIfPresent(Decision.self, forKey: .item)
    }
}

// MARK: - Missions (Rose's existing mission engine)

struct MissionStep: Decodable, Identifiable, Hashable {
    var id: Int { n }
    let n: Int
    let title: String
    let status: String
    let attempts: Int
    let output: String

    private enum K: String, CodingKey { case n, title, status, attempts, output }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        n = c.int(.n)
        title = c.str(.title)
        status = c.str(.status, "pending")
        attempts = c.int(.attempts)
        output = c.str(.output)
    }
}

struct MissionEvent: Decodable, Identifiable, Hashable {
    let id: UUID
    let ts: String
    let kind: String
    let text: String

    private enum K: String, CodingKey { case ts, kind, text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = UUID()
        ts = c.str(.ts)
        kind = c.str(.kind)
        text = c.str(.text)
    }
}

struct MissionApproval: Decodable, Identifiable, Hashable {
    let id: String
    let missionID: String
    let title: String
    let summary: String
    let risk: String
    let created: String
    let expires: String

    private enum K: String, CodingKey { case id, missionID = "mission_id", title, summary, risk, created, expires }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.str(.id)
        missionID = c.str(.missionID)
        title = c.str(.title)
        summary = c.str(.summary)
        risk = c.str(.risk)
        created = c.str(.created)
        expires = c.str(.expires)
    }
}

/// One mission: the live ones carry steps and events, the recent ones carry step counts.
struct MissionInfo: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let goal: String
    let status: String
    let error: String
    let summary: String
    let created: String
    let updated: String
    let stepsTotal: Int
    let stepsDone: Int
    let approvalsPending: Int
    let steps: [MissionStep]
    let events: [MissionEvent]
    let approvals: [MissionApproval]

    private enum K: String, CodingKey {
        case id, title, goal, status, error, summary, created, updated, stepsTotal = "steps_total"
        case stepsDone = "steps_done", approvalsPending = "approvals_pending", steps, events, approvals
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.str(.id)
        title = c.str(.title)
        goal = c.str(.goal)
        status = c.str(.status)
        error = c.str(.error)
        summary = c.str(.summary)
        created = c.str(.created)
        updated = c.str(.updated)
        steps = c.list(MissionStep.self, .steps)
        events = c.list(MissionEvent.self, .events)
        approvals = c.list(MissionApproval.self, .approvals)
        let total = c.int(.stepsTotal)
        stepsTotal = total > 0 ? total : steps.count
        let done = c.int(.stepsDone)
        stepsDone = done > 0 ? done : steps.filter { $0.status == "done" }.count
        approvalsPending = c.int(.approvalsPending)
    }

    /// Rose's mission statuses: planned, running, waiting_approval, paused, done, failed, cancelled.
    var running: Bool { ["planned", "running", "waiting_approval"].contains(status) }
    var needsYou: Bool { status == "waiting_approval" || approvalsPending > 0 }
    var progress: Double { stepsTotal > 0 ? Double(stepsDone) / Double(stepsTotal) : 0 }
}

struct MissionBoard: Decodable {
    let active: [MissionInfo]
    let recent: [MissionInfo]
    let approvals: [MissionApproval]
    let say: String

    private enum K: String, CodingKey { case active, recent, approvals, say }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        active = c.list(MissionInfo.self, .active)
        recent = c.list(MissionInfo.self, .recent)
        approvals = c.list(MissionApproval.self, .approvals)
        say = c.str(.say)
    }
}

// MARK: - Feed (continuity between iPhone and desktop)

struct FeedItem: Decodable, Identifiable, Hashable {
    let id: Int
    let t: Double
    let kind: String
    let title: String
    let data: [String: JSONValue]
    let from: String

    private enum K: String, CodingKey { case id, t, kind, title, data, from }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.int(.id)
        t = c.num(.t)
        kind = c.str(.kind)
        title = c.str(.title)
        data = c.object(.data)
        from = c.str(.from)
    }
}

struct FeedPage: Decodable {
    let items: [FeedItem]
    let now: Double

    private enum K: String, CodingKey { case items, now }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        items = c.list(FeedItem.self, .items)
        now = c.num(.now)
    }
}

private struct OKReply: Decodable {
    let ok: Bool
    let id: String
    private enum K: String, CodingKey { case ok, id }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        ok = c.flag(.ok)
        if let s = try? c.decodeIfPresent(String.self, forKey: .id) { id = s }
        else { id = String(c.int(.id)) }
    }
}

// MARK: - Errors

enum OSError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

// MARK: - The client

enum OrbitOS {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    /// A sentence for any error (what the UI shows).
    static func explain(_ error: Error) -> String {
        if let e = error as? LocalizedError, let d = e.errorDescription { return d }
        return "Something went wrong reaching Rose's PC."
    }

    private static func request(_ path: String, timeout: TimeInterval) throws -> URLRequest {
        guard RoseStore.isPaired, let base = RoseStore.baseURL, let key = RoseStore.key,
              let url = URL(string: base + path) else { throw RoseAPI.Failure.notPaired }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.setValue(key, forHTTPHeaderField: "X-Device")
        r.setValue("iphone", forHTTPHeaderField: "X-From")
        return r
    }

    private static func send(_ r: URLRequest) async throws -> Data {
        let res: (Data, URLResponse)
        do {
            res = try await session.data(for: r)
        } catch {
            if (error as? URLError)?.code == .cancelled || error is CancellationError { throw CancellationError() }
            if (error as? URLError)?.code == .timedOut { throw OSError.message("Rose's PC took too long to answer. Try again.") }
            throw RoseAPI.Failure.offline
        }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw RoseAPI.Failure.rejected }
        if code >= 400 {
            if let o = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any],
               let e = o["error"] as? String, !e.isEmpty { throw OSError.message(e) }
            throw RoseAPI.Failure.server(code)
        }
        return res.0
    }

    private static func decode<T: Decodable>(_ t: T.Type, _ d: Data) throws -> T {
        if let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let e = o["error"] as? String, !e.isEmpty, o["ok"] == nil { throw OSError.message(e) }
        do { return try JSONDecoder().decode(t, from: d) } catch {
            throw OSError.message("Rose's PC sent an answer ORBIT couldn't read.")
        }
    }

    private static func get<T: Decodable>(_ path: String, as t: T.Type, timeout: TimeInterval = 20) async throws -> T {
        try decode(t, try await send(try request(path, timeout: timeout)))
    }

    private static func post<T: Decodable>(_ path: String, _ body: [String: Any], as t: T.Type,
                                           timeout: TimeInterval = 60) async throws -> T {
        var r = try request(path, timeout: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try decode(t, try await send(r))
    }

    private static func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }

    // MARK: intelligence

    /// Ask the intelligence core. context: chat | project | memory | full (how much of Ethan's world Rose may read).
    static func think(_ text: String, mode: String = "auto", context: String = "memory",
                      history: [(q: String, a: String)] = [], where place: String = "core") async throws -> ThinkResult {
        let h: [[String: String]] = history.suffix(6).map { ["q": $0.q, "a": $0.a] }
        let body: [String: Any] = ["text": text, "mode": mode, "context": context, "history": h, "where": place]
        return try await post("/api/orbit/think", body, as: ThinkResult.self, timeout: 120)
    }

    /// Send a frame to Rose for a full analysis. Returns the intelligence card.
    static func vision(jpeg: Data, question: String = "", mode: String = "scan", hints: VisionHints = VisionHints(),
                       remember: Bool = false) async throws -> VisionCard {
        var r = try request("/api/orbit/vision", timeout: 120)
        r.httpMethod = "POST"
        r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        r.setValue(q(question), forHTTPHeaderField: "X-Question")
        r.setValue(mode, forHTTPHeaderField: "X-Mode")
        if let hj = try? JSONSerialization.data(withJSONObject: hints.json), let hs = String(data: hj, encoding: .utf8) {
            r.setValue(q(hs), forHTTPHeaderField: "X-Hints")
        }
        r.setValue(remember ? "1" : "0", forHTTPHeaderField: "X-Remember")
        r.httpBody = jpeg
        return try decode(VisionCard.self, try await send(r))
    }

    static func scans(limit: Int = 20) async throws -> [ScanItem] {
        struct Page: Decodable {
            let items: [ScanItem]
            private enum K: String, CodingKey { case items }
            init(from decoder: Decoder) throws { items = (try decoder.container(keyedBy: K.self)).list(ScanItem.self, .items) }
        }
        return try await get("/api/orbit/scans?limit=\(limit)", as: Page.self).items
    }

    /// Universal Capture: kind text | voice | photo | link.
    static func capture(kind: String, text: String, url: String = "", jpeg: Data? = nil) async throws -> CaptureResult {
        var body: [String: Any] = ["kind": kind, "text": text]
        if !url.isEmpty { body["url"] = url }
        if let jpeg { body["image_b64"] = jpeg.base64EncodedString() }
        return try await post("/api/orbit/capture", body, as: CaptureResult.self, timeout: 90)
    }

    static func captures(limit: Int = 30) async throws -> [CaptureItem] {
        struct Page: Decodable {
            let items: [CaptureItem]
            private enum K: String, CodingKey { case items }
            init(from decoder: Decoder) throws { items = (try decoder.container(keyedBy: K.self)).list(CaptureItem.self, .items) }
        }
        return try await get("/api/orbit/captures?limit=\(limit)", as: Page.self).items
    }

    /// Conversation Co-Pilot. consent=false: the transcript holds only Ethan's own words.
    static func coach(transcript: String, goal: String, prospect: [String: String] = [:], ask: String = "next",
                      consent: Bool) async throws -> CoachResult {
        let body: [String: Any] = ["transcript": String(transcript.suffix(6000)), "goal": goal, "prospect": prospect,
                                   "ask": ask, "consent": consent]
        return try await post("/api/orbit/coach", body, as: CoachResult.self, timeout: 45)
    }

    static func briefing(fresh: Bool = false) async throws -> Briefing {
        try await get("/api/orbit/briefing" + (fresh ? "?fresh=1" : ""), as: Briefing.self, timeout: fresh ? 120 : 30)
    }

    // MARK: memory

    static func memories(query: String = "", kind: String = "", limit: Int = 60) async throws -> MemoryPage {
        try await get("/api/orbit/memory?q=\(q(query))&kind=\(q(kind))&limit=\(limit)", as: MemoryPage.self)
    }

    /// op: add | correct | forget
    @discardableResult
    static func memory(_ op: String, id: Int? = nil, text: String = "", kind: String = "") async throws -> Bool {
        var body: [String: Any] = ["op": op]
        if let id { body["id"] = id }
        if !text.isEmpty { body["text"] = text }
        if !kind.isEmpty { body["kind"] = kind }
        return try await post("/api/orbit/memory", body, as: OKReply.self).ok
    }

    // MARK: decisions

    static func decisions() async throws -> DecisionPage { try await get("/api/orbit/decisions", as: DecisionPage.self) }

    static func addDecision(decision: String, reasoning: String, assumptions: [String], expected: String,
                            confidence: String, alternatives: [String], reviewOn: String) async throws -> Decision? {
        let body: [String: Any] = ["op": "add", "decision": decision, "reasoning": reasoning, "assumptions": assumptions,
                                   "expected": expected, "confidence": confidence, "alternatives": alternatives,
                                   "review_on": reviewOn]
        return try await post("/api/orbit/decisions", body, as: DecisionEnvelope.self).item
    }

    static func reviewDecision(id: String, outcome: String) async throws -> Decision? {
        try await post("/api/orbit/decisions", ["op": "review", "id": id, "outcome": outcome],
                       as: DecisionEnvelope.self, timeout: 90).item
    }

    // MARK: missions

    static func missions() async throws -> MissionBoard { try await get("/api/missions", as: MissionBoard.self) }

    static func mission(_ id: String) async throws -> MissionInfo {
        try await get("/api/orbit/mission?id=\(q(id))", as: MissionInfo.self)
    }

    /// Start a mission; returns its id.
    static func startMission(_ goal: String) async throws -> String {
        try await post("/api/orbit/mission", ["goal": goal], as: OKReply.self, timeout: 40).id
    }

    @discardableResult
    static func decide(approval id: String, approved: Bool) async throws -> Bool {
        _ = try await send(try jsonRequest("/api/missions/decide", ["id": id, "approved": approved]))
        return true
    }

    /// action: cancel | resume
    @discardableResult
    static func missionAction(_ action: String, id: String) async throws -> Bool {
        _ = try await send(try jsonRequest("/api/missions/action", ["action": action, "id": id]))
        return true
    }

    private static func jsonRequest(_ path: String, _ body: [String: Any]) throws -> URLRequest {
        var r = try request(path, timeout: 30)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return r
    }

    // MARK: continuity

    /// Long-poll: returns as soon as something new happened (or after ~25 s with no items).
    static func feed(since: Double) async throws -> FeedPage {
        try await get("/api/orbit/feed?since=\(since)", as: FeedPage.self, timeout: 40)
    }

    /// Put a card on the other screen (the desktop deck).
    static func push(kind: String = "show", title: String, data: [String: Any] = [:]) async {
        guard let r = try? jsonRequest("/api/orbit/push", ["kind": kind, "title": title, "data": data]) else { return }
        _ = try? await send(r)
    }
}
