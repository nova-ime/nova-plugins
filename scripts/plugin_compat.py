"""Shared release floors for registry generation and offline authoring tools."""
import argparse
import json
from pathlib import Path
import re
import zipfile
import novaplugin as np

VERSIONS = {
    "macos": ["1.0.6", "1.0.6.1", "1.0.6.2"] + [f"1.0.6.3-beta.{n}" for n in (1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14)],
    "windows": ["1.0.6", "1.0.6.1", "1.0.6.1.1", "1.0.6.2"] + [f"1.0.6.3-beta.{n}" for n in (1, 2, 3, 4, 8, 10, 11, 12, 13, 14)],
}

# Exact packages tested on both Beta.10 desktops, including downgrade and
# recovery. A new id, version, permission set or payload needs a fresh review.
DESKTOP_HOOKS = {
    "aux-code-hint": ("candidate_annotation", "1.0.4", "e6e9356083e3e9dafa9c9f4813bc7555566757409fb0b5a827aaeee427688fe7"),
    "keymap-letter-cursor": ("navigation", "1.0.3", "6074594a860cecf415b5cb9054913f91af75836bff0f6f48fe456c602395bdf0"),
}

# New capabilities need explicit release floors. Do not silently assume 1.0.6.
FLOORS = {
    "navigation": {"macos": "1.0.6.3-beta.10", "windows": "1.0.6.3-beta.10"},
    "candidate_annotation": {"macos": "1.0.6.3-beta.10", "windows": "1.0.6.3-beta.10"},
    "clear_composition": {"macos": "1.0.6", "windows": "1.0.6"},
    "override_empty_tree": {"macos": "1.0.6", "windows": "1.0.6"},
    "theme:skin-v1": {"macos": "1.0.6.3-beta.6", "windows": "1.0.6.3-beta.8"},
    "type:font": {"macos": "1.0.6.3-beta.6", "windows": "1.0.6.3-beta.8"},
    "type:voice": {"macos": "1.0.6.3-beta.14", "windows": "1.0.6.3-beta.14"},
    "toggle_mode": {"macos": "1.0.6.3-beta.2", "windows": "1.0.6.3-beta.2"},
    "transform_text": {"macos": "1.0.6.3-beta.2", "windows": "1.0.6.3-beta.2"},
}


def _skin_version(files):
    if not files or "skin.yaml" not in files:
        return 1
    raw = files["skin.yaml"]
    text = raw.decode("utf-8", errors="replace") if isinstance(raw, (bytes, bytearray)) else str(raw)
    if text.startswith("\ufeff"):
        text = text[1:]
    for line in text.replace("\r", "").split("\n"):
        s = np.ascii_trim(np.strip_comment(line))
        if not s or line[:1] in (" ", "\t") or ":" not in s:
            continue
        k, v = s.split(":", 1)
        if np.scalar(k) == "version":
            ver = np.parse_skin_int(np.ascii_trim(v), 1, 2)
            return ver if ver is not None else 1
    return 1


def contract(m, *, for_market=True, files=None):
    if for_market and m.get("type") == "phonoshape":
        raise ValueError("智能音形尚无已发布宿主，不可上架")
    if for_market and m.get("type") == "engine":
        raise ValueError("输入引擎随 Nova 本体内置，不可上架")
    caps = m.get("capabilities", [])
    if isinstance(caps, str):
        caps = [s.strip() for s in caps.split(",") if s.strip()]
    if not isinstance(caps, list) or not all(isinstance(x, str) for x in caps):
        raise ValueError("capabilities 字段格式错误")
    if set(caps) - np.ALLOWED_CAPABILITIES:
        raise ValueError("未知 hook 能力")
    if "capture_keys" in caps:
        raise ValueError("capture_keys 尚无已发布宿主，不可上架")
    if "candidate_column" in caps:
        raise ValueError("candidate_column 尚无已发布宿主，不可上架")
    if for_market and (m.get("id") in DESKTOP_HOOKS or {"candidate_annotation", "navigation"}.intersection(caps)):
        reviewed = DESKTOP_HOOKS.get(m.get("id"))
        if (not reviewed or m.get("type") != "hook" or caps != [reviewed[0]]
                or m.get("version") != reviewed[1] or m.get("min_nova") != "1.0.6.3"):
            raise ValueError("此插件版本或权限组合尚未完成跨端实装验收，不可上架")
    features = set(caps)
    if m.get("type") == "theme" and "skin.yaml" in m.get("files", {}):
        features.add("theme:skin-v2" if _skin_version(files) == 2 else "theme:skin-v1")
    if m.get("type") == "font":
        features.add("type:font")
    if m.get("type") == "voice":
        features.add("type:voice")
    if not features:
        return {}
    if "theme:skin-v2" in features:
        if for_market:
            raise ValueError("theme:skin-v2 尚无已发布宿主，不可上架")
        other = features - {"theme:skin-v2"}
        unknown = other - set(FLOORS)
        if unknown:
            raise ValueError(f"未知插件能力：{unknown}")
        return {"compat": {"requires": sorted(features)}}
    unknown = features - set(FLOORS)
    if unknown:
        raise ValueError(f"未知插件能力：{unknown}")
    limits = {"requires": sorted(features)}
    for platform in ("macos", "windows"):
        floor = "1.0.6"
        for name in features:
            v = FLOORS[name][platform]
            if np.compare_versions(v, floor) > 0:
                floor = v
        limits[platform] = floor
    return {"compat": limits}


def check_target(m, files, platform, version):
    errors = []
    core = version.split("-")[0]
    if m.get("min_nova") and np.compare_versions(core, m["min_nova"]) < 0:
        errors.append("最低核心版本：" + m["min_nova"])
    compat = contract(m, for_market=False, files=files).get("compat", {})
    if "theme:skin-v2" in compat.get("requires", []):
        errors.append("theme:skin-v2 尚无已发布宿主")
    else:
        floor = compat.get(platform, "1.0.6")
        if np.compare_versions(version, floor) < 0:
            errors.append(f"{platform} 至少需要 {floor}")
    if m.get("type") == "hook":
        # A static screen, not a substitute for running the hook in Nova.
        code = files.get("hook.lua", b"").decode("utf-8", errors="replace")
        code = np.strip_lua_comments_and_strings(code)
        for api in ("nova.tree.map_text", "nova.opencc"):
            if re.search(r"\b" + re.escape(api) + r"\s*\(", code):
                errors.append(f"检测到未发布接口 {api}，请改用 nova.set_output")
    return errors


def main():
    parser = argparse.ArgumentParser(description="离线检查插件目录或 .novaplugin，不执行插件代码")
    parser.add_argument("path", type=Path)
    parser.add_argument("--platform", required=True, choices=["macos", "windows"])
    parser.add_argument("--version", required=True)
    args = parser.parse_args()
    p = args.path
    errors, warnings = [], []
    try:
        if args.version not in VERSIONS[args.platform]:
            raise ValueError("该平台未发布此版本或超出已审计范围")
        files, text, errors = np.read_folder(p) if p.is_dir() else np.read_zip(p)
        if text is None:
            errors.append("缺少 manifest.yaml")
        elif not errors:
            m, errors, warnings = np.check(files, text,
                syllables=np.load_syllables(Path(__file__).with_name("nova_quanpin.txt")),
                folder_name=p.name if p.is_dir() else None)
            if not errors:
                errors.extend(check_target(m, files, args.platform, args.version))
    except (ValueError, OSError, zipfile.BadZipFile, RuntimeError) as e:
        errors.append(str(e))
    print(json.dumps(dict(ok=not errors, errors=errors, warnings=warnings), ensure_ascii=False))
    return int(bool(errors))


if __name__ == "__main__":
    raise SystemExit(main())
