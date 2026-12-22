"""Export or verify the exact desktop-tested pair without modifying the market."""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile
from build_registry import REPO_ROOT, reviewed_archive, validate_one_dir, validate_one_zip
from plugin_compat import DESKTOP_HOOKS, contract

HOOKS = {pid: record[0] for pid, record in DESKTOP_HOOKS.items()}


def prepare(output, verify=False):
    published = {record["id"]: record for record in json.loads(
        (REPO_ROOT / "registry.json").read_text(encoding="utf-8"))["plugins"]}
    output = output.resolve()
    for name in ("plugins", "dist", "examples"):
        if output.is_relative_to(REPO_ROOT / name):
            raise ValueError("Use a fresh output directory outside plugins, examples and dist")
    if not verify:
        output.mkdir(parents=True, exist_ok=False)
    sums = []
    for pid, capability in HOOKS.items():
        m, files, text, errors, warnings = validate_one_dir(REPO_ROOT / "plugins" / pid, None, None)
        if errors or warnings or m.get("id") != pid or m.get("type") != "hook" or m.get("capabilities") != [capability]:
            raise ValueError((pid, errors, warnings))
        if set(files) != {"hook.lua", "README.md"} or m.get("author") != "ayhfgkx" or m.get("license") != "GPL-3.0":
            raise ValueError(f"{pid}: unexpected payload or attribution")
        archive = output / (pid + ".novaplugin")
        rel = "dist/" + archive.name
        source = REPO_ROOT / rel
        entry = published.get(pid, {})
        if (not source.is_file() or entry.get("package") != rel
                or entry.get("sha256") != DESKTOP_HOOKS[pid][2]
                or entry.get("compat") != contract(m)["compat"]):
            raise ValueError(f"{pid}: missing or inconsistent market entry")
        payload = reviewed_archive(pid, source, text, files)
        if verify:
            if archive.read_bytes() != payload:
                raise ValueError(f"{pid}: archive differs from desktop-tested market package")
        else:
            archive.write_bytes(payload)
        errors = validate_one_zip(archive, None, None)
        if errors:
            raise ValueError(errors)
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
    print("PASS desktop archives, attribution, approved hashes and registry compatibility")
