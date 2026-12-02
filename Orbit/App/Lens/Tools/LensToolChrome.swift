import CoreGraphics
import SwiftUI
import UIKit

// ORBIT LENS tools (2026-11-29, ORBIT 2.0 "obsidian chrome"): the chrome every tool shares, so each tool reads as part
// of the Lens and of ORBIT (ChromeKit). The 44 pt glass close X (top left), the top glass bar (title, hint, status
// badge), glass action pills, a glass orb face for ShareLink labels, the status card for working / empty / error
// states and a self-clearing toast. The `tint` parameters stay for source compatibility: the chrome itself is black,
// white and ice; warm tints (orbitWarm / orbitHot) and error icons keep a warm accent.

// MARK: - Accent

enum LensChromeTint {
    /// The chrome accent for a legacy tint: warm states stay warm, everything else is ice.
    static func accent(_ tint: Color) -> Color {
        if tint == Color.orbitWarm || tint == Color.orbitHot || tint == Color.chromeWarm { return Color.chromeWarm }
        return Color.chromeIce
    }

    /// Light pooled low inside a glass pill (a gradient, never a shadow).
    static func lit(_ accent: Color) -> LinearGradient {
        LinearGradient(colors: [accent.opacity(0.04), accent.opacity(0.22)], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Close

/// The top-left glass X (44 pt).
struct LensChromeClose: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.chromeText)
                .frame(width: 40, height: 40)
                .chromeGlassCircle()
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("Close")
    }
}

// MARK: - Top bar

/// The tool's top glass bar: close, a tracked caps title, a one-line hint and an optional status badge.
/// `blur` is kept for source compatibility (ChromeGlass decides: Liquid Glass on iOS 26, flat dark glass before).
struct LensChromeBar: View {
    let title: String
    var hint: String = ""
    var badge: String? = nil
    var badgeTint: Color = .holoBlue
    var blur = false
    let onClose: () -> Void

    var body: some View {
        let accent: Color = LensChromeTint.accent(badgeTint)
        return HStack(alignment: .center, spacing: 10) {
            LensChromeClose(action: onClose)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .medium))
                    .tracking(1.8)
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                if !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(Color.chromeText2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if let badge {
                LensChromeBadge(text: badge, accent: accent)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 6)
        .chromeGlass(radius: 28)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}

/// A small status badge that sits on glass ("● 6 COLOURS").
struct LensChromeBadge: View {
    let text: String
    var accent: Color = .chromeIce

    var body: some View {
        HStack(spacing: 6) {
            ChromeDot(color: accent, size: 5)
            Text(text.uppercased())
                .font(.system(size: 9.5, weight: .medium))
                .tracking(1)
                .foregroundStyle(Color.chromeText)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .chromeInsetCapsule(fill: 0.45)
    }
}

// MARK: - Action pill

/// The glass pill a secondary action wears (also used as a ShareLink label). `prominent` = the main action: an ice
/// rim and light pooled inside.
struct LensChromePillFace: View {
    let icon: String
    let title: String
    var tint: Color = .holoViolet
    var prominent = false

    var body: some View {
        let accent: Color = LensChromeTint.accent(tint)
        let shape = Capsule(style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(prominent ? accent : Color.chromeText)
            Text(title)
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(Color.chromeText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background {
            if prominent {
                shape.fill(LensChromeTint.lit(accent))
            }
        }
        .chromeGlassCapsule()
        .overlay {
            if prominent {
                shape.strokeBorder(accent.opacity(0.7), lineWidth: 1).allowsHitTesting(false)
            }
        }
        .contentShape(shape)
    }
}

struct LensChromeAction: View {
    let icon: String
    let title: String
    var tint: Color = .holoViolet
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            LensChromePillFace(icon: icon, title: title, tint: tint, prominent: prominent)
        }
        .buttonStyle(ChromePress())
    }
}

// MARK: - Orb face (for ShareLink, which brings its own button)

/// A round glass button face with a tiny caps label, without the button (ShareLink supplies the tap).
struct LensChromeOrbFace: View {
    let icon: String
    var label: String? = nil
    var tint: Color = .holoViolet
    var size: CGFloat = 54

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: size * 0.34, weight: .regular))
                .foregroundStyle(Color.chromeText)
                .frame(width: size, height: size)
                .chromeGlassCircle()
            if let label {
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .medium))
                    .tracking(1)
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - Status card (working, empty, unsupported, error)

struct LensChromeStatus: View {
    let icon: String
    let title: String
    let message: String
    var tint: Color = .holoViolet
    var working = false

    var body: some View {
        let warn: Bool = LensChromeTint.accent(tint) == Color.chromeWarm || icon.hasPrefix("exclamationmark")
        let accent: Color = warn ? Color.chromeWarm : Color.chromeIce
        return VStack(spacing: 12) {
            ZStack {
                if working {
                    LensChromeSpin(size: 84)
                } else {
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8).frame(width: 84, height: 84)
                }
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .light))
                    .foregroundStyle(warn ? accent : Color.chromeText)
                    .frame(width: 54, height: 54)
                    .chromeInsetCircle(fill: 0.45)
            }
            .frame(width: 92, height: 92)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .medium))
                .tracking(1.8)
                .foregroundStyle(warn ? accent : Color.chromeText)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.chromeText2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if working {
                ChromeProgress(value: nil, height: 2)
                    .frame(maxWidth: 170)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: 340)
        .chromeGlass(radius: 26)
        .padding(.horizontal, 24)
    }
}

/// A hairline ring with an ice comet circling it (one repeatForever rotation; nothing re-renders per frame).
struct LensChromeSpin: View {
    var size: CGFloat = 84
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let comet = AngularGradient(gradient: Gradient(colors: [Color.chromeIce.opacity(0.0), Color.white]),
                                    center: .center, startAngle: .degrees(0), endAngle: .degrees(86))
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8)
            Circle()
                .trim(from: 0, to: 0.24)
                .stroke(comet, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .rotationEffect(.degrees(spin ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = true }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Toast

struct LensChromeToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13.5, weight: .regular))
            .foregroundStyle(Color.chromeText)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .chromeGlass(radius: 20)
            .padding(.horizontal, 24)
    }
}

/// Shows `text` under the top bar for a couple of seconds, then clears it.
struct LensChromeToastHost: ViewModifier {
    @Binding var text: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let shown = text {
                    LensChromeToast(text: shown)
                        .padding(.top, 92)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .task(id: shown) {
                            try? await Task.sleep(nanoseconds: 2_400_000_000)
                            if text == shown {
                                withAnimation(.easeOut(duration: 0.25)) { text = nil }
                            }
                        }
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: text)
    }
}

extension View {
    /// A Lens tool's toast (set the binding to show one; it clears itself).
    func lensToolToast(_ text: Binding<String?>) -> some View {
        modifier(LensChromeToastHost(text: text))
    }
}

// MARK: - Image helpers (thread-safe: used from background queues)

enum LensToolsImage {
    /// The image as an upright CGImage (redraws it when the UIImage carries a rotation or has no CGImage).
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let size: CGSize = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let redrawn: UIImage = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return redrawn.cgImage
    }

    /// The image as an upright UIImage (same pixels the analyzers see, so overlays line up).
    static func uprightImage(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up, image.cgImage != nil { return image }
        guard let cg = upright(image) else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: .up)
    }

    /// Long text trimmed for a question to Rose (her portal trims questions too; this keeps headers small).
    static func clip(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        return String(text.prefix(max)) + " [...]"
    }
}
