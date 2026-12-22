# 插件兼容性和离线导出检查

作者可以在仓库根目录用 Python 3.11 或更新版本检查插件。以下示例只读文件，不安装、不联网、不执行插件代码。

```sh
python3 scripts/plugin_compat.py dist/mode-switch.novaplugin --platform windows --version 1.0.6.3-beta.8
python3 scripts/plugin_compat.py examples/demo-theme --platform macos --version 1.0.6
```

编辑器可在导出前用参数数组调用此命令，最后一次检查使用实际导出的包。标准输出为 JSON，包含 ok、errors、warnings；退出码 0 通过，1 不兼容，2 用法错误。非零退出或输出异常时不要标记为兼容。使用仓库内的 novaplugin.py 和 nova_quanpin.txt，不要自行放宽未知字段、路径、校验和或能力声明规则。

目标只接受实际发布的 macOS / Windows 1.0.6 至 1.0.6.3-beta.10（不含未公开发布的 Beta.9）。检查采用当前格式规范、发布能力表和已知失效调用筛查，不是各历史版本的运行模拟器。图片皮肤需 macOS Beta.6 或 Windows Beta.8，普通 theme.yaml 配色不受此限制。skin.yaml 不能直接加入 pinyin、divider 等未支持的字段。旧版简繁插件 1.0.0 的 nova.tree.map_text 和 nova.opencc 没有成为正式 API；已装用户请更新到 1.1.0，使用 nova.set_output。

## 兼容协议

- 插件 manifest 的 min_nova 仍按纯数字核心版本比较，capabilities 必须声明真实权限。不能靠市场索引授权。保持已发布 API 的名称、签名、返回值、调用时机和权限边界。替换前先提供兼容实现、迁移说明及回归样例；旧数据须可回读。
- 构建脚本根据类型、文件清单和能力生成索引专用的 compat 对象。macos、windows 是各自首个完整版本号，requires 是功能名列表。旧索引不含此字段时仍使用原逻辑。新客户端在列表和下载前检查，未知能力不放行。历史客户端忽略新字段，不能靠刷新索引修复，仍须标明最低版本。replaced_in_nova 独立处理内置替代，不删除旧包。
- 新能力须同步三端校验、实际运行时、scripts/plugin_compat.py 的发布表及边界用例。新增发行标签要更新 VERSIONS。修改包内容必须递增插件版本。CI 比对 PR 基线，禁止同版本换包或直接下架。

## 维护者验收

市场 CI 只跑不依赖宿主的检查。发版前在 macOS 的可信完整 Git 仓库运行以下离线门禁，勿在有凭据的机器上直接运行未经审核的投稿代码。要求已构建对应 Squirrel.app，宿主具备全部历史标签，市场保留历史提交，具备 Swift、Clang、Lua 与 Python。三个仓库默认同级；可用绝对路径 NOVA_MACOS_DIR、NOVA_WINDOWS_DIR 指向独立工作树。

```sh
python3 scripts/build_registry.py --check
python3 scripts/test_plugin_compat.py
bash scripts/test_compat_release.sh
```

最后一项要求预先设置 NOVA_EXTERNAL_DIR，指向四个按插件 ID 命名的 .novaplugin 归档（Lite、Large、Ultra、遍黑体）。缺包、摘要不符或任一门禁失败即停止。单独运行 scripts/test_host_matrix.py 可用 --current-only 或 --json；不加 --external 会明确跳过外部包，不算发布验收。矩阵从 Git 读取历史样本和校验器，预期拒绝不算通过安装。旧版简繁 1.0.0 只作为格式样本，实机回放使用正式可用的 1.1.0。

跨平台 C++ 测试不覆盖 Windows 注册表和桌面。仍需在 Windows 测试机验证安装、DisplayVersion、市场过滤、启停和降级。新客户端与市场分开发布，先更新市场。

## 统一插件 API 与实装验收

以下两个插件由 ayhfgkx 的投稿改编，保留 GPL-3.0 和原作者署名。macOS 与 Windows 从 1.0.6.3-beta.10 起提供 `navigation` 和 `candidate_annotation`。每个插件只生成一个包。两端已用相同归档完成桌面功能测试及降级恢复，当前验收版本为字母光标键位 1.0.3、候选辅助码 1.0.4。最低数字核心版本为 1.0.6.3，测试版门槛只写进索引。

市场只接受 `scripts/plugin_compat.py` 的 `DESKTOP_HOOKS` 中已验收的 ID、版本、权限及整包 SHA-256 组合，构建时还会逐文件核对源码和归档。其他使用这两项能力的投稿仍须单独验收。`capture_keys` 不是已发布能力，不能用于市场插件。

- 字母光标键位（#9）只声明 `navigation` 和 `hook_point: [key]`。在 `on_key(key, ctx)` 中调用 `nova.navigation(ctx)` 取得本次输入快照，或在不可用时得到 nil。坐标对原始键串 `raw` 计数，零基字节偏移，片段范围为左闭右开。全拼换算由宿主负责。`cursor` 是当前偏移，`focused` 表示有无焦点。片段包含 `from`、`to`，以及可选的 `uncertain`、`corrected` 和首选份额 `ratio`。改快照不会改输入。
- `nova.move_cursor(ctx, position, before)` 请求移动光标，返回请求是否入队。每次回调最多一次；before 为真时只接受片段首字母位置，并聚焦右侧片段。回调成功且输入、光标、树仍匹配才执行。辅助码、错键尾块、未组字或状态过期时不接管。没有系统热键、全局键盘钩子和未命中吞键；只响应前端收到的组合键。调试版的旧设置保留在本地，但不再读取全字母拦截和低层钩子开关。
- 候选辅助码（#10）只声明 `candidate_annotation` 和 `hook_point: [filter]`。共享宿主只调用 `on_annotate(items, ctx)`，不提供普通读写接口。读取 `nova.get_setting`，按本轮单字候选标识查询 `nova.aux_code(item.id)`。返回以标识为键的 `{label, size, color}` 标签；缺码、歧义或空间不足时不显示。颜色为 dim 或 primary，字号 8–20 pt。标签不写入候选正文、排序、学习或上屏数据。

### 从同一份归档验收

在三个宿主仓库与市场仓库同级的工作区，从 nova-plugins 执行。为兼容已有脚本，仍使用 `preview_hooks.py` 和 `NOVA_HOOK_PREVIEW`。脚本从 dist 复制已验收的两个包，不重新压缩；若已保存实装包，跳过导出，直接指定该目录进行核对。新建的导出目录不能放在 dist、plugins 或 examples 下。

```sh
python3 scripts/preview_hooks.py ../preview
export NOVA_HOOK_PREVIEW="$(cd ../preview && pwd)"
python3 scripts/preview_hooks.py --verify "$NOVA_HOOK_PREVIEW"
bash scripts/test_preview_hosts.sh
```

最后一个脚本在独立目录中回放同一对归档，对比两份共享 Lua 实现，不安装到真实用户目录。仅对已审核源码运行。按上节准备外部归档，再运行 `bash scripts/test_compat_release.sh`。它复用 NOVA_HOOK_PREVIEW，检查历史拒装、当前格式、切换版本后回读、整句不变量和同一会话下两个插件共存。另跑 macOS 的 `scripts/test-annotation-matrix.sh` 和 `scripts/test-sp-mixed.sh`。Windows 隔离构建与回放由维护者在终端运行：

```sh
python3 ../nova-windows/nova/tests/annotation-windows.py --packages "$NOVA_HOOK_PREVIEW"
```

以上不能替代原生桌面验收。Linux 当前 1.0.6 仍须拒绝最低核心版本为 1.0.6.3 的包；不能为了通过测试降低版本要求。

### 桌面实装记录（同一对离线包）

只在专用测试账户或可恢复快照的测试机操作，不在开发机安装。记录宿主完整版本、前端、测试应用、输入方案、模型和两个包的 SHA-256。每个前端使用相同归档，先在插件中心导入，不手工修改插件目录。保留启用前的首选、候选顺序和上屏文本作对照。

- [ ] 自然码下同时启用两个插件。输入 `niha`，按 Ctrl+H，光标应停在 `ni|ha`，编码不变。再用 `nini` 连按三次 Ctrl+N，依次聚焦第一个、第二个、第一个片段。切到全拼，用 `nihao` 检查 `ni|hao`。
- [ ] 将修饰键改为 Alt，复测相同组合。切换窗口后重新组字，不保留上次焦点。未组字或字母未命中时，插件不接管按键。若应用已占用快捷键，记录应用和按键，再换普通文本编辑器复测。
- [ ] 自然码辅助码下输入 `ni`，检查「尼」旁的 `u`；输入 `niU` 可筛出「尼」，筛字期间不显示提示，也不触发插件跳转。翻页和切换主题，检查提示不遮挡正文、编号或选中状态，提示字符不上屏。
- [ ] 修改字号和方括号样式，分别停用两个插件，再重启、重新启用；确认设置保留、两者互不影响，全部停用后结果与对照一致。
- [ ] 在测试机快照中覆盖安装旧版，确认旧客户端拒绝不支持的包，不删除原设置、学词和插件数据；恢复测试版后确认启用状态和设置可用。另用干净快照检查卸载后不再生效。

逐项记录实际结果，未测不算通过。只有所有受支持前端完成验收后，才能解除市场限制。若归档有改动，递增插件版本并用新摘要重新验收。

再次更新时，先在隔离目录生成新版本候选包，用同一份归档完成各端验收，保留上一版样本。核对正式发行记录、能力表、Windows 共享源码提交和历史矩阵预期，再更新验收记录、plugins 源码和 dist 归档。对外发布依赖新索引的安装包之前，先确认市场 main 上的索引和归档可用。
