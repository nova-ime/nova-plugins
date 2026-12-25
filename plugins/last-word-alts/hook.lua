-- last-word-alts -- 末词常显备选插件（Plugin API v2，不受停顿门控限制，始终即时显示）。

local function has_blocking_flag(flags)
    local at = flags:find("a", 1, true)
    local head = at and flags:sub(1, at - 1) or flags
    return head:find("[ftx]") ~= nil
end

return {
    on_filter = function(cands, ctx)
        local info = nova.layout(ctx)
        if info.is_table or info.focused then return cands end
        if info.input:gsub("V", ""):find("%u") then return cands end
        if cands[1] and (cands[1].type == "english" or cands[1].type == "nova_phrase") then
            return cands
        end

        local blocks = nova.tree.blocks(ctx)
        if #blocks == 0 then return cands end
        for _, b in ipairs(blocks) do
            if has_blocking_flag(b.flags or "") then return cands end
        end

        local last = blocks[#blocks]
        if not last or last.pinned or last.to <= last.from then return cands end

        local code = (last.key and last.key ~= "") and last.key or info.input:sub(last.from + 1, last.to)
        if #code == 0 then return cands end

        local seen = { [last.text] = true }
        for _, a in ipairs(last.alts or {}) do
            if a.text and a.text ~= "" then seen[a.text] = true end
        end

        local alts = {}
        for _, w in ipairs(nova.lookup(code, 6)) do
            if not seen[w.text] then
                seen[w.text] = true
                alts[#alts + 1] = { text = w.text, from = last.from, to = last.to }
            end
        end

        -- 若多音节末词无同音整词，兜底补充末词首音节的常用单字，确保末词备选可展开
        if #alts == 0 and #code >= 4 and #code % 2 == 0 then
            for _, w in ipairs(nova.lookup(code:sub(1, 2), 4)) do
                if not seen[w.text] then
                    seen[w.text] = true
                    alts[#alts + 1] = { text = w.text, from = last.from, to = last.from + 2 }
                end
            end
        end

        if #alts > 0 then
            nova.tree.add_alts(ctx, #blocks, alts, { max_alts = 5, open_overview = true })
        end
        return cands
    end,
}
