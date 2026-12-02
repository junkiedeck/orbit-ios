import SwiftUI
import WidgetKit

/// Everything ORBIT puts outside the app: the launcher widgets (Home Screen + Lock Screen) and the
/// Power Hour / Walk-in Live Activity with its Dynamic Island.
@main
struct OrbitWidgetBundle: WidgetBundle {
    var body: some Widget {
        OrbitWidgetLauncher()
        OrbitWidgetLiveActivity()
    }
}
