#!/usr/bin/env bash
# Keep xwayland-satellite alive, bound to the current Niri session.
# Waits for a Niri socket if none is found. Rebinds if the session changes.
set -u

export DISPLAY="${DISPLAY:-:0}"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

find_niri_socket() {
  # Prefer explicitly set NIRI_SOCKET if it exists.
  if [[ -n "${NIRI_SOCKET:-}" && -S "${NIRI_SOCKET}" ]]; then
    printf '%s\n' "${NIRI_SOCKET}"
    return 0
  fi

  # Prefer socket matching WAYLAND_DISPLAY.
  if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    local match
    match=$(ls -1 "$RUNTIME_DIR"/niri."$WAYLAND_DISPLAY".*.sock 2>/dev/null | head -n1 || true)
    if [[ -n "$match" && -S "$match" ]]; then
      printf '%s\n' "$match"
      return 0
    fi
  fi

  # Fall back to newest niri socket.
  local newest
  newest=$(ls -1t "$RUNTIME_DIR"/niri.wayland-*.sock 2>/dev/null | head -n1 || true)
  if [[ -n "$newest" && -S "$newest" ]]; then
    printf '%s\n' "$newest"
    return 0
  fi

  return 1
}

socket_wayland_display() {
  local sock base
  sock="$1"
  base=$(basename "$sock")
  if [[ "$base" =~ ^niri\.(wayland-[0-9]+)\.[0-9]+\.sock$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  fi
}

while true; do
  sock=""
  while ! sock=$(find_niri_socket); do
    sleep 1
  done

  export NIRI_SOCKET="$sock"
  wd=$(socket_wayland_display "$sock" || true)
  if [[ -n "${wd:-}" ]]; then
    export WAYLAND_DISPLAY="$wd"
  fi

  # If an xwayland-satellite is already serving DISPLAY for a different Niri session, replace it.
  while IFS= read -r pid; do
    [[ -z "$pid" ]] && continue
    [[ "$pid" == "$$" ]] && continue
    other_sock=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^NIRI_SOCKET=//p' | head -n1 || true)
    if [[ -n "$other_sock" && "$other_sock" != "$sock" ]]; then
      kill "$pid" 2>/dev/null || true
    fi
  done < <(pgrep -f '/usr/bin/xwayland-satellite' 2>/dev/null || true)

  /usr/bin/xwayland-satellite "$DISPLAY"
  rc=$?
  sleep 1
done
