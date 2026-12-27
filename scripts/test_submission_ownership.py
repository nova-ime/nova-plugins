#!/usr/bin/env python3
"""自动投稿权限与 PR 报告回归。只使用临时仓库和本地静态测试包。"""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from ingest_submission import ROOT, ingest, load_maintainers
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
