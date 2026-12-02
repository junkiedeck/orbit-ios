import ActivityKit
import Foundation

/// ORBIT on the Lock Screen and in the Dynamic Island while a Power Hour or a Walk-in is running.
/// The app pushes every number itself (no push server, no App Group on a free Apple ID).
/// Safe to call from anywhere and at any time: each call is a no-op when Live Activities are off or nothing
/// of that mode is running, nothing throws, and there is at most one activity per mode.
enum OrbitLive {
    typealias LiveState = OrbitLiveAttributes.ContentState

    // MARK: Power Hour

    /// Starts the Power Hour activity (replaces one that is already running) with a countdown to `endsAt`.
    static func startPowerHour(endsAt: Date) {
        var s = LiveState()
        s.mode = OrbitLiveAttributes.powerHourMode
        s.startedAt = Date()
        s.endsAt = endsAt
        start(title: "Power Hour", state: s, staleDate: endsAt)
    }

    /// Live score: calls made, current combo, XP, and the business just logged (the widget shows "Last call: ...").
    static func updatePowerHour(calls: Int, combo: Int, xp: Int, current: String) {
        update(mode: OrbitLiveAttributes.powerHourMode) { s in
            s.calls = max(0, calls)
            s.combo = max(0, combo)
            s.xp = max(0, xp)
            s.current = clip(current)
        }
    }

    /// Stops the clock at 0:00 and leaves the final score on the Lock Screen for 5 minutes.
    static func endPowerHour() {
        let now = Date()
        end(mode: OrbitLiveAttributes.powerHourMode, policy: .after(now.addingTimeInterval(5 * 60))) { s in
            if let e = s.endsAt, e > now { s.endsAt = now }
            if s.endsAt == nil { s.endsAt = now }
            s.current = ""
        }
    }

    // MARK: Walk-in

    /// Starts the Walk-in radar activity (replaces one that is already running).
    static func startWalkIn() {
        var s = LiveState()
        s.mode = OrbitLiveAttributes.walkInMode
        start(title: "Walk-in", state: s, staleDate: walkInStale())
    }

    /// Hot businesses within range and the nearest one. Meters are rounded (5 m under 100 m, 10 m above) so a
    /// walking pace doesn't flood ActivityKit with near-identical updates.
    static func updateWalkIn(hotNearby: Int, nearestName: String, nearestMeters: Int) {
        let m = nearestMeters < 0 ? -1 : nearestMeters < 100 ? (nearestMeters + 2) / 5 * 5 : (nearestMeters + 5) / 10 * 10
        update(mode: OrbitLiveAttributes.walkInMode) { s in
            s.hotNearby = max(0, hotNearby)
            s.nearestName = clip(nearestName)
            s.nearestMeters = m
        }
    }

    /// Removes the Walk-in activity right away.
    static func endWalkIn() {
        end(mode: OrbitLiveAttributes.walkInMode, policy: .immediate) { _ in }
    }

    // MARK: Cleanup

    /// Removes every running ORBIT activity right away. For moments when nothing can be feeding them any more: a fresh
    /// launch (the app was killed mid-hour or mid-walk) or Home with every screen closed (Power Hour and Walk-in live
    /// inside their screens). A finished hour's final score is already ended, so it stays up for its 5 minutes.
    static func endAll() {
        end(mode: OrbitLiveAttributes.powerHourMode, policy: .immediate) { _ in }
        end(mode: OrbitLiveAttributes.walkInMode, policy: .immediate) { _ in }
    }

    // MARK: Plumbing

    /// Activities of one mode that are still on screen (survives an app relaunch: ActivityKit keeps the list).
    private static func running(_ mode: String) -> [Activity<OrbitLiveAttributes>] {
        Activity<OrbitLiveAttributes>.activities.filter { a in
            a.activityState != .ended && a.activityState != .dismissed && a.content.state.mode == mode
        }
    }

    private static func start(title: String, state: LiveState, staleDate: Date?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let old = running(state.mode)
        do {
            _ = try Activity<OrbitLiveAttributes>.request(
                attributes: OrbitLiveAttributes(title: title),
                content: ActivityContent(state: state, staleDate: staleDate),
                pushType: nil)
        } catch {
            // Live Activities turned off for ORBIT, too many running, or the app is in the background.
            // ORBIT works the same without it, so there is nothing to report.
        }
        for a in old {
            Task { @MainActor in await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private static func update(mode: String, _ change: (inout LiveState) -> Void) {
        for a in running(mode) {
            let before = a.content.state
            var s = before
            change(&s)
            // Walk-in greys out 10 minutes after the app stops sending (app closed), so an unchanged radar
            // still refreshes its stale date while the app is running. Power Hour goes stale at its finish line.
            let staleSoon = s.isWalkIn && (a.content.staleDate ?? .distantPast) < Date().addingTimeInterval(5 * 60)
            if s == before && !staleSoon { continue }
            let stale: Date? = s.isWalkIn ? walkInStale() : s.endsAt
            let content = ActivityContent(state: s, staleDate: stale)
            // Main-actor tasks start in the order they were made, so a fast burst of updates lands in order.
            Task { @MainActor in await a.update(content) }
        }
    }

    private static func end(mode: String, policy: ActivityUIDismissalPolicy, _ change: (inout LiveState) -> Void) {
        for a in running(mode) {
            var s = a.content.state
            change(&s)
            let content = ActivityContent(state: s, staleDate: nil)
            Task { @MainActor in await a.end(content, dismissalPolicy: policy) }
        }
    }

    private static func walkInStale() -> Date { Date().addingTimeInterval(10 * 60) }

    /// Live Activity payloads are capped at 4 KB; business names never need more than this.
    private static func clip(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 60 ? String(t.prefix(59)) + "…" : t
    }
}
