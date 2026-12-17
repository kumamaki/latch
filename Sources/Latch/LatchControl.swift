import SwiftUI

#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// Registers a catalog entry for the lifetime of this view.
///
/// Compiles in Release. The DEBUG socket is separate (`Latch.start`).
public struct LatchControl: ViewModifier {
    private let id: String
    private let role: String
    private let title: String?
    private let description: String?
    private let value: () -> String?
    private let enabled: () -> Bool
    private let actions: [String]
    private let window: String?
    private let parent: String?
    private let kind: LatchCatalog.Kind?
    private let choices: [String]?
    private let press: ((String?) throws -> Void)?
    private let set: ((String) throws -> Void)?
    #if DEBUG
        @Environment(\.isLatchRendering) private var isLatchRendering
        @State private var token = LatchCatalog.Token()
        @State private var mount = Mount()

        private final class Mount {
            // The probe, not its window: SwiftUI can flush the probe's last
            // update while the window is deallocating, and a weak store to a
            // deallocating object aborts. The probe is alive whenever it reports.
            weak var probe: LatchPlatformView?
            var host: ObjectIdentifier?
            var registeredID: String?
        }
    #endif

    public init(
        id: String,
        role: String,
        title: String? = nil,
        description: String? = nil,
        value: @escaping () -> String? = { nil },
        enabled: @escaping () -> Bool = { true },
        actions: [String] = [],
        window: String? = nil,
        parent: String? = nil,
        kind: LatchCatalog.Kind? = nil,
        choices: [String]? = nil,
        press: ((String?) throws -> Void)? = nil,
        set: ((String) throws -> Void)? = nil
    ) {
        self.id = id
        self.role = role
        self.title = title
        self.description = description
        self.value = value
        self.enabled = enabled
        self.actions = actions
        self.window = window
        self.parent = parent
        self.kind = kind
        self.choices = choices
        self.press = press
        self.set = set
    }

    /// Registers with the DEBUG catalog. In Release the modifier is a
    /// pass-through — the catalog impl is compiled out.
    public func body(content: Content) -> some View {
        #if DEBUG
            if isLatchRendering {
                content
            } else {
                let isEnabled = enabled()
                let currentValue = value()
                content
                    .background {
                        LatchControlProbe { window, probe in
                            report(host: window, probe: probe)
                        }
                        .accessibilityHidden(true)
                    }
                    .onAppear { publish(host: nil) }
                    .onChange(of: id) { _, _ in publish(host: nil) }
                    .onChange(of: role) { _, _ in publish(host: nil) }
                    .onChange(of: title) { _, _ in publish(host: nil) }
                    .onChange(of: description) { _, _ in publish(host: nil) }
                    .onChange(of: actions) { _, _ in publish(host: nil) }
                    .onChange(of: window) { _, _ in publish(host: nil) }
                    .onChange(of: parent) { _, _ in publish(host: nil) }
                    .onChange(of: isEnabled) { _, _ in publish(host: nil) }
                    .onChange(of: currentValue) { _, _ in publish(host: nil) }
                    .onDisappear {
                        LatchCatalog.unregister(id: mount.registeredID ?? id, token: token)
                        mount.registeredID = nil
                    }
            }
        #else
            content
        #endif
    }

    #if DEBUG
        private func report(host: LatchPlatformWindow?, probe: LatchPlatformView?) {
            guard !Latch.isPreviewProcess else { return }
            guard let host else {
                LatchCatalog.setFrameSource(id: id, token: token, view: nil)
                mount.probe = nil
                mount.host = nil
                return
            }
            LatchCatalog.setFrameSource(id: id, token: token, view: probe)
            mount.probe = probe
            let identity = ObjectIdentifier(host)
            guard identity != mount.host else { return }
            mount.host = identity
            publish(host: host)
        }

        private func publish(host: LatchPlatformWindow?) {
            guard !Latch.isPreviewProcess else { return }
            if let registeredID = mount.registeredID, registeredID != id {
                LatchCatalog.unregister(id: registeredID, token: token)
                mount.registeredID = nil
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
                    host: host ?? mount.probe?.window,
                    press: press,
                    set: set
                )
                mount.registeredID = id
            } catch {
                assertionFailure("Latch catalog: \(error)")
            }
        }
    #endif
}

#if DEBUG
    @MainActor
    private struct LatchProbeReporter {
        private var lastWindow: ObjectIdentifier?
        private var hasFrameSource = false

        mutating func report(
            window: LatchPlatformWindow?,
            view: LatchPlatformView,
            force: Bool,
            onReport: ((LatchPlatformWindow?, LatchPlatformView?) -> Void)?
        ) {
            guard !Latch.isPreviewProcess else { return }
            guard let window else {
                if lastWindow != nil || hasFrameSource {
                    lastWindow = nil
                    hasFrameSource = false
                    onReport?(nil, nil)
                }
                return
            }
            let identity = ObjectIdentifier(window)
            let hasUsableBounds = view.bounds.width >= 1 && view.bounds.height >= 1
            guard force || identity != lastWindow || (hasUsableBounds && !hasFrameSource)
            else { return }
            lastWindow = identity
            if hasUsableBounds { hasFrameSource = true }
            onReport?(window, view)
        }
    }

    #if os(macOS)
        struct LatchControlProbe: NSViewRepresentable {
            var onReport: (NSWindow?, NSView?) -> Void

            func makeNSView(context: Context) -> ProbeView {
                let view = ProbeView()
                view.onReport = onReport
                return view
            }

            func updateNSView(_ view: ProbeView, context: Context) {
                view.onReport = onReport
                view.report(force: true)
            }

            final class ProbeView: NSView {
                var onReport: ((NSWindow?, NSView?) -> Void)?
                private var reporter = LatchProbeReporter()

                override func viewDidMoveToWindow() {
                    super.viewDidMoveToWindow()
                    report()
                }

                override func layout() {
                    super.layout()
                    report()
                }

                /// A background probe must not eat clicks meant for the
                /// control it measures.
                override func hitTest(_ point: NSPoint) -> NSView? {
                    nil
                }

                func report(force: Bool = false) {
                    reporter.report(
                        window: window, view: self, force: force, onReport: onReport)
                }
            }
        }
    #elseif canImport(UIKit)
        struct LatchControlProbe: UIViewRepresentable {
            var onReport: (UIWindow?, UIView?) -> Void

            func makeUIView(context: Context) -> ProbeView {
                let view = ProbeView()
                view.isUserInteractionEnabled = false
                view.backgroundColor = .clear
                view.onReport = onReport
                return view
            }

            func updateUIView(_ view: ProbeView, context: Context) {
                view.onReport = onReport
                view.report(force: true)
            }

            final class ProbeView: UIView {
                var onReport: ((UIWindow?, UIView?) -> Void)?
                private var reporter = LatchProbeReporter()

                override func didMoveToWindow() {
                    super.didMoveToWindow()
                    report()
                }

                override func layoutSubviews() {
                    super.layoutSubviews()
                    report()
                }

                override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                    nil
                }

                func report(force: Bool = false) {
                    reporter.report(
                        window: window, view: self, force: force, onReport: onReport)
                }
            }
        }
    #endif
#endif

extension View {
    /// Host / label: visible in dump, no press or set.
    public func latch(
        _ id: String,
        role: String,
        title: String? = nil,
        description: String? = nil,
        value: @escaping @autoclosure () -> String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: role,
                title: title,
                description: description,
                value: value,
                enabled: enabled,
                window: window,
                parent: parent,
                kind: .label
            )
        )
    }

    /// Button / chrome: press with no named actions.
    public func latch(
        _ id: String,
        role: String = "button",
        title: String? = nil,
        description: String? = nil,
        value: @escaping @autoclosure () -> String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        press: @escaping () -> Void
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: role,
                title: title,
                description: description,
                value: value,
                enabled: enabled,
                actions: ["press"],
                window: window,
                parent: parent,
                kind: .action,
                press: { _ in press() }
            )
        )
    }

    /// Field: `Binding<String>`.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        text: Binding<String>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "textfield",
                title: title,
                description: description,
                value: { text.wrappedValue },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .text,
                set: { text.wrappedValue = $0 }
            )
        )
    }

    /// Field: live value + set into the view model.
    public func latch(
        _ id: String,
        role: String = "textfield",
        title: String? = nil,
        description: String? = nil,
        value: @escaping () -> String?,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        set: @escaping (String) throws -> Void
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: role,
                title: title,
                description: description,
                value: value,
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .text,
                set: { try set($0) }
            )
        )
    }

    /// Switch / checkbox: `true` / `false`.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        bool: Binding<Bool>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "checkbox",
                title: title,
                description: description,
                value: { LatchCatalog.formatBool(bool.wrappedValue) },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .bool,
                set: { bool.wrappedValue = try LatchCatalog.parseBool(id: id, $0) }
            )
        )
    }

    /// Popup / option group: enum rawValue.
    public func latch<Value: RawRepresentable>(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        selection: Binding<Value>
    ) -> some View where Value.RawValue == String {
        modifier(
            LatchControl(
                id: id,
                role: "popup",
                title: title,
                description: description,
                value: { selection.wrappedValue.rawValue },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .enum,
                set: {
                    selection.wrappedValue = try LatchCatalog.parseEnum(id: id, $0)
                }
            )
        )
    }

    /// Popup / option group: enum rawValue plus `CaseIterable` choices.
    public func latch<Value: RawRepresentable & CaseIterable>(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        selection: Binding<Value>
    ) -> some View where Value.RawValue == String {
        modifier(
            LatchControl(
                id: id,
                role: "popup",
                title: title,
                description: description,
                value: { selection.wrappedValue.rawValue },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .enum,
                choices: LatchCatalog.enumChoices(Value.self),
                set: {
                    selection.wrappedValue = try LatchCatalog.parseEnum(id: id, $0)
                }
            )
        )
    }

    /// Number field: decimal integer.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        integer: Binding<Int>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "textfield",
                title: title,
                description: description,
                value: { String(integer.wrappedValue) },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .int,
                set: { integer.wrappedValue = try LatchCatalog.parseInt(id: id, $0) }
            )
        )
    }

    /// Number field: floating-point.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        double: Binding<Double>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "textfield",
                title: title,
                description: description,
                value: { String(double.wrappedValue) },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .double,
                set: {
                    double.wrappedValue = try LatchCatalog.parseDouble(id: id, $0)
                }
            )
        )
    }

    /// Time field: `HH:MM` 24h.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        time: Binding<(hour: Int, minute: Int)>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "textfield",
                title: title,
                description: description,
                value: {
                    LatchCatalog.formatTime(
                        hour: time.wrappedValue.hour,
                        minute: time.wrappedValue.minute
                    )
                },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .time,
                set: { time.wrappedValue = try LatchCatalog.parseTime(id: id, $0) }
            )
        )
    }

    /// Work-day field: `monday,tuesday`.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        weekdays: Binding<Set<String>>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "textfield",
                title: title,
                description: description,
                value: {
                    LatchCatalog.formatWeekdays(Array(weekdays.wrappedValue))
                },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .weekdays,
                choices: LatchCatalog.weekdayNames,
                set: {
                    weekdays.wrappedValue = try LatchCatalog.parseWeekdays(id: id, $0)
                }
            )
        )
    }

    /// Number field: unsigned integer.
    public func latch(
        _ id: String,
        title: String? = nil,
        description: String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        window: String? = nil,
        parent: String? = nil,
        unsigned: Binding<UInt64>
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: "textfield",
                title: title,
                description: description,
                value: { String(unsigned.wrappedValue) },
                enabled: enabled,
                actions: ["set"],
                window: window,
                parent: parent,
                kind: .uint64,
                set: {
                    unsigned.wrappedValue = try LatchCatalog.parseUInt64(id: id, $0)
                }
            )
        )
    }

    /// Row / control with named actions.
    public func latch(
        _ id: String,
        role: String,
        title: String? = nil,
        description: String? = nil,
        value: @escaping @autoclosure () -> String? = nil,
        enabled: @escaping @autoclosure () -> Bool = true,
        actions: [String],
        window: String? = nil,
        parent: String? = nil,
        press: @escaping (String?) throws -> Void
    ) -> some View {
        modifier(
            LatchControl(
                id: id,
                role: role,
                title: title,
                description: description,
                value: value,
                enabled: enabled,
                actions: actions,
                window: window,
                parent: parent,
                kind: .action,
                press: press
            )
        )
    }
}
