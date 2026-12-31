#if DEBUG
    import AVFoundation
    import CoreGraphics
    import CoreMedia
    import CoreVideo
    import Foundation

    /// Encodes sequential frames into an `.mp4` file on a dedicated serial queue.
    ///
    /// Both the macOS `ScreenCaptureKit` stream and the iOS snapshot timer feed
    /// this writer so codec setup, even-dimension alignment, frame accounting,
    /// and static-scene hold behavior live in one place.
    final class LatchVideoWriter: @unchecked Sendable {
        let outputURL: URL
        let width: Int
        let height: Int
        let fps: Int
        let codec: LatchRecordCodec
        let queue: DispatchQueue

        private let assetWriter: AVAssetWriter
        private let videoInput: AVAssetWriterInput
        private let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor
        private let colorSpace: CGColorSpace

        private var firstTimestamp: CMTime?
        private var lastTimestamp: CMTime?
        private var lastPixelBuffer: CVPixelBuffer?
        private var frameCount = 0
        private var isFinished = false
        private var failure: Error?

        struct Stats: Sendable, Equatable {
            let frames: Int
            let durationMs: Int
        }

        /// H.264 and HEVC encoders require even pixel dimensions.
        static func evenDimension(_ value: Int) -> Int {
            max(2, value & ~1)
        }

        init(
            outputURL: URL,
            width: Int,
            height: Int,
            fps: Int,
            codec: LatchRecordCodec
        ) throws {
            let alignedWidth = Self.evenDimension(width)
            let alignedHeight = Self.evenDimension(height)

            if FileManager.default.fileExists(atPath: outputURL.path) {
                try? FileManager.default.removeItem(at: outputURL)
            }

            let writer: AVAssetWriter
            do {
                writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
            } catch {
                throw LatchError.recordingFailed(
                    reason: "Could not create video writer: \(error.localizedDescription)")
            }

            let codecType: AVVideoCodecType =
                switch codec {
                case .h264: .h264
                case .hevc: .hevc
                }
            let targetBitrate = max(
                1_000_000,
                min(20_000_000, alignedWidth * alignedHeight * min(fps, 30) / 8)
            )
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: codecType,
                AVVideoWidthKey: alignedWidth,
                AVVideoHeightKey: alignedHeight,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: targetBitrate,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: max(1, fps),
                ],
            ]

            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw LatchError.recordingFailed(
                    reason: "Video writer rejected \(codec.rawValue) output settings.")
            }
            writer.add(input)

            let sourceAttributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: alignedWidth,
                kCVPixelBufferHeightKey as String: alignedHeight,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: sourceAttributes
            )

            guard writer.startWriting() else {
                let message =
                    writer.error?.localizedDescription ?? "AVAssetWriter failed to start writing."
                throw LatchError.recordingFailed(reason: message)
            }

            self.outputURL = outputURL
            self.width = alignedWidth
            self.height = alignedHeight
            self.fps = fps
            self.codec = codec
            self.queue = DispatchQueue(label: "latch.video.writer", qos: .userInitiated)
            self.assetWriter = writer
            self.videoInput = input
            self.pixelBufferAdaptor = adaptor
            self.colorSpace =
                CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        /// Append a `CVPixelBuffer` directly on `queue` (used by `SCStreamOutput`).
        func appendPixelBufferOnQueue(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime) {
            dispatchPrecondition(condition: .onQueue(queue))
            guard !isFinished, failure == nil else { return }
            guard assetWriter.status == .writing else {
                failure =
                    assetWriter.error
                    ?? LatchError.recordingFailed(reason: "Video writer stopped unexpectedly.")
                return
            }
            guard videoInput.isReadyForMoreMediaData else { return }
            guard presentationTime.isValid, !presentationTime.isIndefinite else { return }

            let relativePTS: CMTime
            if let first = firstTimestamp {
                relativePTS = CMTimeSubtract(presentationTime, first)
            } else {
                firstTimestamp = presentationTime
                assetWriter.startSession(atSourceTime: .zero)
                relativePTS = .zero
            }

            if let last = lastTimestamp, CMTimeCompare(relativePTS, last) <= 0 {
                return
            }

            guard
                pixelBufferAdaptor.append(pixelBuffer, withPresentationTime: relativePTS)
            else {
                failure =
                    assetWriter.error
                    ?? LatchError.recordingFailed(reason: "Could not append video frame.")
                return
            }

            frameCount += 1
            lastTimestamp = relativePTS
            lastPixelBuffer = pixelBuffer
        }

        /// Rasterize a `CGImage` into a pooled BGRA pixel buffer and append it off-main.
        func append(image: CGImage, presentationTime: CMTime) {
            queue.async { [self] in
                guard !isFinished, failure == nil else { return }
                guard let pixelBuffer = makePixelBuffer(from: image) else {
                    failure = LatchError.recordingFailed(
                        reason: "Could not allocate video pixel buffer.")
                    return
                }
                appendPixelBufferOnQueue(pixelBuffer, presentationTime: presentationTime)
            }
        }

        /// Record an upstream capture error so `finish` fails loud instead of
        /// returning a partial file.
        func recordFailureOnQueue(_ error: Error) {
            dispatchPrecondition(condition: .onQueue(queue))
            if failure == nil {
                failure = error
            }
        }

        /// Flush queued frames, optionally hold the final frame until `endTime`
        /// so static clips preserve their recorded duration, and finalize `.mp4`.
        func finish(holdUntil endTime: CMTime? = nil) async throws -> Stats {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard !isFinished else {
                        continuation.resume(
                            throwing: LatchError.recordingFailed(
                                reason: "Video writer already finished."))
                        return
                    }
                    isFinished = true

                    if let failure {
                        assetWriter.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        continuation.resume(
                            throwing: failure as? LatchError
                                ?? LatchError.recordingFailed(
                                    reason: failure.localizedDescription))
                        return
                    }

                    guard frameCount > 0, let firstTimestamp, let lastTimestamp else {
                        assetWriter.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        continuation.resume(
                            throwing: LatchError.recordingFailed(
                                reason: "No video frames were captured."))
                        return
                    }

                    let frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
                    var finalPTS = lastTimestamp

                    if let endTime, let lastPixelBuffer, endTime.isValid, !endTime.isIndefinite {
                        let targetPTS = CMTimeSubtract(endTime, firstTimestamp)
                        let minimumHoldPTS = CMTimeAdd(lastTimestamp, frameDuration)
                        if CMTimeCompare(targetPTS, minimumHoldPTS) >= 0,
                            assetWriter.status == .writing,
                            videoInput.isReadyForMoreMediaData
                        {
                            if pixelBufferAdaptor.append(
                                lastPixelBuffer, withPresentationTime: targetPTS)
                            {
                                frameCount += 1
                                finalPTS = targetPTS
                            }
                        }
                    }

                    let endSessionPTS = CMTimeAdd(finalPTS, frameDuration)
                    let writtenFrames = frameCount
                    self.lastPixelBuffer = nil

                    videoInput.markAsFinished()
                    assetWriter.endSession(atSourceTime: endSessionPTS)

                    assetWriter.finishWriting { [self] in
                        queue.async { [self] in
                            if assetWriter.status == .completed {
                                let durationMs = max(
                                    1,
                                    Int((CMTimeGetSeconds(endSessionPTS) * 1000).rounded())
                                )
                                continuation.resume(
                                    returning: Stats(frames: writtenFrames, durationMs: durationMs))
                            } else {
                                try? FileManager.default.removeItem(at: outputURL)
                                let reason =
                                    assetWriter.error?.localizedDescription
                                    ?? "Video writer failed with status \(assetWriter.status.rawValue)."
                                continuation.resume(
                                    throwing: LatchError.recordingFailed(reason: reason))
                            }
                        }
                    }
                }
            }
        }

        /// Tear down immediately and remove any partial file (e.g. on `Latch.stop()`).
        func cancel() {
            queue.async { [self] in
                guard !isFinished else { return }
                isFinished = true
                lastPixelBuffer = nil
                assetWriter.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
            }
        }

        private func makePixelBuffer(from image: CGImage) -> CVPixelBuffer? {
            dispatchPrecondition(condition: .onQueue(queue))
            var pixelBuffer: CVPixelBuffer?
            if let pool = pixelBufferAdaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
            } else {
                let attributes: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
                ]
                CVPixelBufferCreate(
                    kCFAllocatorDefault,
                    width,
                    height,
                    kCVPixelFormatType_32BGRA,
                    attributes as CFDictionary,
                    &pixelBuffer
                )
            }
            guard let buffer = pixelBuffer else { return nil }

            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

            guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let bitmapInfo =
                CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard
                let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            else {
                return nil
            }
            context.interpolationQuality = .high
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return buffer
        }
    }
#endif
