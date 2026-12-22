-- [恢复说明] 本文件由 bank/唱歌mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}
local ENABLED = true
local NSC_REQUEST_COMBAT = 7
local dropped, tipped = 0, false
local beacon, show_tip

local function set_touch_flag(v)
  pcall(function()
    _G.GlobalConfig.DisableTouchBattle = v
  end)
end

local function get_mgr()
  local ok, m = pcall(function()
    return _G.NRCModuleManager:GetModule("NPCModule")
  end)
  if ok and type(m) == "table" then
    return m.SceneAIManager
  end
end

local function wrap_mgr(mgr)
  if not mgr or mgr.__roco_noenc then
    return
  end
  local orig = mgr.EnqueueMessage_SceneCommand
  if type(orig) ~= "function" then
    return
  end
  local okw = pcall(function()
    mgr.__roco_noenc = true
    
    function mgr:EnqueueMessage_SceneCommand(info)
      if ENABLED and info and info.action_id == NSC_REQUEST_COMBAT then
        dropped = dropped + 1
        beacon(string.format("NoEncounter drop #%d: actor=%s \230\142\165\232\167\166\230\136\152\232\175\183\230\177\130\229\183\178\230\139\166\230\136\170", dropped, tostring(info.actor_id)))
        if not tipped then
          tipped = true
          pcall(function()
            show_tip("\229\133\141\230\136\152: \229\183\178\230\139\166\230\136\170\230\142\165\232\167\166\230\136\152(\231\178\190\231\129\181\230\132\159\231\159\165\228\184\141\229\143\151\229\189\177\229\147\141)")
          end)
        end
        return
      end
      return orig(self, info)
    end
  end)
  if okw then
    beacon("NoEncounter v3 \229\183\178\230\140\130 SceneAIManager (\230\139\166\230\136\170NSC_REQUEST_COMBAT=7)")
  end
end

function M.init(api)
  beacon, show_tip = api.beacon, api.show_tip
  local n = 0
  
  local function tick()
    n = n + 1
    if 0 ~= n % 60 then
      return
    end
    if ENABLED then
      set_touch_flag(true)
    end
    wrap_mgr(get_mgr())
  end
  
  api.ext.ticks[#api.ext.ticks + 1] = tick
  local WSW = (type(os) == "table" and type(os.getenv) == "function" and os.getenv("USERPROFILE") or "C:/Users/WindH") .. "/Desktop/rocomods/config/WebSwitches.txt"
  
  local function web_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("noenc%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  
  local web_n = 0
  api.ext.ticks[#api.ext.ticks + 1] = function()
    web_n = web_n + 1
    if 1 ~= web_n % 30 then
      return
    end
    local v = web_flag()
    if nil == v or "1" == v == ENABLED then
      return
    end
    ENABLED = "1" == v
    set_touch_flag(ENABLED)
    if not ENABLED then
      tipped = false
    end
  end
  api.beacon("NoEncounter v4 installed: \231\189\145\233\161\181dock\229\188\128\229\133\179\230\142\167\229\136\182(\233\187\152\232\174\164\229\133\179)", true)
  return true
end

return M
