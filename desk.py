#!/usr/bin/env python3
"""Clear the desk for Afterglow on Hyprland: every window on the workspaces now
shown (except Afterglow's own) goes to a hidden special workspace, and comes
back to where it was on the second call.

  desk.py clear STATE     hide the windows, remember them in STATE (json)
  desk.py restore STATE   put them back, forget STATE
  desk.py status STATE    prints 1 if windows are hidden, else 0

Works with both Hyprland configs: the Lua dispatcher first
(hl.dsp.window.move{...}), the classic `movetoworkspacesilent` when that is
not understood. Focus and the shown workspaces do not change. Prints how many
windows were moved.
"""

import json
import os
import subprocess
import sys

HIDDEN = "special:afterglow-desk"
OWN = {"afterglow", "Afterglow"}


def hyprctl(*args):
    try:
        return subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def query(what):
    try:
        return json.loads(hyprctl(what, "-j") or "[]")
    except ValueError:
        return []


def lua_ws(name):
    return name if name.lstrip("-").isdigit() else json.dumps(name)


def move(address, workspace):
    lua = f'hl.dsp.window.move({{ workspace = {lua_ws(workspace)}, window = "address:{address}", follow = false }})'
    if hyprctl("dispatch", lua) == "ok":
        return True
    return hyprctl("dispatch", "movetoworkspacesilent", f"{workspace},address:{address}") == "ok"


def load(state):
    try:
        with open(state, encoding="utf-8") as f:
            return json.load(f).get("windows", [])
    except (OSError, ValueError):
        return []


def save(state, windows):
    if not windows:
        try:
            os.remove(state)
        except OSError:
            pass
        return
    os.makedirs(os.path.dirname(state) or ".", exist_ok=True)
    tmp = state + ".part"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"windows": windows}, f)
    os.replace(tmp, state)


def clear(state):
    # By name: special workspaces have no id in newer Hyprland's JSON.
    shown = {m["activeWorkspace"]["name"] for m in query("monitors") if m.get("activeWorkspace")}
    hidden = load(state)
    known = {w["address"] for w in hidden}
    moved = 0
    for c in query("clients"):
        ws = c.get("workspace", {})
        if ws.get("name") not in shown or c.get("class") in OWN or c.get("initialClass") in OWN:
            continue
        if not c.get("mapped", True) or c["address"] in known:
            continue
        if move(c["address"], HIDDEN):
            hidden.append({"address": c["address"], "workspace": ws.get("name")})
            moved += 1
    save(state, hidden)
    return moved


def restore(state):
    alive = {c["address"]: c for c in query("clients")}
    moved = 0
    for w in load(state):
        c = alive.get(w["address"])
        # Only windows still hidden by us: one the user brought back stays where it is.
        if c and c.get("workspace", {}).get("name") == HIDDEN and move(w["address"], w["workspace"]):
            moved += 1
    save(state, [])
    return moved


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("clear", "restore", "status"):
        print(__doc__.strip().splitlines()[4].strip(), file=sys.stderr)
        return 2
    cmd, state = sys.argv[1], sys.argv[2]
    if not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        print("not Hyprland", file=sys.stderr)
        return 1
    if cmd == "status":
        print(1 if load(state) else 0)
    elif cmd == "clear":
        print(clear(state))
    else:
        print(restore(state))
    return 0


if __name__ == "__main__":
    sys.exit(main())
