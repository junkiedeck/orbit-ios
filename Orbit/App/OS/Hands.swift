import AVFoundation
import EventKit
import SwiftUI
import UIKit
import UserNotifications

// ORBIT HANDS: doing things on the phone itself, with no PC in the loop.
// iOS gives an app no way to tap other apps, so Hands uses what iOS does allow, instantly: public URL schemes,
// Shortcuts (which can change settings, play music, send messages after approval…), EventKit for reminders and
// calendar, notifications for timers, the torch and the screen brightness. Anything beyond that goes to Rose's PC,
// which can drive the phone with WebDriverAgent ("Remote Hands") and says so.

/// An ORBIT OS screen a result wants opened (the calling view presents it).
enum OSScreen: String, Identifiable, CaseIterable {
    case vision, core, palette, capture, missions, memory, decisions, briefing, copilot
    var id: String { rawValue }
}

/// What happened when an action ran.
enum ActionOutcome {
    case done(String)                       // finished: show (and maybe speak) this line
    case show(OSScreen)                     // open an ORBIT OS screen
    case xray(name: String, url: String)    // open Website X-Ray on this site
    case ask(String)                        // ask Rose this follow-up
    case failed(String)

    var line: String {
        switch self {
        case .done(let s), .failed(let s), .ask(let s): return s
        case .show(let s): return "Opening \(s.rawValue)."
        case .xray(let n, _): return "X-Ray on \(n)."
        }
    }
}

extension JSONValue {
    var dict: [String: JSONValue] {
        if case .object(let o) = self { return o }
        return [:]
    }
}

/// Runs a suggested action (from Rose's answers, Vision cards, captures). Level 2 actions must already be confirmed.
@MainActor
enum ActionRunner {
    static func perform(_ a: OSAction) async -> ActionOutcome {
        switch a.kind {
        case "open":
            let s = a.str("screen").lowercased()
            if let os = OSScreen(rawValue: s) { return .show(os) }
            if let url = URL(string: "orbit://" + s), OrbitRouter.shared.handle(url) { return .done("Opening \(s).") }
            return .failed("ORBIT doesn't have a \(s) screen.")
        case "mission":
            let goal = a.str("goal").isEmpty ? a.label : a.str("goal")
            do {
                _ = try await OrbitOS.startMission(goal)
                return .done("Mission started. It's in Missions.")
            } catch { return .failed(OrbitOS.explain(error)) }
        case "capture":
            let t = a.str("text").isEmpty ? a.label : a.str("text")
            do {
                let r = try await OrbitOS.capture(kind: "text", text: t)
                return .done("Captured: " + (r.card?.title ?? t))
            } catch { return .failed(OrbitOS.explain(error)) }
        case "remember":
            let t = a.str("text").isEmpty ? a.label : a.str("text")
            do {
                try await OrbitOS.memory("add", text: t, kind: a.str("kind"))
                return .done("Rose will remember that.")
            } catch { return .failed(OrbitOS.explain(error)) }
        case "hands":
            return await Hands.run(a.str("intent"), a.payload["args"]?.dict ?? [:])
        case "call", "text":
            return await Hands.run(a.kind, a.payload)
        case "scout":
            let town = a.str("town")
            OrbitRouter.shared.route = town.isEmpty ? .here : .scout(town)
            return .done("Scouting \(town.isEmpty ? "right here" : town).")
        case "xray":
            let u = a.str("url")
            guard !u.isEmpty else { return .failed("No website to X-Ray.") }
            return .xray(name: a.str("name").isEmpty ? a.label : a.str("name"), url: u)
        case "pipeline":
            OrbitRouter.shared.route = .pipeline
            return .done("Opening the pipeline.")
        case "ask", "guide":
            return .ask(a.str("text").isEmpty ? a.label : a.str("text"))
        default:
            return .failed("ORBIT can't do \"\(a.label)\" yet.")
        }
    }
}

@MainActor
enum Hands {
    /// App name -> URL that opens it (public URL schemes only).
    static let apps: [String: String] = [
        "spotify": "spotify://", "music": "music://", "apple music": "music://", "maps": "maps://",
        "apple maps": "maps://", "google maps": "comgooglemaps://", "messages": "sms://", "phone": "tel://",
        "safari": "x-web-search://", "notes": "mobilenotes://", "reminders": "x-apple-reminderkit://",
        "calendar": "calshow://", "mail": "message://", "photos": "photos-redirect://", "youtube": "youtube://",
        "tiktok": "snssdk1233://", "instagram": "instagram://", "capcut": "capcut://", "gmail": "googlegmail://",
        "chrome": "googlechrome://", "shortcuts": "shortcuts://", "stripe": "stripe://", "facebook": "fb://",
        "x": "twitter://", "twitter": "twitter://", "discord": "discord://", "telegram": "tg://",
        "clock": "clock-alarm://", "files": "shareddocuments://", "app store": "itms-apps://",
        "orbit settings": UIApplication.openSettingsURLString, "rose": "rose://",
    ]

    /// One line per thing Hands can do on its own (shown in the palette's help).
    static let abilities = [
        "Open an app: \"open spotify\"",
        "Call or text: \"call 541 555 0123\", \"text 5415550123 on my way\"",
        "Run any Shortcut: \"run shortcut Focus Work\" (Shortcuts can change settings and play music)",
        "Timer: \"timer 10 minutes\"",
        "Reminder: \"remind me to call Bill's Tire tomorrow\"",
        "Calendar: Rose can add an event when you ask her",
        "Torch: \"flashlight on\"   Brightness: \"brightness 40\"",
        "Directions: \"directions to Yoncalla Deli\"",
        "Anything else on the phone: Rose's PC can drive it (Remote Hands)",
    ]

    /// Instant local understanding of simple commands, so they work with no PC and no wait. nil = not a Hands command.
    static func parse(_ text: String) -> (intent: String, args: [String: JSONValue], label: String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"^(hey |ok |okay )?(rose|orbit)[, ]+"#, with: "", options: [.regularExpression, .caseInsensitive])
        let low = t.lowercased()
        if let m = match(#"^(open|launch|start|go to)\s+(the\s+)?(.+?)(\s+app)?$"#, low) {
            let key = m[3].trimmingCharacters(in: .whitespaces)
            if apps[key] != nil { return ("open.app", ["app": .string(key)], "Open \(key.capitalized)") }
        }
        if let m = match(#"^(call|dial|phone)\s+([+\d][\d\s\-().]{6,})$"#, low) {
            let digits = m[2].filter { $0.isNumber || $0 == "+" }
            return ("call", ["phone": .string(digits)], "Call \(m[2])")
        }
        if let m = match(#"^(text|message|sms)\s+([+\d][\d\-().]{6,})\s+(.+)$"#, t) {
            let digits = m[2].filter { $0.isNumber || $0 == "+" }
            return ("text", ["phone": .string(digits), "body": .string(m[3])], "Text \(m[2])")
        }
        if let m = match(#"^(turn\s+)?(the\s+)?(flash\s?light|torch)\s+(on|off)$"#, low) {
            return ("torch", ["on": .bool(m[4] == "on")], "Flashlight \(m[4])")
        }
        if let m = match(#"^turn\s+(on|off)\s+(the\s+)?(flash\s?light|torch)$"#, low) {
            return ("torch", ["on": .bool(m[1] == "on")], "Flashlight \(m[1])")
        }
        if let m = match(#"^(set\s+)?(a\s+)?timer\s+(for\s+)?(\d+)\s*(s|sec|second|m|min|minute|h|hr|hour)s?$"#, low),
           let n = Double(m[4]) {
            let unit = m[5].hasPrefix("h") ? 3600.0 : m[5].hasPrefix("m") ? 60.0 : 1.0
            return ("timer", ["seconds": .number(n * unit), "label": .string("ORBIT timer")], "Timer \(m[4]) \(m[5])")
        }
        if let m = match(#"^remind me (to\s+)?(.+?)(\s+in\s+(\d+)\s*(minute|min|hour|hr)s?|\s+tomorrow)?$"#, t) {
            var args: [String: JSONValue] = ["title": .string(m[2])]
            if !m[4].isEmpty, let n = Double(m[4]) {
                args["in_seconds"] = .number(n * (m[5].lowercased().hasPrefix("h") ? 3600 : 60))
            } else if m[3].lowercased().contains("tomorrow") {
                args["tomorrow"] = .bool(true)
            }
            return ("reminder", args, "Remind: \(m[2])")
        }
        if let m = match(#"^(set\s+)?(the\s+)?brightness\s+(to\s+)?(\d{1,3})\s*%?$"#, low), let n = Double(m[4]) {
            return ("brightness", ["level": .number(min(100, n) / 100)], "Brightness \(Int(min(100, n)))%")
        }
        if let m = match(#"^run\s+(the\s+)?shortcut\s+(.+)$"#, t) {
            return ("shortcut.run", ["name": .string(m[2])], "Run Shortcut \(m[2])")
        }
        if let m = match(#"^(directions|navigate|take me|drive)\s+to\s+(.+)$"#, t) {
            return ("maps", ["query": .string(m[2]), "directions": .bool(true)], "Directions to \(m[2])")
        }
        return nil
    }

    /// Do it. Calls and texts open the Phone / Messages app with everything filled in: you press call or send.
    static func run(_ intent: String, _ args: [String: JSONValue]) async -> ActionOutcome {
        func s(_ k: String) -> String { args[k]?.string ?? "" }
        switch intent {
        case "open.app":
            let key = s("app").lowercased()
            guard let raw = apps[key], let url = URL(string: raw) else { return .failed("I don't know how to open \(key) yet.") }
            return await open(url) ? .done("Opened \(key.capitalized).") : .failed("\(key.capitalized) isn't installed, or iOS said no.")
        case "shortcut.run":
            let name = s("name")
            guard !name.isEmpty, let url = URL(string: "shortcuts://x-callback-url/run-shortcut?name=\(enc(name))&x-success=orbit://hands") else {
                return .failed("Which Shortcut?")
            }
            return await open(url) ? .done("Running \"\(name)\" in Shortcuts.") : .failed("Shortcuts didn't open.")
        case "call":
            let n = s("phone").filter { $0.isNumber || $0 == "+" }
            guard n.count >= 7, let url = URL(string: "tel://" + n) else { return .failed("That number doesn't look right.") }
            return await open(url) ? .done("Calling \(s("name").isEmpty ? n : s("name")).") : .failed("The phone app didn't open.")
        case "text":
            let n = s("phone").filter { $0.isNumber || $0 == "+" }
            guard n.count >= 7, let url = URL(string: "sms:\(n)&body=\(enc(s("body")))") else { return .failed("That number doesn't look right.") }
            return await open(url) ? .done("Message ready. Press send if it looks right.") : .failed("Messages didn't open.")
        case "email":
            guard let url = URL(string: "mailto:\(s("to"))?subject=\(enc(s("subject")))&body=\(enc(s("body")))") else { return .failed("Bad email.") }
            return await open(url) ? .done("Email ready to send.") : .failed("Mail didn't open.")
        case "maps":
            let q = enc(s("query"))
            let raw = args["directions"]?.bool == true ? "maps://?daddr=\(q)" : "maps://?q=\(q)"
            guard let url = URL(string: raw) else { return .failed("Bad place.") }
            return await open(url) ? .done("Maps is open.") : .failed("Maps didn't open.")
        case "web":
            // a link, or a search when Rose only knows what to look for
            var raw = s("url")
            if raw.isEmpty, !s("query").isEmpty { raw = "https://www.google.com/search?q=" + enc(s("query")) }
            guard let url = URL(string: raw), url.scheme == "https" || url.scheme == "http" else { return .failed("Bad link.") }
            return await open(url) ? .done("Opened it in Safari.") : .failed("Safari didn't open.")
        case "torch":
            return torch(args["on"]?.bool ?? true)
        case "brightness":
            let v = max(0.02, min(1, args["level"]?.double ?? 0.5))
            guard let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen else { return .failed("No screen.") }
            screen.brightness = CGFloat(v)
            return .done("Brightness \(Int(v * 100))%.")
        case "copy":
            UIPasteboard.general.string = s("text")
            return .done("Copied.")
        case "timer":
            return await timer(seconds: args["seconds"]?.double ?? 60, label: s("label").isEmpty ? "ORBIT timer" : s("label"))
        case "reminder":
            return await reminder(title: s("title"), inSeconds: args["in_seconds"]?.double, tomorrow: args["tomorrow"]?.bool == true)
        case "event":
            return await event(title: s("title"), startISO: s("start"), minutes: args["minutes"]?.double ?? 30)
        case "rose.phone":
            // Remote Hands is Ghost Hands (3.0 #15): Rose's PC drives the phone through WebDriverAgent while you watch,
            // coming back to ORBIT takes it back, and anything she'd send waits for your Yes in Ghost Hands
            let cmd = s("command")
            guard !cmd.isEmpty else { return .failed("What should Rose do on the phone?") }
            let said = await GhostHands.shared.start(cmd)
            return GhostHands.shared.driving ? .done(said) : .failed(said)
        default:
            return .failed("Hands can't do \(intent) yet.")
        }
    }

    // MARK: pieces

    private static func open(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }

    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    private static func torch(_ on: Bool) -> ActionOutcome {
        guard let d = AVCaptureDevice.default(for: .video), d.hasTorch else { return .failed("This phone has no torch.") }
        do {
            try d.lockForConfiguration()
            if on { try d.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel) } else { d.torchMode = .off }
            d.unlockForConfiguration()
            return .done(on ? "Flashlight on." : "Flashlight off.")
        } catch {
            return .failed("The torch is busy (the camera may be using it).")
        }
    }

    private static func timer(seconds: Double, label: String) async -> ActionOutcome {
        let c = UNUserNotificationCenter.current()
        let ok = (try? await c.requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { return .failed("Notifications are off for ORBIT, so a timer couldn't ring. Turn them on in Settings.") }
        let content = UNMutableNotificationContent()
        content.title = "ORBIT"
        content.body = label + " is done."
        content.sound = .default
        let trig = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        do {
            try await c.add(UNNotificationRequest(identifier: "orbit-timer-" + UUID().uuidString, content: content, trigger: trig))
        } catch { return .failed("Couldn't set the timer.") }
        let m = Int(seconds) / 60, sec = Int(seconds) % 60
        return .done("Timer set: " + (m > 0 ? "\(m) min" : "") + (sec > 0 ? " \(sec) s" : "") + ".")
    }

    private static func reminder(title: String, inSeconds: Double?, tomorrow: Bool) async -> ActionOutcome {
        guard !title.isEmpty else { return .failed("Remind you about what?") }
        let store = EKEventStore()
        let ok = (try? await store.requestFullAccessToReminders()) ?? false
        guard ok else { return .failed("Reminders access is off for ORBIT. Turn it on in Settings > ORBIT.") }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = store.defaultCalendarForNewReminders()
        var due: Date?
        if let inSeconds { due = Date().addingTimeInterval(inSeconds) }
        else if tomorrow {
            let cal = Calendar.current
            due = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 1, to: Date()) ?? Date())
        }
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
        }
        do {
            try store.save(r, commit: true)
            return .done("Reminder saved: \(title).")
        } catch { return .failed("Reminders didn't save it.") }
    }

    private static func event(title: String, startISO: String, minutes: Double) async -> ActionOutcome {
        guard !title.isEmpty else { return .failed("What's the event?") }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let local = DateFormatter()
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let start = f.date(from: startISO) ?? local.date(from: startISO) else { return .failed("I need a start time for that event.") }
        let store = EKEventStore()
        let ok = (try? await store.requestWriteOnlyAccessToEvents()) ?? false
        guard ok else { return .failed("Calendar access is off for ORBIT. Turn it on in Settings > ORBIT.") }
        let e = EKEvent(eventStore: store)
        e.title = title
        e.startDate = start
        e.endDate = start.addingTimeInterval(max(5, minutes) * 60)
        e.calendar = store.defaultCalendarForNewEvents
        do {
            try store.save(e, span: .thisEvent)
            return .done("On your calendar: \(title).")
        } catch { return .failed("The calendar didn't save it.") }
    }

    /// Regex groups (all of them, "" for groups that didn't take part), or nil when it doesn't match.
    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            guard r.location != NSNotFound, let rr = Range(r, in: s) else { return "" }
            return String(s[rr])
        }
    }
}
