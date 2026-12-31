#!/usr/bin/env python3
"""Change Cinnamon applet settings.

  applet_settings.py system APPLET_DIR key=JSON...   default for new users
  applet_settings.py user   UUID       key=JSON...   the current user
"""
import json
import sys
from pathlib import Path


def load(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def save(path, data):
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(data, indent=4), encoding="utf-8")
    tmp.replace(path)


def system(appdir, values):
    # Cinnamon merges settings-override.json over the applet's schema.
    path = Path(appdir) / "settings-override.json"
    data = load(path) or {}
    for key, value in values.items():
        data[key] = {"override-props": True, "default": value}
    save(path, data)


def user(uuid, values):
    home = Path.home()
    found = 0
    for base in (home / ".config/cinnamon/spices", home / ".cinnamon/configs"):
        for path in sorted((base / uuid).glob("*.json")):
            data = load(path)
            if data is None:
                print(f"  ! could not read {path}")
                continue
            changed = False
            for key, value in values.items():
                if key in data:
                    data[key]["value"] = value
                    changed = True
            if changed:
                save(path, data)
                found += 1
    if not found:
        print(f"  {home.name}: no saved {uuid} settings yet; the new default applies at first login")


def unsystem(appdir, keys):
    path = Path(appdir) / "settings-override.json"
    data = load(path)
    if data is None:
        return
    for key in keys:
        data.pop(key, None)
    save(path, data)


def reset(uuid, appdir, keys):
    # The default as shipped: the schema, plus any override still in place.
    schema = load(Path(appdir) / "settings-schema.json") or {}
    override = load(Path(appdir) / "settings-override.json") or {}
    home = Path.home()
    for base in (home / ".config/cinnamon/spices", home / ".cinnamon/configs"):
        for path in sorted((base / uuid).glob("*.json")):
            data = load(path)
            if data is None:
                continue
            for key in keys:
                default = override.get(key, {}).get("default", schema.get(key, {}).get("default"))
                if key in data and default is not None:
                    data[key]["value"] = data[key]["default"] = default
            save(path, data)


def main():
    mode, target, *pairs = sys.argv[1:]
    if mode == "unsystem":
        return unsystem(target, pairs)
    if mode == "reset":
        return reset(target, pairs[0], pairs[1:])
    values = {}
    for pair in pairs:
        key, _, raw = pair.partition("=")
        values[key] = json.loads(raw)
    {"system": system, "user": user}[mode](target, values)


if __name__ == "__main__":
    main()
