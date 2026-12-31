import Foundation

// Wire types for the DEBUG Latch socket. Same newline-JSON one-shot
// envelope so a CLI can `printf | nc -U`.

#if DEBUG
    struct LatchRequest: Sendable, Decodable {
        let token: String
        let command: LatchCommand

        fileprivate enum CodingKeys: String, CodingKey {
            case token
            case command
            case args
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.token = try container.decodeIfPresent(String.self, forKey: .token) ?? ""
            let name = try container.decode(String.self, forKey: .command)
            self.command = try LatchCommand.decode(name: name, container: container)
        }
    }

    enum LatchCommand: Sendable {
        case ping
        case queryBoot
        case queryWindows
        case windowShow(name: String)
        case windowHide(name: String)
        case axDump(window: String?, labeled: Bool)
        case axFind(id: String, history: Bool)
        case axPress(id: String, action: String?)
        case axSet(id: String, value: String)
        case axCoverage(window: String?)
        case axDrag(from: String, to: String)
        case axDrop(text: String, to: String)
        case axDismiss(button: String?)
        case mouseClick(id: String, button: String?)
        case mouseClickPoint(window: String, x: Double, y: Double, button: String?)
        case keyPress(window: String, key: String, modifiers: [String])
        case mouseDrag(from: String, to: String)
        case mouseDragPoint(
            window: String, x: Double, y: Double,
            toWindow: String?, toX: Double, toY: Double)
        case mouseDragSession(from: String, to: String, allowIntrusiveMouseTakeover: Bool)
        case mouseDragSessionPoint(
            window: String, x: Double, y: Double,
            toWindow: String?, toX: Double, toY: Double, allowIntrusiveMouseTakeover: Bool)
        case screenshot(window: String, options: LatchScreenshotOptions)
        case render(id: String, options: LatchRenderOptions)
        case recordStart(window: String, options: LatchRecordOptions)
        case recordStop

        fileprivate static func decode(
            name: String,
            container: KeyedDecodingContainer<LatchRequest.CodingKeys>
        ) throws -> Self {
            switch name {
            case "ping":
                return .ping
            case "queryBoot":
                return .queryBoot
            case "queryWindows":
                return .queryWindows
            case "windowShow":
                let args = try container.decode(WindowArgs.self, forKey: .args)
                return .windowShow(name: args.window)
            case "windowHide":
                let args = try container.decode(WindowArgs.self, forKey: .args)
                return .windowHide(name: args.window)
            case "axDump":
                let args = try container.decodeIfPresent(AxDumpArgs.self, forKey: .args)
                return .axDump(window: args?.window, labeled: args?.labeled ?? false)
            case "axFind":
                let args = try container.decode(AxFindArgs.self, forKey: .args)
                return .axFind(id: args.id, history: args.history ?? false)
            case "axPress":
                let args = try container.decode(AxPressArgs.self, forKey: .args)
                return .axPress(id: args.id, action: args.action)
            case "axSet":
                let args = try container.decode(AxSetArgs.self, forKey: .args)
                return .axSet(id: args.id, value: args.value)
            case "axCoverage":
                let args = try container.decodeIfPresent(AxDumpArgs.self, forKey: .args)
                return .axCoverage(window: args?.window)
            case "axDrag":
                let args = try container.decode(MouseDragArgs.self, forKey: .args)
                return .axDrag(from: args.from, to: args.to)
            case "axDrop":
                let args = try container.decode(AxDropArgs.self, forKey: .args)
                return .axDrop(text: args.text, to: args.to)
            case "axDismiss":
                let args = try container.decodeIfPresent(AxDismissArgs.self, forKey: .args)
                let button = args?.button.flatMap { $0.isEmpty ? nil : $0 }
                return .axDismiss(button: button)
            case "mouseClick":
                let args = try container.decode(MouseClickArgs.self, forKey: .args)
                let button = args.button.flatMap { $0.isEmpty ? nil : $0 }
                return .mouseClick(id: args.id, button: button)
            case "mouseClickPoint":
                let args = try container.decode(MouseClickPointArgs.self, forKey: .args)
                let button = args.button.flatMap { $0.isEmpty ? nil : $0 }
                return .mouseClickPoint(
                    window: args.window, x: args.x, y: args.y, button: button)
            case "keyPress":
                let args = try container.decode(KeyPressArgs.self, forKey: .args)
                return .keyPress(
                    window: args.window, key: args.key, modifiers: args.modifiers ?? [])
            case "mouseDrag":
                let args = try container.decode(MouseDragArgs.self, forKey: .args)
                return .mouseDrag(from: args.from, to: args.to)
            case "mouseDragPoint":
                let args = try container.decode(MouseDragPointArgs.self, forKey: .args)
                let toWindow = args.toWindow.flatMap { $0.isEmpty ? nil : $0 }
                return .mouseDragPoint(
                    window: args.window, x: args.x, y: args.y,
                    toWindow: toWindow, toX: args.toX, toY: args.toY)
            case "mouseDragSession":
                let args = try container.decode(MouseDragSessionArgs.self, forKey: .args)
                return .mouseDragSession(
                    from: args.from, to: args.to,
                    allowIntrusiveMouseTakeover: args.allowIntrusiveMouseTakeover ?? false)
            case "mouseDragSessionPoint":
                let args = try container.decode(MouseDragSessionPointArgs.self, forKey: .args)
                let toWindow = args.toWindow.flatMap { $0.isEmpty ? nil : $0 }
                return .mouseDragSessionPoint(
                    window: args.window, x: args.x, y: args.y,
                    toWindow: toWindow, toX: args.toX, toY: args.toY,
                    allowIntrusiveMouseTakeover: args.allowIntrusiveMouseTakeover ?? false)
            case "screenshot":
                let args = try container.decode(ScreenshotArgs.self, forKey: .args)
                return .screenshot(window: args.window, options: args.options)
            case "render":
                let args = try container.decode(RenderArgs.self, forKey: .args)
                return .render(id: args.id, options: args.options)
            case "recordStart":
                let args = try container.decode(RecordStartArgs.self, forKey: .args)
                return .recordStart(window: args.window, options: args.options)
            case "recordStop":
                return .recordStop
            default:
                throw LatchError.unknownCommand(name: name)
            }
        }

        private struct WindowArgs: Decodable {
            let window: String
        }

        private struct ScreenshotArgs: Decodable {
            let window: String
            let id: String?
            let frame: LatchScreenshotPresentation.FrameColor?
            let padding: Double?

            var options: LatchScreenshotOptions {
                LatchScreenshotOptions(
                    id: id,
                    presentation: LatchScreenshotPresentation.resolved(
                        frame: frame, padding: padding))
            }
        }

        private struct RenderArgs: Decodable {
            let id: String
            let scale: Double?
            let frame: LatchScreenshotPresentation.FrameColor?
            let padding: Double?
            let sweep: LatchRenderSweep?

            var options: LatchRenderOptions {
                LatchRenderOptions(
                    scale: scale,
                    presentation: LatchScreenshotPresentation.resolved(
                        frame: frame, padding: padding),
                    sweep: sweep
                )
            }
        }

        private struct RecordStartArgs: Decodable {
            let window: String
            let id: String?
            let fps: Int?
            let scale: Double?
            let codec: LatchRecordCodec?

            var options: LatchRecordOptions {
                LatchRecordOptions(
                    id: id,
                    fps: fps ?? LatchRecordOptions.defaultFPS,
                    scale: scale,
                    codec: codec ?? .h264
                )
            }
        }

        private struct AxDumpArgs: Decodable {
            let window: String?
            let labeled: Bool?
        }

        private struct AxFindArgs: Decodable {
            let id: String
            let history: Bool?
        }

        private struct AxPressArgs: Decodable {
            let id: String
            let action: String?
        }

        private struct AxSetArgs: Decodable {
            let id: String
            let value: String
        }

        private struct AxDismissArgs: Decodable {
            let button: String?
        }

        private struct MouseClickArgs: Decodable {
            let id: String
            let button: String?
        }

        private struct MouseClickPointArgs: Decodable {
            let window: String
            let x: Double
            let y: Double
            let button: String?
        }

        private struct KeyPressArgs: Decodable {
            let window: String
            let key: String
            let modifiers: [String]?
        }

        private struct MouseDragArgs: Decodable {
            let from: String
            let to: String
        }

        private struct AxDropArgs: Decodable {
            let text: String
            let to: String
        }

        private struct MouseDragPointArgs: Decodable {
            let window: String
            let x: Double
            let y: Double
            let toWindow: String?
            let toX: Double
            let toY: Double
        }

        private struct MouseDragSessionArgs: Decodable {
            let from: String
            let to: String
            let allowIntrusiveMouseTakeover: Bool?
        }

        private struct MouseDragSessionPointArgs: Decodable {
            let window: String
            let x: Double
            let y: Double
            let toWindow: String?
            let toX: Double
            let toY: Double
            let allowIntrusiveMouseTakeover: Bool?
        }
    }

    enum LatchResponse: Sendable, Encodable {
        case success(LatchResponseData)
        case failure(LatchResponseError)

        static func success() -> Self { .success(.empty) }

        private enum CodingKeys: String, CodingKey {
            case ok, data, error
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .success(let data):
                try container.encode(true, forKey: .ok)
                try container.encode(data, forKey: .data)
            case .failure(let error):
                try container.encode(false, forKey: .ok)
                try container.encode(error, forKey: .error)
            }
        }
    }

    enum LatchDisplayState: String, Sendable, Encodable {
        case awake
        case asleep
    }

    enum LatchResponseData: Sendable, Encodable {
        case empty
        case pong(boot: String, windows: Int, catalog: Int, display: LatchDisplayState)
        case boot(state: String)
        case windows(items: [LatchWindowStatus])
        case axTree(root: LatchAXNode)
        case axNode(LatchAXNode, history: LatchHistoryReply?)
        case coverage(LatchCoverageReply)
        case screenshot(LatchScreenshotResult)
        case render(LatchRenderResult)
        case recordStart(LatchRecordStartResult)
        case recordStop(LatchRecordResult)

        func encode(to encoder: Encoder) throws {
            switch self {
            case .empty:
                var container = encoder.singleValueContainer()
                try container.encode([String: String]())
            case .pong(let boot, let windows, let catalog, let display):
                var container = encoder.container(keyedBy: PongKeys.self)
                try container.encode("ok", forKey: .status)
                try container.encode(boot, forKey: .boot)
                try container.encode(windows, forKey: .windows)
                try container.encode(catalog, forKey: .catalog)
                try container.encode(display, forKey: .display)
            case .boot(let state):
                var container = encoder.container(keyedBy: BootKeys.self)
                try container.encode(state, forKey: .state)
            case .windows(let items):
                var container = encoder.container(keyedBy: WindowsKeys.self)
                try container.encode(items, forKey: .items)
            case .axTree(let root):
                var container = encoder.container(keyedBy: TreeKeys.self)
                try container.encode(root, forKey: .root)
            case .axNode(let node, let history):
                var container = encoder.container(keyedBy: NodeKeys.self)
                try container.encode(node, forKey: .node)
                try container.encodeIfPresent(history, forKey: .history)
            case .coverage(let reply):
                try reply.encode(to: encoder)
            case .screenshot(let result):
                try result.encode(to: encoder)
            case .render(let result):
                try result.encode(to: encoder)
            case .recordStart(let result):
                try result.encode(to: encoder)
            case .recordStop(let result):
                try result.encode(to: encoder)
            }
        }

        private enum PongKeys: String, CodingKey {
            case status, boot, windows, catalog, display
        }
        private enum BootKeys: String, CodingKey { case state }
        private enum WindowsKeys: String, CodingKey { case items }
        private enum TreeKeys: String, CodingKey { case root }
        private enum NodeKeys: String, CodingKey { case node, history }
    }
#endif

public struct LatchWindowStatus: Sendable, Encodable, Equatable {
    public let name: String
    public let visible: Bool
    public let exists: Bool
    /// Registered content in this window, excluding the window chrome row.
    /// Zero on a visible window means SwiftUI never mounted.
    public let catalogNodes: Int

    public init(name: String, visible: Bool, exists: Bool, catalogNodes: Int = 0) {
        self.name = name
        self.visible = visible
        self.exists = exists
        self.catalogNodes = catalogNodes
    }
}

public struct LatchAXNode: Sendable, Encodable, Equatable {
    public let id: String?
    public let role: String
    public let title: String?
    public let value: String?
    public let enabled: Bool
    public let actions: [String]
    public let frame: LatchAXFrame
    public let children: [Self]
    public let window: String?
    public let parent: String?
    public let kind: LatchCatalog.Kind?
    public let choices: [String]?
    public let description: String?

    public init(
        id: String?,
        role: String,
        title: String?,
        value: String?,
        enabled: Bool,
        actions: [String],
        frame: LatchAXFrame,
        children: [Self],
        window: String? = nil,
        parent: String? = nil,
        kind: LatchCatalog.Kind? = nil,
        choices: [String]? = nil,
        description: String? = nil
    ) {
        self.id = id
        self.role = role
        self.title = title
        self.value = value
        self.enabled = enabled
        self.actions = actions
        self.frame = frame
        self.children = children
        self.window = window
        self.parent = parent
        self.kind = kind
        self.choices = choices
        self.description = description
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, title, value, enabled, actions, frame, children
        case window, parent, kind, choices, description
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(role, forKey: .role)
        try container.encode(title, forKey: .title)
        try container.encode(value, forKey: .value)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(actions, forKey: .actions)
        try container.encode(frame, forKey: .frame)
        try container.encode(children, forKey: .children)
        try container.encodeIfPresent(window, forKey: .window)
        try container.encodeIfPresent(parent, forKey: .parent)
        try container.encodeIfPresent(kind, forKey: .kind)
        try container.encodeIfPresent(choices, forKey: .choices)
        try container.encodeIfPresent(description, forKey: .description)
    }

    /// Labeled-dump size as advertised on ping: every node except the
    /// synthetic application root.
    var catalogCount: Int {
        let own = (id == nil && role == "application") ? 0 : 1
        return children.reduce(own) { $0 + $1.catalogCount }
    }
}

public struct LatchAXFrame: Sendable, Encodable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

#if DEBUG
    enum LatchErrorCode: String, Sendable, Encodable {
        case unauthenticated
        case unknownCommand
        case ipc
        case notFound
        case unavailable
        case `protocol`
    }

    struct LatchResponseError: Sendable, Encodable {
        let code: LatchErrorCode
        let message: String
    }
#endif
