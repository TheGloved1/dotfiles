#!/usr/bin/env bash
# Keep xwayland-satellite alive in the niri session.
# Restart on crash; exit if niri session is gone.
export DISPLAY="${DISPLAY:-:0}"
while true; do
  /usr/bin/xwayland-satellite :0
  rc=$?
  # If niri/wayland socket is gone, stop.
  if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${NIRI_SOCKET:-}" ]; then
    exit 0
  fi
  sleep 1
done
