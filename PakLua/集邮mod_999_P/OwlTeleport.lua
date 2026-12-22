-- [恢复说明] 本文件由 bank/集邮mod_999_P 内嵌字节码反编译得到(unluac), 逻辑与发布版一致; 原始注释无法恢复.
local M = {}
local N = 0
local last_id, pending
local waited = 0
local last_sent, last_live
local last_live_ts = 0
local tp_src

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
  local HOME = type(os) == "table" and type(os.getenv) == "function" and os.getenv("USERPROFILE") or "C:/Users/WindH"
  local DIR = HOME .. "/Desktop/rocomods/owls"
  local CMD = DIR .. "/tp_cmd.json"
  local RES = DIR .. "/tp_result.json"
  local LIVE = DIR .. "/live.json"
  local TPLOG = DIR .. "/tp_log.txt"
  local okrj, rapidjson = pcall(require, "rapidjson")
  if not okrj or type(rapidjson) ~= "table" then
    beacon("OwlTeleport: rapidjson\228\184\141\229\143\175\231\148\168, mod\229\129\156\231\148\168", true)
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
        if 11 == tonumber(grp.type) and grp.items then
          for _, it in ipairs(grp.items) do
            local num = tonumber(it.num) or 0
            if num > 0 and it.id then
              out[#out + 1] = {
                id = it.id,
                num = num
              }
            end
          end
        end
      end
      table.sort(out, function(a, b)
        return a.id < b.id
      end)
    end)
    return out
  end
  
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
    if nd then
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
          detect = o.detect_info and o.detect_info.is_detected and 1 or 0,
          fruits = {},
          vis = {}
        }
        local fd = o.fruit_info and o.fruit_info.fruit_data
        if fd then
          for _, f in ipairs(fd) do
            item.fruits[#item.fruits + 1] = {
              fid = f.fruit_id or 0,
              act = f.is_active and 1 or 0,
              t = f.fruit_active_timestamp or 0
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
                  t = f.fruit_active_timestamp or 0
                }
              end
              if #vf > 0 then
                item.vis[#item.vis + 1] = {
                  uin = v.uin,
                  fruits = vf
                }
              end
            end
          end
        end
        arr[#arr + 1] = item
      end
    end
    local okj, s = pcall(rapidjson.encode, {
      ts = os.time(),
      list = arr,
      mine = bag_fruits()
    })
    if okj and (s ~= last_live or os.time() - last_live_ts >= 20) then
      last_live = s
      last_live_ts = os.time()
      write_file(LIVE, s)
    end
  end
  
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
      error("\230\136\152\230\150\151\228\184\173\228\184\141\232\131\189\228\188\160\233\128\129")
    end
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
      
      function bm:OnCmdSendWorldMapTeleportReq(e, sp)
        pcall(function()
          append_file(TPLOG, string.format("%s src=%s entry=%s special=%s\n", os.date("%Y-%m-%d %H:%M:%S"), tp_src or "ui", tostring(e), tostring(sp)))
        end)
        tp_src = nil
        return orig(self, e, sp)
      end
      
      local origc = bm.DoCommonTransfer
      if type(origc) == "function" then
        function bm:DoCommonTransfer(entryId, conf, visitor, sp)
          pcall(function()
            append_file(TPLOG, string.format("%s src=ui-call entry=%s conf=%s special=%s\n", os.date("%Y-%m-%d %H:%M:%S"), tostring(entryId), tostring(conf and conf.id), tostring(sp)))
          end)
          return origc(self, entryId, conf, visitor, sp)
        end
      end
      local origr = bm.OnWorldMapTeleportRsp
      if type(origr) == "function" then
        function bm:OnWorldMapTeleportRsp(rsp)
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
            if 13101 == code and ctx and (ctx.i or 0) < #ctx.cand then
              nexttry = true
              append_file(TPLOG, string.format("%s src=retry entry=%s code=13101 -> next\n", os.date("%Y-%m-%d %H:%M:%S"), tostring(last_sent.entry)))
            else
              local okj, s = pcall(rapidjson.encode, {
                id = last_sent.id,
                ok = 0 == code and 1 or 0,
                code = code,
                entry = last_sent.entry,
                via = ctx and ctx.cand[ctx.i] and ctx.cand[ctx.i][2] or nil
              })
              if okj then
                write_file(RES, s)
              end
            end
          end)
          if nexttry and last_sent then
            pending, waited = last_sent.ctx, 0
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
    if 0 == N % 300 then
      install_probe()
    end
    if 0 == N % 30 then
      pcall(snapshot)
      local raw = read_cmd(CMD)
      if raw and #raw > 4 then
        local cmd = decode(raw)
        if cmd and cmd.id and (cmd.cid or cmd.entry) and cmd.id ~= last_id then
          last_id = cmd.id
          if os.time() - (tonumber(cmd.ts) or 0) <= 60 then
            local cid = tonumber(cmd.cid) or 0
            local fb = tonumber(cmd.entry) or 0
            local e1, via1 = resolve_entry(cid, fb)
            local cand = {}
            if e1 and e1 > 0 then
              cand[#cand + 1] = {e1, via1}
            end
            if cid > 0 and cid ~= e1 then
              cand[#cand + 1] = {cid, "cid"}
            end
            if fb > 0 then
              local dup = false
              for _, c in ipairs(cand) do
                if c[1] == fb then
                  dup = true
                  break
                end
              end
              if not dup then
                cand[#cand + 1] = {fb, "wmconf"}
              end
            end
            pending = {
              id = cmd.id,
              cid = cid,
              wm = fb,
              cand = cand,
              i = 0
            }
            waited = 0
          else
            write_file(RES, "{\"id\":\"" .. tostring(cmd.id) .. "\",\"ok\":0,\"code\":-2,\"msg\":\"expired\"}")
          end
        end
      end
      if pending and 0 == waited then
        waited = 1
        local ctx = pending
        ctx.i = (ctx.i or 0) + 1
        local c = ctx.cand[ctx.i]
        if not c then
          local res = {
            id = ctx.id,
            ok = 0,
            code = -1,
            msg = "no entry",
            cid = ctx.cid
          }
          local okj, s = pcall(rapidjson.encode, res)
          if okj then
            write_file(RES, s)
          end
          pending, waited = nil, 0
        else
          local entry, via = c[1], c[2]
          local ok, ret = pcall(do_tp, entry, ctx.wm)
          if not ok then
            local res = {
              id = ctx.id,
              ok = 0,
              code = -1,
              msg = tostring(ret),
              entry = entry,
              cid = ctx.cid,
              via = via
            }
            local okj, s = pcall(rapidjson.encode, res)
            if okj then
              write_file(RES, s)
            end
            show_tip("\228\188\160\233\128\129\229\164\177\232\180\165: " .. tostring(ret))
            pending, waited = nil, 0
          else
            last_sent = {
              id = ctx.id,
              entry = entry,
              ts = os.time(),
              ctx = ctx
            }
            show_tip("\228\188\160\233\128\129\228\184\173: " .. tostring(entry) .. " (" .. tostring(via) .. ")")
            beacon(string.format("OwlTeleport send cid=%s entry=%s via=%s try=%d/%d", tostring(ctx.cid), tostring(entry), tostring(via), ctx.i, #ctx.cand), true)
            pcall(function()
              append_file(TPLOG, string.format("%s src=mod-resolve cid=%s entry=%s via=%s try=%d/%d\n", os.date("%Y-%m-%d %H:%M:%S"), tostring(ctx.cid), tostring(entry), tostring(via), ctx.i, #ctx.cand))
            end)
            pending, waited = nil, 0
          end
        end
      end
    end
  end
  beacon("OwlTeleport v3 bound: cid\226\134\146entry \232\191\144\232\161\140\230\151\182\229\143\141\230\159\165 + \229\174\152\230\150\185\228\184\150\231\149\140\229\156\176\229\155\190\228\188\160\233\128\129 + \230\158\156\229\174\158\229\191\171\231\133\167", true)
  return true
end

return M
