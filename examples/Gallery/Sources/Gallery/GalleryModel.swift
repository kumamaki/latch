import AppKit
import Observation

@MainActor
@Observable
final class GalleryModel {
    enum Tab: String, CaseIterable, Identifiable {
        case showcase
        case interactions
        case capture

        var id: String { rawValue }

        var title: String {
            switch self {
            case .showcase: "Showcase"
            case .interactions: "Interactions"
            case .capture: "Capture"
            }
        }
    }

    struct Item: Identifiable, Hashable {
        let id: Int
        var title: String
    }

    struct MenuRow: Identifiable, Hashable {
        let id: String
        let title: String
        var isEnabled = true
        var opensSubmenu = false
    }

    enum Menu: Equatable {
        case closed
        case open
        case submenu
    }

    static let menuRows = [
        MenuRow(id: "open", title: "Open"),
        MenuRow(id: "copy", title: "Copy link"),
        MenuRow(id: "move", title: "Move to", opensSubmenu: true),
        MenuRow(id: "delete", title: "Delete", isEnabled: false),
    ]
    static let submenuRows = [
        MenuRow(id: "inbox", title: "Inbox"),
        MenuRow(id: "archive", title: "Archive"),
    ]

    var activeTab: Tab = .showcase

    // Showcase tab state
    var items = (1...60).map { Item(id: $0, title: "Item \($0)") }
    var selectedID: Int?
    var pinned: [String] = []
    var menu = Menu.closed
    var lastAction = "none"
    /// The row being confirmed, for the few frames before the menu closes.
    var flash: String?
    var composing = false
    var draft = ""
    var panelPings = 0
    /// The floating panel is AppKit; the model only flips its published state.
    @ObservationIgnored var panel: FloatingPanel?
    /// Set by the list view; there is no catalog verb for scrolling.
    @ObservationIgnored var scrollToEnd: () -> Void = {}

    // Interactions tab state
    var gesture = "0"
    var gestureFrame = ""
    var binSource = "token"
    var binDest = ""
    var binRow = "idle"
    var flip = "a"
    var chord = "idle"
    var isAppActive = "false"

    // Capture & Alerts tab state
    var nsAlertOutcome = "idle"
    var swiftUIAlertPresented = false
    var swiftUIAlertOutcome = "idle"
    var captureTick = 0
    var captureProgress = 0.25

    var selectedTitle: String {
        items.first { $0.id == selectedID }?.title ?? "none"
    }

    func select(_ id: Int) {
        selectedID = id
    }

    func add(title: String) {
        let next = (items.map(\.id).max() ?? 0) + 1
        items.append(Item(id: next, title: title))
        selectedID = next
    }

    func pin(_ text: String) {
        pinned.append(text)
    }

    func openMenu() {
        menu = .open
    }

    func dismissMenu() {
        menu = .closed
    }

    func openPanel() {
        if panel == nil { panel = FloatingPanel(model: self) }
        panel?.show()
    }

    func panelPing() {
        panelPings += 1
    }

    /// A row flashes for a moment, then the menu closes. The flash is too
    /// short to poll for, which is why the rows record value history.
    func perform(_ row: MenuRow) {
        if row.opensSubmenu {
            menu = .submenu
            return
        }
        flash = row.id
        lastAction = row.id
        _ = Task {
            try await Task.sleep(for: .milliseconds(120))
            flash = nil
            menu = .closed
        }
    }

    func receiveBinItem(_ item: String) {
        binDest = item
        binSource = ""
    }

    /// Walks `flip` a → b → c, `gap` apart. Each step is its own
    /// main-actor turn, so a short gap outruns any poll.
    func runFlip(gap: Duration) {
        flip = "a"
        _ = Task {
            for step in ["b", "c"] {
                try await Task.sleep(for: gap)
                flip = step
            }
        }
    }

    func presentNSAlert(in window: NSWindow?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Failed"
        alert.informativeText = "Token expired"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        nsAlertOutcome = "open"
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                self.nsAlertOutcome = response == .alertFirstButtonReturn ? "ok" : "cancel"
            }
        }
    }

    func pulseCapture() {
        _ = Task {
            for _ in 0..<8 {
                captureTick += 1
                try? await Task.sleep(for: .milliseconds(45))
            }
        }
    }
}
