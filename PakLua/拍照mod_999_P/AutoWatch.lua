-- RocoMods/AutoWatch (#153 v1): '='一键自动观战 — 扫描场景玩家(PlayerModuleCmd
-- GET_ALL_PLAYER)筛对战中(IsLogicStatus SALS_FIGHTING, 官方BattleUIModule
-- OnCmdCheckInFighting同判据) → 最近≤near_n随机挑一位 → 官方好友观战链
-- BattleUIModuleCmd.ReqJoinObservingBattle(uin)(→ZONE_BATTLE_OBSERVER_JOIN_REQ
-- {battler_uin}) → 该场结束判胜负: BattleNetManager.CacheNotify钩子收
-- ZONE_BATTLE_FINISH_NOTIFY(4908), settle_info.result=BATTLE_RESULT_TYPE位结构
-- (2=胜 18/34/66=胜变体 ≡2 mod4; 4/68=负; 10/12/132=逃跑) → 胜计数+1
-- (v1埋result/battler对照信标, 防防守方视角反转误计) → 回世界继续下一位
-- → 计数达标(周六日weekend_target=5把 / 周一~五weekday_target=10把, 本地
-- os.date wday) → 自动停+提示汇总; '='再按重新开始.
--
-- 进观战后服务器在战斗结束时自动把观战者送回大世界; 6s仍未出(finish后)则
-- 官方兜底 ReqJoinObservingBattle 对应的 ReqLeaveObservingBattle(其成功分支
-- 官方自带 SetPlayerDataModelBattleState(0)+EnterNormalOver 还原世界).
-- v1 dump-first( ChessSweep v1同策略): 首个对战中玩家转储serverData.base键位
-- (定位uin字段)+交互选项列表(观战选项act=210 ACT_BATTLE_WATCH_LITE若存在,
-- 后续版本可改走官方OnOptionAction带寻路路径).
-- config: Desktop/rocomods/config/AutoWatch.txt (mtime热重载); 改键RocoKeys.txt(auto_watch).
-- v1.4(11-15): 修"卡WATCH不下一步" — 底座class_hooks同名键("BattleNetManager")被
--   后注册的mod覆盖+init时全局未建, 双路落空=结束包钩子从未装上(11-06可用是当时
--   FriendAFK还不存在). 改: 结束包写BNM.__aw_finish共享信箱+tick常驻重试挂钩+WATCH
--   2分钟心跳信标.
-- v1.5(11-25): 修"有时不连续观战"(11-19游戏补丁后复现; 已实证BattleNetManager/
--   BattleUIModule/ZONE_BATTLE协议客户端全未变 → 是四条既有间歇路径的暴露):
--   ①失败黑名单从会话永久改10分钟过期(join_timeout常是对手恰好转场, 永久拉黑会把
--     周围候选耗尽→SEEK干等=看起来"停了") ②WATCH检测被踢/对手逃跑: 脱战持续5s
--     即按无结束包退出(原来死等watch_to=900s, 一场卡15分钟=最大的"不连续"元凶,
--     watch_to默认900→420) ③SETTLE加30s硬超时(原来in_battle()卡死=永久挂起无提示)
--   ④SEEK的自身进战检测改持续3s才停(瞬时IsInBattle抖动不再整场终止).
local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  local EXT = api.ext

  -- ===== config (mtime热重载) =====
  local CFG = {
    weekday_target = 10,  -- 周一~五胜场目标
    weekend_target = 5,   -- 周六/周日胜场目标
    scan_int = 3.5,       -- SEEK扫描间隔(秒)
    near_n = 6,           -- 从最近N个对战中玩家里随机挑
    join_to = 10,         -- 发起观战后等待进战斗超时(秒)
    watch_to = 420,       -- 单场观战上限(秒), 超时主动退出(真人对战可拖很久)
    settle = 3.0,         -- 结算等待(秒)
  }
  local CFG_PATH = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log")
      :gsub("/log$", "") .. "/config/AutoWatch.txt"
  local cfg_sig = nil
  local function cfg_load()
    local okf, f = pcall(io.open, CFG_PATH, "r")
    if not okf or not f then
      return
    end
    local txt = f:read("*a") or ""
    f:close()
    if txt == cfg_sig then
      return
    end
    cfg_sig = txt
    for raw in txt:gmatch("[^\r\n]+") do
      local line = raw:gsub("^%s+", ""):gsub("%s+$", "")
      if #line > 0 and line:sub(1, 1) ~= "#" then
        local k, v = line:match("^([%w_]+)%s*=%s*(.-)%s*$")
        v = (v:match("^(.-)%s*#") or v):gsub("%s+$", "")
        if k and CFG[k] ~= nil then
          if type(CFG[k]) == "number" then
            local n = tonumber(v)
            if n then
              CFG[k] = n
            end
          else
            CFG[k] = v
          end
        end
      end
    end
    beacon(string.format("AW cfg: weekday=%s weekend=%s near_n=%s watch_to=%s",
      CFG.weekday_target, CFG.weekend_target, CFG.near_n, CFG.watch_to))
  end
  pcall(cfg_load)

  -- 正态抖动(ChessSweep同款精简版)
  local function gauss(mu, sigma)
    local u1 = math.random()
    if u1 < 1e-9 then
      u1 = 1e-9
    end
    local z = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * math.random())
    if z > 2.5 then
      z = 2.5
    elseif z < -2.5 then
      z = -2.5
    end
    return mu + sigma * z
  end

  -- ===== 状态 =====
  local ST = {
    state = "IDLE",   -- IDLE|SEEK|JOIN|WATCH|SETTLE
    wins = 0,
    losses = 0,
    others = 0,       -- 逃跑/强制结束等不计场
    cur_uin = nil,
    cur_name = "?",
    failed = {},      -- [uin]={r=原因, at=os.clock()} 10分钟过期(v1.5, 原会话永久拉黑会把候选耗尽)
    optdump = {},     -- 已dump过选项的uin
    dumped = false,   -- 玩家字段dump只做一次
    t_state = 0,
    next_scan = 0,
    finish = nil,     -- 结束包暂存 {result=, }
  }

  local function try(fn, ...)
    local ok, r = pcall(fn, ...)
    if not ok then
      beacon("AW ERR: " .. tostring(r), true)
    end
    return ok, r
  end

  local function in_battle()
    local ok, r = try(function()
      local bm = _G.BattleManager
      if bm and bm.IsInBattle then
        return bm:IsInBattle() and true or false
      end
      return false
    end)
    return ok and r or false
  end

  local function target_count()
    local wd = 1
    pcall(function()
      wd = tonumber(os.date("*t").wday) or 1
    end)
    if wd == 1 or wd == 7 then
      return CFG.weekend_target, "周末"
    end
    return CFG.weekday_target, "平日"
  end

  local function set_state(s)
    ST.state = s
    ST.t_state = os.clock()
  end

  -- v1.7自然终局自动关: 停机(达成今日次数等)写 watch=0 — 网页按钮同步灭, 且防
  -- "内部IDLE但文件还=1 → 轮询toggle重开 → 又停"的开/关循环(11-27用户实证)
  local function wsw_off()
    pcall(function()
      local p = (((type(os) == "table" and type(os.getenv) == "function")
          and os.getenv("USERPROFILE")) or "C:/Users/WindH")
          .. "/Desktop/rocomods/config/WebSwitches.txt"
      local f = io.open(p, "r")
      local txt = ""
      if f then
        txt = f:read("*a") or ""
        f:close()
      end
      local out, got = {}, false
      for line in (txt .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
        if line:match("^%s*watch%s*=") then
          out[#out + 1] = "watch=0"
          got = true
        elseif line ~= "" then
          out[#out + 1] = line
        end
      end
      if not got then
        out[#out + 1] = "watch=0"
      end
      local g = io.open(p, "w")
      if g then
        g:write(table.concat(out, "\r\n") .. "\r\n")
        g:close()
      end
    end)
  end

  local function stop_run(reason)
    set_state("IDLE")
    wsw_off()
    ST.cur_uin = nil
    ST.t_ib = nil
    ST.t_oob = nil
    beacon("AW STOP: " .. tostring(reason), true)
    show_tip("自动观战已停止: " .. tostring(reason) .. " → 网页开关自动关")
    pcall(flush)
  end

  -- ===== 扫描对战中玩家 =====
  local function dist2(a, b)
    local dx, dy, dz = (a.X or 0) - (b.X or 0), (a.Y or 0) - (b.Y or 0), (a.Z or 0) - (b.Z or 0)
    return dx * dx + dy * dy + dz * dz
  end

  local function scan_battlers()
    local out = {}
    local _, mine = try(function()
      return _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_LOCAL_PLAYER)
    end)
    local _, all = try(function()
      return _G.NRCModeManager:DoCmd(_G.PlayerModuleCmd.GET_ALL_PLAYER)
    end)
    if type(all) ~= "table" then
      return out
    end
    local mypos = nil
    if mine then
      local _, pos = try(function()
        return mine:GetActorLocation()
      end)
      mypos = pos
    end
    for _, p in pairs(all) do
      if p ~= mine and p.viewObj then
        local okf, fighting = try(function()
          return p:IsLogicStatus(_G.ProtoEnum.SpaceActorLogicStatus.SALS_FIGHTING)
        end)
        if okf and fighting then
          local uin, nm = nil, "?"
          try(function()
            local b = p.serverData and p.serverData.base
            nm = (b and b.name) or "?"
            -- 官方OnGetPlayerByUin实证: base.logic_id即uin(PlayerModule:1003
            -- logic_id==Uin比较); base无role_uin/uin字段(v1 dump信标实证)
            uin = b and (b.logic_id or b.owner_id or b.role_uin or b.uin) or nil
          end)
          if uin then
            local d2 = math.huge
            if mypos then
              local _, pos = try(function()
                return p:GetActorLocation()
              end)
              if pos then
                d2 = dist2(pos, mypos)
              end
            end
            out[#out + 1] = { p = p, uin = uin, name = nm, d2 = d2 }
          elseif not ST.dumped then
            ST.dumped = true
            try(function()
              local b = (p.serverData and p.serverData.base) or {}
              local keys = {}
              for k, v in pairs(b) do
                keys[#keys + 1] = tostring(k) .. "=" .. type(v)
              end
              beacon("AW 玩家字段dump(base): " .. table.concat(keys, ","), true)
            end)
          end
          if not ST.optdump[tostring(uin)] then
            ST.optdump[tostring(uin)] = true
            try(function()
              local ic = p.InteractionComponent
              local opts = (ic and ic._options) or {}
              local n = 0
              for _, o in pairs(opts) do
                n = n + 1
                if n <= 6 then
                  local oka, a = pcall(function()
                    return o:GetActionType()
                  end)
                  local oke, e = pcall(function()
                    return o:IsOptionEnable(true)
                  end)
                  local okt, t = pcall(function()
                    return o:GetDisplayText()
                  end)
                  beacon(string.format("AW 选项 uin=%s act=%s en=%s text=%s",
                    tostring(uin), tostring(oka and a or "?"),
                    tostring(oke and e or "?"), tostring(okt and t or "?")), true)
                end
              end
            end)
          end
        end
      end
    end
    table.sort(out, function(a, b)
      return a.d2 < b.d2
    end)
    return out
  end

  -- ===== 观战链 =====
  local function send_join(uin)
    return try(function()
      _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.ReqJoinObservingBattle, uin)
      return true
    end)
  end

  local function send_leave()
    return try(function()
      _G.NRCModeManager:DoCmd(_G.BattleUIModuleCmd.ReqLeaveObservingBattle)
      return true
    end)
  end

  -- 结束包主检测: CacheNotify收ZONE_BATTLE_FINISH_NOTIFY(ChessSweep壳破同管道;
  -- 不能包BattleManager.OnBattleFinishNotify — EventDispatcher按函数引用派发, 事后
  -- 换表字段永不被调用, ChessSweep v1教训)
  -- v1.4(11-15卡WATCH修复): 底座EXT.class_hooks是共享表, ChessSweep/FlowerSweep/
  -- FriendAFK同注册"BattleNetManager"键互相覆盖(target_of只派发幸存者), 且init时
  -- 全局常不存在 → 两条路都可能落空(FriendAFK加入后AutoWatch必输). 修法:
  -- ①结束包写BNM.__aw_finish共享信箱(任何一代wrapper都能喂到当前init)
  -- ②tick常驻重试挂钩(全局一出现就补挂, 不再赌class_hooks派发)
  local function hook_cache()
    local ok, BNM = pcall(function()
      return _G.BattleNetManager
    end)
    if not (ok and type(BNM) == "table" and type(BNM.CacheNotify) == "function") then
      return false
    end
    if BNM.__aw_hook then
      return true
    end
    BNM.__aw_hook = true
    local orig = BNM.CacheNotify
    BNM.CacheNotify = function(self, cmdId, notify, ...)
      pcall(function()
        local z = _G.ProtoCMD and _G.ProtoCMD.ZoneSvrCmd
        if z and cmdId == z.ZONE_BATTLE_FINISH_NOTIFY then
          local si = notify and notify.settle_info
          BNM.__aw_finish = {
            result = si and si.result or 0,
            conf_id = si and si.battle_conf_id or nil,
            t = os.clock(),
          }
          beacon(string.format("AW 结束包: result=%s conf=%s",
            tostring(BNM.__aw_finish.result), tostring(BNM.__aw_finish.conf_id)), true)
        end
      end)
      return orig(self, cmdId, notify, ...)
    end
    beacon("AutoWatch: BattleNetManager.CacheNotify已挂钩(观战结束检测)", true)
    return true
  end
  local hook_done = hook_cache()
  api.ext.class_hooks["BattleNetManager"] = function()
    hook_done = hook_cache() or hook_done
  end

  -- v1.4: 清空结束包(ST副本+BNM共享信箱两处)
  local function clear_finish()
    ST.finish = nil
    pcall(function()
      local BNM = _G.BattleNetManager
      if type(BNM) == "table" then
        BNM.__aw_finish = nil
      end
    end)
  end

  -- result位结构: 胜系≡2(mod4)=2/18/34/66; 负=4/68; 逃跑10/12/132·强制·0=不计
  local function result_kind(res)
    res = tonumber(res) or 0
    if res ~= 0 and res % 4 == 2 then
      return "win"
    elseif res == 4 or res == 68 then
      return "lose"
    end
    return "other"
  end

  -- ===== 热键 =====
  local function toggle()
    cfg_load()
    if ST.state ~= "IDLE" then
      if ST.state == "WATCH" or ST.state == "JOIN" then
        pcall(send_leave)
      end
      stop_run("手动停止")
      return
    end
    if in_battle() then
      show_tip("当前在战斗/观战中, 结束后再按=")
      return
    end
    local tc, kind = target_count()
    ST.wins, ST.losses, ST.others = 0, 0, 0
    ST.failed = {}
    clear_finish()
    set_state("SEEK")
    ST.next_scan = 0
    beacon(string.format("AW 启动: 目标=%d(%s) 键==", tc, kind), true)
    show_tip(string.format("自动观战启动: 目标%d胜(%s), 扫描周围对战中玩家...", tc, kind))
    pcall(flush)
  end

  -- v1.6网页化: 网页dock开关(config/WebSwitches.txt watch=1/0, ~1秒生效;
  -- 缺文件/缺键=不干预), 游戏内热键=已移除; 复用toggle的启停/撤离逻辑
  local WSW = (((type(os) == "table" and type(os.getenv) == "function")
      and os.getenv("USERPROFILE")) or "C:/Users/WindH")
      .. "/Desktop/rocomods/config/WebSwitches.txt"
  local function web_flag()
    local ok, v = pcall(function()
      local f = io.open(WSW, "r")
      if not f then
        return nil
      end
      local t = f:read("*a") or ""
      f:close()
      return t:match("watch%s*=%s*([01])")
    end)
    return ok and v or nil
  end
  local web_n = 0
  EXT.ticks[#EXT.ticks + 1] = function()
    web_n = web_n + 1
    if web_n % 30 ~= 1 then
      return
    end
    local v = web_flag()
    if v == nil then
      return
    end
    local want = v == "1"
    local running = (ST.state ~= "IDLE")
    if want ~= running then
      pcall(toggle)
    end
  end

  -- ===== 主循环 =====
  local function tick()
    if not hook_done then
      hook_done = hook_cache()
    end
    if ST.state == "IDLE" then
      return
    end
    local now = os.clock()

    if ST.state == "SEEK" then
      if in_battle() then
        -- 没发起观战却进了战斗(自己遇敌/被拉战) → 持续3s才停(v1.5: 瞬时抖动不整场终止)
        if not ST.t_ib then
          ST.t_ib = now
        elseif now - ST.t_ib > 3 then
          ST.t_ib = nil
          stop_run("检测到自身进战斗(建议开免战)")
          return
        end
        return
      end
      ST.t_ib = nil
      local tc = target_count()
      if ST.wins >= tc then
        show_tip(string.format("观战达标: %d胜%d负%d其他(%s目标%d). 再按=重新开始",
          ST.wins, ST.losses, ST.others, select(2, target_count()), tc))
        stop_run("达标")
        return
      end
      if now < ST.next_scan then
        return
      end
      ST.next_scan = now + CFG.scan_int
      local ok, list = try(scan_battlers)
      if not ok or type(list) ~= "table" then
        return
      end
      -- 过滤已失败目标(10分钟过期, v1.5)
      local cand = {}
      for _, c in ipairs(list) do
        local f = ST.failed[tostring(c.uin)]
        if not f or now - (f.at or 0) > 600 then
          cand[#cand + 1] = c
        end
      end
      local n = #cand
      if n == 0 then
        if #list > 0 then
          show_tip("周围对战中玩家都观战失败过(10分钟内), 等待新的战斗...")
        end
        return
      end
      local pool = {}
      for i = 1, math.min(n, CFG.near_n) do
        pool[i] = cand[i]
      end
      local pick = pool[math.random(#pool)]
      ST.cur_uin = pick.uin
      ST.cur_name = pick.name
      beacon(string.format("AW 观战目标: uin=%s name=%s d2=%s 候选=%d",
        tostring(pick.uin), tostring(pick.name),
        pick.d2 < math.huge and string.format("%.0f", pick.d2) or "inf", n), true)
      show_tip("观战: " .. tostring(pick.name) .. " 的对战...")
      pcall(flush)
      local okj = send_join(pick.uin)
      if not okj then
        ST.failed[tostring(pick.uin)] = { r = "send_err", at = now }
        ST.cur_uin = nil
        return
      end
      set_state("JOIN")
      return
    end

    if ST.state == "JOIN" then
      if now - ST.t_state > CFG.join_to then
        ST.failed[tostring(ST.cur_uin)] = { r = "join_timeout", at = now }
        beacon("AW 观战超时未进: uin=" .. tostring(ST.cur_uin), true)
        ST.cur_uin = nil
        set_state("SEEK")
        return
      end
      if in_battle() then
        beacon("AW 已进观战: uin=" .. tostring(ST.cur_uin) .. " name=" .. tostring(ST.cur_name), true)
        clear_finish()
        ST.t_hb = 0
        ST.leave_sent = false
        ST.t_oob = nil
        set_state("WATCH")
      end
      return
    end

    if ST.state == "WATCH" then
      if now - ST.t_state > CFG.watch_to then
        pcall(send_leave)
        ST.leave_sent = true
        ST.failed[tostring(ST.cur_uin)] = { r = "watch_timeout", at = now }
        ST.cur_uin = nil
        set_state("SETTLE")
        return
      end
      -- v1.5: 被踢/对手逃跑检测 — 脱战持续5s即按无结束包退出(原来死等watch_to,
      -- 一场最多卡15分钟 = "有时不连续观战"的最大元凶)
      if in_battle() then
        ST.t_oob = nil
      else
        if not ST.t_oob then
          ST.t_oob = now
        elseif now - ST.t_oob > 5 then
          ST.t_oob = nil
          beacon("AW 脱战5s无结束包(被踢/对手逃跑)→退出", true)
          pcall(send_leave)
          ST.leave_sent = true
          ST.cur_uin = nil
          set_state("SETTLE")
          return
        end
      end
      -- v1.4: 结束包从BNM.__aw_finish共享信箱取(wrapper只管投递, 消费在tick)
      local okb, BNM = pcall(function()
        return _G.BattleNetManager
      end)
      local fin = okb and type(BNM) == "table" and BNM.__aw_finish or nil
      if fin then
        if type(BNM) == "table" then
          BNM.__aw_finish = nil
        end
        ST.finish = fin
        ST.t_oob = nil
        -- 用户实测: 战斗结束不会自动回世界, 必须手动点退出 → 结束包一到立刻发退出
        if not ST.leave_sent then
          ST.leave_sent = true
          pcall(send_leave)
          beacon("AW 结束→自动退出观战", true)
        end
        set_state("SETTLE")
        return
      end
      -- v1.4: WATCH心跳(2分钟), 以后再卡日志能直接看出是等包还是等看门狗
      if now - (ST.t_hb or 0) > 120 then
        ST.t_hb = now
        beacon(string.format("AW WATCH中: uin=%s(%s) 已等%d秒 无结束包",
          tostring(ST.cur_uin), tostring(ST.cur_name), math.floor(now - ST.t_state)), true)
      end
      return
    end

    if ST.state == "SETTLE" then
      -- v1.5: 30s硬超时 — 原来in_battle()恒真时永久挂起且无提示
      if now - ST.t_state > 30 then
        beacon("AW SETTLE超30s强推继续( leave曾拒/客户端战态卡住 )", true)
        pcall(send_leave)
        ST.leave_sent = true
        if ST.finish then
          local kind = result_kind(ST.finish.result)
          if kind == "win" then
            ST.wins = ST.wins + 1
          elseif kind == "lose" then
            ST.losses = ST.losses + 1
          else
            ST.others = ST.others + 1
          end
          ST.finish = nil
        else
          ST.others = ST.others + 1
        end
        set_state("SEEK")
        ST.next_scan = os.clock() + 2
        return
      end
      if now - ST.t_state > 6 and not ST.leave_sent then
        -- 兜底: 退出没发出去过(被踢等)再发一次
        ST.leave_sent = true
        pcall(send_leave)
      end
      if in_battle() then
        return
      end
      -- 已回世界: 计数
      if ST.finish then
        local kind = result_kind(ST.finish.result)
        if kind == "win" then
          ST.wins = ST.wins + 1
        elseif kind == "lose" then
          ST.losses = ST.losses + 1
        else
          ST.others = ST.others + 1
        end
        beacon(string.format("AW 计数: %s(result=%s) 累计 %d胜%d负%d其他",
          kind, tostring(ST.finish.result), ST.wins, ST.losses, ST.others), true)
        ST.finish = nil
      else
        ST.others = ST.others + 1
        beacon("AW 无结束包退出观战(被踢/异常), 按其他计", true)
      end
      local tc, kind2 = target_count()
      if ST.wins >= tc then
        show_tip(string.format("观战达标: %d胜%d负%d其他(%s目标%d). 再按=重新开始",
          ST.wins, ST.losses, ST.others, kind2, tc))
        stop_run("达标")
        return
      end
      set_state("SEEK")
      ST.next_scan = os.clock() + gauss(4.0, 1.5)
      return
    end
  end

  EXT.ticks[#EXT.ticks + 1] = tick

  beacon("AutoWatch installed: =键自动观战(周末5胜/平日10胜) v1.5", true)
  return true
end

return M
