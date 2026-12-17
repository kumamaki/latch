#if DEBUG
    import CoreGraphics
    import Foundation

    #if os(macOS)
        import AppKit
    #elseif canImport(UIKit)
        import UIKit
    #endif

    /// In-process PNG of one of *this* app's windows.
    ///
    /// Uses `cacheDisplay` on macOS (`contentView.superview` so the title bar
    /// and toolbar paint) and `drawHierarchy` on UIKit. Not `screencapture`,
    /// not `CGWindowListCreateImage`. No Screen Recording permission.
    public enum LatchScreenshot {
        /// Reminder returned with every capture so agents learn the
        /// limitation at the point of use, not from a doc they may not read.
        #if os(macOS)
            public static let captureNote =
                "Material layers (Liquid Glass, vibrancy) and Metal-backed content "
                + "may not composite in this capture; verify that UI by eye or via AX."
        #else
            public static let captureNote =
                "Metal-backed content may not composite in this capture; "
                + "verify that UI by eye or via render."
        #endif

        #if os(macOS)
            /// Window frame view when AppKit has attached one; otherwise the
            /// content view. Toolbar is a sibling of content, not a descendant.
            @MainActor
            static func captureRoot(in window: NSWindow) -> NSView? {
                guard let content = window.contentView else { return nil }
                return content.superview ?? content
            }
        #endif

        @MainActor
        public static func capture(windowName: String, app: String) throws -> String {
            try capture(windowName: windowName, options: LatchScreenshotOptions(), app: app)
        }

        /// Full window, or one catalog element cropped out of it.
        @MainActor
        public static func capture(
            windowName: String, elementID: String?, app: String
        ) throws -> String {
            try capture(
                windowName: windowName,
                options: LatchScreenshotOptions(id: elementID),
                app: app)
        }

        @MainActor
        public static func capture(
            windowName: String, options: LatchScreenshotOptions, app: String
        ) throws -> String {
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
            #if os(macOS)
                let png = try captureAppKitPNG(windowName: windowName, options: options)
            #elseif canImport(UIKit)
                let png = try captureUIKitPNG(windowName: windowName, options: options)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Screenshot is unavailable on this platform.")
            #endif
            let directory = try LatchPaths.screenshotDirectory(app: app)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let stamp = safeTimestamp()
            let windowComponent = fileComponent(windowName)
            let elementSuffix = options.id.map { "-\(fileComponent($0))" } ?? ""
            let presentationSuffix =
                options.presentation.map {
                    "-frame-\($0.frameColor.rawValue)-\(fileComponent(String($0.padding)))pt"
                } ?? ""
            let url = directory.appendingPathComponent(
                "\(windowComponent)\(elementSuffix)\(presentationSuffix)-\(stamp).png")
            do {
                try png.write(to: url, options: .atomic)
            } catch {
                throw LatchError.screenshotFailed(reason: error.localizedDescription)
            }
            return url.path
        }

        #if os(macOS)
            @MainActor
            private static func captureAppKitPNG(
                windowName: String,
                options: LatchScreenshotOptions
            ) throws -> Data {
                guard let window = LatchAX.preferredWindow(named: windowName) else {
                    throw LatchError.unknownWindow(name: windowName)
                }
                guard window.isVisible else {
                    throw LatchError.windowNotVisible(name: windowName)
                }
                guard let root = captureRoot(in: window) else {
                    throw LatchError.windowEmpty(name: windowName)
                }
                root.layoutSubtreeIfNeeded()
                let bounds = root.bounds
                guard bounds.width > 1, bounds.height > 1 else {
                    throw LatchError.windowEmpty(name: windowName)
                }
                guard let rep = root.bitmapImageRepForCachingDisplay(in: bounds) else {
                    throw LatchError.screenshotFailed(reason: "Could not allocate bitmap.")
                }
                root.cacheDisplay(in: bounds, to: rep)
                if let presentation = options.presentation {
                    let source: CGImage
                    if let elementID = options.id {
                        source = try elementImage(
                            from: rep, root: root, window: window,
                            elementID: elementID, windowName: windowName)
                    } else if let image = rep.cgImage {
                        source = image
                    } else {
                        throw LatchError.screenshotFailed(
                            reason: "Could not read the window bitmap.")
                    }
                    let framed = try framedImage(
                        source, presentation: presentation,
                        backingScale: CGFloat(rep.pixelsWide) / bounds.width)
                    return try pngData(from: framed)
                } else if let elementID = options.id {
                    return try pngData(
                        from: elementImage(
                            from: rep, root: root, window: window,
                            elementID: elementID, windowName: windowName))
                } else {
                    guard let data = rep.representation(using: .png, properties: [:]) else {
                        throw LatchError.screenshotFailed(reason: "Could not encode PNG.")
                    }
                    return data
                }
            }

            /// Crop the window bitmap to a registered element's frame. `.latch`
            /// and AX frames are in AppKit screen space; the rep is in backing
            /// pixels, and image row 0 is the top of the view.
            @MainActor
            private static func elementImage(
                from rep: NSBitmapImageRep,
                root: NSView,
                window: NSWindow,
                elementID: String,
                windowName: String
            ) throws -> CGImage {
                let frame = try LatchAX.elementFrame(
                    id: elementID, in: window, windowName: windowName)
                guard let image = rep.cgImage else {
                    throw LatchError.screenshotFailed(reason: "Could not read the window bitmap.")
                }
                let bounds = root.bounds
                let inView = root.convert(window.convertFromScreen(frame), from: nil)
                let clipped = inView.intersection(bounds)
                guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
                    throw LatchError.screenshotFailed(
                        reason: "Element \(elementID) is outside window \(windowName).")
                }
                let scaleX = CGFloat(image.width) / bounds.width
                let scaleY = CGFloat(image.height) / bounds.height
                let top =
                    root.isFlipped
                    ? clipped.minY - bounds.minY
                    : bounds.maxY - clipped.maxY
                let pixels = CGRect(
                    x: (clipped.minX - bounds.minX) * scaleX,
                    y: top * scaleY,
                    width: clipped.width * scaleX,
                    height: clipped.height * scaleY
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
        #elseif canImport(UIKit)
            @MainActor
            private static func captureUIKitPNG(
                windowName: String,
                options: LatchScreenshotOptions
            ) throws -> Data {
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
                var output = baseImage
                if let elementID = options.id {
                    output = try cropUIKitElement(
                        baseImage,
                        bounds: bounds,
                        window: targetWindow,
                        elementID: elementID,
                        windowName: windowName
                    )
                }
                if let presentation = options.presentation {
                    output = try framedImage(
                        output,
                        presentation: presentation,
                        backingScale: CGFloat(baseImage.width) / bounds.width
                    )
                }
                return try pngData(from: output)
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

        static func framedImage(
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

        static func pngData(from image: CGImage) throws -> Data {
            try LatchPNG.encode(image)
        }

        static func safeTimestamp() -> String {
            ISO8601DateFormatter.string(
                from: Date(),
                timeZone: .current,
                formatOptions: [
                    .withInternetDateTime,
                    .withDashSeparatorInDate,
                    .withColonSeparatorInTime,
                ]
            )
            .replacingOccurrences(of: ":", with: "")
        }

        /// One path-safe filename component. Catalog ids use dots; a slash
        /// or colon would escape the screenshot directory.
        static func fileComponent(_ value: String) -> String {
            let allowed = Set(
                "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            let mapped = String(value.map { allowed.contains($0) ? $0 : "-" })
            let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
            let clipped = String(trimmed.prefix(80))
            return clipped.isEmpty ? "element" : clipped
        }
    }
#endif
