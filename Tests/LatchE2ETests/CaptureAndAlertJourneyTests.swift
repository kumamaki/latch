import AVFoundation
import CoreMedia
import Foundation
import Testing

@testable import LatchE2E

@Suite(.serialized)
struct CaptureAndAlertJourneyTests {
    @Test(
        "NSAlert sheet dumps copy, refuses missing titles, and dismisses default or titled buttons")
    func nsAlertJourney() async throws {
        try await Fixture.galleryApp(scenario: "gallery-nsalert").run { app in
            try await app.expect("tab.capture").toAppear(timeout: 15)
            try await app.press("tab.capture")
            try await app.expect("alert.ns.open").toAppear()

            try await app.press("alert.ns.open")
            try await app.poll("NSAlert sheet visible", timeout: 5) { app in
                let nodes = flattenAX(try await app.unlabeledDump(window: "main"))
                return nodes.contains {
                    $0["role"]?.stringValue == "button" && $0["title"]?.stringValue == "OK"
                }
            }

            let nodes = flattenAX(try await app.unlabeledDump(window: "main"))
            #expect(
                nodes.contains {
                    $0["title"]?.stringValue == "Failed"
                        || $0["value"]?.stringValue == "Failed"
                        || $0["title"]?.stringValue == "Token expired"
                        || $0["value"]?.stringValue == "Token expired"
                })

            do {
                try await app.dismiss(button: "Nope")
                Issue.record("expected missing alert button error")
            } catch let error as LatchE2EError {
                #expect(error.serverCode == "notFound")
                #expect(error.description.contains("OK"))
                #expect(error.description.contains("Cancel"))
            }

            // Alert AX buttons are chrome, never catalog entries.
            do {
                try await app.press("action-button-1")
                Issue.record("expected catalog miss")
            } catch let error as LatchE2EError {
                #expect(error.serverCode == "notFound")
            }

            try await app.dismiss()
            try await app.expect("alert.ns.outcome").value("ok")

            try await app.press("alert.ns.open")
            try await app.expect("alert.ns.outcome").value("open")
            try await app.dismiss(button: "Cancel")
            try await app.expect("alert.ns.outcome").value("cancel")
        }
    }

    @Test("SwiftUI alert dismisses the default button")
    func swiftUIAlertJourney() async throws {
        try await Fixture.galleryApp(scenario: "gallery-swiftui-alert").run { app in
            try await app.expect("tab.capture").toAppear(timeout: 15)
            try await app.press("tab.capture")
            try await app.expect("alert.swiftui.open").toAppear()

            try await app.press("alert.swiftui.open")
            try await app.poll("SwiftUI alert visible", timeout: 5) { app in
                let nodes = flattenAX(try await app.unlabeledDump(window: "main"))
                return nodes.contains {
                    $0["role"]?.stringValue == "button" && $0["title"]?.stringValue == "OK"
                }
            }

            try await app.dismiss()
            try await app.expect("alert.swiftui.outcome").value("dismissed")
        }
    }

    @Test(
        "on-screen screenshot uses ScreenCaptureKit, record captures playable mp4, and render sweeps"
    )
    func captureRecordAndRenderJourney() async throws {
        try await Fixture.galleryApp(scenario: "gallery-capture").run { app in
            try await app.expect("tab.capture").toAppear(timeout: 15)
            try await app.press("tab.capture")
            try await app.expect("capture.card").toAppear()

            let windowShot = try await app.screenshotCapture(window: "main")
            #expect(windowShot.engine == "screencapturekit")
            #expect(FileManager.default.fileExists(atPath: windowShot.url.path))

            let cardShot = try await app.screenshotCapture(window: "main", id: "capture.card")
            #expect(cardShot.engine == "screencapturekit")
            #expect(FileManager.default.fileExists(atPath: cardShot.url.path))

            let started = try await app.recordStart(window: "main", fps: 15, scale: 1, codec: .h264)
            #expect(started.engine == "screencapturekit")
            #expect(started.fps == 15)
            #expect(started.width % 2 == 0)
            #expect(started.height % 2 == 0)

            try await app.press("capture.pulse")
            try await Task.sleep(for: .milliseconds(450))

            let recorded = try await app.recordStop()
            defer { try? FileManager.default.removeItem(at: recorded.url) }
            #expect(recorded.engine == "screencapturekit")
            #expect(recorded.frames > 0)
            #expect(recorded.durationMs >= 300)
            #expect(FileManager.default.fileExists(atPath: recorded.url.path))

            let asset = AVURLAsset(url: recorded.url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            #expect(!tracks.isEmpty)
            let duration = try await asset.load(.duration)
            #expect(CMTimeGetSeconds(duration) >= 0.25)

            let sweepURL = try await app.render(
                "capture.card",
                scale: 1,
                sweep: (scrub: "capture.progress", from: 0, to: 1, steps: 3)
            )
            #expect(FileManager.default.fileExists(atPath: sweepURL.path))
        }
    }
}

private func flattenAX(_ node: JSONValue) -> [JSONValue] {
    let children = node["children"]?.arrayValue ?? []
    return [node] + children.flatMap(flattenAX)
}
