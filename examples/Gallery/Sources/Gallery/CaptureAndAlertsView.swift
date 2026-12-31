import AppKit
import Latch
import SwiftUI

struct CaptureAndAlertsTab: View {
    @Bindable var model: GalleryModel
    @State private var hostWindow: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Button("NSAlert Sheet") { model.presentNSAlert(in: hostWindow) }
                    .latch("alert.ns.open", title: "NSAlert Sheet", window: "main") {
                        model.presentNSAlert(in: hostWindow)
                    }
                Text(model.nsAlertOutcome)
                    .latch(
                        "alert.ns.outcome", role: "label", title: "NSAlert Outcome",
                        value: model.nsAlertOutcome, window: "main")

                Button("SwiftUI Alert") {
                    model.swiftUIAlertOutcome = "open"
                    model.swiftUIAlertPresented = true
                }
                .latch("alert.swiftui.open", title: "SwiftUI Alert", window: "main") {
                    model.swiftUIAlertOutcome = "open"
                    model.swiftUIAlertPresented = true
                }
                Text(model.swiftUIAlertOutcome)
                    .latch(
                        "alert.swiftui.outcome", role: "label", title: "SwiftUI Alert Outcome",
                        value: model.swiftUIAlertOutcome, window: "main")
            }

            HStack(spacing: 12) {
                Button("Pulse") { model.pulseCapture() }
                    .latch("capture.pulse", title: "Pulse", window: "main") {
                        model.pulseCapture()
                    }
                Text("\(model.captureTick)")
                    .latch(
                        "capture.tick", role: "label", title: "Tick",
                        value: "\(model.captureTick)", window: "main")
                Slider(value: $model.captureProgress, in: 0...1)
                    .frame(width: 140)
                    .latch(
                        "capture.progress",
                        title: "Progress",
                        window: "main",
                        double: $model.captureProgress
                    )
            }

            LatchRenderable("capture.card", title: "Capture Card", window: "main") {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.indigo.opacity(0.85),
                                    Color.teal.opacity(0.85),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: 10)
                        .fill(.regularMaterial)
                        .padding(14)
                    VStack(spacing: 6) {
                        Text("Frame \(model.captureTick)")
                            .font(.title3.monospacedDigit().bold())
                        ProgressView(value: model.captureProgress)
                            .frame(width: 180)
                    }
                }
                .frame(width: 300, height: 140)
            }
        }
        .background(
            WindowResolver { window in
                if hostWindow !== window {
                    hostWindow = window
                }
            }
        )
        .alert("Failed", isPresented: $model.swiftUIAlertPresented) {
            Button("OK") {
                model.swiftUIAlertPresented = false
                model.swiftUIAlertOutcome = "dismissed"
            }
        } message: {
            Text("Token expired")
        }
    }
}

private struct WindowResolver: NSViewRepresentable {
    var onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ResolverView {
        let view = ResolverView()
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ view: ResolverView, context: Context) {
        view.onResolve = onResolve
        view.report()
    }

    final class ResolverView: NSView {
        var onResolve: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func report() {
            let resolved = window
            Task { @MainActor in
                onResolve?(resolved)
            }
        }
    }
}
