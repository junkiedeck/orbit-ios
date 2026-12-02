import Foundation

// ORBIT 3.0 phase 3 (Studio): the pure-Swift parts of the camera products, unit tested on CI with `swift test`.
// The PC makes the pages and videos (jarvisx/orbit_studio.py); these decide what the phone captures and keeps.

/// Vehicle identification numbers (#43 Lot Shooter): the check digit, and the VIN in what the camera read.
enum VIN {
    private static let values: [Character: Int] = {
        var v: [Character: Int] = [:]
        for (i, c) in "0123456789".enumerated() { v[c] = i }
        for (c, n) in zip("ABCDEFGH", 1...8) { v[c] = n }
        for (c, n) in zip("JKLMN", 1...5) { v[c] = n }
        v["P"] = 7
        v["R"] = 9
        for (c, n) in zip("STUVWXYZ", 2...9) { v[c] = n }
        return v
    }()
    private static let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]

    /// 17 characters, no I, O or Q, and the ninth is the check digit (North American VINs, 1981 on).
    static func isValid(_ s: String) -> Bool {
        let v = Array(s.uppercased())
        guard v.count == 17 else { return false }
        var total = 0
        for (i, c) in v.enumerated() {
            guard let n = values[c] else { return false }
            total += n * weights[i]
        }
        let check = total % 11
        let expected: Character = check == 10 ? "X" : Character(String(check))
        return v[8] == expected
    }

    /// Text read through a windshield: every 17-character run of letters and digits, with the letters a VIN never
    /// has read as the digits they look like (O and Q as 0, I as 1). The first run whose check digit works wins.
    static func best(in lines: [String]) -> String? {
        for line in lines {
            let chars = Array(line.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
            guard chars.count >= 17 else { continue }
            for start in 0...(chars.count - 17) {
                let fixed = String(chars[start..<(start + 17)].map { c -> Character in
                    switch c {
                    case "O", "Q": return "0"
                    case "I": return "1"
                    default: return c
                    }
                })
                if isValid(fixed) { return fixed }
            }
        }
        return nil
    }
}

/// Shot Caller (#42) and Lot Shooter (#43): is a take usable? A dark, blurry or shaky one is taken again.
enum ShotQuality {
    enum Problem: String, Equatable {
        case dark, blurry, shaky
    }

    static let darkBelow = 45.0          // mean brightness 0-255
    static let blurryBelow = 30.0        // variance of the Laplacian at ~320 px wide
    static let shakyAbove = 1.1          // rotation rate, rad/s, 90th percentile while recording

    /// Mean brightness (0-255) of a grayscale image.
    static func brightness(_ luma: [UInt8]) -> Double {
        guard !luma.isEmpty else { return 0 }
        var sum = 0
        for p in luma { sum += Int(p) }
        return Double(sum) / Double(luma.count)
    }

    /// Focus: the variance of the 4-neighbour Laplacian. Sharp edges give big values; blur flattens them.
    static func sharpness(_ luma: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, luma.count >= width * height else { return 0 }
        var sum = 0.0, sumSq = 0.0
        var n = 0.0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let i = row + x
                let lap = 4 * Int(luma[i]) - Int(luma[i - 1]) - Int(luma[i + 1]) - Int(luma[i - width]) - Int(luma[i + width])
                let d = Double(lap)
                sum += d
                sumSq += d * d
                n += 1
            }
        }
        let mean = sum / n
        return max(0, sumSq / n - mean * mean)
    }

    /// Shake: the 90th percentile of the phone's rotation rate while it recorded (a quick pan is fine, a wobble isn't).
    static func shake(_ rates: [Double]) -> Double {
        guard !rates.isEmpty else { return 0 }
        let s = rates.sorted()
        return s[min(s.count - 1, Int(Double(s.count) * 0.9))]
    }

    static func problems(brightness: Double, sharpness: Double?, shake: Double?) -> [Problem] {
        var out: [Problem] = []
        if brightness < darkBelow { out.append(.dark) }
        if let s = sharpness, s < blurryBelow, brightness >= darkBelow { out.append(.blurry) }
        if let k = shake, k > shakyAbove { out.append(.shaky) }
        return out
    }

    /// What Rose says after a take: "Got it." or the first thing to fix.
    static func say(_ problems: [Problem]) -> String {
        guard let p = problems.first else { return "Got it." }
        switch p {
        case .dark: return "Too dark. Find more light, then again."
        case .blurry: return "Blurry. Tap to focus, hold still, again."
        case .shaky: return "Too shaky. Slower, both hands, again."
        }
    }
}

/// Repeat-After-Me (#39): when each prompt was spoken during the take, so the PC can cut the prompts out.
struct PromptTimeline {
    struct Mark: Equatable {
        let start: Double
        let end: Double
        let text: String
    }

    private(set) var marks: [Mark] = []
    private var open: (start: Double, text: String)?

    mutating func begin(_ text: String, at t: Double) {
        open = (max(0, t), text)
    }

    mutating func end(at t: Double) {
        guard let o = open else { return }
        marks.append(Mark(start: o.start, end: max(o.start, t), text: o.text))
        open = nil
    }

    /// prompts.json for the PC: [{start, end, text}] in seconds from the start of the take.
    var json: [[String: Any]] {
        marks.map { ["start": ($0.start * 100).rounded() / 100, "end": ($0.end * 100).rounded() / 100, "text": $0.text] }
    }

    /// How long the owner gets to repeat a line: about as long as it took to say, plus a breath (3 to 9 seconds).
    static func listenTime(for text: String) -> Double {
        let words = Double(text.split(whereSeparator: { $0 == " " }).count)
        return min(9, max(3, words / 2.6 * 1.3 + 1.6))
    }
}

/// A guided shoot (#42 Shot Caller, #43 Lot Shooter): the shots in order, how many good takes each has, file names.
struct ShotPlan {
    struct Shot: Equatable {
        let name: String
        let say: String
        let seconds: Int
    }

    let shots: [Shot]
    private(set) var index = 0
    private(set) var takes: [Int]

    init(_ shots: [Shot]) {
        self.shots = shots
        takes = Array(repeating: 0, count: shots.count)
    }

    var current: Shot? { index < shots.count ? shots[index] : nil }
    var done: Bool { index >= shots.count }
    var progress: String { "\(min(index + 1, shots.count)) of \(shots.count)" }

    /// A good take: count it and move on. Returns its file name.
    mutating func accept(ext: String) -> String? {
        guard let s = current else { return nil }
        takes[index] += 1
        let name = ShotPlan.fileName(s, take: takes[index], ext: ext)
        index += 1
        return name
    }

    mutating func skip() {
        if index < shots.count { index += 1 }
    }

    /// shot-<name>-NN.mov (the PC reads the shot's name back out of it).
    static func fileName(_ s: Shot, take: Int, ext: String) -> String {
        let slug = slugify(s.name)
        return "shot-\(slug.isEmpty ? "take" : slug)-\(String(format: "%02d", max(1, take))).\(ext)"
    }

    static func slugify(_ s: String) -> String {
        var out = ""
        var dash = false
        for c in s.lowercased() {
            if c.isASCII && (c.isLetter || c.isNumber) {
                out.append(c)
                dash = false
            } else if !dash && !out.isEmpty {
                out.append("-")
                dash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return String(out.prefix(30))
    }

    /// The Lot Shooter's angles (#43), in the order a buyer looks. The PC shows them in this order; the VIN is read
    /// on the phone and never shown.
    static let lot: [Shot] = [
        Shot(name: "vin", say: "First the VIN: the plate through the windshield, driver's side.", seconds: 0),
        Shot(name: "front", say: "Front three-quarter, from the driver's side corner. Whole car in.", seconds: 0),
        Shot(name: "side", say: "Driver's side, straight on, from far enough back.", seconds: 0),
        Shot(name: "rear", say: "Rear three-quarter, from the passenger corner.", seconds: 0),
        Shot(name: "interior", say: "Open the driver's door. Seats and dash in one shot.", seconds: 0),
        Shot(name: "dash", say: "The dash with the car on: odometer and no warning lights.", seconds: 0),
        Shot(name: "engine", say: "Hood up, the engine from the front.", seconds: 0),
        Shot(name: "wheel", say: "One wheel close up: tire tread and rim.", seconds: 0),
    ]
}
