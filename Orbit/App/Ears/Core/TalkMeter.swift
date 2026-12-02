import Foundation

// ORBIT 3.0 #46 Talk Meter. Pure Swift (EarsCore, unit-tested on CI).
// iOS gives an app one microphone at a time, so ORBIT tells the user from the other person by loudness: his own voice
// is much louder in his AirPods' mic (or in the phone in his hand) than someone a metre away. A three-second
// calibration ("say a few words") learns his level; until then two loudness groups are split automatically.
// Only numbers are kept: talk time, pace, filler words, questions. The words themselves are never stored.

struct TalkSummary: Equatable, Codable {
    var seconds = 0.0               // how long the meter ran
    var mine = 0.0                  // seconds the user talked
    var theirs = 0.0                // seconds the other side talked
    var words = 0
    var wpm = 0.0                   // The user's pace over the whole conversation
    var fillers: [String: Int] = [:]
    var questions = 0
    var longest = 0.0               // The user's longest stretch without letting the other side in
    var alerts = 0

    var share: Double {             // The user's share of the talking, 0...1
        mine + theirs > 0 ? mine / (mine + theirs) : 0
    }

    var fillerTotal: Int { fillers.values.reduce(0, +) }

    /// Plain-English coaching, best first. Talk share and pace are judged against what sales coaching
    /// commonly aims for (listen more than you talk; ~140-170 words a minute).
    func notes() -> [String] {
        var out: [String] = []
        let pct = Int((share * 100).rounded())
        if mine + theirs >= 20 {
            if share > 0.65 {
                out.append("You talked \(pct)% of the time. Aim under 50%: ask one question, then let them talk.")
            } else if share < 0.30 {
                out.append("You talked \(pct)% of the time. Good listening; make sure you still asked for a next step.")
            } else {
                out.append("You talked \(pct)% of the time. That's a healthy balance.")
            }
        }
        if words >= 30 {
            if wpm > 175 {
                out.append("Pace \(Int(wpm)) words a minute: slow down a little, especially on the price.")
            } else if wpm < 110 {
                out.append("Pace \(Int(wpm)) words a minute: a bit slow; pick it up so they stay with you.")
            } else {
                out.append("Pace \(Int(wpm)) words a minute: easy to follow.")
            }
        }
        if longest >= 45 {
            out.append("Your longest stretch was \(Int(longest)) seconds. Break long explanations with a question.")
        }
        if questions == 0 && words >= 40 {
            out.append("You didn't ask a question. Ask about their business before you pitch.")
        } else if questions > 0 {
            out.append("You asked \(questions) question\(questions == 1 ? "" : "s").")
        }
        let f = fillerTotal
        if f >= 3 {
            let top = fillers.sorted { $0.value > $1.value }.prefix(2).map { "\"\($0.key)\" \($0.value)x" }
            out.append("Filler words: \(f) (\(top.joined(separator: ", "))). A short pause sounds more sure.")
        }
        return out
    }
}

struct TalkMeter {
    enum Mode: String, Codable {
        case wearer         // mic close to the user (AirPods or the phone in his hand): loud = the user
        case solo           // practice: every voice the mic hears is the user; the other side is reported separately
    }

    enum Alert: Equatable {
        case longTalk(seconds: Int)
        case fast(wpm: Int)
    }

    enum Speaker: Equatable {
        case me, them
    }

    let mode: Mode
    var voiceMargin = 9.0           // dB above the room's noise floor that counts as a voice
    var meMargin = 9.0              // dB below the user's calibrated level that still counts as the user
    var longTalkAfter = 45.0        // seconds of the user talking without a break before the first nudge
    var fastWPM = 190.0
    private(set) var summary = TalkSummary()
    private(set) var run = 0.0      // The user's current stretch, seconds
    private(set) var meLevel: Double?
    private var floor: Double?
    private var start: Double?
    private var lastT: Double?
    private var theirStreak = 0.0
    private var silence = 0.0
    private var nudgeAt: Double?                              // nil: the first nudge comes at `longTalkAfter`
    private var lastFast = -Double.infinity
    private var lastMe: Double?
    private var lastThem: Double?
    private var frames: [(t: Double, me: Bool)] = []          // voiced frames, last 30 s (for word attribution)
    private var voiced: [Double] = []                         // voiced levels, last ~2 minutes (auto split)
    private var voicedCount = 0
    private var split: Double?
    private var recentWords: [(t: Double, n: Int)] = []        // The user's words, last 30 s (pace right now)
    private var recentTalk: [(t: Double, s: Double)] = []      // The user's talking time, last 30 s

    init(mode: Mode) {
        self.mode = mode
    }

    /// The user's normal speaking level, measured while he says a few words (dBFS).
    mutating func calibrate(myLevel: Double) {
        meLevel = myLevel
    }

    /// The level (dBFS) the speaker split uses right now, nil while it can't tell voices apart yet.
    var threshold: Double? {
        if mode == .solo { return -.infinity }
        if let m = meLevel { return m - meMargin }
        return split
    }

    /// One audio level reading (dBFS) at time `t` (seconds). Returns an alert when the user should hear a nudge.
    mutating func level(_ db: Double, t: Double) -> Alert? {
        if start == nil { start = t }
        let dt = min(0.25, max(0, t - (lastT ?? t)))
        lastT = t
        summary.seconds = t - (start ?? t)
        // noise floor: falls fast, rises slowly (a voice never drags it up much)
        if let f = floor {
            floor = db < f ? f + (db - f) * 0.3 : f + min(db - f, 30) * 0.0008
        } else {
            floor = db
        }
        let isVoice = db > (floor ?? db) + voiceMargin
        guard isVoice else {
            silence += dt
            theirStreak = 0
            if silence >= 2.5 { endRun() }
            return nil
        }
        silence = 0
        voiced.append(db)
        if voiced.count > 2400 { voiced.removeFirst(voiced.count - 2400) }
        voicedCount += 1
        if voicedCount % 40 == 0 { split = TalkMeter.autoSplit(voiced) }          // about once a second
        let me = speaker(db) == .me
        frames.append((t, me))
        if let i = frames.firstIndex(where: { $0.t >= t - 30 }), i > 0 { frames.removeFirst(i) }
        // talking time includes the short gaps between words (under 0.6 s), like a stopwatch would
        if me {
            let gap = t - (lastMe ?? -.infinity)
            let add = gap <= 0.6 ? gap : dt
            lastMe = t
            summary.mine += add
            run += add
            theirStreak = 0
            recentTalk.append((t, add))
            if let i = recentTalk.firstIndex(where: { $0.t >= t - 30 }), i > 0 { recentTalk.removeFirst(i) }
            summary.longest = max(summary.longest, run)
            let due = nudgeAt ?? longTalkAfter
            if run >= due {
                nudgeAt = due + 30
                summary.alerts += 1
                return .longTalk(seconds: Int(run))
            }
        } else {
            let gap = t - (lastThem ?? -.infinity)
            let add = gap <= 0.6 ? gap : dt
            lastThem = t
            summary.theirs += add
            theirStreak += add
            if theirStreak >= 1.0 { endRun() }
        }
        return nil
    }

    /// The other side talked for `seconds` without the mic hearing it (solo practice: the owner's synthetic voice).
    mutating func theyTalked(_ seconds: Double) {
        summary.theirs += max(0, seconds)
        endRun()
    }

    /// Who a voiced level belongs to.
    func speaker(_ db: Double) -> Speaker {
        guard let th = threshold else { return .me }        // can't split yet: count it as the user's
        return db >= th ? .me : .them
    }

    /// A finished sentence heard at `t` (when it ended). The user's sentences count toward pace, fillers and
    /// questions; the other side's are dropped. Returns an alert when he's talking too fast.
    mutating func sentence(_ text: String, t: Double) -> Alert? {
        let words = TalkMeter.words(text)
        guard !words.isEmpty else { return nil }
        let span = min(15, max(0.8, Double(words.count) / 2.6))
        let inSpan = frames.filter { $0.t >= t - span - 0.3 && $0.t <= t + 0.3 }
        let mine = inSpan.filter { $0.me }.count
        guard mode == .solo || inSpan.isEmpty || mine * 2 >= inSpan.count else { return nil }
        summary.words += words.count
        for (k, v) in TalkMeter.fillers(text) { summary.fillers[k, default: 0] += v }
        summary.questions += TalkMeter.questions(text)
        if summary.mine > 0 { summary.wpm = Double(summary.words) / (summary.mine / 60) }
        recentWords.append((t, words.count))
        if let i = recentWords.firstIndex(where: { $0.t >= t - 30 }), i > 0 { recentWords.removeFirst(i) }
        let talkSecs = recentTalk.filter { $0.t >= t - 30 }.reduce(0) { $0 + $1.s }
        let n = recentWords.reduce(0) { $0 + $1.n }
        guard n >= 25, talkSecs >= 6 else { return nil }
        let pace = Double(n) / (talkSecs / 60)
        if pace >= fastWPM && t - lastFast >= 30 {
            lastFast = t
            summary.alerts += 1
            return .fast(wpm: Int(pace))
        }
        return nil
    }

    private mutating func endRun() {
        run = 0
        nudgeAt = nil
    }

    // MARK: helpers (static so the tests can check them alone)

    /// Two loudness groups (1-D k-means). The split is halfway between them, or nil if they're too close to tell.
    static func autoSplit(_ levels: [Double]) -> Double? {
        guard levels.count >= 40 else { return nil }
        let s = levels.sorted()
        var lo = s[s.count / 5]
        var hi = s[s.count * 4 / 5]
        for _ in 0..<10 {
            let mid = (lo + hi) / 2
            let a = s.filter { $0 < mid }
            let b = s.filter { $0 >= mid }
            guard !a.isEmpty, !b.isEmpty else { return nil }
            lo = a.reduce(0, +) / Double(a.count)
            hi = b.reduce(0, +) / Double(b.count)
        }
        return hi - lo >= 6 ? (lo + hi) / 2 : nil
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }
    }

    static let fillerPhrases = ["um", "uh", "uhm", "erm", "hmm", "you know", "i mean", "kind of", "sort of",
                                "basically", "literally", "actually"]

    static func fillers(_ text: String) -> [String: Int] {
        let w = words(text)
        var out: [String: Int] = [:]
        var i = 0
        while i < w.count {
            if i + 1 < w.count, fillerPhrases.contains(w[i] + " " + w[i + 1]) {
                out[w[i] + " " + w[i + 1], default: 0] += 1
                i += 2
                continue
            }
            if fillerPhrases.contains(w[i]) { out[w[i], default: 0] += 1 }
            i += 1
        }
        return out
    }

    static let questionStarts: Set<String> = ["what", "how", "why", "when", "where", "who", "which", "do", "does",
                                              "did", "is", "are", "can", "could", "would", "will", "have", "has",
                                              "should", "may", "was", "were"]

    /// Questions in a stretch of speech: sentences ending in "?", or (without punctuation) starting with a
    /// question word.
    static func questions(_ text: String) -> Int {
        let marks = text.filter { $0 == "?" }.count
        if marks > 0 { return marks }
        if text.contains(".") || text.contains("!") { return 0 }
        guard let first = words(text).first else { return 0 }
        return questionStarts.contains(first) ? 1 : 0
    }
}
