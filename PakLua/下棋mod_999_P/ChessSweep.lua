local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  -- [12-31] S7.x遗留的dlog调用无定义 → flee路径未包pcall, 异常直接炸清场(用户报
  --   "美好壳普通血脉直接退出"). 补一个薄定义走beacon.
  local function dlog(msg)
    pcall(function() beacon("CS " .. tostring(msg)) end)
  end
  local EXT = api.ext
  local CFG = {
    balls = "",
    pace = "normal",
    engage_to = 90,
    battle_to = 240,
    nature_hit = "",
    nature_act = "stop",
    nature_skip_n = 1,
    reserve_on = 0,
    reserve = "",
    act_qs = "catch",
    act_wr = "catch",
    act_ys = "catch",
    act_pt = "catch",
    act_normal = "kill",
    sweep_kinds = "酸涩,奇妙,美好",
    engage_delay = 0.6,
    catch_delay = 1.2
  }
  local function CFG_PATH()
    return (_G.ROCO_CFG_DIR or "C:/Users/WindH/Desktop/rocomods/example/config") .. "/ChessSweep.txt"
  end
  local RESERVE = {}
  
  local function gen_norm(s)
    s = tostring(s or "")
    s = (s:gsub("^%s+", "")):gsub("%s+$", "")
    s = s:lower()
    local c = s:sub(1, 1)
    if c == "m" or s:find("公", 1, true) or s:find("雄", 1, true) or s:find("男", 1, true) then
      return "m"
    end
    if c == "f" or s:find("母", 1, true) or s:find("雌", 1, true) or s:find("女", 1, true) then
      return "f"
    end
    return ""
  end

  local function reserve_parse()
    RESERVE = {}
    for grp in tostring(CFG.reserve):gmatch("[^;]+") do
      local parts = {}
      for p in grp:gmatch("[^,]*") do
        parts[#parts + 1] = p:gsub("^%s+", ""):gsub("%s+$", "")
      end
      -- 预留数量已取消(只要符合就预留): 第3段仅作旧配置兼容, 缺省按1; 显式<=0才视为禁用
      local cnt = tonumber(parts[3] or "")
      if (parts[3] or "") == "" then
        cnt = 1
      end
      if cnt and cnt > 0 then
        local wge, wle = 0, 0
        local big, small = false, false
        local spec = parts[4] or ""
        if spec:find("[bBsS]") then
          -- 新格式: 体型标记 b=大块头 / s=小不点 (可多选; 旧数值段无字母)
          big = spec:lower():find("b", 1, true) ~= nil
          small = spec:lower():find("s", 1, true) ~= nil
        else
          for clause in spec:gmatch("[^/]+") do
            local num = tonumber((clause:gsub("[^%d%.]", ""))) or 0
            if num > 0 then
              if clause:find("<", 1, true) then
                wle = num
              else
                wge = num
              end
            end
          end
        end
        local orw = tostring(parts[7] or ""):lower()
        RESERVE[#RESERVE + 1] = {
          name = parts[1] or "",
          nat = parts[2] or "",
          cnt = cnt,
          wge = wge,
          wle = wle,
          big = big,
          small = small,
          vc = parts[5] or "",
          tp = parts[6] or "",
          or_ws = orw == "or" or orw == "1",
          gen = gen_norm(parts[8]),
          used = 0,
          kept_norm = {},
          kept_shiny = {}
        }
      end
    end
  end
  
  local cfg_sig
  
  local function cfg_load()
    local okf, f = pcall(io.open, CFG_PATH(), "r")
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
    reserve_parse()
    local nr = 0
    for _ in ipairs(RESERVE) do
      nr = nr + 1
    end
    beacon(string.format("CS cfg: balls=%s pace=%s nature_hit=%s act=%s skip_n=%s | reserve: on=%s rules=%d | act: qs=%s wr=%s ys=%s | delays: engage=%.2f catch=%.2f", "" ~= CFG.balls and CFG.balls or "auto", CFG.pace, tostring("" ~= CFG.nature_hit and CFG.nature_hit or "off"), tostring(CFG.nature_act), tostring(CFG.nature_skip_n), tostring(CFG.reserve_on), nr, tostring(CFG.act_qs), tostring(CFG.act_wr), tostring(CFG.act_ys), tostring(CFG.engage_delay), tostring(CFG.catch_delay)))
  end
  
  pcall(cfg_load)
  -- [多开v2] 路径函数化: 动态求值跟随 _G.ROCO_BASE (登录前=共享旧树兜底)
  local function RSV_PATH()
    return (_G.ROCO_BASE or ((type(os) == "table" and type(os.getenv) == "function" and os.getenv("USERPROFILE")) or "C:/Users/WindH") .. "/Desktop/rocomods") .. "/exploremap/reserve_status.txt"
  end
  
  local function rsv_ext(r)
    -- 浮窗一行简略: 声音/体型多选时只显示组名, 单选时显示具体值, 血脉不显示
    local vh = r.vc ~= "" and r.vc:find("h", 1, true)
    local vl = r.vc ~= "" and r.vc:find("l", 1, true)
    local voice_s = ""
    if vh and vl then
      voice_s = "声音"
    elseif vh then
      voice_s = "婉转"
    elseif vl then
      voice_s = "粗嗓"
    end
    local wt_t = {}
    if (r.wge or 0) > 0 then
      wt_t[#wt_t + 1] = "≥" .. tostring(r.wge)
    end
    if (r.wle or 0) > 0 then
      wt_t[#wt_t + 1] = "≤" .. tostring(r.wle)
    end
    local body_s = ""
    if r.big and r.small then
      body_s = "体型"
    elseif r.big then
      body_s = "大块头"
    elseif r.small then
      body_s = "小不点"
    end
    if #wt_t > 0 then
      local w = table.concat(wt_t, "/")
      body_s = body_s ~= "" and (body_s .. w) or w
    end
    local fin = ""
    if voice_s ~= "" and body_s ~= "" then
      fin = voice_s .. (r.or_ws and "或" or "和") .. body_s
    elseif voice_s ~= "" then
      fin = voice_s
    else
      fin = body_s
    end
    local gen_s = r.gen == "m" and "公" or r.gen == "f" and "母" or ""
    if gen_s ~= "" then
      fin = fin ~= "" and (gen_s .. "·" .. fin) or gen_s
    end
    return fin
  end
  
  local function rsv_write()
    local parts = {
      "on=" .. (1 == CFG.reserve_on and "1" or "0")
    }
    for _, r in ipairs(RESERVE) do
      local used = r.used or 0
      local hit = (used > 0 or #(r.kept_shiny or {}) > 0) and 1 or 0
      parts[#parts + 1] = string.format("%s|%s|%d|%d|%s", r.name, r.nat, used, hit, rsv_ext(r))
    end
    local okf, f = pcall(io.open, RSV_PATH(), "w")
    if okf and f then
      f:write(table.concat(parts, "\n") .. "\n")
      f:close()
    end
  end
  
  local rsv_at = 0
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
  
  local function count_table(t)
    local n = 0
    for _ in pairs(t) do
      n = n + 1
    end
    return n
  end
  
  local ST = {
    state = "IDLE",
    bphase = nil,
    paused_from = nil,
    t_enter = 0,
    next_act = 0,
    t_settle_end = 0,
    target = nil,
    skipped = {},
    shiny_ids = {},
    battles = 0,
    next_rest_at = 0,
    resting_until = 0,
    last_enemy_base = nil,
    flags = nil,
    ball_dumped = false,
    skill_stuck_logged = false,
    skill_probe_done = false,
    pet_skill_idx = 0,
    last_cast = 0,
    petclick_n = 0,
    nature_skipped = 0,
    reserve_hit_txt = nil,
    reserve_hit_rule = nil,
    reserve_hit_up = nil,
    reserve_n = 0,
    reserve_up_n = 0
  }
  local wrapped_fns = {}
  
  local function mark_wrapped(fn)
    wrapped_fns[fn] = true
  end
  
  local function is_wrapped(fn)
    return true == wrapped_fns[fn]
  end
  
  local NSC_REQUEST_COMBAT = 7
  local noenc_active, noenc_prev_flag = false
  
  local function noenc_mgr()
    local ok, m = pcall(function()
      return _G.NRCModuleManager:GetModule("NPCModule")
    end)
    if ok and type(m) == "table" then
      return m.SceneAIManager
    end
  end
  
  local function noenc_wrap(mgr)
    if not mgr then
      return
    end
    local cur = mgr.EnqueueMessage_SceneCommand
    if type(cur) ~= "function" or is_wrapped(cur) then
      return
    end
    local orig = cur
    local okw = pcall(function()
      function mgr:EnqueueMessage_SceneCommand(info)
        if noenc_active and info and info.action_id == NSC_REQUEST_COMBAT then
          beacon("CS \229\133\141\230\136\152: \229\183\178\230\139\166\230\142\165\232\167\166\230\136\152 actor=" .. tostring(info.actor_id))
          
          return
        end
        return orig(self, info)
      end
    end)
    if okw then
      mark_wrapped(mgr.EnqueueMessage_SceneCommand)
    end
  end
  
  local function noenc_enable()
    if noenc_active then
      return
    end
    noenc_active = true
    local _, pv = pcall(function()
      return _G.GlobalConfig.DisableTouchBattle
    end)
    noenc_prev_flag = pv
    pcall(function()
      _G.GlobalConfig.DisableTouchBattle = true
    end)
    noenc_wrap(noenc_mgr())
    beacon("CS \229\133\141\230\136\152: \229\188\128(\230\184\133\229\156\186\230\156\159\233\151\180\233\152\178\233\135\142\230\128\170\230\146\158\228\186\186)")
  end
  
  local function noenc_disable()
    if not noenc_active then
      return
    end
    noenc_active = false
    pcall(function()
      _G.GlobalConfig.DisableTouchBattle = noenc_prev_flag
    end)
    beacon("CS \229\133\141\230\136\152: \232\191\152\229\142\159=" .. tostring(noenc_prev_flag))
  end
  
  local function enter(state)
    ST.state = state
    ST.t_enter = os.clock()
    if "IDLE" == state or "PAUSE" == state then
      noenc_disable()
    else
      noenc_enable()
    end
  end
  
  local function pause(reason)
    if ST.state ~= "PAUSE" then
      ST.paused_from = ST.state
    end
    ST.state = "PAUSE"
    beacon("CS PAUSE: " .. tostring(reason), true)
    show_tip("\229\165\135\233\129\135\230\184\133\229\156\186\229\183\178\230\154\130\229\129\156: " .. tostring(reason))
    pcall(flush)
  end
  
  local function try(fn, ...)
    local ok, r = pcall(fn, ...)
    if not ok then
      beacon("CS ERR: " .. tostring(r), true)
    end
    return ok, r
  end
  
  local function my_pos()
    local ok, p = try(function()
      return _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
    end)
    if not ok or not p then
      return nil
    end
    local okp, pos = try(function()
      return p:GetActorLocation()
    end)
    return okp and pos or nil
  end
  
  local function dist2(a, b)
    local ax, ay, az = a.X or 0, a.Y or 0, a.Z or 0
    local bx, by, bz = b.X or 0, b.Y or 0, b.Z or 0
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return dx * dx + dy * dy + dz * dz
  end
  
  local function is_chess_npc(npc)
    -- [S6] 奇遇载体=活动道具NPC(如 S6冰淇淋-*), 唯一判据=enabled 的 knock 选项(10009)
    local ok, r = try(function()
      local ic = npc.InteractionComponent
      local opts = ic and ic._options or {}
      local t = _G.Enum and _G.Enum.ActionType or nil
      local v = t and (t.ACT_KNOCK_BONUS_CATCH or 10009) or 10009
      local isenc = false
      for _, o in pairs(opts) do
        local oka, a = pcall(function()
          return o:GetActionType()
        end)
        if oka and a == v then
          local oke, e = pcall(function()
            return o:IsOptionEnable(true)
          end)
          if oke and e then
            isenc = true
          end
        end
      end
      local nm = npc.serverData and npc.serverData.base and npc.serverData.base.name
      if not isenc and type(nm) == "string" then
        isenc = nil ~= nm:find("冰淇淋", 1, true)
      end
      if not isenc then
        return false
      end
      -- [S7.4] 口味=壳类型 (玩家确认): 莓果=酸涩(污染) 彩虹=奇妙(奇异) 白=美好(异色)
      -- 扫描期预过滤: 不在清理范围的口味直接不作为目标, 免走冤枉路
      -- [S7.6] 字节级口味提取 (取最后一个'-'之后的字节; 模式匹配对中文运行时异常, 绕开)
      local fl = nil
      if type(nm) == "string" and nm:find("-", 1, true) then
        local dash = nm:reverse():find("-", 1, true)
        fl = nm:sub(#nm - dash + 2)
      end
      local km = {
        ["莓果"] = "酸涩",
        ["彩虹"] = "奇妙",
        ["白"] = "美好"
      }
      -- [S7.5] 封闭式过滤: 口味认不出 或 不在清理范围 = 不目标 (不再放行走冤枉路)
      local want = fl and km[fl] or nil
      if not want then
        return false
      end
      local wanted = false
      for tok in tostring(CFG.sweep_kinds or ""):gmatch("[^,]+") do
        local t2 = tok:gsub("^%s+", ""):gsub("%s+$", "")
        if t2 ~= "" and want:find(t2, 1, true) then
          wanted = true
        end
      end
      return wanted
    end)
    return ok and true == r
  end
  
  local function on_perform_notify(notify)
    try(function()
      local pc = notify and notify.perform_cmd
      local infos = pc and pc.perform_info
      if type(infos) ~= "table" then
        return
      end
      for _, pf in ipairs(infos) do
        for pk, d in pairs(pf) do
          -- S6云朵: child_dream_shield_break 与 dice_shield_break 字段同构; 兼容其他 *shield_break
          if type(d) == "table" and (pk == "dice_shield_break" or pk == "child_dream_shield_break"
              or (type(pk) == "string" and pk:find("shield_break", 1, true) and d.is_shiny ~= nil)) then
            ST.flags = {
              shiny = d.is_shiny == true,
              fantastic = true == d.is_fantastic,
              nightmare = true == d.is_nightmare,
              mixblood = true == d.is_mixblood,
              ok = true,
              old_base = d.old_base_conf_id,
              base = d.base_conf_id,
              src = pk
            }
            ST.flags_late = true -- 事件已落flags; 若pawn兜底已抢先分类, step_battle复判
            beacon(string.format("CS 壳破!(%s) shiny=%s fantastic=%s nightmare=%s mix=%s old=%s->%s", tostring(pk), tostring(d.is_shiny), tostring(d.is_fantastic), tostring(d.is_nightmare), tostring(d.is_mixblood), tostring(d.old_base_conf_id), tostring(d.base_conf_id)), true)
          end
        end
      end
    end)
  end
  
  local function hook_battle_net()
    local ok, BNM = pcall(function()
      return _G.BattleNetManager
    end)
    if not ok or type(BNM) ~= "table" or type(BNM.CacheNotify) ~= "function" then
      return false
    end
    if BNM.__cs_hook then
      return true
    end
    BNM.__cs_hook = true
    local orig = BNM.CacheNotify
    
    function BNM:CacheNotify(cmdId, notify, ...)
      pcall(function()
        local PC = _G.ProtoCMD
        if PC then
          local ZS = PC.ZoneSvrCmd
          if cmdId == ZS.ZONE_BATTLE_INSTANT_PERFORM_NOTIFY or cmdId == ZS.ZONE_BATTLE_PERFORM_START_NOTIFY then
            on_perform_notify(notify)
          end
        end
      end)
      return orig(self, cmdId, notify, ...)
    end
    
    beacon("ChessSweep: BattleNetManager.CacheNotify\229\183\178\230\140\130\233\146\169(\229\163\179\231\160\180\230\163\128\230\181\139)", true)
    return true
  end
  
  local hook_done = hook_battle_net()
  
  function api.ext.class_hooks.BattleNetManager()
    hook_done = hook_battle_net() or hook_done
  end
  
  local function hook_dsb_player()
    local ok, DSBC = pcall(function()
      return require("NewRoco.Modules.Core.Battle.Players.BattleDiceShieldBreakPlayer")
    end)
    if not ok or type(DSBC) ~= "table" or type(DSBC.InitFromNode) ~= "function" then
      return false
    end
    if DSBC.__cs_hook then
      return true
    end
    DSBC.__cs_hook = true
    local orig = DSBC.InitFromNode
    
    function DSBC:InitFromNode(performNode, ...)
      pcall(function()
        local _, info = pcall(function()
          return performNode:GetInfo()
        end)
        local d, pk = nil, nil
        if type(info) == "table" then
          for k, v in pairs(info) do
            if type(v) == "table" and (k == "dice_shield_break" or k == "child_dream_shield_break"
                or (type(k) == "string" and k:find("shield_break", 1, true) and v.is_shiny ~= nil)) then
              d, pk = v, k
              break
            end
          end
        end
        if d then
          ST.flags = {
            shiny = d.is_shiny == true,
            fantastic = true == d.is_fantastic,
            nightmare = true == d.is_nightmare,
            mixblood = true == d.is_mixblood,
            ok = true,
            old_base = d.old_base_conf_id,
            base = d.base_conf_id,
            src = pk
          }
          ST.flags_late = true -- 事件已落flags; 若pawn兜底已抢先分类, step_battle复判
          beacon(string.format("CS 壳破!(%s) shiny=%s fantastic=%s nightmare=%s mix=%s old=%s->%s", tostring(pk), tostring(d.is_shiny), tostring(d.is_fantastic), tostring(d.is_nightmare), tostring(d.is_mixblood), tostring(d.old_base_conf_id), tostring(d.base_conf_id)), true)
        end
      end)
      return orig(self, performNode, ...)
    end
    
    beacon("ChessSweep: BattleDiceShieldBreakPlayer.InitFromNode\229\183\178\230\140\130\233\146\169(\229\163\179\231\160\180\228\184\187\230\163\128\230\181\139)", true)
    return true
  end
  
  local dsb_hook_done = hook_dsb_player()
  
  function api.ext.class_hooks.BattleDiceShieldBreakPlayer()
    dsb_hook_done = hook_dsb_player() or dsb_hook_done
  end
  
  -- [多开v2] 路径函数化: 动态求值跟随 _G.ROCO_LOG_DIR (登录前=共享旧树兜底)
  local function CMP_LOG()
    return (_G.ROCO_LOG_DIR or (os.getenv("USERPROFILE") or "C:/Users/WindH") .. "/Desktop/rocomods/example/log") .. "/catch_compare.log"
  end
  pcall(function()
    local f = io.open(CMP_LOG(),"rb")
    local head = f and f:read(3)
    if f then
      f:close()
    end
    if "\239\187\191" == head then
      return
    end
    local data = ""
    local r = io.open(CMP_LOG(),"rb")
    if r then
      data = r:read("*a") or ""
      r:close()
    end
    local w = io.open(CMP_LOG(),"wb")
    if w then
      w:write("\239\187\191", data)
      w:close()
    end
  end)
  
  local function cmp_log(line)
    pcall(function()
      local f = io.open(CMP_LOG(),"a")
      if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S ") .. line, "\n")
        f:close()
      end
    end)
  end
  
  local ATTR_CN = {
    [79] = "\231\148\159\229\145\189",
    [80] = "\231\137\169\230\148\187",
    [81] = "\233\173\148\230\148\187",
    [82] = "\231\137\169\233\152\178",
    [83] = "\233\173\148\233\152\178",
    [84] = "\233\128\159\229\186\166"
  }
  
  local function nature_text(nat_id)
    if not nat_id then
      return nil
    end
    local ok, txt = try(function()
      local c = _G.DataConfigManager:GetNatureConf(nat_id)
      if not c then
        return nil
      end
      local s = c.name or ""
      local p, n = ATTR_CN[c.positive_effect], ATTR_CN[c.negative_effect]
      if p and n then
        s = s .. "+" .. p .. "-" .. n
      end
      return "" ~= s and s or nil
    end)
    return ok and txt or nil
  end
  
  local function hook_bag_cmp()
    local ok, PDM = pcall(function()
      return require("Data.Global.PlayerDataModel")
    end)
    if not ok or type(PDM) ~= "table" or type(PDM.AddPetData) ~= "function" then
      return false
    end
    if PDM.__cs_cmp then
      return true
    end
    PDM.__cs_cmp = true
    local orig = PDM.AddPetData
    
    function PDM:AddPetData(newPetData, ...)
      pcall(function()
        if (ST.state == "BATTLE" or ST.state == "SETTLE") and ST.bphase == "CATCH" and ST.cur_nature then
          local nat = newPetData and newPetData.nature
          local match = nil ~= nat and nat == ST.cur_nature.nat
          cmp_log(string.format("\230\141\149\230\141\137\231\187\147\231\174\151 conf=%s lv=%s nature=%s(%s) | \230\136\152\230\150\151\229\134\133\230\152\190\231\164\186 nature=%s(%s) | \228\184\128\232\135\180=%s", tostring(newPetData and newPetData.base_conf_id), tostring(newPetData and newPetData.level), tostring(nat), tostring(nature_text(nat)), tostring(ST.cur_nature.nat), tostring(ST.cur_nature.txt), match and "\230\152\175" or "\229\144\166"))
          beacon("CS \230\141\149\230\141\137\231\187\147\231\174\151\230\128\167\230\160\188\229\175\185\230\175\148: " .. (match and "\228\184\128\232\135\180" or "\228\184\141\228\184\128\232\135\180!"), true)
        end
      end)
      return orig(self, newPetData, ...)
    end
    
    beacon("ChessSweep: PlayerDataModel.AddPetData\229\183\178\230\140\130\233\146\169(\230\141\149\230\141\137\231\187\147\231\174\151\229\175\185\230\175\148\226\134\146catch_compare.log)", true)
    return true
  end
  
  local bag_hook_done = hook_bag_cmp()
  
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
  
  local function dump_battle_ui()
    if os.clock() - last_bui < 3 then
      return
    end
    last_bui = os.clock()
    local _, info = try(function()
      local bm = battle_main()
      if not bm then
        return "bm=nil"
      end
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local names = {
        [Benum.Operation.ENUM_SKILL] = "skill",
        [Benum.Operation.ENUM_CATCH] = "ball",
        [Benum.Operation.ENUM_ITEM] = "item",
        [Benum.Operation.ENUM_CHANGE] = "change"
      }
      local parts = {
        "op=" .. tostring(bm._curOperateType),
        "show=" .. tostring(bm.isShowing)
      }
      for op, nm in pairs(names) do
        local p = sub_panel(bm, op)
        if nil ~= p then
          parts[#parts + 1] = nm .. "=\230\156\137"
        end
      end
      return table.concat(parts, " ")
    end)
    beacon("CS \230\136\152\229\156\186UI: " .. tostring(info))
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
  
  local function enemy_base_conf()
    for _, pet in ipairs(enemy_pets()) do
      local ok, r = try(function()
        return pet.card.petInfo.battle_common_pet_info.base_conf_id
      end)
      if ok and r then
        return r
      end
      break
    end
    return nil
  end
  
  local function own_pets()
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_TEAM)
      return team and team.pets or {}
    end)
    return ok and r or {}
  end
  
  local function own_dead()
    for _, pet in ipairs(own_pets()) do
      local ok, r = try(function()
        local ba = pet.card.petInfo.battle_inside_pet_info.battle_attr
        local at = _G.ProtoEnum and _G.ProtoEnum.AttributeType
        return ba and ba[(at and at.AT_HPCUR or 25) + 1]
      end)
      if ok and nil ~= r and r <= 0 then
        return true
      end
    end
    return false
  end
  
  local function enemy_nature()
    for _, pet in ipairs(enemy_pets()) do
      local ok, r = try(function()
        local bc = pet.card.petInfo.battle_common_pet_info
        local nat = bc and bc.nature
        if not nat then
          return nil
        end
        local w = bc.weight
        local base = bc.base_conf_id
        local sz = ""
        if w and w > 0 and base then
          pcall(function()
            local c = _G.DataConfigManager and _G.DataConfigManager.GetPetbaseConf
                and _G.DataConfigManager:GetPetbaseConf(base)
            local lo, hi = c and c.weight_low, c and c.weight_high
            if lo and hi and hi > lo and w >= lo and w <= hi then
              -- 整克阈值与《精灵图鉴体型标准.csv》一致:
              -- 大块头 >= ceil(lo+(hi-lo)*98/100), 小不点 <= floor(lo+(hi-lo)*2/100)
              if (w - lo) * 100 >= (hi - lo) * 98 then
                sz = "b"
              elseif (w - lo) * 100 <= (hi - lo) * 2 then
                sz = "s"
              end
            end
          end)
        end
        return {
          nat = nat,
          txt = nature_text(nat),
          base = base,
          lv = bc.level,
          w = w,
          vc = bc.voice,
          sz = sz,
          gender = bc.gender
        }
      end)
      if ok and r then
        return r
      end
    end
    return nil
  end
  
  local function enemy_name()
    local en = enemy_nature()
    local base = en and en.base
    if not base then
      return nil
    end
    local ok, nm = try(function()
      local c = _G.DataConfigManager:GetPetbaseConf(base)
      return c and c.name
    end)
    if ok and nm and "" ~= nm then
      return tostring(nm)
    end
    return nil
  end
  
  local function attr_line(ba, AT)
    local kv = {
      {
        "HPMAX",
        AT and AT.AT_HPMAX or 1
      },
      {
        "PHYATK",
        AT and AT.AT_PHYATK or 2
      },
      {
        "SPEATK",
        AT and AT.AT_SPEATK or 3
      },
      {
        "PHYDEF",
        AT and AT.AT_PHYDEF or 4
      },
      {
        "SPEDEF",
        AT and AT.AT_SPEDEF or 5
      },
      {
        "SPEED",
        AT and AT.AT_SPEED or 6
      },
      {
        "HPCUR",
        AT and AT.AT_HPCUR or 25
      }
    }
    local parts = {}
    for _, pair in ipairs(kv) do
      parts[#parts + 1] = pair[1] .. "=" .. tostring(ba[(pair[2] or 0) + 1])
    end
    for i = 1, 90 do
      local v = ba[i]
      if nil ~= v and 0 ~= v then
        parts[#parts + 1] = "#" .. i - 1 .. "=" .. tostring(v)
      end
    end
    return table.concat(parts, " ")
  end
  
  local function dump_enemy_stats(tag)
    for _, pet in ipairs(enemy_pets()) do
      local ok, lines = try(function()
        local pi = pet.card.petInfo
        local bi = pi.battle_inside_pet_info or {}
        local bc = pi.battle_common_pet_info or {}
        local ba = bi.battle_attr or {}
        local AT = _G.ProtoEnum and _G.ProtoEnum.AttributeType or nil
        local ai = bc.attribute_info
        local air = "type=" .. type(ai)
        if type(ai) == "table" then
          local rows = {}
          for k, v in pairs(ai) do
            if type(v) == "table" and (v.base_value or v.total_race or v.talent) then
              rows[#rows + 1] = k .. "(race=" .. tostring(v.total_race) .. ",talent=" .. tostring(v.talent) .. ",base=" .. tostring(v.base_value) .. ")"
            end
          end
          air = next(rows) and table.concat(rows, " ") or "\231\169\186\232\161\168"
        end
        local ab = bc.ability and bc.ability.ability_data or nil
        local abs = {}
        if type(ab) == "table" then
          for _, a in ipairs(ab) do
            abs[#abs + 1] = tostring(a.id)
          end
        end
        return {
          "CS \230\149\140dump." .. tag .. "[0]: conf=" .. tostring(bi.conf_id) .. "/" .. tostring(bc.base_conf_id) .. " lv=" .. tostring(bc.level) .. " nature=" .. tostring(bc.nature) .. " ability=" .. (next(abs) and table.concat(abs, ",") or tostring(bc.ability)) .. " mutation=" .. tostring(bc.mutation_type),
          "CS \230\149\140dump." .. tag .. "[1] battle_attr: " .. (next(ba) and attr_line(ba, AT) or "\231\169\186"),
          "CS \230\149\140dump." .. tag .. "[2] attribute_info: " .. air
        }
      end)
      if ok and lines then
        for _, l in ipairs(lines) do
          beacon(l, true)
        end
      else
        beacon("CS \230\149\140dump." .. tostring(tag) .. ": \232\175\187\229\143\150\229\164\177\232\180\165", true)
      end
      return
    end
    beacon("CS \230\149\140dump." .. tostring(tag) .. ": \230\151\160\230\149\140\230\150\185pawn", true)
  end
  
  local function dump_own_stats(tag)
    for _, pet in ipairs(own_pets()) do
      local ok, line = try(function()
        local pi = pet.card.petInfo
        local bi = pi.battle_inside_pet_info or {}
        local bc = pi.battle_common_pet_info or {}
        local AT = _G.ProtoEnum and _G.ProtoEnum.AttributeType or nil
        return "CS \230\136\145dump." .. tostring(tag) .. ": conf=" .. tostring(bc.base_conf_id) .. " lv=" .. tostring(bc.level) .. " nature=" .. tostring(bc.nature) .. " | " .. attr_line(bi.battle_attr or {}, AT)
      end)
      if ok and line then
        beacon(line, true)
      end
      return
    end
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
        ST.petclick_n = (ST.petclick_n or 0) + 1
        if ST.petclick_n <= 3 or 0 == ST.petclick_n % 10 then
          beacon("CS \231\130\185\230\149\140\229\174\160#" .. ST.petclick_n .. "(\233\128\137\231\155\174\230\160\135)")
        end
        return true
      end
    end
    return false
  end
  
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
      beacon("CS \229\188\185\231\170\151: \229\183\178\231\130\185OK(\229\174\152\230\150\185OnClickOkButton)")
      dlg_stuck = dlg_stuck + 1
      if dlg_stuck >= 8 then
        dlg_stuck = 0
        pause("\229\188\185\231\170\151\231\130\185\228\184\141\230\142\137(\231\150\145\228\188\188\229\141\161\230\173\187\231\149\140\233\157\162), \232\175\183\230\137\139\229\138\168\231\156\139\228\184\128\231\156\188")
      end
    end)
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
  
  local function skill_dbg_once(key, msg)
    ST.skill_dbg = ST.skill_dbg or {}
    if not ST.skill_dbg[key] then
      ST.skill_dbg[key] = true
      beacon("CS \230\138\128\232\131\189\232\183\175\229\190\132: " .. msg)
    end
  end
  
  local function press_skill()
    local bm = battle_main()
    if not bm then
      skill_dbg_once("nobm", "bm=nil")
      return false
    end
    local _, showing = pcall(function()
      return bm.isShowing
    end)
    local _, changing = pcall(function()
      return bm._inPanelChanging
    end)
    if true ~= showing or true == changing then
      skill_dbg_once("hide", "bm\230\156\170\230\152\190\231\164\186\230\136\150\231\191\187\233\161\181\228\184\173 showing=" .. tostring(showing) .. " changing=" .. tostring(changing))
      return false
    end
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local _, cur = pcall(function()
        return bm._curOperateType
      end)
      if cur ~= Benum.Operation.ENUM_SKILL then
        skill_dbg_once("op", "op=" .. tostring(cur) .. " \229\136\135\230\138\128\232\131\189\233\161\181")
        change_op(Benum.Operation.ENUM_SKILL)
        return false
      end
      local sp = sub_panel(bm, Benum.Operation.ENUM_SKILL)
      if not sp then
        skill_dbg_once("nosp", "\230\138\128\232\131\189\233\157\162\230\157\191GetSubPanel=nil")
        return false
      end
      local okl, list = pcall(function()
        return sp:GetItemList()
      end)
      if not okl then
        skill_dbg_once("listerr", "GetItemList\229\188\130\229\184\184: " .. tostring(list))
        list = {}
      end
      list = list or {}
      local n_skill, n_no = 0, 0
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
          local _, can = pcall(function()
            return it.canCast
          end)
          if false ~= can then
            local sc = skill_score(skill_id_of(s), s)
            if best_score < sc then
              best_it, best_s, best_score = it, s, sc
            end
          else
            n_no = n_no + 1
          end
        end
      end
      if not ST.skill_score_dumped and n_skill > 0 then
        ST.skill_score_dumped = true
        local parts = {}
        for i = 1, #list do
          local it = list[i]
          pcall(function()
            local s2 = it.skill or it.skillEntity
            if s2 then
              local okr, r = pcall(function()
                local BU = require("NewRoco.Modules.Core.Battle.Common.BattleUtils")
                return BU:GetSkillRestraint(s2)
              end)
              parts[#parts + 1] = string.format("%s[q%s](%.0f)", tostring(skill_id_of(s2)), okr and tostring(r) or "?", skill_power(skill_id_of(s2), s2))
            end
          end)
        end
        beacon("CS \230\138\128\232\131\189\232\175\132\229\136\134(\228\188\164\229\174\179=GetHighestDamage, \229\133\139\229\136\182: 0\230\153\174\233\128\154/1\229\133\139/2\229\143\140\229\133\139/3\232\162\171\229\133\139/4\229\143\140\232\162\171\229\133\139): " .. table.concat(parts, " "))
      end
      if best_it then
        local okc = pcall(function()
          best_it:OnItemClick()
        end)
        if not okc then
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          okc = pcall(function()
            _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, best_s)
          end)
        end
        beacon("CS \230\138\128\232\131\189: skill_id=" .. tostring(skill_id_of(best_s)) .. " score=" .. tostring(best_score) .. " canCast\230\177\160=" .. tostring(n_skill - n_no) .. "/" .. n_skill .. " click=" .. tostring(okc))
        return true
      end
      if not ST.skill_probe_done then
        ST.skill_probe_done = true
        local probe = {
          "#list=" .. #list
        }
        if list[1] then
          local it = list[1]
          for _, f in ipairs({
            "skill",
            "skillEntity",
            "canCast",
            "skillData"
          }) do
            local _, v = pcall(function()
              return it[f]
            end)
            probe[#probe + 1] = f .. "=" .. (nil == v and "nil" or type(v))
          end
          local _, nm = pcall(function()
            return it:GetName()
          end)
          probe[#probe + 1] = "cls=" .. tostring(nm)
        end
        beacon("CS \230\138\128\232\131\189\230\160\188\230\142\162\233\146\136: " .. table.concat(probe, " "))
      end
      local skills = my_pet_skills()
      if skills and #skills > 0 then
        local usable = {}
        for _, sk in ipairs(skills) do
          local istmp
          pcall(function()
            istmp = sk.config and sk.config.describe_type and _G.Enum.SkillDescribeType.SDT_TEMPORARY ~= nil and sk.config.describe_type[1] == _G.Enum.SkillDescribeType.SDT_TEMPORARY
          end)
          if true ~= istmp then
            usable[#usable + 1] = sk
          end
        end
        if #usable > 0 then
          table.sort(usable, function(a, b)
            return skill_score(skill_id_of(a), a) > skill_score(skill_id_of(b), b)
          end)
          local BE = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          local s = usable[(ST.pet_skill_idx or 0) % #usable + 1]
          ST.pet_skill_idx = (ST.pet_skill_idx or 0) + 1
          local okd = pcall(function()
            _G.BattleEventCenter:Dispatch(BE.BATTLE_CLICKED_SKILL, s)
          end)
          beacon("CS \230\138\128\232\131\189(\229\174\158\228\189\147\231\155\180\229\143\145): skill_id=" .. tostring(skill_id_of(s)) .. " score=" .. tostring(skill_score(skill_id_of(s), s)) .. " n=" .. #usable .. " ok=" .. tostring(okd))
          return true
        end
      end
      if n_skill > 0 and not ST.skill_stuck_logged then
        ST.skill_stuck_logged = true
        beacon("CS \230\138\128\232\131\189\229\133\168\229\156\168CD/\231\166\129\231\148\168(\229\133\177" .. n_skill .. "\230\160\188, " .. n_no .. "\228\184\141\229\143\175\231\148\168), \231\173\137\229\190\133\228\184\139\232\189\174")
      end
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
  
  local function ball_locked(conf_id)
    local _, lk = try(function()
      return _G.NRCModeManager:DoCmd(_G.BagModuleCmd.CheckBallIsLocked, conf_id)
    end)
    return true == lk
  end
  
  local function press_ball()
    local bm = battle_main()
    if not (bm and bm.isShowing) or bm._inPanelChanging then
      return false
    end
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      if bm._curOperateType ~= Benum.Operation.ENUM_CATCH then
        change_op(Benum.Operation.ENUM_CATCH)
        return false
      end
      local bp = sub_panel(bm, Benum.Operation.ENUM_CATCH)
      if not bp then
        return false
      end
      local all = {}
      for _, bd in ipairs(bp.currentBallDataList or {}) do
        if bd and bd.IsValid and bd:IsValid() and (bd.num or 0) > 0 and not ball_locked(bd.conf_id) then
          all[#all + 1] = bd
        end
      end
      if 0 == #all then
        for i = 1, #(bp.Balls or {}) do
          local bd = bp.Balls[i] and bp.Balls[i].ballData
          if bd and (bd.num or 0) > 0 then
            all[#all + 1] = bd
          end
        end
      end
      if not ST.ball_dumped then
        ST.ball_dumped = true
        local dump = {}
        for _, bd in ipairs(all) do
          dump[#dump + 1] = string.format("%s[%s](x%s)", tostring(bd.conf_id), tostring(ball_name(bd.conf_id)), tostring(bd.num))
        end
        beacon("CS \231\144\131\233\157\162\230\157\191\229\133\168" .. #all .. "\233\162\151(conf_id[\229\144\141\229\173\151]x\230\149\176\233\135\143): " .. table.concat(dump, ","))
      end
      
      local function throw_at(bd)
        pcall(function()
          local BEvent = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
          _G.BattleEventCenter:Dispatch(BEvent.BATTLE_CLICKED_BALL, bd)
        end)
        local okv, good = pcall(function()
          local ci = _G.BattleManager.battleRuntimeData and _G.BattleManager.battleRuntimeData.catchInfo
          return ci and ci.currentBallData and ci.curUseBallGID == bd.gid and ci.curUseBallId == bd.id and ci.currentBallData.gid == bd.gid
        end)
        if not okv or not good then
          beacon("CS \228\184\162\231\144\131\230\160\161\233\170\140\229\164\177\232\180\165(\233\152\178\228\184\162\233\148\153\231\144\131, \230\156\172\230\139\141\228\184\141\228\184\162): \230\156\159\230\156\155=" .. tostring(ball_name(bd.conf_id)) .. " gid=" .. tostring(bd.gid), true)
          return false
        end
        beacon("CS \228\184\162\231\144\131: " .. tostring(ball_name(bd.conf_id)) .. "(" .. tostring(bd.conf_id) .. ") num=" .. tostring(bd.num) .. " gid=" .. tostring(bd.gid))
        return true
      end
      
      for want in tostring(CFG.balls):gmatch("[^,]+") do
        local wt = want:gsub("^%s+", ""):gsub("%s+$", "")
        local wid = tonumber(wt)
        for _, bd in ipairs(all) do
          local hit = nil ~= wid and bd.conf_id == wid or ball_name(bd.conf_id) == wt
          if hit then
            return throw_at(bd)
          end
        end
      end
      if CFG.balls == "" then
        if all[1] then
          return throw_at(all[1])
        end
        return "none"
      end
      local owned = {}
      for _, bd in ipairs(all) do
        owned[#owned + 1] = tostring(ball_name(bd.conf_id))
      end
      beacon("CS \233\133\141\231\189\174\231\154\132\231\144\131\233\131\189\228\184\141\229\156\168\232\131\140\229\140\133: balls=" .. CFG.balls .. " \232\131\140\229\140\133\230\156\137=" .. table.concat(owned, ","), true)
      return "none"
    end)
    return ok and r or false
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
  
  local function rule_fit(r, name, nat_txt, w_kg, vc, kind, sz, gen)
    if r.tp ~= "" and not r.tp:find(kind or "", 1, true) then
      return false
    end
    if "" ~= r.name and (not name or "" == name or not name:find(r.name, 1, true)) then
      return false
    end
    if "" ~= r.nat and (not nat_txt or "" == nat_txt or not nat_txt:find(r.nat, 1, true)) then
      return false
    end
    if "" ~= r.gen and (not gen or tonumber(gen) ~= (r.gen == "m" and 1 or 2)) then
      return false
    end
    local has_wt = (r.wge or 0) > 0 or (r.wle or 0) > 0
    local has_bd = r.big or r.small
    local has_sz = has_wt or has_bd
    local has_v = "" ~= r.vc
    local w_ok, v_ok = true, true
    if has_wt then
      if not w_kg or not (w_kg > 0) then
        w_ok = false
      else
        -- 旧数值段同一规则内>=/<=为"或"(大块头 或 小不点), 与上游修复一致
        local wge, wle = r.wge or 0, r.wle or 0
        local hi_ok = wge > 0 and w_kg >= wge
        local lo_ok = wle > 0 and w_kg <= wle
        if not hi_ok and not lo_ok then
          w_ok = false
        end
      end
    end
    if has_bd then
      local hit_b = (r.big and sz == "b") or (r.small and sz == "s")
      if not hit_b then
        w_ok = false
      end
    end
    if has_v then
      local vh = vc and r.vc:find("h", 1, true) and vc >= 96
      local vl = vc and r.vc:find("l", 1, true) and vc <= -96
      v_ok = (vh or vl) and true or false
    end
    if r.or_ws and has_sz and has_v then
      return w_ok or v_ok
    end
    if not w_ok or not v_ok then
      return false
    end
    return true
  end
  
  local function reserve_take(name, nat_txt, w_kg, vc, kind, sz, gen)
    for _, r in ipairs(RESERVE) do
      if rule_fit(r, name, nat_txt, w_kg, vc, kind, sz, gen) then
        r.used = (r.used or 0) + 1
        return true, r
      end
    end
    return false
  end
  
  local function reserve_shiny_match(name, nat_txt, w_kg, vc, kind, sz, gen)
    for _, r in ipairs(RESERVE) do
      if rule_fit(r, name, nat_txt, w_kg, vc, kind, sz, gen) then
        if #(r.kept_norm or {}) > 0 then
          return "up", r
        end
        return "keep", r
      end
    end
    return nil
  end
  
  local function act_phase(act, tag)
    ST.act_tag = tag
    if "flee" == act then
      ST.flee_direct = true
      return "FLEE"
    elseif "kill" == act then
      ST.kill_direct = true
      return "KILL"
    end
    return "CATCH"
  end
  
  local function classify()
    local f = ST.flags
    if f and f.ok then
      local kind = "p"
      if f.shiny then
        kind = "y"
      elseif f.fantastic then
        kind = "q"
      elseif f.nightmare then
        kind = "w"
      elseif f.mixblood then
        kind = "h"
      end
      local en = enemy_nature()
      local w_kg = (en and en.w or 0) / 1000
      if 1 == CFG.reserve_on then
        if f.shiny then
          local m, r = reserve_shiny_match(enemy_name(), en and en.txt, w_kg, en and en.vc, kind, en and en.sz, en and en.gender)
          if "up" == m or "keep" == m then
            ST.reserve_hit_txt = string.format("%s·%s 已预留%d", r.name ~= "" and r.name or "任意名", "" ~= r.nat and r.nat or "任意性格", (r.used or 0) + 1)
            ST.reserve_hit_rule = r
            ST.reserve_hit_up = "up" == m
            return "FLEE"
          end
          ST.reserve_hit_txt = nil
          ST.reserve_hit_rule = nil
          ST.reserve_hit_up = nil
          if "flee" == m then
            return "FLEE"
          end
        else
          if not f.fantastic and not f.nightmare then
            return "KILL"
          end
          local hit, r = reserve_take(enemy_name(), en and en.txt, w_kg, en and en.vc, kind, en and en.sz, en and en.gender)
          if hit then
            ST.reserve_hit_txt = string.format("%s·%s 已预留%d", r.name ~= "" and r.name or "任意名", "" ~= r.nat and r.nat or "任意性格", r.used)
            ST.act_tag = f.fantastic and "\229\165\135\229\188\130" or "\230\177\161\230\159\147"
            return "FLEE"
          end
          ST.reserve_hit_txt = nil
          ST.reserve_hit_rule = nil
        end
        local act, tag = CFG.act_wr, "\230\177\161\230\159\147"
        if f.shiny then
          act, tag = CFG.act_ys, "\229\188\130\232\137\178"
        elseif f.fantastic then
          act, tag = CFG.act_qs, "\229\165\135\229\188\130"
        end
        return act_phase(act, tag)
      end
      if f.shiny then
        return act_phase(CFG.act_ys, "\229\188\130\232\137\178")
      end
      if f.fantastic then
        return act_phase(CFG.act_qs, "\229\165\135\229\188\130")
      end
      if f.nightmare then
        return act_phase(CFG.act_wr, "\230\177\161\230\159\147")
      end
      return "KILL"
    end
    return "KILL"
  end
  
  local function nature_hit_now()
    if tostring(CFG.nature_hit) == "" then
      return false
    end
    local f = ST.flags
    if not f or not f.ok then
      return false
    end
    if f.shiny or f.fantastic or f.nightmare then
      return false
    end
    local en = enemy_nature()
    local txt = en and en.txt
    if not txt then
      return false
    end
    for tok in tostring(CFG.nature_hit):gmatch("[^,]+") do
      local t = tok:gsub("^%s+", ""):gsub("%s+$", "")
      if "" ~= t and txt:find(t, 1, true) then
        return true, t
      end
    end
    return false
  end
  
  local function actor_of(npc)
    local _, r = try(function()
      return npc.serverData.base.actor_id
    end)
    return r
  end
  
  local function nature_hit_act(tok, no_quota)
    if tostring(CFG.nature_act):sub(1, 1) == "s" and tostring(CFG.nature_act) ~= "stop" then
      if not no_quota and (ST.nature_skipped or 0) >= (CFG.nature_skip_n or 0) then
        beacon("CS \230\128\167\230\160\188\229\145\189\228\184\173(" .. tostring(tok) .. ") \228\189\134skip\233\133\141\233\162\157(" .. tostring(CFG.nature_skip_n) .. ")\229\183\178\230\187\161 \226\134\146 \231\133\167\229\184\184\230\141\149\230\141\137", true)
        return false
      end
      ST.nature_skipped = (ST.nature_skipped or 0) + 1
      local actor = actor_of(ST.target)
      ST.skipped[actor] = no_quota and "reserve" or "naturehit"
      ST.shiny_ids[#ST.shiny_ids + 1] = actor
      ST.bphase = "FLEE"
      beacon("CS \229\145\189\228\184\173\230\140\135\229\174\154\230\128\167\230\160\188(" .. tostring(tok) .. ") \226\134\146 \232\183\179\232\191\135(\233\128\131\232\183\145\230\184\133\228\184\139\228\184\128\229\143\170) [" .. tostring(ST.nature_skipped) .. "/" .. tostring(CFG.nature_skip_n) .. "]", true)
      show_tip("\229\145\189\228\184\173\230\140\135\229\174\154\230\128\167\230\160\188: " .. tostring(tok) .. " \226\134\146 \232\183\179\232\191\135")
      return true
    else
      ST.bphase = nil
      pause("\229\145\189\228\184\173\230\140\135\229\174\154\230\128\167\230\160\188: " .. tostring(tok) .. " \226\128\148 \228\186\186\229\183\165\230\142\165\231\174\161\230\141\149\230\141\137")
      return true
    end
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
  
  local function enum_act(name, fallback)
    local t = _G.Enum and _G.Enum.ActionType or nil
    return t and t[name] or fallback
  end
  
  local ACT_CHESS_BATTLE = enum_act("ACT_CHESS_BATTLE", 10008)
  local ACT_KNOCK_CHESS = enum_act("ACT_KNOCK_CHESS", 249)
  local gate_hooked = false
  
  local function hook_gates()
    if gate_hooked then
      return
    end
    gate_hooked = true
    try(function()
      local cab = require("NewRoco.Modules.Core.NPC.Actions.CommonActionBase")
      if cab and cab.Log and not is_wrapped(cab.Log) then
        local orig = cab.Log
        
        local function wrapped(self, ...)
          if ST.state == "ENGAGE" or ST.state == "SEEK" then
            local parts = {}
            for i = 1, select("#", ...) do
              parts[#parts + 1] = tostring(select(i, ...))
            end
            beacon("CS \233\151\184\233\151\168: " .. table.concat(parts, " "))
          end
          return orig(self, ...)
        end
        
        cab.Log = wrapped
        mark_wrapped(wrapped)
      end
    end)
  end
  
  local function wrap_option_flow(o)
    try(function()
      if o and o.OnNavResult and not is_wrapped(o.OnNavResult) then
        local orig = o.OnNavResult
        
        local function wrapped(self, okk)
          beacon("CS \229\174\152\230\150\185\229\175\187\232\183\175\229\155\158\232\176\131: ok=" .. tostring(okk))
          return orig(self, okk)
        end
        
        o.OnNavResult = wrapped
        mark_wrapped(wrapped)
      end
      if o and o.Execute and not is_wrapped(o.Execute) then
        local orig = o.Execute
        
        local function wrapped(self, ...)
          beacon("CS \229\174\152\230\150\185Execute\232\167\166\229\143\145(\229\175\187\232\183\175\229\183\178\229\136\176\228\189\141)")
          return orig(self, ...)
        end
        
        o.Execute = wrapped
        mark_wrapped(wrapped)
      end
    end)
  end
  
  local function preflight(o)
    local parts = {}
    local _, v
    _, v = try(function()
      return o:NeedStatusNotify()
    end)
    parts[#parts + 1] = "notify=" .. tostring(v)
    _, v = try(function()
      local lp = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
      if not lp then
        return "nolp"
      end
      local nc = lp.NavigationComponent
      return (nc and nc.isLockPlayer and "nav\228\184\173" or "nav\233\151\178") .. "," .. (lp.interactionComponent and lp.interactionComponent:HasInteractingAction() and "\230\156\137Action\230\137\167\232\161\140\228\184\173" or "\230\151\160Action")
    end)
    parts[#parts + 1] = tostring(v)
    _, v = try(function()
      return "\233\157\162\230\157\191" .. tostring(_G.NRCPanelManager:GetLoadingPanelCount()) .. " \229\175\185\232\175\157" .. tostring(_G.NRCModuleManager:DoCmd(_G.DialogueModuleCmd.HasDialogue) and 1 or 0)
    end)
    parts[#parts + 1] = tostring(v)
    return table.concat(parts, " ")
  end
  
  local function dump_options(npc, tag)
    -- [S6] 补齐官方缺失的调试函数, 重建: 倾倒 NPC 选项表
    try(function()
      local ic = npc.InteractionComponent
      local opts = ic and ic._options or {}
      local parts = {}
      for _, o in pairs(opts) do
        local oka, a = pcall(function()
          return o:GetActionType()
        end)
        local oke, e = pcall(function()
          return o:IsOptionEnable(true)
        end)
        parts[#parts + 1] = tostring(oka and a) .. "/" .. tostring(oke and e)
      end
      beacon("CS opts(" .. tostring(tag) .. "): " .. table.concat(parts, " "))
    end)
  end

  local function engage_chess(npc)
    local actor = actor_of(npc)
    dump_options(npc, "chess")
    hook_gates()
    local o = find_option(npc, function(_, at, en)
      local t = _G.Enum and _G.Enum.ActionType or nil
      local kv = t and (t.ACT_KNOCK_BONUS_CATCH or 10009) or 10009
      return at == kv and true == en
    end)
    o = o or find_option(npc, function(_, at, en)
      return at == ACT_CHESS_BATTLE and true == en
    end)
    o = o or find_option(npc, function(_, at, en)
      return at == ACT_KNOCK_CHESS and true == en
    end)
    o = o or find_option(npc, function(_, at, en)
      return true == en and nil ~= at and (at == _G.Enum.ActionType.ACT_BATTLE or at == _G.Enum.ActionType.ACT_TOUCHBATTLE)
    end)
    if not o then
      beacon("CS \232\183\179\232\191\135: \230\151\160\229\143\175\231\148\168\232\191\155\230\136\152\233\128\137\233\161\185 actor=" .. tostring(actor), true)
      ST.skipped[actor] = "noopt"
      return false
    end
    wrap_option_flow(o)
    beacon("CS \231\130\185\229\135\187\229\137\141: " .. preflight(o))
    try(function()
      o:OnOptionAction()
    end)
    local _, oid = try(function()
      return o.config.id
    end)
    local _, hasact = try(function()
      return o.CurrentAction ~= false and o.CurrentAction ~= nil
    end)
    beacon("CS \232\191\155\230\136\152\233\128\137\233\161\185\229\183\178\231\130\185: actor=" .. tostring(actor) .. " opt=" .. tostring(oid) .. " action=" .. tostring(hasact))
    ST.next_act = os.clock() + wait(1.0, 0.4)
    return true
  end
  
  local function scan()
    local pos = my_pos()
    local ok, npcs = try(function()
      return _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
    end)
    if not ok or type(npcs) ~= "table" then
      return nil
    end
    local bc, bcd = nil, math.huge
    local n_chess = 0
    for _, npc in pairs(npcs) do
      if type(npc) == "table" and not npc.isDestroy then
        local okp, p = try(function()
          return npc:GetActorLocation()
        end)
        if okp and p and pos then
          local d = dist2(p, pos)
          if is_chess_npc(npc) then
            n_chess = n_chess + 1
            local a = actor_of(npc)
            if bcd > d and (not ST.skipped[a] or ST.skipped[a] == "rkill") then
              bc, bcd = npc, d
            end
          end
        end
      end
    end
    beacon(string.format("CS \230\137\171\230\143\143: \229\165\135\233\129\135=%d(\230\156\128\232\191\145%dm) \232\183\179\232\191\207=%d", n_chess, math.floor(math.sqrt(bcd == math.huge and 0 or bcd) / 100), count_table(ST.skipped)))
    return bc
  end
  
  local function wsw_off()
    pcall(function()
      local p = (_G.ROCO_CFG_DIR or "C:/Users/WindH/Desktop/rocomods/example/config") .. "/WebSwitches.txt"
      local f = io.open(p, "r")
      local txt = ""
      if f then
        txt = f:read("*a") or ""
        f:close()
      end
      local out, got = {}, false
      for line in (txt .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
        if line:match("^%s*chess%s*=") then
          out[#out + 1] = "chess=0"
          got = true
        elseif "" ~= line then
          out[#out + 1] = line
        end
      end
      if not got then
        out[#out + 1] = "chess=0"
      end
      local g = io.open(p, "w")
      if g then
        g:write(table.concat(out, "\r\n") .. "\r\n")
        g:close()
      end
    end)
  end
  
  local function step_seek()
    local chess = scan()
    if chess then
      ST.target = chess
      if engage_chess(chess) then
        ST.engage_tries = 0
        enter("ENGAGE")
        return
      end
      if engage_chess(chess) then
        enter("ENGAGE")
        return
      end
      ST.next_act = os.clock() + wait(1.2, 0.5)
      return
    end
    local n_shiny, n_nat, n_res, n_rkill = 0, 0, 0, 0
    for _, a in ipairs(ST.shiny_ids) do
      if ST.skipped[a] == "naturehit" then
        n_nat = n_nat + 1
      elseif ST.skipped[a] == "reserve" then
        n_res = n_res + 1
      elseif ST.skipped[a] == "rkill" then
        n_rkill = n_rkill + 1
      else
        n_shiny = n_shiny + 1
      end
    end
    beacon(string.format("CS \229\174\140\230\136\144: \230\184\133\229\156\186%d\229\156\186, \229\188\130\232\137\178%d%s, \230\128\167\230\160\188\231\149\153%d, \233\162\132\231\149\153\231\149\153%d, \229\141\135\231\186\167\230\184\133%d", ST.battles, n_shiny, n_shiny > 0 and "(\228\186\186\229\183\165\230\142\165\231\174\161)" or "", n_nat, n_res, n_rkill), true)
    show_tip(string.format("\229\165\135\233\129\135\230\184\133\229\156\186\229\174\140\230\136\144: %d\229\156\186%s%s%s%s", ST.battles, n_shiny > 0 and string.format(", \229\137\169\229\188\130\232\137\178%d\229\143\170\229\190\133\228\186\186\229\183\165", n_shiny) or "", n_nat > 0 and string.format(", \230\128\167\230\160\188\231\149\153%d\229\143\170", n_nat) or "", n_res > 0 and string.format(", \233\162\132\231\149\153\231\149\153%d\229\143\170", n_res) or "", n_rkill > 0 and string.format(", \229\141\135\231\186\167\230\155\191\230\141\162\230\184\133%d\229\143\170", n_rkill) or ""))
    wsw_off()
    enter("IDLE")
  end
  
  local function step_engage()
    if in_battle() then
      ST.battles = ST.battles + 1
      ST.bphase = "SHELL"
      ST.flags = nil
      ST.shell_wait = nil
      ST.ball_dumped = false
      ST.skill_stuck_logged = false
      ST.skill_probe_done = false
      ST.skill_score_dumped = false
      ST.pet_skill_idx = 0
      ST.skill_dbg = nil
      ST.last_cast = 0
      ST.petclick_n = 0
      ST.last_enemy_base = nil
      ST.s6_base0 = nil
      ST.s6_break_at = nil
      ST.s6_pen_deadline = nil
      ST.s6_pen_fb = nil
      ST.s6_settle_cap = nil
      ST.s6_rechk_at = nil
      ST.s6_shell_thr = nil
      ST.s6_shell_kind = nil
      ST.stat_dumped = false
      ST.dump2_at = nil
      ST.cur_nature = nil
      ST.catch_next = nil
      ST.flee_direct = nil
      ST.kill_direct = nil
      ST.act_tag = nil
      ST.flags_late = nil
      ST.flags_pawn = nil
      if not dsb_hook_done then
        dsb_hook_done = hook_dsb_player()
      end
      if not bag_hook_done then
        bag_hook_done = hook_bag_cmp()
      end
      ST.next_act = os.clock() + wait(1.2, 0.4)
      enter("BATTLE")
      beacon(string.format("CS \229\133\165\230\136\152\231\172\172%d\229\156\186 (actor=%s)", ST.battles, tostring(actor_of(ST.target))))
      return
    end
    if os.clock() - ST.t_enter > CFG.engage_to then
      beacon("CS \232\191\155\230\136\152\232\182\133\230\151\182\232\183\179\232\191\135 actor=" .. tostring(actor_of(ST.target)), true)
      ST.skipped[actor_of(ST.target)] = "timeout"
      enter("SEEK")
      ST.next_act = os.clock() + wait(2.0, 0.6)
      return
    end
    ST.engage_tries = (ST.engage_tries or 0) + 1
    if engage_chess(ST.target) then
      beacon("CS \229\175\187\232\183\175\233\128\188\232\191\145\233\135\141\232\175\149#" .. ST.engage_tries)
      ST.next_act = os.clock() + wait(5.2, 0.9)
    else
      enter("SEEK")
      ST.next_act = os.clock() + wait(1.0, 0.4)
    end
  end
  
  -- [S7.9] 壳base→{n=已分类场数, ev=壳破事件到场数} (会话级; 1-2日志实锤9010
  -- 美好壳38场战斗事件0次触发=该类壳不发dice_shield_break, 每场白等10s兜底)
  local PEN_EV = {}

  -- [S7.11+S7.12 1-2用户] 形态判读抽取(合成与复读共用). 读pawn的mt/血脉/真阈/原始名.
  -- 判据口径(1-2用户定稿): mt位=唯一异色判据 — 游戏头顶异色标/网页当前战斗面板
  -- 同源同判据(mt&1), 面板能认出=mt有位; 血脉/壳型=游戏机制级, 无误报可能.
  -- 真阈只作观测打印不入判据(S7.10兜底撤销: 阈≠250→特殊会误报普通, 1-2用户明令
  -- 误报不被允许; 12-31的误报投诉也正源于此).
  -- 破壳后pawn分批同步: mt位可迟到1~10s(旧版+2s一锤定音读mt=0误杀烈钻鸟实锤),
  -- 原始名含"记忆"=壳态名未翻正=数据未定(用户口径: 破壳前叫XX的记忆, 翻正=正常名,
  -- 翻正与mt同批) → 合成前必须等名字翻正.
  local function derive_form(verbose)
    local en = enemy_nature()
    if not (en and en.base) then
      return nil
    end
    local blood = nil
    local mtv = 0
    local ci_thr = 250
    local shiny = false
    local rn = nil
    for _, pet in ipairs(enemy_pets()) do
      try(function()
        local pi = pet.card.petInfo
        local bc = pi and pi.battle_common_pet_info
        if bc then
          blood = bc.blood_id or blood
          mtv = tonumber(bc.mutation_type) or 0
          if bc.name and "" ~= tostring(bc.name) then
            rn = tostring(bc.name)
          end
          local bi2 = pi.battle_inside_pet_info
          ci_thr = tonumber(bi2 and bi2.catch_info and bi2.catch_info.threshold) or tonumber(bi2 and bi2.catch_info and bi2.catch_info.initial_threshold) or 250
          if type(bi2) == "table" and bi2.name and "" ~= tostring(bi2.name) then
            rn = tostring(bi2.name)
          end
          for k, vv in pairs(bc) do
            local kl = tostring(k):lower()
            if kl:find("shin", 1, true) and vv then
              shiny = true
            end
          end
          local bi = pi.battle_inside_pet_info
          if type(bi) == "table" then
            for k, vv in pairs(bi) do
              local kl = tostring(k):lower()
              if kl:find("shin", 1, true) and vv then
                shiny = true
              end
            end
          end
        end
      end)
      break
    end
    -- [S6.8] 形态=mt位+血脉: sy=mt&1 | fq=blood24 | np=blood23或mt&(4|32|128)
    -- | ch=mt&2 | gl=mt&8 (破壳pawn的blood_id常为nil, mt位是主要信号)
    local k256 = mtv % 256
    if 0 ~= k256 & 1 then
      shiny = true
    end
    local is_nm = false
    local is_fant = false
    local PBT = _G.Enum and _G.Enum.PetBloodType or nil
    if blood ~= nil and PBT and nil ~= PBT.PBT_NIGHTMARE and blood == PBT.PBT_NIGHTMARE then
      is_nm = true
      if verbose then
        beacon("CS S6血脉: 梦魇 → 污染槽(wr)", true)
      end
    end
    if blood == 24 then
      is_fant = true
      if verbose then
        beacon("CS S6血脉: 奇异血脉(24) → 奇异槽(qs)", true)
      end
    end
    if blood == 23 or 0 ~= k256 & 4 or 0 ~= k256 & 32 or 0 ~= k256 & 128 then
      is_nm = true
      if verbose then
        beacon("CS S6形态: 污染(mt=" .. mtv .. " blood=" .. tostring(blood) .. ") → 污染槽(wr)", true)
      end
    end
    if not (shiny or is_nm or is_fant) and (0 ~= k256 & 2 or 0 ~= k256 & 8) then
      is_fant = true
      if verbose then
        beacon("CS S6形态: 混乱/琉璃(mt=" .. mtv .. ") → 奇异槽(qs)", true)
      end
    end
    -- [S7.2] 壳类型主判据: 酸涩=必定污染, 奇妙=必定奇异 (游戏机制级, 无误报)
    -- [S7.12] 真阈不入判据(撤销S7.10兜底, 误报禁止); 仅随S6分类beacon观测打印
    if ST.s6_shell_kind == "wr" then
      is_nm = true
      if verbose then
        beacon("CS S6壳型: 酸涩的记忆 → 必定污染 → 污染槽(wr)", true)
      end
    elseif ST.s6_shell_kind == "qs" then
      is_fant = true
      if verbose then
        beacon("CS S6壳型: 奇妙的记忆 → 必定奇异 → 奇异槽(qs)", true)
      end
    end
    return {
      ok = true,
      base = en.base,
      shiny = shiny,
      fantastic = is_fant,
      nightmare = is_nm,
      mixblood = false,
      blood_raw = blood,
      mt = mtv,
      thr = ci_thr,
      raw_name = rn,
      settled = rn == nil or nil == tostring(rn):find("记忆", 1, true)
    }
  end

  local function step_battle()
    if not in_battle() then
      -- [S7.9] 出战时归档本场的壳base事件到达情况(喂自适应等待)
      if ST.s6_base0 and ST.s6_break_at and ST.flags and ST.flags.ok then
        local ev = PEN_EV[ST.s6_base0] or { n = 0, ev = 0 }
        ev.n = ev.n + 1
        if not ST.flags_pawn then
          ev.ev = ev.ev + 1
        end
        PEN_EV[ST.s6_base0] = ev
      end
      local f = ST.flags
      beacon(string.format("CS \229\135\186\230\136\152: phase=%s flags=%s", tostring(ST.bphase), f and f.ok and string.format("s=%s/f=%s/n=%s", tostring(f.shiny), tostring(f.fantastic), tostring(f.nightmare)) or "\230\151\160"))
      enter("SETTLE")
      ST.t_settle_end = os.clock() + wait(1.0, 0.3)
      return
    end
    if os.clock() - ST.t_enter > CFG.battle_to then
      pause("\230\136\152\230\150\151\232\182\133\230\151\182(" .. CFG.battle_to .. "s)")
      return
    end
    if not ST.stat_dumped and os.clock() - ST.t_enter > 2.0 then
      ST.stat_dumped = true
      dump_enemy_stats("\229\133\165\230\136\1522s")
      dump_own_stats("\229\133\165\230\136\152")
    end
    if ST.dump2_at and os.clock() > ST.dump2_at then
      ST.dump2_at = nil
      dump_enemy_stats("\231\160\180\229\144\1422.5s")
      dump_own_stats("\231\160\180\229\144\142")
      ST.cur_nature = enemy_nature() or ST.cur_nature
    end
    -- [S7.7 1-1] 壳破事件迟到复判: pawn兜底(flags_pawn标记)已抢先分类(KILL/CATCH)之后
    -- 壳破事件才到, 且事件带特殊形态标记 → 立即改道退出战斗保护(事件=服务器权威,
    -- pawn侧mt&1实测会漏美好壳真异色; 平A直杀需数秒, 复判时通常还活着 → 逃跑保住).
    -- 事件自己触发的分类(flags_pawn=nil)不走这里, 免得推翻事件的正当路由.
    if ST.flags_late and ST.flags and ST.flags.ok and ST.flags_pawn
        and ("KILL" == ST.bphase or "CATCH" == ST.bphase) then
      ST.flags_late = nil
      ST.flags_pawn = nil
      local fl = ST.flags
      if fl.shiny or fl.fantastic or fl.nightmare or fl.mixblood then
        local actor = actor_of(ST.target)
        ST.bphase = "FLEE"
        ST.act_tag = fl.shiny and "异色" or fl.fantastic and "奇异"
            or fl.nightmare and "污染" or "混血"
        ST.skipped[actor] = "shiny"
        ST.shiny_ids[#ST.shiny_ids + 1] = actor
        beacon("CS 壳破事件迟到复判: pawn分类漏判, 事件标记" .. tostring(ST.act_tag) .. " → 改道退出保护", true)
        show_tip("壳破复判: " .. tostring(ST.act_tag) .. " → 退出战斗保护")
      end
    end
    -- [S7.11 1-2用户] pawn迟同步复读: 破壳后pawn分批同步(真阈出生即到, mt位可迟到
    -- 1~10s — 同源判据的网页战斗面板晚刷新=异色, 旧版+2s早读=普通误杀烈钻鸟实锤),
    -- pawn兜底已判普通并开打期间每秒复读形态位, 出现即走迟到复判网改道保护
    if ST.flags_pawn and ("KILL" == ST.bphase or "CATCH" == ST.bphase)
        and os.clock() > (ST.s6_rechk_at or 0) then
      ST.s6_rechk_at = os.clock() + 1.0
      local nf = derive_form(false)
      if nf and (nf.shiny or nf.fantastic or nf.nightmare or nf.mixblood) then
        local old = ST.flags
        if not (old and old.ok and (old.shiny or old.fantastic or old.nightmare or old.mixblood)) then
          ST.flags = nf -- flags_pawn保持true → 下方迟到复判网翻FLEE
          ST.flags_late = true
          beacon("CS S6复读: 形态位迟同步(" .. tostring(nf.shiny and "异色" or nf.fantastic and "奇异" or "污染") .. " mt=" .. tostring(nf.mt) .. " 真阈=" .. tostring(nf.thr) .. " 名=" .. tostring(nf.raw_name) .. ") → 改道保护", true)
          show_tip("复读发现特殊形态 → 退出保护")
        end
      end
    end
    if ST.bphase ~= "FLEE" and os.clock() - ST.t_enter > 1.0 and own_dead() then
      local actor = actor_of(ST.target)
      ST.skipped[actor] = "owndead"
      ST.bphase = "FLEE"
      beacon("CS \229\183\177\230\150\185\231\178\190\231\129\181\230\173\187\228\186\161 \226\134\146 \233\128\131\232\183\145\232\183\179\232\191\135 actor=" .. tostring(actor), true)
    end
    if ST.bphase == "SHELL" then
      -- [S6.5] 有壳: 敌人以记忆形态(如9007)入场, 打到 base_conf 变化=破壳(实测 9007→3011),
      --       破壳后才从 pawn 合成 flags 分类; 12s 无变化按无壳处理直接分类
      if not (ST.flags and ST.flags.ok) then
        local cur_base = enemy_base_conf()
        if cur_base and not ST.s6_base0 then
          ST.s6_base0 = cur_base
          -- [S7.1] 记录壳的捕捉阈值 (同种类壳基线=250; 阈值异常=壳内有特殊个体)
          ST.s6_shell_thr = 250
          for _, pet in ipairs(enemy_pets()) do
            pcall(function()
              local bi2 = pet.card.petInfo.battle_inside_pet_info
              ST.s6_shell_thr = tonumber(bi2 and bi2.catch_info and bi2.catch_info.threshold)
                or tonumber(bi2 and bi2.catch_info and bi2.catch_info.initial_threshold) or 250
            end)
            break
          end
          beacon("CS S6壳阈值: " .. tostring(ST.s6_shell_thr) .. " (base=" .. tostring(cur_base) .. ")")
          local oknm, nm = pcall(function()
            local c = _G.DataConfigManager.GetPetbaseConf and _G.DataConfigManager:GetPetbaseConf(cur_base)
            return c and c.name or ""
          end)
          nm = tostring(oknm and nm or "")
          ST.s6_shell_kind = nil
          -- [S7.2] 壳类型→破壳后形态 (游戏机制): 酸涩=必定污染, 奇妙=必定奇异, 美好=概率异色
          if nm:find("酸涩", 1, true) then
            ST.s6_shell_kind = "wr"
          elseif nm:find("奇妙", 1, true) then
            ST.s6_shell_kind = "qs"
          elseif nm:find("美好", 1, true) then
            ST.s6_shell_kind = "ys10"
          end
          if nm:find("记忆", 1, true) then
            -- [S7.3] 清理范围过滤 (sweep_kinds)
            local wanted = false
            for tok in tostring(CFG.sweep_kinds or ""):gmatch("[^,]+") do
              local t2 = tok:gsub("^%s+", ""):gsub("%s+$", "")
              if t2 ~= "" and nm:find(t2, 1, true) then
                wanted = true
              end
            end
            if not wanted then
              ST.skipped[actor_of(ST.target)] = "unwanted"
              ST.bphase = "FLEE"
              ST.s6_base0 = nil
              ST.s6_shell_kind = nil
              beacon("CS " .. nm .. " 不在清理范围(sweep_kinds=" .. tostring(CFG.sweep_kinds) .. ") → 退出", true)
              return
            end
            beacon("CS S6壳形态: base=" .. tostring(cur_base) .. " (先打壳)")
          else
            -- [S6.6] 非奇遇战斗(接近路上撞到的野怪): 退出不处理
            ST.skipped[actor_of(ST.target)] = "notenc"
            ST.bphase = "FLEE"
            ST.s6_base0 = nil
            beacon("CS \233\157\158\229\165\135\233\129\135\230\210\152\230\150\151(" .. nm .. ") \226\134\146 \233\128\128\229\135\186\228\184\141\230\184\133\231\144\134", true)
            return
          end
        end
        local broke = cur_base and ST.s6_base0 and cur_base ~= ST.s6_base0
        if broke and not ST.s6_break_at then
          ST.s6_break_at = os.clock() + 2.0
          -- [S7.7 1-1] 破壳后先等壳破事件(dice_shield_break.is_shiny=服务器权威形态标记);
          -- 1-1用户报: 事件迟到>2s时pawn侧(mt&1)已抢先分类成普通→真异色被打死(网页
          -- 壳破beacon却=异色). 事件未到不合成flags(现最短期限见S7.13).
          -- [S7.8 1-1用户] 破壳后真身已暴露, 继续攻击=可能在复判前打死且无法挽回
          -- → shell_wait停手: 事件到/超时分类前对真身零攻击
          -- [S7.13 1-2用户"破壳后有点慢"] 最早期限缩到1s: 事件76场0发, 名字门实测
          -- 原始名恒nil(pawn不存壳态名, 显示名=base派生, 破壳瞬间已翻正) → 2s纯拖延;
          -- 迟同步由每秒复读网兜(mt到货1s内改道保护), 分类提前不会漏
          ST.s6_pen_deadline = os.clock() + 1.0
          ST.s6_settle_cap = os.clock() + 20.0 -- [S7.12] 名字翻正等待硬上限(防未来字段变化)
          ST.shell_wait = true
          beacon("CS 破壳(base " .. tostring(ST.s6_base0) .. "→" .. tostring(cur_base) .. ") 停手待读取(真身零攻击)", true)
        end
        local ready = false
        if broke and ST.s6_break_at then
          -- [S7.7] 壳破事件(flags.ok)一到即由下方flags.ok分类段处理(不走这里)
          -- [S7.12 1-2用户指令] 名字翻正门: 过最早期限后还需原始名翻正(不含"记忆")
          -- 才合成分类 — 翻正与mt位同批同步, 未翻正时读mt=读旧值=漏报; 停手期间
          -- 零攻击, 等待无损伤; 名字字段若迟迟不翻正, s6_settle_cap(20s)硬上限兜底,
          -- 之后仍有每秒复读网保底(mt晚到照样改道保护)
          local past = os.clock() > (ST.s6_pen_deadline or 0)
          local capped = os.clock() > (ST.s6_settle_cap or 0)
          if past and not capped then
            local nf0 = derive_form(false)
            if nf0 and nf0.settled then
              ready = true
            end
          elseif capped then
            ready = true
          end
          if ready and not ST.s6_pen_fb then
            ST.s6_pen_fb = true
            ST.shell_wait = nil -- 分类时点: 恢复攻击交由分类结果驱动
            beacon("CS S6: 读取就绪" .. (capped and "(名字等待超时)" or "") .. " → pawn分类", true)
          end
        elseif not broke and ST.s6_base0 and os.clock() - ST.t_enter > 12 then
          ready = true
          beacon("CS S6: 12s\230\156\170\231\160\179\231\160\180 \226\134\146 \230\140\137\230\151\179\230\151\160\229\163\179\229\164\132\231\144\134", true)
        end
        local nf = ready and derive_form(true) or nil
        if nf then
          -- [S6.9] pawn 字段探查: 一次性记录真身 pawn 的可用标志键(找奇异/异色的 pawn 侧信号)
          do
            local seen_keys = {}
            for _, pet in ipairs(enemy_pets()) do
              pcall(function()
                local pi = pet.card.petInfo
                if pi then
                  for k in pairs(pi) do
                    seen_keys["pi." .. tostring(k)] = true
                  end
                  local bc = pi.battle_common_pet_info
                  if type(bc) == "table" then
                    for k in pairs(bc) do
                      seen_keys["bc." .. tostring(k)] = true
                    end
                  end
                  local bi = pi.battle_inside_pet_info
                  if type(bi) == "table" then
                    for k in pairs(bi) do
                      seen_keys["bi." .. tostring(k)] = true
                    end
                  end
                end
              end)
              break
            end
            local ks = {}
            for k in pairs(seen_keys) do
              ks[#ks + 1] = k
            end
            table.sort(ks)
            beacon("CS S6pawn字段: " .. table.concat(ks, " "))
          end
          ST.flags = nf
          ST.flags_pawn = true -- [S7.7] 当前分类=pawn合成; 壳破事件迟到复判的门(事件钩子不清它)
          beacon(string.format("CS S6分类: base=%s blood=%s mt=%s nm=%s fant=%s shiny=%s 壳阈=%s 真阈=%s 名=%s%s", tostring(nf.base), tostring(nf.blood_raw), tostring(nf.mt), tostring(nf.nightmare), tostring(nf.fantastic), tostring(nf.shiny), tostring(ST.s6_shell_thr), tostring(nf.thr), tostring(nf.raw_name), nf.settled and "" or "(名字未翻正)"))
        end
      end
      if ST.flags and ST.flags.ok then
        ST.shell_wait = nil
        ST.bphase = classify()
        beacon("CS \229\136\134\231\177\187: " .. ST.bphase, true)
        ST.dump2_at = os.clock() + 2.5
        ST.cur_nature = enemy_nature() or ST.cur_nature
        if ST.bphase == "FLEE" then
          local actor = actor_of(ST.target)
          local direct_fled = false
          if ST.flee_direct then
            ST.flee_direct = nil
            ST.skipped[actor] = "fled"
            direct_fled = true
            beacon("CS " .. (ST.act_tag or "\231\137\185\230\174\138\229\189\162\230\128\129") .. "\230\156\170\228\184\173\232\167\132\229\136\153, \229\138\168\228\189\156=\233\128\128\229\135\186\230\136\152\230\150\151 \226\134\146 \233\128\131\232\183\145", true)
            show_tip((ST.act_tag or "\231\137\185\230\174\138\229\189\162\230\128\129") .. ": \233\128\128\229\135\186\230\136\152\230\150\151")
            dlog("act=flee " .. tostring(ST.act_tag))
            ST.reserve_hit_txt = nil
          elseif ST.reserve_hit_txt then
            local r = ST.reserve_hit_rule
            ST.reserve_hit_rule = nil
            local up_n = 0
            if ST.reserve_hit_up and r then
              for _, ka in ipairs(r.kept_norm or {}) do
                if ST.skipped[ka] == "reserve" then
                  ST.skipped[ka] = "rkill"
                  up_n = up_n + 1
                end
              end
              r.kept_norm = {}
            end
            ST.reserve_hit_up = nil
            ST.skipped[actor] = "reserve"
            ST.reserve_n = (ST.reserve_n or 0) + 1 - up_n
            if r then
              r.used = (r.used or 0) + 1 - up_n
              r.kept_shiny[#r.kept_shiny + 1] = actor
            end
            if up_n > 0 then
              ST.reserve_up_n = (ST.reserve_up_n or 0) + up_n
              beacon(string.format("CS \229\188\130\232\137\178\228\188\152\229\133\136: \229\141\135\231\186\167\230\155\191\230\141\162, \232\175\165\232\167\132\229\136\153\228\185\139\229\137\141\231\149\153\231\154\132%d\229\143\170\226\134\146\230\160\135\232\174\176\229\155\158\230\157\128", up_n), true)
              show_tip(string.format("\229\188\130\232\137\178\228\188\152\229\133\136: \230\155\191\230\141\162\228\185\139\229\137\141\231\149\153\231\154\132%d\229\143\170(\230\148\185\228\184\186\230\184\133\231\144\134)", up_n))
              dlog("\233\162\132\231\149\153\229\141\135\231\186\167\230\155\191\230\141\162 up_n=" .. up_n .. " rule=" .. ST.reserve_hit_txt)
            end
            beacon("CS \233\162\132\231\149\153\229\145\189\228\184\173(" .. ST.reserve_hit_txt .. ") \226\134\146 \231\149\153\229\156\186", true)
            show_tip("\233\162\132\231\149\153\229\145\189\228\184\173 \226\134\146 \231\149\153\229\156\186: " .. ST.reserve_hit_txt)
            dlog("\233\162\132\231\149\153\229\145\189\228\184\173\231\149\153\229\156\186 " .. ST.reserve_hit_txt)
          else
            ST.skipped[actor] = "shiny"
          end
          -- [S7.9] 异色直接退出也登记(1-2日志实锤: 直杀退出只标fled不进shiny_ids,
          -- 完成汇总"异色0"漏计); 奇异/污染的直接退出不计入异色数
          if not direct_fled or "异色" == ST.act_tag then
            ST.shiny_ids[#ST.shiny_ids + 1] = actor
          end
          ST.reserve_hit_txt = nil
        elseif ST.bphase == "CATCH" then
          local cd = tonumber(CFG.catch_delay) or 1.2
          ST.catch_next = os.clock() + wait(cd, cd * 0.3)
        elseif ST.bphase == "KILL" then
          local hit, tok, rres
          local forced_kill = ST.skipped[actor_of(ST.target)] == "rkill"
          local reserve_mode = false
          local direct_kill = false
          if ST.kill_direct then
            ST.kill_direct = nil
            direct_kill = true
            beacon("CS " .. (ST.act_tag or "\231\137\185\230\174\138\229\189\162\230\128\129") .. "\230\156\170\228\184\173\232\167\132\229\136\153, \229\138\168\228\189\156=\230\137\147\230\173\187 \226\134\146 \229\185\179A\231\155\180\230\157\128", true)
            show_tip((ST.act_tag or "\231\137\185\230\174\138\229\189\162\230\128\129") .. ": \230\137\147\230\173\187")
            dlog("act=kill " .. tostring(ST.act_tag))
          else
            reserve_mode = 1 == CFG.reserve_on and not forced_kill
            if reserve_mode then
              local en = enemy_nature()
              local w_kg = (en and en.w or 0) / 1000
              local kind = ST.flags and ST.flags.mixblood and "h" or "p"
              local rhit, r = reserve_take(enemy_name(), en and en.txt, w_kg, en and en.vc, kind, en and en.sz, en and en.gender)
              if rhit then
                hit = true
                rres = r
                tok = string.format("预留:%s·%s 已预留%d", r.name ~= "" and r.name or "任意名", "" ~= r.nat and r.nat or "任意性格", r.used)
                ST.reserve_n = (ST.reserve_n or 0) + 1
              end
            end
            -- [S6] 预留与性格独立判定 (S5 的 elseif 遮蔽了性格检查)
            if not hit and not forced_kill then
              hit, tok = nature_hit_now()
            end
          end
          local takeover = hit and nature_hit_act(tok, reserve_mode)
          if takeover and rres and ST.skipped[actor_of(ST.target)] == "reserve" then
            rres.kept_norm[#rres.kept_norm + 1] = actor_of(ST.target)
          end
          if not takeover and not direct_kill then
            if hit then
              ST.bphase = "CATCH"
              beacon("CS 性格命中未留场 → 正常捕捉", true)
            else
              -- 普通/混血精灵动作 (act_pt): catch=捕捉 kill=打死 flee=退出战斗
              local act_pt = tostring(CFG.act_pt or "catch"):lower()
              local ff = ST.flags or {}
              local is_plain = not (ff.shiny or ff.fantastic or ff.nightmare or ff.mixblood)
              if "catch" == act_pt then
                ST.bphase = "CATCH"
                local cd = tonumber(CFG.catch_delay) or 1.2
                ST.catch_next = os.clock() + wait(cd, cd * 0.3)
                beacon("CS 普通(含混血) 动作=捕捉 → 扔球捕捉", true)
              elseif "flee" == act_pt then
                local actor = actor_of(ST.target)
                ST.skipped[actor] = "fled"
                ST.flee_direct = true
                ST.act_tag = "普通"
                ST.bphase = "FLEE"
                beacon("CS 普通(含混血) 动作=退出战斗 → 逃跑", true)
              elseif "kill" == act_pt then
                ST.bphase = "KILL"
                beacon("CS 普通(含混血) 动作=打死 → 继续攻击", true)
              elseif is_plain or ff.mixblood then
                ST.bphase = "CATCH"
                local cd = tonumber(CFG.catch_delay) or 1.2
                ST.catch_next = os.clock() + wait(cd, cd * 0.3)
                beacon("CS 普通(含混血) → 直接扔球捕捉", true)
              else
                ST.bphase = "KILL"
                beacon("CS 特殊形态 → 继续攻击", true)
              end
            end
          end
        end
        -- [S6.5] 破壳检测已前移到 flags 合成段; 等壳期间保持攻击(落到底部 press_skill)
      end
    end
    -- [S7.8] 停手门只在SHELL等待期生效; bphase已变(own_dead/迟到复判→FLEE)必须
    -- 放行到底部支, 否则do_escape被挡=死锁到战斗超时
    if ST.shell_wait and "SHELL" == ST.bphase then
      ST.next_act = os.clock() + 0.35
      return
    end
    local ph = ST.bphase
    if "SHELL" == ph or "KILL" == ph then
      dump_battle_ui()
      if press_skill() then
        ST.last_cast = os.clock()
      end
      click_enemy_pet()
      ST.next_act = os.clock() + wait(1.3, 0.45)
    elseif "CATCH" == ph then
      if ST.catch_next and os.clock() < ST.catch_next then
        return
      end
      ST.catch_next = nil
      local r = press_ball()
      if true == r then
        ST.last_cast = os.clock()
      elseif "none" == r then
        beacon("CS \230\151\160\229\143\175\231\148\168\231\144\131 \226\134\146 \232\189\172\230\137\147\230\173\187", true)
        ST.bphase = "KILL"
      end
      click_enemy_pet()
      ST.next_act = os.clock() + wait(1.3, 0.5)
    elseif "FLEE" == ph then
      do_escape()
      ST.next_act = os.clock() + wait(1.0, 0.35)
    end
  end
  
  local function step_settle()
    click_dialog_ok()
    if os.clock() < ST.t_settle_end then
      return
    end
    if 0 == ST.resting_until and ST.battles > 0 and ST.battles >= ST.next_rest_at and CFG.pace ~= "fast" then
      ST.next_rest_at = ST.battles + math.max(8, math.floor(gauss(11, 2) + 0.5))
      ST.resting_until = os.clock() + math.max(8, gauss(14, 4.5))
      beacon("CS \228\188\145\230\129\175\231\137\135\229\136\187(\233\152\178\230\163\128\230\181\139\232\138\130\229\165\143)")
    end
    if ST.resting_until > 0 then
      if os.clock() < ST.resting_until then
        return
      end
      ST.resting_until = 0
    end
    enter("SEEK")
    local ed = tonumber(CFG.engage_delay) or 0.6
    ST.next_act = os.clock() + wait(ed, ed * 0.3)
  end
  
  local function step()
    cfg_load()
    if os.clock() < ST.next_act then
      return
    end
    local s = ST.state
    if "SEEK" == s then
      step_seek()
    elseif "ENGAGE" == s then
      step_engage()
    elseif "BATTLE" == s then
      step_battle()
    elseif "SETTLE" == s then
      step_settle()
    end
  end
  
  local function tick()
    hook_done = hook_battle_net() or hook_done
    if not dsb_hook_done then
      dsb_hook_done = hook_dsb_player()
    end
    if os.clock() > rsv_at then
      rsv_at = os.clock() + 1
      pcall(rsv_write)
    end
    local ok, err = pcall(step)
    if not ok then
      pause("\229\188\130\229\184\184: " .. tostring(err))
    end
  end
  
  EXT.ticks[#EXT.ticks + 1] = tick
  local function WSW() return (_G.ROCO_CFG_DIR or "C:/Users/WindH/Desktop/rocomods/example/config") .. "/WebSwitches.txt" end
  
  local function web_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW(), "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("chess%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  
  local function cs_start()
    -- [S7.9] 跳过表保留特殊形态项(异色/预留/性格/范围外/非奇遇), 只清可重试项
    -- (超时/己方死亡): 网页轮询重启不清历史 — 1-2日志实锤重启后同actor异色被
    -- 重新进战(打壳→停手→退出→完成→重启 无限循环)
    local keep = {}
    for a, v in pairs(ST.skipped or {}) do
      if "timeout" ~= v and "owndead" ~= v then
        keep[a] = v
      end
    end
    ST.skipped = keep
    ST.shiny_ids = {}
    ST.battles = 0
    ST.nature_skipped = 0
    ST.reserve_n = 0
    ST.reserve_up_n = 0
    for _, r in ipairs(RESERVE) do
      r.used = 0
      r.kept_norm = {}
      r.kept_shiny = {}
    end
    ST.next_rest_at = math.max(8, math.floor(gauss(11, 2) + 0.5))
    ST.resting_until = 0
    pcall(cfg_load)
    enter("SEEK")
    ST.next_act = os.clock() + 0.5
    beacon("ChessSweep \229\144\175\229\138\168(\231\189\145\233\161\181)", true)
    show_tip("\229\165\135\233\129\135\230\184\133\229\156\186\229\144\175\229\138\168 (\231\189\145\233\161\181\229\188\128\229\133\179 \230\154\130\229\129\156/\231\187\167\231\187\173)")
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
    if want then
      if ST.state == "IDLE" then
        cs_start()
      elseif ST.state == "PAUSE" then
        local back = ST.paused_from or "SEEK"
        ST.paused_from = nil
        enter("IDLE" == back and "SEEK" or back)
        ST.next_act = os.clock() + 0.5
        show_tip("\229\165\135\233\129\135\230\184\133\229\156\186\231\187\167\231\187\173: " .. back)
        beacon("CS \231\187\167\231\187\173: " .. back)
      end
    elseif ST.state ~= "IDLE" and ST.state ~= "PAUSE" then
      pause("\231\189\145\233\161\181\230\154\130\229\129\156")
      pcall(flush)
    end
  end
  beacon("ChessSweep v5.1 installed(\233\162\132\231\149\153\230\181\174\231\170\151; 11-1512-31\233\170\176\229\173\144\232\161\128\229\189\185S6): \231\189\145\233\161\181dock\229\188\128\229\133\179\230\142\167\229\136\182; config=" .. CFG_PATH(), true)
  return true
end

return M
