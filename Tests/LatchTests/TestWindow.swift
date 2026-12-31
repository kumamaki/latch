import AppKit

/// A titled window that truly parks off-screen.
///
/// `NSWindow.init(contentRect:)` clamps titled windows back onto the visible
/// display, so unit-test fixtures must override `constrainFrameRect` and
/// re-apply the off-screen origin after initialization.
@MainActor
final class OffscreenTestWindow: NSWindow {
    static let parkedOrigin = NSPoint(x: -20_000, y: -20_000)

    convenience init(
        size: NSSize,
        styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
    ) {
        self.init(
            contentRect: NSRect(origin: Self.parkedOrigin, size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        setFrameOrigin(Self.parkedOrigin)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
