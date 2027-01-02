-- emoji-suggest -- 树感知语义 Emoji 联想插件（Nova Plugin API v2）
--
-- 设计要点：
--   1. 7,100+ 词表按 UTF-8 字节序预排序存储在 emoji_dict.tsv 中，
--      运行时通过字节二分查找 O(log N) 检索（约 10 次比较，< 0.05 ms），
--      不建大 Lua 表，远离 50,000 指令熔断与 8 MiB 内存上限。
--   2. 严格遵守 Nova 插件红线：含辅助码、typo/aux 块、英文/短语首选或形码模式下立即退出；
--      绝不篡改 cands[1]；绝不抢占或顺延前序已有改错块的编号。
--   3. 仅在覆盖至输入末尾（to == #input）的块上注入 Emoji，并在 on_key 中通过
--      nova.clear_composition + nova.commit_text 直接上屏「前缀 + Emoji」，
--      彻底绕过 nova_pins 纯汉字不变量与词库学习，不污染用户词库。

local MAX_CACHE = 256
local SEMICOLON = 0x3b
local MISS = {}

local dict_blob = nil
local dict_loaded = false
local cache = {}
local cache_size = 0
local semi_layout_cache = {}
local last_injected = nil

local function ensure_dict()
    if dict_loaded then return dict_blob end
    dict_loaded = true
    local data = nova.read_file("emoji_dict.tsv")
    if type(data) == "string" and #data > 0 then
        dict_blob = data
    else
        dict_blob = ""
    end
    return dict_blob
end

local function parse_emojis(rhs)
    local out = {}
    -- 按 ASCII 空白拆分，避免 UTF-8 locale 下 %S 截断含 0xA0 续字节的 Emoji（如 📠）
    for tok in rhs:gmatch("[^ \t\r\n]+") do
        if tok ~= "" then
            out[#out + 1] = tok
        end
    end
    return #out > 0 and out or nil
end

local function cache_put(word, val)
    if cache_size >= MAX_CACHE then
        cache = {}
        cache_size = 0
    end
    cache[word] = val == nil and MISS or val
    cache_size = cache_size + 1
    return val
end

local function scan_range(blob, lo, hi, word)
    local pos = lo
    local n = #blob
    if hi > n then hi = n end
    while pos <= hi do
        local nl = blob:find("\n", pos, true)
        local line_end = nl and (nl - 1) or n
        local tab = blob:find("\t", pos, true)
        if tab and tab <= line_end then
            local k = blob:sub(pos, tab - 1)
            if k == word then
                return parse_emojis(blob:sub(tab + 1, line_end))
            elseif k > word then
                return nil
            end
        end
        if not nl then break end
        pos = nl + 1
    end
    return nil
end

local function lookup_emojis(word)
    if type(word) ~= "string" or word == "" then return nil end
    local cached = cache[word]
    if cached ~= nil then
        if cached == MISS then return nil end
        return cached
    end
    local blob = ensure_dict()
    local n = #blob
    if n == 0 then return nil end

    -- 不变量：若 word 存在，其行首必位于 [lo, hi] 内，且 lo 始终是合法行首。
    local lo, hi = 1, n
    while hi - lo > 512 do
        local mid = math.floor((lo + hi) / 2)
        local nl = blob:find("\n", mid, true)
        if not nl or nl >= hi then break end
        local line_start = nl + 1
        local next_nl = blob:find("\n", line_start, true)
        local line_end = next_nl and (next_nl - 1) or n
        local tab = blob:find("\t", line_start, true)
        if not tab or tab > line_end then break end
        local k = blob:sub(line_start, tab - 1)
        if k == word then
            return cache_put(word, parse_emojis(blob:sub(tab + 1, line_end)))
        elseif k < word then
            if not next_nl then return cache_put(word, nil) end
            lo = next_nl + 1
        else
            hi = nl - 1
        end
    end
    return cache_put(word, scan_range(blob, lo, hi, word))
end

local function layout_uses_semicolon(layout_id)
    if not layout_id or layout_id == "zrm" or layout_id == "quanpin" or layout_id == "table" then
        return false
    end
    local cached = semi_layout_cache[layout_id]
    if cached ~= nil then return cached end
    local keys = nova.sp_keys(layout_id)
    local uses = false
    if type(keys) == "table" then
        for pair in pairs(keys) do
            if type(pair) == "string" and pair:find(";", 1, true) then
                uses = true
                break
            end
        end
    end
    semi_layout_cache[layout_id] = uses
    return uses
end

local function get_max_alts()
    local v = tonumber(nova.get_setting("max_alts", 2)) or 2
    v = math.floor(v)
    if v < 1 then return 1 end
    if v > 4 then return 4 end
    return v
end

local function page_number(flags)
    if type(flags) ~= "string" then return 1 end
    local p = flags:match("p(%d+)/")
    return tonumber(p) or 1
end

local function find_choice(blocks, focus_idx, label)
    if focus_idx then
        local b = blocks[focus_idx]
        return b, b and b.alts and b.alts[label] or nil
    end
    local count = 0
    for _, b in ipairs(blocks) do
        if b.overview and b.alts then
            if label <= count + #b.alts then
                return b, b.alts[label - count]
            end
            count = count + #b.alts
        end
    end
    return nil, nil
end

local function build_list_with_emojis(cands, emojis, max_n, input_len)
    local first = cands[1]
    if not first then return nil end
    local out = { first }
    local start_pos = first.start or first._start or 0
    local end_pos = first._end or input_len
    local picked = {}
    local picked_set = {}
    for i = 1, math.min(#emojis, max_n) do
        local e = emojis[i]
        if e ~= first.text and not picked_set[e] then
            picked_set[e] = true
            picked[#picked + 1] = e
        end
    end
    if #picked == 0 then return nil end

    local emitted = false
    local function emit_picked()
        if emitted then return end
        emitted = true
        for _, e in ipairs(picked) do
            out[#out + 1] = {
                text = e,
                comment = "",
                type = "nova_emoji",
                start = start_pos,
                _end = end_pos,
            }
        end
    end

    for i = 2, #cands do
        local c = cands[i]
        if not emitted and c.type ~= "english" and c.type ~= "nova_pair" then
            emit_picked()
        end
        if not picked_set[c.text] then
            out[#out + 1] = c
        end
    end
    emit_picked()
    return out
end

local function record_injected(input_str, block_idx, from_pos, to_pos, alts)
    local set = {}
    for _, a in ipairs(alts) do
        set[from_pos .. ":" .. to_pos .. ":" .. a.text] = true
    end
    last_injected = {
        input = input_str,
        block_idx = block_idx,
        set = set,
    }
end

return {
    on_filter = function(cands, ctx)
        last_injected = nil
        if ctx:get_option("ascii_mode") then return nil end

        local info = nova.layout(ctx)
        if not info or info.is_table or info.input == "" then return nil end
        -- 红线 1：含辅助码或反引号时立刻退出
        if info.input:gsub("V", ""):find("%u") or info.input:find("`", 1, true) then
            return nil
        end

        if cands[1] then
            local t = cands[1].type
            if t == "nova_phrase" or t == "english" or t == "date" then
                return nil
            end
        end

        local blocks = nova.tree.blocks(ctx)
        local n_blocks = #blocks
        if n_blocks == 0 then return nil end

        local focus_idx = nil
        local any_pinned = false
        local words = {}
        for i = 1, n_blocks do
            local b = blocks[i]
            if b.aux or b.typo then return nil end
            if b.focused then focus_idx = i end
            if b.pinned then any_pinned = true end
            words[i] = b.text or ""
        end

        local input_len = #info.input
        local last = blocks[n_blocks]
        local full_cover = (last.to == input_len)
        if full_cover and cands[1] and cands[1]._end and cands[1]._end ~= input_len then
            full_cover = false
        end
        if not full_cover then return nil end

        -- 旧宿主没有候选列 API，沿用原来的 9 个编号。
        local page_size = nova.candidates and nova.candidates.page_size
            and nova.candidates.page_size(ctx) or 9
        local max_alts = get_max_alts()
        local allow_overview = nova.get_setting("overview", true) ~= false
        local allow_focus = nova.get_setting("focus", true) ~= false
        local allow_list = nova.get_setting("list_candidates", true) ~= false

        local whole_emojis = nil

        if focus_idx then
            -- 仅在聚焦末尾块且位于第 1 页、非已选块时注入（保证覆盖到输入末尾，选后可干净直上屏）
            local fb = blocks[focus_idx]
            if allow_focus and focus_idx == n_blocks and not fb.pinned and page_number(fb.flags) <= 1 then
                local emojis = lookup_emojis(fb.text)
                if emojis then
                    local existing = fb.alts and #fb.alts or 0
                    local room = math.min(max_alts, page_size - existing)
                    if room > 0 then
                        local to_add = {}
                        for i = 1, math.min(#emojis, room) do
                            if emojis[i] ~= fb.text then
                                to_add[#to_add + 1] = { text = emojis[i], from = fb.from, to = fb.to }
                            end
                        end
                        if #to_add > 0 and nova.tree.add_alts(ctx, focus_idx, to_add, {
                            max_alts = existing + #to_add,
                            open_overview = false,
                        }) then
                            record_injected(info.input, focus_idx, fb.from, fb.to, to_add)
                        end
                    end
                end
            end
            return nil
        end

        -- 无焦点概览分支
        if not any_pinned then
            local whole = table.concat(words)
            whole_emojis = lookup_emojis(whole)

            if allow_overview then
                local match_emojis = whole_emojis
                local match_word = whole
                local alt_from = (n_blocks > 1) and 0 or last.from
                local alt_to = input_len

                -- 若整串未命中，但多块长句末尾词块已展开概览（如配合 last-word-alts）且为 >=2 字词，联想末词表情
                if not match_emojis and n_blocks > 1 and last.overview and (utf8.len(last.text) or 0) >= 2 then
                    local tail_emojis = lookup_emojis(last.text)
                    if tail_emojis then
                        match_emojis = tail_emojis
                        match_word = last.text
                        alt_from = last.from
                        alt_to = last.to
                    end
                end

                if match_emojis then
                    local used_other = 0
                    for i = 1, n_blocks - 1 do
                        if blocks[i].overview and blocks[i].alts then
                            used_other = used_other + #blocks[i].alts
                        end
                    end
                    local existing_last = last.alts and #last.alts or 0
                    local avail = page_size - used_other - existing_last
                    local room = math.min(max_alts, avail)
                    if room > 0 then
                        local to_add = {}
                        for i = 1, math.min(#match_emojis, room) do
                            if match_emojis[i] ~= match_word then
                                to_add[#to_add + 1] = {
                                    text = match_emojis[i],
                                    from = alt_from,
                                    to = alt_to,
                                }
                            end
                        end
                        if #to_add > 0 and nova.tree.add_alts(ctx, n_blocks, to_add, {
                            max_alts = existing_last + #to_add,
                            open_overview = true,
                        }) then
                            record_injected(info.input, n_blocks, alt_from, alt_to, to_add)
                        end
                    end
                end
            end
        end

        if allow_list and whole_emojis and cands[1] then
            return build_list_with_emojis(cands, whole_emojis, max_alts, input_len)
        end
        return nil
    end,

    on_key = function(key, ctx)
        if not last_injected then return nil end
        if nova.get_setting("commit_on_select", true) == false then return nil end
        if (key.release and key:release()) or (key.ctrl and key:ctrl())
            or (key.alt and key:alt()) or (key.shift and key:shift())
            or (key.super and key:super()) then
            return nil
        end

        local code = key.keycode
        local label = nil
        if code >= 0x31 and code <= 0x39 then
            label = code - 0x30
        elseif code == SEMICOLON then
            label = 1
        else
            return nil
        end

        if not ctx:is_composing() or ctx:get_option("ascii_mode") then return nil end
        local input_str = ctx.input or ""
        if input_str == "" or input_str ~= last_injected.input then return nil end

        local info = nova.layout(ctx)
        if not info or info.is_table then return nil end
        if code == SEMICOLON and layout_uses_semicolon(info.id) then return nil end
        if info.input:gsub("V", ""):find("%u") or info.input:find("`", 1, true) then
            return nil
        end

        local blocks = nova.tree.blocks(ctx)
        if #blocks == 0 then return nil end
        local focus_idx = nil
        for i, b in ipairs(blocks) do
            if b.aux or b.typo then return nil end
            if b.focused then focus_idx = i end
        end

        local chosen, alt = find_choice(blocks, focus_idx, label)
        if not (chosen and alt and alt.text and not alt.code) then return nil end

        local from_pos = alt.from or chosen.from
        local to_pos = alt.to or chosen.to
        if not from_pos or not to_pos or to_pos ~= #input_str or to_pos <= from_pos then
            return nil
        end
        if not last_injected.set[from_pos .. ":" .. to_pos .. ":" .. alt.text] then
            return nil
        end

        -- 拼出连续覆盖 [0, from_pos) 的前缀文字
        local covered = 0
        local parts = {}
        for _, b in ipairs(blocks) do
            if b.to <= from_pos then
                if b.from ~= covered then return nil end
                covered = b.to
                parts[#parts + 1] = b.text or ""
            elseif b.from < from_pos then
                return nil
            end
        end
        if covered ~= from_pos then return nil end

        local commit_str = table.concat(parts) .. alt.text
        last_injected = nil
        -- 先上屏再清空：标点暂存开着时，commit_text 会连同暂存前文一起上屏；先 clear 会把暂存前文清掉。
        if nova.commit_text(commit_str) then
            nova.clear_composition(ctx)
            return true
        end
        return nil
    end,

    on_commit = function()
        last_injected = nil
    end,
}
