-- From the repository root: lua tests/english_complete.lua
local dir = arg[1] or "plugins/english-complete/"
local info, blocks, added, gate, target
nova = {
    layout = function() return info end,
    read_file = function(name) local f = assert(io.open(dir .. name, "rb")); local s = f:read("a"); f:close(); return s end,
    sp_to_zrm = function(raw) return raw end,
    alt_gate_allow = function() return gate end,
    tree = {
        blocks = function() return blocks end,
        add_alts = function(_, index, alts) target = index; for _, a in ipairs(alts) do added[#added + 1] = a end return true end,
    },
}
local hook, n = dofile(dir .. "hook.lua"), 0
-- 树写成 { 文字, 标记 }...；每块占 4 个编码。
local function run(raw, tree, opts)
    opts = opts or {}
    blocks, added, target, gate = {}, {}, nil, opts.gate ~= false
    for i, b in ipairs(tree) do
        blocks[i] = { index = i, text = b[1], flags = b[2] or "0a0", from = 4 * i - 4, to = 4 * i,
                      overview = (b[2] or ""):find("o", 1, true) ~= nil }
        for k, v in pairs(b[3] or {}) do blocks[i][k] = v end
    end
    info = { id = opts.id or "quanpin", raw = raw, input = opts.input or ("x"):rep(4 * #tree), is_table = opts.is_table }
    local cands = { "首选" }
    assert(hook.on_filter(cands, {}) == cands and #cands == 1, raw .. ": candidates changed")
    local texts = {}
    for i, a in ipairs(added) do
        assert(a.from == 0 and a.to == #info.input, raw .. ": must cover the whole input")
        texts[i] = a.text
    end
    n = n + 1
    return table.concat(texts, ",")
end
local function eq(got, want) if got ~= want then error(("got [%s], want [%s]"):format(got, want), 2) end end

eq(run("pyth", { { "pyth", "0ea0" } }), "python")
eq(run("woyongpyth", { { "我用" }, { "pyth", "0ea0" } }), "我用python")
eq(run("becau", { { "个", "0oa0" }, { "才" } }), "because"); assert(target == 1, "mount on the block whose alternatives are shown")
assert(#{ run("woyonginter", { { "我用" }, { "inter", "0ea0" } }):gsub(",", ",") } > 0 and #added == 2, "at most two")
eq(run("pyt", { { "pyt", "0ea0" } }), "")                       -- 不满 4 个字母
eq(run("woyongpyt", { { "我用" }, { "pyt", "0ea0" } }), "")
eq(run("hook", { { "hook", "0ea0" } }), "")                      -- 完整词，只多词尾的不提示
eq(run("python", { { "python", "0ea0" } }), "")
eq(run("shang", { { "上" } }), "")                               -- 拼音
eq(run("zhongg", { { "中国" } }), "")
eq(run("zhege", { { "这个" } }), "")
eq(run("make", { { "马克" } }, { id = "flypy" }), "")            -- 完整双拼零打扰
for _, flag in ipairs({ "typo", "aux", "pinned", "focused" }) do -- 错键尾块、辅助码、已选、聚焦：让路
    eq(run("becau", { { "个", "0a0", { [flag] = true } }, { "才" } }), "")
end
eq(run("pyth", { { "pyth", "0ea0" } }, { input = "pyAX" }), "")
eq(run("pyth", { { "pyth", "0ea0" } }, { input = "xxxxxx" }), "") -- 树没覆盖到末尾（过期）
eq(run("pyth", { { "pyth", "0ea0" } }, { gate = false }), "")
eq(run("pyth", { { "pyth", "0ea0" } }, { is_table = true }), "")
local count, start = 0, os.clock()
for _ = 1, 200 do run("becauqqq", { { "个" } }) end               -- 查不到时要扫完整张表，最慢
local each = (os.clock() - start) / 200 * 1000
assert(each < 5, ("%.2f ms"):format(each))
-- 指令配额（宿主上限 50000）
local used = 0
debug.sethook(function() used = used + 100 end, "", 100); run("becauzhegebecauq", { { "个" } }); debug.sethook()
assert(used < 10000, "instructions " .. used)
print(("PASS english-complete %d cases, slowest lookup %.3f ms, %d instructions"):format(n, each, used))
