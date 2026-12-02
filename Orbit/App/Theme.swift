import SwiftUI

// ORBIT palette (ORBIT HOLO, 2026-11-28): the holo void for ink, electric blue-violet for "intelligence" (the name
// orbitCyan stays so every screen keeps compiling), Rose's gold for money, and a neon three-step heat scale for
// opportunity (no site = hot red, weak site = amber, solid = green).
extension Color {
    static let roseBlack = Color(red: 0.039, green: 0.035, blue: 0.027)
    static let roseGold = Color(red: 0.851, green: 0.722, blue: 0.478)
    static let roseCream = Color(red: 0.95, green: 0.91, blue: 0.84)

    static let orbitInk = Color(red: 0.0, green: 0.0, blue: 0.004)         // true black (ORBIT 2.0)
    static let orbitCyan = Color(red: 0.62, green: 0.78, blue: 1.0)        // #9FC7FF ice (ORBIT 2.0)
    static let orbitHot = Color(red: 1.0, green: 0.28, blue: 0.42)         // #FF476B neon red
    static let orbitWarm = Color(red: 1.0, green: 0.72, blue: 0.20)        // #FFB833 neon amber
    static let orbitGood = Color(red: 0.28, green: 1.0, blue: 0.66)        // #47FFA8 neon mint
}

/// Buttons sink a little under the finger (same feel as Rose).
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Rose's voice screen asks her inbox for phone actions after each answer. ORBIT has no inbox (Rose's own app
/// runs those), so this is a no-op with the same shape.
final class InboxStore {
    static let shared = InboxStore()
    var lastActionAt: Double = 0
    func refresh() async {}
}

/// Glass card used across ORBIT's HUD, drawn as ORBIT HOLO glass (HoloKit's HoloGlass): a dark tinted body over a
/// light blur, a specular sheen on top, the bright gradient rim and a soft shadow in the card's colour. Violet unless
/// a tint is passed.
struct Glass: ViewModifier {
    var radius: CGFloat = 20
    var tint: Color = .holoViolet
    func body(content: Content) -> some View {
        content.holoGlass(radius, tint: tint)
    }
}

extension View {
    func glass(_ radius: CGFloat = 20, tint: Color = .holoViolet) -> some View { modifier(Glass(radius: radius, tint: tint)) }
}
