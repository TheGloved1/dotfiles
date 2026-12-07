#!/usr/bin/env bash
# --save-workspaces captures the current map, orders named workspaces, and
# moves existing mapped windows. --reorder-workspaces/--apply-workspaces
# reapplies the saved map without replacing it.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$SCRIPT_DIR/dynamic-rules.py" "$@"
