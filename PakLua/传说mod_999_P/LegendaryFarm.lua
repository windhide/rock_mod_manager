-- [恢复说明] 本文件由 bank/传说mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  local EXT = api.ext
  local LOG = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log") .. "/legend_farm.log"
  
  local function dlog(msg)
    pcall(function()
      local f = io.open(LOG, "a")
      if f then
        f:write(os.date("%m-%d %H:%M:%S ") .. msg .. "\n")
        f:close()
      end
    end)
  end
  
  dlog("==== LF\228\188\154\232\175\157\229\188\128\229\167\139 ====")
  local once = {}
  
  local function once_beacon(key, msg)
    if once[key] then
      return
    end
    once[key] = true
    beacon("LF " .. msg, true)
  end
  
  local function try(fn)
    local ok, r = pcall(fn)
    if ok then
      return r
    end
    return nil
  end
  
  local function battle_main()
    return try(function()
      local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
      return BU.GetMainWindow()
    end)
  end
  
  local function in_battle()
    return true == try(function()
      return _G.BattleManager:IsInBattle() == true
    end)
  end
  
  local function is_beast()
    return true == try(function()
      local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
      return BU.IsBeastTeam() == true
    end)
  end
  
  local function enemy_pets()
    return try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_ENEMY)
      return team and team.pets or {}
    end) or {}
  end
  
  local function seal_count()
    return try(function()
      local id = _G.NRCModuleManager:DoCmd(_G.LegendaryBattleModuleCmd.GetLegendaryTicketIDAndNum)
      if not id then
        return nil
      end
      local it = _G.NRCModuleManager:DoCmd(_G.BagModuleCmd.GetBagItemByID, id)
      return it and it.num or 0
    end)
  end
  
  local function change_op(type_num)
    try(function()
      local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
      _G.BattleEventCenter:Dispatch(BE.CHANGE_OPERATE_TYPE, type_num, true)
    end)
  end
  
  local function sub_panel(bm, op)
    return try(function()
      return bm:GetSubPanel(op)
    end)
  end
  
  local function input_open()
    return true == try(function()
      local bm = battle_main()
      if not bm or bm.isShowing ~= true or true == bm._inPanelChanging then
        return false
      end
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local fields = {
        [Benum.Operation.ENUM_SKILL] = "SkillPanel",
        [Benum.Operation.ENUM_CATCH] = "BallOperation",
        [Benum.Operation.ENUM_ITEM] = "ItemPanel",
        [Benum.Operation.ENUM_CHANGE] = "ChangeDicePanel"
      }
      local field = fields[bm._curOperateType]
      if nil == field then
        return false
      end
      local p = bm[field]
      if nil ~= p then
        local okv, vis = pcall(function()
          return p:IsVisible()
        end)
        if okv and false == vis then
          return false
        end
      end
      return true
    end)
  end
  
  local function restraint_mult(ent)
    local m = try(function()
      local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local r = BU:GetSkillRestraint(ent)
      local T = Benum.TypeRestraint
      if r == T.ENUM_RESTRAINT_DOUBLE then
        return 3.5
      elseif r == T.ENUM_RESTRAINT then
        return 2
      elseif r == T.ENUM_WEAK then
        return 0.5
      elseif r == T.ENUM_WEAK_DOUBLE then
        return 0.25
      end
      return 1
    end)
    return type(m) == "number" and m or 1
  end
  
  local function skill_id_of(s)
    return try(function()
      return s.skillData and s.skillData.skill_id or s.skill_id
    end)
  end
  
  local function skill_power(sid, ent)
    if nil ~= ent then
      local hd = try(function()
        return ent:GetHighestDamage()
      end)
      if type(hd) == "number" and hd > 0 then
        return hd
      end
    end
    local dam = 0
    local conf = try(function()
      return _G.DataConfigManager:GetSkillConf(sid, true)
    end)
    if type(conf) == "table" then
      pcall(function()
        local dp = conf.dam_para
        if type(dp) == "table" and dp[1] then
          dam = tonumber(dp[1]) or 0
        end
      end)
    end
    if nil ~= ent then
      dam = dam * restraint_mult(ent)
    end
    return dam
  end
  
  local function skill_score(sid, ent)
    local gate = 0
    local conf = try(function()
      return _G.DataConfigManager:GetSkillConf(sid, true)
    end)
    if type(conf) == "table" and 1 == conf.Skill_Type then
      gate = 100000
    end
    return gate + skill_power(sid, ent)
  end
  
  local function my_pet_skills()
    return try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_TEAM)
      local pets = team and team.pets or {}
      local fallback
      for _, pet in pairs(pets) do
        local onfield
        pcall(function()
          onfield = pet.card and pet.card:IsExistAtField()
        end)
        local got
        pcall(function()
          local sc = pet.skillComponent
          if sc and sc.skills then
            got = {}
            for _, s in pairs(sc.skills) do
              got[#got + 1] = s
            end
          end
        end)
        if got and #got > 0 then
          if true == onfield then
            return got
          end
          fallback = fallback or got
        end
      end
      return fallback
    end)
  end
  
  local function click_boss()
    return true == try(function()
      local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
      for _, e in pairs(enemy_pets()) do
        local _, sel = pcall(function()
          return e.card and e.card:IsCanSelect()
        end)
        if true == sel then
          _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_PET, e)
          return true
        end
      end
      return false
    end)
  end
  
  local ST = {
    run = false,
    in_field = false,
    waiting_reentry = nil,
    last_progress = 0,
    fought = false,
    battle_t0 = 0,
    rounds = 0,
    skill_t = nil,
    press_last = nil
  }
  
  local function mark()
    ST.last_progress = os.clock()
  end
  
  local function wsw_off()
    pcall(function()
      local p = (type(os) == "table" and type(os.getenv) == "function" and os.getenv("USERPROFILE") or "C:/Users/WindH") .. "/Desktop/rocomods/config/WebSwitches.txt"
      local f = io.open(p, "r")
      local txt = ""
      if f then
        txt = f:read("*a") or ""
        f:close()
      end
      local out, got = {}, false
      for line in (txt .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
        if line:match("^%s*legend%s*=") then
          out[#out + 1] = "legend=0"
          got = true
        elseif "" ~= line then
          out[#out + 1] = line
        end
      end
      if not got then
        out[#out + 1] = "legend=0"
      end
      local g = io.open(p, "w")
      if g then
        g:write(table.concat(out, "\r\n") .. "\r\n")
        g:close()
      end
    end)
  end
  
  local function stop_run(why)
    ST.run = false
    wsw_off()
    show_tip("\228\188\160\232\175\180\230\140\145\230\136\152\232\135\170\229\138\168\229\129\156: " .. why .. " \226\134\146 \231\189\145\233\161\181\229\188\128\229\133\179\232\135\170\229\138\168\229\133\179")
    beacon("LF \229\129\156: " .. why, true)
    dlog("\229\129\156: " .. why)
    pcall(flush)
  end
  
  local function press_skill()
    if not input_open() then
      return false
    end
    local skills = my_pet_skills()
    if not skills or 0 == #skills then
      return false
    end
    local best, best_sc = nil, -1
    for _, sk in ipairs(skills) do
      local sid = skill_id_of(sk)
      if sid then
        local sc = skill_score(sid, sk)
        if best_sc < sc then
          best, best_sc = sk, sc
        end
      end
    end
    if not best then
      return false
    end
    local ok = pcall(function()
      local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
      _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, best)
    end)
    if ok then
      ST.fought = true
      ST.skill_t = os.clock()
      dlog(string.format("\230\138\128\232\131\189 skill_id=%s score=%.0f n=%d", tostring(skill_id_of(best)), best_sc, #skills))
    end
    return true == ok
  end
  
  local dlg_last = 0
  
  local function panel_showing(p)
    if not p then
      return false
    end
    return true == try(function()
      local okc, closing = pcall(function()
        return p.isClosing
      end)
      if okc and true == closing then
        return false
      end
      local oke, en = pcall(function()
        return p.enableView
      end)
      if oke and nil ~= en then
        return true == en
      end
      local okv, vis = pcall(function()
        return p:GetVisibility()
      end)
      return okv and nil ~= vis and vis ~= UE4.ESlateVisibility.Collapsed
    end)
  end
  
  local function get_dialog(name)
    return try(function()
      local tm = _G.NRCModuleManager:GetModule("TipsModule")
      if not tm or not tm:HasPanel(name) then
        return nil
      end
      return tm:GetPanel(name)
    end)
  end
  
  local function click_dialog_ok(name)
    try(function()
      local dlg = get_dialog(name)
      if not panel_showing(dlg) then
        return
      end
      if os.clock() - dlg_last < 1.4 then
        return
      end
      dlg_last = os.clock()
      local okm, donem = pcall(function()
        return dlg:OnClickOkButton(true)
      end)
      if (not okm or false == donem) and dlg.BtnOk and dlg.BtnOk:IsVisible() and dlg.BtnOk.NxButton then
        dlg.BtnOk.NxButton.OnClicked:Broadcast()
      end
      dlog("\229\188\185\231\170\151OK(" .. name .. "): OnClickOkButton=" .. tostring(okm and donem))
      beacon("LF \229\188\185\231\170\151\229\183\178\231\130\185OK")
    end)
  end
  
  local confirm_sent_n = 0
  local confirm_last = 0
  
  local function try_recover_confirm()
    local bum = try(function()
      return _G.NRCModuleManager:GetModule("BattleUIModule")
    end)
    local p = try(function()
      if bum and bum:HasPanel("Pet_RecoveryTime") then
        return bum:GetPanel("Pet_RecoveryTime")
      end
    end)
    if not p or not panel_showing(p) then
      return false
    end
    if os.clock() - confirm_last < 2.0 then
      return true
    end
    local list = try(function()
      return p.ItemList
    end) or {}
    local GT_BAG = try(function()
      return _G.Enum.GoodsType.GT_BAGITEM
    end)
    local pick, pick_i
    for i, it in ipairs(list) do
      if GT_BAG and it.itemType == GT_BAG then
        pick, pick_i = it, i
        break
      end
    end
    if not pick then
      stop_run("\231\161\174\232\174\164\233\157\162\230\157\191\230\151\160\229\165\145\231\186\166\229\141\176\232\174\176\233\161\185(\229\143\170\229\137\169\230\152\159\232\138\146) \226\128\148 \232\175\183\228\186\186\229\183\165\229\164\132\231\144\134")
      return true
    end
    if (tonumber(pick.ConsumeNum) or 0) > (tonumber(pick.BagNum) or 0) then
      stop_run("\229\165\145\231\186\166\229\141\176\232\174\176\230\149\176\233\135\143\228\184\141\232\182\179(\233\157\162\230\157\191\231\186\162\229\173\151\230\128\129) \226\128\148 \232\175\183\228\186\186\229\183\165\229\164\132\231\144\134")
      return true
    end
    confirm_last = os.clock()
    confirm_sent_n = confirm_sent_n + 1
    if confirm_sent_n > 8 then
      stop_run("\230\141\149\230\141\137\231\161\174\232\174\164\230\142\168\232\191\1558\230\172\161\233\157\162\230\157\191\228\187\141\229\156\168 \226\128\148 \232\175\183\228\186\186\229\183\165\229\164\132\231\144\134")
      return true
    end
    local ok, err = pcall(function()
      p:SelectPetRecoverTime(pick_i - 1, pick)
      p:Confirm()
    end)
    dlog(string.format("\230\141\149\230\141\137\231\161\174\232\174\164#%d \229\141\176\232\174\176id=%s \230\182\136\232\128\151=%s \230\140\129\230\156\137=%s ok=%s err=%s", confirm_sent_n, tostring(pick.itemId), tostring(pick.ConsumeNum), tostring(pick.BagNum), tostring(ok), tostring(err)))
    if ok then
      beacon("LF \230\141\149\230\141\137\231\161\174\232\174\164#" .. confirm_sent_n .. " (\229\141\176\232\174\176id=" .. tostring(pick.itemId) .. ")", true)
    end
    return true
  end
  
  local settle_last = 0
  
  local function close_settlement()
    if os.clock() - settle_last < 2.0 then
      return false
    end
    local did = try(function()
      local pm = _G.NRCPanelManager
      if not pm or type(pm.panelDict) ~= "table" then
        return false
      end
      for _, m in pairs(pm.panelDict) do
        for pname, plist in pairs(m) do
          local pn = tostring(pname)
          if pn:find("LegendaryBattleClose", 1, true) or pn:find("ItemRewards", 1, true) then
            for i = 1, #(plist or {}) do
              local inst = plist[i] and plist[i].inst
              if inst and panel_showing(inst) and type(inst.OnCloseBtnClick) == "function" then
                settle_last = os.clock()
                pcall(function()
                  inst:OnCloseBtnClick()
                end)
                dlog("\231\187\147\231\174\151\229\188\185\231\170\151\229\133\179\233\151\173: " .. pn)
                beacon("LF \231\187\147\231\174\151\229\188\185\231\170\151\229\183\178\229\133\179: " .. pn, true)
                return true
              end
            end
          end
        end
      end
      return false
    end)
    if did then
      return true
    end
    return false
  end
  
  local succ_clicks = 0
  local tryagain_at
  
  local function find_succ_panel()
    return try(function()
      local pm = _G.NRCPanelManager
      if not pm or type(pm.panelDict) ~= "table" then
        return nil
      end
      for _, m in pairs(pm.panelDict) do
        for pname, plist in pairs(m) do
          if tostring(pname):find("CatchSucc", 1, true) then
            for i = 1, #(plist or {}) do
              local inst = plist[i] and plist[i].inst
              if inst and type(inst.OnTryAgainBtnClick) == "function" then
                return inst
              end
            end
          end
        end
      end
      return nil
    end)
  end
  
  local function step_succ()
    local p = find_succ_panel()
    if not p or not panel_showing(p) then
      return false
    end
    local d1 = get_dialog("UMG_Dialog")
    if panel_showing(d1) then
      return false
    end
    if tryagain_at and os.clock() - tryagain_at < 8 then
      return false
    end
    local btn_visible = try(function()
      if p.TryAgain_Btn == nil then
        return true
      end
      return p.TryAgain_Btn:IsVisible() ~= false
    end)
    if false == btn_visible then
      once_beacon("nobtn", "CatchSucc\229\156\168\228\189\134\229\134\141\230\136\152\230\140\137\233\146\174\228\184\141\229\143\175\232\167\129(\232\174\191\229\174\162/\230\142\165\231\174\161\230\128\129?) \226\128\148 \228\184\141\231\130\185")
      return false
    end
    local sc = seal_count()
    if 0 == sc then
      stop_run("\229\165\145\231\186\166\229\141\176\232\174\176\229\183\178\231\148\168\229\174\140(\229\137\1690) \226\128\148 \232\135\170\229\138\168\229\129\156 \230\156\172\232\189\174=" .. tostring(ST.rounds))
      return true
    end
    succ_clicks = succ_clicks + 1
    if succ_clicks > 2 then
      stop_run(string.format("\229\134\141\230\136\152\230\142\168\232\191\1552\230\172\161\230\151\160\230\150\176\230\136\152\230\150\151(\230\156\141\229\138\161\229\153\168\230\139\146?) \230\156\172\232\189\174=%d", ST.rounds))
      return true
    end
    tryagain_at = os.clock()
    ST.waiting_reentry = os.clock()
    local ok = pcall(function()
      p:OnTryAgainBtnClick()
    end)
    dlog("\229\134\141\230\172\161\230\140\145\230\136\152#" .. succ_clicks .. " \229\141\176\232\174\176\229\137\169" .. tostring(sc) .. ": ok=" .. tostring(ok))
    beacon("LF \229\134\141\230\172\161\230\140\145\230\136\152#" .. succ_clicks .. " (\229\141\176\232\174\176\229\137\169" .. tostring(sc) .. ") ok=" .. tostring(ok), true)
    return true
  end
  
  local ball_sel_t, throw_sent
  local direct_n = 0
  local catch_phase_t0
  
  local function ball_name(conf_id)
    return try(function()
      local c = _G.DataConfigManager:GetBagItemConf(conf_id)
      return c and c.name or tostring(conf_id)
    end) or tostring(conf_id)
  end
  
  local function direct_catch_throw()
    if throw_sent and os.clock() - throw_sent < 10 then
      return true
    end
    throw_sent = nil
    if os.clock() - (ball_sel_t or 0) < 3.0 then
      return true
    end
    local ok, err = pcall(function()
      local pl = _G.BattleManager.battlePawnManager.TeamatePlayer
      local items = pl and pl.itemInfo or {}
      local BI_BALL = _G.ProtoEnum.BagItemType.BI_PET_BALL
      local tempId
      pcall(function()
        tempId = _G.DataConfigManager:GetLegendaryGlobalConfig("temp_ball_id").num
      end)
      local ballId, firstId
      for _, v in ipairs(items) do
        if v.item_type == BI_BALL and (v.num or 0) > 0 then
          firstId = firstId or v.item_id
          if tempId and v.item_conf_id == tempId then
            ballId = v.item_id
            break
          end
        end
      end
      ballId = ballId or firstId
      if not ballId then
        error("itemInfo\230\151\160\229\143\175\231\148\168\231\144\131")
      end
      local bossId
      for _, e in pairs(enemy_pets()) do
        local _, pid = pcall(function()
          return e.card.petInfo.battle_inside_pet_info.pet_id
        end)
        if pid then
          bossId = pid
          break
        end
      end
      if not bossId then
        error("\232\175\187\228\184\141\229\136\176boss pet_id")
      end
      local BNM = _G.BattleManager.battleNetManager
      local req = BNM:BuildBattleCmdPushbackReq()
      req.req_type = _G.ProtoEnum.BATTLE_REQ_TYPE.CMD_CATCH_PET
      table.insert(req.req, {
        req_type = _G.ProtoEnum.BATTLE_REQ_TYPE.CMD_CATCH_PET,
        catch_pet = {item_id = ballId, monster_id = bossId}
      })
      BNM:SendBattleCmdPushbackReq(req)
      throw_sent = os.clock()
      direct_n = direct_n + 1
      dlog(string.format("\231\155\180\229\143\145\230\141\149\230\141\137#%d ball=%s boss=%s", direct_n, tostring(ballId), tostring(bossId)))
      beacon("LF \231\155\180\229\143\145\230\141\149\230\141\137#" .. direct_n .. " ball=" .. tostring(ballId), true)
    end)
    if not ok then
      ball_sel_t = os.clock()
      once_beacon("dcerr", "\231\155\180\229\143\145\230\141\149\230\141\137\229\164\177\232\180\165: " .. tostring(err))
    end
    return ok
  end
  
  local function step_ball()
    if not input_open() then
      return false
    end
    local Benum = try(function()
      return require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
    end)
    local bm = battle_main()
    if not Benum or not bm then
      return false
    end
    if bm._curOperateType ~= Benum.Operation.ENUM_CATCH then
      change_op(Benum.Operation.ENUM_CATCH)
      return true
    end
    local bp = try(function()
      return bm.BallOperation or bm:GetSubPanel(Benum.Operation.ENUM_CATCH)
    end)
    local bvis = try(function()
      return bp and bp:IsVisible()
    end)
    if not bp or false == bvis then
      if not catch_phase_t0 then
        catch_phase_t0 = os.clock()
        dlog("\231\144\131\233\157\162\230\157\191\228\184\141\229\143\175\232\175\187, 4s\229\144\142\231\155\180\229\143\145\229\133\156\229\186\149")
      end
      if os.clock() - catch_phase_t0 > 4.0 then
        return direct_catch_throw()
      end
      return true
    end
    local balls = try(function()
      return bp.Balls
    end) or {}
    local it, bd = balls[1], balls[1] and balls[1].ballData
    if not it or not bd then
      if not catch_phase_t0 then
        catch_phase_t0 = os.clock()
        dlog("\231\144\131\230\160\188\228\184\141\229\143\175\232\175\187, 4s\229\144\142\231\155\180\229\143\145\229\133\156\229\186\149")
      end
      if os.clock() - catch_phase_t0 > 4.0 then
        return direct_catch_throw()
      end
      return true
    end
    catch_phase_t0 = nil
    if throw_sent then
      if not input_open() then
        throw_sent = nil
        ball_sel_t = nil
        dlog("\230\138\149\230\142\183\229\183\178\229\143\151\231\144\134(\231\149\140\233\157\162\230\148\182\229\156\186), \231\173\137\230\141\149\230\141\137\231\187\147\230\158\156")
        return false
      end
      if os.clock() - throw_sent > 6 then
        throw_sent = nil
        ball_sel_t = nil
        dlog("\230\138\149\230\142\1836s\228\187\141\229\143\175\230\147\141\228\189\156=\231\156\159\229\164\177\232\180\165, \233\135\141\232\181\176\233\128\137\231\144\131")
      end
      return true
    end
    if ball_sel_t then
      if os.clock() - ball_sel_t < 0.4 then
        return true
      end
      ball_sel_t = nil
      throw_sent = os.clock()
      local okp = click_boss()
      dlog("\231\130\185boss\230\138\149\230\142\183 ok=" .. tostring(okp) .. " ball=" .. ball_name(bd.conf_id))
      return true
    end
    local okc = pcall(function()
      it:SelectCatchBall()
    end)
    if not okc then
      pcall(function()
        it:OnItemPressed()
      end)
      pcall(function()
        it:OnItemRelease()
      end)
    end
    ball_sel_t = os.clock()
    dlog("\233\128\137\231\144\131(\233\157\162\230\157\1911): " .. ball_name(bd.conf_id) .. "(" .. tostring(bd.conf_id) .. ") ok=" .. tostring(okc))
    return true
  end
  
  local skip_n = 0
  local skip_t = 0
  
  local function skip_opening()
    if skip_n >= 3 or os.clock() - skip_t < 1.5 then
      return
    end
    skip_t = os.clock()
    skip_n = skip_n + 1
    local ok = pcall(function()
      _G.BattleNetManager:SendBattleSkipWaitLoadReq()
    end)
    dlog("\232\183\179\232\191\135\229\188\128\229\156\186#" .. skip_n .. " ok=" .. tostring(ok))
  end
  
  local diag_last = 0
  
  local function diag_beat()
    local now = os.clock()
    if now - diag_last < 10 then
      return
    end
    diag_last = now
    once_beacon("diag", "\230\136\152\230\150\151\232\175\187\229\143\150false\232\181\176\231\187\147\231\174\151\229\133\156\229\186\149, \230\175\14310s\232\175\138\230\150\173\232\191\155log")
    local t = {}
    
    local function add(k, f)
      t[#t + 1] = k .. "=" .. tostring(try(f))
    end
    
    add("IsInBattle()", function()
      return _G.BattleManager:IsInBattle()
    end)
    add("isInBattle\229\173\151\230\174\181", function()
      return _G.BattleManager.isInBattle
    end)
    add("stateFsm", function()
      return _G.BattleManager.stateFsm ~= nil
    end)
    add("bstate", function()
      return _G.BattleManager.battle_brief and _G.BattleManager.battle_brief.battle_state
    end)
    add("btype", function()
      return _G.BattleManager.battle_brief and _G.BattleManager.battle_brief.battle_type
    end)
    add("beast", is_beast)
    add("op", function()
      local bm = battle_main()
      return bm and bm._curOperateType
    end)
    add("showing", function()
      local bm = battle_main()
      return bm and bm.isShowing
    end)
    local d2 = get_dialog("UMG_Dialog2")
    add("d2\229\156\168", function()
      return nil ~= d2
    end)
    add("d2en", function()
      return d2 and d2.enableView
    end)
    local d1 = get_dialog("UMG_Dialog")
    add("d1\229\156\168", function()
      return nil ~= d1
    end)
    add("d1en", function()
      return d1 and d1.enableView
    end)
    add("\231\161\174\232\174\164\233\157\162\230\157\191\229\156\168", function()
      local bum = _G.NRCModuleManager:GetModule("BattleUIModule")
      return bum and bum:HasPanel("Pet_RecoveryTime")
    end)
    add("\231\161\174\232\174\164\233\157\162\230\157\191\230\128\129", function()
      local bum = _G.NRCModuleManager:GetModule("BattleUIModule")
      local rp = bum and bum:HasPanel("Pet_RecoveryTime") and bum:GetPanel("Pet_RecoveryTime")
      if not rp then
        return "nil"
      end
      return string.format("show=%s list=%s sel=%s/%s", tostring(panel_showing(rp)), tostring(rp.ItemList and #rp.ItemList), tostring(rp.SelectItem and rp.SelectItem.itemId), tostring(rp.SelectItem and rp.SelectItem.itemType))
    end)
    t[#t + 1] = string.format("fought=%s \232\183\157\228\184\138\232\191\155\229\177\149=%.0fs", tostring(ST.fought), now - ST.last_progress)
    dlog("\232\175\138\230\150\173: " .. table.concat(t, " "))
  end
  
  local function run_settlement()
    if step_succ() then
      return true
    end
    if try_recover_confirm() then
      return true
    end
    local d2 = get_dialog("UMG_Dialog2")
    if d2 and panel_showing(d2) then
      once_beacon("d2seen", "UMG_Dialog2\229\156\168\229\177\143(\233\157\158\233\162\132\230\156\159\232\183\175\229\190\132, \229\143\170\232\174\176\229\189\149\228\184\141\229\138\168)")
    end
    if tryagain_at and os.clock() - tryagain_at < 25 then
      local d1 = get_dialog("UMG_Dialog")
      if panel_showing(d1) then
        click_dialog_ok("UMG_Dialog")
        return true
      end
    end
    if close_settlement() then
      return true
    end
    return false
  end
  
  local nosig_t0
  
  local function tick()
    if not ST.run then
      return
    end
    if os.clock() - ST.last_progress > 120 then
      stop_run("120s\230\151\160\232\191\155\229\177\149(\231\149\140\233\157\162\229\141\161\229\156\168\230\156\170\231\159\165\230\128\129?), \232\175\183\228\186\186\229\183\165\230\142\165\231\174\161")
      return
    end
    local infield = in_battle() and is_beast()
    if not infield then
      ST.in_field = false
      if ST.waiting_reentry and os.clock() - ST.waiting_reentry > 25 then
        stop_run(string.format("\229\134\141\230\136\152\229\144\14225s\230\136\152\230\150\151\230\156\170\230\142\165\231\187\173(\230\172\161\230\149\176/\229\141\176\232\174\176\232\128\151\229\176\189?) \230\156\172\232\189\174=%d", ST.rounds))
        return
      end
      if ST.fought then
        if run_settlement() then
          nosig_t0 = nil
          mark()
          return
        end
        nosig_t0 = nosig_t0 or os.clock()
        if os.clock() - nosig_t0 > 90 then
          stop_run("\230\136\152\230\150\151\232\175\187\229\143\150false\228\184\14890s\230\151\160\231\187\147\231\174\151\233\157\162\230\157\191\228\191\161\229\143\183(\230\136\152\230\150\151\229\183\178\230\149\163\229\156\186?) \230\156\172\232\189\174=" .. tostring(ST.rounds))
          return
        end
      end
      diag_beat()
      return
    end
    nosig_t0 = nil
    if not ST.in_field then
      if ST.rounds > 0 and ST.fought and os.clock() - ST.battle_t0 < 10 then
        ST.in_field = true
        dlog("\230\136\152\230\150\151\232\175\187\229\143\150\230\138\150\229\138\168\229\155\158\229\156\186, \231\138\182\230\128\129\228\191\157\231\149\153")
      else
        ST.in_field = true
        ST.waiting_reentry = nil
        ST.battle_t0 = os.clock()
        ST.fought = false
        ST.skill_t = nil
        ST.press_last = nil
        succ_clicks = 0
        skip_n = 0
        confirm_sent_n = 0
        confirm_last = 0
        direct_n = 0
        ball_sel_t = nil
        throw_sent = nil
        catch_phase_t0 = nil
        ST.rounds = ST.rounds + 1
        dlog("==== \228\188\160\232\175\180\230\136\152\230\150\151#" .. ST.rounds .. " \232\191\155\229\156\186 ====")
        beacon("LF \228\188\160\232\175\180\230\136\152\230\150\151#" .. ST.rounds, true)
      end
    end
    if ST.in_field and tryagain_at and os.clock() - tryagain_at > 2 then
      local sp = find_succ_panel()
      if not sp or not panel_showing(sp) then
        tryagain_at = nil
        ST.waiting_reentry = nil
        ST.battle_t0 = os.clock()
        ST.fought = false
        ST.skill_t = nil
        ST.press_last = nil
        succ_clicks = 0
        confirm_sent_n = 0
        confirm_last = 0
        direct_n = 0
        ball_sel_t = nil
        throw_sent = nil
        catch_phase_t0 = nil
        ST.rounds = ST.rounds + 1
        dlog("==== \228\188\160\232\175\180\230\136\152\230\150\151#" .. ST.rounds .. " \230\151\160\231\188\157\230\142\165\231\187\173\232\191\155\229\156\186 ====")
        beacon("LF \228\188\160\232\175\180\230\136\152\230\150\151#" .. ST.rounds .. "(\230\151\160\231\188\157)", true)
      end
    end
    if run_settlement() then
      mark()
      return
    end
    local op = try(function()
      local bm = battle_main()
      return bm and bm._curOperateType
    end)
    local Benum = try(function()
      return require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
    end)
    if Benum and Benum.Operation and op == Benum.Operation.ENUM_CATCH then
      if step_ball() then
        mark()
      end
      return
    end
    local now = os.clock()
    local cool_ok = (nil == ST.skill_t or now - ST.skill_t >= 6.0) and (nil == ST.press_last or now - ST.press_last >= 1.5)
    if cool_ok and press_skill() then
      ST.press_last = now
      mark()
      return
    end
    if ST.skill_t and now - ST.skill_t >= 0.6 and now - ST.skill_t < 6.0 then
      if click_boss() then
        dlog("\231\130\185boss(\230\138\128\232\131\189\231\155\174\230\160\135)")
        ST.skill_t = nil
      end
      mark()
      return
    end
    if os.clock() - ST.battle_t0 < 10 then
      skip_opening()
    end
  end
  
  EXT.ticks[#EXT.ticks + 1] = tick
  local WSW = (type(os) == "table" and type(os.getenv) == "function" and os.getenv("USERPROFILE") or "C:/Users/WindH") .. "/Desktop/rocomods/config/WebSwitches.txt"
  
  local function web_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("legend%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  
  local function lf_set(run)
    ST.run = run
    if ST.run then
      ST.in_field = false
      ST.waiting_reentry = nil
      ST.last_progress = os.clock()
      ST.rounds = 0
      ST.fought = false
      ST.skill_t = nil
      ST.press_last = nil
      once = {}
      confirm_sent_n = 0
      succ_clicks = 0
      tryagain_at = nil
      nosig_t0 = nil
      diag_last = 0
      show_tip("\228\188\160\232\175\180\230\140\145\230\136\152\232\135\170\229\138\168\229\136\183\229\144\175\229\138\168 (\231\189\145\233\161\181\229\188\128\229\133\179 \229\133\179)")
      beacon("LF \229\144\175\229\138\168 (\230\151\165\229\191\151=" .. LOG .. ")", true)
    else
      show_tip("\228\188\160\232\175\180\230\140\145\230\136\152\232\135\170\229\138\168\229\136\183\229\183\178\229\133\179 (\230\156\172\232\189\174=" .. tostring(ST.rounds) .. ")")
      beacon("LF \231\189\145\233\161\181\229\133\179: rounds=" .. tostring(ST.rounds), true)
    end
    pcall(flush)
  end
  
  local web_n = 0
  EXT.ticks[#EXT.ticks + 1] = function()
    web_n = web_n + 1
    if 1 ~= web_n % 30 then
      return
    end
    local v = web_flag()
    if nil == v or "1" == v == ST.run then
      return
    end
    lf_set("1" == v)
  end
  beacon("LF LegendaryFarm v1.7 installed: \231\189\145\233\161\181dock\229\188\128\229\133\179\230\142\167\229\136\182; \228\188\160\232\175\180\230\140\145\230\136\152\232\135\170\229\138\168\229\136\183(\230\156\128\233\171\152\228\188\164\226\134\146\230\141\149\230\141\137\231\161\174\232\174\164\231\155\180\229\143\145\226\134\146\229\186\143\229\143\1831\231\144\131\226\134\146\229\134\141\230\172\161\230\140\145\230\136\152\229\190\170\231\142\175); \230\151\165\229\191\151=" .. LOG, true)
  return true
end

return M
