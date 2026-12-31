#!/usr/bin/env bash
# Latch CLI. Talks to latch.sock with the same newline-JSON one-shot
# envelope as the Swift server. Wait lives here (poll query*) so the
# server never pins a Task past its 10s recv budget.

set -euo pipefail

app=""
app_from_flag=""
app_source=""
slug_file=""
target_ios=0
data_dir=""
socket_path=""
token_path=""
record_cleanup_active=0

usage() {
    cat >&2 <<'EOF'
latch [--app slug] [--ios] <command> [args]

Resolve the socket from, first hit wins:
  --app, LATCH_APP, then cwd-to-root .latch.json ({"app":"<slug>"}).

  ~/Library/Application Support/<app>-dev/latch.sock      (macOS)
  ~/Library/Application Support/<app>-ios-dev/latch.sock  (iOS Simulator, --ios)

Commands:
  ping
  doctor
  ids
  query boot
  query windows
  window show <name>
  window hide <name>
  wait boot --state <state> [--timeout 30]
  wait window <name> [--hidden] [--timeout 30]
  wait ax <id> [--value <string>] [--enabled|--disabled] [--timeout 30]
  ax dump [--labeled] [window]
  ax find <id> [--history]
    --history adds the recorded (time, value) sequence; the id must be opted in
    with Latch.start(app:history:). Times are ms on the app's monotonic clock.
  ax press <id> [action]
  ax set <id> <value>
  ax drag <from-id> <to-id>
  ax drop <to-id> <text>
  ax dismiss [button]
  key <window> <key> [command] [shift] [option] [control]
    key is a letter, a digit, return, tab, space, delete, escape, left, right, up or down
  mouse click <id> [left|right]
  mouse click-point <window> <x> <y> [left|right]
  mouse drag <from-id> <to-id>
  mouse drag-point <window> <x> <y> <to-x> <to-y>
  mouse drag-point <window> <x> <y> <to-window> <to-x> <to-y>
  catalog [window]
  coverage [window] [--fail-under <percent>]
    lists actionable controls with no catalog id; exits 1 below the threshold
  screenshot <window> [id] [--frame white|black] [--padding <points>]
    --frame adds rounded screenshot corners and a white or black matte
    --padding uses points (0–256); frame-only default is 32, padding alone uses white
  render <id> [--scale <factor>] [--frame white|black] [--padding <points>]
  render <id> --sweep <from> <to> <steps> --scrub <scrub-id> [--scale <factor>] [--frame white|black] [--padding <points>]
    renders a LatchRenderable SwiftUI subtree via ImageRenderer (includes Metal shaders)
    --sweep steps <scrub-id> across <from>..<to> (2–24 steps) into one contact-sheet PNG
  record start <window> [id] [--fps <1-60>] [--scale <factor>] [--codec h264|hevc]
  record stop
  record <window> [id] --duration <seconds> [--fps <1-60>] [--scale <factor>] [--codec h264|hevc]
    records a window or element to .mp4 (macOS uses ScreenCaptureKit currentProcess, no permission)
EOF
    exit 64
}

intrusive_drag_session() {
    local verb="$1"
    shift
    if [[ $# -eq 0 ]]; then
        usage
    fi
    local allow=0
    local positional=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --allow-intrusive-mouse-takeover)
                allow=1
                shift
                ;;
            *)
                positional+=("$1")
                shift
                ;;
        esac
    done
    if [[ "$allow" -ne 1 ]]; then
        echo "error: mouse drag-session moves the user's real cursor and is refused by default. Use 'ax drag' (drag-and-drop) or 'mouse drag' (DragGesture / mouseDragged) instead — neither touches the pointer. Only use 'mouse drag-session' after getting explicit user permission (or inside an isolated VM), with --allow-intrusive-mouse-takeover." >&2
        exit 64
    fi
    if [[ "$verb" == "drag-session" ]]; then
        [[ "${#positional[@]}" -eq 2 ]] || usage
        query mouseDragSession "$(printf '{"from":%s,"to":%s,"allowIntrusiveMouseTakeover":true}' "$(json_escape "${positional[0]}")" "$(json_escape "${positional[1]}")")"
    elif [[ "${#positional[@]}" -eq 6 ]]; then
        query mouseDragSessionPoint "$(printf '{"window":%s,"x":%s,"y":%s,"toWindow":%s,"toX":%s,"toY":%s,"allowIntrusiveMouseTakeover":true}' "$(json_escape "${positional[0]}")" "$(json_number "${positional[1]}")" "$(json_number "${positional[2]}")" "$(json_escape "${positional[3]}")" "$(json_number "${positional[4]}")" "$(json_number "${positional[5]}")")"
    elif [[ "${#positional[@]}" -eq 5 ]]; then
        query mouseDragSessionPoint "$(printf '{"window":%s,"x":%s,"y":%s,"toX":%s,"toY":%s,"allowIntrusiveMouseTakeover":true}' "$(json_escape "${positional[0]}")" "$(json_number "${positional[1]}")" "$(json_number "${positional[2]}")" "$(json_number "${positional[3]}")" "$(json_number "${positional[4]}")")"
    else
        usage
    fi
}

json_escape() {
    python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"
}

json_number() {
    python3 -c 'import json,sys; print(json.dumps(float(sys.argv[1])))' "$1"
}

json_screenshot_padding() {
    python3 - "$1" <<'PY'
import json, math, sys

try:
    value = float(sys.argv[1])
except ValueError:
    print("error: screenshot padding must be a number from 0 to 256 points.", file=sys.stderr)
    sys.exit(64)
if not math.isfinite(value) or not 0 <= value <= 256:
    print("error: screenshot padding must be a number from 0 to 256 points.", file=sys.stderr)
    sys.exit(64)
print(json.dumps(value))
PY
}

json_render_scale() {
    python3 - "$1" <<'PY'
import json, math, sys

try:
    value = float(sys.argv[1])
except ValueError:
    print("error: render scale must be a positive number up to 4.", file=sys.stderr)
    sys.exit(64)
if not math.isfinite(value) or not 0 < value <= 4:
    print("error: render scale must be a positive number up to 4.", file=sys.stderr)
    sys.exit(64)
print(json.dumps(value))
PY
}

json_record_fps() {
    python3 - "$1" <<'PY'
import json, sys

try:
    value = int(sys.argv[1])
except ValueError:
    print("error: record fps must be an integer from 1 to 60.", file=sys.stderr)
    sys.exit(64)
if not 1 <= value <= 60:
    print("error: record fps must be an integer from 1 to 60.", file=sys.stderr)
    sys.exit(64)
print(json.dumps(value))
PY
}

json_record_scale() {
    python3 - "$1" <<'PY'
import json, math, sys

try:
    value = float(sys.argv[1])
except ValueError:
    print("error: record scale must be a number from 0.25 to 4.", file=sys.stderr)
    sys.exit(64)
if not math.isfinite(value) or not 0.25 <= value <= 4:
    print("error: record scale must be a number from 0.25 to 4.", file=sys.stderr)
    sys.exit(64)
print(json.dumps(value))
PY
}

parse_record_duration() {
    python3 - "$1" <<'PY'
import math, sys

try:
    value = float(sys.argv[1])
except ValueError:
    print("error: record duration must be a positive number of seconds.", file=sys.stderr)
    sys.exit(64)
if not math.isfinite(value) or value <= 0:
    print("error: record duration must be a positive number of seconds.", file=sys.stderr)
    sys.exit(64)
print(value)
PY
}

# shellcheck disable=SC2329 # invoked via trap
cleanup_timed_record() {
    if [[ "$record_cleanup_active" -eq 1 ]]; then
        record_cleanup_active=0
        round_trip recordStop >/dev/null 2>&1 || true
    fi
}

record_command() {
    [[ $# -ge 1 ]] || usage
    local mode="timed"
    case "$1" in
        stop)
            shift
            [[ $# -eq 0 ]] || usage
            query recordStop
            return
            ;;
        start)
            mode="start"
            shift
            [[ $# -ge 1 ]] || usage
            ;;
    esac

    local record_window="$1"
    shift
    local record_id=""
    local record_fps=""
    local record_scale=""
    local record_codec=""
    local record_duration=""
    local has_id=0
    local has_fps=0
    local has_scale=0
    local has_codec=0
    local has_duration=0

    if [[ $# -gt 0 && "$1" != --* ]]; then
        record_id="$1"
        has_id=1
        shift
    fi

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --fps)
                [[ $# -ge 2 ]] || usage
                [[ "$has_fps" -eq 0 ]] || usage
                record_fps="$(json_record_fps "$2")"
                has_fps=1
                shift 2
                ;;
            --scale)
                [[ $# -ge 2 ]] || usage
                [[ "$has_scale" -eq 0 ]] || usage
                record_scale="$(json_record_scale "$2")"
                has_scale=1
                shift 2
                ;;
            --codec)
                [[ $# -ge 2 ]] || usage
                [[ "$has_codec" -eq 0 ]] || usage
                case "$2" in
                    h264|hevc) record_codec="$2" ;;
                    *) echo "error: record codec must be h264 or hevc." >&2; exit 64 ;;
                esac
                has_codec=1
                shift 2
                ;;
            --duration)
                [[ "$mode" == "timed" ]] || usage
                [[ $# -ge 2 ]] || usage
                [[ "$has_duration" -eq 0 ]] || usage
                record_duration="$(parse_record_duration "$2")"
                has_duration=1
                shift 2
                ;;
            *) usage ;;
        esac
    done

    if [[ "$mode" == "timed" && "$has_duration" -eq 0 ]]; then
        echo "error: use 'record start <window>', 'record stop', or pass --duration <seconds>." >&2
        exit 64
    fi

    local record_args
    record_args="$(printf '{"window":%s' "$(json_escape "$record_window")")"
    if [[ "$has_id" -eq 1 ]]; then
        record_args+=",\"id\":$(json_escape "$record_id")"
    fi
    if [[ "$has_fps" -eq 1 ]]; then
        record_args+=",\"fps\":$record_fps"
    fi
    if [[ "$has_scale" -eq 1 ]]; then
        record_args+=",\"scale\":$record_scale"
    fi
    if [[ "$has_codec" -eq 1 ]]; then
        record_args+=",\"codec\":$(json_escape "$record_codec")"
    fi
    record_args+="}"

    if [[ "$mode" == "start" ]]; then
        query recordStart "$record_args"
        return
    fi

    query recordStart "$record_args" >/dev/null
    record_cleanup_active=1
    trap 'cleanup_timed_record; exit 130' INT
    trap 'cleanup_timed_record; exit 143' TERM
    trap cleanup_timed_record EXIT
    python3 -c 'import sys, time; time.sleep(float(sys.argv[1]))' "$record_duration"
    record_cleanup_active=0
    trap - INT TERM EXIT
    query recordStop
}

json_render_sweep() {
    python3 - "$1" "$2" "$3" "$4" <<'PY'
import json, math, sys

scrub, raw_from, raw_to, raw_steps = sys.argv[1:5]
if not scrub:
    print("error: --scrub requires a non-empty catalog id.", file=sys.stderr)
    sys.exit(64)
try:
    start = float(raw_from)
    end = float(raw_to)
except ValueError:
    print("error: --sweep bounds must be numbers.", file=sys.stderr)
    sys.exit(64)
if not math.isfinite(start) or not math.isfinite(end):
    print("error: --sweep bounds must be finite numbers.", file=sys.stderr)
    sys.exit(64)
try:
    steps = int(raw_steps)
except ValueError:
    print("error: --sweep steps must be an integer from 2 to 24.", file=sys.stderr)
    sys.exit(64)
if not 2 <= steps <= 24:
    print("error: --sweep steps must be an integer from 2 to 24.", file=sys.stderr)
    sys.exit(64)
print(json.dumps({"scrub": scrub, "from": start, "to": end, "steps": steps}))
PY
}

parse_latch_json() {
    local file="$1"
    local parsed
    parsed="$(
        python3 - "$file" <<'PY'
import json, sys

path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
except json.JSONDecodeError as error:
    print(f"error: {path} is not valid JSON: {error}", file=sys.stderr)
    sys.exit(1)
except OSError as error:
    print(f"error: cannot read {path}: {error}", file=sys.stderr)
    sys.exit(1)
if not isinstance(data, dict):
    print(f"error: {path} must be a JSON object with an app key.", file=sys.stderr)
    sys.exit(1)
app = data.get("app")
if not isinstance(app, str) or not app.strip():
    print(f"error: {path} is missing a non-empty app string.", file=sys.stderr)
    sys.exit(1)
print(app.strip())
PY
    )"
    app="$parsed"
    app_source=".latch.json"
    slug_file="$file"
}

find_latch_json() {
    local dir="$PWD"
    while true; do
        local candidate="$dir/.latch.json"
        if [[ -f "$candidate" ]]; then
            parse_latch_json "$candidate"
            return
        fi
        local parent
        parent="$(dirname "$dir")"
        if [[ "$parent" == "$dir" ]]; then
            break
        fi
        dir="$parent"
    done
    echo "error: pass --app <slug>, set LATCH_APP, or add .latch.json with {\"app\":\"<slug>\"}." >&2
    exit 1
}

resolve_slug() {
    if [[ -n "$app_from_flag" ]]; then
        app="$app_from_flag"
        app_source="--app"
    elif [[ -n "${LATCH_APP-}" ]]; then
        app="$LATCH_APP"
        app_source="LATCH_APP"
    else
        find_latch_json
    fi
}

resolve_paths() {
    resolve_slug
    local suffix="dev"
    if [[ "$target_ios" -eq 1 ]]; then
        suffix="ios-dev"
    fi
    data_dir="${HOME}/Library/Application Support/${app}-${suffix}"
    socket_path="${data_dir}/latch.sock"
    token_path="${data_dir}/latch.token"
}

read_token() {
    if [[ ! -f "$token_path" ]]; then
        echo "error: Latch token missing at ${token_path}. Is the Debug app running?" >&2
        exit 1
    fi
    tr -d '[:space:]' <"$token_path"
}

round_trip() {
    local command="$1"
    local args_json="${2-}"
    local token
    token="$(read_token)"
    if [[ ! -S "$socket_path" ]]; then
        echo "error: Latch socket is not listening at ${socket_path}. Start the Debug app." >&2
        exit 1
    fi
    local payload
    if [[ -n "$args_json" ]]; then
        payload=$(printf '{"token":%s,"command":%s,"args":%s}' \
            "$(json_escape "$token")" "$(json_escape "$command")" "$args_json")
    else
        payload=$(printf '{"token":%s,"command":%s}' \
            "$(json_escape "$token")" "$(json_escape "$command")")
    fi
    local timeout="${LATCH_SOCKET_TIMEOUT:-30}"
    printf '%s\n' "$payload" | nc -w "$timeout" -U "$socket_path"
}

print_or_fail() {
    local response="$1"
    python3 - "$response" <<'PY'
import json, sys
raw = sys.argv[1]
if not raw.strip():
    print("ipc: no response from Latch socket (timed out or connection closed)", file=sys.stderr)
    sys.exit(1)
try:
    envelope = json.loads(raw)
except json.JSONDecodeError:
    print(f"protocol: unparseable response: {raw}", file=sys.stderr)
    sys.exit(1)
if not envelope.get("ok"):
    err = envelope.get("error") or {}
    print(f"{err.get('code', 'error')}: {err.get('message', 'unknown error')}", file=sys.stderr)
    sys.exit(1)
data = envelope.get("data")
if data not in (None, {}, []):
    print(json.dumps(data, indent=2))
PY
}

query() {
    local command="$1"
    local args_json="${2-}"
    local response
    response="$(round_trip "$command" "$args_json")"
    print_or_fail "$response"
}

coverage() {
    local window="" threshold=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --fail-under)
                [[ $# -ge 2 ]] || usage
                threshold="$2"
                shift 2
                ;;
            *)
                [[ -z "$window" ]] || usage
                window="$1"
                shift
                ;;
        esac
    done
    local response report
    if [[ -n "$window" ]]; then
        response="$(round_trip axCoverage "$(printf '{"window":%s}' "$(json_escape "$window")")")"
    else
        response="$(round_trip axCoverage)"
    fi
    report="$(print_or_fail "$response")"
    python3 - "$report" "$threshold" <<'PY'
import json, sys

report = json.loads(sys.argv[1])
threshold = sys.argv[2]
covered = report["covered"]
total = covered + len(report["uncovered"])
percent = 100.0 if total == 0 else 100.0 * covered / total
print(json.dumps(report, indent=2))
print(f"coverage: {covered}/{total} ({percent:.0f}%)", file=sys.stderr)
if threshold and total == 0:
    print("error: the AX probe found no controls, so there is nothing to measure.", file=sys.stderr)
    sys.exit(1)
if threshold:
    try:
        limit = float(threshold)
    except ValueError:
        print("error: --fail-under must be a number from 0 to 100.", file=sys.stderr)
        sys.exit(64)
    if not 0 <= limit <= 100:
        print("error: --fail-under must be a number from 0 to 100.", file=sys.stderr)
        sys.exit(64)
    if percent < limit:
        sys.exit(1)
PY
}

labeled_dump() {
    local window="${1-}"
    if [[ -n "$window" ]]; then
        round_trip axDump "$(printf '{"window":%s,"labeled":true}' "$(json_escape "$window")")"
    else
        round_trip axDump '{"labeled":true}'
    fi
}

flatten_catalog() {
    python3 - "$1" <<'PY'
import json, sys

def walk(node, out):
    if not isinstance(node, dict):
        return
    ident = node.get("id")
    if ident:
        item = {
            "id": ident,
            "role": node.get("role"),
            "enabled": node.get("enabled"),
            "actions": node.get("actions") or [],
        }
        for key in ("title", "value", "window", "parent", "kind", "choices", "description"):
            val = node.get(key)
            if val not in (None, [], ""):
                item[key] = val
        out.append(item)
    for child in node.get("children") or []:
        walk(child, out)

raw = sys.argv[1]
try:
    envelope = json.loads(raw)
except json.JSONDecodeError:
    print(f"protocol: unparseable response: {raw}", file=sys.stderr)
    sys.exit(1)
if not envelope.get("ok"):
    err = envelope.get("error") or {}
    print(f"{err.get('code', 'error')}: {err.get('message', 'unknown error')}", file=sys.stderr)
    sys.exit(1)
items = []
walk((envelope.get("data") or {}).get("root") or {}, items)
items.sort(key=lambda node: node["id"])
print(json.dumps(items, indent=2))
PY
}

print_ids() {
    python3 - "$1" <<'PY'
import json, sys

def walk(node, out):
    if not isinstance(node, dict):
        return
    ident = node.get("id")
    if ident:
        title = node.get("title")
        role = node.get("role") or ""
        surface = title if title not in (None, "") else role
        out.append((ident, surface))
    for child in node.get("children") or []:
        walk(child, out)

raw = sys.argv[1]
try:
    envelope = json.loads(raw)
except json.JSONDecodeError:
    print(f"protocol: unparseable response: {raw}", file=sys.stderr)
    sys.exit(1)
if not envelope.get("ok"):
    err = envelope.get("error") or {}
    print(f"{err.get('code', 'error')}: {err.get('message', 'unknown error')}", file=sys.stderr)
    sys.exit(1)
items = []
walk((envelope.get("data") or {}).get("root") or {}, items)
items.sort(key=lambda row: row[0])
print("| Id | Surface |")
print("|---|---|")
for ident, surface in items:
    surface = str(surface).replace("|", "\\|")
    print(f"| `{ident}` | {surface} |")
PY
}

doctor() {
    local token_exists="false"
    local token_mode="missing"
    if [[ -f "$token_path" ]]; then
        token_exists="true"
        token_mode="$(stat -f '0%Lp' "$token_path")"
    fi

    local socket_listening="false"
    if [[ -S "$socket_path" ]]; then
        socket_listening="true"
    fi

    local ping_status="failed"
    local ping_code=""
    local boot="unknown"
    local windows=0
    local catalog=0
    local display="unknown"

    if [[ "$token_exists" == "true" && "$socket_listening" == "true" ]]; then
        local response=""
        if response="$(round_trip ping 2>/dev/null)"; then
            local parsed
            parsed="$(
                python3 - "$response" <<'PY'
import json, sys
raw = sys.argv[1]
try:
    envelope = json.loads(raw)
except json.JSONDecodeError:
    print("unparseable\tunknown\t0\t0\tunknown\tprotocol")
    sys.exit(0)
if not envelope.get("ok"):
    err = envelope.get("error") or {}
    print(f"failed\tunknown\t0\t0\tunknown\t{err.get('code', 'error')}")
    sys.exit(0)
data = envelope.get("data") or {}
boot = data.get("boot") or "unknown"
windows = data.get("windows") if isinstance(data.get("windows"), int) else 0
catalog = data.get("catalog") if isinstance(data.get("catalog"), int) else 0
display = data.get("display") or "unknown"
print(f"ok\t{boot}\t{windows}\t{catalog}\t{display}\t")
PY
            )"
            IFS=$'\t' read -r ping_status boot windows catalog display ping_code <<<"$parsed"
        fi
    fi

    local next="ok"
    if [[ "$token_exists" != "true" ]]; then
        next="token missing"
    elif [[ "$socket_listening" != "true" ]]; then
        next="socket down"
    elif [[ "$ping_status" != "ok" ]]; then
        if [[ "$ping_code" == "unauthenticated" ]]; then
            next="token missing"
        else
            next="socket down"
        fi
    elif [[ "$boot" == "starting" ]]; then
        next="still starting"
    elif [[ "$boot" == "failed" ]]; then
        next="boot failed"
    elif [[ "$catalog" -eq 0 ]]; then
        next="empty catalog"
    fi

    echo "slug: ${app}"
    echo "slug_from: ${app_source}"
    if [[ -n "$slug_file" ]]; then
        echo "slug_file: ${slug_file}"
    fi
    echo "token: ${token_path}"
    echo "token_exists: ${token_exists}"
    echo "token_mode: ${token_mode}"
    echo "socket: ${socket_path}"
    echo "socket_listening: ${socket_listening}"
    echo "ping: ${ping_status}"
    echo "boot: ${boot}"
    echo "windows: ${windows}"
    echo "catalog: ${catalog}"
    echo "display: ${display}"
    echo "next: ${next}"

    if [[ "$ping_status" == "ok" && "$boot" != "failed" ]]; then
        exit 0
    fi
    exit 1
}

wait_until() {
    local timeout="$1"
    local label="$2"
    shift 2
    local deadline=$((SECONDS + timeout))
    while ((SECONDS < deadline)); do
        if "$@"; then
            echo "ready: ${label}"
            exit 0
        fi
        sleep 0.2
    done
    print_wait_timeout "$label"
    exit 1
}

print_wait_timeout() {
    local label="$1"
    local display=""
    local ping_response=""
    if ping_response="$(round_trip ping 2>/dev/null)"; then
        display="$(
            python3 - "$ping_response" <<'PY'
import json, sys
try:
    envelope = json.loads(sys.argv[1])
except json.JSONDecodeError:
    sys.exit(0)
if envelope.get("ok") and (envelope.get("data") or {}).get("display") == "asleep":
    print("asleep")
PY
        )"
    fi
    if [[ "$display" == "asleep" ]]; then
        echo "timeout: ${label} (display asleep — AppKit animations may not complete)" >&2
    else
        echo "timeout: ${label}" >&2
    fi
    print_wait_diagnostic
}

print_wait_diagnostic() {
    local response=""
    if ! response="$(round_trip queryWindows 2>/dev/null)"; then
        return 0
    fi
    python3 - "$response" <<'PY'
import json, sys
try:
    envelope = json.loads(sys.argv[1])
except json.JSONDecodeError:
    sys.exit(0)
if not envelope.get("ok"):
    sys.exit(0)
items = (envelope.get("data") or {}).get("items") or []
if not items:
    sys.exit(0)
parts = []
for item in items:
    name = item.get("name") or "?"
    visible = item.get("visible") is True
    exists = item.get("exists") is True
    nodes = item.get("catalogNodes")
    if not isinstance(nodes, int):
        nodes = 0
    mark = "✓" if exists and visible else "✗"
    parts.append(f"{name} {mark} {nodes} nodes")
print("diagnostic: " + " · ".join(parts), file=sys.stderr)
PY
}

socket_ready() {
    [[ -S "$socket_path" && -f "$token_path" ]]
}

boot_ready() {
    local wanted="$1"
    socket_ready || return 1
    local response
    response="$(round_trip queryBoot)"
    python3 - "$response" "$wanted" <<'PY'
import json, sys
try:
    envelope = json.loads(sys.argv[1])
except json.JSONDecodeError:
    sys.exit(1)
if not envelope.get("ok"):
    sys.exit(1)
sys.exit(0 if envelope["data"].get("state") == sys.argv[2] else 1)
PY
}

window_ready() {
    local name="$1"
    local want_visible="$2"
    socket_ready || return 1
    local response
    response="$(round_trip queryWindows)"
    python3 - "$response" "$name" "$want_visible" <<'PY'
import json, sys
try:
    envelope = json.loads(sys.argv[1])
except json.JSONDecodeError:
    sys.exit(1)
name = sys.argv[2]
want = sys.argv[3] == "1"
if not envelope.get("ok"):
    sys.exit(1)
for item in envelope["data"].get("items", []):
    if item.get("name") == name:
        exists = item.get("exists") is True
        visible = item.get("visible") is True
        if not exists:
            sys.exit(1)
        sys.exit(0 if visible == want else 1)
sys.exit(1)
PY
}

ax_ready() {
    local identifier="$1"
    local check_value="$2"
    local want_value="$3"
    local enabled_flag="$4"
    socket_ready || return 1
    local response
    response="$(round_trip axFind "$(printf '{"id":%s}' "$(json_escape "$identifier")")")"
    python3 - "$response" "$check_value" "$want_value" "$enabled_flag" <<'PY'
import json, sys
try:
    envelope = json.loads(sys.argv[1])
except json.JSONDecodeError:
    sys.exit(1)
if not envelope.get("ok"):
    sys.exit(1)
node = (envelope.get("data") or {}).get("node") or {}
check_value = sys.argv[2] == "1"
want_value = sys.argv[3]
enabled_flag = sys.argv[4]
if check_value and node.get("value") != want_value:
    sys.exit(1)
if enabled_flag == "1" and node.get("enabled") is not True:
    sys.exit(1)
if enabled_flag == "0" and node.get("enabled") is not False:
    sys.exit(1)
sys.exit(0)
PY
}

[[ $# -gt 0 ]] || usage

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            [[ $# -ge 2 ]] || usage
            app_from_flag="$2"
            shift 2
            ;;
        --ios)
            target_ios=1
            shift
            ;;
        --help | -h)
            usage
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "error: unknown flag $1" >&2
            usage
            ;;
        *)
            break
            ;;
    esac
done

resolve_paths
[[ $# -gt 0 ]] || usage
command="$1"
shift

case "$command" in
    ping) query ping ;;
    doctor) doctor ;;
    ids)
        print_ids "$(labeled_dump)"
        ;;
    query)
        kind="${1-}"
        shift || true
        case "$kind" in
            boot) query queryBoot ;;
            windows) query queryWindows ;;
            *) usage ;;
        esac
        ;;
    window)
        action="${1-}"
        name="${2-}"
        [[ -n "$name" && ("$action" == "show" || "$action" == "hide") ]] || usage
        if [[ "$action" == "show" ]]; then
            query windowShow "$(printf '{"window":%s}' "$(json_escape "$name")")"
        else
            query windowHide "$(printf '{"window":%s}' "$(json_escape "$name")")"
        fi
        ;;
    wait)
        kind="${1-}"
        shift || true
        timeout=30
        state=""
        hidden=0
        check_value=0
        want_value=""
        enabled_flag=""
        leftover=()
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --timeout)
                    [[ $# -ge 2 ]] || usage
                    timeout="$2"
                    shift 2
                    ;;
                --state)
                    [[ $# -ge 2 ]] || usage
                    state="$2"
                    shift 2
                    ;;
                --hidden) hidden=1; shift ;;
                --visible) hidden=0; shift ;;
                --value)
                    [[ $# -ge 2 ]] || usage
                    check_value=1
                    want_value="$2"
                    shift 2
                    ;;
                --enabled)
                    if [[ "$enabled_flag" == "0" ]]; then
                        echo "error: --enabled and --disabled cannot be combined." >&2
                        exit 1
                    fi
                    enabled_flag=1
                    shift
                    ;;
                --disabled)
                    if [[ "$enabled_flag" == "1" ]]; then
                        echo "error: --enabled and --disabled cannot be combined." >&2
                        exit 1
                    fi
                    enabled_flag=0
                    shift
                    ;;
                *) leftover+=("$1"); shift ;;
            esac
        done
        set -- "${leftover[@]+"${leftover[@]}"}"
        case "$kind" in
            boot)
                [[ -n "$state" ]] || usage
                wait_until "$timeout" "boot ${state}" boot_ready "$state"
                ;;
            window)
                [[ $# -ge 1 ]] || usage
                label="window ${1} $([ "$hidden" = 1 ] && echo hidden || echo visible)"
                wait_until "$timeout" "$label" window_ready "$1" "$([ "$hidden" = 1 ] && echo 0 || echo 1)"
                ;;
            ax)
                [[ $# -ge 1 ]] || usage
                label="ax ${1}"
                if [[ "$check_value" == 1 ]]; then
                    label="${label} value=${want_value}"
                fi
                if [[ "$enabled_flag" == 1 ]]; then
                    label="${label} enabled"
                elif [[ "$enabled_flag" == 0 ]]; then
                    label="${label} disabled"
                fi
                wait_until "$timeout" "$label" ax_ready "$1" "$check_value" "$want_value" "$enabled_flag"
                ;;
            *) usage ;;
        esac
        ;;
    ax)
        verb="${1-}"
        shift || true
        case "$verb" in
            dump)
                labeled=false
                window=""
                while [[ $# -gt 0 ]]; do
                    case "$1" in
                        --labeled) labeled=true; shift ;;
                        *) window="$1"; shift ;;
                    esac
                done
                if [[ -n "$window" ]]; then
                    query axDump "$(printf '{"window":%s,"labeled":%s}' "$(json_escape "$window")" "$labeled")"
                elif [[ "$labeled" == true ]]; then
                    query axDump '{"labeled":true}'
                else
                    query axDump
                fi
                ;;
            find)
                history=false
                id=""
                while [[ $# -gt 0 ]]; do
                    case "$1" in
                        --history) history=true; shift ;;
                        *) [[ -z "$id" ]] || usage; id="$1"; shift ;;
                    esac
                done
                [[ -n "$id" ]] || usage
                query axFind "$(printf '{"id":%s,"history":%s}' "$(json_escape "$id")" "$history")"
                ;;
            press)
                [[ $# -ge 1 ]] || usage
                if [[ $# -ge 2 ]]; then
                    query axPress "$(printf '{"id":%s,"action":%s}' "$(json_escape "$1")" "$(json_escape "$2")")"
                else
                    query axPress "$(printf '{"id":%s}' "$(json_escape "$1")")"
                fi
                ;;
            set)
                [[ $# -ge 2 ]] || usage
                query axSet "$(printf '{"id":%s,"value":%s}' "$(json_escape "$1")" "$(json_escape "$2")")"
                ;;
            drag)
                [[ $# -ge 2 ]] || usage
                query axDrag "$(printf '{"from":%s,"to":%s}' "$(json_escape "$1")" "$(json_escape "$2")")"
                ;;
            drop)
                [[ $# -ge 2 ]] || usage
                query axDrop "$(printf '{"text":%s,"to":%s}' "$(json_escape "$2")" "$(json_escape "$1")")"
                ;;
            dismiss)
                if [[ $# -ge 1 ]]; then
                    query axDismiss "$(printf '{"button":%s}' "$(json_escape "$1")")"
                else
                    query axDismiss
                fi
                ;;
            *) usage ;;
        esac
        ;;
    key)
        [[ $# -ge 2 ]] || usage
        key_window="$1"
        key_name="$2"
        shift 2
        key_modifiers="[]"
        if [[ $# -gt 0 ]]; then
            key_modifiers="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$@")"
        fi
        query keyPress "$(printf '{"window":%s,"key":%s,"modifiers":%s}' "$(json_escape "$key_window")" "$(json_escape "$key_name")" "$key_modifiers")"
        ;;
    mouse)
        verb="${1-}"
        shift || true
        case "$verb" in
            click)
                [[ $# -ge 1 ]] || usage
                if [[ $# -ge 2 ]]; then
                    query mouseClick "$(printf '{"id":%s,"button":%s}' "$(json_escape "$1")" "$(json_escape "$2")")"
                else
                    query mouseClick "$(printf '{"id":%s}' "$(json_escape "$1")")"
                fi
                ;;
            click-point)
                [[ $# -ge 3 ]] || usage
                if [[ $# -ge 4 ]]; then
                    query mouseClickPoint "$(printf '{"window":%s,"x":%s,"y":%s,"button":%s}' "$(json_escape "$1")" "$(json_number "$2")" "$(json_number "$3")" "$(json_escape "$4")")"
                else
                    query mouseClickPoint "$(printf '{"window":%s,"x":%s,"y":%s}' "$(json_escape "$1")" "$(json_number "$2")" "$(json_number "$3")")"
                fi
                ;;
            drag)
                [[ $# -ge 2 ]] || usage
                query mouseDrag "$(printf '{"from":%s,"to":%s}' "$(json_escape "$1")" "$(json_escape "$2")")"
                ;;
            drag-point)
                if [[ $# -eq 6 ]]; then
                    query mouseDragPoint "$(printf '{"window":%s,"x":%s,"y":%s,"toWindow":%s,"toX":%s,"toY":%s}' "$(json_escape "$1")" "$(json_number "$2")" "$(json_number "$3")" "$(json_escape "$4")" "$(json_number "$5")" "$(json_number "$6")")"
                elif [[ $# -eq 5 ]]; then
                    query mouseDragPoint "$(printf '{"window":%s,"x":%s,"y":%s,"toX":%s,"toY":%s}' "$(json_escape "$1")" "$(json_number "$2")" "$(json_number "$3")" "$(json_number "$4")" "$(json_number "$5")")"
                else
                    usage
                fi
                ;;
            drag-session)
                intrusive_drag_session drag-session "$@"
                ;;
            drag-session-point)
                intrusive_drag_session drag-session-point "$@"
                ;;
            *) usage ;;
        esac
        ;;
    coverage)
        coverage "$@"
        ;;
    catalog)
        flatten_catalog "$(labeled_dump "${1-}")"
        ;;
    screenshot)
        [[ $# -ge 1 ]] || usage
        screenshot_window="$1"
        shift
        screenshot_id=""
        screenshot_frame=""
        screenshot_padding=""
        screenshot_has_id=0
        screenshot_has_frame=0
        screenshot_has_padding=0

        if [[ $# -gt 0 && "$1" != --* ]]; then
            screenshot_id="$1"
            screenshot_has_id=1
            shift
        fi

        while [[ $# -gt 0 ]]; do
            case "$1" in
                --frame)
                    [[ $# -ge 2 ]] || usage
                    [[ "$screenshot_has_frame" -eq 0 ]] || usage
                    case "$2" in
                        white|black) screenshot_frame="$2" ;;
                        *) echo "error: screenshot frame must be white or black." >&2; exit 64 ;;
                    esac
                    screenshot_has_frame=1
                    shift 2
                    ;;
                --padding)
                    [[ $# -ge 2 ]] || usage
                    [[ "$screenshot_has_padding" -eq 0 ]] || usage
                    screenshot_padding="$(json_screenshot_padding "$2")"
                    screenshot_has_padding=1
                    shift 2
                    ;;
                *) usage ;;
            esac
        done

        screenshot_args="$(printf '{"window":%s' "$(json_escape "$screenshot_window")")"
        if [[ "$screenshot_has_id" -eq 1 ]]; then
            screenshot_args+=",\"id\":$(json_escape "$screenshot_id")"
        fi
        if [[ "$screenshot_has_frame" -eq 1 || "$screenshot_has_padding" -eq 1 ]]; then
            if [[ "$screenshot_has_frame" -eq 0 ]]; then
                screenshot_frame="white"
            fi
            screenshot_args+=",\"frame\":$(json_escape "$screenshot_frame")"
        fi
        if [[ "$screenshot_has_padding" -eq 1 ]]; then
            screenshot_args+=",\"padding\":$screenshot_padding"
        fi
        screenshot_args+="}"
        query screenshot "$screenshot_args"
        ;;
    render)
        [[ $# -ge 1 ]] || usage
        render_id="$1"
        shift
        render_scale=""
        render_frame=""
        render_padding=""
        render_sweep_from=""
        render_sweep_to=""
        render_sweep_steps=""
        render_scrub=""
        render_has_scale=0
        render_has_frame=0
        render_has_padding=0
        render_has_sweep=0
        render_has_scrub=0

        while [[ $# -gt 0 ]]; do
            case "$1" in
                --scale)
                    [[ $# -ge 2 ]] || usage
                    [[ "$render_has_scale" -eq 0 ]] || usage
                    render_scale="$(json_render_scale "$2")"
                    render_has_scale=1
                    shift 2
                    ;;
                --frame)
                    [[ $# -ge 2 ]] || usage
                    [[ "$render_has_frame" -eq 0 ]] || usage
                    case "$2" in
                        white|black) render_frame="$2" ;;
                        *) echo "error: render frame must be white or black." >&2; exit 64 ;;
                    esac
                    render_has_frame=1
                    shift 2
                    ;;
                --padding)
                    [[ $# -ge 2 ]] || usage
                    [[ "$render_has_padding" -eq 0 ]] || usage
                    render_padding="$(json_screenshot_padding "$2")"
                    render_has_padding=1
                    shift 2
                    ;;
                --sweep)
                    [[ $# -ge 4 ]] || usage
                    [[ "$render_has_sweep" -eq 0 ]] || usage
                    render_sweep_from="$2"
                    render_sweep_to="$3"
                    render_sweep_steps="$4"
                    render_has_sweep=1
                    shift 4
                    ;;
                --scrub)
                    [[ $# -ge 2 ]] || usage
                    [[ "$render_has_scrub" -eq 0 ]] || usage
                    render_scrub="$2"
                    render_has_scrub=1
                    shift 2
                    ;;
                *) usage ;;
            esac
        done

        if [[ "$render_has_sweep" -ne "$render_has_scrub" ]]; then
            echo "error: --sweep and --scrub must be passed together." >&2
            exit 64
        fi

        render_args="$(printf '{"id":%s' "$(json_escape "$render_id")")"
        if [[ "$render_has_scale" -eq 1 ]]; then
            render_args+=",\"scale\":$render_scale"
        fi
        if [[ "$render_has_frame" -eq 1 || "$render_has_padding" -eq 1 ]]; then
            if [[ "$render_has_frame" -eq 0 ]]; then
                render_frame="white"
            fi
            render_args+=",\"frame\":$(json_escape "$render_frame")"
        fi
        if [[ "$render_has_padding" -eq 1 ]]; then
            render_args+=",\"padding\":$render_padding"
        fi
        if [[ "$render_has_sweep" -eq 1 ]]; then
            render_sweep_json="$(json_render_sweep "$render_scrub" "$render_sweep_from" "$render_sweep_to" "$render_sweep_steps")"
            render_args+=",\"sweep\":$render_sweep_json"
        fi
        render_args+="}"
        query render "$render_args"
        ;;
    record)
        record_command "$@"
        ;;
    *) usage ;;
esac
