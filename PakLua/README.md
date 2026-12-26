# PakLua — mod Lua 源码与打包

`bank/` 里 25 个 pak 中，**20 个是 Lua mod**（本目录，一个 pak 一个文件夹），另外 5 个是纯游戏资源包（见[文末](#没有-lua-源码的-5-个-pak)）。

每个文件夹 = 一个 pak：

```
PakLua/
├── NRCLuaStateInit.lua      共享启动器 (每个 pak 内嵌同一份字节码)
├── build_paks.py            打包脚本 (Lua -> pak)
├── <pak名>/                 例如 撒花mod_999_P/
│   ├── pak.json             打包清单 (输出pak名 / mod id / 主lua / pak内路径 / 是否追加启动器)
│   └── <主Lua>.lua          该 mod 的源码
└── 无Lua源码的pak.md        5 个资源 pak 的说明
```

## pak ↔ lua 对照表

| 文件夹 (= pak) | mod id | 主 Lua |
|---|---|---|
| 跳舞mod_999_P | infomods-base | NRCLuaStateInit.lua(共享) + InfoModsBase.lua |
| 送礼mod_999_P | peer-give | PeerGive.lua |
| 撒花mod_999_P | aim | AimAssist.lua |
| 唱歌mod_999_P | noenc | NoEncounter.lua |
| 清屏mod_999_P | crowdhide | CrowdHide.lua |
| 血条mod_999_P | enemyhp | EnemyHP.lua |
| 记账mod_999_P | gatherstats | GatherStats.lua |
| 浇花mod_999_P | homehelper | HomeHelper.lua |
| 下棋mod_999_P | chess-sweep | ChessSweep.lua |
| 拍照mod_999_P | auto-watch | AutoWatch.lua |
| 种花mod_999_P | flower-sweep | FlowerSweep.lua |
| 交友mod_999_P | friend-afk | FriendAFK.lua |
| 观星mod_999_P | natureview | NatureView.lua |
| 钓鱼mod_999_P | exploremap | ExploreMap.lua |
| 传说mod_999_P | legendaryfarm | LegendaryFarm.lua |
| 背包mod_999_P | petbag | PetBag.lua |
| 采集mod_999_P | gathermap | GatherMap.lua |
| 跳房子mod_999_P | fpsmon | FPSMonitor.lua |
| 集邮mod_999_P | owlteleport | OwlTeleport.lua |
| 孵蛋mod_999_P | hatchskip | HatchSkip.lua |

pak 内部路径约定：主 Lua 装在 `NRC/Content/ScriptC/RocoMods/<模块名>.luac`，共享启动器装在 `NRC/Content/ScriptC/NRCLuaStateInit.luac`（由 `pak.json` 描述，`build_paks.py` 据此打包）。

## 打包

```bash
python build_paks.py                 # 全部 20 个: 编译 -> 写 bank/<pak> -> 尝试装进游戏 mods/
python build_paks.py --out DIR       # 只输出到 DIR，不动 bank/ 不装游戏
python build_paks.py --only 撒花mod_999_P
python build_paks.py --list
```

每一步编译都会做**结构校验**（反编译回读，核对 protos 数 / 常量表 / 指令数），打包后再由管理器 `build.py` 交叉核对 pak ↔ PakLua 的对应关系。

### ⚠️ 编译依赖私有工具链（不在仓库里）

把游戏 Lua 编译成 pak 内的字节码容器需要 **含密钥的加密器 `nrc_lua.py`**——出于安全原因它不随本仓库分发。`build_paks.py` 会按顺序查找：

1. 环境变量 `PAKLUA_TOOLCHAIN` 指向的目录
2. 本目录旁的 `_private/`（推荐，已被 .gitignore 忽略）
3. 仓库旁的 `../zoom/`（开发者本机捷径）

工具链的查找顺序如上，**本仓库与本文档都不提供工具链、密钥或任何获取方式**，请勿提 issue 索取。没有工具链时：仓库 `bank/` 里的 25 个 pak 是**预编译好的成品**，直接用管理器或 `build.py` 打 exe 完全不需要重新编译；`PakLua/` 仅供阅读源码。

## 源码恢复说明

这些源码经历了一次数据丢失，按现状恢复：

- **带原始注释**（文件恢复工具找回 7 个 + 会话转录找回 1 个，均经结构校验与发布版字节码一致）：OwlTeleport / PeerGive / AimAssist / CrowdHide / GatherStats / HomeHelper / AutoWatch / NatureView
- **反编译版**（由 `bank/` 预编译 pak 反编译恢复，逻辑与发布版一致，**原始注释无法恢复**；文件头有一行恢复说明）：其余 12 个模块 + 共享启动器 NRCLuaStateInit.lua

---

<a id="没有-lua-源码的-5-个-pak"></a>
## 没有 Lua 源码的 5 个 pak

| pak | mod id | 内容 | 性质 |
|---|---|---|---|
| 美化mod_998_P.pak | watermark | 隐藏游戏内置水印与 UID 显示 | UI 资源修改 |
| 高清mod_999_P.pak | fadeoff | 去虚化（官方脚本资源包替换） | 脚本资源包 |
| 袜子mod_998_P.pak | shoes | 鞋子模型替换为空（约 57MB，exe 体积的主要来源） | 模型资源 |
| 音效mod_998_P.pak | barefoot | 光脚脚步声音效 | 音频资源 |
| 花园mod_999_P.pak | oreflower | 矿石 / 花朵采集物模型放大 15 倍 | 模型资源 |

这 5 个 pak 直接随仓库分发（在 `bank/`），开 / 关由管理器的 mod 面板控制。
