# rock_mod_manager

**洛克王国：世界（PC / WeGame）非官方本地 mod 管理包** — 一个单文件 exe，内置 20 个便利/自动化 mod 与一个本地网页控制台（127.0.0.1:8765），用来一键开关 mod、看探索地图/采集地图/精灵背包/实时状态/统计，并在网页上改 mod 配置。

> 本项目是玩家自制 mod，与腾讯 / 洛克王国官方无关，未获官方认可或支持。
> 仓库**不包含任何游戏逆向工具**：没有解密 / 反编译 / 资源提取工具，也不含 mod 的 Lua 源码（mod 以预编译 `.pak` 形式提供）。随附的图鉴数据与图标 / 底图资源仅供本地网页控制台显示，版权归游戏官方所有。详见 [不包含的内容](#不包含的内容) 与 [风险](#风险)。

![总览](docs/images/01-overview.jpg)

---

## 功能介绍

### 管理器本体（exe / `explore_server.py`）

- **单文件、零依赖、纯本地**：Python 标准库实现的 HTTP + WebSocket 服务，只监听 `127.0.0.1:8765`，不联网、不上传任何数据。
- **mod 管理**：内置 mod 库（`bank/`），网页面板一键开关 —— 开 = 把该 mod 的 `.pak` 复制进游戏 `Paks/mods/`，关 = 删掉；开关状态以游戏目录里的文件为准，WeGame 校验清空 mods 目录后重新点一下即可恢复。
- **默认档案 / 预设**：启动时自动释放默认配置文件（缺哪个补哪个，不覆盖已有）；网页「预设」可一键恢复常用的 mod 组合 + 配置快照。
- **关网页自动退出**：页面关闭 90 秒后服务自退，不留后台进程；再开 exe 自动接管端口。

### 网页控制台

| 模块 | 说明 |
|---|---|
| 探索地图 | 官方世界大图上的战争迷雾：走到哪亮到哪（30m 格子，永久保存），实时位置 + 雷达圈 + 自瞄范围圈，周围玩家 / 野宠 / 庇护所 / 传送点标记，可重置迷雾 |
| 采集地图 | 大世界矿石 / 采集植物实时点位，矿 / 花分层开关，采掉即消失并显示次日刷新倒计时；附带已采集静态层 |
| 精灵背包 | 全宠快照（背包 + 盒子）：六维饼图、体重 / 身高、形态标记；勾选放生（异色 / 炫彩 / 收藏 / 锁盒多层硬拦）、同行赠送、容量满自动放生 |
| 实时状态 | 右下角：角色名 / 组队 / 房主；多人列表（含房主标识）；眠枭庇护所近况（谁放了什么果实） |
| 配置抽屉 | 自瞄（名字 / 进化链 / 范围 / 蓄力 / 间隔）、清理奇遇（球优先级 / 预留规则 6 段编辑器 / 破壳形态动作）、好友挂机、帧率等，全部热生效 |
| 性格横条 | 战斗中敌方性格 5 段实时展示（绿→红），附异色 / 污染 / 奇异 / 混乱 / 大块头 / 小不点等形态图标 |
| 统计 | 捕捉统计、保底累计、本场获得统计（采集 / 掉落 / 奖励） |
| 帧率浮窗 | 实时 FPS（avg / max / min），可设游戏在后台时的帧率上限（纯本地控制台命令） |
| 眠枭庇护所 | 51 个庇护所卡片（名字 / 大小 / 已种果实进化链），双击已解锁的直接传送 |
| 底部 dock | 功能开关胶囊（自瞄 / 奇遇清场 / 免战 / 自动观战 / 自动花种 / 自动传说 / 采集 / 放生 / 隐藏人群 / 庇护所 / 好友挂机 …）+ 面板入口 |

![dock 与 mod 管理](docs/images/04-mod-panel.jpg)

### 内置 mod（20 个，`bank/mods.json`）

| id | 名称 | 开关方式 | 作用 |
|---|---|---|---|
| infomods-base | 信息服务底座 | 常驻 | 战斗内显示真实捕捉率 / 晃停率；野怪头顶名牌（体型 / 性别 / 大块头 / 小不点 / 叫声勋章）；各 mod 共用的网页数据通道 |
| aim | 丢球自瞄 | 网页开关 · 默认关 | 丢球自动瞄准最近的野生精灵，可按名字 / 进化链筛选、设范围 / 蓄力 / 间隔；命中 N 球自动停；可选自动清理地上污染精灵 |
| noenc | 免战 | 网页开关 · 默认开 | 野怪对你一切如常，但接触战永不发生；丢球捕捉不受影响 |
| crowdhide | 人群隐藏 | 网页开关 · 默认关 | 本地隐藏其他玩家和他们的跟宠（截图 / 主城清爽） |
| enemyhp | 敌方精确血量 | 常驻 | 敌方血条显示「当前 / 最大」数字 |
| gatherstats | 获得统计 | 常驻 | 每场登录会话自动记账拿了多少东西，网页可查 |
| homehelper | 家园助手 | 网页按钮触发 | 家园一键收灵感（不受 1000 距离限制） |
| peer-give | 同行赠送 | 背包页「赠送」按钮 | 网页背包页点「赠送」把同捕精灵送给同行好友（走官方赠送流程） |
| chess-sweep | 龙棋士自动清场 | 网页开关 · 默认关 | 自动寻路打龙棋士、按破壳标记（异色 / 奇异 / 污染 / 普通）执行捕捉 / 打死 / 逃跑，预留规则（名字，性格，数量，体重，声音，血脉）命中则留场 |
| auto-watch | 自动观战 | 网页开关 · 默认关 | 自动观战周围玩家对战，达标自动停（周末 5 胜 / 平日 10 胜） |
| flower-sweep | 刷花种 | 网页开关 · 默认关 | 花种战斗自动接管：炫彩逃出暂停、正常打杀、专用球捕捉、自动再战 |
| friend-afk | 好友挂机 | 网页开关 · 默认关 | 自动接受牵手 / 求带带，队友打就跟着打，队友逃跟着逃 |
| legendaryfarm | 传说挑战自动刷 | 网页开关 · 默认关 | 传说挑战自动循环：最高伤技能 → 捕捉确认 → 再战 |
| exploremap | 探索地图 | 常驻 | 被动记录探索格子给网页（游戏内零操作） |
| gathermap | 采集地图 | 常驻 | 被动记录矿石 / 植物点位给网页 |
| petbag | 精灵背包 | 常驻 | 全宠快照给网页背包页；网页放生 / 赠送执行端 |
| natureview | 观星看性格 | 常驻 | 战斗中把敌方性格写到文件给网页横条 |
| fpsmon | 帧率监控 | 常驻(浮窗) | 帧率上报 + 后台帧率上限施加 |
| owlteleport | 眠枭庇护所传送 | 面板双击传送 | 网页面板双击传送（走官方世界地图传送） |
| hatchskip | 自动跳过孵蛋动画 | 常驻 | 孵蛋时自动走官方「跳过」链 |

---

## 使用方式

### 方式一：直接运行发布版

1. 到 [Releases](../../releases) 下载 `rock_mod_manager.exe`，放到任意目录双击运行。
2. 浏览器会自动打开 `http://127.0.0.1:8765`（没有就手动打开）。
3. **首次使用设置游戏目录**：点底部 dock 的「mod 管理」胶囊 → 点面板标题栏 → 输入游戏根目录（形如 `F:\WeGameApps\rail_apps\洛克王国：世界(2002304)`，目录里应有 `Win64\NRC\Content\Paks`）。

   ![设置游戏目录](docs/images/03-gamedir.jpg)

4. 在 mod 面板里点亮要用的 mod（开 = 安装到游戏 `Paks/mods/`）。

   ![开关 mod](docs/images/05-mod-toggle.jpg)

5. **重启游戏**，mod 随游戏加载；网页开关（自瞄 / 清场 / 免战 …）随时生效，不用重启。

![dock 入口](docs/images/02-dock-modpanel.jpg)

### 方式二：源码运行

```bash
python explore_server.py            # 需要 Python 3.10+，无第三方依赖
# 不想自动开浏览器:
set ROCO_NO_BROWSER=1 && python explore_server.py
```

### 方式三：自己构建 exe

```bash
pip install -r requirements.txt     # 只需要 pyinstaller
python build.py                     # 产物: dist/rock_mod_manager.exe
python build.py --profile normal25  # 指定内嵌档案
python build.py --clean             # 清理构建产物
```

`build.py` 会自检：`bank/` 里每个清单 pak 都在、档案 `cfg/` 存在，否则直接报错退出。

### 数据都放在哪

| 路径 | 内容 |
|---|---|
| `桌面\rocomods\config\` | 各 mod 配置文件（网页改的就是这些，游戏开着 ~1-2 秒热生效） |
| `桌面\rocomods\exploremap\` | 探索进度、预设、档案、`map.jpg` 底图（可选） |
| `桌面\rocomods\log\` `gather\` `owls\` `petbag\` | 统计 / 采集 / 庇护所 / 背包数据与日志 |
| `%APPDATA%\RocoModManager\gamedir.txt` | 游戏目录设置 |

### 随附资源

`build.py` 会把仓库里的图鉴 / 技能数据（`petinfo.json`、`conf_json/`）、图标（`peticons/` `gathericons/` `naturemarks/`）和地图底图（`_maptex/map_16k.jpg`）一并打进 exe，clone 下来直接 `python build.py` 就是完整版。

- 想换自己的副本：放到 `game_data/`（已 gitignore），`build.py` 会优先用它。
- 运行时想换底图：放 `map.jpg` 到 `桌面\rocomods\exploremap\`，优先于内嵌底图。
- 删掉这些资源也能构建和运行，只是网页没有图标 / 底图 / 图鉴数据。

---

## 目录结构

```
rock_mod_manager/
├── explore_server.py      管理器 + 本地网页服务 (单文件, 仅标准库)
├── build.py               PyInstaller 打包脚本
├── requirements.txt
├── bank/                  mod 库: mods.json 清单 + 20 个 .pak
├── profiles/normal25/     默认档案: profile.json(mod 组合) + cfg/(配置文件快照)
├── pset/                  网页「预设」快照 (preset.json + preset_cfg/)
├── assets/                网页用头像与提示音
├── owls.json              眠枭庇护所静态点位 (游戏内采集整理)
├── gather_map.json        采集物模型 → 图标/类型 静态层
├── petinfo.json           图鉴数据: 名字/体重身高/六维/图标名
├── conf_json/             PETBASE_CONF.json(进化链) SKILL_CONF_zhCN_loc.json(技能名)
├── peticons/ gathericons/ naturemarks/   精灵/采集物/形态标记图标 (96px)
├── _maptex/map_16k.jpg    网页地图底图
├── icon.ico
└── docs/images/           README 截图
```

## 工作原理（简述）

- mod 本体是 `.pak` 资源包，放进游戏 `Content/Paks/mods/` 后由游戏自身加载；管理器只负责复制 / 删除文件，**不修改游戏程序文件、不注入进程、不读写游戏内存**。
- mod 与网页之间通过 `桌面\rocomods\` 下的文本文件交换数据（位置、背包快照、开关、配置），网页 10Hz 推送；开关类指令由 mod 每秒轮询配置文件生效。
- 网页只监听本机回环地址，没有账号、没有服务器。

## 不包含的内容

- 任何游戏逆向工具（解密、反编译、资源 / 配置提取）—— 本仓库没有任何这类代码。
- mod 的 Lua 源码 —— 仓库只分发预编译 `.pak`。
- 少数依赖游戏资源文件的 mod 不在本仓库范围。

## 风险

**使用前请务必阅读，使用即视为你已理解并自行承担以下风险：**

1. **违反用户协议**：任何 mod 都可能违反《洛克王国：世界》用户协议；自动化类 mod（自瞄、清场、自动观战、刷花种、传说挑战、好友挂机、赠送等）风险最高，可能导致**警告、限制功能或封号**。
2. **服务器风控**：部分功能会向游戏服务器发送指令（投球、赠送、传送等）。短时间高频操作可能触发风控或踢下线；请自行控制节奏。
3. **兼容性**：游戏每次更新都可能让 mod 失效或崩溃；更新后先不开 mod 进游戏确认，再逐个打开。重要数据请自行备份。
4. **反作弊**：本项目不做、也不鼓励任何绕过反作弊 / 检测的行为；本项目的 mod 以游戏可加载的资源包形式工作，但这**不代表**官方允许。
5. **责任**：本项目按「原样」提供，不对此造成的任何账号、数据、设备损失负责。不接受请不要使用。
6. **资源版权**：随附的图鉴数据与图标 / 底图版权归游戏官方所有，此处仅为本工具的显示功能少量引用；如权利方认为不妥，请联系删除。
7. 请勿把本项目或其产物用于商业售卖。

## 许可证

[MIT](LICENSE) © 2026 windhide

---

### English

**rock_mod_manager** (`rock_mod_manager.exe`) is an unofficial, local-only mod manager for the PC version of *Roco Kingdom: World*. It is a single-file exe (Python stdlib only) that ships 20 convenience / automation mods as `.pak` files and a web console on `127.0.0.1:8765` for toggling mods, editing their settings, and viewing an exploration / gathering map, pet bag, live status and statistics. The repository contains **no reverse-engineering tooling** (and no mod Lua sources — mods are prebuilt paks); the bundled pet data / icons / map are game-owned resources used only by the local web console. Use at your own risk — mods may violate the game's ToS and can lead to account restrictions. MIT licensed.

![庇护所面板](docs/images/06-owl-shelter.jpg)

![获得统计](docs/images/07-gather-stats.jpg)
