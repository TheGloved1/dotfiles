#!/usr/bin/env bash
# Reproduce Kitty's scrolling-column sizing across multiple windows.
#
# The test uses Umbriel IPC throughout. It chooses an unused workspace on the
# focused output, launches Kitty one window at a time, records the live window
# geometry after each launch, and prints the rules/logs needed to explain the
# result. Test windows are left open by default; pass --cleanup to close only
# the windows created by this run.
set -u

if ! command -v umbriel >/dev/null 2>&1; then
    printf 'error: umbriel is not on PATH\n' >&2
    exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
    printf 'error: jq is required\n' >&2
    exit 1
fi

KEEP=1
COUNT=3
if [[ ${1:-} == --cleanup ]]; then
    KEEP=0
    shift
fi
if [[ ${1:-} =~ ^[1-9][0-9]*$ ]]; then
    COUNT=$1
fi

STAMP=$(date +%Y%m%d-%H%M%S)
LOG_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/umbriel"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/kitty-column-test-$STAMP.log"
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/umbriel-kitty-test.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT

exec > >(tee "$LOG") 2>&1

RUN_SINCE=$(date --iso-8601=seconds)
printf 'Kitty column sizing reproduction\n'
printf 'Started: %s\n' "$RUN_SINCE"
printf 'Log: %s\n' "$LOG"
printf 'Requested Kitty windows: %s\n\n' "$COUNT"

ipc() {
    printf '\n$ umbriel %q' "$@"
    printf '\n'
    umbriel "$@"
}

snapshot() {
    local label=$1
    local windows_file="$TMP_DIR/windows-$label.json"
    local outputs_file="$TMP_DIR/outputs-$label.json"
    local workspaces_file="$TMP_DIR/workspaces-$label.json"

    umbriel windows --json >"$windows_file"
    umbriel outputs --json >"$outputs_file"
    umbriel workspaces --json >"$workspaces_file"

    printf '\n===== SNAPSHOT: %s =====\n' "$label"
    printf '%s\n' '-- active/focused workspaces --'
    jq -c '.[] | select(.active or .focused) | {id,index,name,active,focused,occupied,window_count,output,layout}' "$workspaces_file"
    printf '%s\n' '-- all windows on test workspace --'
    jq --arg ws "$TEST_WS_ID" '[.[] | select(.workspace == $ws) | {
        id,app_id,title,pid,workspace,output,column,row,x,y,w,h,
        floating,focused,active,fullscreen,maximized,maximized_to_edges,
        windowed_fullscreen,tabbed,tab_index
    }]' "$windows_file"
    printf '%s\n' '-- Kitty geometry and width fraction --'
    local usable_width
    usable_width=$(jq -r --arg out "$TEST_OUTPUT" '.[] | select(.name == $out) | .usable_area.width' "$outputs_file")
    jq -r --arg ws "$TEST_WS_ID" --argjson usable_width "$usable_width" '
        [.[] | select(.workspace == $ws and ((.app_id // "") | test("kitty"; "i")))][] |
        "id=\(.id) app_id=\(.app_id) title=\(.title | @json) x=\(.x) w=\(.w) usable_width=\($usable_width) fraction=\(((.w / $usable_width) * 100 | round))% floating=\(.floating) maximized=\(.maximized) fullscreen=\(.fullscreen) focused=\(.focused)"' "$windows_file"
    printf '%s\n' '-- raw Kitty records --'
    jq --arg ws "$TEST_WS_ID" '[.[] | select(.workspace == $ws and ((.app_id // "") | test("kitty"; "i")))]' "$windows_file"
}

printf '%s\n' '===== SESSION ====='
date
printf 'WAYLAND_DISPLAY=%s\nXDG_CURRENT_DESKTOP=%s\nUMBRIEL_SOCKET=%s\n' \
    "${WAYLAND_DISPLAY:-}" "${XDG_CURRENT_DESKTOP:-}" "${UMBRIEL_SOCKET:-}"
umbriel --version 2>&1 || true

printf '\n===== CONFIG VALIDATION =====\n'
umbriel config validate -c "$HOME/.config/umbriel/config.toml" 2>&1 || true

printf '\n===== RELEVANT CONFIG =====\n'
for file in \
    "$HOME/.config/umbriel/layout.toml" \
    "$HOME/.config/umbriel/rules.toml" \
    "$HOME/.config/umbriel/dynamic.toml"; do
    if [[ -f $file ]]; then
        printf '\n--- %s ---\n' "$file"
        nl -ba "$file" | rg -n -C 5 \
            'default_extent_fraction|default_scrolling_extent|extent_presets|is_alone|match\.app_id|match\.title|kitty|default_floating|default_maximize|window_rule|BEGIN UMBRIEL|END UMBRIEL' \
            || true
    fi
done

printf '\n===== IPC: SELECT UNUSED WORKSPACE =====\n'
umbriel outputs --json >"$TMP_DIR/initial-outputs.json"
umbriel workspaces --json >"$TMP_DIR/initial-workspaces.json"

ORIGINAL_WS=$(jq -c '[.[] | select(.active == true and .focused == true and .output != null)] | .[0] // empty' "$TMP_DIR/initial-workspaces.json")
if [[ -z $ORIGINAL_WS ]]; then
    printf 'error: could not identify the currently focused workspace\n' >&2
    exit 2
fi
ORIGINAL_WS_INDEX=$(jq -r '.index' <<<"$ORIGINAL_WS")
ORIGINAL_OUTPUT=$(jq -r '.output' <<<"$ORIGINAL_WS")
printf 'Original focused workspace: id=%s index=%s output=%s\n' \
    "$(jq -r '.id' <<<"$ORIGINAL_WS")" "$ORIGINAL_WS_INDEX" "$ORIGINAL_OUTPUT"

TEST_OUTPUT=$(jq -r '.[] | select(.focused == true and .enabled == true) | .name' "$TMP_DIR/initial-outputs.json" | head -n 1)
if [[ -z $TEST_OUTPUT ]]; then
    printf 'error: no focused enabled output found\n' >&2
    exit 2
fi

TEST_WS=$(jq -c --arg output "$TEST_OUTPUT" '
    map(select(.output == $output and .window_count == 0 and .active == false))
    | sort_by(.index)
    | .[0] // empty
' "$TMP_DIR/initial-workspaces.json")
if [[ -z $TEST_WS ]]; then
    printf 'error: no unused inactive workspace exists on %s; refusing to disturb a populated workspace\n' "$TEST_OUTPUT" >&2
    exit 2
fi

TEST_WS_ID=$(jq -r '.id' <<<"$TEST_WS")
TEST_WS_INDEX=$(jq -r '.index' <<<"$TEST_WS")
printf 'Selected output: %s\n' "$TEST_OUTPUT"
printf 'Selected unused workspace: id=%s index=%s name=%s\n' \
    "$TEST_WS_ID" "$TEST_WS_INDEX" "$(jq -r '.name' <<<"$TEST_WS")"

ipc msg workspace-switch --index "$TEST_WS_INDEX" --output "$TEST_OUTPUT"

for _ in {1..20}; do
    CURRENT=$(umbriel workspaces --json)
    ACTIVE_MATCH=$(jq -r --arg ws "$TEST_WS_ID" '.[] | select(.id == $ws and .active == true and .focused == true and .window_count == 0) | .id' <<<"$CURRENT")
    if [[ $ACTIVE_MATCH == "$TEST_WS_ID" ]]; then
        break
    fi
    sleep 0.1
done

VERIFY=$(umbriel workspaces --json | jq -c --arg ws "$TEST_WS_ID" '.[] | select(.id == $ws)')
printf 'Workspace after switch: %s\n' "$VERIFY"
if [[ $(jq -r '.active' <<<"$VERIFY") != true || $(jq -r '.window_count' <<<"$VERIFY") != 0 ]]; then
    printf 'error: selected workspace was not active and empty\n' >&2
    exit 2
fi

snapshot before

for number in $(seq 1 "$COUNT"); do
    snapshot "before-$number"
    printf '\n===== IPC: LAUNCH KITTY %s/%s =====\n' "$number" "$COUNT"
    LAUNCH_TIME=$(date --iso-8601=seconds)
    printf 'Launch time: %s\n' "$LAUNCH_TIME"
    ipc msg spawn kitty

    FOUND=0
    for _ in {1..50}; do
        CURRENT_WINDOWS=$(umbriel windows --json)
        KITTY_COUNT=$(jq --arg ws "$TEST_WS_ID" '[.[] | select(.workspace == $ws and ((.app_id // "") | test("kitty"; "i")))] | length' <<<"$CURRENT_WINDOWS")
        if (( KITTY_COUNT >= number )); then
            FOUND=1
            break
        fi
        sleep 0.1
    done
    if (( FOUND == 0 )); then
        printf 'error: Kitty %s did not appear on the test workspace\n' "$number" >&2
        printf '%s\n' "$CURRENT_WINDOWS"
        break
    fi

    snapshot "after-$number"
done

printf '\n===== COMPOSITOR JOURNAL SINCE TEST START =====\n'
journalctl --user -u umbriel.service --since "$RUN_SINCE" --no-pager 2>&1 || true

printf '\n===== FINAL IPC STATE =====\n'
ipc windows --json
ipc workspaces --json

if (( KEEP == 0 )); then
    printf '\n===== CLEANUP CREATED TEST WINDOWS =====\n'
    FINAL_WINDOWS=$(umbriel windows --json)
    jq -r --arg ws "$TEST_WS_ID" '[.[] | select(.workspace == $ws and ((.app_id // "") | test("kitty"; "i")))] | .[].id' <<<"$FINAL_WINDOWS" |
        while IFS= read -r id; do
            [[ -n $id ]] || continue
            ipc msg window-kill "$id" || true
        done
else
    printf '\nTest windows were left open. Re-run with --cleanup to close Kitty windows created on a fresh test workspace.\n'
fi

if (( KEEP == 0 )); then
    printf '\n===== RESTORE ORIGINAL WORKSPACE =====\n'
    ipc msg workspace-switch --index "$ORIGINAL_WS_INDEX" --output "$ORIGINAL_OUTPUT" || true
fi

printf '\nFinished. Full output: %s\n' "$LOG"
