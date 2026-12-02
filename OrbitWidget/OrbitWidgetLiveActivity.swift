import ActivityKit
import SwiftUI
import WidgetKit

// Power Hour and Walk-in on the Lock Screen and in the Dynamic Island, in ORBIT HOLO: the void, a violet/ice
// crystal orb, glass rims and glowing numbers. The app sends every number (OrbitLive.swift); clocks and the
// draining hour bar tick on their own between updates.

enum OrbitWidgetClock {
    /// now...end for a countdown. Never reversed: a ClosedRange with lower > upper traps.
    static func left(until end: Date) -> ClosedRange<Date> {
        let now = Date()
        return now...max(now, end)
    }

    /// The whole hour (start...end) for the draining bar; falls back to the hour before `end`.
    static func hour(from start: Date?, to end: Date) -> ClosedRange<Date> {
        var s = start ?? end.addingTimeInterval(-3600)
        if s >= end { s = end.addingTimeInterval(-3600) }
        return s...end
    }
}

enum OrbitWidgetLiveText {
    static func current(_ state: OrbitLiveAttributes.ContentState) -> String {
        if let end = state.endsAt, end <= Date() { return "Hour complete. Go again?" }
        // the app updates on each logged call, so the name is the call just made (not the one ringing now)
        return state.current.isEmpty ? "First lead coming up" : "Last call: \(state.current)"
    }

    static func nearest(_ state: OrbitLiveAttributes.ContentState, stale: Bool) -> String {
        if stale { return "Paused. Open ORBIT to keep scanning" }
        if state.nearestName.isEmpty { return "Scanning the street…" }
        return "Nearest: \(state.nearestName)"
    }

    static func distance(_ state: OrbitLiveAttributes.ContentState) -> String {
        state.distanceText.isEmpty ? "--" : state.distanceText
    }

    static func number(_ state: OrbitLiveAttributes.ContentState) -> Int {
        state.isWalkIn ? state.hotNearby : state.calls
    }

    static func tint(_ state: OrbitLiveAttributes.ContentState) -> Color {
        state.isWalkIn ? OrbitWidgetPalette.hot : OrbitWidgetPalette.lilac
    }
}

// MARK: - Shared pieces

/// The Power Hour clock: live countdown while the hour runs, DONE after it.
struct OrbitWidgetCountdown: View {
    let endsAt: Date?
    let size: CGFloat
    let width: CGFloat

    var body: some View {
        if let end = endsAt, end > Date() {
            Text(timerInterval: OrbitWidgetClock.left(until: end), countsDown: true)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .frame(width: width, alignment: .trailing)
                .foregroundStyle(OrbitWidgetPalette.ice)
                .shadow(color: OrbitWidgetPalette.violet.opacity(0.9), radius: 6)
        } else {
            Text(endsAt == nil ? "LIVE" : "DONE")
                .font(.system(size: size * 0.8, weight: .heavy, design: .rounded))
                .tracking(1)
                .lineLimit(1)
                .foregroundStyle(OrbitWidgetPalette.title)
                .shadow(color: OrbitWidgetPalette.violet.opacity(0.8), radius: 6)
        }
    }
}

/// The hour draining away in violet light, ticking on its own.
struct OrbitWidgetHourBar: View {
    let startedAt: Date?
    let endsAt: Date?

    var body: some View {
        if let end = endsAt, end > Date() {
            ProgressView(timerInterval: OrbitWidgetClock.hour(from: startedAt, to: end),
                         countsDown: true,
                         label: { EmptyView() },
                         currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear)
                .tint(OrbitWidgetPalette.lilac)
                .shadow(color: OrbitWidgetPalette.violet.opacity(0.9), radius: 4)
        } else {
            Capsule()
                .fill(OrbitWidgetPalette.violet.opacity(0.3))
                .frame(height: 4)
        }
    }
}

struct OrbitWidgetComboBadge: View {
    let combo: Int

    var body: some View {
        if combo >= 2 {
            Text("x\(combo) COMBO")
                .font(.system(size: 9, weight: .black, design: .rounded))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(LinearGradient(colors: [OrbitWidgetPalette.violet, OrbitWidgetPalette.magenta],
                                             startPoint: .leading, endPoint: .trailing))
                )
                .overlay(Capsule().strokeBorder(OrbitWidgetPalette.rim, lineWidth: 0.6))
                .shadow(color: OrbitWidgetPalette.magenta.opacity(0.8), radius: 5)
        }
    }
}

/// The Lock Screen backdrop: the void, a violet nebula behind the orb, a second glow (hot for Walk-in, electric
/// blue for Power Hour), a faint beam and star dust.
struct OrbitWidgetLiveGlow: View {
    let walkIn: Bool

    var body: some View {
        let accent: Color = walkIn ? OrbitWidgetPalette.hot : OrbitWidgetPalette.blue
        return ZStack {
            LinearGradient(colors: [OrbitWidgetPalette.deep.opacity(0.9), OrbitWidgetPalette.ink.opacity(0.4)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [OrbitWidgetPalette.violet.opacity(0.34), Color.clear],
                           center: UnitPoint(x: 0.1, y: 0.42), startRadius: 2, endRadius: 170)
            RadialGradient(colors: [accent.opacity(0.18), Color.clear],
                           center: UnitPoint(x: 0.95, y: 0.1), startRadius: 2, endRadius: 190)
            GeometryReader { g in
                OrbitWidgetBeam()
                    .frame(width: 50, height: g.size.height)
                    .position(x: g.size.width * 0.1, y: g.size.height / 2)
                    .opacity(0.6)
                ForEach(0..<OrbitWidgetArt.stars.count, id: \.self) { i in
                    OrbitWidgetStar(dot: OrbitWidgetArt.stars[i])
                        .position(x: g.size.width * OrbitWidgetArt.stars[i].x,
                                  y: g.size.height * OrbitWidgetArt.stars[i].y)
                }
            }
        }
    }
}

// MARK: - Lock Screen

struct OrbitWidgetLiveLock: View {
    let state: OrbitLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        Group {
            if state.isWalkIn {
                OrbitWidgetWalkInLock(state: state, stale: stale)
            } else {
                OrbitWidgetPowerHourLock(state: state)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background {
            OrbitWidgetLiveGlow(walkIn: state.isWalkIn)
        }
    }
}

struct OrbitWidgetPowerHourLock: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                OrbitWidgetPlanet(size: 34)
                    .frame(width: 58, height: 50)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        // the badge keeps its size; the title shrinks a little instead of wrapping onto two lines
                        Text("POWER HOUR")
                            .font(.system(size: 11, weight: .heavy))
                            .tracking(2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(OrbitWidgetPalette.title)
                        OrbitWidgetComboBadge(combo: state.combo)
                            .fixedSize()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(state.calls)")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(OrbitWidgetPalette.ice)
                            .shadow(color: OrbitWidgetPalette.violet.opacity(0.9), radius: 8)
                            .contentTransition(.numericText())
                        Text(state.calls == 1 ? "call" : "calls")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.75))
                        Text("of \(OrbitLiveAttributes.callGoal)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.45))
                    }
                    Text(OrbitWidgetLiveText.current(state))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OrbitWidgetPalette.lilac.opacity(0.95))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    OrbitWidgetCountdown(endsAt: state.endsAt, size: 24, width: 100)
                    Text("+\(state.xp) XP")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(OrbitWidgetPalette.lilac)
                        .contentTransition(.numericText())
                }
            }
            OrbitWidgetHourBar(startedAt: state.startedAt, endsAt: state.endsAt)
        }
    }
}

struct OrbitWidgetWalkInLock: View {
    let state: OrbitLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            OrbitWidgetRadar(size: 50, hot: state.hotNearby)
            VStack(alignment: .leading, spacing: 1) {
                Text("WALK-IN")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(2)
                    .foregroundStyle(OrbitWidgetPalette.title)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(state.hotNearby)")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(state.hotNearby > 0 ? OrbitWidgetPalette.hot : OrbitWidgetPalette.ice)
                        .shadow(color: state.hotNearby > 0 ? OrbitWidgetPalette.hot.opacity(0.7) : OrbitWidgetPalette.violet.opacity(0.8),
                                radius: 8)
                        .contentTransition(.numericText())
                    Text("hot nearby")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.75))
                }
                Text(OrbitWidgetLiveText.nearest(state, stale: stale))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.85))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text(OrbitWidgetLiveText.distance(state))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(OrbitWidgetPalette.ice)
                    .shadow(color: OrbitWidgetPalette.blue.opacity(0.9), radius: 6)
                Text("AWAY")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.5)
                    .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.5))
            }
        }
    }
}

// MARK: - Dynamic Island

struct OrbitWidgetIslandLeading: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: state.isWalkIn ? "flame.fill" : "phone.fill")
                    .font(.system(size: 13, weight: .bold))
                Text("\(OrbitWidgetLiveText.number(state))")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .foregroundStyle(OrbitWidgetLiveText.tint(state))
            .shadow(color: OrbitWidgetLiveText.tint(state).opacity(0.6), radius: 6)
            Text(state.isWalkIn ? "HOT NEARBY" : "CALLS")
                .font(.system(size: 9, weight: .heavy))
                .tracking(1.2)
                .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.55))
        }
        .padding(.leading, 6)
    }
}

struct OrbitWidgetIslandTrailing: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if state.isWalkIn {
                Text(OrbitWidgetLiveText.distance(state))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(OrbitWidgetPalette.ice)
                    .shadow(color: OrbitWidgetPalette.blue.opacity(0.9), radius: 6)
            } else {
                OrbitWidgetCountdown(endsAt: state.endsAt, size: 22, width: 82)
            }
            Text(state.isWalkIn ? "AWAY" : "LEFT")
                .font(.system(size: 9, weight: .heavy))
                .tracking(1.2)
                .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.55))
        }
        .padding(.trailing, 6)
    }
}

struct OrbitWidgetIslandCenter: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        HStack(spacing: 6) {
            Text(state.isWalkIn ? "WALK-IN" : "POWER HOUR")
                .font(.system(size: 12, weight: .heavy))
                .tracking(2.4)
                .lineLimit(1)
                .foregroundStyle(OrbitWidgetPalette.title)
            if !state.isWalkIn {
                OrbitWidgetComboBadge(combo: state.combo)
            }
        }
    }
}

struct OrbitWidgetIslandBottom: View {
    let state: OrbitLiveAttributes.ContentState
    let stale: Bool

    var body: some View {
        if state.isWalkIn {
            HStack(spacing: 10) {
                OrbitWidgetRadar(size: 30, hot: state.hotNearby)
                Text(OrbitWidgetLiveText.nearest(state, stale: stale))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OrbitWidgetPalette.ice)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text(OrbitWidgetLiveText.current(state))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(OrbitWidgetPalette.ice)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("+\(state.xp) XP")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(OrbitWidgetPalette.lilac)
                        .contentTransition(.numericText())
                }
                OrbitWidgetHourBar(startedAt: state.startedAt, endsAt: state.endsAt)
            }
            .padding(.horizontal, 6)
        }
    }
}

struct OrbitWidgetIslandCompactLeading: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state.isWalkIn ? "flame.fill" : "bolt.fill")
                .font(.system(size: 12, weight: .bold))
            Text("\(OrbitWidgetLiveText.number(state))")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(OrbitWidgetLiveText.tint(state))
    }
}

struct OrbitWidgetIslandCompactTrailing: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        if state.isWalkIn {
            Text(OrbitWidgetLiveText.distance(state))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(OrbitWidgetPalette.ice)
        } else {
            OrbitWidgetCountdown(endsAt: state.endsAt, size: 14, width: 46)
        }
    }
}

struct OrbitWidgetIslandMinimal: View {
    let state: OrbitLiveAttributes.ContentState

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [OrbitWidgetLiveText.tint(state).opacity(0.35), Color.clear],
                                     center: .center, startRadius: 0, endRadius: 12))
            Circle()
                .stroke(OrbitWidgetLiveText.tint(state).opacity(0.8), lineWidth: 1.5)
            Text("\(OrbitWidgetLiveText.number(state))")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .foregroundStyle(OrbitWidgetLiveText.tint(state))
        }
    }
}

// MARK: - Activity

struct OrbitWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OrbitLiveAttributes.self) { context in
            OrbitWidgetLiveLock(state: context.state, stale: context.isStale)
                .activityBackgroundTint(OrbitWidgetPalette.ink.opacity(0.92))
                .activitySystemActionForegroundColor(OrbitWidgetPalette.ice)
                .widgetURL(context.state.deepLink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    OrbitWidgetIslandLeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    OrbitWidgetIslandTrailing(state: context.state)
                }
                DynamicIslandExpandedRegion(.center) {
                    OrbitWidgetIslandCenter(state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OrbitWidgetIslandBottom(state: context.state, stale: context.isStale)
                }
            } compactLeading: {
                OrbitWidgetIslandCompactLeading(state: context.state)
            } compactTrailing: {
                OrbitWidgetIslandCompactTrailing(state: context.state)
            } minimal: {
                OrbitWidgetIslandMinimal(state: context.state)
            }
            .widgetURL(context.state.deepLink)
            .keylineTint(OrbitWidgetLiveText.tint(context.state))
        }
    }
}
