#!/usr/bin/env python3
"""把一份插件投稿收进本仓库（GitHub Action「收录插件投稿」调用，也可以本地跑）。

用法：
  python3 scripts/ingest_submission.py <包的 https 下载地址> --report report.md [--dry-run]

做的事：
  1. 下载 .novaplugin（或 zip），边下边限大小（4 GiB），只接受 https。
  2. 用 scripts/novaplugin.py 的同一套规则校验（与 macOS / Windows 校验器一致）。
  3. 校验通过后：
     - 非模型插件：文件写进 plugins/<id>/，由 build_registry.py 重新打包 dist/<id>.novaplugin、刷新 registry.json；
     - 模型插件：不把模型放进本仓库，在 external.json 登记下载地址、SHA-256 和大小。
  4. 把结果写成 Markdown 报告（给 Issue 回复和 PR 描述用）。

只做静态校验，从不执行包里的任何内容（包括 hook.lua）。退出码：0 收录成功，1 校验或下载失败，2 用法错误。
"""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import novaplugin  # noqa: E402
import build_registry  # noqa: E402

MAX_DOWNLOAD = build_registry.MAX_MODEL_BYTES
QUANPIN = ROOT / "scripts" / "nova_quanpin.txt"


def download(url: str, dest: Path) -> int:
    if not url.startswith("https://"):
        raise ValueError("下载地址必须以 https:// 开头")
    req = urllib.request.Request(url, headers={"User-Agent": "nova-plugins-ingest"})
    total = 0
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as f:
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            total += len(chunk)
            if total > MAX_DOWNLOAD:
                raise ValueError(f"包超过 {MAX_DOWNLOAD:,} 字节上限")
            f.write(chunk)
    return total


def existing_version(pid: str, repo_root: Path = ROOT):
    if not pid or not novaplugin.ID_RE.match(pid):
        return None, None
    folder = repo_root / "plugins" / pid
    if (folder / "manifest.yaml").is_file():
        m, _ = novaplugin.parse_manifest((folder / "manifest.yaml").read_text(encoding="utf-8"))
        return "plugins", str(m.get("version", ""))
    ext = repo_root / "external.json"
    if ext.is_file():
        raw = json.loads(ext.read_text(encoding="utf-8"))
        items = raw.get("plugins") if isinstance(raw, dict) else raw
        for item in items or []:
            if isinstance(item, dict) and item.get("id") == pid:
                return "external", str(item.get("version", ""))
    return None, None


def write_external(m: dict, files: dict, url: str, digest: str, size: int, repo_root: Path = ROOT):
    ext = repo_root / "external.json"
    raw = json.loads(ext.read_text(encoding="utf-8")) if ext.is_file() else []
    items = raw.get("plugins") if isinstance(raw, dict) else raw
    items = [i for i in (items or []) if not (isinstance(i, dict) and i.get("id") == m["id"])]
    readme = build_registry.extract_readme(files, "") if "README.md" in files else ""
    entry = {
        "id": m["id"],
        "type": m["type"],
        "name": m.get("name", ""),
        "version": m.get("version", ""),
        "min_nova_version": m.get("min_nova") or m.get("min_nova_version") or "",
        "author": m.get("author", ""),
        "license": m.get("license", ""),
        "description": m.get("description", ""),
        "download_url": url,
        "sha256": digest,
        "size": size,
    }
    if m.get("homepage"):
        entry["homepage"] = m["homepage"]
    if readme:
        entry["readme"] = readme
    items.append(entry)
    items.sort(key=lambda i: i.get("id", ""))
    out = {**raw, "plugins": items} if isinstance(raw, dict) else items
    ext.write_text(json.dumps(out, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def write_folder(pid: str, files: dict, manifest_text: str, repo_root: Path = ROOT):
    folder = repo_root / "plugins" / pid
    if folder.exists():
        for p in folder.iterdir():
            if p.is_dir() and not p.is_symlink():
                shutil.rmtree(p)
            else:
                p.unlink()
    folder.mkdir(parents=True, exist_ok=True)
    normalized_manifest = manifest_text.replace("\r\n", "\n").replace("\r", "\n")
    (folder / "manifest.yaml").write_text(normalized_manifest, encoding="utf-8")
    for name, data in files.items():  # names already passed novaplugin's file-name rules: no paths, no dotfiles
        (folder / name).write_bytes(data)


def ingest(url: str, dry_run: bool, local_file: str = None, repo_root: Path = None):
    """Returns (ok, lines, meta). `lines` is the Markdown report body."""
    repo_root = Path(repo_root).resolve() if repo_root else ROOT
    lines, meta = [], {}
    with tempfile.TemporaryDirectory() as tmp:
        pkg = Path(tmp) / "submission.novaplugin"
        try:
            if local_file:  # local testing: the package is already on disk, `url` is only recorded
                pkg.write_bytes(Path(local_file).read_bytes())
                size = pkg.stat().st_size
            else:
                size = download(url, pkg)
        except Exception as e:  # network errors, HTTP errors, size cap
            return False, [f"下载失败：{e}"], meta
        data = pkg.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        try:
            files, text, errors = novaplugin.read_zip(pkg)
        except Exception as e:
            return False, [f"不是有效的 .novaplugin（zip）文件：{e}"], meta
    if text is None:
        return False, ["包里没有 manifest.yaml"], meta
    syllables = novaplugin.load_syllables(str(QUANPIN)) if QUANPIN.is_file() else None
    m, e2, warnings = novaplugin.check(files, text, syllables, None, None)
    errors += e2
    pid, ptype, ver = str(m.get("id", "")), str(m.get("type", "")), str(m.get("version", ""))
    meta.update(id=pid, type=ptype, version=ver, name=str(m.get("name", "")), size=size, sha256=digest)
    if build_registry.preview_only(m):
        errors.append("capture_keys 尚未发布，只允许离线联调")
    elif not errors:
        try:
            build_registry.contract(m)
        except ValueError as exc:
            errors.append(str(exc))
    if "README.md" not in files:
        errors.append("插件市场要求包里带 README.md（插件中心详情页显示它）")
    if not str(m.get("description", "")).strip():
        errors.append("manifest 的 description 不能为空（插件市场要显示）")
    se = build_registry.size_error(pid, ptype, size)
    if se:
        errors.append(se)
    where, old = existing_version(pid, repo_root)
    if old is not None:
        meta["update_of"] = old
        if novaplugin.compare_versions(ver, old) <= 0:
            errors.append(f"已上架的 {pid} 是 {old}，投稿版本 {ver} 必须更高")
        if (where == "external") != (ptype == "model"):
            errors.append(f"{pid} 已经以另一种方式上架（{where}），请联系维护者")

    lines += [f"- 插件：`{pid}`（{ptype}）{meta['name']} {ver}", f"- 包大小：{size:,} 字节", f"- SHA-256：`{digest}`"]
    if old is not None:
        lines.append(f"- 这是对已上架版本 {old} 的更新")
    for w in warnings:
        lines.append(f"- 提示：{w}")
    if errors:
        lines.append("")
        lines.append("**校验未通过：**")
        lines += [f"- {e}" for e in errors]
        return False, lines, meta
    if dry_run:
        lines.append("\n校验通过（试运行，未写入仓库）。")
        return True, lines, meta
    if ptype == "model":
        write_external(m, files, url, digest, size, repo_root)
        lines.append("\n校验通过：模型插件登记到 `external.json`（模型文件不进本仓库，用户从上面的地址下载并按 SHA-256 校验）。")
    else:
        write_folder(pid, files, text, repo_root)
        lines.append(f"\n校验通过：文件已放入 `plugins/{pid}/`，由 `build_registry.py` 重新打包。")
    cmd = [sys.executable, str(ROOT / "scripts" / "build_registry.py"), "--root", str(repo_root)]
    r = subprocess.run(cmd, cwd=repo_root, capture_output=True, text=True)
    if r.returncode != 0:
        out = [l for l in (r.stdout + r.stderr).splitlines() if l.startswith(("✗", "    错误", "  - "))]
        lines.append("\n**重建 registry.json 失败：**\n```\n" + "\n".join(out[-40:]) + "\n```")
        return False, lines, meta
    return True, lines, meta


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--report", required=True)
    ap.add_argument("--meta", help="写出 JSON（id / type / version …），给 workflow 用")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--file", help="本地测试用：直接读这个包，不下载（url 只用于登记）")
    ap.add_argument("--root", default=str(ROOT), help="目标仓库根目录（默认本仓库）")
    a = ap.parse_args()
    ok, lines, meta = ingest(a.url.strip(), a.dry_run, a.file, Path(a.root))
    Path(a.report).write_text("\n".join(lines) + "\n", encoding="utf-8")
    if a.meta:
        Path(a.meta).write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
    print("\n".join(lines))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
