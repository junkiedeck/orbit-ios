import Foundation

// ORBIT 3.0 #1 Rose Live and #9 Sparring Partner: the timing of a spoken conversation. Pure Swift (EarsCore).

enum TurnTiming {
    static let trailing: Set<String> = ["and", "but", "so", "because", "or", "if", "the", "a", "an", "to", "of",
                                        "with", "for", "um", "uh", "like", "my", "your", "is", "was", "that", "then",
                                        "when", "what", "how", "about", "in", "on", "at", "i", "we", "you"]

    /// How long a pause ends the user's turn, given what he has said so far. A finished sentence answers fast; a
    /// sentence that stops on "and" or "the" waits, because he is still thinking.
    static func endDelay(_ partial: String) -> TimeInterval {
        let t = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return 1.2 }
        if let last = t.last, ".?!".contains(last) { return 0.7 }
        let words = TalkMeter.words(t)
        if let w = words.last, trailing.contains(w) { return 1.7 }
        if words.count < 3 { return 1.1 }
        return 0.95
    }
}

/// Cuts streamed text into pieces worth speaking as soon as each one is complete: sentences, or a long first
/// clause at a comma so the voice can start early. Decimals ("3.5"), "Dr." and "e.g." don't end a sentence.
struct SentenceChunker {
    private(set) var text = ""
    private var spoken = 0                       // characters already handed out
    private var first = true
    var firstClause = 60                         // the first piece may end at a comma once it is this long

    static let abbreviations: Set<String> = ["dr", "mr", "mrs", "ms", "st", "vs", "etc", "e.g", "i.e", "u.s", "inc",
                                             "co", "jr", "sr", "no", "approx", "ave", "mt"]

    /// Streamed text arrives as the whole answer so far (Apple's model) ...
    mutating func feed(full: String) -> [String] {
        if full.hasPrefix(text) {
            text = full
        } else {
            text = full                          // the model revised itself: keep what was already spoken
            spoken = min(spoken, text.count)
        }
        return take(final: false)
    }

    /// ... or as small additions (the PC's stream).
    mutating func append(_ delta: String) -> [String] {
        text += delta
        return take(final: false)
    }

    /// The rest, once the answer is complete.
    mutating func finish() -> [String] {
        take(final: true)
    }

    private mutating func take(final: Bool) -> [String] {
        var out: [String] = []
        while true {
            let chars = Array(text)
            guard spoken < chars.count else { break }
            guard let cut = boundary(chars, from: spoken, final: final) else { break }
            let piece = String(chars[spoken..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            spoken = cut
            if !piece.isEmpty {
                out.append(SentenceChunker.speakable(piece))
                first = false
            }
        }
        return out.filter { !$0.isEmpty }
    }

    /// Where the next piece ends (an index into `chars`), or nil if it isn't complete yet.
    private func boundary(_ chars: [Character], from start: Int, final: Bool) -> Int? {
        var i = start
        while i < chars.count {
            let c = chars[i]
            if c == "\n" && i > start { return i + 1 }
            if ".!?".contains(c) {
                // the end of a sentence needs a space (or newline) after it; at the very end, wait for more text
                guard i + 1 < chars.count else { return final ? chars.count : nil }
                var j = i + 1
                while j < chars.count, ".!?\"')".contains(chars[j]) { j += 1 }
                guard j < chars.count else { return final ? chars.count : nil }
                if chars[j] == " " || chars[j] == "\n" {
                    if c == "." && isAbbreviation(chars, dot: i) { i += 1; continue }
                    return j                     // "3.5" never gets here: no space after its dot
                }
            }
            if first && (c == "," || c == ";" || c == ":") && i - start >= firstClause && i + 1 < chars.count,
               chars[i + 1] == " " {
                return i + 1
            }
            i += 1
        }
        return final && start < chars.count ? chars.count : nil
    }

    private func isAbbreviation(_ chars: [Character], dot: Int) -> Bool {
        var k = dot - 1
        var word = ""
        while k >= 0, chars[k].isLetter || chars[k] == "." {
            word = String(chars[k]) + word
            k -= 1
        }
        let w = word.lowercased()
        if w.count == 1 { return true }                  // initials: "J. Smith"
        return SentenceChunker.abbreviations.contains(w)
    }

    /// Text a voice can read: no markdown symbols, no URLs read out letter by letter.
    static func speakable(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "#", with: "")
        t = t.replacingOccurrences(of: #"https?://\S+"#, with: "the link", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^\s*[-*•]\s+"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Barge-in: while Rose is talking, is the user cutting in? A voice above the room's level for long enough, or the
/// recognizer already hearing words. With echo cancellation (or AirPods) Rose's own voice doesn't count.
struct BargeIn {
    var margin = 12.0               // dB over the noise floor
    var hold = 0.28                 // seconds of voice before it counts as cutting in
    private var floor: Double?
    private var voiceSince: Double?

    mutating func reset() {
        voiceSince = nil
    }

    /// Feed the mic level (dBFS) and time while Rose is speaking. True when the user has cut in.
    mutating func level(_ db: Double, t: Double, speaking: Bool) -> Bool {
        if let f = floor {
            if !speaking || db < f { floor = db < f ? f + (db - f) * 0.3 : f + min(db - f, 20) * 0.001 }
        } else {
            floor = db
        }
        guard speaking else {
            voiceSince = nil
            return false
        }
        if db > (floor ?? db) + margin {
            if voiceSince == nil { voiceSince = t }
            return t - (voiceSince ?? t) >= hold
        }
        voiceSince = nil
        return false
    }

    /// The recognizer heard words while Rose was talking: two or more real words is a cut-in.
    static func heard(_ partial: String) -> Bool {
        TalkMeter.words(partial).filter { $0.count > 1 }.count >= 2
    }
}

/// Bearings for the street: which way a business is from where the user stands, relative to where his head points.
enum GeoBearing {
    /// Degrees clockwise from north, 0..<360.
    static func bearing(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dl = (lon2 - lon1) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let b = atan2(y, x) * 180 / .pi
        return (b + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Metres between two points (haversine).
    static func distance(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = p2 - p1, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }

    /// Where something at `bearing` is, relative to a head facing `heading`: -180...180, + = to the right.
    static func relative(bearing: Double, heading: Double) -> Double {
        HaloRing.wrap(bearing - heading)
    }

    /// "ahead", "on your right", "behind you" ...
    static func words(_ rel: Double) -> String {
        let a = abs(rel)
        if a <= 25 { return "straight ahead" }
        if a >= 140 { return "behind you" }
        if a <= 70 { return rel > 0 ? "ahead on your right" : "ahead on your left" }
        return rel > 0 ? "on your right" : "on your left"
    }
}
