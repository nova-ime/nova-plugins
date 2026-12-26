# pairsym 0.9.7.1.4（方案C + 官方 0.9.6.15 维护修复）

> 本版已通过离线回归（171/171）与真机定向验收（5/5）；未跑全量历史机器矩阵，已知边界见下文。
>
> **0.9.7.1.4 维护修复集成**：在完整保留 0.9.7.1.3（方案 C、focused 末块变体、`commit_on_select`、
> `close_commit`、`injection_scope`、1.0.6.3+ 安全降级）的前提下，移植官方市场维护版
> `nova-ime/nova-plugins` `0.9.6.15`（commit `c8b5dcd4ab6d8300fc90daaf721305d12317c4f7`）的 `on_key` 维护修复：
> 写作与 Markdown 两层均关闭时反斜线放行原生；`symbol = leader_pending and enabled_symbol(code)`；
> 仅在反斜线、leader 待定或有历史可撤销的 Backspace 时检查阻断；阻断态取消 leader（如有）并
> `return nil` 放行原生，不再消费反斜线、不吞普通映射字母、不拦截 Space/Backspace。
> 官方原始回归 `tests/pairsym.lua` 原样在本版 `hook.lua` 上通过。
>
> **0.9.7.1.3 方案 C 范围（0.9.7.1.4 保留不变）**：覆盖“非 focused + 偷懒末块”（沿用 0.9.7.1.2）以及新增的
> **“严格 `focus_ok` + 恰好一个 focused 块且为末块 + 单一条目/单一偷懒范围恰好覆盖该末块 +
> 已有整段首选包裹预览 + 非 leader_pending”**。满足时在保留当前首选包裹备选之后，按宿主
> 当时候选顺序，为该末块的原生 alts 追加对应的包裹版本（使用原生 `alt.text`，只替换末块
> 正文并应用同一对符号，整段 `from=0/to=#input`）。编号由宿主动态生成，不硬编码；遵守宿主
> `max_alts=9` 与已有原生 alt 数量，放不下时按顺序截断，不挤掉原生候选；与当前首选或已有
> alt 文本重复时去重。focused 下原生 1..N 数字仍交宿主，注入的整段包裹备选数字选中仍走
> `commit_text→clear_composition`（`commit_on_select=false` 或提交失败时交原生）。
> **方案 C 范围之外不改**：focused 非末块（保持 0.9.7.1.1 单整段备选、数字全原生）、显式范围、跨范围、
> 同范围/跨范围嵌套、原生数字 1..N、Space/Enter/Tab、leader 闭合状态机、
> `close_commit`、`commit_on_select` 默认值、`ctx.input`/LM。`on_key` 相对 0.9.7.1.3 的唯一功能改动
> 即上述官方 0.9.6.15 阻断/层开关放行契约（5 项旧“阻断态消费 `\`/命令键”断言按契约标 superseded 留档）。

把成对符号作为 **Nova 原生词块备选**提供。预览阶段只生成文本并调用
`nova.tree.add_alts`；上屏路径按入口分层：
- **数字键**：默认 `commit_on_select=true`，仅当选中本插件本次注入且文本/from/to/input
  完全匹配的整段符号备选时，由插件先 `nova.commit_text` 后 `nova.clear_composition`；
  其余数字、普通候选、改块/学词/撤回仍交 Nova 原生路径。
- **鼠标点击**：不经过 `on_key`，**`commit_on_select` 不覆盖鼠标**；鼠标选中符号备选
  仍走 Nova 原生 alternative/固定段/学词路径，仍可能触发原生 `reject` 原学词风险；
  风险敏感时优先用数字选择。
- **Space/Enter 与其余原生键**：保持放行；`close_commit` 默认 `false`，裸 `\` 只预览。

0.9.7.0 在作者新指南（plugin-guide pinned `2f621f0`）核对后做了三处最小改动：

1. **1.0.6.3+ `layout.covered_to/pending` 安全降级（旧宿主回退）**：输入非空时，
   待定音节或词块树未从 0 连续覆盖到 `#input` 一律按阻断处理：不登记命令、
   不推进范围、不代提交；旧宿主没有新字段时按同一语义从 `blocks` 计算覆盖。
   0.9.7.1.4 起按官方 0.9.6.15 维护契约：阻断期间 `\`、映射字母、Space/Backspace 均放行原生，
   若 leader 待定则取消 leader 并放行当前键；不登记命令、不推进范围、不代提交。
2. **`commit_on_select`（默认 `true`）**：仅当数字选中的是**本次输入里本插件
   成功注入、文本/from/to/input 完全匹配**的整段符号备选时，先
   `nova.commit_text(text)`，成功后再 `nova.clear_composition(ctx)`；
   其余数字全部交还原生。`commit_text` 返回 false/抛错时不清 composition、
   不消费数字，直接放行原生路径。`manifest` 声明 `capabilities: [clear_composition]`。
3. **`close_commit`（默认 `false`）**：仅在裸 `\` 且状态副本推演能完整闭合
   （无剩余未闭合条目、候选文本有效）时，先 `commit_text` 后 `clear_composition`；
   失败时回退到原 leader 预览，不输出字面反斜线。默认关闭，保持原预览与数字选择。

旧 id `wx-pairsym` 与 `pairsym` 是两份独立插件，不能同时启用。0.9.5.1 是保留的回退基线。
0.9.6.14 是上一版本地测试版；本版未重跑 0.9.6.11 的完整机器矩阵。

## 触发与消歧

- **`\` 后接映射键**：符号命令，默认先偷懒包裹当前末块，同时登记潜在显式起点；新备选立即写入当前树，随后用独立的 50 ms 刷新重建树并清除旧阶段备选。
- **单独的 `\`**：立即在状态副本上演算并显示闭合候选，不真正改动范围；选择候选、按 Space/Enter 或输入下一普通键时才正式确认。下一键是映射键则改为新符号命令，因此不依赖等待时间。
- 连续裸 `\` 可以无文字间隔地由内向外逐层闭合。
- 反斜杠在非阻断中文输入状态下作为引导键消费，由输入法用于包裹命令；当写作与 Markdown 两层均关闭、
  处于阻断态或英文/ascii_mode 时，反斜杠放行原生（此时可得到字面 `\` 或原生标点行为）。`/` 不参与插件，继续提供顿号。
- Option、Command、Ctrl、Shift 等修饰键组合完全交还 macOS 原生行为；插件不再消费 Option+L 或其他 Option 字母。

## 默认映射

### 写作层（默认开启）

| 操作 | 符号 |
|---|---|
| `\s` / `\d` | “…” / ‘…’ |
| `\j` / `\k` / `\l` | `<…>` / 《…》 / 〈…〉 |
| `\q` / `\w` / `\e` | `(…)` / （…） / 〔…〕 |
| `\b` | 【…】 |

### Markdown 层（默认关闭，层开启后生效）

| 操作 | 符号 |
|---|---|
| `\a` | `**…**` |
| `\t` | `~~…~~` |

行内代码首版不实现，`c` 未分配。

### 写作可选项（各设置默认关闭）

| 操作 | 符号 |
|---|---|
| `\v` | ［…］ |
| `\g` / `\h` | 「…」 / 『…』 |
| `\;` / `\'` | ASCII `"…"` / `'…'`，均无需 Shift |

## 范围语义

### 纯偷懒

```text
minfadian → \k → 选择《民法典》备选
```

### 显式范围

```text
正常的 → \k → minfadian → 裸 \ → 选择“正常的《民法典》”备选
```

符号命令先保留对末块的临时偷懒预览；继续输入并确认裸 `\` 后，改为包裹
“命令时的输入末尾 → 当前输入末尾”。

### 同范围由内向外包层

```text
minfadian → \k → \w → （《民法典》）
```

同范围、相同符号重复触发完全无操作，不登记隐藏起点（仅当存在末尾词块且该位置已有最外层范围时；空 composition 或尚无词块、只有未闭合显式起点时，连续同一符号命令仍各自登记，按「后命令为内层」处理）。

### 不同范围嵌套

```text
\k → 图解民法典 → \j → 裸 \ → 《图解<民法典>》
```

```text
\k → \w → 中国 → 裸 \ → 国家队管理办法 → 裸 \
→ 《（中国）国家队管理办法》
```

裸 `\` 按后进先出处理：接受刚成立的偷懒项、丢弃空锚点，然后至多真正闭合一个范围。
接受偷懒后，该项的潜在显式起点立即作废，防止空对和交叉范围。

## 取消与撤销

- leader 等待中按 Backspace：只取消这次反斜杠引导。
- 其他 Backspace 按**输入位置**处理：组合键视为当时所在位置的虚拟字符；只有最新历史动作的位置和输入文本都与当前一致时，插件才撤销该动作。
  组合键之后已有普通字符时，Backspace 交还 Nova 原生删字，直到退至组合键原位置；同位置连续命令仍按后进先出逐次撤销。
  光标位于输入中段或焦点块（`layout.focused`，即 `nova_cursor` 非空，或 `layout.cursor ≠ #input`）时，Backspace 交还 Nova 原生删字（0.9.6.10 起，依据宿主 `nova_hooks.lua` 的 `layout.cursor/focused` 语义）。若布局已无焦点但树块仍残留 `focused`，每个输入代次至多请求一次停顿刷新，待树重建后再挂备选。
- Escape：清除本插件范围状态，保留普通 composition。
- Space/Enter 不拦截，也不会自动选择树内备选；未用数字或鼠标选择时，提交 Nova 原生首选。

## 设置与层级

Nova 插件管理器根据 manifest 自动提供开关，修改后即时热重载：

- 写作层默认开，Markdown 层默认关；
- 两层可独立开启/关闭，也可同时开启；
- 两层默认键位及可选键位均无交集；
- 五个写作可选项分别设置，默认关闭。
- `commit_on_select` 默认开启（数字直出符号备选，防非纯汉字固定段/学词路径）；`close_commit` 默认关闭（裸 `\` 直出，保留预览）。

## 安全与显示边界

1. 不改写 `ctx.input`；仅在 `commit_on_select`（默认开启）命中本插件注入的整段符号备选，
   或 `close_commit`（默认关闭）命中完整闭合时，按官方 `emoji-suggest` 范式调用
   `nova.commit_text` → 成功后 `nova.clear_composition`，并声明 `clear_composition` 能力。
2. `on_key` 只使用与当前 input 一致的 filter 快照；树过期时在下次 filter 补登记，失败不猜文本。
3. 当前树必须连续覆盖输入，所有符号边界必须落在词块边界；范围交叉、越界或无法覆盖时不挂备选。
   1.0.6.3+ 优先读 `layout.covered_to/pending`，旧版字段缺失时从 `blocks` 回退计算覆盖。
4. 辅助码、反引号、table、focused、aux/typo、pending 或树未覆盖状态只暂停预览，不顺手清除范围状态。
   0.9.7.1.4 起处于这些阻断态时，`\`、leader 待定键、有历史时的 Backspace 只取消 leader（如有）并放行原生
   （`return nil`），不调用符号命令也不开始 leader；普通映射字母（非 leader 待定）同样不拦截。
5. 开放范围可只显示左符号；应在所需范围全部闭合后选择最终备选。
6. 空 composition 可登记显式起点，但 Nova 没有词块时无法显示树内预览；输入首个词块后出现可见状态。
7. 数字拦截严格校验 `input`、`from/to == 0..#input`、`alt.text` 与本次注入签名；不满足即放行。
   `commit_text` 失败时不清 composition、不消费数字。已知限制：当前宿主未把
   `number_one_commits` 编号起点暴露给插件，若同时启用该键位插件，数字可能按原生映射被放行
   （不会误清 composition，但可能残留原生固定段/学词路径）；该组合需真机确认。
8. 本轮验证以末尾追加输入为主；0.9.6.10 仅对光标中段 Backspace 交还原生删字做过专项验证，
   其余中段按键（leader、Space/Enter、鼠标、选区）、光标中途移动、块内编辑和 ISO/JIS 键盘
   不作已验证承诺。
9. 0.9.6.8 移除输入热路径中的诊断写盘；blocked 或快照不新鲜时只取消 leader，修饰键（含 Command）
   放行原生行为并取消 leader，不暗中推进范围。

## 已知限制：未确定音节与焦点块

- **未确定音节（全拼尾字母待补全，或被宿主标为 typo 的末尾原样字母块）、词块树未连续覆盖输入
  以及焦点块（Tab/点击后某块高亮）状态下，新的 `\w`、裸 `\` 等命令不登记、无新符号预览。**
  这是按设计的安全拒绝：不写 `entries/ranges`、不改输入、不吞字；0.9.7.1.4 起阻断态下映射字母、`\`、
  Space/Backspace 均交还原生。1.0.6.3+ 优先用 `layout.pending/covered_to` 判定，旧版按 `blocks` 覆盖回退。
- 该现象当前判定为 **LIKELY_NON_BLOCKING 已知限制**，仍需受控真机复现把按键瞬间的 `ctx.input`、
  `nova_tree` flags、`layout.focused/pending/covered_to` 记录下来确认；在复现完成前不宣称已实锤。
- Space/Enter 仍走 Nova 原生路径提交完整文本；Escape 只清插件状态；Backspace 在 leader 待定时只取消引导。
  继续输入使音节确定，或选一个候选退出焦点后，预览恢复。
- **手动切块后的焦点块局部包裹未实现**：`\` 只作用于末尾已成型词块或显式范围的连续覆盖，
  不针对手动切分后的焦点块做单独包裹。
- **数字选中符号备选**：默认 `commit_on_select=true` 时只拦截本插件本次注入且完全匹配的整段备选，
  通过 `commit_text` 后 `clear_composition` 避免非纯汉字走原生固定段/学词退回路径；其余数字原生。
  `close_commit` 默认 `false`，关闭时裸 `\` 只预览，不直接上屏。
- **鼠标点击不覆盖**：鼠标选备选不经过 `on_key`，`commit_on_select` 不会拦截鼠标；鼠标选中符号
  备选仍走 Nova 原生 alternative/固定段/学词路径，仍有误 `reject` 原学词风险；风险敏感时优先数字。

## 反斜线字面输出排查记录

0.9.7.1.4 更新：为与官方 0.9.6.15 维护契约一致，`on_key` 现明确存在返回 `nil`（放行原生）的反斜线路径：
`ascii_mode` 为真、任一修饰键（含 `super`）为真、release 事件且 `leader_pending=false`、写作与 Markdown
两层均关闭、或 `blocked` 阻断态（此时同时取消 leader）。在插件启用、非阻断中文 composition、至少一层开启、
按下事件且无修饰键时，`\` 仍被消费并返回 `true` 进入引导/闭合逻辑；非阻断态下不直接输出字面 `\`。

## 官方维护修复来源与署名

- 官方市场维护版：`nova-ime/nova-plugins` `plugins/pairsym` `0.9.6.15`，commit
  `c8b5dcd4ab6d8300fc90daaf721305d12317c4f7`（2026-12-21，`feat(market): 收录 Hypnogamma 投稿的成对符号 pairsym 0.9.6.15 (#6)`）。
- 官方维护说明（原样保留署名信息）：Nova 市场维护版 0.9.6.15 基于
  [Hypnogamma 的投稿 0.9.6.14](https://github.com/Hypnogamma/pairsym/releases/tag/v0.9.6.14)，
  修复部分状态下普通字母被拦截及关闭两层后仍拦截反斜杠的问题，更新操作说明与按键回归 `tests/pairsym.lua`。
- 0.9.7.1.4 仅移植上述 `on_key` 维护修复（含两层开关检查、`leader_pending and enabled_symbol(code)`、
  阻断检查范围及阻断时 `leader_pending=false` + `return nil`），其余状态机、范围推演与方案 C 代码未改。

## 许可证

本插件以 **GPL-3.0-only**（SPDX 标识）发布，作者 `nova-wanxiang-kit`。完整许可证全文见 `LICENSE.txt`（GNU GPL v3 官方文本，来源 `https://www.gnu.org/licenses/gpl-3.0.txt`，SHA-256 `3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986`）。0.9.6.13 及更早的 `wx-pairsym` 包为 MIT；本包起改为 GPL-3.0-only。

## 安装与验证

- 推荐通过 Nova 插件管理器导入 `.novaplugin`；直接替换安装目录后必须重启输入法。
- 上游 `seal + check` 只证明封装和静态规则，不代表真机行为通过。
- 真机验收至少覆盖：原生对照、全部默认映射、两种嵌套、并列多范围、连续闭合、取消、设置组合和空对断言。

## 致谢与来源

本插件的成对符号交互及部分映射设计参考
[AMZ 万象拼音方案](https://github.com/amzxyz/rime-wanxiang)，
原项目采用 [Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/) 许可证。

本插件面向 Nova 的词块树和 Plugin API 独立实现，调整了触发方式、范围状态、
位置撤销及安全边界，并非万象官方插件。原项目按“原样”提供且不附带担保；
本插件产生的问题不应归因于万象项目。
