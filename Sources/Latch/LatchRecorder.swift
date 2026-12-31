import Foundation

/// Video codec used by `recordStart`.
public enum LatchRecordCodec: String, Codable, Sendable, Equatable {
    case h264
    case hevc
}

/// Options for starting a window or element video recording.
public struct LatchRecordOptions: Sendable, Equatable {
    public static let defaultFPS = 30
    public static let minimumFPS = 1
    public static let maximumFPS = 60
    public static let minimumScale = 0.25
    public static let maximumScale = 4.0

    public let id: String?
    public let fps: Int
    public let scale: Double?
    public let codec: LatchRecordCodec

    public init(
        id: String? = nil,
        fps: Int = LatchRecordOptions.defaultFPS,
        scale: Double? = nil,
        codec: LatchRecordCodec = .h264
    ) {
        self.id = id
        self.fps = fps
        self.scale = scale
        self.codec = codec
    }
}

/// Metadata returned when `recordStart` begins capturing.
public struct LatchRecordStartResult: Sendable, Equatable, Encodable {
    public let path: String
    public let window: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let scale: Double
    public let codec: LatchRecordCodec
    public let engine: String
    public let note: String

    public init(
        path: String,
        window: String,
        width: Int,
        height: Int,
        fps: Int,
        scale: Double,
        codec: LatchRecordCodec,
        engine: String,
        note: String
    ) {
        self.path = path
        self.window = window
        self.width = width
        self.height = height
        self.fps = fps
        self.scale = scale
        self.codec = codec
        self.engine = engine
        self.note = note
    }
}

/// Metadata returned when `recordStop` finishes writing the video file.
public struct LatchRecordResult: Sendable, Equatable, Encodable {
    public let path: String
    public let window: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let scale: Double
    public let codec: LatchRecordCodec
    public let frames: Int
    public let durationMs: Int
    public let engine: String
    public let note: String

    public init(
        path: String,
        window: String,
        width: Int,
        height: Int,
        fps: Int,
        scale: Double,
        codec: LatchRecordCodec,
        frames: Int,
        durationMs: Int,
        engine: String,
        note: String
    ) {
        self.path = path
        self.window = window
        self.width = width
        self.height = height
        self.fps = fps
        self.scale = scale
        self.codec = codec
        self.frames = frames
        self.durationMs = durationMs
        self.engine = engine
        self.note = note
    }
}

#if DEBUG
    import CoreGraphics
    import CoreMedia
    import CoreVideo

    #if os(macOS)
        import AppKit
        import ScreenCaptureKit
    #elseif canImport(UIKit)
        import UIKit
    #endif

    /// Process-wide DEBUG video recorder for one of this app's own windows.
    ///
    /// - macOS: captures via `ScreenCaptureKit` scoped to
    ///   `SCShareableContent.currentProcess` (no Screen Recording permission,
    ///   off-main-thread GPU compositing, includes Liquid Glass and Metal).
    /// - iOS: samples `drawHierarchy(afterScreenUpdates: false)` on a timer
    ///   and encodes off-main through `LatchVideoWriter`.
    @MainActor
    public enum LatchRecorder {
        #if os(macOS)
            public nonisolated static let engineName = "screencapturekit"
            public nonisolated static let recordNote =
                "Captured in-process via ScreenCaptureKit (currentProcess) with no Screen Recording permission."
        #elseif canImport(UIKit)
            public nonisolated static let engineName = "uikit-snapshot"
            public nonisolated static let recordNote =
                "Metal-backed content may not composite in this capture; verify that UI by eye or via render."
        #else
            public nonisolated static let engineName = "unavailable"
            public nonisolated static let recordNote =
                "Video recording is unavailable on this platform."
        #endif

        private enum State {
            case idle
            case starting
            case recording(ActiveSession)
            case stopping
        }

        private struct ActiveSession {
            let windowName: String
            let outputURL: URL
            let width: Int
            let height: Int
            let fps: Int
            let scale: Double
            let codec: LatchRecordCodec
            let writer: LatchVideoWriter
            #if os(macOS)
                let stream: SCStream
                let output: StreamOutput
            #elseif canImport(UIKit)
                let samplerTask: Task<Void, Never>
            #endif
        }

        private static var state: State = .idle
        private static var generation: UInt64 = 0

        public static var isRecording: Bool {
            if case .recording = state { return true }
            return false
        }

        public static func start(
            windowName: String,
            options: LatchRecordOptions = LatchRecordOptions(),
            app: String
        ) async throws -> LatchRecordStartResult {
            try validate(options: options, windowName: windowName)

            switch state {
            case .idle:
                break
            case .starting, .recording, .stopping:
                throw LatchError.recordingInProgress
            }

            state = .starting
            let startGeneration = generation
            do {
                #if os(macOS)
                    let session = try await startMacOS(
                        windowName: windowName, options: options, app: app)
                #elseif canImport(UIKit)
                    let session = try startUIKit(
                        windowName: windowName, options: options, app: app)
                #else
                    throw LatchError.opsUnavailable(
                        reason: "Video recording is unavailable on this platform.")
                #endif
                guard generation == startGeneration else {
                    teardown(session)
                    throw LatchError.recordingFailed(
                        reason: "Recording was cancelled while starting.")
                }
                state = .recording(session)
                return LatchRecordStartResult(
                    path: session.outputURL.path,
                    window: session.windowName,
                    width: session.width,
                    height: session.height,
                    fps: session.fps,
                    scale: session.scale,
                    codec: session.codec,
                    engine: engineName,
                    note: recordNote
                )
            } catch {
                state = .idle
                throw error
            }
        }

        public static func stop() async throws -> LatchRecordResult {
            guard case .recording(let session) = state else {
                throw LatchError.notRecording
            }
            state = .stopping
            defer { state = .idle }

            let endTime = CMClockGetTime(CMClockGetHostTimeClock())
            #if os(macOS)
                try? await session.stream.stopCapture()
            #elseif canImport(UIKit)
                session.samplerTask.cancel()
                await session.samplerTask.value
            #endif

            let stats = try await session.writer.finish(holdUntil: endTime)
            return LatchRecordResult(
                path: session.outputURL.path,
                window: session.windowName,
                width: session.width,
                height: session.height,
                fps: session.fps,
                scale: session.scale,
                codec: session.codec,
                frames: stats.frames,
                durationMs: stats.durationMs,
                engine: engineName,
                note: recordNote
            )
        }

        /// Tear down any active or in-flight recording without waiting for finalization.
        public static func cancel() {
            generation &+= 1
            guard case .recording(let session) = state else { return }
            state = .idle
            teardown(session)
        }

        private static func teardown(_ session: ActiveSession) {
            #if os(macOS)
                let stream = session.stream
                Task { try? await stream.stopCapture() }
            #elseif canImport(UIKit)
                session.samplerTask.cancel()
            #endif
            session.writer.cancel()
        }

        static func validate(options: LatchRecordOptions, windowName: String) throws {
            guard
                (LatchRecordOptions.minimumFPS...LatchRecordOptions.maximumFPS).contains(
                    options.fps)
            else {
                throw LatchError.invalidValue(
                    id: windowName,
                    value: "\(options.fps)",
                    expected:
                        "fps between \(LatchRecordOptions.minimumFPS) and \(LatchRecordOptions.maximumFPS)"
                )
            }
            if let scale = options.scale {
                guard scale.isFinite,
                    (LatchRecordOptions.minimumScale...LatchRecordOptions.maximumScale).contains(
                        scale)
                else {
                    throw LatchError.invalidValue(
                        id: windowName,
                        value: "\(scale)",
                        expected:
                            "scale between \(LatchRecordOptions.minimumScale) and \(LatchRecordOptions.maximumScale)"
                    )
                }
            }
        }

        private static func makeOutputURL(
            windowName: String,
            elementID: String?,
            app: String
        ) throws -> URL {
            let directory = try LatchPaths.screenshotDirectory(app: app)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let windowComponent = LatchScreenshot.fileComponent(windowName)
            let elementSuffix = elementID.map { "-\(LatchScreenshot.fileComponent($0))" } ?? ""
            let stamp = LatchScreenshot.uniqueTimestamp()
            return directory.appendingPathComponent(
                "\(windowComponent)\(elementSuffix)-\(stamp).mp4")
        }

        #if os(macOS)
            private static func startMacOS(
                windowName: String,
                options: LatchRecordOptions,
                app: String
            ) async throws -> ActiveSession {
                guard let window = LatchAX.preferredWindow(named: windowName) else {
                    throw LatchError.unknownWindow(name: windowName)
                }
                guard window.isVisible else {
                    throw LatchError.windowNotVisible(name: windowName)
                }
                let windowFrame = window.frame
                guard windowFrame.width > 1, windowFrame.height > 1 else {
                    throw LatchError.windowEmpty(name: windowName)
                }

                let resolvedScale = options.scale ?? max(1.0, Double(window.backingScaleFactor))
                let sourceRect: CGRect?
                let capturePointSize: CGSize

                if let elementID = options.id {
                    let rect: CGRect
                    do {
                        rect = try LatchScreenshot.topLeftWindowRect(
                            for: elementID, in: window, windowName: windowName)
                    } catch LatchError.screenshotFailed(let reason) {
                        throw LatchError.recordingFailed(reason: reason)
                    }
                    sourceRect = rect
                    capturePointSize = rect.size
                } else {
                    sourceRect = nil
                    capturePointSize = windowFrame.size
                }

                let targetWidth = LatchVideoWriter.evenDimension(
                    Int((capturePointSize.width * resolvedScale).rounded()))
                let targetHeight = LatchVideoWriter.evenDimension(
                    Int((capturePointSize.height * resolvedScale).rounded()))
                let windowID = CGWindowID(window.windowNumber)

                let shareableContent: SCShareableContent
                do {
                    shareableContent = try await SCShareableContent.currentProcess
                } catch {
                    throw LatchError.recordingFailed(
                        reason:
                            "Could not query current-process windows: \(error.localizedDescription)"
                    )
                }

                guard
                    let scWindow = shareableContent.windows.first(where: { $0.windowID == windowID }
                    )
                else {
                    throw LatchError.recordingFailed(
                        reason:
                            "Window \(windowName) has no on-screen surface for ScreenCaptureKit. "
                            + "Ensure the window is ordered on screen and the display is awake.")
                }

                let outputURL = try makeOutputURL(
                    windowName: windowName, elementID: options.id, app: app)
                let writer = try LatchVideoWriter(
                    outputURL: outputURL,
                    width: targetWidth,
                    height: targetHeight,
                    fps: options.fps,
                    codec: options.codec
                )

                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let configuration = SCStreamConfiguration()
                configuration.width = writer.width
                configuration.height = writer.height
                configuration.minimumFrameInterval = CMTime(
                    value: 1, timescale: CMTimeScale(options.fps))
                configuration.pixelFormat = kCVPixelFormatType_32BGRA
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                configuration.scalesToFit = true
                configuration.queueDepth = 5
                if let sourceRect {
                    configuration.sourceRect = sourceRect
                }

                let output = StreamOutput(writer: writer)
                let stream = SCStream(
                    filter: filter, configuration: configuration, delegate: output)
                do {
                    try stream.addStreamOutput(
                        output, type: .screen, sampleHandlerQueue: writer.queue)
                    try await stream.startCapture()
                } catch {
                    writer.cancel()
                    throw LatchError.recordingFailed(
                        reason:
                            "Could not start ScreenCaptureKit stream: \(error.localizedDescription)"
                    )
                }

                return ActiveSession(
                    windowName: windowName,
                    outputURL: outputURL,
                    width: writer.width,
                    height: writer.height,
                    fps: options.fps,
                    scale: resolvedScale,
                    codec: options.codec,
                    writer: writer,
                    stream: stream,
                    output: output
                )
            }

            private final class StreamOutput: NSObject, SCStreamOutput, SCStreamDelegate,
                @unchecked Sendable
            {
                private let writer: LatchVideoWriter

                init(writer: LatchVideoWriter) {
                    self.writer = writer
                }

                func stream(
                    _ stream: SCStream,
                    didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                    of type: SCStreamOutputType
                ) {
                    guard type == .screen else { return }
                    guard sampleBuffer.isValid else { return }

                    if let attachments = CMSampleBufferGetSampleAttachmentsArray(
                        sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                        let statusRaw = attachments.first?[.status] as? Int,
                        let status = SCFrameStatus(rawValue: statusRaw),
                        status != .complete
                    {
                        return
                    }

                    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                        return
                    }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                    writer.appendPixelBufferOnQueue(pixelBuffer, presentationTime: pts)
                }

                func stream(_ stream: SCStream, didStopWithError error: any Error) {
                    writer.queue.async { [writer] in
                        writer.recordFailureOnQueue(error)
                    }
                }
            }
        #elseif canImport(UIKit)
            private static func startUIKit(
                windowName: String,
                options: LatchRecordOptions,
                app: String
            ) throws -> ActiveSession {
                guard let targetWindow = LatchUIWindowRegistry.preferredWindow(named: windowName)
                else {
                    throw LatchError.unknownWindow(name: windowName)
                }
                guard targetWindow.latchIsVisible else {
                    throw LatchError.windowNotVisible(name: windowName)
                }
                let bounds = targetWindow.bounds
                guard bounds.width > 1, bounds.height > 1 else {
                    throw LatchError.windowEmpty(name: windowName)
                }

                let resolvedScale =
                    options.scale ?? max(1.0, Double(targetWindow.latchBackingScale))
                let initialCrop = try resolveUIKitCrop(
                    elementID: options.id, window: targetWindow, windowName: windowName)
                let capturePointSize = initialCrop?.size ?? bounds.size
                let targetWidth = LatchVideoWriter.evenDimension(
                    Int((capturePointSize.width * resolvedScale).rounded()))
                let targetHeight = LatchVideoWriter.evenDimension(
                    Int((capturePointSize.height * resolvedScale).rounded()))

                let outputURL = try makeOutputURL(
                    windowName: windowName, elementID: options.id, app: app)
                let writer = try LatchVideoWriter(
                    outputURL: outputURL,
                    width: targetWidth,
                    height: targetHeight,
                    fps: options.fps,
                    codec: options.codec
                )

                if let firstFrame = captureUIKitFrame(
                    windowName: windowName, elementID: options.id, scale: resolvedScale)
                {
                    writer.append(
                        image: firstFrame,
                        presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
                }

                let intervalNanoseconds = UInt64((1_000_000_000.0 / Double(options.fps)).rounded())
                let elementID = options.id
                let samplerTask = Task { @MainActor in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: intervalNanoseconds)
                        guard !Task.isCancelled else { break }
                        if let frame = captureUIKitFrame(
                            windowName: windowName, elementID: elementID, scale: resolvedScale)
                        {
                            writer.append(
                                image: frame,
                                presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
                        }
                    }
                }

                return ActiveSession(
                    windowName: windowName,
                    outputURL: outputURL,
                    width: writer.width,
                    height: writer.height,
                    fps: options.fps,
                    scale: resolvedScale,
                    codec: options.codec,
                    writer: writer,
                    samplerTask: samplerTask
                )
            }

            private static func resolveUIKitCrop(
                elementID: String?,
                window: UIWindow,
                windowName: String
            ) throws -> CGRect? {
                guard let elementID else { return nil }
                switch LatchCatalog.screenshotFrame(id: elementID, in: window) {
                case .visible(let visibleRect):
                    return visibleRect
                case .clipped:
                    throw LatchError.recordingFailed(
                        reason: "Element \(elementID) is scrolled out of view.")
                case .otherWindow:
                    throw LatchError.recordingFailed(
                        reason: "Element \(elementID) is mounted in another window.")
                case .needsAccessibility:
                    do {
                        _ = try LatchCatalog.find(id: elementID)
                    } catch let error as LatchCatalog.Error {
                        throw LatchError(error)
                    }
                    throw LatchError.recordingFailed(
                        reason:
                            "Element \(elementID) has no live view frame in window \(windowName). "
                            + "Attach .latch to a SwiftUI view to crop it.")
                }
            }

            private static func captureUIKitFrame(
                windowName: String,
                elementID: String?,
                scale: Double
            ) -> CGImage? {
                guard let targetWindow = LatchUIWindowRegistry.preferredWindow(named: windowName),
                    targetWindow.latchIsVisible
                else {
                    return nil
                }
                let bounds = targetWindow.bounds
                guard bounds.width > 1, bounds.height > 1 else { return nil }
                let windows = LatchUIWindowRegistry.visibleWindowsInScene(of: targetWindow)
                let format = UIGraphicsImageRendererFormat()
                format.scale = CGFloat(scale)
                format.opaque = false
                let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
                let rendered = renderer.image { _ in
                    for window in windows {
                        let drawRect = targetWindow.convert(window.bounds, from: window)
                        window.drawHierarchy(in: drawRect, afterScreenUpdates: false)
                    }
                }
                guard let baseImage = rendered.cgImage else { return nil }
                guard let elementID else { return baseImage }
                guard
                    case .visible(let rect) = LatchCatalog.screenshotFrame(
                        id: elementID, in: targetWindow)
                else {
                    return nil
                }
                let scaleX = CGFloat(baseImage.width) / bounds.width
                let scaleY = CGFloat(baseImage.height) / bounds.height
                let pixels = CGRect(
                    x: (rect.minX - bounds.minX) * scaleX,
                    y: (rect.minY - bounds.minY) * scaleY,
                    width: rect.width * scaleX,
                    height: rect.height * scaleY
                ).integral.intersection(
                    CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height))
                guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1 else { return nil }
                return baseImage.cropping(to: pixels)
            }
        #endif
    }
#endif
