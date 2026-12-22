#!/bin/bash
# Offline, fail closed: the release gate requires all four external archives.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${NOVA_EXTERNAL_DIR:?Set NOVA_EXTERNAL_DIR to an absolute path containing external .novaplugin archives}"
export NOVA_MARKET_REPO="$PWD"
export NOVA_PLUGINS_DIR="$PWD/plugins"
export NOVA_MACOS_DIR="$(cd "${NOVA_MACOS_DIR:-../nova-macos}" && pwd)"
WIN="$(cd "${NOVA_WINDOWS_DIR:-../nova-windows}" && pwd)"
export PYTHONDONTWRITEBYTECODE=1
python3 scripts/build_registry.py --check
python3 scripts/test_plugin_compat.py
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
if [ -z "${NOVA_HOOK_PREVIEW:-}" ]; then
  NOVA_HOOK_PREVIEW="$T/preview"
  python3 scripts/preview_hooks.py "$NOVA_HOOK_PREVIEW"
fi
NOVA_HOOK_PREVIEW="$(cd "$NOVA_HOOK_PREVIEW" && pwd)"
export NOVA_HOOK_PREVIEW
python3 scripts/test_host_matrix.py --macos "$NOVA_MACOS_DIR" --windows "$WIN" --external "$NOVA_EXTERNAL_DIR" --preview "$NOVA_HOOK_PREVIEW"
python3 -m zipfile -e "$NOVA_HOOK_PREVIEW/aux-code-hint.novaplugin" "$T/examples/aux-code-hint"
python3 -m zipfile -e "$NOVA_HOOK_PREVIEW/keymap-letter-cursor.novaplugin" "$T/examples/keymap-letter-cursor"
export NOVA_PREVIEW_EXAMPLES="$T/examples" NOVA_WINDOWS_DIR="$WIN"
export NOVA_ANNOTATION_DIR="$T/examples/aux-code-hint/" NOVA_NAVIGATION_DIR="$T/examples/keymap-letter-cursor/"
export NOVA_ANNOTATION_EXAMPLE="$NOVA_ANNOTATION_DIR"
(cd "$WIN" && bash nova/tests/plugins/test-market-compat.sh && bash nova/tests/plugins/run.sh)
(cd "$NOVA_MACOS_DIR"
 lua scripts/test-hooks.lua
 lua scripts/test-navigation.lua
 lua scripts/test-navigation-hooks.lua
 bash scripts/test-annotation-rollback.sh
 bash scripts/test-sentence-invariants.sh
 bash scripts/test-plugin-compat.sh)
