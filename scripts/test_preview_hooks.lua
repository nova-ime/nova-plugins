-- Offline contract test. Run only on the two reviewed examples, in an isolated directory.
local schema, examples, user = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.path = schema .. "/lua/?.lua;" .. package.path
rime_api = {
    get_shared_data_dir = function() return schema .. "/.." end,
    get_user_data_dir = function() return user end,
}
local errors = {}
log = { error = function(s) errors[#errors+1] = s end }
ReverseLookup = function(name)
    assert(name == "nova_wx")
    return {lookup = function(_, text) return text == "妮" and "ni;nb" or "" end}
end
local hooks = require("nova_hooks")
local tree = require("nova_tree_keys")
require("nova_learn").migrate = function() return false end
local conn = { connect = function() return { disconnect = function() end } end }
local ctx = {input="nini", props={}, commit_notifier=conn, update_notifier=conn,
    composition={back=function() return {_start=0} end}}
function ctx:get_property(k) return self.props[k] or "" end
function ctx:set_property(k, v) self.props[k] = v end
function ctx:get_option(k) return k == "zrm" end
function ctx:is_composing() return self.input ~= "" end
function ctx:refresh_non_confirmed_composition() self.refreshes = (self.refreshes or 0) + 1 end
local engine = {context=ctx, schema={schema_id="nova", config={get_bool=function() return true end}}}
local front, processor, filter = {engine=engine}, {engine=engine}, {engine=engine}
tree.init(front)
hooks.processor.init(processor)
hooks.filter.init(filter)
local normal = "0oa0\t0\t2\tni\t你\t妮\t你好\n0ua0\t2\t4\tni\t你"
local function refresh(raw, blocks)
    ctx.input = raw
    ctx.props.nova_cursor, ctx.props.nova_jump_before = "", ""
    ctx.props.nova_tree_input, ctx.props.nova_tree = raw, blocks
    local top = { type="word", text="你你", _start=0, _end=#raw }
    local n = 0
    yield = function(c) assert(c == top and c.text == "你你"); n = n + 1 end
    hooks.filter.func({iter=function()
        return coroutine.wrap(function() coroutine.yield(top) end)
    end}, filter)
    assert(#errors == 0, table.concat(errors, "\n"))
    assert(n == 1 and ctx.input == raw and ctx.props.nova_tree == blocks)
    return ctx:get_property("nova_annotations")
end
local generation = 0
local function settings(nav, ann)
    local function write(id, data)
        local f = assert(io.open(user.."/plugin_settings/"..id..".tsv","wb"))
        f:write(data); f:close()
    end
    write("keymap-letter-cursor", nav)
    write("aux-code-hint", ann)
    generation = generation + 1
    ctx.props.nova_plugins_gen = tostring(generation)
    ctx.props.nova_hooks = examples.."/keymap-letter-cursor/\n"..examples.."/aux-code-hint/"
end
local function press(key, modifier, release)
    local event = {keycode=key:byte(), modifier=modifier or 4, release=function() return release end,
        shift=function() return false end}
    local raw, blocks = ctx.input, ctx.props.nova_tree
    local result = hooks.processor.func(event, processor)
    assert(#errors == 0, table.concat(errors, "\n"))
    assert(ctx.input == raw and ctx.props.nova_tree == blocks)
    return result
end

settings("", "")
assert(refresh("nini", normal) == "1:1:dim:12:n")
for _, cursor in ipairs({"0","2","0"}) do
    assert(press("n") == 1 and ctx.props.nova_cursor == cursor)
end
assert(press("x") == 2 and press("n", 8) == 2 and press("n", 4, true) == 2)
assert(ctx.refreshes == 3)
settings("priority\tuncertain\n", "style\tsquare\ncode_count\ttwo\naux_color\tprimary\naux_size\t15\n")
assert(refresh("nini", normal) == "1:1:primary:15:【nb】")
assert(press("n") == 1 and ctx.props.nova_cursor == "2")
assert(press("n") == 1 and ctx.props.nova_cursor == "0")
settings("modifier\talt\nmode\tany\n", "show\toff\n")
assert(refresh("nini", normal) == "")
assert(press("i") == 2 and press("i", 8) == 1 and ctx.props.nova_cursor == "2")
settings("mode\tafter\n", "")
refresh("nini", normal)
assert(press("n") == 1 and ctx.props.nova_cursor == "2" and ctx.props.nova_jump_before == "")
local refreshes = ctx.refreshes
for _, pair in ipairs({{"niNi",normal}, {"ni`i",normal}, {"nini",normal:gsub("0u","0x")},
                       {"nini",normal:gsub("0u","0t")}}) do
    assert(refresh(pair[1], pair[2]) == "" and press("n") == 2)
end
assert(refreshes == ctx.refreshes)
settings("modifier\toff\n","")
assert(refresh("nini", normal) ~= "" and press("n") == 2)
ctx.props.nova_hooks = ""
assert(refresh("nini", normal) == "" and press("n") == 2)
hooks.processor.fini(processor)
hooks.filter.fini(filter)
tree.fini(front)
print("PASS preview hooks: stable input/tree, cursor modes, modifier, priority, labels, protected states, reload")
