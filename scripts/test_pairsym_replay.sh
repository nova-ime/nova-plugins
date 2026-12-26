#!/bin/bash
# macOS 实机引擎回放。默认测工作区归档；可传 git 版本，同时读取该版本的市场索引和归档。
set -euo pipefail
cd "$(dirname "$0")/.."
MAC=$(cd "${NOVA_MACOS_DIR:-../nova-macos}" && pwd)
APP="${NOVA_APP:-$MAC/build-release/Build/Products/Release/Squirrel.app}"
[[ -d "$APP/Contents/SharedSupport/build" ]] || { echo "请先在 nova-macos 运行 bash scripts/build-nova.sh" >&2; exit 1; }
APP=$(cd "$APP" && pwd)
FW="$APP/Contents/Frameworks"
SS="$APP/Contents/SharedSupport"
T=$(mktemp -d -t nova-pairsym)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/user/plugin_settings" "$T/log" "$T/keymap" "$T/pairsym"
printf 'number_one_commits: true\n' > "$T/keymap/keys.yaml"

python3 -B - "$T" "${1:-}" <<'PY'
import hashlib, io, json, subprocess, sys
from pathlib import Path
sys.path.insert(0, "scripts")
from novaplugin import read_zip, check

target, revision = Path(sys.argv[1]) / "pairsym", sys.argv[2]
if revision:
    revision = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", revision + "^{commit}"], text=True
    ).strip()

def read(path):
    return subprocess.check_output(["git", "show", f"{revision}:{path}"]) if revision else Path(path).read_bytes()

item = next(p for p in json.loads(read("registry.json"))["plugins"] if p["id"] == "pairsym")
archive = read("dist/pairsym.novaplugin")
if len(archive) != item["size"] or hashlib.sha256(archive).hexdigest() != item["sha256"]:
    raise SystemExit("pairsym 归档与市场索引不符")
files, manifest, errors = read_zip(io.BytesIO(archive))
if errors or not manifest:
    raise SystemExit(errors or "缺少 manifest.yaml")
meta, errors, _ = check(files, manifest, folder_name="pairsym")
if errors or meta.get("type") != "hook" or meta.get("version") != item["version"]:
    raise SystemExit(errors or "pairsym 类型或版本不符")
print("pairsym", item["version"], item["sha256"])
(target / "manifest.yaml").write_text(manifest, encoding="utf-8")
for name, data in files.items():
    (target / name).write_bytes(data)
PY

clang++ -std=c++17 -O2 tests/pairsym_replay.cc -I"$MAC/librime/src" -I"$MAC/nova-ui/include" \
    "$MAC/nova-ui/src/rime_glue.cc" "$MAC/nova-ui/src/model.cc" \
    -L"$FW" -lrime.1 -Wl,-rpath,"$FW" -o "$T/replay"
cd "$APP/Contents/MacOS"
rc=0
HOME="$T" "$T/replay" "$SS" "$T/user" "$T/log" "$T/pairsym/" "$T/keymap/" 2>"$T/engine.log" || rc=$?
if grep -rh 'nova_hooks: ' "$T/engine.log" "$T/log"; then
    exit 1
fi
if [[ $rc != 0 ]]; then grep -v '^repack:' "$T/engine.log" | tail -n 15 >&2 || true; fi
exit "$rc"
