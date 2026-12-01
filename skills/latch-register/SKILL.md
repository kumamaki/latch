---
name: latch-register
description: Register a Latch catalog control on a SwiftUI or AppKit view. Use when adding .latch, making a button or field driveable, or when dump/find cannot see a control. Agent-agnostic — ask in chat if the id or view is missing.
---

# Register a Latch control

A control is driveable when it is on `LatchCatalog`. Press / set /
find never fall through to AX. SwiftUI `.accessibilityIdentifier`
is not enough.

Works in any coding agent. Shared rules: [docs/agent-contract.md](../../docs/agent-contract.md).

## Before you edit

If this thread does not already have **id**, **view kind** (button /
toggle / field / popup / row), **window name**, and **which file**, ask
in chat. Numbered options. Wait.

Do not invent an id. Do not register a parent stack because the control
was hard to find.

## Where

- Modifier: `Sources/Latch/LatchControl.swift` in the Latch repo
- Catalog: `LatchCatalog.swift`
- AppKit recycle: `LatchCatalog.Binding`

Put `.latch` on the interactive view, not a parent stack. The modifier
compiles in every build and self-gates — inert in Release, live in
DEBUG. Do not wrap it in `#if DEBUG`.

Mark the window root with `.latchWindow("main")`. That sets
`NSWindow.identifier` and registers `window.main`. Control `window:`
only nests a dump node; it does not create the window row.
SwiftUI `WindowGroup` may rewrite the identifier to `main-AppWindow-1`;
show / wait / dump still match as `main` while that scene has one
window. A second instance is listed as `main-AppWindow-2`. Short-name
commands follow the window on screen.

## Wrappers

| Need | Call | Kind |
|---|---|---|
| Window root | `.latchWindow("main")` | `window` |
| Host / label (dump only) | `.latch("id", role:title:window:)` | `label` |
| Button | `LatchButton("Save", id: "id") { … }` | `action` |
| Button-like control you don't build | `.latch("id", press: { … })` | `action` |
| Field | `.latch("id", text: $binding)` | `text` |
| Number field | `.latch("id", double: $binding)` | `double` |
| Switch | `.latch("id", bool: $binding)` | `bool` |
| Popup / option group | `.latch("id", selection: $binding)` | `enum` |
| Integer field | `.latch("id", integer: $binding)` | `int` |
| Time field | `.latch("id", time: $binding)` | `time` |
| Work days | `.latch("id", weekdays: $binding)` | `weekdays` |
| Unsigned field | `.latch("id", unsigned: $binding)` | `uint64` |
| Named row actions | `.latch("id", actions: […], press: { action in … })` | `action` |
| Sheet / popover / alert chrome | `.latch("id", role: "sheet", window:)` | `label` |
| Interior of that surface | `.latch("id", parent: "sheet.compose", …)` | same as the control |
| Shader-true renderable subtree | `LatchRenderable("id", window:) { … }` or `.latchRenderable("id") { … }` | `label` (`render`) |

`parent:` is a catalog id. Labeled dump nests the child under that
node. A missing parent stays at the window until it registers. Do not
parent across windows. `window:` still names the AppKit window.

Prefer `LatchButton` for a SwiftUI `Button`: it runs one action for the
human's click and the agent's press, and its catalog `enabled` follows
`.disabled(_:)`, so neither can drift. Keep `.latch(press:)` for a control
whose action you don't hold, such as a design-system component that owns
its own `Button`.

`enabled:` is live (`() -> Bool`). Pass `enabled: model.canSave` so
snapshot reads the current value. Press and set refuse while it is
false; find still returns the node. Optional `description:` is help
text. `CaseIterable` selections expose `choices`.

Bool / enum / int / double / time / weekdays / unsigned wrappers call
`LatchCatalog.parse*`. Do not invent encodings. Bad values throw
`invalidValue`. Use `value:` + `set:` when the host has no `Binding`.

```swift
Toggle("Dark mode", isOn: $dark)
    .latch("prefs.appearance.dark", title: "Dark mode", window: "main", bool: $dark)

LatchButton("Save", id: "editor.save", window: "main", action: save)
    .disabled(!canSave)

TextField("Title", text: $title)
    .latch("editor.title", title: "Title", window: "main", text: $title)

ComposeForm()
    .latch("sheet.compose", role: "sheet", title: "New note", window: "main")

TextField("Title", text: $draft)
    .latch(
        "composer.title",
        title: "Title",
        window: "main",
        parent: "sheet.compose",
        text: $draft
    )
```

## Lifetime

The modifier registers on appear and unregisters on disappear. Hidden or
off-tab controls must vanish. SwiftUI previews
(`XCODE_RUNNING_FOR_PREVIEWS=1`) do not register and do not bind the
socket.

A different role on an id another owner holds fails loud. Same role
may remount. A second window registering that id stays beside the one
on screen; find and set follow the on-screen window. Same owner may upsert.

`window:` is the catalog window name (`main`, `preferences`, …). It nests
the node in labeled dump.

## AppKit rows

Use `LatchCatalog.Binding` when a cell recycles. `publish` on reuse,
`clear` on teardown. Do not leave a stale id on a recycled row.

## Find what is missing

With the Debug app running, measure the gap instead of hunting for it:

```sh
bash <latch>/cli/latch.sh --app <slug> coverage <window>
```

`unprobed` lists registered ids the probe cannot see, so trust `uncovered`
only as a lower bound while that list is not empty. Each `uncovered` row is a button, field, or switch the app shows that no
id drives. `near` names the smallest registered id around it, which is
often the parent stack that was registered by mistake. Register the
control, rebuild, and run it again until the list holds only chrome the
agent does not need.

## After

If the project has a drive runbook (AGENTS.md Latch section or a copied
`latch-drive` skill), add the new id there. Do not create a vendor skill
folder that does not exist.

## Do not

- Add AX pins instead of registering.
- Swallow parse errors or accept `yes` / `1` / `on` for bools.
- Register live telemetry.
- Put product behavior behind the catalog. Handlers call the same
  view-model / press path as the human control.
