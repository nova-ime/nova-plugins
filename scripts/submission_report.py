"""从 main 检出点和 Git 暂存区生成投稿审核报告，不执行插件或外部 diff。"""
import json
from pathlib import Path
import subprocess
import sys

import novaplugin

DIFF_LIMIT = 16 * 1024
TRUNCATED = "\n\n差异已截断，完整内容请查看 **Files changed**。"


def inline(value):
    """不让包内文本结束行内代码、插入换行或改变书写方向。"""
    text = str(value)
    clean = "".join(c if c.isprintable() and c != "`" else f"\\u{ord(c):04x}" for c in text[:256])
    return "`" + (clean[:256] or "—") + ("…" if len(clean) > 256 or len(text) > 256 else "") + "`"


def diagnostics(messages, prefix=""):
    lines = [f"- {prefix}{inline(s)}" for s in messages[:12]]
    if len(messages) > 12:
        lines.append(f"- 还有 {len(messages) - 12} 项未显示。")
    return lines


def build_errors(lines):
    return diagnostics([line.strip() for line in lines if line.startswith(("✗", "    错误", "  - "))])


def review(root: Path, pid: str) -> str:
    if not novaplugin.ID_RE.fullmatch(pid):
        raise ValueError("插件 ID 不合法")

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root).decode("utf-8", errors="replace")

    def diff(*args):
        return git("diff", "--cached", "--no-renames", "--no-ext-diff", "--no-textconv",
                   "--no-color", *args)

    def record(rev):
        entries = json.loads(git("show", f"{rev}:registry.json"))["plugins"]
        return next((entry for entry in entries if entry["id"] == pid), None)

    old, new = record("HEAD"), record("")
    lines = ["### 版本变化", ""]
    for label, item in [("上架版", old), ("本次", new)]:
        if item:
            lines.append(f"- {label}：{inline(item['version'])}（{inline(item['type'])}），"
                         f"{item['size']:,} 字节，SHA-256：{inline(item['sha256'])}")
            if item.get("download_url"):
                lines.append(f"  - 外部地址：{inline(item['download_url'])}")
        else:
            lines.append(f"- {label}：首次上架")

    folder = f"plugins/{pid}"
    manifest = f"{folder}/manifest.yaml"
    if new["type"] == "hook" or (old and old["type"] == "hook"):
        before = novaplugin.parse_manifest(git("show", f"HEAD:{manifest}"))[0] if old else {}
        after = novaplugin.parse_manifest(git("show", f":{manifest}"))[0]
        for key in ("capabilities", "hook_point"):
            left, right = before.get(key, "未声明"), after.get(key, "未声明")
            if left != right:
                lines.append(f"- **{key} 变化**：原为 {inline(left)}，现为 {inline(right)}")

    lines.extend(["", "### 文件变化", ""])
    # -z 使文件名不受 Git 引用规则影响；禁用重命名以逐项展示删除和新增。
    statuses = diff("--name-status", "-z").split("\0")
    change = {path: kind for kind, path in zip(statuses[::2], statuses[1::2])}
    remaining = DIFF_LIMIT - len("\n".join(lines).encode()) - len(TRUNCATED.encode()) - 1
    for row in diff("--numstat", "-z").split("\0"):
        if not row:
            continue
        added, removed, path = row.split("\t", 2)
        kind = change[path]
        action = {"A": "新增", "M": "修改", "D": "删除"}[kind]
        if added == "-" or path.lower().endswith((".novaplugin", ".png")):
            left = 0 if kind == "A" else int(git("cat-file", "-s", "HEAD:" + path))
            right = 0 if kind == "D" else int(git("cat-file", "-s", ":" + path))
            detail = f"二进制，原 {left:,} 字节，现 {right:,} 字节"
        else:
            detail = f"+{added} / -{removed} 行"
        line = f"- {action} {inline(path)}：{detail}"
        remaining -= len(line.encode()) + 1
        if remaining < 0:
            return "\n".join(lines) + TRUNCATED
        lines.append(line)

    hook = f"{folder}/hook.lua"
    body = "\n".join(lines)
    if hook not in change:
        return body
    begin = "\n\n<details>\n<summary>hook.lua 统一差异</summary>\n\n"
    end = "\n\n</details>"
    remaining -= len((begin + end).encode())
    if remaining <= 0:
        return body + TRUNCATED
    # 缩进代码块避免 Lua 注释中的 Markdown 围栏或 HTML 闭合报告。
    patch = diff("--unified=3", "--", hook)[:DIFF_LIMIT]
    code = "\n".join("    " + line for line in patch.replace("\r", "\\r").split("\n"))
    if len(code.encode()) > remaining:
        code = code.encode()[:remaining].decode(errors="ignore")
        end += TRUNCATED
    return body + begin + code + end


if __name__ == "__main__":
    print(review(Path.cwd(), sys.argv[1]))
