#!/usr/bin/env python3
"""Umbriel-native dynamic rules, workspace ordering, and mapping generator."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path


CONFIG_ROOT = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "umbriel"
# Dynamic rules live in their own included file so the main entrypoint remains
# a small include manifest.
CONFIG_FILE = CONFIG_ROOT / "dynamic.toml"
THEME_FILE = CONFIG_ROOT / "noctalia.toml"
CAPTURE_SHADER = CONFIG_ROOT / "shaders" / "capture-blocked" / "shader.glsl"
CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "umbriel-dynamic"
WINDOW_CACHE = CACHE_ROOT / "window-blocked"
LAYER_CACHE = CACHE_ROOT / "layer-blocked"
WORKSPACE_CACHE = CACHE_ROOT / "workspace-mappings"
OPAQUE_CACHE = CACHE_ROOT / "opaque-windows"
DEFAULT_OUTPUT = "HDMI-A-1"
BEGIN = "# BEGIN UMBRIEL DYNAMIC RULES"
END = "# END UMBRIEL DYNAMIC RULES"
DEFAULT_CAPTURE_GLOW = "#5C0A12FF"


def notify(title: str, body: str, urgency: str = "low") -> None:
    try:
        subprocess.run(
            ["notify-send", "-u", urgency, title, body],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
    except FileNotFoundError:
        pass


def ensure_state() -> None:
    CACHE_ROOT.mkdir(parents=True, exist_ok=True)
    old_root = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "niri-blocked"
    for name in ("window-blocked", "layer-blocked", "workspace-mappings"):
        target = CACHE_ROOT / name
        source = old_root / name
        if not target.exists() and source.is_file():
            shutil.copyfile(source, target)
    for path in (WINDOW_CACHE, LAYER_CACHE, WORKSPACE_CACHE, OPAQUE_CACHE):
        path.touch(exist_ok=True)


def read_lines(path: Path) -> list[str]:
    if not path.is_file():
        return []
    values: list[str] = []
    seen: set[str] = set()
    for raw in path.read_text(encoding="utf-8").splitlines():
        value = raw.strip("\n")
        if value and value not in seen:
            values.append(value)
            seen.add(value)
    return values


def write_lines(path: Path, values: list[str]) -> None:
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text("".join(f"{value}\n" for value in values), encoding="utf-8")
    temporary.replace(path)


def toml_string(value: object) -> str:
    return json.dumps(str(value), ensure_ascii=False)


def capture_glow_color() -> str:
    """Read the current generated theme's unfocused border color."""
    if THEME_FILE.is_file():
        in_border_section = False
        for line in THEME_FILE.read_text(encoding="utf-8").splitlines():
            stripped = line.strip()
            if stripped == "[colors.border]":
                in_border_section = True
                continue
            if in_border_section and stripped.startswith("["):
                break
            if in_border_section:
                match = re.match(
                    r'''\s*unfocused\s*=\s*["'](#[0-9A-Fa-f]{8})["']\s*$''',
                    line,
                )
                if match:
                    return match.group(1).upper()
    return DEFAULT_CAPTURE_GLOW


def rgba_literal(color: str) -> str:
    channels = [int(color[index : index + 2], 16) / 255 for index in range(1, 9, 2)]
    return ", ".join(f"{channel:.6f}" for channel in channels)


def sync_capture_shader(color: str) -> None:
    """Keep the custom shader's color in lockstep with the generated theme."""
    if not CAPTURE_SHADER.is_file():
        return
    source = CAPTURE_SHADER.read_text(encoding="utf-8")
    replacement = f"  const vec4 capture_glow_color = vec4({rgba_literal(color)});"
    updated, count = re.subn(
        r"(?m)^\s*const vec4 capture_glow_color = vec4\([^;]+;\s*$",
        replacement,
        source,
    )
    if count != 1 or updated == source:
        return
    mode = stat.S_IMODE(CAPTURE_SHADER.stat().st_mode)
    fd, name = tempfile.mkstemp(
        prefix="shader.glsl.", dir=CAPTURE_SHADER.parent, text=True
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(updated)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(name, mode)
        os.replace(name, CAPTURE_SHADER)
    except Exception:
        try:
            os.unlink(name)
        except FileNotFoundError:
            pass
        raise


def exact_regex(value: str) -> str:
    return toml_string("^" + re.escape(value) + "$")


def workspace_value(value: str) -> str:
    # Saved workspaces are persistent names, including numeric names. A TOML
    # string preserves that distinction from a positional workspace index.
    return toml_string(value)


def workspace_mappings() -> list[tuple[str, str, str]]:
    result = []
    for raw in read_lines(WORKSPACE_CACHE):
        fields = raw.split("\t")
        if len(fields) >= 2 and fields[0] and fields[1]:
            result.append((fields[0], fields[1], fields[2] if len(fields) >= 3 else ""))
    return result


def persistent_workspaces() -> list[tuple[str, str]]:
    # Niri's saved-workspaces.kdl kept 1–4 persistent. Umbriel expresses the
    # same idea with named [[workspace]] entries inside the generated section.
    specs: dict[str, str] = {str(index): DEFAULT_OUTPUT for index in range(1, 5)}
    for _, workspace, output in workspace_mappings():
        specs[workspace] = output or DEFAULT_OUTPUT

    def sort_key(name: str) -> tuple[int, int | str]:
        if name.isdigit():
            return (0, int(name))
        return (1, name.casefold())

    return [(name, specs[name]) for name in sorted(specs, key=sort_key)]


def layer_capture_supported() -> bool:
    try:
        completed = subprocess.run(
            ["umbriel", "config", "schema", "--json"],
            capture_output=True,
            text=True,
            check=False,
        )
        schema = json.loads(completed.stdout)
        return any(
            option.get("path") == "layer_rule[].block_capture"
            for option in schema.get("options", [])
        )
    except (OSError, json.JSONDecodeError):
        return False


def generated_block(glow_color: str) -> str:
    block = [
        BEGIN,
        "# Generated by ~/.config/umbriel/scripts/dynamic-rules.sh; do not edit this block.",
        "# Named workspaces use `name` plus `home_output`; `output` is reserved for index rules.",
        "",
    ]
    for name, output in persistent_workspaces():
        block += [
            "# Persistent named workspace; `home_output` is its preferred connector or monitor identity.",
            "[[workspace]]",
            f"name = {toml_string(name)}",
            f"home_output = {toml_string(output)}",
            "",
        ]
    for app_id in read_lines(WINDOW_CACHE):
        block += [
            "# Exact app-ID regex; keep this window out of screenshots and recordings.",
            "[[window_rule]]",
            f"match.app_id = {exact_regex(app_id)}",
            "block_capture = true",
            "",
            "# Capture-blocked windows keep the native border and gain a thin theme-colored glow.",
            "[[window_rule]]",
            f"match.app_id = {exact_regex(app_id)}",
            'border_effect = "capture-blocked"',
            "border_effect_unfocused = true",
            f"border_color_unfocused = {toml_string(glow_color)}",
            "border_width = 1",
            "",
        ]
    layer_namespaces = read_lines(LAYER_CACHE)
    if layer_namespaces and not layer_capture_supported():
        raise RuntimeError(
            "this Umbriel binary has no layer_rule.block_capture; "
            "layer capture blocking was not generated"
        )
    for namespace in layer_namespaces:
        block += [
            "# Exact layer namespace regex; keep this layer out of screenshots and recordings.",
            "[[layer_rule]]",
            f"match.namespace = {exact_regex(namespace)}",
            "block_capture = true",
            "",
        ]
    for app_id in read_lines(OPAQUE_CACHE):
        block += [
            "# Exact app-ID regex; make the matching window fully opaque.",
            "[[window_rule]]",
            f"match.app_id = {exact_regex(app_id)}",
            "opacity = 1.0",
            "",
        ]
    for app_id, workspace, output in workspace_mappings():
        block += [
            "# Exact app-ID regex; placement keys apply when the window opens.",
            "[[window_rule]]",
            f"match.app_id = {exact_regex(app_id)}",
        ]
        if output:
            block.append(f"default_output = {toml_string(output)}")
        block += [f"default_workspace = {workspace_value(workspace)}", ""]
    block.append(END)
    return "\n".join(block).rstrip() + "\n"


def rebuild() -> None:
    glow_color = capture_glow_color()
    sync_capture_shader(glow_color)
    original = CONFIG_FILE.read_text(encoding="utf-8")
    start = original.find(BEGIN)
    finish = original.find(END)
    if start < 0 or finish < start:
        raise RuntimeError(f"managed dynamic-rule markers missing from {CONFIG_FILE}")
    finish += len(END)
    updated = original[:start] + generated_block(glow_color) + original[finish:]
    mode = stat.S_IMODE(CONFIG_FILE.stat().st_mode)
    fd, name = tempfile.mkstemp(prefix="config.toml.", dir=CONFIG_FILE.parent, text=True)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(updated)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(name, mode)
        os.replace(name, CONFIG_FILE)
    except Exception:
        try:
            os.unlink(name)
        except FileNotFoundError:
            pass
        raise


def update_state(path: Path, value: str, action: str) -> bool:
    values = read_lines(path)
    present = value in values
    if action == "add" and not present:
        values.append(value)
    elif action == "remove" and present:
        values.remove(value)
    elif action == "toggle":
        if present:
            values.remove(value)
        else:
            values.append(value)
    else:
        return present
    write_lines(path, values)
    return value in values


def umbriel_json(command: str) -> object:
    completed = subprocess.run(
        ["umbriel", command, "--json"], capture_output=True, text=True, check=False
    )
    if completed.returncode != 0:
        raise RuntimeError(completed.stderr.strip() or f"umbriel {command} failed")
    value = json.loads(completed.stdout)
    while isinstance(value, dict):
        for key in ("ok", "Ok", command.replace("-", "_"), command):
            if key in value:
                value = value[key]
                break
        else:
            break
    return value


def umbriel_action(*args: str) -> None:
    completed = subprocess.run(
        ["umbriel", "msg", *args], capture_output=True, text=True, check=False
    )
    if completed.returncode != 0:
        raise RuntimeError(completed.stderr.strip() or f"umbriel msg {' '.join(args)} failed")


def focused_app_id() -> str:
    value = umbriel_json("focused-window")
    if isinstance(value, dict):
        return str(value.get("app_id") or value.get("appId") or "")
    return ""


def focused_window_id() -> str:
    value = umbriel_json("focused-window")
    if isinstance(value, dict) and value.get("id") is not None:
        return str(value["id"])
    return ""


def focused_layer_namespace() -> str:
    value = umbriel_json("layers")
    if isinstance(value, list):
        for layer in value:
            if isinstance(layer, dict) and layer.get("namespace"):
                return str(layer["namespace"])
    return ""


def workspace_selector(workspace: object) -> str | None:
    if not isinstance(workspace, dict):
        return None
    name = workspace.get("name")
    index = workspace.get("index", workspace.get("idx"))
    if workspace.get("named") and isinstance(name, str) and name:
        return name
    if index is not None:
        return str(index)
    return str(name) if name else None


def find_workspace(window: dict, workspaces: list[dict], by_id: dict[str, dict]) -> dict | None:
    refs = []
    for key in ("workspace_id", "workspaceId"):
        if window.get(key) is not None:
            refs.append(window[key])
    raw_workspace = window.get("workspace")
    if isinstance(raw_workspace, dict):
        refs.extend(raw_workspace.get(key) for key in ("id", "workspace_id", "workspaceId") if raw_workspace.get(key) is not None)
    for ref in refs:
        if str(ref) in by_id:
            return by_id[str(ref)]
    if isinstance(raw_workspace, dict):
        return raw_workspace
    if isinstance(raw_workspace, (int, float)):
        return next((ws for ws in workspaces if ws.get("index") == raw_workspace), None)
    if isinstance(raw_workspace, str):
        for workspace in workspaces:
            if str(workspace.get("name", "")) == raw_workspace:
                return workspace
        label_match = re.search(r":\s*(.+)$", raw_workspace)
        label = label_match.group(1).strip() if label_match else raw_workspace.strip()
        return next(
            (ws for ws in workspaces if str(ws.get("name", "")) == label or str(ws.get("index", "")) == label),
            None,
        )
    return None


def workspace_action_args(action: str, selector: str, output: str = "") -> list[str]:
    args = [action]
    if selector.isdigit():
        args.extend(["--name", selector])
    else:
        args.append(selector)
    if output:
        args.extend(["--output", output])
    return args


def workspace_matches(workspace: dict | None, selector: str, output: str = "") -> bool:
    if not workspace:
        return False
    if output and str(workspace.get("output", "")) != output:
        return False
    name = str(workspace.get("name", ""))
    if workspace.get("named") and name == selector:
        return True
    if selector.isdigit() and str(workspace.get("index", "")) == selector:
        return True
    return name == selector


def saved_workspace_map() -> dict[str, tuple[str, str]]:
    return {
        app_id: (workspace, output)
        for app_id, workspace, output in workspace_mappings()
    }


def reconcile_live_workspaces() -> tuple[int, int]:
    """Order saved workspaces and move existing mapped windows to them."""
    desired = persistent_workspaces()
    desired_by_output: dict[str, set[str]] = {}
    for name, output in desired:
        desired_by_output.setdefault(output, set()).add(name)

    moved_workspaces = 0
    for output, names in desired_by_output.items():
        live = umbriel_json("workspaces")
        if not isinstance(live, list):
            continue
        live = [ws for ws in live if isinstance(ws, dict)]
        managed = [
            ws for ws in live
            if str(ws.get("output", "")) == output
            and ws.get("named")
            and str(ws.get("name", "")) in names
        ]
        if len(managed) < 2:
            continue

        managed_indices = sorted(
            int(ws["index"]) for ws in managed if ws.get("index") is not None
        )
        used_targets: set[int] = set()
        assignments: list[tuple[str, int]] = []
        non_numeric: list[str] = []
        for name in sorted(names, key=lambda value: (not value.isdigit(), int(value) if value.isdigit() else value.casefold())):
            if name.isdigit() and int(name) >= 1 and int(name) not in used_targets:
                assignments.append((name, int(name)))
                used_targets.add(int(name))
            else:
                non_numeric.append(name)
        remaining = [index for index in managed_indices if index not in used_targets]
        next_index = max(managed_indices, default=0) + 1
        for name in non_numeric:
            if remaining:
                target_index = remaining.pop(0)
            else:
                target_index = next_index
                next_index += 1
            assignments.append((name, target_index))
            used_targets.add(target_index)

        for name, target_index in sorted(assignments, key=lambda item: item[1]):
            for _ in range(64):
                current = umbriel_json("workspaces")
                if not isinstance(current, list):
                    break
                workspace = next(
                    (
                        ws for ws in current
                        if isinstance(ws, dict)
                        and str(ws.get("output", "")) == output
                        and ws.get("named")
                        and str(ws.get("name", "")) == name
                    ),
                    None,
                )
                if workspace is None or workspace.get("index") is None:
                    break
                current_index = int(workspace["index"])
                if current_index == target_index:
                    break
                umbriel_action(*workspace_action_args("workspace-switch", name, output))
                umbriel_action(
                    "workspace-move-up" if current_index > target_index else "workspace-move-down"
                )
                moved_workspaces += 1

    mapping = saved_workspace_map()
    moved_windows = 0
    windows = umbriel_json("windows")
    workspaces = umbriel_json("workspaces")
    if isinstance(windows, list) and isinstance(workspaces, list):
        workspaces = [ws for ws in workspaces if isinstance(ws, dict)]
        by_id = {str(ws["id"]): ws for ws in workspaces if ws.get("id") is not None}
        for window in windows:
            if not isinstance(window, dict):
                continue
            app_id = str(window.get("app_id") or window.get("appId") or "")
            target = mapping.get(app_id)
            window_id = window.get("id")
            if not target or window_id is None:
                continue
            if (
                window.get("pinned")
                or window.get("is_pinned")
                or window.get("is_scratchpad")
                or window.get("scratchpad")
            ):
                continue
            target_workspace, target_output = target
            current_workspace = find_workspace(window, workspaces, by_id)
            if workspace_matches(current_workspace, target_workspace, target_output):
                continue
            umbriel_action("window-focus", str(window_id))
            umbriel_action(
                *workspace_action_args(
                    "window-move-to-workspace-silent", target_workspace, target_output
                )
            )
            moved_windows += 1
    return moved_workspaces, moved_windows


def apply_saved_workspaces() -> None:
    focused_id = ""
    try:
        try:
            focused_id = focused_window_id()
        except RuntimeError:
            focused_id = ""
        moved_workspaces, moved_windows = reconcile_live_workspaces()
        notify(
            "Workspace Map",
            f"Reordered {moved_workspaces} workspace step(s); moved {moved_windows} window(s)",
        )
    finally:
        if focused_id:
            try:
                umbriel_action("window-focus", focused_id)
            except RuntimeError:
                pass


def save_workspaces() -> None:
    focused_id = ""
    windows = umbriel_json("windows")
    workspaces = umbriel_json("workspaces")
    if not isinstance(windows, list) or not isinstance(workspaces, list):
        raise RuntimeError("Umbriel did not return window/workspace arrays")
    workspaces = [ws for ws in workspaces if isinstance(ws, dict)]
    by_id = {str(ws["id"]): ws for ws in workspaces if ws.get("id") is not None}
    try:
        focused_id = focused_window_id()
    except RuntimeError:
        focused_id = ""
    chosen: dict[str, tuple[int, str, str]] = {}
    for window in windows:
        if not isinstance(window, dict):
            continue
        app_id = str(window.get("app_id") or window.get("appId") or "")
        workspace = find_workspace(window, workspaces, by_id)
        selector = workspace_selector(workspace)
        if not app_id or selector is None:
            continue
        priority = 2 if focused_id and str(window.get("id")) == focused_id else 1
        output = str(workspace.get("output", "")) if workspace else ""
        if app_id not in chosen or priority > chosen[app_id][0]:
            chosen[app_id] = (priority, selector, output)
    mappings = [f"{app}\t{value}\t{output}" for app, (_, value, output) in sorted(chosen.items())]
    write_lines(WORKSPACE_CACHE, mappings)
    rebuild()
    # Force the generated persistent workspace names into the running
    # compositor before reconciling live workspace order and windows.
    umbriel_action("config-reload")
    time.sleep(0.2)
    try:
        moved_workspaces, moved_windows = reconcile_live_workspaces()
    finally:
        if focused_id:
            try:
                umbriel_action("window-focus", focused_id)
            except RuntimeError:
                pass
    notify(
        "Workspace Map",
        f"Saved {len(mappings)} mapping(s); reordered {moved_workspaces} step(s); moved {moved_windows} window(s)",
    )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--window", action="store_const", const="window", dest="rule_type")
    parser.add_argument("--layer", action="store_const", const="layer", dest="rule_type")
    parser.add_argument("--screencast", action="store_true")
    parser.add_argument("--capture", action="store_true")
    parser.add_argument("--add", action="store_const", const="add", dest="action")
    parser.add_argument("--remove", action="store_const", const="remove", dest="action")
    parser.add_argument("--toggle", action="store_const", const="toggle", dest="action")
    parser.add_argument("--app-id")
    parser.add_argument("--toggle-opacity", action="store_true")
    parser.add_argument("--save-workspaces", action="store_true")
    parser.add_argument("--reorder-workspaces", action="store_true")
    parser.add_argument("--apply-workspaces", action="store_true")
    parser.add_argument("--clear-workspaces", action="store_true")
    parser.add_argument("--rebuild", action="store_true")
    args = parser.parse_args()
    args.rule_type = args.rule_type or "window"
    args.action = args.action or "toggle"
    return args


def main() -> int:
    ensure_state()
    args = parse_args()
    try:
        if args.rebuild:
            rebuild()
            return 0
        if args.toggle_opacity:
            app_id = focused_app_id()
            if not app_id:
                notify("Opacity", "No focused Umbriel window with an app-id")
                return 0
            opaque = update_state(OPAQUE_CACHE, app_id, "toggle")
            rebuild()
            notify("Opacity", f"{'Opaque' if opaque else 'Restored configured opacity'}: {app_id}")
            return 0
        if args.clear_workspaces:
            write_lines(WORKSPACE_CACHE, [])
            rebuild()
            notify("Workspace Map", "Cleared saved app-to-workspace mappings")
            return 0
        if args.save_workspaces:
            save_workspaces()
            return 0
        if args.reorder_workspaces or args.apply_workspaces:
            apply_saved_workspaces()
            return 0

        if args.rule_type == "window":
            target = args.app_id or focused_app_id()
            state_file = WINDOW_CACHE
            label = "window"
        else:
            if not layer_capture_supported():
                notify(
                    "Dynamic Layer Rule",
                    "This installed Umbriel does not support layer_rule.block_capture",
                    "normal",
                )
                return 1
            target = focused_layer_namespace()
            state_file = LAYER_CACHE
            label = "layer"
        if not target:
            notify("Dynamic Rule", f"No focused {label} target was found")
            return 0
        blocked = update_state(state_file, target, args.action)
        rebuild()
        state = "blocked from screenshots/recordings" if blocked else "visible to screenshots/recordings"
        notify("Dynamic Rule", f"{args.action} {label} {target} — {state}")
        return 0
    except (OSError, RuntimeError, json.JSONDecodeError) as exc:
        notify("Umbriel dynamic rules", str(exc), "critical")
        print(f"dynamic-rules: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
