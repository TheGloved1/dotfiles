#!/usr/bin/env bash
# Toggle PipeWire playback streams associated with the focused Umbriel window.
set -euo pipefail

notify() {
  command -v notify-send >/dev/null 2>&1 && notify-send -u "${3:-low}" "$1" "${2:-}" 2>/dev/null || true
}

for tool in umbriel pactl python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    notify "Window Mute" "Missing required tool: $tool" critical
    exit 1
  fi
done

mapfile -t metadata < <(
  umbriel focused-window --json 2>/dev/null | python3 -c '
import json, sys
try:
    value = json.load(sys.stdin)
    while isinstance(value, dict):
        for key in ("ok", "Ok", "window", "focused_window", "FocusedWindow"):
            if key in value:
                value = value[key]
                break
        else:
            break
    if isinstance(value, dict):
        print(value.get("pid") or "")
        print(value.get("title") or "focused window")
        print(value.get("app_id") or value.get("appId") or "")
except Exception:
    pass
'
)

pid="${metadata[0]:-}"
title="${metadata[1]:-focused window}"
app_id="${metadata[2]:-}"

descendants() {
  local root="$1"
  local -A seen=( ["$root"]=1 )
  local queue=("$root")
  local output=()
  while ((${#queue[@]})); do
    local current="${queue[0]}"
    queue=("${queue[@]:1}")
    local children
    children=$(cat "/proc/$current/task/"*/children 2>/dev/null || true)
    [[ -n "$children" ]] || children=$(ps --ppid "$current" -o pid= 2>/dev/null || true)
    for child in $children; do
      [[ -n "${seen[$child]:-}" ]] && continue
      seen["$child"]=1
      output+=("$child")
      queue+=("$child")
    done
  done
  printf '%s\n' "${output[@]:-}"
}

pidset=""
if [[ "$pid" =~ ^[0-9]+$ && "$pid" != 0 ]]; then
  pidset="$pid"$'\n'"$(descendants "$pid")"
fi

mapfile -t matches < <(
  PIDSET="$pidset" APP_ID="$app_id" pactl list sink-inputs 2>/dev/null | python3 -c '
import os, re, sys
pidset = {x for x in os.environ.get("PIDSET", "").splitlines() if x}
appid = os.environ.get("APP_ID", "").lower()
blocks = re.split(r"(?m)^Sink Input #", sys.stdin.read())
matches = []
for block in blocks[1:]:
    match = re.match(r"(\d+)", block)
    if not match:
        continue
    index = match.group(1)
    props = dict(re.findall(r"(?m)^\s+([\w.\-]+)\s*=\s*\"?([^\"]*)\"?\s*$", block))
    muted = "yes" if re.search(r"(?m)^\s*Mute:\s*yes", block) else "no"
    stream_pid = props.get("application.process.id", "").strip()
    names = " ".join(props.get(key, "") for key in ("application.name", "node.name", "media.name")).lower()
    if (stream_pid and stream_pid in pidset) or (appid and appid in names):
        matches.append(f"{index} {muted}")
print("\n".join(dict.fromkeys(matches)))
'
)

if ((${#matches[@]} == 0)); then
  notify "Window Mute" "No audio streams for $title"
  exit 0
fi

target=0
label="Unmuted"
for line in "${matches[@]}"; do
  if [[ "$line" == *" no" ]]; then
    target=1
    label="Muted"
    break
  fi
done

count=0
for line in "${matches[@]}"; do
  index="${line%% *}"
  if pactl set-sink-input-mute "$index" "$target" 2>/dev/null; then
    count=$((count + 1))
  fi
done

if ((count)); then
  notify "Window Mute" "$label $title ($count stream(s))"
else
  notify "Window Mute" "Failed to toggle mute for $title" critical
  exit 1
fi
