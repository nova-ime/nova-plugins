# nova-plugins

Nova 星语输入法（`v1.0.6+`）**官方插件市场索引仓库、官方插件集合与开发者工具包（SDK / 文档 / AI Skill）**。

Nova 客户端（macOS 与 Windows）的内置「插件市场」直接读取本仓库的静态索引 [`registry.json`](registry.json)，按 SHA-256 校验下载并一键安装 `dist/<id>.novaplugin`（或 `external.json` 登记的外部大型语言模型包），全程无需后端服务器，安装后热加载即时生效。

## 社区工具

制作插件或开发编辑器时，可用[离线兼容检查器](docs/compatibility.md)检查目标平台和具体测试版。简繁转换请用插件 1.1.0 或更新版本，需两端 Beta.2 起；静态图片皮肤和字体需 macOS Beta.6、Windows Beta.8 起。这里的 Beta 均指 1.0.6.3 系列。

### [星语皮肤工坊](https://github.com/Violet-Ever86/Nova-skin-studio)（仅限 Windows x64）

[Violet-Ever86](https://github.com/Violet-Ever86) 开发的独立编辑器，可设计候选框、图片装饰和配色。工坊本身不在插件中心安装。导出的 `.novaplugin` 主题可在支持相应外观功能的 Nova 客户端中导入。

**[下载工坊（仅限 Windows x64）](https://github.com/Violet-Ever86/Nova-skin-studio/releases/tag/v1.0.6.3-beta.8)** · 适配 Nova 1.0.6.3-beta.8。在作者发布页的 Assets 中选择自带运行库的独立版 `NovaSkinStudio-1.0.6.3-beta.8.exe`。程序未签名，可用同页的 `SHA256SUMS.txt` 核对文件。

作者已在[工坊 v0.1.0 发布页](https://github.com/Violet-Ever86/Nova-skin-studio/releases/tag/v0.1.0)更新龙娘示例。新版沿用 `DragonGirl-v2.novaplugin` 文件名，请认准皮肤版本 **1.0.2**。该版本已通过 Nova Beta.8 和 Beta.10 的格式校验，macOS 和 Windows 实装验证尚未完成。

龙娘示例使用了 B 站 `@ZipZipPipe` 的插画，仅供个人非商业测试，未在官方插件市场上架。详见[社区讨论](https://github.com/nova-ime/nova-plugins/issues/5#issuecomment-7962352794)。

### 分享社区作品

欢迎用 Issue 或 PR 分享你制作的工具和主题，附上项目链接、适用版本与素材授权范围即可参与讨论。

---

## 一、插件一览（含社区投稿）

| 分类 | 插件 ID | 名称 | 说明 |
|---|---|---|---|
| **双拼方案** | `abc` | 智能ABC双拼 | zh 在 `A`、ch 在 `E`、sh 在 `V`，零声母用 `O` 开头 |
| | `daniu` | 大牛双拼 | `den` 和 `dia` 同键，打不出 `den` |
| | `guobiao` | 国标双拼 | zh 在 `V`、ch 在 `I`、sh 在 `U` |
| | `lantian` | 蓝天双拼 | zh 在 `V`、ch 在 `I`、sh 在 `U`；`den` 和 `dia` 同键 |
| | `pyjj` | 拼音加加双拼 | zh 在 `V`、ch 在 `U`、sh 在 `I`，零声母用 `O` 开头 |
| | `shoudao` | 首道双拼 | zh 在 `V`、ch 在 `I`、sh 在 `E`；`den` 和 `dia` 同键 |
| | `ziguang` | 紫光双拼 | zh 在 `U`、ch 在 `A`、sh 在 `I`，ing 在分号键 |
| **形码** | `wubi86` | 五笔 86 | 五笔 86 整句输入，分号断开短码，整句按上下文挑字 |
| **辅助码** | `aux-tiger` | 虎码 | 按字形取码，快速挑出想要的字 |
| | `aux-wubi` | 五笔 | 用字的首、末字根挑字 |
| | `aux-hanxin` | 汉心码 | 加形码快速挑字 |
| | `aux-shouyou` | 首右 | 按字的首部和右部取码挑字 |
| | `aux-shyplus` | 首右+ | 首右的改进版，重码更少 |
| | `aux-wx` | 万象形码 | 两个字母的形码，常用字和生僻字都能挑（数据来自万象拼音项目，CC-BY-4.0） |
| **模糊音（只给 1.0.6.2 及以前）** | `fuzzy-mandarin` | 普通话常见模糊音 | 平舌翘舌、前后鼻音、`n` 和 `l` 互通。Nova 1.0.6.3 起模糊音内置在设置里，插件中心不再列出这三个 |
| | `fuzzy-south` | 南方模糊音 | 平舌翘舌、前后鼻音互通 |
| | `fuzzy-chuan` | 川渝模糊音 | `n` 和 `l`、`f` 和 `h`、平舌翘舌、前后鼻音互通 |
| **键位** | `keymap-emacs` | Emacs 编辑键位 | `Ctrl+B/F/A/E` 移光标，`Ctrl+H/D/K/T/G` 删改字母，`Alt+F/B` 换词块，`Alt+D`/`Alt+退格` 删词块 |
| | `keymap-vim` | Vim 光标键位 | `Ctrl+H/L` 在词块之间切换，`Ctrl+J/K` 逐个字母移光标 |
| | `focus-back` | 选错词重新选 | 用 Shift+↑ 或 F1 回到上一词块，Shift+↓ 前进。感谢 [sinper](https://github.com/sinper-zyj/nova-focus-back) 投稿 |
| | `pending-punctuation` | 标点暂存 | 标点留在输入框里作为分句边界，整段打完按空格一次上屏（需 Nova 1.0.6+） |
| **输入增强** | `abbrev-memory` | 英文缩写与选词记忆 | 打常用英文缩写可以选完整写法，选得多的排到前面 |
| | `english-complete` | 英文词头补全 | 全拼中英混输时，英文词打满 4 个字母就能从备选里选完整单词 |
| | [`keymap-letter-cursor`](plugins/keymap-letter-cursor) | 字母光标键位 | 全拼输入 `nihao` 后按 Ctrl+H，光标停在 `ni\|hao`。支持循环跳转，可改用 Alt。需 Nova 1.0.6.3-beta.10 起，改编自 [ayhfgkx 的投稿 #9](https://github.com/nova-ime/nova-plugins/pull/9) |
| | [`aux-code-hint`](plugins/aux-code-hint) | 候选辅助码 | 在单字候选旁显示辅助码。使用自然码辅助码时，输入 `ni` 可见「尼」的提示 `u`，输入 `niU` 筛字。需 Nova 1.0.6.3-beta.10 起，改编自 [ayhfgkx 的投稿 #10](https://github.com/nova-ime/nova-plugins/pull/10) |
| | `sp-jianpin` | 双拼简拼 | 只打声母也能出词（`wm` 出「我们」），简拼出的词放在备选里 |
| | `sp-mixed` | 双拼简拼混输 | 双拼里随手只打声母（`wm` 我们、`avwm` 按照我们），句末最后一个字也可以只打声母（`tadcl` 他到了），想按声母读时用 `'` 隔开（`h'd`）；完整双拼不受影响（需 Nova 1.0.6+） |
| | `sp-single-letter` | 双拼单键出字 | 只打一个字母也出字（`a` 出「啊」、`n` 出「你」），按空格上屏（需 Nova 1.0.6+） |
| | `sp-typo-adjacent` | 双拼误触纠错 | 按到旁边的键时，在备选里给出改正后的词 |
| | `sp-typo-swap` | 双拼颠倒纠错 | 一个音节的两个键按反时，在备选里给出改正后的词 |
| | `last-word-alts` | 最后一个词常显备选 | 最后一个词的同音备选一直显示，直接按数字键选 |
| | `pairsym` | 成对符号（测试版） | 输入 `\k` 加书名号、`\w` 加括号，默认选中备选才生效。可开启连按两次反斜杠确认上屏。感谢 [Hypnogamma](https://github.com/Hypnogamma/pairsym) 投稿 |
| | `idle-reveal` | 停顿后显示备选 | 简拼、纠错、英文缩写这些备选停顿一会儿再显示，可以调秒数 |
| **趣味与场景** | `game-banter` | 游戏快捷对线 | 按快捷键（默认 `F8`）一键发出对线话术或团战信号，不带脏字 |
| **实用工具** | `rmb-uppercase` | 人民币大写 | `R` 加金额（如 `R123.45`）出人民币大写，也可以选中文数字写法 |
| **符号与日期** | `symbols` | 符号大全 | `o` 加分类名出特殊符号（`ofh` 符号、`osx` 数学、`ojt` 箭头等 165 类），可以改成 `/` 开头（需 Nova 1.0.6+） |
| | `datetime` | 日期时间 | `orq` 日期、`osj` 时间、`oxq` 星期，多种格式，可以改成 `/` 开头（需 Nova 1.0.6+） |
| | `emoji` | 表情 | `obq` 出常用表情符号，可以改成 `/` 开头（需 Nova 1.0.6+） |

### 官方模型（3 个）

模型文件较大，放在 [nova-model 的 Release](https://github.com/nova-ime/nova-model/releases/tag/nova-1)，由 [`external.json`](external.json) 登记进市场索引。随包内置的 Nova-1 不在此列。

| 模型 ID | 名称 | 体积 | 整句准确率（eval1） | 说明 |
|---|---|---|---|---|
| `nova-1-lite` | Nova-1 Lite | 约 63 MB | 77.8% | 最快，适合轻薄本和配置较低的电脑 |
| `nova-1-large` | Nova-1 Large | 约 290 MB | 84.4% | 更准，需要较高算力 |
| `nova-1-ultra` | Nova-1 Ultra | 约 880 MB | 87.1% | 最准，需要高算力和充裕内存 |

准确率是 Nova 1.0.6 在公开评测集 [nova-eval](https://github.com/nova-ime/nova-eval) eval1（1435 句）上逐键实测，整句逐字和原文一致才算对。随包内置的 Nova-1 是 80.3%。

---

## 二、安装插件

1. **客户端插件市场一键安装（推荐）**：打开 Nova 设置 →「插件」→「市场」，浏览或搜索插件并点击「安装」，校验 SHA-256 通过后立即启用（模型插件导入后默认关闭，需手动开启）。
2. **手动导入 `.novaplugin`**：从 [`dist/`](dist) 下载任意 `<id>.novaplugin`，双击文件或在「插件」页点击「导入插件…」。
3. **命令行校验与打包（开发者）**：
   ```bash
   # 单个插件：回填 files: 哈希、校验、打包
   python3 scripts/novaplugin.py seal my-plugin
   python3 scripts/novaplugin.py check my-plugin --quanpin scripts/nova_quanpin.txt
   python3 scripts/novaplugin.py pack my-plugin my-plugin.novaplugin --quanpin scripts/nova_quanpin.txt

   # 校验全部市场插件、dist/ 与 registry.json 是否一致
   python3 scripts/build_registry.py --check
   ```

---

## 三、向 Nova 插件市场提交插件（Contributing）

欢迎社区开发者提交新插件或更新现有插件。

### 推荐：开「提交插件」Issue，自动收录

不用会 git，也不用自己跑打包脚本：

1. 按 [docs/plugin-guide.md](docs/plugin-guide.md) 做好插件，本地打包并通过校验：
   `python3 scripts/novaplugin.py pack <目录> <id>.novaplugin --quanpin scripts/nova_quanpin.txt`
2. 把 `.novaplugin` 放到一个长期有效的 https 地址（比如你自己仓库的 Release 附件）。
3. 打开[「提交插件」Issue](https://github.com/nova-ime/nova-plugins/issues/new?template=submit-plugin.yml)，填下载地址。插件中心底部的「提交插件…」按钮也通向这里。
4. GitHub Action 会下载并用与 Nova 相同的规则校验：
   - 不通过：在 Issue 里回复原因。修好后编辑 Issue、换成新地址，就会重新校验。
   - 通过：自动开 PR。普通插件收进 `plugins/<id>/` 并由本仓库重新打包；模型插件只在 `external.json` 登记你的下载地址和 SHA-256。维护者审核合并后上架。

包里必须有 `README.md`，`description` 不能为空；更新已上架的插件时 `version` 要更高。

**谁能自动更新？** 机器人在新插件 PR 中把 Issue 原作者的 GitHub 数字 ID 写入 [maintainers.json](maintainers.json)，合并后生效。后续仅登记账号可通过 Issue 自动更新。用户名可以改，包内署名不作为凭据。空数组代表官方维护，只走手工 PR。未登记的已上架插件不能重新认领。

**谁能提交手工 PR？** 所有人都可以。手工新增插件时，请在登记表中加一项。变更已有维护者须另开 PR，见[维护权限说明](docs/plugin-guide.md#投稿与维护权限)。

想自己动手提 PR，也可以用下面两种方式。

### 方式一：源码托管至 `plugins/<id>/`（推荐常规数据与钩子插件）

1. 在 `plugins/<id>/` 下创建插件目录（目录名须与 `id` 一致），编写 `manifest.yaml`（含非空 `description:`）、中文 `README.md` 及对应数据或 `hook.lua` 文件。格式与校验规则见 [docs/plugin-guide.md](docs/plugin-guide.md)。
2. 运行打包脚本自动更新文件哈希、生成确定性压缩包 `dist/<id>.novaplugin` 并刷新 `registry.json`：
   ```bash
   python3 scripts/build_registry.py --seal
   python3 scripts/build_registry.py --check
   ```
3. 提交 Pull Request（包含 `plugins/<id>/`、`dist/<id>.novaplugin` 与 `registry.json`），GitHub Actions 会自动执行全量合规与哈希一致性校验。

### 方式二：通过 `external.json` 注册外部包（适合大型 `model` 语言模型或外部仓库）

对于体积较大的 GGUF 本地语言模型（`type: model`）或希望在独立仓库发布版本的作者，无需把大体积二进制提交进本仓库：

1. 用 `python3 scripts/novaplugin.py pack ./my-model my-model.novaplugin --quanpin scripts/nova_quanpin.txt` 打包并上传至你的 GitHub Release 或 HTTPS 静态源。插件中心拒绝下载超过 32 MiB（非模型插件）或 4 GiB（模型插件）的包。
2. 计算压缩包的 SHA-256（小写 64 位十六进制）与字节大小 `size`。
3. 在本仓库根目录创建或编辑 `external.json`，追加条目：
   ```json
   [
     {
       "id": "my-model",
       "type": "model",
       "name": "示例整句语言模型",
       "version": "1.0.0",
       "min_nova_version": "1.0.6",
       "author": "Your Name",
       "license": "Apache-2.0",
       "description": "面向日常对话微调的轻量量化整句模型",
       "homepage": "https://github.com/yourname/my-model",
       "download_url": "https://github.com/yourname/my-model/releases/download/v1.0.0/my-model.novaplugin",
       "sha256": "<64位小写sha256>",
       "size": 52428800,
       "readme": "# 示例整句语言模型\n\n详细说明……"
     }
   ]
   ```
4. 运行 `python3 scripts/build_registry.py` 更新 `registry.json` 并提交 Pull Request。

---

## 四、目录结构与开发文档

```text
nova-plugins/
├── registry.json                # 插件市场静态索引（客户端直接拉取）
├── maintainers.json             # 自动投稿维护者登记（不进入索引或插件包）
├── dist/                        # 确定性打包产物（<id>.novaplugin）
├── plugins/                     # 33 款官方市场插件源码
├── examples/                    # 最小入门示例（demo-phrase/dict/theme/keymap/hook）
├── scripts/
│   ├── novaplugin.py            # 官方零依赖插件校验、签名与打包工具
│   ├── build_registry.py        # 市场批量构建、哈希校验与索引生成脚本
│   ├── nova_quanpin.txt         # 音节表（校验双拼覆盖率与词库音节，check 时用 --quanpin 传入）
│   └── train_gpt2_lora.py       # 本地语言模型 LoRA 微调起步脚本
├── docs/
│   ├── plugin-guide.md          # 插件开发指南（11 种类型、钩子 API、开发与上架流程）
│   └── model-training.md        # 第三方 GGUF 语言模型训练、量化与打包指南
└── skills/
    └── nova-plugin-dev/
        └── SKILL.md             # 面向 AI Agent 的插件开发 Skill
```

- 插件格式、声明式 `settings` 与沙盒钩子 API v2 详见 [docs/plugin-guide.md](docs/plugin-guide.md)。
- 本地语言模型微调与量化详见 [docs/model-training.md](docs/model-training.md)。

---

## 五、让 AI Agent 帮你写插件（Skill）

[`skills/nova-plugin-dev/SKILL.md`](skills/nova-plugin-dev/SKILL.md) 是写给 AI 编程助手的说明：插件类型与文件格式、钩子 API、沙盒限额、红线、校验与打包命令和交付前检查清单都在里面。用法：

1. 克隆本仓库，在仓库根目录启动你的 Agent（命令要在仓库根目录运行，`scripts/` 下的工具才能找到）。
2. 让 Agent 先读 `skills/nova-plugin-dev/SKILL.md`，再按需读 `docs/plugin-guide.md` 的对应章节。支持 Skill 目录的工具（例如 Claude Code）可以把 `skills/nova-plugin-dev/` 整个文件夹复制到它的技能目录（如项目里的 `.claude/skills/`），之后提到「Nova 插件」时会自动加载。
3. 让 Agent 交付 `.novaplugin` 文件，你在 Nova 的插件管理器里导入试用。
