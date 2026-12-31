import Darwin
import Foundation
import Testing

@testable import Latch

@Suite(.serialized)
struct LatchServerTests {
    @Test("ping round-trip returns ok")
    func ping() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"ping"}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let data = try #require(json["data"] as? [String: Any])
        #expect(data["status"] as? String == "ok")
        #expect(data["boot"] as? String == "ready")
        #expect(data["windows"] as? Int == 1)
        #expect(data["catalog"] as? Int == 3)
        let display = data["display"] as? String
        #expect(display == "awake" || display == "asleep")
        let dumps = await ops.dumpCalls
        #expect(dumps.count == 1)
        #expect(dumps[0].window == nil)
        #expect(dumps[0].labeled)
    }

    @Test("wrong token is unauthenticated")
    func unauthenticated() async throws {
        let (server, socketURL, _) = try await Self.makeServer(ops: FakeLatchOps())
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"nope","command":"ping"}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == false)
        let error = try #require(json["error"] as? [String: Any])
        #expect(error["code"] as? String == "unauthenticated")
    }

    @Test("screenshot returns the path from ops")
    func screenshot() async throws {
        let ops = FakeLatchOps()
        await ops.setScreenshotPath("/tmp/main.png")
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"screenshot","args":{"window":"main"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let data = try #require(json["data"] as? [String: Any])
        #expect(data["path"] as? String == "/tmp/main.png")
        #expect(
            data["note"] as? String
                == "Captured in-process via ScreenCaptureKit (currentProcess) with no Screen Recording permission."
        )
        #expect(await ops.screenshotWindows == ["main"])
        #expect(await ops.screenshotIDs == [nil])
    }

    @Test("screenshot forwards the element id")
    func screenshotElement() async throws {
        let ops = FakeLatchOps()
        await ops.setScreenshotPath("/tmp/note.png")
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"screenshot","args":{"window":"main","id":"note.row"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        #expect(await ops.screenshotWindows == ["main"])
        #expect(await ops.screenshotIDs == ["note.row"])
    }

    @Test("recordStart and recordStop round-trip options, metadata, and state errors")
    func recordRoundTrip() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let startResponse = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"recordStart","args":{"window":"main","id":"editor.title","fps":24,"scale":1,"codec":"hevc"}}"#
        )
        let startJSON = try #require(Self.parse(startResponse))
        #expect(startJSON["ok"] as? Bool == true)
        let startData = try #require(startJSON["data"] as? [String: Any])
        #expect(startData["path"] as? String == "/tmp/main.mp4")
        #expect(startData["fps"] as? Int == 24)
        #expect(startData["codec"] as? String == "hevc")
        let recordedStart = try #require(await ops.lastRecordStart)
        #expect(recordedStart.window == "main")
        #expect(
            recordedStart.options
                == LatchRecordOptions(id: "editor.title", fps: 24, scale: 1, codec: .hevc))

        await ops.setRecordStartError(.recordingInProgress)
        let busyResponse = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"recordStart","args":{"window":"main"}}"#
        )
        let busyError = try #require(Self.parse(busyResponse)?["error"] as? [String: Any])
        #expect(busyError["code"] as? String == "unavailable")

        let stopResponse = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"recordStop"}"#
        )
        let stopJSON = try #require(Self.parse(stopResponse))
        #expect(stopJSON["ok"] as? Bool == true)
        let stopData = try #require(stopJSON["data"] as? [String: Any])
        #expect(stopData["frames"] as? Int == 48)
        #expect(stopData["durationMs"] as? Int == 2000)

        await ops.setRecordStopError(.notRecording)
        let idleResponse = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"recordStop"}"#
        )
        let idleError = try #require(Self.parse(idleResponse)?["error"] as? [String: Any])
        #expect(idleError["code"] as? String == "unavailable")
    }

    @Test("render forwards options and returns render metadata")
    func renderRoundTrip() async throws {
        let ops = FakeLatchOps()
        await ops.setRenderResult(
            LatchRenderResult(
                path: "/tmp/render.png",
                width: 640,
                height: 480,
                scale: 2,
                frames: 3,
                note: LatchRender.renderNote
            )
        )
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"render","args":{"id":"stage.card","scale":2,"sweep":{"scrub":"stage.scrub","from":0,"to":1,"steps":3}}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let data = try #require(json["data"] as? [String: Any])
        #expect(data["path"] as? String == "/tmp/render.png")
        #expect(data["frames"] as? Int == 3)
        let recorded = try #require(await ops.lastRender)
        #expect(recorded.id == "stage.card")
        #expect(recorded.options.scale == 2)
        #expect(recorded.options.sweep?.steps == 3)
    }

    @Test("renderFailed maps to unavailable")
    func renderFailedMapsToUnavailable() async throws {
        let ops = FakeLatchOps()
        await ops.setRenderError(.renderFailed(reason: "empty"))
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"render","args":{"id":"stage.card"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == false)
        let error = try #require(json["error"] as? [String: Any])
        #expect(error["code"] as? String == "unavailable")
    }

    @Test("axPress forwards the named action")
    func axPressNamed() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"axPress","args":{"id":"row.1","action":"start"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let pressed = try #require(await ops.lastPressed)
        #expect(pressed.id == "row.1")
        #expect(pressed.action == "start")
    }

    @Test("mouseClick forwards the button")
    func mouseClickButton() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"mouseClick","args":{"id":"row.1","button":"right"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let clicked = try #require(await ops.lastClicked)
        #expect(clicked.id == "row.1")
        #expect(clicked.button == "right")
    }

    @Test("mouseDrag forwards both ids")
    func mouseDragForwards() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"mouseDrag","args":{"from":"bin.source","to":"bin.dest"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let drag = try #require(await ops.lastDrag)
        #expect(drag.from == "bin.source")
        #expect(drag.to == "bin.dest")
    }

    @Test("mouseDragSession forwards both ids")
    func mouseDragSessionForwards() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"mouseDragSession","args":{"from":"bin.source","to":"bin.dest","allowIntrusiveMouseTakeover":true}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        let drag = try #require(await ops.lastDragSession)
        #expect(drag.from == "bin.source")
        #expect(drag.to == "bin.dest")
    }

    @Test("mouseDragSession without takeover consent is refused before any drag")
    func mouseDragSessionRefusedWithoutConsent() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let idsResponse = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"mouseDragSession","args":{"from":"bin.source","to":"bin.dest"}}"#
        )
        let idsJson = try #require(Self.parse(idsResponse))
        #expect(idsJson["ok"] as? Bool == false)
        let idsError = try #require(idsJson["error"] as? [String: Any])
        #expect(idsError["code"] as? String == "unavailable")
        let idsMessage = try #require(idsError["message"] as? String)
        #expect(idsMessage.contains("axDrag"))
        #expect(idsMessage.contains("mouseDrag"))
        #expect(idsMessage.contains("allowIntrusiveMouseTakeover"))

        let pointResponse = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"mouseDragSessionPoint","args":{"window":"main","x":10,"y":20,"toX":30,"toY":40,"allowIntrusiveMouseTakeover":false}}"#
        )
        let pointJson = try #require(Self.parse(pointResponse))
        #expect(pointJson["ok"] as? Bool == false)
        let pointError = try #require(pointJson["error"] as? [String: Any])
        #expect(pointError["code"] as? String == "unavailable")
        let pointMessage = try #require(pointError["message"] as? String)
        #expect(pointMessage.contains("axDrag"))
        #expect(pointMessage.contains("mouseDrag"))
        #expect(pointMessage.contains("allowIntrusiveMouseTakeover"))

        #expect(await ops.lastDragSession == nil)
        #expect(await ops.lastDragSessionPoint == nil)
    }

    @Test("axDismiss forwards the button title")
    func axDismissNamed() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"axDismiss","args":{"button":"Cancel"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        #expect(await ops.didDismiss)
        #expect(await ops.lastDismissButton == "Cancel")
    }

    @Test("axDismiss with no args forwards a nil button")
    func axDismissDefault() async throws {
        let ops = FakeLatchOps()
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"axDismiss"}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == true)
        #expect(await ops.didDismiss)
        #expect(await ops.lastDismissButton == nil)
    }

    @Test("no system dialog is notFound")
    func noSystemDialogIsNotFound() async throws {
        let ops = FakeLatchOps()
        await ops.setDismissError(LatchError.noSystemDialog)
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request: #"{"token":"\#(token)","command":"axDismiss"}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == false)
        let error = try #require(json["error"] as? [String: Any])
        #expect(error["code"] as? String == "notFound")
        let message = try #require(error["message"] as? String)
        #expect(message.contains("No system dialog to dismiss"))
    }

    @Test("disabled press is unavailable")
    func disabledPressIsUnavailable() async throws {
        let ops = FakeLatchOps()
        await ops.setPressError(LatchError.disabled(id: "composer.save"))
        let (server, socketURL, token) = try await Self.makeServer(ops: ops)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: socketURL)
        }

        let response = try Self.roundTrip(
            socketPath: socketURL.path,
            request:
                #"{"token":"\#(token)","command":"axPress","args":{"id":"composer.save"}}"#
        )
        let json = try #require(Self.parse(response))
        #expect(json["ok"] as? Bool == false)
        let error = try #require(json["error"] as? [String: Any])
        #expect(error["code"] as? String == "unavailable")
        let message = try #require(error["message"] as? String)
        #expect(message.contains("composer.save"))
        #expect(message.contains("disabled"))
    }

    private static func makeServer(
        ops: FakeLatchOps,
        token: String = "test-latch-token"
    ) async throws -> (server: LatchServer, socketURL: URL, token: String) {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        let socketURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("latch-\(suffix).sock")
        let server = LatchServer(
            ops: ops,
            token: LatchToken(value: token),
            socketPath: socketURL
        )
        try await server.start()
        return (server, socketURL, token)
    }

    private static func roundTrip(socketPath: String, request: String) throws -> Data {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXTestError.systemCall(name: "socket", errno: errno)
        }
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathLimit = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < pathLimit else {
            throw POSIXTestError.socketPathTooLong(path: socketPath)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { tuplePointer in
            tuplePointer.withMemoryRebound(to: CChar.self, capacity: pathLimit) { charPointer in
                for index in 0..<pathBytes.count {
                    charPointer[index] = CChar(bitPattern: pathBytes[index])
                }
                charPointer[pathBytes.count] = 0
            }
        }
        let connectResult = withUnsafePointer(to: &addr) { addrPointer -> Int32 in
            addrPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(
                    fd,
                    sockaddrPointer,
                    socklen_t(MemoryLayout<sockaddr_un>.size)
                )
            }
        }
        guard connectResult == 0 else {
            throw POSIXTestError.systemCall(name: "connect", errno: errno)
        }

        var framed = Data(request.utf8)
        framed.append(0x0A)
        framed.withUnsafeBytes { buffer in
            guard var base = buffer.baseAddress else { return }
            var remaining = buffer.count
            while remaining > 0 {
                let written = Darwin.send(fd, base, remaining, 0)
                if written <= 0 { return }
                base = base.advanced(by: written)
                remaining -= written
            }
        }

        var response = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let read = chunk.withUnsafeMutableBufferPointer { pointer -> Int in
                guard let base = pointer.baseAddress else { return 0 }
                return Darwin.recv(fd, base, pointer.count, 0)
            }
            if read <= 0 { break }
            response.append(chunk, count: read)
            if response.last == 0x0A { break }
        }
        return response
    }

    private static func parse(_ data: Data) -> [String: Any]? {
        var trimmed = data
        if trimmed.last == 0x0A { trimmed.removeLast() }
        guard
            let object = try? JSONSerialization.jsonObject(with: trimmed),
            let dict = object as? [String: Any]
        else { return nil }
        return dict
    }
}

actor FakeLatchOps: LatchOpsProviding {
    var screenshotPath = "/tmp/shot.png"
    var screenshotWindows: [String] = []
    var screenshotIDs: [String?] = []
    var lastPressed: (id: String, action: String?)?
    var pressError: LatchError?
    var lastDismissButton: String?
    var lastClicked: (id: String, button: String?)?
    var lastClickedPoint: (window: String, x: Double, y: Double, button: String?)?
    var lastDrag: (from: String, to: String)?
    var lastDragPoint:
        (
            window: String, x: Double, y: Double, toWindow: String?, toX: Double, toY: Double
        )?
    var lastDragSession: (from: String, to: String)?
    var lastDragSessionPoint:
        (
            window: String, x: Double, y: Double, toWindow: String?, toX: Double, toY: Double
        )?
    var didDismiss = false
    var dismissError: LatchError?
    var renderResult = LatchRenderResult(
        path: "/tmp/render.png", width: 100, height: 100, scale: 2, frames: 1,
        note: LatchRender.renderNote)
    var renderError: LatchError?
    var lastRender: (id: String, options: LatchRenderOptions)?
    var lastRecordStart: (window: String, options: LatchRecordOptions)?
    var recordStartError: LatchError?
    var recordStopError: LatchError?
    var recordStopCount = 0
    var dumpCalls: [(window: String?, labeled: Bool)] = []
    var bootState = "ready"
    var windowItems = [
        LatchWindowStatus(name: "main", visible: true, exists: true)
    ]
    var dumpRoot = LatchAXNode(
        id: nil,
        role: "application",
        title: "Notes",
        value: nil,
        enabled: true,
        actions: [],
        frame: .zero,
        children: [
            LatchAXNode(
                id: "window.main", role: "window", title: "Notes", value: nil,
                enabled: true, actions: [], frame: .zero,
                children: [
                    LatchAXNode(
                        id: "editor.title", role: "textfield", title: "Title",
                        value: "", enabled: true, actions: ["set"], frame: .zero,
                        children: []),
                    LatchAXNode(
                        id: "prefs.appearance.dark", role: "checkbox",
                        title: "Dark mode", value: "false", enabled: true,
                        actions: ["set"], frame: .zero, children: []),
                ]
            )
        ]
    )

    func setScreenshotPath(_ path: String) { screenshotPath = path }
    func setBootState(_ state: String) { bootState = state }
    func setWindowItems(_ items: [LatchWindowStatus]) { windowItems = items }
    func setDumpRoot(_ root: LatchAXNode) { dumpRoot = root }
    func setPressError(_ error: LatchError?) { pressError = error }
    func setDismissError(_ error: LatchError?) { dismissError = error }
    func setRenderResult(_ result: LatchRenderResult) { renderResult = result }
    func setRenderError(_ error: LatchError?) { renderError = error }
    func setRecordStartError(_ error: LatchError?) { recordStartError = error }
    func setRecordStopError(_ error: LatchError?) { recordStopError = error }

    func queryBoot() async -> String { bootState }
    func queryWindows() async -> [LatchWindowStatus] { windowItems }
    func showWindow(_ name: String) async throws {}
    func hideWindow(_ name: String) async throws {}
    func axDump(window: String?, labeled: Bool) async throws -> LatchAXNode {
        dumpCalls.append((window, labeled))
        return dumpRoot
    }
    func axFind(id: String) async throws -> LatchAXNode {
        guard let node = dumpRoot.first(id: id) else {
            throw LatchError.elementNotFound(id: id)
        }
        return node
    }
    func axPress(id: String, action: String?) async throws {
        if let pressError { throw pressError }
        lastPressed = (id, action)
    }
    func axSet(id: String, value: String) async throws {
        guard dumpRoot.first(id: id) != nil else {
            throw LatchError.elementNotFound(id: id)
        }
        dumpRoot = dumpRoot.replacing(id: id, value: value)
    }
    func axDismiss(button: String?) async throws {
        if let dismissError { throw dismissError }
        didDismiss = true
        lastDismissButton = button
    }
    func mouseClick(id: String, button: String?) async throws {
        lastClicked = (id, button)
    }
    func mouseClickPoint(
        window: String, x: Double, y: Double, button: String?
    ) async throws {
        lastClickedPoint = (window, x, y, button)
    }
    func mouseDrag(from: String, to: String) async throws {
        lastDrag = (from, to)
    }
    func mouseDragPoint(
        window: String, x: Double, y: Double,
        toWindow: String?, toX: Double, toY: Double
    ) async throws {
        lastDragPoint = (window, x, y, toWindow, toX, toY)
    }
    func mouseDragSession(from: String, to: String) async throws {
        lastDragSession = (from, to)
    }
    func mouseDragSessionPoint(
        window: String, x: Double, y: Double,
        toWindow: String?, toX: Double, toY: Double
    ) async throws {
        lastDragSessionPoint = (window, x, y, toWindow, toX, toY)
    }
    func screenshot(window: String) async throws -> String {
        screenshotWindows.append(window)
        screenshotIDs.append(nil)
        return screenshotPath
    }

    func screenshot(window: String, id: String?) async throws -> String {
        screenshotWindows.append(window)
        screenshotIDs.append(id)
        return screenshotPath
    }

    func render(id: String, options: LatchRenderOptions) async throws -> LatchRenderResult {
        lastRender = (id, options)
        if let renderError { throw renderError }
        return renderResult
    }

    func recordStart(window: String, options: LatchRecordOptions) async throws
        -> LatchRecordStartResult
    {
        if let recordStartError { throw recordStartError }
        lastRecordStart = (window, options)
        return LatchRecordStartResult(
            path: "/tmp/\(window).mp4",
            window: window,
            width: 1280,
            height: 720,
            fps: options.fps,
            scale: options.scale ?? 2,
            codec: options.codec,
            engine: LatchRecorder.engineName,
            note: LatchRecorder.recordNote
        )
    }

    func recordStop() async throws -> LatchRecordResult {
        if let recordStopError { throw recordStopError }
        recordStopCount += 1
        let start = lastRecordStart
        return LatchRecordResult(
            path: "/tmp/\(start?.window ?? "main").mp4",
            window: start?.window ?? "main",
            width: 1280,
            height: 720,
            fps: start?.options.fps ?? LatchRecordOptions.defaultFPS,
            scale: start?.options.scale ?? 2,
            codec: start?.options.codec ?? .h264,
            frames: 48,
            durationMs: 2000,
            engine: LatchRecorder.engineName,
            note: LatchRecorder.recordNote
        )
    }
}

extension LatchAXNode {
    func first(id: String) -> LatchAXNode? {
        if self.id == id { return self }
        for child in children {
            if let found = child.first(id: id) { return found }
        }
        return nil
    }

    func replacing(id: String, value: String) -> LatchAXNode {
        LatchAXNode(
            id: self.id,
            role: role,
            title: title,
            value: self.id == id ? value : self.value,
            enabled: enabled,
            actions: actions,
            frame: frame,
            children: children.map { $0.replacing(id: id, value: value) },
            window: window,
            parent: parent,
            kind: kind,
            choices: choices,
            description: description
        )
    }
}

private enum POSIXTestError: Error, CustomStringConvertible {
    case systemCall(name: String, errno: Int32)
    case socketPathTooLong(path: String)

    var description: String {
        switch self {
        case .systemCall(let name, let code):
            return "POSIX \(name) failed (errno=\(code))"
        case .socketPathTooLong(let path):
            return "Socket path too long for sockaddr_un: \(path)"
        }
    }
}
