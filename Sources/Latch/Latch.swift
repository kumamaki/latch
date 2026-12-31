import Foundation

/// Process-wide Latch host.
///
/// Two uses, one catalog:
/// - In-process: `snapshot` / `updates` / `find` / `press` / `set` / `dismiss`.
/// - Outside agent: `start(app:)` binds a DEBUG-only unix socket.
@MainActor
public enum Latch {
    #if DEBUG
        private static var server: LatchServer?
        private static var retainedOps: (any LatchOpsProviding)?
        private static var lifecycleTask: Task<Void, Never>?
        static var socketPhase: LatchSocketPhase = .idle
        static var failLoudOnStartFailure = true
        static var previewProcessOverride: Bool?

        /// SwiftUI preview processes must not publish into the host catalog
        /// or bind the adopter socket.
        /// Every mount asks, so the environment is read once.
        static var isPreviewProcess: Bool {
            previewProcessOverride ?? launchedForPreviews
        }

        private static let launchedForPreviews =
            ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    #endif

    /// Bind the DEBUG socket. Release is a no-op.
    ///
    /// `history` lists catalog id prefixes whose values are recorded on
    /// every republish, readable with `ax find <id> --history`. Call
    /// `start` before the first window mounts: registrations that came
    /// earlier are not recorded. A non-empty list replaces the previous one.
    ///
    /// Idempotent while starting or listening. Boot stays `starting` until
    /// the socket is up; a failed bind reports `failed`.
    public static func start(
        app: String,
        ops: (any LatchOpsProviding)? = nil,
        history: [String] = []
    ) {
        #if DEBUG
            if isPreviewProcess { return }
            if !history.isEmpty { LatchCatalog.configureHistory(prefixes: history) }
            #if os(iOS) && !targetEnvironment(simulator)
                // Physical iOS sandboxes cannot share an AF_UNIX socket with the Mac host
                // and their container paths exceed sun_path's 104-byte limit.
                return
            #else
                switch socketPhase {
                case .starting, .listening:
                    return
                case .idle, .failed:
                    break
                }
                socketPhase = .starting
                let resolved = ops ?? LatchDefaultOps(appName: app)
                let gated = LatchBootGatedOps(inner: resolved)
                retainedOps = gated
                let previous = lifecycleTask
                lifecycleTask = Task {
                    await previous?.value
                    do {
                        // The token is written before the server ensures the
                        // directory, so a first run must create it here.
                        try UnixSocketServer().ensureDirectory(
                            at: LatchPaths.directory(app: app))
                        let tokenURL = try LatchPaths.tokenFile(app: app)
                        let token = try LatchToken.loadOrGenerate(at: tokenURL)
                        let socketPath = try LatchPaths.socket(app: app)
                        let server = LatchServer(
                            ops: gated, token: token, socketPath: socketPath)
                        try await server.start()
                        self.server = server
                        self.socketPhase = .listening
                    } catch {
                        self.socketPhase = .failed
                        if failLoudOnStartFailure {
                            assertionFailure("Latch failed to start: \(error)")
                        }
                    }
                }
            #endif
        #endif
    }

    /// Stop the socket. Safe to call when Latch never started.
    public static func stop() {
        #if DEBUG
            LatchRecorder.cancel()
            socketPhase = .idle
            let server = self.server
            self.server = nil
            retainedOps = nil
            let previous = lifecycleTask
            lifecycleTask = Task {
                await previous?.value
                await server?.stop()
            }
        #endif
    }

    #if DEBUG
        static func resolvedBoot(host: String) -> String {
            socketPhase.resolvedBoot(host: host)
        }

        static func waitForLifecycle() async {
            await lifecycleTask?.value
        }
    #endif

    /// Live catalog. Same nodes an outside agent would see in labeled dump.
    /// Release ships no catalog: always empty.
    public static func snapshot(window: String? = nil) -> [LatchCatalog.Node] {
        #if DEBUG
            LatchCatalog.snapshot(window: window)
        #else
            []
        #endif
    }

    public static func find(id: String) throws -> LatchCatalog.Node {
        #if DEBUG
            try LatchCatalog.find(id: id)
        #else
            throw LatchCatalog.Error.notFound(id: id)
        #endif
    }

    public static func press(id: String, action: String? = nil) throws {
        #if DEBUG
            try LatchCatalog.press(id: id, action: action)
        #else
            throw LatchCatalog.Error.notFound(id: id)
        #endif
    }

    public static func set(id: String, value: String) throws {
        #if DEBUG
            try LatchCatalog.set(id: id, value: value)
        #else
            throw LatchCatalog.Error.notFound(id: id)
        #endif
    }

    /// Press a button on the frontmost system dialog. Catalog press
    /// stays catalog-only; this is chrome (NSAlert, SwiftUI `.alert`).
    public static func dismiss(button: String? = nil) throws {
        #if DEBUG
            #if os(macOS)
                try LatchAX.dismiss(button: button)
            #else
                throw LatchError.opsUnavailable(
                    reason: "System dialog dismissal is only available on macOS."
                )
            #endif
        #else
            throw LatchError.noSystemDialog
        #endif
    }

    /// Live catalog snapshots. Yields immediately, then once per turn
    /// after register, unregister, press, or set. `window` matches
    /// `snapshot(window:)`.
    ///
    /// In-process wait. Coding-agent wait stays in the CLI.
    public static func updates(window: String? = nil) -> AsyncStream<
        [LatchCatalog.Node]
    > {
        #if DEBUG
            LatchCatalog.updates(window: window)
        #else
            AsyncStream { $0.finish() }
        #endif
    }
}
