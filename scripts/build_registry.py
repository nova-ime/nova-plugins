#!/usr/bin/env python3
"""Nova 插件市场打包与索引生成工具（只用 Python 3 标准库）。

用法：
  python3 scripts/build_registry.py [--seal] [--quanpin scripts/nova_quanpin.txt] [--base /path/to/nova_wx.base.txt]
      校验 plugins/* 下所有插件（可选先 --seal 更新 manifest.yaml 的 files: SHA-256），
      打包确定性压缩包 dist/<id>.novaplugin，合并可选的 external.json，生成 registry.json。

  python3 scripts/build_registry.py --check [--quanpin scripts/nova_quanpin.txt] [--base /path/to/nova_wx.base.txt]
      CI 校验模式：校验 plugins/*、dist/*.novaplugin 与 registry.json 是否完全一致且全部合规。
"""
import argparse
import datetime as dt
import hashlib
import io
import json
import re
import sys
import zipfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import novaplugin  # noqa: E402
from plugin_compat import DESKTOP_HOOKS, contract  # noqa: E402

DEFAULT_HOMEPAGE = "https://github.com/nova-ime/nova-plugins"
FIXED_ZIP_TIME = (2026, 1, 1, 0, 0, 0)
HEX64_RE = re.compile(r"^[0-9a-f]{64}$")


# 开发预览只准用离线包联调。完成各端实装后再记录真实发布门槛。
PREVIEW_CAPABILITIES = {"capture_keys"}


def preview_only(meta):
    caps = meta.get("capabilities", [])
    if isinstance(caps, str):
        caps = [s.strip() for s in caps.split(",")]
    compat = meta.get("compat", {})
    requires = compat.get("requires", []) if isinstance(compat, dict) else []
    return (isinstance(requires, list) and any(str(c) in PREVIEW_CAPABILITIES for c in requires)
            or isinstance(caps, list) and any(str(c) in PREVIEW_CAPABILITIES for c in caps)
            or isinstance(compat, dict) and not PREVIEW_CAPABILITIES.isdisjoint(compat))


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def build_deterministic_zip(manifest_text: str, files: dict) -> bytes:
    entries = [("manifest.yaml", manifest_text.encode("utf-8"))]
    for name, data in files.items():
        entries.append((name, data))
    entries.sort(key=lambda kv: kv[0])

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for name, data in entries:
            info = zipfile.ZipInfo(filename=name, date_time=FIXED_ZIP_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3
            info.external_attr = 0o644 << 16
            zf.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    return buf.getvalue()


def reviewed_archive(pid, path, text, files):
    """Reuse the desktop-tested bytes, not a fresh zip from a different compressor."""
    data = path.read_bytes() if path.is_file() else build_deterministic_zip(text, files)
    if sha256_bytes(data) != DESKTOP_HOOKS[pid][2]:
        raise ValueError(f"{pid}: 整包 SHA-256 与实装验收记录不符")
    contents = {"manifest.yaml": text.encode("utf-8"), **files}
    with zipfile.ZipFile(io.BytesIO(data)) as zf:
        if sorted(zf.namelist()) != sorted(contents) or any(zf.read(k) != v for k, v in contents.items()):
            raise ValueError(f"{pid}: 源码与实装验收包不符，修改后须递增版本并重新验收")
    return data


def extract_readme(files: dict, description: str) -> str:
    raw = files.get("README.md")
    if raw is None:
        return description
    text = raw.decode("utf-8")
    if text.startswith("\ufeff"):
        text = text[1:]
    return text.replace("\r\n", "\n").replace("\r", "\n")


# 插件中心（macOS MarketplaceClient.swift / Windows NovaMarketplace.h）拒绝下载超过此大小的包。
MAX_PLUGIN_BYTES = 32 * 1024 * 1024            # 非模型插件 32 MiB
MAX_MODEL_BYTES = 4 * 1024 * 1024 * 1024       # 模型插件 4 GiB


def size_error(pid: str, ptype: str, size: int):
    cap = MAX_MODEL_BYTES if ptype in ("model", "voice") else MAX_PLUGIN_BYTES
    if size > cap:
        return (f"{pid}：包大小 {size:,} 字节超过插件中心下载上限 {cap:,} 字节"
                f"（{'模型 4 GiB' if ptype in ('model', 'voice') else '非模型插件 32 MiB'}），上架后用户会下载失败")
    return None


def build_plugin_record(m: dict, files: dict, pkg_rel: str, pkg_bytes: bytes) -> dict:
    pid = str(m.get("id", ""))
    desc = str(m.get("description", ""))
    min_ver = str(m.get("min_nova") or m.get("min_nova_version") or "")
    homepage = str(m.get("homepage") or DEFAULT_HOMEPAGE)
    return {
        "id": pid,
        "type": str(m.get("type", "")),
        "name": str(m.get("name", "")),
        "version": str(m.get("version", "")),
        "min_nova_version": min_ver,
        **contract(m),
        "author": str(m.get("author", "")),
        "license": str(m.get("license", "")),
        "description": desc,
        "homepage": homepage,
        "package": pkg_rel,
        "download_url": "",
        "sha256": sha256_bytes(pkg_bytes),
        "size": len(pkg_bytes),
        "readme": extract_readme(files, desc),
    }


def load_external_entries(external_path: Path, local_ids: set, errors: list) -> list:
    if not external_path.is_file():
        return []
    try:
        raw = json.loads(external_path.read_text(encoding="utf-8"))
    except Exception as exc:
        errors.append(f"{external_path}: 无法解析 JSON：{exc}")
        return []

    items = raw.get("plugins") if isinstance(raw, dict) else raw
    if not isinstance(items, list):
        errors.append(f"{external_path}: 顶层应为数组或包含 plugins 数组的对象")
        return []

    seen = set()
    records = []
    for idx, item in enumerate(items, 1):
        if not isinstance(item, dict):
            errors.append(f"{external_path} 第 {idx} 项：应为对象")
            continue
        if preview_only(item):
            errors.append(f"{external_path} 第 {idx} 项：capture_keys 尚未发布")
            continue
        pid = str(item.get("id", "")).strip()
        if pid in DESKTOP_HOOKS:
            errors.append(f"{external_path} ({pid})：实装验收包必须使用本仓库的归档")
            continue
        if not pid or not novaplugin.ID_RE.match(pid) or pid in novaplugin.RESERVED_IDS:
            errors.append(f"{external_path} 第 {idx} 项：插件 id 不合法：{pid!r}")
            continue
        if pid in local_ids or pid in seen:
            errors.append(f"{external_path} 第 {idx} 项：插件 id 重复：{pid}")
            continue
        seen.add(pid)

        ptype = str(item.get("type", "")).strip()
        if ptype not in novaplugin.TYPES:
            errors.append(f"{external_path} ({pid})：type 不合法：{ptype!r}")
        for req in ("name", "version", "author", "license", "description"):
            if not str(item.get(req, "")).strip():
                errors.append(f"{external_path} ({pid})：缺少必填字段 {req}")
        dl = str(item.get("download_url", "")).strip()
        if not dl.startswith("https://"):
            errors.append(f"{external_path} ({pid})：外部插件 download_url 必须以 https:// 开头")
        digest = str(item.get("sha256", "")).strip().lower()
        if not HEX64_RE.match(digest):
            errors.append(f"{external_path} ({pid})：sha256 必须为 64 位小写十六进制")
        size = item.get("size")
        if not isinstance(size, int) or isinstance(size, bool) or size <= 0:
            errors.append(f"{external_path} ({pid})：size 必须为正整数")
        else:
            se = size_error(pid, ptype, size)
            if se:
                errors.append(f"{external_path} ({se})")

        desc = str(item.get("description", ""))
        try:
            compatibility = contract(item)
        except (ValueError, TypeError) as exc:
            errors.append(f"{external_path} ({pid})：{exc}")
            continue
        records.append({
            **compatibility,
            "id": pid,
            "type": ptype,
            "name": str(item.get("name", "")),
            "version": str(item.get("version", "")),
            "min_nova_version": str(item.get("min_nova_version") or item.get("min_nova") or ""),
            "author": str(item.get("author", "")),
            "license": str(item.get("license", "")),
            "description": desc,
            "homepage": str(item.get("homepage") or DEFAULT_HOMEPAGE),
            "package": str(item.get("package") or ""),
            "download_url": dl,
            "sha256": digest,
            "size": size if isinstance(size, int) else 0,
            "readme": str(item.get("readme") or desc),
        })

    records.sort(key=lambda r: r["id"])
    return records


LIMITS_FILE = "market_limits.json"
VERSION_RE = __import__("re").compile(r"^\d+(\.\d+){1,3}$")


def apply_market_limits(records: list, limits_path: Path, errors: list) -> None:
    """把 market_limits.json 里的 replaced_in_nova 并进索引记录。

    这个字段只写在索引里，不写进 manifest.yaml：已发布的旧版校验器遇到不认识的
    manifest 字段会拒装，而需要它的正是旧版用户（例如 1.0.6.3 起模糊音内置，
    fuzzy-* 只对 1.0.6.2 及它的补丁版显示）。插件中心看到当前版本（去掉测试版后缀）
    大于等于它就不列出这个插件。
    """
    # Existing clients ignore compat. Put the same floors in the user-visible
    # registry text, without repacking or changing the version of any archive.
    for record in records:
        limits = record.get("compat")
        if not limits or not any("-" in limits[k] for k in ("macos", "windows")):
            continue
        if record["id"] in DESKTOP_HOOKS and limits["macos"] == limits["windows"]:
            note = f"需要 Nova {limits['macos']} 或更新版本。旧版插件中心即使列出本插件，也无法安装。"
        else:
            note = f"适用版本：macOS 从 {limits['macos']} 起，Windows 从 {limits['windows']} 起。"
        if record["id"] == "mode-switch":
            note += " 已装 1.0.0 的用户请更新插件，旧版无法正常切换繁体。"
        record["readme"] = note + "\n\n" + record["readme"]

    if not limits_path.is_file():
        return
    try:
        raw = json.loads(limits_path.read_text(encoding="utf-8"))
    except Exception as exc:
        errors.append(f"{limits_path.name}: 无法解析 JSON：{exc}")
        return
    if not isinstance(raw, dict):
        errors.append(f"{limits_path.name}: 顶层应为对象（插件 id → 限制）")
        return
    by_id = {r["id"]: r for r in records}
    for pid, lim in raw.items():
        if pid.startswith("_"):
            continue
        rec = by_id.get(pid)
        if rec is None:
            errors.append(f"{limits_path.name}: 没有这个插件：{pid}")
            continue
        mx = lim.get("replaced_in_nova") if isinstance(lim, dict) else None
        if not isinstance(mx, str) or not VERSION_RE.match(mx):
            errors.append(f"{limits_path.name} ({pid})：replaced_in_nova 应为形如 1.0.6.3 的版本号")
            continue
        rec["replaced_in_nova"] = mx


def iter_plugin_dirs(plugins_dir: Path) -> list:
    if not plugins_dir.is_dir():
        return []
    return sorted(
        p for p in plugins_dir.iterdir()
        if p.is_dir() and not p.name.startswith(".") and p.name not in novaplugin.IGNORED
    )


def validate_one_dir(pdir: Path, syllables, base_chars, *, for_market=True):
    files, text, read_errs = novaplugin.read_folder(pdir)
    if text is None:
        return {}, files, "", read_errs + ["没有 manifest.yaml"], []
    m, chk_errs, warnings = novaplugin.check(files, text, syllables, base_chars, pdir.name)
    errs = read_errs + chk_errs
    if for_market and preview_only(m):
        errs.append("capture_keys 尚未发布，只允许离线联调")
    if for_market and not errs:
        # Check the publication contract before writing any archive, not while
        # emitting registry records after part of dist has already changed.
        try:
            contract(m)
        except ValueError as exc:
            errs.append(str(exc))
    if not str(m.get("description", "")).strip():
        errs.append("manifest 缺少非空 description")
    if "README.md" not in files:
        errs.append("插件目录缺少 README.md")
    return m, files, text, errs, warnings


def _display_path(path: Path, base: Path) -> Path:
    try:
        return path.relative_to(base)
    except ValueError:
        return path


def validate_one_zip(zpath: Path, syllables, base_chars, expected_files=None, expected_text=None):
    try:
        files, text, read_errs = novaplugin.read_zip(zpath)
    except (zipfile.BadZipFile, OSError) as exc:
        return [f"不是有效的 .novaplugin（zip）文件：{exc}"]
    if text is None:
        return read_errs + ["没有 manifest.yaml"]
    _, chk_errs, _ = novaplugin.check(files, text, syllables, base_chars, None)
    errs = read_errs + chk_errs
    if expected_text is not None and text.replace("\r\n", "\n").replace("\r", "\n") != expected_text.replace("\r\n", "\n").replace("\r", "\n"):
        errs.append("zip 内 manifest.yaml 与插件目录不一致，请重新运行 build_registry.py")
    if expected_files is not None and files != expected_files:
        errs.append("zip 内文件内容与插件目录不一致，请重新运行 build_registry.py")
    return errs


def run_check_mode(plugins_dir: Path, dist_dir: Path, registry_path: Path, external_path: Path,
                   syllables, base_chars, limits_path: Path = None) -> int:
    plugin_dirs = iter_plugin_dirs(plugins_dir)
    if not plugin_dirs:
        print(f"✗ 未在 {plugins_dir} 找到任何插件目录", file=sys.stderr)
        return 1

    base_root = registry_path.parent
    if limits_path is None:
        limits_path = base_root / LIMITS_FILE

    errors = []
    expected_records = []
    local_ids = set()

    for pdir in plugin_dirs:
        m, files, text, errs, warnings = validate_one_dir(pdir, syllables, base_chars)
        pid = str(m.get("id") or pdir.name)
        local_ids.add(pid)
        if errs:
            print(f"✗ {pdir}（{pid}）")
            for e in errs:
                print(f"    错误：{e}")
            errors.extend(f"{pid}: {e}" for e in errs)
            continue
        print(f"✓ {_display_path(pdir, base_root)}（{pid}，{m.get('type')}）")
        for w in warnings:
            print(f"    提示：{w}")

        pkg_rel = f"dist/{pid}.novaplugin"
        pkg_path = dist_dir / f"{pid}.novaplugin"
        if not pkg_path.is_file():
            errors.append(f"缺少打包产物：{pkg_rel}")
            continue

        zip_errs = validate_one_zip(pkg_path, syllables, base_chars, expected_files=files, expected_text=text)
        if zip_errs:
            for ze in zip_errs:
                errors.append(f"{pkg_rel}: {ze}")
            continue

        try:
            pkg_bytes = reviewed_archive(pid, pkg_path, text, files) if pid in DESKTOP_HOOKS else pkg_path.read_bytes()
        except ValueError as exc:
            errors.append(str(exc))
            continue
        se = size_error(pid, str(m.get("type", "")), len(pkg_bytes))
        if se:
            errors.append(se)
        expected_records.append(build_plugin_record(m, files, pkg_rel, pkg_bytes))

    ext_records = load_external_entries(external_path, local_ids, errors)
    expected_records.extend(ext_records)
    apply_market_limits(expected_records, limits_path, errors)

    if not registry_path.is_file():
        errors.append(f"缺少索引文件：{registry_path}")
    else:
        try:
            reg = json.loads(registry_path.read_text(encoding="utf-8"))
        except Exception as exc:
            errors.append(f"registry.json 不是有效 JSON：{exc}")
            reg = None

        if isinstance(reg, dict):
            if reg.get("schema_version") != 1:
                errors.append(f"registry.json schema_version 应为 1，实际为 {reg.get('schema_version')!r}")
            if not isinstance(reg.get("updated_at"), str) or not reg["updated_at"].endswith("Z"):
                errors.append("registry.json updated_at 应为 ISO-8601 UTC 字符串")
            actual_plugins = reg.get("plugins")
            if not isinstance(actual_plugins, list):
                errors.append("registry.json plugins 应为数组")
            elif not errors:
                actual_by_id = {p.get("id"): p for p in actual_plugins if isinstance(p, dict)}
                expected_by_id = {p["id"]: p for p in expected_records}
                if [p.get("id") for p in actual_plugins if isinstance(p, dict)] != [p["id"] for p in expected_records]:
                    errors.append("registry.json 中的插件列表或顺序与 plugins/* (+ external.json) 不一致")
                for pid, exp in expected_by_id.items():
                    act = actual_by_id.get(pid)
                    if act is None:
                        errors.append(f"registry.json 缺少插件：{pid}")
                        continue
                    if "compat" in act and "compat" not in exp:
                        errors.append(f"registry.json ({pid}) 多余 compat 字段")
                    for k, v in exp.items():
                        if act.get(k) != v:
                            errors.append(f"registry.json ({pid}) 字段 {k} 不一致：期望 {v!r}，实际 {act.get(k)!r}")

    if dist_dir.is_dir():
        expected_pkgs = {f"{pdir.name}.novaplugin" for pdir in plugin_dirs}
        for f in sorted(dist_dir.iterdir()):
            if f.name in novaplugin.IGNORED or f.name.startswith("."):
                continue
            if f.name not in expected_pkgs:
                errors.append(f"dist/ 下存在多余文件：{f.name}")

    if errors:
        print("\n校验失败：", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    print(f"\n✓ 全部校验通过：共 {len(expected_records)} 个市场插件，dist/*.novaplugin 与 registry.json 完全一致。")
    return 0


def run_build_mode(plugins_dir: Path, dist_dir: Path, registry_path: Path, external_path: Path,
                   syllables, base_chars, do_seal: bool, updated_at_arg: str,
                   limits_path: Path = None) -> int:
    plugin_dirs = iter_plugin_dirs(plugins_dir)
    if not plugin_dirs:
        print(f"✗ 未在 {plugins_dir} 找到任何插件目录", file=sys.stderr)
        return 1

    base_root = registry_path.parent
    if limits_path is None:
        limits_path = base_root / LIMITS_FILE

    if do_seal:
        for pdir in plugin_dirs:
            novaplugin.seal(pdir)

    errors = []
    validated = []
    local_ids = set()

    for pdir in plugin_dirs:
        m, files, text, errs, warnings = validate_one_dir(pdir, syllables, base_chars)
        pid = str(m.get("id") or pdir.name)
        local_ids.add(pid)
        if errs:
            print(f"✗ {pdir}（{pid}）")
            for e in errs:
                print(f"    错误：{e}")
            errors.extend(f"{pid}: {e}" for e in errs)
            continue
        print(f"✓ {_display_path(pdir, base_root)}（{pid}，{m.get('type')}）")
        for w in warnings:
            print(f"    提示：{w}")
        approved = None
        if pid in DESKTOP_HOOKS:
            try:
                approved = reviewed_archive(pid, dist_dir / f"{pid}.novaplugin", text, files)
            except ValueError as exc:
                errors.append(str(exc))
                continue
        validated.append((pdir, pid, m, files, text, approved))

    ext_records = load_external_entries(external_path, local_ids, errors)
    if errors:
        print("\n构建中止，存在校验错误：", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    dist_dir.mkdir(parents=True, exist_ok=True)
    expected_pkgs = set()
    records = []

    for _, pid, m, files, text, approved in validated:
        pkg_name = f"{pid}.novaplugin"
        expected_pkgs.add(pkg_name)
        pkg_rel = f"dist/{pkg_name}"
        pkg_path = dist_dir / pkg_name
        pkg_bytes = approved if approved is not None else build_deterministic_zip(text, files)
        se = size_error(pid, str(m.get("type", "")), len(pkg_bytes))
        if se:
            print(f"✗ {se}", file=sys.stderr)
            return 1
        pkg_path.write_bytes(pkg_bytes)
        records.append(build_plugin_record(m, files, pkg_rel, pkg_bytes))

    for f in sorted(dist_dir.iterdir()):
        if f.is_file() and not f.name.startswith(".") and f.name not in expected_pkgs:
            f.unlink()

    records.extend(ext_records)
    limit_errors = []
    apply_market_limits(records, limits_path, limit_errors)
    if limit_errors:
        print("\n构建中止：", file=sys.stderr)
        for e in limit_errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    updated_at = updated_at_arg
    if not updated_at:
        if registry_path.is_file():
            try:
                old_reg = json.loads(registry_path.read_text(encoding="utf-8"))
                if isinstance(old_reg, dict) and old_reg.get("plugins") == records and isinstance(old_reg.get("updated_at"), str):
                    updated_at = old_reg["updated_at"]
            except Exception:
                pass
        if not updated_at:
            updated_at = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    registry = {
        "schema_version": 1,
        "updated_at": updated_at,
        "plugins": records,
    }
    registry_path.write_text(
        json.dumps(registry, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )

    total_bytes = sum(r["size"] for r in records if r["package"])
    print(f"\n✓ 已生成 {_display_path(registry_path, base_root)}（{len(records)} 个插件，dist/ 总大小 {total_bytes:,} 字节）")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate, package, and build Nova Plugin Marketplace registry.json.")
    parser.add_argument("--seal", action="store_true", help="Update files: SHA-256 hashes in manifest.yaml before checking")
    parser.add_argument("--check", action="store_true", help="Verify plugins/*, dist/*.novaplugin, and registry.json without modifying files")
    parser.add_argument("--quanpin", default=str(SCRIPT_DIR / "nova_quanpin.txt"), help="Path to nova_quanpin.txt")
    parser.add_argument("--base", default="", help="Optional path to nova_wx.base.txt for aux 99%% coverage check")
    parser.add_argument("--updated-at", default="", help="Override updated_at ISO-8601 UTC timestamp")
    parser.add_argument("--root", default=str(REPO_ROOT), help="Repository root containing plugins/, dist/, registry.json")
    args = parser.parse_args()

    quanpin_path = Path(args.quanpin) if args.quanpin else None
    syllables = novaplugin.load_syllables(quanpin_path) if (quanpin_path and quanpin_path.is_file()) else None
    if syllables is None:
        print(f"✗ 找不到音节表：{args.quanpin}", file=sys.stderr)
        return 1

    base_chars = None
    if args.base:
        base_path = Path(args.base)
        if not base_path.is_file():
            print(f"✗ 找不到词条表：{args.base}", file=sys.stderr)
            return 1
        base_chars = novaplugin.load_base_chars(base_path)

    repo_root = Path(args.root).resolve()
    plugins_dir = repo_root / "plugins"
    dist_dir = repo_root / "dist"
    registry_path = repo_root / "registry.json"
    external_path = repo_root / "external.json"
    limits_path = repo_root / LIMITS_FILE

    if args.check:
        return run_check_mode(plugins_dir, dist_dir, registry_path, external_path, syllables, base_chars,
                              limits_path=limits_path)
    return run_build_mode(plugins_dir, dist_dir, registry_path, external_path, syllables, base_chars,
                          do_seal=args.seal, updated_at_arg=args.updated_at, limits_path=limits_path)


if __name__ == "__main__":
    sys.exit(main())
