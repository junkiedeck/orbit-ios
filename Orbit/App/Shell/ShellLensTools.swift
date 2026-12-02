import SwiftUI

// MARK: - Home's "Tools" tile: every Lens tool as a glass card. Picking one opens the camera with that tool running.

struct ShellLensTools: View {
    let show: (ShellScreen) -> Void
    @Environment(\.dismiss) private var dismiss

    private static let columns: [GridItem] = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ZStack {
            ChromeStill(name: "home_bg")
                .ignoresSafeArea()
            Color.black.opacity(0.6)
                .ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    LazyVGrid(columns: ShellLensTools.columns, spacing: 12) {
                        ForEach(LensTool.allCases) { t in
                            ShellLensToolCard(tool: t) { show(.lensTool(t)) }
                        }
                    }
                }
                .padding(16)
            }
        }
        .presentationBackground(Color.black)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT Lens")
                Text("Tools")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }
}

/// One tool: its symbol in an inset well, its name, and the one line the Lens shows when it's picked.
private struct ShellLensToolCard: View {
    let tool: LensTool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: tool.icon)
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .frame(width: 42, height: 42)
                    .chromeInsetCircle(fill: 0.3)
                Text(tool.title)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(tool.hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
            .chromeGlass(radius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(tool.title)
        .accessibilityHint(tool.hint)
    }
}

/// The Lens, opened straight into one tool (owns its controller, like VisionView does).
struct ShellLensWithTool: View {
    @StateObject private var lc: LensController

    init(tool: LensTool) {
        _lc = StateObject(wrappedValue: LensController(mode: "scan", tool: tool))
    }

    var body: some View {
        LensStage(lc: lc)
    }
}
