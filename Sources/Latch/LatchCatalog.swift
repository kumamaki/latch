import Foundation
import SwiftUI

#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// Scene catalog. `.latch` registers here in every build. The DEBUG
/// socket reads the same table; it does not own it.
@MainActor
public enum LatchCatalog {
    /// Value schema. Distinct from `role`, which is chrome.
    public enum Kind: String, Sendable, Codable, Equatable {
        case bool
        case `enum`
        case int
        case uint64
        case double
        case text
        case time
        case weekdays
        case action
        case window
        case label
    }

    public struct Node: Equatable, Sendable {
        public let id: String
        public let role: String
        public let title: String?
        public let value: String?
        public let enabled: Bool
        public let actions: [String]
        public let window: String?
        public let parent: String?
        public let kind: Kind?
        public let choices: [String]?
        public let description: String?

        public init(
            id: String,
            role: String,
            title: String? = nil,
            value: String? = nil,
            enabled: Bool = true,
            actions: [String] = [],
            window: String? = nil,
            parent: String? = nil,
            kind: Kind? = nil,
            choices: [String]? = nil,
            description: String? = nil
        ) {
            self.id = id
            self.role = role
            self.title = title
            self.value = value
            self.enabled = enabled
            self.actions = actions
            self.window = window
            self.parent = parent
            self.kind = kind
            self.choices = choices
            self.description = description
        }
    }

    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case duplicate(id: String)
        case notFound(id: String, nearby: [String] = [])
        case actionUnavailable(id: String, action: String)
        case disabled(id: String)
        case invalidValue(id: String, value: String, expected: String)
        case invalidParent(id: String, parent: String, reason: String)

        public var description: String {
            switch self {
            case .duplicate(let id):
                return "Catalog already has id \(id) from another owner."
            case .notFound(let id, let nearby):
                return LatchCatalog.notFoundMessage(id: id, nearby: nearby)
            case .actionUnavailable(let id, let action):
                return "Catalog entry \(id) cannot \(action)."
            case .disabled(let id):
                return "Catalog entry \(id) is disabled."
            case .invalidValue(let id, let value, let expected):
                return "Catalog entry \(id) expected \(expected), got \(value)."
            case .invalidParent(let id, let parent, let reason):
                return "Catalog entry \(id) cannot nest under \(parent): \(reason)."
            }
        }
    }

    public final class Token: NSObject {}

    /// Owns one catalog id for an AppKit row that can recycle.
    @MainActor
    public final class Binding {
        #if DEBUG
            private let token = Token()
            private var currentID: String?
        #endif

        public init() {}

        public func publish(
            id: String,
            role: String,
            title: String? = nil,
            description: String? = nil,
            value: @escaping () -> String? = { nil },
            enabled: @escaping @autoclosure () -> Bool = true,
            actions: [String] = [],
            window: String? = nil,
            parent: String? = nil,
            kind: Kind? = nil,
            choices: [String]? = nil,
            press: ((String?) throws -> Void)? = nil,
            set: ((String) throws -> Void)? = nil
        ) {
            #if DEBUG
                guard !Latch.isPreviewProcess else { return }
                if currentID != id {
                    clear()
                    currentID = id
                }
                do {
                    try LatchCatalog.register(
                        id: id,
                        role: role,
                        title: title,
                        description: description,
                        value: value,
                        enabled: enabled,
                        actions: actions,
                        window: window,
                        parent: parent,
                        kind: kind,
                        choices: choices,
                        token: token,
                        press: press,
                        set: set
                    )
                } catch {
                    assertionFailure("Latch catalog: \(error)")
                }
            #endif
        }

        public func clear() {
            #if DEBUG
                guard let id = currentID else { return }
                LatchCatalog.unregister(id: id, token: token)
                currentID = nil
            #endif
        }
    }

    #if DEBUG
        private struct Entry {
            let token: ObjectIdentifier
            var node: Node
            var value: () -> String?
            var enabled: () -> Bool
            var press: ((String?) throws -> Void)?
            var set: ((String) throws -> Void)?
            /// AppKit window this registration was mounted in.
            /// Nil for callers that are not a view.
            var host: ObjectIdentifier?
            var generation: Int
        }

        private final class FrameSource {
            weak var view: LatchPlatformView?

            init(view: LatchPlatformView) {
                self.view = view
            }
        }

        enum ScreenshotFrame {
            case visible(CGRect)
            case clipped
            case otherWindow
            case needsAccessibility
        }

        #if os(macOS)
            enum ClickTarget {
                case visible(window: NSWindow, screenRect: CGRect)
                case clipped
                case unavailable
            }
        #endif

        /// Owners of one catalog id. A second window of the same scene
        /// registers beside the one already on screen; reads follow the
        /// on-screen owner instead of the latest mount.
        private static var entries: [String: [ObjectIdentifier: Entry]] = [:]
        /// Weak probes for mounted SwiftUI controls, keyed by catalog id
        /// and owner. Geometry is read in the current window at capture
        /// time so window moves and clip-view scrolling stay current.
        private static var frameSources: [String: [ObjectIdentifier: FrameSource]] = [:]
        /// Registrations naming each parent id. Register checks an id's
        /// children on every mount, so that lookup must not walk the
        /// whole catalog: a list mounts hundreds of ids at once.
        private static var children: [String: Set<Owner>] = [:]
        private static var nextGeneration = 0
        private static let windowSyncToken = Token()
        private static var updateSubscribers: [UUID: UpdateSubscriber] = [:]
        private static var updateFlushScheduled = false
        private static var updateGeneration = 0
        private static var valueHistory = LatchValueHistory()
        private static var historyPrefixes: [String] = []
        /// Zero point of history timestamps: the first read of the clock.
        private static let historyOrigin = ContinuousClock.now

        /// One drag handler per id. A drag source and a drop target are
        /// separate modifiers on a control that `.latch` already
        /// registered, so they outlive that entry's re-registration.
        private struct DragSource {
            let token: ObjectIdentifier
            let payload: () throws -> String
        }

        private struct DropTarget {
            let token: ObjectIdentifier
            let drop: (String) throws -> Void
        }

        struct RenderSource {
            let token: ObjectIdentifier
            let makeView: @MainActor () -> AnyView
            let environment: @MainActor () -> EnvironmentValues?
            let measuredSize: @MainActor () -> CGSize
            let window: @MainActor () -> LatchPlatformWindow?
        }

        private static var dragSources: [String: DragSource] = [:]
        private static var dropTargets: [String: DropTarget] = [:]
        private static var renderSources: [String: [ObjectIdentifier: RenderSource]] = [:]

        private struct Owner: Hashable {
            let id: String
            let token: ObjectIdentifier
        }

        private struct UpdateSubscriber {
            let window: String?
            let continuation: AsyncStream<[Node]>.Continuation
        }
    #endif

    public static func reset() {
        #if DEBUG
            entries.removeAll()
            frameSources.removeAll()
            children.removeAll()
            dragSources.removeAll()
            dropTargets.removeAll()
            renderSources.removeAll()
            nextGeneration = 0
            valueHistory.removeAll()
            historyPrefixes = []
            updateFlushScheduled = false
            updateGeneration += 1
            for subscriber in updateSubscribers.values {
                subscriber.continuation.finish()
            }
            updateSubscribers.removeAll()
        #endif
    }

    #if DEBUG
        static func updates(window: String? = nil) -> AsyncStream<[Node]> {
            let id = UUID()
            let (stream, continuation) = AsyncStream<[Node]>.makeStream(
                bufferingPolicy: .bufferingNewest(1)
            )
            updateSubscribers[id] = UpdateSubscriber(
                window: window, continuation: continuation)
            continuation.yield(snapshot(window: window))
            continuation.onTermination = { _ in
                Task { @MainActor in
                    updateSubscribers.removeValue(forKey: id)
                }
            }
            return stream
        }

        private static func notifyChanged() {
            guard !updateSubscribers.isEmpty else { return }
            guard !updateFlushScheduled else { return }
            updateFlushScheduled = true
            let generation = updateGeneration
            Task { @MainActor in
                guard generation == updateGeneration else { return }
                updateFlushScheduled = false
                for subscriber in updateSubscribers.values {
                    subscriber.continuation.yield(snapshot(window: subscriber.window))
                }
            }
        }
    #endif

    public static func register(
        id: String,
        role: String,
        title: String? = nil,
        description: String? = nil,
        value: @escaping () -> String? = { nil },
        enabled: @escaping () -> Bool = { true },
        actions: [String] = [],
        window: String? = nil,
        parent: String? = nil,
        kind: Kind? = nil,
        choices: [String]? = nil,
        token: Token,
        host: LatchPlatformWindow? = nil,
        press: ((String?) throws -> Void)? = nil,
        set: ((String) throws -> Void)? = nil
    ) throws {
        #if DEBUG
            let owner = ObjectIdentifier(token)
            if let group = entries[id] {
                for existing in group.values where existing.token != owner {
                    guard existing.node.role == role else {
                        throw Error.duplicate(id: id)
                    }
                }
            }
            try validateParent(id: id, parent: parent, window: window)
            let resolvedChoices = (choices?.isEmpty == true) ? nil : choices
            nextGeneration += 1
            var group = entries[id] ?? [:]
            let registration = Owner(id: id, token: owner)
            if let previous = group[owner]?.node.parent {
                removeChild(registration, of: previous)
            }
            if let parent {
                children[parent, default: []].insert(registration)
            }
            group[owner] = Entry(
                token: owner,
                node: Node(
                    id: id,
                    role: role,
                    title: title,
                    value: nil,
                    enabled: true,
                    actions: actions,
                    window: window,
                    parent: parent,
                    kind: kind,
                    choices: resolvedChoices,
                    description: description
                ),
                value: value,
                enabled: enabled,
                press: press,
                set: set,
                host: host.map(ObjectIdentifier.init),
                generation: nextGeneration
            )
            entries[id] = group
            recordHistory(id: id, value: value)
            notifyChanged()
        #endif
    }

    public static func unregister(id: String, token: Token) {
        #if DEBUG
            let owner = ObjectIdentifier(token)
            removeFrameSource(id: id, owner: owner)
            guard let entry = entries[id]?[owner] else { return }
            if let parent = entry.node.parent {
                removeChild(Owner(id: id, token: owner), of: parent)
            }
            entries[id]?.removeValue(forKey: owner)
            if entries[id]?.isEmpty != false {
                entries.removeValue(forKey: id)
            }
            notifyChanged()
        #endif
    }

    /// Declares the text `id` would put on the pasteboard when dragged.
    public static func registerDragSource(
        id: String, token: Token, payload: @escaping () throws -> String
    ) {
        #if DEBUG
            dragSources[id] = DragSource(token: ObjectIdentifier(token), payload: payload)
        #endif
    }

    /// Declares what `id` does with dropped text.
    public static func registerDropTarget(
        id: String, token: Token, drop: @escaping (String) throws -> Void
    ) {
        #if DEBUG
            dropTargets[id] = DropTarget(token: ObjectIdentifier(token), drop: drop)
        #endif
    }

    public static func unregisterDrag(id: String, token: Token) {
        #if DEBUG
            let owner = ObjectIdentifier(token)
            if dragSources[id]?.token == owner { dragSources.removeValue(forKey: id) }
            if dropTargets[id]?.token == owner { dropTargets.removeValue(forKey: id) }
        #endif
    }

    #if DEBUG
        static func registerRenderSource(id: String, token: Token, source: RenderSource) {
            let owner = ObjectIdentifier(token)
            renderSources[id, default: [:]][owner] = source
        }

        static func unregisterRenderSource(id: String, token: Token) {
            let owner = ObjectIdentifier(token)
            renderSources[id]?.removeValue(forKey: owner)
            if renderSources[id]?.isEmpty == true {
                renderSources.removeValue(forKey: id)
            }
        }

        static func renderSource(id: String) throws -> RenderSource {
            guard let activeEntry = active(id: id) else { throw missing(id: id) }
            guard let group = renderSources[id], !group.isEmpty else {
                throw Error.actionUnavailable(id: id, action: "render")
            }
            if let exact = group[activeEntry.token] {
                return exact
            }
            if let activeWindow = hostWindow(of: activeEntry),
                let windowMatch = group.values.first(where: { $0.window() === activeWindow })
            {
                return windowMatch
            }
            if let visibleMatch = group.values.first(where: { $0.window()?.latchIsVisible == true })
            {
                return visibleMatch
            }
            guard let first = group.values.first else {
                throw Error.actionUnavailable(id: id, action: "render")
            }
            return first
        }
    #endif

    /// Hands the payload of `source` to the drop handler of `destination`.
    /// Nothing touches the system pointer or the drag pasteboard.
    public static func drag(from source: String, to destination: String) throws {
        #if DEBUG
            guard let sourceEntry = active(id: source) else { throw missing(id: source) }
            guard let destinationEntry = active(id: destination) else {
                throw missing(id: destination)
            }
            guard sourceEntry.enabled() else { throw Error.disabled(id: source) }
            guard destinationEntry.enabled() else { throw Error.disabled(id: destination) }
            guard let dragSource = dragSources[source] else {
                throw Error.actionUnavailable(id: source, action: "drag")
            }
            guard let dropTarget = dropTargets[destination] else {
                throw Error.actionUnavailable(id: destination, action: "drop")
            }
            try dropTarget.drop(try dragSource.payload())
            notifyChanged()
        #else
            throw Error.notFound(id: source)
        #endif
    }

    /// Hands `text` to the drop handler of `destination`, as if it had
    /// been dragged in from outside the app. Nothing touches the system
    /// pointer or the drag pasteboard.
    public static func drop(text: String, to destination: String) throws {
        #if DEBUG
            guard let entry = active(id: destination) else { throw missing(id: destination) }
            guard entry.enabled() else { throw Error.disabled(id: destination) }
            guard let dropTarget = dropTargets[destination] else {
                throw Error.actionUnavailable(id: destination, action: "drop")
            }
            try dropTarget.drop(text)
            notifyChanged()
        #else
            throw Error.notFound(id: destination)
        #endif
    }

    public static func snapshot(window: String? = nil) -> [Node] {
        #if DEBUG
            entries.keys.compactMap { active(id: $0) }
                .map(resolved)
                .filter { node in
                    guard let window else { return true }
                    return node.window == window || node.id == "window.\(window)"
                }
                .sorted { $0.id < $1.id }
        #else
            []
        #endif
    }

    public static func find(id: String) throws -> Node {
        #if DEBUG
            guard let entry = active(id: id) else { throw missing(id: id) }
            return resolved(entry)
        #else
            throw Error.notFound(id: id)
        #endif
    }

    #if DEBUG
        /// Record the value history of every id starting with one of
        /// `prefixes`. Replaces the previous set; history already recorded stays.
        static func configureHistory(prefixes: [String]) {
            _ = historyOrigin
            historyPrefixes = prefixes
        }

        static func history(id: String) throws -> LatchHistoryReply {
            guard isRecorded(id) else { throw LatchError.historyNotRecorded(id: id) }
            return LatchHistoryReply(
                now: historyMilliseconds(), entries: valueHistory.entries(id: id))
        }

        private static func isRecorded(_ id: String) -> Bool {
            historyPrefixes.contains { id.hasPrefix($0) }
        }

        /// Runs on every register, so an adopter that opted into nothing
        /// pays one `isEmpty` check per mount.
        private static func recordHistory(id: String, value: () -> String?) {
            guard !historyPrefixes.isEmpty, isRecorded(id), let current = value() else { return }
            valueHistory.record(id: id, value: current, at: historyMilliseconds())
        }

        private static func historyMilliseconds() -> Int {
            let elapsed = historyOrigin.duration(to: .now).components
            return Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
        }

        static func screenshotFrame(
            id: String,
            in window: LatchPlatformWindow
        ) -> ScreenshotFrame {
            guard let group = entries[id] else { return .needsAccessibility }
            let windowID = ObjectIdentifier(window)
            let matches = group.values.filter { $0.host == windowID }
            guard let entry = matches.max(by: loses) else {
                let hasUnknownHost = group.values.contains { $0.host == nil }
                let hasOtherHost = group.values.contains { $0.host != nil }
                return hasOtherHost && !hasUnknownHost ? .otherWindow : .needsAccessibility
            }
            guard let view = frameSources[id]?[entry.token]?.view,
                view.window === window
            else {
                return .needsAccessibility
            }
            #if os(macOS)
                let visible = view.visibleRect.intersection(view.bounds)
                guard visible.width >= 1, visible.height >= 1 else { return .clipped }
                return .visible(window.convertToScreen(view.convert(visible, to: nil)))
            #elseif canImport(UIKit)
                guard let visible = visibleRectInWindow(of: view, in: window),
                    visible.width >= 1, visible.height >= 1
                else {
                    return .clipped
                }
                return .visible(visible)
            #endif
        }

        #if os(macOS)
            /// Live frame of the winning `.latch` view's probe, in whichever
            /// window hosts it — panels included. `mouseClick` aims here
            /// first because rows inside a floating panel never reach the AX
            /// walk. `.unavailable` sends the id down the accessibility path
            /// (`Binding` registrations, a probe with no window); `.clipped`
            /// means a probe exists but nothing visible remains, or its window
            /// is ordered out, which must fail rather than click a stale AX
            /// element.
            static func clickTarget(id: String) -> ClickTarget {
                guard let entry = active(id: id),
                    let view = frameSources[id]?[entry.token]?.view,
                    let window = view.window
                else { return .unavailable }
                let visible = view.visibleRect.intersection(view.bounds)
                guard window.isVisible, visible.width >= 1, visible.height >= 1 else {
                    return .clipped
                }
                return .visible(
                    window: window,
                    screenRect: window.convertToScreen(view.convert(visible, to: nil)))
            }
        #elseif canImport(UIKit)
            private static func visibleRectInWindow(
                of view: UIView,
                in window: UIWindow
            ) -> CGRect? {
                var visible = view.convert(view.bounds, to: window).intersection(window.bounds)
                guard !visible.isNull else { return nil }
                var current: UIView? = view
                while let node = current {
                    if node.isHidden || node.alpha <= 0.01 { return nil }
                    if node.clipsToBounds {
                        visible = visible.intersection(node.convert(node.bounds, to: window))
                        if visible.isNull || visible.width < 1 || visible.height < 1 {
                            return nil
                        }
                    }
                    if node === window { break }
                    current = node.superview
                }
                return visible
            }
        #endif

        static func setFrameSource(id: String, token: Token, view: LatchPlatformView?) {
            let owner = ObjectIdentifier(token)
            guard let view, view.bounds.width >= 1, view.bounds.height >= 1 else {
                removeFrameSource(id: id, owner: owner)
                return
            }
            if frameSources[id]?[owner]?.view === view { return }
            frameSources[id, default: [:]][owner] = FrameSource(view: view)
        }

        private static func removeChild(_ registration: Owner, of parent: String) {
            children[parent]?.remove(registration)
            if children[parent]?.isEmpty == true {
                children.removeValue(forKey: parent)
            }
        }

        private static func removeFrameSource(id: String, owner: ObjectIdentifier) {
            frameSources[id]?.removeValue(forKey: owner)
            if frameSources[id]?.isEmpty == true {
                frameSources.removeValue(forKey: id)
            }
        }

        /// On-screen instance wins. Two owners with no window (a remount
        /// that has not moved to a window yet) keep the later registration.
        private static func active(id: String) -> Entry? {
            guard let group = entries[id], !group.isEmpty else { return nil }
            return group.values.max(by: loses)
        }

        private static func loses(_ lhs: Entry, to rhs: Entry) -> Bool {
            let left = hostWindow(of: lhs)
            let right = hostWindow(of: rhs)
            switch (left?.latchIsVisible == true, right?.latchIsVisible == true) {
            case (false, true):
                return true
            case (true, false):
                return false
            default:
                let leftOrder = left?.latchSortOrder ?? Int.max
                let rightOrder = right?.latchSortOrder ?? Int.max
                if leftOrder != rightOrder { return leftOrder > rightOrder }
                return lhs.generation < rhs.generation
            }
        }

        private static func hostWindow(of entry: Entry) -> LatchPlatformWindow? {
            guard let host = entry.host else { return nil }
            #if os(macOS)
                return NSApplication.shared.windows.first { ObjectIdentifier($0) == host }
            #elseif canImport(UIKit)
                return LatchUIWindowRegistry.allWindows().first { ObjectIdentifier($0) == host }
            #endif
        }

        private static func eachEntry() -> [Entry] {
            entries.values.flatMap(\.values)
        }

        private static func resolved(_ entry: Entry) -> Node {
            Node(
                id: entry.node.id,
                role: entry.node.role,
                title: entry.node.title,
                value: entry.value(),
                enabled: entry.enabled(),
                actions: entry.node.actions,
                window: entry.node.window,
                parent: entry.node.parent,
                kind: entry.node.kind,
                choices: entry.node.choices,
                description: entry.node.description
            )
        }

        private static func validateParent(
            id: String,
            parent: String?,
            window: String?
        ) throws {
            if let parent {
                if parent == id {
                    throw Error.invalidParent(
                        id: id, parent: parent, reason: "a node cannot parent itself")
                }
                var seen: Set<String> = [id]
                var current: String? = parent
                while let next = current {
                    if !seen.insert(next).inserted {
                        throw Error.invalidParent(
                            id: id, parent: parent, reason: "that parent chain is a cycle")
                    }
                    guard let ancestor = active(id: next) else { break }
                    if let parentWindow = ancestor.node.window, let window,
                        parentWindow != window
                    {
                        throw Error.invalidParent(
                            id: id,
                            parent: parent,
                            reason: "parent is in window \(parentWindow), not \(window)"
                        )
                    }
                    current = ancestor.node.parent
                }
            }
            for registration in children[id] ?? [] {
                guard let child = entries[registration.id]?[registration.token] else { continue }
                if let childWindow = child.node.window, let window, childWindow != window {
                    throw Error.invalidParent(
                        id: child.node.id,
                        parent: id,
                        reason: "parent is in window \(window), not \(childWindow)"
                    )
                }
            }
        }
    #endif

    public static func press(id: String, action: String? = nil) throws {
        #if DEBUG
            guard let entry = active(id: id) else { throw missing(id: id) }
            guard entry.enabled() else { throw Error.disabled(id: id) }
            let wanted = action ?? "press"
            guard let press = entry.press else {
                throw Error.actionUnavailable(id: id, action: wanted)
            }
            if let action {
                let aliases = actionAliases(for: normalizeActionName(action))
                let known = entry.node.actions.map(normalizeActionName)
                let matchesKnown = known.contains { aliases.contains($0) }
                if !matchesKnown && normalizeActionName(action) != "press" {
                    throw Error.actionUnavailable(id: id, action: action)
                }
            }
            try press(action)
            notifyChanged()
        #else
            throw Error.notFound(id: id)
        #endif
    }

    public static func set(id: String, value: String) throws {
        #if DEBUG
            guard let entry = active(id: id) else { throw missing(id: id) }
            guard entry.enabled() else { throw Error.disabled(id: id) }
            guard let set = entry.set else {
                throw Error.actionUnavailable(id: id, action: "set")
            }
            try set(value)
            notifyChanged()
        #else
            throw Error.notFound(id: id)
        #endif
    }

    /// Refresh `window.*` entries from the live `NSApp` window list.
    ///
    /// Ordered-out named windows stay. Only owns rows this helper
    /// registered. `.latchWindow` keeps its own token, so a dump cannot
    /// steal `window.main` out from under it.
    public static func syncWindows() {
        #if DEBUG
            let token = windowSyncToken
            let owner = ObjectIdentifier(token)
            #if os(macOS)
                let windows = NSApplication.shared.windows
            #elseif canImport(UIKit)
                let windows = LatchUIWindowRegistry.allWindows()
            #endif
            let liveIDs = Set(windows.compactMap(windowCatalogID))
            for entry in eachEntry()
            where entry.node.role == "window" && entry.token == owner {
                if !liveIDs.contains(entry.node.id) {
                    unregister(id: entry.node.id, token: token)
                }
            }
            for window in windows {
                guard let id = windowCatalogID(window) else { continue }
                if entries[id] != nil { continue }
                let name = String(id.dropFirst("window.".count))
                #if os(macOS)
                    let title = window.title.isEmpty ? nil : window.title
                #elseif canImport(UIKit)
                    let rawTitle = window.windowScene?.title
                    let title = (rawTitle?.isEmpty == false) ? rawTitle : nil
                #endif
                try? register(
                    id: id,
                    role: "window",
                    title: title,
                    window: name,
                    kind: .window,
                    token: token
                )
            }
        #endif
    }

    public static func actionAliases(for wanted: String) -> Set<String> {
        switch wanted {
        case "start", "tryagain":
            return ["start", "tryagain"]
        case "revealinfinder", "showinfinder":
            return ["revealinfinder", "showinfinder"]
        default:
            return [wanted]
        }
    }

    public static func normalizeActionName(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public static func formatBool(_ value: Bool) -> String {
        value ? "true" : "false"
    }

    public static func parseBool(id: String, _ raw: String) throws -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true": return true
        case "false": return false
        default:
            throw Error.invalidValue(id: id, value: raw, expected: "true or false")
        }
    }

    public static func parseEnum<Value: RawRepresentable>(
        id: String,
        _ raw: String,
        as type: Value.Type = Value.self
    ) throws -> Value where Value.RawValue == String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = type.init(rawValue: trimmed) else {
            throw Error.invalidValue(id: id, value: raw, expected: "a \(type) rawValue")
        }
        return value
    }

    public static func parseInt(id: String, _ raw: String) throws -> Int {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed) else {
            throw Error.invalidValue(id: id, value: raw, expected: "an integer")
        }
        return value
    }

    public static func parseUInt64(id: String, _ raw: String) throws -> UInt64 {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = UInt64(trimmed) else {
            throw Error.invalidValue(id: id, value: raw, expected: "an unsigned integer")
        }
        return value
    }

    public static func parseDouble(id: String, _ raw: String) throws -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed) else {
            throw Error.invalidValue(id: id, value: raw, expected: "a number")
        }
        return value
    }

    public static func formatTime(hour: Int, minute: Int) -> String {
        String(format: "%02d:%02d", hour, minute)
    }

    public static func parseTime(id: String, _ raw: String) throws -> (hour: Int, minute: Int) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
            let hour = Int(parts[0]),
            let minute = Int(parts[1]),
            (0...23).contains(hour),
            (0...59).contains(minute)
        else {
            throw Error.invalidValue(id: id, value: raw, expected: "HH:MM")
        }
        return (hour, minute)
    }

    public static let weekdayNames = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]

    public static func formatWeekdays(_ names: [String]) -> String {
        let wanted = Set(names.map { $0.lowercased() })
        return weekdayNames.filter { wanted.contains($0) }.joined(separator: ",")
    }

    public static func parseWeekdays(id: String, _ raw: String) throws -> Set<String> {
        let parts = raw.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty }
        var days = Set<String>()
        for part in parts {
            guard weekdayNames.contains(part) else {
                throw Error.invalidValue(
                    id: id, value: part, expected: "monday,tuesday,…")
            }
            days.insert(part)
        }
        return days
    }

    public static func enumChoices<Value: CaseIterable>(
        _ type: Value.Type
    ) -> [String] where Value: RawRepresentable, Value.RawValue == String {
        type.allCases.map(\.rawValue)
    }

    nonisolated public static func notFoundMessage(id: String, nearby: [String]) -> String {
        var message = "No catalog entry with id \(id)."
        if !nearby.isEmpty {
            message += " Nearby: \(nearby.joined(separator: ", "))."
        }
        message += " Register it with .latch. Do not pin AX."
        return message
    }

    #if DEBUG
        private static func missing(id: String) -> Error {
            .notFound(id: id, nearby: nearbyIDs(for: id))
        }
    #endif

    #if DEBUG
        static func nearbyIDs(for wanted: String, limit: Int = 5) -> [String] {
            let ids = entries.keys.sorted()
            var prefix: [String] = []
            var rest: [String] = []
            for id in ids {
                if id.hasPrefix(wanted) || wanted.hasPrefix(id) {
                    prefix.append(id)
                } else {
                    rest.append(id)
                }
            }
            let ranked = rest.sorted { lhs, rhs in
                let left = editDistance(lhs, wanted)
                let right = editDistance(rhs, wanted)
                if left != right { return left < right }
                return lhs < rhs
            }
            return Array((prefix + ranked).prefix(limit))
        }

        private static func editDistance(_ first: String, _ second: String) -> Int {
            let firstChars = Array(first)
            let secondChars = Array(second)
            if firstChars.isEmpty { return secondChars.count }
            if secondChars.isEmpty { return firstChars.count }
            var previous = Array(0...secondChars.count)
            var current = Array(repeating: 0, count: secondChars.count + 1)
            for i in 1...firstChars.count {
                current[0] = i
                for j in 1...secondChars.count {
                    let cost = firstChars[i - 1] == secondChars[j - 1] ? 0 : 1
                    current[j] = min(
                        previous[j] + 1,
                        current[j - 1] + 1,
                        previous[j - 1] + cost
                    )
                }
                swap(&previous, &current)
            }
            return previous[secondChars.count]
        }

        private static func windowCatalogID(_ window: LatchPlatformWindow) -> String? {
            #if os(macOS)
                let accessibility = window.accessibilityIdentifier()
                let raw =
                    accessibility.isEmpty
                    ? window.identifier?.rawValue
                    : accessibility
                guard let raw, !raw.isEmpty else { return nil }
                return "window.\(LatchAX.catalogName(from: raw))"
            #elseif canImport(UIKit)
                guard let name = LatchUIWindowRegistry.name(for: window), !name.isEmpty else {
                    return nil
                }
                return "window.\(name)"
            #endif
        }
    #endif
}
