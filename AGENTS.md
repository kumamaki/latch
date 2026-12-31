# Latch

Scene catalog so a coding agent (DEBUG socket) or an in-app assistant
(in-process `snapshot` / `press` / `set`) can drive a live macOS or iOS
Simulator Swift app without computer-use or Screen Recording.

## Layout

| Path | Role |
|---|---|
| `Sources/Latch` | Swift host: catalog, socket, AX probe, screenshot, SwiftUI modifier |
| `cli/latch.sh` | Agent CLI (newline-JSON over the unix socket) |
| `skills/` | Setup, register, audit, diagnose, plus the project `drive` template |
| `docs/protocol.md` | Socket wire contract |
| `docs/in-process.md` | In-app assistant (no socket) |
| `docs/agent-contract.md` | Agent-agnostic ask / CLI / runbook rules |
| `docs/agent-setup.md` | Paste-to-agent install (any coding agent) |
| `examples/Notes` | Buildable Notes demo (`just demo`) |
| `examples/Notes/latch.sh` | Demo project CLI (execs `cli/latch.sh`) |
| `examples/Gallery` | Two windows, a sheet, recycled rows, drag and drop, a custom context menu (`just demo gallery`) |
| `scripts/release.sh` | Tag + GitHub Release (`just release` / `just ship`) |

## Interface (locked — do not casually reopen)

1. **Catalog is the model.** Press and set call registered handlers. `.accessibilityIdentifier` alone is not enough.
2. **Catalog is the driver.** Press / set / find hit registered handlers only. Unlabeled `ax dump` is a probe. `mouseClick` and `mouseDrag` inject real `NSEvent`s — input for dispatch behavior (outside-click, right-click, drag), not a press fallback. The catalog id must be registered. `mouseClick`'s frame is the live geometry of the id's `.latch` view — the same source element screenshots use — falling back to the in-process accessibility frame for ids registered without the modifier; `mouseDrag`'s frame stays the in-process accessibility frame of that same id. A drag between ids aims at an inset clear of labeled children. `mouseDrag` leaves the system pointer where it is. `axDrag` moves a payload between two registered ids and posts no event; it is the default for drag and drop. `axDrop` delivers outside text to a registered drop target the same way, with no source id. `mouseDragSession` is the one sanctioned pointer-moving verb: it moves the pointer along the drag and puts it back, posts the left button for that gesture, and only when this app is already in front. It is hidden from the default CLI `--help` and the server refuses it unless the request passes explicit `allowIntrusiveMouseTakeover: true` (`--allow-intrusive-mouse-takeover` in the CLI) — reach for it only after explicit user permission (or inside an isolated VM), to prove the real dragging-session wiring. A press, set, or find miss means register, never fall through to AX.
3. **Newline-JSON, one-shot.** Wait lives in the CLI so the server never pins a Task.
4. **File token.** `0600` sibling of the socket. No Keychain, no pairing.
5. **Socket is DEBUG-only.** `Latch.start` is a no-op in Release. `.latch` and the catalog API compile in every build; the socket, AX, screenshot, token, and catalog-registry impl compile only under `DEBUG` — Release registration is a no-op and in-process queries return empty / `notFound`.
6. **Fail loud.** Bool is `true` / `false`. No synonym encodings.
7. **Kernel verbs only.** ping, boot, windows, ax \*, `mouseClick`, `keyPress`, `mouseDrag`, `mouseDragSession`, screenshot, `render`, `recordStart`, `recordStop`. Product verbs stay in the app.
8. **No out-of-process AX.** No System Events. No `screencapture`. Screenshot uses `ScreenCaptureKit` (`SCShareableContent.currentProcess`, no Screen Recording permission) on macOS and `drawHierarchy` on iOS, on this app's own windows. `render` rasterizes a `LatchRenderable` SwiftUI subtree offscreen via `ImageRenderer` (including Metal `.layerEffect` / `.colorEffect` / `.distortionEffect` shaders) with captured live `EnvironmentValues`. `recordStart` / `recordStop` record one of this app's own windows to `.mp4` via `AVAssetWriter` — using `ScreenCaptureKit` scoped to `SCShareableContent.currentProcess` on macOS (no Screen Recording permission) and in-process `drawHierarchy(afterScreenUpdates: false)` on iOS.
   Element crops resolve live view geometry in the selected window and respect current visible bounds; do not cache screen-space frames from layout callbacks.
9. **One product: the dev harness.** A production in-process catalog is a future explicit opt-in product — never an env var, an adopter flag, or a consumer's `DEBUG` convention.
10. **Public protocols are adopter APIs.** New requirements need a default implementation that preserves existing conformers, unless the release is explicitly breaking.

## Commands

```sh
just test              # unit tests only — desk-safe, no GUI
just test-journeys     # GUI journeys in a Tart VM on the mini, never on a desk
just check             # unit tests + lint; GitHub CI is this + journeys
just demo              # launch examples/Notes (GUI, this machine)
just demo gallery      # launch examples/Gallery
just release minor     # dry-run plan; agents stop here
bash cli/latch.sh --help
```

`just test` never takes focus or moves the pointer: unit tests park their
windows off-screen, and `LatchE2ETests` (which drive real apps) is skipped.
`just test-journeys` clones `e2e-base` on the mini into a disposable VM —
build it once with `scripts/vm/image.sh` — under the shared lock
`/Volumes/T7/tart-vms/e2e.lock`. From a desk it syncs the tree to
`<vm-host>:~/Work/latch-e2e` first; on the mini it runs the local
checkout. The guest is driven over Tart's virtio share and guest agent —
no SSH, no LAN — so CI needs only Removable Volumes for `~/.tart` on the
T7, never Local Network. CI runs `check` and `journeys` as two jobs on
the mini runner.

`just ship` is USER-only. It pushes `main`, waits for green CI, tags
`vX.Y.Z`, and creates the GitHub Release. Agents never run it.

## Socket

- `~/Library/Application Support/<app>-dev/latch.sock` (macOS)
- `~/Library/Application Support/<app>-ios-dev/latch.sock` (iOS Simulator via `SIMULATOR_HOST_HOME`, CLI `--ios`)
- Token sits beside the socket at `latch.token`.

`<app>` is the slug passed to `Latch.start(app:)`. Physical iOS devices do not bind a socket (in-process catalog only).

## Issue tracking

Public work uses GitHub Issues and pull requests.
