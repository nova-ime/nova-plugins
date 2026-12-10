# nova-plugins

Nova 星语输入法（`v1.0.6+`）**官方插件市场索引仓库、官方插件集合与开发者工具包（SDK / 文档 / AI Skill）**。

Nova 客户端（macOS 与 Windows）的内置「插件市场」直接读取本仓库的静态索引 [`registry.json`](registry.json)，按 SHA-256 校验下载并一键安装 `dist/<id>.novaplugin`（或 `external.json` 登记的外部大型语言模型包），全程无需后端服务器，安装后热加载即时生效。

---

## 一、官方插件一览（共 34 款）

| 分类 | 插件 ID | 名称 | 说明 |
|---|---|---|---|
| **双拼方案** | `abc` | 智能ABC双拼 | `zh=A`、`ch=E`、`sh=V`，零声母以 `O` 引导 |
| | `daniu` | 大牛双拼 | 手感均衡布局（`den` 与 `dia` 同键） |
| | `guobiao` | 国标双拼 | `zh=V`、`ch=I`、`sh=U`，零声母以 `A` 引导 |
| | `lantian` | 蓝天双拼 | `zh=V`、`ch=I`、`sh=U`（`den` 与 `dia` 同键） |
| | `pyjj` | 拼音加加双拼 | `zh=V`、`ch=U`、`sh=I`，零声母以 `O` 引导 |
| | `shoudao` | 首道双拼 | `zh=V`、`ch=I`、`sh=E`（`den` 与 `dia` 同键） |
| | `ziguang` | 紫光双拼 | `zh=U`、`ch=A`、`sh=I`，韵母 `ing` 在 `;` 键 |
| **形码方案** | `wubi86` | 五笔 86 | 五笔 86 整句输入，分号断短码，本地语言模型重排 |
| **形码辅助码** | `aux-tiger` | 虎码 | 虎码两分形码辅助码表 |
| | `aux-wubi` | 五笔 | 五笔首末字根辅助码表 |
| | `aux-hanxin` | 汉心码 | 汉心码形码辅助码表 |
| | `aux-shouyou` | 首右 | 首右两分形码辅助码表 |
| | `aux-shyplus` | 首右+ | 首右+ 进阶形码辅助码表 |
| | `aux-wx` | 万象形码 | 通用双字母形码辅助码表，覆盖常用字与生僻字（数据来自万象拼音项目，CC-BY-4.0） |
| **模糊音规则** | `fuzzy-mandarin` | 普通话常见模糊音 | 平翘舌、全套前后鼻音及 `n/l` 双向模糊音 |
| | `fuzzy-south` | 南方模糊音 | 平翘舌与前后鼻音双向模糊音 |
| | `fuzzy-chuan` | 川渝模糊音 | `n/l`、`f/h`、平翘舌与前后鼻音双向模糊音 |
| **键位映射** | `keymap-emacs` | Emacs 编辑键位 | `Ctrl+B/F/A/E` 移光标，`Ctrl+H/D/K/T/G` 删改字母，`Alt+F/B` 换焦点词块，`Alt+D`/`Alt+退格` 删词块 |
| | `keymap-vim` | Vim 光标键位 | `Ctrl+H/L` 切换焦点词块，`Ctrl+J/K` 逐字母移光标 |
| | `pending-punctuation` | 标点暂存 | 标点留在输入框里作为分句边界，整段打完按空格一次上屏（需 Nova 1.0.6+） |
| **输入增强钩子** | `abbrev-memory` | 英文缩写与选词记忆 | 常用英文缩写双语展开，并按选词频次自动置顶 |
| | `sp-jianpin` | 双拼简拼解码 | 双拼纯声母简拼与全简混打整词解码 |
| | `sp-mixed` | 双拼简拼混输 | 双拼里随手只打声母（`wm` 我们、`avwm` 按照我们），`h'd` 手动分隔，参与整句解码；完整双拼不受影响（需 Nova 1.0.6+） |
| | `sp-single-letter` | 双拼单字母候选 | 双拼只打一个字母也出候选（`a` 啊、`n` 你），空格上屏（需 Nova 1.0.6+） |
| | `sp-typo-adjacent` | 双拼邻键纠错 | 双拼 QWERTY 相邻键误触纠错并同步修码 |
| | `sp-typo-swap` | 双拼顺序纠错 | 双拼相邻两键顺序颠倒纠错并同步修码 |
| | `sp-tail-initial` | 末尾声母简拼 | 双拼句末单声母补全常用助词（如 `l→了`、`m→吗`） |
| | `last-word-alts` | 末词常显备选 | 无焦点时始终展开末尾词块的同音备选词 |
| | `idle-reveal` | 备选停顿显示 | 统一控制扩展备选的停顿显示秒数与自动展示开关 |
| **趣味与场景** | `game-banter` | 游戏快捷对线 | `F8` 一键发送高情商回怼或团战信号，零违禁词防禁言 |
| **实用工具** | `rmb-uppercase` | 人民币大写 | `R` + 金额（如 `R123.45`）实时转规范人民币大写与中文数字 |
| **符号与日期** | `symbols` | 符号大全 | `o` 加分类名出特殊符号（`ofh` 符号、`osx` 数学、`ojt` 箭头等 165 类），可改成 `/` 引导（需 Nova 1.0.6+） |
| | `datetime` | 日期时间 | `orq` 日期、`osj` 时间、`oxq` 星期，多种格式，可改成 `/` 引导（需 Nova 1.0.6+） |
| | `emoji` | 表情 | `obq` 出常用 emoji，可改成 `/` 引导（需 Nova 1.0.6+） |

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
├── dist/                        # 确定性打包产物（<id>.novaplugin）
├── plugins/                     # 34 款官方市场插件源码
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
