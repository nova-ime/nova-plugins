#!/usr/bin/env python3
"""把一份插件投稿收进本仓库（GitHub Action「收录插件投稿」调用，也可以本地跑）。

用法：
  python3 scripts/ingest_submission.py <包的 https 下载地址> --report report.md --issue-author-id 123
  本地只检查包格式可用 --dry-run 代替 --issue-author-id。

做的事：
  1. 下载 .novaplugin（或 zip），边下边限大小（4 GiB），只接受 https。
  2. 用 scripts/novaplugin.py 的同一套规则校验（与 macOS / Windows 校验器一致）。
  3. 核对 Issue 原作者的数字 ID。校验通过后，新插件在同一 PR 登记维护者：
     - 非模型插件：文件写进 plugins/<id>/，由 build_registry.py 重新打包 dist/<id>.novaplugin、刷新 registry.json；
     - 模型插件：不把模型放进本仓库，在 external.json 登记下载地址、SHA-256 和大小。
  4. 把结果写成 Markdown 报告（给 Issue 回复和 PR 描述用）。

只做静态校验，从不执行包里的任何内容（包括 hook.lua）。退出码：0 收录成功，1 校验或下载失败，2 用法错误。
"""
import argparse
import hashlib
import ipaddress
import json
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import novaplugin  # noqa: E402
import build_registry  # noqa: E402
from submission_report import build_errors, diagnostics, inline  # noqa: E402

MAX_DOWNLOAD = build_registry.MAX_MODEL_BYTES
MAX_REDIRECTS = 5
QUANPIN = ROOT / "scripts" / "nova_quanpin.txt"
MAINTAINERS = "maintainers.json"
# 内置方案 ID（用户同 ID 插件会覆盖客户端内置）与官方命名空间，仅允许维护者手工 PR。
RESERVED_SUBMISSION_IDS = {
    "zrm", "flypy", "mspy", "sogou",
    "aux-zrm", "aux-flypy", "aux-moqi",
    "nova",
}
BLOCKED_IPS = {
    ipaddress.ip_address("168.63.129.16"),  # Azure WireServer (GitHub-hosted runner)
}


def valid_user_id(uid):
    return type(uid) is int and 0 < uid < 2**63


def load_maintainers(root: Path) -> dict:
    def unique_keys(pairs):
        obj = dict(pairs)
        if len(obj) != len(pairs):
            raise ValueError("插件 ID 重复")
        return obj

    path = root / MAINTAINERS
    if path.is_symlink():
        raise ValueError("登记表不能是符号链接")
    owners = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)
    if not isinstance(owners, dict):
        raise ValueError("顶层必须是对象")
    for pid, ids in owners.items():
        if not novaplugin.ID_RE.fullmatch(pid) or pid in novaplugin.RESERVED_IDS:
            raise ValueError(f"插件 ID 不合法：{pid}")
        if (not isinstance(ids, list) or not all(map(valid_user_id, ids))
                or len(ids) != len(set(ids))):
            raise ValueError(f"{pid} 的维护者必须是不重复的正整数 ID 数组")
    return owners


def check_author(root, pid, existing, uid):
    """只信任 main 上的登记表，绝不从包内 author 推断或补领已有 ID。"""
    try:
        owners = load_maintainers(root)
    except (OSError, ValueError) as exc:
        raise ValueError(f"无法读取维护者登记表 {MAINTAINERS}：{exc}") from exc
    if existing:
        if pid not in owners:
            raise ValueError(f"{pid} 已上架但未登记维护者")
        if not owners[pid]:
            raise ValueError(f"{pid} 由官方维护，不接受自动更新")
        if uid not in owners[pid]:
            raise ValueError(f"Issue 作者（GitHub ID {uid}）不是 {pid} 的登记维护者")
    else:
        if pid in RESERVED_SUBMISSION_IDS or pid.startswith("nova-"):
            raise ValueError(f"{pid} 属于内置或官方保留 ID，不能通过自动投稿认领")
        # 缺少源码或外部记录时也不能将已发布的 ID 当作首次投稿。
        registry = root / "registry.json"
        listed = registry.is_file() and any(
            entry["id"] == pid for entry in json.loads(registry.read_text(encoding="utf-8"))["plugins"]
        )
        plugin_dir = root / "plugins" / pid
        dist_pkg = root / "dist" / f"{pid}.novaplugin"
        if (pid in owners or listed or plugin_dir.exists() or plugin_dir.is_symlink()
                or dist_pkg.exists() or dist_pkg.is_symlink()):
            raise ValueError(f"{pid} 已存在，不能作为新插件登记")
    return owners


def register(root, owners, pid, uid):
    owners[pid] = [uid]
    rows = [f'  "{key}": {json.dumps(ids)}' for key, ids in sorted(owners.items())]
    (root / MAINTAINERS).write_text("{\n" + ",\n".join(rows) + "\n}\n", encoding="utf-8")


def _check_public_ip(addr: str) -> None:
    ip = ipaddress.ip_address(addr)
    eff = getattr(ip, "ipv4_mapped", None) or ip
    if not eff.is_global or eff in BLOCKED_IPS:
        raise ValueError(f"不允许访问非公网或受限地址：{addr}")


def validate_download_url(url: str) -> None:
    if not isinstance(url, str) or not url.startswith("https://"):
        raise ValueError("下载地址必须以 https:// 开头")
    if any(ch.isspace() or ord(ch) < 0x20 or ord(ch) == 0x7F for ch in url):
        raise ValueError("下载地址包含非法空白或控制字符")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname:
        raise ValueError("下载地址必须为有效的 https:// URL")
    if parsed.username is not None or parsed.password is not None:
        raise ValueError("下载地址不能包含账号凭据")
    host = parsed.hostname
    try:
        ipaddress.ip_address(host)
    except ValueError:
        pass
    else:
        _check_public_ip(host)
        return
    try:
        infos = socket.getaddrinfo(host, parsed.port or 443, type=socket.SOCK_STREAM)
    except OSError as exc:
        raise ValueError(f"无法解析下载地址域名：{host}") from exc
    if not infos:
        raise ValueError(f"无法解析下载地址域名：{host}")
    for _, _, _, _, sockaddr in infos:
        _check_public_ip(sockaddr[0])


class _SafeHTTPSRedirectHandler(urllib.request.HTTPRedirectHandler):
    def __init__(self, max_redirects: int = MAX_REDIRECTS):
        self._max_redirects = max_redirects
        self._hops = 0

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        self._hops += 1
        if self._hops > self._max_redirects:
            raise ValueError(f"重定向次数超过上限（{self._max_redirects} 次）")
        target = urllib.parse.urljoin(req.full_url, newurl)
        validate_download_url(target)
        return super().redirect_request(req, fp, code, msg, headers, target)


def download(url: str, dest: Path) -> int:
    validate_download_url(url)
    req = urllib.request.Request(url, headers={"User-Agent": "nova-plugins-ingest"})
    opener = urllib.request.build_opener(_SafeHTTPSRedirectHandler())
    total = 0
    with opener.open(req, timeout=60) as r, open(dest, "wb") as f:
        validate_download_url(r.geturl())
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            total += len(chunk)
            if total > MAX_DOWNLOAD:
                raise ValueError(f"包超过 {MAX_DOWNLOAD:,} 字节上限")
            f.write(chunk)
    return total


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def existing_info(pid: str, repo_root: Path = ROOT):
    if not pid or not novaplugin.ID_RE.fullmatch(pid):
        return None, None, None
    folder = repo_root / "plugins" / pid
    if (folder / "manifest.yaml").is_file():
        m, _ = novaplugin.parse_manifest((folder / "manifest.yaml").read_text(encoding="utf-8"))
        return "plugins", str(m.get("version", "")), str(m.get("type", ""))
    ext = repo_root / "external.json"
    if ext.is_file():
        raw = json.loads(ext.read_text(encoding="utf-8"))
        items = raw.get("plugins") if isinstance(raw, dict) else raw
        for item in items or []:
            if isinstance(item, dict) and str(item.get("id", "")).strip() == pid:
                return "external", str(item.get("version", "")), str(item.get("type", ""))
    return None, None, None


def existing_version(pid: str, repo_root: Path = ROOT):
    where, version, _ = existing_info(pid, repo_root)
    return where, version


def write_external(m: dict, files: dict, url: str, digest: str, size: int, repo_root: Path = ROOT):
    ext = repo_root / "external.json"
    raw = json.loads(ext.read_text(encoding="utf-8")) if ext.is_file() else []
    items = raw.get("plugins") if isinstance(raw, dict) else raw
    items = [i for i in (items or []) if not (isinstance(i, dict) and str(i.get("id", "")).strip() == m["id"])]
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


def ingest(url: str, dry_run: bool, local_file: str = None, repo_root: Path = None, *, issue_author_id=None):
    """Returns (ok, lines, meta). `lines` is the Markdown report body."""
    repo_root = Path(repo_root).resolve() if repo_root else ROOT
    lines, meta = [], {}
    if isinstance(issue_author_id, str) and re.fullmatch(r"[1-9][0-9]{0,18}", issue_author_id):
        issue_author_id = int(issue_author_id)
    if dry_run and issue_author_id is None:
        lines.append("**仅检查包格式，未核验投稿权限。**")
    elif not valid_user_id(issue_author_id):
        return False, ["缺少有效的 Issue 作者 GitHub 数字 ID，不能自动收录。请联系维护者或提交手工 PR。"], meta
    else:
        meta["issue_author_id"] = issue_author_id
    with tempfile.TemporaryDirectory() as tmp:
        pkg = Path(tmp) / "submission.novaplugin"
        try:
            if local_file:  # local testing: the package is already on disk, `url` is only recorded
                pkg.write_bytes(Path(local_file).read_bytes())
                size = pkg.stat().st_size
            else:
                size = download(url, pkg)
        except Exception as e:  # network errors, HTTP errors, size cap
            return False, lines + [f"下载失败：{inline(e)}"], meta
        digest = _sha256_file(pkg)
        try:
            files, text, errors = novaplugin.read_zip(pkg)
        except Exception as e:
            return False, lines + [f"不是有效的 .novaplugin（zip）文件：{inline(e)}"], meta
    if text is None:
        return False, lines + ["包里没有 manifest.yaml"], meta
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
    where, old, old_type = existing_info(pid, repo_root)
    if old is not None:
        meta["update_of"] = old
        if novaplugin.compare_versions(ver, old) <= 0:
            errors.append(f"已上架的 {pid} 是 {old}，投稿版本 {ver} 必须更高")
        if (where == "external") != (ptype == "model"):
            errors.append(f"{pid} 已经以另一种方式上架（{where}），请联系维护者")
        elif old_type and old_type != ptype:
            errors.append(f"{pid} 已上架类型为 {old_type}，不能通过自动更新改为 {ptype}")

    if not novaplugin.ID_RE.fullmatch(pid):
        return False, lines + diagnostics(errors or ["插件 ID 不合法"]), meta
    if issue_author_id is not None:
        try:
            owners = check_author(repo_root, pid, old is not None, issue_author_id)
        except (OSError, ValueError, KeyError, TypeError) as exc:
            lines += ["**投稿权限校验未通过**", "", inline(exc), "",
                      "请提交手工 PR，或联系市场维护者，通过独立 PR 申请共同维护权限。"]
            return False, lines, meta
        action = "已授权更新" if old is not None else "首次登记（合并后生效）"
        lines.append(f"- GitHub ID：`{issue_author_id}`，{action}")
    if dry_run and old is not None:
        lines.append(f"- 已上架版本：{inline(old)}")
    lines += [f"- 投稿：{inline(pid)}（{inline(ptype)}）{inline(meta['name'])} {inline(ver)}",
              f"- 投稿包：{size:,} 字节，SHA-256：`{digest}`"]
    lines += diagnostics(warnings, "提示：")
    if errors:
        lines.append("")
        lines.append("**校验未通过：**")
        lines += diagnostics(errors)
        return False, lines, meta
    if dry_run:
        lines.append("\n校验通过（试运行，未写入仓库）。")
        return True, lines, meta
    # 构建器会重写整个 dist/。先在临时副本校验，成功后只落盘本次投稿涉及的文件。
    with tempfile.TemporaryDirectory() as tmp:
        stage = Path(tmp)
        for name in ("plugins", "dist"):
            if (repo_root / name).is_dir():
                shutil.copytree(repo_root / name, stage / name)
        for name in ("external.json", "registry.json", build_registry.LIMITS_FILE):
            if (repo_root / name).is_file():
                shutil.copyfile(repo_root / name, stage / name)
        if ptype == "model":
            write_external(m, files, url, digest, size, stage)
        else:
            write_folder(pid, files, text, stage)
        cmd = [sys.executable, str(ROOT / "scripts" / "build_registry.py"), "--root", str(stage)]
        r = subprocess.run(cmd, cwd=stage, capture_output=True, text=True)
        if r.returncode != 0:
            lines.append("\n**重建 registry.json 失败：**")
            lines += build_errors((r.stdout + r.stderr).splitlines())
            return False, lines, meta
        if ptype == "model":
            shutil.copyfile(stage / "external.json", repo_root / "external.json")
            lines.append("\n校验通过：模型只登记到 `external.json`，不收录模型文件。")
        else:
            write_folder(pid, files, text, repo_root)
            (repo_root / "dist").mkdir(exist_ok=True)
            package = f"dist/{pid}.novaplugin"
            shutil.copyfile(stage / package, repo_root / package)
            lines.append(f"\n校验通过：文件已放入 `plugins/{pid}/`，由 `build_registry.py` 重新打包。")
        shutil.copyfile(stage / "registry.json", repo_root / "registry.json")
        if old is None:
            register(repo_root, owners, pid, issue_author_id)
    return True, lines, meta


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--report", required=True)
    ap.add_argument("--meta", help="写出 JSON（id / type / version …），给 workflow 用")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--issue-author-id", help="Issue 原作者的 GitHub 数字 ID，正式收录必填")
    ap.add_argument("--file", help="本地测试用：直接读这个包，不下载（url 只用于登记）")
    ap.add_argument("--root", default=str(ROOT), help="目标仓库根目录（默认本仓库）")
    a = ap.parse_args()
    ok, lines, meta = ingest(a.url.strip(), a.dry_run, a.file, Path(a.root), issue_author_id=a.issue_author_id)
    Path(a.report).write_text("\n".join(lines) + "\n", encoding="utf-8")
    if a.meta:
        Path(a.meta).write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
    print("\n".join(lines))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
