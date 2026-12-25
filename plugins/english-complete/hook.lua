-- english-complete -- 英文词头补全（Plugin API v2）。
-- 打满 4 个字母的英文词头时，把最常用的完整词挂成备选，最多 2 个；首选不变。
-- words.txt 按词频从高到低排，整份当一个字符串留着：从头往后找第一个以词头开头的，就是最常用的，不用解析整张表。

local MIN_PREFIX, MAX_WORDS = 4, 2

local words = nil

-- 全拼音节表：能切成拼音的输入（chin、inte）是在打中文，不出英文。
local SYLLABLES = " " ..
    "a ai an ang ao ba bai ban bang bao bei ben beng bi bian biang biao bie bin bing bo bu ca cai can cang cao ce " .. 
    "cei cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun " .. 
    "chuo ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong " .. 
    "dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fiao fo fou fu ga gai gan gang gao ge gei " .. 
    "gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua " .. 
    "huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang " .. 
    "kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian " .. 
    "liang liao lie lin ling liu lo long lou lu luan lun luo lv lve ma mai man mang mao me mei men meng mi mian " .. 
    "miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong " .. 
    "nou nu nuan nun nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia " .. 
    "qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui " .. 
    "run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai " .. 
    "shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te tei teng ti tian tiao tie " .. 
    "ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing " .. 
    "xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze " .. 
    "zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui " .. 
    "zhun zhuo zi zong zou zu zuan zui zun zuo "

-- 整串能不能切成拼音，最后一个音节可以没打完。
local function looks_pinyin(raw)
    local reach = { [0] = true }
    for i = 0, #raw - 1 do
        if reach[i] then
            if SYLLABLES:find(" " .. raw:sub(i + 1), 1, true) then return true end
            for n = 1, math.min(6, #raw - i) do
                if SYLLABLES:find(" " .. raw:sub(i + 1, i + n) .. " ", 1, true) then reach[i + n] = true end
            end
        end
    end
    return reach[#raw] == true
end

-- 词头本身已经是完整词时，只多了词尾变化的（hook 的 hooks、hooked）不提示。
local INFLECTED = { s = true, es = true, d = true, ed = true, r = true, er = true, ers = true, ly = true, ing = true, y = true }

local function complete(prefix)
    if not words then words = "\n" .. (nova.read_file("words.txt") or ""):gsub("\r", "") end
    local out = {}
    local whole = words:find("\n" .. prefix .. "\n", 1, true) ~= nil
    local at = 1
    for _ = 1, 12 do
        local from = words:find("\n" .. prefix, at, true)
        if not from then break end
        local to = words:find("\n", from + 1, true) or #words + 1
        local word = words:sub(from + 1, to - 1)
        if word ~= prefix and not (whole and INFLECTED[word:sub(#prefix + 1)]) then
            out[#out + 1] = word
            if #out == MAX_WORDS then break end
        end
        at = to
    end
    return out
end

return {
    on_filter = function(cands, ctx)
        local info = nova.layout(ctx)
        if info.is_table then return cands end
        local raw = info.raw
        if #raw < MIN_PREFIX or not raw:match("^%l+$") then return cands end
        -- 辅助码、打错键尾块优先，原样让路。
        if info.input:gsub("V", ""):find("%u") then return cands end
        local blocks = nova.tree.blocks(ctx)
        if #blocks == 0 or blocks[#blocks].to ~= #info.input then return cands end
        for _, b in ipairs(blocks) do
            if b.typo or b.aux or b.pinned then return cands end
        end
        if not nova.alt_gate_allow(ctx) then return cands end

        -- 句末（或整串）已经认成英文时补那个英文词，前面的字照旧；整串是词头、首选却是硬凑的中文（becau）时补整串。
        -- 备选一律覆盖整串：只换英文这一块的话，内核按一个音节一个字校验，字数对不上的词选了不生效。
        local last = blocks[#blocks]
        local before, prefix = "", nil
        if (last.flags or ""):match("^[^a]*"):find("e", 1, true) and last.text:match("^%l+$") then
            for i = 1, #blocks - 1 do before = before .. blocks[i].text end
            prefix = last.text
        elseif #raw <= 16 and not looks_pinyin(raw)
            and (info.id == "quanpin" or #raw % 2 == 1 or not nova.sp_to_zrm(raw, info.id)) then
            prefix = raw
        end
        if not prefix or #prefix < MIN_PREFIX then return cands end
        local alts = {}
        for _, w in ipairs(complete(prefix)) do alts[#alts + 1] = { text = before .. w, from = 0, to = #info.input } end
        if #alts == 0 then return cands end
        -- 面板只有一列带数字的备选：挂到正在显示的那一块，没有就挂末块。
        local target = last
        for _, b in ipairs(blocks) do
            if b.focused then return cands end
            if b.overview then target = b end
        end
        nova.tree.add_alts(ctx, target.index, alts, { max_alts = 9, open_overview = true })
        return cands
    end,
}
