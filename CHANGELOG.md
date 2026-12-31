# Changelog

All notable changes to Latch live here.

## Unreleased

## 2.0.0 — 2026-12-31

### Breaking

- `LatchScreenshot.capture(...)` overloads are now `async throws`, and
  `LatchScreenshot.captureResult(...)` returns `LatchScreenshotResult`
  with the active `engine` name. `LatchError` adds `recordingFailed`,
  `recordingInProgress`, and `notRecording`.

### Kernel

- `recordStart` and `recordStop` record a window (or a cropped catalog
  element) to an `.mp4` under the app's Latch logs directory through an
  off-main `AVAssetWriter`. On macOS, capture runs through
  `ScreenCaptureKit` scoped to `SCShareableContent.currentProcess`, which
  needs no Screen Recording permission and requires an on-screen window on
  an awake display. On iOS Simulator, a timer samples
  `drawHierarchy(afterScreenUpdates: false)`. Options accept `fps` (1–60,
  default 30), `scale` (0.25–4, default backing scale), and `codec`
  (`h264` or `hevc`), aligned to even pixel dimensions. Stopping holds the
  final frame so static windows keep their duration. `cli/latch.sh`
  exposes `record start <window> [id]`, `record stop`, and
  `record <window> [id] --duration <seconds>` with `INT`/`TERM`/`EXIT`
  cleanup. `LatchOpsProviding.recordStart` and `recordStop` default to
  refusing with `actionUnavailable`.
- macOS `screenshot` switches from `cacheDisplay` to `ScreenCaptureKit`
  (`SCShareableContent.currentProcess`), so Liquid Glass, vibrancy, and
  Metal layers appear in captures with no Screen Recording permission.
  Framing, PNG encoding, and disk writes run off the main actor on both
  macOS and iOS, and filenames use collision-free timestamps. Wire replies
  include an optional `engine` field (`"screencapturekit"` on macOS,
  `"uikit-drawhierarchy"` on iOS); `LatchOpsProviding.screenshotResult`
  defaults to wrapping `screenshot(window:options:)`.
- Unlabeled AX traversal catches Objective-C exceptions thrown by
  misbehaving `NSObject` accessibility delegates through
  `LatchObjCException` instead of crashing the host app.

### LatchE2E

- `LatchApp` adds `recordStart`, `recordStop`, `screenshotCapture`,
  `dismiss`, and `unlabeledDump` (with `RecordCodec`, `ScreenshotCapture`,
  `RecordStartInfo`, and `RecordInfo`).

### Infrastructure

- `DragFixture` folds into `examples/Gallery`, which launches in E2E as an
  ad-hoc signed `.app` bundle cached by source stamp. Alert-sheet and live
  capture/recording checks run as VM journeys (`CaptureAndAlertJourneyTests`),
  and unit tests park their off-screen windows past AppKit frame clamping
  so `just test` stays desk-safe.

## 1.0.0 — 2026-12-17

### Platforms

- iOS 18+ support for the `Latch` library target. On iOS Simulator,
  `Latch.start(app:)` binds
  `~/Library/Application Support/<app>-ios-dev/latch.sock` via
  `SIMULATOR_HOST_HOME` so macOS and Simulator builds of the same slug
  never collide, and fails loud if `SIMULATOR_HOST_HOME` is unset.
  `cli/latch.sh --ios` targets that socket. Catalog driving (`ping`,
  `queryBoot`, `queryWindows`, `windowShow`/`windowHide`, labeled
  `axDump`, `axFind`, `axPress`, `axSet`, `axDrag`, `axDrop`),
  `screenshot` (via `drawHierarchy` with ancestor-clipped element crops),
  and `render` work on iOS Simulator; macOS-only probes and input verbs
  (unlabeled `axDump`, `axCoverage`, `axDismiss`, `keyPress`,
  `mouseClick*`, `mouseDrag*`, `mouseDragSession*`) fail loud with
  `unavailable`. Physical iOS devices skip the socket and run the
  in-process catalog only.

### Kernel

- `mouseDragSession` and `mouseDragSessionPoint` now require
  `allowIntrusiveMouseTakeover: true` on the wire. Without it, the server
  refuses the request with `unavailable`. `cli/latch.sh` hides both verbs
  from `--help` and requires `--allow-intrusive-mouse-takeover`. Use
  `axDrag` or `mouseDrag` instead, and pass the opt-in only with explicit
  user permission or inside an isolated VM. `LatchApp.dragSession` and
  `LatchApp.dragSessionPoint` pass the flag for VM journeys.

### Infrastructure

- `just ship` pushes and waits for CI itself instead of telling you to.
  One confirmation up front, then it pushes `main` so the run starts,
  runs `just check` while CI runs, and polls the `check` and `journeys`
  check runs on HEAD for up to 60 minutes. Stamping, tagging, and the
  GitHub Release happen only once both are green; a red or timed-out run
  stops the release before the stamp, and re-running ship resumes the
  wait.

## 0.12.1 — 2026-12-12

### Packaging

- The same sources as 0.12.0 under a tag that will not move. The `v0.12.0`
  tag now names a rewritten commit, and SwiftPM refuses it against a
  `Package.resolved` that recorded the original, so pin 0.12.1 instead.

## 0.12.0 — 2026-12-08

### Kernel

- `axDrop` delivers literal text to a `.latchDropTarget` the way `axDrag`
  moves an in-app payload, for a drop whose source lives outside the app,
  such as a link dragged from a browser. It posts no event and needs no
  pointer or front app; a missing id is a catalog miss, no drop handler is
  `actionUnavailable`, and a disabled entry is refused.
  `latch.sh ax drop <to> <text>` and `LatchApp.drop(text:onto:)` expose it.
  `LatchOpsProviding.axDrop` has a default that refuses, so existing
  providers compile.

## 0.11.0 — 2026-12-02

### SwiftUI

- A `.latch` control no longer aborts the app when SwiftUI updates it while
  its window is deallocating.

## 0.10.0 — 2026-12-01

### SwiftUI

- `LatchButton` is a `Button` whose catalog press is its own action, so an
  adopter writes the action once instead of in both `Button { … }` and
  `.latch(press:)`. The catalog's `enabled` follows the environment's
  `isEnabled`, so `.disabled(_:)` refuses the agent's press as it does the
  click. A string literal title localizes like `Button`'s.
  `.latch(press:)` stays for controls whose action the adopter doesn't
  hold.

## 0.9.0 — 2026-11-25

### Kernel

- `render` rasterizes a registered SwiftUI subtree offscreen through
  `ImageRenderer`, so Metal `.layerEffect`, `.colorEffect`, and
  `.distortionEffect` shaders appear in the PNG where `cacheDisplay`
  screenshots skip them. Wrap a subtree with `LatchRenderable(id)` (or
  attach `.latchRenderable(id) { ... }`) to capture its live
  `EnvironmentValues` and geometry without duplicating view code.
  `EnvironmentValues.isLatchRendering` lets `.latch` probes and adopter
  `NSViewRepresentable` hooks step aside during offscreen passes.
- `latch.sh render <id>` exposes single-frame captures (`--scale`,
  `--frame`, `--padding`) and timeline contact sheets
  (`--sweep <from> <to> <steps> --scrub <scrub-id>`, 2 to 24 labeled
  frames). `LatchOpsProviding.render(id:options:)` has a default
  implementation that refuses with `actionUnavailable`.

### LatchE2E

- `LatchApp.render(_:scale:frame:padding:sweep:)` drives the `render`
  verb in E2E journeys.

## 0.8.0 — 2026-11-21

### Examples

- `examples/Gallery` (`just demo gallery`): two windows, a sheet, an
  AppKit list whose rows recycle through `LatchCatalog.Binding`, drag and
  drop, and a custom context menu. `GalleryJourneyTests` drives each of
  them; the menu journey is the proof for `docs/recipes/context-menus.md`.
- `examples/Gallery` gains a never-key floating `NSPanel`
  (`panel.open` → `panel.row` / `panel.pings`): `mouseClick` proves a
  real click reaches `.latch` rows the AX walk cannot see.

### LatchE2E

- Every `Journey` writes `transcript.txt`: its steps, each action with
  what it changed in the catalog, and refusals. The README demo is one.
  `just demo-transcript` regenerates it from the Gallery journey.
- `Journey.step` returns the body's value, so a step can hand a produced
  handle to the next one — no side-channel `Ref`.
- `failure.json` now carries the catalog values at the moment of failure
  and the last five action diffs. `catalogIds` lists the live catalog;
  when the app is already gone the last diff's ids appear as
  `lastKnownCatalogIds` instead.
- `LatchApp.killNow()` sends SIGKILL to the spawned app, and `isRunning`
  and `waitForTermination(timeout:)` read the process handle. `terminate()`
  polls for exit instead of calling `waitUntilExit`, which could hang the
  test process after the app had already gone.

### Kernel

- `mouseClick` resolves its target through the `.latch` view's live
  geometry — the same source element screenshots use — so real clicks
  reach rows inside floating panels and other SwiftUI chrome the AX walk
  cannot see. Ids registered without the modifier keep the in-process
  accessibility frame, and a fully clipped `.latch` view fails
  `actionUnavailable` rather than falling through to a stale AX element.
- `keyPress` posts a key down and up to a named window's responder chain,
  with optional `command`, `shift`, `option`, `control`. A fixed key table
  (letters, digits, `return`, `tab`, `space`, `delete`, `escape`, arrows)
  means an unknown name fails loud. `latch.sh key <window> <key> [mods…]`
  and `LatchApp.key(_:in:modifiers:)` expose it.
- `docs/recipes/context-menus.md` shows how to drive a custom context
  menu with registrations alone.
- `axCoverage` measures the registration gap: the controls the AX probe
  finds that no catalog id covers, each with the nearest registered id.
  `latch.sh coverage [window] [--fail-under <percent>]` exposes it and
  exits 1 below the threshold, so an adopter can gate CI on it.
  `LatchApp.coverage(window:)` reads it in E2E.
  `LatchOpsProviding.axCoverage` has a default that refuses. The same
  control reached over several AX paths counts once, and `unprobed`
  lists registered press or set ids the probe could not see (a
  glass-effect container hides its buttons from AX).
- `axDrag` moves a drag between two catalog ids without touching the
  pointer or needing the app in front. The source declares its payload
  with `.latchDragSource(id) { … }`, the destination its drop with
  `.latchDropTarget(id) { … }`; the verb hands one to the other.
  `latch.sh ax drag <from> <to>` and `LatchApp.drop(_:onto:)` expose it.
  `LatchOpsProviding.axDrag` has a default that refuses, so existing
  providers compile. `mouseDragSession` stays for proving the real
  `draggable` / `NSDraggingSession` wiring.

### Infrastructure

- `just test` is desk-safe: it runs `LatchTests` only, with the
  window-opening fixtures parked off-screen, so nothing takes focus or
  covers the screen. The `LatchE2ETests` journeys — real pointer moves,
  real keyboard — moved to `just test-journeys`, which clones the
  `e2e-base` Tart image on the mini into a disposable VM under the
  shared `/Volumes/T7/tart-vms/e2e.lock`, copies the tree in over a
  virtiofs share, runs the suite through the Tart guest agent, copies
  `.latch-trace` back through the same share, and always destroys the
  VM. No SSH, no bridged network, no LAN access — CI runners are
  launchd agents and macOS never prompts them for Local Network.
  `scripts/vm/image.sh` builds the image; it auto-logs-in to Aqua,
  keeps sleep and screen lock off, trusts the mini user's SSH key for
  provisioning, and installs the host's own Xcode.
- Fixtures no longer activate themselves on appear. `mouseDragSession`
  is the one verb that requires the app in front, so its journey presses
  the fixture's own `app.activate` catalog action first; every other
  journey passes with the app in the background.
- CI is two jobs on the mini runner: `check` (`just check`) and
  `journeys` (`just test-journeys` in the VM). `just ship` now fails
  closed unless both check runs for HEAD concluded success on GitHub;
  the dry run prints their status.

## 0.7.0 — 2026-11-09

### Kernel

- Value history. `Latch.start(app:history:)` takes id prefixes; each
  matching catalog id records `(time, value)` on every republish that
  changes it, in a ring of 64 entries per id (256 ids kept, least recently
  written dropped). History is keyed by id and survives `unregister`.
  `axFind` takes `history: true` and replies with `history: {now, entries}`
  beside `node`; `latch.sh ax find <id> --history` exposes it. Times are
  integer milliseconds on a monotonic clock, not wall time. An id that was
  not opted in fails with `unavailable`. Two changes inside one main-actor
  turn collapse, and a node that never republishes has no history.

### LatchE2E

- `app.history(id)` returns the recorded `[HistoryEntry]`, and
  `expect(id).toHaveRecorded([...])` asserts an ordered subsequence of it,
  so a state shorter than the poll interval still counts.

## 0.6.0 — 2026-10-23

### Kernel

- `screenshot` takes an optional catalog `id`. With one, the window
  bitmap is cropped to that element's visible frame at backing scale
  (`.latch` uses live clipped geometry; AppKit ids use their
  accessibility frame). Omit the id for the whole window. The id must
  be registered and mounted in the named window, and a miss or an
  off-window frame fails loud.
  `latch.sh screenshot <window> <id>` exposes it.
- Add `--frame white|black` for rounded screenshot corners and a matching
  matte. `--padding <points>` controls matte width from 0 to 256 points;
  the default is 32, and padding alone selects white. Plain captures stay
  unstyled. Options work with whole-window and element screenshots.

## 0.5.0 — 2026-10-20

### Kernel

- `mouseDrag` drags from one catalog id to another. The press point is
  an inset clear of labeled children, so the center of a container is
  not a child row. `mouseDragPoint` is the same gesture between window
  points (`toWindow` optional). Both post a real left-button sequence
  and leave the system pointer where it is. `latch.sh mouse drag` and
  `mouse drag-point` expose them.
- `mouseDragSession` is the dragging-session path between the same two
  ids. The pointer tracks the path and returns when the command
  finishes, and the left button is posted for the gesture so a
  dragging session can follow it. The app has to already be in front.
  `mouseDragSessionPoint` aims at window points. `latch.sh mouse
  drag-session` and `mouse drag-session-point` expose them.

## 0.4.0 — 2026-09-30

### Kernel

- `mouseClickPoint` injects the same real AppKit click as `mouseClick`,
  aimed at a point inside a named window instead of a catalog id.
  `x`/`y` are points from the top-left of the window's outer frame;
  off-frame points are rejected, not clamped. For dead space between
  rows and spots with no catalog id. `latch.sh mouse click-point
  <window> <x> <y> [left|right]` exposes it.

## 0.3.0 — 2026-09-30

### Kernel

- `mouseClick` synthesizes a real AppKit left/right click at a catalog
  node's hit point — down and up on the host window. Unlike `press`,
  which calls the action, this exercises the same event path as a
  physical click (dismiss-on-outside-click, drag regions, hit-testing).
  `LatchApp.click` and `latch.sh mouse click` expose it.

## 0.2.1 — 2026-09-27

### Kernel

- `screenshot`, `ax find`, and `ax set` follow the named window already
  on screen when another instance of that scene exists.
- `query windows` lists that other instance under its own name
  (`fetchBox-AppWindow-2`). One instance still lists as the short name.
- `window show` raises an existing window, and fails when that window
  stays off screen.

## 0.2.0 — 2026-09-23

### Release contract

- The socket, AX probe, screenshot, token, and catalog-registry impl
  compile only under `DEBUG`. Release builds carry no driving surface:
  `.latch` passes content through, `Latch.start` is a no-op, and
  in-process `snapshot` / `find` / `press` / `set` / `dismiss` return
  empty or throw. In 0.1.2, in-process drive worked in Release; it is
  now DEBUG-only.

### Kernel

- `ping` reports `display`: `awake` or `asleep`, from
  `CGDisplayIsAsleep` on the main display. AppKit animation completions
  may not fire while the display is asleep.
- `query windows` items include `catalogNodes`: registered content in
  that window, excluding the window chrome row. Visible plus zero nodes
  means the window ordered front but SwiftUI never mounted.
- `ax dismiss` / `axDismiss` presses a button on the frontmost system
  dialog in this app (NSAlert, SwiftUI `.alert`). Omit the title for the
  default button. Catalog press / find / set stay catalog-only.
- Named unlabeled `ax dump` nests attached sheets under that window.
  Inside alert / dialog / sheet subtrees, dump keeps title and value so
  the alert copy is readable. Screenshot still paints the overlay.

### CLI

- `latch doctor` prints `display:`.
- `latch wait` timeout names display-asleep on the `timeout:` line and
  prints `diagnostic:` (`name ✓/✗ n nodes`).

## 0.1.2 — 2026-09-15

### Catalog

- `.latch` republishes when live `enabled()` or `value()` change, not only on appear / id.
- Nodes may name a `parent` catalog id. Labeled dump nests that subtree
  under the parent. A missing parent stays at the window until it
  registers. Self-parent and cycles fail loud.
- Press and set refuse when live `enabled` is false. Find and dump
  still return the node. Wire code is `unavailable`.
- In-process `Latch.updates()` emits after a successful press or set,
  coalesced with register / unregister on the next main turn.
- `.latch` sugar for `time:`, `weekdays:`, and `unsigned:` (`uint64`).

### CLI

- `examples/Notes/latch.sh` is the project wrapper: exec the kernel
  client, then `cd` next to `.latch.json`. README and agent-setup
  teach that recipe. Kernel remains `cli/latch.sh`.
- `just e2e` launches Notes, drives sheet / Save gate / hide-show /
  screenshot, and quits. Not part of `just check`.

### Demo

- Notes toolbar **New** presents `sheet.compose` with
  `composer.title` / `save` / `cancel`.
- Notes `composer.save` is disabled while the compose draft is empty.

### Windows

- `query windows` reports live `NSWindow.isVisible`. Hide (`orderOut`)
  is `visible: false`, `exists: true`. Miniaturized is not visible.
  `wait window --hidden` waits for that row, not a missing name.
- Window show / dump / wait match SwiftUI `WindowGroup` identifiers
  (`main-AppWindow-1`) as `main`. `syncWindows` does not mint a twin.

### Observation

- `screenshot` paints the window frame (title bar and toolbar), not
  just `contentView`. The response includes `note`: material layers
  (Liquid Glass, vibrancy) and Metal-backed content may not composite.
- Unlabeled `ax dump` lists the window's own AX children after the
  content view, so toolbar items appear. Catalog press / set stay
  catalog-only.

## 0.1.1 — 2026-08-17

### Catalog

- Same-role register from another token takes over the id. SwiftUI
  appear-before-disappear remounts no longer throw `duplicate`. A role
  clash from another owner still fails loud.
- Window show / dump match namespaced identifiers (`app.window.main`)
  and `window.main` accessibility ids without rewriting the AppKit
  identifier.
- `start` accepts `Try again`; `revealInFinder` accepts `Show in Finder`.

## 0.1.0 — 2026-08-17

### Host sugar

- `.latch("id", text: $binding)` and `.latch("id", double: $binding)`
  register string and floating-point fields. `double:` uses `parseDouble`.
- SwiftUI preview processes (`XCODE_RUNNING_FOR_PREVIEWS=1`) do not
  register catalog ids and do not bind the DEBUG socket.
- In-process `Latch.updates(window:)` yields the current snapshot, then
  one coalesced emit per turn after register or unregister.

### Daily agent loop

- `ping` now reports `boot`, `windows`, and `catalog` alongside `status`.
- CLI resolves the slug from `--app`, then `LATCH_APP`, then cwd-to-root
  `.latch.json`. Invalid JSON or a missing `app` key fails loud.
- `latch doctor` prints a key:value health report. Exit 0 only if ping
  works and boot is not `failed`.
- `wait ax <id>` accepts `--value`, `--enabled`, and `--disabled`.
- `latch ids` prints a live markdown id table. No new kernel command.

### Catalog as the tool model

- Press / set / find are catalog-only. A miss names nearby ids and
  tells the agent to register. Unlabeled `ax dump` stays a probe.
- Snapshot nodes advertise `kind`, optional `choices`, and optional
  `description`. `enabled` is read live on snapshot.
- CLI `latch catalog` flattens labeled dump. No new kernel command.

### First-run reliability

- `.latchWindow("main")` sets the AppKit identifier and registers
  `window.main`. Control `window:` still only nests dump nodes.
- `Latch.start` stays sync. Boot is `starting` until the socket listens,
  then the host state (default `ready`). A failed bind reports `failed`.
- `examples/Notes` is a buildable sibling app. `just demo` launches it.
- CLI `wait` polls until the socket exists, so `wait boot --state ready`
  is not a race against `start`.

### Kernel

- Catalog-first control model. `.latch` registers press and set handlers.
  `.accessibilityIdentifier` alone is not enough.
- DEBUG-only unix socket. `Latch.start(app:)` is a no-op in Release.
- File token (`0600`) next to the socket. No Keychain, no pairing.
- Agent CLI (`cli/latch.sh`): newline-JSON, one request per connection.
  Wait lives in the CLI.
- In-process `snapshot` / `find` / `press` / `set` for in-app assistants.
- In-process AX probe and `cacheDisplay` screenshots. No System Events.
  No `screencapture`.
- Agent-agnostic skills: setup, register, audit, diagnose, plus a
  project `drive` template.

### Release

- `just release <major|minor|patch>` prints the plan. `just ship` stamps
  the changelog and SwiftPM pins, tags `vX.Y.Z`, and cuts a GitHub
  Release. Agents never run `just ship`.
