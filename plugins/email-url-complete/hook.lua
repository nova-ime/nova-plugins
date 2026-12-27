-- email-url-complete -- 邮箱/网址域名补全插件。
--
-- 只处理 Nova 已经识别为邮箱或网址的输入（整段原样上屏的 `abc@gm`、`www.gh`、
-- `https://gh` 等），以及全大写的域名快捷码（`GH`、`X`）。小写拼音不受影响。

local function get_setting(k, def)
    if not nova or not nova.get_setting then return def end
    local v = nova.get_setting(k, def)
    if v == nil then return def end
    return v
end

local function setting_bool(k, def)
    local v = get_setting(k, def)
    if v == nil then return def end
    if type(v) == "boolean" then return v end
    if type(v) == "number" then return v ~= 0 end
    if type(v) == "string" then
        local s = v:lower()
        return not (s == "false" or s == "0" or s == "off" or s == "no" or s == "")
    end
    return def and true or false
end

local EMAIL_DOMAINS = {
    "gmail.com", "google.com", "qq.com", "163.com", "126.com", "outlook.com",
    "hotmail.com", "icloud.com", "foxmail.com", "yahoo.com", "sina.com",
    "sohu.com", "aliyun.com", "live.com", "me.com", "139.com",
    "189.cn", "yeah.net", "gmx.com", "proton.me", "protonmail.com",
    "vip.163.com", "vip.126.com", "vip.qq.com", "vip.sina.com", "sina.cn",
    "21cn.com", "tom.com", "eyou.com", "netease.com", "188.com",
    "mail.com", "gmx.net", "yandex.com", "zoho.com", "fastmail.com",
}
-- 邮箱里打 `@` 后面的快捷码：abc@gh -> abc@github.com
local EMAIL_SHORTCUTS = {
    gm = "gmail.com",
    gmail = "gmail.com",
    qq = "qq.com",
    ["163"] = "163.com",
    ["126"] = "126.com",
    out = "outlook.com",
    outlook = "outlook.com",
    hot = "hotmail.com",
    ic = "icloud.com",
    fox = "foxmail.com",
    ali = "aliyun.com",
    yeah = "yeah.net",
    proton = "proton.me",
    sina = "sina.com",
    sohu = "sohu.com",
    gh = "github.com",
    github = "github.com",
}

local SITE_DOMAINS = {
    "github.com", "google.com", "youtube.com", "x.com", "twitter.com",
    "bilibili.com", "zhihu.com", "baidu.com", "weibo.com", "taobao.com",
    "jd.com", "douyin.com", "xiaohongshu.com", "stackoverflow.com", "npmjs.com",
    "gitlab.com", "gitee.com", "developer.mozilla.org", "apple.com",
    "openai.com", "chatgpt.com", "deepseek.com", "wikipedia.org",
    "bing.com", "microsoft.com", "amazon.com", "netflix.com", "reddit.com",
    "discord.com", "facebook.com", "instagram.com", "linkedin.com", "tiktok.com",
    "whatsapp.com", "telegram.org", "aliyun.com", "huawei.com", "xiaomi.com",
    "meituan.com", "pinduoduo.com", "toutiao.com", "douban.com", "csdn.net",
    "juejin.cn",
}
local SITE_SHORTCUTS = {
    gh = "github.com",
    x = "x.com",
    yt = "youtube.com",
    bili = "bilibili.com",
    zh = "zhihu.com",
    wb = "weibo.com",
    gg = "google.com",
    gl = "gitlab.com",
    npm = "npmjs.com",
}

-- 裸打站点名（小写）的前缀补全：baid -> www.baidu.com、deepse -> www.deepseek.com。
-- 只在开启 bare_site 时生效；关键字按常用度排序。
local SITE_KEYWORDS = {
    { "baidu", "baidu.com" }, { "deepseek", "deepseek.com" }, { "google", "google.com" },
    { "github", "github.com" }, { "youtube", "youtube.com" }, { "bilibili", "bilibili.com" },
    { "zhihu", "zhihu.com" }, { "weibo", "weibo.com" }, { "taobao", "taobao.com" },
    { "douyin", "douyin.com" }, { "xiaohongshu", "xiaohongshu.com" }, { "gitlab", "gitlab.com" },
    { "gitee", "gitee.com" }, { "npmjs", "npmjs.com" }, { "stackoverflow", "stackoverflow.com" },
    { "apple", "apple.com" }, { "openai", "openai.com" }, { "chatgpt", "chatgpt.com" },
    { "twitter", "twitter.com" }, { "wikipedia", "wikipedia.org" }, { "bing", "bing.com" },
    { "microsoft", "microsoft.com" }, { "amazon", "amazon.com" }, { "netflix", "netflix.com" },
    { "reddit", "reddit.com" }, { "discord", "discord.com" }, { "facebook", "facebook.com" },
    { "instagram", "instagram.com" }, { "linkedin", "linkedin.com" }, { "tiktok", "tiktok.com" },
    { "whatsapp", "whatsapp.com" }, { "telegram", "telegram.org" }, { "aliyun", "aliyun.com" },
    { "huawei", "huawei.com" }, { "xiaomi", "xiaomi.com" }, { "meituan", "meituan.com" },
    { "pinduoduo", "pinduoduo.com" }, { "toutiao", "toutiao.com" }, { "douban", "douban.com" },
    { "csdn", "csdn.net" }, { "juejin", "juejin.cn" },
}

local NAMES = {
    ["gmail.com"] = "Gmail",
    ["qq.com"] = "QQ 邮箱",
    ["163.com"] = "网易 163",
    ["126.com"] = "网易 126",
    ["outlook.com"] = "Outlook",
    ["hotmail.com"] = "Hotmail",
    ["icloud.com"] = "iCloud",
    ["foxmail.com"] = "Foxmail",
    ["yahoo.com"] = "Yahoo",
    ["sina.com"] = "新浪邮箱",
    ["sohu.com"] = "搜狐邮箱",
    ["aliyun.com"] = "阿里邮箱",
    ["live.com"] = "Live",
    ["me.com"] = "iCloud Me",
    ["139.com"] = "139 邮箱",
    ["189.cn"] = "189 邮箱",
    ["yeah.net"] = "Yeah",
    ["gmx.com"] = "GMX",
    ["proton.me"] = "Proton Mail",
    ["protonmail.com"] = "Proton Mail",
    ["vip.163.com"] = "网易 VIP 163",
    ["vip.126.com"] = "网易 VIP 126",
    ["vip.qq.com"] = "QQ VIP 邮箱",
    ["vip.sina.com"] = "新浪 VIP 邮箱",
    ["sina.cn"] = "新浪邮箱",
    ["21cn.com"] = "21CN",
    ["tom.com"] = "TOM 邮箱",
    ["eyou.com"] = "亿邮",
    ["netease.com"] = "网易邮箱",
    ["188.com"] = "网易 188",
    ["mail.com"] = "Mail.com",
    ["gmx.net"] = "GMX",
    ["yandex.com"] = "Yandex",
    ["zoho.com"] = "Zoho Mail",
    ["fastmail.com"] = "Fastmail",
    ["github.com"] = "GitHub",
    ["google.com"] = "Google",
    ["youtube.com"] = "YouTube",
    ["x.com"] = "X",
    ["twitter.com"] = "Twitter",
    ["bilibili.com"] = "哔哩哔哩",
    ["zhihu.com"] = "知乎",
    ["baidu.com"] = "百度",
    ["weibo.com"] = "微博",
    ["taobao.com"] = "淘宝",
    ["jd.com"] = "京东",
    ["douyin.com"] = "抖音",
    ["xiaohongshu.com"] = "小红书",
    ["stackoverflow.com"] = "Stack Overflow",
    ["npmjs.com"] = "npm",
    ["gitlab.com"] = "GitLab",
    ["gitee.com"] = "Gitee",
    ["developer.mozilla.org"] = "MDN",
    ["apple.com"] = "Apple",
    ["openai.com"] = "OpenAI",
    ["chatgpt.com"] = "ChatGPT",
    ["deepseek.com"] = "DeepSeek",
    ["wikipedia.org"] = "维基百科",
    ["bing.com"] = "Bing",
    ["microsoft.com"] = "Microsoft",
    ["amazon.com"] = "Amazon",
    ["netflix.com"] = "Netflix",
    ["reddit.com"] = "Reddit",
    ["discord.com"] = "Discord",
    ["facebook.com"] = "Facebook",
    ["instagram.com"] = "Instagram",
    ["linkedin.com"] = "LinkedIn",
    ["tiktok.com"] = "TikTok",
    ["whatsapp.com"] = "WhatsApp",
    ["telegram.org"] = "Telegram",
    ["huawei.com"] = "华为",
    ["xiaomi.com"] = "小米",
    ["meituan.com"] = "美团",
    ["pinduoduo.com"] = "拼多多",
    ["toutiao.com"] = "今日头条",
    ["douban.com"] = "豆瓣",
    ["csdn.net"] = "CSDN",
    ["juejin.cn"] = "掘金",
}

local MAX_CANDIDATES = 5

-- 按「快捷码完全匹配 → 快捷码前缀 → 域名列表前缀」的顺序收集候选域名。
local function collect_domains(partial, shortcuts, domains)
    local p = partial:lower()
    if p == "" then return {} end
    local out, seen = {}, {}
    local function add(domain)
        if type(domain) ~= "string" or domain == "" then return end
        local key = domain:lower()
        if seen[key] then return end
        seen[key] = true
        out[#out + 1] = { domain = domain, label = NAMES[domain] or domain }
    end
    local exact = shortcuts[p]
    if exact then add(exact) end
    local keys = {}
    for k in pairs(shortcuts) do
        if k ~= p and k:sub(1, #p) == p then keys[#keys + 1] = k end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do add(shortcuts[k]) end
    for _, d in ipairs(domains) do
        if d:lower():sub(1, #p) == p then add(d) end
    end
    return out
end

-- 生成候选；build(domain) 负责把前缀和域名拼成最终文本。
local function build_candidates(input, list, kind, build)
    local out, seen = {}, {}
    for _, item in ipairs(list) do
        if #out >= MAX_CANDIDATES then break end
        local full = build(item.domain)
        local key = full:lower()
        if key ~= input:lower() and not seen[key] then
            seen[key] = true
            out[#out + 1] = {
                text = full,
                comment = item.label .. " · " .. kind,
                type = "nova_phrase",
                quality = 1000 - #out,
            }
        end
    end
    if #out == 0 then return nil end
    return out
end

-- 邮箱：prefix + local@domain 部分。prefix 用于 mailto:。
local function complete_email(prefix, input)
    local rest = input:sub(#prefix + 1)
    local local_part, domain_part = rest:match("^([A-Za-z][%w%._%+%-]*)@([%w%-%.]*)$")
    if not local_part then return nil end
    local list
    if domain_part == "" then
        -- 刚打完 @：先给最常用的几个邮箱域名，继续打域名开头会收窄。
        list = {}
        for _, d in ipairs(EMAIL_DOMAINS) do
            list[#list + 1] = { domain = d, label = NAMES[d] or d }
        end
    else
        list = collect_domains(domain_part, EMAIL_SHORTCUTS, EMAIL_DOMAINS)
    end
    return build_candidates(input, list, "邮箱补全", function(domain)
        return prefix .. local_part .. "@" .. domain
    end)
end

-- 网址：https://、http://、www.、ftp:// 后面的域名部分。
local function complete_url(input)
    local prefix, rest = input:match("^(mailto:)(.*)$")
    if prefix then return complete_email(prefix, input) end

    prefix, rest = input:match("^(https://www%.)(.*)$")
    if not prefix then prefix, rest = input:match("^(http://www%.)(.*)$") end
    if not prefix then prefix, rest = input:match("^(https://)(.*)$") end
    if not prefix then prefix, rest = input:match("^(http://)(.*)$") end
    if not prefix then prefix, rest = input:match("^(ftp://)(.*)$") end
    if not prefix then prefix, rest = input:match("^(www%.)(.*)$") end
    if not prefix or not rest or rest == "" then return nil end
    -- 域名后面可以带路径、查询、锚点或端口：只补全域名部分，后面原样保留。
    local host, suffix = rest:match("^([^/%?#:]+)(.*)$")
    if not host or host == "" then return nil end
    if not host:match("^[%w%-%.]+$") then return nil end
    -- 已经写了点（如 github.com、x.cn）就当作完整域名，不再补全。
    if host:find(".", 1, true) then return nil end
    local list = collect_domains(host, SITE_SHORTCUTS, SITE_DOMAINS)
    return build_candidates(input, list, "网址补全", function(domain)
        return prefix .. domain .. suffix
    end)
end

-- 邮箱用户名里的任意字符：Nova 在中文组字时会把 `_` 当「——」、`.` 当「。」、`-` 吞掉、
-- 数字当候选编号，前面字母还会按拼音上屏。插件用一个通用的「用户名原样」模式解决：
--   * 用户名以大写字母开头时，从第一个分隔符（`_ . - +`）起进入原样模式；
--   * 开启 underscore_email 后，任何小写字母前缀按 `_` 进入原样模式。
-- 进入后用户名里剩下的字母、数字、`._-+` 都原样提交；`@` 时如果组字里还有字母，
-- 交给 Nova 的邮箱识别（域名补全走常规路径）；如果 @ 跟在刚提交的数字/分隔符后面，
-- 就自己上屏 @ 并进入域名模式，由 on_translate 给出域名候选。
local local_part_mode = false
local domain_mode = false
local domain_prefix = ""
local self_commit = false
-- 本次组字期间用户按过的原始按键（用于按 @ 时重建被 Nova 吞掉/改写的用户名）
local shadow = ""
-- 没在组字时直接上屏的数字（纯数字用户名，如 123456789@qq.com）
local pending_digits = ""

local function reset_states()
    local_part_mode = false
    domain_mode = false
    domain_prefix = ""
    shadow = ""
    pending_digits = ""
end

local function letter_code(code)
    return (code >= 0x61 and code <= 0x7a) or (code >= 0x41 and code <= 0x5a)
end

local function digit_code(code)
    return code >= 0x30 and code <= 0x39
end

local function sep_char(key)
    local code = key.keycode
    if code == 0x5f then return "_" end
    if code == 0x2e then return "." end
    if code == 0x2b then return "+" end
    if code == 0x2d then
        if key.shift and key:shift() then return "_" end
        return "-"
    end
    if code == 0x3d and key.shift and key:shift() then return "+" end
    return nil
end

local function reset_key(code)
    return code == 0x20 or code == 0xff0d or code == 0xff0a or code == 0xff1b or code == 0xff09
end

local function key_char(key)
    local code = key.keycode
    if letter_code(code) or digit_code(code) then return string.char(code) end
    return sep_char(key)
end

local function commit_raw(ctx, text)
    self_commit = true
    local ok = nova.commit_text(text)
    self_commit = false
    if not ok then return false end
    if ctx.input and ctx.input ~= "" then nova.clear_composition(ctx) end
    shadow = ""
    pending_digits = ""
    return true
end

local function typed_raw(ctx)
    if not ctx:is_composing() then return "" end
    local info = nova.layout(ctx)
    if not info then return "" end
    return info.raw or ""
end

local function candidates_for(input, ctx)
    if type(input) ~= "string" or input == "" or #input > 120 then return nil end
    if setting_bool("email_complete", true) then
        if input:find("@", 1, true) then
            local out = complete_email("", input)
            if out then return out end
        end
    end
    if setting_bool("url_complete", true) then
        if input:match("^%a+://") or input:match("^www%.") or input:match("^ftp[:%.]") or input:match("^mailto:") then
            local out = complete_url(input)
            if out then return out end
        end
    end
    if setting_bool("bare_shortcuts", true) and input:match("^[A-Z]+$") then
        local domain = SITE_SHORTCUTS[input:lower()]
        if domain then
            return { {
                text = domain,
                comment = (NAMES[domain] or domain) .. " · 域名快捷码",
                type = "nova_phrase",
                quality = 1000,
            } }
        end
    end
    if setting_bool("bare_site", false) and ctx then
        local info = nova.layout(ctx)
        local raw = info and info.raw or ""
        if not raw:match("^[a-z]+$") or #raw < 4 then return nil end
        local out, seen = {}, {}
        for _, item in ipairs(SITE_KEYWORDS) do
            local kw, domain = item[1], item[2]
            if kw:sub(1, #raw) == raw then
                for _, text in ipairs({ "www." .. domain, domain }) do
                    if #out >= 6 then break end
                    if not seen[text] then
                        seen[text] = true
                        out[#out + 1] = {
                            text = text,
                            comment = (NAMES[domain] or domain) .. " · 网址补全",
                            type = "nova_phrase",
                            quality = 1200 - #out,
                        }
                    end
                end
            end
        end
        -- 单词本身也留一个「原样输入」候选，方便只想要英文词（如 deepseek、google）时选它
        if #out > 0 and not seen[raw] and #out < 6 then
            out[#out + 1] = {
                text = raw,
                comment = "原样输入",
                type = "nova_phrase",
                quality = 1200 - #out,
            }
        end
        if #out > 0 then return out end
    end
    return nil
end

-- 域名模式下（@ 已经由插件自己上屏）：按已经提交的 domain_prefix + 当前组字的原始字母
-- 找匹配的邮箱域名，候选文本只替换当前组字部分（要上屏的后缀）。实在匹配不到时给一个
-- 「原样输入」候选，保证任意自定义域名都能按空格当英文上屏。
local function domain_mode_candidates(ctx)
    if not domain_mode then return nil end
    local raw = typed_raw(ctx)
    if raw == "" or not raw:match("^[%a%d%-%.]+$") then return nil end
    local typed = domain_prefix .. raw
    local p = typed:lower()
    local out, seen = {}, {}
    local function push(text, comment)
        if #out >= 6 or text == "" then return end
        local key = text:lower()
        if seen[key] then return end
        seen[key] = true
        out[#out + 1] = {
            text = text,
            comment = comment,
            type = "nova_phrase",
            quality = 6000 - #out,
        }
    end
    local function add_domain(domain)
        local low = domain:lower()
        if low:sub(1, #p) ~= p then return end
        local text = domain:sub(#domain_prefix + 1)
        if text == "" or text:lower():sub(1, #raw) ~= raw:lower() then return end
        push(text, (NAMES[domain] or domain) .. " · 邮箱补全")
    end
    if domain_prefix == "" then
        for _, item in ipairs(collect_domains(raw, EMAIL_SHORTCUTS, EMAIL_DOMAINS)) do
            add_domain(item.domain)
        end
    else
        for _, d in ipairs(EMAIL_DOMAINS) do
            add_domain(d)
        end
    end
    push(raw, "原样输入")
    if #out == 0 then return nil end
    return out
end

return {
    on_key = function(key, ctx)
        if not key or not ctx then return nil end
        if key.release and key:release() then return nil end
        if (key.ctrl and key:ctrl()) or (key.alt and key:alt()) or (key.super and key:super()) then return nil end
        if ctx:get_option("ascii_mode") then reset_states(); return nil end
        local code = key.keycode
        local typed = key_char(key)
        local shadow_before = shadow
        if ctx:is_composing() then
            if typed then shadow = shadow .. typed end
            pending_digits = ""
        else
            shadow = letter_code(code) and string.char(code) or ""
            if digit_code(code) then
                pending_digits = pending_digits .. string.char(code)
            elseif code ~= 0x40 and sep_char(key) == nil then
                pending_digits = ""
            end
        end

        if domain_mode then
            if code == 0xff08 then
                if not ctx:is_composing() and #domain_prefix > 0 then
                    domain_prefix = domain_prefix:sub(1, -2)
                end
                return nil
            end
            -- 域名部分已经用数字/点的原样前缀打完（如 @163）时空格补全成常用域名
            if code == 0x20 and not ctx:is_composing() and domain_prefix ~= "" then
                local p = domain_prefix:lower()
                for _, d in ipairs(EMAIL_DOMAINS) do
                    if d:lower():sub(1, #p) == p and #d > #p then
                        local suffix = d:sub(#p + 1)
                        if commit_raw(ctx, suffix) then
                            reset_states()
                            return true
                        end
                        break
                    end
                end
                reset_states()
                return nil
            end
            if code == 0x20 or code == 0xff0d or code == 0xff0a then return nil end
            if code == 0xff1b or code == 0xff09 or code == 0x40 then reset_states(); return nil end
            if letter_code(code) then return nil end
            local ch = sep_char(key)
            if digit_code(code) then ch = string.char(code) end
            if ch then
                local raw = typed_raw(ctx)
                if raw ~= "" and not raw:match("^[%a]*$") then return nil end
                if commit_raw(ctx, raw .. ch) then
                    domain_prefix = domain_prefix .. raw .. ch
                    return true
                end
                return nil
            end
            return nil
        end

        -- 数字开头后接 _（打开「下划线用户名保留英文」时）：把 _ 原样上屏并进入用户名原样模式
        local digit_prefix = nil
        if ctx:is_composing() then
            if shadow_before:match("^%d+$") then digit_prefix = shadow_before end
        elseif pending_digits ~= "" and pending_digits:match("^%d+$") then
            digit_prefix = pending_digits
        end
        if sep_char(key) == "_" and digit_prefix and setting_bool("underscore_email", false) then
            local text
            if ctx:is_composing() then text = shadow_before .. "_" else text = "_" end
            pending_digits = ""
            if commit_raw(ctx, text) then
                local_part_mode = true
                return true
            end
            return nil
        end

        -- 纯数字用户名：数字已经原样上屏（或还在组字里），按 @ 时补上 @ 并进入域名模式（123456789@qq.com）
        if code == 0x40 and digit_prefix then
            local text
            if ctx:is_composing() then text = shadow_before .. "@" else text = "@" end
            pending_digits = ""
            if commit_raw(ctx, text) then
                domain_mode = true
                domain_prefix = ""
                return true
            end
            return nil
        end

        -- 小写字母开头、用户名里有数字/短横线/加号：Nova 会吞掉或当编号，按 @ 时
        -- 用记录的原始按键重建并原样上屏，然后进入域名模式。
        if code == 0x40 and ctx:is_composing() and not local_part_mode then
            if shadow:match("^[a-z][A-Za-z0-9+%-]*$") and shadow:find("[%d+%-]") then
                if commit_raw(ctx, shadow .. "@") then
                    domain_mode = true
                    domain_prefix = ""
                    return true
                end
            end
        end

        -- 回车：有本插件的候选时，提交当前高亮项（默认第一个，可用 ↑/↓ 换）。
        if code == 0xff0d and ctx:is_composing() then
            local input = ctx.input or ""
            if candidates_for(input, ctx) then
                local sel = ctx:get_commit_text()
                if type(sel) == "string" and sel ~= "" and sel ~= input then
                    if commit_raw(ctx, sel) then return true end
                end
            end
        end

        if local_part_mode then
            if reset_key(code) then reset_states(); return nil end
            if code == 0x40 then
                if ctx:is_composing() then local_part_mode = false; return nil end
                local_part_mode = false
                if commit_raw(ctx, "@") then
                    domain_mode = true
                    domain_prefix = ""
                    return true
                end
                return nil
            end
            if code == 0xff08 then
                if not ctx:is_composing() or #(ctx.input or "") <= 1 then local_part_mode = false end
                return nil
            end
            local ch = sep_char(key)
            if digit_code(code) then ch = string.char(code) end
            if ch then
                local raw = typed_raw(ctx)
                if raw ~= "" and not raw:match("^[%a]*$") then return nil end
                if commit_raw(ctx, raw .. ch) then return true end
                return nil
            end
            if letter_code(code) then return nil end
            if not ctx:is_composing() then local_part_mode = false; return nil end
            return nil
        end
        if not ctx:is_composing() then return nil end
        local info = nova.layout(ctx)
        if not info or info.is_table then return nil end
        local raw = info.raw or ""
        if ctx.input:find("@", 1, true) then return nil end
        local ch = sep_char(key)
        if not ch then return nil end
        -- 2) 用户名以大写字母开头：按下第一个分隔符时进入原样模式
        if raw:match("^[A-Z][A-Za-z0-9]*$") then
            if commit_raw(ctx, raw .. ch) then
                local_part_mode = true
                return true
            end
            return nil
        end
        if (info.input or ""):gsub("V", ""):find("%u") then return nil end
        -- 1) 下划线模式：任何小写字母前缀都行
        if ch == "_" and setting_bool("underscore_email", false) and raw:match("^[a-z][a-z0-9]*$") then
            if commit_raw(ctx, raw .. "_") then
                local_part_mode = true
                return true
            end
        end
        return nil
    end,
    on_translate = function(input, seg, ctx)
        if domain_mode then
            local out = domain_mode_candidates(ctx)
            if out then return out end
            return nil
        end
        return candidates_for(input, ctx)
    end,
    on_commit = function(text, ctx)
        if not self_commit then reset_states() end
    end,
}
