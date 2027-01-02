# -*- coding: utf-8 -*-
"""探索地图 — 战争迷雾网页 (零依赖, 127.0.0.1:8765)

数据目录 Desktop/rocomods/exploremap/ (游戏内mod写入):
  map.jpg      10240x10240 官方全图 (px = (scene_cm - 306000/306000) / 49.8046875; 12-31 S6 北扩2瓦片)
  explored.txt "CELL 2000" + 每行 "cx,cy"   已点亮格子
  live.txt     "x,y,scene_res_id,expcount,radius"  实时位置+实测半径(~10Hz, x=0=不可用)
  pets.txt     每行 "x,y,bid,lv,mt,voice,weight,height,名字" 野宠(v2, ~10Hz, 空=不在大世界;
               旧版"x,y"兼容. mt bit1=炫彩 bit8=琉璃, &9=双牌. 体重g/身高cm→百分位服务端算)
  config.txt   radius= 仅作mod探针首值参考(半径实际由游戏内环形trace随动实测)
  reset.signal mod消费重置信号 (消费后本端删除或覆写"done", 本端轮询到即清)

扩展路由 (吃 rocomods 公共目录, 替代 RocoModConfig.exe):
  GET  /stats   汇总 log/CatchStats.txt + GatherStats.txt (屏蔽所有球; 粉尘/龙龙骰树状分组)
  GET  /cfg     读 config/ 四个mod配置 (AimFilter/ChessSweep/FlowerSweep/FriendAFK)
  POST /cfg     schema键行内原位替换保存(保留注释与未知键如 dice_pick/ball/rec_idx)
  POST /cfg/aim AimFilter 结构化保存 (rest筛选名+miss/autoon/clean_polluted/hit_stop/charge/gap/range,
                缺行=默认的键只在偏离默认时落行, 语义同旧RocoModConfig)
  POST /clean   scope=mod 清 rocomods/log+hunt.jsonl(形态计数)+petbag快照/放生记录;
                scope=crash 清游戏全部日志(NRC Saved Logs+Crashes+launcher log+crashqos)
  POST /opendir 打开 config/ 目录"""
import base64
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, unquote

# Windows前台窗口进程名检测(11-27优化task9): 服务端权威判游戏是否真前台.
# 引擎App:GetIsAppDeactivate实测不可靠, 网页focus/bgw又在切到第三方程序时失效;
# 直接问OS"当前前台窗口属于谁"=唯一真值. 每500ms后台线程写fg=1/0到FPSCtrl.txt供mod读.
_GAME_PROCS = ("nrc-win64-shipping.exe", "nrc.exe")  # 游戏进程名(白名单)
_fg_daemon_started = False

# 11-29: PyInstaller --windowed 下 sys.stdout/stderr 可能是 None, 裸 print 会 AttributeError
# 直接杀掉主线程进程(用户反馈"服务莫名其妙退出"的元凶之一). 统一走这个安全壳.
def _p(*a, **k):
    try:
        if sys.stdout is not None:
            print(*a, **k)
    except Exception:
        pass

HOME = os.path.expanduser("~")
# [多开v2] 工作树根(固定, 不随ACTIVE_ROOT重绑): rocomods/<uid>/ = 每uid完整工作树
ROCOROOT = os.path.join(HOME, "Desktop", "rocomods")
# [多开v2] 登录前兜底根 = example (exe启动播种; 12-31用户指令: 登录前没有uid直接读example,
# 根级不再有 config/log/exploremap 等散目录). WebSwitches=根级共享文件(全uid+登录前共用)
FALLBACK_ROOT = os.path.join(ROCOROOT, "example")
DATA = os.path.join(FALLBACK_ROOT, "exploremap")
MAP = os.path.join(DATA, "map.jpg")
F_EXP = os.path.join(DATA, "explored.txt")
F_LIVE = os.path.join(DATA, "live.txt")
F_PETS = os.path.join(DATA, "pets.txt")
F_KN = os.path.join(DATA, "knights.txt")
F_DICE = os.path.join(DATA, "dice.txt")
F_PEOPLE = os.path.join(DATA, "people.txt")
F_ME = os.path.join(DATA, "me.txt")
F_SIG = os.path.join(DATA, "reset.signal")
LOGS = os.path.join(FALLBACK_ROOT, "log")
CFGDIR = os.path.join(FALLBACK_ROOT, "config")
F_CATCH = os.path.join(LOGS, "CatchStats.txt")
F_GATHER = os.path.join(LOGS, "GatherStats.txt")
F_GATHERMAP = os.path.join(FALLBACK_ROOT, "gather", "gather.txt")
F_GLIVE = os.path.join(FALLBACK_ROOT, "gather", "live.txt")
F_GCOL = os.path.join(FALLBACK_ROOT, "gather", "collected.txt")
# tp_cmd.json=网页→Lua 传送指令(单消费), tp_result.json=Lua回执
F_OWLLIVE = os.path.join(FALLBACK_ROOT, "owls", "live.json")
F_OWLTP = os.path.join(FALLBACK_ROOT, "owls", "tp_cmd.json")
F_OWLTR = os.path.join(FALLBACK_ROOT, "owls", "tp_result.json")
# 网页开关组(WebSwitches.txt: 各mod Lua ~1秒轮询施加; WebAck.txt: 赠送结果回执;
# Nature.txt: NatureView战斗敌方顶部横条数据; FPSMon.txt: FPSMonitor帧率上报(仅mod写);
# FPSCtrl.txt: 网页独占写bgfps/bgw/fg, 与FPSMon.txt物理隔离消除双进程读写竞态)
F_WEBSW = os.path.join(ROCOROOT, "WebSwitches.txt")  # [多开v2] 根级共享文件(dock全局开关不按uid隔离)
F_ACK = os.path.join(CFGDIR, "WebAck.txt")
F_NATURE = os.path.join(CFGDIR, "Nature.txt")
F_FPSMON = os.path.join(CFGDIR, "FPSMon.txt")
F_FPSCTRL = os.path.join(CFGDIR, "FPSCtrl.txt")
F_FST = os.path.join(LOGS, "FriendState.txt")
F_PRESET = os.path.join(DATA, "preset.json")
PSET_CFG = os.path.join(DATA, "preset_cfg")  # 常用一键设置的配置快照(config/*.txt拷贝)
PORT = 8765
CM_PER_PX = 49.8046875
BASE_X, BASE_Y = 306000.0, 306000.0
# mod管理: 清单+pak库内嵌exe(bank/, PyInstaller --add-data), 开关=游戏mods目录文件为准
if getattr(sys, "_MEIPASS", None):
    _Z = sys._MEIPASS
    BANK = os.path.join(sys._MEIPASS, "bank")
    ICONDIR = os.path.join(sys._MEIPASS, "peticons")
    GICONDIR = os.path.join(sys._MEIPASS, "gathericons")
    NMARKDIR = os.path.join(sys._MEIPASS, "naturemarks")
    GATHER_JSON = os.path.join(sys._MEIPASS, "gather_map.json")
    OWLS_JSON = os.path.join(sys._MEIPASS, "owls.json")
    ASSETS = os.path.join(sys._MEIPASS, "assets")
    FAVICON = os.path.join(sys._MEIPASS, "icon.ico")
    EMBED_MAP = os.path.join(sys._MEIPASS, "map_16k.jpg")
else:
    _Z = os.path.dirname(os.path.abspath(__file__))
    BANK = os.path.join(_Z, "bank")
    ICONDIR = os.path.join(_Z, "peticons")
    GICONDIR = os.path.join(_Z, "gathericons")
    NMARKDIR = os.path.join(_Z, "naturemarks")
    GATHER_JSON = os.path.join(_Z, "gather_map.json")
    OWLS_JSON = os.path.join(_Z, "owls.json")
    ASSETS = os.path.join(_Z, "assets")
    FAVICON = os.path.join(_Z, "icon.ico")
    EMBED_MAP = os.path.join(_Z, "_maptex", "map_16k.jpg")
ALERT_MP3 = os.path.join(ASSETS, "alert.mp3")
F_MODSJSON = os.path.join(BANK, "mods.json")
PAKS_DIR = BANK
# 游戏根路径用户可改(mod管理标题栏), 存%APPDATA%\RocoModManager(用户指令"存到application里面")
_APPDATA = os.environ.get("APPDATA") or os.path.join(HOME, "AppData", "Roaming")
F_GAMEDIR = os.path.join(_APPDATA, "RocoModManager", "gamedir.txt")

# petinfo.json: id -> [icon_stem, w_low, w_high, h_low, h_high, 名字, 生命,速度,物防,魔防,物攻,魔攻]
# (前5=旧版字段体重g/身高cm个体百分位用; 5+=中文名+六维种族值, 六维饼用, gen_petinfo.py生成)
def _load_petinfo():
    try:
        with open(os.path.join(BANK, "..", "petinfo.json"), "r", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}
PETINFO = _load_petinfo()

# 图鉴体型标准(由 精灵图鉴体型标准.csv 导出): id -> [小不点有效上限g, 大块头有效下限g, 体重下限g, 体重上限g]
# 大块头=w>=wg(整克) / 小不点=w<=wl(整克); 缺项(如无有效体重范围)不列入
def _load_pet_size_std():
    try:
        with open(os.path.join(BANK, "..", "pet_size_std.json"), "r", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}
PET_SIZE_STD = _load_pet_size_std()

# PETBASE_CONF.json (conf_json官方表, exe内嵌): 进化链构建用(自瞄筛选页点名字=填整条进化链)
def _load_petbase():
    # exe内嵌=_MEIPASS根; 开发跑=zoom/conf_json
    for d in (os.path.join(BANK, ".."), os.path.join(_Z, "conf_json")):
        try:
            with open(os.path.join(d, "PETBASE_CONF.json"), "r", encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            continue
    return {"rows": []}

# 名字 → 整条进化链: 只走合法行(legal_petbase==1, 模板/BUFF宠/变体行全排除),
# 双向walk evolution_pet_id(前向=进化后, 反向=谁进化成它), stage+id排序=进化顺序.
# 懒构建缓存(2.8MB只在首次/evo请求解析一次); 同名取第一条链(变体同名同链).
_EVO = None
_N2STEM = {}
def evo_chain(name):
    # 返回 {"chain":[进化顺序名...], "root":链头名, "stem":链头icon stem} 或 None(查无)
    global _EVO, _N2STEM
    if _EVO is None:
        rows = {}
        for r in _load_petbase().get("rows", []):
            if r.get("legal_petbase") == 1:
                rows[str(r["id"])] = r
        fwd, nm = {}, {}
        for i, r in rows.items():
            v = PETINFO.get(i)
            if v:
                nm[i] = v[5]
            # [S6 12-31] 双字段合并walk:
            #   evolution_pet_id = 逐级目标id(老数据); pet_evolution_id = 设计线组号
            #   (S6新宠老字段=None; 线号非目标id — 线32成员=护主犬+音速犬实证) →
            #   同线成员互连成链
            for t in (r.get("evolution_pet_id") or []):
                t = str(t)
                if t in rows:
                    fwd.setdefault(i, []).append(t)
        # 设计线并查集: 宠可属多条线(小灵面=[27,217] 分叉变异), 共享任一线id
        # 即同链(传递闭包) — 组号拼接会把桥接宠拆成两组(实测灵面家族分裂)
        lparent = {}

        def lfind(x):
            lparent.setdefault(x, x)
            while lparent[x] != x:
                lparent[x] = lparent[lparent[x]]
                x = lparent[x]
            return x

        pet_lines = {}
        for i, r in rows.items():
            ids = [str(x) for x in (r.get("pet_evolution_id") or [])
                   if str(x).isdigit()]
            if not ids:
                continue
            for x in ids[1:]:
                ra, rb = lfind(ids[0]), lfind(x)
                if ra != rb:
                    lparent[ra] = rb
            pet_lines[i] = ids
        groups = {}
        for i, ids in pet_lines.items():
            groups.setdefault(lfind(ids[0]), []).append(i)
        for members in groups.values():
            if len(members) < 2:
                continue
            for i in members:
                for j in members:
                    if i != j and j not in fwd.get(i, []):
                        fwd.setdefault(i, []).append(j)
        bwd = {}
        for i, ts in fwd.items():
            for t in ts:
                bwd.setdefault(t, []).append(i)
        # 连通分量 → 同名归并: S6变体数据行(不同id同名, 鸭吉吉x6/暗影灵面x2等)
        # 各带独立设计线 → 结构上不连通, 按名字归并(同名=同物种=用户视角同链)
        comps = {}
        for i in rows:
            seen = {i}
            stack = [i]
            while stack:
                x = stack.pop()
                for y in fwd.get(x, []) + bwd.get(x, []):
                    if y not in seen:
                        seen.add(y)
                        stack.append(y)
            comps.setdefault(min(seen), set()).update(seen)
        byname = {}
        for root, mem in comps.items():
            for m in mem:
                n = (rows.get(m) or {}).get("name") or nm.get(m)
                if n:
                    byname.setdefault(n, set()).add(root)
        for n, roots in list(byname.items()):
            if len(roots) > 1:
                allm = set()
                for r2 in roots:
                    allm |= comps.get(r2, set())
                merged = min(allm)
                for r2 in roots:
                    if r2 != merged:
                        comps[merged] |= comps.pop(r2, set())
        _EVO = {}
        for root, mem in comps.items():
            names = []
            for m in sorted(mem, key=lambda m: (rows[m].get("stage") or 1, int(m))):
                n = (rows.get(m) or {}).get("name") or nm.get(m)
                if n and n not in names:
                    names.append(n)
            if names:
                head = names[0]
                stem = ""
                for m in sorted(mem, key=lambda m: (rows[m].get("stage") or 1, int(m))):
                    v = PETINFO.get(m)
                    if v and nm.get(m):
                        stem = v[0]
                        break
                rec = {"chain": names, "root": head, "stem": stem}
                for n2 in names:  # 全成员名都索引到同一条链记录, 查中间形态也能拿到链头
                    _EVO.setdefault(n2, rec)
        for i, v in PETINFO.items():
            if v[5] and v[5] not in _N2STEM:
                _N2STEM[v[5]] = v[0]
    hit = _EVO.get(name or "")
    if hit:
        return hit
    if name:
        return {"chain": [name], "root": name, "stem": _N2STEM.get(name, "")}
    return None

# PetBag精灵背包: Lua端全宠快照(rocomods/petbag/) + 网页手动放生指令下发.
# 技能中文名(conf_json官方表, exe内嵌)给背包详情用
PETBAG_DIR = os.path.join(FALLBACK_ROOT, "petbag")
F_BAGSNAP = os.path.join(PETBAG_DIR, "pets_full.json")
F_BAGCMD = os.path.join(PETBAG_DIR, "release_cmd.json")
F_BAGRES = os.path.join(PETBAG_DIR, "release_result.json")
F_BAGAUTO = os.path.join(PETBAG_DIR, "auto_rules.json")  # 容量自动放生规则(Lua每10s读)
XGART = os.path.join(HOME, "Desktop", "rocomods", "xgart")  # Pet1024立绘webp(磁盘伺服不进exe)

# ---- [多开v2] 全工作树按uid隔离 ----
_ACTIVE_UID = None


def _apply_active_root(uid, quiet=False):
    """pending uid → 全部数据目录常量重绑到 rocomods/<uid>/ (工作树根).
    所有读取点都是运行时取模块全局 → 重绑后立即跟随; 未登录(_ACTIVE_UID=None)=example兜底根.
    quiet=True 静默(_push_root高频切换用). 刻意不在重绑清单: XGART(用户自备立绘) = 共享不隔离."""
    global DATA, MAP, F_EXP, F_LIVE, F_PETS, F_KN, F_DICE, F_PEOPLE, F_ME, F_SIG
    global F_PRESET, PSET_CFG, HUNT_PATH, LOGS, F_CATCH, F_GATHER, F_FST
    global CFGDIR, F_ACK, F_NATURE, F_FPSMON, F_FPSCTRL
    global F_GATHERMAP, F_GLIVE, F_GCOL, F_OWLLIVE, F_OWLTP, F_OWLTR
    global PETBAG_DIR, F_BAGSNAP, F_BAGCMD, F_BAGRES, F_BAGAUTO, _ACTIVE_UID
    global F_WEBSW
    if not uid or uid == _ACTIVE_UID:
        return
    root = os.path.join(ROCOROOT, uid)
    DATA = os.path.join(root, "exploremap")
    MAP = os.path.join(DATA, "map.jpg")
    F_EXP = os.path.join(DATA, "explored.txt")
    F_LIVE = os.path.join(DATA, "live.txt")
    F_PETS = os.path.join(DATA, "pets.txt")
    F_KN = os.path.join(DATA, "knights.txt")
    F_DICE = os.path.join(DATA, "dice.txt")
    F_PEOPLE = os.path.join(DATA, "people.txt")
    F_ME = os.path.join(DATA, "me.txt")
    F_SIG = os.path.join(DATA, "reset.signal")
    F_PRESET = os.path.join(DATA, "preset.json")
    PSET_CFG = os.path.join(DATA, "preset_cfg")
    HUNT_PATH = os.path.join(DATA, "hunt.jsonl")
    LOGS = os.path.join(root, "log")
    F_CATCH = os.path.join(LOGS, "CatchStats.txt")
    F_GATHER = os.path.join(LOGS, "GatherStats.txt")
    F_FST = os.path.join(LOGS, "FriendState.txt")
    CFGDIR = os.path.join(root, "config")
    F_WEBSW = os.path.join(CFGDIR, "WebSwitches.txt")  # [多开v2] 开关按uid隔离(12-31晚用户指令)
    F_ACK = os.path.join(CFGDIR, "WebAck.txt")
    F_NATURE = os.path.join(CFGDIR, "Nature.txt")
    F_FPSMON = os.path.join(CFGDIR, "FPSMon.txt")
    F_FPSCTRL = os.path.join(CFGDIR, "FPSCtrl.txt")
    F_GATHERMAP = os.path.join(root, "gather", "gather.txt")
    F_GLIVE = os.path.join(root, "gather", "live.txt")
    F_GCOL = os.path.join(root, "gather", "collected.txt")
    F_OWLLIVE = os.path.join(root, "owls", "live.json")
    F_OWLTP = os.path.join(root, "owls", "tp_cmd.json")
    F_OWLTR = os.path.join(root, "owls", "tp_result.json")
    PETBAG_DIR = os.path.join(root, "petbag")
    F_BAGSNAP = os.path.join(PETBAG_DIR, "pets_full.json")
    F_BAGCMD = os.path.join(PETBAG_DIR, "release_cmd.json")
    F_BAGRES = os.path.join(PETBAG_DIR, "release_result.json")
    F_BAGAUTO = os.path.join(PETBAG_DIR, "auto_rules.json")
    _ACTIVE_UID = uid
    for d in (DATA, LOGS, CFGDIR, os.path.join(root, "gather"),
              os.path.join(root, "owls"), PETBAG_DIR):
        try:
            os.makedirs(d, exist_ok=True)
        except OSError:
            pass
    # Lua无mkdir: uid树的petbag/owls/exploremap目录已由上面建好; 探索地图默认config.txt
    try:
        cfg = os.path.join(DATA, "config.txt")
        if not os.path.exists(cfg):
            with open(cfg, "w", encoding="utf-8") as f:
                f.write("# 探索地图配置\r\n# radius= 仅作游戏内探针首值参考; 点亮半径由游戏内环形trace随动实测并写入live.txt\r\nradius=3000\r\n")
    except OSError:
        pass
    # 常用一键设置快照内嵌(pset/preset.json + pset/preset_cfg/*.txt), 每个uid树首切补齐
    bundled_pset = os.path.join(_Z, "pset")
    if os.path.isdir(bundled_pset):
        bpj = os.path.join(bundled_pset, "preset.json")
        if os.path.isfile(bpj) and not os.path.isfile(F_PRESET):
            try:
                shutil.copyfile(bpj, F_PRESET)
            except OSError:
                pass
        bpc = os.path.join(bundled_pset, "preset_cfg")
        if os.path.isdir(bpc):
            try:
                os.makedirs(PSET_CFG, exist_ok=True)
                for fn in os.listdir(bpc):
                    dst = os.path.join(PSET_CFG, fn)
                    if not os.path.isfile(dst):
                        try:
                            shutil.copyfile(os.path.join(bpc, fn), dst)
                        except OSError:
                            pass
            except OSError:
                pass
    # (自动放生默认关只在exe启动时做一次 _reset_bagauto_all — 曾误挂在此: 每次根切换
    #  含网页看其它账号的250ms轮询push/pop都强制en=false → 开了也白开, 12-31用户报失效)
    if not quiet:
        _p(f"[多开] 数据根已切到 rocomods/{uid}/")


def _reset_bagauto_file(fp):
    # 单个auto_rules.json: en不精确等于false一律改写false, 规则保留
    try:
        if os.path.isfile(fp):
            with open(fp, "r", encoding="utf-8") as f:
                ar = json.load(f)
            if not isinstance(ar, dict):
                ar = {"en": False, "rules": []}
            if not isinstance(ar.get("rules"), list):
                ar["rules"] = []
        else:
            ar = {"en": False, "rules": []}
        if ar.get("en") is not False:
            ar["en"] = False
            with open(fp, "w", encoding="utf-8") as f:
                json.dump(ar, f, ensure_ascii=False)
    except (OSError, ValueError):
        pass


def _reset_bagauto_all():
    # 容量自动放生每次exe启动默认关(11-25用户指定): 兜底树 + 全部uid树各一次.
    # 只在main启动调用 — 绝不挂进 _apply_active_root (push/pop高频切换会反复kill en)
    _reset_bagauto_file(F_BAGAUTO)
    try:
        for d in os.listdir(ROCOROOT):
            fp = os.path.join(ROCOROOT, d, "petbag", "auto_rules.json")
            if os.path.isdir(os.path.join(ROCOROOT, d)) and os.path.isfile(fp):
                _reset_bagauto_file(fp)
    except OSError:
        pass


_ROOT_LOCK = threading.Lock()
_SAVED_ACTIVE = None


def _push_root(uid):
    """[多开v2] 请求级数据根切换: /data?uid= /cfg/web?uid= 按网页所选账号读/写其工作树.
    锁保护防并发串扰(ThreadingHTTPServer); 读完 _pop_root 恢复活跃根. quiet=不刷日志."""
    global _SAVED_ACTIVE
    _ROOT_LOCK.acquire()
    _SAVED_ACTIVE = _ACTIVE_UID
    try:
        if uid and uid != _ACTIVE_UID:
            _apply_active_root(uid, quiet=True)
    except Exception:
        pass


def _pop_root():
    global _SAVED_ACTIVE
    try:
        if _SAVED_ACTIVE is not None and _SAVED_ACTIVE != _ACTIVE_UID:
            _apply_active_root(_SAVED_ACTIVE, quiet=True)
    except Exception:
        pass
    finally:
        _SAVED_ACTIVE = None
        _ROOT_LOCK.release()


def pick_folder():
    """[多开v2] 原生文件夹选择对话框(阻塞直到用户选择/取消); 返回绝对路径或None.
    浏览器网页拿不到绝对路径, 由exe侧弹原生框; topmost保证不被浏览器压住."""
    try:
        import tkinter as tk
        from tkinter import filedialog
        root = tk.Tk()
        root.withdraw()
        root.attributes("-topmost", True)
        root.focus_force()
        try:
            path = filedialog.askdirectory(
                title="选择游戏根目录 (须包含 Win64\\NRC\\Content\\Paks)")
        finally:
            root.destroy()
        return path or None
    except Exception:
        return None


def _view_uid(path):
    """[多开v2] 从请求query取uid(网页所选账号); 无=活跃根"""
    qu = dict(kv.split("=", 1) for kv in urlparse(path).query.split("&") if "=" in kv)
    return qu.get("uid") or None


_SKILLS = None
def skill_name(sid):
    global _SKILLS
    if _SKILLS is None:
        _SKILLS = {}
        for d in (os.path.join(BANK, ".."), os.path.join(_Z, "conf_json")):
            try:
                with open(os.path.join(d, "SKILL_CONF_zhCN_loc.json"), "r",
                          encoding="utf-8") as f:
                    _SKILLS = json.load(f)
                break
            except (OSError, ValueError):
                continue
    return (_SKILLS or {}).get(str(sid)) or ""


_ATTRCN = {79: "生命", 80: "物攻", 81: "魔攻", 82: "物防", 83: "魔防", 84: "速度"}
_PB = None   # base id -> {"races":[生命,物攻,魔攻,物防,魔防,速度], "evo":[下一形态id]}
_NAT = None  # nature id -> {"pn","pp","nn","np"} 性格增减属性+百分比(proportion/100)
_EVO_END = {}


def _pb_load():
    global _PB, _NAT
    if _PB is not None:
        return
    _PB, _NAT = {}, {}
    for r in _load_petbase().get("rows", []):
        try:
            _PB[int(r["id"])] = {
                "races": [r.get("hp_max_race") or 0, r.get("phy_attack_race") or 0,
                          r.get("spe_attack_race") or 0, r.get("phy_defence_race") or 0,
                          r.get("spe_defence_race") or 0, r.get("speed_race") or 0],
                "evo": [int(x) for x in (r.get("evolution_pet_id") or [])],
            }
        except (TypeError, ValueError, KeyError):
            continue
    try:
        with open(os.path.join(_Z, "conf_json", "NATURE_CONF.json"), encoding="utf-8") as f:
            for r in json.load(f).get("rows", []):
                _NAT[int(r["id"])] = {
                    "pn": _ATTRCN.get(r.get("positive_effect") or 0, ""),
                    "nn": _ATTRCN.get(r.get("negative_effect") or 0, ""),
                    "pp": round((r.get("positive_effect_proportion") or 0) / 100.0, 1),
                    "np": round((r.get("negative_effect_proportion") or 0) / 100.0, 1),
                }
    except (OSError, ValueError):
        pass


def _final_base(b):
    # 进化链末端(最高形态); 分支取存在的第一条, 环/缺行安全停
    seen = set()
    while b in _PB and b not in seen:
        seen.add(b)
        nxt = next((x for x in _PB[b]["evo"] if x in _PB), None)
        if not nxt:
            break
        b = nxt
    return b


_bag_c = {"p": None, "m": None, "v": None}


def _enrich_bag(snap):
    # 背包快照富化(技能名/种族值/进化链/性格): 只依赖 snap 内容 + 静态配置表 →
    # 同一份快照富化结果恒定, 可安全按 mtime 缓存(11-27优化).
    if not snap:
        return snap
    _pb_load()
    for sp in snap.get("pets", []):
        v = PETINFO.get(str(sp.get("base") or ""))
        sp["stem"] = v[0] if v else ""
        sp["skills"] = [skill_name(i) for i in (sp.get("sk") or [])]
        try:
            b = int(sp.get("base") or 0)
        except (TypeError, ValueError):
            b = 0
        row = _PB.get(b)
        sp["races"] = row["races"] if row else []
        fb = _EVO_END.get(b)
        if fb is None:
            fb = _final_base(b)
            _EVO_END[b] = fb
        frow = _PB.get(fb)
        sp["fraces"] = frow["races"] if frow else []
        fv = PETINFO.get(str(fb))
        sp["fname"] = fv[5] if fv else ""
        sp["npct"] = _NAT.get(int(sp.get("nat_id") or 0)) or None
    return snap


def read_bag():
    mt, snap = 0, None
    try:
        mt = os.path.getmtime(F_BAGSNAP)
    except OSError:
        pass
    # res(放生回执)每次读 — 与快照解耦, 保证放生后立刻可见
    try:
        with open(F_BAGRES, "r", encoding="utf-8") as f:
            res = json.load(f)
    except (OSError, ValueError):
        res = None
    if mt == _bag_c["m"] and _bag_c["p"] == F_BAGSNAP:
        return {"snap": _bag_c["v"], "mt": mt, "res": res}
    try:
        with open(F_BAGSNAP, "r", encoding="utf-8") as f:
            snap = json.load(f)
    except (OSError, ValueError):
        snap = None
    snap = _enrich_bag(snap)
    _bag_c["v"] = snap
    _bag_c["m"] = mt
    _bag_c["p"] = F_BAGSNAP
    return {"snap": snap, "mt": mt, "res": res}


def read_owl_live():
    try:
        with open(F_OWLLIVE, "r", encoding="utf-8") as f:
            d = json.load(f)
        try:
            d["stale"] = 1 if time.time() - os.path.getmtime(F_OWLLIVE) > 75 else 0  # mod 20s 心跳, 留 3 次余量
        except OSError:
            d["stale"] = 1
        return d
    except (OSError, ValueError):
        return {"ts": 0, "stale": 1, "list": []}


def owl_tp(cid, wm=None, entry=None):
    """网页传送指令 → tp_cmd.json (OwlTeleport.lua 单消费+60s过期).

    cid = OWL_SANCTUARY_CONF.id(庇护所content id, mod据此在运行时反查真正的
    world map entry id); wm/entry = WORLD_MAP_CONF.id 兜底, mod查不到时直接用。
    """
    try:
        c = int(cid)
    except (TypeError, ValueError):
        return "cid 非法"
    if not (1 <= c <= 4000000000):
        return "cid 越界"
    e = 0
    for v in (wm, entry):
        try:
            iv = int(v)
        except (TypeError, ValueError):
            continue
        if 1 <= iv <= 4000000000:
            e = iv
            break
    cmd = {"id": "%d-%d" % (int(time.time() * 1000), c), "ts": int(time.time()),
           "cid": c, "entry": e}
    try:
        os.makedirs(os.path.dirname(F_OWLTP), exist_ok=True)
        with open(F_OWLTP, "w", encoding="utf-8") as f:
            json.dump(cmd, f)
    except OSError as ex:
        return "写入失败: %s" % ex
    return None


def bag_release(pets):
    # 盒宠也放行(官方PetWarehouse放生走同一条ZonePetFreeReq链, 11-25用户指令)
    try:
        mt = os.path.getmtime(F_BAGSNAP)
        with open(F_BAGSNAP, "r", encoding="utf-8") as f:
            snap = json.load(f)
    except (OSError, ValueError):
        return "快照不可读(游戏没开?)"
    if time.time() - mt > 30:
        return "快照过期(>30s), 刷新背包面板重试"
    by_gid = {}
    for sp in snap.get("pets", []):
        by_gid[sp.get("gid")] = sp
    out = []
    for q in pets:
        if not isinstance(q, dict):
            continue
        sp = by_gid.get(q.get("gid"))
        if sp is None:
            return "有精灵已不在快照里, 刷新背包重试"
        nm = sp.get("nick") or sp.get("sp") or "?"
        if any(f in ("异色", "炫彩") for f in (sp.get("forms") or [])):
            return "保护: " + nm + " 是异色/炫彩, 不可放生"
        if sp.get("mark"):
            return "保护: " + nm + " 带收藏标记, 不可放生"
        if sp.get("cf") != 1:
            return nm + " 被锁/标记/队伍占用, 官方门不放"
        if (q.get("nick") or "") != (sp.get("nick") or "") \
                or int(q.get("base") or 0) != int(sp.get("base") or 0) \
                or int(q.get("lv") or 0) != int(sp.get("lv") or 0):
            return "指纹不符(面板数据过期), 刷新背包重试"
        out.append({"gid": sp.get("gid"), "nick": sp.get("nick") or "",
                    "name": nm, "base": sp.get("base"), "lv": sp.get("lv")})
    if not out:
        return "空列表"
    cmd = {"id": str(int(time.time() * 1000)), "ts": int(time.time()), "pets": out}
    try:
        with open(F_BAGCMD, "w", encoding="utf-8") as f:
            json.dump(cmd, f, ensure_ascii=False)
    except OSError as e:
        return str(e)
    return ""

# 网页关闭联动退出: /data每250ms轮询=页面心跳, 超时未见=标签页已关→服务自退.
# 11-29用户反馈"服务莫名其妙退出": 15s太激进 —— 浏览器后台标签被节流/系统休眠/锁屏/
# WS短暂断开都会让LAST_SEEN停更超过15s, watchdog误杀服务. 放宽到90s(仍能覆盖真关页的情况).
# None=还没见过页面 (watchdog不武装, 服务端单跑/调试时不自杀).
LAST_SEEN = None
PAGE_TIMEOUT = 90

# 版本握手(11-28): 页面JS嵌__BUILD_ID__, /data带build字段; 旧标签连上新exe时
# 自动reload一次, 根绝"浏览器旧标签跑旧页面JS"这类问题(缩放/闪/卡三次踩坑).
BUILD_ID = time.strftime("%m%d-%H%M") + "-" + str(os.getpid() % 10000)


HTML = """<!DOCTYPE html>
<html lang="zh">
<head>
<meta charset="utf-8">
<title>洛克王国 · 探索地图</title>
<link rel="icon" href="/favicon.ico" type="image/x-icon">
<style>
  :root{
    --bg:#070b12;
    --glass:rgba(11,17,26,.95);
    --glass2:rgba(16,24,36,.72);
    /* 11-29性能: 常驻小胶囊(otg/dstat/owlFab/dock 共12+个)用近实底, 不叠 backdrop-filter.
       它们悬在每帧重绘 canvas 之上, 层数多; 面积小+底下列是深色画布, .82 与模糊观感几乎无差. */
    --glass3:rgba(13,20,30,.82);
    /* 11-29用户: 卡顿不可接受 —— 全站不叠 backdrop-filter.
       面板用半透明 .78(无blur): 纯 alpha 混合是合成器常规操作, 性能开销可忽略,
       既有"能看到背后地图"的透气感, 又不会像毛玻璃那样每帧全屏重采样. */
    --panel:rgba(13,19,29,.78);
    --line:rgba(148,184,222,.10);
    --line2:rgba(148,184,222,.22);
    --tx:#e9f2fb; --tx2:#9cb3ca; --tx3:#617d97;
    --ac:#3fd6c8; --ac2:#6fe3d7; --acdim:rgba(63,214,200,.13);
    --gold:#ffd166; --danger:#ff6b5e; --ok:#63d7a0;
  }
  html,body{margin:0;height:100%;background:var(--bg);overflow:hidden;
      font-family:"Microsoft YaHei","PingFang SC",sans-serif;color:var(--tx);
      -webkit-font-smoothing:antialiased}
  body{animation:pagein .45s ease}
  @keyframes pagein{from{opacity:0}to{opacity:1}}
  @keyframes bardrop{from{opacity:0;transform:translateY(-10px)}to{opacity:1;transform:none}}
  /* ===== 顶栏(已删: 信息chips迁底部dock左右侧) ===== */
  .tbtn{padding:6px 15px;border:1px solid var(--line);border-radius:17px;background:rgba(24,35,51,.55);
      color:var(--tx);font-size:13px;cursor:pointer;transition:.15s}
  .tbtn:hover{background:rgba(42,60,84,.7);border-color:var(--line2);transform:translateY(-1px)}
  .tbtn.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2)}
  .tbtn2{padding:6px 12px;border:1px solid transparent;border-radius:17px;background:transparent;
      color:var(--tx3);font-size:12px;cursor:pointer;transition:.15s}
  .tbtn2:hover{color:var(--tx);background:rgba(42,60,84,.55)}
  .bsep{width:1px;height:18px;background:var(--line);margin:0 3px;flex:none}
  .bsep.push{margin-left:auto}
  #reset{padding:6px 15px;border:1px solid rgba(255,107,94,.4);border-radius:17px;background:rgba(255,107,94,.07);
      color:#ff9d92;font-size:13px;cursor:pointer;transition:.15s}
  #reset:hover{background:rgba(255,107,94,.16);border-color:rgba(255,107,94,.65)}
  /* ===== 狩猎小面板(默认在精灵探测列表右侧, 可拖动; 列表开合时跟随±280px) ===== */
  #hpanel,#rpanel,#fpsbox{position:fixed;top:12px;left:292px;z-index:12;min-width:186px;padding:8px 14px 10px;
      border:1px solid var(--line2);border-radius:10px;background:var(--panel);
      box-shadow:0 10px 30px rgba(0,0,0,.35);display:none;cursor:move;user-select:none;
      transition:transform .28s ease,opacity .2s ease}
  /* 11-28 掉帧优化: 让位位移从 left/top 过渡改 transform(合成器推层, 不触 layout).
     11-29: 全站已无 backdrop-filter, 原来"拖拽期摘 blur"的补丁随之失效, 已移除(拖拽仅关 transition). */
  #hpanel.dragging,#rpanel.dragging,#fpsbox.dragging{transition:none}
  #hpanel.open,#rpanel.open,#fpsbox.open{display:block}
  #hptitle,#rptitle,#fptitle{font-size:11px;color:var(--tx3);letter-spacing:1.5px;margin-bottom:4px}
  #rptitle b{color:var(--tx2);font-weight:600;margin-left:6px;letter-spacing:0}
  /* 12-01晚用户: 启用状态推到标题行最右, 已启用=绿字/未启用=黄字 */
  #rptitle{display:flex;align-items:baseline;justify-content:space-between}
  #rpon.on{color:#7bd88f}
  #rpon.off{color:#ffe08a}
  .hrow{display:flex;align-items:baseline;gap:8px;line-height:2.2;font-size:12px;color:var(--tx2)}
  .hrow span{color:var(--tx3)}
  .hrow b{color:var(--gold);font-size:16px;font-weight:600;margin-left:auto;min-width:2ch;text-align:right}
  .hrow i{font-style:normal;color:var(--tx3);font-size:11px;min-width:5ch}
  /* 预留状态浮窗: 命中=绿字 有 / 未出=红字 没有 (用户11-14定稿) */
  .rsvrow{display:flex;align-items:baseline;gap:8px;line-height:2.2;font-size:12px;color:var(--tx2)}
  .rsvrow span{color:var(--tx2);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-width:0}
  .rsvrow b{margin-left:auto;font-size:13px;font-weight:600;min-width:2.5ch;text-align:right}
  .rsvrow .rsvext{color:#8ea3bd;margin-left:6px;font-size:11px;font-style:normal;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
  #rlist .rwrap{background:rgba(17,24,36,.55);border:1px solid rgba(80,110,150,.25);border-radius:10px;padding:7px 10px 8px;margin:8px 0}
  #rlist .rhint{font-size:11px;color:#7fb0e8;margin:0 0 4px;font-variant-numeric:tabular-nums}
  #rlist .rhint:empty{display:none}
  .vchip{display:inline-block;padding:2px 10px;border-radius:999px;font-size:11px;line-height:16px;cursor:pointer;user-select:none;border:1px solid var(--line);color:#a9b8cd;background:rgba(255,255,255,.03);font-weight:400}
  .vchip:hover{border-color:#3a5a80}
  .vchip.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2);font-weight:600}
  #rlist .seglab{font-size:11px;color:#7a8ba3;flex:none;white-space:nowrap}
  #rlist .segdiv{width:1px;height:14px;background:rgba(120,150,190,.25);flex:none;margin:0 3px}
  #rlist .cgrp{display:inline-flex;gap:5px;align-items:center;flex-wrap:wrap;padding:3px 7px;border:1px solid var(--line);border-radius:8px;background:rgba(255,255,255,.02)}
  #rlist .cand{color:#8ea3bd;font-size:11px;font-weight:700}
  .rsv-hit{color:var(--ok)}
  .rsv-miss{color:var(--danger)}
  .lnk-on{color:var(--ok)}
  .lnk-off{color:#ee9088} /* 淡红=联动关(用户定色, 比--danger柔) */
  #rpnote{font-size:11px;color:var(--tx3);margin-top:2px}
  canvas{display:block;cursor:grab} /* 11-28: 去掉 filter:contrast(1.03)全屏 pass */
  canvas.drag{cursor:grabbing}
  /* ===== 右抽屉(v2): 不遮dock(bottom:86px) + 四角圆角 + 四边留缝(左抽屉同款) ===== */
  #drawer{position:fixed;top:10px;right:10px;bottom:86px;width:520px;max-width:95vw;z-index:200!important;display:flex;
      flex-direction:column;background:var(--panel);
      border:1px solid var(--line);border-radius:14px;box-shadow:-14px 0 44px rgba(0,0,0,.35);
      color:var(--tx);font-size:13px;
      opacity:0;visibility:hidden;transform:translateX(28px);pointer-events:none;
      transition:opacity .24s ease,transform .24s ease,visibility .24s}
  #drawer.open{opacity:1;visibility:visible;transform:none;pointer-events:auto}
  .dhead{display:flex;flex-wrap:wrap;gap:6px;padding:10px 12px;border-bottom:1px solid var(--line)}
  .dclose{position:absolute;top:10px;right:10px;width:28px;height:28px;border:1px solid var(--line);
      border-radius:9px;background:rgba(22,32,47,.6);color:var(--tx2);cursor:pointer;display:flex;
      align-items:center;justify-content:center;padding:0;flex:none;transition:background .15s,color .15s,border-color .15s;z-index:2}
  .dclose svg{width:15px;height:15px;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round}
  .dclose:hover{color:#ff8a80;border-color:#a04038;background:rgba(62,30,28,.45)}
  .dtab{padding:5px 14px;border:1px solid var(--line);border-radius:15px;background:rgba(22,32,47,.5);
      cursor:pointer;user-select:none;font-size:12px;color:var(--tx2);transition:.15s}
  .dtab:hover{color:var(--tx);border-color:var(--line2)}
  .dtab.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2)}
  .dbody{flex:1;overflow-y:auto;padding:10px 16px 26px;
      scrollbar-width:thin;scrollbar-color:rgba(148,184,222,.18) transparent}
  .dbody::-webkit-scrollbar,textarea::-webkit-scrollbar{width:6px}
  .dbody::-webkit-scrollbar-track,textarea::-webkit-scrollbar-track{background:transparent}
  .dbody::-webkit-scrollbar-thumb,textarea::-webkit-scrollbar-thumb{background:rgba(148,184,222,.16);border-radius:3px}
  .dbody::-webkit-scrollbar-thumb:hover,textarea::-webkit-scrollbar-thumb:hover{background:rgba(148,184,222,.3)}
  .sect{margin:15px 0 7px;color:var(--tx3);font-size:11px;letter-spacing:1.5px;
      border-bottom:1px solid var(--line);padding-bottom:4px}
  details.fold{margin:7px 0}
  details.fold summary{color:var(--tx3);font-size:11px;letter-spacing:1.5px;cursor:pointer;
      border-bottom:1px solid var(--line);padding-bottom:4px;list-style:none;user-select:none}
  details.fold summary::-webkit-details-marker{display:none}
  details.fold summary::before{content:'▸ ';font-size:9px}
  details.fold[open] summary::before{content:'▾ '}
  details.fold summary:hover{color:var(--tx2)}
  .stabrow{display:flex;gap:6px;margin:13px 0 9px;flex-wrap:wrap}
  .stab{padding:4px 14px;border:1px solid var(--line);border-radius:14px;background:rgba(22,32,47,.5);
      color:var(--tx2);cursor:pointer;font-size:12px;user-select:none;transition:.15s}
  .stab:hover{color:var(--tx);border-color:var(--line2)}
  .stab.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2)}
  .kpi{font-size:15px;color:#fff;margin:2px 0}
  .kpi b{color:var(--ac);font-weight:700}
  .tag{display:inline-block;margin:2px 4px 2px 0;padding:2px 10px;border:1px solid var(--line);
      border-radius:12px;background:var(--glass2);font-size:12px;color:var(--tx2)}
  .row{display:flex;align-items:center;gap:8px;margin:5px 0;flex-wrap:wrap}
  .row .lab{min-width:132px;color:var(--tx2)}
  .note{color:var(--tx3);font-size:11px;margin-left:4px}
  input[type=text],select,textarea{background:rgba(8,13,20,.72);border:1px solid var(--line);color:var(--tx);
      border-radius:8px;padding:5px 8px;font-size:13px;transition:border-color .15s}
  input[type=text]{width:120px}
  input[type=text]:focus,textarea:focus,select:focus{border-color:var(--ac);outline:none}
  textarea{width:100%;box-sizing:border-box;font-size:12px;line-height:1.5;
      font-family:Consolas,"Microsoft YaHei",monospace}
  .btn{padding:5px 13px;border:1px solid var(--line);border-radius:8px;background:rgba(24,35,51,.55);
      color:var(--tx);cursor:pointer;font-size:12px;transition:.15s}
  .btn:hover{background:rgba(42,60,84,.6)}
  .btn.warn{border-color:rgba(255,107,94,.4);color:#ff9d92;background:rgba(255,107,94,.06)}
  .btn.warn:hover{background:rgba(255,107,94,.14)}
  .chip{display:inline-block;margin:2px;padding:2px 10px;border:1px solid var(--line2);border-radius:12px;
      background:var(--acdim);cursor:pointer;font-size:12px;color:var(--ac2)}
  .ngrid{display:grid;grid-template-columns:repeat(3,1fr);gap:2px 8px;margin:4px 0}
  .ngrid label{font-size:11px;color:var(--tx2);white-space:nowrap}
  .rlist{font-size:12px;color:var(--tx2);line-height:1.85}
  .rlist em{color:var(--gold);font-style:normal}
  .rlist .gsub{padding-left:16px}
  #dfoot{padding:7px 14px;border-top:1px solid var(--line);color:var(--tx3);font-size:12px;min-height:24px}
  /* ===== 卡片/表单 ===== */
  .card{background:rgba(17,26,39,.55);border:1px solid var(--line);border-radius:12px;padding:11px 14px;margin:10px 0}
  .card h4{margin:0 0 6px;font-size:11px;color:var(--ac);font-weight:600;letter-spacing:1.5px}
  .frow{display:grid;grid-template-columns:118px minmax(0,1fr);gap:3px 10px;align-items:center;margin:8px 0}
  .frow .gl{font-size:12px;color:var(--tx2)}
  .frow .ctl{display:flex;align-items:center;gap:8px;flex-wrap:wrap;min-width:0}
  .frow>.note{grid-column:2;font-size:11px;color:var(--tx3);line-height:1.5;margin:0}
  .unit{font-size:11px;color:var(--tx3)}
  .sw{display:inline-flex;align-items:center;gap:7px;cursor:pointer;user-select:none}
  .sw input{display:none}
  .sw i{width:34px;height:18px;border-radius:10px;background:#223247;position:relative;transition:.15s;flex:none}
  .sw i::after{content:'';position:absolute;left:2px;top:2px;width:14px;height:14px;border-radius:50%;
      background:#7e9bb5;transition:.15s}
  .sw input:checked+i{background:rgba(63,214,200,.32)}
  .sw input:checked+i::after{left:18px;background:var(--ac)}
  .sw span{font-size:12px;color:var(--tx2)}
  .seg{display:inline-flex;border:1px solid var(--line);border-radius:9px;overflow:hidden;background:rgba(12,19,29,.6)}
  .seg label{display:block;margin:0}
  .seg input{display:none}
  .seg label span{display:block;padding:4px 13px;font-size:12px;color:var(--tx2);background:transparent;
      cursor:pointer;border-right:1px solid var(--line);transition:.15s}
  .seg label:last-child span{border-right:none}
  .seg label input:checked+span{background:var(--acdim);color:var(--ac2)}
  .bchip{display:inline-flex;align-items:center;gap:6px;margin:3px;padding:3px 11px;border:1px solid var(--line);
      border-radius:14px;background:var(--glass2);color:var(--tx);font-size:12px;cursor:pointer;transition:.15s}
  .bchip:hover{border-color:var(--line2)}
  .bchip i{width:8px;height:8px;border-radius:50%;flex:none}
  .bchip em{font-style:normal;color:var(--tx3);font-size:10px}
  .bchip.skon{border-color:var(--ac);background:var(--acdim);color:#fff}
  .bchip.skon em{color:#dfe7f0}
  .ordchip{display:inline-flex;align-items:center;gap:6px;margin:3px;padding:3px 8px 3px 10px;border:1px solid var(--ac);
      border-radius:14px;background:var(--acdim);color:#fff;font-size:12px;cursor:pointer}
  .ordchip b{color:var(--ac2);font-weight:600}
  .ordchip u{text-decoration:none;color:var(--tx2);padding:0 2px}
  .natmx{border-collapse:collapse;width:100%;font-size:11px;margin:4px 0}
  .natmx th{font-weight:600;padding:4px 2px;white-space:nowrap}
  .natmx th.cm{color:#e5695f;font-size:10px;text-align:center}
  .natmx th.cp{color:#4f9e5f;text-align:left;padding-right:6px;white-space:nowrap}
  .natmx th.cp.clickrow{cursor:pointer;border-radius:6px;padding:4px 6px}
  .natmx th.cp.clickrow:hover,.natmx tr.rowon th.cp{background:#262b36;color:#fff}
  .natmx td{padding:2px;text-align:center}
  .natmx td.dia{color:var(--tx3);opacity:.45}
  .nc{display:inline-block;padding:4px 8px;border-radius:8px;border:1px solid transparent;cursor:pointer;
      color:var(--tx2);white-space:nowrap;transition:.15s;line-height:1.2}
  .nc:hover{background:var(--glass2)}
  .nc.on{background:#262b36;color:#fff;border-color:var(--line);font-weight:700}
  .primary{padding:9px 0;width:100%;border:1px solid var(--line);border-radius:10px;
      background:transparent;color:var(--tx);font-size:13px;cursor:pointer;margin-top:6px;transition:.15s}
  .primary:hover{background:var(--glass2);border-color:var(--line2);color:#fff}
  /* 11-29用户: 保存按钮改成"自瞄设置"选中tab同款青色调(--ac边框+--acdim底+--ac2文字) */
  .hbtn{padding:4px 18px;border:1px solid var(--ac);border-radius:15px;
      background:var(--acdim);color:var(--ac2);font-size:12px;cursor:pointer;white-space:nowrap;transition:.15s}
  .hbtn:hover{background:rgba(63,214,200,.24);border-color:var(--ac2);color:#fff}
  .mini{padding:3px 11px;border:1px solid var(--line);border-radius:8px;background:transparent;color:var(--tx2);
      cursor:pointer;font-size:11px;transition:.15s}
  .mini:hover{color:var(--tx);border-color:var(--line2)}
  #f_seen{display:flex;flex-wrap:wrap;gap:8px;max-height:340px;overflow-y:auto;margin:4px 0 0;scrollbar-width:thin}
  /* 11-29用户: 保存横条彻底去深底 —— 不用sticky(否则滚动内容穿透)/不用深色, 纯透明+底边分隔线 */
  #f_head{display:flex;align-items:center;justify-content:flex-end;gap:10px;background:transparent;padding:2px 0 6px;margin:0 0 6px;border-bottom:1px solid var(--line)}
  #f_head .note{flex:1}
  .seenchip{display:inline-flex;align-items:center;gap:10px;padding:8px 22px;font-size:18px;border-radius:20px;white-space:nowrap;line-height:1}
  .seenchip img{width:56px;height:56px;border-radius:50%;flex:0 0 auto;object-fit:cover}
  /* ===== mod管理浮层 ===== */
  #psetov{position:fixed;inset:0;background:rgba(2,4,8,.55);z-index:26;display:none;align-items:center;justify-content:center}
  #psetov.open{display:flex}
  #pset{width:400px;max-width:92vw;max-height:76vh;display:flex;flex-direction:column;background:rgba(13,19,28,.97);border:1px solid var(--line2);border-radius:14px;box-shadow:0 14px 44px rgba(0,0,0,.55);padding:14px 16px}
  #pset h3{margin:0 0 4px;font-size:14px;color:var(--tx);display:flex;align-items:center;justify-content:space-between}
  #psclose{cursor:pointer;color:var(--tx3);font-size:16px;padding:0 4px;font-weight:400}
  #psclose:hover{color:var(--tx)}
  #psnote{font-size:11px;color:var(--tx3);margin:2px 0 8px;line-height:1.5}
  #ps_name{flex:1;min-width:0;background:rgba(9,13,20,.6);border:1px solid var(--line);border-radius:8px;color:var(--tx);padding:5px 9px;font-size:12px;outline:none}
  #ps_name:focus{border-color:var(--ac)}
  .psrow{display:flex;gap:6px;margin-bottom:8px}
  #ps_list{overflow-y:auto;flex:1;min-height:60px;scrollbar-width:thin}
  .psr{display:flex;align-items:center;gap:8px;padding:7px 2px;border-bottom:1px solid rgba(255,255,255,.05);font-size:12px}
  .psr .nm{flex:1;min-width:0;color:var(--tx);cursor:pointer;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
  .psr .nm:hover{color:var(--ac2)}
  .psr .meta{color:var(--tx2);font-size:11px;white-space:nowrap}
  .psr .ts{color:var(--tx3);font-size:10px;white-space:nowrap}
  #mmask{position:fixed;inset:0;background:rgba(2,4,8,.5);z-index:19;
      opacity:0;visibility:hidden;transition:opacity .22s ease,visibility .22s}
  #mpanel{position:fixed;top:56px;left:50%;width:660px;max-width:94vw;max-height:78vh;
      z-index:20;display:flex;flex-direction:column;background:rgba(13,19,28,.94);
      border:1px solid var(--line2);
      border-radius:14px;box-shadow:0 16px 56px rgba(0,0,0,.6);color:var(--tx);font-size:13px;
      transform:translateX(-50%) translateY(-14px) scale(.97);opacity:0;visibility:hidden;pointer-events:none;
      transition:transform .22s ease,opacity .22s ease,visibility .22s}
  #mpanel.open{transform:translateX(-50%);opacity:1;visibility:visible;pointer-events:auto}
  #mmask.open{opacity:1;visibility:visible}
  #mhead{display:flex;align-items:center;padding:11px 15px;border-bottom:1px solid var(--line)}
  #mhead b{color:#fff;letter-spacing:1px}
  #mclose{margin-left:4px;cursor:pointer;color:var(--tx2);padding:2px 9px;font-size:15px;border-radius:8px}
  #mclose:hover{color:#fff;background:rgba(148,184,222,.1)}
  #mpath{margin-left:auto;max-width:280px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;
      padding:3px 10px;border:1px solid var(--line);border-radius:12px;background:rgba(22,32,47,.5);
      color:var(--tx3);font-size:11px;cursor:pointer;user-select:none;transition:.15s}
  #mpath:hover{color:var(--tx);border-color:var(--line2)}
  #mbody{flex:1;overflow-y:auto;padding:10px 15px;
      scrollbar-width:thin;scrollbar-color:rgba(148,184,222,.18) transparent}
  #mbody::-webkit-scrollbar{width:6px}
  #mbody::-webkit-scrollbar-track{background:transparent}
  #mbody::-webkit-scrollbar-thumb{background:rgba(148,184,222,.16);border-radius:3px}
  #mbody::-webkit-scrollbar-thumb:hover{background:rgba(148,184,222,.3)}
  #mfoot{padding:7px 15px;border-top:1px solid var(--line);color:var(--tx3);font-size:12px;min-height:22px}
  /* ===== 左栏 目标精灵/聊天 ===== */
  /* 左抽屉(v2): 不遮dock(bottom:86px=dock高78+8缝) + 四角圆角 + 四边留缝 */
  #plist{position:fixed;top:10px;left:10px;bottom:86px;width:280px;z-index:8;display:flex;flex-direction:column;
      background:var(--panel);
      border:1px solid var(--line);border-radius:14px;transition:transform .18s ease}
  /* 收起=-280(=全宽滑出): 面板整个出屏, 只留ptab(挂右缘外20px=[0,20])露在屏内=只见箭头
     11-28: 用 transform 代替 left, 滑出动画不触 layout、不逐帧重算背后 blur */
  #plist.closed{transform:translateX(-290px)}
  #ptab{position:absolute;right:-20px;top:50%;transform:translateY(-50%);width:20px;height:64px;
      background:rgba(16,24,36,.72);border:1px solid var(--line);border-left:none;border-radius:0 9px 9px 0;
      color:var(--tx2);cursor:pointer;display:flex;flex-direction:column;align-items:center;justify-content:center;
      gap:2px;font-size:12px;user-select:none}
  #ptab:hover{color:#fff;background:rgba(42,60,84,.85)}
  #ptab .pc2{font-size:10px;color:var(--ac)}
  #plist:not(.closed) .pc2{display:none}
  .phead{display:flex;align-items:center;gap:8px;padding:9px 12px;user-select:none;
      color:#fff;font-weight:600;white-space:nowrap}
  .phead .pc{color:var(--ac);font-weight:400}
  .pbody{flex:1;overflow-y:auto;scrollbar-width:thin;scrollbar-color:rgba(148,184,222,.18) transparent}
  .pbody::-webkit-scrollbar{width:6px}
  .pbody::-webkit-scrollbar-thumb{background:rgba(148,184,222,.16);border-radius:3px}
  .prow{display:flex;gap:9px;padding:6px 11px;cursor:pointer;border-bottom:1px solid rgba(148,184,222,.06);
      align-items:center;transition:background .12s}
  .prow:hover{background:rgba(63,214,200,.06)}
  .prow.sel{background:rgba(63,214,200,.1);box-shadow:inset 2px 0 0 var(--ac)}
  .prow img{width:38px;height:38px;flex:none;background:rgba(255,255,255,.05);border-radius:9px}
  .prow .pi{min-width:0;line-height:1.5}
  .prow .pn{color:#fff;font-size:13px;display:flex;align-items:center;gap:6px}
  .prow .pd{color:var(--tx2);font-size:11px}
  .prow .pd em{color:var(--gold);font-style:normal}
  .mchip{display:inline-block;padding:0 6px;border-radius:8px;font-size:10px;line-height:16px;font-weight:600}
  .mchip.sx{background:#003840;color:#4dd0e1;border:1px solid #0e6c7a}
  .mchip.sl{background:#0e2a12;color:#7bd88f;border:1px solid #2f7a3a}
  .mchip.sb{background:#3d0d0d;color:#ff7b6b;border:1px solid #a03024}
  .frow2{display:flex;flex-wrap:nowrap;gap:4px;padding:5px 8px;border-bottom:1px solid var(--line);align-items:center;white-space:nowrap;overflow:hidden}
  .fchip{padding:1px 7px;border:1px solid var(--line);border-radius:10px;font-size:10px;color:var(--tx2);background:var(--glass2);
      cursor:pointer;user-select:none;transition:.15s;flex:0 0 auto}
  .fchip:hover{color:var(--tx);border-color:var(--line2)}
  .fchip.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2)}
  .fnote{margin-left:auto;font-size:10px;color:var(--tx3)}
  .peep{display:flex;align-items:center;gap:8px;padding:7px 12px;cursor:pointer;
      border-bottom:1px solid rgba(148,184,222,.07);font-size:12px}
  .pdist{color:var(--tx3);font-size:10px;flex:none}
  .peep:hover{background:rgba(148,184,222,.08)}
  .peep .pn2{color:var(--tx);font-weight:600;letter-spacing:.3px}
  .peep .cuid{margin-left:auto}
  .peep .pfr{font-size:10px;line-height:16px;padding:0 7px;border-radius:8px;font-weight:600;flex:0 0 auto}
  .peep .pfr.f1{background:rgba(255,209,102,.16);color:#ffd166;border:1px solid rgba(255,209,102,.4)}
  .peep .pfr.f0{background:rgba(171,130,255,.14);color:#c9a6ff;border:1px solid rgba(171,130,255,.35)}
  .tchip{display:inline-block;padding:0 5px;border-radius:6px;font-size:10px;margin-left:4px;vertical-align:1px}
  .tchip.ts{background:rgba(255,166,87,.18);color:#ffb763;border:1px solid rgba(255,166,87,.4)}
  .tchip.tv{background:rgba(171,130,255,.18);color:#c9a6ff;border:1px solid rgba(171,130,255,.4)}
  .cuid{color:var(--tx3);font-size:10px;margin:0 4px;cursor:pointer;
      border-bottom:1px dashed rgba(148,184,222,.3);white-space:nowrap}
  .cuid:hover{color:var(--tx2)}
  .cuid.copied{color:#7bd88f;border-bottom-color:#7bd88f}
  /* 左栏双tab: 精灵探测/附近的玩家 */
  .phead{padding:0}
  .ptab{flex:1;text-align:center;padding:11px 0;cursor:pointer;color:var(--tx3);border-bottom:2px solid transparent;
      user-select:none;white-space:nowrap;font-size:13px;transition:.15s}
  .ptab:hover{color:#fff}
  .ptab.on{color:#fff;border-bottom-color:var(--ac)}
  .ptab .pc{color:var(--ac);font-weight:400}
  /* ===== 饼图 ===== */
  .pieflex{display:flex;gap:12px;align-items:center;margin:6px 0}
  .pieflex canvas{flex:none}
  .pieleg{flex:1;min-width:0}
  .pleg{display:flex;align-items:center;gap:6px;margin:2px 0;font-size:12px;color:var(--tx2)}
  .pleg i{width:9px;height:9px;border-radius:50%;flex:none}
  .pleg u{text-decoration:none;flex:1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .pleg b{color:var(--ac);font-weight:600}
  .pleg .note{margin-left:0}
  /* ===== 底部悬浮dock(苹果式, header按钮全迁; 放大动画=宽高推挤+邻近高斯衰减) ===== */
  #dock{position:fixed;left:50%;bottom:12px;transform:translateX(-50%);display:flex;gap:10px;align-items:center;
      background:var(--panel);border:1px solid rgba(148,184,222,.22);border-radius:22px;
      padding:8px;z-index:12;box-shadow:0 10px 34px rgba(0,0,0,.45)}
  /* 11-29用户: 胶囊小标签与面板虚化统一 —— 原来 --glass3(.93近实底,无blur) 跟面板(.74+blur)差太多.
     这些是常驻小面积元素, 加 blur 的开销可接受 */
  .dstat{display:inline-flex;align-items:center;height:26px;padding:0 12px;border:1px solid var(--line);
      border-radius:13px;background:var(--glass3);
      font-size:12px;color:var(--tx2);white-space:nowrap;flex:none}
  .dstat.warn{color:#ffb36b;border-color:#8a5a2a;background:rgba(56,38,14,.92)}
  #dico{display:flex;gap:6px;align-items:flex-end}
  .db{position:relative;width:48px;height:48px;border:1px solid rgba(148,184,222,.16);border-radius:13px;
      background:rgba(16,24,36,.45);color:var(--tx2);cursor:pointer;display:flex;align-items:center;justify-content:center;
      padding:0;flex:none;transition:background .18s,color .18s,border-color .18s}
  .db svg{width:25px;height:25px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round}
  .db:hover{color:#fff;background:rgba(40,56,80,.85);border-color:var(--ac)}
  .db.on{color:var(--ac2);border-color:var(--ac);background:var(--acdim)}
  /* 战斗性格顶部横条(NatureView写Nature.txt→/data nature): 进战下滑弹出/脱战上划消失
     v4(11-27用户): 加大条+文字; 性格加项绿/减项红(.np/.nn) */
  /* 11-29: 全站已移除 backdrop-filter(卡顿不可接受), 横条改实底 --panel.
     overflow:visible + 内层 #natsegs 横向滚动保留(内容超宽仍可用). */
  /* 11-29用户: 整体容器放大一档(padding/字号/行高/图标/间距同步放大) */
  #natbar{position:fixed;top:0;left:50%;transform:translate(-50%,-115%);z-index:55;
    display:flex;align-items:center;gap:20px;background:var(--panel);
    border:1px solid rgba(148,184,222,.3);border-top:none;border-radius:0 0 14px 14px;
    padding:18px 34px;font-size:19px;color:var(--tx);box-shadow:0 6px 24px rgba(0,0,0,.45);
    transition:transform .35s ease;max-width:96vw;overflow:visible}
  #natbar.show{transform:translate(-50%,0)}
  /* #natsegs 承载表格: 内容超宽时自己横向滚动 */
  #natsegs{flex:1 1 auto;min-width:0;overflow-x:auto;overflow-y:visible}
  #natbar .nhead{font-weight:600;color:var(--ac);letter-spacing:1px;font-size:18px;flex:none}
  /* v4表格化: 表头行+数据行(名字|性别|性格|身高|体重|声音) */
  #nattab{border-collapse:collapse;font-size:18px;white-space:nowrap}
  #nattab th{color:var(--ac);font-weight:600;font-size:16px;text-align:left;
      padding:3px 20px 6px;border-bottom:1px solid rgba(148,184,222,.35)}
  /* 11-29用户: 数据行内所有单元格内容上下居中(原来 ng/名字等是baseline混合对齐, 视觉偏下) */
  #nattab td{color:#ffd98f;font-weight:600;padding:6px 20px;vertical-align:middle}
  #nattab td.ng{font-size:16px;vertical-align:middle}
  /* 11-29用户(三行): 身高/体重 三行 = 当前精确值(大) / max(橙) / min(绿). 三行块整体垂直居中 */
  #nattab td.hwtd{vertical-align:middle}
  .hw3{display:flex;flex-direction:column;line-height:1.3;justify-content:center}
  .hwrow{display:flex;align-items:baseline;gap:4px;white-space:nowrap}
  .hwrow.hwcur b{color:#e9f2fb;font-size:17px;font-weight:700}
  .hwrow.hwcur i{color:#7b90a6;font-size:11px;font-style:normal}
  .hwrow.hwmax{color:#ffb377;font-size:13px}
  .hwrow.hwmin{color:#7bd88f;font-size:13px}
  .hwrow.hwmax span,.hwrow.hwmin span{font-size:10px;letter-spacing:.5px;opacity:.75;min-width:26px}
  /* 逼近端点(≥90%/≤10%): 只显一个端点值, 字号放大突出 */
  .hwrow.hwbig{font-size:16px;font-weight:700}
  .hwrow.hwbig span{font-size:11px}
  .hwrow.hwbig i{font-size:11px;font-style:normal;opacity:.8;margin-left:1px}
  /* 11-29用户: 性格三行 —— 性格名垂直居中于 +项/-项 两行之间; 两行用grid让符号列/文字列严格对齐 */
  .nat3{display:inline-flex;align-items:center;gap:8px;line-height:1.4}
  .natname{color:#e9f2fb;font-weight:600;font-style:normal;white-space:nowrap;font-size:17px}
  .natitems{display:grid;grid-template-columns:14px 1fr;align-items:baseline;gap:0 2px;
      font-style:normal;font-size:14px;line-height:1.45}
  .natitems .np,.natitems .nn{display:contents;font-weight:600}
  .natitems .np .sg{color:#7bd88f;text-align:center} .natitems .nn .sg{color:#e5695f;text-align:center}
  .natitems .np .tx{color:#7bd88f} .natitems .nn .tx{color:#e5695f}
  #nattab tr+tr td{border-top:1px solid rgba(148,184,222,.15)}
  /* v3.3(11-27晚用户纠错): icon竖排堆叠在"当前战斗"标题正下方(不是表格首列) */
  #natbar .nhwrap{display:flex;flex-direction:column;align-items:center;gap:6px;flex:none}
  #naticons{display:flex;flex-direction:column;align-items:center;gap:5px}
  #naticons img{width:44px;height:44px;object-fit:contain;display:block}
  /* v3.4(11-28用户): 形态/牌子标记列=当前战斗左边, 每敌一格(与右侧icon列逐行对齐);
     形态图标=yise异色/emeng污染/qiyi奇异 + 牌子鸭huge/mini/high/low(游戏自有图标/nk.png);
     混乱=文字牌; 全无=普通精灵灰字 */
  #natmarks{display:flex;flex-direction:column;align-items:flex-end;gap:5px;flex:none}
  #natmarks .nmk{display:flex;align-items:center;gap:4px;min-height:44px;padding:0 3px}
  #natmarks .nmk img{width:32px;height:32px;object-fit:contain;display:block}
  #natmarks .nmk img.ntag{width:32px;height:32px;object-fit:contain} /* 游戏同款形态标签(图标+汉字), 与牌子图标同尺寸 */
  #natmarks .hdtag{font-size:14px;font-weight:600;color:#ffd98f;
    border:1px solid rgba(255,217,143,.55);border-radius:6px;padding:3px 10px;
    background:rgba(255,217,143,.12);white-space:nowrap}
  #natmarks .nm{font-size:14px;color:#93a3b5;font-weight:600;white-space:nowrap}
  .np{color:#7bd88f;font-weight:600}
  .nn{color:#e5695f;font-weight:600}
  /* FPS浮窗(FPSMonitor写FPSMon.txt→/data fpsmon): 奇遇信息面板上方 */
  /* FPS浮窗(v2): 与奇遇信息同款面板(共用#hpanel,#rpanel,#fpsbox一套样式), 锚其正下方 */
  /* v3(11-27): box-sizing:border-box — fpPlace按hpanel.offsetWidth设宽, content-box会
     多出padding+border≈30px导致不等宽(用户实测); 输入框可交互(拖拽只从标题行触发);
     原生number spinner藏掉, 换−/+自绘步进按钮(用户: 原生上下键丑) */
  #fpsbox{box-sizing:border-box}
  #fpsbox .frow1{display:flex;align-items:center;gap:8px;margin-bottom:6px}
  #fpsnum{font-size:20px;font-weight:600;color:#7bd88f}
  /* 12-01晚用户: 前台=绿, 后台(.on)=黄 */
  #fpsbg{margin-left:auto;font-size:10px;color:#7bd88f;border:1px solid rgba(123,216,143,.40);
    border-radius:8px;padding:1px 7px;font-style:normal}
  #fpsbg.on{color:#ffe08a;border-color:#8a7a2a}
  /* 去掉通用.frow2的8px左右内边距: 输入框左边要与上行"-- fps"数字左对齐(11-27用户) */
  #fpsbox .frow2{display:flex;gap:6px;align-items:center;flex-wrap:wrap;padding-left:0;padding-right:0}
  #fpsin{flex:1;min-width:0;width:auto;background:rgba(10,16,26,.6);border:1px solid rgba(148,184,222,.25);
    border-radius:8px;color:var(--tx);padding:3px 8px;font-size:12px;outline:none;user-select:text;
    -moz-appearance:textfield;appearance:textfield}
  #fpsin::-webkit-outer-spin-button,#fpsin::-webkit-inner-spin-button{-webkit-appearance:none;margin:0}
  #fpsin:focus{border-color:var(--ac)}
  #fpsstat{display:none;margin-top:7px;font-size:11px;color:var(--tx2);gap:12px;
      border-top:1px solid rgba(148,184,222,.15);padding-top:6px}
  #fpsstat.has{display:flex}
  #fpsstat b{color:var(--tx);font-weight:600;font-variant-numeric:tabular-nums}
  #fpsok,#fpsdef{cursor:pointer;font-size:11px;padding:3px 10px;border-radius:8px;color:var(--tx2);
    border:1px solid rgba(148,184,222,.3);background:none;flex:none}
  #fpsok:hover,#fpsdef:hover{color:#fff;border-color:var(--ac);background:rgba(40,56,80,.6)}
  .bgive{cursor:pointer;font-size:11px;line-height:1;padding:2px 7px;border:1px solid rgba(148,184,222,.3);
    border-radius:8px;color:var(--tx2);flex:none}
  .bgive:hover{color:#fff;border-color:var(--ac);background:rgba(40,56,80,.6)}
  #webtoast{position:fixed;left:50%;bottom:84px;transform:translateX(-50%) translateY(8px);z-index:60;
    background:rgba(22,32,47,.95);border:1px solid rgba(148,184,222,.3);border-radius:10px;
    padding:8px 16px;font-size:12px;color:var(--tx);opacity:0;pointer-events:none;transition:opacity .25s,transform .25s;max-width:70vw}
  #webtoast.show{opacity:1;transform:translateX(-50%) translateY(0)}
  /* 流光转圈: dock所有带开启态(.on)的按钮 + .flowing类(bag页⚡tab)通用;
     光带颜色跟随按钮文字色(currentColor: 自动放生/自瞄=绿, 其余=主题色).
     11-26两轮教训: ①conic角度动画每帧重绘=巨卡 ②offset-path小彗星=看着像方框被嫌丑.
     定版=静态conic光带+transform旋转(合成器动画零重绘), 视觉=环形彗尾流光;
     内层<i class=fl>负责overflow:hidden裁形, fl自身双mask挖出2px环只露边框带 */
  .db>.fl,.flowing>.fl{position:absolute;inset:0;border-radius:inherit;overflow:hidden;pointer-events:none;
      padding:2px;
      mask:linear-gradient(#000 0 0) content-box,linear-gradient(#000 0 0);
      -webkit-mask:linear-gradient(#000 0 0) content-box,linear-gradient(#000 0 0);
      -webkit-mask-composite:xor;mask-composite:exclude}
  .db.on>.fl::before,.flowing>.fl::before{content:'';position:absolute;left:50%;top:50%;
      width:170px;height:170px;translate:-50% -50%;
      background:conic-gradient(from 0deg,transparent 0 55%,currentColor 82%,#fff 96%,transparent 100%);
      animation:flowspin 1.7s linear infinite}
  @keyframes flowspin{to{transform:rotate(1turn)}}
  .db::after{content:attr(data-tip);position:absolute;left:50%;bottom:calc(100% + 10px);transform:translateX(-50%) scale(.92);
      background:rgba(10,16,26,.96);border:1px solid var(--line);color:#fff;font-size:12px;padding:4px 10px;
      border-radius:8px;white-space:nowrap;opacity:0;pointer-events:none;transition:.15s;z-index:5}
  .db:hover::after{opacity:1;transform:translateX(-50%) scale(1)}
  .dsep{width:1px;height:30px;background:rgba(148,184,222,.2);margin:0 4px;flex:none;align-self:center}
  /* ===== 精灵背包面板 ===== */
  .baggrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:10px;margin:10px 0 12px}
  .bcard{position:relative;display:flex;align-items:center;gap:8px;padding:7px 9px;border:1px solid var(--line);
      border-radius:12px;background:var(--glass2);cursor:pointer;user-select:none;transition:.15s;min-width:0}
  .bcard:hover{border-color:var(--line2)}
  .bcard.sel{border-color:var(--ac);background:var(--acdim)}
  .bcard.dis{opacity:.45;cursor:not-allowed}
  .bcard img{width:40px;height:40px;border-radius:50%;flex:none}
  .bcard .bnm{color:#fff;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;flex:1;min-width:0}
  .bcard .blv{color:var(--tx3);font-size:11px;flex:none}
  .bcard .binfo{flex:1;min-width:0;display:flex;flex-direction:column;gap:1px}
  .bcard .brow1{display:flex;gap:6px;align-items:baseline;min-width:0}
  .bcard .bnat{color:var(--tx3);font-size:10px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .bchk{position:absolute;top:-6px;right:-6px;width:18px;height:18px;border-radius:50%;border:1px solid var(--line2);
      background:#0b1220;display:flex;align-items:center;justify-content:center;font-size:11px;color:transparent;z-index:2}
  .bchk.on{background:var(--ac);border-color:var(--ac);color:#fff}
  .bchk.none{display:none}
  .bbd{display:flex;gap:3px;flex-wrap:wrap;position:absolute;left:6px;bottom:-8px}
  .fb{padding:0 5px;border-radius:8px;font-size:10px;line-height:15px;font-style:normal;font-weight:600;border:1px solid}
  .fb1{background:#3d0d0d;color:#ff7b6b;border-color:#a03024}
  .fb2{background:#2a0d3d;color:#e07bff;border-color:#7a3aa0}
  .fb3{background:#1d1433;color:#b28ff2;border-color:#5a4a9a}
  .fb4{background:#0e2a12;color:#7bd88f;border-color:#2f7a3a}
  .fb5{background:#3d2a0d;color:#f2b263;border-color:#a07a30}
  .fb6{background:#063038;color:#4dd0e1;border-color:#0e6c7a}
  .fb7{background:#1a2233;color:#c0c8d4;border-color:#44506a}
  .fb8{background:#222;color:#8492a6;border-color:#3a4656}
  /* 11-29用户: 精灵背包底部操作栏要与上方卡片融为一体 —— 彻底透明, 露出 .card 本身底色,
     不再形成一条独立的深色横条. (上一版 var(--panel) 叠在深色 .card 上仍然显深) */
  #bagbar{position:sticky;bottom:-26px;z-index:1;display:flex;align-items:center;gap:12px;background:transparent;
      padding:8px 2px;border-top:1px solid var(--line)}
  #bagselinfo{flex:1;font-size:12px;color:var(--tx2)}
  .btab{position:relative;padding:4px 8px;border:1px solid var(--line);border-radius:12px;background:var(--glass2);color:var(--tx2);
      font-size:12px;cursor:pointer;user-select:none;transition:.15s;display:inline-flex;align-items:center;
      justify-content:center;gap:4px;white-space:nowrap;overflow:hidden;min-width:0}
  .btab:hover{color:#fff;border-color:var(--line2)}
  .btab.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2)}
  .btab u{text-decoration:none;color:var(--tx3);font-size:10px;flex:none}
  .btab .fb{flex:none}
  #bagtabs{display:grid;grid-template-columns:repeat(3,1fr);gap:6px}
  .bh{display:flex;align-items:center;gap:10px;margin-bottom:8px}
  .bh h4{margin:0}
  /* 战斗预设编队区(全部右边pill展开; 队伍行+成员chip点击开详情) */
  #bpsec{margin:2px 0 8px}
  .bprow{display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding:6px 0;border-top:1px solid var(--line)}
  .bprow:first-child{border-top:none}
  .bptag{flex:none;font-size:11px;color:var(--tx2);background:var(--glass2);border:1px solid var(--line);border-radius:10px;padding:2px 8px}
  .bpchip{display:inline-flex;align-items:center;gap:5px;border:1px solid var(--line);border-radius:10px;padding:2px 8px 2px 2px;cursor:pointer;background:var(--glass2)}
  .bpchip:hover{border-color:var(--tx3)}
  .bpchip img{width:26px;height:26px;border-radius:7px}
  .bpchip .bnm{font-size:12px;max-width:96px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .bpchip .blv{color:var(--tx3);font-size:10px}
  #bagov{position:fixed;inset:0;background:rgba(5,10,18,.72);z-index:90;display:none;align-items:center;justify-content:center}
  #bagov.open{display:flex}
  #bagovc{background:var(--glass);border:1px solid var(--line);border-radius:14px;padding:16px 18px;
      max-width:720px;width:92%;max-height:82vh;overflow-y:auto;scrollbar-width:thin}
  .bdrow{display:flex;gap:8px;font-size:13px;padding:4px 0;color:var(--tx2)}
  .bdrow b{color:#fff;font-weight:600}
  .bdrow .k{width:74px;flex:none;color:var(--tx3)}
  .baglist{max-height:36vh;overflow-y:auto;margin:8px 0;border:1px solid var(--line);border-radius:10px}
  .baglist .brow{display:flex;gap:8px;align-items:center;padding:5px 10px;border-bottom:1px solid var(--line);font-size:12px}
  .baglist .brow:last-child{border-bottom:none}
  .baglist img{width:28px;height:28px;border-radius:50%}
  .bsex{font-style:normal;font-size:12px}
  .bsex.m{color:#6fb3ff}
  .bsex.f{color:#ff8fb3}
  /* 详情弹窗: 左立绘右信息 */
  .bdwrap{display:flex;gap:14px}
  .bdart{flex:none;width:200px;display:flex;flex-direction:column;align-items:center;gap:6px}
  .bdart img.art{width:200px;height:auto;max-height:230px;object-fit:contain;border-radius:12px;
      background:rgba(255,255,255,.03);border:1px solid var(--line)}
  .bdart img.ic{width:96px;height:96px;border-radius:14px;background:var(--glass2)}
  .bdmain{flex:1;min-width:0}
  .rcset{margin-top:8px;border-top:1px solid var(--line);padding-top:6px}
  .rcset .rt{font-size:11px;color:var(--tx3);margin-bottom:3px}
  /* 六芒星种族雷达(11-25用户指令: 不用条形) */
  .radar{display:block}
  .radar .grid{fill:none;stroke:rgba(255,255,255,.10)}
  .radar line{stroke:rgba(255,255,255,.10)}
  .radar polygon.cur{fill:rgba(103,193,245,.30);stroke:#67c1f5;stroke-width:1.5}
  .radar polygon.fin{fill:rgba(195,155,239,.20);stroke:#c39bef;stroke-width:1.5}
  .radar text{fill:var(--tx3);font-size:10px}
  .radar text.rv{fill:#e8e8f0;font-size:11px;font-weight:700}
  .radar text.rv tspan{fill:#c39bef;font-weight:400}
  .lg{display:inline-block;width:10px;height:10px;border-radius:3px;margin-right:4px;vertical-align:-1px}
  .lgcur{background:#67c1f5}
  .lgfin{background:#c39bef}
  /* 性格气泡(异色徽章同款) + 资质小chip */
  .fbnat{background:#2b1d33;color:#e2a9ff;border-color:#7a4d9e}
  .tchip{border:1px solid var(--line);border-radius:8px;padding:1px 7px;font-size:11px;color:var(--tx3);background:var(--glass2)}
  .tchip b{color:#fff;margin-left:4px}
  .tchip.up{color:#8fce9f;border-color:#3d5a45}
  /* ⚡一键放生弹窗 */
  .btauto{margin-left:auto}
  .abgrid{display:grid;grid-template-columns:repeat(5,1fr);gap:6px;margin:8px 0}
  .abgrid .btab.dis{opacity:.45;cursor:not-allowed}
  .arule{display:flex;align-items:center;gap:8px;justify-content:space-between;padding:4px 0;font-size:12px;color:var(--tx2);border-bottom:1px solid var(--line)}
  .arule:last-of-type{border-bottom:none}
  .arule input{width:44px;text-align:center;background:var(--glass2);border:1px solid var(--line);border-radius:8px;color:#fff;padding:2px 4px}
  /* ===== 眠枭庇护所面板 ===== */
  .orow{margin:8px 0 10px}
  .orow input{width:100%;box-sizing:border-box;background:var(--glass2);border:1px solid var(--line);border-radius:10px;color:#fff;padding:6px 10px;font-size:12px;outline:none}
  .orow input:focus{border-color:var(--ac)}
  .olist{display:flex;flex-direction:column;gap:8px}
  .oitem{border:1px solid var(--line);border-radius:12px;padding:8px 10px;background:var(--glass1);cursor:pointer;transition:border-color .15s,background .15s}
  .oitem:hover{border-color:var(--line2);background:var(--glass2)}
  .oitem.on{border-color:#ffd479;box-shadow:0 0 0 1px rgba(255,212,121,.35) inset}
  .ohd{display:flex;align-items:center;gap:6px;flex-wrap:wrap}
  .ohd b{font-size:13px;color:#eaf2ff}
  .otag{font-size:10px;padding:1px 6px;border-radius:8px;border:1px solid var(--line);color:var(--tx3);background:var(--glass2)}
  .otag.big{color:#c8a7ff;border-color:#584a7a;background:#241b38}
  .otag.wp{color:#8fd8ff;border-color:#2f4f66}
  .otag.no{color:#9a8f8f;border-color:#4a3a3a}
  .otag.lv{color:#ffd479;border-color:#5d4a22}
  .osub{font-size:11px;color:var(--tx3);margin-top:3px}
  .oacts{display:flex;align-items:center;gap:8px;margin-top:6px}
  .oacts .mini{padding:2px 9px;font-size:11px}
  .opets{display:flex;flex-wrap:wrap;gap:3px;margin-top:6px}
  .owic{width:26px;height:26px;border-radius:7px;background:rgba(255,255,255,.05);object-fit:contain}
  /* 访客(组队=队友)在我庇护所种的果实: 名字小标签+同款小图标, 青色系与自己的区分 */
  .opvis{display:flex;align-items:center;flex-wrap:wrap;gap:3px;margin-top:4px}
  .opvis .owic{width:22px;height:22px;background:rgba(127,215,200,.08)}
  .opvis .ovfn{font-size:11px;color:#7fd7c8;letter-spacing:.3px}
  .ovtag{font-size:10px;color:#7fd7c8;border:1px solid rgba(127,215,200,.30);
      border-radius:8px;padding:1px 7px;background:rgba(20,40,38,.45);white-space:nowrap}
  .otabs{display:flex;gap:6px;margin:6px 0 4px}
  .otab{padding:3px 12px;border:1px solid var(--line);border-radius:14px;font-size:11px;color:var(--tx3);cursor:pointer;background:rgba(22,32,47,.5)}
  .otab:hover{color:var(--tx);border-color:var(--line2)}
  .otab.on{background:var(--acdim);border-color:var(--ac);color:var(--ac2)}
  .ofruit{display:flex;align-items:center;gap:6px;margin-top:3px;flex-wrap:wrap}
  .fitem{cursor:default}
  /* ===== 庇护所传送 v7(11-28十轮): 「庇护所」必须压视口正中 —— 整条改为满宽 3 列网格,
     中间列只放庇护所(左右 1fr 等宽→必然居中), 左侧开关组贴中间列右沿, 右侧状态贴左沿.
     满宽会盖住下方 canvas, 故 #owlbar 自身 pointer-events:none, 子元素恢复 auto ===== */
  #owlbar{position:fixed;left:50%;bottom:82px;transform:translateX(-50%);z-index:9;
      width:100vw;box-sizing:border-box;padding:0 10px;
      display:grid;grid-template-columns:minmax(0,1fr) auto minmax(0,1fr);
      align-items:center;gap:7px;pointer-events:none}
  #owlbar>*{pointer-events:auto}
  /* 庇护所正上方一行(12-01): 五个自动开关胶囊; 12-01晚改 owlbar 同款三列网格 ——
     中间列只放自动观战(按钮文字长短不一时 flex 整行居中会让中钮偏离庇护所竖直线, 用户点名录),
     左右 1fr 等宽 → 自动观战恒在 owlFab 正上方; 庇护所面板展开时被其盖住(13>9) */
  #owlrow2{position:fixed;left:50%;bottom:118px;transform:translateX(-50%);z-index:9;
      width:100vw;box-sizing:border-box;padding:0 10px;
      display:grid;grid-template-columns:minmax(0,1fr) auto minmax(0,1fr);
      align-items:center;gap:7px;pointer-events:none}
  #owlrow2>*{pointer-events:auto}
  #owl2L{display:flex;align-items:center;gap:7px;justify-self:end}
  #owl2R{display:flex;align-items:center;gap:7px;justify-self:start}
  #owlL{display:flex;align-items:center;gap:7px;justify-self:end}
  #owlR{display:flex;align-items:center;gap:7px;justify-self:start}
  /* 已点亮/角色位置: 页面右下角竖排(上=已点亮, 下=角色位置), 底边与 dock 底边齐平 */
  #owlstat{position:fixed;right:12px;bottom:52px;z-index:9;
      display:flex;flex-direction:column;align-items:flex-end;gap:6px}
  #owlstat .dstat{box-shadow:0 6px 20px rgba(0,0,0,.4)}
  /* mestat/pos绿常驻, cnt回退原胶囊配色(12-01晚用户); pos不在大世界=黄+文案"游戏未上线" */
  #owlstat #pos,#owlstat #mestat{color:#dfeaf8;border-color:rgba(123,216,143,.45);background:rgba(26,50,32,.90)}
  #owlstat #pos.ylw{color:#ffe08a;border-color:#8a7a2a;background:rgba(56,50,14,.92)}
  #mestat{cursor:pointer;user-select:none}
  /* 组队行点击=向左弹出当前世界玩家列表(12-01); 名字颜色=uid哈希色, 队友行绿框 */
  #peepop{position:fixed;right:12px;bottom:116px;z-index:10;width:236px;max-height:44vh;
      display:flex;flex-direction:column;overflow:hidden;
      border:1px solid rgba(123,216,143,.35);border-radius:13px;background:rgba(16,26,20,.96);
      box-shadow:0 10px 34px rgba(0,0,0,.5);
      opacity:0;visibility:hidden;pointer-events:none;transform:translateX(14px);
      transform-origin:bottom right;
      transition:transform .22s ease,opacity .18s ease,visibility .22s}
  #peepop.open{opacity:1;visibility:visible;pointer-events:auto;transform:none}
  .pphead{font-size:11px;color:#7bd88f;padding:7px 11px 5px;font-weight:600;letter-spacing:.5px}
  .ppbody{overflow-y:auto;padding:0 7px 7px}
  .prow{display:flex;align-items:center;justify-content:space-between;gap:8px;
      padding:4px 6px;border-radius:8px;font-size:12px;color:var(--tx)}
  .prow .pname{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:600}
  .prow .puid{color:var(--tx3);font:11px Consolas,ui-monospace,monospace;flex:none}
  .prow.mate{background:rgba(26,50,32,.75);border:1px solid rgba(123,216,143,.35)}
  .prow.mate .puid{color:#7bd88f}
  .pmate{font-size:10px;color:#7bd88f;border:1px solid rgba(123,216,143,.4);
      border-radius:7px;padding:0 5px;margin-left:4px;flex:none}
  /* 左下角(12-01): 牵手实时状态 + 好友挂机累计(挂机关/游戏关=整块隐藏) */
  #handstat{position:fixed;left:12px;bottom:12px;z-index:9;
      display:none;flex-direction:column;align-items:flex-start;gap:6px}
  #handstat .dstat{box-shadow:0 6px 20px rgba(0,0,0,.4)}
  /* 采集模式花/矿分层开关(12-04): 左下角, 采集开启才弹出; handstat同时上移让位 */
  #gsel{position:fixed;left:12px;bottom:12px;z-index:9;display:none;gap:8px}
  /* 开采集=胶囊淡入上滑进场(display none→flex会重放动画), 第二枚错峰更柔和;
     关采集=反向淡出下滑(.out), 动画播完JS再收display */
  #gsel .otg{animation:gselIn .3s ease both}
  #gsel .otg:nth-child(2){animation-delay:.07s}
  #gsel.out .otg{animation:gselOut .3s ease both}
  #gsel.out .otg:nth-child(2){animation-delay:.05s}
  @keyframes gselIn{from{opacity:0;transform:translateY(12px)}to{opacity:1;transform:none}}
  @keyframes gselOut{from{opacity:1;transform:none}to{opacity:0;transform:translateY(12px)}}
  /* 采集模式/自动放生: 从 dock 图标排搬到这一行, 与"庇护所"同款文字胶囊, 左侧小圆点表开关 */
  .otg{height:28px;padding:0 13px;box-sizing:border-box;display:inline-flex;align-items:center;
      cursor:pointer;border:1px solid rgba(148,184,222,.20);color:var(--tx2);border-radius:14px;
      background:var(--glass3);
      font-family:inherit;font-size:12px;font-weight:600;letter-spacing:.6px;white-space:nowrap;flex:none;
      box-shadow:0 6px 20px rgba(0,0,0,.45),0 1px 0 rgba(255,255,255,.05) inset;
      transition:color .18s,border-color .18s,background .18s,transform .18s}
  .otg i{width:6px;height:6px;border-radius:50%;background:currentColor;opacity:.4;margin-right:6px;
      flex:none;transition:opacity .18s,box-shadow .18s}
  .otg:hover{color:#fff;border-color:rgba(148,184,222,.44);transform:translateY(-2px)}
  .otg.on{color:#7bd88f;border-color:rgba(123,216,143,.42);background:rgba(26,50,32,.90)}
  .otg.on i{opacity:1;box-shadow:0 0 6px currentColor}
  .otg.off{color:var(--tx3);border-color:rgba(148,184,222,.14)}
  /* 11-29用户: "收灵感"=一次性动作按钮(非开关). 默认外观与"虚化"当前态一致 ——
     虚化平常是 .off 灰色, 故 act 也走灰色底(不抢眼), 点击才触发一次 */
  .otg.act{color:var(--tx3);border-color:rgba(148,184,222,.14)}
  .otg.act i{opacity:.4}
  .otg.act:hover{color:#fff;border-color:rgba(148,184,222,.44)}
  .otg.act:active{transform:translateY(0) scale(.96);color:#7bd88f;border-color:rgba(123,216,143,.5)}
  #owlFab{position:relative;
      height:28px;padding:0 13px;box-sizing:border-box;
      display:flex;align-items:center;justify-content:center;cursor:pointer;
      border:1px solid rgba(148,184,222,.20);color:var(--tx2);border-radius:14px;
      background:var(--glass3);
      font-size:12px;font-weight:600;letter-spacing:.6px;white-space:nowrap;
      box-shadow:0 6px 20px rgba(0,0,0,.45),0 1px 0 rgba(255,255,255,.05) inset;
      transition:transform .18s ease,color .18s,border-color .18s,box-shadow .18s,background .18s}
  #owlFab:hover{color:#fff;border-color:rgba(148,184,222,.44);
      transform:translateY(-2px);
      box-shadow:0 9px 22px rgba(0,0,0,.52)}
  #owlFab.on{color:var(--tx);border-color:rgba(148,184,222,.38);
      background:rgba(28,40,57,.94)}
  #owlpanel{position:fixed;left:50%;bottom:118px;z-index:13;width:min(660px,94vw); /* 13>浮窗12: 抽屉让位后三浮窗正好压在庇护所面板上, 12时奇遇文字渗进卡片 */
      display:flex;flex-direction:column;max-height:min(62vh,560px);overflow:hidden;
      border:1px solid rgba(148,184,222,.22);border-radius:18px;
      background:rgba(13,19,29,.96); /* 12-01晚用户: .78的--panel太透看不清, 近实底 */
      box-shadow:0 24px 62px rgba(0,0,0,.62);
      transform:translateX(-50%) translateY(24px) scale(.965);transform-origin:bottom center;
      opacity:0;visibility:hidden;pointer-events:none;
      transition:transform .3s cubic-bezier(.22,.9,.3,1),opacity .22s ease,visibility .3s}
  #owlpanel.open{opacity:1;visibility:visible;pointer-events:auto;
      transform:translateX(-50%) translateY(0) scale(1)}
  .opnum{font-size:10px;color:var(--tx3);border:1px solid var(--line2);border-radius:8px;
      padding:1px 6px;line-height:1.5}
  .oplock{font-size:10px;color:#93a0ae;border:1px solid rgba(148,163,184,.26);border-radius:8px;
      padding:1px 7px;line-height:1.5;background:rgba(148,163,184,.07);white-space:nowrap;
      display:flex;align-items:center;gap:4px}
  .oplock svg{width:10px;height:10px;fill:none;stroke:currentColor;stroke-width:2;
      stroke-linecap:round;stroke-linejoin:round}
  .ophead{display:flex;align-items:center;gap:9px;padding:12px 14px 10px;flex:none;
      border-bottom:1px solid var(--line);background:rgba(255,255,255,.015)}
  .optitle{font-size:13px;font-weight:600;color:var(--tx);letter-spacing:.4px}
  .opmeta{margin-left:auto;font-size:11px;color:var(--tx3);white-space:nowrap}
  /* 一行三组, 卡片纵向: 名字(带大型/小型/未解锁) 在上, 精灵图标在下 */
  #owlbody{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;
      padding:10px 10px 12px;min-height:0;overflow-y:auto;scrollbar-width:thin;
      scrollbar-color:rgba(148,184,222,.18) transparent}
  .obl{display:flex;flex-direction:column;gap:7px;padding:8px 9px 9px;border-radius:12px;cursor:pointer;
      border:1px solid rgba(148,184,222,.10);background:rgba(255,255,255,.022);
      transition:background .14s,border-color .14s,transform .14s}
  .obl:hover{background:rgba(148,184,222,.055);border-color:rgba(148,184,222,.26);transform:translateY(-1px)}
  .obtop{display:flex;align-items:center;gap:6px;min-width:0}
  .obtop b{font-size:13px;font-weight:600;color:#dfeaf8;overflow:hidden;min-width:0;
      text-overflow:ellipsis;white-space:nowrap}
  .otag{flex:none;font-size:9.5px;padding:0 6px;border-radius:7px;line-height:16px;
      border:1px solid var(--line2);color:var(--tx3)}
  .otag.big{color:var(--gold);border-color:rgba(255,209,102,.38);background:rgba(255,209,102,.08)}
  .otag.sml{color:#8fd8ff;border-color:rgba(143,216,255,.30);background:rgba(143,216,255,.07)}
  .otag.lk{color:#97a1ad;border-color:rgba(148,163,184,.26);
      background:rgba(148,163,184,.08)}
  .opets{display:flex;flex-wrap:wrap;gap:4px;align-items:center;min-height:36px}
  .owic{width:36px;height:36px;border-radius:10px;background:rgba(255,255,255,.055);
      border:1px solid var(--line);object-fit:contain}
  .opempty{font-size:11px;color:var(--tx3)}
  .obl.lk{opacity:.5;cursor:not-allowed;background:rgba(255,255,255,.012);
      border-color:rgba(148,184,222,.06)}
  .obl.lk:hover{background:rgba(255,255,255,.012);border-color:rgba(148,184,222,.10);transform:none}
  .obl.lk .obtop b{color:#98a1ad}
  .obl.lk .owic{filter:grayscale(1) brightness(.8)}
  .opfoot{padding:7px 14px;flex:none;border-top:1px solid var(--line);font-size:11px;
      color:var(--tx3);display:flex;align-items:center;gap:6px;background:rgba(255,255,255,.012)}
  .opfoot i{color:var(--ac);font-style:normal}
  /* ===== 我拥有的果实(11-28): 只放"进化链最底层icon + 名字"(如 喵喵果实), 不标数量/id ===== */
  .frgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(108px,100%),1fr));gap:6px;margin-top:8px}
  .frcard{display:flex;flex-direction:column;align-items:center;gap:5px;padding:10px 4px 8px;
      border:1px solid transparent;border-radius:13px;background:none;
      transition:background .15s,border-color .15s}
  .frcard:hover{background:rgba(255,255,255,.05);border-color:rgba(148,184,222,.20)}
  /* 图片不再套方块底/描边, 直接放透明精灵图, 尺寸放大到 64 */
  .frcard img{width:72px;height:72px;object-fit:contain;border:0;background:none;border-radius:0;
      filter:drop-shadow(0 3px 6px rgba(0,0,0,.45))}
  .frcard .eempty{width:72px;height:72px}
  .frcard span{font-size:11.5px;color:var(--tx);text-align:center;line-height:1.3;
      white-space:normal;word-break:break-word}
</style>
</head>
<body>
<div id="dock">
  <div id="dico">
  <button class="db" id="btnCfg" data-tip="配置"><svg viewBox="0 0 24 24"><path d="M20 7h-9"/><path d="M14 17H5"/><circle cx="17" cy="17" r="3"/><circle cx="7" cy="7" r="3"/></svg></button>
  <button class="db" id="btnMods" data-tip="mod管理"><svg viewBox="0 0 24 24"><rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="7" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/><rect x="13" y="13" width="7" height="7" rx="1.5"/></svg></button>
  <button class="db" id="btnPreset" data-tip="常用一键设置"><svg viewBox="0 0 24 24"><path d="M12 4l2.4 4.9 5.4.8-3.9 3.8.9 5.4-4.8-2.5-4.8 2.5.9-5.4L4.2 9.7l5.4-.8L12 4z"/></svg></button>
  <button class="db" id="btnHunt" data-tip="奇遇信息"><svg viewBox="0 0 24 24"><circle cx="12" cy="8" r="4"/><path d="M4 20c1.5-3.5 4.5-5 8-5s6.5 1.5 8 5"/></svg></button>
  <button class="db" id="btnRsv" data-tip="预留状态"><svg viewBox="0 0 24 24"><path d="M3 3v16a2 2 0 0 0 2 2h16"/><path d="M8 17v-4"/><path d="M13 17V7"/><path d="M18 17v-7"/></svg></button>
  <span class="dsep"></span>
  <button class="db" id="btnOpenMods" data-tip="打开mods文件夹"><svg viewBox="0 0 24 24"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7z"/></svg></button>
  <button class="db" id="btnOpenCfg" data-tip="打开配置目录"><svg viewBox="0 0 24 24"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7z"/><circle cx="15" cy="13" r="1.6"/></svg></button>
  <span class="dsep"></span>
  <button class="db" id="btnCleanMod" data-tip="清理mod日志"><svg viewBox="0 0 24 24"><path d="M19.5 4.5 13 11"/><path d="M13 11l-3.4-1.4a2 2 0 0 0-2.4.8L3.5 16l4.5 4.5 5.6-3.7a2 2 0 0 0 .8-2.4z"/><path d="M7.2 14.4l2.4 2.4"/></svg></button>
  <button class="db" id="btnCleanCrash" data-tip="清理游戏全部日志"><svg viewBox="0 0 24 24"><path d="M4 7h16M9 7V5h6v2M6 7l1 13h10l1-13M10 11v6M14 11v6"/></svg></button>
  <button class="db" id="reset" data-tip="重置探索进度"><svg viewBox="0 0 24 24"><path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/><path d="M12 7v5l4 2"/></svg></button>
  </div>
</div>
<button class="otg on" id="uidbtn" data-tip="当前配置归属(多开按登录uid隔离; 点击选择账号)" style="position:fixed;bottom:30px;left:-999px;z-index:12;display:none"><i></i><span id="uidbtnTx">配置: —</span></button>
<div id="uidpop" style="position:fixed;z-index:30;display:none;flex-direction:column;gap:6px;min-width:170px;background:var(--panel);border:1px solid rgba(148,184,222,.3);border-radius:16px;padding:8px;box-shadow:0 12px 40px rgba(0,0,0,.55)"></div>
<div id="bindmask" style="position:fixed;inset:0;background:rgba(2,4,8,.86);z-index:60;display:none;align-items:center;justify-content:center;backdrop-filter:blur(5px)">
  <div style="width:min(480px,92vw);background:var(--panel);border:1px solid rgba(148,184,222,.3);border-radius:16px;padding:22px 24px;box-shadow:0 18px 60px rgba(0,0,0,.6)">
    <b style="font-size:15px;color:var(--tx)">请先绑定游戏根目录</b>
    <div class="note" style="margin:8px 0 14px">点击下方按钮 <b>弹出系统文件夹选择框</b>, 选中包含 <b>Win64\\NRC\\Content\\Paks</b> 的目录。多开有多份游戏目录时, 绑定第一份后可稍后在 <b>mod管理</b> 里添加其余目录。</div>
    <div style="display:flex;gap:8px;align-items:center">
      <button class="mini" id="bindpick" style="padding:10px 20px;color:#7bd88f;border-color:rgba(123,216,143,.45)">📂 选择文件夹</button>
      <span id="bindpicked" style="font-size:11px;color:var(--tx3);word-break:break-all;flex:1"></span>
    </div>
    <div id="binderr" style="color:#ff8a8a;font-size:11px;margin-top:8px;min-height:14px"></div>
  </div>
</div>
<canvas id="cv"></canvas>
<div id="natbar"><div id="natmarks"></div><div class="nhwrap"><span class="nhead">当前战斗</span><div id="naticons"></div></div><span id="natsegs"></span></div>
<div id="fpsbox"><div id="fptitle">游戏帧率</div>
<div class="frow1"><b id="fpsnum">--</b><i id="fpsbg">前台</i></div>
<div class="frow2"><input id="fpsin" type="number" min="0" max="240" placeholder="后台帧数">
<button id="fpsok">设置</button><button id="fpsdef" title="恢复引擎默认: 不干预后台帧数">游戏默认</button></div>
<div id="fpsstat"><span>avg <b id="fsa">-</b></span><span>max <b id="fsx">-</b></span>
<span title="统计剔除≤40的采样(后台/切换噪声)">min <b id="fsn">-</b></span></div></div>
<div id="webtoast"></div>
<div id="plist">
  <div class="phead">
    <span class="ptab on" data-t="pet">精灵探测 <span class="pc" id="pcnt">0</span></span>
    <span class="ptab" data-t="chat">附近的玩家 <span class="pc" id="pcnt3"></span></span>
  </div>
  <div class="frow2" id="pfilter" style="display:none"></div>
  <div id="peeps" style="display:none"></div>
  <div class="pbody" id="pbody"></div>
  <div id="ptab" title="收起/展开"><span id="parr">◂</span><span class="pc2" id="pcnt2"></span></div>
</div>
<div id="hpanel">
  <div id="hptitle">奇遇信息</div>
  <div class="hrow"><span>出没速度</span><b id="hpSpd">0</b><i id="hpLast">星光/奇遇</i></div>
  <div class="hrow"><span>本轮星光</span><b id="hpSpd2">0</b><i id="hpAvg">只均0</i></div>
  <div class="hrow"><span>奇遇</span><b id="hpTot">0</b><i>个</i></div>
  <div class="hrow"><span>类型</span><b id="hpFlav" style="flex:1;text-align:right;font-size:11px">-</b></div>
  <div class="hrow"><span>清理速度</span><b id="hpClr">0</b><i>s/奇遇</i></div>
  <div class="hrow"><span>清完预计</span><b id="hpEta">0</b></div>
</div>
<div id="rpanel">
  <div id="rptitle">预留状态<b id="rpon"></b></div>
  <div id="rpbody"></div>
</div>
<div id="owlrow2"><div id="owl2L"><button class="otg off" id="btnAim" title="自瞄辅助"><i></i>自瞄</button><button class="otg off" id="btnChess" title="奇遇自动清场"><i></i>奇遇清场</button><button class="otg on" id="btnNoenc" title="免战（接触不开战）"><i></i>免战</button></div><button class="otg off" id="btnWatch" title="自动观战"><i></i>自动观战</button><div id="owl2R"><button class="otg off" id="btnFlower" title="自动命定花种"><i></i>自动花种</button><button class="otg off" id="btnLegend" title="自动传说精灵"><i></i>自动传说</button></div></div>
<div id="owlbar"><div id="owlL"><button class="otg on" id="btnGather" title="采集模式"><i></i>采集</button><button class="otg off" id="btnAutoRel" title="容量自动放生"><i></i>自动放生</button><button class="otg off" id="btnCrowd" title="人群隐藏"><i></i>隐藏人群</button></div><div id="owlFab" title="眠枭庇护所传送（点击展开）">庇护所</div><div id="owlR"><button class="otg off" id="btnAfk" title="好友挂机"><i></i>好友挂机</button><button class="otg on" id="btnFade" title="去虚化（关=人物近距虚化恢复）"><i></i>虚化</button><button class="otg act" id="btnHome" title="家园灵感一键收集（点一下触发一次）"><i></i>灵感</button></div></div>
<div id="handstat"></div>
<div id="gsel"><button class="otg on" id="gt_plant" title="底图花点显示开关"><i></i>显示花</button><button class="otg on" id="gt_ore" title="底图矿点显示开关"><i></i>显示矿</button></div>
<div id="peepop"></div>
<div id="owlstat"><div class="dstat" id="mestat">—</div><div class="dstat" id="cnt">已点亮 0 格</div><div class="dstat" id="pos">—</div></div>
<div id="uidbar" style="position:fixed;right:12px;bottom:14px;display:flex;align-items:center;gap:6px;background:var(--glass2);border:1px solid var(--line);border-radius:10px;padding:4px 8px;z-index:20">
  <span style="font-size:11px;color:var(--tx3)">UID</span>
  <input id="uidedit" autocomplete="off" placeholder="自定义UID" style="width:130px;background:transparent;border:none;outline:none;color:var(--tx);font-size:12px">
  <span id="uidst" style="font-size:10px;color:var(--tx3)"></span>
</div>
<div id="owlpanel">
  <div class="ophead">
    <span class="optitle">庇护所传送</span>
    <span class="opnum" id="owlmeta"></span>
    <span class="oplock" id="owllock" style="display:none"></span>
  </div>
  <div id="owlbody"></div>
  <div class="opfoot"><span>双击庇护所直接传送 · 点空白/再点「庇护所」收起</span><span style="margin-left:auto" id="owlvia"></span></div>
</div>
<div id="drawer">
  <button class="dclose" id="dclose" title="收起抽屉"><svg viewBox="0 0 24 24"><path d="M18 6 6 18M6 6l12 12"/></svg></button>
  <div class="dhead">
    <span class="dtab" data-t="stats">统计</span>
    <span class="dtab" data-t="bag">精灵背包</span>
    <span class="dtab" data-t="owl">我拥有的果实</span>
    <span style="flex-basis:100%;height:0"></span>
    <span class="dtab" data-t="aim">自瞄设置</span>
    <span class="dtab" data-t="chess">清理奇遇设置</span>
    <span class="dtab" data-t="flower">自动花种设置</span>
    <span class="dtab" data-t="friend">牵手挂机设置</span>
    <span class="dtab" data-t="remote">远程购买</span>
    <select id="cfguidSel" data-tip="配置归属账号(多开隔离): 当前活跃=跟随最新登录客户端" style="margin-left:auto;align-self:center;padding:3px 8px;border:1px solid var(--line);border-radius:10px;background:rgba(22,32,47,.6);color:var(--tx2);font-size:11px;max-width:130px;display:none"></select>
  </div>
  <div class="dbody" id="dbody"></div>
  <div id="dfoot"></div>
</div>
<div id="mmask"></div>
<div id="psetov">
  <div id="pset">
    <h3>常用一键设置<span id="psclose" title="关闭">×</span></h3>
    <div id="psnote">保存=快照当前 mod 开关组合 + 全部配置；应用=按该档案恢复(mod pak 需游戏已关, 配置热生效)。点档案名也可直接应用。</div>
    <div class="psrow"><input id="ps_name" maxlength="24" placeholder="档案名, 如: 日常挂机 / 抓宠日"><button class="mini" id="ps_save" title="把当前所有mod开关+4份mod配置存进该档案">保存当前设置</button></div>
    <div id="ps_list"></div>
  </div>
</div>
<div id="bagov"><div id="bagovc"></div></div>
<div id="mpanel">
  <div id="mhead"><b>mod管理</b><span id="mpath" title="点击添加游戏根目录(多开=多份目录, mod装卸对全部目录生效)"></span><button class="mini" id="mallmain" style="margin-left:8px;padding:3px 10px;flex:none;color:#7bd88f;border-color:rgba(123,216,143,.45)">启动主要功能</button><button class="mini" id="malloff" style="margin-left:8px;padding:3px 10px;flex:none;color:#ffd166;border-color:#7a5a20">全取消</button><span id="mclose">✕</span></div>
  <div id="mdirlist" style="display:none;padding:6px 14px 0;font-size:11px;color:var(--tx3);line-height:1.9;word-break:break-all"></div>
  <div id="mbody"></div>
  <div id="mfoot"></div>
</div>
<script>
const __BUILD='__BUILD_ID__'; // 版本握手: /data.build不一致=旧标签跑旧JS(新exe已起)→自动重载一次
const FULL=10240, CELL=2000, GRID=255;
const PXCM=49.8046875, BASE_X=306000, BASE_Y=306000;
const cv=document.getElementById('cv'), ctx=cv.getContext('2d');
let mapImg=null, mapHi=null, mapHiMs=0, mapSm=null, mapMd=null, mapSmPending=false;
// 11-29: 雾图按"世界坐标"缓存(替代原来的屏幕坐标 fogCv). 只在 cells 变化时重建,
//   每帧用与底图相同的源矩形参数贴图, 纯 source-over, 无每帧重建/无 destination-out.
let fogImg=null, fogVer=-1;
let maskVer=0;   // 11-29: cells 遮罩版本, 变化时触发雾图重建
const FOGPX=2048;   // 雾图分辨率: 覆盖整个世界(10240源px)
let view={z:0, ox:0, oy:0};
// 11-29: 缩放热窗口 —— 滚轮/缩放动画后 600ms 内视为"运动中", 底图采样降 medium 省 bicubic 开销.
// 必须在 draw()/wheel 之前声明(let 有 TDZ, 晚声明会在首次赋值时抛错).
let zoomT=0;
// 11-29: 缩放落定后的"缓冲窗口"时间戳 —— 期间仍走 4096 缩略层 + medium 采样,
//   避免动画结束瞬间切回 8192 原图做 bicubic 全量重采样(6700万像素)造成的"结束时卡一下".
let zoomFixT=0;
function zoomHot(){ return performance.now()-zoomT < 600; }
function zoomSettling(){ return zoomFixT>0 && performance.now()-zoomFixT < 260; }
let W=0, H=0, DPR=1; // CSS逻辑尺寸+设备像素比(11-11修模糊: backing=CSS×DPR, 逻辑坐标不变)
let follow=true; // 自动视角跟随; 拖拽或解锁按钮后关闭
let cells=new Set(), radius=3000, player=null, pets=[], people=[];
/* 实体残影(11-28闪烁根治): 服务器流式加载/玩家进出→pets/people集合每轮询变血=图标瞬消
   瞬现(位置平滑系统管不了"消失"). 消失实体留2.5s残影在最后位置(40%后渐隐), 期间回归
   =原地复活零闪烁; 真被采/被抓的宠2.5s后淡出. */
const GHOST_MS=2500;
let ghostsActive=false, lastGhostT=0;
const petSeen=new Map(), pplSeen=new Map();
let aimrange=5500; // 范围圈显隐随自瞄开关(btnAim.on), 无独立dock钮(11-27晚用户指令)
// 采集模式(采集mod→gather.txt→/data.gather): 行=[wm,x,y,mc,rt], rt=-1=活点, >=0=次日刷新
let gather=null, gmode=localStorage.getItem('gmode')!=='0';
let gshow={ore:localStorage.getItem('g_ore')!=='0',plant:localStorage.getItem('g_plant')!=='0'}; /* 花/矿分层显示(12-04) */
let gMap=null; // gather_map.json: models[mc]={t:'ore'|'plant',i:iconid}, icons[id]=产物名
let glive=null; // v4实时态: /data.glive {cid:[x,y]} 采集物活实体(NPCModule注册表→live.txt)
let gcol=null; // v5已采持久态: /data.gcol {cid:1} 当日已采cid(mod记collected.txt), 全中=点恒灰
/* v6本地已采持久态(11-27优化): Lua collected.txt实测从未生成+gather.txt=0行,
   网页灰化只剩"近身80m瞬时判定", 玩家一离开该区域就变回未收集. 本层在近身判定命中时
   把该静态点全部cid记入localStorage(按UTC日失效, 与collected.txt当日语义一致),
   离开后仍按已采灰化; 活点回归(live)即次日刷新→自动解除. 纯本地零协议. */
const GCOL_DAY=Math.floor(Date.now()/1000/86400);
const GCOL_LS='roc_gather_collected';
let gcolLocal;
try{ const o=JSON.parse(localStorage.getItem(GCOL_LS)||'{}');
  gcolLocal=(o.day===GCOL_DAY&&Array.isArray(o.ids))?new Set(o.ids):new Set(); }catch(e){ gcolLocal=new Set(); }
let gcolLocalDirty=false, gcolFlushT=0;
function markGcol(cids){ if(!cids||!cids.length) return;
  let ch=false; for(const cid of cids){ if(!gcolLocal.has(cid)){ gcolLocal.add(cid); ch=true; } }
  if(ch) gcolLocalDirty=true; }
function flushGcolLocal(){ if(!gcolLocalDirty) return; gcolLocalDirty=false;
  try{ localStorage.setItem(GCOL_LS,JSON.stringify({day:GCOL_DAY,ids:[...gcolLocal]})); }catch(e){} }
function unmarkGcol(cids){ if(!cids) return;
  for(const cid of cids){ if(gcolLocal.delete(cid)) gcolLocalDirty=true; } }
fetch('/gmap.json').then(r=>r.json()).then(j=>{gMap=j;buildGatherBuckets();}).catch(()=>{});
loadOwl(); // 眠枭庇护所静态点位(内嵌owls.json) + 现状(owl/live)
const gIcons={}; // iconid -> Image|undefined(加载中)
function gIcon(id){
  if(!id || gIcons[id]!==undefined) return gIcons[id];
  const im=new Image(); im.src='/gi.png?s='+id;
  gIcons[id]=im; return im;
}
/* 采集点空间桶(11-27优化): 3699静态点每帧全量w2s+裁剪+sort=采集模式卡顿主因.
   按世界地图px分32×32桶(FULL 8192/GBUCKET 256), draw只遍历视口覆盖的桶,
   静止小视野从3699点降到~百点; 缩到全图时桶全命中但那时本就该画全部. */
const GBUCKET=256;
const gBuckets=new Map();
function buildGatherBuckets(){
  gBuckets.clear();
  if(!gMap||!gMap.points) return;
  for(const p of gMap.points){
    p._wx=(p.x-BASE_X)/PXCM; p._wy=(p.y-BASE_Y)/PXCM;
    p._sk='s'+((p.c&&p.c.length)?p.c[0]:p.x)+'_'+p.y;
    const k=Math.floor(p._wx/GBUCKET)+','+Math.floor(p._wy/GBUCKET);
    let b=gBuckets.get(k); if(!b){ b=[]; gBuckets.set(k,b); }
    b.push(p);
  }
}
/* 采集图标离屏缓存(11-27优化): 原每点save+clip+drawImage+restore+arc+stroke=6次canvas态切换/点,
   预烘焙"白圆底+图标+描边"到64²离屏canvas, draw逐点只1次drawImage+缩放. */
const gIconCells={};
function gIconCell(id,type){
  if(!id) return null;
  if(gIconCells[id]!==undefined) return gIconCells[id];
  const im=gIcon(id);
  if(!im.complete||!im.naturalWidth) return null;
  const S=64, cn=document.createElement('canvas'); cn.width=cn.height=S;
  const c=cn.getContext('2d'), rad=S/2-2;
  const ring=(type==='ore')?'rgba(126,192,238,.7)':'rgba(143,206,159,.7)';
  c.save(); c.beginPath(); c.arc(S/2,S/2,rad,0,7); c.fillStyle='#fff'; c.fill(); c.clip();
  c.drawImage(im,2,2,S-4,S-4); c.restore();
  c.beginPath(); c.arc(S/2,S/2,rad,0,7); c.lineWidth=1.6; c.strokeStyle=ring; c.stroke();
  gIconCells[id]=cn; return cn;
}
let uidSaveT=0;
function wireUid(){
  const inp=document.getElementById('uidedit'); if(!inp) return;
  try{ if(document.activeElement!==inp){ inp.value=(cfgData&&cfgData.files&&cfgData.files['UidText.txt']&&cfgData.files['UidText.txt'].keys&&cfgData.files['UidText.txt'].keys.uid_text)||''; } }catch(e){}
  inp.oninput=()=>{
    clearTimeout(uidSaveT);
    uidSaveT=setTimeout(async()=>{
      const st=document.getElementById('uidst');
      const err=await postJson('/cfg',{uid:cfgUid(),file:CFG_FILES.uid,set:{uid_text:inp.value.trim()}});
      if(st) st.textContent=err?('失败:'+err):('已保存 '+(inp.value.trim()===''?'(隐藏)':'游戏内约1秒生效'));
    },700);
  };
}
function petUid(p){ // 稳定uid: 同点位堆叠宠逐只区分, 选中不再按坐标距离误命中
  // FNV-1a(k) 代替序号Map: 旧版Map满8000整体clear→全场uid换血→smoothPos认领风暴=图标疯狂闪烁
  // 坐标250cm量化: 野宠原地闲逛摆动(11-27实测56%轮询坐标有微变)不再换uid→smoothPos槽零churn
  const k=Math.round(p.x/250)+'|'+Math.round(p.y/250)+'|'+p.bid+'|'+p.lv+'|'+p.mt;
  let h=2166136261>>>0;
  for(let i=0;i<k.length;i++){ h^=k.charCodeAt(i); h=Math.imul(h,16777619)>>>0; }
  return h;
}

function minZ(){return Math.max(W/FULL, H/FULL);}
// 11-29 定档缩放表: 25% ~ 116%, 8 档等比(每档 ×1.246 左右).
// 等比的好处是每一档的观感变化一致(不会出现"低倍跳太多、高倍跳不动").
// 11-29 无极缩放: 范围 25% ~ 116%(用户指定 x25~x116), 滚轮每格 ×1.15 连续变化.
// 之前定档(8档)虽消除了卡顿但太生硬, 用户要求"无极"; 卡顿根源(迷雾层)已单独修复,
// 缩放本身可回归连续. 用 zoomStep 返回"目标倍率"而非档位.
const ZOOM_MIN=0.25, ZOOM_MAX=1.16, ZOOM_FACTOR=1.15;
function zoomStep(dir){
  const lo=Math.max(minZ(), ZOOM_MIN);   // 有效下限: 不能低于铺满窗口所需, 也不低于 25%
  if(dir>0){ // 放大
    const nz=view.z*ZOOM_FACTOR;
    return nz>view.z?Math.min(ZOOM_MAX, nz):null;
  }else{     // 缩小
    const nz=view.z/ZOOM_FACTOR;
    return nz<view.z?Math.max(lo, nz):null;
  }
}
/* 给定目标倍率与期望偏移, 返回夹到合法范围后的偏移(不露黑边) */
function clampOX(ox,z){ return Math.min(0, Math.max(W-FULL*z, ox)); }
function clampOY(oy,z){ return Math.min(0, Math.max(H-FULL*z, oy)); }
function clampView(){ // 地图恒铺满视口, 任何缩放平移都不露黑边
  view.z=Math.max(view.z, minZ());
  view.ox=Math.min(0, Math.max(W-FULL*view.z, view.ox));
  view.oy=Math.min(0, Math.max(H-FULL*view.z, view.oy));
}
function centerOn(wx,wy){
  view.ox=W/2-wx*view.z; view.oy=H/2-wy*view.z;
  clampView();
}
let panAnim=null, panInertia=null, dragVX=0, dragVY=0;
function endZoomAnim(){ if(zCss){ cv.style.transform='scale(1)'; zCss=null; targetZ=null; } }  // 保留合成层, 见 tick 内注释
function panTo(wx,wy){ // 平滑滑向目标(450ms ease-out cubic, 拖拽/滚轮中断)
  endZoomAnim(); panInertia=null;
  panAnim={sx:view.ox,sy:view.oy,tx:W/2-wx*view.z,ty:H/2-wy*view.z,t0:performance.now(),dur:450};
}
function initCam(){
  view.z=Math.max(minZ(), 0.5);
  centerOn(FULL/2, FULL/2);
}
addEventListener('resize', ()=>{sizeCanvas(); draw();
  // 窗口变宽后旧锚点同样不贴右(同"不回最右"症状): 没拖过的浮窗重贴最右
  if(!hpUserMoved && $('hpanel').classList.contains('open')){ hpX=Math.max(plistClosed?12:292, window.innerWidth-$('hpanel').offsetWidth-14); hpPlace(); }
  if(!fpUserMoved && $('fpsbox').classList.contains('open')){ fpX=Math.max(plistClosed?12:292, window.innerWidth-$('fpsbox').offsetWidth-14); fpPlace(); }
  if(!rpUserMoved && $('rpanel').classList.contains('open')){ rpX=Math.max(plistClosed?12:292, window.innerWidth-$('rpanel').offsetWidth-14); rpPlace(); }
});
function sizeCanvas(forceDpr){
  // DPR修复(11-11"图标/头像全模糊"根因): backing=CSS×devicePixelRatio, 之前backing=CSS
  // 像素, Windows 125%/150%缩放下浏览器整体拉伸→全画布糊. 逻辑坐标系(W,H)不变.
  // 11-29: 缩放动画期可用 forceDpr=1 临时降分辨率 —— 2x DPR 全屏画布=830万像素,
  //       每帧 GPU scale 重采样这么大纹理是"缩放必卡"的确定性来源(合成器开销, DRAWPROF 测不到).
  // 11-29 性能: DPR 上限收到 1.5. 画布像素量 = (W*DPR)*(H*DPR), DPR 2→1.5 省 44% 光栅化.
  //   性能面板实测"绘制"占 3.4s 是卡顿主因, 而 DPR2 下画布 3840×2160 = 830万像素/帧.
  //   1.5 在 Windows 125%/150% 缩放下仍能覆盖多数场景, 肉眼与 2 差别很小.
  DPR=forceDpr || Math.min(1.5, window.devicePixelRatio||1);
  W=innerWidth; H=innerHeight;
  cv.width=Math.round(W*DPR); cv.height=Math.round(H*DPR);
  cv.style.width=W+'px'; cv.style.height=H+'px';
  ctx.setTransform(DPR,0,0,DPR,0,0);
  ctx.imageSmoothingQuality='medium'; // high=bicubic=跟随模式掉帧元凶之一(11-12), medium=双线性+ mip视觉几乎无差
  fpsRelayout=true; // 窗口尺寸变了→FPS浮窗宽度跟随三窗链重锚(11-27 syncFps签名缓存后需显式置脏)
}

/* 自动视角: 无按钮 — 拖动底图=自动释放跟随, 停止拖动5秒后自动回锁(用户11-25指令) */
let camRelockT=null;
function camRelock(){
  if(camRelockT) clearTimeout(camRelockT);
  camRelockT=setTimeout(()=>{ camRelockT=null; if(!follow){ follow=true; draw(); } }, 5000);
}
cv.addEventListener('mousedown', e=>{
  panAnim=null; panInertia=null; dragVX=0; dragVY=0; // 用户接管视角=取消跳转滑动/惯性滑行
  if(zCss){ endZoomAnim(); clampView(); draw(); } // 拖拽接管: 摘变换渲染插值态, 防残帧闪变
  cv._moved=false; cv._pt=performance.now();
  cv.classList.add('drag'); cv._p={x:e.clientX,y:e.clientY};
});
addEventListener('mouseup', e=>{
  if(cv._p && cv._moved){
    camRelock(); // 只在真拖动过后才安排回锁(纯点击跳转=保持自由)
    // 甩动惯性滑行(11-27晚无人机顿感): 松手速度EMA超阈值才起滑; 距离∝速度(封顶2.5px/ms)
    const sp0=Math.hypot(dragVX,dragVY);
    if(!follow && sp0>0.15)
      panInertia={vx:dragVX, vy:dragVY, sp:Math.min(sp0,2.5), ox0:view.ox, oy0:view.oy, t0:performance.now()};
  }
  dragVX=0; dragVY=0; cv._p=null; cv._pt=0; cv.classList.remove('drag');
});
addEventListener('mousemove', e=>{
  if(cv._p && cv.classList.contains('drag')){
    const dx=e.clientX-cv._p.x, dy=e.clientY-cv._p.y;
    const nw=performance.now(), dt=Math.min(64, Math.max(1, nw-cv._pt)); cv._pt=nw;
    if(dx||dy){
      cv._moved=true;
      zoomAnim=null;   // 11-29: 拖拽接管, 打断缩放过渡(否则两套插值抢 view)
      if(follow) follow=false; // 拖动底图=自动释放
      view.ox+=dx; view.oy+=dy;
      cv._p={x:e.clientX,y:e.clientY};
      dragVX=dragVX*0.75+(dx/dt)*0.25; dragVY=dragVY*0.75+(dy/dt)*0.25; // 速度EMA(px/ms)
      needDraw=true; markMotion(); // 只置脏由tick按rAF节流(11-27晚: 每次mousemove直draw=高回报率鼠标下风暴=拖动卡顿根因)
    }else{
      dragVX*=0.6; dragVY*=0.6; // 零位移事件=停顿: 衰减动量(防停手后惯性误触发)
    }
  }
});
cv.addEventListener('wheel', e=>{
  e.preventDefault();
  panAnim=null; panInertia=null;
  zoomT=performance.now();
  /* ===== 11-29 无极缩放 + 平滑过渡 =====
     范围: 25%~116%(用户指定 x25~x116), 滚轮每格 ×1.15 连续变化.
     过渡: 不用 transform —— 那会让画布变成 GPU 合成层, 每次进出都要把整块 backing
           重新光栅化(性能面板"绘制"3.4s / INP 908ms 的根因).
           改为在主线程逐帧插值 view.z/ox/oy 后直接 draw(). 实测整帧 draw 仅 0.12ms,
           远低于 16.7ms 预算.
     锚点: 鼠标位置(用户指定), 指针下的世界点全程保持不动. */
  const next=zoomStep(e.deltaY<0?1:-1);
  if(next===null) return;                    // 已到边界
  const wx=(e.clientX-view.ox)/view.z, wy=(e.clientY-view.oy)/view.z;
  // 终点: 同一世界点仍落在指针下
  const ex=e.clientX-wx*next, ey=e.clientY-wy*next;
  // 连滚: 以当前正在插值的状态为新起点(无缝续滑, 不跳帧)
  const z0=view.z, ox0=view.ox, oy0=view.oy;
  const nx=clampOX(ex,next), ny=clampOY(ey,next);
  zoomAnim={z0:z0, ox0:ox0, oy0:oy0, z1:next, ox1:nx, oy1:ny,
            t0:performance.now(), dur:120};   // 无极细粒度: 120ms 更跟手
  needDraw=true; markMotion();
},{passive:false});

/* ---- 11-29: 高倍率视口切片 Worker ----
   问题: 高倍率(z>=1)必须用 8192 原图才清晰, 但主线程对 67MP 纹理做 bicubic 重采样要 1 秒+,
        造成"缩放停下卡一下".
   解法: 把"从原图裁出当前视口区域 + 缩放到目标尺寸"整个放到 Worker 里做, 产出小图(≤2048px),
        主线程只贴这张小图 —— 细节等价于原图裁切, 但采样规模只有几十分之一.
   时机: 每次缩放落定(260ms)后请求一次切片; 平移/换倍率时按需重取. */
let sliceBmp=null, sliceKey='', slicePending=false, sliceWorker=null, sliceSent=0;
function sliceWorkerInit(){
  if(sliceWorker) return true;
  try{
    const code=`
let bmp=null;
self.onmessage=async e=>{
  const m=e.data||{};
  if(m.t==='src'){
    try{
      const r=await fetch(m.url); const b=await r.blob();
      bmp=await createImageBitmap(b);
      self.postMessage({t:'ready', w:bmp.width, h:bmp.height});
    }catch(err){ self.postMessage({t:'err', msg:String(err&&err.message||err)}); }
  }else if(m.t==='cut'){
    if(!bmp){ self.postMessage({t:'err', msg:'no-src'}); return; }
    try{
      const b=await createImageBitmap(bmp, m.sx, m.sy, m.sw, m.sh,
        {resizeWidth:m.dw, resizeHeight:m.dh, resizeQuality:'high'});
      self.postMessage({t:'slice', key:m.key, bmp:b, sx:m.sx, sy:m.sy, sw:m.sw, sh:m.sh, view:m.view}, [b]);
    }catch(err){ self.postMessage({t:'err', msg:String(err&&err.message||err)}); }
  }
};`;
    sliceWorker=new Worker(URL.createObjectURL(new Blob([code],{type:'text/javascript'})));
    sliceWorker.onmessage=e=>{
      const m=e.data||{};
      if(m.t==='ready'){
        sliceReady=true;
        requestSlice();        // 源图就绪 → 立即切一片当前视口
        needDraw=true;
      }else if(m.t==='slice'){
        if(!m.bmp || !m.bmp.width || !m.bmp.height){ if(window.jserr) jserr('slice:bad-bmp'); }
        else{
          if(sliceBmp && sliceBmp.close) sliceBmp.close();
          sliceBmp=m.bmp; sliceKey=m.key;
          sliceRect={sx:m.sx, sy:m.sy, sw:m.sw, sh:m.sh};
          sliceView=m.view;
          slicePending=false; needDraw=true;
        }
      }else if(m.t==='err'){
        sliceReady=false; slicePending=false; if(window.jserr) jserr('slice:'+(m.msg||'?'));
      }
    };
    sliceWorker.onerror=()=>{ sliceReady=false; slicePending=false; sliceWorker=null; };
    sliceReady=false;
    sliceWorker.postMessage({t:'src', url:location.origin+'/map.jpg'});
    return true;
  }catch(err){ sliceWorker=null; sliceReady=false; return false; }
}
let sliceReady=false, sliceRect=null, drawSliceUse=false, sliceView=null;
/* 当前视口是否完全落在已有切片区域内(切片带 20% 余量, 所以小幅平移仍可用).
   11-29 关键: 还必须校验缩放倍率一致 —— 切片是按请求时的 z 裁出并缩放成固定像素的,
   倍率变了却继续用旧切片 → 切片按新 z 绘制, 尺寸/位置全错 = "底图错乱".
   留 2px 容差防浮点抖动, 倍率容差 1e-3. */
function sliceCovers(){
  if(!sliceRect || !sliceView) return false;
  if(Math.abs(view.z - sliceView.z) > 1e-3) return false;   // 倍率不符 → 必须重切
  const r=sliceRect, z=view.z;
  const x0=-view.ox/z, y0=-view.oy/z;
  const x1=(W-view.ox)/z, y1=(H-view.oy)/z;
  return x0>=r.sx-2 && y0>=r.sy-2 && x1<=r.sx+r.sw+2 && y1<=r.sy+r.sh+2;
}
/* 计算并请求一片视口切片: 输出宽度=min(2048, 视口需要的设备像素) */
function requestSlice(){
  if(!sliceReady || !sliceWorker) return;
  const z=view.z;
  // 视口在源图中的区域(相对 8192). 先算未裁剪值, 再统一夹到 [0,FULL]:
  //   sx/sy 夹到 0 后, sw/sh 必须以夹后的 sx/sy 为基准重算, 否则切片区域偏移.
  let x0=-view.ox/z, y0=-view.oy/z;
  let x1=(W-view.ox)/z, y1=(H-view.oy)/z;
  // 11-29: 向外扩 20% 余量 —— 切片只盖住当前视口时, 缩放动画中/轻微平移立刻出界,
  //   出界瞬间要回退到 4096 层, 观感上是"放大后底图忽然变糊/消失". 留余量可平滑过渡.
  const padX=(x1-x0)*0.20, padY=(y1-y0)*0.20;
  x0-=padX; y0-=padY; x1+=padX; y1+=padY;
  x0=Math.max(0,Math.min(FULL,x0)); y0=Math.max(0,Math.min(FULL,y0));
  x1=Math.max(0,Math.min(FULL,x1)); y1=Math.max(0,Math.min(FULL,y1));
  const sx=x0, sy=y0, sw=x1-x0, sh=y1-y0;
  if(!(sw>4 && sh>4 && isFinite(sw) && isFinite(sh))) return;
  // 输出尺寸: 覆盖屏幕设备像素, 上限 2048 宽
  const dw=Math.min(2048, Math.max(64, Math.round(W*DPR)));
  const dh=Math.max(1, Math.min(2048, Math.round(dw*sh/sw)));
  if(!isFinite(dw)||!isFinite(dh)) return;
  const key=[sx.toFixed(1),sy.toFixed(1),sw.toFixed(1),sh.toFixed(1),dw,dh].join(',');
  if(key===sliceKey || key===sliceSent) return;
  sliceSent=key;
  sliceWorker.postMessage({t:'cut', key:key, sx:sx, sy:sy, sw:sw, sh:sh, dw:dw, dh:dh,
    view:{z:view.z, ox:view.ox, oy:view.oy}});
}

/* ---- 11-29: 迷雾层 Worker(OffscreenCanvas) ----
   每帧的"半分辨率整屏填充 + destination-out 合成 mask"是网页最大的像素开销之一.
   移到 Worker 后主线程只做一次 drawImage(fogBmp) 贴图, 不阻塞输入/滚动.
   降级: 无 OffscreenCanvas / Worker 创建失败 → 自动回退原主线程实现. */
let fogWorker=null, fogWorkerOK=false, fogBmp=null, fogBmpPending=false, fogOffCv=null;
let fogGen=0, fogSentGen=0;
function fogWorkerInit(){
  if(fogWorker) return;
  try{
    const code=`
let ocv=null, octx=null, seedMask=null, seedGen=-1;
self.onmessage=e=>{
  const m=e.data||{};
  if(m.t==='init'){
    ocv=new OffscreenCanvas(m.w, m.h);
    octx=ocv.getContext('2d');
    octx.setTransform(m.dpr/2,0,0,m.dpr/2,0,0);
    self.postMessage({t:'ready'});
  }else if(m.t==='resize'){
    ocv.width=m.w; ocv.height=m.h;
    octx=ocv.getContext('2d');
    octx.setTransform(m.dpr/2,0,0,m.dpr/2,0,0);
  }else if(m.t==='draw'){
    if(!octx) return;
    if(m.gen!==seedGen){ seedMask=m.mask; seedGen=m.gen; }
    octx.globalCompositeOperation='copy';
    octx.fillStyle=m.fill; octx.fillRect(0,0,m.W,m.H);
    octx.globalCompositeOperation='destination-out';
    octx.imageSmoothingEnabled=false;
    if(seedMask && m.dw>0 && m.dh>0){
      octx.drawImage(seedMask, m.sx, m.sy, m.sw, m.sh, m.dx, m.dy, m.dw, m.dh);
    }
    octx.globalCompositeOperation='source-over';
    const bmp=ocv.transferToImageBitmap();
    self.postMessage({t:'frame', gen:m.gen, bmp:bmp}, [bmp]);
  }
};`;
    fogWorker=new Worker(URL.createObjectURL(new Blob([code],{type:'text/javascript'})));
    fogWorker.onmessage=e=>{
      const m=e.data||{};
      if(m.t==='ready'){ fogWorkerOK=true; fogBmpPending=false; needDraw=true; }
      else if(m.t==='frame'){
        if(fogBmp && fogBmp.close) fogBmp.close();
        fogBmp=m.bmp; fogBmpPending=false;
        fogReceivedGen=m.gen;
        needDraw=true;   // 拿到新帧重绘一次贴上去
      }
    };
    fogWorker.onerror=()=>{ fogWorkerOK=false; fogWorker=null; };  // 失败即回退主线程
    fogWorker.postMessage({t:'init', w:Math.max(1,cv.width>>1), h:Math.max(1,cv.height>>1), dpr:DPR});
  }catch(err){ fogWorker=null; fogWorkerOK=false; }
}
let fogReceivedGen=0;

const iconCache={}; // stem -> Image|undefined(加载中)
function getIcon(stem){
  if(!stem || iconCache[stem]!==undefined) return;
  const im=new Image();
  im.onload=()=>{needDraw=true;};
  im.src='/pet.png?s='+stem;
  iconCache[stem]=im;
}
function badgeOf(mt){
  if((mt&9)===9) return {t:'双',bg:'#3d0d0d',bd:'#a03024',fg:'#ff7b6b'};
  if(mt&1) return {t:'炫',bg:'#003840',bd:'#0e6c7a',fg:'#4dd0e1'};
  if(mt&8) return {t:'琉',bg:'#0e2a12',bd:'#2f7a3a',fg:'#7bd88f'};
  return null;
}
let sel=null, selPerson=null; // 选中野宠/附近的人 {x,y} — 列表点击后地图红圈+气泡
let alerted=new Set(), lastAlertT=0;
const alertAudio=new Audio('/alert.mp3'); alertAudio.preload='auto';
function checkDual(){
  const d=pets.find(p=>(p.mt&9)===9);
  if(!d) return;
  const key=d.bid+':'+Math.round(d.x/2000)+','+Math.round(d.y/2000);
  const now=Date.now();
  if(alerted.has(key)||now-lastAlertT<10000) return;
  if(alerted.size>800) alerted.clear();
  alerted.add(key); lastAlertT=now;
  try{ alertAudio.currentTime=0; alertAudio.play(); }catch(e){}
}
function kg(w){return (w/1000).toFixed(w%1000?1:0);}
/* 体质标签(11-11用户筛选需求): 大块头/小不点按《精灵图鉴体型标准.csv》整克阈值,
   服务端按小不点有效上限/大块头有效下限直接判定 big/small (不再用95%近似);
   声线仍为全局±95近似 */
function traitTags(p){
  const t=[];
  if(p.big)t.push('大块头'); else if(p.small)t.push('小不点');
  const v=p.voice||0;
  if(v>=95)t.push('婉转声'); else if(v<=-95)t.push('粗嗓门');
  return t;
}
const PET_TRAITS=['大块头','小不点','婉转声','粗嗓门','双牌'];
function passFilter(p){
  if(!petFilter.size) return true;
  const t=traitTags(p);
  return t.some(x=>petFilter.has(x)) || (petFilter.has('双牌')&&t.length>=2);
}
let petFilter=new Set();
try{ petFilter=new Set(JSON.parse(localStorage.getItem('pet_filter')||'[]').filter(n=>PET_TRAITS.includes(n))); }catch(e){}
function renderPfilter(){
  document.getElementById('pfilter').innerHTML=
    PET_TRAITS.map(n=>'<span class="fchip'+(petFilter.has(n)?' on':'')+'" data-n="'+n+'">'+n+'</span>').join('');
}
document.getElementById('pfilter').onclick=e=>{
  const c=e.target.closest('.fchip'); if(!c) return;
  const n=c.dataset.n;
  if(petFilter.has(n)) petFilter.delete(n); else petFilter.add(n);
  localStorage.setItem('pet_filter',JSON.stringify([...petFilter]));
  renderPfilter(); plistSig=''; renderPlist();
};
/* 开合保护窗(11-28 掉帧优化): 抽屉/面板/浮窗开合那 200~300ms 内, 合成器要新建渲染面、
   逐帧重算 backdrop blur、首帧栅格化面板内容, 同时画布还在 60fps 重绘 = "点开功能掉帧".
   窗口期内画布只置脏不真画(数据照收), 窗口一过立刻补一帧: 画面不丢, 只是延后 300ms,
   把 CPU/合成器完整让给动画. uianim=抽屉/庇护所/浮窗, uianimP=左精灵探测(单独, 免得被右抽屉带着闪) */
let uiAnimT=0, uiAnimTO=null, uiAnimPTO=null;
function uiAnim(ms, plist){
  const d=ms||300;
  uiAnimT=performance.now()+d;
  document.body.classList.add('uianim');
  if(uiAnimTO) clearTimeout(uiAnimTO);
  uiAnimTO=setTimeout(()=>{ uiAnimTO=null; uiAnimT=0;
    document.body.classList.remove('uianim'); needDraw=true; }, d);
  if(plist){
    document.body.classList.add('uianimP');
    if(uiAnimPTO) clearTimeout(uiAnimPTO);
    uiAnimPTO=setTimeout(()=>{ uiAnimPTO=null; document.body.classList.remove('uianimP'); }, d);
  }
}
function renderPlist(){
  const n=pets.length;
  document.getElementById('pcnt').textContent=n;
  document.getElementById('pcnt2').textContent=n;
  if(plistClosed) return;
  // 签名=宠集合身份(不含坐标): 11-12旧版含x,y→宠一动列表4Hz全量重建DOM=卡顿源; 距离排序在重建时生效
  const sig=pets.map(p=>[p.bid,p.lv,p.wpct,p.voice,p.big?1:0,p.small?1:0].join(',')).sort().join('|')
    +'#'+[...petFilter].sort().join(',');
  if(sig===plistSig) return;
  const nw=Date.now();
  if(nw-plistLastT<800){ plistPending=true; return; } // 半径边缘宠进出→重建风暴节流(11-12卡顿)
  plistLastT=nw; plistPending=false;
  plistSig=sig;
  if(!pets.length){
    document.getElementById('pbody').innerHTML=
      '<div style="padding:14px;color:#5a7a99">大世界暂无野宠</div>';
    return;
  }
  const px=player&&player.x?player.x:null, py=player&&player.y?player.y:null;
  let list=pets.slice();
  if(petFilter.size) list=list.filter(passFilter);
  if(px!==null) list.sort((a,b)=>((a.x-px)**2+(a.y-py)**2)-((b.x-px)**2+(b.y-py)**2));
  const head=petFilter.size
    ?'<div style="padding:4px 12px;color:#5a7a99;font-size:11px">筛出 '+list.length+' / 共 '+pets.length+'</div>':'';
  const rows=list.map((p,i)=>{
    const chip=(p.mt&9)===9?'<span class="mchip sb">双牌</span>'
      :(p.mt&1)?'<span class="mchip sx">炫彩</span>'
      :(p.mt&8)?'<span class="mchip sl">琉璃</span>':'';
    const tchip=traitTags(p).map(x=>
      '<span class="tchip '+((x==='大块头'||x==='小不点')?'ts':'tv')+'">'+x+'</span>').join('');
    const isSel=sel&&p.uid===sel.uid;
    const det=['V '+(p.voice>=0?'+':'')+p.voice,
      'W '+kg(p.w)+'kg'+(p.wpct!==null?'<em>('+p.wpct+'%)</em>':''),
      'H '+(p.h/100).toFixed(2)+'m'+(p.hpct!==null?'<em>('+p.hpct+'%)</em>':'')].join(' · ');
    return '<div class="prow'+(isSel?' sel':'')+'" data-i="'+pets.indexOf(p)+'">'+
      '<img src="'+(p.stem?'/pet.png?s='+p.stem:'')+'" onerror="this.hidden=true">'+
      '<div class="pi"><div class="pn">'+esc(p.name||'?')+' '+chip+tchip+'</div>'+
      '<div class="pd">'+det+'</div></div></div>';
  }).join('');
  document.getElementById('pbody').innerHTML=head+(rows||'<div style="padding:14px;color:#5a7a99">筛选无结果</div>');
}
let plistClosed=true, plistSig='', plistLastT=0, plistPending=false; // 11-27用户: 每次开页默认收起, 不读历史状态
function setPlistOpen(open){
  plistClosed=!open;
  localStorage.setItem('plist_closed',plistClosed?'1':'0');
  document.getElementById('plist').classList.toggle('closed',plistClosed);
  document.getElementById('parr').textContent=plistClosed?'▸':'◂';
  uiAnim(260, true); // 左抽屉自己的开合: 只摘它自己的 blur(uianimP), 不牵连右抽屉
  if(open){plistSig=''; renderPlist();}
}
document.getElementById('ptab').onclick=()=>setPlistOpen(plistClosed);
document.getElementById('pbody').onclick=e=>{
  const r=e.target.closest('.prow'); if(!r) return;
  const p=pets[+r.dataset.i]; if(!p) return;
  sel={x:p.x,y:p.y,uid:p.uid,t:performance.now()}; selPerson=null; plistLastT=0; // 点击高亮绕过节流
  if(follow) follow=false; // 点击必跳转(11-12用户指令"点了以后地图要跳过去"; 跟随每帧拉回故先解锁)
  if(view.z<1.5) view.z=1.5;
  panTo((p.x-BASE_X)/PXCM,(p.y-BASE_Y)/PXCM);
  plistSig=''; renderPlist();
};
if(plistClosed) setPlistOpen(false);
renderPfilter();

/* ---- 左栏tab: 精灵探测/附近的玩家 (聊天记录11-12下线: 附近频道服务器只发乱码不可逆) ---- */
let plTab='pet';
let peepsSig=''; // 必须=一切初始化调用(setPlTab→renderPeeps)之前, 否则TDZ
function setPlTab(t){
  plTab=t;
  document.querySelectorAll('.ptab').forEach(el=>el.classList.toggle('on',el.dataset.t===t));
  document.getElementById('pbody').style.display=t==='pet'?'':'none';
  document.getElementById('pfilter').style.display=t==='pet'?'':'none';
  document.getElementById('peeps').style.display=t==='chat'?'':'none';
  if(t==='pet'){plistSig=''; renderPlist();}
  if(t==='chat') renderPeeps();
}
document.querySelectorAll('.ptab').forEach(el=>el.onclick=()=>setPlTab(el.dataset.t));
setPlTab('pet'); // 初次进入也显示筛选行(此前只在点tab时才显示=bug); 必须在let plTab声明后(TDZ)
function copyUid(el){
  const t=el.textContent;
  const done=()=>{el.classList.add('copied'); setTimeout(()=>el.classList.remove('copied'),800);};
  const fallback=()=>{ // 非安全上下文(如局域网IP访问)navigator.clipboard=undefined→execCommand兜底
    const ta=document.createElement('textarea');
    ta.value=t; ta.style.cssText='position:fixed;opacity:0';
    document.body.appendChild(ta); ta.select();
    try{ if(document.execCommand('copy')) done(); }catch(e){}
    ta.remove();
  };
  if(navigator.clipboard && navigator.clipboard.writeText){
    navigator.clipboard.writeText(t).then(done).catch(fallback);
  }else fallback();
}
// 附近的玩家列表: 名+友/陌chip+uid(点击复制)+距离, 点行跳转地图位置
function renderPeeps(){
  const pp=player&&player.x?player.x:null, pq=player&&player.y?player.y:null;
  const sig=people.map(q=>q.uid+','+q.x+','+q.y+','+(q.fr?1:0)).join('|')
    +'#'+(pp===null?'':Math.round(pp/500)+'_'+Math.round(pq/500)); // 距离chip随玩家每5m刷新
  if(sig===peepsSig) return;
  peepsSig=sig;
  document.getElementById('pcnt3').textContent=people.length;
  const b=document.getElementById('peeps');
  if(!people.length){
    b.innerHTML='<div style="padding:8px 12px;color:#5a7a99;font-size:11px">附近没有人</div>';
    return;
  }
  b.innerHTML='<div style="padding:6px 12px 2px;color:#5a7a99;font-size:11px">附近的玩家 '+people.length+'</div>'
    +people.map(q=>{
      const dist=(pp!==null&&q.x)?Math.hypot(q.x-pp,q.y-pq)/100:null;
      return '<div class="peep" data-x="'+q.x+'" data-y="'+q.y+'" data-uid="'+q.uid+'">'
      +'<span class="pfr f'+(q.fr?1:0)+'">'+(q.fr?'友':'陌')+'</span>'
      +'<span class="pn2">'+esc(q.name||'?')+'</span>'
      +'<span class="cuid">'+esc(q.uid)+'</span>'
      +(dist!==null?'<span class="pdist">'+(dist<10?dist.toFixed(1):Math.round(dist))+'m</span>':'')
      +'</div>';
    }).join('');
}
document.getElementById('peeps').addEventListener('click',e=>{
  const u=e.target.closest('.cuid');
  if(u){ copyUid(u); return; }
  const r=e.target.closest('.peep'); if(!r) return;
  selPerson={x:+r.dataset.x,y:+r.dataset.y,uid:r.dataset.uid,t:performance.now()}; sel=null; plistSig=''; plistLastT=0; renderPlist();
  if(follow) follow=false;
  if(view.z<3) view.z=3; // 人距离都在30m内, z=1.5时挤成一团→放大到3让点位散开(11-12"扎堆"感知)
  panTo((+r.dataset.x-BASE_X)/PXCM,(+r.dataset.y-BASE_Y)/PXCM);
});

function rebuildMask(){
  // 11-29: 雾图已改为按 cells 直接生成(见 draw 内 fogImg 逻辑), 这里不再画 maskCv.
  //   rebuildMask 只负责递增 maskVer, 让 draw 里的雾图缓存(fogVer!==maskVer)失效重建.
  maskVer++;
}
function w2s(wx,wy){return [view.ox+wx*view.z, view.oy+wy*view.z];}

/* 实体平滑移动(11-12用户"闪现不好"): 数据只有4Hz, 纯逼近=每250ms"滑-停-滑"一顿一顿.
   修法=数据点间隔估速度, 间隙内按速度继续外推(每帧衰减0.92防呆), 缓动系数按帧间隔
   归一(帧率无关). 宠移动后uid变(petUid含坐标)→认领最近旧槽(<60map px≈30m)续滑. */
const posSm=new Map(); let smMoving=false; let smPruneT=0;
function smoothPos(key,tx,ty){
  const now=performance.now();
  if(now-smPruneT>5000&&posSm.size>2500){ // 10s没见过的槽=死条目, 温和修剪(硬clear=全图闪跳)
    smPruneT=now;
    for(const [k,v] of posSm){ if(now-v.st>10000) posSm.delete(k); }
  }
  let s=posSm.get(key);
  if(!s){
    // 11-29优化: 原实现新实体必遍历全表(posSm可达2500+)找"最近死槽"→宠物涌入时每帧数千次比较.
    // 改为: 仅当表未满时才找死槽(死槽=可复用), 满了直接新建(修剪器会收垃圾).
    let bk=null;
    if(posSm.size<2500){
      let bd=3600;
      for(const [k,v] of posSm){
        if(k[0]!==key[0]) continue;
        if(now-v.st<120) continue; // ★只认领死槽(120ms没人碰): 活宠槽被认领=集群宠互相偷槽→
                                   //   每轮询A偷回B偷回→图标彼此瞬移互换=闪/飘根因(11-27探针实锤)
        const d=(v.tx-tx)*(v.tx-tx)+(v.ty-ty)*(v.ty-ty);
        if(d<bd){bd=d;bk=k;}
      }
    }
    if(bk){ s=posSm.get(bk); posSm.delete(bk); posSm.set(key,s); }
    else{ s={x:tx,y:ty,vx:0,vy:0}; posSm.set(key,s); }
    s.tx=tx; s.ty=ty; s.ut=now; s.ft=now; s.st=now;
    return s;
  }
  s.st=now;
  const ddx=tx-s.tx, ddy=ty-s.ty;
  if(ddx*ddx+ddy*ddy>0.36){ // 新数据点(>0.6map px≈30cm): 速度=数据位移/数据间隔(map px/ms)
    const dt=Math.min(2000,Math.max(60,now-s.ut));
    s.vx=ddx/dt; s.vy=ddy/dt; s.ut=now;
    s.tx=tx; s.ty=ty;
  }else if(ddx||ddy){
    s.tx=tx; s.ty=ty; // 死区内微动: 目标静默跟上, 不给速度脉冲(野宠闲逛摆动=原地抖动根因, 11-27)
  }else{ s.vx*=0.92; s.vy*=0.92; } // 数据未更新: 速度渐衰, 停走不漂移
  const leadAge=Math.min(now-s.ut,140); // 超前量封顶140ms: 2Hz数据间隙无界外推500ms再回落=图标冲前又弹回(11-28)
  const ex=tx+s.vx*leadAge*0.6, ey=ty+s.vy*leadAge*0.6;
  const dtf=Math.min(100,Math.max(4,now-s.ft)); s.ft=now;
  const kf=1-Math.pow(0.82,dtf/16.7); // 60fps基准18%/帧, 帧率无关
  const dx=ex-s.x, dy=ey-s.y;
  if(dx*dx+dy*dy>0.04){ s.x+=dx*kf; s.y+=dy*kf; smMoving=true; }
  else{ s.x=ex; s.y=ey; }
  return s;
}

let _spGrid=null, _spGridN=0, _spGridPlaced=null;
function spreadPos(placed,sx,sy,minD){ // 确定性黄金角螺旋散开(重叠加点通用, uid稳定序=帧间不抖)
  // 11-29优化: 原=每个点都对全部已放置点做线性扫描(O(n²×14)), 玩家/宠物扎堆时是拖图卡顿主因之一.
  // 改: 按 minD 建空间网格, 每次只查候选点所在格的 3×3 邻域(与 spreadGrid 同思路).
  // 网格每 draw 重建一次(placed 引用变化即重建), 单次 draw 内 O(n).
  if(_spGridPlaced!==placed){
    _spGrid=new Map(); _spGridPlaced=placed; _spGridN=0;
  }
  const cell=Math.max(minD,1);
  let ox=0, oy=0;
  const near=(cx,cy)=>{
    const gx=Math.floor(cx/cell), gy=Math.floor(cy/cell);
    for(let dx=-1;dx<=1;dx++) for(let dy=-1;dy<=1;dy++){
      const arr=_spGrid.get((gx+dx)+','+(gy+dy));
      if(!arr) continue;
      for(let i=0;i<arr.length;i++){
        const d=(arr[i][0]-cx)*(arr[i][0]-cx)+(arr[i][1]-cy)*(arr[i][1]-cy);
        if(d<minD*minD) return false;
      }
    }
    return true;
  };
  for(let t=0;t<14;t++){
    if(near(sx+ox, sy+oy)) break;
    const a=t*2.399963, r=t*3.4;
    ox=Math.cos(a)*r; oy=Math.sin(a)*r*0.85;
  }
  // 记录落点
  const fx=sx+ox, fy=sy+oy;
  const k=Math.floor(fx/cell)+','+Math.floor(fy/cell);
  let arr=_spGrid.get(k); if(!arr){ arr=[]; _spGrid.set(k,arr); }
  arr.push([fx,fy]);
  return [ox,oy];
}
/* 网格桶版spreadPos(采集点专用): 同款黄金角螺旋同判定序, 占用检查只扫候选点3×3桶
   (桶边=minD⇒minD邻域必落邻桶), 3699静态点低倍全量互扫=帧耗87%(11-27实测)→O(n).
   grid=Map, 一次draw一个(桶集=本帧placed等价物). */
function spreadGrid(grid,sx,sy,minD){
  let ox=0, oy=0;
  const cs=minD||1;
  const put=(cx,cy)=>{
    const k=Math.floor(cx/cs)+','+Math.floor(cy/cs);
    let cell=grid.get(k);
    if(!cell){ cell=[]; grid.set(k,cell); }
    cell.push([cx,cy]);
  };
  for(let t=0;t<14;t++){
    const cx=sx+ox, cy=sy+oy;
    const gx=Math.floor(cx/cs), gy=Math.floor(cy/cs);
    let ok=true;
    outer:
    for(let ix=gx-1;ix<=gx+1;ix++){
      for(let iy=gy-1;iy<=gy+1;iy++){
        const cell=grid.get(ix+','+iy);
        if(!cell) continue;
        for(let i=0;i<cell.length;i++){
          const d=(cell[i][0]-cx)*(cell[i][0]-cx)+(cell[i][1]-cy)*(cell[i][1]-cy);
          if(d<minD*minD){ ok=false; break outer; }
        }
      }
    }
    if(ok){ put(cx,cy); return [ox,oy]; }
    const a=t*2.399963, r=t*3.4;
    ox=Math.cos(a)*r; oy=Math.sin(a)*r*0.85;
  }
  put(sx+ox,sy+oy);
  return [ox,oy];
}

function drawSelRings(sx,sy,sz){ // 选中标记背景层: 双扩散环+呼吸辉光(11-12从宠循环抽出, 独立于宠数组)
  const nowS=performance.now()/1000;
  for(let k=0;k<2;k++){
    const ph=(nowS*0.85+k*0.5)%1;
    ctx.beginPath(); ctx.arc(sx,sy,sz*0.55+3+ph*(sz*0.9+10),0,7);
    ctx.lineWidth=2; ctx.strokeStyle='rgba(255,45,45,'+(0.6*(1-ph)).toFixed(3)+')';
    ctx.stroke();
  }
  ctx.beginPath(); ctx.arc(sx,sy,sz*0.62+2,0,7);
  ctx.fillStyle='rgba(255,59,59,'+(0.15+0.1*Math.sin(nowS*5)).toFixed(3)+')';
  ctx.fill();
}
function drawSelBubble(ax,sy,half,btxt){ // 白底红框气泡+指向箭头(sy=目标中心, half=目标半高);
  const bob=Math.sin(performance.now()/1000*3.2)*2.5; // 默认在上方, 出屏顶则翻到下方(箭尖镜像到目标底)
  let above=true, ayTip=sy-half-10+bob;
  ctx.font='bold 12px "Microsoft YaHei"';
  const bw=ctx.measureText(btxt).width+16, bh=20;
  if(ayTip-bh-8<6){ above=false; ayTip=sy+half+10+bob; }
  const by0=above? ayTip-bh-8 : ayTip+8;
  ctx.beginPath();
  if(ctx.roundRect) ctx.roundRect(ax-bw/2,by0,bw,bh,7); else ctx.rect(ax-bw/2,by0,bw,bh);
  ctx.fillStyle='#fff'; ctx.fill(); // 无shadowBlur: 每帧最贵操作, 跟随移动时掉帧元凶(11-12)
  // 接缝根因=矩形描边横穿箭根; 修法=箭头白三角重盖一次抹掉该段, 只描两条斜边
  const tri=()=>{
    ctx.beginPath();
    if(above){ ctx.moveTo(ax-6,by0+bh-1); ctx.lineTo(ax+6,by0+bh-1); ctx.lineTo(ax,ayTip); }
    else{ ctx.moveTo(ax-6,by0+1); ctx.lineTo(ax+6,by0+1); ctx.lineTo(ax,ayTip); }
    ctx.closePath(); ctx.fillStyle='#fff'; ctx.fill();
  };
  tri();
  ctx.beginPath();
  if(ctx.roundRect) ctx.roundRect(ax-bw/2,by0,bw,bh,7); else ctx.rect(ax-bw/2,by0,bw,bh);
  ctx.lineWidth=1.6; ctx.strokeStyle='#e53935'; ctx.stroke();
  tri();
  ctx.beginPath();
  if(above){ ctx.moveTo(ax-6,by0+bh-1); ctx.lineTo(ax,ayTip); ctx.lineTo(ax+6,by0+bh-1); }
  else{ ctx.moveTo(ax-6,by0+1); ctx.lineTo(ax,ayTip); ctx.lineTo(ax+6,by0+1); }
  ctx.lineWidth=1.6; ctx.strokeStyle='#e53935'; ctx.stroke();
  ctx.fillStyle='#e53935'; ctx.textAlign='center'; ctx.textBaseline='middle';
  ctx.fillText(btxt,ax,by0+bh/2+1);
}
let DRW={map:0,fog:0,ent:0,total:0,n:0,maxTotal:0,maxMap:0,maxFog:0,maxEnt:0};
function draw(){
  const _t0=performance.now();
  if(performance.now()<uiAnimT){ needDraw=true; return; } // 保护窗: 延后到窗口结束补画
  // 11-29: 移除 draw() 内自动清 zCss —— 缩小分支需要"借用 draw 预渲染基准帧",
  //   若 draw 顺手把 zCss 清空/置 targetZ=null, 调用方后续构造动画状态会用错值,
  //   最终 k 计算出 NaN/inf → drawImage 画到非法矩形 → 底图整块变黑.
  //   动画生命周期统一由 tick / 滚轮 / endZoomAnim 管理.
  clampView(); // 跟随居中在tick里做(60fps缓动), draw只保证铺满不露黑边
  // 11-29 省一次全屏写: clampView 保证地图恒铺满视口(z>=minZ), 底图一旦就绪就会覆盖整个
  //   画布, 之前的 fillRect(0,0,W,H) 是纯浪费(DPR2 下 830 万像素白写一遍).
  //   只在"底图还没就绪"时才需要铺底色, 避免看到上一帧残影.
  const mapReady = mapImg && mapImg.complete && mapImg.naturalWidth;
  if(!mapReady){ ctx.fillStyle='#0a0e14'; ctx.fillRect(0,0,W,H); return; }
  const [mx,my]=w2s(0,0);
  ctx.imageSmoothingEnabled=true; // 放大恒开平滑(旧逻辑z>=1关平滑=放大锯齿根因); quality=high在sizeCanvas
  const fade=Math.min(1,(performance.now()-mapFadeT)/700);
  // 只采可视区域源矩形(11-12卡顿根因=16384整图×z每帧全量缩放, 高倍时源达24k+px; 裁剪后缩放规模=视口大小)
  const z=view.z;
  const sw0=Math.max(0,-mx/z), sh0=Math.max(0,-my/z);
  const sw1=Math.min(FULL,(W-mx)/z), sh1=Math.min(FULL,(H-my)/z);
  ctx.globalAlpha=fade; // 底图渐入: 加载完成700ms淡入, 期间tick持续置脏
  if(sw1>sw0 && sh1>sh0){
    drawSliceUse=false;   // 每帧重置, 只有选中切片分支才置 true
    let img=mapImg, ms=mapImg.naturalWidth/FULL;
    // 11-29: 缩放已改无极(zoomAnim), targetZ 已废弃恒为 null; 改为检测 zoomAnim 是否存在.
    //   缩放/平滑过渡进行中 → forcing 缩略层, 避免每帧对 8192 原图重采样(放大卡顿的根源).
    const zooming=!!zoomAnim;
    // 11-29 选层定案(最终): 全程只用 8192 层(mapHi), 永不碰 16384 原图, 也不在运动中降级.
    //   ① map.jpg 是 16384×16384=2.68亿像素, 任何一帧对它 drawImage 都会卡 → 必须避开.
    //   ② 8192 层在最大倍率(1.16)下提供 1655px 细节铺 1920px 视口, 肉眼已无差别.
    //   ③ 之前"运动中降到 4096"造成用户可见的"角色一移动底图就变模糊"(层级切换) → 取消降级,
    //      8192 层贴图开销本身很小(源区只有 1655px), 运动中直接用满清晰度.
    if(mapHi){
      img=mapHi; ms=mapHiMs;
    }else if(mapSm){
      img=mapSm; ms=4096/FULL;              // 8192 未就绪时退而求其次
    }else{
      img=mapImg; ms=mapImg.naturalWidth/FULL;   // 全部未就绪才用原图(仅首屏瞬间)
    }
    // bitmap异步缩放未就绪窗口: 本帧跳过底图采样(实体/迷雾照画), 就绪后 needDraw 重画
    if(img===mapImg && mapSmPending && !zooming) img=null;
    if(img){
      // 采样质量: 8192/16384 大图走 medium(双线性, 省开销); 4096/2048 小图走 high(清晰)
      const bigSrc = (img===mapImg || img===mapHi);
      ctx.imageSmoothingQuality = bigSrc ? 'medium' : 'high';
      ctx.drawImage(img, sw0*ms, sh0*ms, (sw1-sw0)*ms, (sh1-sh0)*ms, mx+sw0*z, my+sh0*z, (sw1-sw0)*z, (sh1-sh0)*z);
      ctx.imageSmoothingQuality='medium';
    }
  }
  ctx.globalAlpha=1;
  const _tMap=performance.now();
  // ===== 11-29 迷雾层彻底重构: 从"每帧离屏合成"改为"世界坐标静态雾图" =====
  // 旧方案(卡顿/滞后的根源): 每帧在 fogCv 上用 destination-out 擦除已探索区.
  //   destination-out 是非绑定加速混合模式, Chromium 会切软件合成, 204→全屏 7x 放大下
  //   单帧 956ms; 给它加 120ms 节流后虽然不卡, 但移动时雾滞后 = "迷雾移动垃圾".
  // 新方案: 雾是"世界的属性", 不随视图变. 把整张雾一次性画到一张 2048 的静态图(只随 cells 变),
  //   每帧用和底图完全相同的 drawImage 参数贴到屏幕上 —— 纯 source-over, 零混合模式切换,
  //   零每帧重建, 缩放/平移时雾与底图严格同步(一样糊一样锐, 无滞后).
  if(!fogImg || fogVer!==maskVer){
    fogVer=maskVer;
    fogImg=fogImg||document.createElement('canvas');
    fogImg.width=FOGPX; fogImg.height=FOGPX;
    const fio=fogImg.getContext('2d');
    // 11-29 雾图构建(一次, 只在 cells 变化时): 
    //   1) fillRect 填满暗色(未探索)
    //   2) 已探索格子用 clearRect 擦成透明 —— clearRect 是纯 alpha 清零, 无混合模式、
    //      无插值、无缝隙, 比 destination-out 快且干净.
    fio.globalCompositeOperation='source-over';
    fio.clearRect(0,0,FOGPX,FOGPX);
    fio.fillStyle='rgba(4,8,14,0.55)';
    fio.fillRect(0,0,FOGPX,FOGPX);
    const s=FOGPX/GRID;                       // 每格像素(≈10.04)
    cells.forEach(k=>{
      const [cx,cy]=k.split(',').map(Number);
      // 取整保证相邻格无缝(格子边界共用整数像素), 多擦 1px 覆盖 antialias
      const x0=Math.round(cx*s), y0=Math.round(cy*s);
      const x1=Math.max(x0+1, Math.round((cx+1)*s));
      const y1=Math.max(y0+1, Math.round((cy+1)*s));
      fio.clearRect(x0, y0, x1-x0, y1-y0);
    });
  }
  // 把雾图和底图一样贴上去: 雾图覆盖整个世界(0..FULL 源像素)
  if(fogImg){
    ctx.drawImage(fogImg, sw0*(FOGPX/FULL), sh0*(FOGPX/FULL),
      (sw1-sw0)*(FOGPX/FULL), (sh1-sh0)*(FOGPX/FULL),
      mx+sw0*z, my+sh0*z, (sw1-sw0)*z, (sh1-sh0)*z);
  }
  const _tFog=performance.now();
  // 附近的人(11-12用户指令): 好友=黄点/陌生人=紫点+名字·uid标签(people在宠下层);
  // 两趟+螺旋散开(11-12"扎堆": 服务器只下发最近玩家→全在30m内, 低倍缩放挤成一团→点位互相推开)
  const pvis=[];
  for(const q of people){
    const dp=smoothPos('u'+q.uid,(q.x-BASE_X)/PXCM,(q.y-BASE_Y)/PXCM);
    const [sx,sy]=w2s(dp.x,dp.y);
    if(sx<-100||sy<-70||sx>W+100||sy>H+70) continue;
    pvis.push({q,uid:q.uid,sx,sy,dp});
  }
  pvis.sort((a,b)=>a.uid<b.uid?-1:1);
  const pplc=[];
  for(const v of pvis){
    const r=Math.max(4,Math.min(9,4.5*view.z));
    const [ox,oy]=spreadPos(pplc,v.sx,v.sy,Math.max(r*2.4,26)); // 26px=留出名字标签宽
    pplc.push([v.sx+ox,v.sy+oy]);
    v.dp.ox=ox; v.dp.oy=oy;
    const px=v.sx+ox, py=v.sy+oy, q=v.q;
    if(q.gh) ctx.globalAlpha=Math.max(.25,1-.75*q.gh/GHOST_MS); // 残影渐隐
    ctx.beginPath(); ctx.arc(px,py,r,0,7);
    ctx.fillStyle=q.fr?'rgba(255,209,102,.95)':'rgba(178,102,255,.95)';
    ctx.fill();
    ctx.lineWidth=1.4; ctx.strokeStyle='#fff'; ctx.stroke();
    ctx.font='10px "Microsoft YaHei"'; ctx.textAlign='center'; ctx.textBaseline='top';
    const lbl=(q.name||'?')+' · '+q.uid;
    ctx.lineWidth=2.5; ctx.strokeStyle='rgba(10,14,20,.75)'; // 深描边保证浅色底图上可读
    ctx.strokeText(lbl,px,py+r+2);
    ctx.fillStyle='#b48cff'; // 紫色字(白色在亮底图上看不见, 11-12用户指令)
    ctx.fillText(lbl,px,py+r+2);
    ctx.globalAlpha=1;
  }
  // 采集模式(dock btnGather): 矿/花图标球; 开启时隐藏野宠点只看采集; 星模式下也让位
  // 静态层(gMap.points, 11-27): 位置=官方NPC_REFRESH_CONTENT_CONF(RFT_AREA行)×
  //   AREA_CONF.center_xyz 离线解析(动态npcDatas实证0矿花, 服务器不同步采集物).
  // v4实时态(11-27晚): mod扫NPCModule注册表→live.txt(cid→实体精确位置)→/data.glive;
  //   点c数组任一cid活=活点(按实体精确位置画); 点近玩家80m且无实体=已采/冷却(灰化);
  //   远处无实体=未知照常(NPC按距离流式加载, 不能把没加载的当已采).
  if(gmode && gMap && gMap.points && gMap.points.length){
    const sp=[];
    const hasMe=player&&player.x;
    // 视口世界坐标范围(px): 只遍历覆盖的桶(11-27优化). 扩1桶边防止跨桶点漏画.
    const vx0=-view.ox/view.z, vy0=-view.oy/view.z;
    const vx1=(W-view.ox)/view.z, vy1=(H-view.oy)/view.z;
    const bx0=Math.max(0,Math.floor(vx0/GBUCKET)-1), bx1=Math.min(FULL/GBUCKET-1,Math.floor(vx1/GBUCKET)+1);
    const by0=Math.max(0,Math.floor(vy0/GBUCKET)-1), by1=Math.min(FULL/GBUCKET-1,Math.floor(vy1/GBUCKET)+1);
    for(let bx=bx0;bx<=bx1;bx++) for(let by=by0;by<=by1;by++){
      const bucket=gBuckets.get(bx+','+by); if(!bucket) continue;
      for(const p of bucket){
        const gm0=(gMap.models&&gMap.models[String(p.mc)])||null;
        if(gm0&&gm0.t&&!gshow[gm0.t]) continue; // 花/矿分层开关(12-04)
        let lv=null;
        if(glive&&p.c) for(const cid of p.c){ const g=glive[cid]; if(g){lv=g;break;} }
        const wx=lv?lv[0]:p.x, wy=lv?lv[1]:p.y;
        // 静态点(无活实体)不走smoothPos: 3699点灌满posSm→触发>4000硬clear=全图闪跳, 且永不滑动白占槽
        const dp=lv?smoothPos(p._sk,(wx-BASE_X)/PXCM,(wy-BASE_Y)/PXCM)
                   :{x:p._wx,y:p._wy};
        const [sx,sy]=w2s(dp.x,dp.y);
        if(sx<-30||sy<-50||sx>W+30||sy>H+50) continue;
        let st='u';
        if(lv){ st='l'; unmarkGcol(p.c); } // 活点回归=次日刷新, 解除本地持久已采
        else if(gcol&&p.c&&p.c.length&&p.c.every(cid=>gcol[cid])) st='c';
        else if(p.c&&p.c.length&&p.c.every(cid=>gcolLocal.has(cid))) st='c';
        else if(hasMe){ const dx=wx-player.x, dy=wy-player.y;
          if(dx*dx+dy*dy<=64000000){ st='c'; markGcol(p.c); } } // 近身无实体=已采→本地持久
        sp.push({p,st,sx,sy,dp});
      }
    }
    sp.sort((a,b)=>(a.p.x-b.p.x)||(a.p.y-b.p.y));
    const splc=new Map();
    const ssz=Math.max(10, Math.min(18, 18*view.z));
    for(const v of sp){
      const [ox,oy]=spreadGrid(splc,v.sx,v.sy,ssz*0.9);
      v.dp.ox=ox; v.dp.oy=oy;
      const px=v.sx+ox, py=v.sy+oy;
      const mo=(gMap.models&&gMap.models[String(v.p.mc)])||null;
      const cell=mo&&mo.i?gIconCell(mo.i,mo.t):null;
      const isz=ssz*0.94, rad=ssz/2-1;
      const cool=v.st==='c';
      if(cool) ctx.globalAlpha=0.28;
      if(cell){
        ctx.drawImage(cell,px-isz/2,py-isz/2,isz,isz);
      }else{
        ctx.beginPath(); ctx.arc(px,py,Math.max(2.5,2.5*view.z),0,7);
        ctx.fillStyle=mo&&mo.t==='ore'?'#7ec0ee':'#8fce9f'; ctx.fill();
      }
      if(cool) ctx.globalAlpha=1;
    }
  }
  // 眠枭庇护所不再画在地图上(11-28用户: 点位不上图, 改悬浮窗)
  // 动态层(采集mod→gather.txt→/data.gather): 行=[wm,x,y,mc,rt], rt=-1=活点, >=0=次日刷新;
  // 数据过120s=rows已空自动隐藏. rt>=0=已采集(图标灰化+倒计时)
  if(gmode && gather && gather.rows && gather.rows.length){
    const gv=[];
    const gmods=gMap&&gMap.models;
    for(const r of gather.rows){
      const gm1=(gmods&&gmods[String(r[3])])||null;
      if(gm1&&gm1.t&&!gshow[gm1.t]) continue; // 花/矿分层开关(12-04)
      const dp=smoothPos('g'+r[1]+'_'+r[2],(r[1]-BASE_X)/PXCM,(r[2]-BASE_Y)/PXCM);
      const [sx,sy]=w2s(dp.x,dp.y);
      if(sx<-40||sy<-60||sx>W+40||sy>H+60) continue;
      gv.push({r,sx,sy,dp});
    }
    gv.sort((a,b)=>(a.r[1]-b.r[1])||(a.r[2]-b.r[2])); // 坐标序=帧间稳定不抖
    const gplc=new Map();
    const gsz=Math.max(14, Math.min(26, 26*view.z));
    for(const v of gv){
      const [ox,oy]=spreadGrid(gplc,v.sx,v.sy,gsz*0.95);
      v.dp.ox=ox; v.dp.oy=oy;
      const px=v.sx+ox, py=v.sy+oy, r=v.r;
      const mo=(gMap&&gMap.models&&gMap.models[String(r[3])])||null;
      const im=mo&&mo.i?gIcon(mo.i):null;
      const cool=r[4]>=0;
      const isz=gsz*0.94, rad=gsz/2-1;
      const ring=mo&&mo.t==='ore'?'rgba(126,192,238,.85)':'rgba(143,206,159,.85)';
      if(im&&im.complete&&im.naturalWidth){
        ctx.save();
        if(cool) ctx.globalAlpha=0.32;
        ctx.beginPath(); ctx.arc(px,py,rad,0,7);
        ctx.fillStyle='#fff'; ctx.fill(); ctx.clip();
        ctx.drawImage(im,px-isz/2,py-isz/2,isz,isz);
        ctx.restore();
        ctx.beginPath(); ctx.arc(px,py,rad,0,7);
        ctx.lineWidth=1.2; ctx.strokeStyle=cool?'rgba(120,130,140,.6)':ring; ctx.stroke();
      }else{
        ctx.beginPath(); ctx.arc(px,py,Math.max(3,3*view.z),0,7);
        ctx.globalAlpha=cool?0.4:1;
        ctx.fillStyle=mo&&mo.t==='ore'?'#7ec0ee':'#8fce9f'; ctx.fill();
        ctx.globalAlpha=1;
      }
      if(cool){ // 刷新倒计时(服务器权威 next_npc_refresh_time)
        const s=r[4], mm=Math.floor(s/60), hh=Math.floor(s/3600);
        const t=hh>0?hh+':'+String(mm%60).padStart(2,'0')+':'+String(s%60).padStart(2,'0')
                    :mm+':'+String(s%60).padStart(2,'0');
        ctx.font='10px "Microsoft YaHei"'; ctx.textAlign='center'; ctx.textBaseline='top';
        ctx.lineWidth=2.5; ctx.strokeStyle='rgba(10,14,20,.75)';
        ctx.strokeText(t,px,py+gsz/2+2);
        ctx.fillStyle='#9fb2c8'; ctx.fillText(t,px,py+gsz/2+2);
      }
    }
  }
  // wild pets: 图标球+变异牌角标(双牌=红"双", 炫彩=青"炫", 琉璃=绿"琉")
  // 两趟: 先收集可视宠, 再按uid稳定序做确定性螺旋散开——1游戏米≈3屏px(z1.5), 30px球
  // 覆盖半径10m, 三只近宠叠成一坨="残缺/只显示1只"根因(11-12用户实证); uid序=帧间不抖
  const vis=[];
  for(const p of pets){
    if(!passFilter(p)) continue; // 地图跟随筛选(11-12用户指令)
    if(gmode) continue; // 采集模式让位给矿/花图标
    const dp=smoothPos('p'+p.uid,(p.x-BASE_X)/PXCM,(p.y-BASE_Y)/PXCM);
    const [sx,sy]=w2s(dp.x,dp.y);
    if(sx<-60||sy<-80||sx>W+60||sy>H+60) continue;
    vis.push({p,uid:p.uid,sx,sy,dp});
  }
  // 排序键=坐标(x,y)优先 + uid 兜底。
  // 11-30 修复"精灵移动时闪烁"(根因分析):
  //   * pets.txt 结构是 x,y,bid,lv,mt,voice,w,h,name —— **没有稳定唯一 id**。
  //   * 原排序只用 bid/lv/mt: 同种同级的精灵互相等价 → sort 顺序不确定 →
  //     spreadPos 是"贪心顺序依赖"的(先占原位,后来的被推开) → 每帧谁被推开就变 → 图标跳=闪烁。
  //   * 改用坐标作主键: 坐标虽会变, 但精灵移动是**连续的**, 排序键也连续变化, 不会突跳;
  //     只有坐标完全相同时(同点位堆叠)才落到 uid, 这种情形本来就重叠在一起, 谁先谁后看不见。
  //   * 即原先"按 bid 排"是错的假设 —— 它以为同种同级精灵图标相同所以顺序无所谓,
  //     但实际上散开方向取决于顺序, 顺序抖 = 位置抖。
  vis.sort((a,b)=>(a.sx-b.sx)||(a.sy-b.sy)||(a.uid-b.uid));
  const placed=[];
  for(const v of vis){
    const sz=Math.max(12, Math.min(30, 30*view.z)); // 30×30上限(11-12用户指令)
    const [ox,oy]=spreadPos(placed,v.sx,v.sy,sz*0.92);
    placed.push([v.sx+ox,v.sy+oy]);
    v.dp.ox=ox; v.dp.oy=oy; // 标记块同款偏移(气泡钉在散开后位置)
    const px=v.sx+ox, py=v.sy+oy, p=v.p;
    if(p.gh) ctx.globalAlpha=Math.max(.25,1-.75*p.gh/GHOST_MS); // 残影渐隐
    const im=p.stem?iconCache[p.stem]:null;
    if(im && im.complete && im.naturalWidth){
      // 白底圆球: 整体=sz(最大60), 图标0.94sz贴球缘, 白边只剩窄窄一圈
      const r=sz/2-1, isz=sz*0.94;
      ctx.save();
      ctx.beginPath(); ctx.arc(px,py,r,0,7);
      ctx.fillStyle='#fff'; ctx.fill();
      ctx.clip();
      ctx.drawImage(im, px-isz/2, py-isz/2, isz, isz);
      ctx.restore();
      ctx.beginPath(); ctx.arc(px,py,r,0,7);
      ctx.lineWidth=1.2; ctx.strokeStyle='rgba(110,140,170,.75)'; ctx.stroke();
    }else{
      ctx.beginPath(); ctx.arc(px,py,Math.max(3,3.5*view.z),0,7);
      ctx.fillStyle='rgba(255,152,0,0.92)'; ctx.fill();
      ctx.lineWidth=1.2; ctx.strokeStyle='#fff'; ctx.stroke();
    }
    const b=badgeOf(p.mt);
    if(b && sz>=18){
      ctx.font='bold 11px "Microsoft YaHei"';
      const tw=ctx.measureText(b.t).width+8, bx=px-tw/2, by=py-sz/2-16;
      ctx.fillStyle=b.bg; ctx.strokeStyle=b.bd; ctx.lineWidth=1;
      ctx.beginPath();
      if(ctx.roundRect) ctx.roundRect(bx,by,tw,15,7); else ctx.rect(bx,by,tw,15);
      ctx.fill(); ctx.stroke();
      ctx.fillStyle=b.fg; ctx.textAlign='center'; ctx.textBaseline='middle';
      ctx.fillText(b.t,bx+tw/2,by+8);
    }
    ctx.globalAlpha=1;
  }
  // 选中标记独立绘制(宠循环外): 此前在循环内, 宠数组被替换/被筛掉/视口剔除时气泡丢失="多点几下才显示"根因
  if(sel && !gmode){
    const dp=smoothPos('p'+sel.uid,(sel.x-BASE_X)/PXCM,(sel.y-BASE_Y)/PXCM);
    const [sx,sy]=w2s(dp.x,dp.y);
    const ox=dp.ox||0, oy=dp.oy||0; // 散开偏移(宠循环写入; 不在屏=0)
    if(sx>-90&&sy>-90&&sx<W+90&&sy<H+90){
      const sz=Math.max(12,Math.min(30,30*view.z));
      drawSelRings(sx+ox,sy+oy,sz);
      drawSelBubble(sx+ox,sy+oy,sz/2,'在这里在这里');
    }
  }
  if(selPerson){
    const dp=smoothPos('u'+selPerson.uid,(selPerson.x-BASE_X)/PXCM,(selPerson.y-BASE_Y)/PXCM);
    const [sx,sy]=w2s(dp.x,dp.y);
    const ox=dp.ox||0, oy=dp.oy||0; // 人物散开偏移(pvis循环写入)
    if(sx>-90&&sy>-90&&sx<W+90&&sy<H+90){
      const pr=Math.max(4,Math.min(9,4.5*view.z));
      drawSelRings(sx+ox,sy+oy,pr*2.4);
      drawSelBubble(sx+ox,sy+oy,pr+2,'在这里在这里');
    }
  }
  // player: 雷达圈 + 圆形小头像(桌面136225914_p0.jpeg, 用户指定; 加载失败退回红点)
  if(player && player.x){
    const dp=meSm||smoothPos('me',(player.x-BASE_X)/PXCM,(player.y-BASE_Y)/PXCM);
    const [sx,sy]=w2s(dp.x,dp.y);
    const rp=radius/PXCM*view.z;
    if($('btnAim').classList.contains('on') && aimrange>0){ // 范围圈随自瞄开关自动显隐(11-27晚)
      const ap=aimrange/PXCM*view.z;
      ctx.beginPath(); ctx.setLineDash([7,6]); ctx.arc(sx,sy,ap,0,7);
      ctx.fillStyle='rgba(255,176,64,0.05)'; ctx.fill();
      ctx.lineWidth=1.6; ctx.strokeStyle='rgba(255,176,64,0.8)'; ctx.stroke();
      ctx.setLineDash([]);
    }
    ctx.beginPath(); ctx.arc(sx,sy,rp,0,7);
    ctx.fillStyle='rgba(0,229,255,0.12)'; ctx.fill();
    ctx.lineWidth=2; ctx.strokeStyle='rgba(0,229,255,0.85)'; ctx.stroke();
    const as=Math.max(12, Math.min(30, 30*view.z)); // 30×30上限与野宠球一致(11-12用户指令)
    if(avaImg.complete && avaImg.naturalWidth){
      ctx.save();
      ctx.beginPath(); ctx.arc(sx,sy,as/2,0,7); ctx.clip();
      ctx.drawImage(avaImg, sx-as/2, sy-as/2, as, as);
      ctx.restore();
      ctx.beginPath(); ctx.arc(sx,sy,as/2,0,7);
      ctx.lineWidth=2; ctx.strokeStyle='#e8f4ff'; ctx.stroke();
    }else{
      ctx.beginPath(); ctx.arc(sx,sy,Math.max(4,6*view.z),0,7);
      ctx.fillStyle='#ff4040'; ctx.fill();
      ctx.lineWidth=1.5; ctx.strokeStyle='#fff'; ctx.stroke();
    }
    drawSelBubble(sx,sy,as/2,'我'); // 自己头顶"我"气泡(样式同在这里, 11-12用户指令)
  }
  // 11-29 性能采样: 分段累计(map/fog/实体), 供 FPS 浮窗或控制台查看热点
  const _tEnd=performance.now();
  const dMap=_tMap-_t0, dFog=_tFog-_tMap, dEnt=_tEnd-_tFog, dTot=_tEnd-_t0;
  DRW.map+=dMap; DRW.fog+=dFog; DRW.ent+=dEnt;
  DRW.total+=dTot; DRW.n++;
  if(dTot>DRW.maxTotal) DRW.maxTotal=dTot;
  if(dMap>DRW.maxMap) DRW.maxMap=dMap;
  if(dFog>DRW.maxFog) DRW.maxFog=dFog;
  if(dEnt>DRW.maxEnt) DRW.maxEnt=dEnt;
  if(DRW.n>=60){
    window.DRAWPROF={map:+(DRW.map/DRW.n).toFixed(2), fog:+(DRW.fog/DRW.n).toFixed(2),
      ent:+(DRW.ent/DRW.n).toFixed(2), total:+(DRW.total/DRW.n).toFixed(2),
      // 11-29 关键: 最大值才能暴露偶发卡顿(平均值会把长帧摊平)
      maxTotal:+DRW.maxTotal.toFixed(1), maxMap:+DRW.maxMap.toFixed(1),
      maxFog:+DRW.maxFog.toFixed(1), maxEnt:+DRW.maxEnt.toFixed(1)};
    DRW={map:0,fog:0,ent:0,total:0,n:0,maxTotal:0,maxMap:0,maxFog:0,maxEnt:0};
  }
}

let dead=false, failN=0, dataSig='';
/* 右下角角色行(12-01): 名字·世界人数态(不显自己uid), 点击=向左弹出当前世界玩家列表.
   12-02用户口径: 没人=单人, 有人=多人 N/4(含自己, 世界上限4人; 同房间玩家=people数组).
   me.txt新鲜度由服务端跟live.txt判(12-01返修: 内容去重→自身mtime假stale) */
let lastMe=null;
function renderMeStat(){
  const ms=document.getElementById('mestat');
  if(!ms) return;
  const me=lastMe;
  if(me&&me.uid){
    ms.style.display='';
    /* 12-06口径: 组队=真队友(me.team=牵手/同房间好友), 不算路人(旧N/4按房间人数算,
       路人混入=用户报障); 房主=me.owner(online_visit_owner, 官方IsVisitOwner同源,
       0/自己=我是房主, 非0=显示该玩家名) */
    const team=+me.team>0;
    let t=(me.name||('u'+me.uid))+(team?' · 组队':' · 单人');
    const owner=+me.owner||0;
    if(owner&&String(owner)!==String(me.uid)){
      const om=people.find(r=>String(r.uid)===String(owner));
      t+=' · 房主 '+(om&&om.name?om.name:('u'+owner));
    }else if(team||people.length){
      t+=' · 房主 我';
    }
    ms.textContent=t;
    ms.classList.remove('warn');
  }else{
    ms.style.display='none'; // 游戏关=整行隐藏(12-01晚用户; 黄字"游戏未上线"只在pos框)
  }
}
/* 玩家弹窗: 名字色=uid哈希→色轮均布; 队友行绿框+队标 */
let peepOpen=false, peepSig='';
function renderPeep(){
  const pop=document.getElementById('peepop');
  if(!pop||!peepOpen) return;
  const mate=lastMe&&+lastMe.team>0?String(lastMe.team):null;
  const owner=lastMe&&+lastMe.owner||0;
  const hueOf=u=>{ let h=2166136261>>>0; const s=String(u);
    for(let i=0;i<s.length;i++){ h^=s.charCodeAt(i); h=Math.imul(h,16777619)>>>0; }
    return h%360; };
  let html='<div class="pphead">当前世界玩家 · '+people.length+'</div><div class="ppbody">';
  if(!people.length){
    html+='<div class="prow">附近没有玩家</div>';
  }else{
    for(const r of people){
      const isMate=mate&&String(r.uid)===mate;
      const isOwner=owner&&String(r.uid)===String(owner);
      html+='<div class="prow'+(isMate?' mate':'')+'"><span class="pname" style="color:hsl('
        +hueOf(r.uid)+',75%,72%)">'+esc(r.name||('u'+r.uid))
        +(isMate?'<span class="pmate">队</span>':'')
        +(isOwner?'<span class="pmate">房主</span>':'')
        +'</span><span class="puid">'+esc(String(r.uid))+'</span></div>';
    }
  }
  html+='</div>';
  if(html!==peepSig){ peepSig=html; pop.innerHTML=html; }
}
document.getElementById('mestat').onclick=()=>{
  peepOpen=!peepOpen;
  document.getElementById('peepop').classList.toggle('open',peepOpen);
  if(peepOpen) renderPeep();
};
function applyData(d, via){ // 数据落地: REST poll与WS推送(11-28 WS化)共用, 纯同步无重入
  // [多开v2] 正在查看其它账号(CFGUID≠活跃)时跳过WS推送的活跃数据 — 视图保持所选账号
  if(via==='ws'&&viewUid()) return;
    // 版本握手: build不一致=这个标签还在跑旧exe的旧JS(缩放/闪/卡三次踩坑的根因) → 重载一次
    if(d.build && __BUILD && d.build!==__BUILD && sessionStorage.getItem('rl')!==d.build){
      try{ sessionStorage.setItem('rl', d.build); }catch(e){}
      location.reload(); return;
    }
    if(d.sh && d.sh!==slowHash){ slowHash=d.sh; pollSlow(); } // 慢字段变了才拉全量(1s→按需)
    radius=d.radius;
    if(typeof d.aimrange==='number' && d.aimrange>0) aimrange=d.aimrange;
    if(d.gather) gather=d.gather;
    if(d.glive) glive=d.glive;
    flushGcolLocal(); // 近身判定在draw里mark的已采cid, 每次poll落盘(≤250ms)

    if(d.web) syncWeb(d.web);
    if(typeof d.weback==='string' && d.weback && d.weback!==lastAck){ lastAck=d.weback; toastAck(d.weback); }
    if(typeof d.nature==='string') renderNature(d.nature); // renderNature自带natLast去重(L2083)
    if(d.update && d.update.latest && updateToastTag !== d.update.latest){ // [v1.1.1] 在线更新提示(仅告知, 不自动下载)
      updateToastTag = d.update.latest;
      toastAck('🚀 发现新版本 ' + d.update.latest + ' (当前 v' + d.update.cur + ') — GitHub Releases 页面可下载更新包');
    }
    if(d.pakheal){ // [v1.1.1] pak自愈挂起 → 网页弹错误提示(数量变化才弹)
      const n=d.pakheal.n||0;
      if(n>0 && n!==lastPakHealN){
        toastAck('⚠ 有 '+n+' 个 mod 文件未能更新(游戏运行中锁文件) — 关闭游戏后约30秒自动补齐，补齐前请重启游戏再测试');
      } else if(n===0 && lastPakHealN>0){
        toastAck('✅ 之前未能更新的 mod 文件已自动补齐 — 重启游戏生效');
      }
      lastPakHealN=n;
    }
    if(d.fpsmon) syncFps(d.fpsmon);
    player=d.player;
    pets=d.pets||[];
    people=d.people||[];
    pets.forEach(p=>p.uid=petUid(p));
    if(sel){ // 宠移动uid即变(petUid含坐标)→同bid最近邻跟走(阈值3000cm≈60map px, 超界=停原地)
      let best=null,bd=9e6;
      for(const q of pets){
        if(q.bid!==sel.bid) continue;
        const d=(q.x-sel.x)*(q.x-sel.x)+(q.y-sel.y)*(q.y-sel.y);
        if(d<bd){bd=d;best=q;}
      }
      if(best){ sel.x=best.x; sel.y=best.y; sel.uid=best.uid; }
    }
    if(selPerson){ const q=people.find(r=>r.uid===selPerson.uid); if(q){ selPerson.x=q.x; selPerson.y=q.y; } }
    pets.forEach(p=>getIcon(p.stem));
    // 实体数据变化→重绘(11-27闪/飘根因: poll换了pets但从不置脏, 相机静止时新位置积压,
    // 等无关事件触发一次draw瞬间跳过去=闪; 数据4Hz驱动4fps重绘, 静止无变化则不画)
    // 去掉poll无条件置脏后, 把一切影响画布的数据纳入签名(11-27优化):
    // pets/people坐标 + glive活点 + gather动态层. gcol/cells由pollSlow纳入slowSig.
    const dsg=(d.pets||[]).map(p=>p.x+','+p.y+','+p.mt).join(';')
      +'#'+(d.people||[]).map(r=>r.x+','+r.y).join(';')
      +'#'+(d.glive?Object.keys(d.glive).sort().join(','):'')
      +'#'+(d.gather&&d.gather.rows?d.gather.rows.length+'_'+(d.gather.rows[0]||[]).join(','):'');
    if(dsg!==dataSig){ dataSig=dsg; needDraw=true; }
    checkDual(); renderPlist();
    if($('f_seen')) renderSeen(); // 自瞄筛选页开着的才刷(其余页面无此元素)
    if(plTab==='chat') renderPeeps();
    if(plistPending && Date.now()-plistLastT>=800) renderPlist();
    const ub=document.getElementById('uidbar');
    if(ub) ub.style.display='flex';
    const pe=document.getElementById('pos');
    if(player&&player.x){
      pe.textContent=player.x.toFixed(0)+', '+player.y.toFixed(0)+' · '+player.scene+' · 精灵 '+pets.length;
      pe.classList.remove('warn','ylw');
    }else{
      pe.textContent='游戏未上线';
      pe.classList.remove('warn');
      pe.classList.add('ylw');
    }
    // 右下角第一行: 角色/组队(12-01; 点击=玩家弹窗renderPeep)
    lastMe=d.me||null;
    renderMeStat();
    if(peepOpen) renderPeep();
    // 左下角: 牵手实时状态 + 好友挂机累计(12-01; 没牵手且挂机关=整块隐藏)
    {
      const me=d.me, fs=d.fst, hs=document.getElementById('handstat');
      if(hs){
        let html='';
        if(me&&(me.holding===1||(me.holding===undefined&&+me.team>0))){ // 牵手行专用holding(12-01晚: team新口径含同房好友≠牵手; holding缺列=旧pak过渡期回退team判)
          const nm=(people.find(r=>String(r.uid)===String(me.team))||{}).name||('u'+me.team);
          html+='<div class="dstat">牵手 '+esc(nm)+' ('+me.team+')</div>';
        }
        if(fs&&!+fs.stale&&+fs.on===1){
          html+='<div class="dstat">挂机 战斗'+(+fs.battles||0)+' · 接'+(+fs.accepts||0)
            +' · 取消'+(+fs.cancels||0)+' · 逃'+(+fs.escapes||0)+'</div>';
        }
        if(html!==hs._sig){ hs._sig=html; hs.innerHTML=html; hs.style.display=html?'flex':'none'; }
      }
    }
    // 实体残影合并(放在DOM渲染之后: renderPlist等只看本轮真实集合, 不被残影抖动)
    // v2修闪烁+残影: petUid含250cm量化坐标→野宠跨量化格=uid换血, 旧uid被当"消失"
    // 出残影+新uid重画=闪烁+残影齐飞. 消失帧先找续接: 本轮新uid里 同bid/lv/mt 且
    // 距旧位≤600cm(≈12mappx: 量化格对角354cm+闲逛步幅)→判定同一只换血, 静默迁槽
    // 不出残影; 真消失(被采/被抓/卸载)无新uid续接→残影照常. 候选须本轮新出现
    // (不在上轮petSeen)防误吞"真消失+旁边老同族"; used防两条stale吞同一候选.
    {
      const nowT=Date.now();
      const prevKeys=new Set(petSeen.keys());
      const fresh=[]; for(const p of pets) if(!prevKeys.has(p.uid)) fresh.push(p);
      const curUids=new Set(pets.map(p=>p.uid));
      const used=new Set(); const merged=[];
      for(const [k,e] of petSeen){
        if(curUids.has(k)) continue; // 本轮在场=活着
        let best=null,bd=360000; // 600cm squared
        for(const p of fresh){
          if(used.has(p.uid)||p.bid!==e.p.bid||p.lv!==e.p.lv||p.mt!==e.p.mt) continue;
          const d=(p.x-e.p.x)*(p.x-e.p.x)+(p.y-e.p.y)*(p.y-e.p.y);
          if(d<bd){bd=d;best=p;}
        }
        if(best){ used.add(best.uid); merged.push([k, best.uid]); }
      }
      for(const [ok,nu] of merged){ // 平滑槽随宠改键: uid跨格换uid时槽位延续(速度/位置/年龄全保,
                                    // 免掉新槽重建=图标瞬移回跳; 槽被偷/重建=5-8px回退实锤11-28探针)
        const sm=posSm.get('p'+ok);
        if(sm){ posSm.delete('p'+ok); posSm.set('p'+nu, sm); }
      }
      for(const [ok] of merged) petSeen.delete(ok);
      for(const p of pets){ const e=petSeen.get(p.uid); if(e){e.p=p;e.t=nowT;} else petSeen.set(p.uid,{p,t:nowT}); }
      for(const q of people){ const e=pplSeen.get(q.uid); if(e){e.q=q;e.t=nowT;} else pplSeen.set(q.uid,{q,t:nowT}); }
      for(const m of [petSeen,pplSeen]) for(const [k,e] of m) if(nowT-e.t>GHOST_MS) m.delete(k);
      let gh=false; const gp=[],gq=[];
      for(const e of petSeen.values()) if(e.t<nowT){ e.p.uid=petUid(e.p); e.p.gh=nowT-e.t; gp.push(e.p); gh=true; }
      for(const e of pplSeen.values()) if(e.t<nowT){ e.q.gh=nowT-e.t; gq.push(e.q); gh=true; }
      if(gp.length) pets=pets.concat(gp);
      if(gq.length) people=people.concat(gq);
      ghostsActive=gh;
    }
    const knstale=(d.knights&&d.knights.stale)||false;
    if(d.cur&&d.cur.uid){ CURUID=d.cur.uid; CURNAME=d.cur.name||d.cur.uid;
      // [多开v2] uid选择器+dock右侧切换按钮: 数据同源(uid_name.txt全部已见账号)
      const lst=d.cur.list||[]; UIDLIST=lst; const cs=document.getElementById('cfguidSel');
      if(cs){ const sel=CFGUID||'';
        const sig=CURUID+'|'+lst.map(x=>x[0]).join(',');
        if(cs._sig!==sig){ cs._sig=sig;
          cs.innerHTML='<option value="">当前活跃'+(CURNAME?('('+CURNAME+')'):'')+'</option>'
            +lst.map(x=>`<option value="${x[0]}">${x[1]}</option>`).join('');
          cs.value=sel&&(lst.some(x=>x[0]===sel)||sel===CURUID)?sel:'';
          if(cs.value!==sel){ CFGUID=null; cs.value=''; } } }
      uidBtnRefresh(); uidBtnPlace(); uidbarPrefill(); }
    const ktotal=knstale?0:((d.knights&&d.knights.total)||0);
    const ht=document.getElementById('hpTot');
    if(ht) ht.textContent=ktotal;
    /* 口味→记忆类型 (玩家确认): 莓果→污染(酸涩) 彩虹→奇异(奇妙) 白→美好回忆 */
    const FLAV2TYPE={'莓果':'污染','彩虹':'奇异','白':'美好回忆'};
    const FLAVORD=['奇异','污染','美好回忆'];
    const hf=document.getElementById('hpFlav');
    if(hf){
      const flv=knstale?{}:((d.knights&&d.knights.flavors)||{});
      const byT={};
      Object.entries(flv).forEach(([f,n])=>{const t=FLAV2TYPE[f]||f; byT[t]=(byT[t]||0)+n;});
      const rest=Object.keys(byT).filter(t=>!FLAVORD.includes(t));
      const ord=FLAVORD.filter(t=>byT[t]).concat(rest);
      hf.innerHTML=ord.map(t=>esc(t)+'×'+byT[t]).join('<br>')||'-';
    }
    if(ktotal===0){ knMon.t=0; knMon.ts=Date.now(); }
    else if(knMon.t===null||knMon.t===0){ knMon.t=ktotal; knMon.ts=Date.now(); }
    else if(ktotal!==knMon.t){
      if(ktotal<knMon.t){
        knMon.durs.push(Math.round((Date.now()-knMon.ts)/1000));
        if(knMon.durs.length>8) knMon.durs.shift();
        const hc=document.getElementById('hpClr');
        if(hc) hc.textContent=Math.round(knMon.durs.reduce((s,x)=>s+x,0)/knMon.durs.length);
      }
      knMon.t=ktotal; knMon.ts=Date.now();
    }
    updEta();
}
function viewUid(){ // [多开v2] 正在查看的账号(null=活跃客户端) — 选了别的账号时WS推送跳过+REST带uid
  return (CFGUID&&CFGUID!==CURUID)?CFGUID:null;
}
function cuq(pre){ // 配置归属账号query参数(数据/背包/统计/狩猎/owl/底图) — 缺省=活跃根
  return cfgUid()?(pre+'uid='+encodeURIComponent(cfgUid())):'';
}
async function poll(){
  if(dead||(wsOpen&&!viewUid())) return; // WS在线且看活跃客户端时REST只作断线兜底; 看其它账号=REST带uid轮询
  try{
    const uq=viewUid()?('&uid='+encodeURIComponent(viewUid())):'';
    const r=await fetch('/data?light=1'+uq); // 250ms兜底轮询: 省掉cells(6089条)/reserve/gcol大字段(11-27优化)
    if(!r.ok) return;
    if(dead){ // 服务重启回来→自动复活overlay(配合build握手=旧标签自愈)
      dead=false; failN=0;
      const ov=document.getElementById('deadov'); if(ov) ov.remove();
    }
    applyData(await r.json());
  }catch(e){
    if(++failN>=8 && !dead){
      dead=true;
      const o=document.createElement('div');
      o.id='deadov';
      o.style.cssText='position:fixed;inset:0;z-index:30;background:rgba(5,8,12,.94);'+
        'display:flex;align-items:center;justify-content:center;color:#cfe8ff;font-size:16px';
      o.textContent='服务已退出 — 重启后会自动恢复; 也可重新打开桌面「探索地图」';
      document.body.appendChild(o);
    }
  }
}
/* WS主通道(11-28): 服务端10Hz推light包(内容没变降1s心跳) — REST 250ms轮询的到达
   抖动+相机追4Hz跳变目标=底图"滑-停-滑"根因; WS断开自动回退REST兜底+退避重连 */
let ws=null, wsOpen=false, wsTries=0;
function wsConnect(){
  try{ ws=new WebSocket('ws://'+location.host+'/ws'); }catch(e){ return; }
  ws.onopen=()=>{ wsOpen=true; wsTries=0;
    if(dead){ dead=false; failN=0; const ov=document.getElementById('deadov'); if(ov) ov.remove(); } };
  ws.onmessage=ev=>{ try{ applyData(JSON.parse(ev.data),'ws'); }catch(e){ jserr('ws:'+(e.message||e)); } };
  ws.onclose=()=>{ wsOpen=false; ws=null; setTimeout(wsConnect, Math.min(4000, 400*++wsTries)); };
  ws.onerror=()=>{ try{ ws.close(); }catch(e){} };
}
wsConnect();
setInterval(()=>{poll();}, 250); // REST兜底轮询(WS在线时poll自身短路); 画布仅在真实数据变化/动画/交互时重绘(11-27优化)
/* pollSlow(11-28改按需): /data?light=1带sh签名(慢字段stat+reserve内容hash), 变了才拉全量.
   旧版固定每1s全量拉6089格→json解析+Set重建+renderReserve每秒白跑=每秒一次主线程尖刺 */
let slowSig='', slowHash='';
let slowBusy=false;
async function pollSlow(){
  if(dead||slowBusy) return;
  slowBusy=true;
  try{
    const uq=viewUid()?('?uid='+encodeURIComponent(viewUid())):'';
    const r=await fetch('/data'+uq); if(!r.ok) return;
    const d=await r.json();
    renderReserve(d.reserve);
    if(d.gcol) gcol=d.gcol;
    const s=new Set((d.cells||[]).map(a=>a[0]+','+a[1]));
    let changed = s.size!==cells.size;
    if(!changed){ for(const k of s){ if(!cells.has(k)){changed=true;break;} } }
    if(changed){ cells=s; document.getElementById('cnt').textContent='已点亮 '+s.size+' 格'; rebuildMask(); needDraw=true; }
    const ss=(d.gcol?Object.keys(d.gcol).sort().join(','):'')+'#'+s.size;
    if(ss!==slowSig){ slowSig=ss; needDraw=true; }
  }catch(e){}
  finally{ slowBusy=false; }
}
pollSlow(); // 常规触发在poll()的sh签名变化(≤250ms感知), 此处只管首屏
setInterval(pollHunt, 2000); // 狩猎速度header常显+抽屉渲染(增量读, 空闲时≈零字节)
/* 渲染异常上报: tick曾因单帧异常永久死掉(rAF不再注册)→画布冻结而poll的DOM照常刷新=
   "点没变但距离chip在变"的精确症状(11-12); try/catch保rAF+错误落盘定真凶 */
function jserr(m){ try{ fetch('/jserr',{method:'POST',body:String(m).slice(0,300)}); }catch(e){} }
window.addEventListener('error',e=>jserr('win:'+(e.message||'?')));
window.addEventListener('unhandledrejection',e=>jserr('rej:'+(e.reason&&e.reason.message||e.reason)));
/* 跟随平滑: 位置数据~4Hz跳变, 60fps缓动插值(每帧向目标靠近15%)→丝滑跟手;
   自由视角无变化不重绘(needDraw脏标记), 图标加载/滚轮/拖拽/列表跳转置脏 */
let camX=null, camY=null, needDraw=true, tickN=0, meSm=null, camLastT=0;
let targetZ=null, zCss=null;
let zoomAnim=null;   // 11-29: 定档缩放的平滑过渡状态(主线程逐帧插值, 不碰 transform)
let mapFadeT=0;
let lastMotionT=-1e9; // 底图采样档位(11-27优化): 相机运动期medium省重采样, 静止>150ms回high保清晰
function markMotion(){ lastMotionT=performance.now(); }
let _wasMoving=false;   // 11-29: 上一帧是否处于"运动中", 用于运动停止时补一帧升清晰度
function tick(){
  const tickT0=performance.now();
  try{
  const nw=performance.now();
  if(sel&&nw-sel.t>5000) sel=null; // 「在这里」5秒自动消失(11-12用户指令)
  if(selPerson&&nw-selPerson.t>5000) selPerson=null;
  // 11-29 缩放平滑过渡: 逐帧插值"已渲染状态", 不走 transform(避免合成层反复进出).
  //   easeOutCubic: 起步快、收尾缓, 200ms 内完成, 观感接近原来的无人机缓动但无卡顿.
  if(zoomAnim){
    const zp=Math.min(1,(nw-zoomAnim.t0)/zoomAnim.dur);
    const ze=1-Math.pow(1-zp,3);
    view.z = zoomAnim.z0+(zoomAnim.z1-zoomAnim.z0)*ze;
    view.ox= zoomAnim.ox0+(zoomAnim.ox1-zoomAnim.ox0)*ze;
    view.oy= zoomAnim.oy0+(zoomAnim.oy1-zoomAnim.oy0)*ze;
    if(zp>=1){ view.z=zoomAnim.z1; view.ox=zoomAnim.ox1; view.oy=zoomAnim.oy1; zoomAnim=null; zoomFixT=performance.now(); }
    needDraw=true; markMotion();     // 过渡期每帧重绘(整帧仅 0.16ms, 完全跑得动)
  }
  if(mapFadeT){
    if(performance.now()-mapFadeT<750) needDraw=true; else mapFadeT=0;
  }
  // 11-29: 缩放落定缓冲到期 → 主动重绘一帧把底图从缩略层升级到原图(否则一直停在低清层)
  if(zoomFixT>0 && !zoomSettling()){ zoomFixT=0; needDraw=true; }
  // 11-29: 运动(拖动/缩放)停止后, 底图需要从缩略层升级到原图保清晰 → 补一帧重绘
  if(_wasMoving && !((performance.now()-lastMotionT<150) || !!zoomAnim || zoomSettling())){
    _wasMoving=false; needDraw=true;
  }else if(!_wasMoving && ((performance.now()-lastMotionT<150) || !!zoomAnim || zoomSettling())){
    _wasMoving=true;
  }
  tickN=(tickN+1)%3;
  if((sel||selPerson)&&tickN===0) needDraw=true; // 气泡浮动/扩散环20fps节流(60fps恒重绘=卡顿源)
  if(smMoving){ needDraw=true; smMoving=false; markMotion(); } // 实体滑行期间重绘, 到位即停
  if(ghostsActive && nw-lastGhostT>250){ lastGhostT=nw; needDraw=true; } // 残影渐隐4fps
  if(follow && player && player.x){
    const tx=(player.x-BASE_X)/PXCM, ty=(player.y-BASE_Y)/PXCM;
    // 相机追外推后的'me'(11-28 WS化, 与玩家标记同源同速): 旧追4Hz原始坐标=滑-停-滑根因;
    // WS 10Hz下数据连续, 0.5^dt紧贴+滤噪; 间隙由smoothPos速度外推续走
    const dp=smoothPos('me',tx,ty); meSm=dp;
    if(camX===null){ camX=dp.x; camY=dp.y; needDraw=true; }
    else{
      const kf=1-Math.pow(0.5,Math.min(100,Math.max(4,nw-camLastT))/16.7);
      const ddx=dp.x-camX, ddy=dp.y-camY;
      if(Math.abs(ddx)>0.02||Math.abs(ddy)>0.02){ camX+=ddx*kf; camY+=ddy*kf; needDraw=true; markMotion(); }
      else{ camX=dp.x; camY=dp.y; } // 收敛即定住: 待机0 draw(11-27晚铁律)
    }
    camLastT=nw;
    if(!zCss && needDraw){ // 缩放动画期间view由zCss插值管辖, 不重绘(落定帧才回真渲染)
      view.ox=W/2-camX*view.z; view.oy=H/2-camY*view.z;
      clampView();
      draw();
    }
  }else{
    camX=camY=null; meSm=null;
    if(panAnim){
      const ph=Math.min(1,(performance.now()-panAnim.t0)/panAnim.dur);
      const ez=1-Math.pow(1-ph,3);
      view.ox=panAnim.sx+(panAnim.tx-panAnim.sx)*ez;
      view.oy=panAnim.sy+(panAnim.ty-panAnim.sy)*ez;
      if(ph>=1) panAnim=null;
      needDraw=true; markMotion();
    }
    if(panInertia){ // 甩动惯性滑行: easeOutCubic 650ms距离包络(时间基准帧率无关), 落点精确归零=丝滑停
      const p=Math.min(1,(performance.now()-panInertia.t0)/650);
      const e=1-Math.pow(1-p,3), S=panInertia.sp*260;
      const n=Math.hypot(panInertia.vx,panInertia.vy)||1;
      view.ox=panInertia.ox0+panInertia.vx/n*S*e;
      view.oy=panInertia.oy0+panInertia.vy/n*S*e;
      if(p>=1) panInertia=null;
      needDraw=true; markMotion();
    }
    if(needDraw && !zCss){ clampView(); draw(); }
  }
  }catch(e){ jserr('tick:'+e.message+' @'+String(e.stack||'').split(String.fromCharCode(10))[1]); }
  // 11-29 帧间隔统计: 这是唯一能反映"真实卡顿"的指标 —— 若某帧间隔 >100ms,
  //   说明主线程被占用(光栅化/GC/合成), 而 DRAWPROF 里的 draw 时间却不长.
  const nEnd=performance.now();
  if(tickPrevT){
    const gap=nEnd-tickPrevT;
    if(gap>FRAME.gap) FRAME.gap=gap;          // 最差帧间隔
    if(gap>50) FRAME.slow++;                  // 卡顿帧计数(>50ms)
    FRAME.sum+=gap; FRAME.n++;
    if(FRAME.n>=60){
      window.FRAMEPROF={worstGap:+FRAME.gap.toFixed(1), slowFrames:FRAME.slow,
        avgGap:+(FRAME.sum/FRAME.n).toFixed(1)};
      FRAME={gap:0,slow:0,sum:0,n:0};
    }
  }
  tickPrevT=nEnd;
  needDraw = performance.now()<uiAnimT; // 保护窗内保持脏, 窗口一过立刻补画
  requestAnimationFrame(tick);
}
let tickPrevT=0;
let FRAME={gap:0,slow:0,sum:0,n:0};
requestAnimationFrame(tick);
document.getElementById('reset').onclick=async ()=>{
  if(!confirm('确定清空全部探索进度? (游戏内立刻生效)')) return;
  await fetch('/reset', {method:'POST'});
  cells=new Set(); pets=[]; player=null; sel=null; selPerson=null; rebuildMask(); draw();
  document.getElementById('cnt').textContent='已点亮 0 格';
};

/* ================= 抽屉: 统计 + mod配置 ================= */
const $=id=>document.getElementById(id);
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));}
function dfoot(m){$('dfoot').textContent=m||'';}

const CFG_FILES={aim:'AimFilter.txt',chess:'ChessSweep.txt',flower:'FlowerSweep.txt',friend:'FriendAFK.txt',uid:'UidText.txt',remote:'RemoteShop.txt'};
let cfgData=null, curTab=null, statsData=null, statsTimer=null, statsSub='catch';
let CURUID=null; // 当前活跃客户端 uid
let CURNAME=null; // 当前活跃客户端名字
let UIDLIST=[]; // 全部已见uid [[uid,name],...] (uid_name.txt)
let CFGUID=null; // 配置tab的uid选择器选中项 (null=跟随当前活跃) [多开v2]
function cfgUid(){ return CFGUID||CURUID; }
function uidName(u){ return u===CURUID?(CURNAME||u):((UIDLIST.find(x=>x[0]===u)||[,''])[1]||u); }
const foldIds=['foldNat','foldAb'], foldOpen={}; let abHideNone=false;
let ballOrder=[], natSel={}, reserveRows=[];

function closeDrawer(){
  $('drawer').classList.remove('open'); curTab=null;
  $('btnCfg').classList.remove('on'); drawerFollow(false); uiAnim(320);
}
function openDrawer(tab){
  const dr=$('drawer');
  const show=!dr.classList.contains('open')||curTab!==tab;
  $('btnCfg').classList.toggle('on', show); // 抽屉开着=常亮(此前stats/bag会灭掉流光, 11-27晚用户纠)
  if(!show){closeDrawer(); return;}
  dr.classList.add('open'); curTab=tab; drawerFollow(true); uiAnim(340);
  document.querySelectorAll('.dtab').forEach(t=>t.classList.toggle('on',t.dataset.t===tab));
  const cs=$('cfguidSel'); // [多开v2] uid选择器只在配置类tab显示
  if(cs) cs.style.display=['aim','chess','flower','friend','remote'].indexOf(tab)>=0?'':'none';
  if(tab==='stats'){
    renderStats();
  }else if(tab==='owl'){
    dfoot(''); renderOwl();
  }else{
    dfoot(''); renderCfg(tab);
    if(tab==='friend') renderFafk();
    if(tab==='bag') bagFetch(); // 背包tab首次打开主动拉一次(轮询已条件化, 11-27优化)
  }
  if(!statsTimer){statsTimer=setInterval(pollStats,2000);}
  // 11-29性能: 只有 stats/friend 用得到 /stats, 别的 tab 不必每次切都拉一遍
  if(tab==='stats'||tab==='friend') pollStats();
}
$('btnCfg').onclick=()=>openDrawer('aim');$('btnHunt').onclick=()=>{ $('hpanel').classList.toggle('open'); $('btnHunt').classList.toggle('on'); };
$('dclose').onclick=closeDrawer;
$('btnGather').onclick=()=>{ gmode=!gmode; localStorage.setItem('gmode',gmode?'1':'0');
  $('btnGather').classList.toggle('on',gmode); $('btnGather').classList.toggle('off',!gmode);
  syncGsel(); draw(); };
/* 花/矿分层开关(12-04): 采集模式开启才在左下角弹出, 关掉对应层=底图静态点+活点都不画;
   显隐都带动画(退场.out播完再收display, 计时器句柄防快速连点把回开误收) */
let gselT=0;
function syncGsel(){
  const el=$('gsel'); if(!el) return;
  if(gmode){
    clearTimeout(gselT); gselT=0;
    el.classList.remove('out');
    el.style.display='flex';
  }else if(el.style.display!=='none'){
    el.classList.add('out');
    gselT=setTimeout(()=>{ el.style.display='none'; el.classList.remove('out'); },380);
  }
  const o=$('gt_ore'), pl=$('gt_plant');
  o.classList.toggle('on',gshow.ore); o.classList.toggle('off',!gshow.ore);
  pl.classList.toggle('on',gshow.plant); pl.classList.toggle('off',!gshow.plant);
  const hs=$('handstat'); if(hs) hs.style.bottom=gmode?'52px':'12px';
}
$('gt_ore').onclick=()=>{ gshow.ore=!gshow.ore; localStorage.setItem('g_ore',gshow.ore?'1':'0'); syncGsel(); draw(); };
$('gt_plant').onclick=()=>{ gshow.plant=!gshow.plant; localStorage.setItem('g_plant',gshow.plant?'1':'0'); syncGsel(); draw(); };
syncGsel();
/* 庇护所传送: dock正上方按钮=开合面板(11-28用户: 不上图/不用悬浮窗); 抽屉tab「我拥有的果实」看自己的果实 */
if(!gmode){ $('btnGather').classList.remove('on'); $('btnGather').classList.add('off'); }
// ---- 网页开关组(dock第二组): 游戏内全部热键已移除, 状态以WebSwitches.txt为准 ----
// 自瞄/人群隐藏/免战/自动观战/刷花种/传说刷/奇遇清场/好友挂机 = 开关(缺键=不干预);
// 灵感收集 = 点一下触发一次. 游戏内Lua每秒轮询WebSwitches.txt施加.
const webIds={aim:'btnAim',crowd:'btnCrowd',noenc:'btnNoenc',watch:'btnWatch',
  flower:'btnFlower',legend:'btnLegend',chess:'btnChess',afk:'btnAfk',fade:'btnFade'};
function syncWeb(w){ for(const k in webIds){ const b=$(webIds[k]); const onn=!!w[k];
  b.classList.toggle('on',onn); b.classList.toggle('off',!onn); } }
let lastAck='';
let toastT=null;
function toastAck(msg){ const t=$('webtoast'); if(!t) return; t.textContent=msg; t.classList.add('show');
  clearTimeout(toastT); toastT=setTimeout(()=>t.classList.remove('show'),4000); }
for(const k in webIds){ $(webIds[k]).onclick=()=>{ const b=$(webIds[k]); const onn=!b.classList.contains('on');
  b.classList.toggle('on',onn); b.classList.toggle('off',!onn);
  const body={}; body[k]=onn?1:0;
  const vu=viewUid(); if(vu) body.uid=vu; // [多开v2] 开关写入所选账号(缺省=活跃)
  fetch('/cfg/web',{method:'POST',body:JSON.stringify(body)}); }; }
$('btnHome').onclick=()=>{ toastAck('灵感收集: 已触发(看游戏内提示)');
  const hb={home_run:1}; const hu=viewUid(); if(hu) hb.uid=hu;
  fetch('/cfg/web',{method:'POST',body:JSON.stringify(hb)}); };
let lastPakHealN = 0;  // pak自愈挂起数(网页弹提示去重)
let updateToastTag = null;  // 在线更新提示去重(按tag)
function natColored(t){ // 11-29用户: 性格改三行布局 —— 性格名垂直居中于 "+项" "-项" 之间
  // 输入 "踏实+生命-速度" → 左列性格名(居中) / 右列两行(+绿 -红)
  const s=esc(t||'?');
  const m=s.match(/^([^+-]*)((?:[+-][^+-]+)*)$/);
  if(!m) return s;
  const name=m[1].trim(), items=m[2]||'';
  const parts=items.match(/[+-][^+-]+/g)||[];
  if(!parts.length) return s;
  const right=parts.map(x=>'<span class="'+(x[0]==='+'?'np':'nn')+'"><span class="sg">'+x[0]+'</span><span class="tx">'+esc(x.slice(1))+'</span></span>').join('');
  return '<span class="nat3"><b class="natname">'+name+'</b><i class="natitems">'+right+'</i></span>';
}
const NMARK={huge:['huge','大块头'],mini:['mini','小不点'],
  high:['high','婉转声'],low:['low','粗嗓门']}; // 牌子4枚仍用小图标
// 11-29: 形态标签用游戏同款整张牌(图标+汉字+底), 桌面4张实机截图→naturemarks/
const NTAG={ys:['yisetag','异色'],wr:['emengtag','污染'],qs:['qiyitag','奇异']};
function renderNature(t){ const bar=$('natbar');
  const lines=(t||'').split(/\\r?\\n/).filter(Boolean);
  if(!lines.length){ bar.classList.remove('show'); $('naticons').innerHTML=''; $('natmarks').innerHTML=''; natLast=''; return; }  // 脱战=上划消失
  if(t===natLast) return; natLast=t;
  // 11-27晚表格化: 表头 名字/性别/性格/身高/体重/声音, 每敌一行; 行=名字|性别|性格|身高|体重|声音
  // v3.3: 精灵icon竖排堆叠在"当前战斗"标题正下方(行第7段=种族id→/pet.png?i=, 缺图404自动隐藏)
  $('naticons').innerHTML=lines.map(l=>{ const p=l.split('|');
    return /^\\d+$/.test(p[6]||'')?'<img src="/pet.png?i='+p[6]+'" onerror="this.remove()">':''; }).join('');
  // 11-29: 形态/牌子标记列("当前战斗"左边, 第8段marks=逗号token)
  // 形态=游戏同款整张标签(异色/奇异/污染), 无形态=默认(普通精灵); 牌子4枚=27px小图标; 混乱=文字牌
  $('natmarks').innerHTML=lines.map(l=>{ const p=l.split('|');
    const toks=(p[7]||'').split(',').filter(Boolean);
    const tags=toks.filter(x=>NTAG[x]);
    const thtml=(tags.length?tags:['normal']).map(x=>{
      const v=NTAG[x]||['normal','普通精灵'];
      return '<img class="ntag" src="/nk.png?n='+v[0]+'" title="'+v[1]+'" alt="'+v[1]+'" onerror="this.remove()">';
    }).join('');
    const ics=toks.filter(x=>NMARK[x]).map(x=>
      '<img src="/nk.png?n='+NMARK[x][0]+'" title="'+NMARK[x][1]+'" alt="'+NMARK[x][1]+'" onerror="this.remove()">');
    const hd=toks.includes('hd')?'<span class="hdtag">混乱</span>':'';
    return '<div class="nmk">'+thtml+hd+ics.join('')+'</div>'; }).join('');
  // 11-29用户(定稿): 逼近max(>=75%) → 当前+max; 逼近min(<=25%) → 当前+min; 中间 → 只显示当前值
  function hwCell(v,unit){
    if(!v) return '?';
    const a=v.split('@');
    const cur=a[0]||'-', mx=a[1]||'-', mn=a[2]||'-';
    const num=x=>{const n=parseFloat(x); return isNaN(n)?null:n;};
    const c=num(cur), hi=num(mx), lo=num(mn);
    const curRow='<div class="hwrow hwcur"><b>'+esc(cur)+'</b><i>'+unit+'</i></div>';
    if(c!==null&&hi!==null&&lo!==null&&hi>lo){
      const pct=(c-lo)/(hi-lo)*100;
      if(pct>=75) return '<div class="hw3">'+curRow+'<div class="hwrow hwmax"><span>max</span>'+esc(mx)+'</div></div>';
      if(pct<=25) return '<div class="hw3">'+curRow+'<div class="hwrow hwmin"><span>min</span>'+esc(mn)+'</div></div>';
    }
    return '<div class="hw3">'+curRow+'</div>';  // 中间值: 只显示当前值
  }
  $('natsegs').innerHTML='<table id="nattab"><tr><th>名字</th><th>性别</th><th>性格</th><th>身高</th><th>体重</th><th>声音</th></tr>'+
    lines.map(l=>{ const p=l.split('|');
      const g=p[1]||'-';
      const gs=g==='公'?'<span style="color:#5ab3ff;font-weight:600">公</span>'
        :g==='母'?'<span style="color:#ff8fb8;font-weight:600">母</span>':esc(g);
      return '<tr><td>'+esc(p[0]||'?')+'</td><td class="ng">'+gs+'</td><td>'+
        natColored(p[2]||'?')+'</td><td class="hwtd">'+hwCell(p[3],'cm')+'</td><td class="hwtd">'+hwCell(p[4],'kg')+
        '</td><td>'+esc(p[5]||'-')+'</td></tr>'; }).join('')+'</table>';
  bar.classList.add('show'); }  // 进战=顶部下滑弹出
let fpsLast={};
let fpsSig='', fpsLaySig='', fpsRelayout=true; // 11-27优化: 数字更新与布局重排彻底解耦.
  // fps数字每250ms都在变(→签名恒变), 但fpPlace/fpChain读offsetWidth/offsetHeight=强制同步布局,
  // 不该跟着数字跑. 重排只在①统计行显隐变化 ②外部置脏(sizeCanvas/drawerFollow)时做.
function syncFps(m){ if(!m) return;
  const bg=m.bg===1, st=m.st;
  const hasSt=!!(st&&typeof st.a==='number');
  // ①数字/文本: 变化才写(避免无谓DOM赋值), 但不触发重排
  const sig=[m.fps,bg,m.bgfps,hasSt?st.a:'-',hasSt?st.x:'-',hasSt?st.n:'-'].join('|');
  if(sig!==fpsSig){
    fpsSig=sig;
    $('fpsnum').textContent=(typeof m.fps==='number'&&m.fps>0)?m.fps:'--';
    $('fpsbg').textContent=bg?'后台':'前台';
    $('fpsbg').classList.toggle('on',bg);
    if(typeof m.bgfps==='number'&&document.activeElement!==$('fpsin')) $('fpsin').value=m.bgfps||'';
    if(hasSt){ $('fpsstat').classList.add('has');
      $('fsa').textContent=st.a; $('fsx').textContent=st.x;
      $('fsn').textContent=(typeof st.n==='number')?st.n:'--'; }
    else $('fpsstat').classList.remove('has');
  }
  // ②布局重排: 只认"统计行显隐"这一真正改高度的状态 + 外部置脏
  const lay=hasSt?'1':'0';
  if(lay!==fpsLaySig || fpsRelayout){ fpsLaySig=lay; fpsRelayout=false; fpPlace(); fpChain(); }
}
/* 网页焦点→bgw(11-27修后台不识别: 引擎GetIsAppDeactivate实测不可靠, 网页聚焦=用户不在游戏里,
   mod按bgw=1当后台施加帧数上限; 离开/关闭网页回0) */
function postBgw(v){ try{ fetch('/cfg/fps',{method:'POST',body:JSON.stringify({bgw:v})}); }catch(e){} }
addEventListener('focus',()=>postBgw(1));
addEventListener('blur',()=>postBgw(0));
addEventListener('pagehide',()=>{ flushGcolLocal(); try{ navigator.sendBeacon &&
  navigator.sendBeacon('/cfg/fps', new Blob([JSON.stringify({bgw:0})],{type:'application/json'})); }catch(e){} });
postBgw(document.hasFocus()?1:0);
$('fpsok').onclick=()=>{ const v=Math.max(0,Math.min(240,parseInt($('fpsin').value,10)||0));
  fetch('/cfg/fps',{method:'POST',body:JSON.stringify({bgfps:v})}).then(r=>{
    if(!r.ok) throw 0;
    toastAck(v>0?('后台帧数: '+v+' (切后台/切到网页生效, 0=不干预)'):'后台帧数: 不干预');
  }).catch(()=>toastAck('设置失败: 管理包服务未响应')); };
$('fpsdef').onclick=()=>{ fetch('/cfg/fps',{method:'POST',body:JSON.stringify({bgfps:0})}).then(r=>{
  if(!r.ok) throw 0;
  $('fpsin').value=''; toastAck('游戏默认: 不干预后台帧数');
}).catch(()=>toastAck('设置失败: 管理包服务未响应')); };
for(const b of document.querySelectorAll('#dico .db')){const i=document.createElement('i');i.className='fl';b.prepend(i);} // 流光内层
$('hpanel').classList.add('open'); $('btnHunt').classList.add('on'); // 奇遇信息默认打开
/* URL ?tab=owl|bag|stats 直接开对应抽屉(调试/收藏链接用) */
try{ const _q=new URLSearchParams(location.search);
  const _t=_q.get('tab');
  if(_t && ['owl','bag','stats','aim'].indexOf(_t)>=0) setTimeout(()=>openDrawer(_t),350);
  if(_q.get('owl')==='1') setTimeout(()=>{ owlToggle(true); },500); // 调试/收藏链接: 直接展开庇护所面板
}catch(e){}
document.querySelectorAll('.dtab').forEach(t=>t.onclick=()=>openDrawer(t.dataset.t));
function applyCfgUid(){ // [多开v2] uid切换公共落点(选择器/dock按钮共用): 同步两处UI+作废配置缓存重拉
  const cs=$('cfguidSel'); if(cs) cs.value=CFGUID||'';
  cfgData=null; const _d=$('dbody'); if(_d){_d._tabSig=null;_d._sigTab=null;}
  if(curTab&&['aim','chess','flower','friend'].indexOf(curTab)>=0) renderCfg(curTab);
  uidBtnRefresh();
  uidbarPrefill(); // 切换归属 → uidbar回填该uid的uid_text
  // 整页数据+开关状态跟随所选账号: 作废慢字段签名→强制pollSlow全量, poll立即拉开关态
  slowHash=null; pollSlow(); poll();
  try{ if($('mpanel')&&$('mpanel').classList.contains('open')) renderMods(); }catch(e){}
  try{ if(sliceWorker) sliceWorker.postMessage({t:'src',
    url:location.origin+'/map.jpg'+cuq('?')}); }catch(e){} // [多开v2] 底图按所选账号重载(uid树自备map.jpg)
  dfoot(CFGUID?('配置来源: '+uidName(CFGUID)):'配置来源: 当前活跃');
}
function uidBtnRefresh(){ const b=$('uidbtn'); if(!b) return;
  b.classList.add('on'); // 常绿(免战同款绿点; 用户指定样式)
  $('uidbtnTx').textContent='配置: '+(CFGUID?uidName(CFGUID):(CURNAME||CURUID||'—'));
}
let uidbarLoadedUid='__init__';
function uidbarPrefill(){ // 右下角uidbar回填: 主动拉当前归属uid的配置(此前只在打开配置tab后
  // 经loadCfg→wireUid回填, 页面刚开cfgData=null → 之前设置的uid_text带不出来)
  const u=cfgUid()||'';
  if(uidbarLoadedUid===u) return;
  uidbarLoadedUid=u;
  fetch('/cfg'+(u?('?uid='+encodeURIComponent(u)):'')).then(r=>r.ok?r.json():null).then(d=>{
    if(!d||!d.files) return;
    cfgData=cfgData||d; // 顺带预热配置tab缓存(同一uid, 仅当还没有缓存)
    const inp=document.getElementById('uidedit');
    if(inp&&document.activeElement!==inp){
      const v=(d.files['UidText.txt']&&d.files['UidText.txt'].keys&&d.files['UidText.txt'].keys.uid_text)||'';
      if(inp.value!==v) inp.value=v;
    }
  }).catch(()=>{});
}
function uidBtnPlace(){ const d=$('dock'),b=$('uidbtn'); if(!d||!b) return;
  const r=d.getBoundingClientRect(); // 贴dock栏右侧外部(dock居中动态宽, JS定位)
  if(r.width){ b.style.left=Math.round(r.right+10)+'px'; b.style.display=''; }
}
addEventListener('resize',uidBtnPlace); uidBtnPlace();
function uidPopRender(){ // 气泡选项: 当前活跃 + 各已见账号; 当前选中=绿(on)
  const pop=$('uidpop'); if(!pop) return;
  const opts=[['','当前活跃'+(CURNAME?'('+CURNAME+')':'')]]
    .concat(UIDLIST.filter(x=>x[0]!==CURUID).map(x=>[x[0],x[1]]));
  pop.innerHTML=opts.map(o=>{
    const sel=(CFGUID||'')===o[0];
    return `<button class="otg ${sel?'on':'off'}" data-u="${o[0]}" style="width:100%;justify-content:flex-start">${esc(o[1])}${sel?' ✓':''}</button>`;
  }).join('');
  pop.querySelectorAll('button[data-u]').forEach(b=>b.onclick=(e)=>{
    e.stopPropagation();
    CFGUID=b.dataset.u||null; applyCfgUid(); uidPopToggle(false); });
}
function uidPopPlace(){ const b=$('uidbtn'),pop=$('uidpop'); if(!b||!pop) return;
  const r=b.getBoundingClientRect();
  pop.style.left=Math.round(r.right+8)+'px';
  // 右上展开: 气泡底边=按钮底边齐平, 向上生长(不挡dock/底部元素)
  pop.style.top='auto';
  pop.style.bottom=Math.round(window.innerHeight-r.bottom)+'px';
}
function uidPopToggle(show){ const pop=$('uidpop'); if(!pop) return;
  const s=(show===undefined)?(pop.style.display==='none'||!pop.style.display):show;
  if(s){ uidPopRender(); uidPopPlace(); pop.style.display='flex'; }
  else pop.style.display='none';
}
$('uidbtn').onclick=(e)=>{ e.stopPropagation(); uidPopToggle(); }; // 点开气泡→点对应项切换
document.addEventListener('click',e=>{ const pop=$('uidpop');
  if(pop&&pop.style.display==='flex'&&!pop.contains(e.target)
     &&e.target.id!=='uidbtn'&&!($('uidbtn')&&$('uidbtn').contains(e.target))) uidPopToggle(false); });
addEventListener('resize',()=>uidPopToggle(false));
$('cfguidSel').onchange=function(){ // [多开v2] 切配置归属: 作废缓存重拉该uid的配置
  CFGUID=this.value||null;
  applyCfgUid();
};
try{ wireUid(); }catch(e){} // uidbar(右下角)输入框页面加载即接线 — 此前只在打开配置tab后wire, 未开tab时输入不自动保存
try{ uidbarPrefill(); }catch(e){} // 页面加载即回填已设置的uid_text(此前要开过配置tab才回填)

async function pollStats(){
  if(!curTab) return;
  try{
    const r=await fetch('/stats'+cuq('?'));
    if(!r.ok) return;
    statsData=await r.json();
    if(curTab==='stats') renderStats();
    else if(curTab==='friend') renderFafk();
  }catch(e){}
}

/* 被牵手挂机 实时状态卡(游戏内右Shift开关; FriendState.txt由mod约2s覆写) */
function renderFafk(){
  const b=$('fafkBox'); if(!b) return;
  const f=statsData&&statsData.friend;
  if(!f){b.innerHTML='<h4>实时状态</h4>加载中...'; return;}
  const on=+f.on===1;
  const hand=(f.hand&&f.hand!=='-')?`${esc(f.hand)} <span class="note">uin ${esc(String(f.hand_uin))}</span>`:'无';
  const fresh=+f.stale===1?' <span class="note">(数据过期=游戏未开)</span>':'';
  b.innerHTML=`<h4>实时状态${fresh}</h4>
   <div class="kpi">${on?'<b style="color:#7bd88f">运行中</b>':'<span style="color:#8fb0cc">已关闭</span>'} · 战斗中 ${+f.in_battle===1?('是 ('+esc(f.b_kind||'NORMAL')+')'):'否'}</div>
   <div class="rlist">牵手状态: ${hand}<br>累计: 战斗 ${f.battles} · 接受 ${f.accepts} · 取消 ${f.cancels} · 逃跑 ${f.escapes}</div>`;
}

function renderStats(){
  const d=$('dbody');
  d._h=null; // 作废bag渲染缓存(同renderCfg: bag→统计→bag须强制重铺)
  foldIds.forEach(id=>{const el=document.getElementById(id); if(el) foldOpen[id]=el.open;});
  if(!statsData){d.innerHTML='加载中...'; return;}
  const c=statsData.catch, g=statsData.gather;
  const dk=statsData.dice||{npcs:0,faces:[]};
  const rate=c.attempts?(100*c.ok/c.attempts).toFixed(1)+'%':'—';
  const sp=Object.entries(c.species).map(([k,v])=>`<span class="tag">${esc(k)} ×${v}</span>`).join('')||'—';
  const natArr=Object.entries(c.natures).sort((a,b)=>b[1]-a[1]);
  const nat=natArr.map(([k,v])=>`<span class="tag">${esc(k)} ${v}</span>`).join('')||'—';
  const natPie=natArr;
  const dicePie=dk.faces;
  const GSYM={'公':['♂','#5ab3ff'],'母':['♀','#ff8fb8']};
  const genArr=Object.entries(c.genders||{}).sort((a,b)=>b[1]-a[1]);
  const gen=genArr.map(([k,v])=>{const s=GSYM[k]||[esc(k),'inherit'];
    return `<span class="tag"><span style="color:${s[1]};font-size:17px;font-weight:600">${s[0]}&#xFE0E;</span> ${v} <span class="note">${c.ok?Math.round(100*v/c.ok):0}%</span></span>`;}).join('')||'—';
  const abRaw=Object.entries(c.abilities||{}).sort((a,b)=>b[1]-a[1]);
  const abArr=abHideNone?abRaw.filter(e=>e[0]!=='无'):abRaw;
  const ab=abArr.map(([k,v])=>`<span class="tag">${esc(k)} ${v}</span>`).join('')||'—';
  const abPie=abArr;
  const rec=c.recent.slice().reverse().map(r=>
    `<div>${esc(String(r[0]).slice(5,16))} <em>${esc(r[1])}</em> Lv${esc(r[2])} ${esc(r[3])}`+
    `${r[4]>0?' <em>变异'+r[4]+'</em>':''} ${esc(r[5])} 特性:${esc(r[6])}</div>`).join('')||'—';
  const items=g.items.map(([k,cnt,q])=>
    `<div>${esc(k)} <em>${q}</em><span class="note">${cnt}次</span></div>`).join('');
  const groups=(g.groups||[]).map(([gn,gt,ch])=>
    `<div><b>${esc(gn)}</b> <em>${gt}</em><span class="note">合计</span></div>`+
    ch.map(([n,cnt,q])=>
      `<div class="gsub">${esc(n)} <em>${q}</em><span class="note">${cnt}次</span></div>`).join('')
  ).join('');
  const gtree=(groups+items)||'—';
  const SUBS=[['catch','捕捉'],['gather','采集'],['dice','龙龙骰']];
  if(statsSub==='knights') statsSub='catch';
  let body='';
  if(statsSub==='gather'){
    body=`<div class="sect">采集汇总</div>
     <div class="kpi">会话 <b>${g.sessions}</b> · 物品 <b>${g.items.length+(g.groups||[]).length}</b> 种</div>
     <div class="rlist">${gtree}</div>`;
  }else if(statsSub==='dice'){
    body=`<div class="sect">龙龙骰词条</div>
     <div class="kpi">骰子 <b>${dk.npcs}</b> 颗 · 词条 <b>${dk.faces.reduce((s,e)=>s+e[1],0)}</b> 次 · <b>${dk.faces.length}</b> 种 <span class="note">(每颗骰只计最终能获得的1个选取面)</span></div>
     <div class="pieflex"><canvas id="pieDice" width="150" height="150"></canvas><div class="pieleg">${legendHtml(dicePie)}</div></div>`;
  }else{
    body=`<div class="sect">捕捉统计</div>
     <div class="kpi">成功 <b>${c.ok}</b> / 投球 ${c.attempts} (成功率 ${rate}) · 变异 <b>${c.shiny}</b></div>
     <div class="sect">形态计数<button id="btnHuntClr" class="tbtn2" style="float:right;padding:1px 10px;font-size:11px;margin-top:-2px">重置</button></div>
     <div class="kpi">捕捉 <b>${hunt.cap}</b> 只 · 今日 <b>${hunt.capToday}</b></div>
     <div class="rlist">
       <div>异色 <em>${hunt.sy}</em> <span class="note">今日${hunt.syToday}</span></div>
       <div>奇异 <em>${hunt.fq}</em></div>
       <div>污染 <em>${hunt.np}</em></div>
       <div>混乱 <em>${hunt.ch}</em></div>
       <div>炫彩 <em>${hunt.gl}</em></div>
     </div>
     <div class="sect">捕捉精灵</div><div>${sp}</div>
     <div class="sect">性别分布</div><div>${gen}</div>
     <div class="sect">性格分布</div><div>${nat}</div>
     <details class="fold" id="foldNat"><summary>占比图</summary>
      <div class="pieflex"><canvas id="pieNat" width="150" height="150"></canvas><div class="pieleg">${legendHtml(natPie)}</div></div>
     </details>
     <div class="sect">特性分布</div><div>${ab}</div>
     <details class="fold" id="foldAb"><summary>占比图</summary>
      <div class="pieflex"><canvas id="pieAb" width="150" height="150"></canvas><div class="pieleg">${legendHtml(abPie)}</div></div>
      <div style="text-align:center;margin-top:6px"><button id="btnAbNone" class="tbtn2" style="padding:1px 12px;font-size:11px">${abHideNone?'显示无特性':'隐藏无特性'}</button></div>
     </details>
     <div class="sect">最近捕捉</div><div class="rlist">${rec}</div>`;
  }
  d.innerHTML=`<div class="stabrow">${SUBS.map(s=>`<span class="stab${statsSub===s[0]?' on':''}" data-s="${s[0]}">${s[1]}</span>`).join('')}</div>`+body;
  d.querySelectorAll('.stab').forEach(t=>t.onclick=()=>{statsSub=t.dataset.s; renderStats();});
  const bhc=d.querySelector('#btnHuntClr'); if(bhc) bhc.onclick=huntClr;
  const ban=d.querySelector('#btnAbNone'); if(ban) ban.onclick=()=>{abHideNone=!abHideNone; renderStats();};
  foldIds.forEach(id=>{const el=document.getElementById(id); if(el&&foldOpen[id]) el.open=true;});
  if(statsSub==='catch'){drawPie('pieNat',natPie); drawPie('pieAb',abPie);}
  else if(statsSub==='dice') drawPie('pieDice',dicePie);
}

/* ---- 饼图: 无依赖canvas, 扇区+中心孔; 图例=色点+名+次数+占比 ---- */
const PALETTE=['#4dd0e1','#7bd88f','#ffd166','#ff8a80','#b388ff','#82b1ff','#f8bbd0','#a1887f','#9ccc65','#ffb74d'];
function drawPie(id,entries){
  const el=document.getElementById(id); if(!el) return;
  const cx=el.getContext('2d'); const W=el.width;
  cx.clearRect(0,0,W,W);
  const tot=entries.reduce((s,e)=>s+e[1],0);
  if(tot<=0){cx.fillStyle='#5a7a99';cx.font='12px "Microsoft YaHei"';cx.fillText('暂无数据',14,22);return;}
  let a=-Math.PI/2;
  entries.forEach((e,i)=>{
    const sw=e[1]/tot*Math.PI*2;
    cx.beginPath(); cx.moveTo(W/2,W/2); cx.arc(W/2,W/2,W/2-2,a,a+sw); cx.closePath();
    cx.fillStyle=PALETTE[i%PALETTE.length]; cx.fill(); a+=sw;
  });
  cx.globalCompositeOperation='destination-out';
  cx.beginPath(); cx.arc(W/2,W/2,W/5,0,7); cx.fill();
  cx.globalCompositeOperation='source-over';
}
function legendHtml(entries){
  const tot=entries.reduce((s,e)=>s+e[1],0)||1;
  return entries.map((e,i)=>`<div class="pleg"><i style="background:${PALETTE[i%PALETTE.length]}"></i>`+
    `<u>${esc(e[0])}</u><b>${e[1]}</b><span class="note">${(100*e[1]/tot).toFixed(0)}%</span></div>`).join('');
}

/* ---- 狩猎统计(11-12): hunt.jsonl增量解析 → 奇遇出没速度+清理速度+形态计数 ----
   cap行k分类: sy=异色 fq=奇异(blood_id=24) np=污染(blood_id=23或mt&4+32+128)
   ch=混乱(mt&2) gl=琉璃(mt&8); kn行in/out=骑士出现/消失(dur=存活秒=清理耗时) */
const hunt={off:0,pend:'',cap:0,kn_in:0,kn_out:0,sy:0,fq:0,np:0,ch:0,gl:0,
  capToday:0,knOutToday:0,syToday:0,capsSinceKn:0,haveKn:false,
  intervals:[],durs:[],shinies:[],midnight:0,
  // 11-29: 星光口径(源码确认 rsp.increment_star_light_num).
  // starSinceKn=本轮已累计星光; starIntervals=历次"多少星光出一次奇遇"; _starPeak=本轮峰值
  // starProg=游戏进度基数(满分10000); starLast=最近一只的星光; starToday=今日星光总量
  starSinceKn:null,starIntervals:[],starToday:0,starEff:0,_starPeak:0,
  starProg:0,starLast:0};
function huntMid(){const d=new Date();d.setHours(0,0,0,0);return d.getTime();}
hunt.midnight=huntMid(); // 11-15修复: 原恒0→所有行都算"今日", 今日=累计
/* 清理速度监视(11-13用户定义): 盯knights总量, 每-1一次计时(相邻两次下降间隔秒),
   均值取最近8次; 总量归零(战斗/离开大世界)=重新武装不计; 刷新/上涨只挪表不计时 */
const knMon={t:null,ts:0,durs:[]};
function huntMean(a){return a.length?a.reduce((s,x)=>s+x,0)/a.length:null;}
/* 清完预计=奇遇总数×平均清理耗时(每-1间隔均值, 最近8次); 阿拉伯数字+中文单位 */
function fmtEta(s){
  s=Math.round(s);
  if(s<60) return s+'秒';
  const m=Math.floor(s/60), r=s%60;
  if(m<60) return m+'分'+(r?r+'秒':'');
  return Math.floor(m/60)+'小时'+(m%60?(m%60)+'分':'');
}
function updEta(){
  const el=document.getElementById('hpEta');
  if(!el) return;
  const md=huntMean(knMon.durs)||0;
  el.textContent=fmtEta(md*(knMon.t||0));
}
/* FPS浮窗(v3): 与奇遇信息同款面板+同宽, 默认最顶(链: FPS→奇遇信息→预留; 11-27用户),
   可拖, 拖过=尊重落点; 未拖过时粘在奇遇信息上方跟随 */
let fpX=292, fpY=12, fpDrag=null, fpShift=0, fpUserMoved=false;
function fpPlace(){ const p=$('fpsbox');
  const hw=$('hpanel').offsetWidth; if(hw>0) p.style.width=hw+'px'; // 宽度=奇遇信息(11-27用户)
  p.style.left=fpX+'px'; p.style.top=fpY+'px'; p.style.transform='translateX('+(-fpShift)+'px)'; }
/* 奇遇信息面板: 默认锚FPS浮窗正下方, 整体可拖动 */
let hpX=292, hpY=60, hpDrag=null, hpShift=0, hpUserMoved=false;
function hpPlace(){ const p=$('hpanel'); p.style.left=hpX+'px'; p.style.top=hpY+'px';
  p.style.transform='translateX('+(-hpShift)+'px)'; // 让位走 transform: 不 layout、不重算 blur
  if(!fpUserMoved){ fpX=hpX; fpY=Math.max(12,hpY-$('fpsbox').offsetHeight-10); } // FPS跟随上方(未拖过时)
  fpPlace(); }
function sepRects(ax,ay,aw,ah,bx,by,bw,bh){ // AABB最小穿透分离(11-25用户: 两浮窗不可重叠)
  if(!(ax<bx+bw&&ax+aw>bx&&ay<by+bh&&ay+ah>by)) return null;
  const l=(bx+bw)-ax, r=(ax+aw)-bx, t=(by+bh)-ay, b=(ay+ah)-by;
  const mx=Math.min(l,r), my=Math.min(t,b);
  if(mx<=my) return [mx===l?mx:-mx,0];
  return [0,my===t?my:-my];
}
function drawerFollow(open){ // 抽屉窗口出现=三浮窗左移让位(抽屉实际宽+12间隙), 消失=右移回位(11-25用户指令)
  const w=$('drawer').getBoundingClientRect().width+12;
  hpShift=open?w:0; rpShift=open?w:0; fpShift=open?w:0;
  if(open){ // 面板隐藏时 offsetWidth=0 会把初始锚点算飞: 开抽屉时按真实宽度重算基准位(shift 在 hpPlace 里减)
    const right=window.innerWidth-14;
    const fp=$('fpsbox'), hp=$('hpanel'), rp=$('rpanel');
    if(fp.classList.contains('open')) fpX=right-fp.offsetWidth;
    if(hp.classList.contains('open')) hpX=right-hp.offsetWidth;
    if(rp.classList.contains('open')) rpX=right-rp.offsetWidth;
  }
  if(!open){ // 回位时按当前内容宽重贴最右: 面板无固定宽(min-width:186), 内容变宽后旧锚点会留缝=用户报"关抽屉后不回最右"
    if(!hpUserMoved && $('hpanel').classList.contains('open'))
      hpX=Math.max(plistClosed?12:292, window.innerWidth-$('hpanel').offsetWidth-14);
    if(!fpUserMoved && $('fpsbox').classList.contains('open'))
      fpX=Math.max(plistClosed?12:292, window.innerWidth-$('fpsbox').offsetWidth-14);
    if(!rpUserMoved && $('rpanel').classList.contains('open'))
      rpX=Math.max(plistClosed?12:292, window.innerWidth-$('rpanel').offsetWidth-14);
  }
  hpPlace();
  rpPlace();
  fpsRelayout=true; // 抽屉让位改了fpShift, 下次syncFps重排链(11-27优化)
}
$('hpanel').addEventListener('mousedown',e=>{
  if(e.button!==0) return;
  hpUserMoved=true; // 拖过的尊重落点, 回位只还shift不重锚
  hpDrag={dx:e.clientX-hpX, dy:e.clientY-hpY};
  $('hpanel').classList.add('dragging');
  e.preventDefault();
});
document.addEventListener('mousemove',e=>{
  if(!hpDrag) return;
  const p=$('hpanel');
  const minX=(plistClosed?12:292)+hpShift; // 禁止压到精灵探测列表(开启时左界=列表宽280+12)
  const clamp=()=>{
    hpX=Math.min(Math.max(minX,hpX), window.innerWidth-p.offsetWidth-8);
    hpY=Math.min(Math.max(12,hpY), window.innerHeight-p.offsetHeight-8);
  };
  hpX=e.clientX-hpDrag.dx; hpY=e.clientY-hpDrag.dy; clamp();
  const rp=$('rpanel');
  if(rp.classList.contains('open')){
    const rw=rp.offsetWidth, rh=rp.offsetHeight;
    for(let k=0;k<3;k++){
      const v=sepRects(hpX-hpShift,hpY,p.offsetWidth,p.offsetHeight,rpX-rpShift,rpY,rw,rh);
      if(!v) break;
      hpX+=v[0]; hpY+=v[1]; clamp();
    }
  }
  const fp=$('fpsbox'); // FPS浮窗被拖离原位后, 奇遇信息也不得压上去
  if(fp.classList.contains('open') && fpUserMoved){
    for(let k=0;k<3;k++){
      const v=sepRects(hpX-hpShift,hpY,p.offsetWidth,p.offsetHeight,fpX-fpShift,fpY,fp.offsetWidth,fp.offsetHeight);
      if(!v) break;
      hpX+=v[0]; hpY+=v[1]; clamp();
    }
  }
  hpPlace();
});
document.addEventListener('mouseup',()=>{hpDrag=null; $('hpanel').classList.remove('dragging');});
const fpRight=Math.max(plistClosed?12:292, window.innerWidth-$('hpanel').offsetWidth-14);
$('fpsbox').classList.add('open'); // FPS浮窗默认开, 最顶(奇遇信息上面, 11-27用户)
fpX=fpRight; fpY=12; fpPlace();
hpX=fpRight; hpY=12+$('fpsbox').offsetHeight+10; // 奇遇信息锚FPS正下方(链顶=FPS)
hpPlace(); window.hpReady=true;
/* ---- 预留状态浮窗(v4.7 reserve_status.txt): 每规则一行, 没出=红字"没有" / 出了=绿字"有" ---- */
let rpX=292, rpY=216, rpDrag=null, rsvLast='', rpShift=0, rpUserMoved=false;
const rsvEsc=s=>String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
function rpPlace(){ const p=$('rpanel'); p.style.left=rpX+'px'; p.style.top=rpY+'px';
  p.style.transform='translateX('+(-rpShift)+'px)'; }
$('btnRsv').onclick=()=>{ $('rpanel').classList.toggle('open'); $('btnRsv').classList.toggle('on'); };
$('rpanel').classList.add('open'); $('btnRsv').classList.add('on'); // 默认打开(奇遇信息同款)
$('rpanel').addEventListener('mousedown',e=>{
  if(e.button!==0) return;
  rpUserMoved=true;
  rpDrag={dx:e.clientX-rpX, dy:e.clientY-rpY};
  $('rpanel').classList.add('dragging');
  e.preventDefault();
});
document.addEventListener('mousemove',e=>{
  if(!rpDrag) return;
  const p=$('rpanel');
  const minX=(plistClosed?12:292)+rpShift; // 与龙骑士面板同规: 不压到精灵探测列表
  const clamp=()=>{
    rpX=Math.min(Math.max(minX,rpX), window.innerWidth-p.offsetWidth-8);
    rpY=Math.min(Math.max(12,rpY), window.innerHeight-p.offsetHeight-8);
  };
  rpX=e.clientX-rpDrag.dx; rpY=e.clientY-rpDrag.dy; clamp();
  const hp=$('hpanel');
  if(hp.classList.contains('open')){
    const hw=hp.offsetWidth, hh=hp.offsetHeight;
    for(let k=0;k<3;k++){
      const v=sepRects(rpX-rpShift,rpY,p.offsetWidth,p.offsetHeight,hpX-hpShift,hpY,hw,hh);
      if(!v) break;
      rpX+=v[0]; rpY+=v[1]; clamp();
    }
  }
  const fp=$('fpsbox'); // 同规: 预留状态也不得压到FPS浮窗(拖离原位后)
  if(fp.classList.contains('open') && fpUserMoved){
    for(let k=0;k<3;k++){
      const v=sepRects(rpX-rpShift,rpY,p.offsetWidth,p.offsetHeight,fpX-fpShift,fpY,fp.offsetWidth,fp.offsetHeight);
      if(!v) break;
      rpX+=v[0]; rpY+=v[1]; clamp();
    }
  }
  rpPlace();
});
document.addEventListener('mouseup',()=>{rpDrag=null; $('rpanel').classList.remove('dragging');});
rpX=hpX; rpY=hpY+$('hpanel').offsetHeight+10; // 默认锚奇遇信息正下方(链: FPS→奇遇信息→预留)
rpPlace(); window.rpReady=true;
function fpChain(){ // FPS=链顶: 高度变化(统计行显隐)→下方两窗未拖过时重锚正下方(链: FPS→奇遇信息→预留)
  if($('hpanel').classList.contains('open')&&!hpUserMoved){
    hpX=fpX; hpY=fpY+$('fpsbox').offsetHeight+10; hpPlace(); }
  if($('rpanel').classList.contains('open')&&!rpUserMoved){
    rpX=hpX; rpY=hpY+$('hpanel').offsetHeight+10; rpPlace(); }
}
$('fpsbox').addEventListener('mousedown',e=>{
  if(e.button!==0) return;
  if(e.target.closest('.frow2')) return; // 输入框/按钮要交互: preventDefault会吃掉焦点=无法输入
  fpUserMoved=true;
  fpDrag={dx:e.clientX-fpX, dy:e.clientY-fpY};
  $('fpsbox').classList.add('dragging');
  e.preventDefault();
});
document.addEventListener('mousemove',e=>{
  if(!fpDrag) return;
  const p=$('fpsbox');
  const minX=(plistClosed?12:292)+fpShift; // 不压到精灵探测列表(同两浮窗规)
  const clamp=()=>{
    fpX=Math.min(Math.max(minX,fpX), window.innerWidth-p.offsetWidth-8);
    fpY=Math.min(Math.max(12,fpY), window.innerHeight-p.offsetHeight-8);
  };
  fpX=e.clientX-fpDrag.dx; fpY=e.clientY-fpDrag.dy; clamp();
  const others=[['hpanel',hpX,hpY,hpShift],['rpanel',rpX,rpY,rpShift]];
  for(const [oid,ox,oy,osh] of others){ // FPS浮窗也不压到另两浮窗
    const o=$(oid);
    if(o.classList.contains('open')){
      for(let k=0;k<3;k++){
        const v=sepRects(fpX-fpShift,fpY,p.offsetWidth,p.offsetHeight,ox-osh,oy,o.offsetWidth,o.offsetHeight);
        if(!v) break;
        fpX+=v[0]; fpY+=v[1]; clamp();
      }
    }
  }
  fpPlace();
});
document.addEventListener('mouseup',()=>{fpDrag=null; $('fpsbox').classList.remove('dragging');});
function renderReserve(rv){
  const s=JSON.stringify(rv);
  if(s===rsvLast) return;
  rsvLast=s;
  const st=document.getElementById('rpon'), body=document.getElementById('rpbody');
  if(!rv){
    st.textContent='';
    st.className='';
    body.innerHTML='<div id="rpnote">mod未上报(游戏未开或pak为旧版)</div>';
    return;
  }
  st.textContent=rv.on?'已启用':'未启用';
  st.className=rv.on?'on':'off';
  const rules=rv.rules||[];
  if(!rules.length){
    body.innerHTML='<div id="rpnote">无预留规则(去"清理奇遇设置"tab加)</div>';
    return;
  }
  body.innerHTML=rules.map(r=>{
    const nm=rsvEsc(r[0]||'任意名'), nt=rsvEsc(r[1]||'任意性格'), ex=r[4]?rsvEsc(r[4]):'';
    const cnt=parseInt(r[2],10)||0;
    const tip=nm+' '+nt+(ex?' · '+ex:'');
    return '<div class="rsvrow"><span title="'+tip+'">'+nm+' '+nt+
      '</span>'+(ex?'<em class="rsvext" title="'+ex+'">'+ex+'</em>':'')+
      '<b class="'+(cnt>0?'rsv-hit':'rsv-miss')+'">'+cnt+'</b></div>';
  }).join('');
}
function huntParseLine(l){
  if(!l) return;
  let d=null; try{d=JSON.parse(l);}catch(e){return;}
  const today=d.t*1000>=hunt.midnight;
  if(d.e==='cap'){
    hunt.cap++; if(today) hunt.capToday++;
    const ks=(d.k||'').split(',');
    // 11-29: 星光口径(源码确认 inc=rsp.increment_star_light_num, 即飘字那个数).
    // 每只累加 inc; 出奇遇时把本轮累计入历史并归零 —— 与"抓几只出一个奇遇"结构一致, 只是单位换成星光值.
    const sv=+d.sv;
    if(sv>=0){
      if(hunt.starSinceKn===null) hunt.starSinceKn=0;
      hunt.starSinceKn+=sv;
      if(hunt.starSinceKn>hunt._starPeak) hunt._starPeak=hunt.starSinceKn;
      hunt._knCaps=(hunt._knCaps||0)+1;  // 本轮已抓只数(算只均用)
      hunt.starLast=sv;
      const prog=+d.prog; if(prog>0) hunt.starProg=prog;
      const tsl=+d.tsl; if(tsl>0) hunt.starToday=tsl;
      const eff=+d.eff; if(eff>0) hunt.starEff=eff;
    }
    if(ks.indexOf('sy')>=0){hunt.sy++; if(today) hunt.syToday++;
      hunt.shinies.push({t:d.t,nm:d.nm||'',bid:d.bid||0});}
    if(ks.indexOf('fq')>=0) hunt.fq++;
    if(ks.indexOf('np')>=0) hunt.np++;
    if(ks.indexOf('ch')>=0) hunt.ch++;
    if(ks.indexOf('gl')>=0) hunt.gl++;
    if(hunt.haveKn) hunt.capsSinceKn++;
  }else if(d.e==='kn'){
    if(d.ev==='in'){
      hunt.kn_in++;
      if(hunt.haveKn) hunt.intervals.push(hunt.capsSinceKn);
      if(hunt.intervals.length>12) hunt.intervals.shift();
      // 星光口径: 出奇遇前累计的星光值=本轮"花了多少星光出一个奇遇", 记入历史后归零
      if(hunt.haveKn && hunt._starPeak>0){
        hunt.starIntervals.push(hunt._starPeak);
        if(hunt.starIntervals.length>12) hunt.starIntervals.shift();
      }
      hunt._starPeak=0;
      hunt._knCaps=0;
      hunt.starSinceKn=0;
      hunt.capsSinceKn=0; hunt.haveKn=true;
    }else if(d.ev==='out'){
      hunt.kn_out++;
      if(today) hunt.knOutToday++;
      // 均值只收处理耗时(fight=紧跟战斗结束的dur); exist=存在时长含挂机干等, 不入
      if(d.src==='fight'&&typeof d.dur==='number'&&d.dur>=0){hunt.durs.push(d.dur);
        if(hunt.durs.length>10) hunt.durs.shift();}
    }
  }
}
function huntResetLocal(){
  hunt.off=0;hunt.pend='';hunt.cap=0;hunt.capToday=0;hunt.sy=0;hunt.syToday=0;
  hunt.fq=0;hunt.np=0;hunt.ch=0;hunt.gl=0;hunt.kn_in=0;hunt.kn_out=0;hunt.knOutToday=0;
  hunt.capsSinceKn=0;hunt.haveKn=false;hunt.intervals=[];hunt.durs=[];hunt.shinies=[];
  hunt.starSinceKn=null;hunt.starIntervals=[];hunt.starToday=0;hunt.starEff=0;hunt._starPeak=0;hunt.starProg=0;hunt.starLast=0;hunt._knCaps=0;
  hunt.midnight=huntMid();knMon.durs=[];updEta();
}
async function huntClr(){
  const err=await postJson('/huntclr'+cuq('?'),{});
  if(err){dfoot('狩猎统计清空失败: '+err);return;}
  huntResetLocal();
  dfoot('狩猎统计已清空(累计/今日/骑士计数全归零)');
  renderStats();
}
async function pollHunt(){
  try{
    const r=await fetch('/hunt?off='+hunt.off+cuq('&'));
    if(!r.ok) return;
    const j=await r.json();
    hunt.off=j.off|0;
    hunt.midnight=huntMid();
    if(j.app){
      hunt.pend+=j.app;
      const nl=String.fromCharCode(10);
      const ix=hunt.pend.lastIndexOf(nl);
      if(ix>=0){
        hunt.pend.slice(0,ix).split(nl).forEach(huntParseLine);
        hunt.pend=hunt.pend.slice(ix+1);
      }
    }
    const hs=document.getElementById('hpSpd'), hl=document.getElementById('hpLast');
    // 出没速度(星光口径): 主数=本轮已累计星光值(每只累加 rsp.increment_star_light_num, 出奇遇归零);
    // 尾注"上次N"=上一轮总共多少星光才出的奇遇. 这组数变小=越来越接近出异色.
    const since=hunt.starSinceKn;
    if(hs) hs.textContent=since!==null&&since!==undefined?since:'—';
    if(hl){
      const iv=hunt.starIntervals;
      hl.textContent=iv.length?('星光/奇遇·上次'+iv[iv.length-1]):'星光/奇遇';
    }
    // 本轮星光 + 只均(本轮抓了几只, 平均每只给多少星光; 反映当前效率倍率高低)
    const h2=document.getElementById('hpSpd2'), ha=document.getElementById('hpAvg');
    if(h2) h2.textContent=since!==null&&since!==undefined?since:'0';
    if(ha){
      const n=hunt._knCaps||0;
      ha.textContent=n>0&&since>0?('只均'+Math.round(since/n)):'只均0';
    }
  }catch(e){}
}

async function postJson(url,body){
  try{
    const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify(body)});
    const j=await r.json().catch(()=>({}));
    // 11-29: 写过配置就让 cfgData 缓存失效, 下次切tab/重渲染才拿到新内容
    if(url.indexOf('/cfg')===0) cfgData=null;
    if(!r.ok) return j.err||('HTTP '+r.status);
    return j.err||null;
  }catch(e){return String(e);}
}
async function postJson2(url,body){ // 返回完整json对象(j.err真值=失败); postJson返回错误串或null
  try{
    const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify(body)});
    const j=await r.json().catch(()=>({}));
    if(url.indexOf('/cfg')===0) cfgData=null;
    if(!j.err && !r.ok) j.err='HTTP '+r.status;
    return j;
  }catch(e){ return {err:String(e)}; }
}

async function loadCfg(force){
  // 11-29性能: 配置内容只在点"保存/重载"后才变, tab 切换没必要每次重拉整包 JSON.
  // 有缓存就直接用(force=true 时强制重拉).
  if(cfgData && !force) return;
  try{
    const r=await fetch('/cfg'+(cfgUid()?('?uid='+encodeURIComponent(cfgUid())):''));
    if(!r.ok) return;
    cfgData=await r.json();
    const _d=$('dbody'); if(_d){ _d._tabSig=null; _d._sigTab=null; } // 新数据=必须重建
    try{ wireUid(); }catch(e){}
  }catch(e){}
}

function sw(id, chk, label){
  return `<label class="sw"><input type="checkbox" id="${id}" ${chk?'checked':''}><i></i><span>${label}</span></label>`;
}
/* ---- mod管理 悬浮面板 (开关=游戏mods目录文件为准, 分类偏好存localStorage) ---- */
let mmData=null, mmTag=localStorage.getItem('mm_tag')||'';
function mfoot(m){$('mfoot').textContent=m||'';}
function toggleMods(force){
  const p=$('mpanel'), mk=$('mmask');
  const open=(force!==undefined)?force:!p.classList.contains('open');
  p.classList.toggle('open',open); mk.classList.toggle('open',open);
  $('btnMods').classList.toggle('on',open);
  if(open){ renderMods(); } else { mfoot(''); }
}
let autoEn=false; /* exe启动已强制落盘en:false, 下面再GET /bag/auto回读真实值 */
function syncAutoRel(){ // dock⚡总开关=唯一入口(游戏内实时开关, Lua每10s读盘, 不涉及pak/重启)
  const b=document.getElementById('btnAutoRel');
  if(b){ b.classList.toggle('on',autoEn); b.classList.toggle('off',!autoEn);
    b.dataset.tip='容量自动放生: '+(autoEn?'已开':'已关'); } // .on流光=CSS统一挂(.db.on::before)
}
async function postAutoEn(v){
  const r=await fetch('/bag/autoen',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify(Object.assign({en:v}, cfgUid()?{uid:cfgUid()}:{}))});
  const j=await r.json();
  if(j.err) throw new Error(j.err);
  autoEn=j.en===true; syncAutoRel();
  return autoEn;
}
$('btnAutoRel').onclick=async()=>{
  try{ const v=await postAutoEn(!autoEn);
    $('btnAutoRel').dataset.tip='容量自动放生: '+(v?'已开':'已关');
  }catch(e){ syncAutoRel(); }
};
(async()=>{ try{ const r=await fetch('/bag/auto'+cuq('?')); const j=await r.json();
    autoEn=j.en===true; }catch(e){} syncAutoRel(); })();
async function renderMods(){
  const d=$('mbody');
  d.innerHTML='加载中...';
  try{
    const r=await fetch('/mods'+cuq('?'));
    mmData=await r.json();
    if(mmData.err){ d.innerHTML='清单读取失败: '+esc(mmData.err); return; }
  }catch(e){ d.innerHTML='请求失败: '+e; return; }
  try{
    const r2=await fetch('/bag/auto'+cuq('?'));
    autoEn=(await r2.json()).en===true;
  }catch(e){ autoEn=false; }
  drawMods();
}
function drawMods(){
  const d=$('mbody');
  drawGamePath();
  drawGameDirs(); // [多客户端] 已绑定目录清单
  const tags=[...new Set(mmData.mods.map(m=>m.tag||'未分类'))];
  if(!tags.includes(mmTag)) mmTag='';
  const chips=`<div style="display:flex;flex-wrap:wrap;gap:2px;margin:2px 0 10px">
    <span class="bchip ${mmTag===''?'ordchip':''}" data-tg="">全部</span>
    ${tags.map(t=>`<span class="bchip ${mmTag===t?'ordchip':''}" data-tg="${esc(t)}">${esc(t)}</span>`).join('')}</div>`;
  const list=mmData.mods.filter(m=>!mmTag||(m.tag||'未分类')===mmTag);
  const rows=list.map(m=>{
    const off=!m.store&&!m.installed;
    return `<div class="card" style="padding:7px 12px;${off?'opacity:.55':''}">
      <div style="display:flex;align-items:center;gap:10px">
        <label class="sw"><input type="checkbox" data-id="${esc(m.id)}" ${m.installed?'checked':''} ${off?'disabled':''}><i></i>
          <span style="font-weight:600">${esc(m.name)}</span></label>
        ${m.keys?`<span class="tag" style="color:#ffd166;border-color:#7a5a20">${esc(m.keys)}</span>`:''}
        <span class="note" style="margin-left:auto">${m.installed?'已装':(off?'exe内缺pak':'未装')}</span>
        <button class="mini mdet" data-id="${esc(m.id)}">详情</button>
      </div>
      <div class="mdetail" data-for="${esc(m.id)}" style="display:none;margin-top:7px;border-top:1px solid #1d2b3d;padding-top:6px;line-height:1.7">
        <div class="note" style="margin:0">${esc(m.desc||'无描述')}</div>
        <div class="note" style="margin:4px 0 0">文件: ${esc((m.files||[]).join('　'))||'—'}</div>
      </div>
    </div>`;}).join('');
  d.innerHTML=chips+rows;
  d.querySelectorAll('.bchip[data-tg]').forEach(c=>c.onclick=()=>{
    mmTag=c.dataset.tg; localStorage.setItem('mm_tag',mmTag); drawMods();});
  d.querySelectorAll('input[data-id]').forEach(sw=>sw.onchange=()=>toggleMod(sw.dataset.id,sw.checked));
  d.querySelectorAll('.mdet').forEach(b=>b.onclick=()=>{
    const det=[...d.querySelectorAll('.mdetail')].find(x=>x.dataset.for===b.dataset.id);
    const show=det.style.display==='none';
    d.querySelectorAll('.mdetail').forEach(x=>x.style.display='none');
    d.querySelectorAll('.mdet').forEach(x=>x.textContent='详情');
    det.style.display=show?'block':'none';
    b.textContent=show?'收起':'详情';
  });
}
async function toggleMod(id,on){
  try{
    const r=await fetch('/mods',{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify(Object.assign({id,on}, cfgUid()?{uid:cfgUid()}:{}))});
    const j=await r.json();
    if(j.err){ mfoot('失败: '+j.err); }
    else{
      const m=mmData.mods.find(x=>x.id===id); if(m) m.installed=on;
      mfoot((on?'已安装: ':'已卸载: ')+j.ok+' — 完全退出游戏再启动才生效');
      if(j.ok&&j.ok.includes('同组互斥')){ await renderMods(); return; }
    }
    drawMods();
  }catch(e){ mfoot('请求失败: '+e); }
}
$('btnMods').onclick=()=>toggleMods();
$('mallmain').onclick=async()=>{
  // [多开v2] 一键启动主要功能 = 安装除"花与矿15倍"以外的全部mod (用户12-31指定)
  const MAIN_EXCLUDE=new Set(['oreflower']);
  const list=mmData.mods.filter(m=>!m.installed&&!MAIN_EXCLUDE.has(m.id)&&m.store);
  if(!list.length){ mfoot('主要功能已全部启动'); return; }
  const b=$('mallmain'); b.disabled=true;
  let bad=0;
  for(let i=0;i<list.length;i++){
    const m=list[i];
    mfoot('启动主要功能 '+(i+1)+'/'+list.length+': '+m.name);
    try{
      const r=await fetch('/mods',{method:'POST',headers:{'Content-Type':'application/json'},
          body:JSON.stringify(Object.assign({id:m.id,on:true}, cfgUid()?{uid:cfgUid()}:{}))});
      const j=await r.json();
      if(j.err){ bad++; continue; }
      m.installed=true;
    }catch(e){ bad++; }
  }
  b.disabled=false;
  drawMods();
  mfoot(bad?('主要功能启动完成, '+bad+'个失败'):'主要功能已启动 '+list.length+'个 (除花与矿15倍)');
  toastAck(bad?('启动主要功能: '+bad+'个失败'):'启动主要功能: 已装'+list.length+'个mod');
};
$('malloff').onclick=async()=>{
  const list=mmData.mods.filter(m=>m.installed);
  if(!list.length){ mfoot('没有已安装的mod'); return; }
  if(!confirm('卸载全部 '+list.length+' 个已装mod? (可重新勾选恢复, 完全退出游戏再启动才生效)')) return;
  const b=$('malloff'); b.disabled=true;
  let bad=0;
  for(let i=0;i<list.length;i++){
    const m=list[i];
    mfoot('全取消中 '+(i+1)+'/'+list.length+': '+m.name);
    try{
      const r=await fetch('/mods',{method:'POST',headers:{'Content-Type':'application/json'},
          body:JSON.stringify(Object.assign({id:m.id,on:false}, cfgUid()?{uid:cfgUid()}:{}))});
      const j=await r.json();
      if(j.err){ bad++; continue; }
      m.installed=false;
    }catch(e){ bad++; }
  }
  b.disabled=false;
  mfoot(bad?('完成, '+bad+' 个失败 (可能游戏正在运行占用文件)'):'已全部取消('+list.length+'个) — 完全退出游戏再启动才生效');
  drawMods();
};
let psList=[];
function renderPset(){
  const el=$('ps_list');
  if(!psList.length){ el.innerHTML='<div style="color:#5a7a99;font-size:12px;padding:10px 2px">还没有档案 — 上面取个名, 存一份当前设置</div>'; return; }
  el.innerHTML=psList.map(p=>{
    const d=p.ts?new Date(p.ts*1000):null;
    const ts=d?((d.getMonth()+1)+'-'+d.getDate()+' '+String(d.getHours()).padStart(2,'0')+':'+String(d.getMinutes()).padStart(2,'0')):'';
    return '<div class="psr" data-n="'+esc(p.name)+'">'
      +'<span class="nm" data-apply="'+esc(p.name)+'" title="点击应用该档案">'+esc(p.name)+'</span>'
      +'<span class="meta">'+p.nmods+'mod·'+p.ncfg+'配置</span>'
      +'<span class="ts">'+ts+'</span>'
      +'<button class="mini" data-apply="'+esc(p.name)+'">应用</button>'
      +'<button class="mini" data-del="'+esc(p.name)+'">删</button></div>';
  }).join('');
}
async function loadPset(){ try{ const r=await fetch('/profiles'); const d=await r.json(); psList=d.profiles||[]; renderPset(); }catch(e){} }
function psFlash(t){ dfoot(t); }
$('psclose').onclick=()=>{ $('psetov').classList.remove('open'); $('btnPreset').classList.remove('on'); };
$('psetov').onclick=e=>{ if(e.target.id==='psetov'){ $('psetov').classList.remove('open'); $('btnPreset').classList.remove('on'); } };
$('ps_save').onclick=async()=>{
  const b=$('ps_save'), nm=$('ps_name').value.trim();
  if(!nm){ b.textContent='先取名字'; setTimeout(()=>b.textContent='保存当前设置',1500); return; }
  b.disabled=true;
  try{
    const r=await postJson2('/profiles',{op:'save',name:nm});
    if(r.err){ b.textContent='失败:'+String(r.err).slice(0,16); }
    else{ b.textContent='已存·'+r.nmods+'mod+'+r.ncfg+'配置'; $('ps_name').value=''; await loadPset(); }
  }catch(e){ b.textContent='网络错误'; }
  setTimeout(()=>{ b.textContent='保存当前设置'; b.disabled=false; },2000);
};
$('ps_list').addEventListener('click',async e=>{
  const ab=e.target.closest('[data-apply]'), db=e.target.closest('[data-del]');
  if(db){ if(!confirm('删除档案「'+db.dataset.del+'」?')) return;
    const dr=await postJson2('/profiles',{op:'del',name:db.dataset.del});
    if(dr.err) psFlash('删除失败:'+String(dr.err).slice(0,14));
    loadPset(); return; }
  if(ab){
    const restore=()=>{ const tt=$('ps_list').querySelector('[data-apply="'+CSS.escape(ab.dataset.apply)+'"].mini'); if(tt) tt.textContent='应用'; };
    const r=await postJson2('/profiles',{op:'apply',name:ab.dataset.apply});
    if(r.err){ ab.textContent='失败'; psFlash('失败:'+String(r.err).slice(0,14)); }
    else if(r.errs&&r.errs.length){ ab.textContent='部分失败'; psFlash('部分失败:'+r.errs[0].slice(0,14)); }
    else{ ab.textContent='已应用'; psFlash('已应用「'+ab.dataset.apply.slice(0,8)+'」·调整'+r.changed+'项+配置'+r.cfg+'份'); if($('mpanel').classList.contains('open')) renderMods(); }
    setTimeout(restore,2000);
  }
});
$('btnPreset').onclick=()=>{ $('psetov').classList.add('open'); $('btnPreset').classList.add('on'); loadPset(); };
$('btnOpenMods').onclick=async()=>{
  try{
    const r=await fetch('/openmods',{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify(cfgUid()?{uid:cfgUid()}:{})});
    const j=await r.json().catch(()=>({}));
    if(j.err){ dfoot('打开失败: '+j.err); }
  }catch(e){ dfoot('打开失败: '+e); }
};
$('mclose').onclick=()=>toggleMods(false);
/* 游戏根路径: [多客户端] 支持绑定多份目录(多开=多份游戏根) — chip点击=添加, 列表可删.
   服务端mod装卸对全部绑定目录生效; installed=全部目录都有才算装上 */
function drawGamePath(){ const el=$('mpath'); if(!el||!mmData) return;
  const gs=mmData.gamedirs||[];
  el.textContent=gs.length>1?('游戏目录 ×'+gs.length):(mmData.gamedir||'未绑定');
  el.title=(gs.length?gs.map((g,i)=>(i+1)+'. '+g).join('\\n'):'点击添加游戏根目录')
    +'\\n点击添加游戏根目录(须包含 Win64\\NRC\\Content\\Paks)';
}
function drawGameDirs(){ // 已绑定目录清单(≥2份时展开, 每份可✕移除)
  const dl=$('mdirlist'); if(!dl) return;
  const gs=(mmData&&mmData.gamedirs)||[];
  if(gs.length<2){ dl.innerHTML=''; dl.style.display='none'; return; }
  dl.style.display='';
  dl.innerHTML=gs.map(g=>`<div>▸ ${esc(g)} <a data-d="${esc(g)}" title="移除此目录" style="color:#ff8a8a;cursor:pointer;margin-left:6px">✕</a></div>`).join('');
  dl.querySelectorAll('a[data-d]').forEach(a=>a.onclick=async()=>{
    try{
      const r=await fetch('/gamedir',{method:'POST',headers:{'Content-Type':'application/json'},
          body:JSON.stringify(Object.assign({op:'del',path:a.dataset.d}, cfgUid()?{uid:cfgUid()}:{}))});
      const j=await r.json();
      if(!j.err){ mmData.gamedirs=j.gamedirs; mmData.bound=j.bound; mmData.gamedir=j.dir;
        drawGamePath(); drawGameDirs(); mfoot('已移除: '+a.dataset.d); }
    }catch(e){ mfoot('请求失败: '+e); }
  });
}
$('mpath').onclick=async()=>{
  // [多开v2] 原生文件夹选择框替代手输prompt; withUid=true=绑到所选账号专属
  const b=$('mpath'); b.disabled=true;
  await bindPickFlow({textContent:x=>mfoot(x)}, (j2)=>{
    mmData.gamedir=j2.dir; mmData.gamedirs=j2.gamedirs; mmData.bound=true;
    drawGamePath(); drawGameDirs();
    mfoot('游戏目录已保存(共'+((j2.gamedirs||[]).length)+'份): '+j2.dir);
  }, true);
  b.disabled=false;
};
/* [强制绑定] 首次进入网页: 未绑定游戏根目录 → 全屏拦截, 绑定成功才放行 */
async function bindCheck(){
  try{
    const r=await fetch('/mods'); mmData=await r.json();
  }catch(e){ return; }
  if(mmData && mmData.bound===false){
    $('bindmask').style.display='flex';
    return;
  }
  drawGamePath();
}
async function bindPickFlow(er, ok, withUid){
  // [多开v2] 原生文件夹选择: /pickdir弹系统框(请求阻塞到用户选择) → /gamedir校验绑定.
  // withUid=true=绑到所选账号专属(rocomods/<uid>/gamedir.txt); false=全局绑定(强制绑定浮层用,
  // 否则全局bound恒空→每次启动都要重绑)
  try{
    const r=await fetch('/pickdir',{method:'POST'});
    const j=await r.json();
    if(!j.path){ er.textContent='未选择文件夹'; return false; }
    const r2=await fetch('/gamedir',{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify(Object.assign({op:'add',path:j.path}, (withUid&&cfgUid())?{uid:cfgUid()}:{}))});
    const j2=await r2.json();
    if(j2.err){ er.textContent=j2.err; return false; }
    if(ok) ok(j2);
    return true;
  }catch(e){ er.textContent='请求失败: '+e; return false; }
}
$('bindpick').onclick=async()=>{
  const er=$('binderr'); const b=$('bindpick');
  er.textContent=''; b.disabled=true;
  const okbind=await bindPickFlow(er, (j2)=>{
    mmData=Object.assign(mmData||{}, {gamedir:j2.dir, gamedirs:j2.gamedirs, bound:true});
    $('bindpicked').textContent='已绑定: '+j2.dir;
    $('bindmask').style.display='none';
    drawGamePath(); drawGameDirs();
    dfoot('游戏根目录已绑定: '+j2.dir);
  });
  b.disabled=false;
};
bindCheck();
$('mmask').onclick=()=>toggleMods(false);
addEventListener('keydown',e=>{if(e.key==='Escape')toggleMods(false);});

function seg(name, opts, cur){
  return `<span class="seg">${opts.map(o=>
    `<label><input type="radio" name="${name}" value="${o[0]}" ${cur===o[0]?'checked':''}><span>${o[1]}</span></label>`).join('')}</span>`;
}
function segv(name){
  const el=document.querySelector('input[name='+name+']:checked');
  return el?el.value:'';
}

async function renderCfg(tab){
  const d=$('dbody');
  if(tab==='bag'){ renderBag(); return; }
  d._h=null; // 作废bag渲染缓存: 否则bag→他tab→bag时h===d._h跳过innerHTML, dbody残留他tab内容
  // 11-29性能: 有缓存时不闪"加载中", 直接同步渲染(切tab瞬间完成, 无网络往返)
  if(!cfgData) d.innerHTML='加载中...';
  await loadCfg();
  if(!cfgData||!cfgData.files[CFG_FILES[tab]]){d.innerHTML='读取配置失败'; return;}
  // 11-29性能: tab内容签名去重 —— 同一tab、同一份配置文本, 重复进入不重建DOM
  const _sig=tab+'\\x00'+(cfgData.files[CFG_FILES[tab]]||'');
  if(d._tabSig===_sig && d._sigTab===tab) return;
  d._tabSig=_sig; d._sigTab=tab;
  if(tab==='aim') renderAim(cfgData.files[CFG_FILES.aim]);
  else if(tab==='chess') renderChess(cfgData.files[CFG_FILES.chess]);
  else if(tab==='flower') renderFlower(cfgData.files[CFG_FILES.flower]);
  else if(tab==='friend') renderFriend(cfgData.files[CFG_FILES.friend]);
  else if(tab==='remote') renderRemoteShop(cfgData.files[CFG_FILES.remote]);
}

/* ---- header: 清理(无确认)/打开目录/自动视角 ---- */
async function doClean(scope, btn){
  try{
    const r=await fetch('/clean',{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify(Object.assign({scope}, cfgUid()?{uid:cfgUid()}:{}))});
    const j=await r.json();
    if(scope==='mod'){  // 服务端已截hunt.jsonl+删petbag快照; 网页侧同步归零(11-25用户指令)
      huntResetLocal();
      bagSel.clear();bagResId=null;bagBox='bag';bpOpen={};autoBoxSel.clear();autoBusy=false;bagData=null;bagByGid={};
      if(curTab==='bag') renderBag();
      else if(curTab==='stats') renderStats();
    }
    const msg='已清'+j.n+'个 '+(j.mb||0)+'MB'+(j.fails&&j.fails.length?' 跳过'+j.fails.length:'');
    dfoot(msg);
    toastAck((scope==='mod'?'清理mod日志: ':'清理游戏全部日志: ')+msg);  // 11-27用户指令: 清理要有页面提示
  }catch(e){ dfoot('清理失败'); toastAck('清理失败'); }
}
$('btnCleanMod').onclick=function(){doClean('mod',this);};
$('btnCleanCrash').onclick=function(){doClean('crash',this);};
$('btnOpenCfg').onclick=()=>fetch('/opendir',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify(cfgUid()?{uid:cfgUid()}:{})});
/* 视角跟随全自动(无按钮): 拖底图释放, 停5s回锁 — 处理器在cv mousedown/mousemove/mouseup */

/* ---- 远程购买 RemoteShop.txt ---- */
function renderRemoteShop(e){
  const k=(e&&e.keys)||{};
  const num1=(k.ball==='100985'&&k.num)?k.num:'1';
  const num2=(k.ball==='100003'&&k.num)?k.num:'1';
  $('dbody').innerHTML=`
<div class="card"><h4>远程购买 <span class="unit">不用走到商店 NPC，直接发商店购买请求</span></h4>
  <div class="frow"><label class="gl">S6 赛季球 · 棉棉球 (100985)</label>
    <span class="ctl"><input type="text" id="c_rsnum1" value="${esc(num1)}"><span class="unit">个 · 单次最多99，超出自动分批</span></span>
    <span class="ctl"><button class="mini" onclick="doRemoteBuy(100985,'c_rsnum1')">购买</button></span></div>
  <div class="frow"><label class="gl">高级咕噜球 (100003)</label>
    <span class="ctl"><input type="text" id="c_rsnum2" value="${esc(num2)}"><span class="unit">个 · 单次最多999，超出自动分批</span></span>
    <span class="ctl"><button class="mini" onclick="doRemoteBuy(100003,'c_rsnum2')">购买</button></span></div>
  <div class="unit">每批之间间隔 0.9 秒；购买结果看游戏提示/日志。</div>
</div>`;
}
async function doRemoteBuy(ball,numid){
  const b=String(ball||'');
  const n=(numid&&$(numid))?$(numid).value.trim():'1';
  if(!b){ dfoot('缺球ID'); return; }
  const err=await postJson('/shopbuy',{ball:b,num:n,uid:cfgUid()});
  dfoot(err?('远程购买失败: '+err):('已发送远程购买('+b+')，约1~2秒后看游戏提示/日志'));
}

/* ---- 瞄准过滤 AimFilter.txt ---- */
function renderAim(e){
  const k=e.keys||{};
  const auto=k.autoon==='1';
  const clean=k.clean_polluted!=='0';   // 缺行=开(默认)
  $('dbody').innerHTML=`
   <div id="f_head"><button class="hbtn" id="f_save">保存</button></div>
   <div class="card"><h4>筛选名字</h4>
     <div class="frow"><label class="gl">从周围精灵选</label>
       <span class="ctl"><input type="text" id="f_search" placeholder="过滤列表…" autocomplete="off"></span></div>
     <div id="f_seen"></div>
   </div>
   <div class="card"><h4>投球</h4>
     <div class="frow"><label class="gl">每球失误率</label>
       <span class="ctl"><input type="text" id="f_miss" value="${esc(k.miss||'')}"><span class="unit">%</span></span></div>
     <div class="frow"><label class="gl">启动自动丢球</label>
       <span class="ctl">${seg('f_auto',[['1','开'],['0','关']],auto?'1':'0')}</span></div>
     <div class="frow"><label class="gl">自动清理污染精灵</label>
       <span class="ctl">${seg('f_clean',[['1','开(缺省)'],['0','关']],clean?'1':'0')}</span></div>
     <div class="frow"><label class="gl">自瞄穿透障碍</label>
       <span class="ctl">${seg('f_pen',[['1','开(缺省)'],['0','关']],k.penetrate==='0'?'0':'1')}</span></div>
     <div class="frow"><label class="gl">命中上限</label>
       <span class="ctl"><input type="text" id="f_hitstop" value="${esc(k.hit_stop||'')}"><span class="unit">球</span></span></div>
     <div class="frow"><label class="gl">自瞄范围</label>
       <span class="ctl"><input type="text" id="f_range" value="${esc(k.range||'')}"><span class="unit">米</span></span></div>
   </div>
   <div class="card"><h4>节奏</h4>
     <div class="frow"><label class="gl">出手蓄力</label>
       <span class="ctl"><input type="text" id="f_charge" value="${esc(k.charge||'')}"><span class="unit">ms</span></span></div>
     <div class="frow"><label class="gl">丢球间隔</label>
       <span class="ctl"><input type="text" id="f_gap" value="${esc(k.gap||'')}"><span class="unit">ms</span></span></div>
     <div class="frow"><label class="gl"></label>
       <span class="ctl"><button class="mini" id="f_preset">填入我的精选配置</button></span></div>
   </div>
`;
  $('f_preset').onclick=()=>{
    $('f_miss').value='10-23'; $('f_charge').value='86-223'; $('f_gap').value='181-321';
    dfoot('已填入精选: 失误率10-23 / 蓄力86-223ms / 间隔181-321ms (自动丢球和筛选未动) — 点保存写入');
  };
  $('f_save').onclick=saveAim;
  $('f_seen').onclick=ev=>{ const b=ev.target.closest('.seenchip'); if(b) toggleAim(b.dataset.root); };
  $('f_search').oninput=renderSeen;
  renderSeen(); aimSelSync(e.rest||'');}
/* 周围精灵→筛选: group by进化链(链头=chip+icon, ×N=数量), 点=选/再点=取消, 多选叠加 */
let aimByName={}, aimChains={}, aimStem={}, aimSel=new Set();
const aimInFlight={}; // 11-27优化: 异步竞态去重. 旧版写入在await后, renderSeen每250ms对
  // 同一批未解析名字各发一次/evo(缓存还没填上)→重复请求风暴+.then回调堆积.
  // 同名并发共享同一Promise, 查询中直接返回它, 不再重复发.
function getAimChain(n){
  if(aimByName[n]) return Promise.resolve(aimByName[n]);
  if(aimInFlight[n]) return aimInFlight[n];
  aimInFlight[n]=(async()=>{
    try{
      const r=await fetch('/evo?name='+encodeURIComponent(n));
      const j=await r.json();
      const ch=(j&&j.chain&&j.chain.length)?j.chain:[n];
      const root=(j&&j.root)||ch[0]||n;
      aimByName[n]={chain:ch,root:root,stem:(j&&j.stem)||''};
      aimChains[root]=ch;
      if(!aimStem[root]) aimStem[root]=(j&&j.stem)||'';
    }catch(e2){ aimByName[n]={chain:[n],root:n,stem:''}; aimChains[n]=[n]; }
    delete aimInFlight[n];
    return aimByName[n];
  })();
  return aimInFlight[n];
}
async function aimSelSync(restStr){
  /* 已保存组并入选中态(不重置: tab切走再回来不丢已点未存的); 一行一组(|分隔), #行跳过 */
  const names=[];
  (restStr||'').split('\\n').map(s=>s.trim()).filter(Boolean).forEach(l=>{
    if(l.startsWith('#')) return;
    l.split('|').forEach(x=>{ x=x.trim(); if(x) names.push(x); });
  });
  await Promise.all(names.map(getAimChain));
  names.forEach(n=>{ const h=aimByName[n]; if(h) aimSel.add(h.root); });
  renderSeen();
}
function toggleAim(root){
  /* 原地翻绿线态不重排DOM: 重排会让chip换位+innerHTML重建吞点击 */
  if(aimSel.has(root)){
    aimSel.delete(root);
    dfoot('已取消「'+root+'」 — 共'+aimSel.size+'组, 点保存写入');
  }else{
    aimSel.add(root);
    const ch=aimChains[root]||[root];
    dfoot('已选「'+root+'」整条进化链('+ch.length+'种) — 共'+aimSel.size+'组, 点保存写入');
  }
  document.querySelectorAll('#f_seen .seenchip').forEach(c=>c.classList.toggle('on',aimSel.has(c.dataset.root)));
}
function renderSeen(){
  const el=$('f_seen'); if(!el) return;
  const m={};
  (pets||[]).forEach(p=>{ const n=(p.name||'').trim(); if(n) m[n]=(m[n]||0)+1; });
  const roots={};
  const gen=(renderSeen._gen=(renderSeen._gen||0)+1); // 代次: 避免过期回调重绘(11-27)
  const pending=[];
  Object.keys(m).forEach(n=>{
    const h=aimByName[n];
    if(h){ const r=roots[h.root]=roots[h.root]||{c:0}; r.c+=m[n]; if(!r.stem) r.stem=h.stem; }
    else pending.push(getAimChain(n));
  });
  // 未解析名字统一在全部完成后触发一次renderSeen(旧版每个名字各注册一个回调=N次重绘)
  if(pending.length) Promise.all(pending)
    .then(()=>{ if($('f_seen') && renderSeen._gen===gen) renderSeen(); });
  aimSel.forEach(r=>{ if(!roots[r]) roots[r]={c:0,stem:aimStem[r]||''};
    else if(!roots[r].stem) roots[r].stem=aimStem[r]||''; });
  const q=(($('f_search')&&$('f_search').value.trim())||'').toLowerCase();
  const ls=Object.keys(roots).map(r=>({r,c:roots[r].c,stem:roots[r].stem||''}))
    .filter(s=>!q||s.r.toLowerCase().includes(q))
    .sort((a,b)=>b.c-a.c||a.r.localeCompare(b.r,'zh'));
  const html=ls.length
    ? ls.map(s=>'<button class="fchip seenchip'+(aimSel.has(s.r)?' on':'')+'" data-root="'+esc(s.r)
        +'" title="进化链: '+esc((aimChains[s.r]||[s.r]).join(' | '))+'">'
        +(s.stem?'<img src="/pet.png?s='+encodeURIComponent(s.stem)+'" onerror="this.hidden=true">':'')
        +esc(s.r)+'</button>').join('')
    : '<span class="note">'+(((pets||[]).length||q)?'无匹配':'周围没精灵(游戏没开或附近没刷宠)')+'</span>';
  if(el._h!==html){ el._h=html; el.innerHTML=html; } /* 内容没变不动DOM: 250ms重铺会吞点击 */
}
async function saveAim(){
  const body={
    miss:$('f_miss').value.trim(),
    autoon:document.querySelector('input[name=f_auto]:checked').value==='1',
    clean_on:document.querySelector('input[name=f_clean]:checked').value==='1',
    penetrate:document.querySelector('input[name=f_pen]:checked').value==='1',
    hit_stop:$('f_hitstop').value.trim(),
    charge:$('f_charge').value.trim(),
    gap:$('f_gap').value.trim(),
    range:$('f_range')?$('f_range').value.trim():'',
    rest:[...aimSel].map(r=>(aimChains[r]||[r]).join('|')).sort().join('\\n')+(aimSel.size?'\\n':'')
  };
  const err=await postJson('/cfg/aim',body);
  dfoot(err?('保存失败: '+err):'已保存 AimFilter — 游戏开着约2秒热生效');
}

/* ---- 下棋 ChessSweep.txt ---- */
const BALLS=[['捕光球',100285,'S1','#8fd694'],['奇趣球',100290,'S2','#6db3f2'],
             ['童话球',100982,'S3','#b28ff2'],['失重球',100983,'S4','#f2b263'],
             ['拼图球',100984,'S5','#f28b82'],['棉棉球',100985,'S6','#f2a2c4']];
const BALL_BY_ID={}; BALLS.forEach(b=>BALL_BY_ID[String(b[1])]=b[0]+'('+b[2]+')');
const NAT=[['大胆','物攻','物防'],['固执','物攻','魔攻'],['调皮','物攻','魔防'],
  ['勇敢','物攻','速度'],['逞强','物攻','生命'],['稳重','物防','物攻'],['天真','物防','魔攻'],
  ['懒散','物防','魔防'],['悠闲','物防','速度'],['坦率','物防','生命'],['聪明','魔攻','物攻'],
  ['专注','魔攻','物防'],['偏执','魔攻','魔防'],['冷静','魔攻','速度'],['理性','魔攻','生命'],
  ['警惕','魔防','物攻'],['温顺','魔防','物防'],['害羞','魔防','魔攻'],['慎重','魔防','速度'],
  ['焦虑','魔防','生命'],['胆小','速度','物攻'],['急躁','速度','物防'],['开朗','速度','魔攻'],
  ['莽撞','速度','魔防'],['热情','速度','生命'],['沉默','生命','物攻'],['忧郁','生命','物防'],
  ['平和','生命','魔攻'],['粗心','生命','魔防'],['踏实','生命','速度']];
function natMatrix(cur,multi){
  /* 6×6性格矩阵(11-25用户指令): 行=+属性(绿) 列=-属性(红), 对角线—, 选中=深色pill
     预留规则弹窗(multi=false): 行头可点 → 直接选中该加成整行(+属性, Lua按子串匹配) */
  const RA=['生命','物攻','魔攻','物防','魔防','速度'];
  const byKey={}; NAT.forEach(n=>{byKey[n[1]+'|'+n[2]]=n[0];});
  const isOn=n=>multi?(!!natSel[n]):(cur===n);
  const rowCur=(!multi&&cur&&cur.charAt(0)==='+')?cur.slice(1):'';
  let h='<table class="natmx"><tr><th></th>'+RA.map(a=>'<th class="cm">-'+a+'</th>').join('')+'</tr>';
  RA.forEach(rp=>{
    const rowOn=rowCur===rp;
    const th=multi?'<th class="cp">+'+rp+'</th>'
      :'<th class="cp clickrow" data-row="'+rp+'" title="点击选择 +'+rp+' 整行">+'+rp+'</th>';
    h+='<tr'+(rowOn?' class="rowon"':'')+'>'+th;
    RA.forEach(cn=>{
      if(rp===cn){h+='<td class="dia">—</td>';return;}
      const n=byKey[rp+'|'+cn]||'?';
      h+='<td><span class="nc'+(isOn(n)||rowOn?' on':'')+'" data-n="'+n+'">'+n+'</span></td>';
    });
    h+='</tr>';
  });
  return h+'</table>';
}
function natLabel(n){ return n?(n.charAt(0)==='+'?n+' 整行':n):'任意性格'; }
const DEF={engage_delay:'0.6',catch_delay:'1.2'};
const ACT_SEG=[['catch','捕捉'],['kill','打死'],['flee','退出战斗']];
const TPCN={p:'普通',w:'污染',y:'异色',q:'奇异'};

let sweepKindsSel=['酸涩','奇妙','美好'];
function renderChess(e){
  const k=e.keys||{};
  sweepKindsSel=(k.sweep_kinds||'酸涩,奇妙,美好').split(',').map(s=>s.trim()).filter(Boolean);
  ballOrder=(k.balls||'').split(',').map(s=>s.trim()).filter(Boolean).map(t=>BALL_BY_ID[t]||t);
  natSel={};
  (k.nature_hit||'').split(',').map(s=>s.trim()).filter(Boolean).forEach(n=>natSel[n]=true);
  reserveRows=(k.reserve||'').split(';').map(g=>g.split(','))
    .filter(p=>p.length>=3&&(p[0].trim()||p[1].trim()||p[2].trim()))
    .map(p=>{
      const spec=(p[3]||'').trim(); /* 新: 体型标记 b=大块头 s=小不点; 旧数值段" >=20/<=25 "兼容迁移 */
      const orw=(p[6]||'').trim().toLowerCase();
      let bd='',wt='',wt2='';
      if(/[a-zA-Z]/.test(spec)){
        const lo=spec.toLowerCase();
        bd=(lo.includes('b')?'b':'')+(lo.includes('s')?'s':'');
      }else{
        spec.split('/').forEach(c=>{
          const n=c.replace(/[^0-9.]/g,'');
          if(!n) return;
          if(c.includes('<')) wt2=n; else wt=n;
        });
      }
      const gen=(p[7]||'').trim().toLowerCase();
      return {name:p[0].trim(),nat:(p[1]||'').trim(),cnt:(p[2]||'').trim(),
        bd:bd,wt:wt,wt2:wt2,
        vc:(p[4]||'').trim(),tp:(p[5]||'').trim(),
        orw:(orw==='or'||orw==='1'),
        gen:gen.startsWith('m')?'m':(/母|雌|女|^f/.test(gen)?'f':'')};
    });
  const gv=(key,d)=>esc(k[key]!==undefined?k[key]:d);
  $('dbody').innerHTML=`
   <div id="f_head"><button class="hbtn" id="c_save">保存</button></div>
   <div class="card"><h4>丢球优先级</h4>
     <div id="ball_order" style="margin:2px 0 6px"></div>
     <div>${BALLS.map(b=>`<span class="bchip ballb" data-n="${b[0]}(${b[2]})"><i style="background:${b[3]}"></i>${b[0]}<em>${b[2]}</em></span>`).join('')}</div>
     <div style="margin-top:6px"><button class="mini" id="ball_undo">撤销末尾</button>
       <button class="mini" id="ball_clear">清空</button></div>
   </div>
   <div class="card"><h4>破壳特殊形态动作</h4>
     <div class="frow"><label class="gl" style="color:#9ad0ff;font-weight:700">普通精灵(含混血)</label>
       <span class="ctl">${seg('c_apt',ACT_SEG,k.act_pt||'catch')}</span></div>
     <div class="frow"><label class="gl" style="color:#4dd0e1;font-weight:700">奇异精灵</label>
       <span class="ctl">${seg('c_aqs',ACT_SEG,k.act_qs||'catch')}</span></div>
     <div class="frow"><label class="gl" style="color:#b48cff;font-weight:700">污染精灵</label>
       <span class="ctl">${seg('c_awr',ACT_SEG,k.act_wr||'catch')}</span></div>
     <div class="frow"><label class="gl" style="background:linear-gradient(90deg,#ff6b6b,#ffb86c,#7bd88f,#6fb3ff,#b48cff);-webkit-background-clip:text;background-clip:text;color:transparent;font-weight:700">异色精灵</label>
       <span class="ctl">${seg('c_ays',ACT_SEG,k.act_ys||'catch')}</span></div>
   </div>
   <div class="card"><h4>清理范围</h4>
     <div class="frow"><label class="gl">要清的云朵</label>
       <span class="cgrp" id="sk_grp">
         <span class="bchip${sweepKindsSel.includes('酸涩')?' skon':''}" data-k="酸涩"><i style="background:#f28b82"></i>酸涩的记忆<em>出污染</em></span>
         <span class="bchip${sweepKindsSel.includes('奇妙')?' skon':''}" data-k="奇妙"><i style="background:#b48cff"></i>奇妙的记忆<em>出奇异</em></span>
         <span class="bchip${sweepKindsSel.includes('美好')?' skon':''}" data-k="美好"><i style="background:#e8ecf2"></i>美好的记忆<em>出异色</em></span>
       </span>
     </div>
   </div>
   <div class="card" id="rsv_card"><h4>预留规则</h4>
     <div class="frow"><label class="gl">总开关</label>
       <span class="ctl">${sw('c_ron',k.reserve_on==='1','启用预留规则')}</span></div>
     <div id="r_act_slot"></div>
     <div id="rlist"></div>
     <div style="margin-top:8px"><button class="mini" id="r_add">+追加规则</button></div>
   </div>
   <div class="card" id="old_nat_card"><h4>指定性格 <span class="unit">旧规则(总开关关时生效) · 行=+属性 列=-属性</span></h4>
     ${natMatrix('',true)}
     <div style="display:flex;align-items:center;gap:8px;margin-top:6px">
       <span id="nat_cnt" class="note" style="margin:0;flex:1"></span>
       <button class="mini" id="nat_clear">清空</button></div>
     <div id="old_act_home"><div class="frow" id="act_row" style="margin-top:8px"><label class="gl" id="act_lbl">命中指定性格后</label>
       <span class="ctl">${seg('c_nact',[['skip','逃跑+清理剩下的'],['stop','暂停人工接管']],k.nature_act)}</span></div></div>
     <div class="frow"><label class="gl">性格正确留的只数</label>
       <span class="ctl"><input type="text" id="c_nskip" value="${gv('nature_skip_n','')}"><span class="unit">只</span></span></div>
   </div>
   <div class="card"><h4>节奏</h4>
     <div class="frow"><label class="gl">进战超时</label>
       <span class="ctl"><input type="text" id="c_engageto" value="${gv('engage_to','')}"><span class="unit">秒</span></span></div>
     <div class="frow"><label class="gl">单场战斗超时</label>
       <span class="ctl"><input type="text" id="c_battleto" value="${gv('battle_to','')}"><span class="unit">秒</span></span></div>
     <div class="frow"><label class="gl">进下一个棋子延迟</label>
       <span class="ctl"><input type="text" id="c_edelay" value="${gv('engage_delay',DEF.engage_delay)}"><span class="unit">秒</span></span></div>
     <div class="frow"><label class="gl">壳破后丢球延迟</label>
       <span class="ctl"><input type="text" id="c_cdelay" value="${gv('catch_delay',DEF.catch_delay)}"><span class="unit">秒</span></span></div>
   </div>
`;
  const syncOrder=()=>{
    $('ball_order').innerHTML=ballOrder.length
      ? ballOrder.map((n,i)=>`<span class="ordchip" data-i="${i}" title="点击移除"><b>${i+1}</b>${esc(n)}<u>×</u></span>`).join('')
      : '<span class="note" style="margin:0">(空 = 面板顺序第一颗)</span>';
    document.querySelectorAll('#ball_order .ordchip').forEach(c=>
      c.onclick=()=>{ballOrder.splice(+c.dataset.i,1); syncOrder();});
  };
  document.querySelectorAll('.ballb').forEach(b=>
    b.onclick=()=>{if(!ballOrder.includes(b.dataset.n)){ballOrder.push(b.dataset.n); syncOrder();}});
  $('ball_undo').onclick=()=>{ballOrder.pop(); syncOrder();};
  $('ball_clear').onclick=()=>{ballOrder=[]; syncOrder();};
  const syncNat=()=>{
    $('nat_cnt').textContent='已选'+Object.keys(natSel).length+'个: '+(Object.keys(natSel).join(',')||'无');
  };
  document.querySelectorAll('#old_nat_card .nc').forEach(c=>
    c.onclick=()=>{c.classList.toggle('on');
      if(c.classList.contains('on'))natSel[c.dataset.n]=true; else delete natSel[c.dataset.n];
      syncNat();});
  $('nat_clear').onclick=()=>{
    document.querySelectorAll('#old_nat_card .nc').forEach(c=>c.classList.remove('on'));
    natSel={}; syncNat();
  };
  let natPopRow=-1;
  const natPopClose=()=>{
    const p=document.getElementById('r_natpop');
    if(p)p.style.display='none';
    natPopRow=-1;
  };
  const natPopOpen=(i,btn)=>{
    natPopRow=i;
    let p=document.getElementById('r_natpop');
    if(!p){
      p=document.createElement('div'); p.id='r_natpop';
      p.style.cssText='position:fixed;z-index:9999;display:none;padding:10px;border-radius:10px;background:rgba(24,30,44,.97);border:1px solid var(--line);box-shadow:0 10px 30px rgba(0,0,0,.45);max-width:420px;max-height:70vh;overflow:auto';
      document.body.appendChild(p);
      p.addEventListener('click',e=>e.stopPropagation());
    }
    const cur=(reserveRows[i]||{}).nat||'';
    p.innerHTML=`<button class="mini${cur?'':' hbtn'}" id="r_natany" style="width:100%;margin-bottom:6px">任意性格</button>`+
      natMatrix(cur,false);
    $('r_natany').onclick=()=>{
      if(natPopRow<0||!reserveRows[natPopRow])return;
      reserveRows[natPopRow].nat='';
      const b=document.querySelector('#rlist .frow[data-i="'+natPopRow+'"] .r_natbtn');
      if(b)b.textContent='任意性格';
      natPopClose();
    };
    p.querySelectorAll('.nc').forEach(c=>c.onclick=()=>{
      if(natPopRow<0||!reserveRows[natPopRow])return;
      reserveRows[natPopRow].nat=c.dataset.n;
      const b=document.querySelector('#rlist .frow[data-i="'+natPopRow+'"] .r_natbtn');
      if(b)b.textContent=natLabel(c.dataset.n);
      natPopClose();
    });
    p.querySelectorAll('th.cp.clickrow').forEach(th=>th.onclick=e=>{
      e.stopPropagation();
      if(natPopRow<0||!reserveRows[natPopRow])return;
      const row=th.dataset.row;
      reserveRows[natPopRow].nat='+'+row;
      const b=document.querySelector('#rlist .frow[data-i="'+natPopRow+'"] .r_natbtn');
      if(b)b.textContent=natLabel('+'+row);
      natPopClose();
    });
    p.style.display='grid';
    const r=btn.getBoundingClientRect();
    p.style.left=Math.max(8,Math.min(r.left,window.innerWidth-p.offsetWidth-8))+'px';
    p.style.top=Math.min(r.bottom+6,window.innerHeight-p.offsetHeight-8)+'px';
  };
  if(window.__natPopClose)document.removeEventListener('click',window.__natPopClose);
  window.__natPopClose=natPopClose;
  document.addEventListener('click',natPopClose);
  const wcache={}; /* 名字→/petw查到的体重范围提示(按名字缓存, 渲染时回填) */
  const wb=v=>'<b style="color:#7bd88f">'+v+'</b>'; /* 数字加粗标绿(用户钦定) */
  const fetchHint=(i,nm)=>{
    const set=t=>{const el=document.querySelector('#rlist .rwrap[data-i="'+i+'"] .rhint');
      if(el)el.innerHTML=t;};
    if(!nm){set(''); return;}
    const cur=document.querySelector('#rlist .rwrap[data-i="'+i+'"] .r_name');
    if(cur&&cur.value.trim()!==nm) return;
    if(wcache[nm]!==undefined){set(wcache[nm]); return;}
    fetch('/petw?name='+encodeURIComponent(nm)).then(r=>r.json()).then(d=>{
      /* 分段定宽inline-block+数字恒3位小数 → 多条规则行间三段竖向对齐 */
      const seg=(w,inner)=>'<span style="display:inline-block;width:'+w+'px;white-space:nowrap">'+inner+'</span>';
      wcache[nm]=d.ok?(seg(176,'体重范围 '+wb(d.wlo.toFixed(3))+'~'+wb(d.whi.toFixed(3))+' kg')
          +seg(88,'大块头≥'+wb(d.wg.toFixed(3)))
          +seg(106,'小不点≤'+wb(d.wl.toFixed(3))+' kg')):'查无此名';
      set(wcache[nm]);
    }).catch(()=>{});
  };
  const syncReserve=()=>{
    natPopClose();
    $('rlist').innerHTML=reserveRows.map((r,i)=>{
      const vc=r.vc||'', tp=r.tp||'', bd=r.bd||'';
      return `
     <div class="rwrap" data-i="${i}">
       <div class="rhint"></div>
       <div class="frow" data-i="${i}" style="display:grid;grid-template-columns:minmax(0,1fr) 86px 28px;gap:5px;align-items:center">
         <input type="text" class="r_name" value="${esc(r.name)}" placeholder="任意名" style="width:100%;min-width:0;box-sizing:border-box;height:28px">
         <button class="mini r_natbtn" style="width:100%;box-sizing:border-box;height:28px;padding:2px 4px;background:#262b36;color:#fff;border-color:var(--line);font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(natLabel(r.nat))}</button>
         <button class="mini r_del" title="删除此条" style="width:100%;box-sizing:border-box;height:28px;padding:2px 0;color:#ff9d9d">✕</button>
       </div>
       <div style="display:flex;gap:6px;align-items:center;margin-top:5px;flex-wrap:wrap">
         <span class="cgrp" title="组内多选=或；中间按钮切换 和/或">
           <span class="seglab">声音</span>
           <span class="vchip${vc.includes('h')?' on':''}" data-v="h">婉转声</span>
           <span class="vchip${vc.includes('l')?' on':''}" data-v="l">粗嗓门</span>
           <span class="vchip r_orsw${r.orw?' on':''}" style="font-weight:700" title="和 = 声音与体型同时满足；或 = 声音或体型满足其一即可">${r.orw?'或':'和'}</span>
           <span class="seglab">体型</span>
           <span class="vchip${bd.includes('b')?' on':''}" data-b="b">大块头</span>
           <span class="vchip${bd.includes('s')?' on':''}" data-b="s">小不点</span>
         </span>
         <span class="cand">AND</span>
         <span class="cgrp">
           <span class="seglab">血脉</span>
           ${Object.keys(TPCN).map(t=>`<span class="vchip${tp.includes(t)?' on':''}" data-t="${t}">${TPCN[t]}</span>`).join('')}
           <span class="seglab">性别</span>
           <span class="vchip${r.gen==='m'?' on':''}" data-g="m">公</span>
           <span class="vchip${r.gen==='f'?' on':''}" data-g="f">母</span>
         </span>
       </div>${(r.wt||r.wt2)?`
       <div class="note" style="margin:4px 0 0;font-size:11px">旧体重条件${r.wt?' ≥'+esc(r.wt):''}${r.wt2?' ≤'+esc(r.wt2):''}（保留；点选体型后会替换）</div>`:''}
     </div>`;
    }).join('');
    document.querySelectorAll('#rlist .r_natbtn').forEach(b=>b.onclick=e=>{
      e.stopPropagation();
      const i=+b.closest('.frow').dataset.i;
      if(natPopRow===i){natPopClose();return;}
      natPopOpen(i,b);});
    document.querySelectorAll('#rlist .r_del').forEach(b=>b.onclick=()=>{
      harvestReserve();
      const i=+b.closest('.rwrap').dataset.i;
      reserveRows.splice(i,1); syncReserve();});
    document.querySelectorAll('#rlist .r_name').forEach(inp=>inp.addEventListener('change',()=>{
      fetchHint(+inp.closest('.rwrap').dataset.i, inp.value.trim());
    }));
    document.querySelectorAll('.vchip:not(.r_orsw)').forEach(c=>c.onclick=()=>{
      if(c.dataset.g){
        const w2=c.closest('.rwrap');
        w2.querySelectorAll('.vchip[data-g]').forEach(x=>x.classList.remove('on'));
        if(!c.classList.contains('on'))c.classList.add('on');
      } else c.classList.toggle('on');
    });
    document.querySelectorAll('#rlist .r_orsw').forEach(c=>c.onclick=()=>{
      c.classList.toggle('on'); c.textContent=c.classList.contains('on')?'或':'和';
    });
    document.querySelectorAll('#rlist .rwrap').forEach(w=>{
      const inp=w.querySelector('.r_name');
      if(inp&&inp.value.trim()) fetchHint(+w.dataset.i, inp.value.trim());
    });
  };
  $('r_add').onclick=()=>{harvestReserve(); reserveRows.push({name:'',nat:'',cnt:'1',bd:'',wt:'',wt2:'',vc:'',tp:'phy',orw:false,gen:''}); syncReserve();};
  const syncReserveUI=()=>{
    const on=$('c_ron').checked;
    $('old_nat_card').style.display=on?'none':'';
    const kids=$('rsv_card').children;
    for(let i=2;i<kids.length;i++) kids[i].style.display=on?'':'none'; // 0=h4 1=总开关行
    (on?$('r_act_slot'):$('old_act_home')).appendChild($('act_row'));
    $('act_lbl').textContent=on?'命中规则后':'命中指定性格后';
  };
  $('c_ron').onchange=syncReserveUI;
  /* 旧体重数值规则(>=大块头线/<=小不点线)按/petw阈值自动迁移成体型标记 */
  const migrateLegacy=()=>{
    const near=(a,b)=>a!==''&&Math.abs(parseFloat(a)-b)<=0.002;
    reserveRows.forEach(r=>{
      if(!r.wt&&!r.wt2) return;
      const nm=(r.name||'').trim();
      if(!nm) return;
      fetch('/petw?name='+encodeURIComponent(nm)).then(x=>x.json()).then(d=>{
        if(!d.ok) return;
        let big=false, small=false, ok=true;
        if(r.wt){ if(near(r.wt,d.wg)) big=true; else if(near(r.wt,d.wl)) small=true; else ok=false; }
        if(r.wt2){ if(near(r.wt2,d.wl)) small=true; else if(near(r.wt2,d.wg)) big=true; else ok=false; }
        if(!ok||(!big&&!small)) return;
        harvestReserve();
        r.bd=(big?'b':'')+(small?'s':'');
        r.wt=''; r.wt2='';
        syncReserve();
      }).catch(()=>{});
    });
  };
  syncOrder(); syncNat(); syncReserve(); syncReserveUI(); migrateLegacy();
  document.querySelectorAll('#sk_grp .bchip').forEach(b=>b.onclick=()=>{
    const kk=b.dataset.k;
    const ix=sweepKindsSel.indexOf(kk);
    if(ix>=0){sweepKindsSel.splice(ix,1); b.classList.remove('skon');}
    else{sweepKindsSel.push(kk); b.classList.add('skon');}
  });
  $('c_save').onclick=saveChess;}
/* 顶层(12-04修): 收rlist行编辑态回reserveRows — renderChess局部绑定与saveChess都要用,
   原renderChess局部const导致saveChess引用炸(ReferenceError: harvestReserve is not defined) */
function harvestReserve(){
  document.querySelectorAll('#rlist .rwrap').forEach(w=>{
    const i=+w.dataset.i;
    if(reserveRows[i]){
      const row=w.querySelector('.frow');
      reserveRows[i].name=row.querySelector('.r_name').value.trim();
      reserveRows[i].cnt='1';
      if(w.querySelector('.vchip[data-b]')){
        const bd=[...w.querySelectorAll('.vchip[data-b].on')].map(c=>c.dataset.b).join('');
        if(bd||(!reserveRows[i].wt&&!reserveRows[i].wt2)){
          reserveRows[i].bd=bd; reserveRows[i].wt=''; reserveRows[i].wt2='';
        }
      }
      reserveRows[i].vc=[...w.querySelectorAll('.vchip[data-v].on')].map(c=>c.dataset.v).join('');
      reserveRows[i].tp=[...w.querySelectorAll('.vchip[data-t].on')].map(c=>c.dataset.t).join('');
      const osw=w.querySelector('.r_orsw');
      reserveRows[i].orw=!!(osw&&osw.classList.contains('on'));
      const gsel=w.querySelector('.vchip[data-g].on');
      reserveRows[i].gen=gsel?gsel.dataset.g:'';
    }
  });
}
function numOk(s,what,float){
  if(!s) return null;
  const ok=float?/^-?\\d+(\\.\\d+)?$/.test(s):/^\\d+$/.test(s);
  return ok?null:(what+' 要'+(float?'数字':'整数')+', 现在是: '+s);
}
async function saveChess(){
  if(!cfgData){ try{ const r=await fetch('/cfg'); if(r.ok) cfgData=await r.json(); }catch(e){} }
  if(!cfgData||!cfgData.files||!cfgData.files[CFG_FILES.chess]){ dfoot('配置数据未加载, 请关掉重开清理奇遇设置面板再保存'); return; }
  const errs=['c_nskip','c_engageto','c_battleto'].map(id=>numOk($(id).value.trim(),id,false))
    .concat(['c_edelay','c_cdelay'].map(id=>numOk($(id).value.trim(),id,true)))
    .filter(Boolean);
  const rules=[];
  harvestReserve();
  reserveRows.forEach((r,ix)=>{
    const name=r.name||'', nat=r.nat||'';
    const bd=r.bd||'', wt=r.wt||'', wt2=r.wt2||'', vc=r.vc||'', tp=r.tp||'', gen=r.gen||'';
    if(!name&&!nat&&!bd&&!wt&&!wt2&&!vc&&!tp&&!gen) return;
    const wte=numOk(wt,'规则#'+(ix+1)+' 体重≥',true)||numOk(wt2,'规则#'+(ix+1)+' 体重≤',true);
    if(wte){errs.push(wte); return;}
    if(wt&&wt2&&parseFloat(wt)>parseFloat(wt2)){
      errs.push('规则#'+(ix+1)+' 体重≥'+wt+' 大于 体重≤'+wt2+'（区间写反，永远不命中；要大块头+小不点请选体型胶囊）');
      return;
    }
    const cl=[]; if(wt)cl.push('>='+wt); if(wt2)cl.push('<='+wt2);
    const spec=bd||cl.join('/');
    /* 第3段固定1(旧格式占位); 第7段or/and, 第8段性别(m/f) — 固定8段防错位, 尾空段无害 */
    rules.push([name,nat,'1',spec,vc,tp,r.orw?'or':'and',gen].join(','));
  });
  if(errs.length){dfoot(errs.join('; ')); return;}
  const p=cfgData.files[CFG_FILES.chess].present||{};
  const balls=ballOrder.map(n=>{
    const m=n.match(/^(.*)\\((S\\d)\\)$/);
    if(m){const b=BALLS.find(x=>x[0]===m[1]&&x[2]===m[2]); if(b) return String(b[1]);}
    return n;
  }).join(',');
  const natureHit=Object.keys(natSel).join(',');
  const raw={
    balls:balls, nature_hit:natureHit,
    nature_act:segv('c_nact'), nature_skip_n:$('c_nskip').value.trim(),
    reserve_on:$('c_ron').checked?'1':'0',
    reserve:rules.join(';'),
    act_qs:segv('c_aqs'), act_wr:segv('c_awr'), act_ys:segv('c_ays'),
    act_pt:segv('c_apt'),
    sweep_kinds:sweepKindsSel.join(','),
    engage_to:$('c_engageto').value.trim(), battle_to:$('c_battleto').value.trim(),
    engage_delay:$('c_edelay').value.trim(),
    catch_delay:$('c_cdelay').value.trim()
  };
  const defOf={balls:'',nature_hit:'',
    nature_act:'skip',nature_skip_n:'',reserve_on:'0',reserve:'',
    act_qs:'catch',act_wr:'catch',act_ys:'catch',act_pt:'catch',
    sweep_kinds:'酸涩,奇妙,美好',
    engage_to:'',battle_to:'',
    engage_delay:DEF.engage_delay,catch_delay:DEF.catch_delay};
  const set={};
  for(const kk in raw){ if(p[kk]||raw[kk]!==defOf[kk]) set[kk]=raw[kk]; }
  const err=await postJson('/cfg',{uid:cfgUid(),file:CFG_FILES.chess,set});
  dfoot(err?('保存失败: '+err):'已保存 ChessSweep — 游戏开着约2秒热生效');
}

/* ---- 种花 FlowerSweep.txt ---- */
const PACE_SEG=[['fast','快'],['normal','标准'],['slow','慢']];
function renderFlower(e){
  const k=e.keys||{};
  const gv=(key,d)=>esc(k[key]!==undefined?k[key]:d);
  $('dbody').innerHTML=`
   <div id="f_head"><button class="hbtn" id="w_save">保存</button></div>
   <div class="card"><h4>捕捉</h4>
     <div class="frow"><label class="gl">异色逃出</label>
       <span class="ctl">${sw('w_shiny',k.escape_shiny==='1','炫彩/琉璃逃出+暂停(按-继续)')}</span></div>
     <div class="frow"><label class="gl">捕捉数上限</label>
       <span class="ctl"><input type="text" id="w_max" value="${gv('max_catch','')}"><span class="unit">只</span></span>
       <span class="note">0=不限 · 靠体力耗尽自动停</span></div>
     <div class="frow"><label class="gl">动作节奏</label>
       <span class="ctl">${seg('w_pace',PACE_SEG,k.pace)}</span></div>
   </div>
`;
  $('w_save').onclick=async ()=>{
    const max=$('w_max').value.trim();
    const e2=numOk(max,'max_catch',false);
    if(e2){dfoot(e2); return;}
    const p=cfgData.files[CFG_FILES.flower].present||{};
    const raw={escape_shiny:$('w_shiny').checked?'1':'0', max_catch:max, pace:segv('w_pace')};
    const defOf={escape_shiny:'0',max_catch:'',pace:'fast'};
    const set={};
    for(const kk in raw){ if(p[kk]||raw[kk]!==defOf[kk]) set[kk]=raw[kk]; }
    const err=await postJson('/cfg',{uid:cfgUid(),file:CFG_FILES.flower,set});
    dfoot(err?('保存失败: '+err):'已保存 FlowerSweep — 游戏开着约2秒热生效');
  };}

/* ---- 交友 FriendAFK.txt ---- */
function renderFriend(e){
  const k=e.keys||{};
  const gv=(key,d)=>esc(k[key]!==undefined?k[key]:d);
  $('dbody').innerHTML=`
   <div id="f_head"><button class="hbtn" id="d_save">保存</button></div>
   <div class="card" id="fafkBox"><h4>实时状态</h4>加载中...</div>
   <div class="card"><h4>战斗</h4>
     <div class="frow"><label class="gl">动作节奏</label>
       <span class="ctl">${seg('d_pace',PACE_SEG,k.pace)}</span></div>
     <div class="frow"><label class="gl">破壳战</label>
       <span class="ctl">${seg('d_sj',[['0','战斗'],['1','聚能']],k.shell_juneng==='1'?'1':'0')}</span></div>
     <div class="frow"><label class="gl">逃跑操作超时</label>
       <span class="ctl"><input type="text" id="d_esc" value="${gv('escape_to','')}"><span class="unit">秒</span></span></div>
   </div>
   <div class="card"><h4>组队跟随</h4>
     <div class="frow"><label class="gl">队友在场</label>
       <span class="ctl">${sw('d_ff',k.follow_fight==='1','跟着打(每轮按伤害最高技能)')}</span></div>
     <div class="frow"><label class="gl">队友逃跑</label>
       <span class="ctl">${sw('d_fe',k.follow_flee==='1','我也马上逃')}</span></div>
     <div class="frow"><label class="gl">求带带取消延迟</label>
       <span class="ctl"><input type="text" id="d_cancel" value="${gv('cancel_delay','')}"><span class="unit">秒</span></span></div>
   </div>
`;
  $('d_save').onclick=async ()=>{
    const cd=$('d_cancel').value.trim(), et=$('d_esc').value.trim();
    const e2=numOk(cd,'cancel_delay',true)||numOk(et,'escape_to',false);
    if(e2){dfoot(e2); return;}
    const p=cfgData.files[CFG_FILES.friend].present||{};
    const raw={pace:segv('d_pace'), cancel_delay:cd,
      follow_fight:$('d_ff').checked?'1':'0', follow_flee:$('d_fe').checked?'1':'0',
      shell_juneng:segv('d_sj'), escape_to:et};
    const defOf={pace:'fast',cancel_delay:'',follow_fight:'0',follow_flee:'0',
      shell_juneng:'0',escape_to:''};
    const set={};
    for(const kk in raw){ if(p[kk]||raw[kk]!==defOf[kk]) set[kk]=raw[kk]; }
    const err=await postJson('/cfg',{uid:cfgUid(),file:CFG_FILES.friend,set});
    dfoot(err?('保存失败: '+err):'已保存 FriendAFK — 游戏开着约2秒热生效');
  };}

/* OreScale矿花缩放tab已撤(11-27用户改回文件形式: 15倍pak留mod管理列表自己开关) */

/* ---- 精灵背包 PetBag (bag tab; 数据=游戏mod每10s快照 pets_full.json, 放生=release_cmd.json 单消费) ---- */
let bagData=null, bagBox='bag', bagSel=new Set(), bagResId=null, bagTimer=null, bagByGid={};
/* 眠枭庇护所(build_owls.py 静态点位 + OwlTeleport.lua 现状/传送) */
let owlData=null;
let bpGids=new Set(); /* PVP预设编队宠(tt≠1的team; BIG_WORLD编队不拦放生, 官方GetIsInPvpOrPveTeamByGid排除tt=1) */
let bpOpen={}; /* 队伍1/2/3展开态(按team下标, 11-25用户指令: 战斗预设拆三pill) */
let autoBoxSel=new Set(), autoRules=null, autoBusy=false, autoVprot=true, autoVprotDD=true; /* ⚡弹窗: 已选盒子/容量规则(auto_rules.json)/打包放生中 */
const FBC={'异色':'fb1','炫彩':'fb2','奇异':'fb3','污染':'fb4','混乱':'fb5','琉璃':'fb6'};
/* 伴侣标=游戏收藏槽(Enum.PetPartnerMarkType, 11-25用户定界: 显示收藏种类而非"伴侣") */
const MARKCN={1:'果实',2:'出游',3:'骑乘',4:'家园',5:'生命',6:'物攻',7:'魔攻',8:'物防',9:'状态',
  10:'三角',11:'六边',12:'菱形',13:'方形',14:'魔防',15:'速度'};
const markCN=m=>{const c=MARKCN[+m];return c?('收藏·'+c):'';};
function natParts(s){
  /* 旧快照nat=「开朗+速度-魔攻」一整串(游戏未重启) → 拆成性格/加/减 */
  const t=String(s||''); const i=t.indexOf('+'); const j=t.indexOf('-');
  if(i>0&&j>i) return {nat:t.slice(0,i), pn:t.slice(i+1,j), nn:t.slice(j+1)};
  return {nat:t, pn:'', nn:''};
}
function natHtml(p){
  /* 性格: 气泡只包性格名, 后跟 绿+加属性 红-减属性(新快照用npct, 旧快照拆nat串) */
  const np=(p.npct&&p.npct.pn)?{nat:p.nat,pn:p.npct.pn,nn:p.npct.nn}:natParts(p.nat);
  if(!np.nat) return '';
  return '<i class="fb fbnat">'+esc(np.nat)+'</i>'+
    (np.pn?(' <span style="color:#7bd88f">+'+esc(np.pn)+'</span> <span style="color:#ff8f8f">-'+esc(np.nn)+'</span>'):'');
}
function bagElig(p){
  /* 盒宠也放(11-25用户指令; 官方PetWarehouse放生同链) — 异色/炫彩/收藏(mark≠0)硬拦, 不可冒犯原则 */
  const fm=Array.isArray(p.forms)?p.forms:[];
  return +p.cf===1 && !(+p.mark) && !fm.some(f=>f==='异色'||f==='炫彩');
}
async function bagFetch(){
  // 11-27优化: 背包快照66KB/224只宠, 没开背包tab且没在放生时全量拉+富化=纯浪费.
  // 打开背包tab时openDrawer主动拉一次; 放生中(autoBusy)强制轮询以收放生回执.
  if(curTab!=='bag' && !autoBusy) return;
  try{
    const r=await fetch('/bag'+cuq('?')); if(!r.ok) return;
    const j=await r.json();
    const snap=j.snap||null;
    bagData=snap?{pets:Array.isArray(snap.pets)?snap.pets:[], boxes:Array.isArray(snap.boxes)?snap.boxes:[],
        teams:Array.isArray(snap.teams)?snap.teams:[], n:snap.n||0,
        stale:(+j.mt||0)*1000<Date.now()-30000}:null;
    bagByGid={}; bagData&&bagData.pets.forEach(p=>{ bagByGid[String(p.gid)]=p; });
    bpGids=new Set();
    bagData&&bagData.teams.forEach(t=>{
      if(+t.tt===1||+t.tt===0) return;
      (Array.isArray(t.teams)?t.teams:[]).forEach(x=>
        (Array.isArray(x.gids)?x.gids:[]).forEach(g=>{ if(+g) bpGids.add(String(g)); }));
    });
    const res=j.res;
    if(res&&res.id&&res.id!==bagResId){
      bagResId=res.id;
      const n=Array.isArray(res.sent)?res.sent.length:0, sk=Array.isArray(res.skip)?res.skip.length:0;
      if(res.expired) dfoot('放生指令已过期(>60s), 未执行任何放生');
      else if(+res.ok===1&&n>0) dfoot('放生完成: 提交'+n+'只'+(sk?(' · 跳过'+sk):''));
      else dfoot('放生结果: 提交0只'+(sk?(' · 跳过'+sk):'')+' (详见release_log.txt)');
      bagSel.clear();
    }
    if(curTab==='bag') renderBag();
  }catch(e){}
}
/* ============ 眠枭庇护所(我的果实 + 传送悬浮窗) ============ */
let owlLive=null, owlTpAt=0, owlTpBusy=false, owlTpSaid=false;
function loadOwl(){
  fetch('/owls.json').then(r=>r.json()).then(j=>{ owlData=j; renderOwlFloat();
    if(curTab==='owl') renderOwl(); }).catch(()=>{});
  owlLiveFetch();
}
async function owlLiveFetch(){
  try{ const r=await fetch('/owl/live'+cuq('?')); if(r.ok) owlLive=await r.json(); }catch(e){}
  renderOwlFloat();
  if(curTab==='owl') renderOwl();
}
function owlLiveOf(cid){
  if(!owlLive||!Array.isArray(owlLive.list)) return null;
  return owlLive.list.find(x=>+x.cid===+cid)||null;
}
/* 图标只用进化链最底层(build_owls.py 已把果实池折算到根), 不标名字 */
function owlIcon(pid,sz){
  return '<img class="owic"'+(sz?' style="width:'+sz+'px;height:'+sz+'px"':'')
    +' src="/pet.png?i='+pid+'" onerror="this.remove()">';
}
function owlFruit(fid){ return ((owlData&&owlData.fruits)||{})[String(fid)]||{n:'',p:[]}; }
function owlPetsOfFid(fid){ return owlFruit(fid).p||[]; }
function owlNameOfFid(fid){ return owlFruit(fid).n||''; }
function owlStale(){ return !owlLive || +owlLive.stale===1; }
/* 某庇护所当前种了什么(需游戏开着: uin_owl_sanctuary_info) → [{fid,act,pids}] ; null=未知 */
function owlPlanted(s){
  const lv=owlLiveOf(s.id);
  if(!lv||!Array.isArray(lv.fruits)) return null;
  const out=[];
  for(const f of lv.fruits){
    if(!+f.fid) continue;
    out.push({fid:+f.fid, act:+f.act||0, pids:owlPetsOfFid(f.fid)});
  }
  return out;
}
function owlIconsOf(pl){
  const seen=new Set(); let h='';
  for(const f of pl) for(const p of f.pids) if(!seen.has(p)){ seen.add(p); h+=owlIcon(p); }
  return h;
}
/* 访客果实(12-01采集, 12-06重做显示): live.json list[].vis=[{uin,fruits}] — 别人在此庇护所种的.
   每果带名字(owlNameOfFid, 未知fid显示果实#id不丢行), 名字从people近邻表解析,
   解析不到显示 u+uin. → [{uin,nm,pids,fnames[]}] */
function owlVisitorsOf(s){
  const lv=owlLiveOf(s.id);
  if(!lv||!Array.isArray(lv.vis)) return [];
  const out=[];
  for(const v of lv.vis){
    if(!v||!Array.isArray(v.fruits)||!v.fruits.length) continue;
    const fs={};
    for(const f of v.fruits){ const k=+f.fid||0; if(k) fs[k]=(fs[k]||0)+1; }
    const keys=Object.keys(fs);
    if(!keys.length) continue;
    const pids=[...new Set(keys.flatMap(fid=>owlPetsOfFid(fid)))];
    const nm=(people.find(r=>String(r.uid)===String(v.uin))||{}).name||('u'+v.uin);
    out.push({uin:v.uin, nm:nm, pids:pids,
      fnames:keys.map(fid=>(owlNameOfFid(fid)||('果实#'+fid))+(fs[fid]>1?'×'+fs[fid]:''))});
  }
  return out;
}
/* 未解锁 = 服务器下发的 detect_info.is_detected 为 false(BigMapModuleData: unlock=is_detected and 1 or 0)
   游戏没开/无快照时不做判定, 免得整面板变灰 */
function owlLocked(s){
  if(owlStale()) return false;
  const lv=owlLiveOf(s.id);
  return !!(lv && +lv.detect===0);
}
/* ---- 面板: dock正中间上方按钮开合, 自下而上丝滑展开; 双击某行=官方世界地图传送 ---- */
function owlToggle(force){
  const p=$('owlpanel'), b=$('owlFab');
  const on=(typeof force==='boolean')?force:!p.classList.contains('open');
  p.classList.toggle('open',on); b.classList.toggle('on',on); uiAnim(340);
  try{ localStorage.setItem('owlOpen', on?'1':'0'); }catch(e){}
  if(on){ renderOwlFloat(); owlLiveFetch(); }
}
function renderOwlFloat(){
  const p=$('owlpanel'); if(!p||!owlData) return;
  const stale=owlStale();
  const items=(owlData.spots||[]).filter(s=>s.entry).map(s=>({s:s,lk:owlLocked(s),pl:owlPlanted(s),vs:owlVisitorsOf(s)}));
  // 排序(11-29用户: "不是空的优先置顶"; 12-01晚追加: 我没放但队友放了也得置顶):
  //   ① 我有果(pl 非空) → ② 仅队友果(vs 非空) → ③ 已解锁 → ④ 省→序号→名
  const hasF=x=>Array.isArray(x.pl)&&x.pl.length?0:(Array.isArray(x.vs)&&x.vs.length?1:2);
  items.sort((A,B)=>hasF(A)-hasF(B)
    ||(A.lk?1:0)-(B.lk?1:0)
    ||String(A.s.a1||'').localeCompare(String(B.s.a1||''),'zh')
    ||(+A.s.order-+B.s.order)
    ||String(A.s.a2||'').localeCompare(String(B.s.a2||''),'zh')
    ||(+A.s.id-+B.s.id));
  $('owlmeta').textContent=items.length+' 个庇护所';
  const nf=items.filter(x=>hasF(x)<2).length;
  if(nf) $('owlmeta').textContent=items.length+' 个庇护所 · '+nf+' 有果实';
  const nl=items.filter(x=>x.lk).length;
  const lkEl=$('owllock');
  if(lkEl){
    lkEl.style.display=nl?'':'none';
    lkEl.innerHTML=nl?('<svg viewBox="0 0 24 24"><rect x="4" y="10" width="16" height="11" rx="2.5"/>'
      +'<path d="M8 10V7a4 4 0 0 1 8 0v3"/></svg>未解锁 '+nl):'';
  }
  const via=$('owlvia');
  if(via) via.innerHTML=stale?'<span style="color:#ffb36b">游戏未连接</span>'
    :'<span style="color:var(--ok)">游戏在线</span>';
  const dups={};                       // 重名庇护所(同省同名同大/小)加序号, 否则分不清点哪个
  for(const x of items){ const k=x.s.a2||x.s.a1||('#'+x.s.id); dups[k]=(dups[k]||0)+1; }
  const seen={};
  let html='';
  for(const x of items){
    const s=x.s;
    let icons='';
    if(x.pl===null){ icons=stale?'':'<span class="opempty">?</span>'; }
    else if(!x.pl.length){ icons='<span class="opempty">空</span>'; }
    else icons=owlIconsOf(x.pl);
    let nm=s.a2||s.a1||('#'+s.id);
    if(dups[nm]>1){
      seen[nm]=(seen[nm]||0)+1;
      nm+=('①②③④⑤⑥⑦⑧⑨'[seen[nm]-1]||('·'+seen[nm]));
    }
    const tip=(s.a1?s.a1+' · ':'')+(s.a2||'')+(x.lk?' — 未解锁, 不能传送':' — 双击传送');
    html+='<div class="obl'+(x.lk?' lk':'')+'" data-cid="'+s.id+'" data-e="'+s.entry
      +'" data-n="'+esc(nm)+'"'+(x.lk?' data-lk="1"':'')+' title="'+esc(tip)+'">'
      +'<div class="obtop"><b>'+esc(nm)+'</b>'
      +'<span class="otag '+(+s.typ===2?'big':'sml')+'">'+(+s.typ===2?'大型':'小型')+'</span>'
      +(x.lk?'<span class="otag lk">未解锁</span>':'')
      +'</div>'
      +'<div class="opets">'+icons+'</div>'
      +(x.vs&&x.vs.length?'<div class="opvis">'+x.vs.map(v=>'<span class="ovtag" title="uin '
        +esc(String(v.uin))+'">'+esc(v.nm)+'</span><span class="ovfn">'
        +esc(v.fnames.join('、'))+'</span>'+v.pids.map(p=>owlIcon(p)).join('')).join('')+'</div>':'')
      +'</div>';
  }
  $('owlbody').innerHTML=html;
  $('owlbody').querySelectorAll('.obl').forEach(el=>{
    el.ondblclick=ev=>{
      ev.preventDefault();
      if(el.dataset.lk==='1'){ toastAck('该庇护所未解锁，不能传送'); return; }
      owlTp(+el.dataset.cid, +el.dataset.e, el.dataset.n);
    };
  });
}
async function owlTp(cid,wm,name){
  if(owlTpBusy||!cid) return;
  owlTpBusy=true; owlTpAt=Date.now();
  try{
    const r=await fetch('/owl/tp',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify({cid:cid, wm:wm, entry:wm})});
    const j=await r.json();
    if(j.err){ toastAck('传送失败: '+j.err); }
    else{
      toastAck('传送中… '+(name||cid));
      owlTpSaid=false;
      setTimeout(owlTpCheck,1200); setTimeout(owlTpCheck,2600); setTimeout(owlTpCheck,4200);
    }
  }catch(e){ toastAck('传送失败: 服务未响应'); }
  setTimeout(()=>{ owlTpBusy=false; },3600);
}
async function owlTpCheck(){
  try{
    const r=await fetch('/owl/tpresult'+cuq('?')); if(!r.ok) return;
    const j=await r.json(); if(!j||!j.id) return;
    const ms=parseInt(String(j.id).split('-')[0],10)||0;      // id=毫秒时间戳-cid
    if(Math.abs(ms-owlTpAt)>15000) return;                    // 旧回执不算
    if(owlTpSaid) return;
    const TXT={13101:'入口不存在(该点位服务器不认)',
               13109:'该点位还没解锁', 13110:'传送配置缺失',
               13111:'庇护所等级不足', 13102:'目标角色不存在', 13104:'不能传送到自己'};
    if(+j.ok===1&&(+j.code===0||j.code==null)){ owlTpSaid=true; toastAck('已传送'); }
    else if(+j.code===-2){ owlTpSaid=true; toastAck('传送指令已过期'); }
    else if(+j.code===-1){ owlTpSaid=true; toastAck('传送失败: '+(j.msg||'客户端未发出')); }
    else{ owlTpSaid=true; toastAck('传送失败 '+j.code+(TXT[j.code]?' · '+TXT[j.code]:'')+(j.msg?' · '+j.msg:'')); }
  }catch(e){}
}
$('owlFab').onclick=e=>{ e.stopPropagation(); owlToggle(); };
document.addEventListener('mousedown',e=>{
  const p=$('owlpanel');
  if(p.classList.contains('open') && !p.contains(e.target) && !$('owlFab').contains(e.target))
    owlToggle(false);
});
document.addEventListener('keydown',e=>{
  if(e.key==='Escape'&&$('owlpanel').classList.contains('open')) owlToggle(false);
});
if(localStorage.getItem('owlOpen')==='1'){ $('owlpanel').classList.add('open'); $('owlFab').classList.add('on'); }
setInterval(()=>{
  if($('owlpanel').classList.contains('open')||curTab==='owl') owlLiveFetch();
},4000);
/* ---- 抽屉tab「我拥有的果实」: 只放进化链最底层icon+名字(如 喵喵果实), 不标数量/id ---- */
function renderOwl(){
  const d=$('dbody');
  if(!owlData){ d.innerHTML='加载中...'; return; }
  const mine=(owlLive&&Array.isArray(owlLive.mine))?owlLive.mine:[];
  let html='<h4>我拥有的果实 <span class="note">'
    +(mine.length?(mine.length+' 种'):'背包里没有')
    +(owlStale()?' · 数据过期(游戏未开)':'')+'</span></h4>';
  if(!mine.length){
    d.innerHTML=html+'<div class="note" style="padding:12px 0">背包里没有精灵果实</div>';
    return;
  }
  html+='<div class="frgrid">';
  for(const it of mine){
    const pids=owlPetsOfFid(it.id);
    const nm=owlNameOfFid(it.id)||('果实'+it.id);
    html+='<div class="frcard" title="'+esc(nm)+'">'
      +(pids.length?('<img src="/pet.png?i='+pids[0]+'" onerror="this.style.opacity=0">')
        :'<span class="eempty"></span>')
      +'<span>'+esc(nm)+'</span></div>';
  }
  html+='</div>';
  d.innerHTML=html;
}

function bagTab(v,label,cnt,lock){
  return '<span class="btab'+(bagBox===v?' on':'')+'" data-bx="'+v+'">'+label+
    '<u>'+cnt+'</u>'+(lock?'<i class="fb fb7">锁</i>':'')+'</span>';
}
function bpChips(t){
  /* 单队伍成员chips(BIG_WORLD队伍数组序号=下标+1与游戏一致) */
  const gids=(Array.isArray(t.gids)?t.gids:[]).filter(g=>+g);
  return gids.map(g=>{
    const p=bagByGid[String(g)];
    return p?('<span class="bpchip" data-g="'+g+'">'+
      (p.stem?'<img src="/pet.png?s='+encodeURIComponent(p.stem)+'">':'')+
      '<span class="bnm">'+esc(p.nick||p.sp||'?')+'</span><span class="blv">Lv'+p.lv+'</span></span>')
      :('<span class="bpchip"><span class="bnm">gid'+esc(String(g))+'</span></span>');
  }).join('')||'<span class="note">空</span>';
}
function renderBagTabs(){
  const bs=(bagData.boxes||[]), all=(bagData.pets||[]);
  const bpt=(bagData.teams||[]).find(t=>+t.tt===1);
  const tls=bpt&&Array.isArray(bpt.teams)?bpt.teams:[];
  let h='<div class="card" id="bagcard"><div class="bh"><h4>盒子</h4>'+bagTab('all','全部',all.length);
  tls.forEach((t,i)=>{
    const n=(Array.isArray(t.gids)?t.gids:[]).filter(g=>+g).length;
    if(!n) return;
    h+='<span class="btab'+(bpOpen[i]?' on':'')+'" data-tp="'+i+'">队伍'+(i+1)+'<u>'+n+'</u></span>';
  });
  h+='<span class="btab btauto'+(autoEn?' flowing':'')+'" id="bagauto">⚡一键放生<i class="fl"></i></span>';
  h+='</div>';
  tls.forEach((t,i)=>{
    if(bpOpen[i]) h+='<div class="bprow"><span class="bptag">队伍'+(i+1)+'</span>'+
      (+bpt.main===i?'<i class="fb fb7">主力</i>':'')+bpChips(t)+'</div>';
  });
  h+='<div id="bagtabs">';
  for(const b of bs){
    const n=(Array.isArray(b.gids)?b.gids:[]).filter(g=>+g).length;
    h+=bagTab('b'+b.id, esc(b.nm||('盒子'+b.id)), n, +b.lock===1);
  }
  h+='</div></div>';
  return h;
}
function bagWhy(p){
  /* 置灰原因具体化(11-25用户困惑"怎么有的不能选"): 顺序=官方门实际判定顺序的近似 */
  const fm=Array.isArray(p.forms)?p.forms:[];
  if(fm.some(f=>f==='异色'||f==='炫彩')) return '保护';
  if(+p.cf===-1) return '检测中';
  if((+p.flags&32)!==0) return '任务';
  if(+p.mark) return '收藏';
  if(bpGids.has(String(p.gid))) return '编队';
  return '官方拦';
}
function bagCard(p){
  const el=bagElig(p), sel=bagSel.has(String(p.gid));
  const locked=(+p.flags&32)!==0;
  const fm=Array.isArray(p.forms)?p.forms:[];
  const bbd=fm.map(f=>'<i class="fb '+(FBC[f]||'fb7')+'">'+esc(f)+'</i>').join('')
    +(locked?'<i class="fb fb7">任务</i>':'')
    +(markCN(p.mark)?'<i class="fb fb7">'+markCN(p.mark)+'</i>':'');
  let mark='';
  if(!el){
    mark='<i class="fb fb8">'+bagWhy(p)+'</i>';
  }
  return '<div class="bcard'+(sel?' sel':'')+(el?'':' dis')+'" data-g="'+p.gid+'">'+
    '<span class="bchk'+(sel?' on':'')+(el?'':' none')+'">✓</span>'+
    (p.stem?'<img src="/pet.png?s='+encodeURIComponent(p.stem)+'" onerror="this.hidden=true">':'')+
    '<div class="binfo"><div class="brow1"><span class="bnm">'+esc(p.nick||p.sp||'?')+'</span>'+
    '<span class="blv">Lv'+p.lv+(p.sex===1?' <i class="bsex m">♂</i>':p.sex===2?' <i class="bsex f">♀</i>':'')+'</span>'+
    '<span class="bgive" data-give="1">送</span></div>'+
    (p.nat?('<span class="bnat">'+natHtml(p)+'</span>'):'')+'</div>'+
    (bbd?'<span class="bbd">'+bbd+'</span>':'')+mark+'</div>';
}
function bagInBox(p){
  if(bagBox==='all') return true;
  if(bagBox==='bag') return p.loc==='bag';
  return String(p.loc||'').split(':')[0]===bagBox.slice(1);
}
function bagSelInfo(){
  const el=document.getElementById('bagselinfo'); if(!el) return;
  const list=[...bagSel].map(g=>bagByGid[g]).filter(Boolean);
  const ok=list.filter(bagElig).length;
  const gvk=list.filter(p=>+p.gv===1).length;
  el.textContent=list.length?('已选'+list.length+'只 · '+ok+'只可放生 · '+gvk+'只可赠送(含未满=按钮置灰)'):'未选择';
  const b=document.getElementById('bagrel'); if(b) b.disabled=!ok;
  const bg=document.getElementById('baggive');
  if(bg) bg.disabled=!list.length||gvk<list.length;
}
function bagGive(g){ /* 同行赠送(11-27网页化): 官方SendPetToFriend校验→游戏内确认面板; Lua侧同捕资格预检 */
  const p=bagByGid[g]; if(!p) return;
  fetch('/cfg/web',{method:'POST',body:JSON.stringify({give_gid:+g})});
  toastAck('同行赠送 '+esc(p.nick||p.sp||g)+': 已触发(游戏内确认面板点OK完成)');
}
function bagGiveBulk(){ /* 批量同行赠送: 逐只写give_run/give_gid, 每只间隔1~1.5s随机(Lua 2Hz轮询必读到) */
  const list=[...bagSel].map(g=>bagByGid[g]).filter(p=>p&&+p.gv===1);
  if(!list.length) return;
  $('bagovc').innerHTML=
    '<div class="note" style="margin-bottom:6px">同行赠送以下 '+list.length+' 只 — 游戏内逐只直送(每只间隔1~1.5秒; 校验拒的会写WebAck不弹窗)</div>'+
    '<div class="baglist">'+list.map(p=>
      '<div class="brow">'+(p.stem?'<img src="/pet.png?s='+encodeURIComponent(p.stem)+'">':'')+
      '<span>'+esc(p.nick||p.sp||'?')+'</span><span class="note">Lv'+p.lv+' · '+esc(p.sp||'')+'</span></div>'
    ).join('')+'</div>'+
    '<div style="text-align:right;margin-top:10px"><button class="btn" id="bagcno">取消</button> '+
    '<button class="hbtn" id="bagcyes">确认赠送</button></div>';
  $('bagov').classList.add('open');
  $('bagcno').onclick=bagOvClose;
  $('bagcyes').onclick=async()=>{
    $('bagcno').hidden=true; $('bagcyes').disabled=true;
    for(let i=0;i<list.length;i++){
      const p=list[i];
      $('bagcyes').textContent='赠送中 '+(i+1)+'/'+list.length;
      fetch('/cfg/web',{method:'POST',body:JSON.stringify({give_gid:+p.gid})});
      if(i<list.length-1) await new Promise(r=>setTimeout(r,1000+Math.floor(Math.random()*501)));
    }
    bagOvClose(); bagSel.clear();
    dfoot('赠送指令已下发'+list.length+'只 — 游戏内逐只直送');
    setTimeout(bagFetch,3000);
  };
}
function renderBag(){
  const d=$('dbody');
  if(!bagData){ d._h=null; d.innerHTML='<div class="note">加载中... (游戏内每10s写入快照; 未开游戏=无数据)</div>'; return; }
  if(!bagData.pets.length){ d._h=null; d.innerHTML='<div class="note">尚无快照 — 进游戏等10秒(确认已开"精灵背包"mod)</div>'; return; }
  const stale=bagData.stale?' <span class="note">(数据过期=游戏未开)</span>':'';
  const list=bagData.pets.filter(bagInBox).sort((a,b)=>(+a.gid)-(+b.gid));
  const pend=(bagData.pets||[]).filter(p=>+p.cf===-1).length;
  const inBox=bagBox[0]==='b'&&bagBox!=='bag';
  const h=renderBagTabs()+
    '<div class="card"><h4>精灵 <span class="note">'+list.length+'只 · 点卡选中 · 点名字看详情'+stale+'</span>'+
    (inBox?'<button class="mini" id="selbox" style="margin-left:8px">全选本盒</button>':'')+'</h4>'+
    '<div id="baggrid" class="baggrid">'+(list.map(bagCard).join('')||'<span class="note">空</span>')+'</div>'+
    '<div id="bagbar"><span id="bagselinfo"></span>'+
    '<button class="hbtn" id="bagrel">放生选中</button>'+
    '<button class="hbtn" id="baggive">赠送选中</button></div>'+
    (pend?'<div class="note" style="margin-top:10px"><b style="color:#ff8f8f">'+pend+'只官方门检测未完成(每10s续算, 稍后自动解锁)</b></div>':'')+'</div>';
  const st=d.scrollTop;
  if(d._h!==h){ d._h=h; d.innerHTML=h; bindBag(); d.scrollTop=st; }
  bagSelInfo();
}
function radarSvg(races,fraces){
  /* 六芒星雷达(11-25用户指令: 种族值不用条形): 双形overlay, 共享scale */
  const RC=['生命','物攻','魔攻','物防','魔防','速度'];
  const a=Array.isArray(races)?races:[], b=Array.isArray(fraces)?fraces:[];
  if(!a.concat(b).some(x=>+x>0)) return '';
  const mx=Math.max(...a.map(x=>+x||0),...b.map(x=>+x||0),1);
  const C=95, R=66, N=6;
  const pt=(i,v)=>{const ang=-Math.PI/2+i*2*Math.PI/N; const r=R*Math.min(1,(+v||0)/mx);
    return (C+r*Math.cos(ang)).toFixed(1)+','+(C+r*Math.sin(ang)).toFixed(1);};
  const ring=k=>{let s='';for(let i=0;i<N;i++){const ang=-Math.PI/2+i*2*Math.PI/N;
    s+=(C+R*k*Math.cos(ang)).toFixed(1)+','+(C+R*k*Math.sin(ang)).toFixed(1)+' ';}return s;};
  const poly=(arr,cls)=>arr.some(x=>+x>0)?('<polygon class="'+cls+'" points="'+arr.map((v,i)=>pt(i,v)).join(' ')+'"/>'):'';
  const axes=Array.from({length:N},(_,i)=>{const ang=-Math.PI/2+i*2*Math.PI/N;
    return '<line x1="'+C+'" y1="'+C+'" x2="'+(C+R*Math.cos(ang)).toFixed(1)+'" y2="'+(C+R*Math.sin(ang)).toFixed(1)+'"/>';}).join('');
  const labels=RC.map((t,i)=>{const ang=-Math.PI/2+i*2*Math.PI/N;
    return '<text x="'+(C+(R+15)*Math.cos(ang)).toFixed(1)+'" y="'+(C+(R+15)*Math.sin(ang)).toFixed(1)+'" text-anchor="middle" dominant-baseline="middle">'+t+'</text>';}).join('');
  const rv=RC.map((t,i)=>{const v=+a[i]||0, f=+b[i]||0;
    if(v<=0&&f<=0) return '';
    const ang=-Math.PI/2+i*2*Math.PI/N; const rt=Math.max(R*Math.min(1,v/mx)-14, 9);
    return '<text class="rv" x="'+(C+rt*Math.cos(ang)).toFixed(1)+'" y="'+(C+rt*Math.sin(ang)).toFixed(1)+'" text-anchor="middle" dominant-baseline="middle">'+v+
      (f>0&&f!==v?('<tspan>/'+f+'</tspan>'):'')+'</text>';}).join('');
  return '<svg class="radar" viewBox="0 0 190 190" width="190" height="190">'+
    '<polygon class="grid" points="'+ring(1)+'"/><polygon class="grid" points="'+ring(.75)+'"/>'+
    '<polygon class="grid" points="'+ring(.5)+'"/><polygon class="grid" points="'+ring(.25)+'"/>'+
    axes+poly(b,'fin')+poly(a,'cur')+labels+rv+'</svg>';
}
function runsOf(sel){
  /* 选中盒子(可跳号)拆连续段: {1,2,14} → [[1,2],[14,14]] */
  const a=[...new Set([...sel])].map(Number).filter(x=>x>=1).sort((x,y)=>x-y);
  const rs=[]; let s=0,p=0;
  for(const v of a){ if(s&&v===p+1){p=v;continue;} if(s)rs.push([s,p]); s=v;p=v; }
  if(s)rs.push([s,p]);
  return rs;
}
async function openAutoDialog(){
  if(!bagData){ dfoot('快照未加载'); return; }
  if(autoRules===null){
    try{
      const r=await fetch('/bag/auto'+cuq('?')); const j=await r.json();
      autoRules=Array.isArray(j.rules)?j.rules:[];
      autoVprot=j.vprot!==false; autoVprotDD=j.vprot_dd!==false;
    }catch(e){ autoRules=[]; }
  }
  renderAutoDialog();
}
function renderAutoDialog(){
  const bs=(bagData.boxes||[]);
  const byBox={};
  (bagData.pets||[]).forEach(p=>{
    const id0=String(p.loc||'').split(':')[0];
    if(id0==='bag'||id0==='') return;
    const e=byBox[id0]||(byBox[id0]={all:0,ok:0});
    e.all++; if(bagElig(p)) e.ok++;
  });
  const pills=bs.map(b=>{
    const id=String(b.id), e=byBox[id]||{all:0,ok:0}, lock=+b.lock===1;
    return '<span class="btab'+(autoBoxSel.has(id)?' on':'')+(lock?' dis':'')+'" data-ab="'+id+'">'+
      esc(b.nm||('盒子'+id))+'<u>'+e.ok+'/'+e.all+'</u>'+(lock?'<i class="fb fb7">锁</i>':'')+'</span>';
  }).join('')||'<span class="note">无盒子</span>';
  const srs=runsOf(autoBoxSel);
  const sellab=srs.map(r=>r[0]===r[1]?('盒子'+r[0]):('盒子'+r[0]+'-'+r[1])).join(' + ');
  const rs=(autoRules||[]).map((r,i)=>{
    const lo=+r.lo||+r.pct||0, hi=+r.hi||+r.pct||0;
    const rr=(Array.isArray(r.runs)&&r.runs.length)?r.runs:[[+r.from||0,+r.to||0]];
    const lab=rr.map(s=>+s[0]===+s[1]?('盒子'+s[0]):('盒子'+s[0]+'-'+s[1])).join(' + ');
    return '<div class="arule"><span>'+lab+' · 容量'+
      (lo===hi?(lo+'%'):(lo+'-'+hi+'%'))+' 自动放生</span>'+
      '<button class="mini" data-rdel="'+i+'">删</button></div>';}).join('')
    ||'<div class="note">暂无规则 — 添加后游戏内每10s自动检测执行</div>';
  $('bagovc').innerHTML=
    '<h4 style="margin:0 0 8px">⚡一键放生</h4>'+
    '<div class="note" style="margin-bottom:6px">点选盒子 → 打包放生或设为容量规则 — 只放可放宠(自动跳过异色/炫彩/收藏/任务/编队/官方锁), 单次≤300只自动分批</div>'+
    '<div class="abgrid">'+pills+'</div>'+
    '<div style="text-align:right;margin:8px 0"><button class="mini" id="aball">全选</button> '+
    '<button class="mini" id="abnone">清空</button> '+
    '<button class="hbtn" id="abgo"'+(autoBusy?' disabled':'')+'>'+(!autoBoxSel.size?'放生已选盒子':'放生已选盒子('+autoBoxSel.size+'盒)')+'</button></div>'+
    '<div class="rcset" style="margin-top:8px"><div class="rt">容量自动放生规则(选中盒子合并算总容量占比: N盒×30格, 达区间触发; 游戏内执行, 网页关了也生效; 锁盒不可选; 不弹奖励窗)</div>'+
    '<div style="display:flex;gap:16px;flex-wrap:wrap;margin:6px 0 4px;font-size:12px">'+
      '<label style="display:flex;align-items:center;gap:5px;cursor:pointer;color:#cfe0f5" title="声音为±100的精灵不自动放生"><input type="checkbox" id="arvp"'+(autoVprot?' checked':'')+'>保留声音极值</label>'+
      '<label style="display:flex;align-items:center;gap:5px;cursor:pointer;color:#cfe0f5" title="保留声音极值时，性格加物防或魔防的仍照常放生"><input type="checkbox" id="arvpdd"'+(autoVprotDD?' checked':'')+'>双防除外</label>'+
    '</div>'+
    '<div id="arlist">'+rs+'</div>'+
    '<div class="arule"><span'+(sellab?'':' class="note"')+'>'+(sellab?('已选 '+sellab):'先在上面点选盒子')+'</span>'+
    '<span style="display:flex;align-items:center;gap:6px;flex:none">容量'+
    '<input id="arlo" type="number" min="1" max="100" value="40">% ~ '+
    '<input id="arhi" type="number" min="1" max="100" value="90">% '+
    '<button class="mini" id="aradd">设为规则</button></span></div></div>'+
    '<div style="text-align:right;margin-top:10px"><button class="btn" id="bagovx">关闭</button></div>';
  $('bagov').classList.add('open');
  $('bagovx').onclick=bagOvClose;
  const ab=$('bagovc');
  ab.querySelectorAll('[data-ab]').forEach(el=>el.onclick=()=>{
    const bb=bs.find(x=>String(x.id)===el.dataset.ab);
    if(bb&&+bb.lock===1) return;
    const id=el.dataset.ab;
    if(autoBoxSel.has(id)) autoBoxSel.delete(id); else autoBoxSel.add(id);
    renderAutoDialog();
  });
  ab.querySelectorAll('[data-rdel]').forEach(el=>el.onclick=()=>{
    autoRules.splice(+el.dataset.rdel,1); saveAutoRules();
  });
  $('arvp').onchange=()=>{ autoVprot=$('arvp').checked; saveAutoRules(); };
  $('arvpdd').onchange=()=>{ autoVprotDD=$('arvpdd').checked; saveAutoRules(); };
  $('aball').onclick=()=>{ bs.forEach(b=>{ if(+b.lock!==1) autoBoxSel.add(String(b.id)); }); renderAutoDialog(); };
  $('abnone').onclick=()=>{ autoBoxSel.clear(); renderAutoDialog(); };
  $('abgo').onclick=()=>boxRelease();
  $('aradd').onclick=()=>{
    const rs=runsOf(autoBoxSel);
    if(!rs.length){ dfoot('先在上面点选盒子'); return; }
    const lo=+$('arlo').value, hi=+$('arhi').value;
    if(!(lo>=1&&hi>=lo&&hi<=100)){ dfoot('容量: 1≤低≤高≤100'); return; }
    autoRules.push({runs:rs,lo:lo,hi:hi});
    if(autoRules.length>30) autoRules=autoRules.slice(-30);
    saveAutoRules();
  };
}
async function saveAutoRules(){
  try{
    const r=await fetch('/bag/auto',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify(Object.assign({rules:autoRules, vprot:autoVprot, vprot_dd:autoVprotDD}, cfgUid()?{uid:cfgUid()}:{}))});
    const j=await r.json();
    if(j.err){ dfoot('规则保存失败: '+j.err); return; }
    if(Array.isArray(j.rules)) autoRules=j.rules;
    if(typeof j.vprot==='boolean') autoVprot=j.vprot;
    if(typeof j.vprot_dd==='boolean') autoVprotDD=j.vprot_dd;
    dfoot('自动放生规则已保存(游戏内10s内生效)');
    renderAutoDialog();
  }catch(e){ dfoot('规则保存失败: '+e); }
}
async function boxRelease(){
  if(autoBusy) return;
  const ids=[...autoBoxSel];
  if(!ids.length){ dfoot('先选盒子'); return; }
  const idset=new Set(ids);
  const lk=new Set((bagData.boxes||[]).filter(b=>+b.lock).map(b=>String(b.id)));
  const list=(bagData.pets||[]).filter(p=>{
    const id0=String(p.loc||'').split(':')[0];
    return idset.has(id0)&&bagElig(p)&&!lk.has(id0);
  }).sort((a,b)=>(+a.lv)-(+b.lv)||(+a.gid)-(+b.gid));
  if(!list.length){ dfoot('所选盒子没有可放宠'); return; }
  const CH=300;
  const chunks=[];
  for(let i=0;i<list.length;i+=CH) chunks.push(list.slice(i,i+CH));
  $('bagovc').innerHTML=
    '<div class="note" style="margin-bottom:6px">打包放生已选'+ids.length+'盒: 可放<b>'+list.length+'</b>只'+
    (chunks.length>1?(' · 分'+chunks.length+'批, 间隔2-5秒'):'')+' — 放生不可恢复</div>'+
    '<div class="baglist">'+list.slice(0,60).map(p=>
      '<div class="brow">'+(p.stem?'<img src="/pet.png?s='+encodeURIComponent(p.stem)+'">':'')+
      '<span>'+esc(p.nick||p.sp||'?')+'</span><span class="note">Lv'+p.lv+' · '+esc(p.sp||'')+'</span></div>'
    ).join('')+(list.length>60?('<div class="brow note">…其余'+(list.length-60)+'只</div>'):'')+'</div>'+
    '<div id="autoprog" class="note" style="margin:8px 0"></div>'+
    '<div style="text-align:right;margin-top:10px"><button class="btn" id="bagcno">取消</button> '+
    '<button class="hbtn" id="bagcyes">确认放生</button></div>';
  $('bagov').classList.add('open');
  $('bagcno').onclick=bagOvClose;
  $('bagcyes').onclick=async()=>{
    $('bagcno').hidden=true; $('bagcyes').disabled=true;
    autoBusy=true;
    let done=0, tot=0, errs=0;
    for(let k=0;k<chunks.length;k++){
      const ch=chunks[k];
      const pets=ch.map(p=>({gid:p.gid, nick:p.nick||'', base:p.base, lv:p.lv}));
      const err=await postJson('/bag/release',{pets:pets});
      tot+=ch.length;
      if(err){ errs++; dfoot('第'+(k+1)+'批失败: '+err); }
      else { done+=ch.length; bagSel.clear(); }
      const pr=document.getElementById('autoprog');
      if(pr) pr.textContent='进度: '+done+'/'+tot+' 只已下发'+(errs?(' · '+errs+'批失败'):'');
      if(k<chunks.length-1) await new Promise(r=>setTimeout(r,2000+Math.floor(Math.random()*3000)));
    }
    autoBusy=false; bagOvClose();
    dfoot('打包放生完成: '+done+'/'+tot+' 只'+(errs?(' · '+errs+'批失败'):''));
    setTimeout(bagFetch,3000);
  };
}
function bindBag(){
  /* 盒子card整体委托: 队伍pill/⚡/盒子pill/chip全在一张card里 — 单点覆盖 */
  const card=document.getElementById('bagcard');
  if(card) card.onclick=e=>{
    const tp=e.target.closest('[data-tp]');
    if(tp){ const i=+tp.dataset.tp; bpOpen[i]=!bpOpen[i]; renderBag(); return; }
    if(e.target.closest('#bagauto')){ openAutoDialog(); return; }
    const chip=e.target.closest('.bpchip');
    if(chip){ const p=bagByGid[chip.dataset.g]; if(p) bagDetail(p); return; }
    const b=e.target.closest('[data-bx]'); if(!b) return;
    bagBox=b.dataset.bx; renderBag();
  };
  const selbox=document.getElementById('selbox');
  if(selbox) selbox.onclick=()=>{
    const d=$('dbody'); const grid=document.getElementById('baggrid'); if(!grid) return;
    const cards=[...grid.querySelectorAll('.bcard:not(.dis)')];
    const allIn=cards.length&&cards.every(c=>bagSel.has(c.dataset.g));
    cards.forEach(c=>{
      if(allIn) bagSel.delete(c.dataset.g);
      else bagSel.add(c.dataset.g);
      c.classList.toggle('sel',!allIn);
      const chk=c.querySelector('.bchk');
      if(chk) chk.classList.toggle('on',!allIn);
    });
    bagSelInfo();
  };
  const grid=document.getElementById('baggrid');
  if(grid) grid.onclick=e=>{
    const c=e.target.closest('.bcard'); if(!c) return;
    const p=bagByGid[c.dataset.g]; if(!p) return;
    if(e.target.closest('.bnm')){ bagDetail(p); return; }
    if(e.target.closest('.bgive')){ bagGive(c.dataset.g); return; }
    if(!c.classList.contains('dis')){
      const g=c.dataset.g;
      if(bagSel.has(g)) bagSel.delete(g); else bagSel.add(g);
      c.classList.toggle('sel');
      const chk=c.querySelector('.bchk'); if(chk) chk.classList.toggle('on');
      bagSelInfo();
    }
  };
  const bar=document.getElementById('bagbar');
  if(bar) bar.onclick=e=>{
    const gg=e.target.closest('#baggive');
    if(gg){ if(!gg.disabled) bagGiveBulk(); return; }
    const b=e.target.closest('#bagrel'); if(!b||b.disabled) return;
    bagConfirm();
  };
}
function bagOvClose(){ $('bagov').classList.remove('open'); }
function bagDetail(p){
  const RCN=['生命','物攻','魔攻','物防','魔防','速度'];
  const fm=Array.isArray(p.forms)?p.forms:[];
  const forms=fm.map(f=>'<i class="fb '+(FBC[f]||'fb7')+'">'+esc(f)+'</i>').join('')||'无';
  const cfTxt=p.cf===1?'可放生':(+p.cf===0?'官方拦截(锁/队伍/任务/伴侣/图鉴等)':'未知');
  const el=bagElig(p);
  const sex=p.sex===1?'<b style="color:#6fb3ff">♂ 公</b>':p.sex===2?'<b style="color:#ff8fb3">♀ 母</b>':'<span class="note">—</span>';
  const natRow=natHtml(p)||'<span class="note">—</span>';
  const lc=String(p.loc||'bag');
  const locTxt=lc==='bag'?'背包':('盒子'+esc(lc.split(':')[0]));
  const art=p.stem?('<img class="art" src="/xg?s='+encodeURIComponent(p.stem)+
    '" data-s="'+encodeURIComponent(p.stem)+'" '+
    'onerror="this.onerror=null;this.src=&quot;/pet.png?s=&quot;+this.dataset.s;this.className=&quot;ic&quot;">'):'';
  const radar=radarSvg(p.races,p.fraces);
  const legend=(radar?('<div class="note"><span class="lg lgcur"></span>当前形态 '+
    '<span class="lg lgfin"></span>最高形态'+(p.fname?(' · '+esc(p.fname)):'')+'</div>'):'');
  const talArr=Array.isArray(p.tal)?p.tal:[];
  const talHi=talArr.map((v,i)=>({v:+v||0,n:RCN[i]})).filter(x=>x.v>=28)
    .map(x=>'<span class="tchip">'+x.n+'<b>'+x.v+'</b></span>').join('');
  const bpHi=(Array.isArray(p.bp)?p.bp:[]).map((v,i)=>({v:+v||0,n:RCN[i]})).filter(x=>x.v>0)
    .map(x=>'<span class="tchip up">+'+x.n+x.v+'</span>').join('');
  $('bagovc').innerHTML=
    '<div class="bdwrap">'+
    '<div class="bdart"><span class="note" style="font-size:11px">gid '+p.gid+'</span>'+art+
      '<span class="note">'+esc(p.fname||p.sp||'')+'</span></div>'+
    '<div class="bdmain">'+
      '<div class="bdrow"><span class="k">种族</span><b>'+esc(p.sp||'?')+'</b>'+
        (p.fname&&p.fname!==p.sp?('<span class="note">最高形态: '+esc(p.fname)+'</span>'):'')+'</div>'+
      '<div class="bdrow"><span class="k">昵称</span>'+(p.nick?('<b>'+esc(p.nick)+'</b>'):'<span class="note">未改名</span>')+'</div>'+
      '<div class="bdrow"><span class="k">等级</span>Lv'+p.lv+' <span class="note">经验'+p.exp+'</span></div>'+
      '<div class="bdrow"><span class="k">性别</span>'+sex+'</div>'+
      '<div class="bdrow"><span class="k">性格</span>'+natRow+'</div>'+
      '<div class="bdrow"><span class="k">形态</span>'+forms+'</div>'+
      '<div class="bdrow"><span class="k">位置</span>'+locTxt+
        ((+p.flags&32)?' · 任务锁':'')+(markCN(p.mark)?' · '+markCN(p.mark):'')+'</div>'+
      '<div class="bdrow"><span class="k">放生</span>'+(el?'<b style="color:#7bd88f">可放生</b>':'<b style="color:#ff8f8f">不可</b>')+
        ' <span class="note">'+esc(cfTxt)+'</span></div>'+
      (radar?('<div class="rcset">'+radar+legend+'</div>'):'')+
      ((talHi||bpHi)?('<div class="bdrow" style="margin-top:6px"><span class="k">资质</span>'+(talHi||'<span class="note">—</span>')+
        (bpHi?(' <span class="note">努力:</span>'+bpHi):'')+'</div>'):'')+
    '</div></div>'+
    '<div style="text-align:right;margin-top:10px"><button class="btn" id="bagovx">关闭</button></div>';
  $('bagov').classList.add('open');
  $('bagovx').onclick=bagOvClose;
}
function bagConfirm(){
  const list=[...bagSel].map(g=>bagByGid[g]).filter(Boolean);
  if(!list.length) return;
  $('bagovc').innerHTML=
    '<div class="note" style="margin-bottom:6px">确认放生以下 '+list.length+' 只 — 放生不可恢复</div>'+
    '<div class="baglist">'+list.map(p=>
      '<div class="brow">'+(p.stem?'<img src="/pet.png?s='+encodeURIComponent(p.stem)+'">':'')+
      '<span>'+esc(p.nick||p.sp||'?')+'</span><span class="note">Lv'+p.lv+' · '+esc(p.sp||'')+'</span></div>'
    ).join('')+'</div>'+
    '<div style="text-align:right;margin-top:10px"><button class="btn" id="bagcno">取消</button> '+
    '<button class="hbtn" id="bagcyes">确认放生</button></div>';
  $('bagov').classList.add('open');
  $('bagcno').onclick=bagOvClose;
  $('bagcyes').onclick=async()=>{
    const pets=list.map(p=>({gid:p.gid, nick:p.nick||'', base:p.base, lv:p.lv}));
    $('bagcyes').disabled=true;
    const err=await postJson('/bag/release',{pets:pets});
    if(err){ dfoot('放生失败: '+err); $('bagcyes').disabled=false; return; }
    bagOvClose(); bagSel.clear();
    dfoot('放生指令已下发 — 几秒内回填结果(异色/炫彩mod侧永不放)');
    setTimeout(bagFetch,3000);
  };
}
$('bagov').onclick=e=>{ if(e.target.id==='bagov') bagOvClose(); };
/* btnBag dock按钮已按用户指令移除(11-27): 背包页改由下方bagFetch直连数据 */
if(!bagTimer){ bagTimer=setInterval(bagFetch,2000); bagFetch(); }

mapImg=new Image();
mapImg.onload=()=>{ // 2048缩略层: 缩放动画期间每帧都是新scale→16k源全量重采样=滚轮初卡根因(11-12);
  // 大范围采样时改走缩略层, scale缓存命中
  try{
    // 主线程整幅67MP重采样=开页1.3s longtask(11-28 Profiler实锤: createImageBitmap带resize
    // 仍主线程同步缩放)→Worker内fetch+decode+缩放全离主线程; pending窗口draw跳过16k采样层
    mapSmPending=true;
    // 11-29: 一次生成两层 —— 4096(全景/中等倍率) + 2048(高倍率裁切源).
    //   高倍率时可视源区只有几百像素, 从 8192 原图裁一小块放大到全屏 = 浏览器仍要处理
    //   整张 67MP 纹理的采样 = "放大结束时卡一下". 改用 2048 层裁同样区域, 视觉几乎无差
    //   (放大后每源像素≈数个屏幕像素, 2048 已远超需求), 但采样规模降 16 倍.
    const wcode="fetch('"+location.origin+"/map.jpg').then(r=>{if(!r.ok)throw new Error('http '+r.status);return r.blob();})"
      +".then(async b=>{"
      // 11-29 关键: map.jpg 实际是 16384×16384(2.68亿像素!). 这是所有"用原图就卡"的根源 ——
      //   不是采样算法问题, 而是纹理尺寸超出浏览器/GPU 的合理处理范围.
      //   在最大倍率(1.16)下, 8192 层提供 1655px 细节铺满 1920px 视口, 已与 16384 原图
      //   肉眼无差(视口只有 1920px, 超过就是过采样). 所以再造一个 8192 层作为"最高清晰度",
      //   从此不再碰 16384 —— 既保清晰, 又彻底消除卡顿.
      +"const b0=await createImageBitmap(b,{resizeWidth:10240,resizeHeight:10240,resizeQuality:'high'});"
      +"const b1=await createImageBitmap(b,{resizeWidth:4096,resizeHeight:4096,resizeQuality:'high'});"
      +"const b2=await createImageBitmap(b,{resizeWidth:2048,resizeHeight:2048,resizeQuality:'medium'});"
      +"postMessage({ok:1,bmp:b0,bmp1:b1,bmp2:b2});"
      +"}).catch(e=>postMessage({ok:0,err:String(e&&e.message||e)}));";
    const w=new Worker(URL.createObjectURL(new Blob([wcode],{type:'text/javascript'})));
    w.onmessage=e=>{ const m=e.data||{};
      if(m.ok && m.bmp){
        mapHi=m.bmp;                 // 8192: 最高清晰度(替代 16384 原图, 从此不碰原图)
        mapHiMs=10240/FULL;
        mapSm=m.bmp1||null;          // 4096: 常规层
        mapMd=m.bmp2||null;          // 2048: 动画期
      } else { mapHi=null; mapSm=null; mapMd=null; if(window.jserr) jserr('sm:'+ (m.err||'worker-null')); }
      mapSmPending=false; mapFadeT=performance.now(); needDraw=true; };
    w.onerror=()=>{ mapHi=null; mapSm=null; mapMd=null; mapSmPending=false; mapFadeT=performance.now(); needDraw=true; if(window.jserr) jserr('sm:worker-error'); };
  }catch(e){ mapSm=null; mapSmPending=false; }
  rebuildMask(); sizeCanvas(); initCam(); needDraw=true; draw();
  // 11-29: 切片 Worker 已停用(见 draw 内注释), 不再初始化, 省掉一次 67MP 重复解码
};
mapImg.src='/map.jpg';
const avaImg=new Image(); avaImg.src='/avatar.jpg';
/* 页面打开基准态(11-27用户指令, 每次开网页强制设一遍, 与localStorage/上次状态无关):
   采集显示关 / 容量自动放生关 / 免战斗开 / 去虚化关 — 全部落盘, /data 回包校准按钮 */
(async()=>{
  gmode=false; localStorage.setItem('gmode','0');
  $('btnGather').classList.remove('on'); $('btnGather').classList.add('off'); syncGsel(); draw();
  try{ await fetch('/cfg/web',{method:'POST',body:JSON.stringify(Object.assign({noenc:1,fade:0}, cfgUid()?{uid:cfgUid()}:{}))}); }catch(e){}
  try{ const r=await fetch('/bag/auto'); const j=await r.json();
    if(j.en===true) await postAutoEn(false); }catch(e){}
})();
/* ?perf=1 性能自检浮窗(11-28): 帧间隔/掉帧数/draw与数据耗时/longtask, 只在带参数时出现,
   不落盘不影响正常使用. 以后觉得卡: 地址后加 ?perf=1 复现一次, 截图即可定位是画布、合成器还是数据. */
if(/[?&]perf=1/.test(location.search)){
  const box=document.createElement('div');
  box.style.cssText='position:fixed;left:50%;top:10px;transform:translateX(-50%);z-index:999;'+
    'font:11px/1.55 Consolas,monospace;background:rgba(8,12,18,.92);color:#9fd0f0;'+
    'border:1px solid rgba(148,184,222,.3);border-radius:8px;padding:6px 11px;pointer-events:none;'+
    'display:flex;flex-direction:column;gap:1px;text-align:left';
  const b1=document.createElement('div'), b2=document.createElement('div'),
        b3=document.createElement('div'), b4=document.createElement('div');
  box.append(b1,b2,b3,b4);
  document.body.appendChild(box);
  let fN=0,fDrop=0,fMax=0,lastT=performance.now(),dMs=0,dN=0,aMs=0,aN=0,ltN=0,ltMs=0,winT=lastT;
  const _d=window.draw, _a=window.applyData;
  window.draw=function(){ const t=performance.now(); const r=_d.apply(this,arguments); dMs+=performance.now()-t; dN++; return r; };
  window.applyData=function(){ const t=performance.now(); const r=_a.apply(this,arguments); aMs+=performance.now()-t; aN++; return r; };
  try{ new PerformanceObserver(l=>l.getEntries().forEach(e=>{ ltN++; ltMs+=e.duration; })).observe({entryTypes:['longtask']}); }catch(e){}
  const step=(t)=>{
    fN++; const dt=t-lastT; lastT=t;
    if(dt>20){ fDrop++; if(dt>fMax) fMax=dt; }
    const now=performance.now();
    if(now-winT>=500){
      const span=now-winT;
      b1.textContent='fps '+Math.round(fN*1000/span)+'   掉帧 '+fDrop+'   最长 '+fMax.toFixed(0)+'ms';
      b2.textContent='draw '+(dN?(dMs/dN).toFixed(2):'-')+'ms ×'+dN;
      b3.textContent='数据 '+(aN?(aMs/aN).toFixed(2):'-')+'ms ×'+aN;
      b4.textContent='longtask '+ltN+'   累计 '+ltMs.toFixed(0)+'ms';
      fN=0; fDrop=0; fMax=0; dMs=0; dN=0; aMs=0; aN=0; ltN=0; ltMs=0; winT=now;
    }
    requestAnimationFrame(step);
  };
  requestAnimationFrame(step);
}
poll();
</script>
</body>
</html>"""
HTML = HTML.replace("__BUILD_ID__", BUILD_ID)


def reset_pending():
    """reset.signal存在且未被mod消费(无"done")=重置悬而未决.
    期间/data的cells和pets都按空返回: 游戏开着时mod会在~1秒内消费+重写,
    游戏关着时网页也立即全黑无橙点(否则旧文件每250ms把迷雾/野宠画回来
    =看起来重置没用; 11-10用户两连报: "重置没用"+"没清理精灵的位置")."""
    try:
        with open(F_SIG, "r", encoding="utf-8", errors="replace") as f:
            return "done" not in f.read()
    except OSError:
        return False


def trigger_reset():
    """写入reset.signal+后台清扫: 游戏开着时mod约1秒内消费(清cells/pets内存+文件)
    后写done(手动重置按钮用)."""
    try:  # [多开v2] 未登录无uid且根exploremap已清时按需建(仅此时才创建, 不再启动期预建)
        os.makedirs(os.path.dirname(F_SIG), exist_ok=True)
    except OSError:
        pass
    with open(F_SIG, "w", encoding="utf-8") as f:
        f.write("reset")

    def sweep():
        for _ in range(30):
            time.sleep(1)
            try:
                with open(F_SIG, "r", encoding="utf-8") as f:
                    if "done" in f.read():
                        os.remove(F_SIG)
                        return
            except OSError:
                return  # mod已删
    threading.Thread(target=sweep, daemon=True).start()


def read_cells():
    cells = []
    try:
        with open(F_EXP, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if "," in line and not line.startswith("CELL"):
                    parts = line.split(",")
                    if len(parts) == 2:
                        try:
                            cells.append([int(parts[0]), int(parts[1])])
                        except ValueError:
                            pass
    except OSError:
        pass
    return cells


def slow_sig():
    """慢字段(cells/reserve/gcol)变更签名: 2次stat+reserve内容hash(几行).
    /data?light=1 每包携带, 页面只在变化时才拉全量/pollSlow(11-28卡顿修复:
    旧版每1s全量拉6089格+json解析+Set重建, 稳态下全是无效功)."""
    out = []
    for p in (F_EXP, F_GCOL):
        try:
            st = os.stat(p)
            out.append("%d:%d" % (int(st.st_mtime * 1000), st.st_size))
        except OSError:
            out.append("0")
    # reserve_status.txt被ChessSweep每1s重写, mtime无意义 → 内容hash(文件只有几行)
    try:
        with open(os.path.join(DATA, "reserve_status.txt"), "r",
                  encoding="utf-8", errors="replace") as f:
            out.append(str(hash(f.read())))
    except OSError:
        out.append("0")
    return "|".join(out)


# GatherMap v5已采持久态(collected.txt, GatherMap.lua ~1s写): 首行"GCOL v1 <unix> <n>",
# 之后每行"cid,day"(day=UTC日). 当日有效(关游戏也在); 游戏内活点回归会提前解除.
_gcol_c = {"p": None, "m": None, "v": {}}


def read_gcol():
    try:
        mt = os.path.getmtime(F_GCOL)
    except OSError:
        return {}
    if mt == _gcol_c["m"] and _gcol_c["p"] == F_GCOL:
        return _gcol_c["v"]
    rows = {}
    try:
        with open(F_GCOL, "r", encoding="utf-8") as f:
            head = f.readline().split()
            if not head or head[0] != "GCOL":
                raise ValueError
            today = int(time.time()) // 86400
            for ln in f:
                a = ln.strip().split(",")
                if len(a) != 2:
                    continue
                try:
                    if int(a[1]) == today:
                        rows[int(a[0])] = 1
                except ValueError:
                    continue
        _gcol_c["v"] = rows
        _gcol_c["m"] = mt
        _gcol_c["p"] = F_GCOL
    except (ValueError, IndexError):
        pass
    return _gcol_c["v"]


# 网页开关组(config/WebSwitches.txt): 各mod Lua ~1秒轮询自己关心的键并施加.
# 开关键缺文件/缺键=Lua不干预; 触发键(home_run/give_run+give_gid)=时间戳变化执行一次.
WEB_KEYS = ("aim", "crowd", "noenc", "watch", "flower", "legend", "chess", "afk", "fade")
_websw_c = {"p": None, "m": None, "v": {}}


def web_sw():
    # [多开v2] WebSwitches按uid隔离(uid config/WebSwitches.txt) — 缓存键=路径+mtime
    try:
        mt = os.path.getmtime(F_WEBSW)
    except OSError:
        return {"fade": 1}  # 去虚化缺文件=开(与FadeComponent v4 Lua默认一致)
    if mt == _websw_c["m"] and _websw_c["p"] == F_WEBSW:
        return _websw_c["v"]
    v = {}
    try:
        with open(F_WEBSW, "r", encoding="utf-8") as f:
            txt = f.read()
        for k in WEB_KEYS:
            m = re.search(r"^%s\s*=\s*([01])" % k, txt, re.M)
            if m:
                v[k] = int(m.group(1))
        _websw_c["v"] = v
        _websw_c["m"] = mt
        _websw_c["p"] = F_WEBSW
    except OSError:
        pass
    _websw_c["v"].setdefault("fade", 1)
    return _websw_c["v"]


def write_web_switch(upd):
    # 合并写: 保留文件里我们不管理的行(如有), 更新/追加本次键
    os.makedirs(CFGDIR, exist_ok=True)
    order, vals = [], {}
    try:
        with open(F_WEBSW, "r", encoding="utf-8") as f:
            for ln in f.read().splitlines():
                m = re.match(r"^(\w+)\s*=", ln)
                if m:
                    order.append(m.group(1))
                    vals[m.group(1)] = ln
    except OSError:
        pass
    for k, v in upd.items():
        nv = "%s=%s" % (k, v)
        if k in vals:
            vals[k] = nv
        else:
            order.append(k)
            vals[k] = nv
    with open(F_WEBSW, "w", encoding="utf-8") as f:
        f.write("\n".join(vals[k] for k in order) + "\n")
    _websw_c["m"] = None  # 缓存失效, 下次web_sw()重读


_weback_c = {"p": None, "m": None, "v": ""}


def web_ack():
    # PeerGive赠送结果回执(Lua写), /data带回网页toast
    try:
        mt = os.path.getmtime(F_ACK)
    except OSError:
        return ""
    if mt == _weback_c["m"] and _weback_c["p"] == F_ACK:
        return _weback_c["v"]
    try:
        with open(F_ACK, "r", encoding="utf-8") as f:
            _weback_c["v"] = f.read().strip()
        _weback_c["m"] = mt
        _weback_c["p"] = F_ACK
    except OSError:
        pass
    return _weback_c["v"]


_nat_c = {"p": None, "m": None, "v": ""}


def read_nature():
    # NatureView战斗敌方性格浮窗("名字|性格"行), 脱战Lua清空→网页隐藏
    try:
        mt = os.path.getmtime(F_NATURE)
    except OSError:
        return ""
    if mt == _nat_c["m"] and _nat_c["p"] == F_NATURE:
        return _nat_c["v"]
    try:
        with open(F_NATURE, "r", encoding="utf-8") as f:
            _nat_c["v"] = f.read().strip()
        _nat_c["m"] = mt
        _nat_c["p"] = F_NATURE
    except OSError:
        pass
    return _nat_c["v"]


_fpsmon_c = {"p": None, "m": None, "v": {}, "h": []}


def read_fpsmon():
    v = _read_fpsmon()
    # 帧率统计(11-27用户"加avg max min"): 服务端按mod每次落盘记1样本(前台+fps>0),
    # 滚动600样本≈15-25分钟; min剔除≤40的采样(后台掉帧/切换噪声不拉低最低值)
    h = _fpsmon_c["h"]
    if h:
        hi = [x for x in h if x > 40]
        v["st"] = {"a": round(sum(h) / len(h), 1), "x": max(h),
                   "n": min(hi) if hi else None, "c": len(h)}
    return v


def _read_fpsmon():
    # v4双文件: FPSMon.txt(mod独占 fps/bg) + FPSCtrl.txt(网页独占 bgfps/bgw/fg).
    # 新鲜度门只看FPSMon.txt: >30秒没动=游戏已关 → fps清零(bgfps设定保留).
    try:
        mt = os.path.getmtime(F_FPSMON)
        stale = (time.time() - mt) > 30
    except OSError:
        v = dict(_fpsmon_c["v"])
        v["fps"] = 0
        v["bg"] = 0
        return v
    if mt == _fpsmon_c["m"] and _fpsmon_c["p"] == F_FPSMON:
        v = dict(_fpsmon_c["v"])
        if stale:
            v["fps"] = 0
            v["bg"] = 0
        return v
    if _fpsmon_c["p"] != F_FPSMON:
        _fpsmon_c["h"] = []  # [多开v2] 换uid → 帧率样本历史重置(防跨账号串统计)
        v = {}
    else:
        v = dict(_fpsmon_c["v"])
    try:
        with open(F_FPSMON, "r", encoding="utf-8") as f:
            txt = f.read()
        for key in ("fps", "bg"):
            m = re.search(r"^%s\s*=\s*(\d+)" % key, txt, re.M)
            if m:
                v[key] = int(m.group(1))
        # 网页控制键从FPSCtrl.txt读(物理隔离, 不再与mod同文件竞态)
        try:
            with open(F_FPSCTRL, "r", encoding="utf-8") as f:
                ctl = f.read()
            for key in ("bgfps", "bgw", "fg"):
                m = re.search(r"^%s\s*=\s*(\d+)" % key, ctl, re.M)
                if m:
                    v[key] = int(m.group(1))
        except OSError:
            pass
        if v.get("fps", 0) > 0 and v.get("bg", 0) != 1 and not stale:
            h = _fpsmon_c["h"]
            h.append(v["fps"])
            if len(h) > 600:
                del h[:len(h) - 600]
        _fpsmon_c["v"] = v
        _fpsmon_c["m"] = mt
        _fpsmon_c["p"] = F_FPSMON
    except OSError:
        pass
    v = dict(_fpsmon_c["v"])
    if stale:
        v["fps"] = 0
        v["bg"] = 0
    return v


_fpsctrl_lock = threading.Lock()


def write_fpsmon_kv(key, n):
    # v4: 网页只写FPSCtrl.txt(bgfps/bgw/fg), 绝不碰FPSMon.txt(mod独占) → 双进程零竞态.
    # 同一Python进程内bgw(HTTP线程)/fg(守护线程)也会并发写, 加进程内锁串行化.
    with _fpsctrl_lock:
        os.makedirs(CFGDIR, exist_ok=True)
        try:
            with open(F_FPSCTRL, "r", encoding="utf-8") as f:
                txt = f.read()
        except OSError:
            txt = ""
        if re.search(r"^%s\s*=" % key, txt, re.M):
            txt = re.sub(r"^%s\s*=.*$" % key, "%s=%d" % (key, n), txt, flags=re.M)
        else:
            txt = txt.rstrip("\r\n") + ("\n" if txt.strip() else "") + "%s=%d\n" % (key, n)
        with open(F_FPSCTRL, "w", encoding="utf-8") as f:
            f.write(txt)
        _fpsmon_c["m"] = None  # 缓存失效(让下次read立刻看到新bgfps/bgw/fg)


def _foreground_proc_name():
    # 返回当前前台窗口的进程名(小写), 失败返回"".
    try:
        import ctypes
        from ctypes import wintypes
        u = ctypes.windll.user32
        hwnd = u.GetForegroundWindow()
        if not hwnd:
            return ""
        k = ctypes.windll.kernel32
        pid = wintypes.DWORD()
        u.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if not pid.value:
            return ""
        h = k.OpenProcess(0x1000, False, pid.value)  # PROCESS_QUERY_LIMITED_INFORMATION
        if not h:
            return ""
        try:
            buf = ctypes.create_unicode_buffer(512)
            sz = wintypes.DWORD(512)
            if k.QueryFullProcessImageNameW(h, 0, buf, ctypes.byref(sz)):
                return os.path.basename(buf.value).lower()
        finally:
            k.CloseHandle(h)
    except Exception:
        pass
    return ""


def fg_watch_daemon():
    # 每500ms检测前台窗口, 只在fg变化时写FPSCtrl.txt(避免无谓mtime抖动).
    last = None
    while True:
        try:
            name = _foreground_proc_name()
            fg = 1 if name in _GAME_PROCS else 0
            if fg != last:
                write_fpsmon_kv("fg", fg)
                last = fg
        except Exception:
            pass
        time.sleep(0.5)


def start_fg_watch():
    global _fg_daemon_started
    if _fg_daemon_started:
        return
    _fg_daemon_started = True
    threading.Thread(target=fg_watch_daemon, daemon=True, name="fg-watch").start()


# GatherMap.lua文件协议: 首行"GATHER v1 <unix> <n>", 之后每行"wm,x,y,mc,rt"
# (wm=world_map_cfg_id x,y=绝对cm mc=model_conf rt=刷新剩余秒,-1=活点).
# 游戏开着mod约1-2秒重写一次; 首行时间戳超120秒=游戏已关/不在大世界 → 行清空
# (网页随之隐藏全部采集点, 与read_live同款新鲜度门).
_gather_c = {"p": None, "m": None, "v": {"ts": 0, "rows": []}}


def read_gather():
    try:
        mt = os.path.getmtime(F_GATHERMAP)
    except OSError:
        return _gather_c["v"]
    if mt == _gather_c["m"] and _gather_c["p"] == F_GATHERMAP:
        return _gather_c["v"]
    try:
        with open(F_GATHERMAP, "r", encoding="utf-8") as f:
            head = f.readline().split()
            if not head or head[0] != "GATHER":
                raise ValueError
            ts = int(float(head[2]))
            rows = []
            for ln in f:
                a = ln.strip().split(",")
                if len(a) != 5:
                    continue
                try:
                    rows.append([int(a[0]), int(a[1]), int(a[2]), int(a[3]), int(a[4])])
                except ValueError:
                    continue
        fresh = (time.time() - ts) <= 120
        _gather_c["v"] = {"ts": ts, "rows": rows if fresh else []}
        _gather_c["m"] = mt
        _gather_c["p"] = F_GATHERMAP
    except (ValueError, IndexError):
        pass
    return _gather_c["v"]


# GatherMap v4实时态: 首行"GLIVE v1 <unix> <n>", 之后每行"cid,x,y"
# (cid=npc_content_cfg_id=x,y=绝对cm). mod游戏内约1s覆写;
# mtime超10秒=游戏已关/不在大世界 → 空表(网页全部回退静态态).
_glive_c = {"p": None, "m": None, "v": {}}


def read_glive():
    try:
        mt = os.path.getmtime(F_GLIVE)
    except OSError:
        return {}
    if time.time() - mt > 10:
        _glive_c["m"] = None
        return {}
    if mt == _glive_c["m"] and _glive_c["p"] == F_GLIVE:
        return _glive_c["v"]
    try:
        with open(F_GLIVE, "r", encoding="utf-8") as f:
            head = f.readline().split()
            if not head or head[0] != "GLIVE":
                raise ValueError
            rows = {}
            for ln in f:
                a = ln.strip().split(",")
                if len(a) != 3:
                    continue
                try:
                    rows[int(a[0])] = [int(a[1]), int(a[2])]
                except ValueError:
                    continue
        _glive_c["v"] = rows
        _glive_c["m"] = mt
        _glive_c["p"] = F_GLIVE
    except (ValueError, IndexError):
        pass
    return _glive_c["v"]


def read_live():
    # 新鲜度门: mod在游戏内约每3秒覆写live.txt; 超过15秒没动=游戏已关/刚退,
    # 坐标是上一局的残留 → 按不在大世界返回(否则网页永远显示旧红点且跟随把
    # 视角拽到上一局位置, 滚轮缩放全落在过期黑区; 11-11用户报"没上游戏只有红点")
    stale = {"x": 0, "y": 0, "scene": 0, "radius": 0}
    try:
        if time.time() - os.path.getmtime(F_LIVE) > 15:
            return stale
    except OSError:
        return stale
    try:
        with open(F_LIVE, "r", encoding="utf-8", errors="replace") as f:
            parts = f.read().strip().split(",")
        vals = [int(p) for p in parts[:5]]
        while len(vals) < 5:
            vals.append(0)
        x, y, scene, n, radius = vals
        return {"x": x, "y": y, "scene": scene, "radius": radius}
    except (OSError, ValueError):
        return stale


def read_friend_state():
    """FriendAFK mod约2秒覆写FriendState.txt; 超过15秒没动=游戏已关 → 按未开返回(同live.txt逻辑)."""
    st = {"on": 0, "in_battle": 0, "b_kind": "", "hand": "-", "hand_uin": "",
          "battles": 0, "accepts": 0, "cancels": 0, "escapes": 0, "stale": 1}
    try:
        if time.time() - os.path.getmtime(F_FST) > 15:
            return st
    except OSError:
        return st
    d = dict(st)
    d["stale"] = 0
    try:
        with open(F_FST, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if "=" not in line:
                    continue
                k, v = line.strip().split("=", 1)
                if k in d and k != "stale":
                    d[k] = int(v) if v.lstrip("-").isdigit() else v
    except OSError:
        pass
    return d


_pets_c = {"p": None, "m": None, "v": []}


def read_pets():
    # pets.txt v2: x,y,bid,lv,mt,voice,weight,height,名字 (名字含逗号→maxsplit=8)
    # 旧版2字段行兼容. mt: bit1=炫彩 bit8=琉璃 双牌=&9. 体重g/身高cm→同种族百分位.
    # 11-27优化: mtime缓存, 文件没动直接返回上次的list(250ms热poll不再全量parse+PETINFO查表);
    # mod重写/重置清文件都会改mtime→自动失效, 语义不变.
    try:
        mt = os.path.getmtime(F_PETS)
    except OSError:
        return []
    if mt == _pets_c["m"] and _pets_c["p"] == F_PETS:
        return _pets_c["v"]
    pets = []
    try:
        with open(F_PETS, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if "," not in line:
                    continue
                parts = line.split(",", 8)
                if len(parts) < 2:
                    continue
                try:
                    x, y = int(parts[0]), int(parts[1])
                except ValueError:
                    continue
                p = {"x": x, "y": y, "bid": 0, "lv": 0, "mt": 0,
                     "voice": 0, "w": 0, "h": 0, "name": ""}
                if len(parts) >= 9:
                    try:
                        p["bid"] = int(parts[2])
                        p["lv"] = int(parts[3])
                        p["mt"] = int(parts[4])
                        p["voice"] = int(parts[5])
                        p["w"] = int(parts[6])
                        p["h"] = int(parts[7])
                    except ValueError:
                        pass
                    p["name"] = parts[8]
                info = PETINFO.get(str(p["bid"]))
                p["stem"] = info[0] if info else ""
                p["wpct"] = p["hpct"] = None
                p["big"] = p["small"] = False
                if info and p["w"] > 0 and info[2] > info[1]:
                    v = (p["w"] - info[1]) / (info[2] - info[1]) * 100
                    if 0 <= v <= 100:
                        p["wpct"] = round(v)
                std = PET_SIZE_STD.get(str(p["bid"]))
                if std and p["w"] > 0:
                    p["small"] = p["w"] <= std[0]
                    p["big"] = p["w"] >= std[1]
                if info and p["h"] > 0 and info[4] > info[3]:
                    v = (p["h"] - info[3]) / (info[4] - info[3]) * 100
                    if 0 <= v <= 100:
                        p["hpct"] = round(v)
                pets.append(p)
    except (OSError, ValueError):
        pass
    _pets_c["v"] = pets
    _pets_c["m"] = mt
    _pets_c["p"] = F_PETS
    return pets


def read_radius():
    try:
        with open(os.path.join(DATA, "config.txt"), "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if "radius" in line and "=" in line:
                    return int(line.split("=")[1].strip().split()[0])
    except (OSError, ValueError):
        pass
    return 3000


def read_knights():
    # knights.txt="total,big,small|口味段" 当前场景奇遇道具计数, mod每0.6s重写
    try:
        age = time.time() - os.path.getmtime(F_KN)
        with open(F_KN, "r", encoding="utf-8", errors="replace") as f:
            main_seg, _, flav_seg = f.read().strip().partition("|")
            parts = main_seg.split(",")
        if len(parts) == 3:
            fl = {}
            for seg in flav_seg.split(","):
                if "=" in seg:
                    k2, v2 = seg.rsplit("=", 1)
                    try:
                        fl[k2] = int(v2)
                    except ValueError:
                        pass
            r = {"total": int(parts[0]), "big": int(parts[1]), "small": int(parts[2]), "flavors": fl}
            if age > 8:
                r["stale"] = True
            return r
    except (OSError, ValueError):
        pass
    return {"total": 0, "big": 0, "small": 0, "stale": True}


def read_reserve():
    # reserve_status.txt ChessSweep每1s重写: 首行on=N, 其后"名字|性格|预留N|命中0/1[|追加判据摘要]"
    # (v4.7 预留状态浮窗数据源; mod未跑=文件缺失→None, 网页显示"mod未上报")
    try:
        with open(os.path.join(DATA, "reserve_status.txt"), "r",
                  encoding="utf-8", errors="replace") as f:
            lines = [l.strip() for l in f if l.strip()]
        if not lines or not lines[0].startswith("on="):
            return None
        on = 1 if lines[0] == "on=1" else 0
        rules = []
        for l in lines[1:]:
            p = l.split("|")
            if len(p) >= 4:
                try:
                    row = [p[0], p[1], int(p[2]), 1 if p[3] == "1" else 0]
                    if len(p) > 4 and p[4]:
                        row.append(p[4])
                    rules.append(row)
                except ValueError:
                    pass
        return {"on": on, "rules": rules}
    except OSError:
        return None


HUNT_PATH = os.path.join(DATA, "hunt.jsonl")


def read_hunt(off):
    # hunt.jsonl 增量读: ?off=字节偏移 → {"off":新偏移,"app":新字节} (网页端逐行JSON解析)
    # off>文件大小=文件被/huntclr清过 → 回0; 尾部半行由网页端 pend 缓冲兜底
    try:
        sz = os.path.getsize(HUNT_PATH)
        if off > sz:
            off = 0
        with open(HUNT_PATH, "rb") as f:
            f.seek(off)
            b = f.read()
        return b.decode("utf-8", "replace"), off + len(b)
    except OSError:
        return "", 0


_people_c = {"p": None, "m": None, "v": []}


def read_people():
    # people.txt 行="uid\t名\t友?\tx\ty" 绝对cm (mod write_people, 出大世界=空文件)
    # 11-27优化: mtime缓存(同read_pets), 热poll省掉重复parse.
    # 12-06: 新鲜度跟live.txt走(>15s=游戏关/主菜单tick停→people清空), 防退出世界后
    # 残留玩家列表继续显示"多人"(用户报障); me.txt同款口径.
    try:
        if time.time() - os.path.getmtime(F_LIVE) > 15:
            return []
    except OSError:
        return []
    try:
        mt = os.path.getmtime(F_PEOPLE)
    except OSError:
        return []
    if mt == _people_c["m"] and _people_c["p"] == F_PEOPLE:
        return _people_c["v"]
    out = []
    try:
        with open(F_PEOPLE, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                parts = line.rstrip("\r\n").split("\t", 4)
                if len(parts) != 5:
                    continue
                try:
                    out.append({"uid": parts[0], "name": parts[1],
                                "fr": parts[2] == "1",
                                "x": int(parts[3]), "y": int(parts[4])})
                except ValueError:
                    pass
    except OSError:
        pass
    _people_c["v"] = out
    _people_c["m"] = mt
    _people_c["p"] = F_PEOPLE
    return out


def read_me():
    # me.txt 单行"名\tuid\t队友uin\tholding"(ExploreMap write_me); 队友uin=0=单人.
    # team 12-01晚新口径=牵手伙伴uin 或 同房间好友uin(不必签手); holding=1=真牵手
    # (左下角"牵手"行专用, 组队≠牵手两语义分离).
    # ★新鲜度跟live.txt走而非me.txt自身: write_me内容去重只在变化时写, mtime会假stale
    # (12-01实测"组队信息显示一下就没了"); write_live每帧无条件覆写=同一mod的活心跳.
    stale = {"name": "", "uid": "", "team": 0, "holding": 0, "owner": 0}
    try:
        if time.time() - os.path.getmtime(F_LIVE) > 15:
            return stale
    except OSError:
        return stale
    out = dict(stale)
    try:
        with open(F_ME, "r", encoding="utf-8", errors="replace") as f:
            parts = f.read().strip().split("\t")
        if len(parts) >= 2:
            out["name"] = parts[0]
            out["uid"] = parts[1]
            out["team"] = int(parts[2]) if len(parts) >= 3 and parts[2].lstrip("-").isdigit() else 0
            out["holding"] = 1 if len(parts) >= 4 and parts[3] == "1" else 0
            # 第5列owner=online_visit_owner(房主uin; 0/自己=我是房主; 12-06)
            out["owner"] = (int(parts[4])
                            if len(parts) >= 5 and parts[4].lstrip("-").isdigit() else 0)
    except (OSError, ValueError):
        pass
    return out


def read_dice():
    # dice.txt 首行"npcs=N"+每行"词条名=累计次数"(次数降序)
    out = {"npcs": 0, "faces": []}
    try:
        with open(F_DICE, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if line.startswith("npcs="):
                    out["npcs"] = int(line[5:])
                elif "=" in line:
                    name, cnt = line.rsplit("=", 1)
                    try:
                        out["faces"].append([name, int(cnt)])
                    except ValueError:
                        pass
    except OSError:
        pass
    return out


# +属性饼: 按捕捉历史的性格统计"性格加成的属性"分布. 维度顺序=用户指定
# 生命/速度/物防/魔防/物攻/魔攻; 性格positive_effect数值枚举实证=Enum.AttributeType
# AT_*_PERCENT 79生命/80物攻/81魔攻/82物防/83魔防/84速度(Data__Config__Enum:2186).
# "平和"有两名共用条目, 用户确认取+生命的那个(id31: 生命+/速度-).
NATURE_PLUS = {"大胆": "物攻", "固执": "物攻", "调皮": "物攻", "勇敢": "物攻",
               "逞强": "物攻", "稳重": "物防", "天真": "物防", "懒散": "物防",
               "悠闲": "物防", "坦率": "物防", "聪明": "魔攻", "专注": "魔攻",
               "偏执": "魔攻", "冷静": "魔攻", "理性": "魔攻", "警惕": "魔防",
               "温顺": "魔防", "害羞": "魔防", "慎重": "魔防", "焦虑": "魔防",
               "胆小": "速度", "急躁": "速度", "开朗": "速度", "莽撞": "速度",
               "热情": "速度", "沉默": "生命", "忧郁": "生命", "粗心": "生命",
               "踏实": "生命", "平和": "生命"}
NAT_DIMS = ["生命", "速度", "物防", "魔防", "物攻", "魔攻"]


def natplus_pie(natures):
    idx = {d: i for i, d in enumerate(NAT_DIMS)}
    tot = [0] * 6
    for name, cnt in natures.items():
        d = NATURE_PLUS.get(name)
        if d:
            tot[idx[d]] += cnt
    return {"dims": NAT_DIMS, "vals": tot}


# ---------------- 统计汇总 ----------------
RE_PRE = re.compile(r"\]\s*\S*\s*捕捉\s+(\S+)\s+Lv(\d+)")
RE_TIME = re.compile(r"^\[([\d\-]+ [\d:]+)")
RE_SETTLE = re.compile(
    r"性格=(\S+)\s+变异=(\d+)\s+血=\d+\s+(公|母)\s+[\d.]+m\s+[\d.]+kg\s+声[+-]?\d+\s+特性:(\S+)")
RE_GITEM = re.compile(r"^\s*[\d:]+\s+([+-])(\d+)\s+(.+?)\s*\(\d+\)\s*$")


def read_stats():
    catch = {"ok": 0, "attempts": 0, "shiny": 0, "species": {}, "natures": {},
             "abilities": {}, "genders": {}, "recent": []}
    pending = None
    try:
        with open(F_CATCH, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if "预分类" in line:
                    catch["attempts"] += 1
                    m = RE_PRE.search(line)
                    t = RE_TIME.match(line)
                    if m:
                        pending = {"t": t.group(1) if t else "",
                                   "sp": m.group(1), "lv": m.group(2)}
                elif "结算" in line:
                    catch["ok"] += 1
                    mv = re.search(r"变异=(\d+)", line)
                    var = int(mv.group(1)) if mv else 0
                    if var > 0:
                        catch["shiny"] += 1
                    sp = pending["sp"] if pending else "?"
                    catch["species"][sp] = catch["species"].get(sp, 0) + 1
                    m = RE_SETTLE.search(line)
                    nm = m.group(1) if m else "?"
                    catch["natures"][nm] = catch["natures"].get(nm, 0) + 1
                    if m:
                        ab = m.group(4)
                        catch["abilities"][ab] = catch["abilities"].get(ab, 0) + 1
                        gd = m.group(3)
                        catch["genders"][gd] = catch["genders"].get(gd, 0) + 1
                    catch["recent"].append([
                        pending["t"] if pending else "", sp,
                        pending["lv"] if pending else "?",
                        nm, var, m.group(3) if m else "?", m.group(4) if m else "无"])
    except OSError:
        pass
    catch["recent"] = catch["recent"][-12:]
    gather = {"sessions": 0, "items": {}}
    try:
        with open(F_GATHER, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if "====" in line and "会话" in line:
                    gather["sessions"] += 1
                    continue
                m = RE_GITEM.match(line)
                if not m:
                    continue
                name = m.group(3).strip()
                if "球" in name:  # 用户指令11-11: 采集汇总屏蔽所有球
                    continue
                n = int(m.group(2))
                if m.group(1) == "-":
                    n = -n
                it = gather["items"].setdefault(name, [0, 0])
                it[0] += 1
                it[1] += n
    except OSError:
        pass
    # 用户指令11-11: x系粉尘→"粉尘"父节点树状, x龙龙骰→"龙龙骰"父节点树状, 其余平铺
    flat, grouped = [], {}
    for name, (cnt, qty) in gather["items"].items():
        base = re.sub(r"\(\d+\)$", "", name)
        gname = ("龙龙骰" if "龙龙骰" in base else "粉尘" if "粉尘" in base else None)
        if gname:
            grouped.setdefault(gname, []).append([base, cnt, qty])
        else:
            flat.append([name, cnt, qty])
    flat.sort(key=lambda e: -e[2])
    glist = [[gn, sum(e[2] for e in ch), sorted(ch, key=lambda e: -e[2])]
             for gn, ch in grouped.items()]
    glist.sort(key=lambda e: -e[1])
    gather["items"] = flat
    gather["groups"] = glist
    return {"catch": catch, "gather": gather, "knights": read_knights(),
            "dice": {"npcs": 0, "faces": []} if reset_pending() else read_dice(),
            "natplus": natplus_pie(catch["natures"]),
            "friend": read_friend_state()}


# ---------------- mod配置 (原RocoModConfig功能) ----------------
KEY_RE = re.compile(r"^(\s*)([A-Za-z0-9_]+)(\s*=\s*)(.*)$")
AIM_KEYS = {"miss", "autoon", "gap", "charge", "hit_stop", "clean_polluted", "range", "penetrate"}
AIM_DROP = {"auto", "dice_limit", "dice_link"}  # v47.21 auto废弃+11-15骰联动退役, 读入即丢保存即删
SCHEMA_KEYS = {
    "ChessSweep.txt": {"balls", "auto_dice", "dice_wu", "dice_qi", "dice_order",
                       "dice_pick", "dice_clear",
                       "nature_hit", "nature_act", "nature_skip_n", "engage_to",
                       "battle_to", "dice_gate_grace", "engage_delay",
                       "mutate_delay", "catch_delay",
                       "reserve_on", "reserve", "act_qs", "act_wr", "act_ys", "act_pt",
                       "act_normal", "sweep_kinds"},
    "FlowerSweep.txt": {"escape_shiny", "max_catch", "pace"},
    "UidText.txt": {"uid_text"},
    "RemoteShop.txt": {"ball", "shop_id", "goods_id", "num", "token"},
    "FriendAFK.txt": {"pace", "cancel_delay", "follow_fight", "follow_flee",
                      "shell_juneng", "escape_to"},
}


def split_value(v):
    i = v.find("#")
    if i >= 0:
        return v[:i].rstrip(), v[i:]
    return v.rstrip(), ""


def read_cfg_all(uid=None):
    # uid=显式指定(uid选择器) → rocomods/<uid>/config; 缺省=CFGDIR(跟随ACTIVE_ROOT)
    cfgdir = os.path.join(ROCOROOT, uid, "config") if uid else CFGDIR
    out = {}
    for fname in ["AimFilter.txt"] + list(SCHEMA_KEYS):
        path = os.path.join(cfgdir, fname)
        known = AIM_KEYS if fname == "AimFilter.txt" else SCHEMA_KEYS[fname]
        entry = {"exists": os.path.isfile(path), "keys": {}, "present": {}}
        if fname == "AimFilter.txt":
            entry["rest"] = ""
            entry["miss_idx"] = None
        if entry["exists"]:
            rest, idx = [], 0
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    for line in f.read().splitlines():
                        idx += 1
                        m = KEY_RE.match(line)
                        if m and m.group(2) in known:
                            k = m.group(2)
                            entry["keys"][k] = split_value(m.group(4))[0].strip()
                            entry["present"][k] = True
                            if k == "miss" and fname == "AimFilter.txt":
                                entry["miss_idx"] = idx - 1
                        elif m and m.group(2) in AIM_DROP:
                            continue
                        elif fname == "AimFilter.txt":
                            rest.append(line)
            except OSError:
                entry["exists"] = False
            if fname == "AimFilter.txt":
                entry["rest"] = "\n".join(rest)
        out[fname] = entry
    return {"files": out}


def _write_lines(path, lines):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def save_schema_cfg(fname, updates, uid=None):
    """schema键行内原位替换(保留行内#注释); 文件里没有的键追加到文件尾. 未知键不动."""
    # uid=显式指定(uid选择器) → rocomods/<uid>/config; 缺省=CFGDIR(跟随ACTIVE_ROOT)
    cfgdir = os.path.join(ROCOROOT, uid, "config") if uid else CFGDIR
    try:
        os.makedirs(cfgdir, exist_ok=True)
    except OSError:
        pass
    path = os.path.join(cfgdir, fname)
    if os.path.isfile(path):
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    else:
        lines = []
    seen = set()
    for i, line in enumerate(lines):
        m = KEY_RE.match(line)
        if m and m.group(2) in updates:
            k = m.group(2)
            _v, comment = split_value(m.group(4))
            lines[i] = "%s%s%s%s  %s" % (m.group(1), k, m.group(3), updates[k], comment)
            lines[i] = lines[i].rstrip()
            seen.add(k)
    for k, v in updates.items():
        if k not in seen:
            lines.append("%s=%s" % (k, v))
    _write_lines(path, lines)
    return None


def write_remote_shop(d):
    """远程购买: 写 RemoteShop.txt. ball/num/shop_id/goods_id + token=当前毫秒(变化触发)"""
    ball = str(d.get("ball", "")).strip()
    num = str(d.get("num", "1")).strip()
    shop_id = str(d.get("shop_id", "")).strip()
    goods_id = str(d.get("goods_id", "")).strip()
    for label, val in (("ball", ball), ("shop_id", shop_id), ("goods_id", goods_id)):
        if val and not val.isdigit():
            return "%s 要数字, 现在是: %r" % (label, val)
    if num:
        if not num.isdigit() or int(num) <= 0:
            return "num 要正整数, 现在是: %r" % num
    else:
        num = "1"
    if not ball and not (shop_id and goods_id):
        return "要填 ball(球ID) 或 shop_id+goods_id"
    return save_schema_cfg("RemoteShop.txt", {
        "ball": ball, "num": num, "shop_id": shop_id, "goods_id": goods_id,
        "token": "%d" % int(time.time() * 1000),
    })


def _num_ok(s):
    if "-" in s:
        a, b = s.split("-", 1)
        return a.isdigit() and b.isdigit()
    return s.isdigit()


def save_aim_cfg(d):
    """AimFilter 结构化保存, 语义同旧RocoModConfig AimTab:
    文件重建 = rest(筛选名等非键行) + miss插回原位 + 偏离默认的键依次跟在后面;
    autoon只开才落行, clean_polluted只关才落行(缺行=开), range空=不落行(缺行=55米),
    auto废弃键丢弃."""
    path = os.path.join(CFGDIR, "AimFilter.txt")
    if not os.path.isfile(path):
        return "配置文件不存在: AimFilter.txt"
    miss = str(d.get("miss", "")).strip()
    charge = str(d.get("charge", "")).strip()
    gap = str(d.get("gap", "")).strip()
    hit_stop = str(d.get("hit_stop", "")).strip()
    rng = str(d.get("range", "")).strip()
    for label, val in (("miss", miss), ("charge", charge), ("gap", gap)):
        if val and val != "0" and not _num_ok(val):
            return "%s 要数字或区间(如 10-23), 现在是: %r" % (label, val)
    if hit_stop and not hit_stop.isdigit():
        return "hit_stop 要球数(空/0=不限), 现在是: %r" % hit_stop
    if rng:
        try:
            rf = float(rng)
        except ValueError:
            return "range 要数字(米, 5-100), 现在是: %r" % rng
        rng = "%g" % max(5, min(100, rf))
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        raw = f.read().splitlines()
    miss_idx, rest = len(raw), []
    for line in raw:
        m = KEY_RE.match(line)
        if m and m.group(2) in AIM_KEYS:
            if m.group(2) == "miss":
                miss_idx = len(rest)  # rest坐标系里的插入位
        elif m and m.group(2) in AIM_DROP:
            continue
        else:
            rest.append(line)
    rest = [l for l in str(d.get("rest", "")).replace("\r\n", "\n").split("\n")]
    while rest and rest[-1].strip() == "":
        rest.pop()
    lines = list(rest)
    idx = min(miss_idx, len(lines))
    lines.insert(idx, "miss=%s" % miss)
    extra = 0
    if d.get("autoon"):
        lines.insert(idx + 1 + extra, "autoon=1")
        extra += 1
    if not d.get("clean_on", True):
        lines.insert(idx + 1 + extra, "clean_polluted=0")
        extra += 1
    if d.get("penetrate") is False:  # v55 穿透缺行=开(与Lua默认一致)
        lines.insert(idx + 1 + extra, "penetrate=0")
        extra += 1
    if hit_stop and hit_stop != "0":
        lines.insert(idx + 1 + extra, "hit_stop=%s" % hit_stop)
        extra += 1
    if charge and charge != "0":
        lines.insert(idx + 1 + extra, "charge=%s" % charge)
        extra += 1
    if gap:
        lines.insert(idx + 1 + extra, "gap=%s" % gap)
        extra += 1
    if rng:
        lines.insert(idx + 1 + extra, "range=%s" % rng)
        extra += 1
    _write_lines(path, lines)
    return None


_AIM_RANGE = {"p": None, "mt": None, "cm": 5500}


def aim_range_cm():
    """AimFilter.txt range=米 → cm (mtime缓存); 缺行/文件缺=5500, 与Lua同钳5~100米."""
    path = os.path.join(CFGDIR, "AimFilter.txt")
    try:
        mt = os.path.getmtime(path)
    except OSError:
        return 5500
    if _AIM_RANGE["mt"] != mt or _AIM_RANGE["p"] != path:
        cm = 5500
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                for line in f.read().splitlines():
                    m = KEY_RE.match(line)
                    if m and m.group(2) == "range":
                        try:
                            cm = int(float(m.group(4).split("#")[0].strip()) * 100)
                        except ValueError:
                            pass
                        break
        except OSError:
            pass
        _AIM_RANGE["p"], _AIM_RANGE["mt"], _AIM_RANGE["cm"] = path, mt, max(500, min(10000, cm))
    return _AIM_RANGE["cm"]


def game_dirs():
    # [多客户端] 绑定的全部游戏根目录 (F_GAMEDIR 每行一个; 旧单行文件天然兼容).
    # 只返回真实绑定过的条目(不做兜底) — 网页"强制绑定"判定依据 bound=bool(game_dirs())
    out = []
    try:
        with open(F_GAMEDIR, encoding="utf-8") as f:
            for ln in f.read().splitlines():
                p = ln.strip().strip('"')
                if p and p not in out:
                    out.append(p)
    except OSError:
        pass
    return out


def game_dirs_for(uid=None):
    """[多开v2] uid专属游戏目录绑定(rocomods/<uid>/gamedir.txt); 该uid未单独绑定时回落全局绑定"""
    if uid:
        f = os.path.join(ROCOROOT, uid, "gamedir.txt")
        out = []
        try:
            with open(f, encoding="utf-8") as fh:
                for ln in fh.read().splitlines():
                    p = ln.strip().strip('"')
                    if p and p not in out:
                        out.append(p)
        except OSError:
            pass
        if out:
            return out
    return game_dirs()


def _write_gamedirs(lst, path=None):
    path = path or F_GAMEDIR
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lst) + ("\n" if lst else ""))


def game_dir():
    ds = game_dirs()
    if ds and os.path.isdir(ds[0]):
        return ds[0]
    return r"F:\WeGameApps\rail_apps\洛克王国：世界(2002304)"


def game_mods_dir():
    return os.path.join(game_dir(), "Win64", "NRC", "Content", "Paks", "mods")


def read_curuid():
    # 当前活跃客户端: pending_uid.txt="uid\t名字" (loader登录后写); 名字映射=uid_name.txt
    # list=全部已见uid(网页配置tab的uid选择器); ACTIVE_ROOT 兜底=共享树时 uid=None
    uid = name = None
    lst = []
    try:
        with open(os.path.join(ROCOROOT, "uid_name.txt"), "r", encoding="utf-8", errors="replace") as f:
            for ln in f.read().splitlines():
                u2, _, n2 = ln.partition("\t")
                if u2 and n2.strip():
                    lst.append([u2, n2.strip()])
    except OSError:
        pass
    try:
        with open(os.path.join(ROCOROOT, "pending_uid.txt"), "r", encoding="utf-8", errors="replace") as f:
            uid, _, nm = f.read().strip().partition("\t")
            uid = uid.strip() or None
            nm = nm.strip()
    except OSError:
        nm = None
    if uid:
        name = nm or next((n for u, n in lst if u == uid), uid)
    return {"uid": uid, "name": name, "list": lst}


def _seed_fallback_config():
    """[多开v2] example/config = 登录前兜底配置(=新uid迁移模板), exe启动播种.
    优先旧根rocomods/config(真实调, 历史机器) → exe内嵌cfg快照(全新机器); 只补缺不覆盖.
    WebSwitches.txt一并纳入(开关按uid隔离后, example/config是登录前+新uid的家);
    旧根级共享文件rocomods/WebSwitches.txt(12-31曾短暂上移)一次性迁入后删除."""
    try:
        os.makedirs(CFGDIR, exist_ok=True)
    except OSError:
        return
    websw = os.path.join(CFGDIR, "WebSwitches.txt")
    if not os.path.isfile(websw):
        old_shared = os.path.join(ROCOROOT, "WebSwitches.txt")
        try:
            if os.path.isfile(old_shared):
                shutil.copyfile(old_shared, websw)
                os.remove(old_shared)  # 已被uid隔离取代, 根级不再保留
        except OSError:
            pass
    srcs = []
    legacy = os.path.join(ROCOROOT, "config")
    if os.path.isdir(legacy):
        srcs.append(legacy)
    b = os.path.join(_Z, "cfg")
    if os.path.isdir(b):
        srcs.append(b)
    for src in srcs:
        try:
            for fn in os.listdir(src):
                if fn.endswith(".txt"):
                    dst = os.path.join(CFGDIR, fn)
                    if not os.path.isfile(dst):
                        try:
                            shutil.copyfile(os.path.join(src, fn), dst)
                        except OSError:
                            pass
        except OSError:
            pass


def watch_pending_uid():
    # 轮询 pending_uid.txt (loader登录后写): 建目录+迁移旧配置(首见, 源=example模板冻结版,
    # 缺失时回落共享config) +记uid_name.txt + _apply_active_root: 全部数据常量切到该uid
    # → 网页数据源跟随最新登录 (v2多开)
    while True:
        try:
            with open(os.path.join(ROCOROOT, "pending_uid.txt"), "r", encoding="utf-8", errors="replace") as f:
                uid, _, nm = f.read().strip().partition("\t")
            uid = uid.strip()
            if uid:
                ucfg = os.path.join(ROCOROOT, uid, "config")
                os.makedirs(ucfg, exist_ok=True)
                if not os.path.isfile(os.path.join(ucfg, ".migrated")):
                    tmpl = os.path.join(FALLBACK_ROOT, "config")
                    for fn2 in os.listdir(tmpl):
                        if fn2.endswith(".txt"):
                            dst = os.path.join(ucfg, fn2)
                            if not os.path.isfile(dst):
                                shutil.copyfile(os.path.join(tmpl, fn2), dst)
                    open(os.path.join(ucfg, ".migrated"), "w").close()
                unm = os.path.join(ROCOROOT, "uid_name.txt")
                lines = []
                if os.path.isfile(unm):
                    with open(unm, "r", encoding="utf-8", errors="replace") as f:
                        lines = [l for l in f.read().splitlines() if l and not l.startswith(uid + "\t")]
                lines.append(uid + "\t" + (nm or uid))
                with open(unm, "w", encoding="utf-8", newline="\n") as f:
                    f.write("\n".join(lines) + "\n")
                _apply_active_root(uid)
        except Exception:
            pass
        time.sleep(2)


def _any_uid_binding():
    """[多开v2] 是否存在任意uid专属游戏绑定(rocomods/<uid>/gamedir.txt) — bound判定纳入"""
    try:
        for d in os.listdir(ROCOROOT):
            if os.path.isdir(os.path.join(ROCOROOT, d)) \
                    and os.path.isfile(os.path.join(ROCOROOT, d, "gamedir.txt")):
                return True
    except OSError:
        pass
    return False


def read_mods(uid=None):
    # 清单=RocoModsManager/mods.json(28项); installed=清单文件在【该uid绑定的全部】游戏mods目录
    # ([多开v2] uid可单独绑定游戏路径(rocomods/<uid>/gamedir.txt), 未绑定回落全局绑定)
    # bound=全局或任一uid绑定存在即可 (12-31修复: 绑定浮层曾写入uid专属文件而全局bound恒空
    # → 每次启动都强制重绑)
    try:
        with open(F_MODSJSON, encoding="utf-8") as f:
            cat = json.load(f)["mods"]
    except (OSError, ValueError, KeyError) as e:
        return {"mods": [], "err": str(e), "gamedir": game_dir_for(uid),
                "gamedirs": game_dirs_for(uid), "bound": bool(game_dirs()) or _any_uid_binding()}
    gds = game_dirs_for(uid) or [game_dir_for(uid)]
    mds = [os.path.join(d, "Win64", "NRC", "Content", "Paks", "mods") for d in gds]
    out = []
    for m in cat:
        files = m.get("files") or []
        out.append({
            "id": m.get("id"), "name": m.get("name"), "tag": m.get("tag"),
            "keys": m.get("keys"), "desc": m.get("desc"),
            "files": files,
            "installed": bool(files) and all(
                os.path.isfile(os.path.join(md, f)) for md in mds for f in files),
            "store": bool(files) and all(
                os.path.isfile(os.path.join(PAKS_DIR, f)) for f in files),
        })
    return {"mods": out, "gamedir": game_dir_for(uid),
            "gamedirs": game_dirs_for(uid), "bound": bool(game_dirs()) or _any_uid_binding()}


def game_dir_for(uid=None):
    ds = game_dirs_for(uid)
    if ds and os.path.isdir(ds[0]):
        return ds[0]
    return game_dir()


def mod_toggle(mid, on, uid=None):
    # 11-10铁律: 只动该mod清单里显式列出的文件, 不碰其它.
    # [多开v2] 对该uid绑定的全部游戏目录逐一执行(未单独绑定=全局绑定); 任一失败=报错但其余照常
    try:
        with open(F_MODSJSON, encoding="utf-8") as f:
            cat = json.load(f)["mods"]
    except (OSError, ValueError, KeyError) as e:
        return "清单读取失败: %s" % e, ""
    ent = next((m for m in cat if m.get("id") == mid), None)
    if not ent:
        return "未知mod: %s" % mid, ""
    files = ent.get("files") or []
    if not files:
        return "该mod无pak清单", ""
    done = []
    excl = []
    errs = []
    for gdp in (game_dirs_for(uid) or [game_dir_for(uid)]):
        gm = os.path.join(gdp, "Win64", "NRC", "Content", "Paks", "mods")
        # WeGame完整性校验会整目录删mods/, 开mod时自建而不是报错(12轮教训)
        try:
            os.makedirs(gm, exist_ok=True)
        except OSError as e:
            errs.append("%s: 不可写 %s" % (os.path.basename(gdp), getattr(e, "strerror", None) or e))
            continue
        if on and ent.get("group"):
            # 同组互斥: 开一个=自动卸同组其它mod的pak(如 全裸mod vs 鞋子模型换空)
            for o in cat:
                if o.get("id") != mid and o.get("group") == ent["group"]:
                    for fn in o.get("files") or []:
                        dst = os.path.join(gm, fn)
                        if os.path.isfile(dst):
                            try:
                                os.remove(dst)
                                excl.append(fn)
                            except OSError:
                                pass
        if on:  # 旧名残留清理(清单retiredFiles, 管理器同款)
            for fn in ent.get("retiredFiles") or []:
                try:
                    old = os.path.join(gm, fn)
                    if os.path.isfile(old):
                        os.remove(old)
                except OSError:
                    pass
        for fn in files:
            dst = os.path.join(gm, fn)
            if on:
                src = os.path.join(PAKS_DIR, fn)
                if not os.path.isfile(src):
                    errs.append("paks库缺文件: %s" % fn)
                    break
                try:
                    shutil.copyfile(src, dst)
                except OSError as e:
                    errs.append("%s: 安装失败 %s: %s" % (os.path.basename(gdp), fn,
                                                        getattr(e, "strerror", None) or e))
            else:
                try:
                    if os.path.isfile(dst):
                        os.remove(dst)
                except OSError as e:
                    errs.append("%s: 卸载失败 %s: %s" % (os.path.basename(gdp), fn,
                                                        getattr(e, "strerror", None) or e))
            done.append(fn)
    if errs:
        return "; ".join(errs), ""
    if excl:
        done.append("(同组互斥已卸载: %s)" % ",".join(excl))
    return "", ",".join(done)


def read_preset():
    try:
        with open(F_PRESET, encoding="utf-8") as f:
            ids = json.load(f)
        return ids if isinstance(ids, list) else []
    except (OSError, ValueError):
        return []


def preset_cfg_count():
    try:
        return len([fn for fn in os.listdir(PSET_CFG) if fn.lower().endswith(".txt")])
    except OSError:
        return 0


def preset_cfg_save():
    n = 0
    try:
        os.makedirs(PSET_CFG, exist_ok=True)
        for fn in os.listdir(CFGDIR):
            if fn.lower().endswith(".txt"):
                shutil.copyfile(os.path.join(CFGDIR, fn), os.path.join(PSET_CFG, fn))
                n += 1
    except OSError:
        pass
    return n


def preset_apply():
    return _apply_modset(set(read_preset()), PSET_CFG)


def _apply_modset(ids, cfg_src):
    mods = read_mods().get("mods", [])
    if not mods:
        return "清单读取失败", 0, [], 0
    changed, errs = 0, []
    for m in mods:
        want = m.get("id") in ids
        if bool(m.get("installed")) != want:
            err, _ok = mod_toggle(m.get("id"), want)
            if err:
                errs.append("%s: %s" % (m.get("name") or m.get("id"), err))
            else:
                changed += 1
    n, cerrs = 0, []
    try:
        for fn in os.listdir(cfg_src):
            if fn.lower().endswith(".txt"):
                shutil.copyfile(os.path.join(cfg_src, fn), os.path.join(CFGDIR, fn))
                n += 1
    except OSError as e:
        cerrs.append("配置恢复: %s" % (getattr(e, "strerror", None) or e))
    return "", changed, errs + cerrs, n


# ---- 常用一键设置·多档案 (DATA/profiles/<名>/{profile.json, cfg/*.txt}) ----
PROFILES_DIR = os.path.join(DATA, "profiles")


def _pname(n):
    n = (n or "").strip()
    if not n or len(n) > 24 or re.search(r'[\/:*?"<>|]', n):
        return None
    return n


def profile_dir(name):
    return os.path.join(PROFILES_DIR, name)


def profile_save(name):
    d = profile_dir(name)
    ids = [m["id"] for m in read_mods().get("mods", []) if m.get("installed")]
    cfgd = os.path.join(d, "cfg")
    errs = []
    try:
        os.makedirs(cfgd, exist_ok=True)
    except OSError as e:
        return "建目录失败: %s" % (getattr(e, "strerror", None) or e), 0, 0
    n = 0
    try:
        for fn in os.listdir(CFGDIR):
            if fn.lower().endswith(".txt"):
                shutil.copyfile(os.path.join(CFGDIR, fn), os.path.join(cfgd, fn))
                n += 1
    except OSError as e:
        errs.append("配置快照: %s" % (getattr(e, "strerror", None) or e))
    try:
        with open(os.path.join(d, "profile.json"), "w", encoding="utf-8") as f:
            json.dump({"mods": ids, "ts": time.time()}, f)
    except OSError as e:
        errs.append("写档案: %s" % e)
    return ("; ".join(errs) if errs else ""), len(ids), n


def profile_load(name):
    try:
        with open(os.path.join(profile_dir(name), "profile.json"), encoding="utf-8") as f:
            j = json.load(f)
        return set(j.get("mods") or []), os.path.join(profile_dir(name), "cfg")
    except (OSError, ValueError):
        return None, None


def profile_apply(name):
    ids, cfg_src = profile_load(name)
    if ids is None:
        return "档案不存在或损坏", 0, [], 0
    return _apply_modset(ids, cfg_src)


def profile_list():
    out = []
    try:
        for nm in os.listdir(PROFILES_DIR):
            pj = os.path.join(PROFILES_DIR, nm, "profile.json")
            if not os.path.isfile(pj):
                continue
            try:
                with open(pj, encoding="utf-8") as f:
                    j = json.load(f)
                cfgd = os.path.join(PROFILES_DIR, nm, "cfg")
                ncfg = len([fn for fn in os.listdir(cfgd)
                            if fn.lower().endswith(".txt")]) if os.path.isdir(cfgd) else 0
                out.append({"name": nm, "ts": j.get("ts") or 0,
                            "nmods": len(j.get("mods") or []), "ncfg": ncfg})
            except (OSError, ValueError):
                continue
    except OSError:
        pass
    out.sort(key=lambda x: -x["ts"])
    return out


def profile_del(name):
    d = profile_dir(name)
    if not os.path.isdir(d):
        return "档案不存在"
    try:
        shutil.rmtree(d)
        return ""
    except OSError as e:
        return "删除失败: %s" % (getattr(e, "strerror", None) or e)


def clean_trees(paths):
    n, total, fails = 0, 0, []
    for p in paths:
        if os.path.isfile(p):
            targets = [p]
        elif os.path.isdir(p):
            targets = []
            for root, _dirs, files in os.walk(p):
                targets += [os.path.join(root, fn) for fn in files]
        else:
            continue
        for fp in targets:
            try:
                total += os.path.getsize(fp)
                os.remove(fp)
                n += 1
            except OSError as e:
                fails.append("%s: %s" % (os.path.basename(fp),
                                         getattr(e, "strerror", None) or e))
    for p in paths:
        if os.path.isdir(p):
            for root, dirs, _files in os.walk(p, topdown=False):
                for dd in dirs:
                    try:
                        os.rmdir(os.path.join(root, dd))
                    except OSError:
                        pass
    return n, total, fails


def data_payload(light):
    # /data 与 /ws 共用组装(11-28 WS化): 读侧全部mtime缓存, 10Hz重建~0.1ms级, 无需再缓存
    live = read_live()
    pend = reset_pending()
    payload = {
        "cur": read_curuid(),
        "cell": 2000,
        "radius": live["radius"] if live["radius"] > 0 else read_radius(),
        "aimrange": aim_range_cm(),
        "player": {} if pend else live,
        "pets": [] if pend else read_pets(),
        "knights": read_knights(),
        "people": [] if pend else read_people(),
        "me": read_me(),
        "fst": read_friend_state(),
        "gather": read_gather(),
        "glive": read_glive(),
        "web": web_sw(),
        "weback": web_ack(),
        "nature": read_nature(),
        "pakheal": {"n": len(_PAK_HEAL["pending"]), "files": _PAK_HEAL["pending"][:8]},
        "update": {"latest": _UPDATE["latest"], "cur": _UPDATE["cur"], "url": _UPDATE["url"]},
        "fpsmon": read_fpsmon(),
        "build": BUILD_ID,
        "sh": slow_sig(),
    }
    if not light:
        payload["cells"] = [] if pend else read_cells()
        payload["reserve"] = read_reserve()
        payload["gcol"] = read_gcol()
    return payload


WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def ws_frame(body):
    # RFC6455 服务端→客户端 text 帧(FIN=1, opcode=1, 无掩码)
    n = len(body)
    if n < 126:
        head = bytes((0x81, n))
    elif n < 65536:
        head = bytes((0x81, 126)) + n.to_bytes(2, "big")
    else:
        head = bytes((0x81, 127)) + n.to_bytes(8, "big")
    return head + body


def ws_serve(conn):
    # 已握手连接的推送循环(11-28): 10Hz推light包, 内容没变降为1s心跳(待机不刷屏).
    # 只发不收: 浏览器close/ping帧不回应也不碍事(localhost), 死连接靠sendall报错
    # ≤200ms发现后退出线程. LAST_SEEN必须在此续命——WS-only页面停掉REST poll,
    # 否则watchdog 15s误判"网页已关"杀服务.
    global LAST_SEEN
    last_body = None
    last_push = 0.0
    try:
        while True:
            body = json.dumps(data_payload(True), separators=(",", ":")).encode("utf-8")
            now = time.time()
            if body != last_body or now - last_push > 1.0:
                conn.sendall(ws_frame(body))
                last_body = body
                last_push = now
                LAST_SEEN = now
            time.sleep(0.1)
    except (OSError, ValueError):
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass


class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body=b"", ctype="text/html; charset=utf-8"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _json(self, obj, code=200):
        self._send(code, json.dumps(obj).encode("utf-8"), "application/json")

    def _body(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            return None
        if not n:
            return {}
        try:
            return json.loads(self.rfile.read(n).decode("utf-8"))
        except ValueError:
            return None

    def do_GET(self):
        p = urlparse(self.path).path
        if p == "/" or p == "/index.html":
            self._send(200, HTML.encode("utf-8"))
        elif p == "/map.jpg":
            vuid = _view_uid(self.path)  # [多开v2] 底图随所选账号(uid树可放自备map.jpg)
            if vuid:
                _push_root(vuid)
            try:
                try:
                    with open(MAP, "rb") as f:  # DATA目录优先(用户自备底图), 内嵌底图兜底
                        self._send(200, f.read(), "image/jpeg")
                except OSError:
                    try:
                        with open(EMBED_MAP, "rb") as f:
                            self._send(200, f.read(), "image/jpeg")
                    except OSError:
                        self._send(404, b"map.jpg missing", "text/plain")
            finally:
                if vuid:
                    _pop_root()
        elif p == "/ws":
            # WS推送(11-28): 页面主数据通道(10Hz, 内容没变1s心跳), REST /data 降级为断线兜底
            key = self.headers.get("Sec-WebSocket-Key")
            if not key:
                self._send(400, b"websocket only", "text/plain")
                return
            acc = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
            self.connection.sendall((
                "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                "Connection: Upgrade\r\nSec-WebSocket-Accept: " + acc + "\r\n\r\n").encode())
            self.close_connection = True
            ws_serve(self.connection)
            return
        elif p == "/data":
            global LAST_SEEN
            LAST_SEEN = time.time()
            # light=1(11-27优化): 250ms热数据 polls 省掉 cells(探索格子6089条=每包几十KB)
            # 与 reserve(仅抽屉用)/gcol(日级)大字段, 这些由1s的pollSlow全量取.
            qu = dict(kv.split("=", 1) for kv in urlparse(self.path).query.split("&") if "=" in kv)
            view_uid = qu.get("uid") or None
            # [多开v2] uid=网页所选账号 → 整包数据/开关状态按该uid工作树读取(临时切根)
            if view_uid:
                _push_root(view_uid)
            try:
                light = "light=1" in urlparse(self.path).query
                body = json.dumps(data_payload(light)).encode("utf-8")
            finally:
                if view_uid:
                    _pop_root()
            self._send(200, body, "application/json")
        elif p == "/avatar.jpg":
            try:
                with open(os.path.join(ASSETS, "avatar.jpg"), "rb") as f:
                    self._send(200, f.read(), "image/jpeg")
            except OSError:
                self._send(404, b"no avatar", "text/plain")
        elif p == "/favicon.ico":
            try:
                with open(FAVICON, "rb") as f:
                    self._send(200, f.read(), "image/x-icon")
            except OSError:
                self._send(404, b"no icon", "text/plain")
        elif p == "/stats":
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                self._json(read_stats())
            finally:
                if vuid:
                    _pop_root()
        elif p == "/pet.png":
            q = urlparse(self.path).query
            kv = dict(x.split("=", 1) for x in q.split("&") if "=" in x)
            stem = kv.get("s", "")
            pid = kv.get("i", "")
            if re.fullmatch(r"[0-9]{1,10}", pid or ""):
                v = PETINFO.get(pid)  # 种族id→icon_stem(战斗性格条图标列直查)
                if v and v[0]:
                    stem = str(v[0])
            if not re.fullmatch(r"[a-z0-9_]{1,64}", stem) \
                    or not os.path.isfile(os.path.join(ICONDIR, stem + ".png")):
                self._send(404, b"no icon", "text/plain")
                return
            with open(os.path.join(ICONDIR, stem + ".png"), "rb") as f:
                self._send(200, f.read(), "image/png")
        elif p == "/gi.png":  # 采集图标(gathericons/<iconid>.png, 可选资源, 缺失则404)
            q = urlparse(self.path).query
            iid = dict(kv.split("=", 1) for kv in q.split("&") if "=" in kv).get("s", "")
            if not re.fullmatch(r"[0-9]{1,8}", iid) \
                    or not os.path.isfile(os.path.join(GICONDIR, iid + ".png")):
                self._send(404, b"no icon", "text/plain")
                return
            with open(os.path.join(GICONDIR, iid + ".png"), "rb") as f:
                self._send(200, f.read(), "image/png")
        elif p == "/nk.png":  # 形态/牌子标记图标(naturemarks/<名>.png, 可选资源, 缺失则404)
            q = urlparse(self.path).query
            nid = dict(kv.split("=", 1) for kv in q.split("&") if "=" in kv).get("n", "")
            if not re.fullmatch(r"[a-z]{1,8}", nid) \
                    or not os.path.isfile(os.path.join(NMARKDIR, nid + ".png")):
                self._send(404, b"no icon", "text/plain")
                return
            with open(os.path.join(NMARKDIR, nid + ".png"), "rb") as f:
                self._send(200, f.read(), "image/png")
        elif p == "/owls.json":  # 眠枭庇护所静态点位+果实精灵池(build_owls.py 生成, 内嵌exe)
            try:
                with open(OWLS_JSON, "rb") as f:
                    self._send(200, f.read(), "application/json")
            except OSError:
                self._send(404, b"no owls", "text/plain")
        elif p == "/owl/live":  # 庇护所现状(OwlTeleport.lua → live.json)
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                self._json(read_owl_live())
            finally:
                if vuid:
                    _pop_root()
        elif p == "/owl/tpresult":  # 传送回执(OwlTeleport.lua → tp_result.json)
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                try:
                    with open(F_OWLTR, "r", encoding="utf-8") as f:
                        self._json(json.load(f))
                except (OSError, ValueError):
                    self._json({})
            finally:
                if vuid:
                    _pop_root()
        elif p == "/gmap.json":  # model_conf→icon/类型 + icon名(构建期gather_map.json)
            try:
                with open(GATHER_JSON, "rb") as f:
                    self._send(200, f.read(), "application/json")
            except OSError:
                self._send(404, b"no map", "text/plain")
        elif p == "/alert.mp3":
            try:
                with open(ALERT_MP3, "rb") as f:
                    self._send(200, f.read(), "audio/mpeg")
            except OSError:
                self._send(404, b"no audio", "text/plain")
        elif p == "/cfg":
            qu = dict(kv.split("=", 1) for kv in urlparse(self.path).query.split("&") if "=" in kv)
            self._json(read_cfg_all(qu.get("uid") or None))
        elif p == "/evo":  # 名字→整条进化链(自瞄筛选页点周围精灵用)
            q = dict(kv.split("=", 1) for kv in urlparse(self.path).query.split("&")
                     if "=" in kv)
            ch = evo_chain(unquote(q.get("name", "")))
            self._json(ch or {"chain": [], "root": "", "stem": ""})
        elif p == "/petw":  # 名字→最低进化链根形态体重范围kg(预留规则行参考; 12-03)
            q = dict(kv.split("=", 1) for kv in urlparse(self.path).query.split("&")
                     if "=" in kv)
            nm = unquote(q.get("name", ""))
            ch = evo_chain(nm)
            root = (ch or {}).get("root", "")
            std = None
            if root:
                for pid, v in PETINFO.items():
                    if v[5] == root and pid in PET_SIZE_STD:
                        std = PET_SIZE_STD[pid]
                        break
            if std is not None:
                # 以此为准: 精灵图鉴体型标准.csv 的整克有效阈值(2%/98% 线)
                wl, wg, wlo, whi = std
                self._json({"ok": 1, "root": root,
                            "wlo": round(wlo / 1000.0, 3), "whi": round(whi / 1000.0, 3),
                            "wg": round(wg / 1000.0, 3),
                            "wl": round(wl / 1000.0, 3)})
            else:
                self._json({"ok": 0, "root": root})
        elif p == "/bag":  # 精灵背包: Lua快照+上次放生结果(管理页「我的精灵背包」)
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                self._json(read_bag())
            finally:
                if vuid:
                    _pop_root()
        elif p == "/bag/auto":  # 容量自动放生规则(网页写, Lua每10s读并执行)
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                try:
                    with open(F_BAGAUTO, "r", encoding="utf-8") as f:
                        self._json(json.load(f))
                except (OSError, ValueError):
                    self._json({"rules": []})
            finally:
                if vuid:
                    _pop_root()
        elif p == "/xg":  # 立绘webp(Desktop/rocomods/xgart, 用户自备)
            q = dict(kv.split("=", 1) for kv in urlparse(self.path).query.split("&")
                     if "=" in kv)
            stem = unquote(q.get("s", ""))
            if not re.fullmatch(r"[a-z0-9_]{1,64}", stem) \
                    or not os.path.isfile(os.path.join(XGART, stem + ".webp")):
                self._send(404, b"no art", "text/plain")
                return
            with open(os.path.join(XGART, stem + ".webp"), "rb") as f:
                self._send(200, f.read(), "image/webp")
        elif p == "/hunt":
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                try:
                    off = int(dict(kv.split("=", 1) for kv in urlparse(self.path).query.split("&")
                                   if "=" in kv).get("off", "0"))
                except ValueError:
                    off = 0
                app, new_off = read_hunt(max(0, off))
                self._json({"off": new_off, "app": app})
            finally:
                if vuid:
                    _pop_root()
        elif p == "/curuid":
            self._json(read_curuid())
        elif p == "/mods":
            self._json(read_mods(_view_uid(self.path)))
        elif p == "/preset":
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                ids = read_preset()
                self._json({"has": bool(ids), "ids": ids, "cfg": preset_cfg_count()})
            finally:
                if vuid:
                    _pop_root()
        elif p == "/profiles":
            self._json({"profiles": profile_list()})
        else:
            self._send(404, b"not found", "text/plain")

    def do_POST(self):
        p = urlparse(self.path).path
        if p == "/reset":
            trigger_reset()
            self._send(200, b"ok", "text/plain")
        elif p == "/cfg":
            d = self._body()
            if not isinstance(d, dict) or d.get("file") not in SCHEMA_KEYS \
                    or not isinstance(d.get("set"), dict):
                self._json({"err": "bad request"}, 400)
                return
            err = save_schema_cfg(d["file"], {str(k): str(v) for k, v in d["set"].items()}, d.get("uid"))
            self._json({"err": err}, 400 if err else 200)
        elif p == "/shopbuy":  # 远程购买: 写 RemoteShop.txt(ball/num/shop_id/goods_id + token)
            d = self._body() or {}
            vuid = d.get("uid") or None
            if vuid:
                _push_root(vuid)
            try:
                err = write_remote_shop(d)
            finally:
                if vuid:
                    _pop_root()
            self._json({"err": err}, 400 if err else 200)
        elif p == "/huntclr":  # 清空狩猎统计(截断hunt.jsonl; 网页端同时重置本地状态)
            vuid = _view_uid(self.path)
            if vuid:
                _push_root(vuid)
            try:
                try:
                    with open(HUNT_PATH, "w", encoding="utf-8"):
                        pass
                except OSError:
                    pass
            finally:
                if vuid:
                    _pop_root()
            self._send(200, b"ok", "text/plain")
        elif p == "/owl/tp":  # 眠枭庇护所快捷传送: 写tp_cmd.json(cid+兜底entry), OwlTeleport.lua单消费
            d = self._body() or {}
            err = owl_tp(d.get("cid"), d.get("wm"), d.get("entry"))
            self._json({"err": err} if err else {"ok": 1}, 400 if err else 200)
        elif p == "/jserr":  # 网页JS异常落盘(rAF冻结取证)
            try:
                msg = self.rfile.read(int(self.headers.get("Content-Length", 0)))[:400]
                with open(os.path.join(DATA, "jserr.log"), "a", encoding="utf-8") as f:
                    f.write(time.strftime("%m-%d %H:%M:%S ") + msg.decode("utf-8", "replace") + "\n")
            except Exception:
                pass
            self._send(200, b"ok", "text/plain")
        elif p == "/cfg/web":  # 网页开关组: 写WebSwitches.txt(按uid隔离), 各mod Lua ~1秒读并施加
            d = self._body() or {}
            view_uid = d.get("uid") or None  # [多开v2] 写所选账号的开关(缺省=活跃客户端)
            if view_uid:
                _push_root(view_uid)
            try:  # 11-27: 全部POST落config/webpost.log(排障"点了开关没生效"用)
                with open(os.path.join(CFGDIR, "webpost.log"), "a", encoding="utf-8") as _f:
                    _f.write("%s web %s\n" % (time.strftime("%H:%M:%S"), json.dumps(d, ensure_ascii=False)))
            except OSError:
                pass
            upd = {}
            for k in WEB_KEYS:
                if k in d and d[k] in (0, 1, True, False):
                    upd[k] = 1 if d[k] else 0
            if "home_run" in d:
                upd["home_run"] = int(time.time())
            if "give_gid" in d:
                try:
                    upd["give_gid"] = str(int(d["give_gid"]))
                    upd["give_run"] = int(time.time())
                except (TypeError, ValueError):
                    if view_uid:
                        _pop_root()
                    self._json({"err": "bad gid"}, 400)
                    return
            if not upd:
                if view_uid:
                    _pop_root()
                self._json({"err": "bad request"}, 400)
                return
            try:
                write_web_switch(upd)
            except OSError as e:
                self._json({"err": str(e)}, 500)
                if view_uid:
                    _pop_root()
                return
            if view_uid:
                _pop_root()
            self._json({"err": ""})
        elif p == "/cfg/fps":  # bgfps=后台帧数设定 / bgw=网页焦点(1=网页聚焦=游戏当后台)
            # FPSMonitor读bgfps/bgw施加t.MaxFPS+t.IdleWhenNotForeground
            d = self._body() or {}
            try:
                n = int(d.get("bgfps"))
            except (TypeError, ValueError):
                n = None
            if n is not None:
                if not (0 <= n <= 240):
                    self._json({"err": "范围0-240"}, 400)
                    return
                try:
                    write_fpsmon_kv("bgfps", n)
                except OSError as e:
                    self._json({"err": str(e)}, 500)
                    return
            w = d.get("bgw")
            if w is not None:
                try:
                    w = 1 if int(w) else 0
                except (TypeError, ValueError):
                    w = None
                if w is not None:
                    try:
                        write_fpsmon_kv("bgw", w)
                    except OSError as e:
                        self._json({"err": str(e)}, 500)
                        return
            if n is None and w is None:
                self._json({"err": "bad request"}, 400)
                return
            self._json({"err": ""})
        elif p == "/cfg/aim":
            d = self._body()
            # 必须带rest(筛选名文本): 空body按"全清空"重建会把文件抹掉, 直接拒
            if not isinstance(d, dict) or "rest" not in d:
                self._json({"err": "bad request"}, 400)
                return
            vuid = d.get("uid") or None
            if vuid:
                _push_root(vuid)
            try:
                err = save_aim_cfg(d)
            finally:
                if vuid:
                    _pop_root()
            self._json({"err": err}, 400 if err else 200)
        elif p == "/bag/release":  # 手动放生: 核验→release_cmd.json(Lua单消费执行)
            d = self._body()
            pets = (d or {}).get("pets")
            if not isinstance(pets, list) or not pets or len(pets) > 300:
                self._json({"err": "单次最多300只(一键放生自动分批)"}, 400)
                return
            err = bag_release(pets)
            self._json({"err": err}, 400 if err else 200)
        elif p == "/bag/auto":
            d = self._body() or {}
            vuid = d.get("uid") or None  # [多开v2] 规则文件按uid隔离
            if vuid:
                _push_root(vuid)
            rs = d.get("rules")
            out = []
            if isinstance(rs, list):
                for r in rs[:30]:
                    try:
                        lo = int(r["lo"]) if r.get("lo") is not None \
                            else int(r.get("pct") or 0)
                        hi = int(r["hi"]) if r.get("hi") is not None \
                            else int(r.get("pct") or 0)
                        rr = r.get("runs")
                        entry = None
                        if isinstance(rr, list) and rr:
                            runs = []
                            for pr in rr[:20]:
                                if isinstance(pr, (list, tuple)) and len(pr) >= 2:
                                    pf, pt = int(pr[0]), int(pr[1])
                                elif isinstance(pr, dict):
                                    pf = int(pr.get("from") or 0)
                                    pt = int(pr.get("to") or 0)
                                else:
                                    break
                                if not 1 <= pf <= pt <= 300:
                                    break
                                runs.append([pf, pt])
                            if runs and len(runs) == min(len(rr), 20):
                                entry = {"runs": runs}
                        else:
                            f_ = int(r.get("from") or 0)
                            t_ = int(r.get("to") or 0)
                            if 1 <= f_ <= t_ <= 300:
                                entry = {"runs": [[f_, t_]]}
                    except (TypeError, ValueError, AttributeError, KeyError):
                        continue
                    if entry and 1 <= lo <= hi <= 100:
                        entry["id"] = len(out) + 1
                        entry["lo"] = lo
                        entry["hi"] = hi
                        out.append(entry)
            if isinstance(rs, list) and rs and not out:
                if vuid:
                    _pop_root()
                self._json({"err": "规则无效(盒子1-300, 到≥从, 容量1≤低≤高≤100, 最多30条)"}, 400)
                return
            en = False
            vprot = True
            vprot_dd = True
            try:
                with open(F_BAGAUTO, "r", encoding="utf-8") as f:
                    cur = json.load(f)
                if isinstance(cur, dict):
                    if isinstance(cur.get("en"), bool):
                        en = cur["en"]
                    if isinstance(cur.get("vprot"), bool):
                        vprot = cur["vprot"]
                    if isinstance(cur.get("vprot_dd"), bool):
                        vprot_dd = cur["vprot_dd"]
            except (OSError, ValueError):
                pass
            if not isinstance(en, bool):
                en = False

            def _bool_opt(x, dflt):
                if isinstance(x, bool):
                    return x
                if isinstance(x, (int, float)):
                    return bool(x)
                if isinstance(x, str):
                    return x.strip().lower() in ("1", "true", "yes", "on")
                return dflt
            vprot = _bool_opt(d.get("vprot"), vprot)
            vprot_dd = _bool_opt(d.get("vprot_dd"), vprot_dd)
            try:
                with open(F_BAGAUTO, "w", encoding="utf-8") as f:
                    json.dump({"en": en, "rules": out, "vprot": vprot, "vprot_dd": vprot_dd},
                              f, ensure_ascii=False)
            except OSError as e:
                self._json({"err": str(e)}, 400)
                if vuid:
                    _pop_root()
                return
            if vuid:
                _pop_root()
            self._json({"rules": out, "vprot": vprot, "vprot_dd": vprot_dd})
        elif p == "/bag/autoen":  # 容量自动放生总开关(dock栏预留状态右边⚡; Lua每10s读)
            d = self._body() or {}
            en = bool(d.get("en"))
            vuid = d.get("uid") or None  # [多开v2] 按uid隔离
            if vuid:
                _push_root(vuid)
            try:
                with open(F_BAGAUTO, "r", encoding="utf-8") as f:
                    cur = json.load(f)
            except (OSError, ValueError):
                cur = {}
            if not isinstance(cur.get("rules"), list):
                cur["rules"] = []
            if not isinstance(cur.get("vprot"), bool):
                cur["vprot"] = True
            if not isinstance(cur.get("vprot_dd"), bool):
                cur["vprot_dd"] = True
            cur["en"] = en
            try:
                with open(F_BAGAUTO, "w", encoding="utf-8") as f:
                    json.dump(cur, f, ensure_ascii=False)
            except OSError as e:
                self._json({"err": str(e)}, 400)
                if vuid:
                    _pop_root()
                return
            if vuid:
                _pop_root()
            self._json({"en": en})
        elif p == "/mods":
            d = self._body()
            if not isinstance(d, dict) or not d.get("id") \
                    or not isinstance(d.get("on"), bool):
                self._json({"err": "bad request"}, 400)
                return
            err, ok = mod_toggle(str(d["id"]), bool(d["on"]), d.get("uid"))
            self._json({"err": err, "ok": ok}, 400 if err else 200)
        elif p == "/pickdir":  # [多开v2] 弹原生文件夹选择框, 返回绝对路径(用户取消=空)
            self._json({"path": pick_folder() or ""})
        elif p == "/gamedir":
            # op=add 追加一个游戏目录(多开多份游戏根)/ del 删除 / set 单路径替换(兼容旧客户端)
            # [多开v2] 带uid=绑定到该账号(rocomods/<uid>/gamedir.txt); 该uid未绑定时读改全局绑定
            d = self._body() or {}
            op = d.get("op") or "set"
            gp = str(d.get("path") or "").strip().strip('"')
            vuid = d.get("uid") or None
            gfile = os.path.join(ROCOROOT, vuid, "gamedir.txt") if vuid else F_GAMEDIR
            if vuid and not os.path.isfile(gfile) and op != "set":
                # 该uid无专属绑定时, 首次操作以全局绑定为底稿(继承后再改)
                cur = list(game_dirs())
            else:
                cur = game_dirs_for(vuid)
            if op == "del":
                cur = [x for x in cur if x != gp]
                try:
                    _write_gamedirs(cur, gfile)
                except OSError as e:
                    self._json({"err": str(e)}, 400)
                    return
                self._json({"dir": game_dir_for(vuid), "gamedirs": game_dirs_for(vuid),
                            "bound": bool(game_dirs())})
            else:
                if not gp or not os.path.isdir(gp):
                    self._json({"err": "目录不存在: " + (gp or "(空)")}, 400)
                elif not os.path.isdir(os.path.join(gp, "Win64", "NRC", "Content", "Paks")):
                    self._json({"err": "不是游戏根目录(缺 Win64\\NRC\\Content\\Paks)"}, 400)
                else:
                    try:
                        if op == "add":
                            if gp not in cur:
                                cur.append(gp)
                        else:
                            cur = [gp]
                        _write_gamedirs(cur, gfile)
                        self._json({"dir": gp, "gamedirs": game_dirs_for(vuid), "bound": True})
                    except OSError as e:
                        self._json({"err": str(e)}, 400)
        elif p == "/preset":
            d = self._body() or {}
            op = d.get("op")
            vuid = d.get("uid") or None  # [多开v2] 快照按uid工作树隔离
            if vuid:
                _push_root(vuid)
            if op == "save":  # 服务器侧快照当前installed组合+config/*.txt(客户端不传, 单一事实源)
                try:
                    ids = [m["id"] for m in read_mods(vuid).get("mods", []) if m.get("installed")]
                    if not ids:
                        self._json({"err": "当前未安装任何mod"}, 400)
                        return
                    try:
                        with open(F_PRESET, "w", encoding="utf-8") as f:
                            json.dump(ids, f)
                    except OSError as e:
                        self._json({"err": str(e)}, 400)
                        return
                    self._json({"n": len(ids), "cfg": preset_cfg_save()})
                finally:
                    if vuid:
                        _pop_root()
            elif op == "apply":
                try:
                    err, changed, errs, ncfg = preset_apply()
                finally:
                    if vuid:
                        _pop_root()
                self._json({"err": err, "changed": changed, "errs": errs, "cfg": ncfg},
                           400 if err else 200)
            else:
                self._json({"err": "bad request"}, 400)
        elif p == "/profiles":
            d = self._body() or {}
            op = d.get("op")
            nm = _pname(d.get("name"))
            if op == "save":
                if not nm:
                    self._json({'err': '名字要1-24个字, 不能含 / : * ? 括号引号等字符'}, 400)
                    return
                err, nmods, ncfg = profile_save(nm)
                self._json({"err": err, "nmods": nmods, "ncfg": ncfg}, 400 if err else 200)
            elif op == "apply":
                if not nm:
                    self._json({"err": "bad name"}, 400)
                    return
                err, changed, errs, ncfg = profile_apply(nm)
                self._json({"err": err, "changed": changed, "errs": errs, "cfg": ncfg},
                           400 if err else 200)
            elif op == "del":
                if not nm:
                    self._json({"err": "bad name"}, 400)
                    return
                err = profile_del(nm)
                self._json({"err": err}, 400 if err else 200)
            else:
                self._json({"err": "bad request"}, 400)
        elif p == "/openmods":
            d = self._body() or {}
            vuid = d.get("uid") or None  # [多开v2] 打开所选账号的mods目录
            gm = os.path.join(game_dir_for(vuid), "Win64", "NRC", "Content", "Paks", "mods")
            try:
                if not os.path.isdir(gm):
                    self._json({"err": "目录不存在: " + gm})
                else:
                    os.startfile(gm)
                    self._json({})
            except OSError as e:
                self._json({"err": str(e)})
        elif p == "/clean":
            d = self._body() or {}
            scope = d.get("scope")
            vuid = d.get("uid") or None  # [多开v2] 清理所选账号的工作树日志
            if vuid:
                _push_root(vuid)
            if scope == "mod":
                # mod日志之外同时重置: 狩猎统计(hunt.jsonl=形态计数) + 精灵背包
                # (快照/放生指令/结果/审计; 快照删后游戏在跑则Lua 10s内重写=干净新数据)
                try:
                    n, total, fails = clean_trees([LOGS])
                    try:
                        with open(HUNT_PATH, "w", encoding="utf-8"):
                            pass
                    except OSError as e:
                        fails.append("hunt.jsonl: %s" % (getattr(e, "strerror", None) or e))
                    for fp in (F_BAGSNAP, F_BAGCMD, F_BAGRES,
                               os.path.join(PETBAG_DIR, "release_log.txt")):
                        if not os.path.isfile(fp):
                            continue
                        try:
                            total += os.path.getsize(fp)
                            os.remove(fp)
                            n += 1
                        except OSError as e:
                            fails.append("%s: %s" % (os.path.basename(fp),
                                                     getattr(e, "strerror", None) or e))
                finally:
                    if vuid:
                        _pop_root()
                self._json({"n": n, "mb": round(total / 1048576, 2),
                            "fails": fails[:8]})
                return
            elif scope == "crash":
                # 11-27晚用户指令: 崩溃按钮升级=清游戏产生的所有日志
                # (UE/客户端Logs+崩溃转储+launcher日志+crashqos; 游戏在跑时被锁文件自动跳过)
                local = os.environ.get("LOCALAPPDATA") or os.path.join(
                    HOME, "AppData", "Local")
                paths = [
                    os.path.join(local, "NRC", "Saved", "Crashes"),
                    os.path.join(local, "NRC", "Saved", "Logs"),
                    os.path.join(game_dir(), "launcher", "log"),
                ]
                cache = os.path.join(game_dir(), "launcher", "cachedata")
                if os.path.isdir(cache):
                    for fn in os.listdir(cache):
                        if fn.lower().startswith("crashqos"):
                            paths.append(os.path.join(cache, fn))
            else:
                self._send(400, b"bad scope", "text/plain")
                return
            n, total, fails = clean_trees(paths)
            self._json({"n": n, "mb": round(total / 1048576, 2), "fails": fails[:8]})
        elif p == "/opendir":
            d = self._body() or {}
            vuid = d.get("uid") or None  # [多开v2] 打开所选账号的config目录
            ok = False
            try:
                _push_root(vuid)
                os.startfile(CFGDIR)
                ok = True
            except OSError:
                pass
            finally:
                _pop_root()
            self._json({"ok": ok})
        else:
            self._send(404, b"not found", "text/plain")


def open_url(url):
    try:
        if getattr(sys, "frozen", False):
            os.startfile(url)
        else:
            webbrowser.open(url)
    except OSError:
        pass


def _kill_port_holders(port):
    # 端口被占=杀掉LISTENING的持有进程再启动(用户指令11-21"如果有占用结束再启动";
    # 11-21实测残留6个旧实例致新exe全白起). 只动LISTENING行(TIME_WAIT无主不用管),
    # 跳过自己PID=0
    try:
        # encoding/errors 显式给: 中文系统 netstat 输出是 GBK, 用默认UTF-8解码会炸(None.splitlines)
        out = subprocess.run(["netstat", "-ano"], capture_output=True, text=True,
                             encoding="mbcs", errors="replace", timeout=10).stdout or ""
    except Exception:
        return []
    pids = set()
    for ln in out.splitlines():
        parts = ln.split()
        if len(parts) >= 5 and parts[0] == "TCP" and parts[3] == "LISTENING" \
                and parts[1].endswith(":" + str(port)):
            try:
                pids.add(int(parts[4]))
            except ValueError:
                pass
    killed = []
    for pid in pids:
        if pid == os.getpid() or pid <= 0:
            continue
        # 11-29: PyInstaller onefile 是"父进程+子进程"双进程结构, 两者同名.
        # 若杀到自己的父进程, 整个进程树会被带走 = 用户看到的"莫名其妙闪退".
        # 把自己所在进程树的所有 PID 都排除(父进程 PID 通过 os.getppid() 拿).
        try:
            if pid == os.getppid():
                continue
        except Exception:
            pass
        try:
            r = subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                               capture_output=True, text=True, timeout=10)
            if r.returncode == 0:
                killed.append(pid)
        except Exception:
            pass
    return killed


_PAK_HEAL = {"pending": [], "last_try": 0.0}  # 锁文件未能更新的pak文件(游戏运行中), 网页弹提示+定时重试

APP_VERSION = "1.1.5"  # [v1.1.5] 每次发版同步改 (zip名/Release tag同源)
_UPDATE = {"latest": None, "cur": APP_VERSION, "url": None, "at": 0.0}


def _check_update():
    """[v1.1.1] 在线更新检查: GitHub Releases latest 与 APP_VERSION 比数字版本;
    仅记录并经/data告知网页, 不自动下载. 离线/超时静默."""
    try:
        import urllib.request as _u
        req = _u.Request(
            "https://api.github.com/repos/windhide/rock_mod_manager/releases/latest",
            headers={"User-Agent": "rock_mod_manager"})
        d = json.load(_u.urlopen(req, timeout=10))
        tag = str(d.get("tag_name") or "")
        m = re.search(r"(\d+)\.(\d+)\.(\d+)", tag)
        cm = re.match(r"(\d+)\.(\d+)\.(\d+)", APP_VERSION)
        if m and cm:
            new_ver = tuple(int(x) for x in m.groups())
            cur_ver = tuple(int(x) for x in cm.groups())
            _UPDATE["latest"] = tag
            _UPDATE["url"] = d.get("html_url") or ""
            if new_ver > cur_ver:
                _UPDATE["latest"] = tag  # 仅当比当前新才保留(否则置None由cur兜底)
            else:
                _UPDATE["latest"] = None
            _UPDATE["at"] = time.time()
    except Exception:
        pass


def _update_loop():
    time.sleep(5)
    while True:
        _check_update()
        time.sleep(6 * 3600)


def _sha1f(fp):
    import hashlib
    h = hashlib.sha1()
    with open(fp, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def pak_selfheal():
    """[v1.1.1] pak版本自愈: 已安装mod的pak与bank内置版本sha1不一致 → 自动更新.
    用户反馈"exe启动没核对已有mod的MD5导致一直用旧版" — 覆盖安装升级后,
    游戏mods目录里的旧pak由本函数在exe启动时(游戏未运行, 文件未锁)自动刷新;
    游戏运行锁文件时跳过, 下次启动exe再补."""
    try:
        gm = game_mods_dir()
        if not os.path.isdir(gm):
            return
        cat = json.load(open(F_MODSJSON, encoding="utf-8")).get("mods", [])
        fixed = []
        for m in cat:
            files = m.get("files") or []
            present = [f for f in files if os.path.isfile(os.path.join(gm, f))]
            if not present:
                continue  # 未安装的mod不动
            for f in files:
                src = os.path.join(PAKS_DIR, f)
                dst = os.path.join(gm, f)
                if not os.path.isfile(src):
                    continue
                try:
                    if os.path.isfile(dst) and _sha1f(dst) == _sha1f(src):
                        if f in _PAK_HEAL["pending"]:
                            _PAK_HEAL["pending"].remove(f)
                        continue
                    shutil.copyfile(src, dst)
                    fixed.append(f)
                    if f in _PAK_HEAL["pending"]:
                        _PAK_HEAL["pending"].remove(f)
                except OSError:
                    if f not in _PAK_HEAL["pending"]:
                        _PAK_HEAL["pending"].append(f)  # 游戏运行锁文件 → 挂起, watchdog定时重试
        if fixed:
            _p("pak自愈: 已更新 %d 个文件 (%s)" % (len(fixed), ", ".join(sorted(set(fixed))[:6])))
    except Exception:
        pass


def main():
    # [多开v2] 登录前兜底=example (12-31用户指令: 根级不再有散目录, exe反正启动释放).
    # 播种顺序: 旧根config(如有,保真实调) → exe内嵌cfg快照, 缺哪个补哪个
    os.makedirs(CFGDIR, exist_ok=True)
    os.makedirs(LOGS, exist_ok=True)
    pak_selfheal()  # [v1.1.1] 已安装pak版本自愈(用户报"一直用旧版")
    _reset_bagauto_all()  # 容量自动放生每次exe启动默认关(11-25用户指定; 兜底树+全部uid树各一次)
    # 默认释放配置文件: exe内嵌rocomods/config打包时快照(cfg/), 缺哪个补哪个, 不覆盖已有
    bundled_cfg = os.path.join(_Z, "cfg")
    if os.path.isdir(bundled_cfg):
        for fn in os.listdir(bundled_cfg):
            dst = os.path.join(CFGDIR, fn)
            if not os.path.isfile(dst):
                try:
                    shutil.copyfile(os.path.join(bundled_cfg, fn), dst)
                except OSError:
                    pass
    # 默认档案(exe内嵌profiles/最新档, 构建期自动选版本, 名=<档案名>_profile.json):
    # 全新机器首次启动补出DATA/profiles/<档案名>/(已有哪个不覆盖哪个), 档案列表可一键套用
    bundled_pj = None
    try:
        for fn in os.listdir(_Z):
            if fn.endswith("_profile.json"):
                bundled_pj = os.path.join(_Z, fn)
                break
    except OSError:
        pass
    if bundled_pj:
        p6 = os.path.join(DATA, "profiles",
                          os.path.basename(bundled_pj)[:-len("_profile.json")])
        try:
            os.makedirs(os.path.join(p6, "cfg"), exist_ok=True)
            dst = os.path.join(p6, "profile.json")
            if not os.path.isfile(dst):
                shutil.copyfile(bundled_pj, dst)
            if os.path.isdir(bundled_cfg):
                for fn in os.listdir(bundled_cfg):
                    dst = os.path.join(p6, "cfg", fn)
                    if not os.path.isfile(dst):
                        shutil.copyfile(os.path.join(bundled_cfg, fn), dst)
        except OSError:
            pass
    # [多开v2] pset快照/config.txt默认已移入 _apply_active_root (每uid树首切补齐, 根级不再生成)
    url = f"http://127.0.0.1:{PORT}"
    # 启动先清场: Windows SO_REUSEADDR语义下直接双绑也能抢到流量, 但旧进程会留成僵尸
    # (11-21实测残留6实例); 杀掉LISTENING持有者再绑, 单一实例干净接管
    killed = _kill_port_holders(PORT)
    if killed:
        time.sleep(0.6)  # 等内核回收被杀进程的LISTEN socket
        _p(f"端口{PORT}被占, 已结束旧实例 pid={killed}")
    srv = None
    for attempt in (0, 1):
        try:
            srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
            break
        except OSError:
            if attempt == 0:
                _kill_port_holders(PORT)
                time.sleep(0.6)
                continue
            # 杀完仍绑不上(罕见): 弹窗说明, 带浏览器到既有实例
            try:
                import ctypes
                ctypes.windll.user32.MessageBoxW(
                    0, "端口8765被其他程序占用且无法结束.\n"
                       "请手动处理(任务管理器查8765)后重新打开本程序.",
                    "洛克王国mod管理包", 0x30)
            except Exception:
                pass
            open_url(url)
            return

    # 11-30(用户"关网页后后台服务残留"): 恢复"页面关闭后自动退出". 11-29 那次"闪退"
    #   根因是 PAGE_TIMEOUT 太短(15s)被 WS 短暂断线误杀; 现已放宽到 90s, WS 掉线
    #   重连远不会超 90s, 可安全恢复退出逻辑 —— 关标签页 90s 后优雅退出, 无残留.
    def watchdog():
        warned = False
        while True:
            time.sleep(2)
            # [v1.1.1] pak自愈重试: 游戏关闭(锁解除)后自动补齐挂起文件
            if _PAK_HEAL["pending"] and time.time() - _PAK_HEAL["last_try"] > 30:
                _PAK_HEAL["last_try"] = time.time()
                try:
                    gm = game_mods_dir()
                    still = []
                    for f in list(_PAK_HEAL["pending"]):
                        src = os.path.join(PAKS_DIR, f)
                        dst = os.path.join(gm, f)
                        try:
                            if os.path.isfile(src):
                                shutil.copyfile(src, dst)
                            else:
                                still.append(f)
                        except OSError:
                            still.append(f)
                    if len(still) < len(_PAK_HEAL["pending"]):
                        _p("pak自愈: 补齐 %d 个文件" % (len(_PAK_HEAL["pending"]) - len(still)))
                    _PAK_HEAL["pending"] = still
                except Exception:
                    pass
            if LAST_SEEN is not None and time.time() - LAST_SEEN > PAGE_TIMEOUT:
                if not warned:
                    warned = True
                    _p("网页已关闭, 服务将退出")
                    try:
                        with open(os.path.join(DATA, "crash.log"), "a", encoding="utf-8") as f:
                            f.write(time.strftime("%Y-%m-%d %H:%M:%S ")
                                    + f"watchdog: 页面已断 {time.time()-LAST_SEEN:.0f}s > {PAGE_TIMEOUT}s, 自动退出\n")
                    except Exception:
                        pass
                    # 优雅退出: 停止 serve_forever → main 返回 → 进程结束
                    try:
                        threading.Thread(target=srv.shutdown, daemon=True).start()
                    except Exception:
                        os._exit(0)
            else:
                warned = False

    threading.Thread(target=watchdog, daemon=True).start()
    threading.Thread(target=_update_loop, daemon=True, name="update-check").start()  # [v1.1.1] 在线更新检查
    start_fg_watch()  # v4: 前台窗口进程名检测, 写fg=供mod权威判前后台(11-27优化)
    # [多开v2] pending uid 轮询: 建uid目录树+迁移+记名字+ACTIVE_ROOT切换 (v1曾误挂在
    # trigger_reset 里只在点"重置探索进度"后才启动 → 移到服务启动即开)
    threading.Thread(target=watch_pending_uid, daemon=True, name="uid-root").start()
    _p(f"探索地图: {url}  数据: {DATA}")
    if os.environ.get("ROCO_NO_BROWSER") != "1":
        open_url(url)
    # 11-29: serve_forever 万一抛异常(端口被外部抢占/socket 错误)不要直接静默退出,
    # 写崩溃日志便于排查"服务莫名其妙退出".
    try:
        srv.serve_forever()
    except Exception:
        try:
            import traceback
            crashf = os.path.join(DATA, "crash.log")
            with open(crashf, "a", encoding="utf-8") as f:
                f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + "serve_forever crashed\n")
                traceback.print_exc(file=f)
        except Exception:
            pass
        raise


if __name__ == "__main__":
    # 11-29: --windowed 下未捕获异常=静默退出, 用户只看到"闪退". 全局兜底写 crash.log.
    try:
        main()
    except SystemExit:
        raise
    except BaseException:
        try:
            import traceback
            cf = os.path.join(DATA, "crash.log")
            os.makedirs(DATA, exist_ok=True)
            with open(cf, "a", encoding="utf-8") as f:
                f.write("\n===== " + time.strftime("%Y-%m-%d %H:%M:%S") + " main() crashed =====\n")
                traceback.print_exc(file=f)
        except Exception:
            pass
        raise
