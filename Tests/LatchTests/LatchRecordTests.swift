import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing

@testable import Latch

@Suite(.serialized)
struct LatchRecordTests {
    @Test(
        "video writer encodes a playable mp4 with even-aligned dimensions",
        arguments: [LatchRecordCodec.h264, LatchRecordCodec.hevc]
    )
    func encodesPlayableMP4(codec: LatchRecordCodec) async throws {
        let outputURL = tempMP4URL(prefix: "encode-\(codec.rawValue)")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let writer = try LatchVideoWriter(
            outputURL: outputURL,
            width: 321,
            height: 241,
            fps: 30,
            codec: codec
        )
        #expect(writer.width == 320)
        #expect(writer.height == 240)

        let base = CMTime(value: 10_000, timescale: 1_000)
        for index in 0..<3 {
            let image = try makeSolidImage(
                width: 320,
                height: 240,
                red: CGFloat(index) * 0.4,
                green: 0.3,
                blue: 0.7
            )
            let pts = CMTimeAdd(base, CMTime(value: Int64(index * 100), timescale: 1_000))
            writer.append(image: image, presentationTime: pts)
        }

        let stats = try await writer.finish()
        #expect(stats.frames == 3)
        #expect(stats.durationMs >= 200)
        #expect(FileManager.default.fileExists(atPath: outputURL.path))

        let asset = AVURLAsset(url: outputURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)
        #expect(size == CGSize(width: 320, height: 240))
        #expect(CMTimeGetSeconds(duration) > 0.15)
    }

    @Test("video writer holds the final frame so static clips keep their recorded duration")
    func holdsFinalFrameForStaticScene() async throws {
        let outputURL = tempMP4URL(prefix: "hold")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let writer = try LatchVideoWriter(
            outputURL: outputURL,
            width: 160,
            height: 120,
            fps: 20,
            codec: .h264
        )
        let start = CMTime(value: 1_000, timescale: 1_000)
        let end = CMTime(value: 1_500, timescale: 1_000)
        let image = try makeSolidImage(width: 160, height: 120, red: 0.2, green: 0.6, blue: 0.4)
        writer.append(image: image, presentationTime: start)

        let stats = try await writer.finish(holdUntil: end)
        #expect(stats.frames == 2)
        #expect(stats.durationMs >= 500)

        let asset = AVURLAsset(url: outputURL)
        let duration = try await asset.load(.duration)
        #expect(CMTimeGetSeconds(duration) >= 0.45)
    }

    @Test("video writer fails loud and removes the partial file when zero frames arrive")
    func zeroFramesFailsAndCleansUp() async throws {
        let outputURL = tempMP4URL(prefix: "empty")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let writer = try LatchVideoWriter(
            outputURL: outputURL,
            width: 160,
            height: 120,
            fps: 30,
            codec: .h264
        )

        do {
            _ = try await writer.finish()
            Issue.record("expected recordingFailed for zero frames")
        } catch LatchError.recordingFailed(let reason) {
            #expect(reason.contains("No video frames"))
        }
        #expect(!FileManager.default.fileExists(atPath: outputURL.path))
    }

    @MainActor
    @Test("recorder rejects invalid options, idle stop, and unknown windows")
    func recorderValidationAndGuards() async throws {
        do {
            _ = try await LatchRecorder.stop()
            Issue.record("expected notRecording when idle")
        } catch LatchError.notRecording {
            // expected
        }

        for badOptions in [
            LatchRecordOptions(fps: 0),
            LatchRecordOptions(fps: 61),
            LatchRecordOptions(scale: 0.1),
            LatchRecordOptions(scale: 4.5),
            LatchRecordOptions(scale: .nan),
        ] {
            do {
                _ = try await LatchRecorder.start(
                    windowName: "main", options: badOptions, app: "latch-test")
                Issue.record("expected invalidValue for \(badOptions)")
            } catch LatchError.invalidValue {
                // expected
            }
        }

        do {
            _ = try await LatchRecorder.start(
                windowName: "latch-missing-window-\(UUID().uuidString)",
                app: "latch-test"
            )
            Issue.record("expected unknownWindow")
        } catch LatchError.unknownWindow {
            // expected
        }
        #expect(!LatchRecorder.isRecording)
    }

    private func tempMP4URL(prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("latch-record-\(prefix)-\(UUID().uuidString).mp4")
    }

    private func makeSolidImage(
        width: Int,
        height: Int,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat
    ) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }
}
