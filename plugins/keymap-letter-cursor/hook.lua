-- Adapted from ayhfgkx, nova-plugins #9 (GPL-3.0). The host owns keyboard delivery.
local modifiers = { ctrl = 4, alt = 8 }

-- 同一字母的多个目标：优先跳到不确定、已纠正的块，再按首选份额和位置排序。
local function compare(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.ratio ~= b.ratio then return a.ratio < b.ratio end
    return a.position < b.position
end

local function target(info, letter, mode, priority)
    local matches = {}
    local function add(segment, index, position)
        if info.raw:sub(index + 1, index + 1) ~= letter then return end
        matches[#matches + 1] = {
            position = position,
            rank = segment.uncertain and 1 or (segment.corrected and 2 or 3),
            ratio = segment.ratio or 101,
        }
    end
    for _, segment in ipairs(info.segments) do
        if mode == "any" then
            for i = segment.from, segment.to - 1 do add(segment, i, i + 1) end
        else
            add(segment, segment.from, mode == "before" and segment.from or segment.to)
        end
    end
    if #matches == 0 then return nil end
    if priority == "uncertain" then table.sort(matches, compare) end
    if info.focused then
        for i, item in ipairs(matches) do
            if priority == "uncertain" then
                if item.position == info.cursor then return matches[i % #matches + 1].position end
            elseif item.position > info.cursor then
                return item.position
            end
        end
    end
    return matches[1].position
end

return {
    on_key = function(key, ctx)
        local s = nova.settings or {}
        local modifier = modifiers[s.modifier or "ctrl"]
        local code = key.keycode
        if not modifier or key.modifier ~= modifier or type(code) ~= "number" or code < 97 or code > 122
            or key:release() or key:shift() or (type(key.super) == "function" and key:super()) then return nil end
        local mode, priority = s.mode or "before", s.priority or "left"
        if mode ~= "any" and mode ~= "before" and mode ~= "after" then return nil end
        if priority ~= "left" and priority ~= "uncertain" then return nil end
        if type(nova.navigation) ~= "function" or type(nova.move_cursor) ~= "function" then return nil end
        local info = nova.navigation(ctx)
        if not info then return nil end
        local position = target(info, string.char(code), mode, priority)
        if position == nil then return nil end
        if nova.move_cursor(ctx, position, mode == "before") then return true end
        return nil
    end,
}
