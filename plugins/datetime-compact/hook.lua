-- 配合「日期时间」(datetime) >=1.2.0（当前配套 1.3.2）：punct 的 /tt 分类展开
-- {{timestamp}}、{{date_compact}}、{{time_sec}} 三个模板。这里在 on_filter 里
-- 按万象 ott 顺序整理为：Unix 秒（保留原 cands[1] 对象）、Unix 毫秒、RFC3339 本地+偏移、
-- YYYYMMDDHHMMSS，去掉 date/time 两个辅助候选，其余非辅助候选保持原相对顺序追加在后。
-- 沙盒内没有 os，日期时间文本与 Unix 秒完全取自同批 nova_phrases 展开候选；
-- 本地偏移由本地日期时间按 Howard Hinnant days_from_civil 当作 UTC 的秒数减去真实 Unix 秒得到，
-- 不硬编码时区偏移，也不调用 os 跨秒取时。

local function days_from_civil(y, m, d)
    local yy = y - (m <= 2 and 1 or 0)
    local era = math.floor(yy / 400)
    local yoe = yy - era * 400
    local mp = m + (m > 2 and -3 or 9)
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

return {
    on_filter = function(cands, ctx)
        local input = ctx.input
        if input ~= "ott" and input ~= "/tt" then return nil end
        if type(cands) ~= "table" or #cands == 0 or cands[1] == nil then return nil end

        local date_text, time_text = nil, nil
        for i = 1, #cands do
            local c = cands[i]
            if c ~= nil and c.type == "nova_phrase" and type(c.text) == "string" then
                local t = c.text
                if not date_text and t:match("^%d%d%d%d%d%d%d%d$") then
                    date_text = t
                end
                if not time_text and t:match("^%d%d:%d%d:%d%d$") then
                    time_text = t
                end
            end
        end
        if not date_text or not time_text then return nil end

        -- Unix 数字串不能是已识别的 8 位日期文本（避免缺 Unix 候选时把 YYYYMMDD 误当秒数）。
        local unix_text, unix_index, epoch_s = nil, nil, nil
        for i = 1, #cands do
            local c = cands[i]
            if c ~= nil and c.type == "nova_phrase" and type(c.text) == "string" then
                local t = c.text
                if t ~= date_text and t:match("^%-?%d+$") then
                    local n = tonumber(t)
                    if n and n == n and n == math.floor(n) and math.abs(n) < 1e13 then
                        unix_text = t
                        unix_index = i
                        epoch_s = n
                        break
                    end
                end
            end
        end
        if not epoch_s then return nil end

        local y = tonumber(date_text:sub(1, 4))
        local mo = tonumber(date_text:sub(5, 6))
        local d = tonumber(date_text:sub(7, 8))
        local hh = tonumber(time_text:sub(1, 2))
        local mi = tonumber(time_text:sub(4, 5))
        local ss = tonumber(time_text:sub(7, 8))
        if not y or not mo or not d or not hh or not mi or not ss then return nil end
        if mo < 1 or mo > 12 or d < 1 or hh > 23 or mi > 59 or ss > 59 then return nil end
        local mdays = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
        if mo == 2 and ((y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0) then mdays[2] = 29 end
        if d > mdays[mo] then return nil end

        local offset_sec = (days_from_civil(y, mo, d) * 86400 + hh * 3600 + mi * 60 + ss) - epoch_s
        local sign = offset_sec < 0 and "-" or "+"
        local abs_off = math.abs(offset_sec)
        local oh = math.floor(abs_off / 3600)
        local om = math.floor((abs_off % 3600) / 60)
        local tz_colon = string.format("%s%02d:%02d", sign, oh, om)

        local ms_text = string.format("%.0f", epoch_s * 1000)
        local rfc_text = string.format("%04d-%02d-%02dT%02d:%02d:%02d", y, mo, d, hh, mi, ss) .. tz_colon
        local compact_text = date_text .. (time_text:gsub(":", ""))

        local function new_item(text, comment)
            return {
                text = text,
                comment = comment,
                type = "nova_phrase",
                start = 0,
                _end = #input,
                quality = 999,
            }
        end

        local out = { cands[1] }
        if unix_index ~= 1 then
            out[#out + 1] = cands[unix_index]
        end
        out[#out + 1] = new_item(ms_text, "〔Unix毫秒〕")
        out[#out + 1] = new_item(rfc_text, "〔RFC3339 本地+偏移〕")
        out[#out + 1] = new_item(compact_text, "〔YYYYMMDDHHMMSS〕")

        for i = 1, #cands do
            if i ~= 1 and i ~= unix_index then
                local c = cands[i]
                local keep = true
                if c ~= nil and c.type == "nova_phrase" and type(c.text) == "string" then
                    local t = c.text
                    if t == unix_text or t == date_text or t == time_text
                        or t == ms_text or t == rfc_text or t == compact_text then
                        keep = false
                    end
                end
                if keep then
                    out[#out + 1] = c
                end
            end
        end
        return out
    end,
}
