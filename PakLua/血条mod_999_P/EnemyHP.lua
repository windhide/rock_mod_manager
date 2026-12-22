-- [恢复说明] 本文件由 bank/血条mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}

local function set_flag()
  pcall(function()
    local bc = package.loaded["NewRoco.Modules.Core.Battle.Common.BattleConst"]
    if bc and bc.DebugFlags then
      bc.DebugFlags.ShowPetHP = true
    end
  end)
  pcall(function()
    local bc = _G.BattleConst
    if bc and bc.DebugFlags then
      bc.DebugFlags.ShowPetHP = true
    end
  end)
end

function M.init(api)
  set_flag()
  local ck = {n = 0}
  api.ext.ticks[#api.ext.ticks + 1] = function()
    ck.n = ck.n + 1
    if 0 == ck.n % 60 then
      set_flag()
    end
    if 0 == ck.n % 1200 then
      local pl, g = "\230\151\160", "\230\151\160"
      pcall(function()
        local bc = package.loaded["NewRoco.Modules.Core.Battle.Common.BattleConst"]
        pl = bc and bc.DebugFlags and tostring(bc.DebugFlags.ShowPetHP) or "\230\151\160\232\161\168"
      end)
      pcall(function()
        g = _G.BattleConst and _G.BattleConst.DebugFlags and tostring(_G.BattleConst.DebugFlags.ShowPetHP) or "\230\151\160\232\161\168"
      end)
      api.beacon(string.format("EnemyHP \232\175\138\230\150\173: package.loaded.ShowPetHP=%s _G.ShowPetHP=%s", pl, g))
    end
  end
  api.beacon("EnemyHP bound v2: \230\149\140\230\150\185\232\161\128\230\157\161\231\178\190\231\161\174\230\149\176\229\128\188(\229\164\154\232\183\175\229\175\187\232\161\168)", true)
  return true
end

return M
