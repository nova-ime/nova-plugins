#!/usr/bin/env python3
"""Verify the independently built letter-cursor package and its registry entry."""
import hashlib
from pathlib import Path
import zipfile
import json

import build_registry
import novaplugin

SETTINGS = {
    "modifier": {"type": "select", "label": "修饰键", "options": "ctrl:Ctrl|alt:Alt|off:关闭", "default": "ctrl"},
    "mode": {"type": "select", "label": "定位方式", "options": "any:任意字母后|before:片段前|after:片段后", "default": "before"},
    "scope": {"type": "select", "label": "处理范围", "options": "matched:仅命中字母|all:全部字母", "default": "matched"},
    "priority": {"type": "select", "label": "定位优先级", "options": "left:从左到右|uncertain:低确定性优先", "default": "left"},
    "hook": {"type": "select", "label": "按键钩子", "options": "off:禁用|on:开启", "default": "off"},
}


def main():
    root = Path(__file__).resolve().parent.parent
    source = root / "plugins" / "keymap-letter-cursor"
    package = root / "dist" / "keymap-letter-cursor.novaplugin"
    files, manifest_text, errors = novaplugin.read_folder(source)
    assert not errors, errors
    manifest, errors, warnings = novaplugin.check(files, manifest_text,
        novaplugin.load_syllables(root / "scripts" / "nova_quanpin.txt"), folder_name=source.name)
    assert not errors and not warnings, (errors, warnings)
    assert set(files) == {"README.md", "hook.lua"}, "No helper, DLL, or other payload is allowed"
    assert manifest["settings"] == SETTINGS, manifest["settings"]
    assert not manifest.get("capabilities"), "The plugin must not add a capability"
    assert manifest["files"] == {n: hashlib.sha256(d).hexdigest() for n, d in files.items()}
    # Byte equality with the deterministic build pins every entry, its bytes, timestamp and mode.
    payload = package.read_bytes()
    assert payload == build_registry.build_deterministic_zip(manifest_text, files)
    with zipfile.ZipFile(package) as archive:
        assert archive.testzip() is None
    registry = json.loads((root / "registry.json").read_text(encoding="utf-8"))
    assert [r for r in registry["plugins"] if r["id"] == source.name] == [
        build_registry.build_plugin_record(manifest, files, "dist/" + package.name, payload)]
    print("letter cursor package: seal, manifest, exact payload, deterministic ZIP and registry passed")
    print(f"{package.resolve()}\nSHA256 {hashlib.sha256(payload).hexdigest()} ({len(payload)} bytes)")


if __name__ == "__main__":
    main()
