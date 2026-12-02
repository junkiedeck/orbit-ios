import SwiftUI
import UIKit

// MARK: - MORE (ORBIT 2.0): every other feature as a glass tile. Tapping one asks ShellRoot to open it: the grid
// closes and the screen opens full screen from the root, so a Live Activity or Siri link can never stack a second
// cover on top of it (and a running Power Hour is never thrown away).

struct ShellApp: Identifiable {
    let id: String
    let title: String
    let icon: String
    let screen: ShellScreen
}

struct ShellAppsGrid: View {
    let show: (ShellScreen) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("orbitShowExtras") private var showExtras = false
    @ObservedObject private var genesis = GenesisStore.shared          // 3.0 #22: the tools Rose made

    static let apps: [ShellApp] = [
        ShellApp(id: "powerhour", title: "Power Hour", icon: "bolt", screen: .powerHour),
        ShellApp(id: "walkin", title: "Walk-in", icon: "figure.walk", screen: .walkIn),
        ShellApp(id: "studio", title: "Studio", icon: "camera.aperture", screen: .studio),   // 3.0 phase 3
        ShellApp(id: "hunt", title: "Hunt", icon: "binoculars", screen: .hunt),   // 3.0 phase 4
        ShellApp(id: "shield", title: "Shield", icon: "checkmark.shield", screen: .shield),   // 3.0 #29
        ShellApp(id: "eye", title: "Rose's Eye", icon: "eye", screen: .eye),   // 3.0 #25
        ShellApp(id: "bio", title: "Bio Mode", icon: "heart.text.square", screen: .bio),   // 3.0 #17
        ShellApp(id: "looks", title: "Shape-shifter", icon: "paintpalette", screen: .looks),   // 3.0 #16
        ShellApp(id: "ghost", title: "Ghost Hands", icon: "hand.tap", screen: .ghost),   // 3.0 #15
        ShellApp(id: "genesis", title: "Genesis", icon: "wand.and.stars", screen: .genesis),   // 3.0 #22
        ShellApp(id: "town", title: "Roseburg in a Box", icon: "building.2", screen: .town),   // 3.0 #23
        ShellApp(id: "avatar", title: "Avatar + Show", icon: "theatermasks", screen: .avatar),   // 3.0 #26
        ShellApp(id: "highlights", title: "Highlight Factory", icon: "sportscourt", screen: .highlights),   // 3.0 #44
        ShellApp(id: "money", title: "Money", icon: "dollarsign.circle", screen: .money),
        ShellApp(id: "crew", title: "Crew", icon: "person.3", screen: .crew),
        ShellApp(id: "radio", title: "Radio Rose", icon: "radio", screen: .radio),
        ShellApp(id: "pipeline", title: "Pipeline", icon: "chart.bar.xaxis", screen: .pipeline),
        ShellApp(id: "capture", title: "Capture", icon: "tray.and.arrow.down", screen: .capture),
        ShellApp(id: "decisions", title: "Decisions", icon: "checkmark.seal", screen: .decisions),
        ShellApp(id: "briefing", title: "Briefing", icon: "sun.horizon", screen: .briefing),
        ShellApp(id: "copilot", title: "Co-Pilot", icon: "headphones", screen: .copilot),
        ShellApp(id: "deals", title: "Deals", icon: "house", screen: .deals),
        ShellApp(id: "core", title: "Core", icon: "circle.hexagongrid", screen: .core),
    ]

    /// ORBIT 3.0 phase 2: the tools that work with AirPods in.
    static let ears: [ShellApp] = [
        ShellApp(id: "live", title: "Rose Live", icon: "waveform", screen: .live),
        ShellApp(id: "deck", title: "Swipe Deck", icon: "rectangle.stack", screen: .deck),
        ShellApp(id: "halo", title: "Halo", icon: "scope", screen: .halo),
        ShellApp(id: "spar", title: "Sparring", icon: "figure.boxing", screen: .spar),
        ShellApp(id: "talk", title: "Talk Meter", icon: "speedometer", screen: .talk),
        ShellApp(id: "whisper", title: "Whisper", icon: "ear", screen: .whisper),
        ShellApp(id: "wingman", title: "Call Wingman", icon: "phone.and.waveform", screen: .wingman),
    ]

    /// ORBIT 3.0: the side projects, folded away under the money tools (still one tap open).
    static let extras: [ShellApp] = [
        ShellApp(id: "brainlab", title: "Brain Lab", icon: "function", screen: .brainLab),
        ShellApp(id: "timelapse", title: "Timelapse", icon: "clock.arrow.circlepath", screen: .timelapse),
        ShellApp(id: "markets", title: "Markets", icon: "chart.line.uptrend.xyaxis", screen: .markets),
    ]

    private static let columns: [GridItem] = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12),
                                       GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ZStack {
            ChromeStill(name: "home_bg")
                .ignoresSafeArea()
            Color.black.opacity(0.55)
                .ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    LazyVGrid(columns: ShellAppsGrid.columns, spacing: 12) {
                        ForEach(ShellAppsGrid.apps) { a in
                            ChromeTile(icon: a.icon, label: a.title, radius: 22, height: 96, iconSize: 26) {
                                show(a.screen)
                            }
                        }
                    }
                    if !genesis.tools.isEmpty { madeByRose }
                    ChromeCaps("In your ears")
                        .padding(.top, 4)
                    LazyVGrid(columns: ShellAppsGrid.columns, spacing: 12) {
                        ForEach(ShellAppsGrid.ears) { a in
                            ChromeTile(icon: a.icon, label: a.title, radius: 22, height: 88, iconSize: 24) {
                                show(a.screen)
                            }
                        }
                    }
                    extrasToggle
                    if showExtras {
                        LazyVGrid(columns: ShellAppsGrid.columns, spacing: 12) {
                            ForEach(ShellAppsGrid.extras) { a in
                                ChromeTile(icon: a.icon, label: a.title, radius: 22, height: 80, iconSize: 22) {
                                    show(a.screen)
                                }
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .padding(16)
            }
        }
        .presentationBackground(Color.black)
        .preferredColorScheme(.dark)
        .task { await genesis.sync() }
    }

    /// ORBIT 3.0 #22 Genesis: each tool Rose wrote is a tile of its own.
    private var madeByRose: some View {
        VStack(alignment: .leading, spacing: 18) {
            ChromeCaps("Made by Rose")
                .padding(.top, 4)
            LazyVGrid(columns: ShellAppsGrid.columns, spacing: 12) {
                ForEach(genesis.tools) { t in
                    ChromeTile(icon: GenesisStore.symbol(t.icon), label: t.name, radius: 22, height: 88, iconSize: 24) {
                        show(.genesisTool(t.id))
                    }
                }
            }
        }
    }

    private var extrasToggle: some View {
        let label: String = showExtras ? "Hide the extras" : "Show the extras: Brain Lab, Timelapse, Markets"
        return Button {
            Haptics.select()
            withAnimation(.easeOut(duration: 0.25)) { showExtras.toggle() }
        } label: {
            HStack(spacing: 8) {
                ChromeCaps("Extras")
                Image(systemName: showExtras ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.chromeText2)
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT")
                Text("More")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }
}
