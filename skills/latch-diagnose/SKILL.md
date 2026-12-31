---
name: latch-diagnose
description: Diagnose a Latch socket, token, or catalog miss. Use when ping fails, dump is empty, press/set cannot find an id, or the Debug app is running but the CLI cannot connect. Agent-agnostic — ask for slug and CLI path in chat if missing.
---

# Latch diagnose

Fail loud. Do not grant Accessibility. Do not use computer-use.

Works in any coding agent. Shared rules: [docs/agent-contract.md](../../docs/agent-contract.md).

## Before you probe

If slug, Latch checkout path, or whether the Debug app is running are
unknown, ask in chat. Numbered options. Wait.

CLI:

```sh
bash <latch>/cli/latch.sh --app <slug> <command>
```

Drop `--app` when `.latch.json` or `LATCH_APP` already names the slug.

## Socket / token

```sh
bash <latch>/cli/latch.sh --app <slug> doctor
ls -l ~/Library/Application\ Support/<slug>-dev/latch.sock \
      ~/Library/Application\ Support/<slug>-dev/latch.token
```

| Symptom | Cause | Fix |
|---|---|---|
| token missing | Debug app never started Latch | `Latch.start(app:)` in DEBUG boot |
| socket not listening | Release build, or start still binding | `wait boot --state ready`; rebuild Debug if it stays down |
| boot stays `starting` | Socket has not reached listen | Wait; if it never flips, start failed before listen |
| boot is `failed` | Bind/listen error | Check path length / leftover socket; restart Debug |
| `unauthenticated` | CLI reading a stale token | Restart the app so it rewrites `latch.token` |
| slug mismatch | `--app notes` vs `Latch.start(app: "Notes")` | Same slug both sides |

## Catalog miss

```sh
bash <latch>/cli/latch.sh --app <slug> ids
bash <latch>/cli/latch.sh --app <slug> catalog
bash <latch>/cli/latch.sh --app <slug> ax find <id>
```

1. Window visible? `query windows` / `wait window`.
   Hidden vs gone: `window hide` leaves `exists: true`,
   `visible: false`. A missing name or `exists: false` is not hidden.
   SwiftUI `WindowGroup` identifiers (`main-AppWindow-1`) match as `main` for a single window. A second instance is listed as `main-AppWindow-2`. Short-name commands follow the window on screen.
   `visible` plus `catalogNodes: 0` is a render stall: the window
   ordered front, SwiftUI never mounted. `ping.display` `asleep` is
   the usual cause (AppKit animation completions do not fire).
2. Host that mounts the control pressed? (tab rail, sheet, mode).
3. `ax find` the id. Not found → not registered. The message lists
   nearby catalog ids. Follow `skills/latch-register/SKILL.md`.
4. Do not add an AX pin.

`wait ax` timeout prints `diagnostic:` (`name ✓/✗ n nodes`) instead of
a bare `timeout:`. Display asleep is named on the timeout line.

Unlabeled `ax dump` is a probe. Press / set / find never fall through
to it. Catalog is the contract. A system alert (OK / Cancel, no catalog
id) is `ax dismiss`, not an AX pin.

## Press / set fail

| Error | Meaning |
|---|---|
| `notFound` | Id is not registered, or `ax dismiss` found no dialog / no matching title. Nearby ids are a hint to register. |
| `actionUnavailable` | Registered, but no press/set handler, or unknown named action |
| `unavailable` (disabled) | Registered, `enabled` is false. Wait `ax --enabled`, then retry. |
| `invalidValue` | Encoding wrong (`yes` instead of `true`) |

Set writes the view-model binding. If find shows the VoiceOver label
instead of the value, the control is not registered as a field.

## Screenshot

Captures this app's own window via `ScreenCaptureKit`
(`SCShareableContent.currentProcess`, no Screen Recording permission;
title bar, toolbar, Liquid Glass, and Metal included) on macOS or
`drawHierarchy` on iOS, or crops to one registered element's visible
area with `screenshot <window> <id>`. Add `--frame white|black` and
optionally `--padding <points>` (default 32; range 0–256) for rounded
corners and a matching matte. On macOS the window must be ordered on
screen on an awake display. Catalog frames stay 0. That is not a Latch
outage.
