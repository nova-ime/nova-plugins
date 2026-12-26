-- From the repository root: lua tests/pairsym.lua
-- Regression: mapped letters are not commands until the leader has been pressed.
local file = arg[1] or "plugins/pairsym/hook.lua"
local info, blocks, settings, added
nova = {
    layout = function() return info end,
    get_setting = function(k, fallback)
        if settings[k] == nil then return fallback end
        return settings[k]
    end,
    request_idle = function() return true end,
    tree = {
        blocks = function() return blocks end,
        add_alts = function() added = true; return true end,
    },
}
local function key(hook, ctx, code)
    return hook.on_key({keycode=code}, ctx)
end
local function reset()
    info, settings, added = {input="ni"}, {}, false
    blocks = {{index=1, from=0, to=2, text="你"}}
    return dofile(file), {input=info.input}
end
for _, flag in ipairs({"aux", "typo", "focused", "is_table", "cursor", "upper", "grave", "pending", "uncovered"}) do
    for _, pending in ipairs({false,true}) do
        local hook, ctx = reset()
        if pending then assert(key(hook, ctx, 92)) end
        if flag == "is_table" then info.is_table = true
        elseif flag == "pending" then info.pending = true
        elseif flag == "uncovered" then blocks[1].to = 1
        elseif flag == "cursor" then info.focused = true
        elseif flag == "upper" then ctx.input = "niA"; info.input = ctx.input
        elseif flag == "grave" then ctx.input = "ni" .. string.char(96); info.input = ctx.input
        else blocks[1][flag] = true end
        local cands = {"你"}
        assert(hook.on_filter(cands,ctx) == cands and cands[1] == "你")
        for ch in ("sdjklqweb "):gmatch(".") do
            assert(not key(hook, ctx, ch:byte()), flag .. " swallowed " .. ch)
        end
        for _, code in ipairs({92, 0xff08, 0xff0d}) do assert(not key(hook, ctx, code)) end
        assert(not added)
    end
end
local hook, ctx = reset()
settings.writing_enabled = false
assert(not key(hook, ctx, 92))
settings.markdown_enabled = true
assert(key(hook, ctx, 92) and key(hook, ctx, string.byte("a")))
print("PASS pairsym native keys and guards")

-- 保留宿主已接受的备选，模拟下一次回调仍可读到刚加过的整段预览。
local calls, reject
nova.commit_text = function(text) calls = calls .. text; return not reject end
nova.clear_composition = function() calls = calls .. ":clear"; return true end
nova.tree.add_alts = function(_, index, items, opts)
    local alts = blocks[index].alts
    local before = #alts
    for _, item in ipairs(items) do
        if #alts >= opts.max_alts then break end
        local seen = false
        for _, a in ipairs(alts) do if a.text == item.text then seen = true end end
        if not seen then alts[#alts + 1] = item end
    end
    return #alts > before
end
local function filter(input, tree, focus)
    ctx.input, info, blocks = input, {input=input, focused=focus ~= nil}, tree
    for i, b in ipairs(tree) do
        b.index, b.focused, b.overview = i, i == focus, not focus and i == #tree
        b.alts = b.alts or {}
    end
    local first = {"首选"}
    assert(hook.on_filter(first, ctx) == first and first[1] == "首选" and ctx.input == input)
end
local function start()
    hook, ctx = reset()
    calls, reject = "", false
    filter("ni", blocks)
end
local function command(seq)
    for ch in seq:gmatch(".") do assert(key(hook, ctx, ch:byte()), seq) end
end
local function expect(block, native, want)
    local texts = {}
    for i = native + 1, #block.alts do
        local a = block.alts[i]
        assert(a.from == 0 and a.to == #ctx.input and not a.code, a.text)
        texts[#texts+1] = a.text
    end
    local got = table.concat(texts, ",")
    assert(got == want, "got [" .. got .. "], want [" .. want .. "]")
end

-- 总览、焦点及普通列表可共用同一棵树；数字键（含面板点击）只能由宿主解释。
start()
settings.commit_on_select = true -- 测试版旧值也不能重新开启拦截。
command("\\w")
for _, focus in ipairs({false, true}) do
    local b = {from=0, to=2, text="你", alts={{text="尼"}, {text="泥"}, {text="拟"}, {text="腻"}}}
    filter("ni", {b}, focus and 1 or nil)
    for code = 0x31, 0x39 do assert(not key(hook, ctx, code), "swallowed " .. string.char(code)) end
    assert(calls == "")
    expect(b, 4, "（你）,（尼）,（泥）,（拟）") -- 编号可能从 2 起，最多八项
end
local single = {from=0, to=2, text="你", alts={{text="尼"}}}
filter("ni", {single})
filter("ni", {single})
expect(single, 1, "（你）,（尼）")

-- 只替换覆盖整个末块的原生备选，不能丢字、重复前文或吞掉改码操作。
local function phrase()
    return {{from=0, to=2, text="我", alts={{text="握"}}},
            {from=2, to=6, text="你好", alts={{text="你", to=4}, {text="号", from=4},
                {text="我拟好", from=0, to=6}, {text="您好", code="wonnhk"}, {text="拟好"}}}}
end
start()
filter("wonihk", phrase())
command("\\w")
filter("wonihk", phrase())
expect(blocks[2], 5, "我（你好）,我（拟好）")
filter("wonihk", phrase(), 2)
expect(blocks[2], 5, "我（你好）,我（拟好）")
filter("wonihk", phrase(), 1)
expect(blocks[1], 1, "我（你好）")
expect(blocks[2], 5, "")

-- 已有范围时切入保护状态：普通和聚焦分支都不得注入，原生键仍可用。
for _, guard in ipairs({"aux", "typo", "upper", "grave"}) do
    for _, focused in ipairs({false, true}) do
        local input = ({upper="woNiHK", grave="wo" .. string.char(96) .. "ihk"})[guard] or "wonihk"
        local tree = phrase()
        if guard == "aux" or guard == "typo" then tree[1][guard] = true end
        filter(input, tree, focused and 2 or nil)
        expect(tree[2], 5, "")
        assert(not key(hook, ctx, 92) and not key(hook, ctx, 0x31) and calls == "")
    end
end
filter("wonihk", phrase())
expect(blocks[2], 5, "我（你好）,我（拟好）")

-- 单反斜杠仍能接命令；仅开启直出且第二次确认完整闭合才可清空。
start()
command("\\k\\\\")
assert(calls == "")
start()
settings.close_commit = true
command("\\k\\w")
filter("ni", {{from=0, to=2, text="你", alts={{text="尼"}}}})
expect(blocks[1], 1, "（《你》）")
command("\\")
assert(calls == "")
command("\\")
assert(calls == "（《你》）:clear")
start()
settings.close_commit, reject = true, true
command("\\k\\\\")
assert(calls == "《你》", "failed commit must not clear")
reject, calls = false, ""
filter("ni", {{from=0, to=2, text="你"}})
expect(blocks[1], 0, "《你》")
command("\\")
assert(calls == "《你》:clear", "a rejected commit must remain retryable")
start()
settings.close_commit = true
filter("", {})
command("\\k\\w")
filter("ni", {{from=0, to=2, text="你"}})
command("\\\\")
assert(calls == "", "outer range still open")

-- 退格删空未必触发空串 filter。新一轮首键必须清旧范围，同时允许从空串起包裹。
for _, explicit in ipairs({false, true}) do
    start()
    settings.close_commit = true
    command("\\k")
    filter("ni", blocks, 1)
    assert(not key(hook, ctx, 0xff08))
    filter("nV", {{from=0, to=2, text="你"}}, 1)
    assert(not key(hook, ctx, 0xff08))
    ctx.input, info, blocks = "", {input=""}, {}
    if explicit then command("\\w") end
    assert(not key(hook, ctx, string.byte("w")))
    filter("wo", {{from=0, to=2, text="我"}})
    if not explicit then expect(blocks[1], 0, "") end
    command("\\\\")
    assert(calls == (explicit and "（我）:clear" or ""))
end
print("PASS pairsym selection, spans and close confirmation")
