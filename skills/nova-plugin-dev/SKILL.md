---
name: nova-plugin-dev
description: Create, fix, validate, package and submit plugins for the Nova 星语 input method (v1.0.6) — phrase, dict, table, shuangpin, aux, algebra, punct, keymap, theme, model and sandboxed Lua hook plugins — using scripts/novaplugin.py and scripts/build_registry.py from the nova-plugins repo.
---

# Nova plugin development

Use this when asked to write, modify, debug, package or publish a Nova plugin. Everything below is checked against Nova 1.0.6 code. The full reference (Chinese) is `docs/plugin-guide.md` in the nova-plugins repo; read the section for the plugin type you are building before writing files. If this skill was copied elsewhere, the essentials are all here.

## Workflow

1. **Pick the narrowest type.** Use `hook` only when static data cannot express the behaviour.
2. **Create a folder named exactly the `id`.** Inside it, write `manifest.yaml`, the required file, and a Chinese `README.md`. Leave `files:` empty for now. Optional extra data files are fine, subject to the file rules below.
3. **Seal, then check.** Run from the nova-plugins repo root:
   ```bash
   python3 scripts/novaplugin.py seal <dir>
   python3 scripts/novaplugin.py check <dir> --quanpin scripts/nova_quanpin.txt
   ```
   `seal` rewrites `files:` with SHA-256 hashes. Re-run it after every edit. Always pass `--quanpin` to `check`: without it, shuangpin coverage and dict syllables are not checked. Fix every 错误. Read every 提示.
4. **Pack:** `python3 scripts/novaplugin.py pack <dir> <id>.novaplugin --quanpin scripts/nova_quanpin.txt`.
5. **Hand over for a real test.** Tell the user to import the `.novaplugin` in Nova's plugin manager (「导入插件…」, or double-click the file). Import re-validates, enables the plugin (model plugins stay off) and hot-reloads.
   - Do not copy files into the user's Nova data directory yourself. A copy does not trigger a reload, and automated changes to `~/Library/NovaSquirrel` are not allowed.
   - User plugin dirs: macOS `~/Library/NovaSquirrel/plugins/<id>/`, Windows `%AppData%\Nova\plugins\<id>\`.
6. **Optional, only if the nova-macos repo is present:** `nova-macos/scripts/nova_plugin_cli.py`.
   - `validate --fix-hashes <dir>`: same checks as above, plus hash fixing.
   - `bench <dir>`: hook latency smoke test on stubbed `nova`/`ctx`. It calls each defined callback once per round and passes if the average round is under 5 ms. It is not a substitute for testing in Nova.
7. **Publish to the market.**
   - **Easiest (recommended for users without repo access):** upload the `.novaplugin` to a stable `https://` URL (e.g. a GitHub Release asset) and open the "提交插件" issue form at `https://github.com/nova-ime/nova-plugins/issues/new?template=submit-plugin.yml`. A GitHub Action (`scripts/ingest_submission.py`) validates it statically and opens the PR; it replies on the issue if validation fails. The package must contain `README.md`, and an update needs a higher `version`. You can dry-run the same checks locally: `python3 scripts/ingest_submission.py <url> --report report.md --dry-run`.
   - **Ownership:** first submission registers the original issue author's numeric GitHub ID in `maintainers.json` when merged. Automated updates require a listed ID, never the display name or manifest author. A dry run without `--issue-author-id` checks the package only. Anyone may submit a manual PR. Add a numeric ID list for a new plugin (`[]` for official, manual-only maintenance). Request changes to existing maintainers in a separate PR. Run `python3 scripts/test_submission_ownership.py`.
   - **Small plugins:** put the folder at `plugins/<id>/`, then run `python3 scripts/build_registry.py --seal` and `python3 scripts/build_registry.py --check`. The PR must include `plugins/<id>/`, `dist/<id>.novaplugin` and `registry.json`.
   - **Large or external packages:** add an `external.json` entry with these fields:
     - required: `id`, `type`, `name`, `version`, `author`, `license`, `description`, `download_url` (`https://`), `sha256` (64 lowercase hex), `size` (bytes)
     - optional: `min_nova_version`, `homepage`, `readme`

     Then run `python3 scripts/build_registry.py`.
   - **Size caps:** 32 MiB for non-model packages, 4 GiB for model packages. A market plugin must have a non-empty `description`.

## Types and required files

Columns are separated by Tab. "No blank/comment lines" means the file must not contain them: they fail the check.

| type | required file | format |
|---|---|---|
| `phrase` | `phrases.tsv` | `text<TAB>code`, code `[a-z]+`, exactly 2 columns; blank and `#` lines skipped |
| `dict` | `words.tsv` | zh (default): `word<TAB>space-separated quanpin[<TAB>weight]`, chars = syllables, ü as `v`, weight int (default 100). en (`lang: en`): `word[<TAB>weight]`. Blank and `#` lines skipped |
| `table` | `table.tsv` | `code<TAB>text` (column order reversed vs phrase/dict), ≥100 entries, blank lines OK, no `#` lines |
| `shuangpin` | `keys.tsv` | `two keys<TAB>syllable`, keys `[a-z;]`, first key not `;`, must cover every syllable in `scripts/nova_quanpin.txt` (by Ziranma code); no blank/comment lines |
| `aux` | `codes.tsv` | `one char<TAB>code[,code…]`, each code **exactly two lowercase letters**, ≥99% coverage; no blank/comment lines. Never name it `aux.tsv` |
| `algebra` | `rules.tsv` | `initial|final|syllable<TAB>a<TAB>b[<TAB>positive cost]`, bidirectional; blank and `#` lines skipped. The 11 common fuzzy pairs (z/zh, c/ch, s/sh, n/l, f/h, r/l, an/ang, en/eng, in/ing, ian/iang, uan/uang) are built into Nova settings; use `algebra` only for rules outside them. Each installed algebra plugin gets its own switch in the settings' fuzzy section. Example: `examples/demo-algebra` |
| `punct` | `symbols.yaml` | top keys `'/cat'` matching `^/[a-z]{1,16}$`, not starting with `o`/`u`; value is a flow list, a scalar or a block list (date templates allowed; put backslashes inside single quotes); typed as `o<cat>` by default, or `/<cat>` when the user sets the plugin's `lead` setting to `slash` (declare `lead: {type: select, label: "前导键", options: "o:o 键|slash:/ 键", default: "o"}`) |
| `keymap` | `keys.yaml` | top-level presets plus `bindings:` (see below) |
| `theme` | `theme.yaml` | must have `name:`; colors quoted `"#RRGGBB"`/`"#RRGGBBAA"` |
| `model` | `model.gguf` | first 4 bytes `GGUF` |
| `hook` | `hook.lua` | sandboxed Lua returning a table of callbacks |

Extra manifest keys allowed per type (anything else is an error):

| type | extra keys |
|---|---|
| `shuangpin` | `semicolon` (true iff some second key is `;`), `unreachable` (list), `keymap` (only for drawing the layout diagram) |
| `aux` | `label` |
| `table` | `max_code_len` (one digit 1–6, default 4), `alphabet` (default a–y), `delimiter` (one printable ASCII char not in alphabet, default `;`, empty is an error) |
| `dict` | `lang` (`zh`/`en`) |
| `theme` | `appearance` (accepted but unused; `theme.yaml`'s own `appearance` is used, default dark) |
| `keymap` | `bindings` (accepted but **never read**; only `keys.yaml` counts) |
| `hook` | `priority` (−1000..1000, higher runs first), `hook_point`, `capabilities` |
| `algebra` | `mode` (`append`, or `replace`, which drops rules from algebra plugins loaded earlier) |
| `model` | `role`, `tau`, `repick_tau`, `reranker_weight`, `arch`, `tokenizer`, `context`, `eval`, `charmap`, `rare` |

Notes on specific types:

- **Model:** the engine only receives `model.gguf`, `tau` (default 0.075: blocks whose share is below it are shown orange), `repick_tau` (default 0.2: rewrite a block when its share is below this and another text has a larger share) and `reranker_weight` (0–5, default 1.0, rerankers only: scales the reranker's share of the fused score; >1 trusts the reranker more, <1 trusts the main model more, 0 turns reranking off).
  - `eval` is only displayed. `arch` is only recorded: the plugin centre does not show it. `tokenizer`, `context`, `charmap` and `rare` are unused: the tokenizer comes from the GGUF.
  - The inference mode is chosen from the GGUF. A char-aligned vocabulary gives mode A (fast). General BPE vocabularies and hybrid models give mode B (sentence rerank).
  - Model plugins are off by default. Only one primary and one reranker can be enabled.
- **Phrase and punct:** templates `{{date}} {{date_cn}} {{time}} {{time_sec}} {{time_compact}} {{weekday}} {{year}} {{month}} {{day}} {{timestamp}} {{date_slash}} {{date_compact}} {{date_md_cn}} {{date_zh}} {{time_cn}} {{weekday_short}}` are expanded when the candidate is generated and can be combined (`{{date}} {{time}}`). `{{time_compact}}` (HHMMSS) needs a release after 1.0.6.3-beta.14; older ones show it literally. Since 1.0.6 Nova has no built-in symbol tables, dates or emoji; those are the market plugins `symbols`, `datetime`, `emoji`.
  - A phrase fires only when the whole input equals its code. The user's own `nova_phrases.txt` ranks first.
  - Phrases match the engine input (Ziranma code), so under quanpin or other shuangpin layouts a code may not trigger. Tell the user to test it.
- **Dict:** unknown syllables are dropped at load. Only the top 20 words per code are kept.
  - English dict: weight is ignored and words are lowercased. Words under 3 letters are dropped unless whitelisted. It only matters when 中英混输 is on.
- **Punct:** categories never show if `o<cat>` is an English word; `rq`, `sj` and `xq` never show either (date/time codes win).

## Common rules

- **Required manifest keys:** `id` (`^[a-z0-9_-]{1,64}$`, not `quanpin`, equal to the folder name), `type`, `name`, `version`, `author`, `license`, `files`.
- **Optional keys for any type:** `description`, `homepage`, `source`, `min_nova`, `api_version`, `settings`.
- **Manifest YAML subset:** top-level `key: value`, flow lists or maps, one child level indented exactly 2 spaces, no tabs, no duplicate keys. Comments start at `#` at line start or after a space.
  - Any non-ASCII whitespace on a line is rejected, full-width space included, even inside `name` or `description`.
- **Versions:** compared by digit runs only, so use plain numeric versions: `1.0.0-rc1` counts as newer than `1.0.0`.
  - Write `min_nova` in manifests. `min_nova_version` is the registry/external.json name and is an unknown key in a manifest. A `min_nova` above 1.0.6 is rejected.
- **Folder contents:** regular files only, no subfolders or symlinks.
  - Filenames must match `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`.
  - No Windows reserved stems (`con prn aux nul com1-9 lpt1-9`, any extension).
  - Forbidden extensions: `.lua .py .pyc .sh .bash .zsh .command .js .mjs .rb .pl .so .dylib .dll .exe .bat .cmd .ps1 .app .jar .scpt .bin`. The only exception is a file named exactly `hook.lua` in a hook plugin.
  - `.gguf` and `.json` are allowed only in model plugins.
  - Every file must be listed in `files:` with its SHA-256.
  - `README.md` must be UTF-8, ≤256 KB and listed in `files:`.
- **`settings`:** one line per setting, `{type: bool|slider|select, label: "…", default: …}`. Keys match `^[A-Za-z0-9_]{1,64}$`.
  - `slider` needs `min < max` with `default` between them; `step` and `unit` are optional.
  - `select` uses `options: "v1:名称|v2:名称"`, and `default` must be one of the values.
  - There is no escaping: quote values that contain commas. Option values cannot contain `:` or `|`.
  - Any type may declare `settings`. Hook plugins read all of them; punct plugins read only `lead` (`o` or `slash`); other types read none.

## Keymap

`keys.yaml` has two parts.

**Top-level presets:**

| preset | values |
|---|---|
| `letter` | `plain`, `alt`, `ctrl`, `shift` |
| `syllable` | `plain`, `alt`, `ctrl`, `shift` |
| `focus` | `tab`, `shift`, `alt`, `ctrl`, `plain` |
| `resize` | `brackets`, `comma`, `shift` |
| `pending_punctuation` | `true` only (Nova 1.0.6+, set `min_nova: 1.0.6`): Chinese punctuation keeps the current clause plus the mark in the input box as a pending prefix; Space/Enter commits the whole run, Backspace on an empty input pops the last clause, Esc clears. |
| `sp_mixed` | `true` only (Nova 1.0.6+, set `min_nova: 1.0.6`): shuangpin + initials in one key stream. When the input cannot be cut into full two-key syllables, segment left to right (a valid pair is a syllable, otherwise one key is an initial); if no two-key-aligned pair is a syllable and every pair of initials matches a two-character word, read every key as an initial. When the keys typed so far are full shuangpin (an even number of keys forming valid pairs), output is unchanged. A single key next to a user-typed `'` is always read as an initial (`h'd` = h + d). A single trailing key after other keys is also an initial and joins the sentence (Xiaohe `tadcl` → 他到了); a lone single key stays an unfinished syllable. |
| `sp_single_letter` | `true` only (Nova 1.0.6+, set `min_nova: 1.0.6`): in shuangpin layouts a single typed key no longer hides the candidate panel; the plain completion list is shown (`a` → 啊, 按, 安) and Space commits the first candidate. From the second key on, behaviour is unchanged. |
| `number_one_commits` | `true` only (Nova 1.0.6.3+, set `min_nova: 1.0.6.3`): in tree mode, digit `1` commits the top predicted sentence like Space (preserving learning, typo-fix reveal, and pending punctuation), while tree alternative labels and mouse-click targets shift to start at `2` (`2`–`9` select alternatives `1`–`8`). List mode after paging is unchanged. |

Invalid preset values are ignored silently.

**`bindings:`** has lines of the form `  key: action[:step]`. There are 21 actions:

- **Optional step `1`/`-1` (default 1):** `letter`, `syllable`, `focus`, `resize`, `page`, `select_char`, `cycle_alt`, `kill_block`.
- **Step required `1`–`9`:** `select_num`.
- **No step:** `toggle_ascii`, `toggle_punct`, `toggle_full_shape`, `commit`, `delete_word`, `home`, `end`, `backspace`, `delete_char`, `cancel`, `kill_line`, `transpose`.

**Key grammar:** `mod+…+key`, case-insensitive.

- Modifiers: `ctrl`/`control`, `alt`/`option`/`opt`/`meta`, `shift`. Cmd and Win do not exist.
- Named keys: arrows, `home end page_up page_down delete f1-f12 tab return/enter backspace escape/esc space comma period bracketleft bracketright semicolon minus equal slash backslash`, plus aliases. A single printable ASCII character also works.
- Keys that can be bound bare: arrows, `home`, `end`, `page_up`, `page_down`, `delete` and `f1`–`f12`. Every other key needs `ctrl` or `alt`; `shift` alone does not count.
- `+` cannot be bound. Avoid shifted symbol keys.

**Runtime behaviour:**

- Priority: plugin binding > plugin preset > the user's preset > default. On conflicts, the plugin loaded later wins.
- Actions work only while composing. Toggles also work when idle, but only on F1–F12 or two-modifier combos.
- Under `table` layouts, `kill_line`, `kill_block` and `transpose` are swallowed, and `letter`, `syllable` and `resize` do nothing.

## Hook API (sandbox)

### Callbacks

- **`on_key(key, ctx)`:** return `true`/`1` to eat the key, `0` to pass it straight to the app, `nil`/`false`/`2` to continue. It sees every key, including releases and keys in ASCII mode.
- **`on_translate(input, seg, ctx)`:** return a list of strings or `{text, comment, quality, type, start, _end}`.
- **`on_filter(cands, ctx)`:** in-place edits are ignored, so **return a new list**, or `nil` for no change. New tables need `start` and `_end`.
  - While a word tree exists, the returned list's first item must be the original `cands[1]` object, or the whole result is discarded.
  - With an empty tree, only plugins that declare `override_empty_tree` may replace it.
- **`on_commit(text, ctx)`:** called after the user commits text.
- **`on_idle(ctx)`:** called once per input after a requested pause. All filters re-run afterwards, so you do not need `on_idle` just to refresh.

### Read-only `ctx`

- Fields and methods: `input` (Ziranma code; uppercase letters are aux codes; `V` is the abbreviation wildcard: quanpin abbreviations, and with the 双拼简拼混输 plugin installed also shuangpin abbreviations, including a lone trailing key such as `tadcl` → `tadklV`, whose guessed character sits in the last block together with the word before it), `caret_pos`, `is_composing()`, `get_commit_text()`, `get_option(name)`.
- `get_property(name)` works only for `nova_tree`, `nova_qp_raw`, `nova_layout`, `nova_layout_type`, `nova_cursor`, `nova_idle_state`, `nova_idle_ms` and `nova_plugins_gen`.
- Candidate proxies expose `text`, `comment`, `type`, `start`, `_start`, `_end`, `quality` and `preedit`.
- Writing to `ctx` or a candidate raises an error, and the plugin is disabled.

### `nova` functions

**Plugin info and settings**

- `nova.id`, `nova.dir`.
- `nova.read_file(rel)` returns the content, or `nil, err`. Absolute paths and `..` are rejected.
- `nova.settings` is a read-only table; `nova.get_setting(k, fallback)` reads one key.
- `nova.now_ms()` is monotonic, for intervals only. `nova.random(m, n)`.
- There is no date/time inside the sandbox; use phrase or punct templates for that.

**Storage**

- `nova.storage.get(k)`, `nova.storage.set(k, v)` and `nova.storage.all()`. There is **no `delete`**: use `set(k, nil)`.
- Keys are 1–128 bytes. Values are converted with `tostring` and limited to 4096 bytes.
- The quota is 1000 keys and 64 KB in total, keys included. `set` returns `false` when over quota, and writes to disk on every call.

**Lookup and layout**

- `nova.lookup(zrm_code, limit)`:
  - `code` is 1–32 bytes; `limit` defaults to 8 and is clamped to 1–32.
  - Returns `{ {text, code_len, quality} }` with exact-length matches only, dict-plugin words first.
  - After 64 lookups per callback it returns `{}` silently.
- `nova.lookup_pinyin("ni hao", limit)` takes space-separated syllables.
- `nova.layout(ctx)` returns:
  - `id` (`zrm`, `quanpin`, `table` or a shuangpin plugin id) and `is_quanpin`, `is_shuangpin`, `is_table`.
  - `input`: the engine code.
  - `raw`: the letters the user actually typed.
  - `focused`, `cursor`, `covered_to` (contiguous byte coverage of `nova_tree` from 0, 1.0.6.3+), and `pending` (whether an unresolved trailing syllable is active, 1.0.6.3+).
- `nova.sp_to_zrm(keys, layout_id)` converts an even-length key string, or returns `nil`.
- `nova.sp_initial(key, layout_id)` returns a value like `"lV"`.
- `nova.sp_keys(layout_id)` returns a `{pair = zrm}` copy.

**Word tree**

- `nova.tree.blocks(ctx)` returns `{index, from, to, key, text, pinned, focused, overview, aux, typo, flags, alts = { {text, to, from, code} }}`.
- `nova.tree.add_alts(ctx, block_idx, alts, opts)` appends alternatives:
  - `block_idx` defaults to the last block.
  - Each alt is a string or `{text, from, to, code}`; `from`/`to` default to the block's own.
  - `code` replaces the **whole input string** when that alt is chosen. It must be lowercase Ziranma code.
  - Duplicates are dropped. `opts.max_alts` defaults to 9 (range 1–9) and counts existing alts.
  - `opts.open_overview` defaults to true. It applies only if no block is already focused or has the overview open. While focused, `add_alts` still attaches alts to existing blocks, but digit keys only select alts of the focused block.
  - **It returns `false` and adds nothing** if the input still contains an uppercase letter after removing the abbreviation placeholder `V` (quanpin, or shuangpin with 双拼简拼混输) (i.e. an aux code), or a backtick, or if any block is `aux` or `typo`. Treat `false` (or `info.pending` / `info.covered_to < #info.input`) as expected protection: degrade silently without clearing state or intercepting Space/Enter.
  - An individual alt is dropped if its `to`/`from` is not an integer, is <0 or >#input, or has `from >= to`.
- `nova.tree.clear(ctx)` requires `override_empty_tree`.

**Commit and clear**

- `nova.commit_text(text)` works only inside `on_key` and `on_idle`; elsewhere it returns `false`.
- `nova.clear_composition(ctx)` requires `clear_composition`. Calling it without the capability raises an error, which disables the plugin.
- **Non-hanzi / formatting actions (e.g. emoji, paired-symbol wrappers):** Nova's learning rules require `utf8.len(text) == syllable_count` and `nova_pins` assumes 1 char per syllable. Follow `emoji-suggest`: optionally preview via `add_alts`, then on explicit user command/selection in `on_key`, call `nova.commit_text(...)` **before** `nova.clear_composition(ctx)` (clearing first drops `nova_pending_prefix` when `pending-punctuation` is enabled) instead of persisting non-hanzi text in tree pins.
- Duplicate `settings.hotkey` or `settings.leader` (other than `none`/`off`) across enabled `on_key` hooks are logged as conflicts at load time.

**Idle and gating**

- `nova.request_idle(ctx, ms)`: 50–10000 ms, the smallest pending request wins. It returns `false` if the input is empty or this input has already idled.
  - **Call it from `on_filter`.** Requests made in `on_key`/`on_translate` are cleared once filtering starts.
- `nova.is_idle(ctx)`.
- `nova.set_alt_gate({auto_show, idle_ms})` is for gate plugins such as idle-reveal.
- `nova.alt_gate_allow(ctx)` returns `true` when a block is focused or no gate exists. It returns `false` if any gate has `auto_show=false`. Otherwise it returns `true` after the largest `idle_ms` pause; until then it schedules the pause and returns `false`.

**Sharing data**

- `nova.services.register(name, data)`: plain data only (strings, numbers, booleans and nested tables up to depth 8), deep-copied. Functions are refused and it returns `false`.
- `nova.services.unregister(name)`.
- `nova.services.get(name)` returns `{ {plugin_id, value} }` as copies.

### Sandbox and limits

- **Globals:** only `math` (without `randomseed`), `string`, `table`, `utf8`, `ipairs`, `pairs`, `next`, `tonumber`, `tostring`, `type`, `select`, `pcall`, `xpcall`, `error`, `assert` and `nova`.
  - Not available: `os`, `io`, `require`, `load`, `setmetatable`, `getmetatable`, `raw*`, `print`, `_G`.
  - The static check rejects `os.`, `io.`, `package.`, `debug.`, `require(`, `dofile(` and `loadfile(` outside comments and strings.
- **Per-callback limits:** the top-level chunk counts too.
  - 50,000 Lua instructions.
  - 256 host calls. Only `lookup`, `lookup_pinyin`, `layout`, `sp_to_zrm`, `sp_initial` and `sp_keys` count.
  - 64 lookups.
  - 8 MiB memory.
  - `string.rep` output of 64 KiB.
- **Errors:** any runtime error or limit breach disables the plugin until the next hot reload (toggling any plugin reloads them).
- **Latency budget:** 5 ms per callback. Return early on irrelevant input.

## Red lines

**Enforced by the sandbox:**

- `ctx` and candidates are read-only.
- `cands[1]` is protected in `on_filter`.
- `add_alts` refuses while aux codes or `x`/`t` blocks are present.
- `services` accepts data only.
- `commit_text` is scoped to `on_key`/`on_idle`.
- The limits above apply.

**Convention, which you must follow yourself:**

1. **Bail out immediately while aux or typo state is active.** At the top of every enhancement callback, with `info = nova.layout(ctx)`: if `info.input:gsub("V", ""):find("%u")` is true, or any `nova.tree.blocks(ctx)` entry has `aux` or `typo`, return without doing anything.
2. **Enhancements stay read-only side channels.** Query in `on_filter` and attach alternatives with `nova.tree.add_alts`.
   - Never inject high-`quality` candidates from `on_translate` to take first place.
   - Never reorder `cands[2..n]` without a reason.
   - Never try to add global single-initial abbreviation rules through `algebra`.
3. **Leave complete shuangpin input alone.** For shuangpin abbreviation hooks: when `not info.focused` and `raw` is a complete shuangpin string (even length and `nova.sp_to_zrm(info.raw, info.id) ~= nil`), add no cross-syllable abbreviation alternatives.
4. **Use `override_empty_tree` only for legitimate empty-tree cases**, such as promoting 了/的/吗 for a lone initial before any block exists.

## Checklist before handing over

- [ ] Folder name equals `id`; the type is the narrowest that works; `description` is one clear sentence; a Chinese `README.md` explains usage, triggers and caveats.
- [ ] No blank or comment lines in `keys.tsv`/`codes.tsv`; no comment lines in `table.tsv`; column order is correct for the type.
- [ ] Aux codes are exactly two letters; theme colors are quoted; keymap uses `keys.yaml` (not manifest `bindings`) and only allowed keys.
- [ ] `seal` was re-run after the last edit; `check … --quanpin scripts/nova_quanpin.txt` passes with no 错误.
- [ ] Hook: every enhancement callback starts with the aux/typo bail-out; `on_filter` returns `nil` or a list that keeps `cands[1]`; new candidates have `start`/`_end`; there is no `storage.delete`, no `os` and no date functions; capability-gated calls are declared; `request_idle` is called from `on_filter`.
- [ ] You told the user to import the `.novaplugin` and test it in their target layout (自然码, 全拼 or the specific shuangpin).
