-- RocoMods/HomeHelper (#80 v3): 家园助手 — 只留收灵感全图.
-- /=收灵感: 复刻官方NPCActionHomeIndoorGetPetReward, 但去掉
-- home_pet_collect_all_distance(默认1000)距离圈选 → 全图家园精灵一次收走;
-- rsp.results走官方奖励面板同款聚合展示(含惊喜奖励标记).
-- 只在自家家园有效(别人家园/野外提示不可用).
-- (v3 11-20用户指令: 一键喂养";"整链退役不要了, 喂养实现见v2存档/git)
local M = {}
local show_tip = function(_) end
local beacon = function(_) end
local collecting = false
local WAIT_FRAMES = 600 -- 60fps下10s无rsp视为丢失

local function home_pets()
  local sb = _G.HomeIndoorSandbox
  if sb and sb.InOtherHomeIndoor and sb:InOtherHomeIndoor() then
    return nil, true
  end
  local list = {}
  local ok, all = pcall(function()
    return _G.NRCModeManager:DoCmd(_G.NPCModuleCmd.GetAllNPC)
  end)
  if not ok or not all then
    return list
  end
  for _, npc in pairs(all) do
    if npc and not npc.isDestroy and npc.serverData and npc.serverData.base and npc.serverData.home_pet then
      list[#list + 1] = {
        actor_id = npc.serverData.base.actor_id,
        pet_gid = npc.serverData.home_pet.home_pet_info and npc.serverData.home_pet.home_pet_info.pet_gid,
      }
    end
  end
  return list
end

function M.OnCollectRsp(rsp)
  collecting = false
  pcall(function()
    if rsp and rsp.ret_info and rsp.ret_info.ret_code == 0 then
      local goods, pets_n, items_n = {}, 0, 0
      for _, fr in ipairs(rsp.results or {}) do
        pets_n = pets_n + 1
        for _, fg in ipairs(fr.fetch_goods or {}) do
          local key = fg.goods_id .. "_" .. fg.goods_type
          local g = goods[key]
          if not g then
            g = _G.ProtoMessage:newGoodsItem()
            g.num = 0
            g.id = fg.goods_id
            g.type = fg.goods_type
            if fg.goods_award_type == _G.ProtoEnum.FlowReason.FLOW_REASON_HOME_PET_SURPRISE_REWARD then
              g.reward_reason = _G.ProtoEnum.FlowReason.FLOW_REASON_HOME_PET_SURPRISE_REWARD
              g.tag = _G.Enum.RewardTag.RTA_ADDITIONAL
            end
            goods[key] = g
          end
          g.num = g.num + fg.goods_num
          items_n = items_n + fg.goods_num
        end
      end
      local arr = {}
      for _, g in pairs(goods) do
        arr[#arr + 1] = g
      end
      if #arr > 0 then
        _G.NRCModuleManager:DoCmd(_G.NPCShopUIModuleCmd.OpenNPCShopItemRewardsPanel,
          arr, _G.LuaText.battlepassmodule_4, nil, true)
      end
      show_tip(string.format("全图收灵感: %d只精灵 共%d件物品", pets_n, items_n))
      beacon(string.format("HH collect: pets=%d items=%d", pets_n, items_n), true)
    else
      local code = rsp and rsp.ret_info and rsp.ret_info.ret_code or -1
      show_tip("收灵感失败 错误码 " .. tostring(code))
      beacon("HH collect failed: " .. tostring(code), true)
    end
  end)
end

local function start_collect()
  if collecting then
    return
  end
  local pets, other = home_pets()
  if other then
    show_tip("别人家园不可用")
    return
  end
  if not pets or #pets == 0 then
    show_tip("没找到家园精灵(要在自己家园按)")
    return
  end
  collecting = true
  M.wait = WAIT_FRAMES
  local ids = {}
  for i, p in ipairs(pets) do
    ids[i] = p.actor_id
  end
  local req = _G.ProtoMessage:newZoneHomePetMultiFetchAwardReq()
  req.npc_obj_ids = ids
  _G.ZoneServer:SendWithHandler(_G.ProtoCMD.ZoneSvrCmd.ZONE_HOME_PET_MULTI_FETCH_AWARD_REQ,
    req, M, M.OnCollectRsp)
  beacon("HH collect-all: " .. #ids .. " pets", true)
end

function M.init(api)
  show_tip = api.show_tip
  beacon = api.beacon
  -- v3网页化: 网页dock按钮触发(config/WebSwitches.txt home_run=<ts>, ts变化即执行
  -- 一次; 首次读到=基准不执行防重启误触发), 游戏内热键/已移除
  local WSW = (((type(os) == "table" and type(os.getenv) == "function")
      and os.getenv("USERPROFILE")) or "C:/Users/WindH")
      .. "/Desktop/rocomods/config/WebSwitches.txt"
  local last_run = nil
  local _hn = 0
  api.ext.ticks[#api.ext.ticks + 1] = function()
    -- 11-29优化: 原来每帧 io.open 读 WebSwitches.txt = 60fps 下每秒 60 次文件IO,
    -- 与 PeerGive 叠加达 120 次/秒, 是游戏卡顿明确来源之一.
    -- 网页写开关 ≈1 秒生效已足够, 降到每 30 帧读一次(2Hz).
    _hn = _hn + 1
    if _hn % 30 ~= 1 then
      return
    end
    local ok, r = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("home_run%s*=%s*(%d+)")
    end)
    if not ok or r == nil then
      return
    end
    if last_run == nil then
      last_run = r
      return
    end
    if r ~= last_run then
      last_run = r
      start_collect()
    end
  end
  -- v2看门狗: rsp丢失(退出家园/网络异常)时busy标志不再永久卡死
  api.ext.ticks[#api.ext.ticks + 1] = function()
    if M.wait == nil or M.wait <= 0 then
      return
    end
    M.wait = M.wait - 1
    if M.wait > 0 then
      return
    end
    if collecting then
      collecting = false
      beacon("HH collect rsp超时 已复位", true)
      show_tip("收灵感响应超时 已复位 可重按")
    end
  end
  beacon("HomeHelper v3 bound: /全图收灵感(自家家园; 含超时自愈)", true)
  return true
end

return M
