import CoreGraphics
import Foundation

#if os(macOS)
    import AppKit

    public typealias LatchPlatformWindow = NSWindow

    #if DEBUG
        typealias LatchPlatformView = NSView

        extension NSWindow {
            @MainActor
            var latchIsVisible: Bool {
                isVisible
            }

            @MainActor
            var latchBackingScale: CGFloat {
                backingScaleFactor
            }

            @MainActor
            var latchSortOrder: Int {
                windowNumber
            }
        }
    #endif
#elseif canImport(UIKit)
    import UIKit

    public typealias LatchPlatformWindow = UIWindow

    #if DEBUG
        typealias LatchPlatformView = UIView

        extension UIWindow {
            @MainActor
            var latchIsVisible: Bool {
                !isHidden && alpha > 0.01
            }

            @MainActor
            var latchBackingScale: CGFloat {
                if let scale = windowScene?.screen.scale, scale > 0 {
                    return scale
                }
                let displayScale = traitCollection.displayScale
                return displayScale > 0 ? displayScale : 1
            }

            @MainActor
            var latchSortOrder: Int {
                LatchUIWindowRegistry.sortOrder(for: self)
            }
        }

        @MainActor
        enum LatchUIWindowRegistry {
            private final class WeakWindowBox {
                weak var window: UIWindow?
                var name: String

                init(window: UIWindow, name: String) {
                    self.window = window
                    self.name = name
                }
            }

            private final class WeakOrderBox {
                weak var window: UIWindow?
                let order: Int

                init(window: UIWindow, order: Int) {
                    self.window = window
                    self.order = order
                }
            }

            private static var namesByWindow: [ObjectIdentifier: WeakWindowBox] = [:]
            private static var orderByWindow: [ObjectIdentifier: WeakOrderBox] = [:]
            private static var nextOrder = 1

            static func assign(name: String, to window: UIWindow) {
                pruneDead()
                _ = sortOrder(for: window)
                namesByWindow[ObjectIdentifier(window)] = WeakWindowBox(
                    window: window, name: name)
            }

            static func sortOrder(for window: UIWindow) -> Int {
                pruneDead()
                let key = ObjectIdentifier(window)
                if let existing = orderByWindow[key], existing.window === window {
                    return existing.order
                }
                let order = nextOrder
                nextOrder += 1
                orderByWindow[key] = WeakOrderBox(window: window, order: order)
                return order
            }

            static func explicitName(for window: UIWindow) -> String? {
                pruneDead()
                if let assigned = namesByWindow[ObjectIdentifier(window)]?.name,
                    !assigned.isEmpty
                {
                    return assigned
                }
                if let identifier = window.accessibilityIdentifier, !identifier.isEmpty {
                    return identifier
                }
                return nil
            }

            /// Logical catalog name for `window`. Explicitly named windows keep
            /// their name; when no window is named at all, the primary normal
            /// app window resolves as `"main"` so `syncWindows`, `queryWindows`,
            /// `wait window`, and `screenshot` agree.
            static func name(for window: UIWindow) -> String? {
                if let explicit = explicitName(for: window) {
                    return explicit
                }
                guard let fallback = defaultMainWindow(), fallback === window else {
                    return nil
                }
                return "main"
            }

            static func allWindows() -> [UIWindow] {
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows)
            }

            static func windowMatches(_ window: UIWindow, name target: String) -> Bool {
                name(for: window) == target
            }

            static func preferredWindow(named target: String) -> UIWindow? {
                let matches = allWindows().filter { windowMatches($0, name: target) }
                let visible = matches.filter(\.latchIsVisible)
                let pool = visible.isEmpty ? matches : visible
                if let key = pool.first(where: \.isKeyWindow) {
                    return key
                }
                return pool.min { sortOrder(for: $0) < sortOrder(for: $1) }
            }

            static func visibleWindowsInScene(of window: UIWindow) -> [UIWindow] {
                let sceneWindows = window.windowScene?.windows ?? [window]
                return
                    sceneWindows
                    .filter { $0.latchIsVisible && $0.bounds.width > 1 && $0.bounds.height > 1 }
                    .sorted { lhs, rhs in
                        if lhs.windowLevel != rhs.windowLevel {
                            return lhs.windowLevel.rawValue < rhs.windowLevel.rawValue
                        }
                        return sortOrder(for: lhs) < sortOrder(for: rhs)
                    }
            }

            private static func defaultMainWindow() -> UIWindow? {
                let windows = allWindows()
                if windows.contains(where: { explicitName(for: $0) != nil }) {
                    return nil
                }
                let normal = windows.filter { $0.windowLevel == .normal }
                let candidates = normal.isEmpty ? windows : normal
                return candidates.first(where: { $0.latchIsVisible && $0.isKeyWindow })
                    ?? candidates.first(where: \.latchIsVisible)
                    ?? candidates.first
            }

            private static func pruneDead() {
                namesByWindow = namesByWindow.filter { $0.value.window != nil }
                orderByWindow = orderByWindow.filter { $0.value.window != nil }
            }
        }
    #endif
#endif

#if DEBUG
    import ImageIO
    import UniformTypeIdentifiers

    extension LatchAXFrame {
        static let zero = Self(x: 0, y: 0, width: 0, height: 0)

        init(_ rect: CGRect) {
            if rect.isNull || rect.isInfinite {
                self = .zero
            } else {
                self = Self(
                    x: rect.origin.x,
                    y: rect.origin.y,
                    width: rect.size.width,
                    height: rect.size.height
                )
            }
        }
    }

    enum LatchPNG {
        static func encode(_ image: CGImage) throws -> Data {
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data,
                    UTType.png.identifier as CFString,
                    1,
                    nil
                )
            else {
                throw LatchError.screenshotFailed(reason: "Could not create PNG destination.")
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw LatchError.screenshotFailed(reason: "Could not encode PNG.")
            }
            return data as Data
        }
    }
#endif
