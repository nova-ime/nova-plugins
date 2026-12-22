#!/bin/bash
# Run the same reviewed package bytes against both copies of the shared Lua engine.
# This does not install anything or certify a desktop front end.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export PYTHONDONTWRITEBYTECODE=1
P=${NOVA_HOOK_PREVIEW:-"$T/preview"}
if [[ -z "${NOVA_HOOK_PREVIEW:-}" ]]; then
    python3 scripts/preview_hooks.py "$P"
fi
python3 scripts/preview_hooks.py --verify "$P"
for id in keymap-letter-cursor aux-code-hint; do
    python3 -m zipfile -e "$P/$id.novaplugin" "$T/examples/$id"
done
for repo in "${NOVA_MACOS_DIR:-../nova-macos}" "${NOVA_LINUX_DIR:-../nova-linux}"; do
    root=$(cd "$repo" && pwd)
    user=$(mktemp -d "$T/profile.XXXXXX")
    mkdir "$user/plugin_settings"
    cp "$root/nova-schema/nova_quanpin.txt" "$user/"
    echo "Shared Lua: $root"
    lua scripts/test_preview_hooks.lua "$root/nova-schema" "$T/examples" "$user"
done
