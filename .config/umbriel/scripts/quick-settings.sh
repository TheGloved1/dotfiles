#!/usr/bin/env bash
# Umbriel/Noctalia quick-settings menu. It deliberately contains no Niri or
# Hyprland paths; the compositor config is the single Umbriel config.toml.
set -euo pipefail

notify() {
  command -v notify-send >/dev/null 2>&1 && notify-send -u "${3:-low}" "$1" "${2:-}" 2>/dev/null || true
}

CONFIG_ROOT="${XDG_CONFIG_HOME:-$HOME/.config}/umbriel"
TERMINAL="${TERMINAL:-kitty}"
EDITOR_CMD="${VISUAL:-${EDITOR:-nvim}}"

items=(
  "Edit Umbriel Config|$CONFIG_ROOT/config.toml"
  "Edit Noctalia Generated Theme|$CONFIG_ROOT/noctalia.toml"
  "Rebuild Dynamic Rules|$CONFIG_ROOT/scripts/dynamic-rules.sh --rebuild"
  "Validate Umbriel Config|umbriel config validate -c $CONFIG_ROOT/config.toml"
  "Inspect Windows|umbriel windows"
  "Inspect Workspaces|umbriel workspaces"
  "GTK Settings|nwg-look"
  "Qt Settings|qt6ct"
)

display=$(printf '%s\n' "${items[@]}" | cut -d'|' -f1)
chosen=""
if command -v noctalia >/dev/null 2>&1; then
  chosen=$(printf '%s\n' "$display" | noctalia dmenu -p "Quick Settings" 2>/dev/null || true)
elif command -v rofi >/dev/null 2>&1; then
  chosen=$(printf '%s\n' "$display" | rofi -dmenu -i -p "Quick Settings" 2>/dev/null || true)
else
  notify "Quick Settings" "Install Noctalia dmenu or rofi"
  exit 0
fi

[[ -n "$chosen" ]] || exit 0
entry=$(printf '%s\n' "${items[@]}" | grep -F -- "$chosen|" | head -n1)
target="${entry#*|}"
[[ -n "$target" ]] || exit 0

case "$target" in
  "$CONFIG_ROOT/config.toml"|"$CONFIG_ROOT/noctalia.toml")
    exec "$TERMINAL" -e "$EDITOR_CMD" "$target"
    ;;
  *)
    exec bash -lc "$target"
    ;;
esac
