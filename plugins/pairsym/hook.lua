-- pairsym 0.9.7.1.4（隔离候选：0.9.7.1.3 方案C/focused末块变体/commit_on_select/close_commit/injection_scope + 官方 0.9.6.15 维护修复）：反斜杠 leader、偷懒/显式范围与嵌套树内备选；
-- 新增 1.0.6.3+ layout.covered_to/pending 安全降级（旧版回退）、
-- commit_on_select（仅本插件注入的整段符号备选，先 commit_text 后 clear_composition）、
-- close_commit（默认关闭，显式裸 \ 有效闭合直出）。Option 与 / 完全交还原生通道。
--
-- 边界：默认不拦截 Space/Enter；不改 ctx.input；数字仅在选中本插件注入的
-- 非纯汉字备选时显式提交，其余数字全部放还原生。学词字数==音节数约束下，
-- 符号文本本就不会被 learn_words 记录；此路径避免 selected alt 走原生固定段
-- 与 replaced 原学词误标退回。
--
-- `\X` 先尝试包裹当前末块，同时登记潜在显式起点；裸 `\` 由短暂 leader
-- 立即预演裸闭合候选；下一映射键改为新命令，其他键确认闭合后交还原生路径。

local KEY_BACKSLASH = 0x5c
local KEY_ESCAPE = 0xff1b
local KEY_BACKSPACE = 0xff08
local MAX_ITEMS = 16
local REFRESH_IDLE_MS = 50

local SYMBOLS = {
    [0x73] = { left = "“", right = "”", layer = "writing", name = "中文双引号" }, -- s
    [0x64] = { left = "‘", right = "’", layer = "writing", name = "中文单引号" }, -- d
    [0x6a] = { left = "<", right = ">", layer = "writing", name = "ASCII尖括号" }, -- j
    [0x6b] = { left = "《", right = "》", layer = "writing", name = "书名号外层" }, -- k
    [0x6c] = { left = "〈", right = "〉", layer = "writing", name = "书名号内层" }, -- l
    [0x71] = { left = "(", right = ")", layer = "writing", name = "半角圆括号" }, -- q
    [0x77] = { left = "（", right = "）", layer = "writing", name = "中文圆括号" }, -- w
    [0x65] = { left = "〔", right = "〕", layer = "writing", name = "六角括号" }, -- e
    [0x62] = { left = "【", right = "】", layer = "writing", name = "方头括号" }, -- b
    [0x61] = { left = "**", right = "**", layer = "markdown", name = "Markdown粗体" }, -- a
    [0x74] = { left = "~~", right = "~~", layer = "markdown", name = "Markdown删除线" }, -- t
    [0x76] = { left = "［", right = "］", layer = "writing", setting = "opt_v", name = "中文方括号" }, -- v
    [0x67] = { left = "「", right = "」", layer = "writing", setting = "opt_g", name = "直角单引号" }, -- g
    [0x68] = { left = "『", right = "』", layer = "writing", setting = "opt_h", name = "直角双引号" }, -- h
    [0x3b] = { left = "\"", right = "\"", layer = "writing", setting = "opt_ascii_double", name = "ASCII直双引号" }, -- ;
    [0x27] = { left = "'", right = "'", layer = "writing", setting = "opt_ascii_single", name = "ASCII直单引号" }, -- '
}

-- entries 只装尚未解决的命令；ranges 装已产生左右符号的范围。
-- entry.id 与最终 range.id 相同，parent_id 表达范围树，避免同跨度闭合顺序歧义。
local entries = {}
local ranges = {}
local history = {}
local next_id = 0
local leader_pending = false
local snapshot = { input = nil, info = nil, blocks = {} }
local stale_focus_refresh_requested = false
local stale_focus_refresh_input = nil
-- 当前输入代次里本插件成功挂上的整段备选签名 "0:<to>:<text>"。
local injected = { input = nil, set = {} }
local injection_focus_mode = false
local injection_focus_key = ""

local function reset_injected()
    injected = { input = nil, set = {}, scope = nil }
end

-- 当前插件范围/条目状态签名：input 未变但范围变化（如换符号、闭合、Esc）时，
-- injected 必须失效，避免旧整段备选签名串用。仅影响本插件注入识别，不改宿主状态。
local function injection_scope()
    local parts = { leader_pending and "L" or "N", injection_focus_mode and ("F" .. injection_focus_key) or "U" }
    for _, r in ipairs(ranges) do
        parts[#parts + 1] = table.concat({
            "r", tostring(r.id), tostring(r.start_code), tostring(r.end_code),
            tostring(r.left or ""), tostring(r.right or ""),
        }, ":")
    end
    for _, e in ipairs(entries) do
        parts[#parts + 1] = table.concat({
            "e", tostring(e.id), tostring(e.anchor), tostring(e.lazy_id or ""),
            tostring(e.symbol and e.symbol.left or ""),
            tostring(e.symbol and e.symbol.right or ""),
        }, ":")
    end
    return table.concat(parts, "|")
end

local function sync_injected_scope(input, scope)
    if injected.input ~= input or injected.scope ~= scope then
        injected = { input = input, set = {}, scope = scope }
    end
end

local function clone(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = clone(v) end
    return out
end

local function save_history(position, input)
    history[#history + 1] = {
        entries = clone(entries), ranges = clone(ranges), next_id = next_id,
        pos = position, input = input,
    }
    if #history > 24 then table.remove(history, 1) end
end

local function clear_plugin_state()
    entries = {}
    ranges = {}
    history = {}
    leader_pending = false
    stale_focus_refresh_requested = false
    stale_focus_refresh_input = nil
    reset_injected()
end

local function reset_all()
    clear_plugin_state()
    snapshot = { input = nil, info = nil, blocks = {} }
end

local function undo_plugin_action(position, input)
    -- 组合键相当于位于 pos 的虚拟字符；后面还有普通输入时必须交还 Nova。
    -- 文本指纹防止删改后凑巧回到同一长度时恢复旧范围。
    local last = history[#history]
    if not last or last.pos ~= position or last.input ~= input then return false end
    if snapshot.input ~= input then return false end
    history[#history] = nil
    entries = clone(last.entries)
    ranges = clone(last.ranges)
    next_id = last.next_id
    return true
end

local function request_refresh(ctx, delay)
    -- 返回宿主是否真正接受本次 idle 请求；宿主幂等门拒绝时调用方不得当作已请求。
    local ok, accepted = pcall(function() return nova.request_idle(ctx, delay or REFRESH_IDLE_MS) end)
    return ok and accepted == true
end

local function ascii_mode(ctx)
    local ok, value = pcall(function()
        return ctx and ctx.get_option and ctx:get_option("ascii_mode") or false
    end)
    return ok and value or false
end

local function safe_layout(ctx)
    local ok, value = pcall(function() return nova.layout(ctx) end)
    return ok and value or nil
end

-- 宿主 nova_hooks.lua 把 nova_cursor（非空=有焦点）和其字节偏移暴露为
-- layout.focused / layout.cursor（缺省 #input）；只有无焦点且光标在末尾时，
-- Backspace 才按输入末尾的位置模型处理，否则交还宿主原生删字。
local function caret_at_tail(ctx, input_len)
    local info = safe_layout(ctx)
    if type(info) ~= "table" then return true end
    if info.focused then return false end
    local cursor = tonumber(info.cursor)
    if cursor ~= nil and cursor ~= input_len then return false end
    return true
end

local function safe_blocks(ctx)
    local ok, value = pcall(function() return nova.tree.blocks(ctx) end)
    if ok and type(value) == "table" then return value end
    return {}
end

local function has_stale_block_focus(info, blocks)
    if type(info) ~= "table" or info.is_table or info.focused then return false end
    local input = info.input or ""
    if input:gsub("V", ""):find("%u") then return false end
    if input:find("`", 1, true) then return false end
    local found = false
    for _, block in ipairs(blocks or {}) do
        if block.aux or block.typo then return false end
        if block.focused then found = true end
    end
    return found
end

local function tree_covered_to(blocks)
    local covered = 0
    for _, block in ipairs(blocks or {}) do
        local from, to = tonumber(block.from), tonumber(block.to)
        if not from or not to or from ~= covered or to <= covered then break end
        covered = to
    end
    return covered
end

-- 输入非空时，词块树必须从 0 连续覆盖到 #input；1.0.6.3+ 优先用
-- layout.covered_to，旧宿主没有该字段时按同一语义从 blocks 计算。
local function coverage_blocked(info, blocks)
    local input = (type(info) == "table" and info.input) or ""
    if input == "" then return false end
    local covered
    if type(info.covered_to) == "number" then
        covered = info.covered_to
    else
        covered = tree_covered_to(blocks)
    end
    return covered < #input
end

local function blocked(info, blocks)
    if type(info) ~= "table" then return true end
    if info.is_table or info.focused then return true end
    if info.pending == true then return true end
    local input = info.input or ""
    if input:gsub("V", ""):find("%u") then return true end
    if input:find("`", 1, true) then return true end
    if coverage_blocked(info, blocks) then return true end
    for _, block in ipairs(blocks or {}) do
        if block.aux or block.typo or block.focused then return true end
    end
    return false
end

-- focused 严格放行条件（0.9.7.1.1）：仅在唯一 focused 块、完整连续树覆盖到
-- #input、非 pending/table、无大写/反引号、无 aux/typo 时，允许 on_filter 把
-- 整段备选重新挂到该 focused 块；快照新鲜度由本次 on_filter 的 input/blocks 保证。
local function focus_ok(info, blocks)
    if type(info) ~= "table" or type(blocks) ~= "table" then return false end
    if info.focused ~= true or info.is_table or info.pending == true then return false end
    local input = info.input or ""
    if input == "" then return false end
    if input:gsub("V", ""):find("%u") then return false end
    if input:find("`", 1, true) then return false end
    if coverage_blocked(info, blocks) then return false end
    local focused = nil
    for _, block in ipairs(blocks) do
        if block.aux or block.typo then return false end
        if block.focused then
            if focused then return false end
            focused = block
        end
    end
    if not focused then return false end
    if tree_covered_to(blocks) ~= #input then return false end
    return true, focused
end

local function pending_or_uncovered(info, blocks)
    if type(info) ~= "table" then return false end
    if info.pending == true then return true end
    return coverage_blocked(info, blocks)
end

local function enabled_symbol(code)
    local symbol = SYMBOLS[code]
    if not symbol then return nil end
    if symbol.layer == "writing" and not nova.get_setting("writing_enabled", true) then return nil end
    if symbol.layer == "markdown" and not nova.get_setting("markdown_enabled", false) then return nil end
    if symbol.setting and not nova.get_setting(symbol.setting, false) then return nil end
    return symbol
end

local function find_range(id)
    if not id then return nil end
    for _, r in ipairs(ranges) do
        if r.id == id then return r end
    end
    return nil
end

local function find_entry(id)
    for _, e in ipairs(entries) do
        if e.id == id then return e end
    end
    return nil
end

local function remove_entry_at(i)
    table.remove(entries, i)
end

local function range_crosses(start_code, end_code, ignore_id)
    for _, r in ipairs(ranges) do
        if r.id ~= ignore_id and start_code < r.end_code and end_code > r.start_code then
            local disjoint = end_code <= r.start_code or start_code >= r.end_code
            local contains = start_code <= r.start_code and end_code >= r.end_code
            local contained = r.start_code <= start_code and r.end_code >= end_code
            if not (disjoint or contains or contained) then return true end
        end
    end
    return false
end

local function node_depth(id, seen)
    local node = find_range(id) or find_entry(id)
    if not node or not node.parent_id then return 0 end
    seen = seen or {}
    if seen[id] then return 0 end
    seen[id] = true
    return 1 + node_depth(node.parent_id, seen)
end

-- 末尾单元 = 最后一个以输入末尾为终点的词块，以及所有在同点闭合、包含它的范围。
local function trailing_unit(blocks, input_len)
    local last = nil
    for _, b in ipairs(blocks or {}) do
        local from, to = tonumber(b.from), tonumber(b.to)
        if from and to and to == input_len and from < to then last = b end
    end
    if not last then return nil end
    local last_from = tonumber(last.from)
    local outer = nil
    for _, r in ipairs(ranges) do
        if r.end_code == input_len and r.start_code <= last_from then
            if not outer or r.start_code < outer.start_code
                or (r.start_code == outer.start_code and node_depth(r.id) > node_depth(outer.id)) then
                outer = r
            end
        end
    end
    return {
        start_code = outer and outer.start_code or last_from,
        end_code = input_len,
        outer = outer,
    }
end

local function active_parent_id()
    for i = #entries, 1, -1 do
        if not entries[i].lazy_id then return entries[i].id end
    end
    return nil
end

local function accept_lazy_at(i)
    local e = entries[i]
    local r = find_range(e.lazy_id)
    if r then r.accepted = true end
    remove_entry_at(i)
end

-- 新符号命令会确定此前的偷懒项；无偷懒的显式外层继续留在栈中。
local function settle_lazy_for_command()
    for i = #entries, 1, -1 do
        if entries[i].lazy_id then accept_lazy_at(i) end
    end
end

local function create_or_update_range(e, start_code, end_code, accepted, outer)
    if start_code >= end_code then return nil end
    if range_crosses(start_code, end_code, e.id) then return nil end
    local r = find_range(e.id)
    if not r then
        r = { id = e.id, parent_id = e.parent_id, order = e.id }
        ranges[#ranges + 1] = r
    end
    r.start_code = start_code
    r.end_code = end_code
    r.left = e.symbol.left
    r.right = e.symbol.right
    r.accepted = accepted and true or false
    e.lazy_id = r.id

    -- 同一末尾单元上的新偷懒范围是新外层；若有显式祖父层则保留该祖父层。
    if outer and outer.id ~= r.id then
        r.parent_id = outer.parent_id
        outer.parent_id = r.id
    end
    return r
end

local function realize_lazy(e, blocks, input_len)
    if e.lazy_id or input_len ~= e.anchor then return end
    local unit = trailing_unit(blocks, input_len)
    if not unit then return end
    create_or_update_range(e, unit.start_code, input_len, false, unit.outer)
end

local function command_symbol(symbol, blocks, input_len, input_text)
    if #entries + #ranges >= MAX_ITEMS then return end
    local unit = trailing_unit(blocks, input_len)
    if unit and unit.outer and unit.outer.right == symbol.right then
        -- A2：完全无操作，不登记锚点、不消耗后续裸反斜杠。
        return
    end

    save_history(input_len, input_text)
    settle_lazy_for_command()
    unit = trailing_unit(blocks, input_len)
    next_id = next_id + 1
    local e = {
        id = next_id,
        symbol = clone(symbol),
        anchor = input_len,
        parent_id = active_parent_id(),
        lazy_id = nil,
    }
    entries[#entries + 1] = e
    if unit then realize_lazy(e, blocks, input_len) end
end

-- 一次裸反斜杠最多实际闭合一个范围；接受偷懒和丢弃空项会继续向外。
local function resolve_close(input_len)
    if #entries == 0 then return false end
    save_history(input_len, snapshot.input)
    local changed = false
    for i = #entries, 1, -1 do
        local e = entries[i]
        if e.lazy_id and input_len == e.anchor then
            accept_lazy_at(i) -- A3：接受后锚点随 entry 作废。
            changed = true
        elseif input_len > e.anchor then
            local r = create_or_update_range(e, e.anchor, input_len, true, nil)
            if not r then
                -- 无法安全构造时保留原状，不静默丢文本；已发生的偷懒接受仍可撤销。
                if not changed then history[#history] = nil end
                return changed
            end
            remove_entry_at(i)
            return true
        else
            -- A1：空显式锚点不生成空对，丢弃后继续向外。
            remove_entry_at(i)
            changed = true
        end
    end
    return changed
end

local function boundary_set(blocks, input_len)
    local out = { [0] = true, [input_len] = true }
    local expected = 0
    for _, b in ipairs(blocks) do
        local from, to = tonumber(b.from), tonumber(b.to)
        if not from or not to or from ~= expected or to <= from then return nil end
        out[from] = true
        out[to] = true
        expected = to
    end
    if expected ~= input_len then return nil end
    return out
end

-- optional last_text_override 仅替换末块正文（按块索引，不做字符串全局替换），
-- 其余块、范围开闭位置与符号对完全沿用同一套坐标构建。
local function build_candidate(blocks, input_len, last_text_override)
    if #blocks == 0 then return nil end
    local boundaries = boundary_set(blocks, input_len)
    if not boundaries then return nil end
    local opens, closes = {}, {}
    local decorated = false

    local function add_open(pos, node)
        if not boundaries[pos] then return false end
        opens[pos] = opens[pos] or {}
        opens[pos][#opens[pos] + 1] = node
        return true
    end
    local function add_close(pos, node)
        if not boundaries[pos] then return false end
        closes[pos] = closes[pos] or {}
        closes[pos][#closes[pos] + 1] = node
        return true
    end

    for _, r in ipairs(ranges) do
        if r.start_code < 0 or r.end_code > input_len or r.start_code >= r.end_code then return nil end
        if range_crosses(r.start_code, r.end_code, r.id) then return nil end
        if not add_open(r.start_code, r) or not add_close(r.end_code, r) then return nil end
        decorated = true
    end
    for _, e in ipairs(entries) do
        if not find_range(e.id) then
            if e.anchor < 0 or e.anchor > input_len then return nil end
            local node = { id = e.id, parent_id = e.parent_id, left = e.symbol.left }
            if not add_open(e.anchor, node) then return nil end
            decorated = true
        end
    end
    if not decorated then return nil end

    for _, list in pairs(opens) do
        table.sort(list, function(a, b)
            local da, db = node_depth(a.id), node_depth(b.id)
            if da ~= db then return da < db end
            return a.id < b.id
        end)
    end
    for _, list in pairs(closes) do
        table.sort(list, function(a, b)
            local da, db = node_depth(a.id), node_depth(b.id)
            if da ~= db then return da > db end
            return a.id > b.id
        end)
    end

    local parts = {}
    local function emit(pos)
        for _, r in ipairs(closes[pos] or {}) do parts[#parts + 1] = r.right end
        for _, r in ipairs(opens[pos] or {}) do parts[#parts + 1] = r.left end
    end
    local plain = {}
    for idx, b in ipairs(blocks) do
        local from = tonumber(b.from)
        emit(from)
        local body = b.text or ""
        if last_text_override ~= nil and idx == #blocks then body = last_text_override end
        parts[#parts + 1] = body
        plain[#plain + 1] = body
    end
    emit(input_len)
    local text = table.concat(parts)
    if text == "" or text == table.concat(plain) then return nil end
    return text
end

local function build_display_candidate(blocks, input_len, last_text_override)
    if not leader_pending then return build_candidate(blocks, input_len, last_text_override) end
    local saved_entries, saved_ranges, saved_history = entries, ranges, history
    entries, ranges, history = clone(entries), clone(ranges), clone(history)
    local ok, text = pcall(function()
        local changed = resolve_close(input_len)
        return changed and build_candidate(blocks, input_len, last_text_override) or nil
    end)
    entries, ranges, history = saved_entries, saved_ranges, saved_history
    if not ok then return nil end
    return text
end

local function add_whole_alt(ctx, block, text, input_len)
    if type(block) ~= "table" or block.index == nil then return false end
    -- 宿主对空树/辅助码/满额/重复备选等普通拒绝路径返回 false 而非抛错，必须一并检查。
    local ok, accepted = pcall(function()
        return nova.tree.add_alts(ctx, block.index, {
            { text = text, from = 0, to = input_len },
        }, { max_alts = 9, open_overview = true })
    end)
    if not (ok and accepted == true) then return false end
    local input = (ctx and ctx.input) or ""
    sync_injected_scope(input, injection_scope())
    injected.set["0:" .. tostring(input_len) .. ":" .. text] = true
    return true
end

-- 仅当目标块为末块、处于直接偷懒末块包裹（单一条目/单一范围且正好覆盖末块），
-- 且没有 leader 预演/显式/嵌套等其它状态时，才允许追加原生候选的包裹版本。
-- focused 路径还需调用方已通过严格 focus_ok，故 focused 非末块不会触发。
local function lazy_tail_wrap(input_len, target, blocks)
    if leader_pending then return nil end
    if type(target) ~= "table" or target ~= blocks[#blocks] then return nil end
    if #entries ~= 1 or #ranges ~= 1 then return nil end
    local e = entries[1]
    if not e.lazy_id then return nil end
    local r = find_range(e.lazy_id)
    if not r or r ~= ranges[1] then return nil end
    local from, to = tonumber(target.from), tonumber(target.to)
    if not from or not to or to ~= input_len then return nil end
    if r.start_code ~= from or r.end_code ~= input_len or r.start_code >= r.end_code then return nil end
    local unit = trailing_unit(blocks, input_len)
    if not unit or unit.start_code ~= from or unit.end_code ~= input_len then return nil end
    return r
end

-- 收集末块原生候选文本（按宿主当前顺序），跳过本插件已注入的整段备选；
-- 只读宿主树中的 alt.text，不猜词、不查主解码、不改输入/LM。
local function native_alt_texts(target, input_len)
    local out = {}
    if type(target) ~= "table" or type(target.alts) ~= "table" then return out end
    for _, alt in ipairs(target.alts) do
        if type(alt) == "table" and type(alt.text) == "string" and alt.text ~= "" then
            local from_pos, to_pos = tonumber(alt.from), tonumber(alt.to)
            local sig = "0:" .. tostring(input_len) .. ":" .. alt.text
            local ours = injected.set[sig] and from_pos == 0 and to_pos == input_len
            if not ours then out[#out + 1] = alt.text end
        end
    end
    return out
end

-- 先 commit_text 上屏，成功后才 clear_composition；与官方 emoji-suggest 同序。
-- commit_text 返回 false/抛错时不清 composition、不改插件状态，由调用方决定回退。
local function commit_and_clear(ctx, text)
    local ok, accepted = pcall(function() return nova.commit_text(text) end)
    if not (ok and accepted == true) then return false end
    pcall(function() return nova.clear_composition(ctx) end)
    reset_all()
    return true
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

-- commit_on_select：只拦截本次输入里由本插件成功注入、且文本/from/to/input 完全匹配的
-- 整段备选；其余数字一律返回 nil 交还原生。commit_text 失败时不清 composition、放行数字。
-- 0.9.7.1.3：仅严格 focused + 单一偷懒末块（与 on_filter 追加变体同一作用域）允许拦截 focused 注入项。
local function try_commit_selected_alt(ctx, code)
    if nova.get_setting("commit_on_select", true) ~= true then return nil end
    if code < 0x31 or code > 0x39 then return nil end
    local input = (ctx and ctx.input) or ""
    if input == "" or injected.input ~= input or next(injected.set) == nil then return nil end
    if injected.scope ~= nil and injected.scope ~= injection_scope() then return nil end
    local info = safe_layout(ctx)
    local blocks = safe_blocks(ctx)
    if type(info) ~= "table" or info.is_table then return nil end
    local focus_idx = nil
    for i, b in ipairs(blocks) do
        if b.focused then focus_idx = i break end
    end
    if info.focused or focus_idx then
        -- 0.9.7.1.3 仅放行严格 focused + 单一偷懒末块：focus_ok 且 focused 块即末块、
        -- 单一条目/单一偷懒范围恰好覆盖该末块；其余 focused 数字照旧交原生。
        local ok_focus, focused_block = focus_ok(info, blocks)
        if not ok_focus or lazy_tail_wrap(#input, focused_block, blocks) == nil then return nil end
        focus_idx = nil
        for i, b in ipairs(blocks) do
            if b == focused_block then focus_idx = i break end
        end
        if not focus_idx then return nil end
    else
        if blocked(info, blocks) then return nil end
    end
    local label = code - 0x30
    local chosen, alt = find_choice(blocks, focus_idx, label)
    if not (chosen and type(alt) == "table" and type(alt.text) == "string"
        and alt.text ~= "" and not alt.code) then return nil end
    local from_pos, to_pos = tonumber(alt.from), tonumber(alt.to)
    if not from_pos or not to_pos or from_pos ~= 0 or to_pos ~= #input or to_pos <= from_pos then return nil end
    local sig = tostring(from_pos) .. ":" .. tostring(to_pos) .. ":" .. alt.text
    if not injected.set[sig] then return nil end
    if commit_and_clear(ctx, alt.text) then return true end
    return nil
end

local function refresh_now(ctx)
    local input = (ctx and ctx.input) or ""
    if input == "" or snapshot.input ~= input or blocked(snapshot.info, snapshot.blocks) then return false end
    local text = build_candidate(snapshot.blocks, #input)
    local target = snapshot.blocks[#snapshot.blocks]
    if not text or not target then return false end
    return add_whole_alt(ctx, target, text, #input)
end

local function fresh_snapshot(input)
    return snapshot.input == input and not blocked(snapshot.info, snapshot.blocks)
end

-- close_commit 只在状态副本上推演：必须确实发生闭合、且推演后不再有未闭合条目，
-- 才生成可直接上屏的完整文本。失败时不改真实 entries/ranges。
local function resolved_close_text(input_len)
    if type(snapshot.blocks) ~= "table" or #snapshot.blocks == 0 then return nil end
    local saved_entries, saved_ranges, saved_history = entries, ranges, history
    entries, ranges, history = clone(entries), clone(ranges), clone(history)
    local ok, text = pcall(function()
        local changed = resolve_close(input_len)
        if not changed or #entries > 0 then return nil end
        return build_candidate(snapshot.blocks, input_len)
    end)
    entries, ranges, history = saved_entries, saved_ranges, saved_history
    if not ok then return nil end
    return text
end

local function try_close_commit(ctx)
    if nova.get_setting("close_commit", false) ~= true then return false end
    local input = (ctx and ctx.input) or ""
    if input == "" or #entries == 0 then return false end
    if not fresh_snapshot(input) then return false end
    local text = resolved_close_text(#input)
    if not text then return false end
    if not commit_and_clear(ctx, text) then return false end
    return true
end

local function preview_close(ctx)
    local input = (ctx and ctx.input) or ""
    if #entries == 0 or snapshot.input ~= input or blocked(snapshot.info, snapshot.blocks) then return false end
    local text = build_display_candidate(snapshot.blocks, #input)
    local target = snapshot.blocks[#snapshot.blocks]
    if not text or not target then return false end
    return add_whole_alt(ctx, target, text, #input)
end

local function begin_leader(ctx)
    leader_pending = true
    preview_close(ctx)
    request_refresh(ctx)
end

local function finish_leader_as_close(ctx)
    leader_pending = false
    local input = (ctx and ctx.input) or ""
    -- 没有鲜活、可显示的树时只取消引导；不得在 blocked 状态暗中推进范围。
    if not fresh_snapshot(input) then
        request_refresh(ctx)
        return
    end
    local changed = resolve_close(#input)
    refresh_now(ctx)
    if changed then request_refresh(ctx) end
end

return {
    on_filter = function(cands, ctx)
        if ascii_mode(ctx) then
            clear_plugin_state()
            snapshot = { input = "", info = nil, blocks = {} }
            return cands
        end
        local input = (ctx and ctx.input) or ""
        local previous_input = snapshot.input
        if input == "" then
            if previous_input and previous_input ~= "" then clear_plugin_state() end
            snapshot = { input = "", info = safe_layout(ctx), blocks = {} }
            return cands
        end

        local info = safe_layout(ctx)
        local blocks = safe_blocks(ctx)
        snapshot = { input = input, info = info, blocks = blocks }
        if has_stale_block_focus(info, blocks) then
            -- 宿主已清掉布局焦点但序列化树块仍带 f：本输入代次至多请求一次
            -- 停顿刷新，让 nova_sentences 按 nova_cursor="" 重建树；期间不挂备选。
            if not stale_focus_refresh_requested or stale_focus_refresh_input ~= input then
                -- 仅当宿主接受请求后才置位；被幂等门拒绝时不锁死同一输入下的重试。
                if request_refresh(ctx) then
                    stale_focus_refresh_requested = true
                    stale_focus_refresh_input = input
                end
            end
            return cands
        end
        stale_focus_refresh_requested = false
        stale_focus_refresh_input = nil
        -- 唯一新增放行：严格 focus_ok 时跳过 focused 阻断，整段备选挂到 focused 块；
        -- 其他 blocked 条件仍照旧 return，无焦点路径仍使用末块。
        local focus_target = nil
        do
            local ok, focused_block = focus_ok(info, blocks)
            if ok then focus_target = focused_block end
        end
        if not focus_target and blocked(info, blocks) then return cands end

        -- 若按键发生时没有鲜活树，只在同次 filter 且尚未追加文本时补登记 lazy。
        for _, e in ipairs(entries) do
            if not e.lazy_id and #input == e.anchor then realize_lazy(e, blocks, #input) end
        end

        local text = build_display_candidate(blocks, #input)
        local target = focus_target or blocks[#blocks]
        if text and target then
            injection_focus_mode = focus_target ~= nil
            injection_focus_key = focus_target and tostring(focus_target.index or focus_target.from or "") or ""
            local scope = injection_scope()
            sync_injected_scope(input, scope)
            local existing = {}
            if type(target.alts) == "table" then
                for _, alt in ipairs(target.alts) do
                    if type(alt) == "table" and type(alt.text) == "string" then
                        existing[alt.text] = true
                    end
                end
            end
            local natives = nil
            local lazy_range = lazy_tail_wrap(#input, target, blocks)
            if lazy_range then natives = native_alt_texts(target, #input) end
            if not existing[text] then add_whole_alt(ctx, target, text, #input) end
            existing[text] = true
            if natives then
                for _, native_text in ipairs(natives) do
                    local variant = build_display_candidate(blocks, #input, native_text)
                    if variant and variant ~= "" and not existing[variant] then
                        existing[variant] = true
                        add_whole_alt(ctx, target, variant, #input)
                    end
                end
            end
        end
        return cands
    end,

    on_key = function(key, ctx)
        if type(key) ~= "table" and type(key) ~= "userdata" then return nil end
        if ascii_mode(ctx) then
            if leader_pending or #entries > 0 or #ranges > 0 then clear_plugin_state() end
            return nil
        end
        if key.release and key:release() then
            return leader_pending and true or nil
        end
        if (key.ctrl and key:ctrl()) or (key.alt and key:alt()) or (key.shift and key:shift())
            or (key.super and key:super()) then
            if leader_pending then
                leader_pending = false
                request_refresh(ctx)
            end
            return nil
        end

        local code = key.keycode
        local input = (ctx and ctx.input) or ""
        -- 官方 0.9.6.15 维护修复（nova-plugins commit c8b5dcd）：写作与 Markdown 两层均关闭时反斜线放行原生。
        if code == KEY_BACKSLASH and not nova.get_setting("writing_enabled", true)
            and not nova.get_setting("markdown_enabled", false) then return nil end
        local symbol = leader_pending and enabled_symbol(code)

        -- 官方 0.9.6.15 维护修复：仅在反斜线、leader 待定或有历史可撤销的 Backspace 时检查阻断；
        -- 阻断态取消 leader（如有）并 return nil 放行原生，普通映射字母不被吞、Space/Backspace 交原生。
        if code == KEY_BACKSLASH or leader_pending or (code == KEY_BACKSPACE and #history > 0) then
            if blocked(safe_layout(ctx), safe_blocks(ctx)) then
                leader_pending = false
                return nil
            end
        end

        if code == KEY_ESCAPE then
            -- Escape 优先直接清插件状态并消费，保留原生 composition；
            -- 避免 leader 待定时先走闭合推演再清空。
            if leader_pending or #entries > 0 or #ranges > 0 then
                clear_plugin_state()
                request_refresh(ctx)
                return true
            end
            return nil
        end

        if try_commit_selected_alt(ctx, code) then return true end

        if leader_pending then
            if code == KEY_BACKSPACE then
                -- 只取消本次引导，并重建树以移除预演候选。
                leader_pending = false
                request_refresh(ctx)
                return true
            end
            if code == KEY_BACKSLASH then
                -- 连续裸反斜杠：可选 close_commit 先尝试完整闭合直出；
                -- 默认关闭时，前一个确认闭合，当前一个继续等待。
                if try_close_commit(ctx) then return true end
                finish_leader_as_close(ctx)
                begin_leader(ctx)
                return true
            end
            if symbol then
                leader_pending = false
                local blocks = fresh_snapshot(input) and snapshot.blocks or {}
                command_symbol(symbol, blocks, #input, input)
                refresh_now(ctx)
                request_refresh(ctx)
                return true
            end
            -- 非映射键：前一个反斜杠按裸闭合解释，当前键继续走原生路径。
            finish_leader_as_close(ctx)
        end

        if code == KEY_BACKSLASH then
            if try_close_commit(ctx) then return true end
            begin_leader(ctx)
            return true
        end
        if code == KEY_BACKSPACE and caret_at_tail(ctx, #input) and undo_plugin_action(#input, input) then
            refresh_now(ctx)
            request_refresh(ctx)
            return true
        end
        return nil
    end,

    on_idle = function(_ctx)
        -- idle 只负责触发宿主重建树；leader 由下一键消歧，不使用计时器改状态。
    end,

    on_commit = function()
        reset_all()
    end,
}
