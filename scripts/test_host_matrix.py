"""Offline release gate. Run on macOS with trusted sibling host checkouts and tags."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

from novaplugin import compare_versions
from plugin_compat import VERSIONS
from preview_hooks import HOOKS, prepare

ROOT = Path(__file__).resolve().parents[1]
BASE = "9153045b15bcd40e9855fc0cbbc08c3123589d2f"
OLD = ["a3892b249cb8db0fb3f38d04f93fe5b4b74856b5", "cc8eaca5a0faf5a484e120c465b3946ba3d08b2d"]


def read(repo, rev, path):
    if not rev:
        return (repo / path).read_bytes()
    return subprocess.check_output(["git", "-C", repo, "show", f"{rev}:{path}"])


def samples(tmp, cache):
    seen = set()
    cases = {}
    for rev in (None, BASE, *OLD):
        for item in json.loads(read(ROOT, rev, "registry.json"))["plugins"]:
            pid, sha = item["id"], item["sha256"]
            if sha in seen:
                continue
            seen.add(sha)
            if item["package"]:
                data = read(ROOT, rev, item["package"])
            elif cache:
                data = (cache / (pid + ".novaplugin")).read_bytes()
            else:
                print("SKIP external:", pid, file=sys.stderr)
                continue
            if hashlib.sha256(data).hexdigest() != sha or len(data) != item["size"]:
                raise ValueError("archive mismatch: " + pid)
            target = tmp / (rev or "market") / pid
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                for name in z.namelist():
                    if name.startswith(pid + "/"):
                        name = name[len(pid)+1:]
                    if name in ("", ".", "..") or "/" in name or "\\" in name:
                        raise ValueError("non-flat archive: " + pid)
                z.extractall(target if "manifest.yaml" in z.namelist() else target.parent)
            cases[target] = item
    return cases


def expected(item, platform, version):
    if not version:
        return True
    if item["id"] in HOOKS:
        return compare_versions(version, "1.0.6.3-beta.10") >= 0
    # Frozen macOS v1.0.6.3-beta.1 shipped both validators with numeric
    # core 1.0.6 (NovaPlugins.swift:345 and novaplugin.py:125). They reject
    # every higher min_nova, regardless of the release tag on the installer.
    core = "1.0.6" if (platform, version) == ("macos", "1.0.6.3-beta.1") else version.split("-")[0]
    if compare_versions(core, item.get("min_nova_version") or "0") < 0:
        return False
    # Frozen expectations independent of the registry generator. The first
    # mode-switch archive never had a working runtime; this tests schema only.
    if item["id"] == "mode-switch" and item["version"] in ("1.0.0", "1.1.0"):
        return compare_versions(version, "1.0.6.3-beta.2") >= 0
    if item["type"] == "font":
        return compare_versions(version, "1.0.6.3-beta." + ("6" if platform == "macos" else "8")) >= 0
    return compare_versions(version, item.get("compat", {}).get(platform, "0")) >= 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--macos", type=Path, default=ROOT.parent / "nova-macos")
    parser.add_argument("--windows", type=Path, default=ROOT.parent / "nova-windows")
    parser.add_argument("--external", type=Path, help="directory of <id>.novaplugin files; required for full release checks")
    parser.add_argument("--preview", type=Path, help="reuse the exact offline archives under test")
    parser.add_argument("--current-only", action="store_true")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nova-matrix-") as t:
        tmp = Path(t)
        cases = samples(tmp, args.external)
        # samples() already includes both packages. Check the supplied pair
        # against dist rather than counting a second copy of each archive.
        if args.preview is not None:
            prepare(args.preview, verify=True)
        if not HOOKS.keys() <= {item["id"] for item in cases.values()}:
            raise RuntimeError("desktop-tested packages missing from the market matrix")
        params = ["--quanpin", ROOT / "scripts/nova_quanpin.txt"]
        base = args.macos / ".scratch/wanxiang/aux/nova_wx.base.txt"
        if base.exists():
            params.extend(["--base", base])
        jobs = [(p, v) for p in VERSIONS for v in ([None] if args.current_only else [None, *VERSIONS[p]])]

        def run(job):
            platform, version = job
            rev = "v" + version if version else None
            label = platform + "/" + (version or "candidate")
            work = tmp / label
            work.mkdir(parents=True)
            exe = work / "check"
            commands = {}
            if platform == "macos":
                source = work / "NovaPlugins.swift"
                source.write_bytes(read(args.macos, rev, "sources/NovaPlugins.swift"))
                script = work / "novaplugin.py"
                script.write_bytes(read(args.macos, rev, "scripts/novaplugin.py"))
                subprocess.run(["swiftc", "-module-cache-path", work / "cache", source,
                                args.windows / "nova/tests/plugins/novaplugin_check.swift", "-o", exe], check=True)
                commands = {"swift": [exe], "python": [sys.executable, "-I", "-B", script, "check"]}
            else:
                header = read(args.windows, rev, "include/NovaPlugins.h")
                (work / "NovaPlugins.h").write_bytes(header)
                if b"NovaVersion.h" in header:
                    (work / "NovaVersion.h").write_bytes(read(args.windows, rev, "include/NovaVersion.h"))
                source = work / "main.cpp"
                source.write_bytes(read(args.windows, rev, "nova/tests/plugins/novaplugin_check.cpp"))
                flags = ['-DNOVA_APP_VERSION="' + version.split("-")[0] + '"'] if version else []
                subprocess.run(["clang++", "-std=c++17", "-I", work, *flags, source, "-o", exe], check=True)
                commands["cpp"] = [exe]
            results = []
            for lang, cmd in commands.items():
                result = subprocess.run([*cmd, *cases, *params], text=True, stdout=subprocess.PIPE)
                rows = re.findall(r"^([✓✗]) (.*?)（", result.stdout, re.M)
                if result.returncode not in (0, 1) or len(rows) != len(cases) or {Path(k) for _, k in rows} != set(cases):
                    raise RuntimeError(label + "/" + lang + ": incomplete output: " + result.stdout[-500:])
                for status, path in rows:
                    item = cases[Path(path)]
                    want = expected(item, platform, version)
                    results.append(dict(host=label, validator=lang, plugin=item["id"], sha256=item["sha256"],
                                        expected=want, accepted=status == "✓"))
            print(label, len(results), flush=True)
            return results

        with ThreadPoolExecutor(2) as pool:
            rows = [r for group in pool.map(run, jobs) for r in group]
        bad = [r for r in rows if r["accepted"] != r["expected"]]
        if args.json:
            args.json.write_text(json.dumps(rows, indent=2))
        for row in bad:
            print(row, file=sys.stderr)
        print(f"{len(rows)} checks; {len(bad)} unexpected results")
        return int(bool(bad))


if __name__ == "__main__":
    raise SystemExit(main())
