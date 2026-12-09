---
name: nova-plugin-dev
description: Develop, validate, benchmark, package, and publish Nova 星语输入法 (v1.0.6+) plugins using novaplugin.py, build_registry.py, nova_plugin_cli.py, and Nova's data-first + sandboxed-hook v2 architecture.
---

# Nova Plugin Development & Marketplace Skill

Use this skill when creating, modifying, debugging, installing, or publishing plugins for Nova 星语输入法 (`v1.0.6+`) in `nova-plugins` (both the official **Nova 插件市场** static repository driven by `registry.json` + `dist/<id>.novaplugin` and the Developer Kit).

## Core Workflow (Agent Harness)

Always follow these 6 steps in order:

### 1. Inspect the Schema First
Run `schema` to confirm supported plugin types, required manifest fields, reserved IDs, and banned Lua APIs:
```bash
python3 ../nova-macos/scripts/nova_plugin_cli.py schema
```

### 2. Pick the Narrowest Plugin Type
Prefer pure data plugins over `hook` whenever possible:
- Static text expansion by code → `phrase` (`phrases.tsv`)
- Custom words with pinyin & frequency → `dict` (`words.tsv`)
- UI colors / appearance → `theme` (`theme.yaml`)
- Keybinding / shortcut overrides → `keymap` (`keys.yaml`, supports `letter`, `syllable`, `focus`, `resize`, `toggle_ascii`, `toggle_punct`, `toggle_full_shape`, `page`, `select_char`)
- Double-pinyin two-key table → `shuangpin` (`keys.tsv`)
- Auxiliary shape-code table → `aux` (`codes.tsv`; avoid Windows reserved device names like `aux.tsv`, `con.*`, `nul.*`, `prn.*`, `com1-9.*`, `lpt1-9.*`)
- Pure shape-based input table → `table` (`table.tsv`)
- Fuzzy pinyin / spelling algebra rules for quanpin → `algebra` (`rules.tsv`: `<kind>\t<from>\t<to>[\t<cost>]`, `kind` in `initial | final | syllable`)
- Third-party local GGUF language model (`v1.0.6+`, default OFF) → `model` (`model.gguf` starting with ASCII `GGUF`; optional `arch` in `gpt2 | llama | qwen2 | qwen3 | qwen35`, `tokenizer` filename listed in `files:`, positive integer `context`, `tau` and `repick_tau` strictly between `0` and `1`, `eval:` map with `dataset`/`exact`/`strict`, `role: primary | reranker` (default `primary`; one of each may be on at once), and `reranker_weight` in `0`–`5` for rerankers). A `reranker` only runs on pause (~120 ms, ≥3 syllables, no aux/focused block) on top of a char-aligned primary model, and obeys the same end-of-sentence real-word guard; see `docs/plugin-guide.md` §10 "重排模型".
- Dynamic key handling, candidate generation, atomic word-tree alternative injection, typo correction, persistent memory, or pause-gated refresh → `hook` (`hook.lua`, Plugin API v2: `nova.settings`, `nova.get_setting`, `nova.storage`, `nova.lookup`, `nova.layout`, `nova.sp_to_zrm`, `nova.sp_initial`, `nova.tree`, `nova.commit_text`, `nova.request_idle`, `nova.is_idle`, `nova.set_alt_gate`, `nova.alt_gate_allow`, `on_idle`)

### 3. Author `manifest.yaml`, `README.md`, and Payload in a Clean Directory
- Directory name **must match** `id` (`^[a-z0-9_-]{1,64}$`, `quanpin` is reserved).
- **Always write a clear `description` and Chinese `README.md`** when authoring any plugin:
  - Put a concise one-line `description` in `manifest.yaml` (required by `build_registry.py` for Marketplace listings).
  - Include a `README.md` (UTF-8, max 256 KB, listed in `files:` with its SHA-256 hash) explaining what the plugin provides, usage/trigger examples, configuration or model details, and caveats.
- `manifest.yaml` uses Nova's strict YAML subset:
  - Top-level `key: value`, flow lists `[a, b]`, flow maps `{a: b}`, or 2-space indented child maps/lists.
  - **No tabs** for indentation.
  - Required keys: `id`, `type`, `name`, `version`, `author`, `license`, `files`.
  - Common optional keys: `description`, `homepage`, `source`, `min_nova` (mapped to `min_nova_version` in `registry.json`), `settings` (2-space indented map of `{type: bool|slider|select, label: "...", default: ...}` rendered natively in macOS & Windows Plugin Manager).
- Non-hook plugins **cannot** contain `.lua`, `.py`, `.sh`, or any executable/script extensions.
- `.gguf` and `.json` files are **only** allowed in `type: model` plugins.
- No subdirectories or symlinks inside a plugin directory (only regular files).

### 4. Validate, Fix Hashes, and Benchmark
Use `scripts/novaplugin.py` (bundled in `nova-plugins/scripts/`) or `nova_plugin_cli.py`:
```bash
python3 scripts/novaplugin.py seal <plugin_dir>
python3 scripts/novaplugin.py check <plugin_dir> --quanpin scripts/nova_quanpin.txt
```
For `hook` plugins, also run `bench` and ensure `avg_ms < 5.0` (target `< 0.05 ms` for per-keystroke hooks):
```bash
python3 ../nova-macos/scripts/nova_plugin_cli.py bench <plugin_dir>
```

### 5. Install Locally, Enable, and Roll Back Safely
```bash
python3 ../nova-macos/scripts/nova_plugin_cli.py install --enable <plugin_dir>
# Roll back if needed:
python3 ../nova-macos/scripts/nova_plugin_cli.py rollback <id>
```

### 6. Package & Submit to the Nova Plugin Marketplace (`registry.json`)
- **Option 1 — Hosted in `plugins/<id>/` (recommended for data & `hook` plugins)**:
  Place the plugin directory at `plugins/<id>/`, then seal, package deterministic `dist/<id>.novaplugin`, and update `registry.json`:
  ```bash
  python3 scripts/build_registry.py --seal
  python3 scripts/build_registry.py --check
  ```
  Submit a PR containing `plugins/<id>/`, `dist/<id>.novaplugin`, and `registry.json`.
- **Option 2 — External Release URL in `external.json` (recommended for large `model` GGUF plugins or external repos)**:
  Pack `.novaplugin` via `python3 scripts/novaplugin.py pack <dir> <id>.novaplugin`, upload to a GitHub Release (`https://...`), add its metadata + `download_url` + lowercase 64-hex `sha256` + byte `size` to `external.json`, and run `python3 scripts/build_registry.py` to merge into `registry.json`.

## Hard Rules & Sandbox Gotchas (`hook.lua`, Plugin API v2)

1. **Banned Globals (Static Scan + Runtime Sandbox)**:
   - `os.`, `io.`, `package.`, `debug.`, `require(`, `dofile(`, `loadfile(` are statically rejected by `novaplugin.py` and `validate`.
   - `_G` is `nil` in the runtime sandbox (`nova_hooks.lua`); note that standalone dry-run benchmarks may execute top-level chunk code without `nova`, so guard top-level `nova.*` calls with `if nova and ... then`.
2. **Shared Alt Gate (`nova.set_alt_gate` & `nova.alt_gate_allow`)**:
   - Gate controller plugins (such as `plugins/idle-reveal`) call `nova.set_alt_gate({ auto_show = bool, idle_ms = number })` on load and expose `on_idle = function() end`.
   - Atomic enhancer plugins that inject extra alternatives (abbreviations, jianpin, typo fixes, trailing-initial completions) check `if not nova.alt_gate_allow(ctx) then return cands end` inside `on_filter` and declare `on_idle = function() end`. When no gate plugin is active or when a word block is focused, `nova.alt_gate_allow(ctx)` automatically returns `true`; when gated with `idle_ms > 0`, it schedules `nova_idle_ms` and returns `true` once the user pauses.
3. **Instruction Circuit Breaker & Resource Quotas**:
   - Each hook invocation is capped at **50,000 Lua instructions** and **64 `nova.lookup` queries**; exceeding either disables the hook.
   - `nova.storage` persists per-plugin key-value pairs (max 1,000 keys, 4 KB per value, 64 KB total).
4. **Fast-Path Non-Matching Inputs**:
   - Return `nil` or `cands` immediately on non-matching layouts/inputs so typing latency stays well under `0.05 ms`.
5. **Core Pipeline Isolation & Auxiliary-Code Priority (Non-Negotiable)**:
   - **Never** mutate `ctx.input`, override `cands[1]` primary sentence ordering, or inject global consonant `abbrev` rules into `speller/algebra` for shuangpin jianpin/typo/abbreviation enhancements (activating `librime` `abbrev` edges mixes `nova_wx_jp` without aux codes into the main DAG, breaking candidate order, aux filtering, and LM repick). Always append side-channel alternatives via `nova.tree.add_alts` inside `on_filter`.
   - **Always** bail out immediately whenever `info.input:gsub("V", ""):find("%u")` is truthy (active uppercase or backtick auxiliary code) or any block flag header contains `x` (aux list) or `t` (typo tail).
   - For shuangpin jianpin hooks (`sp-jianpin`), when unfocused and `raw` is already a valid complete even-length shuangpin sequence (`nova.sp_to_zrm(raw, info.id) ~= nil`), do NOT inject cross-syllable jianpin noise.
