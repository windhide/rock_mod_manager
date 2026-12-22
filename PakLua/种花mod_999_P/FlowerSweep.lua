-- [恢复说明] 本文件由 bank/种花mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  local EXT = api.ext
  local CFG = {
    ball = "",
    rec_idx = 1,
    need = 20,
    blue_v = 16,
    purple_v = 35,
    escape_shiny = 1,
    escape_mut = "1,8",
    max_catch = 0,
    pace = "normal",
    arm_to = 300,
    fight_to = 150,
    catch_to = 90,
    restart_to = 15,
    engage_to = 12,
    escape_to = 15,
    legend_blue_need = 40,
    legend_week_max = 3,
    legend_force = "auto"
  }
  local CFG_PATH = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log"):gsub("/log$", "") .. "/config/FlowerSweep.txt"
  local cfg_sig
  
  local function cfg_load()
    local okf, f = pcall(io.open, CFG_PATH, "r")
    if not okf or not f then
      return
    end
    local txt = f:read("*a") or ""
    f:close()
    if txt == cfg_sig then
      return
    end
    cfg_sig = txt
    for raw in txt:gmatch("[^\r\n]+") do
      local line = raw:gsub("^%s+", ""):gsub("%s+$", "")
      if #line > 0 and line:sub(1, 1) ~= "#" then
        local k, v = line:match("^([%w_]+)%s*=%s*(.-)%s*$")
        v = (v:match("^(.-)%s*#") or v):gsub("%s+$", "")
        if k and nil ~= CFG[k] then
          if type(CFG[k]) == "number" then
            local n = tonumber(v)
            if n then
              CFG[k] = n
            end
          else
            CFG[k] = v
          end
        end
      end
    end
    beacon(string.format("FS cfg: ball=%s rec_idx=%s escape_shiny=%s mut=%s pace=%s", "" ~= CFG.ball and CFG.ball or "auto", tostring(CFG.rec_idx), tostring(CFG.escape_shiny), tostring(CFG.escape_mut), CFG.pace))
  end
  
  pcall(cfg_load)
  local PACE = {
    fast = 0.55,
    normal = 1.0,
    slow = 1.7
  }
  
  local function gauss(mu, sigma)
    local u1 = math.random()
    if u1 < 1.0E-9 then
      u1 = 1.0E-9
    end
    local z = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * math.random())
    if z > 2.5 then
      z = 2.5
    elseif z < -2.5 then
      z = -2.5
    end
    return mu + sigma * z
  end
  
  local function wait(sec, sigma)
    local d = gauss(sec, sigma or sec * 0.35)
    if math.random() < 0.06 then
      d = d + gauss(sec * 1.2, sec * 0.5)
    end
    return d * (PACE[CFG.pace] or 1.0)
  end
  
  local ST = {
    state = "IDLE",
    paused_from = nil,
    t_enter = 0,
    next_act = 0,
    arm_t = 0,
    battles = 0,
    catches = 0,
    shiny_met = 0,
    shiny_pop = 0,
    shiny_caught = false,
    escape_reason = nil,
    mut = nil,
    finish = nil,
    enter_seen = false,
    catch_seen = false,
    rec_done = false,
    btn_dumped = false,
    restart_t = 0,
    engage_tries = 0,
    last_cast = 0,
    pet_skill_idx = 0,
    skill_dumped = false,
    ball_dumped = false,
    mut_dumped = false,
    cmd_seen = nil
  }
  
  local function try(fn, ...)
    local ok, r = pcall(fn, ...)
    if not ok then
      beacon("FS ERR: " .. tostring(r), true)
    end
    return ok, r
  end
  
  local function enter(state)
    ST.state = state
    ST.t_enter = os.clock()
  end
  
  local function summary()
    return string.format("%d\229\156\186/\230\141\149\230\141\137%d/\233\129\135\231\130\171\229\189\169%d/\229\135\186\229\188\130\232\137\178%d", ST.battles, ST.catches, ST.shiny_met, ST.shiny_pop)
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
        if line:match("^%s*flower%s*=") then
          out[#out + 1] = "flower=0"
          got = true
        elseif "" ~= line then
          out[#out + 1] = line
        end
      end
      if not got then
        out[#out + 1] = "flower=0"
      end
      local g = io.open(p, "w")
      if g then
        g:write(table.concat(out, "\r\n") .. "\r\n")
        g:close()
      end
    end)
  end
  
  local function stop_run(reason)
    enter("IDLE")
    wsw_off()
    beacon("FS STOP: " .. tostring(reason) .. " (" .. summary() .. ")", true)
    show_tip("\229\136\183\232\138\177\231\167\141\229\183\178\229\129\156(" .. summary() .. "): " .. tostring(reason) .. " \226\134\146 \231\189\145\233\161\181\229\188\128\229\133\179\232\135\170\229\138\168\229\133\179")
    pcall(flush)
  end
  
  local function pause(reason)
    if ST.state ~= "PAUSE" then
      ST.paused_from = ST.state
    end
    enter("PAUSE")
    beacon("FS PAUSE: " .. tostring(reason), true)
    show_tip("\229\136\183\232\138\177\231\167\141\229\183\178\230\154\130\229\129\156: " .. tostring(reason))
    pcall(flush)
  end
  
  local function battle_main()
    local ok, r = try(function()
      local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
      return BU.GetMainWindow()
    end)
    return ok and r or nil
  end
  
  local function in_battle()
    local ok, r = try(function()
      return _G.BattleManager:IsInBattle() == true
    end)
    return ok and true == r
  end
  
  local last_bui = 0
  
  local function sub_panel(bm, op)
    local okp, p = try(function()
      return bm:GetSubPanel(op)
    end)
    if okp then
      return p
    end
    return nil
  end
  
  local function change_op(type_num)
    try(function()
      local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
      _G.BattleEventCenter:Dispatch(BE.CHANGE_OPERATE_TYPE, type_num, true)
    end)
  end
  
  local function enemy_pets()
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_ENEMY)
      return team and team.pets or {}
    end)
    return ok and r or {}
  end
  
  local function enemy_mutation()
    for _, pet in ipairs(enemy_pets()) do
      local ok, r = try(function()
        local bc = pet.card.petInfo.battle_common_pet_info
        return bc and bc.mutation_type
      end)
      if ok and nil ~= r then
        return tonumber(r) or 0
      end
    end
    return nil
  end
  
  local function on_catch_page()
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local bm = battle_main()
      if not bm then
        return false
      end
      local _, cur = pcall(function()
        return bm._curOperateType
      end)
      if cur == Benum.Operation.ENUM_CATCH then
        return true
      end
      local _, vis = pcall(function()
        return bm.BallOperation and bm.BallOperation.IsVisible and bm.BallOperation:IsVisible()
      end)
      return true == vis
    end)
    return ok and true == r
  end
  
  local function is_shiny_mut(mut)
    if nil == mut or 0 == mut then
      return false
    end
    for w in tostring(CFG.escape_mut):gmatch("[^,]+") do
      local bit = tonumber(w)
      if bit and bit > 0 and 1 == math.floor(mut / bit) % 2 then
        return true
      end
    end
    return false
  end
  
  local function result_is_catch(res)
    local ok, r = pcall(function()
      return res == _G.ProtoEnum.BATTLE_RESULT_TYPE.TRUE_BATTLE_RESULT_WIN_CATCH
    end)
    return ok and true == r or 34 == res
  end
  
  local function hook_cache()
    local ok, BNM = pcall(function()
      return _G.BattleNetManager
    end)
    if not ok or type(BNM) ~= "table" or type(BNM.CacheNotify) ~= "function" then
      return false
    end
    if BNM.__fs_hook then
      return true
    end
    BNM.__fs_hook = true
    local orig = BNM.CacheNotify
    
    function BNM:CacheNotify(cmdId, notify, ...)
      pcall(function()
        local z = _G.ProtoCMD and _G.ProtoCMD.ZoneSvrCmd
        if not z then
          return
        end
        if cmdId == z.ZONE_BATTLE_ENTER_NOTIFY then
          local cfg1 = notify and notify.init_info and notify.init_info.battle_cfg_id
          ST.enter_seen = true
          if ST.state == "RESTART" or ST.state == "CHECK" then
            beacon("FS ENTER\233\128\154\231\159\165: battle_cfg=" .. tostring(type(cfg1) == "table" and cfg1[1] or cfg1), true)
          end
        elseif cmdId == z.ZONE_BATTLE_FINISH_NOTIFY then
          local si = notify and notify.settle_info
          if ST.state == "FIGHT" or ST.state == "CATCH" then
            ST.finish = {
              result = si and si.result or 0,
              t = os.clock()
            }
            beacon("FS \231\187\147\230\157\159\229\140\133: result=" .. tostring(ST.finish.result), true)
          end
        elseif ST.state == "RESTART" and not ST.cmd_seen then
          ST.cmd_seen = {}
        end
        if ST.cmd_seen and #ST.cmd_seen < 10 then
          ST.cmd_seen[#ST.cmd_seen + 1] = tostring(cmdId)
        end
      end)
      return orig(self, cmdId, notify, ...)
    end
    
    beacon("FlowerSweep: BattleNetManager.CacheNotify\229\183\178\230\140\130\233\146\169", true)
    return true
  end
  
  local hook_done = hook_cache()
  
  function api.ext.class_hooks.BattleNetManager()
    hook_done = hook_cache() or hook_done
  end
  
  local function hook_pet()
    local ok, PDM = pcall(function()
      return require("Data.Global.PlayerDataModel")
    end)
    if not ok or type(PDM) ~= "table" or type(PDM.AddPetData) ~= "function" then
      return false
    end
    if PDM.__fs_pet then
      return true
    end
    PDM.__fs_pet = true
    local orig = PDM.AddPetData
    
    function PDM:AddPetData(newPetData, ...)
      pcall(function()
        if ST.state == "CATCH" or ST.state == "RESTART" then
          ST.catch_seen = true
          beacon("FS AddPetData: conf=" .. tostring(newPetData and newPetData.base_conf_id) .. " lv=" .. tostring(newPetData and newPetData.level) .. " mut=" .. tostring(newPetData and newPetData.mutation_type), true)
          local pm = tonumber(newPetData and newPetData.mutation_type) or 0
          if 0 ~= pm and is_shiny_mut(pm) and not ST.shiny_caught then
            ST.shiny_caught = true
            ST.shiny_pop = ST.shiny_pop + 1
            beacon("FS \229\135\186\229\188\130\232\137\178!\229\133\165\229\140\133\229\174\160mutation=" .. pm .. " \226\134\146 \230\154\130\229\129\156\228\184\141\231\187\173\229\156\186", true)
          end
        end
      end)
      return orig(self, newPetData, ...)
    end
    
    beacon("FlowerSweep: PlayerDataModel.AddPetData\229\183\178\230\140\130\233\146\169(\230\141\149\230\141\137\230\136\144\229\138\159)", true)
    return true
  end
  
  local pet_hook_done = hook_pet()
  local dlg_last, dlg_stuck = 0, 0
  
  local function click_dialog_ok()
    try(function()
      local tm = _G.NRCModuleManager:GetModule("TipsModule")
      if not tm then
        return
      end
      if not tm:HasPanel("UMG_Dialog") then
        dlg_stuck = 0
        return
      end
      local dlg = tm:GetPanel("UMG_Dialog")
      local showing = false
      if dlg then
        local okv, vis = pcall(function()
          return dlg:GetVisibility()
        end)
        local okc, closing = pcall(function()
          return dlg.isClosing
        end)
        showing = okv and vis ~= UE4.ESlateVisibility.Collapsed and (not okc or true ~= closing)
      end
      if not showing then
        dlg_stuck = 0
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
      beacon("FS \229\188\185\231\170\151: \229\183\178\231\130\185OK")
      dlg_stuck = dlg_stuck + 1
      if dlg_stuck >= 8 then
        dlg_stuck = 0
        pause("\229\188\185\231\170\151\231\130\185\228\184\141\230\142\137(\231\150\145\228\188\188\228\189\147\229\138\155\228\184\141\232\182\179\230\143\144\231\164\186?), \232\175\183\230\137\139\229\138\168\231\156\139\228\184\128\231\156\188")
      end
    end)
  end
  
  local function skill_id_of(s)
    local _, sid = pcall(function()
      return s.skillData and s.skillData.skill_id or s.skill_id
    end)
    return sid
  end
  
  local function restraint_mult(ent)
    local okm, m = pcall(function()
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
    if okm and type(m) == "number" then
      return m
    end
    return 1
  end
  
  local function skill_power(sid, ent)
    if nil ~= ent then
      local okh, hd = pcall(function()
        return ent:GetHighestDamage()
      end)
      if okh and type(hd) == "number" and hd > 0 then
        return hd
      end
    end
    local dam = 0
    local okc, conf = pcall(function()
      return _G.DataConfigManager:GetSkillConf(sid, true)
    end)
    if okc and type(conf) == "table" then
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
    local okc, conf = pcall(function()
      return _G.DataConfigManager:GetSkillConf(sid, true)
    end)
    local gate = 0
    if okc and type(conf) == "table" and 1 == conf.Skill_Type then
      gate = 100000
    end
    return gate + skill_power(sid, ent)
  end
  
  local function my_pet_skills()
    local _, r = try(function()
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
            for _, sk in pairs(sc.skills) do
              got[#got + 1] = sk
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
    return r
  end
  
  local function press_skill()
    local bm = battle_main()
    if not bm then
      return false
    end
    local _, showing = pcall(function()
      return bm.isShowing
    end)
    local _, changing = pcall(function()
      return bm._inPanelChanging
    end)
    if true ~= showing or true == changing then
      return false
    end
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local _, cur = pcall(function()
        return bm._curOperateType
      end)
      if cur == Benum.Operation.ENUM_CATCH then
        ST.no_skill = 0
        return false
      end
      if cur ~= Benum.Operation.ENUM_SKILL then
        ST.no_skill = 0
        change_op(Benum.Operation.ENUM_SKILL)
        return false
      end
      local sp = sub_panel(bm, Benum.Operation.ENUM_SKILL)
      if not sp then
        return false
      end
      local okl, list = pcall(function()
        return sp:GetItemList()
      end)
      if not okl then
        list = {}
      end
      list = list or {}
      local n_skill = 0
      local best_it, best_s, best_score = nil, nil, -1
      for i = 1, #list do
        local it = list[i]
        local _, s = pcall(function()
          if not it then
            return nil
          end
          return it.skill or it.skillEntity
        end)
        if s then
          n_skill = n_skill + 1
          local _, usable = pcall(function()
            if it.Mask and it.Mask.IsVisible then
              return it.Mask:IsVisible() == false
            end
            return false ~= it.canCast
          end)
          if usable then
            local sc = skill_score(skill_id_of(s), s)
            if best_score < sc then
              best_it, best_s, best_score = it, s, sc
            end
          end
        end
      end
      if not ST.skill_dumped and n_skill > 0 then
        ST.skill_dumped = true
        local parts = {}
        for i = 1, #list do
          pcall(function()
            local s2 = not list[i] or list[i].skill or list[i].skillEntity
            if s2 then
              parts[#parts + 1] = string.format("%s(%.0f)", tostring(skill_id_of(s2)), skill_power(skill_id_of(s2), s2))
            end
          end)
        end
        beacon("FS \230\138\128\232\131\189\232\175\132\229\136\134(GetHighestDamage\195\151\229\133\139\229\136\182): " .. table.concat(parts, " "))
      end
      if best_it then
        local okc = pcall(function()
          best_it:_OnItemPressed()
          best_it:_OnItemRelease()
        end)
        okc = okc or pcall(function()
          best_it:OnItemClick()
        end)
        if not okc then
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          okc = pcall(function()
            _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, best_s)
          end)
        end
        beacon("FS \230\138\128\232\131\189: id=" .. tostring(skill_id_of(best_s)) .. " score=" .. tostring(best_score) .. " ok=" .. tostring(okc))
        ST.no_skill = 0
        return true
      end
      local skills = my_pet_skills()
      if skills and #skills > 0 then
        table.sort(skills, function(a, b)
          return skill_score(skill_id_of(a), a) > skill_score(skill_id_of(b), b)
        end)
        local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
        local s = skills[ST.pet_skill_idx % #skills + 1]
        ST.pet_skill_idx = ST.pet_skill_idx + 1
        local okd = pcall(function()
          _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, s)
        end)
        beacon("FS \230\138\128\232\131\189(\229\174\158\228\189\147\231\155\180\229\143\145): id=" .. tostring(skill_id_of(s)) .. " ok=" .. tostring(okd))
        ST.no_skill = 0
        return true
      end
      ST.no_skill = (ST.no_skill or 0) + 1
      return false
    end)
    return ok and true == r
  end
  
  local function ball_name(conf_id)
    local _, r = try(function()
      local c = _G.DataConfigManager:GetBagItemConf(conf_id)
      return c and c.name or nil
    end)
    return r
  end
  
  local function pick_recovery(bp)
    if ST.rec_done then
      return
    end
    local okr, cur = pcall(function()
      local d = bp.data
      return d and d.selectRecoveryItem
    end)
    beacon("FS \229\135\186\231\144\131: \233\157\162\230\157\191=" .. tostring(pcall(function()
      return bp:GetName()
    end) and "ok" or "?") .. " \229\189\147\229\137\141selectRecoveryItem=" .. tostring(cur))
    local oks = pcall(function()
      bp:SelectRecoveryItem(CFG.rec_idx)
    end)
    ST.rec_done = true
    beacon("FS \229\135\186\231\144\131: SelectRecoveryItem(" .. tostring(CFG.rec_idx) .. ")=" .. tostring(oks), true)
  end
  
  local legend_throw
  
  local function press_ball()
    local bm = battle_main()
    if not (bm and bm.isShowing) or bm._inPanelChanging then
      return false
    end
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      if not on_catch_page() then
        change_op(Benum.Operation.ENUM_CATCH)
        return false
      end
      local bp = bm.BallOperation or sub_panel(bm, Benum.Operation.ENUM_CATCH)
      if not bp then
        return false
      end
      local _, bvis = pcall(function()
        return bp:IsVisible()
      end)
      if false == bvis then
        return false
      end
      if ST.legend then
        return legend_throw(bp)
      end
      if not ST.rec_done then
        pick_recovery(bp)
        return false
      end
      
      local function throw_at(it, bd)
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
        ST.ball_sel_t = os.clock()
        beacon("FS \233\128\137\231\144\131: " .. tostring(ball_name(bd.conf_id)) .. "(" .. tostring(bd.conf_id) .. ") ok=" .. tostring(okc))
        return okc
      end
      
      local function throw_click_pet()
        local target
        for _, e in pairs(enemy_pets()) do
          local _, sel = pcall(function()
            return e.card and e.card:IsCanSelect()
          end)
          if true == sel then
            target = e
            break
          end
          target = target or e
        end
        if not target then
          return false
        end
        local okp = pcall(function()
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_PET, target)
        end)
        ST.throw_sent = os.clock()
        beacon("FS \231\130\185\231\178\190\231\129\181\230\138\149\231\144\131: guid=" .. tostring(target.card and target.card.guid) .. " ok=" .. tostring(okp), true)
        return true == okp
      end
      
      if ST.throw_sent then
        if os.clock() - ST.throw_sent > 6 then
          ST.throw_sent = nil
          ST.ball_sel_t = nil
        end
        return false
      end
      if ST.ball_sel_t then
        if os.clock() - ST.ball_sel_t < 0.8 then
          return false
        end
        ST.ball_sel_t = nil
        return throw_click_pet()
      end
      local balls = bp.Balls or {}
      if not ST.ball_dumped then
        ST.ball_dumped = true
        local dump = {}
        for i = 1, #balls do
          local bd = balls[i] and balls[i].ballData
          if bd then
            dump[#dump + 1] = string.format("%s[%s](x%s)", tostring(bd.conf_id), tostring(ball_name(bd.conf_id)), tostring(bd.num))
          end
        end
        beacon("FS \231\144\131\233\157\162\230\157\191(conf_id[\229\144\141\229\173\151]x\230\149\176\233\135\143): " .. table.concat(dump, ","))
      end
      for want in tostring(CFG.ball):gmatch("[^,]+") do
        local wt = want:gsub("^%s+", ""):gsub("%s+$", "")
        local wid = tonumber(wt)
        for i = 1, #balls do
          local it, bd = balls[i], balls[i] and balls[i].ballData
          if it and bd and (bd.num or 0) > 0 then
            local hit = nil ~= wid and bd.conf_id == wid or ball_name(bd.conf_id) == wt
            if hit then
              return throw_at(it, bd)
            end
          end
        end
      end
      if CFG.ball == "" then
        local it = balls[1]
        local bd = it and it.ballData
        if it and bd then
          return throw_at(it, bd)
        end
        return "none"
      end
      local owned = {}
      for i = 1, #balls do
        local bd = balls[i] and balls[i].ballData
        if bd and (bd.num or 0) > 0 then
          owned[#owned + 1] = tostring(ball_name(bd.conf_id))
        end
      end
      beacon("FS \233\133\141\231\189\174\231\154\132\231\144\131\228\184\141\229\156\168\233\157\162\230\157\191: ball=" .. CFG.ball .. " \233\157\162\230\157\191\230\156\137=" .. table.concat(owned, ","), true)
      return "none"
    end)
    return ok and r or false
  end
  
  local VI_STAR = _G.ProtoEnum and _G.ProtoEnum.VisualItem and _G.ProtoEnum.VisualItem.VI_STAR or 16
  local VI_DEBRIS = _G.ProtoEnum and _G.ProtoEnum.VisualItem and _G.ProtoEnum.VisualItem.VI_STAR_DEBRIS or 35
  local VI_PETAL = _G.ProtoEnum and _G.ProtoEnum.VisualItem and _G.ProtoEnum.VisualItem.VI_ACTIVITY_PETAL or 63
  
  local function vcount(id)
    local ok, n = pcall(function()
      return _G.DataModelMgr.PlayerDataModel:GetVItemCount(id)
    end)
    return ok and tonumber(n) or 0
  end
  
  local function ensure_stamina()
    if ST.throw_sent or ST.ball_sel_t then
      return true
    end
    if ST.legend then
      return true
    end
    local blue = vcount(CFG.blue_v)
    local purple = vcount(CFG.purple_v)
    local oks, cur = pcall(function()
      return _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.GetSelectRecoveryItem)
    end)
    cur = oks and tonumber(cur) or nil
    local sig = blue .. "/" .. purple .. "/" .. tostring(cur)
    if sig ~= ST.stam_sig then
      ST.stam_sig = sig
      beacon(string.format("FS \228\189\147\229\138\155 \230\152\159(%s)=%s \230\152\159\229\177\145(%s)=%s \232\138\177\231\147\163(%s)=%s \229\189\147\229\137\141\233\128\137=%s \233\156\128>=%s", tostring(VI_STAR), tostring(vcount(VI_STAR)), tostring(VI_DEBRIS), tostring(vcount(VI_DEBRIS)), tostring(VI_PETAL), tostring(vcount(VI_PETAL)), tostring(cur), tostring(CFG.need)))
    end
    if blue < CFG.need and purple < CFG.need then
      stop_run(string.format("\228\189\147\229\138\155\232\128\151\229\176\189(\232\147\157%d/\231\180\171%d \229\157\135\233\156\128>=%d)", blue, purple, CFG.need))
      return false
    end
    if blue < CFG.need and cur ~= CFG.purple_v then
      local okw = pcall(function()
        _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.SetSelectRecoveryItem, CFG.purple_v)
      end)
      beacon("FS \232\147\157\228\189\147\229\138\155" .. blue .. "<" .. CFG.need .. " \226\134\146 \229\136\135\231\180\171\228\189\147\229\138\155(" .. tostring(CFG.purple_v) .. ") ok=" .. tostring(okw), true)
    end
    return true
  end
  
  local STATE_PATH = CFG_PATH:sub(1, -#"FlowerSweep.txt" - 1) .. "FlowerSweepState.txt"
  
  local function state_load()
    local t = {}
    local okf, f = pcall(io.open, STATE_PATH, "r")
    if okf and f then
      for raw in (f:read("*a") or ""):gmatch("[^\r\n]+") do
        local k, v = raw:match("^([%w_]+)=(.*)$")
        if k then
          t[k] = v
        end
      end
      f:close()
    end
    return t
  end
  
  local function state_save(t)
    local lines = {}
    for k, v in pairs(t) do
      lines[#lines + 1] = k .. "=" .. tostring(v)
    end
    table.sort(lines)
    local okf, f = pcall(io.open, STATE_PATH, "w")
    if okf and f then
      f:write(table.concat(lines, "\n"))
      f:close()
    end
  end
  
  local function week_key()
    return os.date("%Y-W%W")
  end
  
  local function legend_week_used()
    local t = state_load()
    if t.week ~= week_key() then
      return 0
    end
    return tonumber(t.legend_stamina or 0) or 0
  end
  
  local function legend_week_bump()
    local t = state_load()
    if t.week ~= week_key() then
      t.week = week_key()
      t.legend_stamina = 0
    end
    t.legend_stamina = (tonumber(t.legend_stamina or 0) or 0) + 1
    state_save(t)
    beacon("FS \228\188\160\232\175\180\229\145\168\230\172\161: \228\189\147\229\138\155\230\141\149\230\141\137\230\156\172\229\145\168 " .. tostring(t.legend_stamina) .. "/" .. tostring(CFG.legend_week_max or 3), true)
  end
  
  local function legend_ticket()
    local tid, tnum
    pcall(function()
      local rt = _G.BattleManager and _G.BattleManager.battleRuntimeData
      if rt and rt.legendary_battle_ticket_id then
        tid = rt.legendary_battle_ticket_id
      end
    end)
    if not tid then
      pcall(function()
        tid = _G.DataConfigManager:GetLegendaryGlobalConfig("beast_challenge_ticket_id").num
      end)
    end
    if tid then
      pcall(function()
        local it = _G.NRCModeManager:DoCmd(_G.BagModuleCmd.GetBagItemByID, tid)
        tnum = it and tonumber(it.num) or 0
      end)
    end
    return tid, tnum or 0
  end
  
  local function legend_choice()
    local blue = vcount(CFG.blue_v)
    local tid, tnum = legend_ticket()
    local used = legend_week_used()
    local wmax = CFG.legend_week_max or 3
    local want_star = used < wmax and blue >= (CFG.legend_blue_need or 40)
    if CFG.legend_force == "stamina" then
      want_star = true
    elseif CFG.legend_force == "mark" then
      want_star = false
    end
    if want_star then
      return VI_STAR, string.format("\228\189\147\229\138\155\230\141\149\230\141\137(\232\147\157%d, \230\156\172\229\145\168%d/%d)", blue, used, wmax)
    end
    if (tnum or 0) > 0 then
      return tid, string.format("\229\141\176\232\174\176\230\141\149\230\141\137(\229\137\169%d)", tnum)
    end
    if CFG.legend_force == "stamina" then
      return VI_STAR, "\229\188\186\229\136\182\228\189\147\229\138\155(force=stamina)"
    end
    return nil, string.format("\228\188\160\232\175\180\230\141\149\230\141\137\232\128\151\229\176\189: \229\145\168\230\172\161%d/%d\231\148\168\229\174\140+\232\147\157%d<%d+\229\141\176\232\174\176%d", used, wmax, blue, CFG.legend_blue_need or 40, tnum or 0)
  end
  
  local function legend_skip_opening()
    if (ST.skip_n or 0) >= 3 then
      return
    end
    if os.clock() - (ST.skip_t or 0) < 1.5 then
      return
    end
    ST.skip_t = os.clock()
    ST.skip_n = (ST.skip_n or 0) + 1
    local ok = pcall(function()
      _G.BattleNetManager:SendBattleSkipWaitLoadReq()
    end)
    if not ok then
      pcall(function()
        local req = _G.ProtoMessage:newZoneBattleSkipWaitLoadReq()
        _G.ZoneServer:Send(_G.ProtoCMD.ZoneSvrCmd.ZONE_BATTLE_SKIP_WAIT_LOAD_REQ, req)
      end)
    end
    beacon("FS \228\188\160\232\175\180: \232\183\179\232\191\135\229\188\128\229\156\186\232\175\183\230\177\130#" .. tostring(ST.skip_n) .. " ok=" .. tostring(ok))
  end
  
  function legend_throw(bp)
    if ST.throw_sent then
      if os.clock() - ST.throw_sent > 10 then
        ST.throw_sent = nil
        ST.ball_sel_t = nil
      end
      return false
    end
    if os.clock() - (ST.ball_sel_t or 0) < 3.0 then
      return false
    end
    local choice, why = legend_choice()
    if not choice then
      stop_run(why)
      return false
    end
    local ok, err = pcall(function()
      bp.data.selectRecoveryItem = choice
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
        error("\232\131\140\229\140\133\230\151\160\229\143\175\231\148\168\231\144\131")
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
        error("\232\175\187\228\184\141\229\136\176\230\149\140\230\150\185pet_id")
      end
      local req = _G.BattleNetManager:BuildBattleCmdPushbackReq()
      req.req_type = _G.ProtoEnum.BATTLE_REQ_TYPE.CMD_CATCH_PET
      table.insert(req.req, {
        req_type = _G.ProtoEnum.BATTLE_REQ_TYPE.CMD_CATCH_PET,
        catch_pet = {
          item_id = ballId,
          monster_id = bossId,
          flower_catch_vitem = choice
        }
      })
      _G.BattleNetManager:SendBattleCmdPushbackReq(req)
      ST.legend_choice = choice
      ST.throw_sent = os.clock()
      ST.ball_sel_t = os.clock()
      beacon("FS \228\188\160\232\175\180\230\141\149\230\141\137: " .. tostring(why) .. " vitem=" .. tostring(choice) .. " ball=" .. tostring(ballId) .. " boss=" .. tostring(bossId), true)
    end)
    if not ok then
      ST.ball_sel_t = os.clock()
      beacon("FS \228\188\160\232\175\180\230\141\149\230\141\137\229\164\177\232\180\165: " .. tostring(err), true)
    end
    return ok
  end
  
  local function do_escape()
    local bm = battle_main()
    if bm and bm.isShowing and not bm._inPanelChanging then
      local ok, cur = try(function()
        local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
        return bm._curOperateType == Benum.Operation.ENUM_ESCAPE
      end)
      if not ok or not cur then
        change_op(0)
        ST.next_act = os.clock() + wait(0.6, 0.2)
        return
      end
    end
    click_dialog_ok()
  end
  
  local CNT_FLOWER = _G.Enum and _G.Enum.ClientNpcType and _G.Enum.ClientNpcType.CNT_FLOWER_SEED or 12
  
  local function find_flower_npc()
    local ok, list = try(function()
      return _G.NRCModeManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
    end)
    if not ok or type(list) ~= "table" then
      return nil
    end
    local _, mine = try(function()
      return _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
    end)
    local mypos
    if mine then
      local _, pos = try(function()
        return mine:GetActorLocation()
      end)
      mypos = pos
    end
    local best, bd2 = nil, math.huge
    for _, n in pairs(list) do
      try(function()
        local g = n.config and n.config.genre
        if g == CNT_FLOWER and not n.isDestroy then
          local d2 = math.huge
          if mypos then
            local _, pos = try(function()
              return n:GetActorLocation()
            end)
            if pos then
              local dx, dy, dz = (pos.X or 0) - (mypos.X or 0), (pos.Y or 0) - (mypos.Y or 0), (pos.Z or 0) - (mypos.Z or 0)
              d2 = dx * dx + dy * dy + dz * dz
            end
          end
          if d2 < bd2 then
            best, bd2 = n, d2
          end
        end
      end)
    end
    return best
  end
  
  local function dump_options(npc, tag)
    try(function()
      local ic = npc.InteractionComponent
      local opts = ic and ic._options or {}
      local n = 0
      for _, o in pairs(opts) do
        n = n + 1
        if n <= 8 then
          local oka, a = pcall(function()
            return o:GetActionType()
          end)
          local oke, e = pcall(function()
            return o:IsOptionEnable(true)
          end)
          local okt, t = pcall(function()
            return o:GetDisplayText()
          end)
          beacon(string.format("FS \233\128\137\233\161\185.%s act=%s en=%s text=%s", tostring(tag), tostring(oka and a or "?"), tostring(oke and e or "?"), tostring(okt and t or "?")), true)
        end
      end
    end)
  end
  
  local function find_option(npc, pred)
    local ok, r = try(function()
      local ic = npc.InteractionComponent
      local opts = ic and ic._options or {}
      for _, o in pairs(opts) do
        local oka, a = pcall(function()
          return o:GetActionType()
        end)
        local okp, p2 = pcall(function()
          return o:GetPetActionType()
        end)
        local at = oka and nil ~= a and a or okp and p2
        local oke, e = pcall(function()
          return o:IsOptionEnable(true)
        end)
        if pred(o, at, oke and e) then
          return o
        end
      end
      return nil
    end)
    return ok and r or nil
  end
  
  local function engage_flower()
    local npc = find_flower_npc()
    if not npc then
      return false
    end
    dump_options(npc, "flower")
    local ab = _G.Enum and _G.Enum.ActionType
    local o = find_option(npc, function(_, at, en)
      return true == en and nil ~= at and (ab and (at == ab.ACT_BATTLE or at == ab.ACT_TOUCHBATTLE) or 10001 == at or 10004 == at)
    end)
    if not o then
      beacon("FS \232\138\177\231\167\141\230\151\160\232\191\155\230\136\152\233\128\137\233\161\185", true)
      return false
    end
    try(function()
      o:OnOptionAction()
    end)
    beacon("FS \232\138\177\231\167\141\232\191\155\230\136\152\233\128\137\233\161\185\229\183\178\231\130\185")
    ST.next_act = os.clock() + wait(1.2, 0.4)
    return true
  end
  
  local function walk_widget(w, depth, texts)
    local matched, clicked = false, false
    local okn, nm = pcall(function()
      return w:GetName()
    end)
    nm = okn and tostring(nm) or "?"
    local _, vis = pcall(function()
      return w:GetVisibility()
    end)
    local visible = vis ~= UE4.ESlateVisibility.Collapsed and vis ~= UE4.ESlateVisibility.Hidden
    if visible then
      local okt, txt = pcall(function()
        return w:GetText()
      end)
      if okt and type(txt) == "string" and #txt > 0 and #texts < 24 then
        texts[#texts + 1] = nm .. "=" .. txt
        if txt:find("\229\134\141\230\172\161\230\140\145\230\136\152", 1, true) or txt:find("\229\134\141\230\140\145", 1, true) or txt:find("\231\130\185\229\135\187\231\169\186\231\153\189\229\164\132\231\187\167\231\187\173", 1, true) then
          matched = true
        end
      end
    end
    if nm:find("GoOn", 1, true) or nm:find("Again", 1, true) or nm:find("Challenge", 1, true) then
      matched = true
    end
    local okc, cnt = pcall(function()
      return w:GetChildrenCount()
    end)
    if okc and type(cnt) == "number" and cnt > 0 and depth < 10 then
      for i = 0, cnt - 1 do
        local _, ch = pcall(function()
          return w:GetChildAt(i)
        end)
        if ch then
          local m2, c2 = walk_widget(ch, depth + 1, texts)
          matched = matched or m2
          clicked = clicked or c2
        end
      end
    end
    if matched and not clicked then
      local okb = false
      pcall(function()
        local d = w.NxButton and w.NxButton.OnClicked or w.OnClicked
        if d then
          d:Broadcast()
          okb = true
        end
      end)
      if okb then
        clicked = true
        ST.walk_clicked_t = os.clock()
        beacon("FS walk\231\130\185\229\135\187: " .. nm, true)
      end
    end
    return matched, clicked
  end
  
  local function walk_root(inst, texts)
    local cands = {}
    pcall(function()
      cands[#cands + 1] = inst.WidgetTree.RootWidget
    end)
    pcall(function()
      cands[#cands + 1] = inst.RootWidget
    end)
    pcall(function()
      cands[#cands + 1] = inst:GetRootWidget()
    end)
    cands[#cands + 1] = inst
    for _, r in ipairs(cands) do
      local okc = pcall(function()
        return r:GetChildrenCount()
      end)
      if okc then
        return walk_widget(r, 0, texts)
      end
    end
    return false
  end
  
  local function scan_again_button()
    local bm = battle_main()
    local found
    try(function()
      local probes = {}
      if bm then
        for op = 0, 8 do
          pcall(function()
            local p = sub_panel(bm, op)
            if p then
              local nm = "?"
              pcall(function()
                nm = p:GetName()
              end)
              probes[#probes + 1] = "sub" .. op .. "=" .. tostring(nm)
              for _, f in ipairs({
                "Btn_Again",
                "BtnAgain",
                "Btn_Challenge",
                "Btn_ChallengeAgain",
                "Btn_Rechallenge",
                "Btn_Restart"
              }) do
                local okb, b = pcall(function()
                  return p[f]
                end)
                if okb and b then
                  probes[#probes + 1] = f .. "=\230\156\137"
                  if nil == found then
                    found = {holder = p, field = f}
                  end
                end
              end
              for _, m in ipairs({
                "OnClickAgainButton",
                "OnClickRechallenge",
                "OnAgainButton",
                "OnClickRestart",
                "OnClickBattleAgain"
              }) do
                local okm, mf = pcall(function()
                  return p[m]
                end)
                if okm and type(mf) == "function" then
                  probes[#probes + 1] = m .. "=\230\156\137"
                  if nil == found then
                    found = {holder = p, method = m}
                  end
                end
              end
            end
          end)
        end
      end
      local tm = _G.NRCModuleManager:GetModule("TipsModule")
      local cand = {
        "UMG_Dialog",
        "UMG_ContinuousCapture_Tips",
        "UMG_Battle_CatchSuccess",
        "UMG_CatchSuccess",
        "UMG_BattleResult"
      }
      if tm then
        for _, cn in ipairs(cand) do
          pcall(function()
            if tm:HasPanel(cn) then
              local p = tm:GetPanel(cn)
              if p then
                probes[#probes + 1] = "tips:" .. cn
                for _, m in ipairs({
                  "OnClickOkButton",
                  "OnClickAgainButton",
                  "OnClickRechallenge",
                  "OnAgainButton"
                }) do
                  local okm, mf = pcall(function()
                    return p[m]
                  end)
                  if okm and type(mf) == "function" and "UMG_Dialog" ~= cn then
                    probes[#probes + 1] = cn .. "." .. m .. "=\230\156\137"
                    if nil == found then
                      found = {holder = p, method = m}
                    end
                  end
                end
              end
            end
          end)
        end
      end
      local pm = _G.NRCPanelManager
      local sig = ""
      if pm and type(pm.panelDict) == "table" then
        local all_names, vis_names = {}, {}
        for modName, m in pairs(pm.panelDict) do
          for pname, plist in pairs(m) do
            for i = 1, #(plist or {}) do
              local inst = plist[i] and plist[i].inst
              if inst then
                all_names[#all_names + 1] = tostring(pname)
                local _, vis = pcall(function()
                  return inst:GetVisibility()
                end)
                local hidden = vis == UE4.ESlateVisibility.Collapsed or vis == UE4.ESlateVisibility.Hidden
                if not hidden then
                  vis_names[#vis_names + 1] = tostring(pname)
                  if nil == found then
                    for _, f in ipairs({
                      "Btn_Again",
                      "BtnAgain",
                      "Btn_Challenge",
                      "Btn_ChallengeAgain",
                      "Btn_Rechallenge",
                      "Btn_Restart",
                      "Btn_BattleAgain",
                      "Btn_AgainBattle",
                      "Btn_Skip",
                      "SkipBtn",
                      "BtnSkip",
                      "Btn_Next",
                      "BtnNext"
                    }) do
                      local okb, b = pcall(function()
                        return inst[f]
                      end)
                      if okb and b then
                        local _, visb = pcall(function()
                          return b:IsVisible()
                        end)
                        if false ~= visb then
                          probes[#probes + 1] = "stack:" .. tostring(pname) .. "." .. f
                          found = {holder = inst, field = f}
                          break
                        end
                      end
                    end
                  end
                  if nil == found then
                    for _, m2 in ipairs({
                      "OnClickAgainButton",
                      "OnClickRechallenge",
                      "OnAgainButton",
                      "OnClickRestart",
                      "OnClickBattleAgain",
                      "OnClickSkipButton",
                      "OnSkipButtonClick",
                      "OnBtnSkip",
                      "OnClickNextButton",
                      "OnNextButtonClick"
                    }) do
                      local okm, mf = pcall(function()
                        return inst[m2]
                      end)
                      if okm and type(mf) == "function" then
                        probes[#probes + 1] = "stack:" .. tostring(pname) .. "." .. m2
                        found = {holder = inst, method = m2}
                        break
                      end
                    end
                  end
                  if nil == found and os.clock() - (ST.settle_click_last or 0) > 1.0 then
                    for _, f in ipairs({
                      "Btn_Confirm",
                      "BtnOk",
                      "Btn_Sure",
                      "Btn_Comfirm",
                      "ConfirmBtn",
                      "BtnClick"
                    }) do
                      local okb, b = pcall(function()
                        return inst[f]
                      end)
                      if okb and b then
                        local _, visb = pcall(function()
                          return b:IsVisible()
                        end)
                        if false ~= visb then
                          ST.settle_click_last = os.clock()
                          probes[#probes + 1] = "confirm:" .. tostring(pname) .. "." .. f
                          found = {holder = inst, field = f}
                          break
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
        if os.clock() - (ST.walk_t or 0) > 1.2 and os.clock() - (ST.walk_clicked_t or 0) > 4.0 then
          ST.walk_t = os.clock()
          for _, pname in ipairs({"Pet_Catch", "Get_Items"}) do
            for modName, m2 in pairs(pm.panelDict) do
              local plist = m2[pname]
              for i = 1, #(plist or {}) do
                local inst = plist[i] and plist[i].inst
                if inst then
                  local _, vis2 = pcall(function()
                    return inst:GetVisibility()
                  end)
                  local hidden2 = vis2 == UE4.ESlateVisibility.Collapsed or vis2 == UE4.ESlateVisibility.Hidden
                  if not hidden2 then
                    local texts = {}
                    local _, clicked = walk_root(inst, texts)
                    if #texts > 0 then
                      probes[#probes + 1] = "walk:" .. pname .. "[" .. table.concat(texts, " ") .. "]"
                    end
                    if clicked then
                      probes[#probes + 1] = "walk\229\183\178\231\130\185:" .. pname
                      if nil == found then
                        found = {noop = true}
                      end
                    end
                    local has_goon, has_again = false, false
                    for _, tstr in ipairs(texts) do
                      if tstr:find("\231\130\185\229\135\187\231\169\186\231\153\189\229\164\132\231\187\167\231\187\173", 1, true) then
                        has_goon = true
                      end
                      if tstr:find("\229\134\141\230\172\161\230\140\145\230\136\152", 1, true) then
                        has_again = true
                      end
                    end
                    if "Pet_Catch" == pname and has_goon and not has_again then
                      ST.goon_seen_t = ST.goon_seen_t or os.clock()
                      if os.clock() - ST.goon_seen_t > 8 and os.clock() - (ST.pc_reopen_t or 0) > 10 and (ST.pc_reopen_n or 0) < 2 then
                        ST.pc_reopen_t = os.clock()
                        ST.pc_reopen_n = (ST.pc_reopen_n or 0) + 1
                        ST.goon_seen_t = nil
                        pcall(function()
                          _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.OpenPetCatchPanel, false)
                        end)
                        pcall(function()
                          _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.OpenPetCatchPanel, true)
                        end)
                        beacon("FS GoOn\230\156\170\230\142\168\232\191\155 \226\134\146 \229\133\179\229\188\128Pet_Catch\229\136\183\230\150\176#" .. tostring(ST.pc_reopen_n), true)
                      end
                    elseif "Pet_Catch" == pname and has_again then
                      ST.goon_seen_t = nil
                      ST.pc_reopen_n = 0
                    end
                  end
                end
              end
            end
          end
        end
        sig = table.concat(all_names, ",")
        if sig ~= ST.last_panel_sig then
          ST.last_panel_sig = sig
          beacon("FS \233\157\162\230\157\191\230\160\136 \229\143\175\232\167\129=[" .. table.concat(vis_names, ",") .. "] \229\133\168\233\131\168=[" .. sig .. "]" .. (#probes > 0 and " \230\142\162\233\146\136=" .. table.concat(probes, " ") or ""), true)
        end
      end
      if #probes > 0 and ST.last_probe_sig ~= sig .. table.concat(probes, ",") then
        ST.last_probe_sig = sig .. table.concat(probes, ",")
        beacon("FS \229\134\141\230\136\152\230\137\171\230\143\143: " .. table.concat(probes, " "), true)
      end
    end)
    if found then
      if found.noop then
        return true
      end
      local okc = pcall(function()
        if found.method then
          found.holder[found.method](found.holder)
        else
          local b = found.holder[found.field]
          if b.NxButton then
            b.NxButton.OnClicked:Broadcast()
          elseif b.OnClicked then
            b.OnClicked:Broadcast()
          end
        end
      end)
      beacon("FS \229\134\141\230\136\152\231\130\185\229\135\187: " .. tostring(found.method or found.field) .. " ok=" .. tostring(okc), true)
      return okc
    end
    return false
  end
  
  local function begin_battle()
    ST.battles = ST.battles + 1
    ST.mut = nil
    ST.finish = nil
    ST.catch_seen = false
    ST.rec_done = false
    ST.skill_dumped = false
    ST.ball_dumped = false
    ST.cmd_seen = nil
    ST.pet_skill_idx = 0
    ST.mut_dumped = false
    ST.mut_checked_in_catch = false
    ST.skip_n = nil
    ST.skip_t = nil
    ST.legend_choice = nil
    ST.legend = false
    pcall(function()
      local bt = _G.BattleManager.battleRuntimeData.battleType
      ST.legend = bt == (_G.Enum.BattleType and _G.Enum.BattleType.BT_LEGENDARY_BATTLE or 12)
      if ST.legend then
        local tid, tnum = legend_ticket()
        beacon(string.format("FS \228\188\160\232\175\180\230\136\152\230\150\151: battleType=%s \229\141\176\232\174\176id=%s x%s \232\147\157%d \229\145\168\230\172\161%d/%d \232\138\177\231\167\141\228\189\147\229\138\155\233\151\168\232\183\179\232\191\135", tostring(bt), tostring(tid), tostring(tnum), vcount(CFG.blue_v), legend_week_used(), CFG.legend_week_max or 3), true)
      end
    end)
    if not pet_hook_done then
      pet_hook_done = hook_pet()
    end
    enter("CHECK")
    beacon("FS \231\172\172" .. ST.battles .. "\229\156\186\229\188\128\229\167\139" .. (ST.legend and "(\228\188\160\232\175\180)" or ""), true)
  end
  
  local function step_armed()
    if in_battle() then
      begin_battle()
      return
    end
    if os.clock() - ST.arm_t > CFG.arm_to then
      stop_run(CFG.arm_to .. "\231\167\146\229\134\133\230\178\161\232\191\155\232\138\177\231\167\141\230\136\152\230\150\151")
    end
  end
  
  local function step_check()
    ST.shiny_caught = false
    if ST.legend then
      legend_skip_opening()
    end
    if not ST.mut then
      ST.mut = enemy_mutation()
      if not ST.mut and os.clock() - ST.t_enter > 12 then
        pause("\232\175\187\228\184\141\229\136\176\230\149\140\229\141\161mutation(12s)")
        return
      end
      if not ST.mut then
        ST.next_act = os.clock() + 0.4
        return
      end
    end
    if not ST.mut_dumped then
      ST.mut_dumped = true
      beacon("FS CHECK: mutation=" .. tostring(ST.mut) .. " \231\130\171\229\189\169=" .. tostring(is_shiny_mut(ST.mut)), true)
    end
    if 1 == CFG.escape_shiny and is_shiny_mut(ST.mut) then
      ST.shiny_met = ST.shiny_met + 1
      ST.escape_reason = "shiny"
      enter("ESCAPE")
      beacon("FS \231\130\171\229\189\169(mut=" .. tostring(ST.mut) .. ") \226\134\146 \233\128\131\232\183\145", true)
      ST.next_act = os.clock() + wait(1.0, 0.3)
      return
    end
    enter("FIGHT")
    ST.next_act = os.clock() + wait(1.0, 0.3)
  end
  
  local function step_fight()
    if ST.finish then
      if result_is_catch(ST.finish.result) then
        enter("RESTART")
        ST.restart_t = os.clock()
        ST.enter_seen = false
        return
      end
      if not in_battle() then
        ST.next_act = os.clock() + wait(1.5, 0.5)
        enter("ENGAGE")
        ST.engage_tries = 0
        return
      end
      ST.finish = nil
    end
    if not in_battle() then
      ST.next_act = os.clock() + wait(1.5, 0.5)
      enter("ENGAGE")
      ST.engage_tries = 0
      return
    end
    if os.clock() - ST.t_enter > CFG.fight_to then
      pause("\230\136\152\230\150\151\232\182\133\230\151\182(" .. CFG.fight_to .. "s)")
      return
    end
    if os.clock() - (ST.mut_re_t or 0) > 2 then
      ST.mut_re_t = os.clock()
      local m2 = enemy_mutation()
      if m2 and m2 ~= ST.mut then
        ST.mut = m2
        beacon("FS mutation\230\155\180\230\150\176=" .. tostring(m2) .. " \231\130\171\229\189\169=" .. tostring(is_shiny_mut(m2)), true)
        if 1 == CFG.escape_shiny and is_shiny_mut(m2) then
          ST.shiny_met = ST.shiny_met + 1
          ST.escape_reason = "shiny"
          enter("ESCAPE")
          beacon("FS \230\136\152\230\150\151\228\184\173\229\143\145\231\142\176\231\130\171\229\189\169 \226\134\146 \233\128\131\232\183\145", true)
          ST.next_act = os.clock() + wait(1.0, 0.3)
          return
        end
      end
    end
    local _, sig = pcall(function()
      local bm = battle_main()
      if not bm then
        return nil
      end
      local _, st = pcall(function()
        return _G.BattleManager and _G.BattleManager:GetCurrentStateName()
      end)
      local _, ro = pcall(function()
        local bmg = _G.BattleManager
        return bmg and bmg.battleRuntimeData and bmg.battleRuntimeData.operateType
      end)
      local _, cur = pcall(function()
        return bm._curOperateType
      end)
      local _, bv = pcall(function()
        return bm.BallOperation and bm.BallOperation.IsVisible and bm.BallOperation:IsVisible()
      end)
      return tostring(st) .. "/" .. tostring(ro) .. "/" .. tostring(cur) .. "/" .. tostring(true == bv)
    end)
    if sig and sig ~= ST.last_sig then
      ST.last_sig = sig
      beacon("FS \230\136\152\230\150\151\230\128\129 FSM/rtOp/curOp/\231\144\131\229\143\175\232\167\129= " .. sig)
    end
    if on_catch_page() then
      enter("CATCH")
      ST.ball_sel_t = nil
      ST.throw_sent = nil
      beacon("FS \230\141\149\230\141\137\233\161\181\229\183\178\229\188\128 \226\134\146 \232\189\172\230\141\149\230\141\137", true)
      ST.next_act = os.clock() + wait(1.0, 0.3)
      return
    end
    if press_skill() then
      ST.last_cast = os.clock()
      ST.catch_switch_t = nil
    end
    if (ST.no_skill or 0) >= 4 and not ST.catch_switch_t then
      ST.catch_switch_t = os.clock()
      change_op(2)
      beacon("FS \230\138\128\232\131\189\230\140\129\231\187\173\228\184\141\229\143\175\231\130\185 \226\134\146 \228\184\187\229\138\168\229\136\135\230\141\149\233\161\181(\229\174\152\230\150\185BattleAutoTest\230\168\161\229\188\143)", true)
    elseif ST.catch_switch_t then
      if on_catch_page() then
        ST.catch_switch_t = nil
      elseif os.clock() - ST.catch_switch_t > 8 then
        ST.catch_switch_t = nil
        ST.no_skill = 0
        change_op(4)
        beacon("FS \229\136\135\230\141\149\233\161\1818s\230\156\170\231\148\159\230\149\136 \226\134\146 \229\155\158\230\138\128\232\131\189\233\161\181(\230\153\174\233\128\154\229\155\158\229\144\136\229\138\168\231\148\187\232\175\175\229\136\164\232\135\170\230\132\136)", true)
      end
    end
    ST.next_act = os.clock() + wait(1.3, 0.45)
  end
  
  local function step_catch()
    if ST.catch_seen or ST.finish and result_is_catch(ST.finish.result) then
      ST.catches = ST.catches + 1
      if ST.legend and ST.legend_choice == VI_STAR then
        legend_week_bump()
      end
      if CFG.max_catch > 0 and ST.catches >= CFG.max_catch then
        stop_run("\232\190\190\229\136\176\230\141\149\230\141\137\228\184\138\233\153\144" .. CFG.max_catch)
        return
      end
      enter("RESTART")
      ST.restart_t = os.clock()
      ST.enter_seen = false
      ST.goon_seen_t = nil
      ST.pc_reopen_n = nil
      ST.walk_clicked_t = nil
      ST.again_sent_t = nil
      ST.again_sent_n = 0
      ST.again_block = false
      ST.gi_seen_t = nil
      ST.gi_delay = gauss(2.5, 0.3)
      return
    end
    if not in_battle() then
      ST.next_act = os.clock() + wait(1.5, 0.5)
      enter("ENGAGE")
      ST.engage_tries = 0
      return
    end
    if os.clock() - ST.t_enter > CFG.catch_to then
      pause("\230\141\149\230\141\137\233\152\182\230\174\181\232\182\133\230\151\182(" .. CFG.catch_to .. "s)")
      return
    end
    if not ST.mut_checked_in_catch then
      ST.mut_checked_in_catch = true
      local m3 = enemy_mutation()
      if m3 and m3 ~= ST.mut then
        ST.mut = m3
        beacon("FS CATCH mutation\230\155\180\230\150\176=" .. tostring(m3), true)
      end
      if ST.mut and 1 == CFG.escape_shiny and is_shiny_mut(ST.mut) then
        ST.shiny_met = ST.shiny_met + 1
        pause("\230\141\149\230\141\137\233\161\181\229\143\145\231\142\176\231\130\171\229\189\169(mut=" .. tostring(ST.mut) .. ") \228\184\141\232\135\170\229\138\168\230\141\137, \228\186\164\228\186\186\229\183\165")
        return
      end
    end
    if not on_catch_page() then
      ST.catch_lost = (ST.catch_lost or 0) + 1
      if ST.catch_lost >= 6 then
        ST.catch_lost = nil
        beacon("FS \230\141\149\230\141\137\233\161\181\230\182\136\229\164\177 \226\134\146 \229\155\158\230\136\152\230\150\151", true)
        enter("FIGHT")
        return
      end
    else
      ST.catch_lost = nil
    end
    if not ensure_stamina() then
      return
    end
    local r = press_ball()
    if true == r then
      ST.last_cast = os.clock()
    elseif "none" == r then
      beacon("FS \230\151\160\229\143\175\231\148\168\231\144\131 \226\134\146 \229\155\158\230\136\152\230\150\151\231\156\139\230\131\133\229\134\181", true)
      enter("FIGHT")
    end
    ST.next_act = os.clock() + wait(1.3, 0.5)
  end
  
  local function panel_visible(pname)
    local ok, r = try(function()
      local pm = _G.NRCPanelManager
      if not pm or type(pm.panelDict) ~= "table" then
        return false
      end
      for modName, m in pairs(pm.panelDict) do
        local plist = m[pname]
        for i = 1, #(plist or {}) do
          local inst = plist[i] and plist[i].inst
          if inst then
            local _, v2 = pcall(function()
              return inst:GetVisibility()
            end)
            if v2 ~= UE4.ESlateVisibility.Collapsed and v2 ~= UE4.ESlateVisibility.Hidden then
              return true
            end
          end
        end
      end
      return false
    end)
    return ok and true == r
  end
  
  local function fsm_remnant()
    local _, stn = pcall(function()
      return _G.BattleManager and _G.BattleManager:GetCurrentStateName()
    end)
    if type(stn) ~= "string" then
      return true, nil
    end
    return stn:find("Over") ~= nil or nil ~= stn:find("Catch"), stn
  end
  
  local function step_restart()
    if ST.shiny_caught then
      ST.shiny_caught = false
      pause(string.format("\232\138\177\231\167\141\229\135\186\229\188\130\232\137\178\229\183\178\229\133\165\229\140\133(\231\172\172%d\229\143\170, %s), \230\140\137-\231\187\167\231\187\173\229\136\183", ST.shiny_pop, summary()))
      return
    end
    click_dialog_ok()
    if panel_visible("Get_Items") and os.clock() - (ST.gi_adv_t or 0) > 1.5 then
      ST.gi_adv_t = os.clock()
      local ok1 = pcall(function()
        _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.OpenGetItemsPanel, false)
      end)
      local ok2 = pcall(function()
        _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.OpenPetCatchPanel, true)
      end)
      beacon("FS \228\186\186\231\137\169show\231\130\185\228\184\128\228\184\139\230\142\168\232\191\155: \229\133\179Get_Items=" .. tostring(ok1) .. " \229\188\128Pet_Catch=" .. tostring(ok2), true)
    end
    if panel_visible("Get_Items") and not ST.gi_seen_t then
      ST.gi_seen_t = os.clock()
    end
    local gi_ref = ST.gi_seen_t or ST.restart_t + 2.5
    if os.clock() - gi_ref > (ST.gi_delay or 2.5) and not ST.again_block then
      local blue = vcount(CFG.blue_v)
      local purple = vcount(CFG.purple_v)
      if ST.legend then
        local lch, lwhy = legend_choice()
        if not lch then
          stop_run(lwhy .. " \226\134\146 \228\188\160\232\175\180\229\136\183\229\174\140\229\129\156\230\156\186")
          return
        end
      elseif blue < CFG.need and purple < CFG.need then
        stop_run(string.format("\228\189\147\229\138\155\232\128\151\229\176\189(\232\147\157%d/\231\180\171%d \229\157\135\233\156\128>=%d)", blue, purple, CFG.need))
        return
      end
      if os.clock() - (ST.again_sent_t or 0) > 6 then
        if (ST.again_sent_n or 0) >= 3 then
          ST.again_block = true
          beacon("FS \229\134\141\230\136\152\232\175\183\230\177\130x3\230\151\160\230\150\176\230\136\152\230\150\151 \226\134\146 \229\129\156\229\143\145", true)
        else
          ST.again_sent_t = os.clock()
          ST.again_sent_n = (ST.again_sent_n or 0) + 1
          local oka = pcall(function()
            local req = _G.ProtoMessage:newZoneSceneTeamBattleChallengeAgainReq()
            _G.ZoneServer:Send(_G.ProtoCMD.ZoneSvrCmd.ZONE_SCENE_TEAM_BATTLE_CHALLENGE_AGAIN_REQ, req)
          end)
          beacon("FS \229\134\141\230\136\152\232\175\183\230\177\130#" .. tostring(ST.again_sent_n) .. " ok=" .. tostring(oka) .. " \229\187\182\232\191\159=" .. string.format("%.1f", os.clock() - gi_ref) .. "s" .. " (\232\147\157" .. blue .. "/\231\180\171" .. purple .. ")", true)
        end
      end
    end
    scan_again_button()
    local remnant, stn = fsm_remnant()
    if ST.enter_seen and not remnant and in_battle() then
      ST.enter_seen = false
      beacon("FS \230\150\176\230\136\152\230\150\151\229\183\178\229\188\128(" .. tostring(stn) .. ") \226\134\146 \228\184\139\228\184\128\229\156\186", true)
      begin_battle()
      ST.next_act = os.clock() + wait(1.5, 0.5)
      return
    end
    if os.clock() - ST.restart_t > math.max(CFG.restart_to or 15, 25) then
      stop_run("\229\134\141\230\172\161\230\140\145\230\136\152" .. math.max(CFG.restart_to or 15, 25) .. "s\230\178\161\231\130\185\228\184\173(\228\189\147\229\138\155\232\128\151\229\176\189\230\136\150\230\140\137\233\146\174walk\229\164\177\232\180\165?) \233\156\128\228\186\186\229\183\165\231\130\185\233\128\128\229\135\186/\229\134\141\230\136\152")
      return
    end
    if not in_battle() and os.clock() - ST.restart_t > 6 then
      ST.next_act = os.clock() + wait(1.5, 0.5)
      enter("ENGAGE")
      ST.engage_tries = 0
      return
    end
    if ST.cmd_seen and #ST.cmd_seen > 0 then
      beacon("FS RESTART\230\156\159\233\151\180cmd: " .. table.concat(ST.cmd_seen, ","))
      ST.cmd_seen = {}
    end
    ST.next_act = os.clock() + wait(1.5, 0.4)
  end
  
  local function step_escape()
    if os.clock() - ST.t_enter > (CFG.escape_to or 15) then
      pause("\233\128\131\232\183\145" .. tostring(CFG.escape_to or 15) .. "s\230\156\170\231\148\159\230\149\136(\229\155\162\230\136\152\229\143\175\232\131\189\231\166\129\233\128\131?) \230\154\130\229\129\156\228\186\164\228\186\186\229\183\165")
      return
    end
    if not in_battle() then
      if ST.escape_reason == "shiny" then
        enter("PAUSE")
        ST.paused_from = "ENGAGE"
        show_tip(string.format("\231\130\171\229\189\169\229\183\178\233\128\131\229\135\186(\231\172\172%d\229\143\170, %s), \230\140\137-\231\187\167\231\187\173\229\136\183", ST.shiny_met, summary()))
        beacon("FS \231\130\171\229\189\169\233\128\131\229\135\186\229\174\140\230\136\144 \226\134\146 PAUSE", true)
        pcall(flush)
      else
        ST.next_act = os.clock() + wait(1.5, 0.5)
        enter("ENGAGE")
        ST.engage_tries = 0
      end
      return
    end
    do_escape()
    ST.next_act = os.clock() + wait(1.0, 0.35)
  end
  
  local function step_engage()
    click_dialog_ok()
    if panel_visible("Get_Items") or panel_visible("Pet_Catch") then
      pcall(function()
        _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.OpenGetItemsPanel, false)
      end)
      pcall(function()
        _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.OpenPetCatchPanel, false)
      end)
      ST.next_act = os.clock() + wait(1.0, 0.3)
      return
    end
    if in_battle() then
      local remnant, stn = fsm_remnant()
      if remnant then
        if os.clock() - (ST.eg_scan_t or 0) > 2.0 then
          ST.eg_scan_t = os.clock()
          beacon("FS ENGAGE\233\129\135\230\174\139\233\170\184FSM(" .. tostring(stn) .. ") \226\134\146 \231\187\167\231\187\173\230\137\171settle\230\140\137\233\146\174", true)
          scan_again_button()
        end
        ST.next_act = os.clock() + wait(1.5, 0.4)
        return
      end
      begin_battle()
      return
    end
    if os.clock() - ST.t_enter > CFG.engage_to then
      ST.engage_tries = ST.engage_tries + 1
      if ST.engage_tries >= 3 then
        stop_run("\233\135\141\232\191\155\232\138\177\231\167\141\229\164\177\232\180\165x3(\232\138\177\230\178\161\228\186\134/\228\189\147\229\138\155\232\128\151\229\176\189?)")
        return
      end
      beacon("FS \233\135\141\232\191\155\233\135\141\232\175\149#" .. ST.engage_tries, true)
      enter("ENGAGE")
    end
    if os.clock() < ST.next_act then
      return
    end
    if not engage_flower() then
      ST.next_act = os.clock() + wait(2.0, 0.6)
    end
  end
  
  local function step()
    cfg_load()
    if os.clock() < ST.next_act then
      return
    end
    local s = ST.state
    if "ARMED" == s then
      step_armed()
    elseif "CHECK" == s then
      step_check()
    elseif "FIGHT" == s then
      step_fight()
    elseif "CATCH" == s then
      step_catch()
    elseif "RESTART" == s then
      step_restart()
    elseif "ESCAPE" == s then
      step_escape()
    elseif "ENGAGE" == s then
      step_engage()
    end
  end
  
  local function tick()
    hook_done = hook_cache() or hook_done
    if not pet_hook_done then
      pet_hook_done = hook_pet()
    end
    local ok, err = pcall(step)
    if not ok then
      pause("\229\188\130\229\184\184: " .. tostring(err))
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
      return t:match("flower%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  
  local web_n = 0
  EXT.ticks[#EXT.ticks + 1] = function()
    web_n = web_n + 1
    if 1 ~= web_n % 30 then
      return
    end
    local v = web_flag()
    if nil == v then
      return
    end
    local want = "1" == v
    local s = ST.state
    if want then
      if "IDLE" == s then
        cfg_load()
        ST.battles, ST.catches, ST.shiny_met, ST.shiny_pop = 0, 0, 0, 0
        ST.shiny_caught = false
        ST.engage_tries = 0
        ST.escape_reason = nil
        if in_battle() then
          begin_battle()
          show_tip("\229\136\183\232\138\177\231\167\141\230\142\165\231\174\161\229\189\147\229\137\141\230\136\152\230\150\151")
        else
          ST.arm_t = os.clock()
          enter("ARMED")
          show_tip("\229\136\183\232\138\177\231\167\141\229\190\133\229\145\189: \232\175\183\232\181\176\232\191\155\232\138\177\231\167\141\229\188\128\230\136\152(" .. CFG.arm_to .. "s\229\134\133)")
        end
        beacon("FlowerSweep \229\144\175\229\138\168(\231\189\145\233\161\181)", true)
        pcall(flush)
      elseif "PAUSE" == s then
        cfg_load()
        local back = ST.paused_from or "ENGAGE"
        ST.paused_from = nil
        if in_battle() then
          begin_battle()
          show_tip("\229\136\183\232\138\177\231\167\141\231\187\167\231\187\173: \230\142\165\231\174\161\229\189\147\229\137\141\230\136\152\230\150\151")
        else
          enter("IDLE" == back and "ARMED" or back)
          if ST.state == "ENGAGE" then
            ST.engage_tries = 0
          end
          if ST.state == "ARMED" then
            ST.arm_t = os.clock()
          end
          show_tip("\229\136\183\232\138\177\231\167\141\231\187\167\231\187\173: " .. ST.state)
        end
        beacon("FS \231\187\167\231\187\173: " .. back)
        pcall(flush)
      end
    elseif "ARMED" == s then
      stop_run("\231\189\145\233\161\181\229\143\150\230\182\136\229\190\133\229\145\189")
    elseif "IDLE" ~= s then
      pause("\231\189\145\233\161\181\230\154\130\229\129\156")
    end
  end
  beacon("FlowerSweep v2.7 installed(\229\136\183\232\138\177\231\167\141: \231\130\171\229\189\169\233\128\131+\230\154\130\229\129\156/\229\135\186\229\188\130\232\137\178\229\133\165\229\140\133\230\154\130\229\129\156/\230\156\128\233\171\152\228\188\164\230\138\128\232\131\189/\228\184\147\231\148\168\231\144\131\230\141\149\230\141\137/" .. "\229\134\141\230\136\152\229\141\143\232\174\174\231\187\173\229\156\186/\228\189\147\229\138\155\229\143\140\230\177\160/\228\188\160\232\175\180\229\133\188\229\174\185): \231\189\145\233\161\181dock\229\188\128\229\133\179\230\142\167\229\136\182; config=" .. CFG_PATH, true)
  return true
end

return M
