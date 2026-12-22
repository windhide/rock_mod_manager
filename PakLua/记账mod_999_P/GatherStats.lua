-- RocoMods/GatherStats (#78): 获得统计 — 每次登录会话一本"拿了多少东西"的账.
-- PageUp(句号) 弹本场汇总, 明细实时落盘 Desktop/rocomods/log/GatherStats.txt(会话分段).
-- 数据源全官方: BagModuleData.SetBagInfo=全量同步(建基线不计数);
-- UpdateBagItemData=服务器推送单件物品变化的入口(bag_item={gid,id,num}),
-- 原方法执行后按物品id重算总数(itemIdMap), 正增量=本场获得; 负增量(丢球等消耗)不记.
-- 物品名=GetBagItemConf(id).name(官方UI同源直接进SetText, 无需再解析).
-- v44.1(用户指令): 日志类进 Desktop/rocomods/log/ (底座建夹, _G.ROCO_LOG_DIR; 独立自建兜底).
local M = {}
local LOG = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log") .. "/GatherStats.txt"
pcall(function()
  os.execute('cmd /c md "' .. (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log"):gsub("/", "\\") .. '" >nul 2>&1')
end)
local SES, ID_TOT, GAIN = nil, {}, {}
local show_tip_fn = function(_) end
-- v2修复: beacon曾是无声明的全局nil — note_gain尾部抛错使ID_TOT基线永不推进,
-- 同一笔获得被反复重记(统计虚高); 必须no-op默认+init接真值
local beacon = function(_) end

local function now_str(fmt)
  local ok, s = pcall(function() return os.date(fmt) end)
  return ok and s or "?"
end

local function ensure_session()
  if SES then
    return
  end
  SES = now_str("%Y-%m-%d %H:%M")
  if SES == "?" then
    SES = "session-" .. tostring(math.floor((os.clock and os.clock() or 0) * 1000))
  end
  local f = io.open(LOG, "a")
  if f then
    f:write("\n==== 会话 ", SES, " ====\n")
    f:close()
  end
end

local function id_total(self, id)
  local d = self.itemIdMap and self.itemIdMap[id]
  if type(d) ~= "table" then
    return 0
  end
  if d.items then
    local s = 0
    for _, it in ipairs(d.items) do
      s = s + (it.num or 0)
    end
    return s
  end
  return d.num or 0
end

local function rebuild_baseline(self)
  ID_TOT = {}
  local map = self.itemIdMap
  if type(map) ~= "table" then
    return
  end
  for id, d in pairs(map) do
    if type(d) ~= "table" then
      ID_TOT[id] = d
    else
      local s = 0
      if d.items then
        for _, it in ipairs(d.items) do
          s = s + (it.num or 0)
        end
      else
        s = d.num or 0
      end
      ID_TOT[id] = s
    end
  end
end

local function item_name(id)
  local name = tostring(id)
  pcall(function()
    local c = _G.DataConfigManager:GetBagItemConf(id, true)
    if c and c.name then
      name = tostring(c.name)
    end
  end)
  return name
end

local function note_gain(id, delta)
  ensure_session()
  GAIN[id] = (GAIN[id] or 0) + delta
  local name = item_name(id)
  local f = io.open(LOG, "a")
  if f then
    f:write(now_str("%H:%M"), string.format(" +%d %s(%s)\n", delta, name, tostring(id)))
    f:close()
  end
  beacon(string.format("GAIN +%d %s(%s)", delta, name, tostring(id)))
end

local function hook_bagdata(cls)
  if cls.__roco_gs then
    return true
  end
  local n = 0
  local o_set = cls.SetBagInfo
  if type(o_set) == "function" then
    cls.SetBagInfo = function(self, ...)
      local r = { o_set(self, ...) }
      pcall(function()
        ensure_session()
        rebuild_baseline(self)
      end)
      return table.unpack(r)
    end
    n = n + 1
  end
  local o_upd = cls.UpdateBagItemData
  if type(o_upd) == "function" then
    cls.UpdateBagItemData = function(self, newItem, ...)
      local r = { o_upd(self, newItem, ...) }
      pcall(function()
        local id = newItem and (newItem.id or (newItem.bag_item and newItem.bag_item.id))
        if id ~= nil then
          local new_tot = id_total(self, id)
          local old_tot = ID_TOT[id]
          if old_tot ~= nil then
            local delta = new_tot - old_tot
            if delta > 0 then
              note_gain(id, delta)
            end
          end
          ID_TOT[id] = new_tot
        end
      end)
      return table.unpack(r)
    end
    n = n + 1
  end
  cls.__roco_gs = true
  beacon("GS hook attached: BagModuleData x" .. n, true)
  return n > 0
end

local function report()
  local keys, total, kinds = {}, 0, 0
  for id, cnt in pairs(GAIN) do
    keys[#keys + 1] = { id = id, cnt = cnt }
    total = total + cnt
    kinds = kinds + 1
  end
  if kinds == 0 then
    show_tip_fn("本场还没获得物品")
    return
  end
  table.sort(keys, function(a, b) return a.cnt > b.cnt end)
  local parts = {}
  for i = 1, math.min(#keys, 6) do
    parts[#parts + 1] = item_name(keys[i].id) .. "x" .. keys[i].cnt
  end
  local suffix = #keys > 6 and (" 等" .. kinds .. "种") or ""
  show_tip_fn(string.format("本场获得 %d种 %d件: %s%s",
    kinds, total, table.concat(parts, ", "), suffix))
  beacon(string.format("GS report: kinds=%d total=%d", kinds, total), true)
end

function M.init(api)
  show_tip_fn = api.show_tip
  beacon = api.beacon
  api.ext.class_hooks["BagModuleData"] = hook_bagdata
  -- v30网页化: 句号热键移除(采集恒自动, 统计网页tab照看; report函数留档)
  beacon("GatherStats v30 installed: 恒自动采集, 网页统计tab查看", true)
  return true
end

return M
