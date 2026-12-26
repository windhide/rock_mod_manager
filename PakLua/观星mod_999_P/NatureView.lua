-- RocoMods/NatureView (v3): 独立看性格 — 战斗中敌方持续写
-- config/Nature.txt, 网页顶端动画横条实时显示; 游戏内热键已移除(网页化11-27).
-- 从 ChessSweep v4.0 的 chess_alt 抽出成单功能mod(ChessSweep的LeftAlt热键同日退役).
-- 数据源=敌宠战斗卡 battle_common_pet_info(=完整PetData, proto实证):
--   nature/height/weight/voice 全个体值; 名字=战斗卡petInfo.name;
--   性格=NATURE_CONF.name + 加项-减项中文(ATTR_CN映射);
--   身高cm→m 体重g→kg(与PetMutationUtils钳制用height_low/high同单位);
--   voice=个体音调RTPC值(UMG_PetImage3D_C:1337 Pet_Vo_Pitch同源);
--   gender=PetData.gender(1♂/2♀, UMG_PetBaseInfo_C genderIcons同款).
-- 行格式: 名字|性别|性格文本|身高|体重|声音|种族id|marks (竖线分隔, 网页解析8段;
-- 11-27晚表格化; v3.3加种族id=网页图标列 /pet.png?i= 直查petinfo icon_stem;
-- v3.4加第8段marks=逗号标记token, 网页配游戏自有图标:
--   ys异色(牌章paw) / qs奇异(血脉水晶) / wr污染(噩梦幽灵章) / hd混乱(网页文字牌)
--   huge大块头·mini小不点·high婉转声·low粗嗓门(官方牌子鸭章))
-- marks判据(权威链):
--   异色=mutation_type bit1(MDT_SHINING=1);
--   污染=mt bit4|32|128(nightmare三级, BattleConst.MonsterIsNightmareValueTo
--        MutationDiffType实证1→32/2→4/4→128) 或 blood_id==23(PBT_NIGHTMARE);
--   混乱=mt bit2且非污染(PetUtils.CheckIsCHAOS=2|4|32, 纯混乱仅bit2);
--   奇异=blood_id==24(PBT_FANTASTIC);
--   牌子=以《精灵图鉴体型标准.csv》整克有效阈值为准(体重区间 2%/98%):
--        小不点=w<=小不点有效上限g(2%线取整克) / 大块头=w>=大块头有效下限g(98%线取整克);
--        lo/hi=GetPetbaseConf(base).weight_low/high(均按g整数运算, 与CSV整克阈值一致);
--        声音≥96=婉转声 / ≤-96=粗嗓门(个体音调RTPC原始值).
local M = {}

function M.init(api)
  local beacon, show_tip, flush = api.beacon, api.show_tip, api.flush
  local EXT = api.ext

  local function try(fn, ...)
    local ok, r = pcall(fn, ...)
    if not ok then
      beacon("NV ERR: " .. tostring(r), true)
    end
    return ok, r
  end

  local function in_battle()
    local ok, r = try(function()
      return _G.BattleManager:IsInBattle() == true
    end)
    return ok and r == true
  end

  local function enemy_pets()
    local ok, r = try(function()
      local Benum = require("NewRoco.Modules.Core.Battle.Common.BattleEnum")
      local team = _G.BattleManager.battlePawnManager:GetTeam(Benum.Team.ENUM_ENEMY)
      return team and team.pets or {}
    end)
    return ok and r or {}
  end

  local ATTR_CN = { [79] = "生命", [80] = "物攻", [81] = "魔攻",
    [82] = "物防", [83] = "魔防", [84] = "速度" }
  local function nature_text(nat_id)
    if not nat_id then
      return nil
    end
    local ok, txt = try(function()
      local c = _G.DataConfigManager:GetNatureConf(nat_id)
      if not c then
        return nil
      end
      local s = c.name or ""
      local p, n = ATTR_CN[c.positive_effect], ATTR_CN[c.negative_effect]
      if p and n then
        s = s .. "+" .. p .. "-" .. n
      end
      return s ~= "" and s or nil
    end)
    return ok and txt or nil
  end

  -- 敌方第一个带性格的战斗卡(壳/真身一致, 与ChessSweep同规则)
  local function enemy_nature()
    for _, pet in ipairs(enemy_pets()) do
      local ok, r = try(function()
        local bc = pet.card.petInfo.battle_common_pet_info
        local nat = bc and bc.nature
        if not nat then
          return nil
        end
        return { txt = nature_text(nat) }
      end)
      if ok and r then
        return r
      end
    end
    return nil
  end

  -- 壳战(龙骑士/棋子)破壳前敌方挂盾: 此时 battle_common_pet_info 的体重/音调是壳态占位值,
  -- 拿真身 weight_low/high 算百分位会恒落在端点 -> 误报"大块头". 破壳盾归零后才是真身个体值.
  -- 盾读取与 FriendAFK.shield_state 同源. 注意: CCMode(壳战)盾权威在 BattleCard
  -- (官方GetEnemyHasCCModeShield同源), 且 pet.health:GetMaxShield 破壳前可能返回占位正值,
  -- 不能再"仅当mx<=0才回退card"——改为两路都读、任一路sh>0即判定有盾(11-29龙骑士破壳前误报大块头).
  local function shelled(pet)
    local function probe(get)
      local sh, mx = 0, 0
      pcall(function() sh = get("GetShield") or 0 end)
      pcall(function() mx = get("GetMaxShield") or 0 end)
      return (tonumber(sh) or 0), (tonumber(mx) or 0)
    end
    local ok, r = pcall(function()
      local sh1, mx1 = probe(function(m)
        local h = pet.health
        return h and h[m]
      end)
      local sh2, mx2 = probe(function(m)
        local c = pet.card
        return c and c[m]
      end)
      -- 任何一路: 有盾上限且当前盾>0 => 视为壳战挂盾
      if (mx1 > 0 and sh1 > 0) or (mx2 > 0 and sh2 > 0) then
        return true
      end
      return false
    end)
    return ok and r == true
  end

  -- v2网页化: 战斗内持续把敌方(名字|性格)写 config/Nature.txt(内容不变不重写,
  -- 脱战清空), 网页悬浮窗实时显示; 游戏内热键左Alt已移除.
  local NAT = (((type(os) == "table" and type(os.getenv) == "function")
      and os.getenv("USERPROFILE")) or "C:/Users/WindH")
      .. "/Desktop/rocomods/config/Nature.txt"
  local last_w = "\0" -- 哨兵: 永不等于真实内容
  local nv_n = 0
  EXT.ticks[#EXT.ticks + 1] = function()
    nv_n = nv_n + 1
    if nv_n % 30 ~= 1 then
      return
    end
    local lines = {}
    if in_battle() then
      for _, pet in ipairs(enemy_pets()) do
        local ok, r = try(function()
          local bc = pet.card.petInfo.battle_common_pet_info
          if not bc then
            return nil
          end
          -- 名字: petInfo.name实战常为nil→"?"(11-27用户报); 种族名走
          -- GetPetbaseConf(base_conf_id).name(ChessSweep v4.4同款, 种族名恒在)
          local bc2 = bc
          local base = bc2.base_conf_id
          local nm = nil
          pcall(function()
            local c = base and _G.DataConfigManager and _G.DataConfigManager.GetPetbaseConf
                and _G.DataConfigManager:GetPetbaseConf(base)
            nm = c and c.name
          end)
          if not (nm and nm ~= "") then
            nm = pet.card.petInfo.name
          end
          nm = tostring(nm or "?")
          local txt = nature_text(bc.nature) or "?"
          -- 性别(11-29用户: 用"公/母"文字, 网页公蓝母粉; 其余无性别"-")
          local g = bc.gender
          local g_s = (g == 1 and "公") or (g == 2 and "母") or "-"
          local h = bc.height
          local w = bc.weight
          local vc = bc.voice
          -- 11-29用户(改三行显示): 身高/体重列各显示三行 当前值 / max / min.
          -- lua 输出格式 "当前@max@min" (身高cm 取整; 体重kg 保留2位). 壳战破壳前当前值是壳态占位, 但 max/min 仍照给.
          -- ★分隔符用 @ 不能用 | (整行以 | 分隔)
          local shelled_pre = shelled(pet)
          local hlo, hhi, wlo, whi
          pcall(function()
            local c = base and _G.DataConfigManager and _G.DataConfigManager.GetPetbaseConf
                and _G.DataConfigManager:GetPetbaseConf(base)
            if c then
              hlo, hhi = c.height_low, c.height_high
              wlo, whi = c.weight_low, c.weight_high
            end
          end)
          local function fmt_h(v) return (v and v > 0) and string.format("%.0f", v) or "-" end          -- cm
          local function fmt_w(v) return (v and v > 0) and string.format("%.2f", v / 1000) or "-" end    -- kg
          local h_s = fmt_h(h) .. "@" .. fmt_h(hhi) .. "@" .. fmt_h(hlo)
          local w_s = fmt_w(w) .. "@" .. fmt_w(whi) .. "@" .. fmt_w(wlo)
          local v_s = vc and tostring(vc) or "-" -- 12-01用户: 声音0是有效值(范围-100~+100), 只有nil才显示占位
          -- v3.4 marks段(见文件头判据): 顺序=异色/污染|混乱/奇异/牌子4枚
          local marks = {}
          local shelled_now = shelled_pre
          local mt = bc.mutation_type or 0
          local blood = bc.blood_id or 0
          if mt & 1 ~= 0 then
            marks[#marks + 1] = "ys"
          end
          if ((mt & (4 + 32 + 128)) ~= 0) or blood == 23 then
            marks[#marks + 1] = "wr"
          elseif mt & 2 ~= 0 then
            marks[#marks + 1] = "hd"
          end
          if blood == 24 then
            marks[#marks + 1] = "qs"
          end
          if not shelled_now and w and w > 0 and base then
            pcall(function()
              local c = _G.DataConfigManager and _G.DataConfigManager.GetPetbaseConf
                  and _G.DataConfigManager:GetPetbaseConf(base)
              local lo, hi = c and c.weight_low, c and c.weight_high
              if lo and hi and hi > lo and w >= lo and w <= hi then
                -- 整克阈值: 小不点<=floor(lo+(hi-lo)*2/100), 大块头>=ceil(lo+(hi-lo)*98/100)
                if (w - lo) * 100 >= (hi - lo) * 98 then
                  marks[#marks + 1] = "huge"
                elseif (w - lo) * 100 <= (hi - lo) * 2 then
                  marks[#marks + 1] = "mini"
                end
              end
            end)
          end
          if not shelled_now and vc then
            if vc >= 96 then
              marks[#marks + 1] = "high"
            elseif vc <= -96 then
              marks[#marks + 1] = "low"
            end
          end
          return nm .. "|" .. g_s .. "|" .. txt .. "|" .. h_s .. "|" .. w_s .. "|" .. v_s
              .. "|" .. tostring(base or 0) .. "|" .. table.concat(marks, ",")
        end)
        if ok and r then
          lines[#lines + 1] = r
        end
      end
    end
    local txt = table.concat(lines, "\r\n") .. (#lines > 0 and "\r\n" or "")
    if txt == last_w then
      return
    end
    last_w = txt
    pcall(function()
      local f = io.open(NAT, "w")
      if f then
        f:write(txt)
        f:close()
      end
    end)
  end

  beacon("NatureView v3.4 installed: 战斗敌方(名/性/性格/身高/体重/声音/种族id/marks异色奇异污染混乱+牌子4)→Nature.txt", true)
  return true
end

return M
