-- RocoMods/PeerGive (v5 12-03): 同行赠送 — 网页背包页"赠送"按钮触发, 游戏内零点击直送.
-- 官方链实证: OnGiftBtnClick → DoCmd(SendPetToFriend, gid, true=is_for_check)
--   → rsp(is_for_check=true) 开 GiftFromColleagues 确认面板 → OK里仅做禁止态检查后
--   DoCmd(SendPetToFriend, gid) → 同一条 ZONE_TOGETHER_CATCH_PET_FOR_GIFTING_REQ
--   (is_for_check=false) → rsp 走 OnPetFree+OnSendPetSuccess(宠物离包).
--   ★确认面板纯客户端装饰, 真实赠送就是第二条REQ.
-- v5=两步协议序列原样自动化: ①check=true 用自己的静默rsp处理器(官方面板永不打开,
--   校验拒绝也只回网页ack不弹游戏提示); ②过校验后发真实赠送, 走官方处理器
--   (成功=官方OnPetFree/OnSendPetSuccess原生数据刷新; 失败=官方错误提示).
--   服务器所见与手动点击完全一致(check REQ→真实REQ), 零新增模式.
-- 预检(不发 doomed REQ): 非同捕/期限已过/禁止态(CheckPetBanFlag, 官方OK里同款).
-- 历史: v2/v3=详情页↓直发第二步(诊断版, 已退役); v4=只发check步(游戏内要手点OK).
local M = {}

local WSW = (((type(os) == "table" and type(os.getenv) == "function")
    and os.getenv("USERPROFILE")) or "C:/Users/WindH")
    .. "/Desktop/rocomods/config/WebSwitches.txt"
local F_ACK = (((type(os) == "table" and type(os.getenv) == "function")
    and os.getenv("USERPROFILE")) or "C:/Users/WindH")
    .. "/Desktop/rocomods/config/WebAck.txt"

local function ack(txt)
  pcall(function()
    local f = io.open(F_ACK, "w")
    if f then
      f:write(os.date("%H:%M:%S ") .. txt .. "\r\n")
      f:close()
    end
  end)
end

local function read_trigger()
  local ok, gr, gg = pcall(function()
    local f = io.open(WSW, "r")
    if not f then
      return nil
    end
    local t = f:read("*a") or ""
    f:close()
    return t:match("give_run%s*=%s*(%d+)"), t:match("give_gid%s*=%s*(%d+)")
  end)
  if not ok then
    return nil
  end
  return gr, gg
end

function M.init(api)
  local beacon = api.beacon
  local last = nil
  local _pn = 0
  api.ext.ticks[#api.ext.ticks + 1] = function()
    -- 2Hz(30帧一次): 送礼是手动触发手势, 500ms延迟无感
    _pn = _pn + 1
    if _pn % 30 ~= 1 then
      return
    end
    local gr, gg = read_trigger()
    if gr == nil or gg == nil then
      return
    end
    if last == nil then
      last = gr
      return
    end
    if gr == last then
      return
    end
    last = gr
    local gid = tonumber(gg)
    if not gid then
      ack("赠送失败: gid无效(" .. tostring(gg) .. ")")
      return
    end
    -- 预检1: 同捕资格+期限(官方判定仍以服务器rsp为准)
    local name, tci, petdata = tostring(gid), nil, nil
    pcall(function()
      petdata = _G.DataModelMgr.PlayerDataModel:GetPetDataByGid(gid)
      local pi = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
          and _G.DataModelMgr.PlayerDataModel.playerInfo
      local arr = pi and pi.pet_data
      if type(arr) == "table" then
        for _, p in pairs(arr) do
          if type(p) == "table" and tonumber(p.gid) == gid then
            name = tostring(p.name or gid)
            tci = p.together_catch_info
            break
          end
        end
      end
    end)
    if type(tci) == "table" then
      if not tci.is_onwer_catch then
        ack("赠送" .. name .. ": 不可赠送(非同捕精灵)")
        return
      end
      if tci.transfer_deadline then
        local okn, now = pcall(function()
          return _G.ZoneServer:GetServerTime() / 1000
        end)
        if okn and now and tci.transfer_deadline <= now then
          ack("赠送" .. name .. ": 同行赠送期限已过")
          return
        end
      end
    end
    -- 预检2: 禁止态(官方确认面板OK里同款 CheckPetBanFlag)
    local banned = false
    pcall(function()
      banned = _G.NRCModuleManager:DoCmd(_G.PetUIModuleCmd.CheckPetBanFlag, petdata) == true
    end)
    if banned then
      ack("赠送" .. name .. ": 该精灵当前禁止赠送")
      return
    end
    -- ①check步: 复刻官方 OnCmdSendPetToFriend(gid, true), 换静默rsp处理器(不开面板)
    local okc, err = pcall(function()
      local pum = _G.NRCModuleManager:GetModule("PetUIModule")
      local req = _G.ProtoMessage:newZoneTogetherCatchPetForGiftingReq()
      req.pet_gid = gid
      req.is_for_check = true
      _G.ZoneServer:SendWithHandler(
          _G.ProtoCMD.ZoneSvrCmd.ZONE_TOGETHER_CATCH_PET_FOR_GIFTING_REQ, req, pum,
          function(_, rsp)
            pcall(function()
              local code = (rsp and rsp.ret_info and rsp.ret_info.ret_code) or -1
              if code == 0 then
                ack("赠送" .. name .. ": 校验通过, 已直接送出")
                beacon("PEER-GIVE web: check过, 直发真实赠送 gid=" .. tostring(gid), true)
                -- ②真实赠送: 走官方命令+官方rsp处理器(成功=原生OnPetFree/OnSendPetSuccess)
                pcall(function()
                  _G.NRCModuleManager:DoCmd(_G.PetUIModuleCmd.SendPetToFriend, gid)
                end)
              else
                ack("赠送" .. name .. ": 校验拒绝(code=" .. tostring(code) .. ")")
                beacon("PEER-GIVE web: check拒 code=" .. tostring(code)
                    .. " gid=" .. tostring(gid), true)
              end
            end)
          end, true, true)
    end)
    if okc then
      beacon("PEER-GIVE web: check REQ已发 gid=" .. tostring(gid), true)
    else
      ack("赠送" .. name .. ": 失败 " .. tostring(err))
      beacon("PEER-GIVE web ERR: " .. tostring(err), true)
    end
  end
  beacon("PeerGive v5 installed: 网页赠送直送(两步协议自动化, 游戏内零点击)", true)
  return true
end

return M
