-- 宿主已将全拼和各双拼方案转为自然码；同音拆法保留全部结果。
local parts = {
  ["hoho"] = {"炎"}, -- 火火
  ["hohoho"] = {"焱"}, -- 火火火
  ["hohohoho"] = {"燚"}, -- 火火火火
  ["uvuv"] = {"沝"}, -- 水水
  ["uvuvuv"] = {"淼"}, -- 水水水
  ["uvuvuvuv"] = {"㵘"}, -- 水水水水
  ["mumu"] = {"林", "相"}, -- 木木、木目
  ["mumumu"] = {"森", "瞐"}, -- 木木木、目目目
  ["jnjn"] = {"鍂"}, -- 金金
  ["jnjnjn"] = {"鑫"}, -- 金金金
  ["tutu"] = {"圭"}, -- 土土
  ["tututu"] = {"垚"}, -- 土土土
  ["tutututu"] = {"㙓"}, -- 土土土土
  ["riri"] = {"昌"}, -- 日日
  ["ririri"] = {"晶"}, -- 日日日
  ["kbkb"] = {"吕"}, -- 口口
  ["kbkbkb"] = {"品"}, -- 口口口
  ["nqnq"] = {"牪"}, -- 牛牛
  ["nqnqnq"] = {"犇"}, -- 牛牛牛
  ["mamama"] = {"骉"}, -- 马马马
  ["yhyhyh"] = {"羴"}, -- 羊羊羊
  ["yuyuyu"] = {"鱻"}, -- 鱼鱼鱼
  ["uiuiui"] = {"磊"}, -- 石石石
  ["nvnv"] = {"奻"}, -- 女女
  ["nvnvnv"] = {"姦"}, -- 女女女
  ["qrqrqr"] = {"猋", "灥"}, -- 犬犬犬、泉泉泉
  ["blblbl"] = {"皛"}, -- 白白白
  ["ybyb"] = {"双"}, -- 又又
  ["ybybyb"] = {"叒"}, -- 又又又
  ["ybybybyb"] = {"叕"}, -- 又又又又
  ["lslsls"] = {"龘"}, -- 龙龙龙
  ["ieieie"] = {"轟"}, -- 车车车
  ["mkmkmk"] = {"毳"}, -- 毛毛毛
  ["bzbzbz"] = {"赑"}, -- 贝贝贝
  ["ububub"] = {"掱"}, -- 手手手
  ["tmtmtm"] = {"畾"}, -- 田田田
  ["ererer"] = {"聶"}, -- 耳耳耳
  ["rfrf"] = {"从"}, -- 人人
  ["rfrfrf"] = {"众"}, -- 人人人
  ["vvvvvv"] = {"雥"}, -- 隹隹隹
  ["lilili"] = {"劦"}, -- 力力力
  ["yjyjyj"] = {"譶"}, -- 言言言
  ["xnxnxn"] = {"惢"}, -- 心心心
  ["ytyt"] = {"朋"}, -- 月月
  ["riyt"] = {"明"}, -- 日月
  ["rili"] = {"昱"}, -- 日立
  ["liri"] = {"音"}, -- 立日
  ["rfmu"] = {"休"}, -- 人木
  ["xcda"] = {"尖"}, -- 小大
  ["mfkb"] = {"问"}, -- 门口
  ["mfri"] = {"间"}, -- 门日
  ["mfxn"] = {"闷"}, -- 门心
  ["mfer"] = {"闻"}, -- 门耳
  ["mfma"] = {"闯"}, -- 门马
  ["mfwh"] = {"闰"}, -- 门王
  ["buvg"] = {"歪"}, -- 不正
  ["guyt"] = {"胡"}, -- 古月
  ["uikb"] = {"古"}, -- 十口
  ["riui"] = {"早"}, -- 日十
  ["rfyj"] = {"信"}, -- 人言
  ["riug"] = {"星"}, -- 日生
  ["uiuv"] = {"泵"}, -- 石水
  ["xctu"] = {"尘"}, -- 小土
  ["ujui"] = {"岩"}, -- 山石
  ["rimu"] = {"杲"}, -- 日木
  ["muri"] = {"杳"}, -- 木日
  ["uiui"] = {"砳"}, -- 石石
  ["fgfgfg"] = {"飍"}, -- 风风风
  ["lzlzlz"] = {"靐"}, -- 雷雷雷
  ["lululu"] = {"麤"}, -- 鹿鹿鹿
  ["vivivi"] = {"歮"}, -- 止止止
  ["jijiji"] = {"嚞"}, -- 吉吉吉
  ["mukb"] = {"杏"}, -- 木口
  ["kbmu"] = {"呆"}, -- 口木
  ["ytytytyt"] = {"朤"}, -- 月月月月
  ["mfmu"] = {"闲"}, -- 门木
  ["whwh"] = {"珏"}, -- 王王
}

return {
  on_filter = function(cands, ctx)
    local info = nova.layout(ctx)
    if info.is_table or info.pending or info.input:find("[^a-z]") then return cands end
    local matches = parts[info.input]
    if not matches then return cands end
    local blocks = nova.tree.blocks(ctx)
    local last = blocks[#blocks]
    if not last or last.to ~= #info.input then return cands end
    for _, b in ipairs(blocks) do
      if b.aux or b.typo or b.pinned or (b.focused and b ~= last) then return cands end
    end
    -- 概览中多个词块共用编号，聚焦时只有当前词块占用编号。
    local limit = nova.candidates and nova.candidates.page_size
      and nova.candidates.page_size(ctx) or 9
    if not last.focused then
      for _, b in ipairs(blocks) do
        if b ~= last and b.overview then limit = limit - #(b.alts or {}) end
      end
    end
    if limit <= #(last.alts or {}) then return cands end

    local alts = {}
    for _, char in ipairs(matches) do
      alts[#alts+1] = {text=char, from=0, to=last.to}
    end
    nova.tree.add_alts(ctx, last.index, alts, {max_alts=limit, open_overview=true})
    return cands
  end,
}
