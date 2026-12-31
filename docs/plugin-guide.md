# Nova 插件开发指南

本文写给第三方插件作者和替作者干活的 AI Agent，适用于 Nova 星语输入法 `1.0.6`。内容按代码核对过：校验规则以 `scripts/novaplugin.py` 为准（app 里的 Swift 校验器和 Windows 的 C++ 校验器与它逐条对拍），运行时行为以 Nova 的 Lua 脚本为准。

只克隆了本仓库（`nova-plugins`）也能完成全部开发流程：写文件 → `scripts/novaplugin.py` 校验、回填哈希、打包 → 在 Nova 里导入试用 → 提交到插件市场。

---

## 一、术语表

| 术语 | 含义 |
|---|---|
| 词块 | Nova 把整句首选切成的若干段（一个词或几个字），面板上一块一块显示。钩子插件用 `nova.tree.blocks(ctx)` 读取。 |
| 焦点 / 焦点块 | 用户用 Tab、方向键或点击把光标移进句子中间时，光标前那个字母所在的词块。光标在末尾时没有焦点。 |
| 备选 | 一个词块的其他写法。数字键选备选。 |
| 候选列 | 没有焦点时，面板上最多一个词块（辅助码筛字除外）会把它的备选直接带数字标号显示出来，这块带 `o` 标记（`block.overview`）。 |
| 辅助码 | 在音节后追加形码，用来从同音字里筛字。用户有两种打法：按 Shift 打大写字母（`niRE`），或在输入中按反引号再打两个小写字母（`` ni`re `` 等同 `niRE`）。打一码按首码筛，打两码按全码筛。辅助码在引擎输入串里一律是大写字母。 |
| 辅助码筛字块 | 打了辅助码后还剩几个字、列成备选等用户挑的词块，带 `x` 标记（`block.aux`）。 |
| 打错键尾块 | 输入末尾一段编不成音节的字母，Nova 原样留成一块并标橙，带 `t` 标记（`block.typo`）。 |
| 标橙 | 语言模型或解码器拿不准的词块，面板上显示成橙色（`u` 标记）。 |
| 自然码内部编码 | Nova 引擎内部把所有拼音打法统一换算成自然码双拼：每个音节两个小写字母。引擎的输入串（`ctx.input`）就是这串编码。用户选全拼或其他双拼方案时，实际敲的字母另存一份，钩子里用 `nova.layout(ctx).raw` 读取。简拼音节写成「声母键 + `V`」：全拼的 `nh` 在引擎里是 `nVhV`；装了「双拼简拼混输」时双拼也一样（小鹤 `wm` 是 `wVmV`），连句末单独打的一个键也算（`tadcl` 是 `tadklV`，猜的字和前面的词同在最后一个词块里）。所以引擎输入串里的大写 `V` 不是辅助码。 |
| 主模型 / 重排模型 | `model` 插件的两种角色。主模型在每次按键时给整句打分；重排模型只在用户停手后，对主模型的候选整句再排一次。 |
| 模式 A / 模式 B | 主模型的两种推理方式，由 GGUF 文件本身（结构与词表）决定，见「`model`」一节。 |
| 热重载 | 导入、删除、开关插件或修改插件设置时，Nova 递增会话属性 `nova_plugins_gen`，Lua 脚本发现代次变了就重读插件，不用重启或重新部署。 |

---

## 二、选型速查

能用纯数据表达的就不要写 `hook`。11 种类型如下（必须文件之外，任何类型都可以带 `README.md` 和其他数据文件）：

| `type` | 必须文件 | 每行格式（列用 Tab 分隔） | 空行 / `#` 注释行 | 用途 |
|---|---|---|---|---|
| `phrase` | `phrases.tsv` | `短语<Tab>编码` | 都跳过 | 编码展开成固定文字，支持日期时间占位符 |
| `dict` | `words.tsv` | 中文：`词<Tab>空格分隔全拼[<Tab>权重]`；英文：`单词[<Tab>权重]` | 都跳过 | 给整句解码补词，或给中英混输补英文词 |
| `table` | `table.tsv` | `编码<Tab>字词`（注意列序和 phrase、dict 相反） | 空行跳过；**不能有注释行** | 五笔这类纯形码整句方案 |
| `shuangpin` | `keys.tsv` | `两个键<Tab>全拼音节` | **都不允许** | 自定义双拼方案 |
| `aux` | `codes.tsv` | `单字<Tab>两字母码[,两字母码…]` | **都不允许** | 辅助码筛字表 |
| `algebra` | `rules.tsv` | `类型<Tab>拼写<Tab>拼写[<Tab>代价]` | 都跳过 | 模糊音 / 拼写等价 |
| `punct` | `symbols.yaml` | `'/分类': [符号, …]` | — | 符号分类表，`o<分类>` 或 `/<分类>` 调出 |
| `keymap` | `keys.yaml` | 预设和 `bindings:` | — | 改编辑键、切换键 |
| `theme` | `theme.yaml` | 颜色、字体、形状 | — | 候选面板外观 |
| `model` | `model.gguf` | GGUF 文件 | — | 第三方本地语言模型 |
| `hook` | `hook.lua` | 返回回调表的 Lua 脚本 | — | 以上都表达不了的动态逻辑 |

「都不允许」的文件里出现空行或注释行，校验会报「格式不对」。本文后面的代码块里，文件名写在代码块上方，代码块里只有文件内容，可以直接复制。

---

## 三、所有插件通用的规则

### 1. 目录与文件

- 插件是一个文件夹，**文件夹名必须等于 `id`**，根目录有 `manifest.yaml`。只能放普通文件，不能有子文件夹或链接。`.DS_Store`、`__MACOSX` 会被忽略。
- 文件名必须匹配 `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`。
- 任何类型的插件都不能用 Windows 保留设备名做文件名，不论扩展名、不分大小写：`CON`、`PRN`、`AUX`、`NUL`、`COM1`–`COM9`、`LPT1`–`LPT9`（例如 `aux.tsv`、`con.txt` 都不行）。
- 下列扩展名一律拒绝：`.lua .py .pyc .sh .bash .zsh .command .js .mjs .rb .pl .so .dylib .dll .exe .bat .cmd .ps1 .app .jar .scpt .bin`。唯一的例外是 `hook` 插件里名字正好是 `hook.lua` 的文件，所以 hook 插件也不能再带第二个 `.lua` 文件。
- `.gguf` 和 `.json` 只允许出现在 `model` 插件里（hook 插件要带数据，用 `.tsv`、`.txt` 等）。
- 除 `manifest.yaml` 外的每个文件都必须写进 `files:`，值是它的 SHA-256；`files:` 里列了的文件也必须存在。用 `novaplugin.py seal` 自动回填。
- `README.md` 可选，必须是 UTF-8，不超过 256 KB，也要写进 `files:`。插件管理器和插件市场会显示它。

### 2. `manifest.yaml` 的写法

manifest 只支持 YAML 的一个子集（Python、Swift、C++、Lua 各有一份手写解析器）：

- 顶层是 `键: 值`。值可以加引号，可以是流式列表 `[a, b]` 或流式映射 `{a: b}`。
- `键:` 后面空着时，下一层**缩进正好 2 个空格**，写 `名: 值` 或 `- 项`。不能用 Tab，不能缩进到第三层。
- 行首的 `#` 或空格后面的 `#` 开始注释（引号内的除外）。
- 同一个键不能写两次。文件开头的 UTF-8 BOM 可以有。
- 任何一行里出现非 ASCII 空白字符（全角空格 `U+3000`、不换行空格 `U+00A0` 等）都会被拒绝，包括写在 `name`、`description` 里的。

**必填字段**：`id`、`type`、`name`、`version`、`author`、`license`、`files`。

**所有类型都能写的可选字段**：`description`、`homepage`、`source`、`min_nova`、`api_version`（只对 hook 有意义）、`settings`（hook 能读到全部；punct 只认 `lead` 一项，见第六节）。

**各类型额外允许的字段**（不在白名单里的字段一律报错）：

| `type` | 额外字段 |
|---|---|
| `shuangpin` | `semicolon`、`keymap`、`unreachable` |
| `aux` | `label` |
| `table` | `max_code_len`、`alphabet`、`delimiter` |
| `dict` | `lang` |
| `theme` | `appearance` |
| `keymap` | `bindings`（允许写，但**不起作用**，见 keymap 一节） |
| `hook` | `priority`、`hook_point`、`capabilities` |
| `algebra` | `mode` |
| `model` | `arch`、`role`、`tokenizer`、`context`、`tau`、`repick_tau`、`reranker_weight`、`eval`、`charmap`、`rare` |
| `phrase`、`punct` | 无 |

**字段规则**：

- `id`：`^[a-z0-9_-]{1,64}$`，不能是 `quanpin`（Nova 保留）。用户导入的插件和内置插件同 id 时，用户的那份优先；类型不同则不用。
- `version`：校验不检查格式，插件市场按统一版本序判断是否高于已上架版本：先逐段比数字（少的段当 `0`，如 `1.0 == 1.0.0`），数字相同时 `alpha < beta < rc < 正式版`（如 `1.0.0-beta.1 < 1.0.0`）。建议仍优先使用点分数字版本号。
- `min_nova`：最低 Nova 版本，按同一套版本序比较。高于当前版本（`1.0.6.3`）的插件会被拒绝。manifest 里只能写 `min_nova`；`min_nova_version` 是 `registry.json` / `external.json` 里的字段名，写进 manifest 会报「未知字段」。
- `replaced_in_nova`（不写在 manifest 里）：插件从哪个 Nova 版本起被本体取代（例如模糊音 1.0.6.3 起内置），由市场维护者写进仓库根目录的 `market_limits.json`，构建时并进 `registry.json`。本机 Nova 版本（去掉 `-beta.N` 后缀）大于等于它时插件中心不再列出这个插件，旧版本的补丁版（如 1.0.6.2.1）仍能看到；已经装了的照常可用。只放在索引里，是因为已发布的旧版校验器遇到 manifest 里不认识的字段会拒绝安装，而还需要这个插件的正是旧版用户。
- `description`：一句话说明。校验不强制，但提交到插件市场时必须非空。

---

## 四、各数据类型详解

### 1. `phrase`（快捷短语）

- `phrases.tsv`：每行 `短语<Tab>编码`，正好两列。编码只能是小写字母（`[a-z]+`）。短语里不能有 Tab，也不支持换行。
- **触发条件**：整段输入正好等于编码时，短语排在最前面（先于拼音整句），后面照常是拼音候选。同一编码可以有多行，按文件里的先后排。
- **排序**：用户目录下的 `nova_phrases.txt`（用户自己的短语）→ 各 phrase 插件 → punct 插件的符号。文字相同的只出一次。本体从 1.0.6 起不再内置符号表、日期、表情，都在插件市场（`symbols`、`datetime`、`emoji`）。
- **日期时间占位符**：短语和 punct 插件的符号里都可以写下列占位符，生成候选时换成当时的日期时间，可以拼着写（如 `{{date}} {{time}}`）。不认识的占位符原样保留。

| 占位符 | 结果示例 |
|---|---|
| `{{date}}` | `2026-12-09` |
| `{{date_cn}}` | `2026年12月9日` |
| `{{time}}` | `14:05` |
| `{{time_sec}}` | `14:05:09` |
| `{{time_compact}}` | `140509`（1.0.6.3-beta.14 之后的版本才有，旧版会原样显示占位符） |
| `{{weekday}}` | `星期三` |
| `{{year}}` / `{{month}}` / `{{day}}` | `2026` / `12` / `09` |
| `{{timestamp}}` | Unix 秒数 |
| `{{date_slash}}` | `2026/12/09` |
| `{{date_compact}}` | `20261209` |
| `{{date_md_cn}}` | `12月9日` |
| `{{date_zh}}` | `二〇二六年十二月九日` |
| `{{time_cn}}` | `14点05分` |
| `{{weekday_short}}` | `周三` |

- 注意：短语按**引擎里的输入串**匹配。自然码下这就是用户敲的字母；全拼和其他双拼方案下，引擎输入是换算后的自然码编码，和敲的字母不一定相同。请在你的目标打法下实测编码能否触发。

`manifest.yaml`：

```yaml
id: demo-phrase
type: phrase
name: 示例快捷短语
description: 常用邮箱与当天日期
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
files:
  phrases.tsv: <sha256>
```

`phrases.tsv`：

```tsv
hello@example.com	myemail
今天是{{date_cn}}，{{weekday}}	jintian
```

### 2. `dict`（词库）

manifest 可写 `lang: zh`（默认）或 `lang: en`。`words.tsv` 里空行和 `#` 开头的行跳过，至少要有一条有效词条。

**中文词库（`lang: zh`）**

- 每行 `词<Tab>空格分隔的全拼[<Tab>权重]`。拼音是小写字母，`ü` 写成 `v`（`lv`、`nve`、`lve`）。字数（按 Unicode 字符数）必须等于音节数。
- 权重是非负整数，不写时按 `100`。
- 音节必须是 `scripts/nova_quanpin.txt` 里有的。校验只在给了 `--quanpin` 时提示「有 N 条含非标准音节」；加载时这类词条直接丢弃。
- 加载时拼音换算成自然码编码；所有已启用的词库插件合并后，每个编码只保留权重最高的 20 个词，同一个词取最大权重。
- 词库词参与整句解码，对所有打法（全拼、自然码、其他双拼）都生效。整句里来自词库插件的词块，语言模型不会把它改成别的写法。钩子里的 `nova.lookup` 也会先返回词库插件的词。

`manifest.yaml`：

```yaml
id: demo-dict
type: dict
name: 示例词库
description: 几个产品名
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
lang: zh
files:
  words.tsv: <sha256>
```

`words.tsv`：

```tsv
星语输入法	xing yu shu ru fa	1000
热重载	re chong zai	800
```

**英文词库（`lang: en`）**

- 每行 `单词[<Tab>权重]`，单词匹配 `^[A-Za-z][A-Za-z0-9'.-]{0,63}$`。
- 权重被忽略。单词一律转成小写；少于 3 个字母的词丢弃，除非是内置白名单里的两字母词（`ok`、`ai`、`ui`、`io`、`js`、`go` 等）。
- 只在用户打开「中英混输」时起作用：它只是让 Nova 认得这串字母是一个英文词。上屏的是用户敲的字母，不会按词库改大小写。

### 3. `table`（形码方案）

- `table.tsv`：每行 `编码<Tab>字词`。可以有空行，**不能有注释行**。编码长度不超过 `max_code_len`，字母都在 `alphabet` 里。至少 100 条有效词条。
- manifest 可选字段：
  - `max_code_len`：一位数字 `1`–`6`，默认 `4`。
  - `alphabet`：非空小写字母串，默认 `abcdefghijklmnopqrstuvwxy`。
  - `delimiter`：单个可打印 ASCII 符号（不能是空格），不能在 `alphabet` 里，默认 `;`。写成空值会报错。
- 选用后由 Nova 的形码整句模式接管按键，keymap 插件的部分动作在形码下不生效，见 keymap 一节。

`manifest.yaml`：

```yaml
id: my-table
type: table
name: 示例形码
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
max_code_len: 4
alphabet: abcdefghijklmnopqrstuvwxy
delimiter: ";"
files:
  table.tsv: <sha256>
```

`table.tsv`（节选）：

```tsv
a	工
aa	式
```

### 4. `shuangpin`（双拼方案）

Nova 内部统一用自然码编码，双拼插件就是一张「两个键 → 全拼音节」的表，Nova 再把音节换成自然码。

- `keys.tsv`：每行 `两个键<Tab>音节`，**不能有空行和注释行**。键只能是 `a`–`z` 或 `;`，正好两个；第一个键不能是 `;`（`;` 开头是选第一个候选）。同一对键只能出现一次。
- 音节写全拼，`ü` 写成 `v`。音节表是 `scripts/nova_quanpin.txt`（以 `s` 开头的行）。零声母音节（a、o、e 开头）也要逐个列出，按方案自己的打法写，例如 `aa	a`、`ah	ang`。
- **覆盖**：按自然码编码算，音节表里的每个编码都要有一对键能打出来（`lo` 和 `luo` 在自然码里编码相同，有一个就算覆盖）。方案本身因两个音节同键而打不出的，写进 `unreachable` 列表；写了却其实打得出的会报错。
- manifest 可选字段：
  - `semicolon`：`true` / `false`（默认 `false`）。第二个键用到 `;` 时必须写 `true`；写了 `true` 就必须用到 `;`。
  - `unreachable`：列表，例如 `unreachable: [den]`。
  - `keymap`：映射，只用于画「双拼键位图」（macOS 菜单栏 Nova 菜单里的那张图），不影响打字。不写时从 `keys.tsv` 推出来。写法：

    ```yaml
    keymap:
      initials: {zh: v, ch: i, sh: u}
      finals: {iu: q, ei: w}
    ```

- 校验覆盖率必须给 `--quanpin scripts/nova_quanpin.txt`，否则只提示「没查覆盖」。
- 第三方双拼方案的打字行为：每两个键一组查表，不做自动切音节、不纠错、没有简拼（这些增强由 `sp-*` 钩子插件提供）。

`manifest.yaml`：

```yaml
id: my-shuangpin
type: shuangpin
name: 自定义双拼
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
semicolon: false
files:
  keys.tsv: <sha256>
```

`keys.tsv`（节选，实际要覆盖全部音节）：

```tsv
aa	a
ac	ao
uk	shuai
```

### 5. `aux`（辅助码表）

- `codes.tsv`：每行 `单字<Tab>码[,码…]`，**不能有空行和注释行**。第一列正好一个字（一个 Unicode 字符）；每个码**正好是两个小写字母**；同一个字不能出现两次。用户打字时可以只打第一码（按首码筛），但表里的码必须写全两位。
- **覆盖率**：按 Nova 主词库里各字出现的次数算，必须覆盖 99% 以上。主词库字表（`nova_wx.base.txt`）随 Nova 安装，不在本仓库里：在 app 里导入时自动检查；命令行 `check` 只有给了 `--base <nova_wx.base.txt>` 才检查，否则只提示「没查覆盖率」。
- manifest 可选字段 `label`：辅助码方案的简称。
- 文件名必须是 `codes.tsv`。1.0.5.5 及更早的辅助码插件用 `aux.tsv`：macOS 在升级或导入时自动改名为 `codes.tsv`（同步改 `files:`）；Windows 不能创建这个文件名，导入时会拒绝并提示改名。
- 用户启用后在设置里把它选为当前辅助码方案，全拼和双拼都能用。

`manifest.yaml`：

```yaml
id: aux-custom
type: aux
name: 示例辅助码
label: 示例
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
files:
  codes.tsv: <sha256>
```

`codes.tsv`（节选，实际要覆盖 99% 以上）：

```tsv
你	re
好	nz,nv
```

### 6. `algebra`（自定义拼写规则）

常用的 11 对模糊音（`z`/`zh`、`c`/`ch`、`s`/`sh`、`n`/`l`、`f`/`h`、`r`/`l`、`an`/`ang`、`en`/`eng`、`in`/`ing`、`ian`/`iang`、`uan`/`uang`）已经内置在 Nova 里，用户在「设置 → 选项 → 模糊音」里一对一对地勾，不需要插件。`algebra` 插件用来写内置没有的规则（某个地方口音、个人习惯）。

- 装好的 `algebra` 插件在设置的「模糊音」一栏里各有一个开关，和内置的 11 对放在一起，可以随时开关。
- 和内置开关同时打开时规则会合在一起生效；同一对规则不用在插件里再写一遍。
- 升级迁移：旧版本里开着的 `algebra` 插件，如果每条规则都恰好是内置的某一对、代价也是默认的 `1`，升级后会自动换成对应的内置开关并把插件关掉（只做一次）。有任何一条自定义规则或别的代价的插件不动。

- `rules.tsv`：每行 `类型<Tab>拼写A<Tab>拼写B[<Tab>代价]`，空行和 `#` 开头的行跳过，至少一条规则。
  - 类型：`initial`（声母）、`final`（韵母）、`syllable`（整个音节）。
  - 拼写 A、B：小写字母。规则双向生效（A 能当 B，B 也能当 A）。A 和 B 相同的规则加载时被忽略。
  - 代价：可选正数（`1`、`1.2` 这种写法），默认 `1`，越大越不优先。
- 对全拼和所有双拼方案（自然码、内置及第三方双拼）都生效，对形码方案不生效。
- manifest 可选字段 `mode`：
  - `append`（默认）：和其他已启用 algebra 插件的规则合在一起。
  - `replace`：丢掉**在它之前加载的** algebra 插件的规则，从它开始重新累积。加载顺序是插件列表的顺序（内置插件按固定顺序在前，其余按 `name` 排序）。`replace` 不影响内置的 11 对开关。

`manifest.yaml`：

```yaml
id: demo-algebra
type: algebra
name: 示例拼写规则
description: 内置 11 对之外的自定义规则：hu 和 fu 互通，g 和 k 互通（罚得重一点）
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
mode: append
files:
  rules.tsv: <sha256>
```

`rules.tsv`：

```tsv
syllable	hu	fu
initial	g	k	1.5
```

完整示例见 `examples/demo-algebra`。

### 7. `punct`（符号分类表）

- `symbols.yaml` 的顶层键是 `/分类`，匹配 `^/[a-z]{1,16}$`，且分类名**不能以 `o` 或 `u` 开头**。至少要有一个分类。
- 值有三种写法：流式列表 `["→", "←"]`、单个值 `"★"`、或下一行开始的块列表（每项一行 `- 符号`，缩进任意）。符号里可以写日期占位符（见上一节），如日期时间插件的 `'/rq': ["{{date}}", "{{date_cn}}"]`。
- 引号：单引号里的内容原样保留（含反斜杠，`'¯\_(ツ)_/¯'`）；双引号里 `\"` 不结束引号，但反斜杠本身也原样保留，不做转义。含反斜杠的符号请用单引号。
- **前导键**：用户怎么调出分类，看插件的设置 `lead`。插件自己在 manifest 里声明这一项，用户在插件中心选：
  - `o`（默认，没写 `lead` 也是它）：打 `o` 加分类名，`/jt` 对应输入 `ojt`。全拼和其他双拼下，`o` 加分类名会整段原样交给插件，不当拼音切。
  - `slash`：打 `/` 加分类名，`/jt` 就是输入 `/jt`。只要有一个启用的 punct 插件选了 `slash`，`/` 就不再一按就上屏顿号，而是先等下一个键：
    - 字母能接成某个选了 `slash` 的分类名的开头，就继续收；整串是分类名时出这一组。
    - 接不上（如 `/ni`）：先上屏 `/` 对应的标点（通常是「、」），再把 `/` 后面打的字母当普通按键重打一遍，`/nihao` 得「、你好」。
    - `/` 后接空格上屏「、」；接数字、标点先上屏「、」再处理这个键；`//` 是「、」加一个新的 `/`。分类名打全后接标点，先上屏第一个符号再处理这个标点；接数字照常选第几个。打到一半、还没有候选时（如 `/sh`），空格原样上屏 `/sh`、数字不起作用，和拼音没有候选时一样。
    - 输入框里已经有拼音时按 `/`、英文标点模式、英文模式下，`/` 照旧，不归前导键管。
  - 写法（`options` 的值必须是 `o` 和 `slash`，显示名随意）：

    ```yaml
    settings:
      lead: {type: select, label: "前导键", options: "o:o 键（如 ojt）|slash:/ 键（如 /jt）", default: "o"}
    ```

  - 设置值不是 `o` 或 `slash` 时按 `o`。`lead` 是 punct 插件唯一会被读的设置项。
- 同一分类可以出现在多个插件里，合起来出：带日期占位符的排在前面，其余按插件加载顺序，文字相同的只出一次。
- 中英混输开着时，`o` 加分类名正好是两个字母的英文词（如 `/k` → `ok`、`/n` → `on`）或 `off` 时让给英文；更长的（如 `/pen` → `open`）照常出符号，英文排在后面。混输关着时都照常出。`/` 引导不受影响。
- 顺序：排在用户短语和 phrase 插件之后。

`manifest.yaml`：

```yaml
id: demo-punct
type: punct
name: 示例符号表
description: 箭头与星号
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
settings:
  lead: {type: select, label: "前导键", options: "o:o 键（如 ojt）|slash:/ 键（如 /jt）", default: "o"}
files:
  symbols.yaml: <sha256>
```

`symbols.yaml`：

```yaml
'/jt': ["→", "←", "↑", "↓", "↔"]
'/xx': "★"
'/fk':
  - "□"
  - "■"
```

### 8. `keymap`（键位）

**只有 `keys.yaml` 起作用。** manifest 里的 `bindings` 字段能通过校验，但运行时不读。`keys.yaml` 不能用 Tab 缩进。

`keys.yaml` 有两部分：

**(1) 顶层预设**：替换四个基础动作用哪组键。值写错会被静默忽略（校验也不查）。

| 预设键 | 可选值 | 默认（用户没改设置时） |
|---|---|---|
| `letter`（逐字母移光标） | `plain`（←/→）、`alt`、`ctrl`、`shift`（对应修饰键 + ←/→） | `plain` |
| `syllable`（按音节跳） | 同上 | `alt` 和 `ctrl` 都认 |
| `focus`（换焦点块） | `tab`（Tab 往后；1.0.6.3 起 Shift+Tab 固定是在焦点块里逐个选字，以前是上一块）、`shift`、`alt`、`ctrl`、`plain`（修饰键 + ←/→） | `tab` |
| `resize`（伸缩焦点块） | `brackets`（`[` `]`）、`comma`（`,` `.`）、`shift`（Shift + ←/→） | `brackets` |

插件写了某个预设，就替换用户在设置里为这个动作选的键组。

另有一个开关（Nova 1.0.6+，manifest 里请写 `min_nova: 1.0.6`）：

| 开关 | 值 | 作用 |
|---|---|---|
| `pending_punctuation` | `true` | 标点暂存：中文标点模式下打 `，。？！：；、` 等标点时，当前这一句连同标点留在输入框里（属性 `nova_pending_prefix`），清空输入接着打下一句；暂存内容作为语言模型上文，整段按空格或回车一次上屏。只剩暂存内容时退格撤回上一次暂存、Esc 全部清掉；切英文、切应用时暂存内容照常上屏。网址、邮箱里的标点和表形码方案里的分号不暂存。官方插件 `pending-punctuation` 就是这一行。 |
| `sp_mixed` | `true` | 双拼简拼混输（1.0.6+）：双拼方案下（自然码、内置和市场双拼；全拼不受影响），整串按两键对齐切不成完整双拼时，从左往右两键成音节就取音节、否则单键当声母（`pyb` 是 p + yin）；按两键对齐一个完整音节都切不出、且每对两个声母都能对上两字词时，整串按声母（小鹤 `avwm` 出「按照我们」）。已打的键能按两键切成完整双拼时与不开时逐键一致；用户打的分隔符 `'` 旁边单独的一个键当声母（`h'd` 是 h + d）；末尾单独一个键（前面已有内容时）也当声母进整句（小鹤 `tadcl` 出「他到了」），整段只有一个键时仍是没打完的音节；辅助码前面的音节不当简拼。官方插件 `sp-mixed` 就是这一行。 |
| `sp_single_letter` | `true` | 双拼单键出字（1.0.6+）：双拼方案下只打一个字母时，不再藏起候选面板，照常给出这个键补全的普通候选列表（`a` 出「啊、按、安」），空格上屏首选；打第二个字母以后和不开时一样。全拼不受影响。官方插件 `sp-single-letter` 就是这一行。 |
| `number_one_commits` | `true` | 数字键 `1` 上屏首选（1.0.6.3+，manifest 写 `min_nova: 1.0.6.3`）：词块树模式下按 `1` 与按空格一致（上屏首选整句，保留学词/错键提示/标点暂存），面板备选编号与点击顺移从 `2` 起（`2`–`9` 选第 `1`–`8` 备选）；翻页后的普通列表模式保持原样（`1` 本就是首选）。 |

任意一个启用的 keymap 插件写了 `pending_punctuation: true`（或 `sp_mixed: true`、`sp_single_letter: true`、`number_one_commits: true`）就打开对应功能；写别的值等于没写。

**(2) `bindings:`**：每行 `按键: 动作[:参数]`，缩进 2 个空格。21 个动作：

| 动作 | 参数 | 作用 |
|---|---|---|
| `letter` | `1` / `-1`，默认 `1` | 光标右移 / 左移一个字母 |
| `syllable` | `1` / `-1`，默认 `1` | 光标按音节跳 |
| `focus` | `1` / `-1`，默认 `1` | 焦点移到下一个 / 上一个词块 |
| `resize` | `1` / `-1`，默认 `1` | 有焦点时：`1` 把右边一块的第一个音节并进来，`-1` 把最后一个音节让给右边 |
| `page` | `1` / `-1`，默认 `1` | 有焦点时翻这块的备选；没焦点时 `1` 打开普通候选列表 |
| `select_char` | `1` / `-1`，默认 `1` | 以词定字：上屏焦点块（或高亮候选）的末字（`1`）/ 首字（`-1`） |
| `cycle_alt` | `1` / `-1`，默认 `1` | 有焦点时把这块直接换成下一个 / 上一个备选（同 ↓/↑） |
| `kill_block` | `1` / `-1`，默认 `1` | 删光标后（`1`）/ 光标前（`-1`）那个词块的字母 |
| `select_num` | **必填** `1`–`9` | 选第 N 个备选 |
| `toggle_ascii` | 无 | 中 / 英切换 |
| `toggle_punct` | 无 | 中 / 英标点切换 |
| `toggle_full_shape` | 无 | 全 / 半角切换 |
| `commit` | 无 | 上屏整句（同空格） |
| `delete_word` | 无 | 把焦点块（没焦点时是最后一块）的词从学到的词里删掉 |
| `home` / `end` | 无 | 光标到开头 / 末尾 |
| `backspace` / `delete_char` | 无 | 删光标前 / 后一个字母 |
| `cancel` | 无 | 清空输入 |
| `kill_line` | 无 | 删掉光标到末尾的字母 |
| `transpose` | 无 | 交换光标两侧的字母；光标在末尾时交换最后两个 |

**按键写法**：

- `修饰键+…+键名`，大小写不敏感，大写字母等同小写（`ctrl+A` 就是 `ctrl+a`）。
- 修饰键：`ctrl` / `control`；`alt` / `option` / `opt` / `meta`；`shift`。没有 Cmd / Win 键（`cmd`、`super` 会报错）。
- 键名：`left right up down home end page_up(pageup pgup) page_down(pagedown pgdn) delete(del) f1`–`f12 tab iso_left_tab return(enter) backspace escape(esc) space comma period bracketleft(bracket_left) bracketright(bracket_right) semicolon minus equal slash backslash`，或单个可打印 ASCII 字符（`a`、`.`、`[` 等）。
- **不带修饰键也能绑的**只有：方向键、`home`、`end`、`page_up`、`page_down`、`delete`（含别名）和 `f1`–`f12`。其余键（字母、数字、符号、`space`、`tab`、`return`、`backspace`、`escape` 等）必须带 `ctrl` 或 `alt`；只带 `shift` 不算。
- `+` 键无法绑定：单写 `+` 违反修饰键规则，`ctrl++` 无法解析。
- 带 `shift` 的符号键（如 `ctrl+shift+.`）可能匹配不上，因为系统按下 Shift 后送来的是上档字符；建议用字母、功能键或 `space`。

**生效规则**：

- 优先级：插件 `bindings` > 插件预设 > 用户在设置里选的键组 > 默认。
- 多个 keymap 插件抢同一个键或同一个预设时，按插件列表顺序后加载的生效，冲突写进日志。
- 除了三个切换动作，所有动作**只在输入中（有未上屏字母时）生效**；没在打字时这些键原样交给应用。
- `toggle_ascii`、`toggle_punct`、`toggle_full_shape` 在输入中任何绑定都生效；**空闲时**只有绑在 `f1`–`f12` 或双修饰键组合（`ctrl+alt`、`ctrl+shift`、`alt+shift`）上才生效，避免抢应用的快捷键。
- 拼音打法下，输入中没绑动作的方向键、Tab 会被吞掉（不让应用移动光标）。另外 Ctrl+A/E/B/F/H/D/K/G/P/N/Y/V 和 Alt+V 在输入中没绑动作时也被吞掉、不做事。
- 形码方案（`table`）下：`kill_line`、`kill_block`、`transpose` 吞键不做事；绑到 `letter`、`syllable`、`resize` 的键不执行这些动作；其余动作照常。

`manifest.yaml`：

```yaml
id: demo-keymap
type: keymap
name: 示例键位
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
files:
  keys.yaml: <sha256>
```

`keys.yaml`：

```yaml
focus: alt
bindings:
  f2: toggle_ascii
  ctrl+shift+space: toggle_full_shape
  alt+minus: page:-1
  alt+equal: page:1
  ctrl+bracketleft: select_char:-1
  ctrl+bracketright: select_char:1
  ctrl+j: cycle_alt:1
  ctrl+k: cycle_alt:-1
```

### 9. `theme`（外观主题）

- `theme.yaml` 必须非空且有 `name:`，不能用 Tab 缩进，未知字段报错。允许的字段：

| 字段 | 取值 |
|---|---|
| `version`、`name`、`author` | 文字（`version` 运行时不用） |
| `appearance` | `light` / `dark`，不写按 `dark`。「跟随系统」时按它归到浅色或深色组 |
| `font:` `face`、`latin`、`mono` | 字体名，空为系统字体；`face` 可写多个，逗号分隔；`latin` 为正文拉丁字母与数字（1.0.6.3+） |
| `font:` `size`、`preedit_size` | 10–40；`preedit_size` 指定编码行字号（1.0.6.3+） |
| `layout:` `mode`、`backdrop`、`preedit_position`、`preedit_gap`、`edge`、`column_gap`、`row_height`、`chip_height`、`item_gap`、`candidate_direction` | 整体排版与形态：`mode` 取 `segmented`（默认分词词块）/ `classic`（传统整句行 + 候选行）/ `horizontal`（横轴单行）/ `input_box`（输入框式，启用框内标点与数字暂存）；`candidate_direction` 取 `vertical` / `horizontal`；`item_gap` 0–24（`mode` 与 `candidate_direction`/`item_gap` 于 Appearance API v2 正式生效） |
| `style:` `card_radius`、`chip_radius`、`chip_padding`、`connector`、`branch`、`divider`、`syllable_separator`、`selected_char`、`preview_alt`、`candidate_container`、`highlight`、`label_format`、`chip_border`、`chip_fill`、`card_border` | 元素矢量样式与边框：`candidate_container`（`pills` / `card`）、`highlight`（`fill` / `indicator` / `border` / `text`）、`label_format`（`plain` / `dot` / `none`）、`chip_border` / `card_border`（0–4，步长 0.5）、`chip_fill`（`solid` / `none` / `tint`） |
| `shape:` `card_radius` 0–24、`chip_radius` 0–16、`edge` 2–30、`chip_padding` 2–24、`column_gap` 0–40、`row_height`、`chip_height` | 兼容字段，超出范围会被夹到边界；`row_height` / `chip_height` 为字号倍数（1.1–2.5） |
| `colors:` `blue purple orange green chip_text focus focus_text alt_fill alt_hover card text dim share branch preedit divider connector chip_border card_border` | `"#RRGGBB"` 或 `"#RRGGBBAA"`；`chip_border` 可选（留空跟随词块语义色），`card_border` 可选（留空回退 `branch`） |

- **颜色值必须加引号**：不加引号时 `#` 会被当成注释开头，这一项读成空值后被跳过。
- 数字、颜色写错的行加载时跳过，用默认值。自定义词块填充或描边时，5 种词块状态（普通、改过、拿不准、已选、焦点）必须仍可分辨。
- manifest 里的 `appearance` 能通过校验，但运行时只看 `theme.yaml` 里的。
- 插件 `id` 和内置主题（`light`、`dark`、`colorblind`、`colorblind-light`、`classic-dark`、`classic-light`、`horizontal-dark`、`horizontal-light`、`inputbox-dark`、`inputbox-light`）或用户目录里同名主题文件重名时，这个主题插件不会出现在列表里。
- **可选预览图 `preview.png` 与静态皮肤 `skin.yaml`（`version: 1` 于 1.0.6.3+ 生效；`version: 2` 需支持 Appearance & Skin API v2 的宿主，当前市场索引暂不上架）**：
  - `preview.png`：合法 PNG，大小 ≤ 2 MB，单边 ≤ 2048 px，总像素 ≤ 2,097,152 px；须登记在 `manifest.yaml` 的 `files:` 中。
  - `skin.yaml`（≤ 16 KB，UTF-8）：`version: 1` 必填 `frame`（PNG）与 `slice: [左, 上, 右, 下]`，不可写部件皮肤槽位；`version: 2` 允许只写 `frame`+`slice`、只写部件皮肤或两者混用（`frame` 与 `slice` 必须成对，且至少提供 `frame` 或一个部件皮肤槽位）。其余通用字段：`wrap`（`panel` / `main_row`）、`frame_padding`（4 个 0–256 整数）、`min_width`、`frame_height`、`decorations`（最多 16 层，支持 `image`、`side`、`mode`、`layer`、`width`、`x`、`y`、`opacity`、`spacing`、`count`、`avoid`）。
  - **Skin v2 八个部件九宫格槽位**（仅 `version: 2` 可用，写法 `{ image: x.png, slice: [l, t, r, b], padding: [l, t, r, b], opacity: 0..100 }`，其中 `padding` 默认 `[0, 0, 0, 0]`、`opacity` 默认 `100`）：
    - `preedit_skin`（编码/拼音行）、`candidates_skin`（候选列/候选栏）、`chip_skin`（通用词块兜底）
    - 5 态词块专用槽位：`chip_blue_skin`（普通）、`chip_purple_skin`（改过）、`chip_orange_skin`（拿不准）、`chip_green_skin`（已选）、`chip_focus_skin`（焦点）
    - 词块 5 态命中顺序：`chip_<状态>_skin` → `chip_skin` → 主题矢量词块。被皮肤接管的区域会抑制对应矢量实底填充，绘制按底层外框与背景装饰 → 部件九宫格 → 文字与描边 → 前景装饰分层叠加。
  - `skin.yaml` 引用的全部 PNG 单边 ≤ 2048 px、去重后总大小 ≤ 8 MB、总像素 ≤ 4,194,304 px，外框及各部件 `slice` 不可超出对应图片尺寸；包内除 `preview.png` 外不得包含未被 `skin.yaml` 引用的孤立 PNG。
  - 投稿到插件市场时，`skin.yaml`、`preview.png` 与全部装饰 PNG 随 `.novaplugin` 一并确定性打包；含 `skin.yaml`（`version: 1`）的主题由市场索引自动生成 `compat`（`theme:skin-v1`：macOS `1.0.6.3-beta.6`+ / Windows `1.0.6.3-beta.8`+）并在详情页顶部附加适用版本提示，不向 `manifest.yaml` 新增未知字段以保持旧版客户端兼容。`version: 2` 皮肤（`theme:skin-v2`）在双端正式发版前仅限离线打包/导入验证，市场校验会暂拦上架。

`manifest.yaml`：

```yaml
id: demo-theme
type: theme
name: 示例主题
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
files:
  theme.yaml: <sha256>
```

`theme.yaml`：

```yaml
name: 晴空蓝
author: Nova Community
appearance: light
font:
  size: 16
colors:
  card: "#F8FAFC"
  text: "#0F172A"
  focus: "#2563EB"
  focus_text: "#FFFFFF"
```

### 10. `model`（第三方语言模型）

- `model.gguf`：非空，前 4 个字节是 ASCII `GGUF`。训练、转换和量化见 [model-training.md](model-training.md)。
- 模型插件导入后**默认关闭**，用户确认来源后手动开启。主模型和重排模型各只能开一个，开新的会自动关掉同角色的旧的。
- 插件市场对模型包的下载上限是 4 GiB。

**真正送进引擎的只有四样**：`model.gguf` 的路径、`tau`、`repick_tau`、`reranker_weight`。其余字段的情况：

| 字段 | 校验规则 | 运行时 |
|---|---|---|
| `role` | `primary`（默认）或 `reranker` | 决定角色 |
| `tau` | `0.` 开头的小数，严格在 0 和 1 之间（如 `0.075`） | 词块在候选整句里的份额低于它就标橙。不写时用 `0.075` |
| `repick_tau` | 同上 | 某块当前写法的份额低于它、且另一种写法份额更大时，直接换成那种写法。不写时用 `0.2` |
| `reranker_weight` | `0`–`5` 的数字 | 只对 `role: reranker` 有用，见下文。不写时 `1.0` |
| `arch` | `gpt2`、`llama`、`qwen2`、`qwen3`、`qwen35` | **只作记录**：插件中心不显示，可以不写。推理方式由 GGUF 文件决定 |
| `eval` | 映射，`dataset`、`exact`、`strict` | 只在插件管理器里显示成「dataset · exact … · strict …」 |
| `tokenizer` | 必须是 `files:` 里的文件名 | **不使用**。分词器从 GGUF 文件里读 |
| `context` | 正整数 | **不使用** |
| `charmap`、`rare` | 不检查 | **不使用** |

`tau` 调小，标橙的块变少；`repick_tau` 调小，模型自动改写的块变少。两者的语义都来自 Nova 自带的评测，第三方模型不确定时就不要写，用默认值。

**模式 A / 模式 B**：Nova 按 GGUF 里的模型结构和词表自动选择，manifest 管不了。

- **模式 A（字对齐束搜索）**：词表里每个汉字是一个 token（可以另带一批 ASCII 的 BPE token），例如 gpt2-chinese。每次按键计算量最小，速度和准确率最好。
- **模式 B（整句重排）**：通用 BPE / SentencePiece 词表（Qwen、MiniCPM、Llama-3.2 等），或 qwen35 这类混合结构。不用改词表就能用，但每次按键更慢。

`manifest.yaml`（主模型）：

```yaml
id: demo-model
type: model
name: 示例轻量语言模型
description: 用日常聊天语料微调的 gpt2-chinese 量化模型
version: 1.0.0
author: Nova Community
license: Apache-2.0
min_nova: 1.0.6
arch: gpt2
eval:
  dataset: nova-eval v1
  exact: 0.8298
  strict: 0.7955
files:
  README.md: <sha256>
  model.gguf: <sha256>
```

#### 重排模型（`role: reranker`，实验）

| `role` | 作用 | 同时能开几个 |
|---|---|---|
| `primary`（默认） | 主模型：每次按键实时出整句 | 1 个 |
| `reranker` | 重排模型：手停后对主模型给出的候选整句再排一次 | 1 个 |

可以同时开 1 个主模型和 1 个重排模型；没开主模型插件时，重排模型配合内置模型使用。官方不提供重排模型，这个角色开放给社区。

**什么时候会触发重排**（全部满足才跑）：

- 主模型走的是模式 A（内置模型，或字对齐词表的第三方主模型）。主模型是模式 B 时不调用重排模型。
- 当前输入至少 3 个音节。
- 没有带辅助码的词块，也没有焦点块。
- 手停约 120 ms。打字过程中不跑，按键延迟不受影响；推理在后台线程进行，优先用 GPU。

**重排做什么**：以主模型的首选整句为基准，扩出最多 36 条候选整句，用重排模型结合最多 180 字上文打分，再和主模型分数、读音信号融合，决定是否换首选。

**重排改不动的东西**（和主模型同一套保护）：

- 句末真词保护：输入末尾、右边还没打字的多字词典词，不会被词表外的散字组合顶掉。
- 辅助码块和用户手动选过的词块固定不动。
- 只改候选排序，不改输入串，不影响钩子插件。

**`reranker_weight`**：重排模型在融合里说话的分量。它按比例缩放融合中来自重排模型的那部分证据，主模型那部分不变：`1.0`（默认）是内置融合评测时的设置；大于 1 更信重排模型，小于 1 更信主模型原判；`0` 关闭重排，不做任何重排计算。内置融合系数是针对官方评测用的重排模型拟合的，你的模型改判太多或太少时，就调这个字段。

**作者建议**：

- 重排模型可以比主模型大得多，因为只在停顿时跑；请在 `README.md` 写清体积、需要的内存和 CPU-only 机器上的停顿耗时。
- `eval` 只能放一组成绩。请在 `README.md` 里同时给出「只开主模型」和「主模型 + 你的重排模型」两组数字（同一个评测集），方便用户判断值不值得装。

`manifest.yaml`（重排模型）：

```yaml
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
reranker_weight: 1.0
files:
  README.md: <sha256>
  model.gguf: <sha256>
```

---

## 五、`hook` 插件（Lua 钩子，Plugin API v2）

### 1. 什么时候用

纯数据表达不了时才用：根据上下文动态生成候选、给词块挂纠错 / 简拼 / 缩写备选、一键上屏、记住用户选择、停顿后再计算。官方插件里的 `sp-jianpin`、`sp-typo-adjacent`、`sp-typo-swap`、`last-word-alts`、`abbrev-memory`、`idle-reveal`、`game-banter`、`rmb-uppercase` 都是可参考的实例。

### 2. manifest 字段

| 字段 | 规则 | 含义 |
|---|---|---|
| `api_version` | `1` 或 `2`，默认 `2` | 目前两者运行时行为相同。大于 2 的插件不加载 |
| `priority` | `-1000`–`1000` 的整数，默认 `0` | 数值大的先执行；相同时按插件列表顺序 |
| `hook_point` | 列表或逗号分隔：`key translate filter commit idle`（或带 `on_` 前缀） | 只调用列出的回调；不写则调用 hook.lua 里定义的全部回调 |
| `capabilities` | 列表或逗号分隔：`clear_composition`、`override_empty_tree`、`toggle_mode`、`transform_text`、`navigation`、`candidate_annotation` | 声明后才能用对应的特权。各项版本门槛和实装要求见[兼容性说明](compatibility.md) |
| `settings` | 见第六节 | 插件设置 |

从 Nova 1.0.6.3-beta.10 起，[`keymap-letter-cursor`](../plugins/keymap-letter-cursor) 在 `on_key` 请求移动当前组字光标，[`aux-code-hint`](../plugins/aux-code-hint) 通过 `on_annotate` 返回显示标签。两者均不改写主输入、首选或上屏内容。投稿时只声明所需权限，不能使用系统键盘钩子。

### 3. 加载与执行

- `hook.lua` 必须 `return` 一个表，里面放需要的回调。顶层代码（`return` 之前的部分）在加载时运行一次，受和回调一样的限额；适合在这里调用 `nova.set_alt_gate`、`nova.services.register`。
- 加载时机：启动后第一次按键、以及每次热重载（导入、删除、开关任一插件或改插件设置）。
- 多个钩子插件按 `priority` 从大到小依次执行。
- 钩子处理器在按键处理链里几乎最靠前：排在中英切换（ascii_composer）、形码、拼音、词块树按键处理之前，所以 `on_key` 能看到所有按键，包括按键松开事件和英文模式下的按键。
- `on_filter` 排在整句解码、语言模型、中英混输等所有内置过滤之后，看到的是最终的候选列表，词块树（`nova_tree`）已经生成。
- **任何回调（包括加载时的顶层代码）报错、超时或超内存，这个插件就被禁用**，直到下一次热重载。错误写进 Nova 的日志（`nova_hooks: disabled '<id>' ...`）。

### 4. 回调

**`on_key(key, ctx)`**

- `key` 是 Rime 的按键对象（不是只读代理），常用：`key.keycode`（X11 键码，如 `0x61` 是 `a`，`0xffc5` 是 F8）、`key:ctrl()`、`key:alt()`、`key:shift()`、`key:release()`。
- 返回值：`true` 或 `1` 吃掉这个键，后面的插件和 Nova 都看不到；`0` 拒绝，Nova 不处理，按键直接交给应用；`nil`、`false`、`2` 或其他值放行给下一个插件和 Nova。
- 只有这里和 `on_idle` 能调用 `nova.commit_text`。

**`on_translate(input, seg, ctx)`**

- `input` 是当前段在引擎里的输入串（自然码编码，见术语表）；`seg` 是 Rime 的段对象，常用 `seg.start`、`seg._end`、`seg:has_tag("abc")`。
- 返回列表，每项可以是字符串，或表 `{ text = "…", comment = "…", quality = 数字, type = "…", start = 数字, _end = 数字 }`。`start` / `_end` 不写时用这一段的范围，`type` 默认 `"hook"`。不匹配时返回 `nil`。
- 这些候选进入普通候选流程，之后还要经过整句解码和语言模型。不要用很大的 `quality` 去抢首选（约定，见红线）。

**`on_filter(cands, ctx)`**

- `cands` 是当前候选列表，每项是只读的候选代理，可读字段：`text`、`comment`、`type`、`start`、`_start`、`_end`、`quality`、`preedit`。写字段会报错并禁用插件。
- **必须返回新列表才生效**，原地修改无效；返回 `nil` 表示不改。下一个插件看到的是上一个插件的结果。
- 返回的列表里可以放原来的候选代理（会还原成原候选），也可以放新的表 `{ text = …, comment = …, start = …, _end = …, quality = … }`。**新表一定要写 `start` 和 `_end`**，不写时范围是 0–0。
- 首选保护（沙盒强制）：词块树存在时，返回列表的第 1 项必须是原来的 `cands[1]` 那个对象本身（不是文字相同的新对象），否则**整个返回值被丢弃**，并记一条警告。词块树为空时，只有声明了 `override_empty_tree` 的插件可以换掉第 1 项；没声明的同样要保留原首选。
- 给词块挂备选用 `nova.tree.add_alts`，不要改列表。

**`on_commit(text, ctx)`**：用户上屏后调用，`text` 是上屏的文字。返回值忽略。适合配合 `nova.storage` 记忆用户的选择。

**`on_idle(ctx)`**：用户停顿到了 `nova.request_idle` 或停顿门控设定的时间后，对所有定义了 `on_idle` 的插件各调用一次，然后 Nova 重跑一遍过滤流程（所有插件的 `on_filter` 再执行一次，这时 `nova.is_idle(ctx)` 为真）。**只想在停顿后刷新备选的插件不需要定义 `on_idle`**：刷新不依赖它。只有要在停顿那一刻做事（例如 `nova.commit_text`）才定义它。

### 5. `ctx` 代理

传给回调的 `ctx` 是只读代理，写任何字段都会报错并禁用插件：

| 成员 | 说明 |
|---|---|
| `ctx.input` | 引擎输入串（自然码编码，可能含大写辅助码和简拼的 `V`：全拼简拼，以及装了「双拼简拼混输」时的双拼简拼） |
| `ctx.caret_pos` | 引擎光标位置（Nova 的引擎光标通常在末尾；用户可见的光标用 `nova.layout(ctx).cursor`） |
| `ctx:is_composing()` | 是否在输入中 |
| `ctx:get_commit_text()` | 当前会上屏的文字 |
| `ctx:get_option(name)` | 读开关，例如 `ascii_mode`、`ascii_punct`、`full_shape`、`english`（中英混输）、`zrm`、`quanpin` |
| `ctx:get_property(name)` | 只能读下列属性，其他返回 `nil`：`nova_tree`、`nova_qp_raw`、`nova_layout`、`nova_layout_type`、`nova_cursor`、`nova_idle_state`、`nova_idle_ms`、`nova_plugins_gen`。一般用下面的 `nova.layout`、`nova.tree.blocks` 就够了，不必自己解析 |

### 6. `nova` API

`nova` 表本身只读。标「计入宿主调用」的函数每次回调合计最多 256 次（见限额）。

**基本信息与数据文件**

| 函数 | 说明 |
|---|---|
| `nova.id`、`nova.dir` | 插件 id、插件目录（以 `/` 结尾） |
| `nova.read_file(rel)` | 读插件目录里的文件，返回内容；失败返回 `nil, 错误信息`。拒绝绝对路径和 `..` |
| `nova.settings` | 设置的只读表（manifest 默认值合并用户修改），`nova.settings.key` 读取，可用 `pairs` 遍历 |
| `nova.get_setting(key, fallback)` | 读一个设置，没有时返回 `fallback` |
| `nova.now_ms()` | 单调毫秒数，只能用来算间隔，不是墙钟时间，不要存进 `nova.storage` |
| `nova.random([m [, n]])` | 同 `math.random`，自动播种 |

沙盒里没有 `os`，拿不到日期时间。需要日期时间请用 phrase 插件的占位符。

**持久化：`nova.storage`**（每个插件一份，存在用户目录的 `plugin_data/<id>.tsv`）

| 函数 | 说明 |
|---|---|
| `nova.storage.get(key)` | 返回字符串或 `nil` |
| `nova.storage.set(key, value)` | `key` 是 1–128 字节的字符串；`value` 用 `tostring` 转成字符串，单值不超过 4096 字节。`value` 为 `nil` 时删除这个键。成功返回 `true`；超出配额（1000 个键，或所有键和值合计 64 KB）返回 `false` |
| `nova.storage.all()` | 返回全部键值的副本 |

没有 `delete` 函数，删除用 `set(key, nil)`。每次 `set` 都会写盘，不要在每次按键时写。

**查词与编码换算**（都计入宿主调用）

| 函数 | 说明 |
|---|---|
| `nova.lookup(code, limit)` | 按自然码编码查词。`code` 是 1–32 字节的字符串；`limit` 默认 8，限制在 1–32。返回 `{ {text, code_len, quality}, … }`，只含正好覆盖整个 `code` 的词：先是已启用词库插件的词（`quality` 是权重），再是主词库的结果。每次回调最多 64 次，超过后静默返回 `{}` |
| `nova.lookup_pinyin(pinyin, limit)` | 同上，参数是空格分隔的全拼音节（`"ni hao"`）；有不认识的音节时返回 `{}`。同样计入 64 次 |
| `nova.layout(ctx)` | 返回当前打法信息，见下表 |
| `nova.sp_to_zrm(keys, layout_id)` | 把双拼按键串（偶数长度，每两个键一个音节）换成自然码编码；有任何一对查不到就返回 `nil`。`layout_id` 不写时用当前方案 |
| `nova.sp_initial(key, layout_id)` | 把一个声母键换成简拼编码（自然码声母键 + `V`，如 `"lV"`），查不到返回 `nil` |
| `nova.sp_keys(layout_id)` | 返回该双拼方案的 `{ [两键] = 自然码编码 }` 副本 |

`nova.layout(ctx)` 的返回值：

| 字段 | 说明 |
|---|---|
| `id` | 当前打法：`"zrm"`、`"quanpin"`、`"table"`，或双拼插件的 id |
| `is_quanpin` / `is_shuangpin` / `is_table` | 打法类别（自然码和所有双拼插件都算 `is_shuangpin`） |
| `input` | 引擎输入串（同 `ctx.input`）：自然码编码，辅助码是大写字母，简拼音节含 `V`（全拼简拼；装了「双拼简拼混输」时还有双拼简拼，包括句末单独打的一个键） |
| `raw` | 用户实际敲的字母。自然码下等于 `input`；全拼和其他双拼方案下是原始拼音 / 按键 |
| `focused` | 是否有焦点块 |
| `cursor` | 用户可见光标在 `input` 里的位置，没有焦点时等于 `#input` |
| `covered_to` | 词块树从 0 开始连续覆盖到的字节偏移，无词块时为 `0`（1.0.6.3+）。判断整串输入已被词块树连续覆盖可用 `info.covered_to == #info.input and #info.input > 0` |
| `pending` | 布尔值：当前输入末尾是否有尚未敲完的待定音节（1.0.6.3+）。全拼合并未完成音节状态，双拼合并末尾未覆盖单字母；形码恒为 `false` |

判断「输入里有没有辅助码」的标准写法是 `info.input:gsub("V", ""):find("%u")`：先去掉简拼的 `V`（全拼和双拼混输都有），再找大写字母。

**词块树：`nova.tree`**

`nova.tree.blocks(ctx)` 返回词块列表，每项：

| 字段 | 说明 |
|---|---|
| `index` | 序号，从 1 开始 |
| `from`、`to` | 这块在输入串里的起止字节位置（`to` 不含） |
| `key` | 这块的编码 |
| `text` | 这块当前的文字 |
| `pinned` | 用户选过 |
| `focused` | 是焦点块 |
| `overview` | 是挂着候选列的块 |
| `aux` | 辅助码筛字块（`x` 标记） |
| `typo` | 打错键尾块（`t` 标记） |
| `flags` | 原始标记串，一般不需要自己解析 |
| `alts` | 已有备选 `{ {text, to, from, code}, … }` |

`nova.tree.add_alts(ctx, block_index, alts, opts)` 给一个词块追加备选，成功返回 `true`，否则 `false`：

- `block_index` 不写时是最后一块。
- `alts` 每项可以是字符串，或 `{ text = "…", from = 数字, to = 数字, code = "…" }`：
  - `to` 不写时用这块的 `to`，`from` 不写时用这块的 `from`。备选可以比这块长或短（例如把末块和后面的字母合成一个词）。
  - `code`：用户选中这个备选时，**整段输入串被替换成 `code`**，然后重新解码。所以 `code` 必须是替换后完整的新输入串（自然码编码，只能是小写字母），不只是这一块的编码。纠错类插件用它修正打错的键。
- 自动去掉和这块文字或已有备选重复的项；文字和 `code` 里的控制字符被删掉。
- `opts.max_alts`：这块备选总数上限（含已有的），默认 9，限制在 1–9。
- `opts.open_overview`：默认 `true`。当前没有焦点块、也没有别的块挂着候选列时，给这块加上候选列标记，让备选直接带数字显示；否则备选照样挂上，用户 Tab 到这块时才看到。
- **以下情况沙盒直接拒绝（返回 `false`，什么都不挂）**：输入串去掉简拼占位符 `V` 后仍有大写字母（即打了辅助码），或含反引号；任一词块是辅助码筛字块或打错键尾块；插件给的 `to` / `from` 不是整数、小于 0 或超过输入长度，或 `from >= to`（只丢这一项）。

**焦点态（`focused`）与 `from`/`to` 行为**：

- 有焦点块（`info.focused == true`）时，`add_alts` 仍允许往既有词块挂备选，但 `opts.open_overview` 不会展开其他块的候选列；此时数字键只选择**焦点块**的备选。
- 插件可按需求在 `info.focused` 时直接跳过，或找到 `b.focused == true` 的块仅给它挂备选：

```lua
-- 1) 仅给焦点块挂备选（未聚焦时跳过）
for _, b in ipairs(blocks) do
    if b.focused then
        nova.tree.add_alts(ctx, b.index, { b.text .. "!" })
        break
    end
end

-- 2) 跨块备选：挂在末块上，用 from/to 覆盖最后两块（选中时替换 [from, to) 整个区间）
if #blocks >= 2 then
    local prev, last = blocks[#blocks - 1], blocks[#blocks]
    nova.tree.add_alts(ctx, last.index, {
        { text = "合成词", from = prev.from, to = last.to },
    })
end
```

`nova.tree.clear(ctx)`：需要 `override_empty_tree` 能力（没声明时调用会报错并禁用插件）。只在没有可解析的词块时清空词块树属性，返回是否清空。

**上屏与清空**

| 函数 | 说明 |
|---|---|
| `nova.commit_text(text)` | 直接上屏 `text`，成功返回 `true`。**只在 `on_key` 和 `on_idle` 里有效**，其他回调里返回 `false` |
| `nova.clear_composition(ctx)` | 清空当前输入，成功返回 `true`。需要 `clear_composition` 能力，没声明时调用会报错并禁用插件 |

**非纯汉字 / 排版动作类增强的推荐范式**（Emoji、成对符号包裹等）：Nova 的学词规则要求「字数等于音节数」，且词块树内的固定段（`nova_pins`）假设每个音节对应一个汉字。带 Emoji 或成对符号的文本既不会进个人词库，也不应长期固定在词块树中（会破坏逐字偏移，还可能把原学词误标为退回）。如需提供这类增强，请参考官方插件 `emoji-suggest`：预览阶段可用 `add_alts` 挂备选；当用户在 `on_key` 中按下明确命令键、或按数字键选中插件挂出的非纯汉字备选时，**先调用 `nova.commit_text(...)`，成功后再调用 `nova.clear_composition(ctx)`**（切勿先 `clear_composition`，否则开启「标点暂存」插件时会清掉暂存前文 `nova_pending_prefix`）。这是用户显式触发的动作，不违背「打字过程首选稳定」红线。

**停顿刷新**

| 函数 | 说明 |
|---|---|
| `nova.request_idle(ctx, delay_ms)` | 请求「用户停顿 `delay_ms` 毫秒后刷新一次」。`delay_ms` 限制在 50–10000；多个请求取最小值。输入为空、或当前输入已经触发过停顿时返回 `false`。**在 `on_filter` 里调用**：只要有插件定义了 `on_filter`，`on_key`、`on_translate` 里发出的请求会在过滤开始时被清掉 |
| `nova.is_idle(ctx)` | 当前是否处在这串输入的停顿刷新里。每串输入只会触发一次停顿；用户再按任何键就重新计算 |
| `nova.set_alt_gate({ auto_show = 布尔, idle_ms = 数字 })` | 注册停顿门控（`idle-reveal` 插件用它）。`idle_ms` 限制在 0–10000；传 `nil` 撤销。一般在顶层代码里调用 |
| `nova.alt_gate_allow(ctx)` | 增强插件挂备选前问一句「现在该不该显示」。规则：输入为空返回 `false`；有焦点块返回 `true`；没有任何门控插件返回 `true`；任一门控 `auto_show = false` 返回 `false`；取所有门控里最大的 `idle_ms`，为 0 时返回 `true`，否则停顿到了才返回 `true`，没到就自动请求停顿刷新并返回 `false` |

**插件间共享数据：`nova.services`**

| 函数 | 说明 |
|---|---|
| `nova.services.register(name, value)` | 以 `name` 发布一份数据。`value` 只能是字符串、数字、布尔值和由它们组成的表（键是字符串或数字，嵌套不超过 8 层），注册时深拷贝。含函数等其他类型时返回 `false` |
| `nova.services.unregister(name)` | 撤销自己发布的 |
| `nova.services.get(name)` | 返回 `{ {plugin_id, value}, … }`，按插件执行顺序，`value` 是深拷贝 |

### 7. 沙盒与限额

**可用的全局名字只有这些**：`math`（没有 `randomseed`）、`string`、`table`、`utf8`、`ipairs`、`pairs`、`next`、`tonumber`、`tostring`、`type`、`select`、`pcall`、`xpcall`、`error`、`assert`、`nova`。

没有：`os`、`io`、`package`、`require`、`debug`、`load`、`dofile`、`loadfile`、`_G`、`setmetatable`、`getmetatable`、`rawget`、`rawset`、`rawequal`、`print`、`coroutine`、`collectgarbage`。全局的 `unpack` 也没有，用 `table.unpack`。

**静态扫描**：校验时去掉注释和字符串后，代码里出现 `os.`、`io.`、`package.`、`debug.`、`require(`、`dofile(`、`loadfile(` 直接拒绝。

**每次回调的限额**（超出即禁用插件，`pcall` 拦不住）：

| 项目 | 上限 |
|---|---|
| Lua 指令 | 50,000 条（宿主函数内部执行的不算） |
| 宿主调用 | 256 次，只计 `lookup`、`lookup_pinyin`、`layout`、`sp_to_zrm`、`sp_initial`、`sp_keys` |
| 查词 | 64 次（`lookup` + `lookup_pinyin`），超过后返回 `{}`，不禁用 |
| 内存增量 | 8 MiB（由宿主提供的分配器限制） |
| `string.rep` 单次输出 | 65,536 字节 |

**延迟预算**：每个回调控制在 5 ms 以内，越快越好。对不相关的输入在函数开头就 `return nil`；耗时计算放到停顿刷新时做。

### 8. 红线

Nova 的核心要求是「整句首选稳定、辅助码精确、增强零副作用」。装了插件之后，主解码和语言模型的输入输出应该和没装时一样；插件只能在旁边挂备选。

**沙盒强制执行的**（违反会报错禁用插件，或者调用被拒绝）：

1. `ctx`、候选、`nova` 都是只读的，不能改 `ctx.input`、不能清空输入（除非声明 `clear_composition`）。
2. `on_filter` 在词块树存在时不能换掉或挪走 `cands[1]`，违反时整个返回值被丢弃。词块树为空时也只有声明 `override_empty_tree` 的插件能换首选。
3. `nova.tree.add_alts` 在输入有辅助码（大写字母或反引号）、或任一词块是辅助码筛字块 / 打错键尾块时拒绝挂备选。
4. `nova.services` 只传数据，不能传函数。
5. `nova.commit_text` 只在 `on_key`、`on_idle` 里有效。
6. 指令、宿主调用、查词、内存、`string.rep` 限额。

**沙盒管不到、必须自己遵守的约定**：

1. **辅助码和打错键优先**：只要 `info.input:gsub("V", ""):find("%u")` 为真，或 `nova.tree.blocks(ctx)` 里任一块的 `aux` 或 `typo` 为真，增强插件在回调开头就原样返回，什么都不做（不只是不挂备选，也不要改列表、不要请求停顿）。其中 `info = nova.layout(ctx)`。
2. **树未覆盖 / 拒挂时静默降级**：当 `info.pending` 为真、树未连续覆盖（`info.covered_to < #info.input`），或因 `aux`/`typo` 块导致 `add_alts` 返回 `false` 时，均属于正常保护。依赖词块树的插件应静默降级，不清空状态也不代提交；无预览期间 Space / Enter 仍放行沿原生路径处理。建议在插件 `README.md` 写明「未确定音节或焦点块期间无预览、Space / Enter 仍原生上屏」。
3. **只读增强**：简拼、纠错、缩写一类的增强只在 `on_filter` 里查词，用 `nova.tree.add_alts` 挂成备选。不要通过 `on_translate` 插入高 `quality` 的候选去抢首选，也不要无故重排 `cands` 的第 2 项以后。
4. **完整双拼零打扰**（双拼简拼类插件）：没有焦点块（`not info.focused`），且整串 `raw` 已经能切成完整双拼（偶数长度且 `nova.sp_to_zrm(info.raw, info.id) ~= nil`）时，不要弹出跨音节的简拼备选。
5. `override_empty_tree` 只用于词块树还没建出来时的合理场景。比如只敲了一个声母、还没有词块时，把「了」「的」「吗」这类单字排到最前。
6. 不要试图通过其他插件类型（例如 `algebra`）注入全局单声母简拼规则：那会改变主解码的切分和排序，破坏辅助码筛字和语言模型纠错。

### 9. 完整示例：末词表情备选

最后一个词块是「哈哈」「好的」等词时，给它挂一个带表情的备选。用到了设置、`nova.layout`、`nova.tree.blocks` 的 `aux` / `typo` 字段和 `add_alts`。这个示例在真实的 `nova_hooks.lua` 运行时里测过。

`manifest.yaml`：

```yaml
id: demo-emoji-alts
type: hook
name: 示例：末词表情备选
description: 末尾词块是「哈哈」「好的」等常用词时，给它挂一个带表情的备选
version: 1.0.0
author: Nova Community
license: MIT
min_nova: 1.0.6
hook_point: [filter]
settings:
  style: {type: select, label: "备选样式", options: "append:文字加表情|only:只要表情", default: "append"}
files:
  hook.lua: <sha256>
```

`hook.lua`：

```lua
-- 末尾词块命中下表时，给它挂一个带表情的备选。只读增强：不改输入串，不动首选。
local EMOJI = {
    ["哈哈"] = "😂",
    ["好的"] = "👌",
    ["谢谢"] = "🙏",
    ["加油"] = "💪",
}

return {
    on_filter = function(cands, ctx)
        local info = nova.layout(ctx)
        -- 红线：输入里有辅助码（大写字母；简拼的通配符 V 不算）时原样返回。
        if info.input:gsub("V", ""):find("%u") then return nil end
        local blocks = nova.tree.blocks(ctx)
        if #blocks == 0 then return nil end
        -- 红线：任一词块在辅助码筛字（aux）或打错键尾块（typo）状态时原样返回。
        for _, b in ipairs(blocks) do
            if b.aux or b.typo then return nil end
        end
        -- 可选：服从停顿门控插件（如 idle-reveal）；没装门控插件时总是放行。
        if not nova.alt_gate_allow(ctx) then return nil end

        local last = blocks[#blocks]
        local emoji = EMOJI[last.text]
        if not emoji then return nil end
        local text = (nova.settings.style == "only") and emoji or (last.text .. emoji)
        nova.tree.add_alts(ctx, last.index, { text })
        return nil -- 返回 nil：候选列表不变
    end,
}
```

自然码下打 `haha`（哈哈），候选列会出现「哈哈😂」，按数字键选中。

---

## 六、插件设置（`settings`）

manifest 里可以声明 `settings:`，插件管理器（macOS 和 Windows）会画出对应的开关、滑块和下拉框，用户的修改存在用户目录的 `plugin_settings/<id>.tsv`，改完立即热重载。

```yaml
settings:
  auto_show: {type: bool, label: "自动显示新增备选", default: true}
  idle_sec: {type: slider, label: "停顿时间", min: 0, max: 5, step: 0.5, default: 2, unit: "秒", hint: "0 秒立即显示"}
  hotkey: {type: select, label: "一键直发热键", options: "f8:F8 键|f9:F9 键|none:关闭", default: "f8"}
```

- 每个设置一行，缩进 2 个空格，值是单行的 `{…}` 映射。键名匹配 `^[A-Za-z0-9_]{1,64}$`。每项必须有 `type` 和 `label`，可选 `hint`。
- `bool`：`default` 是 `true` 或 `false`，读出来是布尔值。
- `slider`：`min`、`max`、`default` 必填，写成 `-?数字[.数字]`，要求 `min < max` 且 `min <= default <= max`；可选正数 `step`、单位 `unit`。读出来是数字，超出范围时夹到边界。
- `select`：`options` 写成 `值:显示名|值:显示名`，`default` 必须是其中一个值。读出来是字符串。
- 映射里用逗号分隔各项，所以含逗号、冒号或 `#` 的文字要加引号。没有转义：引号里不能再出现同一种引号；选项的值里不能有 `:` 和 `|`，显示名里不能有 `|`。
- 任何类型的插件都可以写 `settings`（能通过校验，管理器也会显示）。hook 插件能读到全部（`nova.settings` / `nova.get_setting`）；punct 插件只认 `lead`（前导键，见 punct 一节）；其他类型写了没有效果。
- 同时启用的多个 `on_key` 插件如果都有名为 `hotkey` 或 `leader` 的设置且值相同（非 `none` / `off`），Nova 会在日志里记一条冲突。

---

## 七、开发、测试与打包

### 1. 只用本仓库的工具

```bash
git clone https://github.com/nova-ime/nova-plugins.git
cd nova-plugins
mkdir my-plugin            # 文件夹名 = id
# 写 my-plugin/manifest.yaml（files: 先留空）、数据文件、README.md

# 回填 files: 的 SHA-256（每次改了文件都要重新 seal）
python3 scripts/novaplugin.py seal my-plugin

# 校验（有错误时退出码为 1）
python3 scripts/novaplugin.py check my-plugin --quanpin scripts/nova_quanpin.txt

# 校验通过后打包成 .novaplugin（zip，manifest.yaml 在根上）
python3 scripts/novaplugin.py pack my-plugin my-plugin.novaplugin --quanpin scripts/nova_quanpin.txt
```

- `check` 和 `pack` 都要带 `--quanpin scripts/nova_quanpin.txt`，否则双拼覆盖率和词库音节不检查。
- 辅助码插件的 99% 覆盖率要 `--base <nova_wx.base.txt>`，本仓库不带这个文件，导入 Nova 时会自动检查。
- `check` 也可以直接检查 `.novaplugin` 文件。

### 2. 在 Nova 里试用

推荐流程：`pack` 之后在 Nova 的插件管理器里点「导入插件…」，或双击 `.novaplugin` 文件。导入时 app 会再校验一遍（含辅助码覆盖率），导入后立即启用（模型插件除外）并热重载。改了文件就重新 `seal`、`pack`、导入，同 id 的会被替换。

导入后的插件文件和数据在用户目录里：

| | macOS | Windows |
|---|---|---|
| 插件 | `~/Library/NovaSquirrel/plugins/<id>/` | `%AppData%\Nova\plugins\<id>\` |
| 插件设置 | `~/Library/NovaSquirrel/plugin_settings/<id>.tsv` | `%AppData%\Nova\plugin_settings\<id>.tsv` |
| `nova.storage` 数据 | `~/Library/NovaSquirrel/plugin_data/<id>.tsv` | `%AppData%\Nova\plugin_data\<id>.tsv` |

Windows 的用户目录可被注册表 `HKCU\Software\Nova` 的 `RimeUserDir` 改到别处。直接把文件复制进这些目录不会触发热重载，也绕过了导入校验；需要时在插件管理器里把插件关掉再打开一次。钩子插件因报错被禁用后，也用这个办法重新加载。

### 3. 可选：`nova_plugin_cli.py`（在 nova-macos 仓库里）

如果你同时有 `nova-macos` 仓库，`nova-macos/scripts/nova_plugin_cli.py` 还提供：

```bash
CLI=/path/to/nova-macos/scripts/nova_plugin_cli.py
python3 "$CLI" schema                          # 打印支持的类型和字段
python3 "$CLI" validate --fix-hashes my-plugin # 回填哈希并校验（内部调用 novaplugin.check）
python3 "$CLI" bench my-plugin                 # hook 插件延迟冒烟测试，需要本机有 lua
python3 "$CLI" install --enable my-plugin      # 复制到 ~/Library/NovaSquirrel/plugins/<id>/ 并写入启用开关（仅 macOS）
python3 "$CLI" rollback my-plugin              # 删除；加 --disable-only 只关闭
```

`bench` 用桩数据（假的 `nova` API 和固定的 `ctx`）把 hook.lua 里定义的 `on_key`、`on_translate`、`on_filter`、`on_commit`、`on_idle` 依次各调用一次算一轮，要求平均每轮小于 5 ms。桩数据不代表真实输入，它只能发现明显的性能问题，不能代替在 Nova 里实测。

---

## 八、提交到插件市场

Nova 的插件市场直接读取本仓库的 `registry.json`，下载 `dist/<id>.novaplugin` 或 `external.json` 里登记的外部包，校验 SHA-256 后安装。插件中心拒绝下载超过 **32 MiB**（非模型插件）或 **4 GiB**（模型插件）的包，`build_registry.py` 打包时也会拦下超限的包。

**推荐：开「提交插件」Issue，自动收录。** 不用会 git：

1. 本地打包并通过校验（见第六节），把 `.novaplugin` 放到长期有效的 https 地址（例如你自己仓库的 Release 附件）。
2. 打开[「提交插件」Issue](https://github.com/nova-ime/nova-plugins/issues/new?template=submit-plugin.yml)（插件中心底部「提交插件…」按钮也通向这里），填下载地址。
3. GitHub Action（`scripts/ingest_submission.py`）下载并按与 Nova 相同的规则校验，只做静态校验，不执行包里的任何内容：
   - 不通过：在 Issue 里回复原因；修好后编辑 Issue、换成新地址会重新校验。
   - 通过：自动开 PR。普通插件收进 `plugins/<id>/`、由本仓库重新打包；模型插件只在 `external.json` 登记下载地址、SHA-256 和大小，所以这个地址必须长期有效、内容不再改动。
4. 维护者审核 PR（内容与说明相符、许可证合适、hook 逻辑无恶意）后合并上架。

额外要求：包里必须有 `README.md`，`description` 不能为空；更新已上架插件时 `version` 必须更高。

### 投稿与维护权限

- 首次投稿通过后，机器人在同一个 PR 中把 Issue 原作者的 [GitHub 数字 ID](https://docs.github.com/en/rest/users/users#get-a-user-using-their-id) 加入 [maintainers.json](../maintainers.json)。合并后才生效。审核时请核对账号、插件来源、许可证和文件差异，特别是 `hook.lua`、权限和回调变化。
- 更新普通插件或外部模型时，必须由登记账号开 Issue。编辑、重开、补标签仍按原作者核验，不按触发人、用户名或 manifest 的 `author` 判断。校验失败不会创建或更新 PR。
- 一个插件可有多个维护者，例如 `"example": [123, 456]`。空数组 `[]` 表示官方维护，仅接受手工 PR。已上架却缺少登记的 ID 也不接受自动更新。共同维护、转让、撤销或补登记，请附原投稿和双方确认记录，另开只修改登记表的 PR，由市场维护者核实。不要修改插件包或市场索引来授权。
- 本地可运行 `python3 scripts/ingest_submission.py URL --report report.md --dry-run` 检查包格式，不验证身份。加 `--issue-author-id 123` 可模拟权限检查；正式收录必填，工作流只从 GitHub 事件取值。本地传参不能证明账号归属。

### 手工提交 PR

任何人都可以贡献修复，不需要登记身份。手工上架新插件时，请在 `maintainers.json` 加入对应 ID 和经确认的数字账号数组；由官方接管则填 `[]`。提交前运行 `python3 scripts/test_submission_ownership.py` 检查登记表。

**方式一：源码放进 `plugins/<id>/`（数据插件和 hook 插件）**

1. 在 `plugins/<id>/` 放插件文件夹，manifest 里要有非空 `description`，建议附中文 `README.md`。
2. 回填哈希、生成 `dist/<id>.novaplugin` 并更新 `registry.json`：

   ```bash
   python3 scripts/build_registry.py --seal
   python3 scripts/build_registry.py --check
   ```

3. 提交 Pull Request，包含 `plugins/<id>/`、`dist/<id>.novaplugin` 和 `registry.json`。

**方式二：在 `external.json` 登记外部包（大模型或独立仓库）**

1. `python3 scripts/novaplugin.py pack <dir> <id>.novaplugin --quanpin scripts/nova_quanpin.txt`，上传到 GitHub Release 或其他 HTTPS 地址。
2. 在仓库根目录的 `external.json`（数组）里加一项：`id`、`type`、`name`、`version`、`author`、`license`、`description` 必填，`download_url` 必须以 `https://` 开头，`sha256` 是 64 位小写十六进制，`size` 是字节数（正整数）；可选 `min_nova_version`、`homepage`、`readme`。
3. 运行 `python3 scripts/build_registry.py` 更新 `registry.json`，提交 Pull Request。

如果新版本的 Nova 依赖插件市场里的新插件，先合并插件仓库，再发布 Nova 安装包。
