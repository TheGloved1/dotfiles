#!/usr/bin/env bash
# Unified focus navigation:
#   up/down  - cycle tabs, then windows, then workspaces
#   left/right - move spatially, wrapping at the workspace edge
set -euo pipefail

direction=${1:-}
case "$direction" in
    up|down|left|right) ;;
    *) exit 2 ;;
esac

windows=$(umbriel windows --json 2>/dev/null) || exit 0
focused=$(umbriel focused-window --json 2>/dev/null || true)
if [[ -z "$focused" ]]; then
    # `focused-window` can be unavailable while a layer or tab transition is
    # briefly holding the seat; use the focused visible entry in the snapshot.
    focused=$(jq -c 'map(select(.focused == true and .visible == true)) | .[0] // empty' <<<"$windows")
fi

if [[ "$direction" == up || "$direction" == down ]]; then
    if [[ -z "$focused" ]]; then
        # Empty workspaces have no focused window for the directional fallback.
        if [[ "$direction" == down ]]; then
            exec umbriel msg workspace-next
        fi
        exec umbriel msg workspace-previous
    fi

    if jq -e '.tabbed == true and .tab_index >= 0' >/dev/null <<<"$focused"; then
        tab_index=$(jq -r '.tab_index' <<<"$focused")
        workspace=$(jq -r '.workspace' <<<"$focused")
        column=$(jq -r '.column' <<<"$focused")
        row=$(jq -r '.row' <<<"$focused")

        if [[ "$direction" == down ]]; then
            has_adjacent_tab=$(jq -r \
                --arg workspace "$workspace" \
                --argjson column "$column" \
                --argjson row "$row" \
                --argjson tab_index "$tab_index" \
                'any(.[];
                    .workspace == $workspace and
                    .column == $column and
                    .tabbed == true and
                    .tab_index > $tab_index and
                    .row == ($row + (.tab_index - $tab_index))
                )' <<<"$windows")
            if [[ "$has_adjacent_tab" == true ]]; then
                exec umbriel msg column-focus-tab-next
            fi
            exec umbriel msg window-focus-or-workspace-down
        fi

        has_adjacent_tab=$(jq -r \
            --arg workspace "$workspace" \
            --argjson column "$column" \
            --argjson row "$row" \
            --argjson tab_index "$tab_index" \
            'any(.[];
                .workspace == $workspace and
                .column == $column and
                .tabbed == true and
                .tab_index < $tab_index and
                .row == ($row - ($tab_index - .tab_index))
            )' <<<"$windows")
        if [[ "$has_adjacent_tab" == true ]]; then
            exec umbriel msg column-focus-tab-previous
        fi
    fi

    if [[ "$direction" == down ]]; then
        exec umbriel msg window-focus-or-workspace-down
    fi
    exec umbriel msg window-focus-or-workspace-up
fi

# Horizontal movement stays spatial. Only wrap when native directional focus
# leaves the focus unchanged at the edge of the current workspace.
if [[ "$direction" == left ]]; then
    directional_action=window-focus-left
    edge_action=column-focus-last
else
    directional_action=window-focus-right
    edge_action=column-focus-first
fi

[[ -n "$focused" ]] || exit 0
initial_id=$(jq -r '.id' <<<"$focused")
umbriel msg "$directional_action" >/dev/null 2>&1 || true
sleep 0.02

after=$(umbriel focused-window --json 2>/dev/null || true)
if [[ -z "$after" ]]; then
    after=$(umbriel windows --json 2>/dev/null | jq -c \
        'map(select(.focused == true and .visible == true)) | .[0] // empty' || true)
fi

if [[ -n "$after" && "$(jq -r '.id' <<<"$after")" != "$initial_id" ]]; then
    exit 0
fi

exec umbriel msg "$edge_action"
