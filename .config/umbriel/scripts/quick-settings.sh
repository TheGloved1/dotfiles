#!/usr/bin/env bash
# Dynamic Noctalia quick-settings and plugin-panel picker.
#
# The menu is rebuilt on every invocation from the enabled plugin manifests,
# so installing, updating, enabling, or adding a panel requires no script edit.
set -euo pipefail

plugin_root="${NOCTALIA_PLUGIN_ROOT:-${XDG_STATE_HOME:-$HOME/.local/state}/noctalia/plugins/materialized}"
tmpdir=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/noctalia-quick-settings.XXXXXX")
trap 'rm -rf -- "$tmpdir"' EXIT
entries="$tmpdir/entries"

add_entry() {
    local label=$1
    local action=$2
    printf '%s\t%s\n' "$label" "$action" >>"$entries"
}

# Built-in Noctalia surfaces and Control Center contexts.
add_entry "Noctalia / Home" "panel-open control-center home"
add_entry "Noctalia / Media" "panel-open control-center media"
add_entry "Noctalia / Audio" "panel-open control-center audio"
add_entry "Noctalia / Monitor" "panel-open control-center monitor"
add_entry "Noctalia / System" "panel-open control-center system"
add_entry "Noctalia / Network" "panel-open control-center network"
add_entry "Noctalia / Bluetooth" "panel-open control-center bluetooth"
add_entry "Noctalia / Launcher" "panel-open launcher"
add_entry "Noctalia / Clipboard" "panel-open clipboard"
add_entry "Noctalia / Wallpaper" "panel-open wallpaper"
add_entry "Noctalia / Session" "panel-open session"
add_entry "Noctalia / Settings" "settings-open"

declare -A enabled_plugins=()
plugin_list=$(noctalia msg plugins list 2>/dev/null || true)
if [[ -n "$plugin_list" ]]; then
    while IFS= read -r plugin_id; do
        [[ -n "$plugin_id" ]] && enabled_plugins["$plugin_id"]=1
    done < <(awk '$NF == "enabled" { print $1 }' <<<"$plugin_list")
fi

manifest_value() {
    local key=$1
    local manifest=$2
    awk -F= -v key="$key" '
        $0 ~ "^[[:space:]]*" key "[[:space:]]*=" {
            value = $2
            sub(/^[[:space:]]*/, "", value)
            sub(/[[:space:]]*$/, "", value)
            sub(/^"/, "", value)
            sub(/"$/, "", value)
            print value
            exit
        }
    ' "$manifest"
}

panel_ids() {
    local manifest=$1
    awk -F= '
        /^\[\[panel\]\]/ { in_panel = 1; next }
        /^\[\[/ { in_panel = 0 }
        in_panel && /^[[:space:]]*id[[:space:]]*=/ {
            value = $2
            sub(/^[[:space:]]*/, "", value)
            sub(/[[:space:]]*$/, "", value)
            sub(/^"/, "", value)
            sub(/"$/, "", value)
            print value
            in_panel = 0
        }
    ' "$manifest"
}

while IFS= read -r manifest; do
    plugin_id=$(manifest_value id "$manifest")
    [[ -n "$plugin_id" ]] || continue

    # If the running instance answered, only enabled plugins are actionable.
    # If it did not answer, include every local manifest as a useful fallback.
    if [[ -n "$plugin_list" && -z "${enabled_plugins[$plugin_id]:-}" ]]; then
        continue
    fi

    plugin_name=$(manifest_value name "$manifest")
    [[ -n "$plugin_name" ]] || plugin_name="$plugin_id"
    while IFS= read -r panel_id; do
        [[ -n "$panel_id" ]] || continue
        add_entry "Plugin / $plugin_name / $panel_id" \
            "panel-open $plugin_id:$panel_id"
    done < <(panel_ids "$manifest")
done < <(find "$plugin_root" -type f -name plugin.toml -print 2>/dev/null | sort)

sort -f -t $'\t' -k1,1 "$entries" -o "$entries"

if [[ "${1:-}" == "--list" ]]; then
    cut -f1 "$entries"
    exit 0
fi

choice=$(cut -f1 "$entries" | noctalia dmenu --prompt "Noctalia / panels" 2>/dev/null || true)
[[ -n "$choice" ]] || exit 0

action=$(awk -F '\t' -v label="$choice" \
    '$1 == label { print substr($0, index($0, "\t") + 1); exit }' "$entries")
[[ -n "$action" ]] || exit 0

read -r -a command <<<"$action"
exec noctalia msg "${command[@]}"
