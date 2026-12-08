import AppKit
import SwiftUI
import Testing

@testable import Latch

@Suite(.serialized)
@MainActor
struct LatchCatalogTests {
    init() {
        LatchCatalog.reset()
        Latch.previewProcessOverride = nil
    }

    @Test("register then find and set")
    @MainActor
    func registerFindSet() throws {
        let token = LatchCatalog.Token()
        var stored = "old"
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            title: "Title",
            value: { stored },
            actions: ["set"],
            window: "main",
            token: token,
            set: { stored = $0 }
        )

        try LatchCatalog.set(id: "editor.title", value: "Hello")
        let node = try LatchCatalog.find(id: "editor.title")
        #expect(node.value == "Hello")
        #expect(stored == "Hello")
    }

    @Test("history records opted-in ids only and outlives unregister")
    @MainActor
    func historyRecordsOptedInIDs() throws {
        LatchCatalog.configureHistory(prefixes: ["fetch.row."])
        var lifecycle = "idle"
        let token = LatchCatalog.Token()
        func publish() throws {
            try LatchCatalog.register(
                id: "fetch.row.1.lifecycle", role: "label", value: { lifecycle },
                token: token)
        }
        try publish()
        lifecycle = "running"
        try publish()
        try publish()
        LatchCatalog.unregister(id: "fetch.row.1.lifecycle", token: token)
        lifecycle = "idle"
        try publish()

        let reply = try LatchCatalog.history(id: "fetch.row.1.lifecycle")
        #expect(reply.entries.map(\.value) == ["idle", "running", "idle"])
        #expect(reply.entries.map(\.at) == reply.entries.map(\.at).sorted())
        #expect(reply.now >= (reply.entries.last?.at ?? 0))

        try LatchCatalog.register(
            id: "prefs.dark", role: "toggle", value: { "true" },
            token: LatchCatalog.Token())
        #expect(throws: LatchError.self) { try LatchCatalog.history(id: "prefs.dark") }
    }

    @Test("same-role remount takes the id")
    @MainActor
    func sameRoleTakeover() throws {
        let first = LatchCatalog.Token()
        let second = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "editor.save", role: "button", title: "Old", token: first,
            press: { _ in })
        try LatchCatalog.register(
            id: "editor.save", role: "button", title: "New", token: second,
            press: { _ in })
        #expect(try LatchCatalog.find(id: "editor.save").title == "New")
        LatchCatalog.unregister(id: "editor.save", token: first)
        #expect(try LatchCatalog.find(id: "editor.save").title == "New")
    }

    @Test("role clash from another owner fails loud")
    @MainActor
    func roleClashFails() throws {
        let first = LatchCatalog.Token()
        let second = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "editor.save", role: "button", token: first, press: { _ in })
        #expect(throws: LatchCatalog.Error.duplicate(id: "editor.save")) {
            try LatchCatalog.register(
                id: "editor.save", role: "textfield", token: second)
        }
    }

    @Test("same owner can re-register")
    @MainActor
    func sameOwnerUpserts() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "editor.save", role: "button", title: "Save", token: token,
            press: { _ in })
        try LatchCatalog.register(
            id: "editor.save", role: "button", title: "Saved", token: token,
            press: { _ in })
        #expect(try LatchCatalog.find(id: "editor.save").title == "Saved")
    }

    @Test("unregister removes the node")
    @MainActor
    func unregisterRemoves() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(id: "editor.save", role: "button", token: token)
        LatchCatalog.unregister(id: "editor.save", token: token)
        #expect(throws: LatchCatalog.Error.notFound(id: "editor.save")) {
            try LatchCatalog.find(id: "editor.save")
        }
    }

    @Test("press unknown action fails")
    @MainActor
    func pressUnknownFails() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "row.1",
            role: "row",
            actions: ["start"],
            token: token,
            press: { _ in }
        )
        #expect(
            throws: LatchCatalog.Error.actionUnavailable(id: "row.1", action: "stop")
        ) {
            try LatchCatalog.press(id: "row.1", action: "stop")
        }
    }

    @Test("set without handler fails")
    @MainActor
    func setWithoutHandlerFails() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(id: "editor.save", role: "button", token: token)
        #expect(
            throws: LatchCatalog.Error.actionUnavailable(id: "editor.save", action: "set")
        ) {
            try LatchCatalog.set(id: "editor.save", value: "x")
        }
    }

    @Test("drag hands the source payload to the drop target and refuses what cannot")
    @MainActor
    func dragMovesPayloadOrFailsLoud() throws {
        let token = LatchCatalog.Token()
        var dropped: [String] = []
        for id in ["bin.source", "bin.dest", "bin.bare"] {
            try LatchCatalog.register(id: id, role: "group", token: token)
        }
        try LatchCatalog.register(
            id: "bin.off", role: "group", enabled: { false }, token: token)
        LatchCatalog.registerDragSource(id: "bin.source", token: token) { "token" }
        LatchCatalog.registerDropTarget(id: "bin.dest", token: token) { dropped.append($0) }

        try LatchCatalog.drag(from: "bin.source", to: "bin.dest")
        #expect(dropped == ["token"])

        #expect(throws: LatchCatalog.Error.actionUnavailable(id: "bin.bare", action: "drag")) {
            try LatchCatalog.drag(from: "bin.bare", to: "bin.dest")
        }
        #expect(throws: LatchCatalog.Error.actionUnavailable(id: "bin.bare", action: "drop")) {
            try LatchCatalog.drag(from: "bin.source", to: "bin.bare")
        }
        #expect(throws: LatchCatalog.Error.disabled(id: "bin.off")) {
            try LatchCatalog.drag(from: "bin.source", to: "bin.off")
        }
        #expect(throws: LatchCatalog.Error.self) {
            try LatchCatalog.drag(from: "bin.source", to: "bin.missing")
        }
        #expect(dropped == ["token"])
    }

    @Test("drop hands outside text to the drop target and refuses what cannot")
    @MainActor
    func dropDeliversTextOrFailsLoud() throws {
        let token = LatchCatalog.Token()
        var dropped: [String] = []
        for id in ["bin.dest", "bin.bare"] {
            try LatchCatalog.register(id: id, role: "group", token: token)
        }
        try LatchCatalog.register(
            id: "bin.off", role: "group", enabled: { false }, token: token)
        LatchCatalog.registerDropTarget(id: "bin.dest", token: token) { dropped.append($0) }

        try LatchCatalog.drop(text: "https://example.com/a.zip", to: "bin.dest")
        #expect(dropped == ["https://example.com/a.zip"])

        #expect(throws: LatchCatalog.Error.actionUnavailable(id: "bin.bare", action: "drop")) {
            try LatchCatalog.drop(text: "link", to: "bin.bare")
        }
        #expect(throws: LatchCatalog.Error.disabled(id: "bin.off")) {
            try LatchCatalog.drop(text: "link", to: "bin.off")
        }
        #expect(throws: LatchCatalog.Error.self) {
            try LatchCatalog.drop(text: "link", to: "bin.missing")
        }
        #expect(dropped == ["https://example.com/a.zip"])
    }

    @Test("parse helpers fail loud on bad values")
    @MainActor
    func parseHelpersFailLoud() throws {
        #expect(try LatchCatalog.parseBool(id: "x", "true"))
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "x", value: "yes", expected: "true or false")
        ) {
            try LatchCatalog.parseBool(id: "x", "yes")
        }
        #expect(try LatchCatalog.parseInt(id: "n", "12") == 12)
        #expect(try LatchCatalog.parseDouble(id: "n", "1.25") == 1.25)
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "n", value: "loud", expected: "a number")
        ) {
            try LatchCatalog.parseDouble(id: "n", "loud")
        }
        let time = try LatchCatalog.parseTime(id: "t", "09:30")
        #expect(time.hour == 9)
        #expect(time.minute == 30)
        #expect(
            try LatchCatalog.parseWeekdays(id: "d", "monday,friday")
                == ["monday", "friday"]
        )
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "d", value: "funday", expected: "monday,tuesday,…")
        ) {
            try LatchCatalog.parseWeekdays(id: "d", "funday")
        }
    }

    @Test("labeled dump nests controls under their window")
    @MainActor
    func labeledDumpNests() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.main", role: "window", title: "Notes",
            window: "main", token: token)
        try LatchCatalog.register(
            id: "editor.title", role: "textfield", value: { "Hello" },
            window: "main", token: token)
        let tree = LatchCatalogDump.tree(window: "main", title: "Notes")
        #expect(tree.role == "application")
        #expect(tree.children.count == 1)
        #expect(tree.children[0].id == "window.main")
        #expect(tree.children[0].children.map(\.id) == ["editor.title"])
        #expect(tree.children[0].children[0].value == "Hello")
    }

    @Test("control window: nests under its window without a window row")
    @MainActor
    func controlWindowNestsWithoutWindowRow() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "editor.save", role: "button", window: "main", token: token)
        do {
            _ = try LatchCatalog.find(id: "window.main")
            Issue.record("expected window.main to be missing")
        } catch let error as LatchCatalog.Error {
            guard case .notFound(let id, _) = error else {
                Issue.record("expected notFound, got \(error)")
                return
            }
            #expect(id == "window.main")
        }
        let tree = LatchCatalogDump.tree(window: nil, title: "Notes")
        #expect(tree.children.map(\.id) == ["editor.save"])
    }

    @Test("labeled dump nests children under a catalog parent")
    func labeledDumpNestsParent() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.main", role: "window", title: "Notes",
            window: "main", token: token)
        try LatchCatalog.register(
            id: "sheet.compose", role: "sheet", title: "New note",
            window: "main", token: token)
        try LatchCatalog.register(
            id: "composer.title", role: "textfield", value: { "Draft" },
            window: "main", parent: "sheet.compose", token: token)
        let tree = LatchCatalogDump.tree(window: "main", title: "Notes")
        let window = try #require(tree.children.first)
        #expect(window.id == "window.main")
        #expect(window.children.map(\.id) == ["sheet.compose"])
        #expect(window.children[0].children.map(\.id) == ["composer.title"])
        #expect(window.children[0].children[0].parent == "sheet.compose")
        #expect(window.children[0].children[0].value == "Draft")
    }

    @Test("missing parent stays at the window until it registers")
    func missingParentIsWindowOrphanThenNests() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.main", role: "window", window: "main", token: token)
        try LatchCatalog.register(
            id: "composer.title", role: "textfield",
            window: "main", parent: "sheet.compose", token: token)
        let before = LatchCatalogDump.tree(window: "main", title: "Notes")
        #expect(before.children[0].children.map(\.id) == ["composer.title"])
        #expect(before.children[0].children[0].parent == "sheet.compose")

        try LatchCatalog.register(
            id: "sheet.compose", role: "sheet", window: "main", token: token)
        let after = LatchCatalogDump.tree(window: "main", title: "Notes")
        #expect(after.children[0].children.map(\.id) == ["sheet.compose"])
        #expect(after.children[0].children[0].children.map(\.id) == ["composer.title"])
    }

    @Test("self parent fails loud")
    func selfParentFails() {
        let token = LatchCatalog.Token()
        #expect(
            throws: LatchCatalog.Error.invalidParent(
                id: "sheet.compose",
                parent: "sheet.compose",
                reason: "a node cannot parent itself")
        ) {
            try LatchCatalog.register(
                id: "sheet.compose",
                role: "sheet",
                parent: "sheet.compose",
                token: token
            )
        }
    }

    @Test("parent cycle fails loud")
    func parentCycleFails() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "outer", role: "sheet", parent: "inner", token: token)
        #expect(
            throws: LatchCatalog.Error.invalidParent(
                id: "inner",
                parent: "outer",
                reason: "that parent chain is a cycle")
        ) {
            try LatchCatalog.register(
                id: "inner", role: "sheet", parent: "outer", token: token)
        }
    }

    @Test("cross-window parent fails once the parent exists")
    func crossWindowParentFails() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "sheet.compose", role: "sheet", window: "main", token: token)
        #expect(
            throws: LatchCatalog.Error.invalidParent(
                id: "composer.title",
                parent: "sheet.compose",
                reason: "parent is in window main, not prefs")
        ) {
            try LatchCatalog.register(
                id: "composer.title",
                role: "textfield",
                window: "prefs",
                parent: "sheet.compose",
                token: token
            )
        }
    }

    @Test("cross-window parent fails when the parent registers second")
    func crossWindowParentFailsOnParentRegister() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "composer.title",
            role: "textfield",
            window: "prefs",
            parent: "sheet.compose",
            token: token
        )
        #expect(
            throws: LatchCatalog.Error.invalidParent(
                id: "composer.title",
                parent: "sheet.compose",
                reason: "parent is in window main, not prefs")
        ) {
            try LatchCatalog.register(
                id: "sheet.compose", role: "sheet", window: "main", token: token)
        }
    }

    @Test("latchWindow identity matches name and window.name")
    @MainActor
    func latchWindowIdentityMatches() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        LatchWindowIdentity.apply(name: "main", to: window)
        #expect(window.identifier?.rawValue == "main")
        #expect(LatchAX.windowMatches(window, name: "main"))
    }

    @Test("namespaced window identifiers still match the short name")
    @MainActor
    func namespacedWindowIdentifiersMatch() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.identifier = NSUserInterfaceItemIdentifier("demo.window.fetchBox")
        window.setAccessibilityIdentifier("window.fetchBox")
        #expect(LatchAX.windowMatches(window, name: "fetchBox"))
        #expect(LatchAX.catalogName(from: "demo.window.fetchBox") == "fetchBox")
        #expect(LatchAX.catalogName(from: "window.fetchBox") == "fetchBox")
    }

    @Test("screenshot crops and frames a registered element")
    @MainActor
    func screenshotElementCrop() throws {
        let name = uniqueWindowName()
        let fixture = NamedWindowFixture(name: name)
        defer { fixture.close() }

        let content = try #require(fixture.window.contentView)
        let element = NSView(frame: NSRect(x: 24, y: 18, width: 64, height: 40))
        element.setAccessibilityElement(true)
        element.setAccessibilityRole(.group)
        element.setAccessibilityIdentifier("\(name).target")
        content.addSubview(element)

        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "\(name).target", role: "group", window: name, token: token,
            host: fixture.window)
        defer { LatchCatalog.unregister(id: "\(name).target", token: token) }

        let path = try LatchScreenshot.capture(
            windowName: name, elementID: "\(name).target", app: "latch-test")
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(URL(fileURLWithPath: path).lastPathComponent.contains(".target-"))

        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let rep = try #require(NSBitmapImageRep(data: data))
        let scale = fixture.window.backingScaleFactor
        #expect(abs(CGFloat(rep.pixelsWide) - 64 * scale) <= 1)
        #expect(abs(CGFloat(rep.pixelsHigh) - 40 * scale) <= 1)

        let framedPath = try LatchScreenshot.capture(
            windowName: name,
            options: LatchScreenshotOptions(
                id: "\(name).target",
                presentation: LatchScreenshotPresentation(frameColor: .black, padding: 8)),
            app: "latch-test")
        defer { try? FileManager.default.removeItem(atPath: framedPath) }
        let framedData = try Data(contentsOf: URL(fileURLWithPath: framedPath))
        let framedRep = try #require(NSBitmapImageRep(data: framedData))
        #expect(abs(CGFloat(framedRep.pixelsWide) - (64 + 16) * scale) <= 1)
        #expect(abs(CGFloat(framedRep.pixelsHigh) - (40 + 16) * scale) <= 1)

        let mattePixel = try #require(
            framedRep.colorAt(x: framedRep.pixelsWide / 2, y: 0))
        let outerCorner = try #require(framedRep.colorAt(x: 0, y: 0))
        #expect(mattePixel.alphaComponent > 0.99)
        #expect(mattePixel.redComponent < 0.01)
        #expect(outerCorner.alphaComponent < 0.01)
    }

    @Test("LatchButton's press runs its action; disabled refuses the press")
    @MainActor
    func latchButtonPressFollowsButton() throws {
        let name = uniqueWindowName()
        let fixture = NamedWindowFixture(name: name)
        defer { fixture.close() }

        let content = try #require(fixture.window.contentView)
        var presses = 0
        func host(_ button: some View) {
            let view = NSHostingView(rootView: button)
            view.frame = NSRect(x: 0, y: 0, width: 80, height: 24)
            content.addSubview(view)
            view.layoutSubtreeIfNeeded()
        }
        let live = "\(name).save"
        let disabled = "\(name).saveDisabled"
        host(LatchButton("Save", id: live, window: name) { presses += 1 })
        let title: String = "Save"
        host(LatchButton(title, id: disabled, window: name) { presses += 1 }.disabled(true))
        fixture.window.displayIfNeeded()

        try LatchCatalog.press(id: live)
        #expect(presses == 1)
        #expect(try LatchCatalog.find(id: live).title == "Save")
        #expect(try LatchCatalog.find(id: disabled).title == "Save")
        #expect(try LatchCatalog.find(id: disabled).enabled == false)
        #expect(throws: (any Error).self) { try LatchCatalog.press(id: disabled) }
        #expect(presses == 1)
    }

    @Test("screenshot uses the catalog frame when AX has no id")
    @MainActor
    func screenshotCatalogFrame() throws {
        let name = uniqueWindowName()
        let fixture = NamedWindowFixture(name: name)
        defer { fixture.close() }

        let content = try #require(fixture.window.contentView)
        let id = "\(name).probe"
        let size = NSSize(width: 40, height: 24)
        let host = NSHostingView(
            rootView: Color.red
                .frame(width: size.width, height: size.height)
                .latch(id, role: "label"))
        host.frame = NSRect(origin: NSPoint(x: 40, y: 25), size: size)
        content.addSubview(host)
        host.layoutSubtreeIfNeeded()
        fixture.window.displayIfNeeded()

        let path = try LatchScreenshot.capture(
            windowName: name, elementID: id, app: "latch-test")
        defer { try? FileManager.default.removeItem(atPath: path) }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let rep = try #require(NSBitmapImageRep(data: data))
        let scale = fixture.window.backingScaleFactor
        #expect(abs(CGFloat(rep.pixelsWide) - size.width * scale) <= 1)
        #expect(abs(CGFloat(rep.pixelsHigh) - size.height * scale) <= 1)
    }

    @Test("screenshot uses the frame from the exact named window")
    @MainActor
    func screenshotExactWindowFrame() throws {
        let name = uniqueWindowName()
        let first = NamedWindowFixture(name: name)
        let second = NamedWindowFixture(name: name, orderFront: false)
        second.window.identifier = NSUserInterfaceItemIdentifier("\(name)-AppWindow-2")
        second.window.orderFrontRegardless()
        defer {
            first.close()
            second.close()
        }

        let firstToken = LatchCatalog.Token()
        let secondToken = LatchCatalog.Token()
        let id = "\(name).target"
        try LatchCatalog.register(
            id: id, role: "group", window: name, token: firstToken, host: first.window)
        try LatchCatalog.register(
            id: id, role: "group", window: name, token: secondToken, host: second.window)
        defer {
            LatchCatalog.unregister(id: id, token: firstToken)
            LatchCatalog.unregister(id: id, token: secondToken)
        }

        for (fixture, token, size) in [
            (first, firstToken, NSSize(width: 64, height: 40)),
            (second, secondToken, NSSize(width: 32, height: 20)),
        ] {
            let content = try #require(fixture.window.contentView)
            let view = NSView(frame: NSRect(origin: NSPoint(x: 20, y: 20), size: size))
            content.addSubview(view)
            LatchCatalog.setFrameSource(id: id, token: token, view: view)
        }
        let path = try LatchScreenshot.capture(
            windowName: "\(name)-AppWindow-2", elementID: id, app: "latch-test")
        defer { try? FileManager.default.removeItem(atPath: path) }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let rep = try #require(NSBitmapImageRep(data: data))
        let scale = second.window.backingScaleFactor
        #expect(abs(CGFloat(rep.pixelsWide) - 32 * scale) <= 1)
        #expect(abs(CGFloat(rep.pixelsHigh) - 20 * scale) <= 1)
    }

    @Test("screenshot of an unregistered element names the miss")
    @MainActor
    func screenshotElementMiss() throws {
        let name = uniqueWindowName()
        let fixture = NamedWindowFixture(name: name)
        defer { fixture.close() }

        do {
            _ = try LatchScreenshot.capture(
                windowName: name, elementID: "\(name).missing", app: "latch-test")
            Issue.record("expected elementNotFound")
        } catch let error as LatchError {
            guard case .elementNotFound(let id, _) = error else {
                Issue.record("expected elementNotFound, got \(error)")
                return
            }
            #expect(id == "\(name).missing")
        }
    }

    @Test("a second instance keeps its own name")
    @MainActor
    func secondInstanceIsListedAndDoesNotStealTheScreen() throws {
        let name = uniqueWindowName()
        let onScreen = NamedWindowFixture(name: name)
        let spawned = NamedWindowFixture(name: name, orderFront: false)
        spawned.window.identifier = NSUserInterfaceItemIdentifier("\(name)-AppWindow-2")
        defer {
            onScreen.close()
            spawned.close()
        }

        #expect(LatchAX.preferredWindow(named: name) === onScreen.window)
        let path = try LatchScreenshot.capture(windowName: name, app: "latch-test")
        #expect(FileManager.default.fileExists(atPath: path))

        var kept = "filled"
        var empty = ""
        let onScreenToken = LatchCatalog.Token()
        let spawnedToken = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "\(name).url",
            role: "textfield",
            value: { kept },
            actions: ["set"],
            window: name,
            token: onScreenToken,
            host: onScreen.window,
            set: { kept = $0 }
        )
        try LatchCatalog.register(
            id: "\(name).url",
            role: "textfield",
            value: { empty },
            actions: ["set"],
            window: name,
            token: spawnedToken,
            host: spawned.window,
            set: { empty = $0 }
        )
        #expect(try LatchCatalog.find(id: "\(name).url").value == "filled")
        try LatchCatalog.set(id: "\(name).url", value: "next")
        #expect(kept == "next")
        #expect(empty == "")

        LatchCatalog.syncWindows()
        let names = LatchDefaultOps.liveWindows().map(\.name)
        #expect(names.contains(name))
        #expect(names.contains("\(name)-AppWindow-2"))

        try LatchDefaultOps.orderFront("\(name)-AppWindow-2")
        #expect(spawned.window.isVisible)
        let spawnedStatus = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == "\(name)-AppWindow-2" }
        )
        #expect(spawnedStatus.visible)
        #expect(spawnedStatus.exists)
    }

    @Test("show raises a hidden window of that name")
    @MainActor
    func showRaisesHiddenWindow() throws {
        let fixture = NamedWindowFixture(name: uniqueWindowName(), orderFront: false)
        defer { fixture.close() }
        #expect(fixture.window.isVisible == false)
        try LatchDefaultOps.orderFront(fixture.name)
        #expect(fixture.window.isVisible)
    }

    @Test("SwiftUI AppWindow suffix still matches the short name")
    @MainActor
    func swiftUIAppWindowSuffixMatches() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.identifier = NSUserInterfaceItemIdentifier("main-AppWindow-1")
        window.setAccessibilityIdentifier("window.main-AppWindow-1")
        #expect(LatchAX.windowMatches(window, name: "main"))
        #expect(LatchAX.catalogName(from: "main-AppWindow-1") == "main")
        #expect(LatchAX.catalogName(from: "window.main-AppWindow-2") == "main")
        #expect(LatchAX.catalogName(from: "app.window.main-AppWindow-1") == "main")
        #expect(LatchAX.catalogName(from: "main") == "main")
        #expect(LatchAX.catalogName(from: "main-AppWindow-") == "main-AppWindow-")
        LatchWindowIdentity.apply(name: "main", to: window)
        #expect(window.identifier?.rawValue == "main-AppWindow-1")
    }

    @Test("syncWindows does not mint an AppWindow twin")
    func syncWindowsDoesNotMintAppWindowTwin() throws {
        let name = uniqueWindowName()
        let fixture = NamedWindowFixture(name: name)
        fixture.window.identifier = NSUserInterfaceItemIdentifier("\(name)-AppWindow-1")
        defer { fixture.close() }
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.\(name)",
            role: "window",
            title: name,
            window: name,
            kind: .window,
            token: token
        )
        LatchCatalog.syncWindows()
        let ids = LatchCatalog.snapshot().filter { $0.role == "window" }.map(\.id)
        #expect(ids.contains("window.\(name)"))
        #expect(!ids.contains("window.\(name)-AppWindow-1"))
        let status = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == name }
        )
        #expect(status.exists)
        #expect(status.visible)
    }

    @Test("in-process Latch surface matches the catalog")
    @MainActor
    func inProcessSurface() throws {
        let token = LatchCatalog.Token()
        var stored = "old"
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            value: { stored },
            actions: ["set"],
            token: token,
            set: { stored = $0 }
        )
        try Latch.set(id: "editor.title", value: "Hello")
        #expect(try Latch.find(id: "editor.title").value == "Hello")
        #expect(Latch.snapshot().map(\.id) == ["editor.title"])
    }

    @Test("kind choices and description round-trip on snapshot")
    @MainActor
    func kindChoicesDescriptionRoundTrip() throws {
        enum Appearance: String, CaseIterable {
            case light, dark
        }
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "prefs.appearance",
            role: "popup",
            title: "Appearance",
            description: "Color scheme",
            value: { Appearance.dark.rawValue },
            actions: ["set"],
            window: "main",
            kind: .enum,
            choices: LatchCatalog.enumChoices(Appearance.self),
            token: token
        )
        let node = try LatchCatalog.find(id: "prefs.appearance")
        #expect(node.kind == .enum)
        #expect(node.choices == ["light", "dark"])
        #expect(node.description == "Color scheme")
        let leaf = try LatchCatalogDump.node(id: "prefs.appearance")
        #expect(leaf.kind == .enum)
        #expect(leaf.choices == ["light", "dark"])
        #expect(leaf.description == "Color scheme")
    }

    @Test("snapshot reads live enabled without re-register")
    @MainActor
    func liveEnabledFlips() throws {
        let token = LatchCatalog.Token()
        var canSave = false
        try LatchCatalog.register(
            id: "editor.save",
            role: "button",
            enabled: { canSave },
            actions: ["press"],
            kind: .action,
            token: token,
            press: { _ in }
        )
        #expect(try LatchCatalog.find(id: "editor.save").enabled == false)
        canSave = true
        #expect(try LatchCatalog.find(id: "editor.save").enabled)
        #expect(LatchCatalog.snapshot().first?.enabled == true)
    }

    @Test("disabled press refuses until enabled flips")
    @MainActor
    func disabledPressRefusesUntilEnabled() throws {
        let token = LatchCatalog.Token()
        var canSave = false
        var presses = 0
        try LatchCatalog.register(
            id: "editor.save",
            role: "button",
            enabled: { canSave },
            actions: ["press"],
            kind: .action,
            token: token,
            press: { _ in presses += 1 }
        )
        #expect(throws: LatchCatalog.Error.disabled(id: "editor.save")) {
            try LatchCatalog.press(id: "editor.save")
        }
        #expect(presses == 0)
        #expect(try LatchCatalog.find(id: "editor.save").enabled == false)

        canSave = true
        try LatchCatalog.press(id: "editor.save")
        #expect(presses == 1)
    }

    @Test("disabled set refuses and leaves the value")
    @MainActor
    func disabledSetLeavesValue() throws {
        let token = LatchCatalog.Token()
        var canEdit = false
        var stored = "old"
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            value: { stored },
            enabled: { canEdit },
            actions: ["set"],
            kind: .text,
            token: token,
            set: { stored = $0 }
        )
        #expect(throws: LatchCatalog.Error.disabled(id: "editor.title")) {
            try LatchCatalog.set(id: "editor.title", value: "Hello")
        }
        #expect(stored == "old")
        canEdit = true
        try LatchCatalog.set(id: "editor.title", value: "Hello")
        #expect(stored == "Hello")
    }

    @Test("disabled without a handler still reports disabled")
    @MainActor
    func disabledBeatsMissingHandler() throws {
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "editor.save",
            role: "button",
            enabled: { false },
            kind: .action,
            token: token
        )
        #expect(throws: LatchCatalog.Error.disabled(id: "editor.save")) {
            try LatchCatalog.press(id: "editor.save")
        }
        #expect(throws: LatchCatalog.Error.disabled(id: "editor.save")) {
            try LatchCatalog.set(id: "editor.save", value: "x")
        }
    }

    @Test("disabled press maps to LatchError.disabled")
    @MainActor
    func disabledPressMapsToLatchError() async {
        let token = LatchCatalog.Token()
        try? LatchCatalog.register(
            id: "editor.save",
            role: "button",
            enabled: { false },
            actions: ["press"],
            kind: .action,
            token: token,
            press: { _ in }
        )
        let mapped = LatchError(LatchCatalog.Error.disabled(id: "editor.save"))
        #expect(mapped.description.contains("editor.save"))
        #expect(mapped.description.contains("disabled"))
        let ops = LatchDefaultOps(appName: "notes")
        do {
            try await ops.axPress(id: "editor.save", action: nil)
            Issue.record("expected disabled press to fail")
        } catch let error as LatchError {
            #expect(error.description.contains("editor.save"))
            #expect(error.description.contains("disabled"))
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
    }

    @Test("notFound names nearby catalog ids")
    @MainActor
    func nearbyMissNamesRegisteredID() {
        let token = LatchCatalog.Token()
        try? LatchCatalog.register(
            id: "editor.save", role: "button", kind: .action, token: token)
        do {
            _ = try LatchCatalog.find(id: "editor.sav")
            Issue.record("expected editor.sav to miss")
        } catch let error as LatchCatalog.Error {
            guard case .notFound(let id, let nearby) = error else {
                Issue.record("expected notFound, got \(error)")
                return
            }
            #expect(id == "editor.sav")
            #expect(nearby.contains("editor.save"))
            #expect(error.description.contains("editor.save"))
            #expect(error.description.contains("Register it with .latch"))
        } catch {
            Issue.record("expected LatchCatalog.Error, got \(error)")
        }
    }

    @Test("unregistered id fails as a catalog miss")
    @MainActor
    func unregisteredIdFailsAsCatalogMiss() async {
        let token = LatchCatalog.Token()
        try? LatchCatalog.register(
            id: "editor.save", role: "button", kind: .action, token: token,
            press: { _ in })
        let ops = LatchDefaultOps(appName: "notes")
        do {
            _ = try await ops.axFind(id: "ghost.button")
            Issue.record("expected catalog miss")
        } catch let error as LatchError {
            #expect(error.description.contains("No catalog entry with id ghost.button"))
            #expect(error.description.contains("Register it with .latch"))
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
        do {
            try await ops.axPress(id: "ghost.button", action: nil)
            Issue.record("expected press miss")
        } catch let error as LatchError {
            #expect(error.description.contains("No catalog entry"))
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
        do {
            try await ops.axSet(id: "ghost.button", value: "x")
            Issue.record("expected set miss")
        } catch let error as LatchError {
            #expect(error.description.contains("No catalog entry"))
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
    }

    @Test("unlabeled dump walks AX")
    @MainActor
    func unlabeledDumpWalksAX() async {
        let ops = LatchDefaultOps(appName: "notes")
        do {
            _ = try await ops.axDump(window: nil, labeled: false)
            Issue.record("expected AX dump to fail without windows")
        } catch let error as LatchError {
            #expect(
                error.description.contains("No windows to dump")
                    || error.description.contains("Unknown window")
            )
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
    }

    @Test("catalog AX node omits empty optional fields")
    func catalogAXNodeOmitsEmptyOptionals() throws {
        let node = LatchAXNode(
            id: "editor.save",
            role: "button",
            title: "Save",
            value: nil,
            enabled: true,
            actions: ["press"],
            frame: .zero,
            children: []
        )
        let data = try JSONEncoder().encode(node)
        let object = try JSONSerialization.jsonObject(with: data)
        let dict = try #require(object as? [String: Any])
        #expect(dict["kind"] == nil)
        #expect(dict["choices"] == nil)
        #expect(dict["parent"] == nil)
        #expect(dict["description"] == nil)
        #expect(dict["window"] == nil)
        #expect(dict["role"] as? String == "button")
    }

    @Test("text binding set writes the string")
    func textBindingRoundTrips() throws {
        var title = "old"
        let text = Binding(get: { title }, set: { title = $0 })
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            title: "Title",
            value: { text.wrappedValue },
            actions: ["set"],
            window: "main",
            kind: .text,
            token: token,
            set: { text.wrappedValue = $0 }
        )

        try Latch.set(id: "editor.title", value: "Hello")
        let node = try Latch.find(id: "editor.title")
        #expect(node.value == "Hello")
        #expect(node.kind == .text)
        #expect(title == "Hello")
    }

    @Test("double binding parses and rejects non-numbers")
    func doubleBindingParses() throws {
        var volume = 0.5
        let value = Binding(get: { volume }, set: { volume = $0 })
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "prefs.volume",
            role: "textfield",
            value: { String(value.wrappedValue) },
            actions: ["set"],
            kind: .double,
            token: token,
            set: {
                value.wrappedValue = try LatchCatalog.parseDouble(
                    id: "prefs.volume", $0)
            }
        )

        try Latch.set(id: "prefs.volume", value: "1.25")
        #expect(volume == 1.25)
        #expect(try Latch.find(id: "prefs.volume").kind == .double)
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "prefs.volume", value: "loud", expected: "a number")
        ) {
            try Latch.set(id: "prefs.volume", value: "loud")
        }
        #expect(volume == 1.25)
    }

    @Test("time binding parses HH:MM and rejects out of range")
    func timeBindingParses() throws {
        var alarm = (hour: 7, minute: 0)
        let value = Binding(get: { alarm }, set: { alarm = $0 })
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "prefs.alarm",
            role: "textfield",
            value: {
                LatchCatalog.formatTime(
                    hour: value.wrappedValue.hour, minute: value.wrappedValue.minute)
            },
            actions: ["set"],
            kind: .time,
            token: token,
            set: { value.wrappedValue = try LatchCatalog.parseTime(id: "prefs.alarm", $0) }
        )

        try Latch.set(id: "prefs.alarm", value: "09:30")
        #expect(alarm.hour == 9)
        #expect(alarm.minute == 30)
        #expect(try Latch.find(id: "prefs.alarm").kind == .time)
        #expect(try Latch.find(id: "prefs.alarm").value == "09:30")
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "prefs.alarm", value: "25:00", expected: "HH:MM")
        ) {
            try Latch.set(id: "prefs.alarm", value: "25:00")
        }
        #expect(alarm.hour == 9)
        #expect(alarm.minute == 30)
    }

    @Test("weekdays binding parses names and exposes choices")
    func weekdaysBindingParses() throws {
        var days: Set<String> = ["monday"]
        let value = Binding(get: { days }, set: { days = $0 })
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "prefs.days",
            role: "textfield",
            value: { LatchCatalog.formatWeekdays(Array(value.wrappedValue)) },
            actions: ["set"],
            kind: .weekdays,
            choices: LatchCatalog.weekdayNames,
            token: token,
            set: {
                value.wrappedValue = try LatchCatalog.parseWeekdays(id: "prefs.days", $0)
            }
        )

        try Latch.set(id: "prefs.days", value: "monday,friday")
        #expect(days == ["monday", "friday"])
        let node = try Latch.find(id: "prefs.days")
        #expect(node.kind == .weekdays)
        #expect(node.value == "monday,friday")
        #expect(node.choices == LatchCatalog.weekdayNames)
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "prefs.days", value: "funday", expected: "monday,tuesday,…")
        ) {
            try Latch.set(id: "prefs.days", value: "funday")
        }
        #expect(days == ["monday", "friday"])
        try Latch.set(id: "prefs.days", value: "")
        #expect(days.isEmpty)
        #expect(try Latch.find(id: "prefs.days").value == "")
    }

    @Test("unsigned binding parses and rejects signed input")
    func unsignedBindingParses() throws {
        var count: UInt64 = 1
        let value = Binding(get: { count }, set: { count = $0 })
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "prefs.count",
            role: "textfield",
            value: { String(value.wrappedValue) },
            actions: ["set"],
            kind: .uint64,
            token: token,
            set: {
                value.wrappedValue = try LatchCatalog.parseUInt64(
                    id: "prefs.count", $0)
            }
        )

        try Latch.set(id: "prefs.count", value: "42")
        #expect(count == 42)
        #expect(try Latch.find(id: "prefs.count").kind == .uint64)
        #expect(
            throws: LatchCatalog.Error.invalidValue(
                id: "prefs.count", value: "-1", expected: "an unsigned integer")
        ) {
            try Latch.set(id: "prefs.count", value: "-1")
        }
        #expect(count == 42)
    }

    @Test("preview process does not register catalog ids")
    func previewDoesNotRegister() {
        Latch.previewProcessOverride = true
        defer { Latch.previewProcessOverride = nil }

        let binding = LatchCatalog.Binding()
        let id = "preview.isolation"
        binding.publish(id: id, role: "textfield")
        #expect(LatchCatalog.snapshot().contains { $0.id == id } == false)
    }

    @Test("updates yields the initial list then one coalesced emit")
    func updatesCoalesceTwoRegisters() async throws {
        let stream = Latch.updates()
        var iterator = stream.makeAsyncIterator()
        let initial = await iterator.next()
        #expect(initial != nil)

        let token = LatchCatalog.Token()
        try LatchCatalog.register(id: "sugar.a", role: "button", token: token)
        try LatchCatalog.register(id: "sugar.b", role: "button", token: token)

        let next = await iterator.next()
        let ids = next?.map(\.id) ?? []
        #expect(ids.contains("sugar.a"))
        #expect(ids.contains("sugar.b"))
    }

    @Test("updates yields the new value after set")
    func updatesAfterSet() async throws {
        let token = LatchCatalog.Token()
        var stored = "old"
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            value: { stored },
            actions: ["set"],
            kind: .text,
            token: token,
            set: { stored = $0 }
        )

        let stream = Latch.updates()
        var iterator = stream.makeAsyncIterator()
        let initial = await iterator.next()
        #expect(initial?.first { $0.id == "editor.title" }?.value == "old")

        try Latch.set(id: "editor.title", value: "Hello")
        let next = await iterator.next()
        #expect(next?.first { $0.id == "editor.title" }?.value == "Hello")
    }

    @Test("updates sees an enabled flip after press")
    func updatesAfterPressFlipsEnabled() async throws {
        let token = LatchCatalog.Token()
        var canSave = false
        try LatchCatalog.register(
            id: "editor.save",
            role: "button",
            enabled: { canSave },
            actions: ["press"],
            kind: .action,
            token: token,
            press: { _ in }
        )
        try LatchCatalog.register(
            id: "editor.unlock",
            role: "button",
            actions: ["press"],
            kind: .action,
            token: token,
            press: { _ in canSave = true }
        )

        let stream = Latch.updates()
        var iterator = stream.makeAsyncIterator()
        let initial = await iterator.next()
        #expect(initial?.first { $0.id == "editor.save" }?.enabled == false)

        try Latch.press(id: "editor.unlock")
        let next = await iterator.next()
        #expect(next?.first { $0.id == "editor.save" }?.enabled == true)
    }

    @Test("updates coalesces two sets in one turn")
    func updatesCoalesceTwoSets() async throws {
        let token = LatchCatalog.Token()
        var title = "old"
        var note = "draft"
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            value: { title },
            actions: ["set"],
            kind: .text,
            token: token,
            set: { title = $0 }
        )
        try LatchCatalog.register(
            id: "editor.note",
            role: "textfield",
            value: { note },
            actions: ["set"],
            kind: .text,
            token: token,
            set: { note = $0 }
        )

        let stream = Latch.updates()
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()

        try Latch.set(id: "editor.title", value: "Hello")
        try Latch.set(id: "editor.note", value: "Body")
        let next = await iterator.next()
        #expect(next?.first { $0.id == "editor.title" }?.value == "Hello")
        #expect(next?.first { $0.id == "editor.note" }?.value == "Body")
    }

    @Test("liveWindows counts content nodes per window")
    func liveWindowsCountsContentNodes() throws {
        let fixture = NamedWindowFixture(name: uniqueWindowName())
        defer { fixture.close() }
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.\(fixture.name)",
            role: "window",
            title: fixture.name,
            window: fixture.name,
            kind: .window,
            token: token
        )
        try LatchCatalog.register(
            id: "intro.continue",
            role: "button",
            window: fixture.name,
            token: token
        )
        try LatchCatalog.register(
            id: "intro.skip",
            role: "button",
            window: fixture.name,
            token: token
        )
        try LatchCatalog.register(
            id: "editor.title",
            role: "textfield",
            window: "other-\(fixture.name)",
            token: token
        )
        let status = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == fixture.name }
        )
        #expect(status.exists)
        #expect(status.visible)
        #expect(status.catalogNodes == 2)
    }

    @Test("a window with no content reports zero catalog nodes")
    func emptyWindowReportsZeroCatalogNodes() throws {
        let fixture = NamedWindowFixture(name: uniqueWindowName())
        defer { fixture.close() }
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.\(fixture.name)",
            role: "window",
            window: fixture.name,
            kind: .window,
            token: token
        )
        let status = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == fixture.name }
        )
        #expect(status.exists)
        #expect(status.catalogNodes == 0)
    }

    @Test("orderOut reports hidden and still exists")
    func orderOutReportsHiddenExisting() throws {
        let fixture = NamedWindowFixture(name: uniqueWindowName())
        defer { fixture.close() }
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.\(fixture.name)",
            role: "window",
            title: fixture.name,
            window: fixture.name,
            kind: .window,
            token: token
        )

        fixture.window.orderFrontRegardless()
        #expect(fixture.window.isVisible)
        let shown = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == fixture.name }
        )
        #expect(shown.exists)
        #expect(shown.visible)

        try LatchDefaultOps.orderOut(fixture.name)
        #expect(fixture.window.isVisible == false)
        LatchCatalog.syncWindows()
        let hidden = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == fixture.name }
        )
        #expect(hidden.visible == false)
        #expect(hidden.exists)
        #expect(try LatchCatalog.find(id: "window.\(fixture.name)").role == "window")
    }

    @Test("a named window that never orders front is not visible")
    func neverFrontWindowIsNotVisible() throws {
        let fixture = NamedWindowFixture(name: uniqueWindowName(), orderFront: false)
        defer { fixture.close() }
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.\(fixture.name)",
            role: "window",
            window: fixture.name,
            kind: .window,
            token: token
        )
        #expect(fixture.window.isVisible == false)
        let status = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == fixture.name }
        )
        #expect(status.exists)
        #expect(status.visible == false)
    }

    @Test("catalog window without AppKit row is not hidden")
    func missingAppKitWindowIsNotHidden() throws {
        let name = uniqueWindowName()
        let token = LatchCatalog.Token()
        try LatchCatalog.register(
            id: "window.\(name)",
            role: "window",
            window: name,
            kind: .window,
            token: token
        )
        let status = try #require(
            LatchDefaultOps.liveWindows().first { $0.name == name }
        )
        #expect(status.exists == false)
        #expect(status.visible == false)
    }

    @Test("syncWindows keeps an ordered-out named window")
    func syncWindowsKeepsOrderedOutWindow() {
        let fixture = NamedWindowFixture(name: uniqueWindowName())
        defer { fixture.close() }
        LatchCatalog.syncWindows()
        #expect(LatchCatalog.snapshot().contains { $0.id == "window.\(fixture.name)" })

        fixture.window.orderOut(nil)
        LatchCatalog.syncWindows()
        #expect(LatchCatalog.snapshot().contains { $0.id == "window.\(fixture.name)" })
        let status = LatchDefaultOps.liveWindows().first { $0.name == fixture.name }
        #expect(status?.exists == true)
        #expect(status?.visible == false)
    }

    private func uniqueWindowName() -> String {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        return "hide-\(suffix)"
    }
}

@MainActor
private final class NamedWindowFixture {
    let name: String
    let window: NSWindow

    init(name: String, orderFront: Bool = true) {
        let app = NSApplication.shared
        if !app.isRunning {
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
        }
        self.name = name
        let window = NSWindow(
            contentRect: offscreenRect(width: 200, height: 120),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.identifier = NSUserInterfaceItemIdentifier(name)
        window.title = name
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
        if orderFront {
            window.orderFrontRegardless()
        }
        self.window = window
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

/// Parked past every display edge: window ops and `cacheDisplay` screenshots
/// work on ordered windows, but a unit test must never cover the user's screen.
private func offscreenRect(width: CGFloat, height: CGFloat) -> NSRect {
    NSRect(x: -20000, y: -20000, width: width, height: height)
}
