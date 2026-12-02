import AppIntents
import Combine
import Foundation

// ORBIT in Siri, Spotlight, the Shortcuts app and the Action Button, plus the orbit:// deep-link router.
// No Shortcut setup needed: "Hey Siri, start Power Hour in ORBIT" works as soon as the app is installed.

// MARK: - Deep links

/// A screen ORBIT can be sent to from a link, a widget, a Live Activity or Siri.
enum OrbitRoute: Equatable {
    case scout(String), here, powerHour, walkIn, money, crew, brainLab, pipeline, rose, timelapse
    // ORBIT OS (1.0): the intelligence layer
    case vision, core, palette, capture, missions, copilot, briefing
    case radio                                     // ORBIT 3.0 #48 Radio Rose
    case live, deck, whisper, wingman, talk, halo, spar    // ORBIT 3.0 phase 2: in your ears
    case studio                                    // ORBIT 3.0 phase 3: camera products
    case hunt                                      // ORBIT 3.0 phase 4: Hot Signals, Street Scanner, Enhance
    case shield                                    // ORBIT 3.0 #29 Shield: the phone guards the PC
    case eye                                       // ORBIT 3.0 #25 Rose's Eye: a phone on a stand gives Rose sight
    case bio                                       // ORBIT 3.0 #17 Bio Mode: pulse and a breathing reset before calls
    case looks                                     // ORBIT 3.0 #16 Shape-shifter: ORBIT's look, rendered on the PC
    case ghost                                     // ORBIT 3.0 #15 Ghost Hands: Rose drives the phone while you watch
    case genesis                                   // ORBIT 3.0 #22 Genesis: Rose makes a tool from a sentence
    case genesisTool(String)                       // ... and one of those tools, open
    case town                                      // ORBIT 3.0 #23 Roseburg in a Box: test a pitch on a simulated town
    case avatar                                    // ORBIT 3.0 #26 Avatar + The Show: on camera without a face
    case highlights                                // ORBIT 3.0 #44 Highlight Factory: a reel for each player
    /// One Lens tool, opened directly: orbit://spatial, orbit://measure, orbit://tool?name=docs
    case lensTool(LensTool)
}

extension OrbitRoute: Identifiable {
    /// Lets Home present a route directly with `.sheet(item:)` / `.fullScreenCover(item:)`.
    var id: String {
        switch self {
        case .scout(let town): return "scout:" + town
        case .here: return "here"
        case .powerHour: return "powerhour"
        case .walkIn: return "walkin"
        case .money: return "money"
        case .crew: return "crew"
        case .brainLab: return "brainlab"
        case .pipeline: return "pipeline"
        case .rose: return "rose"
        case .timelapse: return "timelapse"
        case .vision: return "vision"
        case .core: return "core"
        case .palette: return "palette"
        case .capture: return "capture"
        case .missions: return "missions"
        case .copilot: return "copilot"
        case .briefing: return "briefing"
        case .radio: return "radio"
        case .live: return "live"
        case .deck: return "deck"
        case .whisper: return "whisper"
        case .wingman: return "wingman"
        case .talk: return "talk"
        case .halo: return "halo"
        case .spar: return "spar"
        case .studio: return "studio"
        case .hunt: return "hunt"
        case .shield: return "shield"
        case .eye: return "eye"
        case .bio: return "bio"
        case .looks: return "looks"
        case .ghost: return "ghost"
        case .genesis: return "genesis"
        case .genesisTool(let id): return "genesis:" + id
        case .town: return "town"
        case .avatar: return "avatar"
        case .highlights: return "highlights"
        case .lensTool(let t): return "tool:" + t.rawValue
        }
    }
}

/// Parses orbit:// links and holds the screen ORBIT should open next. Home watches `route`, opens it, then sets it to nil.
/// orbit://pair is NOT handled here (RoseStore.pair(from:) owns pairing), so handle() returns false for it.
final class OrbitRouter: ObservableObject {
    static let shared = OrbitRouter()

    @Published var route: OrbitRoute?

    /// true when `url` is one of ORBIT's screen links (route is then set on the main thread); false for anything else.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard let next = OrbitRouter.parse(url) else { return false }
        if Thread.isMainThread {
            route = next
        } else {
            DispatchQueue.main.async { self.route = next }
        }
        return true
    }

    /// orbit://scout?town=Roseburg, orbit://here, orbit://powerhour, orbit://walkin, orbit://money, orbit://crew,
    /// orbit://brainlab, orbit://pipeline, orbit://rose, orbit://timelapse. A scout link without a town scouts right here.
    /// ORBIT OS: orbit://vision, orbit://core, orbit://palette, orbit://capture, orbit://missions, orbit://copilot,
    /// orbit://briefing.
    static func parse(_ url: URL) -> OrbitRoute? {
        guard (url.scheme ?? "").lowercased() == "orbit" else { return nil }
        let host = (url.host ?? "").lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
        switch host {
        case "scout":
            let town = queryValue(url, "town")
            return town.isEmpty ? .here : .scout(town)
        case "here": return .here
        case "powerhour", "lockin": return .powerHour       // #21: the Lock-In card is on Power Hour's start screen
        case "walkin": return .walkIn
        case "money": return .money
        case "crew": return .crew
        case "brainlab": return .brainLab
        case "pipeline": return .pipeline
        case "rose": return .rose
        case "timelapse": return .timelapse
        case "vision", "scan", "lens": return .vision
        case "core", "os": return .core
        case "palette", "command", "ask": return .palette
        case "capture": return .capture
        case "missions", "mission": return .missions
        case "copilot": return .copilot
        case "briefing", "brief": return .briefing
        case "radio", "radiorose", "show": return .radio
        case "live", "roselive": return .live                          // ORBIT 3.0 phase 2: in your ears
        case "deck", "swipe", "swipedeck", "nod": return .deck
        case "whisper": return .whisper
        case "wingman", "callwingman": return .wingman
        case "talk", "talkmeter": return .talk
        case "halo": return .halo
        case "spar", "sparring", "practice": return .spar
        case "studio", "products", "jobsnap", "proof": return .studio          // ORBIT 3.0 phase 3
        case "rave", "reviews", "sign", "signs", "listing", "listings": return .studio   // phase 5, inside Studio
        case "hunt", "hot", "signals", "scanner", "trucks", "enhance": return .hunt   // ORBIT 3.0 phase 4
        case "shield", "guard", "security", "approvals": return .shield          // ORBIT 3.0 #29
        case "eye", "sight", "stand": return .eye                                 // ORBIT 3.0 #25
        case "bio", "pulse", "breathe", "calm": return .bio                       // ORBIT 3.0 #17
        case "looks", "skin", "theme", "shapeshifter": return .looks            // ORBIT 3.0 #16
        case "ghost", "ghosthands", "remotehands": return .ghost                 // ORBIT 3.0 #15
        case "genesis", "maketool", "mytools":                                   // ORBIT 3.0 #22: ?id= opens one tool
            let id = queryValue(url, "id").lowercased()
            return id.isEmpty ? .genesis : .genesisTool(id)
        case "town", "simtown", "roseburg", "pitchtest": return .town           // ORBIT 3.0 #23
        case "avatar", "theshow", "episode": return .avatar                     // ORBIT 3.0 #26
        case "highlights", "highlightfactory", "reels": return .highlights      // ORBIT 3.0 #44
        case "find", "findanything", "where", "whereis": return .lensTool(.spatial)  // #4: Find lives in Spatial
        case "roomos", "room", "holotable", "hologram": return .lensTool(.spatial)   // #28, #11, #12: Place in Spatial
        case "tool":
            return LensTool(rawValue: queryValue(url, "name").lowercased()).map { .lensTool($0) } ?? .vision
        default:
            if let t = LensTool(rawValue: host), t != .scan { return .lensTool(t) }   // orbit://spatial, orbit://measure
            return nil
        }
    }

    private static func queryValue(_ url: URL, _ name: String) -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let raw = items.first(where: { $0.name == name })?.value ?? ""
        let clean = raw.replacingOccurrences(of: "+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(clean.prefix(80))
    }
}

// MARK: - Intents that open ORBIT on a screen

struct OrbitScoutTownIntent: AppIntent {
    static var title: LocalizedStringResource = "Scout a Town"
    static var description = IntentDescription("Open ORBIT's Scout on a town and score every business there.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Town", requestValueDialog: IntentDialog("Which town should I scout?"))
    var town: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let t = String(town.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        OrbitRouter.shared.route = t.isEmpty ? .here : .scout(t)
        return .result()
    }
}

struct OrbitScoutHereIntent: AppIntent {
    static var title: LocalizedStringResource = "Scout Here"
    static var description = IntentDescription("Scout the businesses around where you're standing.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .here
        return .result()
    }
}

struct OrbitPowerHourIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Power Hour"
    static var description = IntentDescription("Open Power Hour: your call queue, one business after another.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .powerHour
        return .result()
    }
}

struct OrbitWalkInIntent: AppIntent {
    static var title: LocalizedStringResource = "Walk-in Mode"
    static var description = IntentDescription("Open Walk-in Mode: the businesses with no website on the street you're on.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .walkIn
        return .result()
    }
}

struct OrbitOpenMoneyIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Money Cockpit"
    static var description = IntentDescription("Open the Money Cockpit: revenue, recurring income and the monthly goal.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .money
        return .result()
    }
}

struct OrbitOpenCrewIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Crew"
    static var description = IntentDescription("Open the Crew: calls, missions and this week's scoreboard.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .crew
        return .result()
    }
}

struct OrbitTimelapseIntent: AppIntent {
    static var title: LocalizedStringResource = "Empire Timelapse"
    static var description = IntentDescription("Play the Empire Timelapse: every town scouted and every lead, over time.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .timelapse
        return .result()
    }
}

// MARK: - Intents that answer out loud (the app stays closed)

struct OrbitMoneyStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Money This Month"
    static var description = IntentDescription("Hear this month's revenue against the $1,400 goal, and your monthly recurring income.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = await OrbitIntentLines.money()
        return .result(value: line, dialog: "\(line)")
    }
}

struct OrbitHotLeadIntent: AppIntent {
    static var title: LocalizedStringResource = "Who Should I Call"
    static var description = IntentDescription("Hear your hottest lead: name, town, phone and the next move.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication   // names + phones: not on a locked screen

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = await OrbitIntentLines.hotLead()
        return .result(value: line, dialog: "\(line)")
    }
}

struct OrbitCallsTodayIntent: AppIntent {
    static var title: LocalizedStringResource = "Calls Today"
    static var description = IntentDescription("Hear how many calls you've made today against the goal of 20, and who's next.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication   // names + phones: not on a locked screen

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let line = await OrbitIntentLines.callsToday()
        return .result(value: line, dialog: "\(line)")
    }
}

/// The spoken sentences for the answer-only intents. Never throws: every path ends in a sentence Siri can say.
enum OrbitIntentLines {
    static let monthGoal: Double = 1400
    static let mrrGoal: Double = 500
    static let callGoal = 20
    // Roseburg, the home base the call queue measures distance from.
    static let homeQuery = "lat=43.2165&lon=-123.3417"

    static func money() async -> String {
        do {
            let r = try await RoseAPI.json("/api/stripe", timeout: 12)
            guard (r["ok"] as? Bool) == true else {
                let why = text(r, "error")
                return "I couldn't read Stripe. " + (why.isEmpty ? "Check the Stripe key on your PC." : why)
            }
            let month = number(r["month"])
            let mrr = number(r["mrr"])
            var s: String
            if month <= 0 {
                // Same nudge as the Money Cockpit: the Business Site is the offer with the monthly plan.
                let setup = MoneyPlan.businessSetup
                let share = Int((setup / monthGoal * 100).rounded())
                s = "No sales yet this month. That's $0 of the \(dollars(monthGoal)) goal. "
                    + "One Business Site, \(dollars(setup)) setup, gets you \(share) percent of the way."
            } else {
                let pct = Int((month / monthGoal * 100).rounded())
                s = "You've made \(dollars(month)) this month, \(pct) percent of the \(dollars(monthGoal)) goal."
                if month >= monthGoal {
                    s += " Goal smashed."
                } else {
                    s += " \(dollars(monthGoal - month)) to go."
                }
            }
            if mrr <= 0 {
                s += " No monthly plans yet. Every Business Site adds $79 a month toward the \(dollars(mrrGoal)) goal."
            } else {
                s += " Recurring income is \(dollars(mrr)) a month, toward the \(dollars(mrrGoal)) goal."
            }
            if text(r, "mode") == "test" {
                s += " These are Stripe test-mode numbers."
            }
            return s
        } catch {
            return failure(error)
        }
    }

    static func hotLead() async -> String {
        do {
            let r = try await RoseAPI.json("/api/pipeline?all=1", timeout: 12)
            let hot = (r["hot"] as? [[String: Any]]) ?? []
            if let h = hot.first {
                let name = text(h, "name")
                let city = text(h, "city")
                let phone = text(h, "phone")
                let label = text(h, "label")
                let action = text(h, "action")
                let who: String = name.isEmpty ? "an unnamed business" : name
                let inCity: String = city.isEmpty ? "" : " in \(city)"
                var s = "Your hottest lead is \(who)\(inCity)"
                if !label.isEmpty { s += ", at the \(label) stage" }
                if let d = h["days"] as? NSNumber, d.intValue > 0 {
                    s += ", quiet for \(d.intValue) \(d.intValue == 1 ? "day" : "days")"
                }
                s += "."
                if !action.isEmpty { s += " Next move: \(action)." }
                s += phone.isEmpty ? " There's no phone number on file." : " Their number is \(phone)."
                return s
            }
            let why = text(r, "error")
            if !why.isEmpty { return "I couldn't read the pipeline. \(why)" }
            let cols = (r["columns"] as? [[String: Any]]) ?? []
            let newCol = cols.first(where: { ($0["stage"] as? String) == "new" })
            let fresh = (newCol?["leads"] as? [[String: Any]]) ?? []
            if let f = fresh.first(where: { !text($0, "phone").isEmpty }) {
                let city = text(f, "city")
                let inCity: String = city.isEmpty ? "" : " in \(city)"
                return "No hot leads right now. Your best new lead is \(text(f, "name"))\(inCity). Call them at \(text(f, "phone"))."
            }
            return "No hot leads right now. Scout a town in ORBIT to find businesses with no website."
        } catch {
            return failure(error)
        }
    }

    static func callsToday() async -> String {
        do {
            let r = try await RoseAPI.json("/api/orbit/callqueue?\(homeQuery)&n=1", timeout: 12)
            guard r["called_today"] != nil else { return try await weekCalls() }
            let called = Int(number(r["called_today"]))
            var s: String
            if called <= 0 {
                s = "No calls yet today. The goal is \(callGoal)."
            } else if called < callGoal {
                s = "\(called) \(called == 1 ? "call" : "calls") today, \(callGoal - called) to go to hit \(callGoal)."
            } else {
                s = "\(called) calls today. You hit the goal of \(callGoal). Every extra call is a bonus."
            }
            let items = (r["items"] as? [[String: Any]]) ?? []
            if let n = items.first {
                let name = text(n, "name")
                let city = text(n, "city")
                let phone = text(n, "phone")
                if !name.isEmpty {
                    let inCity: String = city.isEmpty ? "" : " in \(city)"
                    let dial: String = phone.isEmpty ? "." : ", \(phone)."
                    s += " Next up: \(name)\(inCity)\(dial)"
                }
            }
            return s
        } catch {
            return failure(error)
        }
    }

    /// Older portals have no call queue yet: fall back to this week's count from the scoreboard.
    private static func weekCalls() async throws -> String {
        let s = try await RoseAPI.json("/api/score", timeout: 10)
        let this = s["this"] as? [String: Any]
        let week = Int(number(this?["calls"]))
        return "Your PC doesn't count today's calls yet. This week you've logged \(week) "
            + "\(week == 1 ? "call" : "calls"). The goal is \(callGoal) a day."
    }

    static func failure(_ error: Error) -> String {
        if let f = error as? RoseAPI.Failure {
            switch f {
            case .notPaired:
                return "ORBIT isn't paired with your PC yet. Open ORBIT and scan the pairing code."
            default:
                return f.errorDescription ?? "I couldn't reach your PC right now."
            }
        }
        return (error as? LocalizedError)?.errorDescription ?? "I couldn't reach your PC right now."
    }

    static func number(_ v: Any?) -> Double {
        if let n = v as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
        if let t = v as? String, let d = Double(t), d.isFinite { return d }
        return 0
    }

    static func text(_ d: [String: Any], _ key: String) -> String {
        ((d[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// $1,400 for whole amounts, $12.50 otherwise.
    static func dollars(_ v: Double) -> String {
        let whole = (v * 100).rounded().truncatingRemainder(dividingBy: 100) == 0
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = whole ? 0 : 2
        f.maximumFractionDigits = whole ? 0 : 2
        return "$" + (f.string(from: NSNumber(value: v)) ?? String(Int(v.rounded())))
    }
}

// MARK: - Siri phrases (max 10; every phrase names the app)

// MARK: - ORBIT OS intents (the Action button / Back Tap can run any of these)

struct OrbitVisionIntent: AppIntent {
    static var title: LocalizedStringResource = "Open ORBIT Vision"
    static var description = IntentDescription("Open ORBIT's camera intelligence: point at anything and ask Rose about it.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .vision
        return .result()
    }
}

struct OrbitCoreIntent: AppIntent {
    static var title: LocalizedStringResource = "Open the ORBIT Core"
    static var description = IntentDescription("Open ORBIT's intelligence core: briefing, missions, memory and the command palette.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .core
        return .result()
    }
}

struct OrbitCaptureIntent: AppIntent {
    static var title: LocalizedStringResource = "Capture with ORBIT"
    static var description = IntentDescription("Capture an idea, task, lead or photo; Rose sorts it for you.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrbitRouter.shared.route = .capture
        return .result()
    }
}

struct OrbitAskIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask ORBIT"
    static var description = IntentDescription("Ask Rose anything through ORBIT's intelligence core and hear a short answer.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication   // answers use business data

    @Parameter(title: "Question", requestValueDialog: IntentDialog("What do you want to know?"))
    var question: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let q = String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        var line = "Ask me something."
        if !q.isEmpty {
            do {
                let r = try await OrbitOS.think(q, mode: "auto", context: "memory", where: "siri")
                line = r.answer.isEmpty ? "Rose didn't have an answer for that." : r.answer
            } catch {
                line = OrbitOS.explain(error)
            }
        }
        return .result(value: line, dialog: "\(line)")
    }
}

struct OrbitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OrbitPowerHourIntent(),
                    phrases: ["Start Power Hour in \(.applicationName)", "\(.applicationName) power hour",
                              "Start calling with \(.applicationName)"],
                    shortTitle: "Power Hour", systemImageName: "bolt.fill")
        AppShortcut(intent: OrbitHotLeadIntent(),
                    phrases: ["Who should I call in \(.applicationName)", "\(.applicationName) hot lead",
                              "Next lead in \(.applicationName)"],
                    shortTitle: "Who to Call", systemImageName: "flame.fill")
        AppShortcut(intent: OrbitCallsTodayIntent(),
                    phrases: ["How many calls today in \(.applicationName)", "\(.applicationName) call count",
                              "Calls today in \(.applicationName)"],
                    shortTitle: "Calls Today", systemImageName: "phone.fill")
        AppShortcut(intent: OrbitMoneyStatusIntent(),
                    phrases: ["How much money in \(.applicationName)", "How much have I made in \(.applicationName)",
                              "\(.applicationName) money check"],
                    shortTitle: "Money Check", systemImageName: "dollarsign.circle.fill")
        AppShortcut(intent: OrbitScoutTownIntent(),
                    phrases: ["Scout a town in \(.applicationName)", "\(.applicationName) scout",
                              "Scout with \(.applicationName)"],
                    shortTitle: "Scout a Town", systemImageName: "scope")
        AppShortcut(intent: OrbitScoutHereIntent(),
                    phrases: ["Scout here with \(.applicationName)", "\(.applicationName) scout here",
                              "What's around me in \(.applicationName)"],
                    shortTitle: "Scout Here", systemImageName: "location.fill")
        AppShortcut(intent: OrbitWalkInIntent(),
                    phrases: ["Start Walk-in Mode in \(.applicationName)", "\(.applicationName) walk in",
                              "Walk in with \(.applicationName)"],
                    shortTitle: "Walk-in Mode", systemImageName: "figure.walk")
        AppShortcut(intent: OrbitOpenMoneyIntent(),
                    phrases: ["Open the Money Cockpit in \(.applicationName)", "Show my money in \(.applicationName)",
                              "\(.applicationName) money cockpit"],
                    shortTitle: "Money Cockpit", systemImageName: "chart.line.uptrend.xyaxis")
        AppShortcut(intent: OrbitVisionIntent(),
                    phrases: ["Open \(.applicationName) Vision", "\(.applicationName) vision",
                              "Scan with \(.applicationName)", "What am I looking at \(.applicationName)"],
                    shortTitle: "ORBIT Vision", systemImageName: "viewfinder")
        AppShortcut(intent: OrbitAskIntent(),
                    phrases: ["Ask \(.applicationName)", "\(.applicationName) think",
                              "Ask \(.applicationName) a question"],
                    shortTitle: "Ask ORBIT", systemImageName: "sparkles")
    }
}
