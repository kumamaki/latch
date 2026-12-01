import SwiftUI

/// A `Button` whose catalog press is its own action.
///
/// `.latch(id, press:)` on a `Button` repeats the action, and its
/// `enabled:` repeats the button's `.disabled` rule. Two copies drift: an
/// agent's press runs code the human's click no longer runs, or a disabled
/// button still accepts a press. `LatchButton` writes each once. The press
/// calls the same action, and the catalog's `enabled` follows the
/// environment's `isEnabled`, so `.disabled(_:)` on the button (or any
/// ancestor) refuses the press too.
///
/// ```swift
/// LatchButton("Save", id: "editor.save", window: "main", action: save)
///     .disabled(!canSave)
/// ```
///
/// Style it like any `Button`: `.buttonStyle`, `.keyboardShortcut` and
/// accessibility modifiers reach the button inside.
public struct LatchButton<Label: View>: View {
    private let id: String
    private let role: String
    private let title: String?
    private let description: String?
    private let window: String?
    private let parent: String?
    private let action: () -> Void
    private let label: Label

    @Environment(\.isEnabled) private var isEnabled

    public init(
        id: String,
        role: String = "button",
        title: String? = nil,
        description: String? = nil,
        window: String? = nil,
        parent: String? = nil,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.id = id
        self.role = role
        self.title = title
        self.description = description
        self.window = window
        self.parent = parent
        self.action = action
        self.label = label()
    }

    public var body: some View {
        Button(action: action) { label }
            .latch(
                id,
                role: role,
                title: title,
                description: description,
                enabled: isEnabled,
                window: window,
                parent: parent,
                press: action
            )
    }
}

extension LatchButton where Label == Text {
    /// A text button whose literal title localizes like `Button`'s; the
    /// catalog title is the localized string.
    public init(
        _ titleResource: LocalizedStringResource,
        id: String,
        role: String = "button",
        description: String? = nil,
        window: String? = nil,
        parent: String? = nil,
        action: @escaping () -> Void
    ) {
        self.init(
            id: id, role: role, title: String(localized: titleResource),
            description: description, window: window, parent: parent, action: action
        ) {
            Text(titleResource)
        }
    }

    /// A text button whose title shows verbatim; the catalog title is the
    /// same string.
    public init<S: StringProtocol>(
        _ title: S,
        id: String,
        role: String = "button",
        description: String? = nil,
        window: String? = nil,
        parent: String? = nil,
        action: @escaping () -> Void
    ) {
        let title = String(title)
        self.init(
            id: id, role: role, title: title, description: description, window: window,
            parent: parent, action: action
        ) {
            Text(verbatim: title)
        }
    }
}
