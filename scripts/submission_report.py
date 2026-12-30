"""从 main 检出点和 Git 暂存区生成投稿审核报告，不执行插件或外部 diff。"""
import json
from pathlib import Path
import subprocess
import sys

import novaplugin

DIFF_LIMIT = 16 * 1024
TRUNCATED = "\n\n差异已截断，完整内容请查看 **Files changed**。"
MANIFEST_SECURITY_KEYS = (
    "type", "capabilities", "hook_point", "priority",
    "license", "min_nova", "api_version", "settings",
)
FIRST_UPLOAD_KEYS = ("capabilities", "hook_point")


def inline(value):
    """不让包内文本结束行内代码、插入换行或改变书写方向。"""
    text = str(value)
    clean = "".join(c if c.isprintable() and c != "`" else f"\\u{ord(c):04x}" for c in text[:256])
    return "`" + (clean[:256] or "—") + ("…" if len(clean) > 256 or len(text) > 256 else "") + "`"


def _escape_diff_line(line: str) -> str:
    out = []
    for c in line:
        if c == "\r":
            out.append("\\r")
        elif c == "\x00":
            out.append("\\x00")
        elif c == "\t" or c.isprintable():
            out.append(c)
        else:
            out.append(f"\\u{ord(c):04x}")
    return "    " + "".join(out)


def _has_suspicious_bytes(raw: bytes) -> bool:
    if b"\x00" in raw:
        return True
    text = raw.decode("utf-8", errors="replace")
    return any(not c.isprintable() and c not in "\n\r\t" for c in text)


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

    def git_bytes(*args):
        return subprocess.check_output(["git", *args], cwd=root)

    def git(*args):
        return git_bytes(*args).decode("utf-8", errors="replace")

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
    if new and new.get("package"):
        before = (novaplugin.parse_manifest(git("show", f"HEAD:{manifest}"))[0]
                  if (old and old.get("package")) else {})
        after = novaplugin.parse_manifest(git("show", f":{manifest}"))[0]
        keys = MANIFEST_SECURITY_KEYS if (old and old.get("package")) else FIRST_UPLOAD_KEYS
        for key in keys:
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
        action = {"A": "新增", "M": "修改", "D": "删除", "T": "类型变更"}.get(kind, kind)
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
    prefix = f"{folder}/"
    # 优先展示 hook.lua，其次展示插件目录内其他 .lua / .yaml（含 manifest.yaml / *.schema.yaml）差异。
    diff_targets = []
    if hook in change:
        diff_targets.append(hook)
    for path in sorted(change):
        if path == hook or not path.startswith(prefix):
            continue
        low = path.lower()
        if low.endswith((".lua", ".yaml", ".yml")):
            diff_targets.append(path)

    for path in diff_targets:
        if change[path] == "D":
            continue
        if _has_suspicious_bytes(git_bytes("cat-file", "blob", ":" + path)):
            warn = f"- **安全提示**：{inline(path)} 含 NUL 字节或不可见控制字符（已转义显示，请重点人工审查）"
            remaining -= len(warn.encode()) + 1
            if remaining < 0:
                return "\n".join(lines) + TRUNCATED
            lines.append(warn)

    body = "\n".join(lines)
    if not diff_targets:
        return body
    if diff_targets == [hook]:
        summary = "hook.lua 统一差异"
    elif hook in diff_targets:
        summary = "hook.lua 与配置文件统一差异"
    else:
        summary = "配置文件统一差异"
    begin = f"\n\n<details>\n<summary>{summary}</summary>\n\n"
    end = "\n\n</details>"
    remaining -= len((begin + end).encode())
    if remaining <= 0:
        return body + TRUNCATED
    # 使用 --text 防止 NUL 字节伪装成二进制隐藏差异；缩进并转义控制/Bidi 字符避免破坏 Markdown 或视觉欺骗。
    patches = [diff("--text", "--unified=3", "--", path)[:DIFF_LIMIT] for path in diff_targets]
    merged = "\n".join(p for p in patches if p)
    code = "\n".join(_escape_diff_line(line) for line in merged.split("\n"))
    if len(code.encode()) > remaining:
        code = code.encode()[:remaining].decode(errors="ignore")
        end += TRUNCATED
    return body + begin + code + end


if __name__ == "__main__":
    print(review(Path.cwd(), sys.argv[1]))
