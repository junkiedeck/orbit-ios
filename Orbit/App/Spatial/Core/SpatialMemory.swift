import Foundation

// ORBIT SPATIAL MEMORY, the pure half: what a saved space records, and the judge that decides when a reloaded
// space has really been recognised. ARKit restores saved anchors immediately, in the saved map's coordinates; until
// it has relocalised, drawing them would put pins in the wrong places. So nothing saved is shown until tracking has
// been normal for a sustained moment after relocalising, and the UI says "not recognised yet" instead of guessing.

struct SpatialSpaceMeta: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var created: Date
    /// Saved pin names by ARAnchor identifier (uuidString).
    var pins: [String: String]
    var featurePoints: Int
    var mapBytes: Int
}

enum TrackingSignal: Equatable {
    case normal, relocalizing, initializing, limited, unavailable
}

enum RelocalizationState: Equatable {
    /// Not loading a saved space.
    case idle
    /// A saved map is loaded; ARKit hasn't matched it yet. `since` = when the search began.
    case searching(since: Double)
    /// Tracking has been normal for `confirmAfter` seconds after loading: saved anchors are trustworthy.
    case recognized(at: Double)
}

struct RelocalizationJudge {
    var confirmAfter: Double = 0.6
    /// After this long without a match the UI tells the user how to help ARKit (it keeps searching).
    var hintAfter: Double = 12

    private(set) var state: RelocalizationState = .idle
    private var normalSince: Double? = nil
    private var sawRelocalizing = false

    init() {}

    mutating func begin(at t: Double) {
        state = .searching(since: t)
        normalSince = nil
        sawRelocalizing = false
    }

    mutating func reset() {
        state = .idle
        normalSince = nil
        sawRelocalizing = false
    }

    var isRecognized: Bool {
        if case .recognized = state { return true }
        return false
    }

    /// True while searching for longer than `hintAfter`.
    func needsHint(at t: Double) -> Bool {
        if case .searching(let since) = state { return t - since >= hintAfter }
        return false
    }

    mutating func update(_ signal: TrackingSignal, at t: Double) {
        switch state {
        case .idle:
            return
        case .recognized:
            // Losing tracking later doesn't un-recognise the space; ARKit keeps the alignment. A fresh
            // relocalising phase does, though: anchors may shift until it settles.
            if signal == .relocalizing {
                state = .searching(since: t)
                normalSince = nil
                sawRelocalizing = true
            }
        case .searching:
            if signal == .relocalizing { sawRelocalizing = true }
            guard signal == .normal else {
                normalSince = nil
                return
            }
            // ARKit reports .normal right away when it starts with a map in some cases; insist on a sustained
            // normal stretch either way.
            if normalSince == nil { normalSince = t }
            if let s = normalSince, t - s >= confirmAfter { state = .recognized(at: t) }
        }
    }
}

enum SpatialSpaceNaming {
    /// "Space 3 · Dec 1" style default names, numbered past the highest existing "Space N".
    static func nextName(existing: [String], date: Date, calendar: Calendar = .current) -> String {
        var highest = 0
        for n in existing where n.hasPrefix("Space ") {
            let rest = n.dropFirst("Space ".count).prefix { $0.isNumber }
            if let k = Int(rest) { highest = max(highest, k) }
        }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return "Space \(highest + 1) · \(f.string(from: date))"
    }
}
