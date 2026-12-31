# Latch

Latch lets a coding agent drive your live macOS or iOS Simulator app
through controls the app registers itself. No computer use. No Screen
Recording. No Accessibility grants.

```swift
import Latch

#if DEBUG
    Latch.start(app: "notes")   // DEBUG-only socket for an outside agent
#endif

Toggle("Dark mode", isOn: $dark)
    .latch("prefs.appearance.dark", bool: $dark)

LatchButton("New", id: "editor.new") { composing = true }

NotesRoot()
    .latchWindow("main")
```

A real run against `examples/Gallery`, recorded by `LatchE2E` (generated
by `just demo-transcript`, never edited by hand):

<!-- demo:start -->
```text
Select a row in the AppKit list
  expect item.row.7 to appear  pass
  axPress item.row.7  ->  changed inspector.title, selection.card
  expect selection.card value Item 7  pass

Drop a file onto the tray, no pointer involved
  axDrag tray.source->tray.target  ->  changed tray.target
  expect tray.target value report.pdf  pass

Open the context menu and try a disabled row
  mouseClick selection.card  ->  added menu, menu.row.copy, menu.row.delete, menu.row.move, menu.row.open
  expect menu to appear  pass
  axPress  refused: Latch server error (unavailable): Catalog entry menu.row.delete is disabled.
  axPress menu.row.move  ->  added menu.row.archive, menu.row.inbox, menu.submenu; removed menu, menu.row.copy, menu.row.delete, menu.row.move, menu.row.open
  keyPress main:escape  ->  removed menu.row.archive, menu.row.inbox, menu.submenu
  expect menu.submenu to be absent  pass
```
<!-- demo:end -->

From this repo, with Notes running (`just demo`):

```sh
examples/Notes/latch.sh doctor
examples/Notes/latch.sh wait boot --state ready
examples/Notes/latch.sh window show main
examples/Notes/latch.sh catalog
examples/Notes/latch.sh ax set prefs.appearance.dark true
examples/Notes/latch.sh wait ax prefs.appearance.dark --value true
examples/Notes/latch.sh ax press editor.new
examples/Notes/latch.sh ax set composer.title Hello
examples/Notes/latch.sh wait ax composer.save --enabled
examples/Notes/latch.sh ax press composer.save
examples/Notes/latch.sh screenshot main
examples/Notes/latch.sh screenshot main --frame white --padding 48
examples/Notes/latch.sh record main --duration 2 --fps 30
```

Your app should have the same named command. Put a thin wrapper at
`latch.sh` that execs Latch's kernel client. Do not paste the kernel
into that wrapper. `examples/Notes/latch.sh` is the recipe.

`--app` is optional once a `.latch.json` of `{"app":"notes"}` sits in
the project (or an ancestor). `examples/Notes` ships one. Keep the
`--app` form when no slug file exists.

## The problem

You build a macOS or iOS app with a coding agent. The agent writes a view,
builds, and launches. Now it needs to check its work: press the button
it just wired, flip the toggle, read the field back. Neither platform gives
it a good way to reach the running app.

## Why the usual routes disappoint

**Computer use.** Screenshot-and-click automation needs Screen Recording
and Accessibility grants, and it moves your real pointer while you work.
The agent guesses coordinates from pixels, so a resize or a theme change
breaks the run. A picture of a toggle also hides the one thing the agent
needs, the bound value.

**Out-of-process accessibility.** macOS gates `AXUIElement` behind an
Accessibility grant per host binary. Every terminal and every IDE the
agent runs from needs its own approval. Past the grant, SwiftUI's AX
tree is unstable and mostly unlabeled. `.accessibilityIdentifier` often
fails to surface where you expect, and what a press reaches depends on
what the framework happens to expose that release.

**XCUITest.** The supported automation path launches a fresh app
instance under a test runner. The agent cannot poke the copy of the app
already on your screen. Each interaction costs a test bundle run, and an
exploratory session costs many.

**Hand-rolled debug IPC.** A custom socket or URL scheme works until it
grows into a second, undocumented API surface.

## What Latch does instead

Latch runs inside the app, so the app reports on itself and drives
itself.

- **The catalog is the model.** You register each control under a stable
  id with the `.latch` modifier. A control is driveable when it is
  registered. `.accessibilityIdentifier` alone is not enough.
- **Press and set call your handlers.** A registered handler is the same
  code path the human control uses. Latch synthesizes nothing from
  pixels or AX guesses.
- **The driving surface is DEBUG-only.** `Latch.start` binds a unix
  socket in Debug builds. `.latch` and the catalog calls compile in
  every build. Release registration is a no-op: `snapshot()` is empty
  and `press` / `set` / `find` throw `notFound`. The socket, AX probe,
  screenshot, and token compile only in Debug.
- **Auth is a file.** A `0600` token sits next to the socket. Same user,
  same machine, no network, no Keychain, no pairing UI, no TCC prompt.
- **One request, one response.** The CLI speaks newline-JSON over the
  socket. Waiting and polling live in the CLI, never in the server.
- **Screenshots and video stay in-process.** `ScreenCaptureKit` scoped to
  `SCShareableContent.currentProcess` on macOS (title bar, toolbar,
  Liquid Glass, and Metal included) and `drawHierarchy` on iOS render
  this app's own window frames to PNG or `.mp4`, or crop to one
  registered catalog element. Screen Recording permission never comes
  up. For screenshots, optional `--frame white|black` adds rounded
  corners and a matching matte; `--padding <points>` sets its width (32
  points by default, 0–256). Padding alone uses white. Plain captures
  stay unstyled. For video, `record start` / `record stop` (or
  `record <window> --duration <seconds>`) encodes H.264 or HEVC `.mp4`
  clips off the main thread at 1–60 fps.
- **AX is a probe (macOS).** An unlabeled `ax dump` walks the in-process AX tree
  for orientation. Press, set, and find never fall through to it. A miss
  means register the control. `mouse click` and `mouse drag` are the
  third channel: the id is registered, and they send a real `NSEvent` —
  a click aims at the `.latch` view's live geometry (the same source
  element screenshots use, so rows inside floating panels resolve) or
  the accessibility frame when there is no probe; a drag aims at the
  accessibility frame — so behavior
  that only lives in event dispatch —
  outside-click dismissal, right-click menus, drags — is testable.
  `mouse drag` aims at an inset clear of labeled children and leaves
  the pointer where it is. To move something between two controls, use
  `ax drag`: the source declares its payload, the destination its drop,
  and Latch hands one to the other with no pointer and no focus.
  `mouse drag-session` is the escape hatch for proving the real
  `draggable` wiring: the pointer tracks the drag and returns, the left
  button is posted for the gesture, and the app has to already be in
  front. It is hidden from the default `--help` and requires
  `--allow-intrusive-mouse-takeover` — use it only with explicit user
  permission or inside an isolated VM. `ax dismiss`
  presses the frontmost system alert in this app (NSAlert, SwiftUI
  `.alert`). Named dump nests that
  sheet under the window so the alert copy is readable.

Encodings fail loud. A bool is `true` or `false` on the wire; `yes`,
`1`, and `on` are errors, so an agent learns the contract instead of
guessing synonyms.

## What you get

| Piece | Role |
|---|---|
| `Latch` Swift package | Host: catalog, DEBUG socket, in-process AX probe, screenshot, recording, SwiftUI `.latch` |
| `cli/latch.sh` | Kernel CLI (newline-JSON over the socket) |
| `examples/Notes/latch.sh` | Project CLI: execs the kernel client, cd's so `.latch.json` resolves |
| `skills/` | Agent-agnostic runbooks: setup, register, audit, diagnose, drive |
| `docs/` | Wire protocol, in-process API, agent contract |

Product verbs (`add-note`, `seed`) stay in your app. The kernel knows
ping, boot, windows, `ax *` (`ax find <id> --history` returns the values an
opted-in id published), `mouseClick`, `keyPress`, `mouseDrag`, `mouseDragSession`,
screenshot, `render`, `recordStart`, and `recordStop`, and nothing else.

## Quick start

1. Add the package to your app target. The product name is `Latch`
   (capital L), not `latch`.

   Xcode: File → Add Package Dependencies →
   `https://github.com/kumamaki/latch`

   SwiftPM:

   ```swift
   .package(url: "https://github.com/kumamaki/latch", from: "1.0.0")
   // target dependency:
   .product(name: "Latch", package: "Latch")
   ```

2. Bind the socket at Debug boot.

   ```swift
   #if DEBUG
       Latch.start(app: "notes")
   #endif
   ```

3. Mark the window root, then register a control on the interactive
   view, without `#if DEBUG`.

   ```swift
   NotesRoot()
       .latchWindow("main")

   Button("New") { composing = true }
       .latch("editor.new", title: "New", window: "main") {
           composing = true
       }
   ```

4. Add a project CLI. `examples/Notes/latch.sh` is the recipe: exec
   Latch's kernel client, `cd` next to `.latch.json`.

   Path package: point `root` at the Latch checkout you added.
   Git package: copy `cli/latch.sh` once to `scripts/latch`, then exec
   that file. Do not paste kernel envelopes into your wrapper.

5. Run the Debug app, then drive it.

   ```sh
   examples/Notes/latch.sh doctor
   examples/Notes/latch.sh wait boot --state ready
   examples/Notes/latch.sh window show main
   examples/Notes/latch.sh ax press editor.new
   ```

`just demo` launches `examples/Notes`, a one-window host. `just demo
gallery` launches `examples/Gallery`: two windows, a sheet, recycled
AppKit rows, drag and drop, a custom context menu, system alerts, and
live capture and render views. For a guided install, point your agent at
[docs/agent-setup.md](docs/agent-setup.md).

## In-app assistants

An assistant that lives inside the app skips the socket:

```swift
let nodes = Latch.snapshot()
try Latch.set(id: "prefs.appearance.dark", value: "true")
try Latch.press(id: "editor.save")
try Latch.dismiss()
```

The in-process API drives DEBUG builds: development runs, tests,
internal tools. The model only sees what you registered, and hidden
views vanish from the snapshot. `Latch.dismiss` is chrome for a system
dialog, not a catalog press. Release registration is a no-op —
`snapshot()` is empty and `press` / `set` / `find` throw `notFound`.
A production assistant needs its own drive path; Latch does not ship
one. See [docs/in-process.md](docs/in-process.md).

## Value history and LatchE2E

Polling misses a state that lasts a few milliseconds. Opt ids in by prefix
and read back what they published:

```swift
Latch.start(app: "myapp", history: ["fetch.row."])
```

```sh
bash cli/latch.sh --app myapp ax find fetch.row.7.lifecycle --history
```

Each reply entry is `{at, value}` in milliseconds on the app's monotonic
clock. History records republishes, so two changes inside one main-actor
turn collapse. [docs/protocol.md](docs/protocol.md#value-history) has the
wire and the limits.

`LatchE2E` is the Swift test client for the same socket. It launches your
app, drives it through the catalog, and waits by polling:

```swift
let app = LatchApp(config: .init(executableURL: binary, slug: "myapp"))
try await app.run { app in
    try await app.press("editor.save")
    try await app.expect("editor.status").value("saved")
    try await app.expect("fetch.row.7.lifecycle")
        .toHaveRecorded(["running", "stopping", "idle"])
    let recorded = try await app.history("fetch.row.7.lifecycle")  // [HistoryEntry]
}
```

`through` samples the live value, so it can miss a short state.
`toHaveRecorded` checks the recorded history instead and prints
everything recorded when it fails.

When a run fails, the journey's `failure.json` holds the error, the
catalog values at that moment — or the last known ids when the app is
already gone — the last five action diffs, and a
screenshot. For crash-resume scenarios, `app.killNow()` sends SIGKILL to
the spawned process, and `app.isRunning` and
`app.waitForTermination(timeout:)` read the process handle instead of
`pgrep`.

## Paths

```
~/Library/Application Support/<app>-dev/latch.sock    # 0600, dir 0700
~/Library/Application Support/<app>-dev/latch.token   # 0600
~/Library/Logs/<app>-dev/latch/<window>-<stamp>.png
~/Library/Logs/<app>-dev/latch/<window>-<stamp>.mp4
```

`<app>` is the slug you pass to `Latch.start(app:)`. The CLI takes
it from `--app`, `LATCH_APP`, or `.latch.json`. Pass `--ios` to reach
an iOS Simulator build (`~/Library/Application Support/<app>-ios-dev/latch.sock`
via `SIMULATOR_HOST_HOME`); macOS and Simulator builds of the same slug
never collide. `LATCH_DATA_DIR` relocates the socket directory;
screenshots still go under `~/Library/Logs/<app>-dev/latch/` on macOS
and `~/Library/Logs/<app>-ios-dev/latch/` on iOS Simulator. The kernel
client is `cli/latch.sh`. Adopter apps call it through a project
wrapper, not by pasting that path into every command.

## Limits

- macOS 15+, iOS 18+, Swift 6. `just check` runs on every push to `main`, on one macOS machine. Pull requests are not built; run it locally.
- On iOS Simulator, catalog driving, `screenshot`, `render`, and `record` work over the host socket (`--ios`). Unlabeled `ax dump`, `coverage`, `ax dismiss`, `key`, and `mouse *` are macOS-only and fail with `unavailable`. On a physical iOS device, `Latch.start` does not bind a socket; only the in-process catalog runs.
- You register controls by hand. That is deliberate; the catalog is an
  allow-list, and the agent can only touch what you put on it. `latch.sh
  coverage` lists the controls you have not registered yet.
- `coverage` reads SwiftUI controls through the in-process AX tree. Some
  containers (glass effects) hide their buttons from AX; `unprobed`
  lists the registered ids the probe could not see, and a window where
  it sees nothing fails with `unavailable` instead of reporting a number.
- On macOS, `screenshot` and `record` capture through `ScreenCaptureKit`
  (`SCShareableContent.currentProcess`), so title bars, toolbars, Liquid
  Glass, and Metal content all composite without Screen Recording
  permission. The window must be ordered on screen on an awake display.
  On iOS, `drawHierarchy` may still leave Metal-backed layers blank. For
  isolated SwiftUI `.layerEffect` / `.colorEffect` / `.distortionEffect`
  shader checks (and scrubbed contact sheets with `--sweep`), wrap the
  subtree in `LatchRenderable` (or attach `.latchRenderable`) and use
  `render <id>`. AppKit- and UIKit-backed subviews (`NSTextField`,
  `UITextField`, scroll views, custom representables) render blank or as
  placeholders in `render`, so `screenshot` stays the tool for
  whole-window chrome.
- Latch is a development harness. The socket serves one local user in
  Debug builds, and Release builds carry none of the driving surface.

## Skills

The runbooks in `skills/` are agent-agnostic. Claude Code, Codex, Cursor,
and any other coding agent can follow them. Shared rules live in
[docs/agent-contract.md](docs/agent-contract.md).

| Skill | Lives | Job |
|---|---|---|
| `latch-setup` | this repo | Add the host and first control |
| `latch-register` | this repo | Mark a control |
| `latch-audit` | this repo | Check catalog coverage |
| `latch-diagnose` | this repo | Ping fail, empty dump, missing id |
| `latch-drive` | **your repo** | Agent runbook + id table (copy it in) |

## Docs

- [docs/protocol.md](docs/protocol.md) describes the socket wire.
- [docs/in-process.md](docs/in-process.md) covers the in-app assistant.
- [docs/agent-setup.md](docs/agent-setup.md) is the paste-to-agent install.
- [docs/agent-contract.md](docs/agent-contract.md) holds the shared skill rules.

## Develop

```sh
just test            # unit tests — desk-safe, no GUI
just test-journeys   # GUI journeys in a Tart VM on the mini
just check           # unit tests + swift-format lint + shellcheck
just demo            # launch examples/Notes
just demo gallery    # launch examples/Gallery
just release minor   # dry-run the next tag; agents stop here
```

`just test` never steals focus: the window-opening unit tests park their
windows off-screen, and the `LatchE2ETests` journeys — which inject real
pointer and keyboard events — are skipped. `just test-journeys` runs them
inside a disposable Tart VM cloned from `e2e-base` on the mini
(`scripts/vm/image.sh` builds the image once; `scripts/vm/journeys.sh`
takes a shared lock, shares the checkout into the VM over virtiofs,
runs `swift test` through the Tart guest agent, and destroys the
VM — no SSH or LAN involved, so CI agents need no Local Network
permission). From a desk it syncs the checkout to `<vm-host>` first,
so the journeys can run from any Mac.

`just ship` is USER-only. It pushes `main`, waits for green CI, stamps,
tags `vX.Y.Z`, and creates the GitHub Release.

Status: 1.0. The kernel covers the catalog, the DEBUG socket, the CLI,
and the skills. See [CHANGELOG.md](CHANGELOG.md).

## License

MIT. See [LICENSE](LICENSE), [CONTRIBUTING.md](CONTRIBUTING.md), and
[SECURITY.md](SECURITY.md).
