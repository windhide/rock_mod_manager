UEPrintLog("NRC Init------------NRCLuaStateInit-------------")
require("UnLuaEx")
require("Utils.StringExtend")
require("Utils.Extend")
require("Common.Utils")
require("Common.UE4Helper")
require("Common.LevelHelper")
_G.Array = require("Utils.Array")
_G.Queue = require("Utils.Queue")
_G.Log = require("Libs.Log.Log")
local RK_FATAL
local RK_OK, RK_ERR = xpcall(function()
  if _G.__ROCO_RM then
    return
  end
  _G.__ROCO_RM = true
  local HAS_OS = type(os) == "table"
  local HAS_EXEC = HAS_OS and type(os.execute) == "function"
  local HAS_IO = "table" == type(io) and "function" == type(io.open)
  local HAS_CLOCK = HAS_OS and "function" == type(os.clock)
  local HAS_ENV = HAS_OS and "function" == type(os.getenv)
  local home = HAS_ENV and (os.getenv("USERPROFILE") or "C:/Users/WindH") or "C:/Users/WindH"
  
  local function roco_dir(sub)
    local d = home .. "/Desktop/rocomods/" .. sub
    if HAS_IO then
      pcall(function()
        os.execute("cmd /c md \"" .. d:gsub("/", "\\") .. "\" >nul 2>&1")
      end)
      local probe = io.open(d .. "/.w", "w")
      if probe then
        probe:close()
        pcall(function()
          os.remove(d .. "/.w")
        end)
        return d
      end
    end
    return home .. "/Desktop"
  end
  
  local LOG_DIR = roco_dir("log")
  local CFG_DIR = roco_dir("config")
  _G.ROCO_LOG_DIR = LOG_DIR
  _G.ROCO_CFG_DIR = CFG_DIR
  local LOG_PATH = LOG_DIR .. "/rocomods.log"
  local STATS_PATH = LOG_DIR .. "/CatchStats.txt"
  local STATE_PATH = LOG_DIR .. "/InfoStats.txt"
  local HAS_UE4 = "table" == type(UE4)
  if HAS_IO then
    pcall(function()
      local f = io.open(LOG_PATH, "rb")
      local head = f and f:read(3)
      if f then
        f:close()
      end
      if "\239\187\191" == head then
        return
      end
      local data = ""
      local r = io.open(LOG_PATH, "rb")
      if r then
        data = r:read("*a") or ""
        r:close()
      end
      local w = io.open(LOG_PATH, "wb")
      if w then
        w:write("\239\187\191", data)
        w:close()
      end
    end)
  end
  local log_buf, log_n = {}, 0
  
  local function w_chunk(chunk)
    if not HAS_IO then
      return false
    end
    local ok = pcall(function()
      local f = io.open(LOG_PATH, "a")
      if not f then
        error("open nil")
      end
      f:write(chunk)
      f:close()
    end)
    return ok
  end
  
  local function beacon(msg)
    log_n = log_n + 1
    log_buf[#log_buf + 1] = string.format("%04d %s", log_n, msg)
    pcall(function()
      UEPrintLog("[RocoMods] " .. msg)
    end)
  end
  
  local function flush()
    if 0 == #log_buf then
      return
    end
    local lines = log_buf
    log_buf = {}
    w_chunk(table.concat(lines, "\n") .. "\n")
  end
  
  flush()
  local RD = {
    ready = false,
    armed = false,
    nreq = 0,
    ncls = 0,
    pending = {},
    reported_noekeys = false,
    hb = 0,
    pump_on = false,
    travel = false,
    pit_comps = setmetatable({}, {__mode = "k"})
  }
  local pump_register
  
  local function show_tip(text)
    if not RD.armed then
      return false
    end
    return (pcall(function()
      _G.NRCModuleManager:DoCmd(_G.TipsModuleCmd.TopHud_ShowTips, text, 0, nil, 3)
    end))
  end
  
  local NATURE_NAMES = {
    [1] = "\229\164\167\232\131\134",
    [2] = "\229\155\186\230\137\167",
    [3] = "\232\176\131\231\154\174",
    [4] = "\229\139\135\230\149\162",
    [5] = "\233\128\158\229\188\186",
    [6] = "\231\168\179\233\135\141",
    [7] = "\229\164\169\231\156\159",
    [8] = "\230\135\146\230\149\163",
    [9] = "\230\130\160\233\151\178",
    [10] = "\229\157\166\231\142\135",
    [11] = "\232\129\170\230\152\142",
    [12] = "\228\184\147\230\179\168",
    [13] = "\229\129\143\230\137\167",
    [14] = "\229\134\183\233\157\153",
    [15] = "\231\144\134\230\128\167",
    [16] = "\232\173\166\230\131\149",
    [17] = "\230\184\169\233\161\186",
    [18] = "\229\174\179\231\190\158",
    [19] = "\230\133\142\233\135\141",
    [20] = "\231\132\166\232\153\145",
    [21] = "\232\131\134\229\176\143",
    [22] = "\230\128\165\232\186\129",
    [23] = "\229\188\128\230\156\151",
    [24] = "\232\142\189\230\146\158",
    [25] = "\231\131\173\230\131\133",
    [26] = "\230\178\137\233\187\152",
    [27] = "\229\191\167\233\131\129",
    [28] = "\229\185\179\229\146\140",
    [29] = "\231\178\151\229\191\131",
    [30] = "\232\184\143\229\174\158",
    [31] = "\229\185\179\229\146\140"
  }
  
  local function nature_name(n)
    if nil == n then
      return nil
    end
    return NATURE_NAMES[n] or "\230\128\167?" .. tostring(n)
  end
  
  local PETBASE_CACHE = {}
  
  local function petbase_of(id)
    if nil == id then
      return nil
    end
    if nil == PETBASE_CACHE[id] then
      local ok, cfg = pcall(function()
        return _G.DataConfigManager:GetPetbaseConf(id)
      end)
      PETBASE_CACHE[id] = ok and type(cfg) == "table" and cfg or false
    end
    return PETBASE_CACHE[id] or nil
  end
  
  local function size_pct(base_conf_id, height)
    if nil == height or height <= 0 then
      return nil
    end
    local cfg = petbase_of(base_conf_id)
    if not cfg then
      return nil
    end
    local lo, hi = cfg.height_low, cfg.height_high
    if type(lo) ~= "number" or type(hi) ~= "number" or hi - lo < 0.01 then
      return nil
    end
    if height < lo or height > hi then
      return nil
    end
    return math.floor((height - lo) / (hi - lo) * 100 + 0.5)
  end
  
  local function weight_pct(base_conf_id, weight)
    if nil == weight or weight <= 0 then
      return nil
    end
    local cfg = petbase_of(base_conf_id)
    if not cfg then
      return nil
    end
    local lo, hi = cfg.weight_low, cfg.weight_high
    if type(lo) ~= "number" or type(hi) ~= "number" or hi - lo < 0.01 then
      return nil
    end
    if weight < lo or weight > hi then
      return nil
    end
    return math.floor((weight - lo) / (hi - lo) * 100 + 0.5)
  end
  
  local function fmt_hw(v, div, unit)
    local s = string.format("%.3f", v / div)
    s = s:gsub("%.?0+$", "")
    return s .. unit
  end
  
  local NPCPB_CACHE = {}
  
  local function bid_of(nb, sd)
    local bid = nb and nb.base_conf_id
    if bid then
      return bid
    end
    bid = sd and sd.base and sd.base.conf_id
    if bid then
      return bid
    end
    local ncid = nb and nb.npc_cfg_id
    if nil == ncid then
      return nil
    end
    if nil == NPCPB_CACHE[ncid] then
      local ok, ncfg = pcall(function()
        return _G.DataConfigManager:GetNpcConf(ncid)
      end)
      local pb
      if ok and type(ncfg) == "table" and 1 == ncfg.traverse_data_type and "table" == type(ncfg.traverse_data_param) then
        pb = ncfg.traverse_data_param[1]
      end
      NPCPB_CACHE[ncid] = pb or false
    end
    return NPCPB_CACHE[ncid] or nil
  end
  
  local function voice_fmt(v)
    if nil == v then
      return nil
    end
    if v > 0 then
      return "+" .. tostring(v)
    end
    return tostring(v)
  end
  
  local function gender_sym(g)
    if 1 == g then
      return "\229\133\172"
    elseif 2 == g then
      return "\230\175\141"
    end
    return nil
  end
  
  local MEDAL_ICONS = {
    huge = "Texture2D'/Game/NewRoco/Modules/System/Common/Icon/BagItem/img_MedalIcon_Huge.img_MedalIcon_Huge'",
    mini = "Texture2D'/Game/NewRoco/Modules/System/Common/Icon/BagItem/img_MedalIcon_Mini.img_MedalIcon_Mini'",
    low = "Texture2D'/Game/NewRoco/Modules/System/Common/Icon/BagItem/img_MedalIcon_low.img_MedalIcon_low'",
    high = "Texture2D'/Game/NewRoco/Modules/System/Common/Icon/BagItem/img_MedalIcon_high.img_MedalIcon_high'"
  }
  
  local function medal_pair(wpct, vo)
    local sz, vc
    if nil ~= wpct then
      if wpct >= 98 then
        sz = MEDAL_ICONS.huge
      elseif wpct <= 2 then
        sz = MEDAL_ICONS.mini
      end
    end
    if nil ~= vo then
      if vo >= 96 then
        vc = MEDAL_ICONS.high
      elseif vo <= -96 then
        vc = MEDAL_ICONS.low
      end
    end
    return sz, vc
  end
  
  local TALENT_CACHE = {}
  
  local function talent_name(id)
    if nil == id or 0 == id then
      return nil
    end
    if nil == TALENT_CACHE[id] then
      local ok, cfg = pcall(function()
        return _G.DataConfigManager:GetPetTalentConf(id)
      end)
      TALENT_CACHE[id] = ok and type(cfg) == "table" and cfg.name or false
    end
    return TALENT_CACHE[id] or nil
  end
  
  local function mutation_tag(mt)
    if not mt or 0 == mt then
      return nil
    end
    local parts = {}
    if 0 ~= mt & 1 then
      parts[#parts + 1] = "\229\188\130\232\137\178"
    end
    if 0 ~= mt & 2 or 0 ~= mt & 4 or 0 ~= mt & 32 then
      parts[#parts + 1] = "\230\183\183\228\185\177"
    end
    if 0 ~= mt & 8 then
      parts[#parts + 1] = "\231\130\171\229\189\169"
    end
    if 0 ~= mt & 64 then
      parts[#parts + 1] = "\231\169\186\229\185\187"
    end
    if 0 ~= mt & 128 then
      parts[#parts + 1] = "\229\142\159\229\136\157\230\183\183\228\185\177"
    end
    if 0 == #parts then
      parts[#parts + 1] = string.format("\229\143\152?%d", mt)
    end
    return table.concat(parts, "/")
  end
  
  local EXT = {
    class_hooks = {},
    keys = {},
    key_streak = {},
    ticks = {},
    sweeps = {}
  }
  EXT.keybinds = {}
  local KEYS_PATH = home .. "/Desktop/RocoKeys.txt"
  local KEYMAP_SIG
  local KEY_DISP = {
    Left = "\226\134\144",
    Right = "\226\134\146",
    Up = "\226\134\145",
    Down = "\226\134\147",
    Comma = ",",
    Period = ".",
    Slash = "/",
    Semicolon = ";",
    Apostrophe = "'",
    Quote = "'",
    Equals = "=",
    Hyphen = "-",
    LeftControl = "LCtrl",
    RightShift = "RShift",
    PageUp = "PgUp",
    PageDown = "PgDn"
  }
  
  function EXT.bind_key(id, def, fn)
    local b = EXT.keybinds[id]
    if b then
      b.fn = fn
      EXT.keys[b.cur] = fn
      return
    end
    b = {
      def = def,
      fn = fn,
      cur = def
    }
    EXT.keybinds[id] = b
    EXT.keys[def] = fn
  end
  
  function EXT.key_of(id)
    local b = EXT.keybinds[id]
    return b and b.cur or nil
  end
  
  function EXT.key_disp(id)
    local b = EXT.keybinds[id]
    if not b then
      return "?"
    end
    return KEY_DISP[b.cur] or b.cur
  end
  
  local function keymap_load()
    if not HAS_IO then
      return
    end
    local okf, f = pcall(io.open, KEYS_PATH, "r")
    if not okf or not f then
      return
    end
    local txt = f:read("*a") or ""
    f:close()
    txt = txt:gsub("^\239\187\191", "")
    if txt == KEYMAP_SIG then
      return
    end
    KEYMAP_SIG = txt
    local changed = {}
    for line in txt:gmatch("[^\r\n]+") do
      line = line:gsub("^%s+", ""):gsub("%s+$", "")
      if #line > 0 and line:sub(1, 1) ~= "#" then
        local id, key = line:match("^(%w+)%s*=%s*(%w+)$")
        if id and key then
          local b = EXT.keybinds[id]
          local ek = HAS_UE4 and UE4.EKeys and UE4.EKeys[key] or key
          if b and nil ~= ek and key ~= b.cur then
            if EXT.keys[b.cur] == b.fn then
              EXT.keys[b.cur] = nil
            end
            EXT.key_streak[b.cur] = nil
            b.cur = key
            EXT.keys[key] = b.fn
            EXT.key_streak[key] = nil
            changed[#changed + 1] = id .. "=" .. key
          end
        end
      end
    end
    if #changed > 0 then
      beacon("KEYS \230\148\185\233\148\174\231\148\159\230\149\136: " .. table.concat(changed, ", "))
      flush()
    end
  end
  
  local HAS_BASE = false
  pcall(function()
    local mb = require("RocoMods.InfoModsBase")
    if type(mb) == "table" then
      HAS_BASE = true
    end
  end)
  local HU = {world = nil, ticks = 0}
  
  local function get_pc(world)
    if not world then
      return nil
    end
    local ok, pc = pcall(function()
      return UE4.UGameplayStatics.GetPlayerController(world, 0)
    end)
    if ok then
      return pc
    end
    return nil
  end
  
  local function hu_arm(self)
    RD.armed = true
    local okw, world = pcall(function()
      return self:GetWorld()
    end)
    if okw and world then
      HU.world = world
      if HAS_BASE then
        show_tip("RocoMods v61 \229\176\177\231\187\170 (\229\188\128\229\133\179\229\133\168\229\156\168\231\189\145\233\161\181)")
      end
    end
  end
  
  local function hu_poll(self)
    if not RD.armed then
      hu_arm(self)
      return
    end
    HU.ticks = HU.ticks + 1
    if 0 == HU.ticks % 600 then
      flush()
    end
    if not (HAS_UE4 and UE4.EKeys) or not UE4.EKeys.F8 then
      if not RD.reported_noekeys then
        RD.reported_noekeys = true
        local et = "nil"
        pcall(function()
          et = tostring(UE4 and UE4.EKeys)
        end)
        beacon("NO EKeys! EKeys=" .. et, true)
        show_tip("RocoMods: EKeys\228\184\141\229\143\175\231\148\168 \230\140\137\233\148\174\229\164\177\230\149\136")
      end
      return
    end
    local world
    do
      local okw, w = pcall(function()
        return self:GetWorld()
      end)
      if okw and w then
        if HU.world ~= nil and HU.world ~= w then
          RD.travel = true
        end
        HU.world = w
        world = w
      else
        world = HU.world
      end
    end
  end
  
  local CS = {
    counts = {},
    nat_counts = {},
    total = 0,
    bound = false,
    last_catch_t = nil,
    gids = {},
    loaded = false
  }
  
  local function cs_classify(mt, blood)
    mt = mt or 0
    if 0 ~= mt & 1 then
      return "\229\188\130\232\137\178"
    elseif 0 ~= mt & 2 or 0 ~= mt & 4 or 0 ~= mt & 32 or 0 ~= mt & 128 then
      return "\230\183\183\228\185\177"
    elseif 23 == blood then
      return "\230\177\161\230\159\147"
    elseif 24 == blood then
      return "\229\165\135\229\188\130"
    elseif 0 ~= mt & 8 then
      return "\231\130\171\229\189\169"
    elseif 0 ~= mt then
      return string.format("\229\143\152?%d", mt)
    end
    return "\230\153\174\233\128\154"
  end
  
  local function cs_load()
    if CS.loaded then
      return
    end
    CS.loaded = true
    pcall(function()
      local f = io.open(STATE_PATH, "r")
      if not f then
        return
      end
      for line in f:lines() do
        local k, v = line:match("^(%S+) (%-?%d+)$")
        if k and v then
          local num = tonumber(v)
          if k:sub(1, 4) == "nat:" then
            local nid = tonumber(k:sub(5))
            if nid and NATURE_NAMES[nid] then
              CS.nat_counts[nid] = (CS.nat_counts[nid] or 0) + num
            end
          else
            CS.counts[k] = (CS.counts[k] or 0) + num
            CS.total = CS.total + num
          end
        end
      end
      f:close()
    end)
  end
  
  local function cs_save()
    pcall(function()
      local f = io.open(STATE_PATH, "w")
      if not f then
        return
      end
      for k, v in pairs(CS.counts) do
        f:write(k .. " " .. tostring(v) .. "\n")
      end
      for k, v in pairs(CS.nat_counts) do
        f:write("nat:" .. tostring(k) .. " " .. tostring(v) .. "\n")
      end
      f:close()
    end)
  end
  
  local function cs_stats_text()
    local order = {
      "\230\153\174\233\128\154",
      "\229\165\135\229\188\130",
      "\230\177\161\230\159\147",
      "\230\183\183\228\185\177",
      "\229\188\130\232\137\178",
      "\231\130\171\229\189\169"
    }
    local parts = {}
    for _, k in ipairs(order) do
      if CS.counts[k] then
        parts[#parts + 1] = k .. CS.counts[k]
      end
    end
    if 0 == #parts then
      return "\230\151\160\232\174\176\229\189\149"
    end
    return table.concat(parts, " ")
  end
  
  local function cs_nature_text()
    local list = {}
    for nid, v in pairs(CS.nat_counts) do
      list[#list + 1] = {v, nid}
    end
    if 0 == #list then
      return ""
    end
    table.sort(list, function(a, b)
      if a[1] ~= b[1] then
        return a[1] > b[1]
      end
      return a[2] < b[2]
    end)
    local parts = {}
    local shown = math.min(#list, 8)
    for i = 1, shown do
      parts[#parts + 1] = nature_name(list[i][2]) .. list[i][1]
    end
    local extra = #list - shown
    if extra > 0 then
      parts[#parts + 1] = "+" .. extra
    end
    return table.concat(parts, " ")
  end
  
  cs_load()
  
  local function stats_write(line)
    local ok = pcall(function()
      local f = io.open(STATS_PATH, "a")
      if not f then
        error("open nil")
      end
      f:write(line, "\n")
      f:close()
    end)
    if not ok then
      w_cmd(line, STATS_PATH)
    end
  end
  
  local function cs_report(src, sd, card)
    local ok, err = pcall(function()
      local name, lv = "?", "?"
      local mt, blood, bid, h, w, vo, g, pre_spec, pre_nat = 0
      if type(sd) == "table" and "table" == type(sd.base) then
        name = sd.base.name or "?"
        lv = sd.base.lv or "?"
        g = sd.base.gender
        local nb = sd.npc_base
        if type(nb) == "table" then
          mt = nb.mutation_type or 0
          blood = nb.blood_type
          bid = bid_of(nb, sd)
          h, w, vo = nb.height, nb.weight, nb.voice
          pre_spec, pre_nat = nb.speciality_id, nb.nature
          if nb.gender ~= nil then
            g = nb.gender
          end
        end
      elseif type(card) == "table" then
        local bci, ins
        pcall(function()
          bci = card.petInfo and card.petInfo.battle_common_pet_info
          ins = card.petInfo and card.petInfo.battle_inside_pet_info
        end)
        if type(bci) == "table" then
          mt = bci.mutation_type or 0
          blood = bci.blood_id
          bid = bci.base_conf_id
          g = bci.gender
          h, w, vo = bci.height, bci.weight, bci.voice
          if nil ~= bci.level then
            lv = bci.level
          end
          pre_spec, pre_nat = bci.speciality_id, bci.nature
        end
        if (nil == h or h <= 0) and type(ins) == "table" then
          h, w = h or ins.height, w or ins.weight
          bid = bid or ins.base_conf_id
        end
        pcall(function()
          if type(card.name) == "string" then
            name = card.name
          end
        end)
        if "?" == name then
          pcall(function()
            if card.config and type(card.config.name) == "string" then
              name = card.config.name
            end
          end)
        end
      end
      local cat = cs_classify(mt, blood)
      local pct = size_pct(bid, h)
      local size_s = ""
      if h and h > 0 then
        size_s = " " .. fmt_hw(h, 100, "m")
      end
      if w and w > 0 then
        size_s = size_s .. " " .. fmt_hw(w, 1000, "kg")
      end
      if nil ~= vo then
        size_s = size_s .. " \229\163\176" .. voice_fmt(vo)
      end
      local gs = gender_sym(g)
      if gs then
        size_s = " " .. gs .. size_s
      end
      local raw_s = ""
      if h and h > 0 then
        raw_s = raw_s .. " \229\142\159\228\189\147" .. tostring(h)
      end
      if w and w > 0 then
        raw_s = raw_s .. " \229\142\159\233\135\141" .. tostring(w)
      end
      if nil == pct and h and h > 0 and nil ~= bid then
        local cfg = petbase_of(bid)
        if cfg and type(cfg.height_low) == "number" and "number" == type(cfg.height_high) and (h < cfg.height_low or h > cfg.height_high) then
          raw_s = raw_s .. "[\228\189\147\232\182\138\231\149\140]"
        end
      end
      local blood_s = blood and " \232\161\128" .. tostring(blood) or ""
      local ts = ""
      if HAS_OS and os.date then
        ts = os.date("%Y-%m-%d %H:%M:%S") .. " "
      end
      stats_write(string.format("[%s]%s \230\141\149\230\141\137 %s Lv%s \229\143\152\229\188\130:%d%s%s%s -> %s (\233\162\132\229\136\134\231\177\187)", ts, src, name, tostring(lv), mt, blood_s, size_s, raw_s, cat))
      CS.pre_spec, CS.pre_nat = pre_spec, pre_nat
      local pts = talent_name(pre_spec)
      beacon(string.format("PRE[%s] %s \231\137\185\230\128\167=%s(%s) \230\128\167\230\160\188=%s(%s) \230\128\167\229\136\171=%s| \228\189\147\229\158\139\229\163\176%s%s", src, name, tostring(pre_spec), tostring(pts), tostring(pre_nat), tostring(nature_name(pre_nat)), tostring(g), size_s, raw_s))
      if HAS_CLOCK and os.clock then
        CS.last_catch_t = os.clock()
      end
    end)
    if not ok then
      beacon("CatchStats error: " .. tostring(err))
    end
  end
  
  local function cs_on_success(target)
    if HAS_CLOCK and os.clock then
      local now = os.clock()
      if CS.last_ev_t and now - CS.last_ev_t < 1.5 then
        return
      end
      CS.last_ev_t = now
    end
    local card
    pcall(function()
      card = target and target.card
    end)
    cs_report("\230\136\152\230\150\151", nil, card)
    if nil == card then
      local ks = {}
      if type(target) == "table" then
        local i = 0
        for k in pairs(target) do
          ks[#ks + 1] = tostring(k)
          i = i + 1
          if i >= 25 then
            break
          end
        end
      end
      beacon("CatchStats: battle target no card, keys=" .. table.concat(ks, ","))
    end
  end
  
  local function cs_bind()
    if CS.binding then
      return
    end
    if HAS_CLOCK and os.clock and CS.last_bind_t and os.clock() - CS.last_bind_t < 10 then
      return
    end
    CS.binding = true
    local ok, err = pcall(function()
      local BattleEvent = require("NewRoco.Modules.Core.Battle.Common.BattleEvent")
      local wanted = BattleEvent.BATTLE_PET_CATCH_SUCCESS
      CS.handler = CS.handler or {}
      local handler = CS.handler
      
      function handler:OnBattleEvent(eventName, ...)
        if eventName == wanted then
          cs_on_success(...)
        end
      end
      
      _G.BattleEventCenter:Bind(handler, wanted)
    end)
    CS.binding = false
    if ok then
      CS.bound = true
      if HAS_CLOCK and os.clock then
        CS.last_bind_t = os.clock()
      end
    end
  end
  
  local OV = {
    on = true,
    t = 0,
    n = 0
  }
  local PIT = {}
  local OV_COLOR
  if HAS_UE4 then
    pcall(function()
      OV_COLOR = UE4.FLinearColor(0.55, 1, 0.55, 1)
    end)
  end
  
  local function overlay_text()
    local extra = ""
    if EXT.overlay_extra then
      local ok, e = pcall(EXT.overlay_extra)
      if ok and type(e) == "string" then
        extra = e
      end
    end
    local pity_s = ""
    if type(PIT.shiny) == "number" or "number" == type(PIT.glass) then
      pity_s = string.format(" | [\228\191\157]\231\130\171%s \231\144\137%s", tostring(PIT.shiny), tostring(PIT.glass))
    end
    return string.format("[\230\141\149]\230\153\174%d \229\165\135%d \230\177\161%d \230\183\183%d \229\188\130%d | [\230\128\167]%s%s%s", CS.counts["\230\153\174\233\128\154"] or 0, CS.counts["\229\165\135\229\188\130"] or 0, CS.counts["\230\177\161\230\159\147"] or 0, CS.counts["\230\183\183\228\185\177"] or 0, CS.counts["\229\188\130\232\137\178"] or 0, "" ~= cs_nature_text() and cs_nature_text() or "-", extra, pity_s)
  end
  
  OV.on = false
  
  local function tick_extra(self)
    if not HAS_UE4 then
      return
    end
    local world
    do
      local okw, w = pcall(function()
        return self:GetWorld()
      end)
      if okw and w then
        if HU.world ~= nil and HU.world ~= w then
          RD.travel = true
        end
        HU.world = w
        world = w
      else
        world = HU.world
      end
    end
    if RD.travel then
      RD.travel = false
      pcall(pump_register, true)
    end
    if not RD.pump_on and 0 == OV.n % 60 then
      pcall(pump_register)
    end
    local pc = world and get_pc(world) or nil
    if pc and UE4.EKeys then
      for kname, kfn in pairs(EXT.keys) do
        local ek = UE4.EKeys[kname]
        if ek then
          local okd, down = pcall(function()
            return pc:IsInputKeyDown(ek)
          end)
          down = okd and down and true or false
          if down then
            local n = (EXT.key_streak[kname] or 0) + 1
            EXT.key_streak[kname] = n
            if 2 == n then
              pcall(kfn)
            end
          else
            EXT.key_streak[kname] = 0
          end
        end
      end
    end
    for _, efn in ipairs(EXT.ticks) do
      pcall(efn)
    end
    if not OV.eng_tried and RD.armed then
      OV.eng_tried = true
      pcall(function()
        local eng
        if UE4.UGameplayStatics and UE4.UGameplayStatics.GetEngine then
          eng = UE4.UGameplayStatics.GetEngine()
        end
        if not eng and UE4.UNRCPlatformGameInstance and UE4.UNRCPlatformGameInstance.GetInstance then
          local gi = UE4.UNRCPlatformGameInstance.GetInstance()
          eng = gi and gi.GetEngine and gi:GetEngine() or nil
        end
        if eng then
          eng.bEnableOnScreenDebugMessages = true
        end
      end)
    end
    OV.n = OV.n + 1
    if 0 == OV.n % 120 then
      pcall(cs_bind)
      pcall(keymap_load)
    end
    if RD.armed then
      OV.hud_t = (OV.hud_t or 0) + 1
      if OV.hud_t >= 20 then
        OV.hud_t = 0
        for comp in pairs(RD.pit_comps) do
          pcall(function()
            local owner = comp.owner
            if not owner or not owner.viewObj then
              return
            end
            if _G.HUDComponentDisabled then
              return
            end
            local tt = owner.config and owner.config.throwing_interact_type
            if nil ~= tt and 1 ~= tt then
              return
            end
            for _, efn in ipairs(EXT.sweeps) do
              pcall(efn, comp, owner)
            end
          end)
        end
      end
    end
    if not OV.on or not RD.armed then
      return
    end
    OV.t = OV.t + 1
    if OV.t >= 30 then
      OV.t = 0
      pcall(function()
        UE4.UKismetSystemLibrary.PrintString(nil, overlay_text(), true, false, OV_COLOR, 0.9)
      end)
    end
  end
  
  local function hook_camera(cls)
    local orig = cls.OnTick
    if type(orig) ~= "function" then
      beacon("hook_camera: OnTick not a function: " .. type(orig), true)
      return false
    end
    if not cls.__roco_hu then
      cls.__roco_hu = true
      
      function cls:OnTick(DeltaSeconds)
        RD.hb = RD.hb + 1
        pcall(hu_poll, self)
        pcall(tick_extra, self)
        return orig(self, DeltaSeconds)
      end
    end
    return true
  end
  
  local function hook_pethud(cls)
    local orig = cls.GetShowName
    if type(orig) ~= "function" then
      return false
    end
    if not cls.__roco_alwayshud then
      cls.__roco_alwayshud = true
      local odo = cls.OnDistanceOptimize
      if type(odo) == "function" then
        function cls:OnDistanceOptimize(...)
          RD.pit_comps[self] = true
          
          return odo(self, ...)
        end
      end
      local oatt = cls.Attach
      if type(oatt) == "function" then
        function cls:Attach(...)
          local r = {
            oatt(self, ...)
          }
          RD.pit_comps[self] = true
          return table.unpack(r)
        end
      end
    end
    return true
  end
  
  local function hook_catch(cls)
    cs_bind()
    return true
  end
  
  local function hook_overcatch(cls)
    if cls.__roco_cpc then
      return true
    end
    local orig = cls.OnCatchRsp
    if type(orig) ~= "function" then
      return false
    end
    cls.__roco_cpc = true
    
    function cls:OnCatchRsp(rsp)
      pcall(function()
        local cr = rsp and rsp.catch_result
        if cr and cr.is_catched then
          local tgt = self.AllCatchTargets and self.AllCatchTargets[1]
          cs_report("\233\135\142\229\164\150", tgt and tgt.serverData, nil)
        end
      end)
      return orig(self, rsp)
    end
    
    return true
  end
  
  local MEDAL_NAMES = {
    [1001] = "\229\164\167\229\157\151\229\164\180",
    [1002] = "\229\176\143\228\184\141\231\130\185",
    [1025] = "\231\178\151\229\151\147\233\151\168",
    [1026] = "\229\169\137\232\189\172\229\163\176"
  }
  local MEDAL_Q = {}
  
  local function medal_pet_line(gid)
    local ok, pd = pcall(function()
      return _G.DataModelMgr.PlayerDataModel:GetPetDataByGid(gid)
    end)
    if not ok or type(pd) ~= "table" then
      return nil
    end
    local bid = pd.base_conf_id
    local cfg = petbase_of(bid)
    local hp, wp = size_pct(bid, pd.height), weight_pct(bid, pd.weight)
    local hr = cfg and tostring(cfg.height_low) .. "~" .. tostring(cfg.height_high) or "?"
    local wr = cfg and tostring(cfg.weight_low) .. "~" .. tostring(cfg.weight_high) or "?"
    return string.format("h=%s[%s,%s%%] w=%s[%s,%s%%] vo=%s bid=%s", tostring(pd.height), hr, tostring(hp), tostring(pd.weight), wr, tostring(wp), tostring(pd.voice), tostring(bid))
  end
  
  local function medal_q_tick()
    if 0 == #MEDAL_Q then
      return
    end
    local now = HAS_CLOCK and os.clock and os.clock() or 0
    for i = #MEDAL_Q, 1, -1 do
      local e = MEDAL_Q[i]
      if now - e.t >= 5 then
        local line = medal_pet_line(e.gid) or "[\232\131\140\229\140\133\230\156\170\230\137\190\229\136\176\232\175\165\231\178\190\231\129\181]"
        beacon(string.format("MEDAL+ %s(%d) %s %s", MEDAL_NAMES[e.cid] or "?", e.cid, tostring(e.pname), line), true)
        table.remove(MEDAL_Q, i)
      end
    end
  end
  
  local function hook_bag(cls)
    if cls.__roco_bag then
      return true
    end
    local orig = cls.AddPetData
    if type(orig) ~= "function" then
      return false
    end
    cls.__roco_bag = true
    
    function cls:AddPetData(newPetData, ...)
      pcall(function()
        if type(newPetData) ~= "table" or newPetData.gid == nil then
          return
        end
        local gid = tostring(newPetData.gid)
        if CS.gids[gid] then
          return
        end
        local fresh = false
        if CS.last_catch_t and HAS_CLOCK and os.clock then
          fresh = os.clock() - CS.last_catch_t < 90
        end
        local nat = nature_name(newPetData.nature)
        local mt = newPetData.mutation_type or 0
        local blood = newPetData.blood_id
        local pct = size_pct(newPetData.base_conf_id, newPetData.height)
        if not fresh then
          return
        end
        CS.gids[gid] = true
        CS.last_catch_t = nil
        local cat = cs_classify(mt, blood)
        CS.counts[cat] = (CS.counts[cat] or 0) + 1
        CS.total = CS.total + 1
        if nil ~= newPetData.nature then
          local nid = newPetData.nature
          CS.nat_counts[nid] = (CS.nat_counts[nid] or 0) + 1
        end
        cs_save()
        local size_s = ""
        if newPetData.height and newPetData.height > 0 then
          size_s = " " .. fmt_hw(newPetData.height, 100, "m")
        end
        if newPetData.weight and newPetData.weight > 0 then
          size_s = size_s .. " " .. fmt_hw(newPetData.weight, 1000, "kg")
        end
        if nil ~= newPetData.voice then
          size_s = size_s .. " \229\163\176" .. voice_fmt(newPetData.voice)
        end
        local tal = talent_name(newPetData.speciality_id)
        if tal then
          size_s = size_s .. " \231\137\185\230\128\167:" .. tal
        end
        local gs = gender_sym(newPetData.gender)
        if gs then
          size_s = " " .. gs .. size_s
        end
        local raw_s = ""
        if newPetData.height and newPetData.height > 0 then
          raw_s = raw_s .. " \229\142\159\228\189\147" .. tostring(newPetData.height)
        end
        if newPetData.weight and newPetData.weight > 0 then
          raw_s = raw_s .. " \229\142\159\233\135\141" .. tostring(newPetData.weight)
        end
        if nil ~= CS.pre_spec or nil ~= CS.pre_nat then
          local post_spec, post_nat = newPetData.speciality_id, newPetData.nature
          beacon(string.format("\230\175\148\229\175\185 %s \231\137\185\230\128\167 pre=%s(%s) post=%s(%s) => %s | \230\128\167\230\160\188 pre=%s(%s) post=%s(%s) => %s", tostring(newPetData.name), tostring(CS.pre_spec), tostring(talent_name(CS.pre_spec)), tostring(post_spec), tostring(talent_name(post_spec)), CS.pre_spec == post_spec and "\228\184\128\232\135\180" or "\228\184\141\229\144\140", tostring(CS.pre_nat), tostring(nature_name(CS.pre_nat)), tostring(post_nat), tostring(nature_name(post_nat)), CS.pre_nat == post_nat and "\228\184\128\232\135\180" or "\228\184\141\229\144\140"), true)
          CS.pre_spec, CS.pre_nat = nil, nil
        end
        beacon(string.format("BAG settle gid=%s %s -> %s%s%s", gid, tostring(newPetData.name), cat, size_s, raw_s), true)
        stats_write(string.format("  \231\187\147\231\174\151: %s \230\128\167\230\160\188=%s \229\143\152\229\188\130=%d \232\161\128=%s%s%s -> %s (\231\180\175\232\174\161%d)", tostring(newPetData.name), tostring(nat), mt, tostring(blood), size_s, raw_s, cat, CS.total))
      end)
      return orig(self, newPetData, ...)
    end
    
    local orig_mdl = cls.OnMedalDataChange
    if "function" == type(orig_mdl) then
      function cls:OnMedalDataChange(item, ...)
        pcall(function()
          if type(item) == "table" and "table" == type(item.medal) then
            local cid = item.medal.conf_id
            
            if MEDAL_NAMES[cid] then
              local osub = _G.ProtoEnum and _G.ProtoEnum.OpType and _G.ProtoEnum.OpType.OT_SUB
              if item.op ~= osub then
                local d = item.medal.detail
                if type(d) == "table" then
                  MEDAL_Q[#MEDAL_Q + 1] = {
                    cid = cid,
                    gid = d.obtain_pet_gid or d.owner_id,
                    pname = d.obtain_pet_name,
                    t = HAS_CLOCK and os.clock and os.clock() or 0
                  }
                end
              end
            end
          end
        end)
        return orig_mdl(self, item, ...)
      end
    end
    return true
  end
  
  local function target_of(cname)
    local cn = tostring(cname)
    if HAS_BASE then
      if "PetHUDComponent" == cn or cn:find("PetHUDComponent", 1, true) then
        return hook_pethud
      elseif "BattleCatchPetPlayer" == cn or cn:find("BattleCatchPetPlayer", 1, true) then
        return hook_catch
      elseif cn:find("CatchPetComponent", 1, true) then
        return hook_overcatch
      elseif cn:find("PlayerDataModel", 1, true) then
        return hook_bag
      end
    end
    if cn:find("RocoCameraControl", 1, true) then
      return hook_camera
    end
    for pat, hfn in pairs(EXT.class_hooks) do
      if cn:find(pat, 1, true) then
        return hfn
      end
    end
    return nil
  end
  
  local function sweep_pending()
    for cname, inst in pairs(RD.pending) do
      local done = false
      if type(inst) == "table" then
        local h = target_of(cname)
        if h then
          local ok, res = pcall(h, inst)
          done = true == res
        else
          done = true
        end
      else
        done = true
      end
      if done then
        RD.pending[cname] = nil
      end
    end
  end
  
  local function on_class(cname, cls)
    RD.ncls = RD.ncls + 1
    if type(cls) == "table" then
      local nn = cname
      pcall(function()
        nn = cls.className or cls.name or cname
      end)
      cname = tostring(nn)
      if target_of(cname) then
        RD.pending[cname] = cls
        sweep_pending()
      end
    end
  end
  
  local function wrap_unluaex()
    if type(_G.BuildClass) == "function" and not _G.__roco_bc then
      local orig = _G.BuildClass
      _G.__roco_bc = true
      
      function _G.BuildClass(name, super)
        local cls = orig(name, super)
        pcall(on_class, name, cls)
        pcall(sweep_pending)
        return cls
      end
    end
    if "function" == type(_G.MakeSimpleClass) and not _G.__roco_msc then
      local orig = _G.MakeSimpleClass
      _G.__roco_msc = true
      
      function _G.MakeSimpleClass(name, parent, pool)
        local cls = orig(name, parent, pool)
        pcall(on_class, name, cls)
        pcall(sweep_pending)
        return cls
      end
    end
  end
  
  local ext_wrapped = false
  
  local function wrap_panelbase()
    if ext_wrapped then
      return true
    end
    local ok, base = pcall(function()
      return _G.NRCPanelBase
    end)
    if not ok or type(base) ~= "table" or type(base.Extend) ~= "function" or base.__roco_extwrap then
      return false
    end
    base.__roco_extwrap = true
    ext_wrapped = true
    local orig = base.Extend
    
    function base:Extend(name, ...)
      local cls = orig(self, name, ...)
      pcall(function()
        if type(name) == "string" and type(cls) == "table" then
          local h = target_of(name)
          if h then
            RD.pending[name] = cls
            sweep_pending()
          end
        end
      end)
      return cls
    end
    
    pcall(beacon, "R49.2: NRCPanelBase.Extend wrapped(\233\157\162\230\157\191\231\177\187\233\146\169\229\173\144\231\174\161\231\186\191)")
    pcall(flush)
    return true
  end
  
  local want_nrc_wrap = false
  
  local function wrap_nrcclass()
    if RD.nrc_done then
      return
    end
    pcall(function()
      local orig = _G.NRCClass
      if type(orig) == "function" then
        function _G.NRCClass(...)
          local cls = orig(...)
          
          pcall(on_class, "(NRCClass)", cls)
          pcall(sweep_pending)
          return cls
        end
        
        RD.nrc_done = true
      elseif type(orig) == "table" then
        local mt = getmetatable(orig)
        if mt and "function" == type(mt.__call) and not mt.__roco_nrc then
          local oc = mt.__call
          
          function mt:__call(...)
            local cls = oc(self, ...)
            pcall(on_class, "(NRCClass)", cls)
            pcall(sweep_pending)
            return cls
          end
          
          mt.__roco_nrc = true
          RD.nrc_done = true
        end
      end
    end)
  end
  
  local function scan_existing()
    local n = 0
    
    local function visit(t, from)
      if type(t) == "table" and type(t.className) == "string" then
        local h = target_of(t.className)
        if h then
          pcall(h, t)
        end
        n = n + 1
      end
    end
    
    pcall(function()
      for name, mod in pairs(package.loaded) do
        visit(mod, "loaded:" .. tostring(name))
        if type(mod) == "table" then
          for k, v in pairs(mod) do
            if type(v) == "table" then
              visit(v, "ld." .. tostring(name) .. "." .. tostring(k))
            end
          end
        end
      end
    end)
    pcall(function()
      for k, v in pairs(_G) do
        if type(v) == "table" then
          visit(v, "_G." .. tostring(k))
        end
      end
    end)
  end
  
  local function on_module(name, mod)
    RD.nreq = RD.nreq + 1
    if type(mod) ~= "table" then
      return
    end
    if "UnLuaEx" == name then
      wrap_unluaex()
    elseif "Core.NRCClass" == name then
      want_nrc_wrap = true
    elseif "NewRoco.Modules.Core.Scene.Actor.SceneNpc" == name then
      if not mod.__roco_chessdump then
        mod.__roco_chessdump = true
        local cd_seen = {}
        
        local function cd_dump(o, d)
          if type(o) ~= "table" or d <= 0 then
            return tostring(o)
          end
          local ps = {}
          for k, v in pairs(o) do
            ps[#ps + 1] = tostring(k) .. "=" .. cd_dump(v, d - 1)
          end
          return "{" .. table.concat(ps, ",") .. "}"
        end
        
        local function cd_line(self, tag)
          local sd = self.serverData
          if type(sd) ~= "table" then
            return
          end
          local base = sd.base or {}
          local nb = sd.npc_base or {}
          local at = sd.attrs or {}
          local bi = sd.npc_bonus_info
          local tdt = self.config and self.config.traverse_data_type
          pcall(beacon, string.format("CD[%s] cfg=%s actor=%s tdt=%s hp=%s/%s nat=%s mut=%s h=%s w=%s emo=%s", tag, tostring(nb.npc_cfg_id), tostring(base.actor_id), tostring(tdt), tostring(at.hp), tostring(at.hp_max), tostring(nb.nature), tostring(nb.mutation_type), tostring(nb.height), tostring(nb.weight), tostring(bi and bi.chess_emotion_id)))
          local key = tostring(base.actor_id)
          if bi and not cd_seen[key] then
            cd_seen[key] = true
            pcall(beacon, "CHESS " .. cd_dump(sd, 3))
          end
        end
        
        for _, cd_m in ipairs({
          "InitData",
          "UpdateHp",
          "UpdateHpMax"
        }) do
          local cd_orig = mod[cd_m]
          if type(cd_orig) == "function" then
            mod[cd_m] = function(self, ...)
              local a, b = cd_orig(self, ...)
              pcall(cd_line, self, cd_m)
              return a, b
            end
          end
        end
        pcall(beacon, "ChessDump: SceneNpc hooked")
      end
    elseif "Utils.NRCHotFixBeta1" == name then
      local orig = mod.RequireFile
      if orig and not mod.__roco_hf then
        mod.__roco_hf = true
        
        function mod.RequireFile(fname, ...)
          local m = orig(fname, ...)
          pcall(on_module, fname, m)
          return m
        end
      end
      local origrl = mod.ReloadFile
      if type(origrl) == "function" and not mod.__roco_hfrl then
        mod.__roco_hfrl = true
        
        function mod.ReloadFile(fname, ...)
          local m = origrl(fname, ...)
          if type(m) ~= "table" then
            m = package.loaded[fname]
          end
          pcall(on_module, fname, m)
          return m
        end
      end
    elseif not RD.ready and (tostring(name):find("MainUIModule", 1, true) or tostring(name):find("NRCPanelEnum", 1, true)) then
      RD.ready = true
    end
    local h = target_of(name)
    if h then
      RD.pending[tostring(name)] = mod
      sweep_pending()
    else
      local sn = tostring(name)
      if sn:find("RocoCamera", 1, true) or HAS_BASE and (sn:find("PetHUD", 1, true) or sn:find("CatchPet", 1, true)) then
        for k, v in pairs(mod) do
          if type(v) == "table" and type(v.className) == "string" then
            local h2 = target_of(v.className)
            if h2 then
              local ok, res = pcall(h2, v)
              if ok and res then
                RD.pending[tostring(v.className)] = nil
              end
            end
          end
        end
      end
    end
    if want_nrc_wrap then
      wrap_nrcclass()
    end
    if not ext_wrapped then
      wrap_panelbase()
    end
    if RD.ready and not CS.bound then
      cs_bind()
    end
  end
  
  for name, mod in pairs(package.loaded) do
    pcall(on_module, name, mod)
  end
  local orig_require = require
  
  function _G.require(name)
    local m = orig_require(name)
    pcall(on_module, name, m)
    return m
  end
  
  local function heal_hooks()
    if not RD.armed then
      return
    end
    pcall(function()
      for name, mod in pairs(package.loaded) do
        if type(mod) == "table" then
          local sn = tostring(name)
          if sn:find("RocoCamera", 1, true) or HAS_BASE and (sn:find("PetHUD", 1, true) or sn:find("CatchPet", 1, true)) then
            pcall(on_module, name, mod)
          end
        end
      end
    end)
  end
  
  local PUMP = {
    n = 0,
    hb = -1,
    exec = false
  }
  local PUMP_SELF = {
    GetWorld = function()
      local ok, w = pcall(function()
        return _G.UE4Helper.GetCurrentWorld()
      end)
      if ok and w then
        HU.world = w
        return w
      end
      return HU.world
    end
  }
  
  function PUMP:OnTick(dt)
    PUMP.n = PUMP.n + 1
    if 0 == PUMP.n % 90 then
      local stalled = RD.armed and RD.hb == PUMP.hb
      PUMP.hb = RD.hb
      if stalled ~= PUMP.exec then
        PUMP.exec = stalled
        beacon(stalled and "PUMP: \231\155\184\230\156\186tick\229\129\156\232\183\179 \226\134\146 UpdateManager\230\142\165\231\174\161\230\137\167\232\161\140" or "PUMP: \231\155\184\230\156\186tick\230\129\162\229\164\141 \226\134\146 \229\189\146\232\191\152", true)
        flush()
      end
      pcall(sweep_pending)
    end
    if 0 == PUMP.n % 300 then
      pcall(heal_hooks)
      if not ext_wrapped then
        pcall(wrap_panelbase)
      end
    end
    if PUMP.exec then
      pcall(hu_poll, PUMP_SELF)
      pcall(tick_extra, PUMP_SELF)
    end
  end
  
  function pump_register(force)
    if RD.pump_on and not force then
      return true
    end
    local um = _G.UpdateManager
    if type(um) == "table" and type(um.Register) == "function" then
      local ok = pcall(function()
        if force and type(um.UnRegister) == "function" then
          um:UnRegister(PUMP)
        end
        um:Register(PUMP)
      end)
      if ok then
        RD.pump_on = true
        beacon(force and "PUMP: \229\133\179\229\141\161\229\136\135\230\141\162\229\144\142\229\183\178\233\135\141\230\179\168\229\134\140UpdateManager" or "PUMP: \229\183\178\230\179\168\229\134\140\229\174\152\230\150\185UpdateManager\229\184\184\233\169\187\230\179\181", true)
        flush()
        return true
      end
    end
    return false
  end
  
  pump_register()
  scan_existing()
  if not ext_wrapped then
    wrap_panelbase()
  end
  
  local function pity_read()
    local ok, pi = pcall(function()
      return _G.DataModelMgr.PlayerDataModel:GetPlayerPetInfo()
    end)
    if ok and type(pi) == "table" and pi.pet_data ~= nil then
      return pi
    end
    return nil
  end
  
  local pity_n = 0
  local pity_seen = false
  local medal_dumped = false
  
  local function pity_tick()
    pity_n = pity_n + 1
    if 0 ~= pity_n % 180 then
      return
    end
    local pi = pity_read()
    if not pi then
      return
    end
    local s = tonumber(pi.pseudo_egg_shiny_cum_prob)
    local g = tonumber(pi.pseudo_egg_glass_cum_prob)
    local vs = pi.visit_remain_shiny_catch_times
    if not medal_dumped then
      medal_dumped = true
      pcall(function()
        local mi = pi.pet_medal_info
        local n = 0
        if type(mi) == "table" and "table" == type(mi.collection) then
          for _, rec in pairs(mi.collection) do
            if type(rec) == "table" and MEDAL_NAMES[rec.medal_conf_id] then
              for _, b in pairs(rec.buckets or {}) do
                for _, d in pairs(b.detail_list or {}) do
                  n = n + 1
                  local line = medal_pet_line(d.obtain_pet_gid or d.owner_id) or "[\232\131\140\229\140\133\230\156\170\230\137\190\229\136\176\232\175\165\231\178\190\231\129\181]"
                  beacon(string.format("MEDAL\230\140\129\230\156\137 %s(%d) %s %s", MEDAL_NAMES[rec.medal_conf_id], rec.medal_conf_id, tostring(d.obtain_pet_name), line), true)
                end
              end
            end
          end
        end
        if 0 == n then
          beacon("MEDAL\230\140\129\230\156\137: \230\151\160\228\189\147\229\158\139/\229\163\176\233\159\179\229\139\139\231\171\160\232\174\176\229\189\149", true)
        end
      end)
    end
    if not pity_seen then
      pity_seen = true
      PIT.shiny, PIT.glass = s, g
      if type(s) == "number" or type(g) == "number" then
        beacon(string.format("PITY base: \229\188\130\232\137\178=%s \231\130\171\229\189\169=%s \230\142\162\232\174\191\229\188\130\232\137\178\229\137\169%s", tostring(s), tostring(g), tostring(vs)), true)
      end
      return
    end
    if s ~= PIT.shiny then
      beacon(string.format("PITY \229\188\130\232\137\178\231\180\175\232\174\161 %s -> %s", tostring(PIT.shiny), tostring(s)), true)
      if type(s) ~= "number" or type(PIT.shiny) ~= "number" or s < PIT.shiny then
      end
      PIT.shiny = s
    end
    if g ~= PIT.glass then
      beacon(string.format("PITY \231\130\171\229\189\169\231\180\175\232\174\161 %s -> %s", tostring(PIT.glass), tostring(g)), true)
      if type(g) ~= "number" or type(PIT.glass) ~= "number" or g < PIT.glass then
      end
      PIT.glass = g
    end
  end
  
  if HAS_BASE then
    EXT.ticks[#EXT.ticks + 1] = pity_tick
    EXT.ticks[#EXT.ticks + 1] = medal_q_tick
  end
  local mods_on = {}
  for _, mname in ipairs({
    "InfoModsBase",
    "PeerGive",
    "AimAssist",
    "NoEncounter",
    "CrowdHide",
    "EnemyHP",
    "GatherStats",
    "HomeHelper",
    "ChessSweep",
    "AutoWatch",
    "FlowerSweep",
    "FriendAFK",
    "NatureView",
    "ExploreMap",
    "LegendaryFarm",
    "PetBag",
    "GatherMap",
    "FPSMonitor",
    "OwlTeleport",
    "HatchSkip"
  }) do
    local ok, err = pcall(function()
      local m = require("RocoMods." .. mname)
      if type(m) == "table" and type(m.init) == "function" then
        mods_on[mname] = m.init({
          beacon = beacon,
          show_tip = show_tip,
          flush = flush,
          ext = EXT
        }) == true
      end
    end)
    if not ok then
      local e = tostring(err):match("[^\r\n]+") or "?"
      pcall(beacon, "mod\229\138\160\232\189\189\229\164\177\232\180\165 " .. mname .. ": " .. e, true)
    end
  end
  pcall(keymap_load)
  local mod_list = {}
  for k, v in pairs(mods_on) do
    mod_list[#mod_list + 1] = k .. "=" .. (v and "on" or "off")
  end
  table.sort(mod_list)
  beacon(string.format("R52.0 installed(+FriendAFK\229\165\189\229\143\139\230\140\130\230\156\186): preloaded=%d classes=%d mods=%s", RD.nreq, RD.ncls, table.concat(mod_list, ",")), true)
  local WM = {fired = false, n = 0}
  
  local function wm_tick()
    WM.n = WM.n + 1
    if WM.fired or WM.n < 240 then
      return
    end
    WM.fired = true
    local ok, gc = pcall(function()
      return _G.GlobalConfig
    end)
    if ok and type(gc) == "table" then
      beacon(string.format("WM check: bDisableAccountInfoTopMark=%s bShowTopMark=%s", tostring(gc.bDisableAccountInfoTopMark), tostring(gc.bShowTopMark)))
    else
      beacon("WM check: _G.GlobalConfig \228\184\141\229\143\175\232\175\187", true)
    end
  end
  
  EXT.ticks[#EXT.ticks + 1] = wm_tick
  flush()
end, function(e)
  RK_FATAL = tostring(e) .. " | TB: " .. tostring(debug and debug.traceback and debug.traceback(tostring(e), 2) or "?")
  return RK_FATAL
end)
if not RK_OK then
  local RM_FALLBACK = (_G.ROCO_LOG_DIR or "C:/Users/WindH/Desktop/rocomods/log") .. "/rocomods.log"
  pcall(function()
    local f = io.open(RM_FALLBACK, "a")
    if f then
      f:write("RM FATAL: ", tostring(RK_FATAL), "\n")
      f:close()
    end
  end)
  pcall(function()
    os.execute("cmd /c echo RM_FATAL >> \"" .. RM_FALLBACK:gsub("/", "\\") .. "\"")
  end)
  pcall(function()
    UEPrintLog("[RocoMods] RM FATAL " .. tostring(RK_FATAL))
  end)
end
