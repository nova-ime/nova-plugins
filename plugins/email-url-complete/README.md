# 邮箱网址补全

打邮箱、网址时自动让备选里出现完整的域名；用 ↑/↓ 把高亮移到想要的候选，按空格或回车即可上屏。也可以把常用域名写成大写快捷码。

## 怎么选候选

- 候选窗里用 **↑ / ↓** 移动高亮，默认高亮第一个。
- **空格** 和 **回车** 都会上屏当前高亮的候选（默认就是第一个；按 ↓ 可换下一个）。没有本插件候选时，回车仍是 Nova 原来的「原样上屏」。
- 邮箱、网址输入是原样模式，**数字键会被当成地址的一部分**（比如按 `3` 会变成 `zyj@3`），所以选候选请用 ↑/↓ + 空格/回车，不要用数字键选邮箱/网址候选。

## 邮箱补全

打完 `@` 后继续打域名的开头，备选里会出现完整的邮箱地址：

| 打 | 备选（按空格上屏） |
|---|---|
| `name@` | `name@gmail.com`、`name@qq.com`、`name@163.com`…（常用域名前 5 个） |
| `abc@gm` | `abc@gmail.com`、`abc@gmx.com` |
| `abc@qq` | `abc@qq.com` |
| `abc@163` | `abc@163.com` |
| `abc@out` | `abc@outlook.com` |
| `abc@ic` | `abc@icloud.com` |
| `abc@gh` | `abc@github.com` |
| `abc@proton` | `abc@proton.me`、`abc@protonmail.com` |

- 刚打完 `@` 时会先列出常用邮箱域名（Gmail、QQ、163、126、Outlook…），继续打域名开头会收窄到匹配的；单独打 `@` 不提示。
- **用户名规则（统一说明）**：用户名里的合法字符是字母、数字和 `. _ - +`。插件按下面的规则统一处理，不是按名字特例：
  - **小写字母 + 数字/短横线/加号（`.` 和 `_` 除外）**：直接可用。例如 `fengche361@google.com`、`fengche361@google`、`fengche361@163`、`abc-def@163.com`、`zhangsan123@163.com` 都能补全。原理是插件记录组字时按过的原始按键，在按 `@` 时把被 Nova 吞掉/当编号的数字和短横线还原并原样上屏，再接管域名补全。
  - **首字母大写**：任意组合的字母、数字、`. _ - +` 都能原样保留并补全（`Zhang_123@163.com`、`Zhang.li@163.com`、`A.b_c-d+e123@163.com`、`ZHANG.SAN+1@qq.com`）。
  - **纯小写字母用户名**（如 `zhangsan@163`、`wangwei@qq`、`zhy@163`）：直接可用，Nova 在按 `@` 时会把前面的字母还原成英文。
  - **小写字母开头、含 `.`（点）**：Nova 在按下 `.` 时会立刻把它当中文句号并提交前面的字，无法还原。把用户名**首字母大写**即可（`Zhang.li@163.com`、`Fengche.li@google.com`），全小写暂不支持。
  - **小写字母开头、含下划线 `_`**：打开设置里的 **「下划线用户名保留英文」** 后，任意小写前缀的 `_` 以及其后的 `._-+` 和数字都会原样保留（如 `zhang_san@163.com`、`li_ming@qq.com`、`zhang_san.li2@163.com`）。代价是中文组字中途按 `_` 会保留英文并接 `_`，不再出「——」；组字框为空时按 `_` 仍照常出「——」。默认关闭，本机已开启。
  - **数字开头的用户名**（如 `123456789@qq.com`、`13800138000@139.com`、`123_456@qq.com`、`123-abc@qq.com`、`123abc@qq.com`）：现在也支持。插件记录原样输入的数字（和后面的 `_`/`-`/`+`），按 `@` 后进入域名补全。
- 已经写完整的邮箱（如 `abc@gmail.com`）不会再多出候选，空格照原样上屏。
- 用户名部分支持字母、数字和 `. _ + -`，如 `john.doe+tag@gm` → `john.doe+tag@gmail.com`。
- 支持的常用邮箱域名：gmail.com、qq.com、163.com、126.com、outlook.com、hotmail.com、icloud.com、foxmail.com、yahoo.com、sina.com、sohu.com、aliyun.com、live.com、me.com、139.com、189.cn、yeah.net、gmx.com、proton.me、protonmail.com、vip.163.com、vip.126.com、vip.126.com、vip.qq.com、vip.sina.com、sina.cn、google.com、21cn.com、tom.com、eyou.com、netease.com、188.com、mail.com、gmx.net、yandex.com、zoho.com、fastmail.com。
- 不在列表里的域名（如公司邮箱、自建域名）不用选候选，直接把 `@` 后的域名打完，按空格就会原样上屏；实测 `abc@custom-domain.example` 能原样得到。

## 直接打站点名补全网址（可选设置）

打开设置里的 **「直接打站点名补全网址」**（默认关闭，本机已开启）后，直接打站点的英文名开头就能补全，不需要先打 `www.` 或 `https://`：

| 打 | 空格上屏 |
|---|---|
| `baid` | `www.baidu.com` |
| `deepse` | `www.deepseek.com` |
| `goog` / `google` | `www.google.com` |
| `githu` / `github` | `www.github.com` |
| `zhihu` | `www.zhihu.com` |
| `taobao` | `www.taobao.com` |
| `weibo` | `www.weibo.com` |
| `douyin` | `www.douyin.com` |
| `bilibil` | `www.bilibili.com` |
| `xiaoh` | `www.xiaohongshu.com` |
| `stacko` | `www.stackoverflow.com` |
| `wiki` | `www.wikipedia.org` |
| `apple` / `openai` / `chatgpt` / `twitter` | `www.apple.com` 等 |

- 候选依次是：第 1 个带 `www.` 的网址（空格上屏）、第 2 个不带 `www.` 的域名（按 ↓ 一次再空格/回车）、第 3 个是**原样英文词**（如 `deepseek`、`google`，按 ↓ 两次再空格/回车即可只要单词，) ，后面才是中文候选。
- 只对 4 个字母及以上、且是上述站点英文名开头的输入生效；快捷码仍要大写（`GH`、`X`）。小写 `gh` 仍是拼音「刚」。
- 开启后这些英文前缀会优先于同按键的中文/英文候选（例如小鹤里 `baid` 原本是「把拆」，`deepse` 原本是原样英文）；完整词如 `bilibili`、`npm`、`bing`、`disco`、`csdn` 本身是常见中文/英文词时仍保留原词，少打一个字母或改用 `www.` 前缀即可（`bilibil` → `www.bilibili.com`、`www.csd` → `www.csdn.net`）。介意的话在设置里关掉即可恢复原样，默认是关闭的。

## 网址补全

`www.`、`https://`、`http://`、`ftp://`、`mailto:` 后面打域名开头，自动补全：

| 打 | 备选（按空格上屏） |
|---|---|
| `www.gh` | `www.github.com` |
| `https://gh/abc` | `https://github.com/abc` |
| `www.gh/a?x=1` | `www.github.com/a?x=1` |
| `https://gh` | `https://github.com` |
| `https://x` | `https://x.com`、`https://xiaohongshu.com` |
| `https://bili` | `https://bilibili.com` |
| `https://npm` | `https://npmjs.com` |
| `https://zh` | `https://zhihu.com` |
| `www.g` | `www.google.com`、`www.github.com`、`www.gitlab.com`、`www.gitee.com` |

- 已经写完的网址（如 `www.x.cn`、`www.google.com`）不会改动，照原样上屏。
- 域名后面带路径、查询、锚点或端口时，只补全域名部分，后面原样保留：`https://gh/abc` → `https://github.com/abc`、`www.gh/a?x=1` → `www.github.com/a?x=1`、`https://gh:8080/x` → `https://github.com:8080/x`。
- 已经写完整的域名不再补全，照原样上屏：`www.my-site123.com`、`https://github.com/abc`、`www.x.cn`。
- 支持的常用站点：github.com、google.com、youtube.com、x.com、twitter.com、bilibili.com、zhihu.com、baidu.com、weibo.com、taobao.com、jd.com、douyin.com、xiaohongshu.com、stackoverflow.com、npmjs.com、gitlab.com、gitee.com、developer.mozilla.org、apple.com、openai.com、chatgpt.com、deepseek.com、wikipedia.org、bing.com、microsoft.com、amazon.com、netflix.com、reddit.com、discord.com、facebook.com、instagram.com、linkedin.com、tiktok.com、whatsapp.com、telegram.org、aliyun.com、huawei.com、xiaomi.com、meituan.com、pinduoduo.com、toutiao.com、douban.com、csdn.net、juejin.cn。

## 大写域名快捷码

直接打全大写的快捷码，候选只有一个域名，按空格即可：

| 打 | 上屏 |
|---|---|
| `GH` | `github.com` |
| `X` | `x.com` |
| `YT` | `youtube.com` |
| `BILI` | `bilibili.com` |
| `ZH` | `zhihu.com` |
| `WB` | `weibo.com` |
| `GG` | `google.com` |
| `GL` | `gitlab.com` |
| `NPM` | `npmjs.com` |

**为什么快捷码要大写**：小写 `gh`、`x` 等本来就要用来打中文（`gh` 是「刚」等），插件不能占用。所以独立快捷码用大写；在邮箱/网址的上下文里（`abc@gh`、`www.gh`、`https://gh`）则小写也可以，因为这些输入本来就已经按邮箱/网址整段处理，不影响拼音。

## 设置

在 Nova 设置 → 插件 → 邮箱网址补全 里可以分别开关：

- **补全邮箱域名**：控制 `abc@gm` 这类邮箱补全。
- **补全网址域名**：控制 `www.gh`、`https://gh` 这类网址补全。
- **启用大写域名快捷码**：控制 `GH`、`X` 这类独立快捷码。关闭后小写拼音照常，邮箱/网址内补全不受影响。
- **下划线用户名保留英文**：控制中文组字时按 `_` 是否把已打字母原样上屏并接上 `_`，用于任何带下划线的邮箱用户名（如 `zhang_san@163.com`、`li_ming@qq.com`），不限于某个固定开头。默认关闭，本机已开启。
- **直接打站点名补全网址**：控制裸打小写英文站点名开头时是否补全 `www.<域名>`（如 `baid` → `www.baidu.com`、`deepse` → `www.deepseek.com`）。默认关闭，本机已开启。

## 说明

- 纯本地规则，不联网，不记录你打的内容。
- 不需要任何本机补丁，官方 Nova 环境直接可用。
- 只在邮箱/网址/大写快捷码输入时返回候选；用户名原样模式只在你按了 `_` 或「首字母大写 + 分隔符」进入之后才接管后续字符，普通拼音、英文、已有词库候选都不受影响。
- 打开设置里的「候选辅助码提示」等候选增强时，与本插件互不干扰。

## 已知不支持的情况

- 以小写字母开头的用户名里带 `.`（点）：Nova 按下 `.` 会立刻提交中文句号和前面的汉字，插件无法还原；把用户名**首字母大写**即可（`Zhang.li@163.com`）。数字开头再带点的用户名同样请避开。
- 大写形式的 `WWW.gh`，以及 `ftp.gh` 这种 `ftp.` 写法：Nova 自身不把它们当网址（只认小写 `www.`、`http(s)://`、`ftp://`、`mailto:`）；请用 `www.gh`、`https://gh` 或 `ftp://gh`。
