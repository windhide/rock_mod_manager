-- RocoMods/CrowdHide (#78): 人群隐藏 — →(右方向键) 开/关(默认关). (v29前用END, 按了没反应换方向键.)
-- 玩家本体: 官方PlayerModuleCmd.HIDE_OTHER_PLAYER(viewObj:SetHiddenMask+模块状态位,
--   新进AOI玩家在OnPlayerAppear里自动套用隐藏; 战斗收尾官方HIDE_ALL(false)会清位,
--   tick每2s读位重断言). 其余玩家跟宠: NPC字典里serverData.pet_info存在且
--   base.owner_id≠本地uin的条目, viewObj:SetActorHiddenInGame本地隐藏(官方Light同款API);
--   野怪/自己的跟宠不受影响. 纯本地视觉, 零协议改动, 每2s自愈重断言.
local M = {}
local ENABLED = false
local CK = { n = 0 }

local function pm_cmd(name, ...)
  local args = { ... }
  local ok, r = pcall(function()
    return _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd[name], table.unpack(args))
  end)
  if not ok then
    ok, r = pcall(function()
      return _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd[name], table.unpack(args))
    end)
  end
  if ok then
    return r
  end
  return nil
end

-- GET_LOCAL_UIN未注册成命令(实证RegisterCmd表无), 直接读PlayerModule._localUin
-- (line852: playerData.base.actor_id, 与OnPlayerAppear的actor_id同空间)
local function my_uin()
  local u
  pcall(function()
    local m = _G.NRCModuleManager:GetModule("PlayerModule")
    u = m and m._localUin or nil
  end)
  return u
end

local function pets_pass(hide)
  local uin = my_uin()
  if uin == nil then
    return 0
  end
  local ok, npcs = pcall(function()
    return _G.NRCModuleManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
  end)
  if not ok or type(npcs) ~= "table" then
    return 0
  end
  local n = 0
  for _, npc in pairs(npcs) do
    if npc and not npc.isDestroy and npc.viewObj then
      local sd = npc.serverData
      if type(sd) == "table" and sd.pet_info ~= nil and type(sd.base) == "table"
          and sd.base.owner_id ~= nil and sd.base.owner_id ~= uin then
        if pcall(function() npc.viewObj:SetActorHiddenInGame(hide) end) then
          n = n + 1
        end
      end
    end
  end
  return n
end

local function apply(hide)
  pm_cmd("HIDE_OTHER_PLAYER", hide)
  return pets_pass(hide)
end

local function ch_tick()
  CK.n = CK.n + 1
  if CK.n % 120 ~= 0 or not ENABLED then
    return
  end
  -- 玩家位被官方清掉(战斗收尾HIDE_ALL false/切图重置)则重发; 读不到模块就每轮重发
  local masked = false
  local okm = pcall(function()
    local m = _G.NRCModuleManager:GetModule("PlayerModule")
    masked = m and m._hideAllPlayer and m._hideAllPlayer:any() or false
  end)
  if not okm or not masked then
    pm_cmd("HIDE_OTHER_PLAYER", true)
  end
  pets_pass(true)
end

function M.init(api)
  api.ext.ticks[#api.ext.ticks + 1] = ch_tick
  -- v2网页化: 网页dock开关(config/WebSwitches.txt crowd=1/0, ~1秒生效;
  -- 缺文件/缺键=不干预), 游戏内热键→已移除
  local WSW = (((type(os) == "table" and type(os.getenv) == "function")
      and os.getenv("USERPROFILE")) or "C:/Users/WindH")
      .. "/Desktop/rocomods/config/WebSwitches.txt"
  local function web_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("crowd%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  local web_n = 0
  api.ext.ticks[#api.ext.ticks + 1] = function()
    web_n = web_n + 1
    if web_n % 30 ~= 1 then
      return
    end
    local v = web_flag()
    if v == nil or (v == "1") == ENABLED then
      return
    end
    ENABLED = v == "1"
    local n = apply(ENABLED)
    api.beacon("CrowdHide web toggle: " .. tostring(ENABLED) .. " pets=" .. n, true)
  end
  api.beacon("CrowdHide v2 installed: 网页dock开关控制(默认关)", true)
  return true
end

return M
