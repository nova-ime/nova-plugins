-- sp-typo-swap -- 双拼相邻字母顺序颠倒纠错插件（Plugin API v2）。

return {
    on_filter = function(cands, ctx)
        local info = nova.layout(ctx)
        if not info.is_shuangpin then return cands end
        local raw = info.raw
        if #raw < 2 or not raw:match("^[a-z;]+$") then return cands end
        if info.input:gsub("V", ""):find("%u") then return cands end
        if not nova.alt_gate_allow(ctx) then return cands end

        local blocks = nova.tree.blocks(ctx)
        if #blocks == 0 or #raw ~= #info.input then return cands end
        for _, b in ipairs(blocks) do
            local fl = b.flags or ""
            local head = fl:match("^([^a]*)") or fl
            if head:find("[xt]") then return cands end
        end

        local target = blocks[#blocks]
        for _, b in ipairs(blocks) do
            if b.focused then target = b; break end
        end
        if not target or target.pinned or target.to <= target.from then return cands end

        -- 概览中多个词块共用编号，聚焦时只有当前词块占用编号。
        local limit = nova.candidates and nova.candidates.page_size
            and nova.candidates.page_size(ctx) or 9
        if not target.focused then
            for _, b in ipairs(blocks) do
                if b ~= target and b.overview then limit = limit - #(b.alts or {}) end
            end
        end
        if limit <= #(target.alts or {}) then return cands end

        local span_raw = raw:sub(target.from + 1, target.to)
        local n = #span_raw
        if n < 2 or n > 8 or n % 2 ~= 0 then return cands end

        local prefix_zrm = info.input:sub(1, target.from)
        local suffix_zrm = info.input:sub(target.to + 1)

        local seen = { [target.text] = true }
        for _, a in ipairs(target.alts or {}) do
            if a.text and a.text ~= "" then seen[a.text] = true end
        end

        local tried_codes = {}
        local orig_zrm = nova.sp_to_zrm(span_raw, info.id)
        if orig_zrm then tried_codes[orig_zrm] = true end

        local alts = {}
        for i = 1, n - 1 do
            local a, b = span_raw:sub(i, i), span_raw:sub(i + 1, i + 1)
            if a ~= b then
                local mutated = span_raw:sub(1, i - 1) .. b .. a .. span_raw:sub(i + 2)
                local zrm = nova.sp_to_zrm(mutated, info.id)
                if zrm and not tried_codes[zrm] then
                    tried_codes[zrm] = true
                    local words = nova.lookup(zrm, 2)
                    if #words > 0 then
                        local full_code = prefix_zrm .. zrm .. suffix_zrm
                        for _, w in ipairs(words) do
                            if not seen[w.text] then
                                seen[w.text] = true
                                alts[#alts + 1] = {
                                    text = w.text,
                                    from = target.from,
                                    to = target.to,
                                    code = full_code,
                                }
                                break
                            end
                        end
                    end
                end
            end
        end

        if #alts > 0 then
            nova.tree.add_alts(ctx, target.index, alts, { max_alts = limit, open_overview = true })
        end
        return cands
    end,

    on_idle = function() end,
}
