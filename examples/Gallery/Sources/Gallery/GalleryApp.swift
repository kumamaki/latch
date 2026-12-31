import Latch
import SwiftUI

/// Buildable Latch demo and E2E app: two windows, a sheet, recycled AppKit rows,
/// drag and drop, custom context menu, gestures, alerts, and live capture/render
/// surfaces. `just demo gallery` launches it.
@main
struct GalleryApp: App {
    @State private var model = GalleryModel()

    init() {
        Latch.start(app: "gallery", history: ["menu.flash", "flip."])
    }

    var body: some Scene {
        WindowGroup("Gallery", id: "main") {
            GalleryRoot(model: model)
                .latchWindow("main")
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                }
        }
        .defaultSize(width: 660, height: 460)
        .defaultLaunchBehavior(.presented)

        Window("Inspector", id: "inspector") {
            InspectorView(model: model)
                .latchWindow("inspector")
        }
        .defaultSize(width: 260, height: 120)
        .defaultLaunchBehavior(.presented)
    }
}
