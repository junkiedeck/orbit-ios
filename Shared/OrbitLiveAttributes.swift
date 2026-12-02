import ActivityKit
import Foundation

/// What a running ORBIT Live Activity shows on the Lock Screen and in the Dynamic Island.
/// This file is compiled into BOTH targets (the Orbit app and the OrbitWidget extension), so it must not touch
/// any app-only type. Every value comes from the app itself: a free Apple ID sideload has no push and no App Group.
struct OrbitLiveAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        var mode: String = "powerhour"      // OrbitLiveAttributes.powerHourMode | .walkInMode
        var calls: Int = 0
        var combo: Int = 0
        var xp: Int = 0
        var current: String = ""            // the business whose call was just logged
        var endsAt: Date? = nil             // Power Hour's finish line
        var hotNearby: Int = 0
        var nearestName: String = ""
        var nearestMeters: Int = 0
        var startedAt: Date? = nil          // lets the time bar show how much of the hour is left
    }

    let title: String

    static let powerHourMode = "powerhour"
    static let walkInMode = "walkin"
    static let callGoal = 20                // the daily target: 20 calls
}

extension OrbitLiveAttributes.ContentState {
    var isWalkIn: Bool { mode == OrbitLiveAttributes.walkInMode }

    /// Tapping the Live Activity opens the screen that started it.
    var deepLink: URL? { URL(string: isWalkIn ? "orbit://walkin" : "orbit://powerhour") }

    /// "120 m" / "1.4 km", or "" when nothing is in range yet.
    var distanceText: String {
        if nearestName.isEmpty || nearestMeters < 0 { return "" }
        if nearestMeters < 1000 { return "\(nearestMeters) m" }
        return String(format: "%.1f km", Double(nearestMeters) / 1000)
    }
}
