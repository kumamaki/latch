import Foundation

#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// A monochrome matte around a screenshot. Padding is measured in points.
public struct LatchScreenshotPresentation: Sendable, Equatable {
    public enum FrameColor: String, Codable, Sendable {
        case black
        case white
    }

    public static let defaultPadding = 32.0
    public static let maximumPadding = 256.0

    public let frameColor: FrameColor
    public let padding: Double

    public init(
        frameColor: FrameColor = .white,
        padding: Double = LatchScreenshotPresentation.defaultPadding
    ) {
        self.frameColor = frameColor
        self.padding = padding
    }

    static func resolved(frame: FrameColor?, padding: Double?) -> Self? {
        guard frame != nil || padding != nil else { return nil }
        return Self(
            frameColor: frame ?? .white,
            padding: padding ?? defaultPadding
        )
    }
}

/// Options for a whole-window screenshot or a registered element crop.
public struct LatchScreenshotOptions: Sendable, Equatable {
    public let id: String?
    public let presentation: LatchScreenshotPresentation?

    public init(id: String? = nil, presentation: LatchScreenshotPresentation? = nil) {
        self.id = id
        self.presentation = presentation
    }
}

/// Metadata returned by `screenshot`.
public struct LatchScreenshotResult: Sendable, Equatable, Encodable {
    public let path: String
    public let engine: String?
    public let note: String

    public init(path: String, engine: String? = nil, note: String) {
        self.path = path
        self.engine = engine
        self.note = note
    }
}

/// Capability the DEBUG Latch socket dispatches against.
///
/// The host app implements this. Kernel verbs live here. Product verbs
/// stay in the app.
public protocol LatchOpsProviding: AnyObject, Sendable {
    func queryBoot() async -> String
    func queryWindows() async -> [LatchWindowStatus]
    func showWindow(_ name: String) async throws
    func hideWindow(_ name: String) async throws
    func axDump(window: String?, labeled: Bool) async throws -> LatchAXNode
    func axFind(id: String) async throws -> LatchAXNode
    func axPress(id: String, action: String?) async throws
    func axSet(id: String, value: String) async throws
    func axCoverage(window: String?) async throws -> LatchCoverageReply
    func axDrag(from: String, to: String) async throws
    func axDrop(text: String, to: String) async throws
    func axDismiss(button: String?) async throws
    func mouseClick(id: String, button: String?) async throws
    func mouseClickPoint(window: String, x: Double, y: Double, button: String?)
        async throws
    func keyPress(window: String, key: String, modifiers: [String]) async throws
    func mouseDrag(from: String, to: String) async throws
    func mouseDragPoint(
        window: String, x: Double, y: Double,
        toWindow: String?, toX: Double, toY: Double
    ) async throws
    func mouseDragSession(from: String, to: String) async throws
    func mouseDragSessionPoint(
        window: String, x: Double, y: Double,
        toWindow: String?, toX: Double, toY: Double
    ) async throws
    func screenshot(window: String) async throws -> String
    func screenshot(window: String, id: String?) async throws -> String
    func screenshot(window: String, options: LatchScreenshotOptions) async throws -> String
    func screenshotResult(window: String, options: LatchScreenshotOptions) async throws
        -> LatchScreenshotResult
    func render(id: String, options: LatchRenderOptions) async throws -> LatchRenderResult
    func recordStart(window: String, options: LatchRecordOptions) async throws
        -> LatchRecordStartResult
    func recordStop() async throws -> LatchRecordResult
}

extension LatchOpsProviding {
    /// Older custom ops providers cannot post key events. Providers opt in
    /// by implementing this verb.
    public func keyPress(window: String, key: String, modifiers: [String]) async throws {
        throw LatchError.actionUnavailable(id: window, action: "keyPress")
    }

    /// Older custom ops providers cannot measure coverage. Providers opt in
    /// by implementing this verb.
    public func axCoverage(window: String?) async throws -> LatchCoverageReply {
        throw LatchError.actionUnavailable(id: window ?? "app", action: "coverage")
    }

    /// Older custom ops providers have no catalog drag. Providers opt in
    /// by implementing this verb.
    public func axDrag(from: String, to: String) async throws {
        throw LatchError.actionUnavailable(id: from, action: "drag")
    }

    /// Older custom ops providers cannot take outside text. Providers opt
    /// in by implementing this verb.
    public func axDrop(text: String, to: String) async throws {
        throw LatchError.actionUnavailable(id: to, action: "drop")
    }

    /// Older custom ops providers can keep supporting whole-window captures.
    /// Providers opt into element screenshots by implementing this overload.
    public func screenshot(window: String, id: String?) async throws -> String {
        guard let id else { return try await screenshot(window: window) }
        throw LatchError.actionUnavailable(id: id, action: "element screenshot")
    }

    /// Existing providers inherit plain screenshot behavior. They can opt
    /// into framed output by implementing this overload.
    public func screenshot(window: String, options: LatchScreenshotOptions) async throws
        -> String
    {
        guard options.presentation == nil else {
            throw LatchError.actionUnavailable(
                id: options.id ?? window, action: "framed screenshot")
        }
        return try await screenshot(window: window, id: options.id)
    }

    /// Existing providers inherit `screenshot(window:options:)` and emit no engine field.
    public func screenshotResult(window: String, options: LatchScreenshotOptions) async throws
        -> LatchScreenshotResult
    {
        let path = try await screenshot(window: window, options: options)
        #if DEBUG
            return LatchScreenshotResult(path: path, note: LatchScreenshot.captureNote)
        #else
            return LatchScreenshotResult(path: path, note: "")
        #endif
    }

    /// Older custom ops providers cannot render subtrees offscreen. Providers
    /// opt in by implementing this verb.
    public func render(id: String, options: LatchRenderOptions) async throws -> LatchRenderResult {
        throw LatchError.actionUnavailable(id: id, action: "render")
    }

    /// Older custom ops providers cannot record video. Providers opt in by
    /// implementing `recordStart` and `recordStop`.
    public func recordStart(window: String, options: LatchRecordOptions) async throws
        -> LatchRecordStartResult
    {
        throw LatchError.actionUnavailable(id: window, action: "recordStart")
    }

    public func recordStop() async throws -> LatchRecordResult {
        throw LatchError.actionUnavailable(id: "app", action: "recordStop")
    }
}

/// Default ops: catalog drive, unlabeled AX dump, screenshot.
/// Window show/hide and boot state stay with the host unless it
/// overrides them.
#if DEBUG
    @MainActor
    public final class LatchDefaultOps: LatchOpsProviding {
        private let boot: @MainActor () -> String
        private let windows: @MainActor () -> [LatchWindowStatus]
        private let show: @MainActor (String) throws -> Void
        private let hide: @MainActor (String) throws -> Void
        private let appName: String

        public init(
            appName: String,
            boot: @escaping @MainActor () -> String = { "ready" },
            windows: @escaping @MainActor () -> [LatchWindowStatus] = {
                LatchDefaultOps.liveWindows()
            },
            show: @escaping @MainActor (String) throws -> Void = { name in
                try LatchDefaultOps.orderFront(name)
            },
            hide: @escaping @MainActor (String) throws -> Void = { name in
                try LatchDefaultOps.orderOut(name)
            }
        ) {
            self.appName = appName
            self.boot = boot
            self.windows = windows
            self.show = show
            self.hide = hide
        }

        public func queryBoot() async -> String {
            boot()
        }

        public func queryWindows() async -> [LatchWindowStatus] {
            windows()
        }

        public func showWindow(_ name: String) async throws {
            try show(name)
        }

        public func hideWindow(_ name: String) async throws {
            try hide(name)
        }

        public func axDump(window: String?, labeled: Bool) async throws -> LatchAXNode {
            if labeled {
                return LatchCatalogDump.tree(window: window, title: appName)
            }
            #if os(macOS)
                return try LatchAX.dump(windowName: window, labeledOnly: false)
            #else
                throw LatchError.opsUnavailable(
                    reason:
                        "Unlabeled AX probing is only available on macOS; use ax dump --labeled or catalog."
                )
            #endif
        }

        public func axFind(id: String) async throws -> LatchAXNode {
            do {
                return try LatchCatalogDump.node(id: id)
            } catch let error as LatchCatalog.Error {
                throw LatchError(error)
            }
        }

        public func axPress(id: String, action: String?) async throws {
            do {
                try LatchCatalog.press(id: id, action: action)
            } catch let error as LatchCatalog.Error {
                throw LatchError(error)
            }
        }

        public func axSet(id: String, value: String) async throws {
            do {
                try LatchCatalog.set(id: id, value: value)
            } catch let error as LatchCatalog.Error {
                throw LatchError(error)
            }
        }

        public func axCoverage(window: String?) async throws -> LatchCoverageReply {
            #if os(macOS)
                try LatchCoverage.report(window: window)
            #else
                throw LatchError.opsUnavailable(
                    reason: "AX coverage probing is only available on macOS."
                )
            #endif
        }

        public func axDrag(from: String, to: String) async throws {
            do {
                try LatchCatalog.drag(from: from, to: to)
            } catch let error as LatchCatalog.Error {
                throw LatchError(error)
            }
        }

        public func axDrop(text: String, to: String) async throws {
            do {
                try LatchCatalog.drop(text: text, to: to)
            } catch let error as LatchCatalog.Error {
                throw LatchError(error)
            }
        }

        public func axDismiss(button: String?) async throws {
            #if os(macOS)
                try LatchAX.dismiss(button: button)
            #else
                throw LatchError.opsUnavailable(
                    reason: "System dialog dismissal is only available on macOS."
                )
            #endif
        }

        public func mouseClick(id: String, button: String?) async throws {
            #if os(macOS)
                try LatchAX.click(id: id, button: button)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Pointer click synthesis is only available on macOS; use ax press."
                )
            #endif
        }

        public func mouseClickPoint(
            window: String, x: Double, y: Double, button: String?
        ) async throws {
            #if os(macOS)
                try LatchAX.clickPoint(window: window, x: x, y: y, button: button)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Pointer click synthesis is only available on macOS; use ax press."
                )
            #endif
        }

        public func keyPress(window: String, key: String, modifiers: [String]) async throws {
            #if os(macOS)
                try LatchAX.keyPress(window: window, key: key, modifiers: modifiers)
            #else
                throw LatchError.opsUnavailable(
                    reason:
                        "Keyboard event synthesis is only available on macOS; use ax press or ax set."
                )
            #endif
        }

        public func mouseDrag(from: String, to: String) async throws {
            #if os(macOS)
                try LatchAX.drag(from: from, to: to)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Pointer drag synthesis is only available on macOS; use ax drag."
                )
            #endif
        }

        public func mouseDragPoint(
            window: String, x: Double, y: Double,
            toWindow: String?, toX: Double, toY: Double
        ) async throws {
            #if os(macOS)
                try LatchAX.dragPoint(
                    window: window, x: x, y: y, toWindow: toWindow, toX: toX, toY: toY)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Pointer drag synthesis is only available on macOS; use ax drag."
                )
            #endif
        }

        public func mouseDragSession(from: String, to: String) async throws {
            #if os(macOS)
                try LatchAX.mouseDragSession(from: from, to: to)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Pointer drag sessions are only available on macOS."
                )
            #endif
        }

        public func mouseDragSessionPoint(
            window: String, x: Double, y: Double,
            toWindow: String?, toX: Double, toY: Double
        ) async throws {
            #if os(macOS)
                try LatchAX.mouseDragSessionPoint(
                    window: window, x: x, y: y, toWindow: toWindow, toX: toX, toY: toY)
            #else
                throw LatchError.opsUnavailable(
                    reason: "Pointer drag sessions are only available on macOS."
                )
            #endif
        }

        public func screenshot(window: String) async throws -> String {
            try await LatchScreenshot.capture(windowName: window, app: appName)
        }

        public func screenshot(window: String, id: String?) async throws -> String {
            try await LatchScreenshot.capture(windowName: window, elementID: id, app: appName)
        }

        public func screenshot(window: String, options: LatchScreenshotOptions) async throws
            -> String
        {
            try await LatchScreenshot.capture(windowName: window, options: options, app: appName)
        }

        public func screenshotResult(window: String, options: LatchScreenshotOptions) async throws
            -> LatchScreenshotResult
        {
            try await LatchScreenshot.captureResult(
                windowName: window, options: options, app: appName)
        }

        public func render(id: String, options: LatchRenderOptions) async throws
            -> LatchRenderResult
        {
            try await LatchRender.capture(id: id, options: options, app: appName)
        }

        public func recordStart(window: String, options: LatchRecordOptions) async throws
            -> LatchRecordStartResult
        {
            try await LatchRecorder.start(windowName: window, options: options, app: appName)
        }

        public func recordStop() async throws -> LatchRecordResult {
            try await LatchRecorder.stop()
        }

        public static func liveWindows() -> [LatchWindowStatus] {
            LatchCatalog.syncWindows()
            let nodes = LatchCatalog.snapshot()
            var catalogNodes: [String: Int] = [:]
            for node in nodes where node.role != "window" {
                guard let window = node.window else { continue }
                catalogNodes[window, default: 0] += 1
            }
            var rows: [LatchWindowStatus] = []
            #if os(macOS)
                for node in nodes where node.role == "window" {
                    let logical = node.window ?? String(node.id.dropFirst("window.".count))
                    let matches = NSApplication.shared.windows.filter {
                        LatchAX.windowMatches($0, name: logical)
                    }
                    let count = catalogNodes[logical] ?? 0
                    if matches.isEmpty {
                        rows.append(
                            LatchWindowStatus(
                                name: logical, visible: false, exists: false, catalogNodes: count)
                        )
                        continue
                    }
                    for window in matches.sorted(by: { $0.windowNumber < $1.windowNumber }) {
                        rows.append(
                            windowStatus(
                                name: listedName(of: window, among: matches, logical: logical),
                                window: window,
                                catalogNodes: count
                            )
                        )
                    }
                }
            #elseif canImport(UIKit)
                let allWindows = LatchUIWindowRegistry.allWindows()
                for node in nodes where node.role == "window" {
                    let logical = node.window ?? String(node.id.dropFirst("window.".count))
                    let matches = allWindows.filter {
                        LatchUIWindowRegistry.windowMatches($0, name: logical)
                    }
                    let count = catalogNodes[logical] ?? 0
                    if matches.isEmpty {
                        rows.append(
                            LatchWindowStatus(
                                name: logical, visible: false, exists: false, catalogNodes: count)
                        )
                        continue
                    }
                    let visible = matches.contains(where: \.latchIsVisible)
                    rows.append(
                        LatchWindowStatus(
                            name: logical,
                            visible: visible,
                            exists: true,
                            catalogNodes: count
                        )
                    )
                }
            #endif
            return rows
        }

        #if os(macOS)
            /// One instance keeps the short name (`main`). Further instances
            /// keep the SwiftUI suffix so a drive can target each one.
            private static func listedName(
                of window: NSWindow,
                among matches: [NSWindow],
                logical: String
            ) -> String {
                guard matches.count > 1 else { return logical }
                guard let instance = LatchAX.instanceName(of: window) else { return logical }
                let same = matches.filter { LatchAX.instanceName(of: $0) == instance }
                guard same.count > 1 else { return instance }
                let earliest = matches.min { $0.windowNumber < $1.windowNumber }
                if window === earliest { return logical }
                return "\(logical)-\(window.windowNumber)"
            }

            /// `visible` is `NSWindow.isVisible`. Miniaturized and ordered-out
            /// windows are false. `exists` is this AppKit window still in
            /// `NSApp.windows`. `catalogNodes` counts snapshot rows whose
            /// `window` matches the logical name, excluding the window chrome row.
            private static func windowStatus(
                name: String,
                window: NSWindow,
                catalogNodes: Int
            ) -> LatchWindowStatus {
                LatchWindowStatus(
                    name: name,
                    visible: window.isVisible,
                    exists: true,
                    catalogNodes: catalogNodes
                )
            }
        #endif

        public static func orderFront(_ name: String) throws {
            #if os(macOS)
                guard let window = LatchAX.preferredWindow(named: name) else {
                    throw LatchError.unknownWindow(name: name)
                }
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
                if !window.isVisible {
                    window.orderFrontRegardless()
                }
                guard window.isVisible else {
                    throw LatchError.windowNotVisible(name: name)
                }
            #elseif canImport(UIKit)
                guard let window = LatchUIWindowRegistry.preferredWindow(named: name) else {
                    throw LatchError.unknownWindow(name: name)
                }
                window.isHidden = false
                window.makeKeyAndVisible()
                guard window.latchIsVisible else {
                    throw LatchError.windowNotVisible(name: name)
                }
            #endif
        }

        public static func orderOut(_ name: String) throws {
            #if os(macOS)
                guard let window = LatchAX.preferredWindow(named: name) else {
                    throw LatchError.unknownWindow(name: name)
                }
                window.orderOut(nil)
            #elseif canImport(UIKit)
                guard let window = LatchUIWindowRegistry.preferredWindow(named: name) else {
                    throw LatchError.unknownWindow(name: name)
                }
                window.isHidden = true
            #endif
        }
    }
#endif
