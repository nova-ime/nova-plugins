"""Market CI, no host builds or network required."""
import json
import hashlib
import os
from pathlib import Path
import re
import subprocess
import unittest

import novaplugin as np
from plugin_compat import DESKTOP_HOOKS, VERSIONS, check_target, contract

ROOT = Path(__file__).resolve().parents[1]
BASE = "9153045b15bcd40e9855fc0cbbc08c3123589d2f"


def registry(ref=None):
    data = (subprocess.check_output(["git", "-C", ROOT, "show", ref + ":registry.json"])
            if ref else (ROOT / "registry.json").read_bytes())
    return {p["id"]: p for p in json.loads(data)["plugins"]}


class Compatibility(unittest.TestCase):
    def test_offline_phonoshape(self):
        folder = ROOT / "examples/smart-phonoshape"
        files, manifest, errors = np.read_folder(folder)
        self.assertFalse(errors)
        meta, errors, warnings = np.check(files, manifest, folder_name=folder.name)
        self.assertFalse(errors + warnings)
        self.assertNotIn(meta["id"], registry())
        with self.assertRaisesRegex(ValueError, "不可上架"):
            contract(meta)
        for extra in ({"hook.lua": b"return {}"}, {"phonoshape.tsv": b"custom"}):
            _, errors, _ = np.check({**files, **extra}, manifest)
            self.assertIn("智能音形声明不符合 V1 规范", errors)

    def test_engine_validation(self):
        for pid, payload in (("engine-phonoshape", b"engine\tphonoshape\n"),
                             ("engine-classic", b"engine\tclassic\n")):
            with self.subTest(pid=pid):
                digest = hashlib.sha256(payload).hexdigest()
                manifest = (
                    f"id: {pid}\ntype: engine\nname: 测试 {pid}\nversion: 1.0.0\n"
                    f"author: Nova\nlicense: GPL-3.0\nfiles:\n  engine.tsv: {digest}\n"
                )
                files = {"engine.tsv": payload}
                meta, errors, warnings = np.check(files, manifest, folder_name=pid)
                self.assertFalse(errors + warnings)
                self.assertNotIn(pid, registry())
                self.assertEqual(contract(meta, for_market=False), {})
                with self.assertRaisesRegex(ValueError, "不可上架"):
                    contract(meta)
                for bad_extra in ({"hook.lua": b"return {}"}, {"engine.tsv": b"engine\tcustom\n"}):
                    _, errs, _ = np.check({**files, **bad_extra}, manifest, folder_name=pid)
                    self.assertIn("输入引擎声明不符合 V1 规范", errs)
                bad_manifest = manifest + "settings:\n  k: {type: bool, label: x, default: true}\n"
                _, errs, _ = np.check(files, bad_manifest, folder_name=pid)
                self.assertIn("输入引擎声明不符合 V1 规范", errs)

        bad_payload = b"engine\tphonoshape\n"
        bad_digest = hashlib.sha256(bad_payload).hexdigest()
        bad_id_manifest = (
            "id: engine-custom\ntype: engine\nname: 非法引擎\nversion: 1.0.0\n"
            f"author: Nova\nlicense: GPL-3.0\nfiles:\n  engine.tsv: {bad_digest}\n"
        )
        _, errs, _ = np.check({"engine.tsv": bad_payload}, bad_id_manifest, folder_name="engine-custom")
        self.assertIn("输入引擎声明不符合 V1 规范", errs)

        missing_manifest = (
            "id: engine-phonoshape\ntype: engine\nname: 缺文件\nversion: 1.0.0\n"
            "author: Nova\nlicense: GPL-3.0\nfiles: {}\n"
        )
        _, errs, _ = np.check({}, missing_manifest, folder_name="engine-phonoshape")
        self.assertIn("engine 插件要有 engine.tsv", errs)

    def test_capability_coverage(self):
        for feature in np.ALLOWED_CAPABILITIES:
            if feature in ("candidate_annotation", "navigation", "capture_keys", "candidate_column"):
                with self.assertRaisesRegex(ValueError, "尚无已发布宿主" if feature in ("capture_keys", "candidate_column") else "尚未完成跨端实装验收"):
                    contract({"type": "hook", "capabilities": [feature]})
                continue
            self.assertIn("compat", contract({"type": "hook", "capabilities": [feature]}))
        with self.assertRaises(ValueError):
            contract({"type": "hook", "capabilities": ["unknown"]})

    def test_reviewed_packages(self):
        from build_registry import reviewed_archive, validate_one_dir
        records = registry()
        for pid, (feature, version, digest) in DESKTOP_HOOKS.items():
            with self.subTest(pid=pid):
                m, files, text, errors, warnings = validate_one_dir(ROOT / "plugins" / pid, None, None)
                self.assertFalse(errors + warnings)
                entry = records[pid]
                self.assertEqual(entry["package"], f"dist/{pid}.novaplugin")
                self.assertEqual((entry["version"], entry["sha256"]), (version, digest))
                self.assertEqual(entry["compat"], {"requires": [feature],
                    "macos": "1.0.6.3-beta.10", "windows": "1.0.6.3-beta.10"})
                self.assertIn("1.0.6.3-beta.10", entry["readme"])
                archive = ROOT / entry["package"]
                data = reviewed_archive(pid, archive, text, files)
                self.assertEqual(hashlib.sha256(data).hexdigest(), digest)
                with self.assertRaisesRegex(ValueError, "SHA-256"):
                    reviewed_archive(pid, ROOT / "registry.json", text, files)
                with self.assertRaisesRegex(ValueError, "源码"):
                    reviewed_archive(pid, archive, text, {**files, "hook.lua": b"return {}"})
                for patch in ({"id": "untested"}, {"version": "9.0.0"}, {"min_nova": "1.0.6"},
                              {"capabilities": []}, {"capabilities": [feature, "capture_keys"]}):
                    with self.assertRaises(ValueError):
                        contract({**m, **patch})

    def test_beta10_runtime(self):
        for platform, versions in VERSIONS.items():
            self.assertIn("1.0.6.3-beta.10", versions)
            self.assertNotIn("1.0.6.3-beta.9", versions)
            for feature in ("navigation", "candidate_annotation"):
                manifest = {"type": "hook", "capabilities": [feature]}
                for version in versions:
                    self.assertEqual(not check_target(manifest, {}, platform, version),
                                     np.compare_versions(version, "1.0.6.3-beta.10") >= 0)
            with self.assertRaises(ValueError):
                check_target({"type": "hook", "capabilities": ["navigation", "capture_keys"]},
                             {}, platform, "1.0.6.3-beta.10")
            with self.assertRaisesRegex(ValueError, "尚无已发布宿主"):
                check_target({"type": "hook", "capabilities": ["candidate_column"]},
                             {}, platform, versions[-1])

    def test_release_boundaries(self):
        for platform, versions in VERSIONS.items():
            for version in versions:
                for manifest, first in [
                    ({"type": "hook", "capabilities": "toggle_mode, transform_text"}, 2),
                    ({"type": "theme", "files": {"skin.yaml": "digest"}}, 6 if platform == "macos" else 8),
                    ({"type": "font"}, 6 if platform == "macos" else 8),
                    ({"type": "voice"}, 14),
                ]:
                    with self.subTest(platform=platform, version=version, manifest=manifest):
                        errors = check_target(manifest, {}, platform, version)
                        supported = np.compare_versions(version, f"1.0.6.3-beta.{first}") >= 0
                        self.assertEqual(not errors, supported)
                self.assertFalse(check_target({"type": "theme"}, {}, platform, version))

    def test_legacy_api(self):
        def check(code):
            return check_target({"type": "hook"}, {"hook.lua": code}, "windows", "1.0.6.3-beta.8")
        self.assertTrue(check(b"nova.tree.map_text(ctx, convert)"))
        self.assertTrue(check(b"nova.opencc(cfg,text)"))
        self.assertFalse(check(b"-- nova.opencc(cfg,text)\nnova.set_output(ctx, cfg)"))

    def test_release_continuity(self):
        ref = os.environ.get("NOVA_BASE_SHA") or BASE
        if not re.fullmatch("[0-9a-f]{40}", ref) or not int(ref, 16):
            self.fail("NOVA_BASE_SHA must be a trusted base commit")
        current = registry()
        for pid, old in registry(ref).items():
            with self.subTest(plugin=pid):
                self.assertIn(pid, current, "保留旧包并使用 replaced_in_nova，不要直接下架")
                new = current[pid]
                self.assertEqual(new["type"], old["type"])
                if old["sha256"] != new["sha256"]:
                    self.assertGreater(np.compare_versions(new["version"], old["version"]), 0,
                                       "包内容变化必须递增版本")
                else:
                    self.assertEqual(old["version"], new["version"])

    def test_market_packages(self):
        for pid, entry in registry().items():
            if not entry.get("package"):
                continue
            with self.subTest(plugin=pid):
                files, text, errors = np.read_zip(ROOT / entry["package"])
                self.assertFalse(errors)
                manifest, errors = np.parse_manifest(text)
                self.assertFalse(errors)
                self.assertEqual(contract(manifest).get("compat"), entry.get("compat"))
                for key, field in (("id","id"), ("type","type"), ("version","version"), ("min_nova","min_nova_version")):
                    self.assertEqual(manifest.get(key, ""), entry[field])
                for platform in VERSIONS:
                    self.assertFalse(check_target(manifest, files, platform, VERSIONS[platform][-1]))

    def test_skin_v2_validation_and_market_hold(self):
        def fake_png(w, h):
            return b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR" + w.to_bytes(4, "big") + h.to_bytes(4, "big") + b"\x08\x06\x00\x00\x00"

        def check_theme_pkg(pid, files):
            manifest_lines = [
                f"id: {pid}",
                "type: theme",
                f"name: {pid}",
                "version: 1.0.0",
                "author: Nova",
                "license: MIT",
                "min_nova: 1.0.6.3",
                "files:",
            ]
            for name, blob in sorted(files.items()):
                manifest_lines.append(f"  {name}: {hashlib.sha256(blob).hexdigest()}")
            manifest = "\n".join(manifest_lines) + "\n"
            return np.check(files, manifest, folder_name=pid)

        theme_v2 = (
            b"version: 1\nname: \xe5\x9b\x9b\xe5\xbd\xa2\xe6\x80\x81\nappearance: dark\n"
            b"layout:\n  mode: input_box\n  candidate_direction: horizontal\n  item_gap: 6\n"
            b"style:\n  candidate_container: card\n  highlight: indicator\n  label_format: dot\n"
            b"  chip_border: 1.5\n  chip_fill: tint\n  card_border: 1\n"
            b"colors:\n  chip_border: '#4488cc'\n  card_border: '#555555'\n"
        )

        # 1. v2 skin (component-only, all 8 slots) passes offline check and is held from market.
        v2_files = {
            "theme.yaml": theme_v2,
            "preedit.png": fake_png(64, 32),
            "cands.png": fake_png(64, 64),
            "chip.png": fake_png(48, 32),
            "focus.png": fake_png(48, 32),
            "skin.yaml": (
                b"version: 2\n"
                b"preedit_skin: { image: preedit.png, slice: [4, 4, 4, 4], padding: [2, 1, 2, 1], opacity: 90 }\n"
                b"candidates_skin: { image: cands.png, slice: [6, 6, 6, 6] }\n"
                b"chip_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n"
                b"chip_blue_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n"
                b"chip_purple_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n"
                b"chip_orange_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n"
                b"chip_green_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n"
                b"chip_focus_skin: { image: focus.png, slice: [4, 4, 4, 4], opacity: 100 }\n"
            ),
        }
        meta, errors, warnings = check_theme_pkg("theme-skin-v2-ok", v2_files)
        self.assertFalse(errors + warnings)
        with self.assertRaisesRegex(ValueError, "theme:skin-v2.*不可上架"):
            contract(meta, files=v2_files)
        self.assertEqual(contract(meta, for_market=False, files=v2_files), {"compat": {"requires": ["theme:skin-v2"]}})
        self.assertTrue(check_target(meta, v2_files, "macos", "1.0.6.3-beta.14"))

        # 2. v1 regression pass remains unchanged.
        v1_files = {
            "theme.yaml": b"version: 1\nname: v1\n",
            "frame.png": fake_png(64, 48),
            "skin.yaml": b"version: 1\nwrap: panel\nframe: frame.png\nslice: [8, 8, 8, 8]\ndecorations: []\n",
        }
        meta_v1, errors, warnings = check_theme_pkg("theme-skin-v1-ok", v1_files)
        self.assertFalse(errors + warnings)
        self.assertEqual(contract(meta_v1, files=v1_files), {
            "compat": {"requires": ["theme:skin-v1"], "macos": "1.0.6.3-beta.6", "windows": "1.0.6.3-beta.8"}
        })
        self.assertFalse(check_target(meta_v1, v1_files, "macos", "1.0.6.3-beta.6"))
        self.assertFalse(check_target(meta_v1, v1_files, "windows", "1.0.6.3-beta.8"))

        # 3. v1 rejects component slots.
        v1_with_slot = {
            "theme.yaml": b"version: 1\nname: v1-slot\n",
            "frame.png": fake_png(64, 48),
            "skin.yaml": (
                b"version: 1\nframe: frame.png\nslice: [8, 8, 8, 8]\n"
                b"chip_skin: { image: frame.png, slice: [4, 4, 4, 4] }\n"
            ),
        }
        _, errors, _ = check_theme_pkg("theme-v1-slot", v1_with_slot)
        self.assertIn("skin.yaml 的部件皮肤槽位需要 version: 2", errors)

        # 4. v2 rejects unpaired frame/slice and empty v2 skin.
        v2_unpaired = {
            "theme.yaml": b"version: 1\nname: v2-unpaired\n",
            "frame.png": fake_png(64, 48),
            "chip.png": fake_png(32, 32),
            "skin.yaml": b"version: 2\nframe: frame.png\nchip_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n",
        }
        _, errors, _ = check_theme_pkg("theme-v2-unpaired", v2_unpaired)
        self.assertIn("skin.yaml 的 frame 与 slice 必须同时指定", errors)

        v2_slice_only = {
            "theme.yaml": b"version: 1\nname: v2-slice-only\n",
            "chip.png": fake_png(32, 32),
            "skin.yaml": b"version: 2\nslice: [4, 4, 4, 4]\nchip_skin: { image: chip.png, slice: [4, 4, 4, 4] }\n",
        }
        _, errors, _ = check_theme_pkg("theme-v2-slice-only", v2_slice_only)
        self.assertIn("skin.yaml 的 frame 与 slice 必须同时指定", errors)

        v2_empty = {
            "theme.yaml": b"version: 1\nname: v2-empty\n",
            "skin.yaml": b"version: 2\nwrap: panel\n",
        }
        _, errors, _ = check_theme_pkg("theme-v2-empty", v2_empty)
        self.assertIn("skin.yaml 的 version 2 至少需要 frame 或一个部件皮肤槽位", errors)

        # 5. v2 rejects out-of-bounds component slice, invalid padding/opacity, unknown slot key, and unused PNG.
        v2_oob = {
            "theme.yaml": b"version: 1\nname: v2-oob\n",
            "focus.png": fake_png(32, 32),
            "unused.png": fake_png(16, 16),
            "skin.yaml": (
                b"version: 2\n"
                b"chip_focus_skin: { image: focus.png, slice: [20, 4, 20, 4], padding: [300, 0, 0, 0], opacity: 101, extra: 1 }\n"
            ),
        }
        _, errors, _ = check_theme_pkg("theme-v2-oob", v2_oob)
        self.assertIn("skin.yaml 的 chip_focus_skin 的 slice 超出图片尺寸", errors)
        self.assertIn("skin.yaml 的 chip_focus_skin 的 padding 应为 4 个 0 到 256 的整数", errors)
        self.assertIn("skin.yaml 的 chip_focus_skin 的 opacity 应为 0 到 100 的整数", errors)
        self.assertIn("skin.yaml 的 chip_focus_skin 含有未知字段：extra", errors)
        self.assertIn("unused.png 未被 skin.yaml 引用", errors)

        # 6. Deduplicated PNG budget: a 2000x2000 PNG reused across frame and slots is counted once (<= 4,194,304 px).
        v2_shared = {
            "theme.yaml": b"version: 1\nname: v2-shared\n",
            "shared.png": fake_png(2000, 2000),
            "skin.yaml": (
                b"version: 2\nframe: shared.png\nslice: [10, 10, 10, 10]\n"
                b"preedit_skin: { image: shared.png, slice: [8, 8, 8, 8] }\n"
                b"chip_skin: { image: shared.png, slice: [8, 8, 8, 8] }\n"
            ),
        }
        _, errors, warnings = check_theme_pkg("theme-v2-shared", v2_shared)
        self.assertFalse(errors + warnings)


if __name__ == "__main__":
    unittest.main()
