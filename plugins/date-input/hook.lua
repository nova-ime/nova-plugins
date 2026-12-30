-- date-input 1.4.1：大写 N 日期快速输入。
-- 1.4.1：年月、完整日期与自然日偏移结果统一为中文年月日格式（YYYY年MM月 / YYYY年MM月DD日），算法、顺序、comment、quality 与开关不变。
-- 1) 年份前缀月份固定两位切分不变；非 19/20 开头 4 位月日（不补年）仅出补零 MM月DD日 单候选（1.3.1）。
-- 2) 可选无符号自然日偏移（enable_offset 布尔开关，默认 false）：开启后 N + 8 位 YYYYMMDD（1900-01-01..2099-12-31）
--    + 1..4 位偏移数字（1..9999）给出向后/向前纯偏移与含基准日候选；开关关闭或缺失时 9–12 位一律 nil。
--    仅认 nova.get_setting("enable_offset", false) == true；含 +/- 一律 nil。
-- Nova 自定义设计，非万象 N 模式原样逻辑。独立 hook，纯整数日序数与公历校验，不取系统时间。

local MDAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function is_leap_year(y)
    return (y % 4 == 0 and y % 100 ~= 0) or (y % 400 == 0)
end

local function max_day_of(y, m)
    if m == 2 and is_leap_year(y) then
        return 29
    end
    return MDAYS[m]
end

local function make_item(text, comment, quality)
    return { text = text, comment = comment, type = "nova_phrase", quality = quality }
end

-- 纯整数日序数（0001-01-01 记为 0），不依赖 os/date/time，无时区与夏令时问题；LuaJIT 兼容用 math.floor。
local function days_before_year(y)
    local y1 = y - 1
    return 365 * y1 + math.floor(y1 / 4) - math.floor(y1 / 100) + math.floor(y1 / 400)
end

local function ymd_to_ordinal(y, m, d)
    local doy = d
    for i = 1, m - 1 do
        doy = doy + max_day_of(y, i)
    end
    return days_before_year(y) + doy - 1
end

local function ordinal_to_ymd(ord)
    -- 二分求满足 days_before_year(y) <= ord 的最大 y
    local lo, hi = 1, 4000
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if days_before_year(mid) <= ord then
            lo = mid
        else
            hi = mid - 1
        end
    end
    local y = lo
    local rem = ord - days_before_year(y) + 1
    local m = 1
    while m <= 12 do
        local md = max_day_of(y, m)
        if rem <= md then
            break
        end
        rem = rem - md
        m = m + 1
    end
    return y, m, rem
end

local ORD_MIN = ymd_to_ordinal(1900, 1, 1)
local ORD_MAX = ymd_to_ordinal(2099, 12, 31)

local function push_offset_item(out, ord, comment, quality)
    if ord >= ORD_MIN and ord <= ORD_MAX then
        local y, m, d = ordinal_to_ymd(ord)
        out[#out + 1] = make_item(string.format("%04d年%02d月%02d日", y, m, d), comment, quality)
    end
end

-- digits 为 N 后 9..12 位字符；仅接受 8 位合法基准日 + 1..4 位纯数字偏移，否则 nil。
local function compute_offset_items(digits)
    if not digits:match("^[0-9]+$") then
        return nil -- 含 + / -（含全角）、字母、空格、小数点等一律 nil
    end
    local ds = digits:sub(1, 8)
    local ns = digits:sub(9)
    local y = tonumber(ds:sub(1, 4))
    local m = tonumber(ds:sub(5, 6))
    local d = tonumber(ds:sub(7, 8))
    if y < 1900 or y > 2099 or m < 1 or m > 12 then
        return nil
    end
    if d < 1 or d > max_day_of(y, m) then
        return nil
    end
    local n = tonumber(ns)
    if n < 1 or n > 9999 then
        return nil -- 偏移 0（含 00/000/0000）拒绝；ns 长度已由入口限制在 1..4
    end
    local n_text = string.format("%d", n)
    local d0 = ymd_to_ordinal(y, m, d)
    local out = {}
    push_offset_item(out, d0 + n, "〔向后" .. n_text .. "天，基准日不计〕", 1000)
    push_offset_item(out, d0 - n, "〔向前" .. n_text .. "天，基准日不计〕", 999)
    if n == 1 then
        -- 两个含基准日候选同为基准日本身，合并为单条避免同文本重复
        push_offset_item(out, d0, "〔含基准日，第1天〕", 998)
    else
        push_offset_item(out, d0 + n - 1, "〔含基准日，向后第" .. n_text .. "天〕", 998)
        push_offset_item(out, d0 - n + 1, "〔含基准日，向前第" .. n_text .. "天〕", 997)
    end
    if #out == 0 then
        return nil
    end
    return out
end

return {
    on_translate = function(input, seg, ctx)
        -- 自然日偏移分派（置于原纯数字总入口之前）：N 后 9..12 位由偏移分支独占处理。
        -- 高级开关 enable_offset 默认关闭：仅当宿主 nova.get_setting("enable_offset", false) 严格返回布尔 true 才计算，
        -- 默认 false、缺失 nova/get_setting 或返回非 true 一律 fail closed 返回 nil；下方 4–8 位纯日期分支不读设置。
        if type(input) == "string" and input:byte(1) == 78 then
            local after_n_len = #input - 1
            if after_n_len >= 9 and after_n_len <= 12 then
                if type(nova) ~= "table" or type(nova.get_setting) ~= "function" then
                    return nil
                end
                if nova.get_setting("enable_offset", false) == true then
                    return compute_offset_items(input:sub(2))
                end
                return nil
            end
        end

        -- 仅接受大写 N 后紧跟 4–8 位纯 ASCII 数字；其它输入尽早 nil，不读取或改写 seg。
        if type(input) ~= "string" then
            return nil
        end
        local len = #input
        if len < 5 or len > 9 then
            return nil
        end
        if input:byte(1) ~= 78 then -- 78 为 'N'
            return nil
        end
        local digits = input:sub(2)
        if not digits:match("^[0-9]+$") then
            return nil
        end

        -- 年份前缀分派：19xx 或 20xx 开头的 4–8 位数字。
        local b1, b2 = digits:byte(1), digits:byte(2)
        local is_year_prefix = (b1 == 49 and b2 == 57) or (b1 == 50 and b2 == 48)
        if is_year_prefix then
            local y4 = digits:sub(1, 4)
            local year = tonumber(y4)
            if len == 5 then
                return { make_item(y4 .. "年", "〔年份〕", 1000) }
            end

            local rest = digits:sub(5)
            local rlen = #rest
            local out = {}

            -- 1) 月份强制两位：mlen 固定为 2，禁止 mlen=1；rest 长度 1 无候选，长度 2 仅出合法年月。
            if rlen == 2 then
                local m = tonumber(rest)
                if m >= 1 and m <= 12 then
                    out[1] = make_item(string.format("%s年%02d月", y4, m), "〔年月〕", 1000)
                end
            elseif rlen == 3 or rlen == 4 then
                -- 2) rest 长度 3 按 MM|D、长度 4 按 MM|DD 切分，仅出合法补零日期。
                local m = tonumber(rest:sub(1, 2))
                local d = tonumber(rest:sub(3))
                if m >= 1 and m <= 12 and d >= 1 and d <= max_day_of(year, m) then
                    out[1] = make_item(string.format("%s年%02d月%02d日", y4, m, d), "〔日期〕", 1000)
                end
            end

            if #out == 0 then
                return nil
            end
            return out
        end

        -- 非 19xx/20xx 开头的恰好 4 位按 MMDD；2 月允许 01–29（不绑定当前年或特定年份）。
        -- 1.3.1 起只输出一个补零候选 MM月DD日，不再输出不补零候选。
        if len ~= 5 then
            return nil
        end
        local m = tonumber(digits:sub(1, 2))
        local d = tonumber(digits:sub(3, 4))
        if m < 1 or m > 12 then
            return nil
        end
        local lim = (m == 2) and 29 or MDAYS[m]
        if d < 1 or d > lim then
            return nil
        end
        return { make_item(string.format("%02d月%02d日", m, d), "〔月日〕", 1000) }
    end,
}
