"""Build one pair of offline test packages. Never update dist or registry.json."""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile
import zipfile

from build_registry import REPO_ROOT, build_deterministic_zip, validate_one_dir, validate_one_zip
from plugin_compat import contract

HOOKS = {"aux-code-hint": "candidate_annotation", "keymap-letter-cursor": "navigation"}


def prepare(output, verify=False):
    published = {record["id"] for record in json.loads(
        (REPO_ROOT / "registry.json").read_text(encoding="utf-8"))["plugins"]}
    for pid in HOOKS:
        if pid in published or (REPO_ROOT / "plugins" / pid).exists() or (REPO_ROOT / "dist" / (pid + ".novaplugin")).exists():
            raise ValueError(f"{pid}: development package must not be published")
    output = output.resolve()
    for name in ("plugins", "dist", "examples"):
        if output.is_relative_to(REPO_ROOT / name):
            raise ValueError("Use a fresh output directory outside plugins, examples and dist")
    if not verify:
        output.mkdir(parents=True, exist_ok=False)
    sums = []
    for pid, capability in HOOKS.items():
        m, files, text, errors, warnings = validate_one_dir(REPO_ROOT / "examples" / pid, None, None, for_market=False)
        if errors or warnings or m.get("id") != pid or m.get("type") != "hook" or m.get("capabilities") != [capability]:
            raise ValueError((pid, errors, warnings))
        if set(files) != {"hook.lua", "README.md"} or m.get("author") != "ayhfgkx" or m.get("license") != "GPL-3.0":
            raise ValueError(f"{pid}: unexpected payload or attribution")
        try:
            contract(m)
        except ValueError as exc:
            if f"{capability} 尚未完成跨端实装验收" not in str(exc):
                raise
        else:
            raise ValueError(f"{pid}: review release eligibility before promotion")
        archive = output / (pid + ".novaplugin")
        if verify:
            payload = archive.read_bytes()
        else:
            payload = build_deterministic_zip(text, files)
            archive.write_bytes(payload)
        errors = validate_one_zip(archive, None, None)
        if errors:
            raise ValueError(errors)
        with zipfile.ZipFile(archive) as package:
            contents = {"manifest.yaml": text.encode(), **files}
            if sorted(package.namelist()) != sorted(contents) or any(package.read(k) != v for k, v in contents.items()):
                raise ValueError(f"{pid}: archive/source mismatch")
        sums.append(f"{hashlib.sha256(payload).hexdigest()}  {archive.name}\n")
    expected = "".join(sums).encode("ascii")
    if verify:
        if (output / "SHA256SUMS").read_bytes() != expected:
            raise ValueError("preview SHA-256 mismatch")
    else:
        (output / "SHA256SUMS").write_bytes(expected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", nargs="?", type=Path, help="new directory; omit for a temporary check")
    parser.add_argument("--verify", action="store_true", help="verify the existing pair of archives")
    args = parser.parse_args()
    if args.verify and not args.output:
        parser.error("--verify requires the directory with the packages")
    if args.output:
        prepare(args.output, args.verify)
    else:
        with tempfile.TemporaryDirectory() as tmp:
            prepare(Path(tmp) / "preview")
    print("PASS offline plugin packages, attribution and registry isolation")
