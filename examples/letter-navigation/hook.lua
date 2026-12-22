-- 匹配只读快照；坐标和可移动范围都由共享内核给出。
local function modifier()
    return nova.settings.modifier == "alt" and 8 or 4
end

local function destinations(state, letter)
    local mask, matches = 0, {}
    local mode, raw = nova.settings.mode, state.raw:lower()
    local function add(i, position, part)
        local c = raw:byte(i)
        if not c or c < 97 or c > 122 then return end
        mask = mask | (1 << (c - 97))
        if c == letter then
            matches[#matches + 1] = {position = position,
                rank = part.uncertain and 1 or part.low and 2 or 3, ratio = part.ratio or 100}
        end
    end
    for _, part in ipairs(state.segments) do
        if mode == "any" then
            for i = part.from + 1, part.to do add(i, i, part) end
        else
            add(part.from + 1, mode == "after" and part.to or part.from, part)
        end
    end
    return mask, matches
end

return {
    on_filter = function(cands, ctx)
        if not nova.capture_keys then return end
        local info = nova.layout(ctx)
        if info.input:gsub("V", ""):find("%u") or info.raw:find("`", 1, true) then return cands end
        for _, block in ipairs(nova.tree.blocks(ctx)) do
            if block.aux or block.typo then return cands end
        end
        local state = nova.navigation(ctx)
        if not state then return end
        local mask = destinations(state)
        nova.capture_keys(ctx, {modifier = modifier(), mask = mask, scope = 0})
    end,
    on_key = function(key, ctx)
        if not nova.capture_keys or key:release() or key.modifier ~= modifier() then return end
        local state = nova.navigation(ctx)
        if not state then return end
        local _, targets = destinations(state, key.keycode)
        if #targets == 0 then return end
        local ranked = nova.settings.priority == "uncertain"
        if ranked then
            table.sort(targets, function(a,b)
                if a.rank ~= b.rank then return a.rank < b.rank end
                if a.ratio ~= b.ratio then return a.ratio < b.ratio end
                return a.position < b.position
            end)
        end
        local target = targets[1]
        if state.focused then
            for i, t in ipairs(targets) do
                if t.position == state.cursor then target = targets[i % #targets + 1]; break end
                if not ranked and t.position > state.cursor then target = t; break end
            end
        end
        return nova.move_cursor(ctx, target.position, nova.settings.mode ~= "any" and nova.settings.mode ~= "after")
    end,
}
