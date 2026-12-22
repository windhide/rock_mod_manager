-- [恢复说明] 本文件由 bank/交友mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  local EXT = api.ext
  local CFG = {
    key = "RightShift",
    pace = "normal",
    cancel_delay = 2.5,
    follow_fight = 1,
    follow_flee = 1,
    mate_first = 1,
    mate_first_to = 30,
    shell_juneng = 1,
    escape_to = 20
  }
  local CFG_PATH = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log"):gsub("/log$", "") .. "/config/FriendAFK.txt"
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
    beacon(string.format("FA cfg: pace=%s cancel_delay=%s fight=%s flee=%s mate_first=%s juneng=%s", CFG.pace, tostring(CFG.cancel_delay), tostring(CFG.follow_fight), tostring(CFG.follow_flee), tostring(CFG.mate_first), tostring(CFG.shell_juneng)))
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
    on = false,
    b_active = false,
    b_t = 0,
    b_kind = "NORMAL",
    shell_seen = false,
    has_shield = false,
    juneng = false,
    all_shielded = true,
    mate_fled = false,
    fled_seen_t = nil,
    mates_n = 0,
    finish = nil,
    shield_t = 0,
    battles = 0,
    escapes = 0,
    accepts = 0,
    cancels = 0,
    dumped = false,
    jdumped = false,
    cancel_q = nil,
    accept_q = nil,
    cur = nil,
    last_acc = nil,
    mate_acted = false,
    round_n = nil,
    mate_cmd_dumped = false,
    mate_wait_t = nil,
    mate_uins = {},
    comp_t = 0,
    pet_skill_idx = 0,
    no_j_t = 0,
    next_act = 0
  }
  
  local function try(fn, ...)
    local ok, r = pcall(fn, ...)
    if not ok then
      beacon("FA ERR: " .. tostring(r), true)
    end
    return ok, r
  end
  
  local function summary()
    return string.format("\229\156\186%d/\233\128\131%d/\230\142\165\229\143\151%d/\229\143\150\230\182\136%d", ST.battles, ST.escapes, ST.accepts, ST.cancels)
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
  
  local ST_PATH = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log") .. "/FriendState.txt"
  local st_t = 0
  
  local function state_write()
    local now = os.clock()
    if now - st_t < 2 then
      return
    end
    st_t = now
    pcall(function()
      local c = ST.cur
      local f = io.open(ST_PATH, "w")
      if not f then
        return
      end
      f:write(string.format([[
on=%d
in_battle=%d
b_kind=%s
hand=%s
hand_uin=%s
battles=%d
accepts=%d
cancels=%d
escapes=%d
ts=%d
]], ST.on and 1 or 0, in_battle() and 1 or 0, tostring(ST.b_kind or "NORMAL"), c and c.kind or "-", c and tostring(c.uin) or "-", ST.battles or 0, ST.accepts or 0, ST.cancels or 0, ST.escapes or 0, os.time()))
      f:close()
    end)
  end
  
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
  
  local function click_dialog_ok()
    try(function()
      local tm = _G.NRCModuleManager:GetModule("TipsModule")
      if not tm then
        return
      end
      if not tm:HasPanel("UMG_Dialog") then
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
        return
      end
      if os.clock() - (ST.dlg_last or 0) < 1.4 then
        return
      end
      ST.dlg_last = os.clock()
      local okm, donem = pcall(function()
        return dlg:OnClickOkButton(true)
      end)
      if (not okm or false == donem) and dlg.BtnOk and dlg.BtnOk:IsVisible() and dlg.BtnOk.NxButton then
        dlg.BtnOk.NxButton.OnClicked:Broadcast()
      end
      beacon("FA \229\188\185\231\170\151: \229\183\178\231\130\185OK")
    end)
  end
  
  local function my_uin()
    local _, r = try(function()
      return _G.DataModelMgr.PlayerDataModel.playerInfo.brief_info.uin
    end)
    return r
  end
  
  local function side_players()
    local _, r = try(function()
      local bpm = _G.BattleManager.battlePawnManager
      return bpm and bpm.AllPlayerTeam or {}
    end)
    return r or {}
  end
  
  local function mate_scan()
    local me = my_uin()
    local n, fled, parts = 0, false, {}
    for k in pairs(ST.mate_uins) do
      ST.mate_uins[k] = nil
    end
    for _, team in pairs(side_players()) do
      try(function()
        local p = team and team.player
        local b = p and p.roleInfo and p.roleInfo.base
        local u = b and b.role_uin
        if u and me and u ~= me then
          n = n + 1
          ST.mate_uins[u] = true
          parts[#parts + 1] = tostring(u)
          local _, f = pcall(function()
            return p:IsRunAwayBattle()
          end)
          if true == f then
            fled = true
            parts[#parts] = tostring(u) .. "(\233\128\131)"
          end
        end
      end)
    end
    return n, fled, table.concat(parts, ",")
  end
  
  local function shield_state()
    local has_shield, seen_max = false, false
    local alive_n, shielded_n = 0, 0
    for _, pet in pairs(enemy_pets()) do
      try(function()
        local hp = tonumber(pet.card and pet.card.hp or 0) or 0
        if hp > 0 then
          alive_n = alive_n + 1
          local sh, mx = 0, 0
          local h = pet.health
          if h then
            pcall(function()
              sh = h:GetShield() or 0
            end)
            pcall(function()
              mx = h:GetMaxShield() or 0
            end)
          end
          if (tonumber(mx) or 0) <= 0 then
            pcall(function()
              mx = pet.card and pet.card:GetMaxShield() or 0
            end)
            pcall(function()
              sh = pet.card and pet.card:GetShield() or sh
            end)
          end
          if (tonumber(mx) or 0) > 0 then
            seen_max = true
          end
          if (tonumber(sh) or 0) > 0 then
            has_shield = true
            shielded_n = shielded_n + 1
          end
        end
      end)
    end
    return has_shield, seen_max, alive_n > 0 and shielded_n == alive_n
  end
  
  local function click_enemy_pet()
    if not ST.last_cast or os.clock() - ST.last_cast > 6.0 then
      return false
    end
    for _, pet in ipairs(enemy_pets()) do
      local okc, clicked = try(function()
        if pet.battlePetComponents and pet.battlePetComponents.ClickTipUI and pet.battlePetComponents.ClickTipUI:IsVisible() then
          pet:OnPetClick()
          return true
        end
        return false
      end)
      if okc and clicked then
        return true
      end
    end
    return false
  end
  
  local JUNENG_IDS = {
    [200052] = true,
    [200214] = true,
    [288000] = true,
    [288005] = true,
    [288006] = true,
    [288007] = true
  }
  
  local function is_juneng(sid, s)
    local sn = tonumber(sid)
    if sn and JUNENG_IDS[sn] then
      return true
    end
    local _, nm = pcall(function()
      return s and s.config and s.config.name
    end)
    return type(nm) == "string" and nm:find("\232\129\154\232\131\189", 1, true) ~= nil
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
  
  local function press_skill(mode)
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
      if cur ~= Benum.Operation.ENUM_SKILL then
        if cur == Benum.Operation.ENUM_ESCAPE then
          return false
        end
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
          local sid = skill_id_of(s)
          if not mode or "juneng" == mode and is_juneng(sid, s) then
            local _, usable = pcall(function()
              if it.Mask and it.Mask.IsVisible then
                return it.Mask:IsVisible() == false
              end
              return false ~= it.canCast
            end)
            if usable then
              local sc = skill_score(sid, s)
              if best_score < sc then
                best_it, best_s, best_score = it, s, sc
              end
            end
          end
        end
      end
      if "juneng" == mode and not ST.jdumped and #list > 0 then
        ST.jdumped = true
        local parts = {}
        for i = 1, #list do
          pcall(function()
            local s2 = not list[i] or list[i].skill or list[i].skillEntity
            if s2 then
              local _, nm = pcall(function()
                return s2.config and s2.config.name
              end)
              parts[#parts + 1] = string.format("%s(%s)", tostring(skill_id_of(s2)), tostring(nm))
            end
          end)
        end
        beacon("FA \232\129\154\232\131\189\233\157\162\230\157\191\230\138\128\232\131\189: " .. table.concat(parts, " "), true)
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
        beacon("FA \230\138\128\232\131\189: id=" .. tostring(skill_id_of(best_s)) .. " score=" .. tostring(best_score) .. " ok=" .. tostring(okc))
        return true
      end
      local skills = my_pet_skills()
      if skills and #skills > 0 then
        local cands = {}
        for _, s in ipairs(skills) do
          local sid = skill_id_of(s)
          if not mode or "juneng" == mode and is_juneng(sid, s) then
            cands[#cands + 1] = s
          end
        end
        if #cands > 0 then
          table.sort(cands, function(a, b)
            return skill_score(skill_id_of(a), a) > skill_score(skill_id_of(b), b)
          end)
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          local s = cands[ST.pet_skill_idx % #cands + 1]
          ST.pet_skill_idx = ST.pet_skill_idx + 1
          local okd = pcall(function()
            _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, s)
          end)
          beacon("FA \230\138\128\232\131\189(\229\174\158\228\189\147\231\155\180\229\143\145): id=" .. tostring(skill_id_of(s)) .. " ok=" .. tostring(okd))
          return true
        end
        if "juneng" == mode and os.clock() - ST.no_j_t > 8 then
          ST.no_j_t = os.clock()
          beacon("FA \229\189\147\229\137\141\229\174\160\230\151\160\232\129\154\232\131\189\230\138\128\232\131\189 \226\134\146 \229\190\133\230\156\186\232\191\153\232\189\174", true)
        end
      end
      return false
    end)
    return ok and true == r
  end
  
  local function my_onfield_dead()
    local _, dead = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_TEAM)
      for _, pet in pairs(team and team.pets or {}) do
        local onfield
        pcall(function()
          onfield = pet.card and pet.card:IsExistAtField()
        end)
        if true == onfield then
          local okd, d = pcall(function()
            return pet:IsDead()
          end)
          if okd then
            return true == d
          end
          local hp = tonumber(pet.card and pet.card.hp or 0) or 0
          return hp <= 0
        end
      end
      return false
    end)
    return true == dead
  end
  
  local function try_change_pet()
    local bm = battle_main()
    if not bm then
      return
    end
    local _, showing = pcall(function()
      return bm.isShowing
    end)
    local _, changing = pcall(function()
      return bm._inPanelChanging
    end)
    if true ~= showing or true == changing then
      return
    end
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      if bm._curOperateType ~= Benum.Operation.ENUM_CHANGE then
        local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
        _G.BattleEventCenter:Dispatch(BE.CHANGE_OPERATE_TYPE, 3, true)
        return "dispatch"
      end
      local panel = bm.ChangePetPanel
      if not (panel and panel.items) or not panel:IsVisible() then
        return "wait"
      end
      for i = 1, #panel.items do
        local it = panel.items[i]
        local free
        pcall(function()
          free = it and it.statImage and not it.statImage:IsVisible()
        end)
        if true == free then
          local okc = pcall(function()
            it:_OnItemPressed()
            it:_OnItemRelease()
          end)
          if not okc then
            pcall(function()
              it:OnItemClick()
            end)
          end
          ST.chg_n = (ST.chg_n or 0) + 1
          beacon(string.format("FA \229\174\160\233\152\181\228\186\161 \226\134\146 \229\183\178\231\130\185\230\141\162\229\174\160\229\141\161#%d(ok=%s, \230\156\172\229\156\186\231\172\172%d\230\172\161)", i, tostring(okc), ST.chg_n), true)
          show_tip("\229\174\160\233\152\181\228\186\161, \229\183\178\232\135\170\229\138\168\230\141\162\229\174\160")
          return "clicked"
        end
      end
      if not ST.no_change then
        ST.no_change = true
        beacon("FA \230\141\162\229\174\160\233\157\162\230\157\191\229\188\128\228\186\134\228\189\134\230\178\161\230\156\137\229\143\175\231\130\185\231\154\132\230\180\187\229\174\160\229\141\161(\229\143\175\232\131\189\229\133\168\231\129\173) \226\134\146 \230\156\172\229\156\186\228\184\141\229\134\141\229\176\157\232\175\149", true)
      end
      return "nocard"
    end)
    if "dispatch" == r or "wait" == r then
      if not ST.chg_wait_t then
        ST.chg_wait_t = os.clock()
      end
      if os.clock() - ST.chg_wait_t > 10 then
        ST.no_change = true
        beacon("FA \230\141\162\229\174\160\233\157\162\230\157\19110s\230\178\161\229\176\177\231\187\170 \226\134\146 \230\156\172\229\156\186\230\148\190\229\188\131\232\135\170\229\138\168\230\141\162\229\174\160", true)
      end
    else
      ST.chg_wait_t = nil
    end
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
  
  local function hook_cache()
    local ok, BNM = pcall(function()
      return _G.BattleNetManager
    end)
    if not ok or type(BNM) ~= "table" or type(BNM.CacheNotify) ~= "function" then
      return false
    end
    if BNM.__fafk_hook then
      return true
    end
    BNM.__fafk_hook = true
    local orig = BNM.CacheNotify
    
    function BNM:CacheNotify(cmdId, notify, ...)
      pcall(function()
        local z = _G.ProtoCMD and _G.ProtoCMD.ZoneSvrCmd
        if z and cmdId == z.ZONE_BATTLE_FINISH_NOTIFY then
          ST.finish = {
            result = notify and notify.settle_info and notify.settle_info.result or 0,
            t = os.clock()
          }
        end
        if z and cmdId == z.ZONE_BATTLE_CMD_SYNC_NOTIFY then
          local uin = notify and notify.player_uin
          if not ST.mate_cmd_dumped then
            ST.mate_cmd_dumped = true
            beacon(string.format("FA CMD_SYNC\233\166\150\230\157\161: uin=%s \229\156\168mate\232\161\168=%s req_type=%s", tostring(uin), tostring(nil ~= uin and true == ST.mate_uins[uin]), tostring(notify and notify.req and notify.req.req_type)), true)
          end
          if uin and 0 ~= uin and ST.mate_uins[uin] then
            local me = my_uin()
            if not me or uin ~= me then
              local rt = tonumber(notify.req and notify.req.req_type or 0) or 0
              if 0 ~= rt then
                ST.mate_acted = true
                ST.mate_wait_t = nil
                if not ST.mate_ok_dumped then
                  ST.mate_ok_dumped = true
                  beacon(string.format("FA \233\152\159\229\143\139\229\183\178\229\135\186\230\139\155: uin=%s req_type=%s(1\230\138\128\232\131\189/2\230\141\162\229\174\160/3\233\129\147\229\133\183/4\230\141\149\230\141\137/5\229\190\133\230\156\186)", tostring(uin), tostring(rt)), true)
                end
              end
            end
          end
        end
        if z and cmdId == z.ZONE_BATTLE_ROLE_LEAVE_NOTIFY then
          local uin = notify and notify.player_uin
          if uin and 0 ~= uin and ST.mate_uins[uin] and not ST.mate_fled and not ST.flee_done then
            ST.mate_fled = true
            ST.fled_seen_t = os.clock()
            ST.escapes = ST.escapes + 1
            beacon(string.format("FA \233\152\159\229\143\139\231\166\187\229\156\186(uin=%s reason=%s) \226\134\146 \230\136\145\228\185\159\233\169\172\228\184\138\233\128\131", tostring(uin), tostring(notify and notify.reason)), true)
            show_tip("\233\152\159\229\143\139\232\183\145\228\186\134, \232\183\159\231\157\128\233\128\131")
          end
        end
      end)
      return orig(self, cmdId, notify, ...)
    end
    
    beacon("FriendAFK: BattleNetManager.CacheNotify\229\183\178\230\140\130\233\146\169", true)
    return true
  end
  
  local hook_done = hook_cache()
  
  function api.ext.class_hooks.BattleNetManager()
    hook_done = hook_cache() or hook_done
  end
  
  local RINT_INVITE = _G.ProtoEnum and _G.ProtoEnum.RelationInteractNotifyType and _G.ProtoEnum.RelationInteractNotifyType.RINT_INVITE or 1
  local IIT_INVITE = _G.ProtoEnum and _G.ProtoEnum.InteractInviteType and _G.ProtoEnum.InteractInviteType.IIT_INVITE_TOGETHER or 1
  local IIT_REQUEST = _G.ProtoEnum and _G.ProtoEnum.InteractInviteType and _G.ProtoEnum.InteractInviteType.IIT_REQUEST_TOGETHER or 2
  local IIT_BATTLE = _G.ProtoEnum and _G.ProtoEnum.InteractInviteType and _G.ProtoEnum.InteractInviteType.IIT_BATTLE or 8
  
  local function get_comp()
    local ok, r = try(function()
      local lp = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
      return lp and lp.InviteComponent or nil
    end)
    return ok and r or nil
  end
  
  local function on_relation(comp, notify, tag)
    if not notify then
      return
    end
    if ST.on then
      beacon(string.format("FA \230\148\182\229\136\176\233\128\154\231\159\165[%s]: ntype=%s itype=%s uin1=%s uin2=%s target=%s param=%s", tostring(tag or "?"), tostring(notify.notify_type), tostring(notify.interact_type), tostring(notify.uin1), tostring(notify.uin2), tostring(notify.target_uin), notify.interact_param and "\230\156\137" or "\230\151\160"), true)
    end
    if notify.notify_type ~= RINT_INVITE then
      return
    end
    local it = notify.interact_type
    if it == IIT_BATTLE then
      beacon("FA: PVP\229\175\185\230\136\152\233\130\128\232\175\183\229\191\189\231\149\165(\231\153\189\229\144\141\229\141\149\229\143\170\230\148\190\231\137\181\230\137\139/\230\177\130\229\184\166\229\184\166)", true)
      return
    end
    if it ~= IIT_INVITE and it ~= IIT_REQUEST then
      return
    end
    local uin
    if it == IIT_REQUEST then
      uin = notify.uin2
    else
      uin = notify.uin1
    end
    if not uin or 0 == uin then
      uin = notify.target_uin
    end
    if not uin or 0 == uin then
      return
    end
    pcall(function()
      local me = comp.owner
      if me and uin == me:GetLogicId() then
        beacon("FA: \229\175\185\230\150\185uin=\232\135\170\229\183\177, \232\183\179\232\191\135(uin=" .. tostring(uin) .. ")", true)
        uin = nil
      end
    end)
    if not uin then
      return
    end
    local la = ST.last_acc
    if la and la.uin == uin and la.it == it and os.clock() - la.t < 5 then
      return
    end
    ST.last_acc = {
      uin = uin,
      it = it,
      t = os.clock()
    }
    ST.accept_q = {
      uin = uin,
      it = it,
      param = notify.interact_param,
      t = os.clock() + gauss(1.5, 0.3)
    }
    beacon(string.format("FA \230\142\146\233\152\159\230\142\165\229\143\151: type=%s(%s) uin=%s \229\187\182\232\191\159%.1fs", tostring(it), it == IIT_REQUEST and "\230\177\130\229\184\166\229\184\166" or "\231\137\181\230\137\139", tostring(uin), ST.accept_q.t - os.clock()), true)
  end
  
  local function hook_comp()
    local comp = get_comp()
    if not comp then
      return false
    end
    local did = false
    if not comp.__fafk_hook then
      if type(comp.OnRelationInteract) ~= "function" or "function" ~= type(comp.OnInviteNty) then
        return did
      end
      comp.__fafk_hook = true
      local orig_rel = comp.OnRelationInteract
      
      function comp:OnRelationInteract(notify)
        local okr = pcall(orig_rel, self, notify)
        if not okr then
          beacon("FA: \229\174\152\230\150\185OnRelationInteract\229\188\130\229\184\184(\229\183\178\229\144\158)", true)
        end
        if ST.on then
          pcall(on_relation, self, notify, "rel")
        end
      end
      
      local orig_nty = comp.OnInviteNty
      
      function comp:OnInviteNty(nty, reqMsg)
        local okr = pcall(orig_nty, self, nty, reqMsg)
        if not okr then
          beacon("FA: \229\174\152\230\150\185OnInviteNty\229\188\130\229\184\184(\229\183\178\229\144\158)", true)
        end
        if ST.on then
          pcall(on_relation, self, nty, "nty")
        end
      end
      
      beacon("FriendAFK: InviteComponent \229\143\140\229\133\165\229\143\163\229\183\178\230\140\130\233\146\169(OnRelationInteract/OnInviteNty)", true)
      did = true
    end
    pcall(function()
      local zs = _G.ZoneServer
      local dic = zs and zs.protocolEventDic
      if not dic then
        return
      end
      local pid = _G.ProtoCMD and _G.ProtoCMD.ZoneSvrCmd and _G.ProtoCMD.ZoneSvrCmd.ZONE_SCENE_RELATION_INTERACT_NOTIFY
      if not pid then
        return
      end
      local list = dic[pid]
      if not list then
        return
      end
      for i = 1, #list do
        local ev = list[i]
        if ev and ev.target == comp and not ev.__fafk and type(ev.handler) == "function" then
          local orig = ev.handler
          
          function ev.handler(target, nty, reqMsg)
            local okr = pcall(orig, target, nty, reqMsg)
            if not okr then
              beacon("FA: \229\174\152\230\150\185OnInviteNty(\229\141\143\232\174\174\231\155\145\229\144\172)\229\188\130\229\184\184(\229\183\178\229\144\158)", true)
            end
            if ST.on then
              pcall(on_relation, target, nty, "proto")
            end
          end
          
          ev.__fafk = true
          beacon("FriendAFK: \229\141\143\232\174\174\231\155\145\229\144\172\229\153\168\229\191\171\231\133\167\229\183\178\230\148\185\229\134\153(pid=" .. tostring(pid) .. ")", true)
          did = true
        end
      end
    end)
    return did or comp.__fafk_hook and true or false
  end
  
  local function battle_reset()
    ST.b_active = false
    ST.juneng = false
    ST.mate_fled = false
    ST.fled_seen_t = nil
    ST.flee_done = false
    ST.mate_acted = false
    ST.round_n = nil
    ST.mate_cmd_dumped = false
    ST.mate_ok_dumped = false
    ST.mate_wait_t = nil
    ST.dumped = false
    ST.jdumped = false
    ST.no_change = false
    ST.chg_n = 0
    ST.chg_wait_t = nil
    ST.has_shield = false
    ST.shell_seen = false
    ST.finish = nil
    ST.pet_skill_idx = 0
    ST.no_change = false
    ST.chg_n = 0
    ST.chg_wait_t = nil
  end
  
  local function battle_init()
    ST.b_active = true
    ST.b_t = os.clock()
    ST.battles = ST.battles + 1
    ST.b_kind = "NORMAL"
    ST.juneng = false
    ST.mate_fled = false
    ST.fled_seen_t = nil
    ST.flee_done = false
    ST.mate_acted = false
    ST.round_n = nil
    ST.mate_cmd_dumped = false
    ST.mate_ok_dumped = false
    ST.mate_wait_t = nil
    ST.dumped = false
    ST.jdumped = false
    ST.pet_skill_idx = 0
    ST.last_cast = nil
    ST.finish = nil
    local bt
    pcall(function()
      bt = _G.BattleManager.battleRuntimeData.battleType
    end)
    local n, fled, us = mate_scan()
    ST.mates_n = n
    local hs, sm, all_sh = shield_state()
    ST.has_shield = hs
    ST.all_shielded = all_sh
    ST.shell_seen = hs or sm
    if hs then
      ST.b_kind = "SHELL"
    end
    local parts = {}
    for _, pet in pairs(enemy_pets()) do
      try(function()
        local hp = tonumber(pet.card and pet.card.hp or 0) or 0
        local sh, mx = 0, 0
        pcall(function()
          sh = pet.health and pet.health:GetShield() or 0
        end)
        pcall(function()
          mx = pet.health and pet.health:GetMaxShield() or 0
        end)
        parts[#parts + 1] = string.format("hp%s/\231\155\190%s/%s", tostring(hp), tostring(sh), tostring(mx))
      end)
    end
    beacon(string.format("FA \231\172\172%d\229\156\186\229\188\128\230\137\147: type=%s \233\152\159\229\145\152=[\230\136\145+%s](%d\228\186\186)%s \230\149\140=[%s] \229\163\179\230\136\152=%s", ST.battles, tostring(bt), us or "-", n, fled and "(\229\183\178\233\128\131)" or "", table.concat(parts, " "), tostring(ST.b_kind == "SHELL")), true)
    if 0 == n then
      beacon("FA \229\141\149\228\186\186\230\136\152\230\150\151(\230\151\160\233\152\159\229\143\139) \226\134\146 \231\133\167\229\184\184\232\183\159\231\157\128\230\137\147", true)
    end
    ST.next_act = os.clock() + wait(1.5, 0.5)
  end
  
  local function step_flee()
    if not in_battle() then
      ST.mate_fled = false
      ST.fled_seen_t = nil
      beacon("FA \229\183\178\233\128\131\229\135\186\230\136\152\230\150\151 (" .. summary() .. ")", true)
      show_tip("\233\152\159\229\143\139\233\128\131\232\183\145, \229\183\178\232\183\159\233\154\143\233\128\131\229\135\186")
      return
    end
    if os.clock() - (ST.fled_seen_t or 0) > (CFG.escape_to or 20) then
      ST.mate_fled = false
      ST.fled_seen_t = nil
      ST.flee_done = true
      beacon("FA \233\128\131\232\183\145" .. tostring(CFG.escape_to or 20) .. "s\230\156\170\231\148\159\230\149\136(\231\187\132\233\152\159\230\136\152\229\143\175\232\131\189\231\166\129\233\128\131?) \230\148\190\229\188\131, \229\155\158\229\189\146\232\183\159\232\191\155", true)
      return
    end
    do_escape()
    ST.next_act = os.clock() + wait(1.0, 0.35)
  end
  
  local function step_battle()
    if not in_battle() then
      local fr = ST.finish and ST.finish.result
      battle_reset()
      beacon(string.format("FA \230\136\152\230\150\151\231\187\147\230\157\159: result=%s (%s)", tostring(fr), summary()), true)
      show_tip("\229\165\189\229\143\139\230\140\130\230\156\186: \230\136\152\230\150\151\231\187\147\230\157\159 " .. summary())
      return
    end
    if ST.mate_fled then
      step_flee()
      return
    end
    pcall(function()
      local r = _G.BattleManager:GetCurRound()
      if r ~= ST.round_n then
        ST.round_n = r
        ST.mate_acted = false
        ST.mate_cmd_dumped = false
        ST.mate_wait_t = nil
      end
    end)
    if not (1 ~= CFG.follow_flee or ST.flee_done) or 1 == CFG.mate_first then
      local n, fled, us = mate_scan()
      ST.mates_n = n
      if fled then
        ST.mate_fled = true
        ST.fled_seen_t = os.clock()
        ST.escapes = ST.escapes + 1
        beacon("FA \233\152\159\229\143\139\233\128\131\232\183\145(" .. tostring(us) .. ") \226\134\146 \230\136\145\228\185\159\233\169\172\228\184\138\233\128\131", true)
        show_tip("\233\152\159\229\143\139\232\183\145\228\186\134, \232\183\159\231\157\128\233\128\131")
        return
      end
    end
    if os.clock() - ST.shield_t > (ST.shell_seen and 0.5 or 2) then
      ST.shield_t = os.clock()
      local hs, sm, all_sh = shield_state()
      ST.has_shield = hs
      ST.all_shielded = all_sh
      if sm or hs then
        ST.shell_seen = true
      end
      if ST.shell_seen then
        local want_j = not all_sh and 1 == CFG.shell_juneng
        if want_j ~= ST.juneng then
          ST.juneng = want_j
          if ST.juneng then
            beacon("FA \230\156\137\230\149\140\230\151\160\231\155\190 \226\134\146 \229\129\156\230\137\139\229\143\170\232\129\154\232\131\189(\228\184\141\232\174\184\230\137\147\230\173\187/\228\184\141\232\174\184\228\184\162\231\144\131)", true)
            show_tip("\229\163\179\231\160\180\228\186\134, \229\143\170\230\140\137\232\129\154\232\131\189")
          elseif ST.b_kind == "SHELL" then
            beacon("FA \229\133\168\229\145\152\231\155\190\229\156\168 \226\134\146 \232\183\159\231\157\128\230\137\147\231\155\190", true)
          end
        end
      end
    end
    if not ST.no_change and my_onfield_dead() then
      try_change_pet()
      ST.next_act = os.clock() + wait(0.8, 0.3)
      return
    end
    if ST.juneng then
      press_skill("juneng")
    elseif 1 == CFG.follow_fight then
      local go = true
      if 1 == CFG.mate_first and ST.mates_n > 0 and not ST.mate_acted and not ST.shell_seen then
        if not ST.mate_wait_t then
          ST.mate_wait_t = os.clock()
        end
        if os.clock() - ST.mate_wait_t < (tonumber(CFG.mate_first_to) or 30) then
          go = false
        end
      end
      if go then
        if press_skill(nil) then
          ST.last_cast = os.clock()
        end
        click_enemy_pet()
      end
    end
    ST.next_act = os.clock() + wait(1.3, 0.45)
  end
  
  local function step_on()
    if ST.accept_q and os.clock() >= ST.accept_q.t then
      local q = ST.accept_q
      ST.accept_q = nil
      local comp = get_comp()
      if comp then
        local oka, err = pcall(function()
          comp:InviteAccept(q.uin, q.it, q.param, true)
        end)
        if not oka then
          beacon("FA InviteAccept\229\164\177\232\180\165: " .. tostring(err), true)
        else
          ST.accepts = ST.accepts + 1
          ST.cur = {
            kind = q.it == IIT_REQUEST and "\230\177\130\229\184\166\229\184\166" or "\231\137\181\230\137\139",
            uin = q.uin
          }
          beacon(string.format("FA \230\142\165\229\143\151\233\130\128\232\175\183#%d: type=%s(%s) uin=%s", ST.accepts, tostring(q.it), q.it == IIT_REQUEST and "\230\177\130\229\184\166\229\184\166" or "\231\137\181\230\137\139", tostring(q.uin)), true)
          if q.it == IIT_REQUEST then
            ST.cancel_q = os.clock() + (tonumber(CFG.cancel_delay) or 2.5)
          else
            show_tip("\229\183\178\232\135\170\229\138\168\230\142\165\229\143\151\231\137\181\230\137\139\233\130\128\232\175\183")
          end
        end
      end
    end
    if ST.cancel_q and os.clock() >= ST.cancel_q then
      ST.cancel_q = nil
      local comp = get_comp()
      if comp then
        local okc = pcall(function()
          comp:InteractCancel(false, true)
        end)
        ST.cancels = ST.cancels + 1
        if ST.cur then
          ST.cur.kind = "\232\183\159\233\154\143(\231\137\181\230\137\139\229\183\178\229\143\150\230\182\136)"
        end
        beacon(string.format("FA \230\177\130\229\184\166\229\184\166: \229\183\178\229\143\150\230\182\136\231\137\181\230\137\139 ok=%s (%s)", tostring(okc), summary()), true)
        show_tip("\230\177\130\229\184\166\229\184\166\229\183\178\230\142\165\229\143\151, \231\137\181\230\137\139\229\183\178\229\143\150\230\182\136")
      end
    end
    if not in_battle() then
      if ST.b_active then
        local fr = ST.finish and ST.finish.result
        battle_reset()
        beacon(string.format("FA \230\136\152\230\150\151\231\187\147\230\157\159: result=%s (%s)", tostring(fr), summary()), true)
        show_tip("\229\165\189\229\143\139\230\140\130\230\156\186: \230\136\152\230\150\151\231\187\147\230\157\159 " .. summary())
      end
      if os.clock() - ST.comp_t > 3 then
        ST.comp_t = os.clock()
        hook_comp()
      end
      ST.next_act = os.clock() + 0.5
      return
    end
    if os.clock() < ST.next_act then
      return
    end
    if not ST.b_active then
      battle_init()
      return
    end
    step_battle()
  end
  
  local cfg_t = 0
  
  local function tick()
    hook_done = hook_cache() or hook_done
    pcall(state_write)
    if os.clock() - cfg_t > 0.5 then
      cfg_t = os.clock()
      cfg_load()
    end
    if not ST.on then
      return
    end
    local ok, err = pcall(step_on)
    if not ok then
      beacon("FA ERR: " .. tostring(err), true)
      ST.next_act = os.clock() + 2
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
      return t:match("afk%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  
  local function fa_set(on)
    cfg_load()
    ST.on = on
    if ST.on then
      hook_comp()
      if in_battle() then
        ST.b_active = false
      end
      ST.comp_t = 0
      show_tip("\229\165\189\229\143\139\230\140\130\230\156\186: \229\188\128(\231\137\181\230\137\139/\230\177\130\229\184\166\229\184\166\232\135\170\229\138\168\230\142\165, \230\136\152\230\150\151\232\183\159\232\191\155)")
      beacon("FriendAFK ON(\231\189\145\233\161\181)", true)
    else
      ST.cancel_q = nil
      show_tip("\229\165\189\229\143\139\230\140\130\230\156\186: \229\133\179 " .. summary())
      beacon("FriendAFK OFF", true)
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
    if nil == v or "1" == v == ST.on then
      return
    end
    fa_set("1" == v)
  end
  beacon("FriendAFK v2 installed(\229\165\189\229\143\139\231\186\175\230\140\130\230\156\186: \231\137\181\230\137\139/\230\177\130\229\184\166\229\184\166\232\135\170\229\138\168\230\142\165(\229\144\142\232\128\133\229\187\182\230\151\182\229\143\150\230\182\136)/" .. "\233\152\159\229\143\139\230\137\147\232\183\159\231\157\128\230\137\147/\233\152\159\229\143\139\233\128\131\232\183\159\231\157\128\233\128\131/\231\160\180\229\163\179\230\136\152\229\163\179\231\160\180\229\143\170\230\140\137\232\129\154\232\131\189): \231\189\145\233\161\181dock\229\188\128\229\133\179\230\142\167\229\136\182(\233\187\152\232\174\164\229\133\179); config=" .. CFG_PATH, true)
  return true
end

return M
