-- Run from the repository root with lua5.4 tests/candidate_page_size.lua.
-- Simulate the append-only tree API including its default limit of nine.
local blocks, size, input
local function page_size() return size end
nova = {
    candidates = {page_size = page_size},
    layout = function() return {id="flypy", is_shuangpin=true, input=input, raw=input} end,
    alt_gate_allow = function() return true end,
    sp_to_zrm = function(code) return code end,
    lookup = function(code) return {{text=code}} end,
    read_file = function() return "流泪\t😢 😭\n" end,
    get_setting = function(_, default) return default end,
    tree = {
        blocks = function() return blocks end,
        add_alts = function(_, idx, alts, opts)
            local list = blocks[idx].alts
            local before = #list
            for _, alt in ipairs(alts) do
                if #list >= (opts.max_alts or 9) then break end
                list[#list+1] = alt
            end
            return #list > before
        end,
    },
}
local function block(index, count, focused)
    local b = {index=index, text="流泪", flags=focused and "0f" or "0o",
               from=0, to=#input, alts={}, focused=focused, overview=not focused}
    for i=1,count do b.alts[i] = {text="词"..i} end
    return b
end
local ctx = {get_option=function() return false end}
for _, id in ipairs({"component-lookup", "emoji-suggest", "sp-typo-adjacent", "sp-typo-swap"}) do
    local hook = dofile("plugins/"..id.."/hook.lua")
    input = id == "component-lookup" and "mumu" or "lqlw"
    local function check(n, focused, shared, room)
        local target = block(shared and 2 or 1, n-room, focused)
        blocks = shared and {block(1,1,false), target} or {target}
        if shared then
            blocks[1].text, blocks[1].to, target.from = "前", 2, 2
        end
        hook.on_filter({{text="流泪"}}, ctx)
        assert(#target.alts == n, id.." expected "..n.." got "..#target.alts)
        for i=1,n-room do assert(target.alts[i].text=="词"..i) end
    end
    nova.candidates = {page_size=page_size}
    for n=3,9 do
        size=n
        for _, room in ipairs({0,1}) do
            check(n,false,false,room)
            check(n,true,false,room)
            check(n-1,false,true,room)
            check(n,true,true,room)
        end
    end
    nova.candidates=nil
    check(9,false,false,1)
end
print("Candidate page size tests passed")
