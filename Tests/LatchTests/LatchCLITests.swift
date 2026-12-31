import Darwin
import Foundation
import Testing
import os

@testable import Latch

@Suite(.serialized)
struct LatchCLITests {

    @Test("Notes wrapper execs the kernel client")
    func notesWrapperExecsKernel() throws {
        let result = try runCLI(
            path: Self.notesWrapperPath,
            arguments: ["--help"],
            environment: ["LATCH_APP": nil]
        )
        #expect(result.status == 64)
        #expect(result.stderr.contains("latch [--app slug] [--ios] <command> [args]"))
        #expect(result.stderr.contains("catalog [window]"))
        #expect(result.stderr.contains("ax dismiss [button]"))
        #expect(!result.stderr.contains("drag-session"))
    }

    @Test("mouse drag-session requires --allow-intrusive-mouse-takeover")
    func dragSessionGate() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }

        try withExtendedLifetime(ops) {
            let refused = try runCLI(
                arguments: ["--app", app, "mouse", "drag-session", "bin.source", "bin.dest"])
            #expect(refused.status == 64)
            #expect(refused.stderr.contains("--allow-intrusive-mouse-takeover"))

            let refusedPoint = try runCLI(
                arguments: [
                    "--app", app, "mouse", "drag-session-point", "main", "10", "20", "30", "40",
                ])
            #expect(refusedPoint.status == 64)
            #expect(refusedPoint.stderr.contains("--allow-intrusive-mouse-takeover"))
        }
        #expect(await ops.lastDragSession == nil)
        #expect(await ops.lastDragSessionPoint == nil)

        try withExtendedLifetime(ops) {
            let allowed = try runCLI(
                arguments: [
                    "--app", app, "mouse", "drag-session", "bin.source", "bin.dest",
                    "--allow-intrusive-mouse-takeover",
                ])
            #expect(allowed.status == 0)

            let allowedPoint = try runCLI(
                arguments: [
                    "--app", app, "mouse", "drag-session-point",
                    "--allow-intrusive-mouse-takeover", "main", "10", "20", "30", "40",
                ])
            #expect(allowedPoint.status == 0)
        }
        let drag = try #require(await ops.lastDragSession)
        #expect(drag.from == "bin.source")
        #expect(drag.to == "bin.dest")
        let point = try #require(await ops.lastDragSessionPoint)
        #expect(point.window == "main")
        #expect(point.toX == 30)
        #expect(point.toY == 40)
    }

    @Test("missing slug fails loud")
    func missingSlugFails() throws {
        let result = try runCLI(
            arguments: ["ping"],
            environment: ["LATCH_APP": nil],
            directory: FileManager.default.temporaryDirectory
        )
        #expect(result.status == 1)
        #expect(result.stderr.contains(".latch.json"))
        #expect(result.stderr.contains("--app"))
    }

    @Test("invalid latch json fails before a parent file")
    func invalidSlugFileFailsLoud() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(#"{"app":"parent"}"#.utf8).write(
            to: root.appendingPathComponent(".latch.json"))
        let child = root.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: child.appendingPathComponent(".latch.json"))

        let result = try runCLI(
            arguments: ["ping"],
            environment: ["LATCH_APP": nil],
            directory: child
        )
        #expect(result.status == 1)
        #expect(result.stderr.contains("not valid JSON"))
        #expect(!result.stderr.contains("parent-dev"))
    }

    @Test("missing app key in latch json fails loud")
    func missingAppKeyFailsLoud() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(#"{"slug":"notes"}"#.utf8).write(
            to: directory.appendingPathComponent(".latch.json"))

        let result = try runCLI(
            arguments: ["ping"],
            environment: ["LATCH_APP": nil],
            directory: directory
        )
        #expect(result.status == 1)
        #expect(result.stderr.contains("missing a non-empty app string"))
    }

    @Test("doctor with a bad slug names the missing token and socket")
    func doctorBadSlug() throws {
        let app = uniqueApp()
        let result = try runCLI(arguments: ["--app", app, "doctor"])
        #expect(result.status == 1)
        #expect(result.stdout.contains("slug: \(app)"))
        #expect(result.stdout.contains("slug_from: --app"))
        #expect(result.stdout.contains("token_exists: false"))
        #expect(result.stdout.contains("socket_listening: false"))
        #expect(result.stdout.contains("next: token missing"))
        #expect(result.stdout.contains("\(app)-dev/latch.token"))
        #expect(result.stdout.contains("\(app)-dev/latch.sock"))

        let iosResult = try runCLI(arguments: ["--app", app, "--ios", "doctor"])
        #expect(iosResult.status == 1)
        #expect(iosResult.stdout.contains("\(app)-ios-dev/latch.token"))
        #expect(iosResult.stdout.contains("\(app)-ios-dev/latch.sock"))
    }

    @Test("ping health, doctor, ids, and wait value use the slug file")
    func dailyLoopAgainstLiveSocket() async throws {
        let app = uniqueApp()
        let directory = try makeTempDirectory()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
            try? FileManager.default.removeItem(at: directory)
        }
        try Data("{\"app\":\"\(app)\"}".utf8).write(
            to: directory.appendingPathComponent(".latch.json"))

        try withExtendedLifetime(ops) {
            let ping = try runCLI(
                arguments: ["ping"],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(ping.status == 0)
            let pingJSON = try #require(parseJSON(ping.stdout))
            #expect(pingJSON["status"] as? String == "ok")
            #expect(pingJSON["boot"] as? String == "ready")
            #expect(pingJSON["windows"] as? Int == 1)
            #expect(pingJSON["catalog"] as? Int == 3)
            let display = pingJSON["display"] as? String
            #expect(display == "awake" || display == "asleep")

            let doctor = try runCLI(
                arguments: ["doctor"],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(doctor.status == 0)
            #expect(doctor.stdout.contains("slug: \(app)"))
            #expect(doctor.stdout.contains("slug_from: .latch.json"))
            #expect(doctor.stdout.contains("boot: ready"))
            #expect(doctor.stdout.contains("windows: 1"))
            #expect(doctor.stdout.contains("catalog: 3"))
            #expect(
                doctor.stdout.contains("display: awake")
                    || doctor.stdout.contains("display: asleep")
            )
            #expect(doctor.stdout.contains("next: ok"))

            let ids = try runCLI(
                arguments: ["ids"],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(ids.status == 0)
            #expect(ids.stdout.contains("| Id | Surface |"))
            #expect(ids.stdout.contains("`window.main`"))
            #expect(ids.stdout.contains("`editor.title`"))
            #expect(ids.stdout.contains("`prefs.appearance.dark`"))

            let before = try runCLI(
                arguments: [
                    "wait", "ax", "prefs.appearance.dark", "--value", "true", "--timeout", "1",
                ],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(before.status == 1)
            #expect(before.stderr.contains("timeout"))

            let set = try runCLI(
                arguments: ["ax", "set", "prefs.appearance.dark", "true"],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(set.status == 0)

            let wait = try runCLI(
                arguments: ["wait", "ax", "prefs.appearance.dark", "--value", "true"],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(wait.status == 0)
            #expect(wait.stdout.contains("ready: ax prefs.appearance.dark value=true"))

            let dismiss = try runCLI(
                arguments: ["ax", "dismiss", "Cancel"],
                environment: ["LATCH_APP": nil],
                directory: directory
            )
            #expect(dismiss.status == 0)
        }
        #expect(await ops.didDismiss)
        #expect(await ops.lastDismissButton == "Cancel")
    }

    @Test("wait ax timeout names a visible empty window")
    func waitAxTimeoutDiagnosesEmptyWindow() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }
        await ops.setWindowItems([
            LatchWindowStatus(
                name: "onboarding", visible: true, exists: true, catalogNodes: 0)
        ])
        let result = try runCLI(
            arguments: [
                "--app", app, "wait", "ax", "intro.continue", "--timeout", "2",
            ]
        )
        #expect(result.status == 1)
        #expect(result.stderr.contains("timeout: ax intro.continue"))
        #expect(result.stderr.contains("diagnostic: onboarding ✓ 0 nodes"))
    }

    @Test("ax find --history reaches the server and a plain find does not ask for it")
    func axFindHistoryFlag() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }
        try withExtendedLifetime(ops) {
            let plain = try runCLI(arguments: ["--app", app, "ax", "find", "editor.title"])
            #expect(plain.status == 0)
            #expect(!plain.stdout.contains("\"history\""))

            let flagged = try runCLI(
                arguments: ["--app", app, "ax", "find", "--history", "editor.title"])
            #expect(flagged.status == 1)
            #expect(flagged.stderr.contains("unavailable"))
            #expect(flagged.stderr.contains("no recorded history"))
        }
    }

    @Test("wait window --hidden needs an existing hidden row")
    func waitWindowHiddenRequiresExists() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }

        await ops.setWindowItems([
            LatchWindowStatus(name: "main", visible: false, exists: true)
        ])
        let hidden = try runCLI(
            arguments: ["--app", app, "wait", "window", "main", "--hidden", "--timeout", "2"]
        )
        #expect(hidden.status == 0)
        #expect(hidden.stdout.contains("ready: window main hidden"))

        await ops.setWindowItems([
            LatchWindowStatus(name: "main", visible: true, exists: true)
        ])
        let visible = try runCLI(
            arguments: ["--app", app, "wait", "window", "main", "--timeout", "2"]
        )
        #expect(visible.status == 0)
        #expect(visible.stdout.contains("ready: window main visible"))

        await ops.setWindowItems([
            LatchWindowStatus(name: "main", visible: false, exists: false)
        ])
        let gone = try runCLI(
            arguments: ["--app", app, "wait", "window", "main", "--hidden", "--timeout", "1"]
        )
        #expect(gone.status == 1)
        #expect(gone.stderr.contains("timeout"))

        await ops.setWindowItems([])
        let missing = try runCLI(
            arguments: ["--app", app, "wait", "window", "main", "--hidden", "--timeout", "1"]
        )
        #expect(missing.status == 1)
        #expect(missing.stderr.contains("timeout"))
    }

    @Test("catalog flatten copies parent")
    func catalogFlattenCopiesParent() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }
        await ops.setDumpRoot(
            LatchAXNode(
                id: nil,
                role: "application",
                title: "Notes",
                value: nil,
                enabled: true,
                actions: [],
                frame: .zero,
                children: [
                    LatchAXNode(
                        id: "window.main", role: "window", title: "Notes",
                        value: nil, enabled: true, actions: [], frame: .zero,
                        children: [
                            LatchAXNode(
                                id: "sheet.compose", role: "sheet",
                                title: "New note", value: nil, enabled: true,
                                actions: [], frame: .zero,
                                children: [
                                    LatchAXNode(
                                        id: "composer.title",
                                        role: "textfield",
                                        title: "Title",
                                        value: "Draft",
                                        enabled: true,
                                        actions: ["set"],
                                        frame: .zero,
                                        children: [],
                                        window: "main",
                                        parent: "sheet.compose"
                                    )
                                ],
                                window: "main"
                            )
                        ],
                        window: "main"
                    )
                ]
            )
        )
        let result = try runCLI(arguments: ["--app", app, "catalog"])
        #expect(result.status == 0)
        #expect(result.stdout.contains("composer.title"))
        #expect(result.stdout.contains("\"parent\": \"sheet.compose\""))
    }

    @Test("flag app wins over latch json")
    func flagWinsOverSlugFile() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(#"{"app":"from-file"}"#.utf8).write(
            to: directory.appendingPathComponent(".latch.json"))
        let result = try runCLI(
            arguments: ["--app", "from-flag", "doctor"],
            environment: ["LATCH_APP": "from-env"],
            directory: directory
        )
        #expect(result.status == 1)
        #expect(result.stdout.contains("slug: from-flag"))
        #expect(result.stdout.contains("slug_from: --app"))
    }

    @Test("LATCH_APP wins over latch json")
    func envWinsOverSlugFile() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(#"{"app":"from-file"}"#.utf8).write(
            to: directory.appendingPathComponent(".latch.json"))
        let result = try runCLI(
            arguments: ["doctor"],
            environment: ["LATCH_APP": "from-env"],
            directory: directory
        )
        #expect(result.status == 1)
        #expect(result.stdout.contains("slug: from-env"))
        #expect(result.stdout.contains("slug_from: LATCH_APP"))
    }

    @Test("render CLI forwards sweep and validates paired flags")
    func renderCLI() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }
        await ops.setRenderResult(
            LatchRenderResult(
                path: "/tmp/cli-render.png",
                width: 400,
                height: 200,
                scale: 2,
                frames: 4,
                note: LatchRender.renderNote
            )
        )

        let ok = try runCLI(arguments: [
            "--app", app, "render", "showroom.specimen",
            "--scale", "2", "--frame", "white", "--padding", "16",
            "--sweep", "0.2", "0.8", "4", "--scrub", "showroom.scrub",
        ])
        #expect(ok.status == 0)
        let json = try #require(parseJSON(ok.stdout))
        #expect(json["path"] as? String == "/tmp/cli-render.png")
        let recorded = try #require(await ops.lastRender)
        #expect(recorded.id == "showroom.specimen")
        #expect(recorded.options.scale == 2)
        #expect(recorded.options.presentation?.frameColor == .white)
        #expect(recorded.options.presentation?.padding == 16)
        #expect(recorded.options.sweep?.steps == 4)

        let missingScrub = try runCLI(arguments: [
            "--app", app, "render", "showroom.specimen", "--sweep", "0", "1", "4",
        ])
        #expect(missingScrub.status == 64)
        #expect(missingScrub.stderr.contains("--sweep and --scrub"))

        let badSteps = try runCLI(arguments: [
            "--app", app, "render", "showroom.specimen",
            "--sweep", "0", "1", "1", "--scrub", "showroom.scrub",
        ])
        #expect(badSteps.status == 64)
    }

    @Test("round_trip times out cleanly when the socket accepts but never replies")
    @MainActor
    func roundTripHonorsSocketTimeout() throws {
        let app = uniqueApp()
        let dataDirectory = try LatchPaths.directory(app: app)
        try FileManager.default.createDirectory(
            at: dataDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dataDirectory) }

        let tokenURL = try LatchPaths.tokenFile(app: app)
        _ = try LatchToken.loadOrGenerate(at: tokenURL)
        let socketURL = try LatchPaths.socket(app: app)

        let unix = UnixSocketServer()
        let listenFD = try unix.createListenSocket(at: socketURL.path)
        let acceptedFDs = OSAllocatedUnfairLock<[Int32]>(initialState: [])
        let acceptQueue = DispatchQueue(label: "latch.test.silent-socket")
        let source = unix.runAcceptLoop(
            fd: listenFD,
            queue: acceptQueue,
            socketPath: socketURL.path,
            onAccept: { clientFD in
                acceptedFDs.withLock { $0.append(clientFD) }
            },
            onFatalAcceptError: { _ in }
        )
        defer {
            source.cancel()
            acceptQueue.sync {
                acceptedFDs.withLock { fds in
                    for fd in fds { Darwin.close(fd) }
                    fds.removeAll()
                }
            }
        }

        let start = Date()
        let result = try runCLI(
            arguments: ["--app", app, "ping"],
            environment: ["LATCH_SOCKET_TIMEOUT": "1"]
        )
        let elapsed = Date().timeIntervalSince(start)
        #expect(result.status == 1)
        #expect(result.stderr.contains("ipc: no response"))
        #expect(elapsed < 5)
    }

    @Test("record start, stop, timed duration, and validation errors")
    func recordCLI() async throws {
        let app = uniqueApp()
        let (server, ops, dataDirectory) = try await startServer(app: app)
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dataDirectory)
        }

        try withExtendedLifetime(ops) {
            let started = try runCLI(
                arguments: [
                    "--app", app, "record", "start", "main", "editor.title",
                    "--fps", "15", "--scale", "1", "--codec", "hevc",
                ]
            )
            #expect(started.status == 0)
            let startJSON = try #require(parseJSON(started.stdout))
            #expect(startJSON["fps"] as? Int == 15)
            #expect(startJSON["codec"] as? String == "hevc")

            let stopped = try runCLI(arguments: ["--app", app, "record", "stop"])
            #expect(stopped.status == 0)
            let stopJSON = try #require(parseJSON(stopped.stdout))
            #expect(stopJSON["frames"] as? Int == 48)

            let timed = try runCLI(
                arguments: ["--app", app, "record", "main", "--duration", "0.05", "--fps", "20"]
            )
            #expect(timed.status == 0)
            let timedJSON = try #require(parseJSON(timed.stdout))
            #expect(timedJSON["path"] as? String == "/tmp/main.mp4")
            #expect(timedJSON["fps"] as? Int == 20)

            for invalidArgs in [
                ["--app", app, "record", "main"],
                ["--app", app, "record", "start", "main", "--fps", "0"],
                ["--app", app, "record", "start", "main", "--fps", "61"],
                ["--app", app, "record", "start", "main", "--scale", "0.1"],
                ["--app", app, "record", "start", "main", "--codec", "vp9"],
                ["--app", app, "record", "main", "--duration", "0"],
                ["--app", app, "record", "start", "main", "--duration", "1"],
            ] {
                let bad = try runCLI(arguments: invalidArgs)
                #expect(bad.status == 64)
            }
        }
        #expect(await ops.recordStopCount == 2)
    }

    private func uniqueApp() -> String {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        return "latch-cli-\(suffix)"
    }

    @MainActor
    private func startServer(app: String) async throws -> (
        LatchServer, FakeLatchOps, URL
    ) {
        let dataDirectory = try LatchPaths.directory(app: app)
        try FileManager.default.createDirectory(
            at: dataDirectory, withIntermediateDirectories: true)
        let tokenURL = try LatchPaths.tokenFile(app: app)
        let token = try LatchToken.loadOrGenerate(at: tokenURL)
        let socketURL = try LatchPaths.socket(app: app)
        let ops = FakeLatchOps()
        let server = LatchServer(
            ops: ops,
            token: token,
            socketPath: socketURL
        )
        try await server.start()
        return (server, ops, dataDirectory)
    }

    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("latch-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func parseJSON(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data),
            let dict = object as? [String: Any]
        else { return nil }
        return dict
    }

    private func runCLI(
        path: String = LatchCLITests.cliPath,
        arguments: [String],
        environment: [String: String?] = [:],
        directory: URL? = nil
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [path] + arguments
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        for (key, value) in environment {
            if let value {
                env[key] = value
            } else {
                env.removeValue(forKey: key)
            }
        }
        process.environment = env
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
                ?? "",
            String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
                ?? ""
        )
    }

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let cliPath =
        repositoryRoot
        .appendingPathComponent("cli/latch.sh")
        .path

    private static let notesWrapperPath =
        repositoryRoot
        .appendingPathComponent("examples/Notes/latch.sh")
        .path
}
