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


if __name__ == "__main__":
    unittest.main()
