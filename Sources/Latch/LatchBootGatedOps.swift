#if DEBUG
    /// Wraps host ops so `queryBoot` cannot read ready before the DEBUG
    /// socket is listening, or after it failed.
    @MainActor
    final class LatchBootGatedOps: LatchOpsProviding {
        private let inner: any LatchOpsProviding

        init(inner: any LatchOpsProviding) {
            self.inner = inner
        }

        func queryBoot() async -> String {
            Latch.resolvedBoot(host: await inner.queryBoot())
        }

        func queryWindows() async -> [LatchWindowStatus] {
            await inner.queryWindows()
        }

        func showWindow(_ name: String) async throws {
            try await inner.showWindow(name)
        }

        func hideWindow(_ name: String) async throws {
            try await inner.hideWindow(name)
        }

        func axDump(window: String?, labeled: Bool) async throws -> LatchAXNode {
            try await inner.axDump(window: window, labeled: labeled)
        }

        func axFind(id: String) async throws -> LatchAXNode {
            try await inner.axFind(id: id)
        }

        func axPress(id: String, action: String?) async throws {
            try await inner.axPress(id: id, action: action)
        }

        func axSet(id: String, value: String) async throws {
            try await inner.axSet(id: id, value: value)
        }

        func axCoverage(window: String?) async throws -> LatchCoverageReply {
            try await inner.axCoverage(window: window)
        }

        func axDrag(from: String, to: String) async throws {
            try await inner.axDrag(from: from, to: to)
        }

        func axDrop(text: String, to: String) async throws {
            try await inner.axDrop(text: text, to: to)
        }

        func axDismiss(button: String?) async throws {
            try await inner.axDismiss(button: button)
        }

        func mouseClick(id: String, button: String?) async throws {
            try await inner.mouseClick(id: id, button: button)
        }

        func mouseClickPoint(
            window: String, x: Double, y: Double, button: String?
        ) async throws {
            try await inner.mouseClickPoint(window: window, x: x, y: y, button: button)
        }

        func keyPress(window: String, key: String, modifiers: [String]) async throws {
            try await inner.keyPress(window: window, key: key, modifiers: modifiers)
        }

        func mouseDrag(from: String, to: String) async throws {
            try await inner.mouseDrag(from: from, to: to)
        }

        func mouseDragPoint(
            window: String, x: Double, y: Double,
            toWindow: String?, toX: Double, toY: Double
        ) async throws {
            try await inner.mouseDragPoint(
                window: window, x: x, y: y, toWindow: toWindow, toX: toX, toY: toY)
        }

        func mouseDragSession(from: String, to: String) async throws {
            try await inner.mouseDragSession(from: from, to: to)
        }

        func mouseDragSessionPoint(
            window: String, x: Double, y: Double,
            toWindow: String?, toX: Double, toY: Double
        ) async throws {
            try await inner.mouseDragSessionPoint(
                window: window, x: x, y: y, toWindow: toWindow, toX: toX, toY: toY)
        }

        func screenshot(window: String) async throws -> String {
            try await inner.screenshot(window: window)
        }

        func screenshot(window: String, id: String?) async throws -> String {
            try await inner.screenshot(window: window, id: id)
        }

        func screenshot(window: String, options: LatchScreenshotOptions) async throws -> String {
            try await inner.screenshot(window: window, options: options)
        }

        func screenshotResult(window: String, options: LatchScreenshotOptions) async throws
            -> LatchScreenshotResult
        {
            try await inner.screenshotResult(window: window, options: options)
        }

        func render(id: String, options: LatchRenderOptions) async throws -> LatchRenderResult {
            try await inner.render(id: id, options: options)
        }

        func recordStart(window: String, options: LatchRecordOptions) async throws
            -> LatchRecordStartResult
        {
            try await inner.recordStart(window: window, options: options)
        }

        func recordStop() async throws -> LatchRecordResult {
            try await inner.recordStop()
        }
    }
#endif
