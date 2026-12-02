import SwiftUI

/// ORBIT's opening (ORBIT HOLO, 2026-11-28). The old gold equation-storm intro is gone: this name stays only so
/// older call sites keep compiling, and it shows the new holo intro (HoloIntroView) with the same callback.
/// The intro is silent now (OrbitMusic.playIntro no longer plays the old theme).
struct CinemaIntroView: View {
    var onFinish: () -> Void
    @State private var done = false

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    var body: some View {
        HoloIntroView(onDone: { finish() })
            .accessibilityLabel("ORBIT intro. Tap to skip.")
    }

    /// The intro can finish twice (a tap and its own timer): hand the callback through once.
    private func finish() {
        guard !done else { return }
        done = true
        onFinish()
    }
}
