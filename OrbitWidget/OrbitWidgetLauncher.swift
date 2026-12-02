import SwiftUI
import WidgetKit

// Home Screen + Lock Screen widgets. A free Apple ID sideload can't share data with the app (no App Group),
// so these are launchers: ORBIT HOLO art (crystal orb, rings, pedestal, beam), a motivational line that changes
// daily, and deep links.

struct OrbitWidgetEntry: TimelineEntry {
    let date: Date
    let line: String
}

/// One line a day, from a fixed list (no network, no invented prices).
enum OrbitWidgetLines {
    static let all: [String] = [
        "20 calls. Every single day.",
        "No website? That's your sale.",
        "$1,400 this month. Start dialing.",
        "Every no gets you closer to yes.",
        "Walk in. Shake hands. Close.",
        "Money loves speed.",
        "$500 a month recurring by Feb 28.",
        "They need a site. You build sites.",
        "One call can change the month.",
        "Be the reason Main Street gets found."
    ]

    static func line(for date: Date) -> String {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 0
        return all[day % all.count]
    }
}

struct OrbitWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> OrbitWidgetEntry {
        OrbitWidgetProvider.entry(at: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (OrbitWidgetEntry) -> Void) {
        completion(OrbitWidgetProvider.entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OrbitWidgetEntry>) -> Void) {
        // One entry; the next one comes at midnight with a new line.
        let now = Date()
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        completion(Timeline(entries: [OrbitWidgetProvider.entry(at: now)], policy: .after(midnight)))
    }

    static func entry(at date: Date) -> OrbitWidgetEntry {
        OrbitWidgetEntry(date: date, line: OrbitWidgetLines.line(for: date))
    }
}

struct OrbitWidgetLauncherView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OrbitWidgetEntry

    var body: some View {
        content
            .containerBackground(for: .widget) {
                backdrop
            }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular:
            OrbitWidgetCircular()
        case .accessoryRectangular:
            OrbitWidgetRectangular(line: entry.line)
        case .accessoryInline:
            OrbitWidgetInline()
        case .systemMedium:
            OrbitWidgetMedium(line: entry.line)
        default:
            OrbitWidgetSmall(line: entry.line)
        }
    }

    @ViewBuilder private var backdrop: some View {
        switch family {
        case .systemSmall:
            OrbitWidgetSmallBackdrop()
        case .systemMedium:
            OrbitWidgetMediumBackdrop()
        default:
            Color.clear
        }
    }
}

// MARK: - Home Screen

/// Small: the crystal orb rising in the top corner over its pedestal, POWER HOUR in ice-violet light. Tap = Power Hour.
struct OrbitWidgetSmall: View {
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("ORBIT")
                .font(.system(size: 11, weight: .light))
                .tracking(4)
                .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.9))
            OrbitWidgetEquation(text: "Core online")
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("POWER HOUR")
                    .font(.system(size: 14, weight: .heavy))
                    .tracking(1.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(OrbitWidgetPalette.title)
            .shadow(color: OrbitWidgetPalette.violet.opacity(0.9), radius: 6)
            Text(line)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.85))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(OrbitWidgetLinks.powerHour)
    }
}

struct OrbitWidgetSmallBackdrop: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            OrbitWidgetSpace(glow: UnitPoint(x: 0.74, y: 0.3))
            OrbitWidgetPlanet(size: 70)
                .offset(x: 20, y: 6)
        }
    }
}

/// Medium: the crystal orb on its pedestal at the left, three glass launch pads on the right (Power Hour, Walk-in,
/// Scout here).
struct OrbitWidgetMedium: View {
    let line: String

    var body: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: 116)
            VStack(alignment: .leading, spacing: 5) {
                Text("ORBIT")
                    .font(.system(size: 18, weight: .ultraLight))
                    .tracking(7)
                    .foregroundStyle(OrbitWidgetPalette.title)
                    .shadow(color: OrbitWidgetPalette.violet.opacity(0.8), radius: 8)
                Text(line)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OrbitWidgetPalette.ice.opacity(0.82))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    OrbitWidgetTile(title: "Power Hour", icon: "bolt.fill",
                                    tint: OrbitWidgetPalette.violet, url: OrbitWidgetLinks.powerHour)
                    OrbitWidgetTile(title: "Walk-in", icon: "figure.walk",
                                    tint: OrbitWidgetPalette.blue, url: OrbitWidgetLinks.walkIn)
                    OrbitWidgetTile(title: "Scout here", icon: "location.fill",
                                    tint: OrbitWidgetPalette.magenta, url: OrbitWidgetLinks.here)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .widgetURL(OrbitWidgetLinks.powerHour)
    }
}

struct OrbitWidgetMediumBackdrop: View {
    var body: some View {
        ZStack(alignment: .leading) {
            OrbitWidgetSpace(glow: UnitPoint(x: 0.19, y: 0.46))
            OrbitWidgetPlanet(size: 84)
                .offset(x: -10, y: -2)
            VStack {
                Spacer(minLength: 0)
                OrbitWidgetEquation(text: "Orbit core · live")
                    .padding(.leading, 14)
                    .padding(.bottom, 8)
            }
        }
    }
}

/// A holo glass launch pad: dark tinted glass with a bright rim and the icon inside a small crystal orb.
struct OrbitWidgetTile: View {
    let title: String
    let icon: String
    let tint: Color
    let url: URL

    var body: some View {
        let pad = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let padFill = LinearGradient(colors: [tint.opacity(0.26), OrbitWidgetPalette.ink.opacity(0.7)],
                                   startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0)],
                                   startPoint: .top, endPoint: .center)
        let orb = RadialGradient(colors: [tint.opacity(0.75), OrbitWidgetPalette.deep.opacity(0.9)],
                                 center: UnitPoint(x: 0.5, y: 0.3), startRadius: 1, endRadius: 14)
        return Link(destination: url) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(orb)
                    Circle().strokeBorder(OrbitWidgetPalette.rim, lineWidth: 0.7)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
                .frame(width: 24, height: 24)
                .shadow(color: tint.opacity(0.85), radius: 5)
                Text(title)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(OrbitWidgetPalette.ice)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    pad.fill(padFill)
                    pad.fill(sheen)
                }
            }
            .overlay(pad.strokeBorder(OrbitWidgetPalette.rim, lineWidth: 0.7))
        }
    }
}

// MARK: - Lock Screen

struct OrbitWidgetCircular: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            OrbitWidgetGlyph(size: 50)
        }
        .widgetURL(OrbitWidgetLinks.powerHour)
    }
}

struct OrbitWidgetRectangular: View {
    let line: String

    var body: some View {
        HStack(spacing: 6) {
            OrbitWidgetGlyph(size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text("ORBIT · Power Hour")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .widgetAccentable()
                Text(line)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(OrbitWidgetLinks.powerHour)
    }
}

struct OrbitWidgetInline: View {
    var body: some View {
        Label("ORBIT · Power Hour", systemImage: "bolt.fill")
            .widgetURL(OrbitWidgetLinks.powerHour)
    }
}

// MARK: - Widget

struct OrbitWidgetLauncher: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrbitLauncher", provider: OrbitWidgetProvider()) { entry in
            OrbitWidgetLauncherView(entry: entry)
        }
        .configurationDisplayName("ORBIT")
        .description("Start a Power Hour, go walk-in hunting, or scout the street you're on.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
