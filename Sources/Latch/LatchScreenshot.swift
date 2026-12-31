#if DEBUG
    import CoreGraphics
    import Foundation

    #if os(macOS)
        import AppKit
        import ScreenCaptureKit
    #elseif canImport(UIKit)
        import UIKit
    #endif

    /// In-process PNG of one of *this* app's windows.
    ///
    /// On macOS, captures via `ScreenCaptureKit` scoped to
    /// `SCShareableContent.currentProcess` (no Screen Recording permission,
    /// preserves Liquid Glass and Metal). On iOS, captures via
    /// `drawHierarchy`. Framing, PNG encoding, and disk writes run off the
    /// main actor on both platforms.
    public enum LatchScreenshot {
        #if os(macOS)
            public nonisolated static let engineName = "screencapturekit"
            public nonisolated static let captureNote =
                "Captured in-process via ScreenCaptureKit (currentProcess) with no Screen Recording permission."
        #elseif canImport(UIKit)
            public nonisolated static let engineName = "uikit-drawhierarchy"
            public nonisolated static let captureNote =
                "Metal-backed content may not composite in this capture; "
                + "verify that UI by eye or via render."
        #else
            public nonisolated static let engineName = "unavailable"
            public nonisolated static let captureNote =
                "Screenshot is unavailable on this platform."
        #endif

        #if os(macOS)
            /// Convert a registered element's AppKit screen frame into
            /// top-left-origin window points suitable for `SCStreamConfiguration.sourceRect`.
            @MainActor
            static func topLeftWindowRect(
                for elementID: String,
                in window: NSWindow,
                windowName: String
            ) throws -> CGRect {
                let windowFrame = window.frame
                let frame = try LatchAX.elementFrame(
                    id: elementID, in: window, windowName: windowName)
                let clipped = frame.intersection(windowFrame)
                guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
                    throw LatchError.screenshotFailed(
                        reason: "Element \(elementID) is outside window \(windowName).")
                }
                return CGRect(
                    x: clipped.minX - windowFrame.minX,
                    y: windowFrame.maxY - clipped.maxY,
                    width: clipped.width,
                    height: clipped.height
                )
            }
        #endif

        @MainActor
        public static func capture(windowName: String, app: String) async throws -> String {
            try await captureResult(
                windowName: windowName, options: LatchScreenshotOptions(), app: app
            ).path
        }

        /// Full window, or one catalog element cropped out of it.
        @MainActor
        public static func capture(
            windowName: String, elementID: String?, app: String
        ) async throws -> String {
            try await captureResult(
                windowName: windowName,
                options: LatchScreenshotOptions(id: elementID),
                app: app
            ).path
        }

        @MainActor
        public static func capture(
            windowName: String, options: LatchScreenshotOptions, app: String
        ) async throws -> String {
            try await captureResult(windowName: windowName, options: options, app: app).path
        }

        @MainActor
        public static func captureResult(
            windowName: String, options: LatchScreenshotOptions, app: String
        ) async throws -> LatchScreenshotResult {
            if let presentation = options.presentation {
                guard presentation.padding.isFinite,
                    (0...LatchScreenshotPresentation.maximumPadding).contains(
                        presentation.padding)
                else {
                    throw LatchError.screenshotFailed(
                        reason: "Frame padding must be between 0 and "
                            + "\(Int(LatchScreenshotPresentation.maximumPadding)) points.")
                }
            }

            let captured: CapturedBitmap
            #if os(macOS)
                captured = try await captureMacOSImage(windowName: windowName, options: options)
            #elseif canImport(UIKit)
                captured = try captureUIKitImage(windowName: windowName, options: options)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Screenshot is unavailable on this platform.")
            #endif

            let directory = try LatchPaths.screenshotDirectory(app: app)
            let stamp = uniqueTimestamp()
            let windowComponent = fileComponent(windowName)
            let elementSuffix = options.id.map { "-\(fileComponent($0))" } ?? ""
            let presentationSuffix =
                options.presentation.map {
                    "-frame-\($0.frameColor.rawValue)-\(fileComponent(String($0.padding)))pt"
                } ?? ""
            let url = directory.appendingPathComponent(
                "\(windowComponent)\(elementSuffix)\(presentationSuffix)-\(stamp).png")

            let image = captured.image
            let backingScale = captured.backingScale
            let presentation = options.presentation
            try await Task.detached(priority: .userInitiated) {
                let outputImage =
                    if let presentation {
                        try Self.framedImage(
                            image, presentation: presentation, backingScale: backingScale)
                    } else {
                        image
                    }
                let png = try Self.pngData(from: outputImage)
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true)
                do {
                    try png.write(to: url, options: .atomic)
                } catch {
                    throw LatchError.screenshotFailed(reason: error.localizedDescription)
                }
            }.value

            return LatchScreenshotResult(
                path: url.path,
                engine: engineName,
                note: captureNote
            )
        }

        private struct CapturedBitmap: Sendable {
            let image: CGImage
            let backingScale: CGFloat
        }

        #if os(macOS)
            @MainActor
            private static func captureMacOSImage(
                windowName: String,
                options: LatchScreenshotOptions
            ) async throws -> CapturedBitmap {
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

                let sourceRect: CGRect? =
                    if let elementID = options.id {
                        try topLeftWindowRect(
                            for: elementID, in: window, windowName: windowName)
                    } else {
                        nil
                    }

                let windowID = CGWindowID(window.windowNumber)
                let scale = max(1, window.backingScaleFactor)
                let capturePoints = sourceRect?.size ?? windowFrame.size
                let pixelWidth = max(1, Int((capturePoints.width * scale).rounded()))
                let pixelHeight = max(1, Int((capturePoints.height * scale).rounded()))

                let content: SCShareableContent
                do {
                    content = try await SCShareableContent.currentProcess
                } catch {
                    throw LatchError.screenshotFailed(
                        reason:
                            "Could not query current-process windows: \(error.localizedDescription)"
                    )
                }

                guard let scWindow = content.windows.first(where: { $0.windowID == windowID })
                else {
                    throw LatchError.screenshotFailed(
                        reason:
                            "Window \(windowName) has no on-screen surface for ScreenCaptureKit. "
                            + "Ensure the window is ordered on screen and the display is awake.")
                }

                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let configuration = SCStreamConfiguration()
                configuration.width = pixelWidth
                configuration.height = pixelHeight
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                configuration.scalesToFit = true
                if let sourceRect {
                    configuration.sourceRect = sourceRect
                }

                let image: CGImage
                do {
                    image = try await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: configuration)
                } catch {
                    throw LatchError.screenshotFailed(
                        reason: "ScreenCaptureKit capture failed: \(error.localizedDescription)")
                }

                return CapturedBitmap(image: image, backingScale: scale)
            }
        #elseif canImport(UIKit)
            @MainActor
            private static func captureUIKitImage(
                windowName: String,
                options: LatchScreenshotOptions
            ) throws -> CapturedBitmap {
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
                let windows = LatchUIWindowRegistry.visibleWindowsInScene(of: targetWindow)
                let scale = max(1, targetWindow.latchBackingScale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                format.opaque = false
                let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
                let rendered = renderer.image { _ in
                    for window in windows {
                        window.layoutIfNeeded()
                        let drawRect = targetWindow.convert(window.bounds, from: window)
                        window.drawHierarchy(in: drawRect, afterScreenUpdates: true)
                    }
                }
                guard let baseImage = rendered.cgImage else {
                    throw LatchError.screenshotFailed(reason: "Could not read the window bitmap.")
                }
                let output: CGImage
                if let elementID = options.id {
                    output = try cropUIKitElement(
                        baseImage,
                        bounds: bounds,
                        window: targetWindow,
                        elementID: elementID,
                        windowName: windowName
                    )
                } else {
                    output = baseImage
                }
                return CapturedBitmap(
                    image: output,
                    backingScale: max(1, CGFloat(baseImage.width) / bounds.width)
                )
            }

            @MainActor
            private static func cropUIKitElement(
                _ image: CGImage,
                bounds: CGRect,
                window: UIWindow,
                elementID: String,
                windowName: String
            ) throws -> CGImage {
                let rect: CGRect
                switch LatchCatalog.screenshotFrame(id: elementID, in: window) {
                case .visible(let visibleRect):
                    rect = visibleRect
                case .clipped:
                    throw LatchError.screenshotFailed(
                        reason: "Element \(elementID) is scrolled out of view.")
                case .otherWindow:
                    throw LatchError.screenshotFailed(
                        reason: "Element \(elementID) is mounted in another window.")
                case .needsAccessibility:
                    do {
                        _ = try LatchCatalog.find(id: elementID)
                    } catch let error as LatchCatalog.Error {
                        throw LatchError(error)
                    }
                    throw LatchError.screenshotFailed(
                        reason:
                            "Element \(elementID) has no live view frame in window \(windowName). "
                            + "Attach .latch to a SwiftUI view to crop it."
                    )
                }
                let scaleX = CGFloat(image.width) / bounds.width
                let scaleY = CGFloat(image.height) / bounds.height
                let pixels = CGRect(
                    x: (rect.minX - bounds.minX) * scaleX,
                    y: (rect.minY - bounds.minY) * scaleY,
                    width: rect.width * scaleX,
                    height: rect.height * scaleY
                ).integral.intersection(
                    CGRect(x: 0, y: 0, width: image.width, height: image.height))
                guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1,
                    let cropped = image.cropping(to: pixels)
                else {
                    throw LatchError.screenshotFailed(
                        reason: "Could not crop to element \(elementID).")
                }
                return cropped
            }
        #endif

        nonisolated static func framedImage(
            _ image: CGImage,
            presentation: LatchScreenshotPresentation,
            backingScale: CGFloat
        ) throws -> CGImage {
            let padding = Int((presentation.padding * backingScale).rounded(.up))
            let width = image.width + padding * 2
            let height = image.height + padding * 2
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard
                let context = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else {
                throw LatchError.screenshotFailed(reason: "Could not allocate the framed bitmap.")
            }

            let canvas = CGRect(x: 0, y: 0, width: width, height: height)
            let imageRect = CGRect(x: padding, y: padding, width: image.width, height: image.height)
            let frameRadius = min(28 * backingScale, min(canvas.width, canvas.height) / 2)
            let imageRadius = min(
                16 * backingScale, CGFloat(min(image.width, image.height)) / 4)
            let gray: CGFloat = presentation.frameColor == .white ? 1 : 0

            context.clear(canvas)
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.addPath(
                CGPath(
                    roundedRect: canvas,
                    cornerWidth: frameRadius,
                    cornerHeight: frameRadius,
                    transform: nil))
            context.fillPath()
            context.saveGState()
            context.addPath(
                CGPath(
                    roundedRect: imageRect,
                    cornerWidth: imageRadius,
                    cornerHeight: imageRadius,
                    transform: nil))
            context.clip()
            context.interpolationQuality = .high
            context.draw(image, in: imageRect)
            context.restoreGState()
            guard let framed = context.makeImage() else {
                throw LatchError.screenshotFailed(reason: "Could not render the screenshot frame.")
            }
            return framed
        }

        nonisolated static func pngData(from image: CGImage) throws -> Data {
            try LatchPNG.encode(image)
        }

        @MainActor private static var lastTimestamp = ""
        @MainActor private static var timestampSequence = 0

        @MainActor
        static func uniqueTimestamp() -> String {
            let stamp = safeTimestamp()
            if stamp == lastTimestamp {
                timestampSequence += 1
                return "\(stamp)-\(timestampSequence)"
            }
            lastTimestamp = stamp
            timestampSequence = 0
            return stamp
        }

        nonisolated static func safeTimestamp() -> String {
            ISO8601DateFormatter.string(
                from: Date(),
                timeZone: .current,
                formatOptions: [
                    .withInternetDateTime,
                    .withDashSeparatorInDate,
                    .withColonSeparatorInTime,
                    .withFractionalSeconds,
                ]
            )
            .replacingOccurrences(of: ":", with: "")
        }

        /// One path-safe filename component. Catalog ids use dots; a slash
        /// or colon would escape the screenshot directory.
        nonisolated static func fileComponent(_ value: String) -> String {
            let allowed = Set(
                "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            let mapped = String(value.map { allowed.contains($0) ? $0 : "-" })
            let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
            let clipped = String(trimmed.prefix(80))
            return clipped.isEmpty ? "element" : clipped
        }
    }
#endif
