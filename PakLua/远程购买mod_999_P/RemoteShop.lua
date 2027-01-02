-- RocoMods/RemoteShop: 远程购买（商店买球，不用走到NPC）
-- 参考: 安卓 nrc_unzip 包里的 18_远程买球.lua（MallBuyItemReq 同款入口）
-- 配置 config/RemoteShop.txt:
--   ball=100985        # 球道具ID，自动在商店配置表里解析 商店/货架
--   shop_id= / goods_id=  # 手动指定（可选，优先于自动解析）
--   num=1               # 数量
--   token=<任意变化>     # 变化即触发一次购买（管理器按钮写时间戳）
local M = {}

function M.init(api)
  local beacon = api.beacon or function() end
  local show_tip = api.show_tip or function() end
  local EXT = api.ext

  local SHOP_TABLES = { "NORMAL_SHOP_CONF", "SEASON_TIPS_SHOP_CONF", "SHOP_CONF",
    "ACTIVITY_SHOP_CONF", "LOTTERY_SHOP_CONF", "TRIAL_SHOP_CONF", "ACTIVITY_STOCK_SHOP_CONF" }
  -- 参考安卓 18_远程买球 的实测写死项：高级咕噜球 100003 → 商店3024 / 货架210110
  local BALL_FALLBACK = { [100003] = { shopId = 3024, goodsId = 210110 } }

  local function cfg_path()
    return (_G.ROCO_CFG_DIR or ((type(os) == "table" and type(os.getenv) == "function" and os.getenv("USERPROFILE")) or "C:/Users/WindH") .. "/Desktop/rocomods/example/config") .. "/RemoteShop.txt"
  end

  local function load_cfg()
    local d = { ball = "", shop_id = "", goods_id = "", num = "", token = "" }
    local ok, f = pcall(io.open, cfg_path(), "r")
    if ok and f then
      for raw in (f:read("*a") or ""):gmatch("[^\r\n]+") do
        local k, v = raw:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k then
          v = (v:match("^(.-)%s*#") or v):gsub("%s+$", "")
          if d[k] ~= nil then
            d[k] = v
          end
        end
      end
      f:close()
    end
    return d
  end

  local function resolve_ball(ballId)
    local dcm = _G.DataConfigManager
    if not (dcm and dcm.ConfigTableId and dcm.GetAllByTableID) then
      return nil
    end
    local CT = dcm.ConfigTableId
    for _, tn in ipairs(SHOP_TABLES) do
      local tid = CT[tn]
      if tid then
        local ok, confs = pcall(function()
          return dcm:GetAllByTableID(tid)
        end)
        if ok and type(confs) == "table" then
          for goodsId, conf in pairs(confs) do
            if type(conf) == "table" and tonumber(conf.item_id) == ballId then
              local sid = tonumber(conf.shop_id or conf.shopId or conf.shop_lib_id)
              if sid then
                return { shopId = sid, goodsId = tonumber(goodsId), table = tn }
              end
            end
          end
        end
      end
    end
    return nil
  end

  local pending = nil
  local last_token = nil
  local hooked = false

  local function pull_shop(shopId)
    pcall(function()
      _G.NRCModuleManager:DoCmd(_G.NPCShopUIModuleCmd.GetStoreListReq, shopId)
    end)
  end

  local function do_buy(shopId, libId, itemId, num)
    local ok, err = pcall(function()
      local cmd = _G.NPCShopUIModuleCmd
      _G.NRCModuleManager:DoCmd(cmd.MallBuyItemReq, shopId, {
        { shopLibId = libId, shopItemId = itemId, selectedNum = num }
      })
    end)
    beacon("[远程购买] 下单 shop=" .. tostring(shopId) .. " lib=" .. tostring(libId)
      .. " item=" .. tostring(itemId) .. " x" .. tostring(num) .. " ok=" .. tostring(ok)
      .. (ok and "" or (" err=" .. tostring(err))), true)
    if ok then
      show_tip("远程购买已下单 x" .. tostring(num))
    else
      show_tip("远程购买失败: " .. tostring(err))
    end
  end

  local n = 0
  EXT.ticks[#EXT.ticks + 1] = function()
    n = n + 1
    if not hooked then
      hooked = true
      pcall(function()
        local mod = _G.NRCModuleManager and _G.NRCModuleManager:GetModule("NPCShopUIModule")
        if mod and mod.BuyItemRsp and not mod.__roco_rs_hook then
          local orig = mod.BuyItemRsp
          mod.BuyItemRsp = function(self, rsp, ...)
            pcall(function()
              local ret = rsp and rsp.ret_info and rsp.ret_info.ret_code
              if ret then
                beacon("[远程购买] 应答 ret_code=" .. tostring(ret)
                  .. " shop=" .. tostring(rsp.shop_id), true)
              end
            end)
            return orig(self, rsp, ...)
          end
          mod.__roco_rs_hook = true
        end
        if mod and mod.data and mod.data.SetUpdateTimeOut and not mod.__roco_rs_ver then
          mod.__roco_rs_ver = true
        end
      end)
    end

    -- 等待货架数据 -> 下单
    if pending then
      local elapsed = os.clock() - pending.t0
      local libId, found = nil, false
      pcall(function()
        local mod = _G.NRCModuleManager:GetModule("NPCShopUIModule")
        local gm = mod and mod.data and mod.data.goodsDataMap
          and mod.data.goodsDataMap[pending.shopId]
        local gd = gm and gm[pending.goodsId]
        if gd then
          libId = tonumber(gd.goods_shop_id) or pending.goodsId
          found = true
        end
      end)
      if (not found and elapsed > 6) or found then
        local p = pending
        pending = nil
        do_buy(p.shopId, libId or p.goodsId, p.goodsId, p.num)
        if batch and batch.shopId == p.shopId then
          batch.remain = batch.remain - p.num
          if batch.remain > 0 then
            batch.next_at = os.clock() + 0.9
          else
            beacon("[远程购买] 分批全部发出，共 " .. tostring(batch.total) .. " 个", true)
            batch = nil
          end
        end
        pcall(function()
          show_tip("远程购买: 已尝试下单 商店" .. tostring(p.shopId) .. " 商品" .. tostring(p.goodsId))
        end)
      end
    end

    if batch and not pending and batch.next_at and os.clock() >= batch.next_at then
      batch.next_at = nil
      local nnum = math.min(batch.chunk, batch.remain)
      pending = { shopId = batch.shopId, goodsId = batch.goodsId, num = nnum, t0 = os.clock() }
      pull_shop(batch.shopId)
      beacon("[远程购买] 继续下一批 x" .. tostring(nnum) .. " (剩 " .. tostring(batch.remain) .. ")", true)
    end
    if n % 30 ~= 1 then
      return
    end
    local d = load_cfg()
    local tok = tostring(d.token or "")
    if last_token == nil then
      last_token = tok  -- 首次读只记基线, 不触发(避免启动/装mod即按旧token自动下单)
    elseif tok ~= last_token then
      last_token = tok
      if tok == "" then
        return  -- 清空token不触发购买
      end
      local ballId = tonumber(d.ball)
      local num = tonumber(d.num)
      if not num or num < 1 then
        num = 1
      end
      local chunk = num
      if ballId == 100985 then
        chunk = 99
      elseif ballId == 100003 then
        chunk = 999
      end
      if num > chunk then
        beacon("[远程购买] 共 " .. tostring(num) .. " 个，按单次上限 " .. tostring(chunk) .. " 自动分批", true)
      end
      local shopId = tonumber(d.shop_id)
      local goodsId = tonumber(d.goods_id)
      if not (shopId and goodsId) and ballId then
        local fb = BALL_FALLBACK[ballId]
        if fb then
          shopId, goodsId = fb.shopId, fb.goodsId
          beacon("[远程购买] 球 " .. tostring(ballId) .. " 用内置映射 → 商店=" .. tostring(shopId)
            .. " 货架=" .. tostring(goodsId), true)
        else
          local r = resolve_ball(ballId)
          if r then
            shopId, goodsId = r.shopId, r.goodsId
            beacon("[远程购买] 解析球 " .. tostring(ballId) .. " → 商店=" .. tostring(shopId)
              .. " 货架=" .. tostring(goodsId) .. " (" .. tostring(r.table) .. ")", true)
          end
        end
      end
      if not (shopId and goodsId) then
        beacon("[远程购买] 无法解析商品: ball=" .. tostring(d.ball) .. " shop_id=" .. tostring(d.shop_id) .. " goods_id=" .. tostring(d.goods_id), true)
        show_tip("远程购买: 找不到该球的商店配置")
      else
        batch = { shopId = shopId, goodsId = goodsId, remain = num, total = num, chunk = chunk, next_at = nil }
        pending = { shopId = shopId, goodsId = goodsId, num = math.min(chunk, num), t0 = os.clock() }
        pull_shop(shopId)
        beacon("[远程购买] 请求货架 shop=" .. tostring(shopId) .. " 等数据再下单 (首批 x" .. tostring(math.min(chunk, num)) .. ")", true)
      end
    end
  end

  return true
end

return M
