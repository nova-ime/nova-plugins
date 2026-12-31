#!/usr/bin/env python3
"""回归测试：ingest_submission.py 与 build_registry.py 对带 skin.yaml + preview.png 主题包的完整兼容性。

全部测试在独立临时目录中执行，不修改真实 plugins/、dist/ 或 registry.json。
"""
import hashlib
import io
import json
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
sys.path.insert(0, str(SCRIPT_DIR))

import build_registry  # noqa: E402
import ingest_submission  # noqa: E402
import novaplugin  # noqa: E402


def make_png(width: int, height: int, tag: bytes = b"nova") -> bytes:
    """生成最小合法 PNG（仅依赖标准库），保证可通过 IHDR 尺寸解析与字节一致性校验。"""
    def chunk(kind: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(kind + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    # 放入最小合法 zlib 流即可（不需展开整张大图的像素，避免测试慢）
    idat = zlib.compress(b"\x00\x00\x00\x00\x00" + tag)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def build_manifest(meta: dict, files: dict, newline: str = "\n", override_hashes: dict = None) -> str:
    lines = []
    for k, v in meta.items():
        if isinstance(v, list):
            lines.append(f"{k}: [{', '.join(v)}]")
        else:
            lines.append(f"{k}: {v}")
    lines.append("files:")
    hashes = override_hashes or {}
    for name in sorted(files):
        digest = hashes.get(name, sha256_hex(files[name]))
        lines.append(f"  {name}: {digest}")
    return newline.join(lines) + newline


def write_zip_package(dest: Path, manifest_text: str, files: dict, prefix: str = "") -> Path:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        if prefix:
            zf.writestr(prefix, b"")
        zf.writestr(prefix + "manifest.yaml", manifest_text.encode("utf-8"))
        for name, data in sorted(files.items()):
            zf.writestr(prefix + name, data)
    dest.write_bytes(buf.getvalue())
    return dest


BASE_THEME_YAML = """\
version: 1
name: 龙娘测试主题
appearance: light
font:
  face: PingFang SC
  latin: Inter
  mono: JetBrains Mono
  size: 16
  preedit_size: 14
layout:
  mode: tree
  backdrop: none
  preedit_position: top
  preedit_gap: 6
  edge: 12
style:
  card_radius: 12
  connector: line
  branch: curve
  divider: line
  syllable_separator: apostrophe
colors:
  card: "#FFFDF8"
  text: "#2B1E1A"
  dim: "#8C6D62"
  focus: "#D94E3B"
  focus_text: "#FFFFFF"
  preedit: "#9A3412"
  divider: "#E7D5C9"
"""

STATIC_SKIN_YAML = """\
version: 1
wrap: main_row
frame: frame.png
slice: [24, 24, 24, 24]
frame_padding: [16, 14, 16, 14]
min_width: 240
frame_height: 84
decorations:
  - {image: deco_left.png, side: left, mode: center, layer: foreground, width: 64, x: 4, y: 0, opacity: 100, avoid: left}
  - {image: deco_top.png, side: top, mode: space-between, layer: foreground, width: 40, x: 0, y: -10, count: 3, avoid: top}
  - {image: deco_bottom.png, side: bottom, mode: repeat, layer: background, width: 48, spacing: 32, opacity: 90, avoid: none}
  - {image: deco_right.png, side: right, mode: end, layer: foreground, width: 56, x: 6, y: -4, avoid: right}
"""


class ThemeSubmissionCompatibilityTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = Path(self._tmp.name)
        self.repo = self.tmp / "repo"
        (self.repo / "plugins").mkdir(parents=True)
        (self.repo / "maintainers.json").write_text("{}\n", encoding="utf-8")
        self.syllables = novaplugin.load_syllables(SCRIPT_DIR / "nova_quanpin.txt")

    def tearDown(self):
        self._tmp.cleanup()

    def _run_check(self) -> int:
        return build_registry.run_check_mode(
            self.repo / "plugins",
            self.repo / "dist",
            self.repo / "registry.json",
            self.repo / "external.json",
            self.syllables,
            None,
            limits_path=self.repo / build_registry.LIMITS_FILE,
        )

    def _make_static_skin_files(self, *, crlf: bool = False, extra: dict = None) -> dict:
        nl = "\r\n" if crlf else "\n"
        theme_bytes = BASE_THEME_YAML.replace("\n", nl).encode("utf-8")
        skin_bytes = STATIC_SKIN_YAML.replace("\n", nl).encode("utf-8")
        readme_bytes = (("\ufeff" if crlf else "") + "# 龙娘测试主题\n\n含九宫格框体与多层静态装饰。\n").replace("\n", nl).encode("utf-8")
        files = {
            "theme.yaml": theme_bytes,
            "skin.yaml": skin_bytes,
            "frame.png": make_png(128, 128, b"frame-v1"),
            "deco_left.png": make_png(128, 128, b"left-v1"),
            "deco_top.png": make_png(80, 60, b"top-v1"),
            "deco_bottom.png": make_png(96, 48, b"bottom-v1"),
            "deco_right.png": make_png(112, 96, b"right-v1"),
            "preview.png": make_png(800, 400, b"preview-v1"),
            "README.md": readme_bytes,
            "LICENSE": b"MIT License\n",
        }
        if extra:
            files.update(extra)
        return files

    def test_base_theme_with_preview_png_dry_run_and_ingest(self):
        preview = make_png(640, 320, b"base-preview")
        files = {
            "theme.yaml": BASE_THEME_YAML.encode("utf-8"),
            "preview.png": preview,
            "README.md": "# 晴空主题\n\n基础主题加预览图。\n".encode("utf-8"),
        }
        meta = {
            "id": "sunny-base-theme",
            "type": "theme",
            "name": "晴空基础主题",
            "version": "1.0.0",
            "author": "Studio Author",
            "license": "MIT",
            "min_nova": "1.0.6.3",
            "appearance": "light",
            "description": "不依赖图片组件的基础主题，附带预览图",
        }
        pkg = write_zip_package(self.tmp / "sunny.novaplugin", build_manifest(meta, files), files)

        # dry-run 不得落盘
        ok, lines, info = ingest_submission.ingest("https://example.com/sunny.novaplugin", True, str(pkg), self.repo)
        self.assertTrue(ok, "\n".join(lines))
        self.assertEqual(info["id"], "sunny-base-theme")
        self.assertFalse((self.repo / "plugins" / "sunny-base-theme").exists())
        self.assertFalse((self.repo / "registry.json").exists())

        # 正式收录 + --check
        ok, lines, info = ingest_submission.ingest("https://example.com/sunny.novaplugin", False, str(pkg), self.repo, issue_author_id=123)
        self.assertTrue(ok, "\n".join(lines))
        self.assertEqual(self._run_check(), 0)

        # 验证二进制 PNG 与确定性打包字节一致
        installed_preview = (self.repo / "plugins" / "sunny-base-theme" / "preview.png").read_bytes()
        self.assertEqual(installed_preview, preview)
        dist_pkg = self.repo / "dist" / "sunny-base-theme.novaplugin"
        zfiles, _, zerrs = novaplugin.read_zip(dist_pkg)
        self.assertEqual(zerrs, [])
        self.assertEqual(zfiles["preview.png"], preview)

        first_zip_bytes = dist_pkg.read_bytes()
        rc = build_registry.run_build_mode(
            self.repo / "plugins",
            self.repo / "dist",
            self.repo / "registry.json",
            self.repo / "external.json",
            self.syllables,
            None,
            do_seal=False,
            updated_at_arg="2026-12-23T00:00:00Z",
            limits_path=self.repo / build_registry.LIMITS_FILE,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(dist_pkg.read_bytes(), first_zip_bytes)

        reg = json.loads((self.repo / "registry.json").read_text(encoding="utf-8"))
        self.assertEqual(len(reg["plugins"]), 1)
        rec = reg["plugins"][0]
        self.assertEqual(rec["id"], "sunny-base-theme")
        self.assertEqual(rec["type"], "theme")
        self.assertEqual(rec["min_nova_version"], "1.0.6.3")
        self.assertNotIn("compat", rec)
        self.assertEqual(rec["sha256"], sha256_hex(first_zip_bytes))
        self.assertEqual(rec["size"], len(first_zip_bytes))

    def test_static_skin_windows_crlf_and_wrapped_zip_roundtrip(self):
        files = self._make_static_skin_files(crlf=True)
        meta = {
            "id": "dragon-skin",
            "type": "theme",
            "name": "龙娘皮肤",
            "version": "1.0.2",
            "author": "Studio Author",
            "license": "CC-BY-NC-4.0",
            "min_nova": "1.0.6.3",
            "appearance": "light",
            "description": "含九宫格框体、四边装饰与预览图的静态皮肤主题",
            "homepage": "https://github.com/example/dragon-skin",
        }
        # 模拟 Windows CRLF manifest + 外层包一层目录的 zip
        manifest_text = build_manifest(meta, files, newline="\r\n")
        pkg = write_zip_package(self.tmp / "dragon.novaplugin", manifest_text, files, prefix="dragon-skin/")

        ok, lines, info = ingest_submission.ingest("https://example.com/dragon.novaplugin", False, str(pkg), self.repo, issue_author_id=123)
        self.assertTrue(ok, "\n".join(lines))
        self.assertEqual(self._run_check(), 0)

        pdir = self.repo / "plugins" / "dragon-skin"
        # manifest.yaml 落盘为干净 LF，其余文件保持逐字节原样以维持 SHA-256
        self.assertNotIn(b"\r", (pdir / "manifest.yaml").read_bytes())
        for name, expected in files.items():
            self.assertEqual((pdir / name).read_bytes(), expected, f"文件 {name} 落盘字节变化")

        zfiles, ztext, zerrs = novaplugin.read_zip(self.repo / "dist" / "dragon-skin.novaplugin")
        self.assertEqual(zerrs, [])
        self.assertNotIn("\r", ztext)
        self.assertEqual(zfiles, files)

        # registry.json 的 compat 与 readme 版本提示（去掉了 BOM 与 CR）
        reg = json.loads((self.repo / "registry.json").read_text(encoding="utf-8"))
        rec = reg["plugins"][0]
        self.assertEqual(
            rec.get("compat"),
            {"requires": ["theme:skin-v1"], "macos": "1.0.6.3-beta.6", "windows": "1.0.6.3-beta.8"},
        )
        readme = rec["readme"]
        self.assertFalse(readme.startswith("\ufeff"))
        self.assertNotIn("\r", readme)
        self.assertIn("macOS 从 1.0.6.3-beta.6 起，Windows 从 1.0.6.3-beta.8 起", readme)
        self.assertIn("含九宫格框体与多层静态装饰", readme)

    def test_update_static_skin_prerelease_to_release_cleans_removed_pngs(self):
        # v1.0.0-beta.1 带 deco_right.png
        files_v1 = self._make_static_skin_files()
        meta_v1 = {
            "id": "dragon-skin",
            "type": "theme",
            "name": "龙娘皮肤",
            "version": "1.0.0-beta.1",
            "author": "Studio Author",
            "license": "MIT",
            "min_nova": "1.0.6.3",
            "description": "测试版静态皮肤",
        }
        pkg_v1 = write_zip_package(self.tmp / "v1.novaplugin", build_manifest(meta_v1, files_v1), files_v1)
        ok, lines, _ = ingest_submission.ingest("https://example.com/v1.novaplugin", False, str(pkg_v1), self.repo, issue_author_id=123)
        self.assertTrue(ok, "\n".join(lines))

        # v1.0.0 移除 deco_right.png，新增 deco_badge.png
        files_v2 = self._make_static_skin_files()
        del files_v2["deco_right.png"]
        files_v2["deco_badge.png"] = make_png(96, 96, b"badge-v2")
        files_v2["preview.png"] = make_png(900, 450, b"preview-v2")
        files_v2["skin.yaml"] = STATIC_SKIN_YAML.replace("deco_right.png", "deco_badge.png").encode("utf-8")
        meta_v2 = dict(meta_v1, version="1.0.0", description="正式版静态皮肤")
        pkg_v2 = write_zip_package(self.tmp / "v2.novaplugin", build_manifest(meta_v2, files_v2), files_v2)

        ok, lines, info = ingest_submission.ingest("https://example.com/v2.novaplugin", False, str(pkg_v2), self.repo, issue_author_id=123)
        self.assertTrue(ok, "\n".join(lines))
        self.assertEqual(info.get("update_of"), "1.0.0-beta.1")
        self.assertEqual(self._run_check(), 0)

        pdir = self.repo / "plugins" / "dragon-skin"
        self.assertFalse((pdir / "deco_right.png").exists(), "升级后旧装饰图未被清理")
        self.assertEqual((pdir / "deco_badge.png").read_bytes(), files_v2["deco_badge.png"])
        zfiles, _, _ = novaplugin.read_zip(self.repo / "dist" / "dragon-skin.novaplugin")
        self.assertNotIn("deco_right.png", zfiles)
        self.assertEqual(zfiles["deco_badge.png"], files_v2["deco_badge.png"])

        # 同版本、降级到测试版、等价补零版本（1.0 == 1.0.0）都必须被拒绝
        for bad_ver in ("1.0.0", "1.0.0-beta.2", "1.0"):
            meta_bad = dict(meta_v2, version=bad_ver)
            pkg_bad = write_zip_package(self.tmp / f"bad-{bad_ver}.novaplugin", build_manifest(meta_bad, files_v2), files_v2)
            ok, lines, _ = ingest_submission.ingest("https://example.com/bad.novaplugin", True, str(pkg_bad), self.repo)
            self.assertFalse(ok, f"版本 {bad_ver} 不应高于已上架 1.0.0：\n" + "\n".join(lines))
            self.assertIn("必须更高", "\n".join(lines))

    def test_check_mode_detects_stale_dist_png_or_skin_drift(self):
        files = self._make_static_skin_files()
        meta = {
            "id": "drift-skin",
            "type": "theme",
            "name": "漂移检测皮肤",
            "version": "1.0.0",
            "author": "Studio Author",
            "license": "MIT",
            "min_nova": "1.0.6.3",
            "description": "检测 dist 与 plugins 目录漂移",
        }
        pkg = write_zip_package(self.tmp / "drift.novaplugin", build_manifest(meta, files), files)
        ok, lines, _ = ingest_submission.ingest("https://example.com/drift.novaplugin", False, str(pkg), self.repo, issue_author_id=123)
        self.assertTrue(ok, "\n".join(lines))
        self.assertEqual(self._run_check(), 0)

        # 仅修改 plugins/drift-skin/preview.png 并重新 seal manifest.yaml，不重建 dist/
        pdir = self.repo / "plugins" / "drift-skin"
        (pdir / "preview.png").write_bytes(make_png(800, 400, b"preview-mutated"))
        novaplugin.seal(pdir)
        self.assertEqual(self._run_check(), 1, "修改 PNG 并 seal 后未重建 dist，--check 必须失败")

        # 重新构建后恢复通过
        rc = build_registry.run_build_mode(
            self.repo / "plugins",
            self.repo / "dist",
            self.repo / "registry.json",
            self.repo / "external.json",
            self.syllables,
            None,
            do_seal=False,
            updated_at_arg="",
            limits_path=self.repo / build_registry.LIMITS_FILE,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self._run_check(), 0)

    def test_rejection_cases_for_skin_preview_and_market_rules(self):
        base_meta = {
            "id": "bad-skin",
            "type": "theme",
            "name": "错误样例",
            "version": "1.0.0",
            "author": "Tester",
            "license": "MIT",
            "min_nova": "1.0.6.3",
            "description": "用于检验错误拦截",
        }

        def submit(meta_override=None, files_fn=None, override_hashes=None):
            meta = dict(base_meta)
            if meta_override:
                meta.update(meta_override)
            files = self._make_static_skin_files()
            if files_fn:
                files_fn(files)
            pkg = write_zip_package(
                self.tmp / "case.novaplugin",
                build_manifest(meta, files, override_hashes=override_hashes),
                files,
            )
            return ingest_submission.ingest("https://example.com/case.novaplugin", True, str(pkg), self.repo)

        # 1. 缺少 README.md
        ok, lines, _ = submit(files_fn=lambda f: f.pop("README.md"))
        self.assertFalse(ok)
        self.assertIn("README.md", "\n".join(lines))

        # 2. description 为空
        ok, lines, _ = submit(meta_override={"description": ""})
        self.assertFalse(ok)
        self.assertIn("description", "\n".join(lines))

        # 3. 损坏的 preview.png
        ok, lines, _ = submit(files_fn=lambda f: f.__setitem__("preview.png", b"not-a-png"))
        self.assertFalse(ok)
        self.assertIn("preview.png 不是合法的 PNG 图片", "\n".join(lines))

        # 4. 超像素 preview.png (> 2,097,152)
        ok, lines, _ = submit(files_fn=lambda f: f.__setitem__("preview.png", make_png(2000, 1500, b"big")))
        self.assertFalse(ok)
        self.assertIn("preview.png 总像素超出限制", "\n".join(lines))

        # 5. 未被 skin.yaml 引用的孤立 PNG
        ok, lines, _ = submit(files_fn=lambda f: f.__setitem__("orphan.png", make_png(32, 32, b"orphan")))
        self.assertFalse(ok)
        self.assertIn("orphan.png 未被 skin.yaml 引用", "\n".join(lines))

        # 6. skin.yaml 引用的 PNG 缺失
        ok, lines, _ = submit(files_fn=lambda f: f.pop("deco_top.png"))
        self.assertFalse(ok)
        self.assertIn("skin.yaml 引用的图片不在插件里：deco_top.png", "\n".join(lines))

        # 7. slice 超出框体尺寸
        ok, lines, _ = submit(files_fn=lambda f: f.__setitem__(
            "skin.yaml", STATIC_SKIN_YAML.replace("slice: [24, 24, 24, 24]", "slice: [64, 24, 64, 24]").encode("utf-8")
        ))
        self.assertFalse(ok)
        self.assertIn("slice 超出框体图片尺寸", "\n".join(lines))

        # 8. decorations 超过 16 层
        many_decos = "\n".join(
            f"  - {{image: deco_left.png, side: left, mode: center, x: {i}}}" for i in range(17)
        )
        ok, lines, _ = submit(files_fn=lambda f: f.__setitem__(
            "skin.yaml",
            ("version: 1\nframe: frame.png\nslice: [16, 16, 16, 16]\ndecorations:\n" + many_decos + "\n").encode("utf-8"),
        ) or [f.pop(k) for k in ("deco_top.png", "deco_bottom.png", "deco_right.png")])
        self.assertFalse(ok)
        self.assertIn("decorations 不能超过 16 层", "\n".join(lines))

        # 9. 无效的 avoid 字段值
        ok, lines, _ = submit(files_fn=lambda f: f.__setitem__(
            "skin.yaml", STATIC_SKIN_YAML.replace("avoid: left", "avoid: middle").encode("utf-8")
        ))
        self.assertFalse(ok)
        self.assertIn("avoid 无效", "\n".join(lines))

        # 10. Windows 保留文件名 aux.png
        def rename_to_aux(f):
            f["aux.png"] = f.pop("deco_left.png")
            f["skin.yaml"] = STATIC_SKIN_YAML.replace("deco_left.png", "aux.png").encode("utf-8")
        ok, lines, _ = submit(files_fn=rename_to_aux)
        self.assertFalse(ok)
        self.assertIn("Windows 保留设备名", "\n".join(lines))

        # 11. SHA-256 篡改
        ok, lines, _ = submit(override_hashes={"preview.png": "0" * 64})
        self.assertFalse(ok)
        self.assertIn("preview.png 的 SHA-256 和 manifest 不符", "\n".join(lines))

        # 12. min_nova 高于当前 NOVA_VERSION
        ok, lines, _ = submit(meta_override={"min_nova": "1.0.7"})
        self.assertFalse(ok)
        self.assertIn("要 Nova 1.0.7 以上", "\n".join(lines))

        # 13. 路径穿越 id 不得读取仓库外部或通过校验
        ok, lines, _ = submit(meta_override={"id": "../../escape"})
        self.assertFalse(ok)
        self.assertIn("id 只能用小写字母", "\n".join(lines))

        # 14. 未发布能力 capture_keys 必须在 dry-run 即被拦截
        hook_files = {
            "hook.lua": b"return { on_key = function(ctx, key) return nil end }\n",
            "README.md": b"# preview hook\n",
        }
        hook_meta = {
            "id": "preview-cap-hook",
            "type": "hook",
            "name": "预览能力钩子",
            "version": "1.0.0",
            "author": "Tester",
            "license": "MIT",
            "min_nova": "1.0.6.3",
            "description": "测试未发布能力拦截",
            "hook_point": ["key"],
            "capabilities": ["navigation", "capture_keys"],
        }
        hook_pkg = write_zip_package(self.tmp / "cap.novaplugin", build_manifest(hook_meta, hook_files), hook_files)
        ok, lines, _ = ingest_submission.ingest("https://example.com/cap.novaplugin", True, str(hook_pkg), self.repo)
        self.assertFalse(ok)
        self.assertIn("capture_keys", "\n".join(lines))

        # 15. 未完成跨端实装验收的新特权 hook 必须在 dry-run 即按 publication contract 被拦截
        unreviewed_meta = dict(hook_meta, id="unreviewed-nav-hook", capabilities=["navigation"])
        unreviewed_pkg = write_zip_package(
            self.tmp / "nav.novaplugin", build_manifest(unreviewed_meta, hook_files), hook_files
        )
        ok, lines, _ = ingest_submission.ingest("https://example.com/nav.novaplugin", True, str(unreviewed_pkg), self.repo)
        self.assertFalse(ok)
        self.assertIn("尚未完成跨端实装验收", "\n".join(lines))

    def test_cli_end_to_end_ingest_and_check(self):
        files = self._make_static_skin_files()
        meta = {
            "id": "cli-skin",
            "type": "theme",
            "name": "命令行端到端皮肤",
            "version": "1.0.0",
            "author": "Studio Author",
            "license": "MIT",
            "min_nova": "1.0.6.3",
            "description": "CLI 端到端收录与复核测试",
        }
        pkg = write_zip_package(self.tmp / "cli-skin.novaplugin", build_manifest(meta, files), files)
        report = self.tmp / "report.md"
        meta_out = self.tmp / "meta.json"

        r1 = subprocess.run(
            [
                sys.executable,
                str(SCRIPT_DIR / "ingest_submission.py"),
                "https://example.com/cli-skin.novaplugin",
                "--issue-author-id", "123",
                "--file",
                str(pkg),
                "--root",
                str(self.repo),
                "--report",
                str(report),
                "--meta",
                str(meta_out),
            ],
            capture_output=True,
            text=True,
        )
        self.assertEqual(r1.returncode, 0, r1.stdout + r1.stderr)
        self.assertIn("cli-skin", report.read_text(encoding="utf-8"))
        saved_meta = json.loads(meta_out.read_text(encoding="utf-8"))
        self.assertEqual(saved_meta["id"], "cli-skin")
        self.assertEqual(saved_meta["type"], "theme")
        self.assertEqual(saved_meta["version"], "1.0.0")

        r2 = subprocess.run(
            [
                sys.executable,
                str(SCRIPT_DIR / "build_registry.py"),
                "--check",
                "--root",
                str(self.repo),
            ],
            capture_output=True,
            text=True,
        )
        self.assertEqual(r2.returncode, 0, r2.stdout + r2.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
