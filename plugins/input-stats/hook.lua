-- input-stats -- 输入统计：字数、常用字、经常被改掉的字。
-- 数据只保存在本机 Nova 的 plugin_data/input-stats.tsv。
-- 用法：打 UU（两个大写 U）查看（可在设置改成 Tj）；数字复制对应行；v 导出；c 清空；Esc / 空格退出。
-- 触发码用大写开头，避免在小鹤等双拼方案下被当成拼音纠错。
local COMMON_CHUNK = 5
local MAX_COMMON = 500
local MAX_WRONG = 300
local CHUNK_BYTES = 3800
local IDLE_GAP_MS = 3000

-- ---------- 小工具 ----------

local function get_setting(k, def)
    if not nova or not nova.get_setting then return def end
    local v = nova.get_setting(k, def)
    if v == nil then return def end
    return v
end

local function trigger_code()
    local t = get_setting("trigger", "UU")
    if type(t) ~= "string" or t == "" then t = "UU" end
    return t
end

local function is_trigger(input)
    if type(input) ~= "string" or input == "" then return false end
    local t = trigger_code()
    if input:sub(1, 1) ~= t:sub(1, 1) then return false end
    return input:lower() == t:lower()
end

-- 正在敲触发码的按键不算击键/速度
local function is_trigger_keypress(input, code)
    if type(input) ~= "string" or type(code) ~= "number" then return false end
    local t = trigger_code()
    if #input >= #t then return false end
    if input ~= "" then
        if input:sub(1, 1) ~= t:sub(1, 1) then return false end
        if input:lower() ~= t:lower():sub(1, #input) then return false end
    end
    local want = t:sub(#input + 1, #input + 1)
    if want == "" then return false end
    if code >= 97 and code <= 122 then
        if input == "" then return false end
        return string.char(code):upper() == want:upper()
    elseif code >= 65 and code <= 90 then
        return string.char(code):upper() == want:upper()
    end
    return false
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

local function setting_int(k, def, lo, hi)
    local v = tonumber(get_setting(k, def)) or def
    v = math.floor(v)
    if v < lo then v = lo end
    if v > hi then v = hi end
    return v
end

-- 日历：宿主补丁提供 nova_date(fmt) 时才有；否则日报/周报不可用
local function local_date()
    if type(nova_date) == "function" then
        local ok, s = pcall(nova_date, "%Y-%m-%d")
        if ok and type(s) == "string" and s:match("^%d%d%d%d%-%d%d%-%d%d$") then return s end
    end
    return nil
end

local function date_to_serial(s)
    local y, m, d = tostring(s or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then return nil end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    y = y - (m <= 2 and 1 or 0)
    local era = math.floor((y >= 0 and y or y - 399) / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function serial_to_date(z)
    z = math.floor(z) + 719468
    local era = math.floor((z >= 0 and z or z - 146096) / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    if m <= 2 then y = y + 1 end
    return string.format("%04d-%02d-%02d", y, m, d)
end

local function safe_chars(s)
    if type(s) ~= "string" or s == "" then return {} end
    local t = {}
    local ok = pcall(function()
        for _, cp in utf8.codes(s) do t[#t + 1] = cp end
    end)
    if not ok then return nil end
    return t
end

local function is_space(cp)
    return cp == 32 or cp == 9 or cp == 10 or cp == 13 or cp == 0x3000
        or cp == 0x00A0 or cp == 0x200B or cp == 0xFEFF
end

local function is_hanzi(cp)
    return (cp >= 0x4E00 and cp <= 0x9FFF)
        or (cp >= 0x3400 and cp <= 0x4DBF)
        or (cp >= 0xF900 and cp <= 0xFAFF)
        or (cp >= 0x20000 and cp <= 0x2FA1F)
        or (cp >= 0x30000 and cp <= 0x323AF)
        or cp == 0x3007
end

local function with_commas(n)
    local s = tostring(math.floor(n or 0))
    local sign = ""
    if s:sub(1, 1) == "-" then sign = "-"; s = s:sub(2) end
    local out = {}
    local count = 0
    for i = #s, 1, -1 do
        out[#out + 1] = s:sub(i, i)
        count = count + 1
        if count % 3 == 0 and i > 1 then out[#out + 1] = "," end
    end
    local rev = {}
    for i = #out, 1, -1 do rev[#rev + 1] = out[i] end
    return sign .. table.concat(rev)
end

-- ---------- 存储 ----------

local stats = {
    commits = 0, chars = 0, hanzi = 0, fix = 0, fixchars = 0,
    keys = 0, erase_keys = 0, cancel_keys = 0, typing_ms = 0, peak_cpm = 0,
    wl = { 0, 0, 0, 0, 0 },          -- 上屏字数分布：1、2、3、4、5+
    cl = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, -- 输入码长分布：1..9、10+
}
local session = { keys = 0, typing_ms = 0, chars = 0, last_key_ms = nil }
local burst = { ms = 0, chars = 0 }
local MIN_BURST_MS = 3000
local common = {}
local wrong = {}
local common_n = 0
local wrong_n = 0
local chunks_common = 0
local chunks_wrong = 0
local DAY_KEEP = 14
local DAY_COMMON_MAX = 80
local DAY_WRONG_MAX = 40
local days = {}      -- date -> { rec, common, common_n, wrong, wrong_n }
local layouts = {}   -- layout id -> record
local pending = { keys = 0, erase_keys = 0, cancel_keys = 0, typing_ms = 0, peak = 0 }

local function load_counts(prefix)
    local t = {}
    local all = nova.storage.all()
    local keys = {}
    for k in pairs(all) do
        local idx = tostring(k):match("^" .. prefix .. "(%d+)$")
        if idx then keys[#keys + 1] = { n = tonumber(idx), k = k } end
    end
    table.sort(keys, function(a, b) return a.n < b.n end)
    for _, kk in ipairs(keys) do
        local raw = all[kk.k] or ""
        for hex, cnt in tostring(raw):gmatch("(%x+):(%d+)") do
            local cp = tonumber(hex, 16)
            local c = tonumber(cnt) or 0
            if cp and c > 0 then
                local ch = utf8.char(cp)
                t[ch] = (t[ch] or 0) + c
            end
        end
    end
    local size = 0
    for _ in pairs(t) do size = size + 1 end
    return t, size, #keys
end

local function parse_counts(raw, n)
    local t = {}
    for i = 1, n do t[i] = 0 end
    if type(raw) == "string" then
        local i = 0
        for part in raw:gmatch("[^,]+") do
            i = i + 1
            if i <= n then t[i] = tonumber(part) or 0 end
        end
    end
    return t
end

local REC_FIELDS = { "commits", "chars", "hanzi", "fix", "fixchars", "keys", "erase_keys", "typing_ms", "peak_cpm" }

local function new_record()
    return {
        commits = 0, chars = 0, hanzi = 0, fix = 0, fixchars = 0,
        keys = 0, erase_keys = 0, cancel_keys = 0, typing_ms = 0, peak_cpm = 0,
        wl = { 0, 0, 0, 0, 0 }, cl = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    }
end

local function record_to_raw(r)
    local out = {}
    for _, f in ipairs(REC_FIELDS) do out[#out + 1] = tostring(math.floor((r[f] or 0))) end
    for i = 1, 5 do out[#out + 1] = tostring(r.wl[i] or 0) end
    for i = 1, 10 do out[#out + 1] = tostring(r.cl[i] or 0) end
    out[#out + 1] = tostring(r.cancel_keys or 0)
    return table.concat(out, ",")
end

local function raw_to_record(raw)
    local r = new_record()
    local i = 0
    for part in tostring(raw or ""):gmatch("[^,]+") do
        i = i + 1
        local v = tonumber(part) or 0
        if i <= #REC_FIELDS then
            r[REC_FIELDS[i]] = v
        elseif i <= #REC_FIELDS + 5 then
            r.wl[i - #REC_FIELDS] = v
        elseif i <= #REC_FIELDS + 15 then
            r.cl[i - #REC_FIELDS - 5] = v
        elseif i == #REC_FIELDS + 16 then
            r.cancel_keys = v
        end
    end
    return r
end

local function parse_char_map(raw)
    local t = {}
    if type(raw) == "string" then
        for hex, cnt in raw:gmatch("(%x+):(%d+)") do
            local cp = tonumber(hex, 16)
            local c = tonumber(cnt) or 0
            if cp and c > 0 then t[utf8.char(cp)] = (t[utf8.char(cp)] or 0) + c end
        end
    end
    local size = 0
    for _ in pairs(t) do size = size + 1 end
    return t, size
end

local function ensure_day(date)
    local d = days[date]
    if not d then
        d = { rec = new_record(), common = {}, common_n = 0, wrong = {}, wrong_n = 0 }
        days[date] = d
    end
    return d
end

local loaded = false
local function ensure_loaded()
    if loaded then return end
    loaded = true
    local all = nova.storage.all()
    stats.commits = tonumber(all["commits"] or "0") or 0
    stats.chars = tonumber(all["chars"] or "0") or 0
    stats.hanzi = tonumber(all["hanzi"] or "0") or 0
    stats.fix = tonumber(all["fix"] or "0") or 0
    stats.fixchars = tonumber(all["fixchars"] or "0") or 0
    stats.keys = tonumber(all["keys"] or "0") or 0
    stats.typing_ms = tonumber(all["typing_ms"] or "0") or 0
    stats.peak_cpm = tonumber(all["peak_cpm"] or "0") or 0
    stats.erase_keys = tonumber(all["erase_keys"] or "0") or 0
    stats.cancel_keys = tonumber(all["cancel_keys"] or "0") or 0
    stats.wl = parse_counts(all["wl"], 5)
    stats.cl = parse_counts(all["cl"], 10)
    common, common_n, chunks_common = load_counts("c")
    wrong, wrong_n, chunks_wrong = load_counts("w")
    days = {}
    layouts = {}
    for k, v in pairs(all) do
        local ks = tostring(k)
        local d = ks:match("^d:(%d%d%d%d%-%d%d%-%d%d)$")
        if d then
            ensure_day(d).rec = raw_to_record(v)
        else
            local dc = ks:match("^dc:(%d%d%d%d%-%d%d%-%d%d)$")
            local dw = ks:match("^dw:(%d%d%d%d%-%d%d%-%d%d)$")
            if dc then
                local day = ensure_day(dc)
                day.common, day.common_n = parse_char_map(v)
            elseif dw then
                local day = ensure_day(dw)
                day.wrong, day.wrong_n = parse_char_map(v)
            else
                local lid = ks:match("^l:(.+)$")
                if lid then layouts[lid] = raw_to_record(v) end
            end
        end
    end
end

local function sorted_entries(map)
    local arr = {}
    for ch, n in pairs(map) do arr[#arr + 1] = { ch = ch, n = n } end
    table.sort(arr, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return a.ch < b.ch
    end)
    return arr
end

local function encode_char_map(map, cap)
    local arr = sorted_entries(map)
    local out = {}
    local n = math.min(#arr, cap)
    for i = 1, n do
        local e = arr[i]
        out[#out + 1] = string.format("%X:%d", utf8.codepoint(e.ch), e.n)
    end
    return table.concat(out, ",")
end

local function encode_chunks(entries, cap)
    local chunks = {}
    local cur = {}
    local cur_len = 0
    local max_i = math.min(#entries, cap)
    for i = 1, max_i do
        local e = entries[i]
        local cp = utf8.codepoint(e.ch)
        local item = string.format("%X:%d", cp, e.n)
        if #cur > 0 and cur_len + 1 + #item > CHUNK_BYTES then
            chunks[#chunks + 1] = table.concat(cur, ",")
            cur = {}
            cur_len = 0
        end
        if #cur > 0 then cur_len = cur_len + 1 end
        cur[#cur + 1] = item
        cur_len = cur_len + #item
    end
    if #cur > 0 then chunks[#chunks + 1] = table.concat(cur, ",") end
    return chunks
end

local function save_chunks(prefix, old_count, chunks)
    for i = 1, #chunks do
        nova.storage.set(prefix .. tostring(i - 1), chunks[i])
    end
    for i = #chunks + 1, old_count do
        nova.storage.set(prefix .. tostring(i - 1), nil)
    end
    return #chunks
end

local function persist()
    nova.storage.set("commits", tostring(stats.commits))
    nova.storage.set("chars", tostring(stats.chars))
    nova.storage.set("hanzi", tostring(stats.hanzi))
    nova.storage.set("fix", tostring(stats.fix))
    nova.storage.set("fixchars", tostring(stats.fixchars))
    nova.storage.set("keys", tostring(stats.keys))
    nova.storage.set("typing_ms", tostring(math.floor(stats.typing_ms)))
    nova.storage.set("peak_cpm", tostring(math.floor(stats.peak_cpm + 0.5)))
    nova.storage.set("erase_keys", tostring(stats.erase_keys))
    nova.storage.set("cancel_keys", tostring(stats.cancel_keys))
    nova.storage.set("wl", table.concat(stats.wl, ","))
    nova.storage.set("cl", table.concat(stats.cl, ","))
    local cc = encode_chunks(sorted_entries(common), MAX_COMMON)
    chunks_common = save_chunks("c", chunks_common, cc)
    local wc = encode_chunks(sorted_entries(wrong), MAX_WRONG)
    chunks_wrong = save_chunks("w", chunks_wrong, wc)
end

local function bump(map, ch, cap, size)
    local cur = map[ch]
    if cur then
        map[ch] = cur + 1
        return size
    end
    map[ch] = 1
    size = size + 1
    if size > cap then
        local min_ch, min_v = nil, nil
        for k, v in pairs(map) do
            if k ~= ch and (min_v == nil or v < min_v) then
                min_ch, min_v = k, v
            end
        end
        if min_ch then
            map[min_ch] = nil
            size = size - 1
        end
    end
    return size
end

local function reset_stats()
    local all = nova.storage.all()
    for k in pairs(all) do nova.storage.set(k, nil) end
    stats = {
        commits = 0, chars = 0, hanzi = 0, fix = 0, fixchars = 0,
        keys = 0, erase_keys = 0, cancel_keys = 0, typing_ms = 0, peak_cpm = 0,
        wl = { 0, 0, 0, 0, 0 }, cl = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    }
    session = { keys = 0, typing_ms = 0, chars = 0, last_key_ms = nil }
    burst = { ms = 0, chars = 0 }
    days = {}
    layouts = {}
    pending = { keys = 0, erase_keys = 0, cancel_keys = 0, typing_ms = 0, peak = 0 }
    common = {}
    wrong = {}
    common_n = 0
    wrong_n = 0
    chunks_common = 0
    chunks_wrong = 0
end

-- ---------- 统计记录 ----------

local last = { input = nil, top = nil }
local view_active = false
local view_lines = {}
local skip_text = nil
local undo_snapshot = nil

local function record_fix(text, input, day)
    if not last.input or not last.top then return end
    if input ~= last.input then return end
    if text == last.top then return end
    if text == input then return end
    local a = safe_chars(last.top)
    local b = safe_chars(text)
    if not a or not b or #a == 0 then return end

    local p = 0
    while p < #a and p < #b and a[p + 1] == b[p + 1] do p = p + 1 end
    local s = 0
    while s < #a - p and s < #b - p and a[#a - s] == b[#b - s] do s = s + 1 end

    local fixed = 0
    for i = p + 1, #a - s do
        local cp = a[i]
        if is_hanzi(cp) then
            local ch = utf8.char(cp)
            wrong_n = bump(wrong, ch, MAX_WRONG, wrong_n)
            if day then
                day.wrong_n = bump(day.wrong, ch, DAY_WRONG_MAX, day.wrong_n)
            end
            fixed = fixed + 1
        end
    end
    if fixed > 0 then
        stats.fix = stats.fix + 1
        stats.fixchars = stats.fixchars + fixed
    end
end

local function burst_cpm(b)
    if b.ms >= MIN_BURST_MS and b.chars > 0 then
        return b.chars / b.ms * 60000
    end
    return nil
end

local function finalize_burst()
    local v = burst_cpm(burst)
    if v then
        if v > stats.peak_cpm then stats.peak_cpm = v end
        if v > pending.peak then pending.peak = v end
    end
    burst.ms = 0
    burst.chars = 0
end

local function break_burst()
    finalize_burst()
    session.last_key_ms = nil
end

local function current_peak_cpm()
    if session.last_key_ms and nova.now_ms then
        local ok, now = pcall(nova.now_ms)
        if ok and type(now) == "number" and now - session.last_key_ms > IDLE_GAP_MS then
            finalize_burst()
        end
    end
    local v = stats.peak_cpm
    local b = burst_cpm(burst)
    if b then
        if b > v then v = b end
        if b > pending.peak then pending.peak = b end
    end
    if stats.typing_ms > 0 and stats.chars > 0 then
        local avg = stats.chars / stats.typing_ms * 60000
        if avg > v then v = avg end
    end
    return v
end

local function count_commit(text, input, day)
    if type(text) ~= "string" or text == "" then return nil end
    stats.commits = stats.commits + 1
    local track_common = setting_bool("track_common", true)
    local non_space = 0
    local hanzi_count = 0
    local ok = pcall(function()
        for _, cp in utf8.codes(text) do
            if not is_space(cp) then
                non_space = non_space + 1
                stats.chars = stats.chars + 1
                session.chars = session.chars + 1
                burst.chars = burst.chars + 1
                if is_hanzi(cp) then
                    hanzi_count = hanzi_count + 1
                    stats.hanzi = stats.hanzi + 1
                    if track_common then
                        local ch = utf8.char(cp)
                        common_n = bump(common, ch, MAX_COMMON, common_n)
                        if day then
                            day.common_n = bump(day.common, ch, DAY_COMMON_MAX, day.common_n)
                        end
                    end
                end
            end
        end
    end)
    if not ok then return nil end
    local wb, cb = nil, nil
    if non_space >= 1 then
        wb = non_space
        if wb > 5 then wb = 5 end
        stats.wl[wb] = stats.wl[wb] + 1
    end
    if type(input) == "string" and #input > 0 then
        cb = #input
        if cb > 10 then cb = 10 end
        stats.cl[cb] = stats.cl[cb] + 1
    end
    return { chars = non_space, hanzi = hanzi_count, wb = wb, cb = cb }
end

local function record_keystroke()
    stats.keys = stats.keys + 1
    session.keys = session.keys + 1
    pending.keys = pending.keys + 1
    if nova.now_ms then
        local ok, now = pcall(nova.now_ms)
        if ok and type(now) == "number" then
            local prev = session.last_key_ms
            if prev then
                local dt = now - prev
                if dt >= 0 and dt <= IDLE_GAP_MS then
                    stats.typing_ms = stats.typing_ms + dt
                    session.typing_ms = session.typing_ms + dt
                    pending.typing_ms = pending.typing_ms + dt
                    burst.ms = burst.ms + dt
                else
                    finalize_burst()
                end
            end
            session.last_key_ms = now
        end
    end
end

local function format_duration(ms)
    local sec = math.floor((ms or 0) / 1000)
    if sec < 60 then return sec .. " 秒" end
    local m = math.floor(sec / 60)
    if m < 60 then return m .. " 分 " .. (sec % 60) .. " 秒" end
    local h = math.floor(m / 60)
    return h .. " 时 " .. (m % 60) .. " 分"
end

local function per_min(count, ms)
    if not ms or ms <= 0 then return nil end
    return count / ms * 60000
end

local function format_duration_short(ms)
    local sec = math.floor((ms or 0) / 1000)
    if sec < 60 then return sec .. "秒" end
    local m = math.floor(sec / 60)
    if m < 60 then return m .. "分" .. (sec % 60) .. "秒" end
    local h = math.floor(m / 60)
    return h .. "时" .. (m % 60) .. "分"
end


local function format_clock(ms)
    local total = math.floor((ms or 0) / 1000)
    local h = math.floor(total / 3600)
    local m = math.floor((total % 3600) / 60)
    local sec = total % 60
    return string.format("%02d:%02d:%02d", h, m, sec)
end

local function compact_number(n)
    n = tonumber(n) or 0
    if n >= 100000000 then return string.format("%.1f亿", n / 100000000) end
    if n >= 10000 then return string.format("%.1f万", n / 10000) end
    if n >= 1000 then
        local v = n / 1000
        if v >= 100 then return string.format("%.0fk", v) end
        return string.format("%.1fk", v)
    end
    return tostring(math.floor(n))
end

local function build_export_csv()
    local cpm = per_min(stats.chars, stats.typing_ms)
    local kpm = per_min(stats.keys, stats.typing_ms)
    local lines = {}
    lines[#lines + 1] = "输入统计导出"
    local peak = current_peak_cpm()
    lines[#lines + 1] = "字数,上屏次数,汉字数,改字次数,改掉字数,击键次数,活跃毫秒,均速字每分,键每分,峰速字每分"
    lines[#lines + 1] = table.concat({
        tostring(stats.chars),
        tostring(stats.commits),
        tostring(stats.hanzi),
        tostring(stats.fix),
        tostring(stats.fixchars),
        tostring(stats.keys),
        tostring(math.floor(stats.typing_ms)),
        cpm and string.format("%.0f", cpm) or "",
        kpm and string.format("%.0f", kpm) or "",
        peak > 0 and string.format("%.0f", peak) or "",
    }, ",")
    lines[#lines + 1] = ""
    lines[#lines + 1] = "常用字,次数"
    for _, e in ipairs(sorted_entries(common)) do
        lines[#lines + 1] = e.ch .. "," .. tostring(e.n)
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "常错字,次数"
    for _, e in ipairs(sorted_entries(wrong)) do
        lines[#lines + 1] = e.ch .. "," .. tostring(e.n)
    end
    return table.concat(lines, "\n")
end

local function append_pairs(lines, arr, per_line)
    if #arr == 0 then
        lines[#lines + 1] = "暂无"
        return
    end
    local parts = {}
    for _, e in ipairs(arr) do
        parts[#parts + 1] = e.ch .. "×" .. tostring(e.n)
    end
    for i = 1, #parts, per_line do
        local chunk = {}
        for j = i, math.min(i + per_line - 1, #parts) do chunk[#chunk + 1] = parts[j] end
        lines[#lines + 1] = table.concat(chunk, " ")
    end
end

local function build_export_report()
    local cpm = per_min(stats.chars, stats.typing_ms)
    local kpm = per_min(stats.keys, stats.typing_ms)
    local lines = {}
    lines[#lines + 1] = "【输入统计】"
    lines[#lines + 1] = string.format("字数 %s · 上屏 %s 次 · 汉字 %s",
        with_commas(stats.chars), with_commas(stats.commits), with_commas(stats.hanzi))
    lines[#lines + 1] = string.format("改字 %s 次 · 改掉 %s 字",
        with_commas(stats.fix), with_commas(stats.fixchars))
    local peak = current_peak_cpm()
    if cpm and kpm then
        lines[#lines + 1] = string.format("速度 %.0f 字/分 · 峰速 %s 字/分 · %.0f 键/分 · 活跃 %s · 击键 %s",
            cpm, peak > 0 and string.format("%.0f", peak) or "--", kpm,
            format_duration(stats.typing_ms), with_commas(stats.keys))
    else
        lines[#lines + 1] = string.format("击键 %s · 活跃 %s（连续打字后才计算速度）",
            with_commas(stats.keys), format_duration(stats.typing_ms))
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "【常用字】"
    append_pairs(lines, sorted_entries(common), 10)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "【常错字】"
    append_pairs(lines, sorted_entries(wrong), 10)
    return table.concat(lines, "\n")
end

local function build_export_markdown()
    local cpm = per_min(stats.chars, stats.typing_ms)
    local kpm = per_min(stats.keys, stats.typing_ms)
    local lines = {}
    lines[#lines + 1] = "# 输入统计"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "- 总字数：" .. with_commas(stats.chars)
    lines[#lines + 1] = "- 上屏次数：" .. with_commas(stats.commits)
    lines[#lines + 1] = "- 汉字数：" .. with_commas(stats.hanzi)
    lines[#lines + 1] = string.format("- 改字次数：%s（改掉 %s 字）",
        with_commas(stats.fix), with_commas(stats.fixchars))
    local peak = current_peak_cpm()
    if cpm and kpm then
        lines[#lines + 1] = string.format("- 平均速度：%.0f 字/分 · 峰速：%s 字/分 · %.0f 键/分",
            cpm, peak > 0 and string.format("%.0f", peak) or "--", kpm)
        lines[#lines + 1] = string.format("- 活跃时间：%s · 击键 %s 次",
            format_duration(stats.typing_ms), with_commas(stats.keys))
    else
        lines[#lines + 1] = string.format("- 击键次数：%s（连续打字后才计算速度）", with_commas(stats.keys))
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "## 常用字"
    lines[#lines + 1] = ""
    local ce = sorted_entries(common)
    if #ce == 0 then
        lines[#lines + 1] = "暂无"
    else
        lines[#lines + 1] = "| 排名 | 字 | 次数 |"
        lines[#lines + 1] = "| ---: | :---: | ---: |"
        for i, e in ipairs(ce) do
            lines[#lines + 1] = string.format("| %d | %s | %d |", i, e.ch, e.n)
        end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "## 常错字"
    lines[#lines + 1] = ""
    local we = sorted_entries(wrong)
    if #we == 0 then
        lines[#lines + 1] = "暂无"
    else
        lines[#lines + 1] = "| 排名 | 字 | 被改掉次数 |"
        lines[#lines + 1] = "| ---: | :---: | ---: |"
        for i, e in ipairs(we) do
            lines[#lines + 1] = string.format("| %d | %s | %d |", i, e.ch, e.n)
        end
    end
    return table.concat(lines, "\n")
end

local function sum_counts(t, n)
    local total = 0
    for i = 1, n do total = total + (t[i] or 0) end
    return total
end

local function distribution_text(counts, labels, n)
    local total = sum_counts(counts, n)
    if total <= 0 then return "暂无" end
    local parts = {}
    for i = 1, n do
        local c = counts[i] or 0
        if c > 0 then
            parts[#parts + 1] = labels[i] .. " " .. string.format("%.0f%%", c / total * 100)
        end
    end
    if #parts == 0 then return "暂无" end
    return table.concat(parts, "、")
end

local WORD_LABELS = { "一字", "二字", "三字", "四字", "五字+" }
local CODE_LABELS = { "一码", "二码", "三码", "四码", "五码", "六码", "七码", "八码", "九码", "十码+" }

local LAYOUT_NAMES = {
    quanpin = "全拼",
    flypy = "小鹤双拼",
    zrm = "自然码双拼",
    mspy = "微软双拼",
    sogou = "搜狗双拼",
    abc = "智能ABC双拼",
    daniu = "大牛双拼",
    guobiao = "国标双拼",
    table = "形码",
    wubi = "五笔",
}

local function layout_display_name(id)
    if not id or id == "" or id == "unknown" then return "未知" end
    return LAYOUT_NAMES[id] or id
end

local function current_layout_line(id)
    if not id then return nil end
    local name = layout_display_name(id)
    local rec = layouts[id]
    if rec and ((rec.chars or 0) > 0 or (rec.commits or 0) > 0) then
        local total_commits = stats.commits or 0
        local coverage = 0
        if total_commits > 0 then
            coverage = math.floor((rec.commits or 0) / total_commits * 100 + 0.5)
        end
        return string.format("当前方案：%s（方案统计自 1.7.0 起：覆盖 %d%% 上屏，%s/%s 次 · %s/%s 字）",
            name, coverage, with_commas(rec.commits or 0), with_commas(total_commits),
            with_commas(rec.chars or 0), with_commas(stats.chars or 0))
    end
    return string.format("当前方案：%s（方案统计自 1.7.0 起：暂无方案记录，累计上屏 %s 次）",
        name, with_commas(stats.commits or 0))
end

local function add_record_delta(rec, d)
    rec.commits = (rec.commits or 0) + (d.commits or 0)
    rec.chars = (rec.chars or 0) + (d.chars or 0)
    rec.hanzi = (rec.hanzi or 0) + (d.hanzi or 0)
    rec.fix = (rec.fix or 0) + (d.fix or 0)
    rec.fixchars = (rec.fixchars or 0) + (d.fixchars or 0)
    rec.keys = (rec.keys or 0) + (d.keys or 0)
    rec.erase_keys = (rec.erase_keys or 0) + (d.erase_keys or 0)
    rec.cancel_keys = (rec.cancel_keys or 0) + (d.cancel_keys or 0)
    rec.typing_ms = (rec.typing_ms or 0) + (d.typing_ms or 0)
    if (d.peak or 0) > (rec.peak_cpm or 0) then rec.peak_cpm = d.peak end
    if d.wb then rec.wl[d.wb] = rec.wl[d.wb] + 1 end
    if d.cb then rec.cl[d.cb] = rec.cl[d.cb] + 1 end
end

local function prune_days()
    local dates = {}
    for date in pairs(days) do dates[#dates + 1] = date end
    table.sort(dates)
    while #dates > DAY_KEEP do
        local old = table.remove(dates, 1)
        days[old] = nil
        nova.storage.set("d:" .. old, nil)
        nova.storage.set("dc:" .. old, nil)
        nova.storage.set("dw:" .. old, nil)
    end
end

local function record_peak(rec)
    local v = rec.peak_cpm or 0
    local cpm = per_min(rec.chars, rec.typing_ms)
    if cpm and cpm > v then v = cpm end
    return v
end

local function append_metrics(lines, rec, peak_override)
    local cpm = per_min(rec.chars, rec.typing_ms)
    local peak = peak_override or record_peak(rec)
    local valid = (rec.keys or 0) - (rec.erase_keys or 0) - (rec.cancel_keys or 0)
    if valid < 0 then valid = 0 end
    local accuracy = (rec.keys or 0) > 0 and (valid / rec.keys * 100) or 0
    local keys_per_sec = (rec.typing_ms or 0) > 0 and ((rec.keys or 0) / (rec.typing_ms / 1000)) or nil
    local code_len = (rec.chars or 0) > 0 and ((rec.keys or 0) / rec.chars) or nil
    local theory_code_len = (rec.chars or 0) > 0 and (valid / rec.chars) or nil
    local avg_word = (rec.commits or 0) > 0 and ((rec.chars or 0) / rec.commits) or nil
    local word_total = sum_counts(rec.wl, 5)
    local code_total = sum_counts(rec.cl, 10)
    local multi_ratio = nil
    if word_total > 0 then
        multi_ratio = (word_total - rec.wl[1]) / word_total * 100
    end
    lines[#lines + 1] = string.format("上屏 %s 次，字 %s（汉字 %s），用时 %s",
        with_commas(rec.commits or 0), with_commas(rec.chars or 0), with_commas(rec.hanzi or 0),
        format_clock(rec.typing_ms or 0))
    local fix_rate = nil
    if (rec.hanzi or 0) > 0 then fix_rate = (rec.fixchars or 0) / rec.hanzi * 100 end
    lines[#lines + 1] = string.format("改字 %s 次，改掉 %s 字，改字率 %s",
        with_commas(rec.fix or 0), with_commas(rec.fixchars or 0),
        fix_rate and string.format("%.1f%%", fix_rate) or "--")
    lines[#lines + 1] = string.format("均速 %s 字/分，峰速 %s 字/分",
        cpm and string.format("%.0f", cpm) or "--",
        peak > 0 and string.format("%.0f", peak) or "--")
    lines[#lines + 1] = string.format("键 %s，有效键 %s，有效率 %.0f%%（退格 %s · 取消 %s）",
        with_commas(rec.keys or 0), with_commas(valid), accuracy,
        with_commas(rec.erase_keys or 0), with_commas(rec.cancel_keys or 0))
    lines[#lines + 1] = string.format("击键 %s，码长 %s，净码长 %s",
        keys_per_sec and string.format("%.2f", keys_per_sec) or "--",
        code_len and string.format("%.2f", code_len) or "--",
        theory_code_len and string.format("%.2f", theory_code_len) or "--")
    lines[#lines + 1] = string.format("平均每次字数 %s（累计），多字上屏占比 %s",
        avg_word and string.format("%.2f", avg_word) or "--",
        multi_ratio and string.format("%.0f%%（%d 次）", multi_ratio, word_total) or "--")
    lines[#lines + 1] = "──────────────"
    local wl_prefix = word_total > 0 and string.format("上屏字数分布（%d 次）：", word_total) or "上屏字数分布："
    local cl_prefix = code_total > 0 and string.format("输入码长分布（%d 次）：", code_total) or "输入码长分布："
    lines[#lines + 1] = wl_prefix .. distribution_text(rec.wl, WORD_LABELS, 5)
    lines[#lines + 1] = cl_prefix .. distribution_text(rec.cl, CODE_LABELS, 10)
    if word_total > 0 and (rec.commits or 0) > word_total then
        lines[#lines + 1] = string.format("注：分布与多字上屏占比仅含已记录的 %d 次上屏（累计上屏 %d 次）",
            word_total, rec.commits or 0)
    end
end

local function append_char_tree(lines, map)
    local arr = sorted_entries(map)
    if #arr == 0 then
        lines[#lines + 1] = "└暂无"
        return
    end
    for i, e in ipairs(arr) do
        lines[#lines + 1] = (i == #arr and "└" or "├") .. e.ch .. " " .. compact_number(e.n)
    end
end

local function aggregate_range(start_serial, end_serial)
    local rec = new_record()
    local merged_common, merged_wrong = {}, {}
    for date, day in pairs(days) do
        local z = date_to_serial(date)
        if z and z >= start_serial and z <= end_serial then
            for _, f in ipairs(REC_FIELDS) do rec[f] = rec[f] + (day.rec[f] or 0) end
            for i = 1, 5 do rec.wl[i] = rec.wl[i] + day.rec.wl[i] end
            for i = 1, 10 do rec.cl[i] = rec.cl[i] + day.rec.cl[i] end
            if day.rec.peak_cpm > rec.peak_cpm then rec.peak_cpm = day.rec.peak_cpm end
            for ch, n in pairs(day.common) do merged_common[ch] = (merged_common[ch] or 0) + n end
            for ch, n in pairs(day.wrong) do merged_wrong[ch] = (merged_wrong[ch] or 0) + n end
        end
    end
    return rec, merged_common, merged_wrong
end

local function build_scoped_report(scope, current_layout)
    local lines = {}
    local function sep() lines[#lines + 1] = "──────────────" end
    if scope == "today" or scope == "week" then
        local today = local_date()
        if not today then
            lines[#lines + 1] = "Nova 星语 · " .. (scope == "today" and "日报" or "周报")
            local cl = current_layout_line(current_layout)
            if cl then lines[#lines + 1] = cl end
            sep()
            lines[#lines + 1] = "未检测到日期接口，无法生成" .. (scope == "today" and "日报" or "周报") .. "。"
            lines[#lines + 1] = "请先应用 local-calendar 补丁（见 README）。"
            return table.concat(lines, "\n")
        end
        if scope == "today" then
            local day = days[today]
            local rec = day and day.rec or new_record()
            lines[#lines + 1] = "Nova 星语 · 日报（" .. today .. "）"
            local cl = current_layout_line(current_layout)
            if cl then lines[#lines + 1] = cl end
            sep()
            append_metrics(lines, rec, record_peak(rec))
            sep()
            lines[#lines + 1] = "常用字"
            append_char_tree(lines, day and day.common or {})
            sep()
            lines[#lines + 1] = "常错字"
            append_char_tree(lines, day and day.wrong or {})
            return table.concat(lines, "\n")
        end
        local today_serial = date_to_serial(today)
        local wday0 = (today_serial + 4) % 7
        local start_serial = today_serial - ((wday0 + 6) % 7)
        local start_date = serial_to_date(start_serial)
        local rec, c, w = aggregate_range(start_serial, today_serial)
        lines[#lines + 1] = "Nova 星语 · 周报（" .. start_date .. " ~ " .. today .. "）"
        local cl = current_layout_line(current_layout)
        if cl then lines[#lines + 1] = cl end
        sep()
        append_metrics(lines, rec, record_peak(rec))
        sep()
        lines[#lines + 1] = "常用字"
        append_char_tree(lines, c)
        sep()
        lines[#lines + 1] = "常错字"
        append_char_tree(lines, w)
        return table.concat(lines, "\n")
    end

    lines[#lines + 1] = "Nova 星语 · 输入统计（累计）"
    local cl = current_layout_line(current_layout)
    if cl then lines[#lines + 1] = cl end
    sep()
    append_metrics(lines, stats, current_peak_cpm())
    sep()
    lines[#lines + 1] = "常用字"
    append_char_tree(lines, common)
    sep()
    lines[#lines + 1] = "常错字"
    append_char_tree(lines, wrong)
    sep()
    local scheme_commits, scheme_chars = 0, 0
    for _, rec in pairs(layouts) do
        scheme_commits = scheme_commits + (rec.commits or 0)
        scheme_chars = scheme_chars + (rec.chars or 0)
    end
    local scheme_cov = (stats.commits or 0) > 0 and math.floor(scheme_commits / stats.commits * 100 + 0.5) or 0
    lines[#lines + 1] = string.format("输入方案（累计，自 1.7.0 起；覆盖 %d%% 上屏：%s/%s 次 · %s/%s 字）",
        scheme_cov, with_commas(scheme_commits), with_commas(stats.commits or 0),
        with_commas(scheme_chars), with_commas(stats.chars or 0))
    local lids = {}
    for id, rec in pairs(layouts) do
        if (rec.chars or 0) > 0 or (rec.commits or 0) > 0 then lids[#lids + 1] = id end
    end
    table.sort(lids, function(a, b)
        local ca, cb = layouts[a].chars or 0, layouts[b].chars or 0
        if ca ~= cb then return ca > cb end
        return a < b
    end)
    if #lids == 0 then
        lines[#lines + 1] = "└暂无（更新后开始记录）"
    else
        for i, id in ipairs(lids) do
            local rec = layouts[id]
            local cpm = per_min(rec.chars, rec.typing_ms)
            local prefix = (i == #lids) and "└" or "├"
            lines[#lines + 1] = string.format("%s%s：%s 字，%s 次，用时 %s，均速 %s",
                prefix, layout_display_name(id), with_commas(rec.chars), with_commas(rec.commits),
                format_clock(rec.typing_ms), cpm and string.format("%.0f", cpm) or "--")
        end
    end
    return table.concat(lines, "\n")
end

local function layout_id_of(ctx)
    if type(nova.layout) ~= "function" then return "unknown" end
    local ok, info = pcall(nova.layout, ctx)
    if ok and type(info) == "table" and type(info.id) == "string" and info.id ~= "" then
        return info.id
    end
    return "unknown"
end

local function build_export(scope_override)
    local fmt = get_setting("export_format", "tree")
    if fmt == "csv" then return build_export_csv() end
    if fmt == "report" then return build_export_report() end
    if fmt == "markdown" then return build_export_markdown() end
    local scope = scope_override or get_setting("report_scope", "total")
    if scope ~= "today" and scope ~= "week" then scope = "total" end
    return build_scoped_report(scope)
end

-- ---------- 统计视图（最多 5 条，正好一页） ----------
-- 第 1 条：总览 + 速度；后面：常用字 / 常错字（每行 5 个）
-- 数字键复制对应行；v 导出；c 清空统计；Esc / 空格退出。

local function build_view()
    local n = setting_int("top_n", 8, 3, 10)
    local out = {}
    local function add(text, comment)
        out[#out + 1] = {
            text = text,
            comment = comment or "",
            type = "nova_phrase",
            quality = 1000 - #out,
        }
    end

    local kpm = per_min(stats.keys, stats.typing_ms)
    local cpm = per_min(stats.chars, stats.typing_ms)
    local summary = string.format("共 %s 字 · 上屏 %s 次 · 改字 %s 次",
        with_commas(stats.chars), with_commas(stats.commits), with_commas(stats.fix))
    local comment = string.format("汉字 %s", with_commas(stats.hanzi))
    if kpm and cpm then
        local peak = current_peak_cpm()
        comment = comment .. string.format(" · 均速 %.0f · 峰速 %s 字/分 · 活跃 %s",
            cpm, peak > 0 and string.format("%.0f", peak) or "--", format_duration_short(stats.typing_ms))
    else
        comment = comment .. string.format(" · 击键 %s · 连续打字才计时", with_commas(stats.keys))
    end
    add(summary, comment)

    if setting_bool("track_common", true) then
        local arr = sorted_entries(common)
        if #arr == 0 then
            add("常用字：暂无", "先输入一些汉字再来看看")
        else
            local show = math.min(n, #arr)
            for start = 1, show, COMMON_CHUNK do
                local parts = {}
                local last_i = math.min(start + COMMON_CHUNK - 1, show)
                for i = start, last_i do
                    parts[#parts + 1] = arr[i].ch .. "×" .. with_commas(arr[i].n)
                end
                add("常用字：" .. table.concat(parts, " "),
                    string.format("出现次数 · 第 %d–%d 名", start, last_i))
            end
        end
    end

    if setting_bool("track_wrong", true) then
        local arr = sorted_entries(wrong)
        if #arr == 0 then
            add("常错字：暂无", "首选被改掉时自动记录")
        else
            local show = math.min(n, #arr)
            for start = 1, show, COMMON_CHUNK do
                local parts = {}
                local last_i = math.min(start + COMMON_CHUNK - 1, show)
                for i = start, last_i do
                    parts[#parts + 1] = arr[i].ch .. "×" .. with_commas(arr[i].n)
                end
                add("常错字：" .. table.concat(parts, " "),
                    string.format("首选被改掉的次数 · 第 %d–%d 名", start, last_i))
            end
        end
    end

    -- 操作提示挂在最后一条数据行上，避免把总览那一行撑得过宽
    if #out > 1 then
        local tail = out[#out]
        local hint = "v 复制 d 日报 w 周报 c 清空 Esc 退出"
        if undo_snapshot then hint = hint .. " · z 撤销清空" end
        if tail.comment == "" then
            tail.comment = hint
        else
            tail.comment = tail.comment .. " · " .. hint
        end
    end

    view_lines = out
    return out
end

local function view_export_payload(code, ctx)
    local cur = ctx and layout_id_of(ctx) or nil
    if code == 118 or code == 86 then
        local fmt = get_setting("export_format", "tree")
        if fmt ~= "tree" then return build_export() end
        local scope = get_setting("report_scope", "total")
        if scope ~= "today" and scope ~= "week" then scope = "total" end
        return build_scoped_report(scope, cur)
    end
    if code == 100 or code == 68 then return build_scoped_report("today", cur) end
    if code == 119 or code == 87 then return build_scoped_report("week", cur) end
    return nil
end

return {
    on_translate = function(input)
        ensure_loaded()
        if not is_trigger(input) then return nil end
        view_active = true
        local out = build_view()
        persist()
        return out
    end,

    on_filter = function(cands, ctx)
        ensure_loaded()
        if ctx and is_trigger(ctx.input) then return nil end
        if ctx and type(ctx.input) == "string" and ctx.input ~= "" then
            last.input = ctx.input
            last.top = cands[1] and cands[1].text or nil
        end
        return nil
    end,

    on_commit = function(text, ctx)
        ensure_loaded()
        local input = ctx and ctx.input or ""
        if skip_text ~= nil then
            local expected = skip_text
            skip_text = nil
            if text == expected and (input == "" or is_trigger(input)) then
                return
            end
        end
        if view_active and is_trigger(input) then
            view_active = false
            last = { input = nil, top = nil }
            view_lines = {}
            return
        end
        view_active = false
        view_lines = {}
        if is_trigger(input) then
            last = { input = nil, top = nil }
            return
        end

        undo_snapshot = nil
        local today = local_date()
        local day = today and ensure_day(today) or nil
        local fix_before, fixchars_before = stats.fix, stats.fixchars
        local cdelta = count_commit(text, input, day)
        if setting_bool("track_wrong", true) then
            record_fix(text, input, day)
        end
        current_peak_cpm()
        local d = {
            commits = 1,
            chars = cdelta and cdelta.chars or 0,
            hanzi = cdelta and cdelta.hanzi or 0,
            fix = stats.fix - fix_before,
            fixchars = stats.fixchars - fixchars_before,
            keys = pending.keys,
            erase_keys = pending.erase_keys,
            cancel_keys = pending.cancel_keys,
            typing_ms = pending.typing_ms,
            peak = pending.peak,
            wb = cdelta and cdelta.wb or nil,
            cb = cdelta and cdelta.cb or nil,
        }
        local lid = layout_id_of(ctx)
        local lrec = layouts[lid]
        if not lrec then lrec = new_record(); layouts[lid] = lrec end
        add_record_delta(lrec, d)
        if day then add_record_delta(day.rec, d) end
        pending = { keys = 0, erase_keys = 0, cancel_keys = 0, typing_ms = 0, peak = 0 }
        nova.storage.set("l:" .. lid, record_to_raw(lrec))
        if day then
            nova.storage.set("d:" .. today, record_to_raw(day.rec))
            nova.storage.set("dc:" .. today, encode_char_map(day.common, DAY_COMMON_MAX))
            nova.storage.set("dw:" .. today, encode_char_map(day.wrong, DAY_WRONG_MAX))
            prune_days()
        end
        last = { input = nil, top = nil }
        persist()
    end,

    on_key = function(key, ctx)
        ensure_loaded()
        if not key or (key.release and key:release()) then return nil end
        local input = ctx and ctx.input or ""
        local view_here = view_active and is_trigger(input)
        if view_here then
            local code = key.keycode
            if code == 0xFF1B or code == 0x20 then
                if nova.clear_composition then
                    nova.clear_composition(ctx)
                    view_active = false
                    view_lines = {}
                    break_burst()
                    return true
                end
                return nil
            end
            if type(code) == "number" and (code == 118 or code == 86 or code == 100 or code == 68 or code == 119 or code == 87) then
                -- v 导出（按设置）；d 日报（今日）；w 周报（本周）
                if nova.clear_composition and nova.commit_text then
                    local payload = view_export_payload(code, ctx)
                    if not payload then return nil end
                    view_active = false
                    view_lines = {}
                    break_burst()
                    nova.clear_composition(ctx)
                    if type(nova_copy_text) == "function" then
                        local okc, copied = pcall(nova_copy_text, payload)
                        if okc and copied then return true end
                    end
                    skip_text = payload
                    local ok = nova.commit_text(payload)
                    if not ok then skip_text = nil end
                    return true
                end
                return nil
            end
            if type(code) == "number" and (code == 99 or code == 67) then
                -- c：清空统计（先留一份内存快照；有剪贴板接口时先把累计报告复制过去备份）
                undo_snapshot = nova.storage.all()
                if type(nova_copy_text) == "function" then
                    pcall(nova_copy_text, build_scoped_report("total", layout_id_of(ctx)))
                end
                reset_stats()
                view_active = false
                view_lines = {}
                break_burst()
                if nova.clear_composition then nova.clear_composition(ctx) end
                return true
            end
            if type(code) == "number" and (code == 122 or code == 90) then
                -- z：撤销上一次清空（本次输入法运行期间有效）
                if undo_snapshot and nova.clear_composition then
                    for k, v in pairs(undo_snapshot) do nova.storage.set(k, v) end
                    loaded = false
                    ensure_loaded()
                    undo_snapshot = nil
                    view_active = false
                    view_lines = {}
                    break_burst()
                    nova.clear_composition(ctx)
                    return true
                end
                return true
            end
            if type(code) == "number" and code >= 49 and code <= 57 then
                local line = view_lines[code - 48]
                if not line then return true end -- 没有这一条，吞掉数字
                local copied = line.text
                view_active = false
                view_lines = {}
                break_burst()
                if nova.clear_composition then nova.clear_composition(ctx) end
                if type(nova_copy_text) == "function" then
                    local okc, ok = pcall(nova_copy_text, copied)
                    if okc and ok then return true end
                end
                if nova.commit_text then
                    skip_text = copied
                    local ok = nova.commit_text(copied)
                    if not ok then skip_text = nil end
                end
                return true
            end
            return nil
        end
        if (key.ctrl and key:ctrl()) or (key.alt and key:alt())
            or (key.super and key:super()) then
            return nil
        end
        local code = key.keycode
        if type(code) == "number" and (code == 0xFF08 or code == 0xFFFF) then
            -- 退格 / Delete：只有正在组字时才算一次有效纠错
            if input ~= "" then
                record_keystroke()
                stats.erase_keys = stats.erase_keys + 1
                pending.erase_keys = pending.erase_keys + 1
            end
            return nil
        end
        if type(code) == "number" and code == 0xFF1B then
            -- Esc 取消正在组字的输入：记录一次取消
            if input ~= "" then
                record_keystroke()
                stats.cancel_keys = stats.cancel_keys + 1
                pending.cancel_keys = pending.cancel_keys + 1
            end
            return nil
        end
        -- 正在敲触发码的按键不计入击键统计
        local is_trigger_key = is_trigger_keypress(input, code)
        if type(code) == "number" and code >= 32 and code <= 126 and not is_trigger_key then
            record_keystroke()
        end
        return nil
    end,
}