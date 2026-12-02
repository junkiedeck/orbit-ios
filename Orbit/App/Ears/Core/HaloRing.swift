import Foundation

// ORBIT 3.0 #47 Halo: ORBIT's menu as sound in a ring around the head. Pure Swift (EarsCore, unit-tested on CI).
// Angles are in degrees; 0 is straight ahead (where the head pointed when Halo started) and + is to the right.

struct HaloRing {
    struct Item: Equatable {
        let id: String
        let title: String
        let azimuth: Double
    }

    let items: [Item]
    var halfWidth = 20.0            // how far either side of an item still counts as looking at it
    var hysteresis = 7.0            // extra room before the focus leaves an item (no flicker at the edge)
    var dwell = 0.3                 // seconds the head must rest on an item before it speaks
    private(set) var forward = 0.0
    private(set) var focused: String?
    private var candidate: String?
    private var candidateSince = 0.0

    init(items: [Item]) {
        self.items = items
    }

    /// `count` items spread evenly from -spread/2 (left) to +spread/2 (right).
    static func layout(_ entries: [(id: String, title: String)], spread: Double = 150) -> [Item] {
        guard entries.count > 1 else {
            return entries.map { Item(id: $0.id, title: $0.title, azimuth: 0) }
        }
        let step = spread / Double(entries.count - 1)
        return entries.enumerated().map { i, e in
            Item(id: e.id, title: e.title, azimuth: -spread / 2 + Double(i) * step)
        }
    }

    /// Any angle folded into -180...180.
    static func wrap(_ a: Double) -> Double {
        var x = a.truncatingRemainder(dividingBy: 360)
        if x > 180 { x -= 360 }
        if x <= -180 { x += 360 }
        return x
    }

    /// Where the head points now becomes straight ahead.
    mutating func recenter(heading: Double) {
        forward = heading
        candidate = nil
    }

    /// The head's angle relative to straight ahead.
    func relative(_ heading: Double) -> Double {
        HaloRing.wrap(heading - forward)
    }

    func item(_ id: String?) -> Item? {
        items.first { $0.id == id }
    }

    /// Feed the head's heading (degrees, + = right) and the time. Returns an item id the moment the focus settles on
    /// a new item (it should speak now), nil otherwise. Looking at a gap clears the focus silently.
    mutating func update(heading: Double, t: Double) -> String? {
        let rel = relative(heading)
        if let f = item(focused), abs(HaloRing.wrap(rel - f.azimuth)) <= halfWidth + hysteresis {
            candidate = nil
            return nil
        }
        let nearest = items.min { abs(HaloRing.wrap(rel - $0.azimuth)) < abs(HaloRing.wrap(rel - $1.azimuth)) }
        guard let n = nearest, abs(HaloRing.wrap(rel - n.azimuth)) <= halfWidth else {
            focused = nil
            candidate = nil
            return nil
        }
        if candidate != n.id {
            candidate = n.id
            candidateSince = t
        }
        if t - candidateSince >= dwell {
            focused = n.id
            candidate = nil
            return n.id
        }
        return nil
    }
}
