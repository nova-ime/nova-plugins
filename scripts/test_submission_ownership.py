#!/usr/bin/env python3
"""自动投稿权限与 PR 报告回归。只使用临时仓库和本地静态测试包。"""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import urllib.request
import zipfile

import novaplugin
from ingest_submission import (
    ROOT,
    _SafeHTTPSRedirectHandler,
    ingest,
    load_maintainers,
    validate_download_url,
)
from submission_report import DIFF_LIMIT, review
from test_theme_submission import build_manifest, write_zip_package

URL = "https://example.org/sample.novaplugin"


class MarketPolicy(unittest.TestCase):
    def test_registration_and_separate_transfers(self):
        # 手工 PR 不检查提交人，新增插件可登记 []。已有权限变更和插件更新分开审核。
        owners = load_maintainers(ROOT)
        current = json.loads((ROOT / "registry.json").read_text(encoding="utf-8"))
        self.assertEqual(set(owners), {p["id"] for p in current["plugins"]})
        base = os.environ.get("NOVA_BASE_SHA")
        if not base:
            return
        self.assertRegex(base, r"^[0-9a-f]{40}$")
        self.assertNotEqual(int(base, 16), 0, "NOVA_BASE_SHA 不得为全零")
        files = subprocess.check_output(["git", "ls-tree", "--name-only", base, "maintainers.json"], cwd=ROOT)
        if not files:  # 首次引入登记表
            return
        previous = json.loads(subprocess.check_output(["git", "show", base + ":maintainers.json"], cwd=ROOT))
        if any(owners.get(pid) != ids for pid, ids in previous.items()):
            subprocess.run(["git", "diff", "--exit-code", "--quiet", base, "--",
                            "plugins", "dist", "external.json", "registry.json"], cwd=ROOT, check=True)

    def test_issue_identity_and_workflow_gate(self):
        workflow = (ROOT / ".github/workflows/ingest-submission.yml").read_text(encoding="utf-8")
        self.assertIn("ISSUE_AUTHOR_ID: ${{ github.event.issue.user.id }}", workflow)
        self.assertIn('--issue-author-id="$ISSUE_AUTHOR_ID"', workflow)
        self.assertIn('-- "$URL"', workflow)
        self.assertNotIn("github.actor", workflow)
        gate = workflow.index("if: steps.ingest.outputs.ok == 'true'")
        for command in ("git push", "gh pr create", "gh pr edit"):
            self.assertLess(gate, workflow.index(command))
        self.assertLess(workflow.index("scripts/submission_report.py"), workflow.index("git push"))
        self.assertIn('gh pr edit "$branch" --title', workflow)

    def test_validate_workflow_uses_read_only_permissions(self):
        validate_wf = (ROOT / ".github/workflows/validate.yml").read_text(encoding="utf-8")
        self.assertRegex(validate_wf, r"(?m)^permissions:\s*\n\s+contents:\s*read\b")


class Submission(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "repo"
        (self.root / "plugins").mkdir(parents=True)
        self.owners = self.root / "maintainers.json"
        self.owners.write_text("{}\n", encoding="utf-8")
        self.pkg = Path(tmp.name) / "submitted.zip"
        self.make()

    def make(self, version="1.0", *, pid="example", model=False, code=b"return {}\n", extra=None, **fields):
        meta = dict(id=pid, type="model" if model else "hook", version=version, name="Example",
                    author="Original Author", license="MIT", description="sample")
        files = {"README.md": b"hello\n"}
        if model:
            files["model.gguf"] = b"GGUFtest"
        else:
            files["hook.lua"] = code
            meta["hook_point"] = ["key"]
        meta.update(fields)
        files.update(extra or {})
        write_zip_package(self.pkg, build_manifest(meta, files), files)

    def snapshot(self):
        return {p.relative_to(self.root): p.read_bytes() for p in self.root.rglob("*") if p.is_file()}

    def submit(self, uid=123, *, dry=False, reject=None, url=URL):
        if reject or dry:
            before = self.snapshot()
        ok, lines, meta = ingest(url, dry, str(self.pkg), self.root, issue_author_id=uid)
        report = "\n".join(lines)
        self.assertEqual(ok, not reject, report)
        if reject or dry:
            self.assertEqual(self.snapshot(), before, "拒绝或试运行不得改动仓库")
        if reject:
            self.assertIn(reject, report)
        return report, meta

    def test_registration_rename_and_co_maintainer(self):
        report, _ = self.submit(None, dry=True)
        self.assertIn("未核验投稿权限", report)
        self.submit("123", dry=True)
        report, meta = self.submit("123")
        self.assertIn("首次登记", report)
        self.assertEqual(meta["issue_author_id"], 123)
        self.assertEqual(load_maintainers(self.root), {"example": [123]})
        self.make("2.0", author="Completely different display name")
        with patch.dict(os.environ, {"ISSUE_AUTHOR": "renamed"}):
            report, _ = self.submit()
        self.assertIn("已授权更新", report)
        self.owners.write_text('{"example":[123,456]}', encoding="utf-8")
        self.make("3.0")
        self.submit(456)
        self.assertEqual(self.owners.read_text(), '{"example":[123,456]}')
        self.submit(456, reject="必须更高")

    def test_spoof_and_unassigned_updates_never_write(self):
        self.submit()
        self.make("999", author="Original Author")
        for dry in (False, True):
            report, _ = self.submit(456, dry=dry, reject="不是 example 的登记维护者")
            self.assertIn("手工 PR", report)
        self.owners.write_text('{"example":[]}')
        self.submit(reject="官方维护")
        self.owners.write_text('{}')
        self.submit(reject="未登记维护者")
        (self.root / "plugins/example/manifest.yaml").unlink()
        self.submit(reject="不能作为新插件登记")

    def test_bad_identity_or_registration_fails_closed(self):
        for uid in (None, True, 0, -1, 1.5, 2**63, "", "01", "2e3", " 123", "123\n", "login"):
            with self.subTest(uid=uid):
                self.submit(uid, reject="数字 ID")
        self.owners.unlink()
        self.submit(reject="权限校验未通过")
        for raw in ("{", "[]", '{"example":[123],"example":[]}', '{"bad/name":[]}',
                    '{"id":123}', '{"id":[null]}', '{"id":["123"]}', '{"id":[true]}',
                    '{"id":[-1]}', '{"id":[0]}', '{"id":[123,123]}', '{"example":[123]}'):
            with self.subTest(raw=raw):
                self.owners.write_text(raw, encoding="utf-8")
                self.submit(reject="权限校验未通过")

    def test_failed_build_changes_nothing(self):
        self.submit()
        with patch("ingest_submission.subprocess.run", return_value=subprocess.CompletedProcess([], 1, "", "")):
            self.make("2.0", code=b"return {new=true}\n")
            self.submit(reject="重建 registry.json 失败")
            self.make(pid="new")
            self.submit(reject="重建 registry.json 失败")
            self.make(pid="language", model=True)
            self.submit(reject="重建 registry.json 失败")

    def git(self, *args):
        subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.org",
                        "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
                       cwd=self.root, check=True)

    def baseline(self):
        self.git("init", "-q")
        self.git("add", ".")
        self.git("commit", "-qm", "baseline")

    def test_external_uses_same_permissions_and_metadata_only(self):
        self.submit()  # 市场构建至少需要一个仓库内插件
        with patch("ingest_submission.download", side_effect=AssertionError("不得下载旧模型")):
            self.make(pid="language", model=True)
            self.submit(789)
            self.assertEqual(load_maintainers(self.root)["language"], [789])
            self.baseline()
            self.make("2.0", pid="language", model=True)
            self.submit(123, reject="不是 language 的登记维护者")
            self.submit(789, url="https://example.org/v2.zip")
            self.git("add", ".")
            report = review(self.root, "language")
        self.assertIn("external.json", report)
        self.assertIn(URL, report)
        self.assertIn("https://example.org/v2.zip", report)
        self.assertNotIn("model.gguf", report)
        self.assertFalse((self.root / "plugins/language").exists())

    def test_staged_diff_and_untrusted_markdown(self):
        self.make(extra={"old.txt": b"old\n", "asset.dat": b"\0secret"})
        self.submit()
        self.baseline()
        code = b"return {new=true}\n-- </details>\n-- ```\n-- ~~~\n"
        self.make("2.0", name="Test` <details>", capabilities=["clear_composition"],
                  hook_point=["filter"], code=code, extra={"new.txt": b"two\nlines\n", "asset.dat": b"\0new"})
        result, _ = self.submit()
        self.assertNotIn("Test` <details>", result)
        self.git("add", ".")
        (self.root / "plugins/example/hook.lua").write_bytes(b"unstaged\n")
        report = review(self.root, "example")
        for part in ("修改 `plugins/example/hook.lua`", "新增 `plugins/example/new.txt`：+2 / -0",
                     "删除 `plugins/example/old.txt`：+0 / -1", "原 7 字节，现 4 字节",
                     "capabilities 变化", "hook_point 变化", "clear_composition",
                     "-return {}", "+return {new=true}", "    +-- </details>", "@@ -1", "`1.0`", "`2.0`"):
            self.assertIn(part, report)
        self.assertNotIn("unstaged", report)
        self.assertNotIn("secret", report)
        self.assertEqual(len(re.findall(r"^</details>", report, re.M)), 1)
        self.assertEqual(len(re.findall(r"SHA-256：`[a-f0-9]{64}`", report)), 2)

    def test_new_hook_diff_is_bounded_and_closed(self):
        self.submit()
        self.baseline()
        self.make(pid="another", code=("return {}\n-- " + "汉字" * 5000).encode())
        self.submit(987)
        self.git("add", ".")
        report = review(self.root, "another")
        self.assertIn("首次上架", report)
        self.assertIn("maintainers.json", report)
        self.assertIn("</details>", report)
        self.assertIn("Files changed", report)
        self.assertLessEqual(len(report.encode()), DIFF_LIMIT)

    def test_download_blocks_downgrade_redirects_and_ssrf(self):
        for bad_url in (
            "http://example.org/a.novaplugin",
            "file:///etc/passwd",
            "https://user:pass@example.org/a.novaplugin",
            "https://example.org/a b.novaplugin",
            "https://127.0.0.1/a.novaplugin",
            "https://10.0.0.1/a.novaplugin",
            "https://169.254.169.254/latest/meta-data",
            "https://168.63.129.16/machine",
            "https://[::1]/a.novaplugin",
            "https://[::ffff:127.0.0.1]/a.novaplugin",
        ):
            with self.subTest(bad_url=bad_url):
                with self.assertRaises(ValueError):
                    validate_download_url(bad_url)

        fake_public = [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 443))]
        fake_private = [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("169.254.169.254", 443))]
        with patch("ingest_submission.socket.getaddrinfo", return_value=fake_public):
            validate_download_url("https://example.org/ok.novaplugin")
        with patch("ingest_submission.socket.getaddrinfo", return_value=fake_private):
            with self.assertRaises(ValueError):
                validate_download_url("https://rebind.example.org/evil.novaplugin")

        handler = _SafeHTTPSRedirectHandler()
        req = urllib.request.Request("https://example.org/start.novaplugin")
        for target in ("http://example.org/downgrade.novaplugin", "https://127.0.0.1/local.novaplugin", "ftp://example.org/x"):
            with self.subTest(target=target):
                with self.assertRaises(ValueError):
                    handler.redirect_request(req, None, 302, "Found", {}, target)

        with patch("ingest_submission.socket.getaddrinfo", return_value=fake_public):
            capped = _SafeHTTPSRedirectHandler(max_redirects=1)
            capped.redirect_request(req, None, 302, "Found", {}, "https://example.org/hop1.novaplugin")
            with self.assertRaisesRegex(ValueError, "重定向次数"):
                capped.redirect_request(req, None, 302, "Found", {}, "https://example.org/hop2.novaplugin")

    def test_zip_bomb_and_duplicate_entries_rejected(self):
        # 重复文件名不得静默覆盖
        dup_zip = self.pkg.parent / "dup.novaplugin"
        with zipfile.ZipFile(dup_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("manifest.yaml", "id: dup\ntype: hook\n")
            zf.writestr("hook.lua", b"return {}\n")
            zf.writestr("hook.lua", b"return {evil=true}\n")
        _, _, errs = novaplugin.read_zip(dup_zip)
        self.assertTrue(any("重复文件" in e for e in errs), errs)

        # 超大解压炸弹（极小压缩包解压后超限）必须被流式拦截
        bomb_zip = self.pkg.parent / "bomb.novaplugin"
        with zipfile.ZipFile(bomb_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("manifest.yaml", "id: bomb\ntype: hook\n")
            zf.writestr("hook.lua", b"0" * (2 * 1024 * 1024))
        with patch.object(novaplugin, "MAX_ZIP_UNCOMPRESSED", 256 * 1024):
            _, _, errs = novaplugin.read_zip(bomb_zip)
        self.assertTrue(any("解压后总大小超过安全上限" in e for e in errs), errs)

    def test_reserved_builtin_ids_and_type_switch_blocked(self):
        for reserved in ("zrm", "aux-zrm", "nova", "nova-custom-2"):
            with self.subTest(reserved=reserved):
                self.make(pid=reserved)
                self.submit(123, reject="保留 ID")

        # 已上架 dict 插件不得通过自动更新切换为 hook 插件
        meta_dict = dict(id="mydict", type="dict", version="1.0", name="MyDict",
                         author="Original", license="MIT", description="dict sample")
        files_dict = {"README.md": b"hi\n", "words.tsv": "你好\tni hao\t10\n".encode("utf-8")}
        write_zip_package(self.pkg, build_manifest(meta_dict, files_dict), files_dict)
        self.submit(123)
        self.make("2.0", pid="mydict")  # type=hook
        self.submit(123, reject="不能通过自动更新改为 hook")

    def test_nul_byte_and_bidi_bypass_and_yaml_diffs(self):
        # 校验器直接拒绝含 NUL 字节的 hook.lua
        self.make(pid="nulcheck", code=b"-- \x00hidden\nreturn {}\n")
        self.submit(123, reject="NUL 字节")

        # 即使暂存区含 NUL 字节或 Unicode Bidi 字符，submission_report 也不得被隐藏为 Binary files differ
        self.make(pid="reportsec", extra={"extra.schema.yaml": b"schema: v1\n"})
        self.submit(123)
        self.baseline()
        self.make("2.0", pid="reportsec", priority="-50", license="GPL-3.0",
                  code=b"return {ok=true}\n-- \xe2\x80\xaefake\n",
                  extra={"extra.schema.yaml": b"schema: v2\n"})
        self.submit(123)
        # 手工在暂存区注入 NUL 模拟极端绕过，确认报告强制文本 diff 并输出安全提示
        hook_path = self.root / "plugins/reportsec/hook.lua"
        hook_path.write_bytes(b"return {ok=true}\n-- \x00nul \xe2\x80\xaebidi\n")
        self.git("add", ".")
        report = review(self.root, "reportsec")
        self.assertIn("安全提示", report)
        self.assertIn("\\x00", report)
        self.assertIn("\\u202e", report)
        self.assertNotIn("\u202e", report)
        self.assertNotIn("Binary files", report)
        self.assertIn("priority 变化", report)
        self.assertIn("license 变化", report)
        self.assertIn("plugins/reportsec/extra.schema.yaml", report)
        self.assertIn("+schema: v2", report)
        self.assertEqual(len(re.findall(r"^</details>", report, re.M)), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
