import AppKit
import Testing

@testable import Latch

@Suite(.serialized)
@MainActor
struct LatchAXTests {
    @Test("window children include toolbar AX after contentView")
    func windowChildrenIncludeToolbar() {
        let fixture = ChromeWindowFixture()
        defer { fixture.close() }

        let children = LatchAX.children(of: .window(fixture.window))
        #expect(children.count > 1)
        if let content = fixture.window.contentView {
            #expect(children.first?.object === content)
        }

        let nodes = descendants(of: .window(fixture.window))
        #expect(nodes.contains { $0.roleName == "toolbar" || $0.title == "Save" })
        #expect(
            nodes.contains { node in
                (node.roleName == "button" || node.title == "Save")
                    && node.frame.width > 0 && node.frame.height > 0
            })
    }

    @Test("unlabeled dump lists toolbar children with frames")
    func dumpListsToolbar() throws {
        let fixture = ChromeWindowFixture()
        defer { fixture.close() }

        let root = try LatchAX.dump(windowName: "main")
        let nodes = flatten(root)
        #expect(nodes.contains { $0.role == "toolbar" || $0.title == "Save" })
        #expect(
            nodes.contains { node in
                (node.role == "button" || node.title == "Save")
                    && node.frame.width > 0 && node.frame.height > 0
            })
    }

    @Test("dismiss with no dialog fails loud")
    func dismissWithoutDialogFails() {
        do {
            try LatchAX.dismiss()
            Issue.record("expected noSystemDialog")
        } catch let error as LatchError {
            guard case .noSystemDialog = error else {
                Issue.record("expected noSystemDialog, got \(error)")
                return
            }
            #expect(error.description.contains("No system dialog to dismiss"))
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
    }

    @Test("unlabeled dump keeps staticText copy outside chrome")
    func dumpKeepsStaticText() throws {
        let fixture = CopyFixture()
        defer { fixture.close() }

        let nodes = flatten(try LatchAX.dump(windowName: "main"))
        #expect(
            nodes.contains {
                $0.role == "statictext" && $0.value == "Active · OAuth"
            })
        #expect(
            !nodes.contains {
                $0.title == "Section" || $0.value == "Section"
            })
    }

    @Test("unlabeled dump survives non-string AX titles and ObjC exceptions")
    func dumpSurvivesMalformedAndThrowingAXObjects() throws {
        let fixture = HostileAXFixture()
        defer { fixture.close() }

        let nodes = flatten(try LatchAX.dump(windowName: "main"))
        #expect(
            nodes.contains {
                $0.role == "statictext" && $0.value == "Still reachable"
            })
    }
}

@MainActor
private final class ChromeWindowFixture {
    private let owner = SaveToolbarOwner()
    let window: NSWindow

    init() {
        _ = NSApplication.shared
        let window = OffscreenTestWindow(
            size: NSSize(width: 420, height: 240),
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        )
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.title = "Notes"
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 240))

        let toolbar = NSToolbar(identifier: "latch.chrome")
        toolbar.delegate = owner
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        self.window = window
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

private final class SaveToolbarOwner: NSObject, NSToolbarDelegate {
    let save = NSToolbarItem.Identifier("save")

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [save]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [save]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Save"
        item.toolTip = "Save"
        let button = NSButton(title: "Save", target: nil, action: nil)
        button.bezelStyle = .texturedRounded
        item.view = button
        return item
    }
}

@MainActor
private func descendants(of lens: Lens, depth: Int = 0) -> [Lens] {
    guard depth < 8 else { return [] }
    var nodes: [Lens] = []
    for child in LatchAX.children(of: lens) {
        nodes.append(child)
        nodes.append(contentsOf: descendants(of: child, depth: depth + 1))
    }
    return nodes
}

private func flatten(_ node: LatchAXNode) -> [LatchAXNode] {
    [node] + node.children.flatMap(flatten)
}

@MainActor
private final class CopyFixture {
    let window: NSWindow

    init() {
        _ = NSApplication.shared
        let window = OffscreenTestWindow(
            size: NSSize(width: 420, height: 240),
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        )
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.title = "Notes"
        window.isReleasedWhenClosed = false
        window.contentView = CopyView(
            frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        self.window = window
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

private final class CopyView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(StaticTextView())
        addSubview(LabeledView())
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

private final class StaticTextView: NSView {
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { "Active · OAuth" }
}

private final class LabeledView: NSView {
    override func accessibilityLabel() -> String? { "Section" }
}

@MainActor
private final class HostileAXFixture {
    let window: NSWindow

    init() {
        _ = NSApplication.shared
        let window = OffscreenTestWindow(
            size: NSSize(width: 420, height: 240),
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        )
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.title = "Hostile"
        window.isReleasedWhenClosed = false
        window.contentView = HostileAXContainerView(
            frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        self.window = window
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

private final class HostileAXContainerView: NSView {
    private let malformedChild = NonStringTitleAXObject()
    private let throwingChild = ThrowingAXObject()
    private let healthyChild = ReachableStaticTextView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(healthyChild)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func accessibilityChildren() -> [Any]? {
        [malformedChild, throwingChild, healthyChild]
    }
}

private final class NonStringTitleAXObject: NSObject {
    @objc func accessibilityTitle() -> AnyObject {
        NSNumber(value: 42)
    }

    @objc func accessibilityLabel() -> AnyObject {
        NSNull()
    }

    @objc func accessibilityRole() -> AnyObject {
        NSNumber(value: 7)
    }
}

private final class ThrowingAXObject: NSObject {
    @objc func accessibilityTitle() -> AnyObject? {
        NSException(name: .invalidArgumentException, reason: "boom").raise()
        return nil
    }

    @objc func accessibilityChildren() -> AnyObject? {
        NSException(name: .internalInconsistencyException, reason: "boom").raise()
        return nil
    }
}

private final class ReachableStaticTextView: NSView {
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { "Still reachable" }
}
