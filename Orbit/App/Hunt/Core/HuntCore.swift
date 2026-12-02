import Foundation

// ORBIT 3.0 phase 4 (Hunt): what the camera's text holds, and when to act on it. Pure Swift (Foundation only) so CI's
// `swift test` checks it: contractor licence numbers on work trucks (Truck Spotter), "Grand Opening" style banners and
// business signs (Street Scanner), phone numbers, and licence plates, which are dropped before anything is sent or shown.

enum HuntText {
    static let banners: [(key: String, label: String)] = [
        ("grand opening", "Grand Opening"), ("now open", "Now Open"),
        ("under new management", "Under New Management"), ("new management", "Under New Management"),
        ("under new ownership", "New Owners"), ("new owners", "New Owners"), ("coming soon", "Coming Soon")]

    static let businessWords: Set<String> = [
        "llc", "inc", "co", "company", "auto", "automotive", "repair", "tire", "tires", "salon", "barber", "cafe",
        "coffee", "espresso", "pizza", "grill", "bar", "tavern", "pub", "diner", "restaurant", "kitchen", "bakery",
        "market", "grocery", "store", "shop", "boutique", "dental", "clinic", "vet", "pet", "grooming", "plumbing",
        "heating", "hvac", "electric", "roofing", "construction", "contractor", "landscaping", "lawn", "nursery",
        "hardware", "insurance", "realty", "law", "tax", "fitness", "gym", "tattoo", "nails", "spa", "massage",
        "storage", "towing", "glass", "detailing", "motors", "feed", "florist", "photography", "studio", "printing",
        "cleaners", "motel", "inn", "tacos", "burgers", "bbq", "thai", "sushi", "donuts", "brewing", "pharmacy",
        "gallery", "antiques", "thrift", "jewelry", "furniture", "flooring", "painting", "welding", "excavation",
        "septic", "pest", "locksmith", "appliance", "services", "service", "supply", "rentals", "equipment",
        "garage", "collision", "mechanic", "plumber", "builders"]

    private static let ccbPattern = try! NSRegularExpression(
        pattern: #"\bCCB\s*(?:#|NO\.?|NUMBER|LIC(?:ENSE)?\.?)?\s*[:#]?\s*(\d{4,7})\b"#, options: [.caseInsensitive])
    private static let phonePattern = try! NSRegularExpression(
        pattern: #"(?<!\d)(?:\+?1[\s.-]?)?\(?([2-9]\d{2})\)?[\s.-]?(\d{3})[\s.-]?(\d{4})(?!\d)"#)
    private static let platePattern = try! NSRegularExpression(pattern: #"^[A-Z0-9]{2,4}[ -]?[A-Z0-9]{2,4}$"#)

    private static func whole(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }

    /// Oregon contractor licence numbers in what the camera read ("CCB# 123456" painted on a work truck).
    static func ccbNumbers(in lines: [String]) -> [String] {
        let text = lines.joined(separator: " ")
        var out: [String] = []
        for m in ccbPattern.matches(in: text, range: whole(text)) {
            guard let r = Range(m.range(at: 1), in: text) else { continue }
            let n = String(text[r])
            if !out.contains(n) { out.append(n) }
        }
        return out
    }

    /// A new-business banner: Grand Opening, Now Open, Under New Management, New Owners, Coming Soon.
    static func banner(in lines: [String]) -> String? {
        let low = lines.joined(separator: " ").lowercased()
        return banners.first { low.contains($0.key) }?.label
    }

    static func phones(in text: String) -> [String] {
        phonePattern.matches(in: text, range: whole(text)).compactMap { m -> String? in
            guard let a = Range(m.range(at: 1), in: text), let b = Range(m.range(at: 2), in: text),
                  let c = Range(m.range(at: 3), in: text) else { return nil }
            return "\(text[a])-\(text[b])-\(text[c])"
        }
    }

    /// A line that could be a licence plate (letters and digits, 5 to 8 of them): never sent, never shown.
    static func looksLikePlate(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces).uppercased()
        let bare = t.filter { $0 != " " && $0 != "-" }
        guard (5...8).contains(bare.count), platePattern.firstMatch(in: t, range: whole(t)) != nil else { return false }
        return bare.contains { $0.isLetter } && bare.contains { $0.isNumber }
    }

    /// What a frame read, ready to send: spaces tidied, plates and scraps dropped, no repeats, at most 12 lines.
    static func clean(_ lines: [String]) -> [String] {
        var out: [String] = []
        for l in lines {
            let t = l.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard t.count >= 3, t.count <= 80, !looksLikePlate(t), !out.contains(t) else { continue }
            out.append(t)
            if out.count == 12 { break }
        }
        return out
    }

    /// Worth asking the PC about: a banner, a phone number, a trade word or a name ("Joe's").
    static func worthSending(_ lines: [String]) -> Bool {
        guard !lines.isEmpty else { return false }
        let text = lines.joined(separator: " ")
        if banner(in: lines) != nil || !phones(in: text).isEmpty { return true }
        let low = text.lowercased()
        if low.contains("'s ") || low.hasSuffix("'s") { return true }
        let words = low.split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.contains { businessWords.contains($0) }
    }
}

/// Street Scanner's throttle: not more than one send every `minGap` seconds, and the same sign once per `forget`.
struct SightGate {
    let minGap: Double
    let forget: Double
    private var last = -1_000_000.0
    private var recent: [String: Double] = [:]

    init(minGap: Double = 3, forget: Double = 90) {
        self.minGap = minGap
        self.forget = forget
    }

    mutating func allow(_ lines: [String], at t: Double) -> Bool {
        let key = lines.joined(separator: "|").lowercased()
        guard !key.isEmpty, t - last >= minGap else { return false }
        recent = recent.filter { t - $0.value < forget }
        if recent[key] != nil { return false }
        recent[key] = t
        last = t
        return true
    }
}

/// Truck Spotter: look a licence number up once, then not again for `window` seconds (trucks sit in traffic).
struct OnceEvery {
    let window: Double
    private var seen: [String: Double] = [:]

    init(_ window: Double) {
        self.window = window
    }

    mutating func first(_ key: String, at t: Double) -> Bool {
        if let s = seen[key], t - s < window { return false }
        seen[key] = t
        return true
    }
}

/// Enhance: the lines read across a burst of frames, voted. A line counts when two frames agree on it or one frame is
/// very sure; the version read with the most confidence is kept.
struct TextVote {
    private var order: [String] = []
    private var votes: [String: (count: Int, best: Float, text: String)] = [:]

    init() {}

    private static func key(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    mutating func add(_ lines: [(String, Float)]) {
        var seenHere: Set<String> = []
        for (text, confidence) in lines {
            let k = TextVote.key(text)
            guard !k.isEmpty, !seenHere.contains(k) else { continue }
            seenHere.insert(k)
            if var v = votes[k] {
                v.count += 1
                if confidence > v.best {
                    v.best = confidence
                    v.text = text
                }
                votes[k] = v
            } else {
                votes[k] = (1, confidence, text)
                order.append(k)
            }
        }
    }

    func result(minVotes: Int = 2, sure: Float = 0.8) -> [String] {
        order.compactMap { k -> String? in
            guard let v = votes[k], v.count >= minVotes || v.best >= sure else { return nil }
            return v.text
        }
    }
}
