-- [恢复说明] 本文件由 bank/采集mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}
local HAS_ENV = type(os) == "table" and type(os.getenv) == "function"
local RECT = {
  286000,
  388000,
  734000,
  836000
}
local DIR = (HAS_ENV and os.getenv("USERPROFILE") or "C:/Users/WindH") .. "/Desktop/rocomods/gather"
local F_OUT = DIR .. "/gather.txt"
local N = 0
local PX, PY = 0, 0
local LAST_N = -1
local beacon, show_tip

local function log(msg)
  pcall(function()
    local f = io.open(DIR .. "/gather.log", "a")
    if f then
      f:write(os.date("%Y-%m-%d %H:%M:%S ") .. msg .. "\r\n")
      f:close()
    end
  end)
end

local function player_abs_pos()
  local ok, x, y = pcall(function()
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
    return math.floor(ab.X), math.floor(ab.Y)
  end)
  if ok and nil ~= x then
    return x, y
  end
end

local function server_now()
  local ok, t = pcall(function()
    return _G.ZoneServer and _G.ZoneServer.GetServerTime and math.floor(_G.ZoneServer:GetServerTime() / 1000) or 0
  end)
  return ok and t or 0
end

local MC_OK, MC_NO = {}, {}

local function is_gather_model(nd)
  local cfg = nd.npcCfg
  local mc = cfg and cfg.model_conf
  if not mc or mc <= 0 then
    return false
  end
  if MC_OK[mc] then
    return true
  end
  if MC_NO[mc] then
    return false
  end
  local ok, yes = pcall(function()
    local mo = nd.moduleCfg
    if not mo or not mo.path then
      mo = _G.DataConfigManager:GetModelConf(mc)
    end
    local p = mo and mo.path or ""
    return p:find("NPC/Ore/", 1, true) ~= nil or nil ~= p:find("NPC/Vegetation", 1, true) or nil ~= p:find("NPC/Plant/", 1, true)
  end)
  if ok and yes then
    MC_OK[mc] = true
    return true
  end
  MC_NO[mc] = true
  return false
end

local function scan_nodes()
  local ok, rows = pcall(function()
    local bm = _G.NRCModuleManager:GetModule("BigMapModule")
    local data = bm and bm.data
    local all = data and data.npcDatas
    if type(all) ~= "table" then
      return nil
    end
    local now = server_now()
    local out = {}
    for _s, pieces in pairs(all) do
      if type(pieces) == "table" then
        for _p, entries in pairs(pieces) do
          if type(entries) == "table" then
            for _e, logics in pairs(entries) do
              if type(logics) == "table" then
                for _l, nd in pairs(logics) do
                  if type(nd) == "table" and is_gather_model(nd) and (nd.npc_refresh_id or 0) > 0 then
                    local pos = nd.npc_pos or {}
                    local x, y = pos.x or 0, pos.y or 0
                    if 0 ~= x or 0 ~= y then
                      local rt = -1
                      local nrt = nd.next_npc_refresh_time
                      if nrt and nrt > 0 then
                        rt = nrt - now
                        if rt < 0 then
                          rt = 0
                        end
                      end
                      out[#out + 1] = table.concat({
                        tostring(nd.world_map_cfg_id or 0),
                        tostring(math.floor(x)),
                        tostring(math.floor(y)),
                        tostring(nd.npcCfg.model_conf),
                        tostring(rt)
                      }, ",")
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
    return out
  end)
  return ok and rows or nil
end

local function write_rows(rows)
  pcall(function()
    local head = string.format("GATHER v1 %d %d\n", os.time(), #rows)
    local f = assert(io.open(F_OUT, "w"))
    f:write(head)
    if #rows > 0 then
      f:write(table.concat(rows, "\n"))
      f:write("\n")
    end
    f:close()
  end)
end

local MC_STR = "15075,15076,15077,15078,15079,15103,15104,15105,15106,15107,15108,15109,15110,15111,15112,15113,15114,15115,15116,15117,15118,15169,15170,15171,15172,15173,15174,15175,15176,15177,15178,15179,15180,15181,15182,15183,15184,15185,15186,15187,15188,15189,15190,15191,15192,15193,15194,15195,15196,15197,15198,15257,20008,20009,20010,20011,20012,20013,20014,20015,20016,20017,20018,20019,20020,20021,20044,20045,20046,20047,20048,20049,20050,20051,20052,20053,20054,20061,20062,20063,20064,20065,20066,20072,20073,20074,20075,20076,20077,20078,20079,20080,20081,20082,20083,20084,20085,6000027,6000028,6000029,6000030,6000031,6000032,6000033,6000034,6000035,6000036,6000037,6000038,6000039,6000040,6000041,6000042,6000043,6000044,6000045,6000046,6000047,6000048,6000049,6000050,6150002,6150003,6150004,6150005,6150006,6150007,6150008,6150009,6150010,6150011,6150012,6150013,6150014,6150015,6150016,6150017,6150018,6150019,6150020,6150021,6150022,6150023,6150024,6150025,6150026,6150027,6150028,6150029,6150030,6150031,6150032,6150033,6150034,6150035,6150036,6150037,6150038,6150039,6150040,6150041,6150042,6150043,6150044,6150045,6150046,6150047,6150048,6150049"
local F_LIVE = DIR .. "/live.txt"
local F_COL = DIR .. "/collected.txt"
local MC_SET = {}
for s in MC_STR:gmatch("%d+") do
  MC_SET[tonumber(s)] = true
end

local function npc_abs_pos(npc)
  local ok, x, y = pcall(function()
    local vo = npc.viewObj or npc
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
    return math.floor(ab.X), math.floor(ab.Y)
  end)
  if ok and nil ~= x then
    return x, y
  end
end

local function scan_live()
  local ok, rows = pcall(function()
    local npcs = _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
    if type(npcs) ~= "table" then
      return nil
    end
    local out = {}
    for _, npc in pairs(npcs) do
      if type(npc) == "table" and not npc.isDestroy and npc.viewObj then
        local mc = npc.config and npc.config.model_conf
        if mc and MC_SET[mc] then
          local cid
          pcall(function()
            local sd = npc.serverData
            cid = sd and sd.npc_base and sd.npc_base.npc_content_cfg_id
          end)
          if cid and cid > 0 then
            local x, y = npc_abs_pos(npc)
            if x then
              out[#out + 1] = {
                cid,
                x,
                y
              }
            end
          end
        end
      end
    end
    table.sort(out, function(a, b)
      return a[1] < b[1]
    end)
    return out
  end)
  return ok and rows or nil
end

local function write_live(rows)
  pcall(function()
    local f = assert(io.open(F_LIVE, "w"))
    f:write(string.format("GLIVE v1 %d %d\n", os.time(), #rows))
    for _, r in ipairs(rows) do
      f:write(r[1] .. "," .. r[2] .. "," .. r[3] .. "\n")
    end
    f:close()
  end)
end

local function cur_day()
  local t = server_now() > 0 and server_now() or os.time()
  return math.floor(t / 86400)
end

local function load_collected()
  local day = cur_day()
  local t = {}
  pcall(function()
    local f = io.open(F_COL, "r")
    if not f then
      return
    end
    local head = f:read("*l") or ""
    if head:find("GCOL", 1, true) then
      for ln in f:lines() do
        local cid, d = ln:match("^(%d+),(%d+)")
        if cid and tonumber(d) == day then
          t[tonumber(cid)] = true
        end
      end
    end
    f:close()
  end)
  return t
end

local function write_collected()
  pcall(function()
    local day = cur_day()
    local rows = {}
    for cid in pairs(COL) do
      rows[#rows + 1] = tostring(cid) .. "," .. tostring(day)
    end
    local f = assert(io.open(F_COL, "w"))
    f:write(string.format("GCOL v1 %d %d\n", os.time(), #rows))
    if #rows > 0 then
      f:write(table.concat(rows, "\n"))
      f:write("\n")
    end
    f:close()
  end)
end

local function probe(all)
  pcall(function()
    local n_nd, n_rid, n_mc = 0, 0, 0
    local n_mpath, n_more, n_gmok, n_gore, n_name = 0, 0, 0, 0, 0
    local details, gm_paths = {}, {}
    for _s, pieces in pairs(all) do
      if type(pieces) == "table" then
        for _p, entries in pairs(pieces) do
          if type(entries) == "table" then
            for _e, logics in pairs(entries) do
              if type(logics) == "table" then
                for _l, nd in pairs(logics) do
                  if type(nd) == "table" then
                    n_nd = n_nd + 1
                    if (nd.npc_refresh_id or 0) > 0 then
                      n_rid = n_rid + 1
                    end
                    local cfg = nd.npcCfg
                    local mc = cfg and cfg.model_conf
                    if mc and mc > 0 then
                      n_mc = n_mc + 1
                    end
                    local mo = nd.moduleCfg
                    local mp = mo and mo.path
                    if mp then
                      n_mpath = n_mpath + 1
                      if mp:find("NPC/Ore/", 1, true) or mp:find("NPC/Vegetation", 1, true) or mp:find("NPC/Plant/", 1, true) then
                        n_more = n_more + 1
                      end
                    end
                    local nm = ""
                    pcall(function()
                      local sd = nd.serverData
                      nm = tostring(sd.base and sd.base.name or sd.npc_base and sd.npc_base.name or "")
                    end)
                    if nm:find("\231\159\191", 1, true) or nm:find("\232\138\177", 1, true) or nm:find("\232\141\137", 1, true) or nm:find("\230\156\168", 1, true) or nm:find("\230\158\156", 1, true) then
                      n_name = n_name + 1
                      if #details < 6 then
                        local gmp = "?"
                        pcall(function()
                          local m2 = _G.DataConfigManager and _G.DataConfigManager.GetModelConf and _G.DataConfigManager:GetModelConf(mc or 0)
                          gmp = m2 and tostring(m2.path or "\230\151\160path") or "GetModelConf=nil"
                        end)
                        details[#details + 1] = "nm=" .. nm .. " mc=" .. tostring(mc) .. " modpath=" .. (mp and tostring(mp) or "\230\151\160") .. " gmc=" .. gmp
                      end
                    end
                    if mc and mc > 0 then
                      pcall(function()
                        local m3 = _G.DataConfigManager and _G.DataConfigManager.GetModelConf and _G.DataConfigManager:GetModelConf(mc)
                        if m3 then
                          n_gmok = n_gmok + 1
                          local p3 = m3.path
                          if p3 then
                            if p3:find("NPC/Ore/", 1, true) or p3:find("NPC/Vegetation", 1, true) or p3:find("NPC/Plant/", 1, true) then
                              n_gore = n_gore + 1
                            end
                            if #gm_paths < 4 then
                              gm_paths[#gm_paths + 1] = tostring(p3)
                            end
                          end
                        end
                      end)
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
    log(string.format("probe2: nd=%d rid>0=%d mc=%d modpath=%d mod\231\159\191\232\138\177=%d \229\144\141\229\173\151\231\159\191\232\138\177\232\141\137\230\156\168\230\158\156=%d" .. " GetModelOK=%d Get\231\159\191\232\138\177=%d", n_nd, n_rid, n_mc, n_mpath, n_more, n_name, n_gmok, n_gore))
    for i, d in ipairs(details) do
      log("probe2 \232\175\166\230\131\133" .. i .. ": " .. d)
    end
    if #gm_paths > 0 then
      log("probe2 GetModelConf.path\230\160\183\230\156\172=" .. table.concat(gm_paths, "|"))
    end
    pcall(function()
      local bm = _G.NRCModuleManager:GetModule("BigMapModule")
      local rd = bm and bm.data and bm.data.npcRefreshContentDatas
      local cnt = 0
      local s1 = "?"
      if type(rd) == "table" then
        for k, v in pairs(rd) do
          cnt = cnt + 1
          if 1 == cnt and type(v) == "table" then
            local fk = {}
            for fk2, fv in pairs(v) do
              fk[#fk + 1] = tostring(fk2) .. "=" .. tostring(fv)
              if #fk >= 10 then
                break
              end
            end
            s1 = tostring(k) .. ": " .. table.concat(fk, " ")
          end
        end
      end
      log("probe2 npcRefreshContent \232\161\140\230\149\176=" .. cnt .. " \233\166\150\232\161\140=" .. s1)
    end)
  end)
end

function M.init(api)
  beacon, show_tip = api.beacon, api.show_tip
  pcall(function()
    local f = io.open(DIR .. "/.keep", "a")
    if f then
      f:close()
    end
  end)
  local LAST_OUT = "\000"
  local LAST_WRITE = 0
  local LAST_SCAN = 0
  local LAST_PROBE = 0
  local LIVE_FAIL_N = 0
  local COL = load_collected()
  local ALIVE_PREV
  local COL_DIRTY = false
  api.ext.ticks[#api.ext.ticks + 1] = function()
    N = N + 1
    if 0 ~= N % 30 then
      return
    end
    local now = server_now() > 0 and server_now() or os.time()
    local x, y = player_abs_pos()
    local in_rect = x and x >= RECT[1] and x <= RECT[3] and y >= RECT[2] and y <= RECT[4]
    if not in_rect then
      PX, PY = 0, 0
      return
    end
    PX, PY = x, y
    if 0 == N % 60 then
      local lrows = scan_live()
      if lrows then
        LIVE_FAIL_N = 0
        write_live(lrows)
        local alive_now = {}
        for _, r in ipairs(lrows) do
          alive_now[r[1]] = {
            r[2],
            r[3]
          }
        end
        if ALIVE_PREV then
          for cid, pos in pairs(ALIVE_PREV) do
            if not alive_now[cid] and not COL[cid] then
              local dx = (PX or 0) - pos[1]
              local dy = (PY or 0) - pos[2]
              if dx * dx + dy * dy <= 64000000 then
                COL[cid] = true
                COL_DIRTY = true
              end
            end
          end
        end
        for cid in pairs(alive_now) do
          if COL[cid] then
            COL[cid] = nil
            COL_DIRTY = true
          end
        end
        ALIVE_PREV = alive_now
        if COL_DIRTY then
          COL_DIRTY = false
          write_collected()
        end
      else
        LIVE_FAIL_N = LIVE_FAIL_N + 1
        if 10 == LIVE_FAIL_N then
          log("v4: GetAllNPC \230\137\171\230\143\143\232\191\158\231\187\173\229\164\177\232\180\165(NPCModuleCmd/\230\179\168\229\134\140\232\161\168\228\184\141\229\143\175\231\148\168?)")
        end
      end
    end
    if now - LAST_SCAN < 30 then
      return
    end
    LAST_SCAN = now
    local rows = scan_nodes()
    if not rows then
      return
    end
    LAST_N = #rows
    if 0 == #rows and now - LAST_PROBE >= 120 then
      LAST_PROBE = now
      local ok, all = pcall(function()
        local bm = _G.NRCModuleManager:GetModule("BigMapModule")
        return bm and bm.data and bm.data.npcDatas
      end)
      if ok and type(all) == "table" then
        probe(all)
      else
        log("probe: npcDatas\228\184\141\229\143\175\232\175\187 type=" .. type(all))
      end
    end
    local body = table.concat(rows, "\n")
    if body == LAST_OUT and now - LAST_WRITE < 60 then
      return
    end
    LAST_OUT = body
    LAST_WRITE = now
    write_rows(rows)
  end
  log("init ok (v5, \229\183\178\233\135\135\230\140\129\228\185\133\230\128\129=" .. tostring(next(COL) ~= nil and "\232\189\189\229\133\165" or "\231\169\186") .. ")")
  api.beacon("GatherMap on: \229\164\167\228\184\150\231\149\140\231\159\191/\233\135\135\233\155\134\231\130\185(\233\157\153\230\128\129+\229\174\158\230\151\182+\229\183\178\233\135\135) -> rocomods/gather/", false)
  return true
end

return M
