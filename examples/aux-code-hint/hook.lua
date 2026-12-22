-- Adapted from ayhfgkx, nova-plugins #10 (GPL-3.0).
return {
    on_annotate = function(items)
        if nova.get_setting("show", "on") == "off" then return end
        local count = nova.get_setting("code_count", "one") == "two" and 2 or 1
        local square = nova.get_setting("style", "plain") == "square"
        local size = tonumber(nova.get_setting("aux_size", 12)) or 12
        local color = nova.get_setting("aux_color", "dim") == "primary" and "primary" or "dim"
        local out = {}
        for _, item in ipairs(items) do
            local code = nova.aux_code(item.id)
            if code then
                local label = code:sub(1, count)
                out[item.id] = {
                    label = square and ("【" .. label .. "】") or label,
                    size = size,
                    color = color,
                }
            end
        end
        return out
    end,
}
