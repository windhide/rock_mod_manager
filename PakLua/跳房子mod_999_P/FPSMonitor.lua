-- [恢复说明] 本文件由 bank/跳房子mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}
local HAS_ENV = type(os) == "table" and type(os.getenv) == "function"
local DIR = (HAS_ENV and os.getenv("USERPROFILE") or "C:/Users/WindH") .. "/Desktop/rocomods/config"
local F_CFG = DIR .. "/FPSMon.txt"
local F_CTRL = DIR .. "/FPSCtrl.txt"
local F_LOG = DIR .. "/FPSMon.log"
local N = 0
local dt_sum = 0
local fps_disp = 0
local bg_now = false
local bgfps_want = 0
local applied
local idle_off = false
local last_wt = 0
local has_deact = false

local function log(msg)
  pcall(function()
    local f = io.open(F_LOG, "a")
    if f then
      local okd, ds = pcall(os.date, "%m-%d %H:%M:%S")
      f:write((okd and ds or "?") .. " " .. msg .. "\n")
      f:close()
    end
  end)
end

local function exec(cmd)
  local ok, err = pcall(function()
    if _G.UE4 and _G.UE4.UNRCStatics and _G.UE4.UNRCStatics.ExecConsoleCommand then
      _G.UE4.UNRCStatics.ExecConsoleCommand(cmd)
    else
      _G.UE4.UKismetSystemLibrary.ExecuteConsoleCommand(nil, cmd)
    end
  end)
  if not ok then
    log("ERR exec(" .. cmd .. "): " .. tostring(err))
  end
  return ok
end

local function write_state()
  pcall(function()
    local g = io.open(F_CFG, "w")
    if g then
      g:write("fps=" .. fps_disp .. "\r\nbg=" .. (bg_now and "1" or "0") .. "\r\n")
      g:close()
    end
  end)
end

local function read_keys()
  local ok, bf, w, fg = pcall(function()
    local f = io.open(F_CTRL, "r")
    if not f then
      return nil, nil, nil
    end
    local t = f:read("*a") or ""
    f:close()
    return t:match("bgfps%s*=%s*(%d+)"), t:match("bgw%s*=%s*([01])"), t:match("fg%s*=%s*([01])")
  end)
  if not ok then
    return nil, nil, nil
  end
  return bf, w, fg
end

local function real_time()
  local ok, t = pcall(function()
    if _G.UE4Helper and _G.UE4Helper.GetCurrentWorld then
      return _G.UE4.UGameplayStatics.GetRealTimeSeconds(_G.UE4Helper.GetCurrentWorld())
    end
    return _G.UE4.UGameplayStatics.GetRealTimeSeconds(nil)
  end)
  if ok and t and t > 0 then
    return t
  end
  return nil
end

function M.init(api)
  beacon = api.beacon
  local last_t = -1
  local last_bg_write
  local last_fps_write = -1
  has_deact = (_G.App and _G.App.GetIsAppDeactivate) ~= nil
  if not has_deact then
    log("GetIsAppDeactivate\228\184\141\229\143\175\231\148\168(\228\187\133fg/bgw\229\136\164\229\137\141\229\144\142\229\143\176)")
  end
  if exec("t.IdleWhenNotForeground 0") then
    idle_off = true
    log("\229\184\184\233\169\187: t.IdleWhenNotForeground 0 (\229\137\141\229\143\176\229\141\179\229\133\179\230\128\160\233\128\159, \229\144\142\229\143\176\228\187\141\229\143\175\230\137\167\232\161\140\233\153\144\229\184\167)")
  end
  api.ext.ticks[#api.ext.ticks + 1] = function()
    N = N + 1
    local t = real_time()
    if t then
      dt_sum = dt_sum + (t - (last_t >= 0 and last_t or t))
      last_t = t
    end
    if 0 == N % 5 then
      local bf, w, fg = read_keys()
      bgfps_want = bf and tonumber(bf) or 0
      local deact = false
      if has_deact then
        pcall(function()
          deact = _G.App:GetIsAppDeactivate() == true
        end)
      end
      local bg_new
      if "1" == fg then
        bg_new = false
      elseif "0" == fg then
        bg_new = true
      else
        bg_new = deact or "1" == w
      end
      if bg_new ~= bg_now then
        log("\229\137\141\229\144\142\229\143\176\226\134\146" .. (bg_new and "\229\144\142\229\143\176" or "\229\137\141\229\143\176") .. " (fg=" .. tostring(fg) .. " bgw=" .. tostring(w) .. " deact=" .. tostring(deact) .. ")")
      end
      bg_now = bg_new
    end
    if 0 == N % 15 then
      if dt_sum > 0 then
        local f = math.floor(15 / dt_sum + 0.5)
        if f < 0 then
          f = 0
        elseif f > 999 then
          f = 999
        end
        fps_disp = f
      end
      dt_sum = 0
      local okt, nowt = pcall(os.time)
      local stale = not okt or nowt - last_wt >= 8 or 0 == N % 900
      if fps_disp ~= last_fps_write or bg_now ~= last_bg_write or stale then
        last_fps_write = fps_disp
        last_bg_write = bg_now
        last_wt = okt and nowt or 0
        write_state()
      end
    end
    local want_max = bg_now and bgfps_want > 0 and bgfps_want or nil
    if nil ~= want_max then
      if applied ~= want_max then
        if exec("t.MaxFPS " .. tostring(want_max)) then
          applied = want_max
          log("\230\150\189\229\138\160: t.MaxFPS " .. tostring(want_max))
        end
      elseif 0 == N % 300 then
        exec("t.MaxFPS " .. tostring(want_max))
      end
    elseif nil ~= applied and exec("t.MaxFPS 0") then
      applied = nil
      log("\230\129\162\229\164\141: t.MaxFPS 0 (\228\184\141\233\153\144)")
    end
  end
  beacon("FPSMonitor v4 installed: \229\184\167\231\142\135\226\134\146\231\189\145\233\161\181\230\181\174\231\170\151, \229\144\142\229\143\176\229\184\167\230\149\176\230\142\167\229\136\182(fg\231\170\151\229\143\163\230\163\128\230\181\139>bgw>deact, \229\143\140\230\150\135\228\187\182\233\154\148\231\166\187, \229\184\184\233\169\187\229\133\179\230\128\160\233\128\159)", false)
  log("FPSMonitor v4 init")
  return true
end

return M
