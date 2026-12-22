-- [恢复说明] 本文件由 bank/孵蛋mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}
local installed = false

function M.init(api)
  local beacon = api.beacon
  
  local function wrap_play(fn)
    return function(self, ...)
      local r = fn(self, ...)
      pcall(function()
        if self.bPlayingEggCrackSkill and not self.bEggSkipRequested then
          self:SkipEggHatchAnim()
        end
      end)
      return r
    end
  end
  
  local function arm_newindex(cls)
    local mt = getmetatable(cls)
    if not mt or type(mt) ~= "table" or mt.__hs_armed then
      return false
    end
    mt.__hs_armed = true
    local saved = mt.__newindex
    
    function mt.__newindex(t, k, v)
      if "PlayEggEffect" == k and type(v) == "function" then
        mt.__newindex = saved
        mt.__hs_armed = nil
        if not rawget(t, "__hs_wrapped") then
          rawset(t, "__hs_wrapped", true)
          rawset(t, "PlayEggEffect", wrap_play(v))
          return
        end
        rawset(t, k, v)
        return
      end
      if saved then
        return saved(t, k, v)
      end
      rawset(t, k, v)
    end
    
    return true
  end
  
  local function install()
    if installed then
      return true
    end
    local base = rawget(_G, "NRCViewBase")
    if type(base) ~= "table" or type(base.Extend) ~= "function" or rawget(base, "__hs_extwrap") then
      return false
    end
    base.__hs_extwrap = true
    installed = true
    local orig = base.Extend
    
    function base:Extend(name, ...)
      local cls = orig(self, name, ...)
      pcall(function()
        if "UMG_PetImage3D_C" == name and type(cls) == "table" then
          if type(rawget(cls, "PlayEggEffect")) == "function" then
            if not rawget(cls, "__hs_wrapped") then
              rawset(cls, "__hs_wrapped", true)
              rawset(cls, "PlayEggEffect", wrap_play(rawget(cls, "PlayEggEffect")))
            end
          else
            arm_newindex(cls)
          end
        end
      end)
      return cls
    end
    
    return true
  end
  
  local ntick = 0
  api.ext.ticks[#api.ext.ticks + 1] = function()
    ntick = ntick + 1
    if 0 == ntick % 300 and not installed then
      pcall(install)
    end
  end
  install()
  beacon("HatchSkip v1.1: NRCViewBase.Extend wrapped, PlayEggEffect \232\135\170\229\138\168\230\142\165\229\174\152\230\150\185 SkipEggHatchAnim", true)
  return true
end

return M
