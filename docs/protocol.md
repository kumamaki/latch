# Latch protocol

The **outside-agent** wire. Newline-JSON over a unix socket. One
request, one response, then the connection closes. Wait lives in the
CLI.

In-app assistants do not use this file. They call
`Latch.snapshot` / `press` / `set` — see [in-process.md](in-process.md).

## Paths

```
~/Library/Application Support/<app>-dev/latch.sock          # macOS
~/Library/Application Support/<app>-dev/latch.token         # macOS
~/Library/Application Support/<app>-ios-dev/latch.sock      # iOS Simulator
~/Library/Application Support/<app>-ios-dev/latch.token     # iOS Simulator
```

`<app>` is the slug passed to `Latch.start(app:)`. The CLI
resolves it from `--app`, then `LATCH_APP`, then a cwd-to-root
`.latch.json` of `{"app":"<slug>"}`. Pass `--ios` to target an iOS
Simulator process. On iOS Simulator, Latch writes under
`SIMULATOR_HOST_HOME` and fails if that variable is unset; on a
physical iOS device, `Latch.start` is a no-op and only the in-process
catalog runs. Token file is `0600`. Socket file is `0600`. Parent dir
is `0700`.

`LATCH_DATA_DIR` relocates the socket directory (tests, isolated
e2e). Token and socket stay `0600` under that path. Screenshots
still write to `~/Library/Logs/<app>-dev/latch/` on macOS and
`~/Library/Logs/<app>-ios-dev/latch/` on iOS Simulator.

## Envelope

Request:

```json
{"token":"<hex>","command":"ping"}
{"token":"<hex>","command":"axSet","args":{"id":"editor.title","value":"Hello"}}
```

Success:

```json
{"ok":true,"data":{"status":"ok","boot":"ready","windows":1,"catalog":3,"display":"awake"}}
```

Failure:

```json
{"ok":false,"error":{"code":"notFound","message":"No catalog entry with id editor.sav. Nearby: editor.save. Register it with .latch. Do not pin AX."}}
```

Codes: `unauthenticated` · `unknownCommand` · `ipc` · `notFound` · `unavailable` · `protocol`.

## Kernel commands

| Command | Args | Data |
|---|---|---|
| `ping` | — | `{status: ok, boot, windows, catalog, display}` |
| `queryBoot` | — | `{state}` (`starting` until the socket listens, then the host state, default `ready`; `failed` on bind error) |
| `queryWindows` | — | `{items:[{name,visible,exists,catalogNodes}]}` |
| `windowShow` | `{window}` | `{}` |
| `windowHide` | `{window}` | `{}` |
| `axDump` | `{window?, labeled?}` | `{root}` |
| `axFind` | `{id, history?}` | `{node}`; with `history: true` also `{history}`, see [Value history](#value-history) |
| `axPress` | `{id, action?}` | `{}` |
| `axSet` | `{id, value}` | `{}` |
| `axCoverage` | `{window?}` | `{covered, uncovered}` — controls the in-process AX probe finds (button, checkbox, radio button, text field, combo box, popup, menu button, slider, switch, stepper, disclosure triangle, segmented control; window chrome excluded) that no catalog id covers. A control is covered when its AX identifier is a registered id, or a registered frame overlaps it by at least 60% (intersection over union), so a registered parent stack does not cover its buttons. The same control reached over several AX paths counts once. `unprobed` lists registered press or set ids the probe found no control for, such as buttons inside a glass-effect container that AX does not expose, so `uncovered` may be short by at least those. Each `uncovered` row has `role`, `title?`, `frame`, and `near?`, the smallest registered id whose frame contains it. Reports only; press, set, and find never fall through to AX. SwiftUI builds its controls for AX only while an AX client is attached, so the walk sets `AXEnhancedUserInterface` on the app for its duration and clears it after. A window where the probe still finds no control although press or set ids are mounted (a glass-effect container hides its buttons from AX) is `unavailable`, not a misleading 100%. |
| `keyPress` | `{window, key, modifiers?}` | `{}` — posts `keyDown` then `keyUp` to the named window's responder chain through `NSWindow.sendEvent`. `key` is a letter, a digit, or `return`, `tab`, `space`, `delete`, `escape`, `left`, `right`, `up`, `down`; `modifiers` are `command`, `shift`, `option`, `control`. Any other name fails with an `invalidValue` that lists the accepted ones. The system key state and focus are untouched, so key equivalents SwiftUI resolves through the key window need that window to be key. Text entry is `axSet`. |
| `axDrag` | `{from, to}` | `{}` — hands the payload registered by `.latchDragSource` on `from` to the drop registered by `.latchDropTarget` on `to`. No events and no pointer; the app need not be in front. Either id missing is a catalog miss; no handler on either side is `actionUnavailable`; a disabled entry is refused. |
| `axDrop` | `{text, to}` | `{}` — hands `text` to the drop registered by `.latchDropTarget` on `to`, as text dragged in from outside the app. No source id, no events and no pointer; the app need not be in front. A missing `to` is a catalog miss; no handler is `actionUnavailable`; a disabled entry is refused. |
| `axDismiss` | `{button?}` | `{}` — press a button on the frontmost system dialog (NSAlert, SwiftUI `.alert`). Omit `button` for the default. A miss lists the titles. |
| `mouseClick` | `{id, button?}` | `{}` — synthesize a real mouse click (`left` default, `right` for context menus) at the element's frame center via `NSApp.sendEvent`. The frame is the `.latch` view's live geometry — the same source element screenshots use, so rows inside floating panels resolve — falling back to the in-process accessibility frame for ids without a `.latch` probe. Runs the full dispatch path: hit-testing, local event monitors, window ordering. |
| `mouseClickPoint` | `{window, x, y, button?}` | `{}` — same injected click, aimed at a point instead of a catalog id. `x`/`y` are points from the top-left of the named window's outer frame; points outside the frame are rejected, not clamped. For dead space between rows and spots with no catalog id. |
| `mouseDrag` | `{from, to}` | `{}` — mouse drag from one catalog id to another. Both ids are registered and carry that `accessibilityIdentifier`. The press point is an inset inside the element's frame that is clear of labeled children, so the center of a container is not a child row. Left button only. The system pointer stays where it is. |
| `mouseDragPoint` | `{window, x, y, toX, toY, toWindow?}` | `{}` — same mouse drag between window points. Coordinates match `mouseClickPoint`. `toWindow` defaults to `window`. The system pointer stays where it is. |
| `mouseDragSession` | `{from, to, allowIntrusiveMouseTakeover}` | `{}` — dragging session between the same two catalog ids, same aim as `mouseDrag`. The system pointer tracks the path and returns when the command finishes. The left button is posted for the gesture. The app has to already be in front. `allowIntrusiveMouseTakeover` must be `true`; anything else is refused with `unavailable`. |
| `mouseDragSessionPoint` | `{window, x, y, toX, toY, toWindow?, allowIntrusiveMouseTakeover}` | `{}` — same dragging session between window points. The system pointer tracks the path and returns. The left button is posted for the gesture. `allowIntrusiveMouseTakeover` must be `true`; anything else is refused with `unavailable`. |
| `screenshot` | `{window, id?, frame?, padding?}` | `{path, engine?, note}` — `id` crops to that catalog element's frame; omit it for the whole window. Set `frame` to `white` or `black` for rounded image corners and a matching matte. `padding` sets matte width in points (0–256); when omitted with a frame, it defaults to 32. Supplying `padding` alone uses a white matte. Styling is applied after an optional crop, and framing/PNG encoding/writes run off the main actor. On macOS, captures via `ScreenCaptureKit` (`SCShareableContent.currentProcess`, `engine: "screencapturekit"`, no Screen Recording permission, preserves Liquid Glass and Metal; requires an on-screen window on an awake display). On iOS, captures via `drawHierarchy` (`engine: "uikit-drawhierarchy"`). `note` names the active capture engine's scope |
| `render` | `{id, scale?, frame?, padding?, sweep?:{scrub,from,to,steps}}` | `{path, width, height, scale, frames, note}` — rasterizes a `LatchRenderable` / `.latchRenderable` SwiftUI subtree offscreen via `ImageRenderer` using captured live `EnvironmentValues` (`isLatchRendering` set to `true` so Latch probes short-circuit) and live measured bounds. Captures Metal `.layerEffect` / `.colorEffect` / `.distortionEffect` output. Optional `sweep` steps a settable catalog `scrub` control across `from…to` (`2–24` steps) into one labeled contact-sheet PNG. `note` warns that AppKit-backed views (`NSTextField`, `NSScrollView`, custom `NSViewRepresentable`) render blank or as placeholders |
| `recordStart` | `{window, id?, fps?, scale?, codec?}` | `{path, window, width, height, fps, scale, codec, engine, note}` — starts recording the named window (or cropped catalog `id`) to an `.mp4` under the app's Latch logs directory. `fps` is `1–60` (default `30`), `scale` is `0.25–4` (default window backing scale), `codec` is `h264` (default) or `hevc`. Output pixel dimensions are aligned to even numbers. On macOS, captures via `ScreenCaptureKit` scoped to `SCShareableContent.currentProcess` (no Screen Recording permission; requires an on-screen window on an awake display). On iOS Simulator, samples `drawHierarchy(afterScreenUpdates: false)` on a timer and encodes off-main. Calling while already recording fails with `unavailable` |
| `recordStop` | — | `{path, window, width, height, fps, scale, codec, frames, durationMs, engine, note}` — stops the active recording, holds the final frame to preserve duration on static windows, and finalizes the `.mp4`. Fails with `unavailable` when idle or if zero frames were captured |

Unknown command names fail. Product verbs are not in the kernel.

The CLI exposes these options as `screenshot <window> [id]
[--frame white|black] [--padding <points>]`. Plain screenshots keep the
window's original rectangular bitmap. Request either style option to add
rounded corners and a monochrome matte; padding is measured in points and
scaled to the capture's backing resolution. `--frame` alone uses 32 points
of padding, while `--padding` alone selects white. Values outside 0–256 or
non-finite values fail.

For video, the CLI exposes `record start <window> [id] [--fps <1-60>]
[--scale <0.25-4>] [--codec h264|hevc]`, `record stop`, and
`record <window> [id] --duration <seconds>` (which runs `recordStart`,
sleeps in the CLI with `INT`/`TERM`/`EXIT` cleanup, and prints the final
`recordStop` JSON).

`axPress` and `axSet` refuse when the catalog node is disabled. Find
and dump still return it. Wire code is `unavailable`; the message names
the id.

On iOS, catalog verbs (`ping`, `queryBoot`, `queryWindows`,
`windowShow`, `windowHide`, `axDump` with `labeled: true`, `axFind`,
`axPress`, `axSet`, `axDrag`, `axDrop`, `screenshot`, `render`,
`recordStart`, `recordStop`) work
over the Simulator socket. macOS-only probes and input synthesis
(unlabeled `axDump`, `axCoverage`, `axDismiss`, `keyPress`, `mouseClick*`,
`mouseDrag*`, `mouseDragSession*`) fail with `unavailable`.

`queryWindows` `visible` is `NSWindow.isVisible`. Miniaturized and
ordered-out windows are false. `exists` is a matching AppKit window
still in `NSApp.windows`. `catalogNodes` is registered content in that
window, excluding the window chrome row. Visible plus zero nodes means
the window ordered front but SwiftUI never mounted. CLI `wait window`
needs `exists && visible`. `wait window --hidden` needs
`exists && !visible`. A missing name or `exists: false` is not hidden.
SwiftUI `WindowGroup` identifiers (`main-AppWindow-1`) match as `main` while that scene has one window. A second instance is listed under its own name (`main-AppWindow-2`). `screenshot`, `window show`, and catalog reads follow the instance already on screen, or the exact instance name when the drive passes one. `window show` of a window that stays off screen fails.

`ping.display` is `awake` or `asleep` from `CGDisplayIsAsleep` on the
main display. AppKit animation completions may not fire while asleep.
CLI `wait` timeout names that on the `timeout:` line and prints a
`diagnostic:` compact window list (`name ✓/✗ n nodes`).

## Value history

`Latch.start(app:history: ["fetch.row."])` opts every catalog id with one
of those prefixes into recording. Each time such an id registers (a
SwiftUI `.latch` re-registers when its value changes, an AppKit
`Binding.publish` on every call) the catalog reads the value and appends
it unless it equals the last recorded one. A caller then asserts after the
fact that the sequence contains a state, so a 10 ms state is as reliable as
a 10 s one. Polling cannot promise that.

`axFind` with `history: true` adds a sibling of `node`:

```json
{"ok":true,"data":{"node":{…},"history":{"now":5123,"entries":[
  {"at":5001,"value":"download/running"},
  {"at":5090,"value":"download/stopping"},
  {"at":5101,"value":"download/idle"}]}}}
```

- `at` and `now` are integer milliseconds on a monotonic clock (Swift
  `ContinuousClock`), counted from the first time the app touched history.
  They order entries and measure gaps. They are not wall-clock time. `now`
  is the same clock at reply time: read it before an action, then keep the
  entries with `at >= now` to ask what the action caused.
- Entries are oldest first. Each id keeps its newest 64; Latch keeps at most
  256 ids and drops the least recently written one.
- History is keyed by id and survives `unregister`, so a virtualized row
  that remounts keeps its past.
- An id that matches no opted-in prefix fails with `unavailable`, so
  "not recorded" never looks like "nothing happened yet". An opted-in id
  with no entries yet returns `entries: []`.
- Without `history: true` the reply is unchanged, and a server that
  predates history ignores the argument.

Limits, not bugs:

- History records what a republish observes. Two changes inside one
  main-actor turn collapse into the last one.
- A node that never republishes has no history. An AppKit adopter must
  call `publish` when the value changes.
- Nil values and removal are not recorded.
- Registrations that happen before `Latch.start` are not recorded.
- Two windows that register the same id write into one history.
- For sub-turn ordering, the host's own logs stay the truth.

## Encodings

| Kind | Wire |
|---|---|
| Bool | `true` / `false` only |
| Enum | `rawValue` |
| Number | decimal |
| Time | `HH:MM` 24h |
| Work days | `monday,tuesday` |

No synonyms. `yes`, `1`, and `on` fail.

## Catalog vs AX vs input

Three channels. The catalog drives: find / press / set and labeled
dump hit registered handlers only. Unlabeled `ax dump` walks the
in-process AX tree as a probe. `mouseClick` injects input: it resolves
a catalog id to a frame, then sends a real `NSEvent` through
`NSApp.sendEvent`, so hit-testing, local event monitors, and window
ordering all run. `mouseClickPoint` is the same injection aimed at a
window-relative point — the window is a required name, resolved like
`screenshot`, and off-frame points fail instead of clamping. Reach for
these when the behavior under test lives in event dispatch —
outside-click dismissal, click-through swallowing, right-click menus —
not to press a registered handler faster.

`mouseDrag` is that same input channel held down. It posts
`leftMouseDown`, `leftMouseDragged` samples about 8 points apart, and
`leftMouseUp` through `sendEvent`. The system pointer stays where it
is. `DragGesture` and `mouseDragged` read the event location. A path
shorter than `DragGesture`'s 10-point minimum is a click.
`mouseDragPoint` is the same sequence aimed at window points.

The events post even while this app is in the background, but a
`DragGesture` only tracks them while the app is in front — the same
rule a user's drag follows, since the first mouse-down activates the
window's app. Aim `mouseDrag` at an active app (or activate through a
catalog action first); `mouseDragSession` checks and refuses instead.

`axDrag` is the drag that needs none of this: it never posts an event, so
prefer it unless the point is the real dragging machinery.

`mouseDragSession` is the other consumer. SwiftUI `draggable` / `onDrag`
and `NSDraggingSession` follow the system pointer and the left button,
so this command moves the pointer along the path, posts that button
for the gesture, and puts the pointer back when mouse-up has been
delivered. It does not activate the app and it does not ask for
Accessibility permission. If this app is not already in front the
command fails. `mouseDragSessionPoint` is the same session aimed at
window points.

Because both move the user's real cursor, they are opt-in: the request
must pass `allowIntrusiveMouseTakeover: true` or the server refuses with
`unavailable`, before any drag runs. Pass it only after explicit user
permission (or inside an isolated VM); the CLI mirrors this with
`--allow-intrusive-mouse-takeover` and keeps both verbs out of `--help`.

A miss names nearby catalog ids and tells the agent to register.
`.accessibilityIdentifier` alone is not enough for any channel.
`axDismiss` is chrome: it presses a system dialog in this app, not a
catalog id.

Screenshot by `id` uses the same registration rule. `.latch` controls
use their live visible view bounds, including clipping by ancestor
views; an AppKit registration falls back to that id's accessibility
frame, clipped by its nearest visible ancestor view when available. The
crop must overlap the named window and have visible pixels. Only an
omitted `id` selects the whole window; an empty `id` fails as a catalog
miss. The crop comes from the window bitmap, so material layers behave
exactly as in a whole-window shot. The filename carries the id.

Named unlabeled dump nests attached sheets under that window so an
alert is visible next to the parent content. `cell` / `statictext` /
`textarea` nodes keep title and value anywhere, so copy is assertable
from the dump. Inside `alert` / `dialog` / `sheet` subtrees, dump
keeps title and value on any node even when it is not interactive.
Screenshot still paints the overlay; dismiss, then dump or shot to
see underneath.

Catalog nodes may include `kind`, `choices`, `description`, and
`parent`. `parent` is a catalog id. Labeled dump nests the child under
that node when it exists in the same window; a missing parent stays
under the window. AX probe nodes omit them. There is no `catalog`
kernel command; `latch catalog` is a CLI flatten of labeled dump and
copies `parent`. `doctor` and `ids` are CLI-only. `ping.catalog`
counts labeled nodes except the synthetic application root.
