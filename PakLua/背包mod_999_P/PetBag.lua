local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  local EXT = api.ext
  local okrj, rapidjson = pcall(require, "rapidjson")
  if not okrj or type(rapidjson) ~= "table" then
    beacon("PetBag: rapidjson\228\184\141\229\143\175\231\148\168, mod\229\129\156\231\148\168", true)
    return true
  end
  local HOME = "table" == type(os) and type(os.getenv) == "function" and os.getenv("USERPROFILE") or "C:/Users/WindH"
  -- [多开v2] 路径函数化: 动态求值跟随 _G.ROCO_BASE (登录前=共享旧树兜底)
  local function DIR()
    return (_G.ROCO_BASE or HOME .. "/Desktop/rocomods") .. "/petbag"
  end
  local function SNAP_PATH() return DIR() .. "/pets_full.json" end
  local function CMD_PATH() return DIR() .. "/release_cmd.json" end
  local function RES_PATH() return DIR() .. "/release_result.json" end
  local function AUTO_PATH() return DIR() .. "/auto_rules.json" end
  local function LOG_PATH() return DIR() .. "/release_log.txt" end
  
  local function log_line(s)
    local okf, f = pcall(io.open, LOG_PATH(),"a")
    if okf and f then
      f:write(os.date("%Y-%m-%d %H:%M:%S ") .. s .. "\n")
      f:close()
    end
  end
  
  local ATTR_CN = {
    [79] = "\231\148\159\229\145\189",
    [80] = "\231\137\169\230\148\187",
    [81] = "\233\173\148\230\148\187",
    [82] = "\231\137\169\233\152\178",
    [83] = "\233\173\148\233\152\178",
    [84] = "\233\128\159\229\186\166"
  }
  
  local function jarr(t)
    if rapidjson and rapidjson.array then
      local ok, r = pcall(rapidjson.array, t)
      if ok and nil ~= r then
        return r
      end
    end
    return t
  end
  
  local function in_battle()
    local ok, r = pcall(function()
      return _G.BattleManager:IsInBattle() == true
    end)
    return ok and true == r
  end
  
  local function conf_name(pd)
    local ok, nm = pcall(function()
      local c = _G.DataConfigManager:GetPetbaseConf(pd.base_conf_id or pd.conf_id or 0)
      return c and c.name or ""
    end)
    return ok and nm or ""
  end
  
  local ATTR_SLOTS = {
    "hp",
    "attack",
    "defense",
    "special_attack",
    "special_defense",
    "speed"
  }
  
  local function attr_nums(pd, key)
    local out = {
      0,
      0,
      0,
      0,
      0,
      0
    }
    pcall(function()
      local ai = pd.attribute_info
      if type(ai) == "table" then
        for i, s in ipairs(ATTR_SLOTS) do
          local slot = ai[s]
          if type(slot) == "table" then
            out[i] = tonumber(slot[key]) or 0
          end
        end
      end
    end)
    return out
  end
  
  local function nature_str(pd)
    local nid = pd.nature
    if not nid then
      return ""
    end
    local ok, s = pcall(function()
      local c = _G.DataConfigManager:GetNatureConf(nid)
      if not c then
        return tostring(nid)
      end
      local s2 = c.name or tostring(nid)
      local p = ATTR_CN[c.positive_effect]
      local n2 = ATTR_CN[c.negative_effect]
      if p and n2 then
        s2 = s2 .. "+" .. p .. "-" .. n2
      end
      return s2
    end)
    return ok and s or ""
  end
  
  local function pet_forms(pd)
    local out = {}
    local mut = tonumber(pd.mutation_type) or 0
    if 1 == mut % 2 then
      out[#out + 1] = "\229\188\130\232\137\178"
    end
    if 1 == math.floor(mut / 2) % 2 or 1 == math.floor(mut / 4) % 2 or 1 == math.floor(mut / 32) % 2 or 1 == math.floor(mut / 128) % 2 then
      out[#out + 1] = "\230\183\183\228\185\177"
    end
    local blood = tonumber(pd.blood_id) or 0
    if 24 == blood then
      out[#out + 1] = "\229\165\135\229\188\130"
    end
    if 23 == blood then
      out[#out + 1] = "\230\177\161\230\159\147"
    end
    local gi = pd.glass_info
    local gt = gi and tonumber(gi.glass_type) or 0
    if 1 == gt then
      out[#out + 1] = "\231\130\171\229\189\169"
    end
    if 2 == gt then
      out[#out + 1] = "\231\144\137\231\146\131"
    end
    return out
  end
  
  local function skills_of(pd)
    local pos_id = {}
    pcall(function()
      local sdata = pd.skill and pd.skill.skill_data
      if type(sdata) == "table" then
        for _, v in ipairs(sdata) do
          if v.is_equipped and v.pos and v.pos > 0 and v.pos < 5 then
            pos_id[v.pos] = tonumber(v.id) or 0
          end
        end
      end
    end)
    local arr = {}
    for i = 1, 4 do
      arr[i] = pos_id[i] or 0
    end
    return arr
  end
  
  local PU
  local can_cache = {}
  local can_order = {}
  local can_inorder = {}
  local can_rr = 0
  local cf_log_pu = false
  local cf_log_chk = false
  
  local function can_free(pd, gid)
    local ent = can_cache[gid]
    local m0 = tonumber(pd.partner_mark) or 0
    local f0 = tonumber(pd.pet_status_flags) or 0
    if ent and ent.v >= 0 and ent.mark == m0 and ent.flags == f0 then
      return ent.v
    end
    if nil == PU then
      local okPU, m = pcall(require, "NewRoco.Utils.PetUtils")
      PU = okPU and type(m) == "table" and m or nil
    end
    if nil == PU then
      if not cf_log_pu then
        cf_log_pu = true
        log_line("CF require PetUtils\229\164\177\232\180\165(mod\229\138\160\232\189\189\230\151\169\228\186\142\230\168\161\229\157\151\230\179\168\229\134\140; \229\144\142\231\187\173\229\191\171\231\133\167\232\135\170\229\138\168\233\135\141\232\175\149)")
      end
      return -1
    end
    local okc, r = pcall(PU.CheckPetIsCanFree, pd, true)
    local v = not okc and -1 or true == r and 1 or 0
    if v >= 0 then
      if nil == can_inorder[gid] then
        can_inorder[gid] = true
        can_order[#can_order + 1] = gid
      end
      can_cache[gid] = {
        v = v,
        mark = m0,
        flags = f0
      }
    elseif not cf_log_chk then
      cf_log_chk = true
      log_line("CF CheckPetIsCanFree\229\188\130\229\184\184 gid=" .. tostring(gid) .. ": " .. tostring(r))
    end
    return v
  end
  
  local snap_last
  
  local function get_pdm()
    local ok, PDM = pcall(function()
      return _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel or nil
    end)
    if ok and type(PDM) == "table" and "table" == type(PDM.petGidMap) then
      return PDM
    end
    local okr, M = pcall(require, "Data.Global.PlayerDataModel")
    if okr and type(M) == "table" and "table" == type(M.petGidMap) then
      return M
    end
    return nil
  end
  
  local function build_snapshot(new_can_max)
    local PDM = get_pdm()
    if not PDM then
      return nil, 0
    end
    local boxes_raw = {}
    pcall(function()
      local pi = PDM.playerInfo and PDM.playerInfo.pet_info
      local bi = pi and pi.backpack_info
      if bi and type(bi.boxes) == "table" then
        boxes_raw = bi.boxes
      end
    end)
    local boxes, loc = {}, {}
    for _, b in ipairs(boxes_raw) do
      local gids = {}
      local garr = type(b.pet_gid) == "table" and b.pet_gid or {}
      for i, g in ipairs(garr) do
        local gg = tonumber(g) or 0
        gids[i] = gg
        if 0 ~= gg then
          loc[gg] = tostring(b.box_id or "?") .. ":" .. i
        end
      end
      local lk = 0
      if b.lock == true or 0 ~= (tonumber(b.lock) or 0) then
        lk = 1
      end
      boxes[#boxes + 1] = {
        id = tonumber(b.box_id) or 0,
        nm = tostring(b.box_name or ""),
        lock = lk,
        mark = tonumber(b.mark_type) or 0,
        vac = tonumber(b.vacancy_num) or 0,
        gids = jarr(gids)
      }
    end
    local teams_out = {}
    pcall(function()
      local pi2 = PDM.playerInfo and PDM.playerInfo.pet_info
      if pi2 and type(pi2.team_infos) == "table" then
        for _, ti in ipairs(pi2.team_infos) do
          local arr = {}
          if "table" == type(ti.teams) then
            for i, t in ipairs(ti.teams) do
              local gids = {}
              if "table" == type(t.pet_infos) then
                for _, pe in ipairs(t.pet_infos) do
                  if type(pe) == "table" and pe.pet_gid then
                    gids[#gids + 1] = tonumber(pe.pet_gid) or 0
                  end
                end
              end
              arr[#arr + 1] = {
                gids = jarr(gids)
              }
            end
          end
          teams_out[#teams_out + 1] = {
            tt = tonumber(ti.team_type) or 0,
            main = tonumber(ti.main_team_idx) or 0,
            teams = jarr(arr)
          }
        end
      end
    end)
    local pets, new_can = {}, 0
    local srv_now = 0
    pcall(function()
      srv_now = _G.ZoneServer:GetServerTime() / 1000
    end)
    
    local function gv_of(pd)
      local t = pd.together_catch_info
      if type(t) ~= "table" or not t.is_onwer_catch then
        return 0
      end
      local dl = tonumber(t.transfer_deadline) or 0
      if dl > 0 and srv_now > 0 and dl <= srv_now then
        return 0
      end
      return 1
    end
    
    if type(PDM.petGidMap) == "table" then
      for _, pd in pairs(PDM.petGidMap) do
        if type(pd) == "table" and pd.gid then
          local g = tonumber(pd.gid) or 0
          local ent = can_cache[g]
          local cf
          if ent and ent.v >= 0 and ent.mark == (tonumber(pd.partner_mark) or 0) and ent.flags == (tonumber(pd.pet_status_flags) or 0) then
            cf = ent.v
          elseif new_can_max > new_can then
            cf = can_free(pd, g)
            new_can = new_can + 1
          else
            cf = -1
          end
          pets[#pets + 1] = {
            gid = g,
            nick = tostring(pd.name or ""),
            sp = conf_name(pd),
            base = tonumber(pd.base_conf_id or pd.conf_id or 0),
            lv = tonumber(pd.level) or 0,
            exp = tonumber(pd.exp) or 0,
            nat = nature_str(pd),
            nat_id = tonumber(pd.nature) or 0,
            sex = tonumber(pd.gender) or 0,
            tal = jarr(attr_nums(pd, "talent")),
            bp = jarr(attr_nums(pd, "base_point")),
            forms = jarr(pet_forms(pd)),
            mark = tonumber(pd.partner_mark) or 0,
            flags = tonumber(pd.pet_status_flags) or 0,
            cf = cf,
            gv = gv_of(pd),
            sk = skills_of(pd),
            loc = loc[g] or "bag",
            voice = tonumber(pd.voice) or 0
          }
        end
      end
    end
    if type(PDM.petGidMap) == "table" and #can_order > 0 then
      local dead = {}
      for _ = 1, math.min(30, #can_order) do
        can_rr = can_rr + 1
        if can_rr > #can_order then
          can_rr = 1
        end
        local rg = can_order[can_rr]
        local rpd = PDM.petGidMap[rg]
        if type(rpd) == "table" and rpd.gid then
          can_cache[rg] = nil
          can_free(rpd, rg)
        else
          dead[#dead + 1] = rg
        end
      end
      for _, rg in ipairs(dead) do
        can_cache[rg] = nil
        can_inorder[rg] = nil
        for j, v in ipairs(can_order) do
          if v == rg then
            table.remove(can_order, j)
            break
          end
        end
      end
    end
    return {
      n = #pets,
      pets = jarr(pets),
      boxes = jarr(boxes),
      teams = jarr(teams_out)
    }, new_can
  end
  
  local last_snap
  
  local function write_snapshot(new_can_max)
    local snap, _ = build_snapshot(new_can_max)
    if not snap then
      return
    end
    last_snap = snap
    local okj, s = pcall(rapidjson.encode, snap)
    if not okj or type(s) ~= "string" then
      return
    end
    local okf, f = pcall(io.open, SNAP_PATH(),"w")
    if okf and f then
      f:write(s)
      f:close()
    end
  end
  
  local done_id
  
  local function write_result(t)
    t = t or {}
    local okj, s = pcall(rapidjson.encode, t)
    if okj and type(s) == "string" then
      local okf, f = pcall(io.open, RES_PATH(),"w")
      if okf and f then
        f:write(s)
        f:close()
      end
    end
  end
  
  local function consume_cmd(id)
    -- 处理完的放生指令清掉, 防游戏重开/mod重载后把旧指令当新指令再判过期
    pcall(function()
      local okf, f = pcall(io.open, CMD_PATH(), "r")
      if okf and f then
        local s = f:read("*a") or ""
        f:close()
        if "" ~= s then
          local okd, d = pcall(rapidjson.decode, s)
          if okd and type(d) == "table" and tostring(d.id) == tostring(id) then
            os.remove(CMD_PATH())
          end
        end
      end
    end)
  end
  
  local SUPPRESS_CMD
  local suppress_arm = false
  local suppress_fire = false
  local suppress_fire_at = 0
  local mm_hooked = false
  local pd_hooked = false
  
  local function setup_suppress()
    if not mm_hooked then
      local c = _G.NPCShopUIModuleCmd
      local MM = _G.NRCModuleManager
      if type(c) == "table" and type(MM) == "table" and type(MM.DoCmd) == "function" then
        SUPPRESS_CMD = c.OpenNPCShopItemRewardsPanel
        if SUPPRESS_CMD then
          local orig = MM.DoCmd
          
          function MM:DoCmd(cmd, ...)
            if suppress_fire and cmd == SUPPRESS_CMD and os.clock() - suppress_fire_at < 1 then
              suppress_fire = false
              return
            end
            return orig(self, cmd, ...)
          end
          
          mm_hooked = true
          log_line("AUTO \229\165\150\229\138\177\231\170\151\229\177\143\232\148\189\233\146\169\229\183\178\232\163\133: " .. tostring(SUPPRESS_CMD))
        end
      end
    end
    if not pd_hooked then
      local pd = get_pdm()
      if type(pd) == "table" and "function" == type(pd.OnPetFree) and not pd.__pb_petfree_wrap then
        local orig = pd.OnPetFree
        pd.__pb_petfree_wrap = true
        
        function pd:OnPetFree(...)
          if suppress_arm then
            suppress_arm = false
            suppress_fire = true
            suppress_fire_at = os.clock()
          end
          return orig(self, ...)
        end
        
        pd_hooked = true
        log_line("AUTO OnPetFree\229\133\179\232\129\148\233\146\169\229\183\178\232\163\133")
      end
    end
  end
  
  local auto_sig
  local auto_rules = {}
  local auto_on = false
  local auto_vprot = true      -- 保留声音极值(声音±100不自动放生, 默认开)
  local auto_vprot_dd = true   -- 双防性格(物防/魔防互换)的声音极值不留(默认开)
  local auto_q
  local auto_next_at = 0
  local PFT_CUR_PAGE_QUICK = 4
  pcall(function()
    PFT_CUR_PAGE_QUICK = _G.ProtoEnum.PetFreeType.PFT_CUR_PAGE_QUICK
  end)
  local ft_map
  local ft_hooked = false
  
  local function setup_freetype()
    if ft_hooked then
      return
    end
    local ok, PU = pcall(function()
      return _G.NRCModuleManager:GetModule("PetUIModule")
    end)
    if not ok or type(PU) ~= "table" or type(PU.HasPanel) ~= "function" or "function" ~= type(PU.GetPanel) then
      return
    end
    if PU.__pb_ft_wrap then
      ft_hooked = true
      return
    end
    local orig_hp, orig_gp = PU.HasPanel, PU.GetPanel
    PU.__pb_ft_wrap = true
    
    function PU:HasPanel(name, ...)
      if ft_map and "NewPetBag" == name then
        return true
      end
      return orig_hp(self, name, ...)
    end
    
    function PU:GetPanel(name, ...)
      if ft_map and "NewPetBag" == name then
        return {
          GetPetGidToFreeTypeMap = function()
            return ft_map
          end
        }
      end
      return orig_gp(self, name, ...)
    end
    
    ft_hooked = true
    log_line("AUTO free_type\230\179\168\229\133\165\233\146\169\229\183\178\232\163\133(PFT_CUR_PAGE_QUICK=" .. tostring(PFT_CUR_PAGE_QUICK) .. ")")
  end
  
  local function free_by_cmd(gids)
    setup_freetype()
    if not ft_hooked then
      return pcall(function()
        _G.NRCModuleManager:DoCmd(_G.PetUIModuleCmd.SendFangShengPet, gids, false)
      end)
    end
    ft_map = {}
    for _, g in ipairs(gids) do
      ft_map[g] = PFT_CUR_PAGE_QUICK
    end
    local ok2, err2 = pcall(function()
      _G.NRCModuleManager:DoCmd(_G.PetUIModuleCmd.SendFangShengPet, gids, false)
    end)
    ft_map = nil
    return ok2, err2
  end
  
  local function load_auto_rules()
    local okf, f = pcall(io.open, AUTO_PATH(),"r")
    if not okf or not f then
      if "" ~= auto_sig then
        auto_sig = ""
        auto_rules = {}
      end
      return
    end
    local s = f:read("*a") or ""
    f:close()
    if s == auto_sig then
      return
    end
    auto_sig = s
    auto_rules = {}
    local function bool_opt(v, dflt)
      if v == false or v == 0 or v == "0" or v == "false" then
        return false
      end
      if v == true or v == 1 or v == "1" or v == "true" then
        return true
      end
      return dflt
    end
    local okd, data = pcall(rapidjson.decode, s)
    if okd and type(data) == "table" then
      auto_on = data.en == true
      auto_vprot = bool_opt(data.vprot, true)
      auto_vprot_dd = bool_opt(data.vprot_dd, true)
      if "table" == type(data.rules) then
        for _, r in ipairs(data.rules) do
          local lo = tonumber(r.lo) or tonumber(r.pct) or 0
          local hi = tonumber(r.hi) or tonumber(r.pct) or 0
          local runs = {}
          if "table" == type(r.runs) then
            for _, pr in ipairs(r.runs) do
              local pf = tonumber(pr[1] or pr.from) or 0
              local pt = tonumber(pr[2] or pr.to) or 0
              if pf >= 1 and pf <= pt then
                runs[#runs + 1] = {pf, pt}
              end
            end
          else
            local pf = tonumber(r.from) or 0
            local pt = tonumber(r.to) or 0
            if pf >= 1 and pf <= pt then
              runs[1] = {pf, pt}
            end
          end
          if #runs > 0 and lo >= 1 and lo <= hi and hi <= 100 then
            auto_rules[#auto_rules + 1] = {
              runs = runs,
              lo = lo,
              hi = hi
            }
          end
        end
      end
    end
    log_line("AUTO \232\167\132\229\136\153\232\189\189\229\133\165: " .. #auto_rules .. "\230\157\161" .. (auto_on and "" or " (\230\128\187\229\188\128\229\133\179\229\133\179)"))
  end
  
  -- 加防性格: 性格加项为 物防(82) 或 魔防(83), 不管减项是什么
  local function is_double_def_nature(pd)
    local nid = pd and pd.nature
    if not nid then
      return false
    end
    local ok, r = pcall(function()
      local c = _G.DataConfigManager:GetNatureConf(nid)
      if not c then
        return false
      end
      local p = tonumber(c.positive_effect)
      if p ~= nil then
        return p == 82 or p == 83
      end
      local s = tostring(c.name or "") .. (ATTR_CN[tonumber(c.positive_effect)] or "")
      return s:find("\231\137\169\233\152\178", 1, true) ~= nil or s:find("\233\173\148\233\152\178", 1, true) ~= nil
    end)
    return ok and r == true
  end

  -- 自动放生声音极值保护: vprot开 且 pd.voice为±100 才保护; vprot_dd开时加物防/魔防性格不保护(不留)
  local function voice_protected(pd)
    if not auto_vprot then
      return false
    end
    local v = tonumber(pd and pd.voice)
    if v == nil or not (v <= -100 or v >= 100) then
      return false
    end
    if auto_vprot_dd and is_double_def_nature(pd) then
      return false
    end
    return true
  end

  local function auto_check(snap)
    if not auto_on or type(snap) ~= "table" or auto_q or 0 == #auto_rules then
      return
    end
    local PDM = get_pdm()
    if not PDM or "table" ~= type(PDM.petGidMap) or in_battle() then
      return
    end
    local trig = {}
    for _, r in ipairs(auto_rules) do
      local fill_sum, cap_sum = 0, 0
      local run_boxes = {}
      for _, seg in ipairs(r.runs) do
        for _, b in ipairs(snap.boxes or {}) do
          local bid = tonumber(b.id) or 0
          if bid >= seg[1] and bid <= seg[2] and 0 == (tonumber(b.lock) or 0) then
            local gids = "table" == type(b.gids) and b.gids or {}
            cap_sum = cap_sum + #gids
            for _, g in ipairs(gids) do
              if (tonumber(g) or 0) > 0 then
                fill_sum = fill_sum + 1
              end
            end
            run_boxes[#run_boxes + 1] = bid
          end
        end
      end
      if cap_sum > 0 and fill_sum > 0 then
        local pct = math.floor(fill_sum * 100 / cap_sum)
        if pct >= r.lo and pct <= r.hi then
          for _, bid in ipairs(run_boxes) do
            trig[bid] = true
          end
        end
      end
    end
    if next(trig) == nil then
      return
    end
    local picked = {}
    for _, p in ipairs(snap.pets or {}) do
      if #picked >= 200 then
        break
      end
      local bx = tonumber(tostring(p.loc or ""):match("^(%d+):") or "")
      if bx and trig[bx] then
        local gid = tonumber(p.gid)
        local pd = gid and PDM.petGidMap[gid] or nil
        if type(pd) == "table" and pd.gid then
          local prot = false
          for _, f in ipairs(pet_forms(pd)) do
            if "\229\188\130\232\137\178" == f or "\231\130\171\229\189\169" == f then
              prot = true
            end
          end
          if 0 ~= (tonumber(pd.partner_mark) or 0) then
            prot = true
          end
          if not prot and voice_protected(pd) then
            prot = true
          end
          if not prot and 1 == can_free(pd, gid) then
            picked[#picked + 1] = gid
          end
        end
      end
    end
    if #picked > 0 then
      local bl = {}
      for bid in pairs(trig) do
        bl[#bl + 1] = tostring(bid)
      end
      table.sort(bl)
      auto_q = picked
      log_line("AUTO \229\174\185\233\135\143\232\167\166\229\143\145(\231\155\146" .. table.concat(bl, ",") .. ") \229\133\165\233\152\159" .. #picked .. "\229\143\170")
    end
  end
  
  local function auto_tick()
    if not (auto_on and auto_q) or os.clock() < auto_next_at or in_battle() then
      return
    end
    local PDM = get_pdm()
    if not PDM or type(PDM.petGidMap) ~= "table" then
      return
    end
    local sent, names, skip = {}, {}, {}
    local locked = {}
    for _, b in ipairs((last_snap or {}).boxes or {}) do
      if 0 ~= (tonumber(b.lock) or 0) then
        for _, g in ipairs("table" == type(b.gids) and b.gids or {}) do
          locked[tonumber(g) or 0] = true
        end
      end
    end
    for _, gid in ipairs(auto_q) do
      local pd = PDM.petGidMap[gid]
      if type(pd) ~= "table" or not pd.gid then
        skip[#skip + 1] = gid .. ": \228\184\141\229\173\152\229\156\168"
      else
        local prot = false
        for _, f in ipairs(pet_forms(pd)) do
          if "\229\188\130\232\137\178" == f or "\231\130\171\229\189\169" == f then
            prot = true
          end
        end
        if 0 ~= (tonumber(pd.partner_mark) or 0) then
          prot = true
        end
        if voice_protected(pd) then
          skip[#skip + 1] = gid .. ": \229\163\176\233\159\179\194\177100\228\191\157\230\138\164(mod\231\161\172\230\139\166)"
        elseif prot then
          skip[#skip + 1] = gid .. ": \228\191\157\230\138\164(mod\231\161\172\230\139\166)"
        elseif locked[gid] then
          skip[#skip + 1] = gid .. ": \233\148\129\231\155\146\228\191\157\230\138\164(mod\231\161\172\230\139\166)"
        elseif 1 ~= can_free(pd, gid) then
          skip[#skip + 1] = gid .. ": \229\174\152\230\150\185\233\151\168(\233\148\129/\233\152\159\228\188\141/\228\187\187\229\138\161/\230\160\135\232\174\176\231\173\137)"
        else
          sent[#sent + 1] = gid
          names[#names + 1] = string.format("%s(%d)Lv%d", tostring(pd.name or ""), gid, tonumber(pd.level) or 0)
        end
      end
    end
    auto_q = nil
    local send_ok = true
    if #sent > 0 then
      setup_suppress()
      suppress_arm = mm_hooked and pd_hooked
      send_ok = free_by_cmd(sent)
      for _, g in ipairs(sent) do
        can_cache[g] = nil
      end
    end
    log_line("AUTO " .. (send_ok and "SENT " or "SEND_FAIL ") .. #sent .. "\229\143\170: " .. table.concat(names, ", "))
    for _, s2 in ipairs(skip) do
      log_line("AUTO SKIP gid=" .. s2)
    end
    if #sent > 0 then
      show_tip(string.format("\229\174\185\233\135\143\232\135\170\229\138\168\230\148\190\231\148\159: %d\229\143\170\229\183\178\230\143\144\228\186\164%s", #sent, mm_hooked and pd_hooked and "(\229\165\150\229\138\177\231\170\151\229\183\178\233\157\153\233\187\152)" or ""))
      write_snapshot(0)
      snap_extra = { os.clock() + 2, os.clock() + 5 }  -- [同步加速] 服务器确认移除后补拍(网页背包即时)
    end
    auto_next_at = os.clock() + 2 + math.random() * 3
  end
  
  local function exec_cmd(cmd)
    if cmd.id == nil then
      return
    end
    local id = tostring(cmd.id)
    if id == done_id then
      return
    end
    local ts = tonumber(cmd.ts) or 0
    if os.time() - ts > 60 then
      done_id = id
      write_result({
        id = cmd.id,
        expired = 1,
        sent = jarr({}),
        skip = jarr({})
      })
      consume_cmd(id)
      beacon("PB \230\148\190\231\148\159\230\140\135\228\187\164\229\183\178\232\191\135\230\156\159(>60s), \230\139\146\230\137\167\232\161\140(\233\152\178\230\184\184\230\136\143\233\135\141\229\188\128\229\144\142\230\151\167\230\140\135\228\187\164\231\170\129\230\148\190)", true)
      return
    end
    if in_battle() then
      return
    end
    local PDM = get_pdm()
    if not PDM or type(PDM.petGidMap) ~= "table" then
      return
    end
    local specs = "table" == type(cmd.pets) and cmd.pets or {}
    local sent, sent_names, skip = {}, {}, {}
    for _, sp0 in ipairs(specs) do
      local gid = tonumber(sp0.gid)
      local nm = tostring(sp0.name or "")
      local pd = gid and PDM.petGidMap[gid] or nil
      if type(pd) ~= "table" or not pd.gid then
        skip[#skip + 1] = {
          gid = sp0.gid,
          name = nm,
          why = "\228\184\141\229\173\152\229\156\168(\229\183\178\228\184\141\229\156\168\232\131\140\229\140\133)"
        }
      else
        local cur_nick = tostring(pd.name or "")
        local cur_base = tonumber(pd.base_conf_id or pd.conf_id or 0)
        local cur_lv = tonumber(pd.level) or 0
        if cur_nick ~= tostring(sp0.nick or "") or cur_base ~= tonumber(sp0.base or 0) or cur_lv ~= tonumber(sp0.lv or 0) then
          skip[#skip + 1] = {
            gid = gid,
            name = nm,
            why = "\230\140\135\231\186\185\228\184\141\231\172\166(\233\161\181\233\157\162\230\149\176\230\141\174\232\191\135\230\156\159, \230\139\146\230\148\190)"
          }
        else
          local prot
          for _, f in ipairs(pet_forms(pd)) do
            if "\229\188\130\232\137\178" == f or "\231\130\171\229\189\169" == f then
              prot = f
            end
          end
          if prot then
            skip[#skip + 1] = {
              gid = gid,
              name = nm,
              why = prot .. "\228\191\157\230\138\164(mod\231\161\172\230\139\166)"
            }
          elseif 0 ~= (tonumber(pd.partner_mark) or 0) then
            skip[#skip + 1] = {
              gid = gid,
              name = nm,
              why = "\230\148\182\232\151\143\228\191\157\230\138\164(mod\231\161\172\230\139\166)"
            }
          elseif 1 ~= can_free(pd, gid) then
            skip[#skip + 1] = {
              gid = gid,
              name = nm,
              why = "\229\174\152\230\150\185\233\151\168(\233\148\129/\233\152\159\228\188\141/\228\187\187\229\138\161/\230\160\135\232\174\176\231\173\137)"
            }
          else
            sent[#sent + 1] = gid
            sent_names[#sent_names + 1] = string.format("%s(%d)Lv%d", nm, gid, cur_lv)
          end
        end
      end
    end
    local send_ok = true
    if #sent > 0 then
      send_ok = free_by_cmd(sent)
    end
    done_id = id
    for _, g in ipairs(sent) do
      can_cache[g] = nil
    end
    write_result({
      id = cmd.id,
      ok = send_ok and 1 or 0,
      sent = jarr(sent),
      skip = jarr(skip)
    })
    consume_cmd(id)
    local tag = "CMD#" .. id
    if #sent > 0 then
      log_line(tag .. (send_ok and " SENT " or " SEND_FAIL ") .. #sent .. "\229\143\170: " .. table.concat(sent_names, ", "))
    end
    for _, s2 in ipairs(skip) do
      log_line(tag .. " SKIP gid=" .. tostring(s2.gid) .. " " .. s2.name .. ": " .. s2.why)
    end
    if #sent > 0 then
      beacon(string.format("PB \229\183\178\230\143\144\228\186\164\230\148\190\231\148\159%d\229\143\170(\232\183\179\232\191\135%d), \229\165\150\229\138\177\233\157\162\230\157\191\230\184\184\230\136\143\229\134\133\229\143\175\232\167\129", #sent, #skip), true)
      show_tip(string.format("\231\189\145\233\161\181\230\148\190\231\148\159: %d\229\143\170\229\183\178\230\143\144\228\186\164(\232\183\179\232\191\135%d)", #sent, #skip))
    else
      beacon(tag .. " \230\151\160\229\143\175\230\148\190(\232\183\179\232\191\135" .. #skip .. "), \232\175\166\232\167\129release_log.txt", true)
    end
    write_snapshot(0)
    if #sent > 0 then
      snap_extra = { os.clock() + 2, os.clock() + 5 }
    end
  end
  
  local snap_at = 0
  local cmd_at = 0
  local snap_extra = nil  -- [同步加速] 放生后补拍快照时间点
  
  local function tick()
    if snap_extra then
      local t = os.clock()
      local keep = nil
      for _, x in ipairs(snap_extra) do
        if x <= t then
          pcall(write_snapshot, 200)
        else
          keep = keep or {}
          keep[#keep + 1] = x
        end
      end
      snap_extra = keep
    end
    if os.clock() > snap_at then
      snap_at = os.clock() + 3
      pcall(write_snapshot, 200)
      pcall(load_auto_rules)
      pcall(auto_check, last_snap)
    end
    if os.clock() > cmd_at then
      cmd_at = os.clock() + 1
      pcall(function()
        local okf, f = pcall(io.open, CMD_PATH(),"r")
        if okf and f then
          local s = f:read("*a") or ""
          f:close()
          if "" ~= s then
            local okd, data = pcall(rapidjson.decode, s)
            if okd and type(data) == "table" then
              exec_cmd(data)
            end
          end
        end
      end)
      pcall(auto_tick)
      pcall(flush)
    end
  end
  
  EXT.ticks[#EXT.ticks + 1] = tick
  pcall(write_snapshot, 400)
  beacon(string.format("PetBag v2 installed (\229\191\171\231\133\1673s; \230\148\190\231\148\1591s\232\189\174\232\175\162; \229\174\185\233\135\143\232\135\170\229\138\168\230\148\190\231\148\159%s; \229\188\130\232\137\178/\231\130\171\229\189\169/\230\148\182\232\151\143/\233\148\129\231\155\146\231\161\172\230\139\166%s)", okrj and "\229\188\128" or "\232\167\132\229\136\153\230\150\135\228\187\182\231\188\186", okrj and "" or ", rapidjson\231\188\186\229\164\177"), true)
  return true
end

return M
