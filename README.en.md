# rock_mod_manager

**English** | [简体中文](README.md)

---

**Unofficial local mod manager for *Roco Kingdom: World* (PC / WeGame)** — a single-file exe that bundles 25 convenience / automation / cosmetic mods and a local web console (`127.0.0.1:8765`) to toggle mods, view the exploration / gathering map, pet bag, live status and statistics, and edit mod settings in the browser.

> **This is a player-made mod. It is not affiliated with Tencent / WeGame / the official Roco Kingdom team in any way, and is not authorized, endorsed or supported by them.**
> Read the full [Risks & Disclaimer](#risks--disclaimer) before use. **By using it you acknowledge that you assume all risks yourself.**
> The repository contains **no reverse-engineering tools** (no decryption, decompilation or asset-extraction code) and **does not ship the toolchain or keys needed to compile `.pak` files**. The mod Lua sources are published under `PakLua/`; `bank/` holds the prebuilt paks. The bundled pet data, icons and map are game-owned resources used only by the local web console.

![Overview](docs/images/01-overview.jpg)

---

## Contents

- [Features](#features)
- [Usage](#usage)
- [Repository layout](#repository-layout)
- [How it works](#how-it-works)
- [What is not included](#what-is-not-included)
- [Risks & Disclaimer](#risks--disclaimer)
- [License](#license)

---

## Features

### The manager (exe / `explore_server.py`)

- **Single file, zero dependencies, fully local**: an HTTP + WebSocket server written with the Python standard library only. It listens on `127.0.0.1:8765` and never talks to the internet.
- **Mod management**: the mod library lives in `bank/`; the web panel toggles a mod by copying its `.pak` into the game's `Paks/mods/` folder (on) or deleting it (off). The on/off state is simply "does the file exist in the game folder", so if WeGame's integrity check wipes the mods folder you just click the mods again.
- **Default profile / presets**: on startup the default config files are released (only missing ones, never overwriting yours); the web "preset" button restores a saved mod set + settings snapshot in one click.
- **Auto-exit**: 90 s after the page is closed the service shuts itself down; launching the exe again takes over the port.

### Web console

| Module | Description |
|---|---|
| Exploration map | Fog of war over the world map: cells light up as you walk (30 m cells, saved forever), live position + radar circle + auto-aim range circle, nearby players / wild pets / shelters / teleport points, fog reset |
| Gathering map | Live ore / plant nodes, separate ore / plant layer toggles, nodes disappear when gathered with a next-day respawn countdown; static layer of previously gathered nodes |
| Pet bag | Full pet snapshot (bag + boxes): stat pie, weight / height, form tags; select-to-release (hard blocks for shiny / glass / favorite / locked), gift to party members, auto-release when the bag is full |
| Live status | Bottom-right: character name / party / host; player list with host badge; owl shelter status (who planted which fruit) |
| Settings drawer | Auto-aim (names / evolution chains / range / charge / interval), Chess sweep (ball priority / 6-field reserve rule editor / shell-break actions), friend AFK, FPS, … all hot-reloaded |
| Nature bar | 5-segment enemy nature display (green → red) with shiny / polluted / fantastic / confused / huge / mini form icons |
| Statistics | Catch stats, pity counters, session loot summary (gathering / drops / rewards) |
| FPS overlay | Live FPS (avg / max / min) and a background FPS cap for the game window (local console command only) |
| Owl shelters | 51 shelter cards (name / size / planted fruit chain); double-click an unlocked one to teleport |
| Bottom dock | Switch pills (auto-aim / chess sweep / no-encounter / auto-watch / flower / legendary / gathering / release / hide crowd / shelters / friend AFK …) + panel buttons |

![Dock & mod panel](docs/images/04-mod-panel.jpg)

![Owl shelter panel](docs/images/06-owl-shelter.jpg)

![Session loot stats](docs/images/07-gather-stats.jpg)

### Bundled mods (25, `bank/mods.json`)

**Utility / information**

| id | Name | Switch | What it does |
|---|---|---|---|
| infomods-base | Info base | always on | Shows real catch rate / wobble-stop rate in battle; name tags over wild pets (size / gender / huge / mini / voice medals); shared data channel to the web console |
| noenc | No encounter | web switch · default on | Wild pets behave normally but contact battles never trigger; ball catching still works |
| crowdhide | Hide crowd | web switch · default off | Locally hides other players and their pets (clean screenshots / cities) |
| enemyhp | Exact enemy HP | always on | Enemy HP bars show exact "current / max" numbers |
| gatherstats | Loot stats | always on | Records everything you gain per login session; viewable on the web |
| homehelper | Home helper | web button | Collect all inspiration at home with one click (no 1000-distance limit) |
| peer-give | Gift to party | "Gift" button on the bag page | Gift a co-caught pet to a party member from the web bag page (uses the official gifting flow) |
| exploremap | Exploration map | always on | Passively records explored cells for the web (zero in-game input) |
| gathermap | Gathering map | always on | Passively records ore / plant nodes for the web |
| petbag | Pet bag | always on | Full pet snapshot for the web bag page; executes web release / gift requests |
| natureview | Nature view | always on | Writes enemy natures to a file for the web nature bar during battles |
| fpsmon | FPS monitor | always on (overlay) | Reports FPS and applies the background FPS cap |
| owlteleport | Owl shelter teleport | panel double-click | Double-click to teleport from the web panel (official world-map teleport) |
| hatchskip | Skip hatch animation | always on | Automatically follows the official "skip" path when hatching |

**Automation (higher risk, default off)**

| id | Name | Switch | What it does |
|---|---|---|---|
| aim | Auto-aim | web switch · default off | Auto-aims throws at the nearest wild pet; filter by name / evolution chain, set range / charge / interval; stop after N hits; optional auto-clear of polluted pets |
| chess-sweep | Chess sweep | web switch · default off | Auto-pathfinds to dragon-knight pieces, fights, and catches / kills / flees by shell-break tag (shiny / fantastic / polluted / normal); reserve rules (name, nature, count, weight, voice, bloodline) keep matching pets on the field |
| auto-watch | Auto-watch | web switch · default off | Automatically spectates nearby battles; stops at the target (5 wins on weekends / 10 on weekdays) |
| flower-sweep | Flower sweep | web switch · default off | Takes over flower-species battles: pause on glass, fight normally, catch with the special ball, auto-rematch |
| friend-afk | Friend AFK | web switch · default off | Auto-accepts hand-hold / carry requests; fights when teammates fight, flees when they flee |
| legendaryfarm | Legendary farm | web switch · default off | Loops legendary challenges: highest-damage skill → catch confirm → rematch |

**Cosmetic**

| id | Name | Switch | What it does |
|---|---|---|---|
| watermark | Watermark off | always on | Hides the built-in watermark and UID display |
| fadeoff | Fade off | web switch · default off | Removes the transparency fade of your character / outfits when the camera is close or at a low angle |
| shoes | Empty shoes | always on | Replaces all shoe models with empty ones (shoes not shown) |
| barefoot | Barefoot footsteps | always on | Swaps footsteps to barefoot sounds; pairs with "Empty shoes" |
| oreflower | Ore & flowers ×15 | mod panel switch (default off) | Scales ore / flower gathering models 15× so they are visible from farther away |

---

## Usage

### Option 1: run the release build

1. Download `rock_mod_manager.exe` from [Releases](../../releases) and double-click it.
2. Your browser opens `http://127.0.0.1:8765` automatically (open it manually otherwise).
3. **Set the game directory on first run**: click the "mod 管理" pill in the bottom dock → click the panel title bar → enter the game root (e.g. `F:\WeGameApps\rail_apps\洛克王国：世界(2002304)`; it must contain `Win64\NRC\Content\Paks`).

   ![Game directory](docs/images/03-gamedir.jpg)

4. Turn on the mods you want in the panel (on = installed into the game's `Paks/mods/`).

   ![Toggle mods](docs/images/05-mod-toggle.jpg)

5. **Restart the game**; the mods load with it. Web switches (auto-aim / sweep / no-encounter …) apply instantly without a restart.

![Dock entry](docs/images/02-dock-modpanel.jpg)

### Option 2: run from source

```bash
python explore_server.py            # Python 3.10+, no third-party dependencies
```

Set the environment variable `ROCO_NO_BROWSER=1` first if you don't want the browser to open automatically.

### Rebuilding paks from Lua sources

Mod Lua sources live in `PakLua/` (one folder per pak; `pak.json` describes the packaging):

```bash
python PakLua/build_paks.py            # compile all -> overwrite bank/ and try to install into the game
python PakLua/build_paks.py --only 撒花mod_999_P
```

⚠️ Compiling requires a private key-carrying toolchain (`nrc_lua.py`) that is NOT distributed with the repository (search order in `PakLua/README.md`). Without it, just use the prebuilt paks shipped in `bank/`.

### Option 3: build the exe yourself

```bash
pip install -r requirements.txt     # pyinstaller only
python build.py                     # output: dist/rock_mod_manager.exe
python build.py --profile normal25  # pick the embedded profile
python build.py --clean             # remove build artifacts
```

`build.py` validates that every pak listed in `bank/mods.json` exists and that the profile `cfg/` folder is present (it exits with an error otherwise), then embeds bundled resources if present and prints each one. A full build is about 60 MB (the "Empty shoes" pak alone is 57 MB).

### Where data lives

| Path | Content |
|---|---|
| `Desktop\rocomods\config\` | Mod config files (what the web page edits; hot-reloaded within ~1-2 s while the game runs) |
| `Desktop\rocomods\exploremap\` | Exploration progress, presets, profiles, optional `map.jpg` background |
| `Desktop\rocomods\log\` `gather\` `owls\` `petbag\` | Statistics / gathering / shelter / bag data and logs |
| `%APPDATA%\RocoModManager\gamedir.txt` | Game directory setting |

### Bundled resources

`build.py` embeds the pet / skill data (`petinfo.json`, `conf_json/`), icons (`peticons/` `gathericons/` `naturemarks/`) and the map background (`_maptex/map_16k.jpg`) from the repository, so a fresh clone plus `python build.py` produces the full build.

- To use your own copies, put them in `game_data/` (gitignored); `build.py` prefers that folder.
- To swap the background at runtime, drop `map.jpg` into `Desktop\rocomods\exploremap\`; it takes priority over the embedded one.
- The project still builds and runs without these resources; the web page just lacks icons / background / pet data.

### Complete uninstall

1. In the web mod panel click "全部关闭" (turn everything off) — this deletes this project's paks from the game's `Paks/mods/`.
2. Close the page and the manager.
3. Delete `Desktop\rocomods\` and `%APPDATA%\RocoModManager\`.

Game program files are never modified, so nothing is left behind after these steps.

---

## Repository layout

```
rock_mod_manager/
├── explore_server.py      Manager + local web server (single file, stdlib only)
├── build.py               PyInstaller build script
├── requirements.txt
├── bank/                  Mod library: mods.json manifest + 25 .pak files
├── PakLua/                Mod Lua sources (one folder per pak + build script)
├── profiles/normal25/     Default profile: profile.json (mod set) + cfg/ (config snapshot)
├── pset/                  Web "preset" snapshot (preset.json + preset_cfg/)
├── assets/                Web avatar and alert sound
├── owls.json              Static owl shelter locations (collected in game)
├── gather_map.json        Gathering model → icon/type static layer
├── petinfo.json           Pet data: names / weight / height / stats / icon stem
├── conf_json/             PETBASE_CONF.json (evolution chains), SKILL_CONF_zhCN_loc.json (skill names)
├── peticons/ gathericons/ naturemarks/   Pet / gatherable / form-tag icons (96 px)
├── _maptex/map_16k.jpg    Web map background
├── icon.ico
├── README.md              简体中文
├── README.en.md           English (this page)
└── docs/images/           Screenshots
```

---

## How it works

- A mod is a `.pak` asset package placed in the game's `Content/Paks/mods/` folder and loaded by the game itself. The manager only copies / deletes files; it **never modifies game program files, injects into processes, or performs cross-process memory reads / writes**. Mods run inside the game's own Lua VM and obtain runtime data through existing game interfaces — so nothing is injected externally, but in-process game data *is* read (see [Disclaimer §5](#risks--disclaimer)). Lua sources are in `PakLua/`, one folder per pak.
- Mods and the web page exchange data through plain text files under `Desktop\rocomods\` (position, bag snapshot, switches, settings). The page is pushed at 10 Hz over WebSocket; switch commands are picked up by mods polling their config files once per second.
- The web server listens on the loopback interface only. There are no accounts and no remote server.

---

## What is not included

- The toolchain and keys required to compile `.pak` files (encryptor / bytecode compiler) — not distributed; the lookup order is documented in `PakLua/README.md`. The repository contains **no** tool capable of producing or modifying game asset packages.
- The mod Lua sources **are** in the repository: all 20 Lua mods are published under `PakLua/` and free to read. Only the 5 asset-only paks (model / audio / UI replacements) have no sources — see [`PakLua/README.md`](PakLua/README.md).

---

## Risks & Disclaimer

**Please read every item before use. By downloading, installing or running this project or any part of it, you confirm that you have read, understood and agree to all of the following. If you do not agree, stop using it and delete all files.**

### 1. Unofficial, no affiliation

- This is a player-made third-party mod and local tool. **It has no affiliation, partnership, authorization or endorsement with Tencent, WeGame, or the developers / operators of Roco Kingdom: World (collectively "the official party").**
- "Roco Kingdom: World" and all related names, trademarks and assets belong to the official party. The bundled pet data, icons and map, as well as the model / audio assets contained in the cosmetic mods, are likewise owned by the official party and are included here for personal study and convenience only. If you are a rights holder and object, open a GitHub Issue and the content will be removed after verification.

### 2. ToS violations and account risk

- Using any third-party mod may violate the game's Terms of Service, Privacy Policy and operating rules. **Any resulting warnings, feature restrictions, bans, wiped accounts or failed account recovery are solely your responsibility**; this project and its author are not liable and cannot help recover accounts.
- Automation mods (auto-aim, chess sweep, auto-watch, flower sweep, legendary farm, friend AFK, gifting, home helper, …) behave very differently from a human player and are **far more likely to be flagged as violations**; cosmetic mods (watermark off, fade off, empty shoes, …) alter officially intended display content and may also be flagged. Whether and how to use them is entirely your decision.

### 3. Server-side rate control and detection

- Some mods send commands to the game server (throwing, catching, gifting, teleporting, switching in battle, …). High-frequency or abnormally regular commands may trigger server-side controls: rejected commands, kicks, warning pop-ups, account flags, etc.
- This project **does not, and does not encourage anyone to, bypass anti-cheat or detection**. The mods run as game-loadable asset packages, but **this does not mean the official party allows it, and it is not guaranteed to go undetected**; you bear all consequences of detection.

### 4. Irreversible automated actions

- Auto-release, gifting, catching and dropping are **irreversible**. Although the release / gift paths apply multiple hard blocks (shiny / glass / favorite / locked pets), pets may still be lost through misconfigured rules, misunderstandings, mod bugs or breakage after a game update. **Try it small-scale in unimportant situations first, confirm the behaviour matches your expectations, and accept the risk of mistakes.**

### 5. Stability, compatibility and data safety

- Every game update can break mods: unexpected behaviour, freezes, crashes or disconnects; in extreme cases the client may crash and unsaved progress may be lost. **After a game update, turn all mods off and verify the game runs cleanly, then re-enable them one by one.**
- This project never modifies game program files; however, at runtime the mods read in-game data from local memory (character position, party, bag snapshot, character name and uid, …) and write it to **plain-text files** under `Desktop\rocomods\`. That folder contains your personal information — **redact it before sharing logs, screenshots or the folder itself**.
- The manager listens on `127.0.0.1` only and does not collect or upload anything; other programs on the same computer can access these local files and the local port.

### 6. Limitation of liability

- This project is provided **"as is" and "as available"**, without warranties of any kind, express or implied, including but not limited to merchantability, fitness for a particular purpose, accuracy, completeness, non-infringement, or being error-free / uninterrupted.
- To the maximum extent permitted by law, the authors and contributors **shall not be liable to anyone for any direct, indirect, incidental, special, punitive or consequential damages arising from the use of or inability to use this project (including but not limited to loss of accounts, virtual property, data, devices, profits or goodwill)**, even if advised of the possibility of such damages. This applies equally to the warranty and liability clauses of the MIT license.

### 7. Law and audience

- You must ensure that your use complies with the laws of your country / region and the game's official rules. **Do not use this project where such tools are prohibited.**
- This project is intended for adult players; minors should read this disclaimer with a guardian and decide together.

### 8. Free of charge, unofficial channels, tampered copies

- This project is **completely free and open source**. The author does not sell it anywhere and has not authorised any third party to sell it, install it for a fee, or bundle it commercially.
- **Do not buy this project from resellers, marketplaces, chat groups or file-sharing links.** Copies of unknown origin are typically resold, or repacked with miners / credential stealers. The project and its author are not responsible for stolen accounts, infected machines or financial loss caused by such copies, and cannot support or investigate them.
- If you already paid for it, request a refund from the seller, scan that copy for malware, and switch to the official release in this repository.
- Modified versions, repacks and derivative tools built by third parties from these sources are **not the author's work**; their publishers bear full responsibility for them.

### 9. Stopping use

- If you no longer want to use it, follow [Complete uninstall](#complete-uninstall); once the files are deleted, the manager and mods will no longer run on your computer.

---

## License

[MIT](LICENSE) © 2026 windhide

The MIT licence **covers only the author's own work**: the manager source (`explore_server.py`, `build.py`), the mod Lua sources and packaging scripts under `PakLua/`, and this documentation. It **does not cover** the following — their copyright belongs to the game's official party, this repository has no right to license them, and shipping them here grants no explicit or implied sublicense:

- Game pet / skill data (`petinfo.json`, `conf_json/`) and icons / map (`peticons/`, `gathericons/`, `naturemarks/`, `_maptex/`);
- Official model / audio / UI assets contained in the `.pak` files under `bank/`, and the cosmetic mods derived from official assets.

To reuse any of those official assets you need authorisation from the official party; the freedoms MIT grants you apply only to the author's own parts listed above.

---

**English** | [简体中文](README.md)
