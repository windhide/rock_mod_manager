# -*- coding: utf-8 -*-
"""rock_mod_manager 打包脚本: 把 管理器(explore_server.py) + bank/ mod 库 + 默认档案/预设 + 可选资源
打成单文件 windowed exe (PyInstaller onefile).

用法:
    python build.py                 # 自动选 profiles/ 下最新的档案
    python build.py --profile normal25
    python build.py --clean         # 只清理 build/ dist/ 产物

必带: explore_server.py bank/mods.json bank/*.pak profiles/<档案>/profile.json
      profiles/<档案>/cfg/ pset/preset.json pset/preset_cfg/ icon.ico assets/ owls.json gather_map.json
资源(随仓库附带; 存在才嵌入, 缺失时对应功能自动降级):
    peticons/ gathericons/ naturemarks/            图标目录 (网页 图鉴/采集/形态 标记)
    petinfo.json  pet_size_std.json  conf_json/PETBASE_CONF.json  conf_json/SKILL_CONF_zhCN_loc.json   图鉴/技能数据
    _maptex/map_16k.jpg                            网页地图底图
    查找顺序: 仓库根目录 → conf_json/ → _maptex/ → game_data/ (game_data/ 已被 .gitignore 忽略, 可放自己的副本覆盖)
"""
import argparse
import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
EXE_NAME = "rock_mod_manager"
BUILD_DIR = os.path.join(ROOT, "build")
DIST_DIR = os.path.join(ROOT, "dist")

REQUIRED = [
    "explore_server.py", "icon.ico", "owls.json", "gather_map.json",
    os.path.join("assets", "alert.mp3"), os.path.join("assets", "avatar.jpg"),
    os.path.join("bank", "mods.json"), os.path.join("pset", "preset.json"),
    "PakLua",
]
OPTIONAL_FILES = [  # (仓库内相对路径, exe内目标目录)
    ("petinfo.json", "."), ("pet_size_std.json", "."),
    ("PETBASE_CONF.json", "."), ("SKILL_CONF_zhCN_loc.json", "."),
    ("map_16k.jpg", "."),
]
OPTIONAL_DIRS = [
    ("peticons", "peticons"), ("gathericons", "gathericons"), ("naturemarks", "naturemarks"),
]


def pick_profile(explicit):
    proot = os.path.join(ROOT, "profiles")
    cands = []
    if os.path.isdir(proot):
        for d in os.listdir(proot):
            if os.path.isfile(os.path.join(proot, d, "profile.json")):
                cands.append(d)
    if explicit:
        if explicit not in cands:
            sys.exit("!! profiles/ 下没有档案 %s (现有: %s)" % (explicit, cands or "无"))
        return explicit
    if not cands:
        sys.exit("!! profiles/ 下没有含 profile.json 的档案")
    return max(cands, key=lambda d: os.path.getmtime(os.path.join(proot, d, "profile.json")))


def find_optional(rel):
    for base in (ROOT, os.path.join(ROOT, "conf_json"), os.path.join(ROOT, "_maptex"),
                 os.path.join(ROOT, "game_data")):
        p = os.path.join(base, rel)
        if os.path.exists(p):
            return p
    return None


LOCAL_ONLY = {"EncProbe_999_P"}  # 本地专属源码文件夹(不随包携带)


def check_paklua(cat):
    """打包检测: bank/ 里每个 Lua mod pak 必须有 PakLua/<pak名>/pak.json 且主 Lua 存在;
    纯资源 pak(ASSET_PAKS)豁免; 反向多余文件夹报错."""
    pl = os.path.join(ROOT, "PakLua")
    if not os.path.isdir(pl):
        sys.exit("!! 缺 PakLua/ (mod Lua 源码目录)")
    asset = {"shoes", "barefoot", "oreflower"}  # 无Lua源码的资源pak (watermark/fadeoff 已有Lua源码, 移出)
    need, have = {}, set()
    for m in cat:
        if m.get("id") in asset:
            continue
        for f in m.get("files") or []:
            need[f[:-4]] = m["id"]
    for d in os.listdir(pl):
        if os.path.isdir(os.path.join(pl, d)) and not d.startswith("_"):
            have.add(d)
    miss = sorted(p for p in need if p not in have)
    if miss:
        sys.exit("!! PakLua/ 缺文件夹: %s" % miss)
    extra = sorted(have - set(need) - LOCAL_ONLY)
    if extra:
        sys.exit("!! PakLua/ 多出的文件夹(清单里没有对应pak): %s" % extra)
    for p, mid in sorted(need.items()):
        man = os.path.join(pl, p, "pak.json")
        if not os.path.isfile(man):
            sys.exit("!! PakLua/%s 缺 pak.json" % p)
        mdata = json.load(open(man, encoding="utf-8"))
        if mdata.get("pak") != p + ".pak" or mdata.get("mod_id") != mid:
            sys.exit("!! PakLua/%s/pak.json 的 pak/mod_id 与清单不符" % p)
        mf = os.path.join(pl, p, mdata["main"]["file"])
        if not os.path.isfile(mf):
            sys.exit("!! PakLua/%s 缺主 Lua: %s" % (p, mdata["main"]["file"]))
        for e in mdata.get("extra") or []:
            if not os.path.isfile(os.path.join(pl, p, e["file"])):
                sys.exit("!! PakLua/%s 缺 extra Lua: %s" % (p, e["file"]))
    print("PakLua 检测: %d 个 Lua pak 源码齐全" % len(need))


def build(profile):
    missing = [r for r in REQUIRED if not os.path.exists(os.path.join(ROOT, r))]
    if missing:
        sys.exit("!! 缺必带文件: %s" % missing)
    mj = os.path.join(ROOT, "bank", "mods.json")
    cat = json.load(open(mj, encoding="utf-8")).get("mods", [])
    for m in cat:
        for f in m.get("files") or []:
            if not os.path.isfile(os.path.join(ROOT, "bank", f)):
                sys.exit("!! bank/ 缺清单里的 pak: %s" % f)
    pcfg = os.path.join(ROOT, "profiles", profile, "cfg")
    if not os.path.isdir(pcfg):
        sys.exit("!! 档案缺 cfg/ 目录: %s" % pcfg)
    check_paklua(cat)


    # PakLua 随包携带: 过滤拷贝, 本地专属文件夹(EncProbe)不进发布包
    _stage = os.path.join(ROOT, "build", "PakLua_stage")
    shutil.rmtree(_stage, ignore_errors=True)
    os.makedirs(_stage, exist_ok=True)
    for d in os.listdir(os.path.join(ROOT, "PakLua")):
        if d in LOCAL_ONLY or d in ("_private", "__pycache__", "build_paks.py"):
            continue  # 开发文件/本地目录不随包携带
        _s = os.path.join(ROOT, "PakLua", d)
        _d = os.path.join(_stage, d)
        if os.path.isdir(_s):
            shutil.copytree(_s, _d,
                ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        else:
            shutil.copy2(_s, _d)
    # bank 随包携带: 过滤拷贝, 本地专属探针 pak 不进发布包
    _bk_stage = os.path.join(ROOT, "build", "bank_stage")
    shutil.rmtree(_bk_stage, ignore_errors=True)
    os.makedirs(_bk_stage, exist_ok=True)
    for d in os.listdir(os.path.join(ROOT, "bank")):
        if d == "EncProbe_999_P.pak":
            continue
        _s = os.path.join(ROOT, "bank", d)
        _d = os.path.join(_bk_stage, d)
        (shutil.copytree if os.path.isdir(_s) else shutil.copy2)(_s, _d)
    data = [
        (_bk_stage, "bank"),
        (_stage, "PakLua"),   # mod Lua 源码随包携带 (本地专属文件夹除外)
        (pcfg, "cfg"),
        (os.path.join(ROOT, "profiles", profile, "profile.json"), profile + "_profile.json"),
        ("assets", "assets"),
        ("owls.json", "."), ("gather_map.json", "."),
        ("icon.ico", "."),
        (os.path.join("pset", "preset.json"), os.path.join("pset", "preset.json")),
        (os.path.join("pset", "preset_cfg"), os.path.join("pset", "preset_cfg")),
    ]
    for rel, dst in OPTIONAL_FILES + OPTIONAL_DIRS:
        p = find_optional(rel)
        if p:
            data.append((p, dst))
            print("嵌入资源: %s -> %s" % (os.path.relpath(p, ROOT), dst))
        else:
            print("(缺资源, 跳过): %s" % rel)

    print("内嵌档案: %s" % profile)
    cmd = [sys.executable, "-m", "PyInstaller", "--onefile", "--windowed", "--uac-admin",
           "--name", EXE_NAME, "--icon", os.path.join(ROOT, "icon.ico"),
           "--distpath", DIST_DIR, "--workpath", BUILD_DIR, "--specpath", BUILD_DIR]
    for src, dst in data:
        s = src if os.path.isabs(src) else os.path.join(ROOT, src)
        cmd += ["--add-data", s + ";" + dst]
    cmd.append(os.path.join(ROOT, "explore_server.py"))
    subprocess.check_call(cmd)
    shutil.rmtree(os.path.join(BUILD_DIR, EXE_NAME), ignore_errors=True)
    for f in os.listdir(BUILD_DIR):
        if f.endswith(".spec"):
            os.remove(os.path.join(BUILD_DIR, f))
    exe = os.path.join(DIST_DIR, EXE_NAME + ".exe")
    print("built %s %.1fMB" % (exe, os.path.getsize(exe) / 1048576))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", help="profiles/ 下的档案名 (默认取最新)")
    ap.add_argument("--clean", action="store_true", help="只清理构建产物")
    a = ap.parse_args()
    if a.clean:
        shutil.rmtree(BUILD_DIR, ignore_errors=True)
        shutil.rmtree(DIST_DIR, ignore_errors=True)
        print("cleaned")
    else:
        build(pick_profile(a.profile))
