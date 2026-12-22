-- RocoMods/OwlTeleport (#167 v2 11-28): 眠枭庇护所快捷传送 执行端 + 现状/果实快照.
-- 三条铁律沿用: 无热键(纯网页指令) / 单消费(id去重+60s过期) / 只走官方协议.
-- 数据流: 网页 POST /owl/tp {entry} → rocomods/owls/tp_cmd.json
--         → 本mod 0.5s 内发 471 ZONE_SCENE_WORLD_MAP_TELEPORT_REQ.
-- ★发包与手动点击大地图"传送"完全一致:
--   UMG_NpcInfo_C:ClickTransferBtn → DoCommonTransfer → OnCmdSendWorldMapTeleportReq(entry, bSpecial)
--   本mod 复刻同一串前置守卫(战斗/副本残留/魔法手册) 后调同一个 OnCmdSendWorldMapTeleportReq,
--   bSpecial 也按 ClickTransferBtn 同款规则从 WORLD_MAP_CONF 推导.
--   另装了只读探针把每次真实调用(手动 src=ui / 网页 src=mod)写 tp_log.txt, 参数可直接比对.
-- 现状快照: uin_owl_sanctuary_info → owls/live.json (list=各庇护所; mine=背包里自己的果实)
-- ★坐标不在这里算(静态坐标已由 build_owls.py 写进 owls.json).
local M = {}

local N = 0
local last_id = nil
local pending = nil      -- {id, entry}
local waited = 0
local last_sent = nil    -- {id, entry, ts} 收到 472 回执时配对
local last_live = nil
local last_live_ts = 0
local tp_src = nil       -- "mod" = 网页发起; nil = 玩家手动点大地图

local function read_cmd(path)
  local ok, f = pcall(io.open, path, "r")
  if not ok or not f then
    return nil
  end
  local t = f:read("*a")
  f:close()
  return t
end

local function write_file(path, s)
  local ok, f = pcall(io.open, path, "w")
  if not ok or not f then
    return false
  end
  f:write(s)
  f:close()
  return true
end

local function append_file(path, s)
  local ok, f = pcall(io.open, path, "a")
  if not ok or not f then
    return false
  end
  f:write(s)
  f:close()
  return true
end

function M.init(api)
  local beacon, show_tip = api.beacon, api.show_tip
  local HOME = (type(os) == "table" and type(os.getenv) == "function"
      and os.getenv("USERPROFILE")) or "C:/Users/WindH"
  local DIR = HOME .. "/Desktop/rocomods/owls"
  local CMD = DIR .. "/tp_cmd.json"
  local RES = DIR .. "/tp_result.json"
  local LIVE = DIR .. "/live.json"
  local TPLOG = DIR .. "/tp_log.txt"

  local okrj, rapidjson = pcall(require, "rapidjson")
  if not (okrj and type(rapidjson) == "table") then
    beacon("OwlTeleport: rapidjson不可用, mod停用", true)
    return true
  end

  local function decode(s)
    local ok, v = pcall(rapidjson.decode, s)
    if ok and type(v) == "table" then
      return v
    end
    return nil
  end

  local function local_player()
    local lp
    if _G.NRCModeManager then
      pcall(function()
        lp = _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
      end)
    end
    if not lp and _G.NRCModuleManager then
      pcall(function()
        lp = _G.NRCModuleManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
      end)
    end
    return lp
  end

  -- 背包里的精灵果实(道具类型 BI_PET_FRUIT=11; 果实id就是道具id 1080xx)
  -- ★只读遍历 BagInfo.item_list, 不调 GetBagItemArrByType(那个在缺类型时会往背包里插空分组)
  local function bag_fruits()
    local out = {}
    pcall(function()
      local bm = _G.NRCModuleManager:GetModule("BagModule")
      local data = bm and bm.data
      local info = data and data.BagInfo
      local groups = info and info.item_list
      if not groups then
        return
      end
      for _, grp in ipairs(groups) do
        if tonumber(grp.type) == 11 and grp.items then
          for _, it in ipairs(grp.items) do
            local num = tonumber(it.num) or 0
            if num > 0 and it.id then
              out[#out + 1] = { id = it.id, num = num }
            end
          end
        end
      end
      table.sort(out, function(a, b) return a.id < b.id end)
    end)
    return out
  end

  -- cid(庇护所 content id = OWL_SANCTUARY_CONF.id) → 服务器认的 world map entry id
  -- 依据 BigMapModuleData:UpdateOwlSanctuaryNpcData: entryId = owlRefreshIdToMapEntryId[npc_content_id],
  -- 该映射由服务器下发的 world_map_npc_entries[].entry_id 填充 —— 直接拿 WORLD_MAP_CONF.id 会被
  -- 服务器判 ERR_WORLDMAP_INVALID_ENTRY_ID(13101, 11-28 实测), 所以运行时反查。
  local function resolve_entry(cid, fallback)
    local bm = _G.NRCModuleManager:GetModule("BigMapModule")
    local d = bm and bm.data
    local m = d and d.owlRefreshIdToMapEntryId
    if m then
      local e = tonumber(m[cid])
      if e and e > 0 then
        return e, "owlmap"
      end
    end
    local nd = d and d.npcDatas
    if nd then -- 兜底: 扫 npcDatas[scene][piece][entryId][logicId] 里的 entry_id
      for _, sc in pairs(nd) do
        for _, pc in pairs(sc) do
          for eid, lg in pairs(pc) do
            if type(lg) == "table" then
              for _, it in pairs(lg) do
                if type(it) == "table" then
                  local c1 = tonumber(it.npc_refresh_id) or tonumber(it.npc_content_id)
                  if c1 == cid and tonumber(it.entry_id) == tonumber(eid) then
                    return tonumber(eid), "npcdata"
                  end
                end
              end
            end
          end
        end
      end
    end
    local fb = tonumber(fallback)
    if fb and fb > 0 then
      return fb, "wmconf"
    end
    return nil, "none"
  end

  -- 现状快照: uin_owl_sanctuary_info + 自己的果实 + 访客果实 → live.json(内容没变不写)
  -- 访客(visitor_fruit_data)=别人(组队=队友)在我庇护所种的果实, 官方UI同源
  -- (PlayerDataModel:RebuildOwlSanctuaryInfoCache visitorInfoMap从同一字段建).
  local function snapshot()
    local p = local_player()
    local sd = p and p.serverData
    local info = sd and sd.uin_owl_sanctuary_info
    local arr = {}
    if info and info[1] and info[1].owl_sanctuarys then
      for _, o in ipairs(info[1].owl_sanctuarys) do
        local item = {
          cid = o.npc_content_id,
          lv = o.level or 0,
          up = o.is_upgrade and 1 or 0,
          detect = (o.detect_info and o.detect_info.is_detected) and 1 or 0,
          fruits = {},
          vis = {},
        }
        local fd = o.fruit_info and o.fruit_info.fruit_data
        if fd then
          for _, f in ipairs(fd) do
            item.fruits[#item.fruits + 1] = {
              fid = f.fruit_id or 0,
              act = f.is_active and 1 or 0,
              t = f.fruit_active_timestamp or 0,
            }
          end
        end
        local vd = o.fruit_info and o.fruit_info.visitor_fruit_data
        if vd then
          for _, v in ipairs(vd) do
            if v.uin and v.fruit_data and #v.fruit_data > 0 then
              local vf = {}
              for _, f in ipairs(v.fruit_data) do
                vf[#vf + 1] = {
                  fid = f.fruit_id or 0,
                  act = f.is_active and 1 or 0,
                  t = f.fruit_active_timestamp or 0,
                }
              end
              if #vf > 0 then
                item.vis[#item.vis + 1] = { uin = v.uin, fruits = vf }
              end
            end
          end
        end
        arr[#arr + 1] = item
      end
    end
    local okj, s = pcall(rapidjson.encode, { ts = os.time(), list = arr, mine = bag_fruits() })
    -- 内容变了才写; 另外每 60s 强制回写一次(文件被删/被清也能自愈, 网页不会一直空)
    if okj and (s ~= last_live or os.time() - last_live_ts >= 20) then -- 20s 心跳: 内容不变也回写, 网页据此判在线
      last_live = s
      last_live_ts = os.time()
      write_file(LIVE, s)
    end
  end

  -- 复刻 UMG_NpcInfo_C:ClickTransferBtn 的 bSpecial 规则
  -- conf_id 优先用 WORLD_MAP_CONF.id(owls.json 里那个), 没有再拿 entry 当 conf 查
  local function want_special(conf_id, entry)
    local special = false
    pcall(function()
      local wm = conf_id and _G.DataConfigManager:GetWorldMapConf(conf_id)
      if not wm and entry then
        wm = _G.DataConfigManager:GetWorldMapConf(entry)
      end
      if not wm then
        return
      end
      local tr = tonumber(wm.teleport_rule_id) or 0
      local ti = tonumber(wm.teleport_id) or 0
      if tr > 0 or ti > 0 then
        special = false
      elseif (tonumber(wm.special_teleport) or 0) > 0 then
        special = true
      end
    end)
    return special
  end

  -- 复刻 BigMapModule:DoCommonTransfer 的守卫, 再走同一个发包函数
  local function do_tp(entry, conf_id)
    local bm = _G.NRCModuleManager:GetModule("BigMapModule")
    if not bm then
      error("BigMapModule nil")
    end
    local fn = bm.OnCmdSendWorldMapTeleportReq
    if type(fn) ~= "function" then
      error("teleport api nil")
    end
    local inb = false
    pcall(function()
      if _G.BattleManager then
        inb = _G.BattleManager:IsInBattle()
      end
    end)
    if inb then
      error("战斗中不能传送")
    end
    -- 副本残留id会让客户端按副本内逻辑走, 手动传送前同样会清掉
    pcall(function()
      local pi = _G.DataModelMgr and _G.DataModelMgr.PlayerDataModel
      local ci = pi and pi.playerInfo and pi.playerInfo.common_info
      if ci and ci.in_dungeon_id then
        ci.in_dungeon_id = nil
      end
    end)
    pcall(function()
      _G.NRCModuleManager:DoCmd(_G.MagicManualModuleCmd.CloseMagicManual)
    end)
    local special = want_special(conf_id, entry)
    tp_src = "mod"
    fn(bm, entry, special)
    return special
  end

  -- 只读探针: 每次大地图传送都记一行真实参数(网页/手动可逐字比对), 不改任何行为
  local function install_probe()
    pcall(function()
      local bm = _G.NRCModuleManager:GetModule("BigMapModule")
      if not bm or bm.__owl_probe then
        return
      end
      local orig = bm.OnCmdSendWorldMapTeleportReq
      if type(orig) ~= "function" then
        return
      end
      bm.OnCmdSendWorldMapTeleportReq = function(self, e, sp)
        pcall(function()
          append_file(TPLOG, string.format("%s src=%s entry=%s special=%s\n",
            os.date("%Y-%m-%d %H:%M:%S"), tp_src or "ui", tostring(e), tostring(sp)))
        end)
        tp_src = nil
        return orig(self, e, sp)
      end
      -- 手动点大地图"传送"的入口参数也记一行(DoCommonTransfer): entry/conf/special 可直接跟网页比
      local origc = bm.DoCommonTransfer
      if type(origc) == "function" then
        bm.DoCommonTransfer = function(self, entryId, conf, visitor, sp)
          pcall(function()
            append_file(TPLOG, string.format("%s src=ui-call entry=%s conf=%s special=%s\n",
              os.date("%Y-%m-%d %H:%M:%S"), tostring(entryId),
              tostring(conf and conf.id), tostring(sp)))
          end)
          return origc(self, entryId, conf, visitor, sp)
        end
      end
      local origr = bm.OnWorldMapTeleportRsp
      if type(origr) == "function" then
        bm.OnWorldMapTeleportRsp = function(self, rsp)
          local nexttry = false
          pcall(function()
            if not last_sent or os.time() - last_sent.ts > 20 then
              return
            end
            local code = 0
            if rsp and rsp.ret_info then
              code = tonumber(rsp.ret_info.ret_code) or 0
            end
            local ctx = last_sent.ctx
            -- 13101=无效的世界地图入口Id: 说明这个 entry 不是服务器认的庇护所 id,
            -- 换下一个候选(庇护所 content id)再试一次; 其余错误码直接落结果。
            if code == 13101 and ctx and (ctx.i or 0) < #ctx.cand then
              nexttry = true
              append_file(TPLOG, string.format("%s src=retry entry=%s code=13101 -> next\n",
                os.date("%Y-%m-%d %H:%M:%S"), tostring(last_sent.entry)))
            else
              local okj, s = pcall(rapidjson.encode,
                { id = last_sent.id, ok = (code == 0) and 1 or 0, code = code,
                  entry = last_sent.entry, via = ctx and ctx.cand[ctx.i] and ctx.cand[ctx.i][2] or nil })
              if okj then
                write_file(RES, s)
              end
            end
          end)
          if nexttry and last_sent then
            pending, waited = last_sent.ctx, 0     -- 下一 tick 发下一个候选
            last_sent = nil
          else
            last_sent = nil
          end
          return origr(self, rsp)
        end
      end
      bm.__owl_probe = true
    end)
  end

  install_probe()

  api.ext.ticks[#api.ext.ticks + 1] = function()
    N = N + 1
    if N % 300 == 0 then -- ~5s: 模块可能晚于init创建, 补装探针(已装则秒退)
      install_probe()
    end
    if N % 30 == 0 then -- ~0.5s@60fps
      pcall(snapshot)
      -- 传送指令消费
      local raw = read_cmd(CMD)
      if raw and #raw > 4 then
        local cmd = decode(raw)
        if cmd and cmd.id and (cmd.cid or cmd.entry) and cmd.id ~= last_id then
          last_id = cmd.id
          if os.time() - (tonumber(cmd.ts) or 0) <= 60 then
            local cid = tonumber(cmd.cid) or 0
            local fb = tonumber(cmd.entry) or 0
            local e1, via1 = resolve_entry(cid, fb)
            -- 候选链: ①官方映射(owlRefreshIdToMapEntryId) ②庇护所content id ③WORLD_MAP_CONF.id
            -- 服务器若判 13101 无效入口, 回执里会自动换下一个候选再试(见 install_probe)
            local cand = {}
            if e1 and e1 > 0 then cand[#cand + 1] = { e1, via1 } end
            if cid > 0 and cid ~= e1 then cand[#cand + 1] = { cid, "cid" } end
            if fb > 0 then
              local dup = false
              for _, c in ipairs(cand) do
                if c[1] == fb then dup = true break end
              end
              if not dup then cand[#cand + 1] = { fb, "wmconf" } end
            end
            pending = { id = cmd.id, cid = cid, wm = fb, cand = cand, i = 0 }
            waited = 0
          else
            write_file(RES, '{"id":"' .. tostring(cmd.id)
                .. '","ok":0,"code":-2,"msg":"expired"}')
          end
        end
      end
      -- 执行一次(下一tick再发, 让UI线程稳定)
      if pending and waited == 0 then
        waited = 1
        local ctx = pending
        ctx.i = (ctx.i or 0) + 1
        local c = ctx.cand[ctx.i]
        if not c then
          local res = { id = ctx.id, ok = 0, code = -1, msg = "no entry", cid = ctx.cid }
          local okj, s = pcall(rapidjson.encode, res)
          if okj then write_file(RES, s) end
          pending, waited = nil, 0
        else
          local entry, via = c[1], c[2]
          -- 第2个参数 conf id = 网页给的 WORLD_MAP_CONF.id(推 bSpecial 用)
          local ok, ret = pcall(do_tp, entry, ctx.wm)
          if not ok then
            local res = { id = ctx.id, ok = 0, code = -1, msg = tostring(ret),
                          entry = entry, cid = ctx.cid, via = via }
            local okj, s = pcall(rapidjson.encode, res)
            if okj then write_file(RES, s) end
            show_tip("传送失败: " .. tostring(ret))
            pending, waited = nil, 0
          else
            last_sent = { id = ctx.id, entry = entry, ts = os.time(), ctx = ctx }
            show_tip("传送中: " .. tostring(entry) .. " (" .. tostring(via) .. ")")
            beacon(string.format("OwlTeleport send cid=%s entry=%s via=%s try=%d/%d",
              tostring(ctx.cid), tostring(entry), tostring(via), ctx.i, #ctx.cand), true)
            pcall(function()
              append_file(TPLOG, string.format("%s src=mod-resolve cid=%s entry=%s via=%s try=%d/%d\n",
                os.date("%Y-%m-%d %H:%M:%S"), tostring(ctx.cid), tostring(entry),
                tostring(via), ctx.i, #ctx.cand))
            end)
            pending, waited = nil, 0
          end
        end
      end
    end
  end

  beacon("OwlTeleport v3 bound: cid→entry 运行时反查 + 官方世界地图传送 + 果实快照", true)
  return true
end

return M
