local M = {}
local HAS_ENV = type(os) == "table" and type(os.getenv) == "function"
local CELL = 2000
local BASE_X, BASE_Y = 306000, 306000
local RECT = {
  286000,
  388000,
  734000,
  836000
}
-- [多开v2] 全工作树按uid隔离: 路径站点全部函数化, 每次读写动态求值跟随 _G.ROCO_BASE (登录前=共享旧树兜底)
local function DIR()
  return (_G.ROCO_BASE or ((HAS_ENV and os.getenv("USERPROFILE")) or "C:/Users/WindH") .. "/Desktop/rocomods") .. "/exploremap"
end
local function F_EXP() return DIR() .. "/explored.txt" end
local function F_LIVE() return DIR() .. "/live.txt" end
local function F_CFG() return DIR() .. "/config.txt" end
local function F_SIG() return DIR() .. "/reset.signal" end
local function F_PETS() return DIR() .. "/pets.txt" end
local function F_KN() return DIR() .. "/knights.txt" end
local function F_DICE() return DIR() .. "/dice.txt" end
local function F_PEOPLE() return DIR() .. "/people.txt" end
local function F_ME() return DIR() .. "/me.txt" end
local function F_HUNT() return DIR() .. "/hunt.jsonl" end
local EXP = {}
local EXP_N = 0
local RADIUS = 3000
local N = 0
local PX, PY, PZ = 0, 0, 0
local PSCENE = 0
local DIRTY = false
local LAST_FLUSH, LAST_LIVE, LAST_SIG = 0, 0, 0

local function log(api, msg)
  pcall(function()
    local f = io.open(DIR() .. "/exploremap.log", "a")
    if f then
      f:write(os.date("%Y-%m-%d %H:%M:%S ") .. msg .. "\r\n")
      f:close()
    end
  end)
end

local function load_config(api)
  local ok, raw = pcall(function()
    local f = io.open(F_CFG(),"r")
    if not f then
      return nil
    end
    local s = f:read("*a")
    f:close()
    return s
  end)
  if not ok or type(raw) ~= "string" then
    return
  end
  local v = raw:match("radius%s*=%s*(%d+)")
  if v and tonumber(v) > 0 then
    RADIUS = tonumber(v)
  end
  log(api, string.format("config init radius=%d (\230\142\162\233\146\136\233\154\143\229\138\168\232\166\134\231\155\150)", RADIUS))
end

local function load_explored(api)
  local ok, n = pcall(function()
    local f = io.open(F_EXP(),"r")
    if not f then
      return 0
    end
    local cnt = 0
    for line in f:lines() do
      local cx, cy = line:match("^(%-?%d+),(%-?%d+)$")
      if cx then
        local k = cx .. "," .. cy
        if not EXP[k] then
          EXP[k] = true
          cnt = cnt + 1
        end
      end
    end
    f:close()
    return cnt
  end)
  EXP_N = ok and n or 0
  log(api, "load explored: " .. tostring(ok and n or "ERR") .. " new, total " .. EXP_N)
end

local function flush_explored(api)
  local ok, err = pcall(function()
    local parts = {
      "CELL " .. CELL .. "\n"
    }
    for k in pairs(EXP) do
      parts[#parts + 1] = k .. "\n"
    end
    local f = assert(io.open(F_EXP(),"w"))
    f:write(table.concat(parts))
    f:close()
  end)
  if not ok then
    log(api, "flush explored ERR: " .. tostring(err))
  end
  return ok
end

local function write_live()
  pcall(function()
    local f = io.open(F_LIVE(),"w")
    if f then
      f:write(string.format("%d,%d,%d,%d,%d", PX, PY, PSCENE, EXP_N, RADIUS))
      f:close()
    end
  end)
end

local function player_abs_pos()
  local ok, x, y, z = pcall(function()
    local p = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
    if not p then
      return nil
    end
    local vo = p.viewObj or p
    local lp = vo.K2_GetActorLocation and vo:K2_GetActorLocation()
    if not lp then
      return nil
    end
    local SU = require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
    if not SU or not SU.ConvertRelativeToAbsolute then
      return nil
    end
    local ab = SU.ConvertRelativeToAbsolute(lp)
    if not ab then
      return nil
    end
    return math.floor(ab.X), math.floor(ab.Y), math.floor(ab.Z)
  end)
  if ok and nil ~= x then
    return x, y, z
  end
end

local PETS_EMPTY = false
local PETS_LAST
local NPCPB = {}
local PETDBG = false
local KNDBG = false
local KN_T, KN_B, KN_S = 0, 0, 0
local KN_F = {}
local KN_IDS = {}
local POSRC = {}

local function pet_bid(nb, sdb, cfg)
  local bid = nb and nb.base_conf_id or sdb and sdb.conf_id
  if bid then
    return bid
  end
  local ncid = nb and nb.npc_cfg_id or cfg and cfg.id
  if nil == ncid then
    return 0
  end
  if nil == NPCPB[ncid] then
    local pb = 0
    pcall(function()
      local ncfg = _G.DataConfigManager:GetNpcConf(ncid)
      if type(ncfg) == "table" and 1 == ncfg.traverse_data_type and "table" == type(ncfg.traverse_data_param) then
        pb = ncfg.traverse_data_param[1] or 0
      end
    end)
    NPCPB[ncid] = pb
  end
  return NPCPB[ncid]
end

local function keylist(t)
  local ks = {}
  local n = 0
  for k in pairs(t) do
    n = n + 1
    if n <= 40 then
      ks[#ks + 1] = tostring(k)
    end
  end
  return table.concat(ks, ",")
end

local function write_knights()
  pcall(function()
    local f = io.open(F_KN(),"w")
    if f then
      local fs = {}
      for fn, fc in pairs(KN_F) do
        fs[#fs + 1] = fn .. "=" .. tostring(fc)
      end
      table.sort(fs)
      f:write(string.format("%d,%d,%d|%s", KN_T, KN_B, KN_S, table.concat(fs, ",")))
      f:close()
    end
  end)
end

local HUNT_SEEN = {}
local KN_PREV_T
local KN_NEW = {}
local BATTLE_T0, LAST_BATTLE_END, LAST_BATTLE_DUR
local HUNT_HOOKED = false

local function jesc(s)
  s = tostring(s or "")
  return (s:gsub("[%z\001-\031\"\\]", function(c)
    if "\"" == c then
      return "\\\""
    end
    if "\\" == c then
      return "\\\\"
    end
    return string.format("\\u%04x", string.byte(c))
  end))
end

local function hunt_log(line)
  pcall(function()
    local f = io.open(F_HUNT(),"a")
    if f then
      f:write(line .. "\n")
      f:close()
    end
  end)
end

local STAR = {
  last_inc = 0,
  last_at = 0,
  listened = false
}

local function hunt_star_hook()
  local ok = pcall(function()
    if STAR.listened then
      return
    end
    local zs = _G.ZoneServer
    local cmd = _G.ProtoCMD and _G.ProtoCMD.ZoneSvrCmd
    if not (zs and cmd) or not cmd.ZONE_STAR_LIGHT_INFO_NOTIFY then
      return
    end
    STAR.listened = true
    zs:AddProtocolListener({}, cmd.ZONE_STAR_LIGHT_INFO_NOTIFY, function(_, rsp)
      local inc = tonumber(rsp and rsp.increment_star_light_num)
      if inc and inc > 0 then
        STAR.last_inc = inc
        STAR.last_at = os.time()
        local sl = rsp.star_light_info or {}
        STAR.progress = tonumber(sl.current_progress) or 0
        STAR.today = tonumber(sl.today_star_light_num) or 0
        STAR.eff = tonumber(sl.current_efficiency) or 0
      end
    end)
  end)
  return ok and STAR.listened
end

local function hunt_take_star()
  local now = os.time()
  if STAR.last_at > 0 and now - STAR.last_at <= 3 then
    return STAR.last_inc, STAR.progress or 0, STAR.today or 0, STAR.eff or 0
  end
  return nil, STAR.progress or 0, STAR.today or 0, STAR.eff or 0
end

local function hunt_cap(newPetData)
  if type(newPetData) ~= "table" then
    return
  end
  local t = os.time()
  local mt = tonumber(newPetData.mutation_type) or 0
  local bl = tonumber(newPetData.blood_id) or 0
  local k256 = mt % 256
  local tags = {}
  if 0 ~= k256 & 1 then
    tags[#tags + 1] = "sy"
  end
  if 24 == bl then
    tags[#tags + 1] = "fq"
  end
  if 23 == bl or 0 ~= k256 & 164 then
    tags[#tags + 1] = "np"
  end
  if 0 ~= k256 & 2 then
    tags[#tags + 1] = "ch"
  end
  if 0 ~= k256 & 8 then
    tags[#tags + 1] = "gl"
  end
  local inc, prog, todayStar, eff = hunt_take_star()
  local sv = inc or -1
  hunt_log(string.format("{\"t\":%d,\"e\":\"cap\",\"nm\":\"%s\",\"bid\":%d,\"mt\":%d,\"bl\":%d,\"k\":\"%s\",\"sv\":%d,\"prog\":%d,\"eff\":%d,\"tsl\":%d}", t, jesc(newPetData.name), tonumber(newPetData.base_conf_id) or 0, mt, bl, table.concat(tags, ","), sv, prog, eff, todayStar))
end

local function hunt_knight_in(kk)
  local t = os.time()
  HUNT_SEEN[kk] = {
    t_in = t,
    _seen = N,
    miss = 0
  }
  hunt_log(string.format("{\"t\":%d,\"e\":\"kn\",\"ev\":\"in\",\"key\":\"%s\"}", t, kk))
end

local function write_pets()
  if 0 == PX then
    if not PETS_EMPTY then
      PETS_EMPTY = true
      PETS_LAST = ""
      KN_T, KN_B, KN_S = 0, 0, 0
      KN_F = {}
      pcall(function()
        local f = io.open(F_PETS(),"w")
        if f then
          f:close()
        end
        local g = io.open(F_KN(),"w")
        if g then
          g:close()
        end
      end)
    end
    return
  end
  local kn_wasEmpty = PETS_EMPTY
  PETS_EMPTY = false
  pcall(function()
    local SU = require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
    if not SU or not SU.ConvertRelativeToAbsolute then
      return
    end
    local wild = _G.Enum and _G.Enum.THROWING_INTERACT_TYPE and _G.Enum.THROWING_INTERACT_TYPE.TIT_WILD_PET
    if not wild then
      return
    end
    local npcs = _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPCInIter)
    if type(npcs) ~= "table" then
      return
    end
    local tdtChess = _G.Enum and _G.Enum.Traverse_Data_Type and _G.Enum.Traverse_Data_Type.TDT_WIZARDCHESS
    local parts = {}
    local nAll, nHud, nWild, nNoview, nOwner, nNorect, nFmt = 0, 0, 0, 0, 0, 0, 0
    local first, firstErr
    KN_T, KN_B, KN_S = 0, 0, 0
    KN_F = {}
    for _, npc in pairs(npcs) do
      if type(npc) == "table" then
        nAll = nAll + 1
        pcall(function()
          if npc.isDestroy then
            return
          end
          local cfg = npc.config
          if cfg then
            local sd = npc.serverData
            local bi = sd and sd.npc_bonus_info
            -- [S6] 奇遇载体=活动道具NPC(名字含冰淇淋, 如 S6冰淇淋-莓果); 旧骑士判据(S5)保留兼容
            local is_enc = false
            if tdtChess and cfg.traverse_data_type == tdtChess then
              is_enc = true
            end
            if not is_enc and bi and bi.chess_emotion_id ~= nil then
              is_enc = true
            end
            if not is_enc then
              local encnm = sd and sd.base and sd.base.name
              if type(encnm) == "string" and nil ~= encnm:find("冰淇淋", 1, true) then
                is_enc = true
              end
            end
            if not is_enc then
              local nmg = sd and sd.base and sd.base.name
              if type(nmg) == "string" and nil ~= nmg:find("大奇遇", 1, true) and nil ~= nmg:find("门", 1, true) then
                KN_F["门"] = (KN_F["门"] or 0) + 1
              end
            end
            if is_enc then
              local ss = tonumber(sd and sd.misc_info and sd.misc_info.size_scale) or 0
              KN_T = KN_T + 1
              do
                local encnm2 = sd and sd.base and sd.base.name or ""
                local dash2 = tostring(encnm2):reverse():find("-", 1, true)
local fl = dash2 and tostring(encnm2):sub(#tostring(encnm2) - dash2 + 2) or "?"
                KN_F[fl] = (KN_F[fl] or 0) + 1
              end
              pcall(function()
                local vo = npc.viewObj
                local lp = vo and type(vo) ~= "boolean" and vo.K2_GetActorLocation and vo:K2_GetActorLocation() or npc.landPos
                local ab = lp and tonumber(lp.X) and SU.ConvertRelativeToAbsolute(lp)
                if ab and tonumber(ab.X) then
                  local kk = math.floor(ab.X / 100 + 0.5) .. "," .. math.floor(ab.Y / 100 + 0.5)
                  local st = HUNT_SEEN[kk]
                  if st then
                    st._seen = N
                    st.miss = 0
                  else
                    local dx = ab.X - PX
                    local dy = ab.Y - PY
                    if dx * dx + dy * dy <= 2500000000 then
                      KN_NEW[#KN_NEW + 1] = kk
                    end
                  end
                end
              end)
              if ss >= 200 then
                KN_B = KN_B + 1
              else
                KN_S = KN_S + 1
              end
              if nAll < 4000 then
                local emtxt = ""
                pcall(function()
                  local dcm = _G.DataConfigManager
                  local emc = dcm and dcm.GetSeasonEmotionConf and dcm:GetSeasonEmotionConf(tonumber(bi.chess_emotion_id) or 0, true)
                  emtxt = emc and tostring(emc.option_button_text or "") or ""
                end)
                local key = tostring(ss) .. "|" .. tostring(sd and sd.base and sd.base.lv or "?") .. "|" .. tostring(sd and sd.base and sd.base.name or "?") .. "|" .. tostring(bi and bi.chess_emotion_id or "?") .. "|" .. emtxt
                KN_IDS[key] = true
              end
            end
          end
        end)
        pcall(function()
          if npc.isDestroy or not npc.PetHUDComponent then
            return nil
          end
          local cfg = npc.config
          if not cfg or cfg.throwing_interact_type ~= wild then
            return nil
          end
          nHud = nHud + 1
          nWild = nWild + 1
          if nil == first then
            first = npc
          end
          local vo = npc.viewObj
          local hud = npc.PetHUDComponent
          local sd = npc.serverData or type(hud) == "table" and hud.serverData or nil
          local nb = sd and sd.npc_base or nil
          local sdb = sd and sd.base or {}
          local lp, posrc = nil, ""
          if vo and type(vo) ~= "boolean" and vo.K2_GetActorLocation then
            lp = vo:K2_GetActorLocation()
            posrc = "vo"
          end
          if not lp or not tonumber(lp.X) then
            local c = npc.landPos
            if c and tonumber(c.X) then
              lp = c
              posrc = "land"
            end
          end
          if not lp or not tonumber(lp.X) then
            nNoview = nNoview + 1
            return nil
          end
          POSRC[posrc] = (POSRC[posrc] or 0) + 1
          if type(sdb.owner_id) == "number" and 0 ~= sdb.owner_id then
            nOwner = nOwner + 1
          end
          local ab = SU.ConvertRelativeToAbsolute(lp)
          local ax = ab and tonumber(ab.X) or nil
          local ay = ab and tonumber(ab.Y) or nil
          if not (ax and ay) or ax < RECT[1] or ax > RECT[3] or ay < RECT[2] or ay > RECT[4] then
            nNorect = nNorect + 1
            return nil
          end
          local s = string.format("%d,%d,%d,%d,%d,%d,%d,%d,%s", math.floor(ax), math.floor(ay), pet_bid(nb, sdb, cfg) or 0, tonumber(sdb.lv or nb and nb.lv) or 0, tonumber(nb and nb.mutation_type) or 0, tonumber(nb and nb.voice) or 0, tonumber(nb and nb.weight) or 0, tonumber(nb and nb.height) or 0, tostring(sdb.name or nb and nb.name or ""))
          if #parts < 300 then
            parts[#parts + 1] = s
          end
          return s
        end)
        if nil == firstErr then
          local ok2, e2 = pcall(function()
            local vo = npc.viewObj
            local lp = vo and vo.K2_GetActorLocation and vo:K2_GetActorLocation()
            local ab = lp and SU.ConvertRelativeToAbsolute(lp)
            return tostring(ab and ab.X)
          end)
          if not ok2 then
            firstErr = tostring(e2)
          end
        end
      end
    end
    local nFmtMiss = nWild - #parts - nNoview - nNorect
    local knGate = not kn_wasEmpty and nil ~= KN_PREV_T and KN_T > KN_PREV_T
    for _, kk in ipairs(KN_NEW) do
      if knGate then
        hunt_knight_in(kk)
      else
        HUNT_SEEN[kk] = {
          t_in = os.time(),
          _seen = N,
          miss = 0
        }
      end
    end
    KN_NEW = {}
    KN_PREV_T = KN_T
    for kk, st in pairs(HUNT_SEEN) do
      if st._seen ~= N then
        st.miss = st.miss + 1
        if st.miss >= 3 then
          local now = os.time()
          local dur, src = now - st.t_in, "exist"
          if LAST_BATTLE_END and LAST_BATTLE_DUR and now - LAST_BATTLE_END <= 90 then
            dur = LAST_BATTLE_DUR
            src = "fight"
          end
          hunt_log(string.format("{\"t\":%d,\"e\":\"kn\",\"ev\":\"out\",\"key\":\"%s\",\"dur\":%d,\"src\":\"%s\",\"x\":%d}", now, kk, dur, src, now - st.t_in))
          HUNT_SEEN[kk] = nil
        end
      end
    end
    write_knights()
    if KN_T > 0 and not KNDBG then
      KNDBG = true
      pcall(function()
        local ks = {}
        for key in pairs(KN_IDS) do
          ks[#ks + 1] = key
        end
        table.sort(ks)
        log(nil, "KNDBG \233\170\145\229\163\171 " .. KN_T .. "\229\143\170(\229\164\167" .. KN_B .. "/\229\176\143" .. KN_S .. ") distinct[size|lv|\229\144\141|emotion]=[" .. table.concat(ks, "; ") .. "] tdt=" .. tostring(tdtChess))
      end)
    end
    if 0 == #parts and not PETDBG then
      PETDBG = true
      pcall(function()
        log(nil, string.format("PETDBG \233\155\182\232\144\189\231\155\152: nAll=%d nHud=%d nWild=%d nNoview=%d nOwner=%d nNorect=%d nFmtMiss=%d \229\157\144\230\160\135\230\186\144[vo=%s land=%s] firstErr=%s", nAll, nHud, nWild, nNoview, nOwner, nNorect, nFmtMiss, tostring(POSRC.vo or 0), tostring(POSRC.land or 0), tostring(firstErr)))
        local d = first or next(npcs)
        if type(d) == "table" then
          log(nil, "PETDBG npc.keys=[" .. keylist(d) .. "]")
          if "table" == type(d.config) then
            log(nil, "PETDBG config.keys=[" .. keylist(d.config) .. "]")
          end
          local sd = d.serverData or "table" == type(d.PetHUDComponent) and d.PetHUDComponent.serverData or nil
          if type(sd) == "table" then
            log(nil, "PETDBG sd.keys=[" .. keylist(sd) .. "]")
            if "table" == type(sd.base) then
              log(nil, "PETDBG sd.base.keys=[" .. keylist(sd.base) .. "] owner_id=" .. tostring(sd.base.owner_id) .. "(" .. type(sd.base.owner_id) .. ")")
            end
            if "table" == type(sd.npc_base) then
              log(nil, "PETDBG sd.npc_base.keys=[" .. keylist(sd.npc_base) .. "]")
            end
          end
        end
      end)
    end
    local body = table.concat(parts, "\n")
    if body ~= PETS_LAST then
      PETS_LAST = body
      local f = io.open(F_PETS(),"w")
      if f then
        f:write(body)
        if #parts > 0 then
          f:write("\n")
        end
        f:close()
      end
    end
  end)
end

local function chat_clean(s)
  s = tostring(s or "")
  s = s:gsub("[\t\r\n]", " ")
  if #s > 160 then
    s = s:sub(1, 160)
  end
  return s
end

local PEOPLE_EMPTY = false
local PEOPLE_LAST

local function write_people()
  if 0 == PX then
    if not PEOPLE_EMPTY then
      PEOPLE_EMPTY = true
      PEOPLE_LAST = ""
      pcall(function()
        local f = io.open(F_PEOPLE(),"w")
        if f then
          f:close()
        end
      end)
    end
    return
  end
  PEOPLE_EMPTY = false
  pcall(function()
    local mm = _G.NRCModuleManager
    local cmd = _G.PlayerModuleCmd
    if not (mm and cmd) or not cmd.GET_ALL_PLAYER then
      return
    end
    local players = mm:DoCmd(cmd.GET_ALL_PLAYER)
    if type(players) ~= "table" then
      return
    end
    local fmd = _G.DataModelMgr and _G.DataModelMgr.FriendModuleData
    local my_uin
    pcall(function()
      local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
      my_uin = pdm and pdm.GetPlayerUin and pdm:GetPlayerUin()
    end)
    local SU = require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
    local parts = {}
    for _, p in pairs(players) do
      if #parts >= 100 then
        break
      end
      if type(p) == "table" and not p.isDestroy and not p.isLocal then
        local uin = p.GetLogicId and p:GetLogicId()
        if uin and 0 ~= tonumber(uin) and uin ~= my_uin then
          local X, Y = 0, 0
          local okc, ab = pcall(function()
            local vo = p.viewObj or p
            local lp = vo.K2_GetActorLocation and vo:K2_GetActorLocation()
            if not (lp and SU) or not SU.ConvertRelativeToAbsolute then
              return nil
            end
            return SU.ConvertRelativeToAbsolute(lp)
          end)
          if okc and ab then
            X = tonumber(ab.X) or 0
            Y = tonumber(ab.Y) or 0
          end
          if X >= RECT[1] and X <= RECT[3] and Y >= RECT[2] and Y <= RECT[4] then
            local sdb = "table" == type(p.serverData) and p.serverData.base or {}
            local fr = false
            if fmd and fmd.GetFriendByUin then
              fr = fmd:GetFriendByUin(uin) ~= nil
            end
            parts[#parts + 1] = tostring(uin) .. "\t" .. chat_clean(sdb.name) .. "\t" .. (fr and 1 or 0) .. "\t" .. math.floor(X) .. "\t" .. math.floor(Y)
          end
        end
      end
    end
    local body = table.concat(parts, "\n")
    if body ~= PEOPLE_LAST then
      PEOPLE_LAST = body
      local f = io.open(F_PEOPLE(),"w")
      if f then
        f:write(body)
        f:close()
      end
    end
  end)
end

local ME_LAST

local function write_me()
  pcall(function()
    local p = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
    if not p or not p.serverData then
      return
    end
    local pdm = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
    local uin = pdm and pdm.GetPlayerUin and pdm:GetPlayerUin()
    if not uin or 0 == tonumber(uin) then
      return
    end
    local sdb = p.serverData.base or {}
    local team = 0
    local holding = false
    pcall(function()
      local sc = p.statusComponent
      local PE = _G.ProtoEnum
      local wpst = PE and PE.WorldPlayerStatusType
      if sc and sc.HasStatus and wpst then
        holding = sc:HasStatus(wpst.WPST_HAND_IN_HAND) or sc:HasStatus(wpst.WPST_HAND_IN_HAND_2P)
        if holding and sc.GetTogetherPlayerUin then
          team = sc:GetTogetherPlayerUin() or 0
        end
      end
    end)
    if 0 == team and 0 ~= PX then
      pcall(function()
        local mm = _G.NRCModuleManager
        local cmd = _G.PlayerModuleCmd
        local fmd = _G.DataModelMgr and _G.DataModelMgr.FriendModuleData
        if not (mm and cmd) or not cmd.GET_ALL_PLAYER then
          return
        end
        local other = 0
        pcall(function()
          local sc = p.statusComponent
          if sc and sc.GetTogetherPlayerUin then
            other = tonumber(sc:GetTogetherPlayerUin()) or 0
          end
        end)
        local players = mm:DoCmd(cmd.GET_ALL_PLAYER)
        if type(players) ~= "table" then
          return
        end
        local meuin = tonumber(uin) or 0
        for _, q in pairs(players) do
          if type(q) == "table" and not q.isDestroy and not q.isLocal then
            local qu = q.GetLogicId and tonumber(q:GetLogicId())
            if qu and 0 ~= qu and qu ~= meuin then
              if 0 ~= other and qu == other then
                team = other
                break
              end
              if 0 == team and fmd and fmd.GetFriendByUin and fmd:GetFriendByUin(qu) then
                team = qu
              end
            end
          end
        end
      end)
    end
    local owner = 0
    pcall(function()
      local ci = pdm and pdm.playerInfo and pdm.playerInfo.common_info
      owner = tonumber(ci and ci.online_visit_owner) or 0
    end)
    if 0 == PX then
      team, holding, owner = 0, false, 0
    end
    local body = chat_clean(sdb.name) .. "\t" .. tostring(uin) .. "\t" .. tostring(team) .. "\t" .. (holding and 1 or 0) .. "\t" .. tostring(owner)
    if body ~= ME_LAST then
      ME_LAST = body
      local f = io.open(F_ME(),"w")
      if f then
        f:write(body)
        f:close()
      end
    end
  end)
end

local DICE_CNT = {}
local DICE_SEEN = {}
local DICE_NPC_N = 0
local DICE_DIRTY = false

local function dice_name(fi)
  local cid = fi and tonumber(fi.dice_buff_cfg_id)
  if not cid or 0 == cid then
    return nil
  end
  local ok, nm = pcall(function()
    local dcm = _G.DataConfigManager
    local rc = dcm and dcm.GetSeasonBonusDicebuffConf and dcm:GetSeasonBonusDicebuffConf(cid, true)
    return rc and rc.buff_name
  end)
  if ok and type(nm) == "string" and "" ~= nm then
    return nm
  end
  return "cfg" .. tostring(cid)
end

local function scan_dice()
  pcall(function()
    local mm = _G.NRCModuleManager
    local list = mm and _G.NPCModuleCmd and mm:DoCmd(_G.NPCModuleCmd.GetAllNPC)
    if type(list) ~= "table" then
      return
    end
    for _, npc in pairs(list) do
      local aid, sel
      pcall(function()
        local sd = npc.serverData
        local di = sd and sd.npc_bonus_info and sd.npc_bonus_info.npc_dice_info
        aid = sd and sd.base and sd.base.actor_id or tostring(npc)
        sel = di and di.selected_face_info
      end)
      if sel then
        local nm = dice_name(sel)
        if nm then
          local seen = DICE_SEEN[aid]
          if not seen then
            seen = {}
            DICE_SEEN[aid] = seen
            DICE_NPC_N = DICE_NPC_N + 1
          end
          if seen.sel ~= nm then
            DICE_CNT[nm] = (DICE_CNT[nm] or 0) + 1
            seen.sel = nm
            DICE_DIRTY = true
          end
        end
      end
    end
    local nn = 0
    for _ in pairs(DICE_SEEN) do
      nn = nn + 1
    end
    if nn > 400 then
      DICE_SEEN = {}
    end
  end)
end

local function write_dice()
  pcall(function()
    local f = io.open(F_DICE(),"w")
    if not f then
      return
    end
    f:write("npcs=" .. DICE_NPC_N .. "\r\n")
    local arr = {}
    for nm, c in pairs(DICE_CNT) do
      arr[#arr + 1] = {nm, c}
    end
    table.sort(arr, function(a, b)
      if a[2] ~= b[2] then
        return a[2] > b[2]
      end
      return a[1] < b[1]
    end)
    for _, e in ipairs(arr) do
      f:write(e[1] .. "=" .. e[2] .. "\r\n")
    end
    f:close()
  end)
end

local function load_dice()
  pcall(function()
    local f = io.open(F_DICE(),"r")
    if not f then
      return
    end
    local first = true
    for line in f:lines() do
      line = line:gsub("\r", ""):gsub("\n", "")
      if "" ~= line then
        if first then
          first = false
          local n = tonumber(line:match("^npcs=(%-?%d+)$"))
          if n then
            DICE_NPC_N = n
          end
        else
          local nm, c = line:match("^(.-)=(%-?%d+)$")
          if nm and c then
            local num = tonumber(c)
            if num and num > 0 then
              DICE_CNT[nm] = num
            end
          end
        end
      end
    end
    f:close()
  end)
end

local function get_scene()
  local ok, v = pcall(function()
    local SU = require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
    return SU and SU.GetSceneResId and SU.GetSceneResId() or 0
  end)
  if ok and type(v) == "number" then
    return v
  end
  return 0
end

local SATURATED = false
local PROBE_N = 0

local function trace_hit(world, dx, dy, top, bot)
  local ok, hit, res = pcall(function()
    local s = UE4.FVector()
    s.x = PX + dx
    s.y = PY + dy
    s.z = top
    local e = UE4.FVector()
    e.x = s.x
    e.y = s.y
    e.z = bot
    return UE4.UKismetSystemLibrary.Abs_LineTraceSingle(world, s, e, UE.ETraceTypeQuery.Visibility, false, nil, 0, nil, true)
  end)
  return ok and (true == res or nil == res and nil ~= hit)
end

local function npc_evidence_radius()
  local ok, r = pcall(function()
    local npcs = _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
    if type(npcs) ~= "table" then
      return nil
    end
    local SU = require("NewRoco.Modules.Core.Scene.Common.SceneUtils")
    if not SU or not SU.ConvertRelativeToAbsolute then
      return nil
    end
    local ds = {}
    for _, npc in pairs(npcs) do
      if npc and not npc.isDestroy and npc.viewObj and npc.viewObj.K2_GetActorLocation then
        local lp = npc.viewObj:K2_GetActorLocation()
        local ab = lp and SU.ConvertRelativeToAbsolute(lp)
        if ab then
          local dx, dy = ab.X - PX, ab.Y - PY
          local d2 = dx * dx + dy * dy
          if d2 <= 25600000000 then
            ds[#ds + 1] = math.sqrt(d2)
          end
        end
      end
    end
    if #ds < 6 then
      return nil
    end
    table.sort(ds)
    return ds[math.max(1, math.floor(#ds * 0.9))]
  end)
  return ok and r or nil
end

local function probe_radius(api)
  local world = _G.UE4Helper and _G.UE4Helper.GetCurrentWorld and _G.UE4Helper.GetCurrentWorld()
  if not world or 0 == PX then
    return nil
  end
  local top, bot = PZ + 50000, PZ - 50000
  local best
  for _, d in ipairs({
    4000,
    8000,
    12000,
    16000,
    20000,
    24000,
    30000
  }) do
    local hits = 0
    for a = 0, 7 do
      local rad = a * math.pi / 4
      if trace_hit(world, math.cos(rad) * d, math.sin(rad) * d, top, bot) then
        hits = hits + 1
      end
    end
    if hits >= 4 then
      best = d
    end
  end
  if best and best >= 24000 then
    local ch = 0
    for a = 0, 3 do
      local rad = a * math.pi / 2 + math.pi / 4
      if trace_hit(world, math.cos(rad) * 60000, math.sin(rad) * 60000, top, bot) then
        ch = ch + 1
      end
    end
    if ch >= 3 and not SATURATED then
      SATURATED = true
      log(api, "probe: 600m\229\147\168\229\133\181\231\142\175\228\187\141\229\145\189\228\184\173->\229\156\176\229\189\162\231\162\176\230\146\158\229\184\184\233\169\187, \232\189\172NPC\229\136\134\229\184\131\232\175\129\230\141\174\230\168\161\229\188\143")
    end
  end
  local target = not SATURATED and best or npc_evidence_radius()
  if target then
    RADIUS = math.floor(math.min(30000, math.max(2000, RADIUS * 0.5 + target * 0.5)))
  end
  PROBE_N = PROBE_N + 1
  if PROBE_N <= 5 or 0 == PROBE_N % 30 then
    log(api, string.format("probe: best=%s npc=%s sat=%s radius=%d", tostring(best), tostring(target), tostring(SATURATED), RADIUS))
  end
end

local function mark_cells()
  local cx0 = math.floor((PX - BASE_X) / CELL)
  local cy0 = math.floor((PY - BASE_Y) / CELL)
  local win = math.ceil(RADIUS / CELL)
  local r2 = RADIUS * RADIUS
  local mid = CELL / 2
  for dx = -win, win do
    for dy = -win, win do
      local ccx, ccy = cx0 + dx, cy0 + dy
      local mx = BASE_X + ccx * CELL + mid - PX
      local my = BASE_Y + ccy * CELL + mid - PY
      if r2 >= mx * mx + my * my then
        local k = ccx .. "," .. ccy
        if not EXP[k] then
          EXP[k] = true
          EXP_N = EXP_N + 1
          DIRTY = true
        end
      end
    end
  end
end

local function check_reset(api)
  local ok, body = pcall(function()
    local f = io.open(F_SIG(),"r")
    if not f then
      return nil
    end
    local s = f:read("*a") or ""
    f:close()
    return s
  end)
  if not ok or not body then
    return
  end
  if body:find("done", 1, true) then
    return
  end
  local w = 0
  for k in pairs(EXP) do
    EXP[k] = nil
    w = w + 1
  end
  EXP_N = 0
  DIRTY = true
  DICE_CNT = {}
  DICE_SEEN = {}
  DICE_NPC_N = 0
  DICE_DIRTY = true
  pcall(function()
    if os.remove then
      os.remove(F_SIG())
    else
      local f = io.open(F_SIG(),"w")
      if f then
        f:write("done")
        f:close()
      end
    end
  end)
  log(api, "reset consumed (cleared " .. w .. " cells)")
  api.beacon("ExploreMap: \230\142\162\231\180\162\232\191\155\229\186\166\229\183\178\233\135\141\231\189\174", false)
  pcall(api.show_tip, "\230\142\162\231\180\162\229\156\176\229\155\190: \230\142\162\231\180\162\232\191\155\229\186\166\229\183\178\233\135\141\231\189\174")
end

local function hunt_hook_install()
  local ok = pcall(function()
    local PDM = require("Data.Global.PlayerDataModel")
    if type(PDM) == "table" and type(PDM.AddPetData) == "function" and not PDM.__em_hunt then
      PDM.__em_hunt = true
      local orig = PDM.AddPetData
      
      function PDM:AddPetData(newPetData, ...)
        pcall(hunt_cap, newPetData)
        return orig(self, newPetData, ...)
      end
      
      HUNT_HOOKED = true
    end
  end)
  return ok and HUNT_HOOKED
end

function M.init(api)
  pcall(load_config, api)
  pcall(load_explored, api)
  pcall(load_dice)
  pcall(hunt_hook_install)
  pcall(hunt_star_hook)
  log(api, "hunt hook: " .. tostring(HUNT_HOOKED) .. " star: " .. tostring(STAR.listened))
  api.ext.ticks[#api.ext.ticks + 1] = function()
    N = N + 1
    if 0 == N % 6 then
      local x, y, z = player_abs_pos()
      if x and x >= RECT[1] and x <= RECT[3] and y >= RECT[2] and y <= RECT[4] then
        PX, PY, PZ = x, y, z or 0
        mark_cells()
      else
        PX, PY, PZ = 0, 0, 0
        if x then
          PSCENE = get_scene()
        end
      end
      write_live()
      if 0 == PX then
        if not BATTLE_T0 then
          BATTLE_T0 = os.time()
        end
      elseif BATTLE_T0 then
        LAST_BATTLE_DUR = os.time() - BATTLE_T0
        LAST_BATTLE_END = os.time()
        BATTLE_T0 = nil
      end
    end
    if 0 == N % 15 then
      write_pets()
      pcall(write_people)
      pcall(write_me)
      if not HUNT_HOOKED and hunt_hook_install() then
        log(api, "hunt hook: true (retry N=" .. N .. ")")
      end
      if not STAR.listened and hunt_star_hook() then
        log(api, "star hook: true (retry N=" .. N .. ")")
      end
    end
    if 0 == N % 30 and 0 ~= PX then
      PSCENE = get_scene()
    end
    if 0 == N % 60 then
      if 0 ~= PX then
        pcall(probe_radius, api)
      end
      pcall(scan_dice)
      if DICE_DIRTY then
        DICE_DIRTY = false
        write_dice()
      end
    end
    if DIRTY and N - LAST_FLUSH >= 120 then
      LAST_FLUSH = N
      if flush_explored(api) then
        DIRTY = false
      end
    end
    if N - LAST_SIG >= 60 then
      LAST_SIG = N
      pcall(check_reset, api)
    end
  end
  log(api, "init: radius=" .. RADIUS .. "(auto-probe\233\154\143\229\138\168) cells=" .. EXP_N)
  api.beacon("ExploreMap on: radius=\233\154\143\229\138\168\229\174\158\230\181\139 cells=" .. EXP_N, false)
  return true
end

return M
