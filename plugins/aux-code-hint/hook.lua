return {
    on_filter = function(cands, ctx)
        local s = nova.settings or {}
        if type(nova.annotate_tree) ~= "function" then return nil end
        local formats = {
            plain = "[{pairs}]",
            dot = "[{pairs}]",
            split = "[{code}] {parts}",
            square = "【{pairs}】",
        }
        local pair_seps = { plain = "", dot = "·", split = "", square = "" }
        local style = s.style or "plain"
        local format = formats[style] or "[{pairs}]"
        local pair_sep = pair_seps[style] or ""
        local group_sep = " "
        nova.annotate_tree(ctx, s.show ~= "off", tonumber(s.aux_size) or 12, s.aux_color or "dim",
            format, pair_sep, group_sep, s.code_count == "two" and 2 or 1)
        return nil
    end,
}
