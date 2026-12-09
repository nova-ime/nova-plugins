# 深入浅出 Nova 插件开发指南

本文面向插件作者与 AI Agent，介绍 Nova 星语输入法（`v1.0.6+`）的插件设计哲学、11 种插件类型的选型与最小示例、`hook.lua` 沙盒模型，以及本地开发与打包闭环。

---

## 一、核心设计哲学

Nova 的插件系统遵循三条核心原则：

1. **数据优先（Data-First）**：除 `hook` 外的 10 种插件都是**纯数据**（TSV 码表、YAML 配置或 GGUF 模型权重）。非 `hook` 插件目录中禁止出现 `.lua`、`.py`、`.sh` 或任何可执行文件，导入时直接拒绝；`.gguf` 与 `.json` 文件仅允许出现在 `model` 插件中。
2. **受限沙盒（Sandboxed Hooks）**：需要动态逻辑时才使用 `hook` 插件。`hook.lua` 运行在 `nova_hooks.lua` 提供的严格沙盒中，无 OS / IO 访问权限，传入只读 `ctx` 与 `Candidate` 代理，且每次调用受 **50,000 条累计指令上限**、**256 次宿主调用上限**与 **64 次词典查询上限**保护。
3. **热加载与零重部署（`nova_plugins_gen` Hot Reload, Zero Redeploy）**：导入、删除或开关插件时，Nova 会递增会话属性 `nova_plugins_gen`。Lua 引擎检测到代次变化后自动重载，无需重启系统或重新部署方案。

此外，插件目录采用跨平台统一格式（macOS 与 Windows 通用），并通过 `manifest.yaml` 中的 `files:` SHA-256 摘要校验确保文件完整性。

---

## 二、选型速查：什么时候用哪种插件？

优先选择**语义最窄、纯数据**的插件类型，只有静态数据无法表达时才使用 `hook`：

| 插件类型 | 心智模型 | 必须文件 | 适用场景 |
|---|---|---|---|
| `phrase` | 编码 → 固定短语 | `phrases.tsv` | 邮箱、签名、常用代码块、快捷模板 |
| `dict` | 词 + 拼音 / 英文单词 → 词库条目 | `words.tsv` | 中/英文专业术语、人名地名、网络流行词（支持 `lang: zh \| en`） |
| `theme` | 外观与配色声明 | `theme.yaml` | 浅色/深色主题、候选窗配色与圆角字号定制 |
| `keymap` | 快捷键覆盖 | `keys.yaml` | 选重键、翻页键、词块操控与状态切换键绑定 |
| `shuangpin` | 两键 → 音节映射表 | `keys.tsv` | 自定义双拼方案（如自然码、智能ABC、国标等风格） |
| `aux` | 单字 → 双字母辅助码 | `codes.tsv` | 形码辅助筛字（全拼与双拼均可使用） |
| `table` | 编码 → 字词（形码） | `table.tsv` | 五笔、仓颉等纯形码输入方案 |
| `algebra` | 全拼与双拼模糊音/拼写等价规则 | `rules.tsv` | 自定义声母、韵母、整音节模糊音映射（支持 `mode: append \| replace`） |
| `punct` | 符号与标点分类表 | `symbols.yaml` | 自定义 `/<小写分类>`（不可 `o`/`u` 开头）符号表扩展 |
| `model` | 第三方本地语言模型 | `model.gguf` | 自定义 GPT-2 / Llama / Qwen 架构 GGUF 整句模型 |
| `hook` | 沙盒化 Lua 回调 | `hook.lua` | 动态计算、只读 `ctx`/`Candidate` 代理、显式 `capabilities`、候选增补、上屏联动 |

---

## 三、`manifest.yaml` 与 `README.md` 规范

每个插件目录下必须有 `manifest.yaml`，且**目录名必须与 `id` 一致**。

> 注意：`manifest.yaml` 使用 Nova 的轻量 YAML 子集（Swift / Python / Lua 共用同一手写解析器）：
> - 顶层 `key: value`，支持行内列表 `[a, b]` 与行内映射 `{a: b}`
> - 子层缩进**严格使用 2 个空格**（禁止使用 Tab）
> - `#` 开头或空格后的 `#` 为注释

**必填字段**：`id`、`type`、`name`、`version`、`author`、`license`、`files`。  
**通用可选字段**：`description`、`homepage`、`source`、`min_nova`（例如 `1.0.6`）、`api_version`（`1` 或 `2`）、`settings`。  
**顶层字段白名单**：三端校验器按插件 `type` 严格校验顶层字段白名单，未知字段直接报错拒绝导入：
- `shuangpin`：`semicolon`、`keymap`、`unreachable`
- `aux`：`label`
- `table`：`max_code_len`、`alphabet`、`delimiter`
- `dict`：`lang`（`zh` 或 `en`，默认 `zh`）
- `theme`：`appearance`
- `keymap`：`bindings`
- `hook`：`priority`（`-1000..1000` 整数，默认 `0`）、`hook_point`、`capabilities`（`clear_composition`、`override_empty_tree`）
- `algebra`：`mode`（`append` 或 `replace`，默认 `append`）
- `model`：`arch`、`role`、`tokenizer`、`context`、`tau`、`repick_tau`、`reranker_weight`、`eval`、`charmap`、`rare`
- `phrase`、`punct`：无额外顶层字段。  
**约束**：`id` 须满足 `^[a-z0-9_-]{1,64}$`，且 `quanpin` 为 Nova 保留字，不可用作插件 `id`。

### 编写 `description` 与 `README.md`（作者与 AI Agent 最佳实践）

所有类型的插件均支持附带一份可选的 `README.md`（必须为合法 UTF-8 文本，大小不超过 **256 KB**，并与其他文件一样写入 `manifest.yaml` 的 `files:` SHA-256 校验列表）。Nova 的独立插件管理器窗口会直接渲染 `description` 与 `README.md`。

**对于插件作者与 AI Agent**：每次新建或更新插件时，都应做到：
1. 在 `manifest.yaml` 中填写清晰简明的一句话 `description`（说明插件作用、触发方式或适用人群）。
2. 在插件根目录编写 `README.md`，写明功能简介、使用示例/触发方式、配置说明与注意事项，并在封装/校验时将其纳入 `files:`。

---

## 四、11 种插件类型详解与最小示例

### 1. `phrase`（快捷短语）

- **心智模型**：输入特定小写 ASCII 编码，直接展开为固定短语。
- **必须文件**：`phrases.tsv`（UTF-8，每行 `<短语>\t<小写 ASCII 编码>`，`#` 开头与空行忽略）。

```yaml
# manifest.yaml
id: demo-phrase
type: phrase
name: 示例快捷短语
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.5.5
files:
  phrases.tsv: <sha256>
```

```tsv
# phrases.tsv
你好，欢迎使用 Nova 星语输入法！	nhnova
hello@example.com	myemail
```

### 2. `dict`（自定义词库）

- **心智模型**：向中文拼音词库或英文词库补充词条。
- **可选 manifest 字段**：`lang`（`zh` 或 `en`，默认 `zh`）。
- **必须文件**：`words.tsv`（UTF-8，空行与 `#` 开头注释行忽略，至少 1 条有效词条）：
  - `lang: zh`（默认）：每行 `<词>\t<空格分隔小写拼音>[\t<非负整数权重>]`，字数必须与音节数一致。
  - `lang: en`：每行 `<英文单词>[\t<非负整数权重>]`，单词匹配 `^[A-Za-z][A-Za-z0-9'.-]{0,63}$`。

```yaml
# manifest.yaml
id: demo-dict
type: dict
name: 示例词库
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
lang: zh
files:
  words.tsv: <sha256>
```

```tsv
# words.tsv (lang: zh)
星语输入法	xing yu shu ru fa	1000
热重载	re chong zai	800
```

### 3. `theme`（外观主题）

- **心智模型**：声明候选窗外观、字体、圆角与配色，必须包含 `name:` 字段。
- **必须文件**：`theme.yaml`（非空 UTF-8 YAML，且含 `name:`；禁止使用 Tab 缩进与未知字段）。
  - 允许的顶层字段：`version`、`name`（必填）、`author`、`appearance`（`light` 或 `dark`）、`font`（`face`、`mono`、`size`）、`shape`（`card_radius`、`chip_radius`、`edge`、`chip_padding`、`column_gap`、`row_height`、`chip_height`）、`colors`（`blue`、`purple`、`orange`、`green`、`chip_text`、`focus`、`focus_text`、`alt_fill`、`alt_hover`、`card`、`text`、`dim`、`share`、`branch`）。
- **可选 manifest 字段**：`appearance`（`light` 或 `dark`）。

```yaml
# manifest.yaml
id: demo-theme
type: theme
name: 示例主题
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
appearance: light
files:
  theme.yaml: <sha256>
```

```yaml
# theme.yaml
version: 1
name: 晴空蓝
author: Nova Community
appearance: light
colors:
  card: "#F8FAFC"
  text: "#0F172A"
  focus: "#2563EB"
  focus_text: "#FFFFFF"
```

### 4. `keymap`（键位映射）

- **心智模型**：声明快捷键或修饰键映射，用于定制交互按键。
- **必须文件**：`keys.yaml`（非空 UTF-8 YAML，**禁止使用 Tab 缩进**）。
- **可选 manifest 字段**：`bindings`。
- **支持的 21 种 `bindings` 动作**（格式 `<按键>: <动作>[:<方向>]`）：
  - `letter`（`±1`，逐字母移动光标）、`syllable`（`±1`，按音节移动光标）、`focus`（`±1`，切换焦点词块）、`resize`（`±1`，伸缩焦点词块）
  - `toggle_ascii`（中/英文切换）、`toggle_punct`（中/英文标点切换）、`toggle_full_shape`（全/半角切换）
  - `page`（`-1` 上一页 / `1` 下一页）、`select_char`（以词定字：`-1` 首字 / `1` 末字）
  - `commit`（上屏当前首选）、`select_num`（`1..9`，按序号选备选）、`delete_word`（删词/遗忘用户偏好）
  - `home`（光标移到句首）、`end`（光标移到句尾）、`cycle_alt`（`±1`，在焦点块备选中上下循环）
  - `backspace` / `delete_char`（删光标前 / 后一个字母）、`cancel`（清空输入）、`kill_line`（删掉光标到末尾的字母）
  - `transpose`（交换光标两侧的字母，光标在末尾时交换最后两个）、`kill_block`（`-1` / `1`，删光标前 / 后那个词块的字母）
- **按键安全规则**：
  - 所有可打印按键（字母、数字、标点符号）以及 `space`、`enter`、`backspace`、`tab`、`escape` **必须**搭配 `ctrl` 或 `alt` 修饰键；
  - **拒绝**仅带 `shift` 的修饰组合（如 `shift+space`、`shift+a`）；
  - 功能键 `f1`–`f12` 允许不带修饰键裸绑；
  - 插件绑定默认仅在**输入中（composing）**生效；`toggle_ascii`、`toggle_punct`、`toggle_full_shape` 在**空闲态**仅允许功能键（`f1`–`f12`）或双修饰键组合（`ctrl+alt`、`ctrl+shift`、`alt+shift`）触发，单修饰键组合空闲时不生效，避免抢占系统快捷键；
  - `keys.yaml` 中禁止使用 Tab 缩进。

```yaml
# manifest.yaml
id: demo-keymap
type: keymap
name: 示例键位映射
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
files:
  keys.yaml: <sha256>
```

```yaml
# keys.yaml
focus: alt
bindings:
  f2: toggle_ascii
  ctrl+shift+.: toggle_punct
  ctrl+shift+space: toggle_full_shape
  alt+minus: page:-1
  alt+equal: page:1
  ctrl+bracketleft: select_char:-1
  ctrl+bracketright: select_char:1
  f8: commit
```

### 5. `shuangpin`（双拼方案）

- **心智模型**：Nova 内部统一使用自然码编码；双拼插件就是一张「两个键 → 全拼单音节」的映射表。
- **必须文件**：`keys.tsv`（每行 `<两个键>\t<音节>`，键为 `a–z` 或 `;`，首键不能为 `;`；`ü` 写成 `v`；需覆盖全部音节）。
- **可选 manifest 字段**：`semicolon`（用到 `;` 键时须设为 `true`）、`keymap`、`unreachable`。

```yaml
# manifest.yaml
id: my-shuangpin
type: shuangpin
name: 自定义双拼
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.5.5
semicolon: false
files:
  keys.tsv: <sha256>
```

```tsv
# keys.tsv（节选）
aa	a
ac	ao
uk	shuai
```

### 6. `aux`（辅助码表）

- **心智模型**：为每个汉字提供 1–2 位小写字母辅助码（Nova 中形码筛字为两个小写字母），用于重码筛选。
- **必须文件**：`codes.tsv`（每行 `<单字>\t<双字母辅助码>[,<双字母辅助码>…]`；避开 Windows 保留设备名 `AUX`）。导入校验要求覆盖常用词库 99% 以上出现次数。

```yaml
# manifest.yaml
id: aux-custom
type: aux
name: 示例辅助码
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.5.5
files:
  codes.tsv: <sha256>
```

```tsv
# codes.tsv（节选）
你	re
好	nz,nv
```

### 7. `table`（形码方案）

- **心智模型**：纯形码映射表（如五笔、仓颉等），直接将编码映射为字词。
- **必须文件**：`table.tsv`（每行 `<编码>\t<字词>`，正式方案需至少 100 条词条）。
- **可选 manifest 字段**：`max_code_len`（1–6）、`alphabet`（默认 `a–y`）、`delimiter`（默认 `;`）。

```yaml
# manifest.yaml
id: my-table
type: table
name: 示例形码
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.5.5
max_code_len: 4
alphabet: abcdefghijklmnopqrstuvwxy
delimiter: ;
files:
  table.tsv: <sha256>
```

```tsv
# table.tsv（节选）
a	工
aa	式
```

### 8. `algebra`（全拼与双拼拼写/模糊音规则）

- **心智模型**：为全拼（`quanpin`）及全部双拼方案（内置与第三方双拼插件）提供自定义模糊音或拼写等价规则，与内置规则协同生效。
- **可选 manifest 字段**：`mode`（`append` 追加，默认；或 `replace` 覆盖之前加载的规则）。
- **必须文件**：`rules.tsv`（UTF-8，空行与 `#` 注释忽略，至少 1 条规则；每行 `<kind>\t<from>\t<to>[\t<cost>]`）。
  - `<kind>`：`initial`（声母）、`final`（韵母）或 `syllable`（整音节）。
  - `<from>`、`<to>`：小写 ASCII 拼音（`[a-z]+`），双向生效。
  - `<cost>`：可选正数代价，默认为 `1`。

```yaml
# manifest.yaml
id: demo-algebra
type: algebra
name: 南方常见模糊音
description: 为全拼与双拼添加 z/zh、c/ch、s/sh 与 n/l 双向模糊音
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
mode: append
files:
  README.md: <sha256>
  rules.tsv: <sha256>
```

```tsv
# rules.tsv
initial	z	zh	1
initial	c	ch	1
initial	s	sh	1
initial	n	l	1.2
```

### 9. `punct`（符号与标点分类表）

- **心智模型**：扩展符号分类表，输入 `o<分类>` 即可候选对应符号列表，支持热加载免重启。
- **必须文件**：`symbols.yaml`（UTF-8 YAML，至少 1 条有效映射）。
  - 顶层键名必须为 `/<小写字母>`（匹配 `^/[a-z]{1,16}$`），且**不能以 `o` 或 `u` 开头**（禁止 `/o...`、`/u...`，避免与 Nova 保留引导前缀冲突）。

```yaml
# manifest.yaml
id: demo-punct
type: punct
name: 示例符号表
description: 扩展常用数学与箭头符号分类
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
files:
  symbols.yaml: <sha256>
```

```yaml
# symbols.yaml
'/jt': ["→", "←", "↑", "↓", "↔"]
'/fh': ["§", "※", "★", "☆"]
```

### 10. `model`（第三方语言模型，`1.0.6+`）

- **心智模型**：打包第三方 GGUF 本地语言模型，供 Nova 在本地整句推理时切换使用。模型插件默认**关闭**，需用户在插件管理器确认后手动开启。
- **必须文件**：`model.gguf`（非空，文件头前 4 字节必须为 ASCII `GGUF`）。
- **文件扩展名限制**：`.gguf` 与 `.json`（如分词器）**仅允许**在 `type: model` 插件中出现；脚本和可执行文件一律禁止。
- **可选 manifest 字段**：
  - `arch`：`gpt2`、`llama`、`qwen2`、`qwen3` 或 `qwen35`（默认 `gpt2`）。Nova 按 `arch` 与词表自动选择推理模式：
    - **模式 A（字对齐束搜索）**：`gpt2` / `llama` 且词表按汉字对齐（如 gpt2-chinese，或「单字 + ASCII BPE」的 llama 类词表）。每次按键更快。
    - **模式 B（整句重排）**：Qwen2.5 / Qwen3 / Qwen3.5 / MiniCPM / Llama-3.2 这类通用 BPE 词表的模型（`qwen2`、`qwen3`、`qwen35` 以及通用 BPE 的 `llama`）。无需改词表即可使用，但每次按键更慢。
    - 训练与转换见 [model-training.md](model-training.md)。
  - `tokenizer`：分词器相对文件名（必须在 `files:` 中列出）。
  - `context`：正整数，模型上下文长度。
  - `tau`、`(0, 1)` 之间的浮点数；`repick_tau`、`(0, 1)` 之间的浮点数。
  - `role`：`primary`（默认，主模型）或 `reranker`（重排模型，见下文）。
  - `reranker_weight`：`0`–`5` 的数字，仅 `role: reranker` 时有意义，见下文。
  - `eval`：作者自报评测成绩映射（`dataset`、`exact`、`strict`）。

```yaml
# manifest.yaml
id: demo-model
type: model
name: 示例轻量语言模型
description: 面向日常聊天的 Llama 架构量化整句模型
version: 1.0.0
author: Nova Community
license: Apache-2.0
min_nova: 1.0.6
arch: llama
tokenizer: tokenizer.json
context: 512
tau: 0.35
repick_tau: 0.8
eval:
  dataset: nova-eval v1
  exact: 0.8298
  strict: 0.7955
files:
  README.md: <sha256>
  model.gguf: <sha256>
  tokenizer.json: <sha256>
```

#### 重排模型（`role: reranker`，实验）

模型插件分两种角色，靠 `role` 字段区分：

| `role` | 作用 | 同时能开几个 |
|---|---|---|
| `primary`（默认） | 主模型：每次按键实时出整句 | 1 个 |
| `reranker` | 重排模型：手停后对主模型给出的候选整句再排一次 | 1 个 |

两种角色各自单选，可以同时开 1 个主模型 + 1 个重排模型；没开主模型插件时，重排模型配合内置 Nova-1 使用。官方不提供重排模型，这个角色开放给社区自行训练和分享。

**什么时候会触发重排**（全部满足才会跑）：

- 主模型走的是**字对齐束搜索模式**（内置 Nova-1、Lite，或 `gpt2` / `llama` 逐字词表模型）。主模型是通用 BPE 词表（整句重排模式）时，重排模型不会被调用。
- 当前输入至少 **3 个音节**。
- 没有带辅助码的词块，也没有正在聚焦（`Tab` 选中）的词块。
- 手停约 **120 ms**。打字过程中重排一律不跑，按键延迟不受影响；模型推理在后台线程进行，优先用 GPU。

**重排做什么：** 以主模型的首选整句为基准，扩出最多 36 条候选整句，用重排模型结合最多 180 字上文打分，再和主模型分数、读音信号融合，决定是否换首选。

**重排改不动的东西**（和主模型同一套保护）：

- 句末真词保护：输入末尾、右边还没打字的多字词典词，不会被词表外的散字组合顶掉。
- 辅助码和用户手动选过的词块固定不动。
- 重排只改候选排序，不改输入串，不影响增强钩子插件。

**`reranker_weight`（可选，0–5，默认 1.0）：** 当前版本只在**未命中内置校准融合**时生效（例如 `qwen35` 这类混合架构重排模型），此时它是主模型分数在融合里的权重：越大越偏向主模型原判，`0` 表示几乎完全听重排模型的。其他情况下 Nova 使用按官方评测集校准的固定融合权重，这个字段会被忽略。

**作者建议：**

- 重排模型可以比主模型大得多，因为它只在停顿时跑；但请在 `README.md` 里写清体积、需要的内存，以及在 CPU-only 机器上的停顿耗时。
- 用 `eval` 自报成绩时，请同时给出「只开主模型」和「主模型 + 你的重排模型」两组数字，方便用户判断值不值得装。

```yaml
# manifest.yaml（重排模型示例）
id: demo-reranker
type: model
role: reranker
name: 示例重排模型
description: 停顿时对整句候选重新排序的社区重排模型
version: 1.0.0
author: Nova Community
license: Apache-2.0
min_nova: 1.0.6
arch: qwen3
tokenizer: tokenizer.json
reranker_weight: 1.0
files:
  README.md: <sha256>
  model.gguf: <sha256>
  tokenizer.json: <sha256>
```

### 11. `hook`（Lua 钩子，Plugin API v2）

- **心智模型**：当静态码表无法满足需求（如动态生成文本、双拼纠错/简拼扩展、一键快捷键上屏、上屏记忆、停顿自动刷新候选）时，通过 `hook.lua` 接入沙盒化回调。
- **必须文件**：`hook.lua`（UTF-8 Lua 文件，返回一个包含可选回调的表）。
- **可选 manifest 字段**：
  - `api_version`：`1` 或 `2`（默认 `2`）。
  - `priority`：`-1000` 到 `1000` 之间的整数（默认 `0`，数值越大越先执行）。
  - `hook_point`：限定挂载回调名（列表或逗号分隔字符串，支持 `key`/`translate`/`filter`/`commit`/`idle` 或 `on_*`）。
  - `capabilities`：显式能力声明，仅允许 `clear_composition`（允许调用 `nova.clear_composition(ctx)`）与 `override_empty_tree`（允许在 `nova_tree` 为空时改写 `cands[1]`）。
  - `settings`：声明式插件设置 UI（见下节）。

---

## 五、声明式插件设置（`settings`）与 `hook.lua` 沙盒模型（Plugin API v2）

### 1. 声明式插件设置（`manifest.yaml` `settings:`）

插件可在 `manifest.yaml` 中声明 `settings:`（严格保持 2 空格子层缩进，每项为单行 `{...}` 映射），Nova 的 macOS 与 Windows 插件管理器会自动渲染原生勾选框、滑块与下拉菜单，修改即时写入 `<用户目录>/plugin_settings/<id>.tsv` 并热重载：

```yaml
settings:
  auto_show: {type: bool, label: "自动显示新增备选", default: true}
  idle_delay: {type: slider, label: "停顿时间", min: 0, max: 5, step: 0.5, default: 2.0, unit: "秒", hint: "0 秒立即显示"}
  hotkey: {type: select, label: "一键直发热键", options: "f8:F8 键|f9:F9 键|none:关闭", default: "f8"}
```

支持三种控件类型：
- `bool`：`default` 为 `true` 或 `false`，在 `nova.settings.<key>` 中读取为布尔值。
- `slider`：必填数字 `min`、`max`、`default`（满足 `min <= default <= max` 且 `min < max`），可选正数 `step`、单位 `unit`、说明 `hint`；读取为数值。
- `select`：`options` 格式为 `值1:显示名1|值2:显示名2`，`default` 须在值列表中；读取为字符串。

### 2. 支持的五个回调

`hook.lua` 应返回一个 table，按需实现以下任意回调：

- `on_key(key, ctx)`：按键事件到达时触发。返回 `true` 表示消费该按键（`kAccepted`），返回 `nil` 或 `false` 表示放行（`kNoop`）。可配合 `nova.commit_text(text)` 实现一键直发上屏。
- `on_translate(input, seg, ctx)`：编码翻译阶段触发。可返回候选词列表（支持字符串或 `{ text = "...", comment = "...", quality = ... }` 表），未匹配时请直接返回 `nil`。
- `on_filter(candidates, ctx)`：候选词过滤阶段触发（排在词块树 `nova_tree` 与语言模型之后）。可返回新候选列表，或使用 `nova.tree` 向指定词块追加纠错/简拼/缩写备选。
- `on_commit(text, ctx)`：用户上屏文本时触发，适合配合 `nova.storage` 做缩写偏好或常用语记忆。
- `on_idle(ctx)`：当钩子在输入中调用了 `nova.request_idle(ctx, delay_ms)` 且用户停下打字满 `delay_ms` 毫秒时触发；触发后引擎自动重跑过滤流水线，此时 `nova.is_idle(ctx)` 为 `true`。

### 3. 沙盒提供的只读 `nova` API（v2）

- **基础与配置**：
  - `nova.id`、`nova.dir`、`nova.read_file(relpath)`：读取插件包内只读数据文件（阻止 `..` 穿越与绝对路径）。
  - `nova.settings` / `nova.get_setting(key, fallback)`：只读访问当前插件合并用户修改后的设置值。
- **受控键值持久化（`nova.storage`）**：
  - `nova.storage.get(key)`、`nova.storage.set(key, value)`（传 `nil` 删除）、`nova.storage.all()`。
  - 独立存储于 `<用户目录>/plugin_data/<id>.tsv`，单插件上限 1,000 个键、单值 4 KB、总计 64 KB。
- **词典查询与双拼映射**：
  - `nova.lookup(zrm_code, limit)` / `nova.lookup_pinyin(pinyin_str, limit)`：查询主词库、用户词库与已启用 `dict` 插件（单次回调上限 64 次查询）。
  - `nova.layout(ctx)`：返回 `{ id, is_quanpin, is_shuangpin, is_table, raw, input, focused, cursor }`。
  - `nova.sp_to_zrm(str, layout_id)`、`nova.sp_initial(ch, layout_id)`、`nova.sp_keys(layout_id)`：自动按用户当前双拼方案（自然码及任意内置或第三方双拼插件）转换两键音节与单声母简拼码。
- **词块树与交互控制**：
  - `nova.tree.blocks(ctx)`：解析当前 `nova_tree` 词块列表。
  - `nova.tree.add_alts(ctx, block_index, alts, opts)`：向指定词块追加备选（支持 `{ text, from, to, code }`，带 `code` 时选中会自动修正输入串并重解整句）。
  - `nova.commit_text(text)`：在 `on_key` / `on_idle` 中直接上屏文本。
  - `nova.request_idle(ctx, delay_ms)` / `nova.is_idle(ctx)`：注册停顿刷新计时（`50–10000 ms`）并判断是否已进入停顿态。
  - `nova.set_alt_gate({ auto_show = bool, idle_ms = number })` / `nova.alt_gate_allow(ctx)`：全局扩展备选停顿门控。门控插件（如 `plugins/idle-reveal`）在加载时调用 `nova.set_alt_gate(...)` 注册用户设定的自动显示开关与停顿毫秒数；各原子增强插件（如 `abbrev-memory`、`sp-jianpin`、`sp-typo-adjacent`、`sp-typo-swap`、`sp-tail-initial`）只需在 `on_filter` 入口检查 `if not nova.alt_gate_allow(ctx) then return cands end` 并声明 `on_idle = function() end`，即可零耦合共享统一的停顿刷新与聚焦放行策略（当未安装门控插件或当前存在焦点词块时，`nova.alt_gate_allow(ctx)` 自动放行返回 `true`）。
  - `nova.now_ms()`：单调毫秒，只能用于计算间隔，不可持久化（宿主机提供单调时钟，CLI 回退环境自首次调用起相对计数，严禁当作墙钟时间戳写入 `nova.storage`）。
  - `nova.random(m, n)`：安全随机数。

完整实战范例可参考仓库 `plugins/` 目录下的官方插件：`game-banter`（游戏快捷对线）、`idle-reveal`（备选停顿显示）、`last-word-alts`（末词常显备选）、`abbrev-memory`（英文缩写与选词记忆）及 `sp-*` 系列双拼原子增强插件。

### 4. 禁用全局符号与熔断机制

- **静态扫描拒绝**：导入与校验时若在注释与字符串之外检测到 `os.`、`io.`、`package.`、`debug.`、`require(`、`dofile(`、`loadfile(`，直接拒绝导入。
- **运行时隔离与只读代理**：`_G` 以及上述危险全局符号在沙盒中均为 `nil`，仅保留安全标准库子集（如 `string`、`table`、`math`、`utf8`、`pairs`、`ipairs`、`tostring`、`tonumber`、`pcall` 等）。传入回调的 `ctx` 与 `Candidate` 均为只读代理（直接写入属性会抛错），清空输入须声明 `capabilities: clear_composition` 并通过 `nova.clear_composition(ctx)` 执行。
- **累计指令、宿主调用与分配器内存熔断**：每次回调执行均受 **50,000 条累计 Lua 指令上限**、**256 次宿主调用上限**（`MAX_HOST_CALLS_PER_CALL`）与 **64 次词典查询上限**保护；宿主机 `librime-lua` 通过自定义 `lua_Alloc` 仅在沙盒回调内强制限制单次增量内存上限 **8 MiB**（核心词库与形码表不受限），超限触发 `LUA_ERRMEM` 立即熔断禁用并回收内存（`pcall`/`xpcall` 无法吞掉）；另对 `string.rep` / `:rep()` 保留 65,536 字节单次输出快速上限，避免恶意拼接或死循环卡死/耗尽输入法内存。
- **性能原则**：对不匹配的输入务必在函数入口第一时间 `return nil`（fast-path），耗时扩展优先结合 `nova.request_idle` 在停顿时计算，确保打字单次调用远低于 `5 ms` 预算。

---

## 六、本地开发与打包闭环

日常开发推荐使用 `nova_plugin_cli.py` 完成「查规范 → 编写 → 校验与回填哈希 → 压测 → 安装热加载 → 回滚」闭环：

```bash
CLI=/path/to/nova-macos/scripts/nova_plugin_cli.py

# 1. 查看最新 schema 与约束
python3 "$CLI" schema

# 2. 编辑 manifest.yaml 与数据/钩子文件后，校验并自动更新 files: SHA-256
python3 "$CLI" validate --fix-hashes ./examples/demo-hook

# 3. 对 hook 插件进行沙盒基准测试（要求 avg_ms < 5.0）
python3 "$CLI" bench ./examples/demo-hook

# 4. 安装到 ~/Library/NovaSquirrel/plugins/<id>/ 并启用（触发热加载）
python3 "$CLI" install --enable ./examples/demo-hook

# 5. 如需回滚（删除目录并清理 defaults 开关，或加 --disable-only 仅禁用）
python3 "$CLI" rollback demo-hook
```

### 打包为 `.novaplugin`

`.novaplugin` 本质是一个标准 zip 文件，`manifest.yaml` 位于压缩包根目录。可直接使用本仓库自带的 `scripts/novaplugin.py` 签名与打包：

```bash
python3 scripts/novaplugin.py seal ./examples/demo-phrase
python3 scripts/novaplugin.py pack ./examples/demo-phrase demo-phrase.novaplugin --quanpin scripts/nova_quanpin.txt
```

---

## 七、提交到 Nova 插件市场（`registry.json` + `dist/`）

`nova-plugins` 同时承载 Nova 官方插件市场静态源。客户端从 `registry.json` 读取插件列表、说明文档与安装包 SHA-256，支持两种上架方式：

1. **仓库托管上架（推荐轻量数据与 `hook` 插件）**：
   - 将完整插件目录放入 `plugins/<id>/`（须包含非空 `description:` 与 UTF-8 `README.md`）。
   - 运行 `python3 scripts/build_registry.py --seal` 自动回填 `files:` SHA-256、生成确定性压缩包 `dist/<id>.novaplugin` 并更新 `registry.json`。
   - 运行 `python3 scripts/build_registry.py --check` 确认校验全绿后提交 PR。
2. **外部 Release 注册上架（适合大体积 `model` GGUF 插件或外部仓库）**：
   - 将打包好的 `<id>.novaplugin` 上传至 GitHub Release 或 HTTPS 静态存储。
   - 在本仓库根目录 `external.json` 中添加插件元数据、`download_url`（`https://...`）、64 位小写 `sha256` 与字节数 `size`。
   - 运行 `python3 scripts/build_registry.py` 更新 `registry.json` 并提交 PR。

---

## 八、主干保护红线与反模式（必读）

Nova 的核心体验是「整句首选稳定、辅助码精确、扩展零副作用」。开发 `type: hook` / `type: algebra` 插件时必须遵守以下红线：

1. **严禁污染主解码通道**：不要在增强插件中篡改 `ctx.input`、覆盖 `cands[1]` 首选整句，或试图把全局单声母简拼塞入 `speller/algebra`（这会激活 `librime` 全图的 `abbrev` 边，把不含形码的简拼表混入主解码，同时破坏主候选排序、辅助码筛字与语言模型上下文重选）。所有简拼、纠错、缩写增强均须在后置 `on_filter` 只读查询，并通过 `nova.tree.add_alts(...)` 挂载为备选。
2. **辅助码与打错键状态绝对优先**：当 `info.input:gsub("V", ""):find("%u")` 为真（用户正在输入大写或反引号引导的辅助码），或词块树存在 `x`（辅助码筛字列表）/ `t`（打错键纠错尾块）标记时，增强钩子必须立即原样返回 `cands`，绝不抢占编号或破坏筛字。
3. **完整双拼零打扰**：对于双拼简拼类钩子，当输入串本身已能合法切分成完整双拼（如偶数长度且 `nova.sp_to_zrm(raw, info.id) ~= nil`）且用户未按 `Tab` 聚焦词块时，不主动弹出跨音节简拼词，确保正常打字与未装插件时完全一致。
