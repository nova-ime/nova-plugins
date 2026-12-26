# 日期时间紧凑格式（datetime-compact）

这是「日期时间」（`datetime`）的**配套钩子插件**，不能单独提供日期时间。依赖 **`datetime >=1.2.0`**（当前配套 **`datetime` 1.3.2**）与 **`datetime-compact` 1.1.2** 同时安装并启用才会生效；`datetime` 1.2.0 与本插件 1.1.2 搭配同样可得到下述 4 项。

## 效果（对齐万象 `ott` 4 候选）

`datetime` 在 `/tt` 分类里放了三个模板：`{{timestamp}}`、`{{date_compact}}`、`{{time_sec}}`。单独启用 `datetime` 时会原样展开成三条候选；同时启用本插件后，本插件在 `on_filter` 里整理为万象 `ott` 对应的 4 项（顺序严格如下）：

1. **Unix 秒级时间戳**（直接保留原 `cands[1]` 首选对象，不替换、不改其 comment）
2. **Unix 毫秒时间戳**（如 `1798286965000`，安全整数格式、无科学计数法；comment `〔Unix毫秒〕`）
3. **RFC3339 本地+偏移**（如 `2026-12-26T18:09:25+08:00`；comment `〔RFC3339 本地+偏移〕`）
4. **`YYYYMMDDHHMMSS` 紧凑日期时间**（如 `20261226180925`；comment `〔YYYYMMDDHHMMSS〕`）

原本用于加工的 `YYYYMMDD`、`HH:MM:SS` 两个辅助候选会被移除，预存的重复生成项也会去重；其余非辅助候选仍按原相对顺序追加在 4 项之后（若原首选不是 Unix 秒，原首选仍放在第 1 位，Unix 秒紧随其后）。新增候选均为 `type = "nova_phrase"`、`start = 0`、`_end = #ctx.input`。

## 触发编码与前导键

- **默认（前导键为 `o`）**：打 `ott`。
- **前导键设为 `/`（slash）时**：在 `datetime` 插件的设置里把「前导键」改成 `/` 键后，打 `/tt`。此时 `ott` 不再触发日期时间分类，对应输入变为 `/tt`。

本插件不区分打法设置，只看引擎输入串是否为 `ott` 或 `/tt`。

## 边界与说明

- 只处理 `nova_phrase` 类型、格式正确的 Unix 数字串（经 `tonumber` 转为整数）、8 位 `YYYYMMDD` 和合法 `HH:MM:SS`；缺任一项、格式错误（含非法月日/时分秒）或类型不符时，直接返回 `nil`，不修改候选。
- 输入不是 `ott` 或 `/tt`（包括 `orq`、`osj`、`oxq`）时立即返回 `nil`。
- 不调用 `os`/`io`/`require`：本地偏移由同批展开出的本地日期时间用纯 Lua 算术（Howard Hinnant `days_from_civil`）算出“当作 UTC 的本地秒”，再减去真实 Unix 秒得到，格式化为 `±HH:MM`。因此可适应本机时区与夏令时（如 `+08:00`、`-05:00`、`+05:30` 等），不受运行机器硬编码偏移影响，也不会跨秒错位。
- 返回新列表，不修改传入的只读候选或 `ctx`；始终保留原首选对象，符合宿主 `nova_hooks` 对 `cands[1]` 的首选保护（无需 `override_empty_tree` 能力）。再次触发过滤时因辅助候选已移除而返回 `nil`，不会重复插入生成项。
- 当前已完成离线 LuaJIT 测试与官方 `novaplugin.py` 校验打包；**真机候选与上屏行为未验证**。

## 来源与许可

- 候选功能、顺序与注释样式参考[万象拼音（@amzxyz / 98wubi Group）](https://github.com/amzxyz/rime-wanxiang)的 `lua/wanxiang/shijian.lua` `/tt` 实现；上游许可证及免责声明见 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。本插件针对 Nova 的 `punct + hook` 机制重写候选整理，并增加 Unix 毫秒与本地时区偏移计算。
- 本插件是 `nova-wanxiang-kit` 的社区配套实现，**不是 Nova 或万象官方插件，不暗示上游背书**。
- 本插件代码以 MIT 发布，见 `LICENSE.txt`。
