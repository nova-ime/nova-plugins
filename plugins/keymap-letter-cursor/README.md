# 字母光标键位

按修饰键加字母，直接把拼音或编码光标移到对应位置。默认用 Ctrl + A–Z，只在中文输入中有未上屏内容时处理。

**需要带导航桥的 Nova 1.0.6 宿主；原版 1.0.6 不能直接支持。** 宿主必须提供 `nova.navigation`、`nova.move_cursor` 和 `nova.capture_keys`。缺少任何一个接口，插件不截键、不移动光标、不修改候选。manifest 的最低版本号只表示基础插件格式兼容。

| 设置 | 作用 |
|---|---|
| 修饰键 | Ctrl（默认）、Alt，或关闭 |
| 任意字母后 | 在用户实际输入的拼音或编码中匹配字母，停在该字母后 |
| 片段前（默认） | 匹配片段首字母，停在该片段前 |
| 片段后 | 匹配片段首字母，停在该片段后 |
| 仅命中字母 | 没有目标时把快捷键交还当前应用（默认） |
| 全部字母 | 没有目标时也吃掉所选修饰键加 A–Z |
| 定位优先级 | 从左到右（默认），或低确定性优先：先跳解码器拿不准 / 词频较低的块 |
| 按键钩子 | 禁用（默认）时依赖 TSF，开启时由 Windows 宿主按需安装低层键盘钩子 |

例如原始输入分为 `ni|hc|abc`：按 Ctrl + A，任意字母后停在 a 后；片段前停在 abc 前；片段后停在 abc 后。片段前、片段后模式都按首字母 a 匹配，B、C 不命中这一片段。

「低确定性优先」读取词块树里已有的标记：`u`（解码器拿不准，面板标橙）先于 `c`（整句选了词频较低的词，面板标紫），再按块在同段候选里的词频比例从低到高；比例为空或没有标记时按从左到右。它只改变同一字母命中多个片段时的先后，不改变哪些键会被拦截，也不会修改候选或词块。

没有焦点时从左边第一个匹配开始；已有焦点时从当前光标向右找，下次继续找，走到末尾后回到左边。定位使用宿主提供的原始输入位置与片段映射，不用引擎内部自然码猜位置。

定位要求实际按下的修饰键与设置完全匹配。带额外修饰键的组合、非字母键和松键都不会触发定位。与其他光标键位插件重叠时，请只启用一套。

## 按键钩子

- **禁用**时，宿主通过 TSF 保留键和按键回调处理定位。被其他软件提前截走、未送达 TSF 的按键无法用于定位。
- **开启**时，宿主在加载输入法的应用进程内安装普通低层键盘钩子。前台编辑位置开始有效的中文组字且捕获配置就绪时装钩，组字结束、失焦或禁用时卸钩。钩子线程可以继续等待下一次组字。

钩子可以拦截所选 Ctrl 或 Alt 的按下及对应抬起。选择「仅命中字母」时，至少要有一个可定位字母才会装钩；若输入法已拦下修饰键，遇到未命中的字母会尝试补发完整组合键。「全部字母」接管所选修饰键加 A–Z，即使没有定位目标也会拦截该字母组合。非字母键仍可按原有用途处理；此前拦下修饰键时，宿主也会尝试补发完整组合键。

仅当所选修饰键的一次新按下送达 TSF，且钩子处于武装状态时，宿主才会异步请求卸下并重装钩子，争取先收到接下来的字母。Nova 或其他低层钩子如果已经吞掉这次按下，TSF 就收不到，也不会触发重装。与 AHK 等软件冲突时，能否捕获取决于实际的按键交付和钩子顺序。

保存设置后，结束当前组字并重新输入即可使用新配置。更新宿主的输入法 DLL 后，需要重启使用输入法的应用。


此插件用 hook 表达动态匹配和设置；过滤回调只发布键盘捕获快照，返回 `nil`，不改候选。没有新增 capability：官方 1.0.6 校验器只接受既有能力名，这些导航接口由宿主导航桥自行约束。

## 独立安装与打包

此插件由 `nova-plugins` 独立构建。宿主提供导航桥和 Windows 按键捕获，插件通过「导入插件」单独安装。插件包内只有 `manifest.yaml`、`README.md` 和 `hook.lua`。

在 `nova-plugins` 仓库根目录运行（Python 3.10+；Lua 回归需 Lua 5.3+）。Windows 控制台不是 UTF-8（例如 GBK）时先设 `PYTHONUTF8=1`，否则脚本打印 ✓ 或中文可能报 `UnicodeEncodeError`：

```bash
python3 scripts/novaplugin.py seal plugins/keymap-letter-cursor
python3 scripts/novaplugin.py check plugins/keymap-letter-cursor --quanpin scripts/nova_quanpin.txt
# 已只 seal 当前插件；使用官方确定性构建，生成 dist 与市场索引
python3 scripts/build_registry.py
python3 scripts/build_registry.py --check
python3 scripts/novaplugin.py check dist/keymap-letter-cursor.novaplugin --quanpin scripts/nova_quanpin.txt
python3 scripts/test_letter_cursor_package.py
lua scripts/test_letter_cursor_plugin.lua
```

生成的 `dist/keymap-letter-cursor.novaplugin` 可在匹配宿主的「插件 → 导入插件…」中单独安装；不要将源码直接复制进用户插件目录。Windows 未安装 Lua CLI 时，可借用宿主仓库 `nova/tests/run_lua_script.py` 和已安装 Rime DLL 的 Lua 导出运行同一回归；只读 DLL，不修改安装目录：

```powershell
python ../nova-upstream-locator/nova/tests/run_lua_script.py scripts/test_letter_cursor_plugin.lua --dll "C:/Program Files/Nova/<带导航桥的版本>/rime.dll"
```

Lua 回归用桩验证导航策略、默认关闭、会话隔离及缺桥降级，不证明真实 TSF 或 AHK 兼容性。上游源码 PR 按官方流程只提交此插件目录、对应 dist/索引条目及相关测试和边界说明；导航桥的宿主 PR 另行评审。
