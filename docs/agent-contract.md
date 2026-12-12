# Agent contract

Every Latch skill follows this. Claude Code, Codex, Cursor, and any
other coding agent can run them.

## Ask

- Numbered questions in **chat**, lettered options.
- One batch of 2–4, then wait.
- A host multi-choice tool is optional. Plain text is enough.
- Do not stall because a host ask-user tool, a slash command, or a
  vendor skill loader is missing.
- Skip only what this thread already answered. Confirm that skip in one
  line. Do not invent a slug, boot site, id, or window name.

## Tools

- Drive the app with the project CLI (`./latch.sh …` or
  `APP_ROOT/latch.sh …`) when that wrapper exists.
- Fallback: `bash <latch>/cli/latch.sh --app <slug> …`.
  `<latch>` is the Latch checkout the human pointed at.
  Drop `--app` only when `.latch.json` or `LATCH_APP` already
  names the slug. Keep the `--app` form otherwise.
- `latch` on PATH is optional. Do not require a brew install to proceed.
- Read and search the repo with whatever file tools the host has.
- Do not click the GUI. Do not photograph the screen. Do not grant
  Accessibility. Do not use System Events.
- Do not move the user's pointer (`mouse drag-session` /
  `mouse drag-session-point`) or foreground the app to run it without
  explicit user permission.

## Where instructions live

- **AGENTS.md** is the portable floor. Every agent reads it.
- Copy a skill file into `.agents/skills/`, `.claude/skills/`,
  `.cursor/skills/`, or another folder only when that folder exists or
  the human named it.
- Do not invent a hidden vendor directory.
- Cross-links to other Latch skills are markdown paths in the Latch
  repo. "Follow `skills/latch-register/SKILL.md`" means open that file.
  It does not mean a host-specific Skill tool.

## Product boundary

- Catalog is the driver. Press / set / find never fall through to AX.
  `.accessibilityIdentifier` is not enough. `ax dismiss` is chrome for
  NSAlert / SwiftUI `.alert`, not a catalog id.
- `.latch` and the catalog calls compile in every build. In Release
  registration is a no-op: `snapshot()` is empty and `press` / `set` /
  `find` throw `notFound`. No socket, no AX, no screenshot.
- In-app assistant: `Latch.snapshot` / `press` / `set`, DEBUG builds
  only. No socket.
- Product verbs stay in the app.
- A state that lasts milliseconds is asserted from value history, not
  polled. The host opts ids in with `Latch.start(app:history:)`; then
  `ax find <id> --history` returns every value that id published, oldest
  first. History records republishes, so two changes in one main-actor turn
  collapse. A non-opted-in id fails loud.
- `Latch.start` is DEBUG-only. Do not ship the socket as a product feature.
