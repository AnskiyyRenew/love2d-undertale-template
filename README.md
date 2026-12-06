# SoulEngine — A LOVE2D UNDERTALE Fangame Template

![ICON](./icon.png)

[English](#english) | [中文](#中文)

---

<a id="english"></a>
## English

`SoulEngine` is a LOVE2D template and framework for building games inspired by [UNDERTALE](https://undertale.com/). It covers what a fangame needs past the battle screen: overworld maps, dialogue, Tiled rooms, localization, debugging and packaging.

[Create Your Frisk](https://github.com/RhenaudTheLukark/CreateYourFrisk) was the main influence, and this follows its approach to project layout and workflow.

### What's included

Seven areas, each wired up with examples you can copy from.

- **Battle system.** FIGHT / ACT / ITEM / MERCY flow, enemy and player definitions, attack timing, hit / miss / flee logic, custom waves and wave templates, plus built-in bones and Gaster Blasters.
- **Overworld.** Tiled room maps, player movement with camera follow, collisions and trigger areas, signs, chests, save points, warps, scripted interactions, and random encounters that hand off to the battle scene.
- **Text, sprites & scenes.** Typewriter dialogue, instant text, bubble boxes, color / font / size / effect tags, multilingual text; scene switching, sprite management, layer sorting, tween and timing helpers.
- **Shaders, audio & GUI.** Screen shaders, multi-pass rendering, masks and stencils; sound and music with loop points and volume / pitch transitions; buttons, sliders, text inputs, panels, windows, dropdowns.
- **Tooling & workflow.** Custom error screen for readable crash reports, `_RELEASED` switch separating dev from release mode, fast scene reset / reload shortcuts, a bundled packager for `.love` / Windows exe / Android / love.js, a one-click LÖVE runtime installer, and a Tkinter localization editor in `Tools/` for the two-layer JSON flow with English and Simplified Chinese examples. Example scenes, waves and maps are included too.
- **API & networking.** GameJolt API (auth, trophies, sessions, datastore, scores and leaderboards), Discord Rich Presence over discord-rpc, `sock.lua` for multiplayer experiments, and Windows-only helpers for window management, screenshots and system dialogs.
- **Engine upgrades.** Everything you write lives in `Game/`, so a new engine version is a copy-and-overwrite rather than a merge.

### Upgrading the engine

Engine files are `main.lua`, `conf.lua`, `Scripts/`, `Resources/`, the root `Localization/` and `conf_pure.lua`, plus the sample maps in the root `Maps/`. You shouldn't need to touch any of them: content in `Game/` is loaded first, and deeper changes go through `Game/Hacks/` or `Game/Overrides.lua` instead of editing engine files.

`Game/` carries the whole game: `Animations/`, `Attacks/`, `Encounter/`, `Hacks/`, `Localization/`, `Logics/`, `Maps/`, `Resources/`, `Scenes/`, `Souls/`, `Waves/`, plus `Overrides.lua` and `conf_pure.lua`.

Upgrading takes three steps:

1. Download the new engine version.
2. Copy your `Game/` folder over the `Game/` folder of the fresh copy.
3. Run it.

Souls, animations, waves, encounters, maps, sprites, music, text and hacks all travel in that one folder, so there's nothing to diff or re-apply.

> This holds only while your changes stay on the Game side. Edits made directly to any file listed above count as engine changes and won't be carried over.

### Documentation

The docs are authored in a separate repository and published as a site. A static offline copy ships with this repo.

- **Source:** https://github.com/AnskiyyRenew/SoulEngine-Documentation
- **Online:** https://anskiyyrenew.github.io/SoulEngine-Documentation/
- **Offline:** open `Documentation/index.html` (English) or `Documentation/zh_CN/index.html` (简体中文) in a browser. No server or network needed.

> `Documentation/` is a generated copy of the offline build — don't edit it by hand. Source lives in the docs repository; re-export and replace the whole folder when the docs change.

### Getting started

**Prerequisites**

- Some familiarity with [UNDERTALE](https://undertale.com/) helps.
- [LOVE2D](https://love2d.org/) 12.0 or compatible. 12.0 has no tagged release yet, so the install scripts download the official CI build; newer builds should keep working.

**Run the project**

- One-click runtime: double-click `Packager\setup\install.bat` (Windows) or run `Packager/setup/install.sh` (Linux / macOS). It downloads LOVE 12.0 into `Packager/tools/love`, which stays inside the repo and can be deleted to uninstall. Afterwards start the game with `Packager\play.bat` / `Packager/play.sh`. On a machine that does not have the repository yet, start with `Packager\setup\bootstrap.bat` / `Packager/setup/bootstrap.sh` instead: it clones this repo and then installs LOVE. Or
- Use your editor's LOVE2D run feature. [Visual Studio Code](https://code.visualstudio.com/) with LOVE/Lua extensions is the common setup. Or
- drag the project folder onto `love.exe` (`lovec.exe` on Windows).

**Who this is for:** anyone building an UNDERTALE-inspired fangame in LOVE2D who wants battle and overworld together, and would rather read structured docs than dig through source.

**Mobile:** on Android, a file manager with a built-in editor such as [MT Manager](https://mt2.cn) works for browsing and editing scripts.

### Credits

Libraries this template uses:

- [MD5](https://github.com/kikito/md5.lua) by kikito — pure-Lua 5.1 MD5 implementation (`Scripts/Libraries/Utils/MD5.lua`), used for the GameJolt request signature.
- [dkjson](http://dkolf.de/dkjson-lua/) — JSON module for Lua with UTF-8 support (`Scripts/Libraries/Utils/dkjson.lua`).
- [STI](https://github.com/karai17/Simple-Tiled-Implementation) by karai17 — Tiled map loader and renderer for LÖVE (`Scripts/Libraries/STI/`).
- [sock](https://github.com/camchenry/sock.lua) by camchenry — networking library for LÖVE, for multiplayer experiments (`Scripts/Libraries/Network/sock.lua`).
- [bitser](https://github.com/gvx/bitser) by Robin Wellner — fast Lua binary serializer, one of sock's backends.
- [binser](https://github.com/CalvinRose/binser) by Calvin Rose — the other serialization backend shipped with sock.
- [lua-https](https://github.com/love2d/lua-https) — the native `https` module the GameJolt API needs (`Resources/Libs/https.dll`, Windows only).
- [discord-rpc](https://github.com/discord/discord-rpc) by Discord — the C library behind Discord Rich Presence (`Resources/Libs/DiscordRPC/`), bound through LuaJIT FFI by `Scripts/Libraries/DiscordRPC.lua`. The `DiscordGameSDK/` binaries ship alongside it but are not loaded.

### Community

- **Discord:** https://discord.gg/QeCmVMX7Mk
- **QQ Group:** 626073642

---

<a id="中文"></a>
## 中文

`SoulEngine` 是一个基于 LOVE2D 的模板与框架，用来开发受 [UNDERTALE](https://undertale.com/) 启发的游戏。除了战斗画面，它还覆盖了同人游戏需要的其他部分：大地图、对话、Tiled 房间、本地化、调试与打包。

[Create Your Frisk](https://github.com/RhenaudTheLukark/CreateYourFrisk) 是主要的影响来源，本项目的目录结构与工作流都参照了它。

### 包含内容

七个方面，每块都接好了线并附带可运行的示例。

- **战斗系统** FIGHT / ACT / ITEM / MERCY 流程、敌人与玩家定义、攻击时机、命中 / 未命中 / 逃跑逻辑、自定义波次与波次模板，内置骨头与 Gaster Blaster。
- **大地图** 基于 Tiled 的房间地图、玩家移动与相机跟随、碰撞与触发区、告示牌、宝箱、存档点、传送门、脚本化交互，以及可交接到战斗场景的随机遇敌。
- **文本、精灵与场景** 打字机对话、即时文本、气泡框、颜色 / 字体 / 字号 / 效果标签、多语言文本；场景切换、精灵管理、图层排序、补间与时序辅助。
- **着色器、音频与 GUI** 屏幕着色器、多通道渲染、遮罩与模板；带循环点与音量 / 音调过渡的声音与音乐播放；按钮、滑块、文本输入框、面板、窗口、下拉框。
- **工具与工作流** 可读崩溃报告的自定义错误屏、区分开发 / 发布模式的 `_RELEASED` 开关、快速场景重置 / 重载快捷键、随附的打包工具（`.love` / Windows exe / Android / love.js）、一键安装运行环境的脚本，以及 `Tools/` 下的 Tkinter 本地化编辑器与中英双语示例。另附示例场景、波次与地图。
- **API 与网络** GameJolt API（认证、奖杯、会话、数据存储、分数与排行榜）、基于 discord-rpc 的 Discord Rich Presence、用于多人联机实验的 `sock.lua`、Windows 专用工具（窗口操作、截图、系统对话框）。
- **引擎升级** 你写的东西全在一个 `Game/` 文件夹里，换新版本引擎时复制覆盖即可，不用做合并。

### 引擎升级

引擎侧的文件是 `main.lua`、`conf.lua`、`Scripts/`、`Resources/`、根目录下的 `Localization/` 与 `conf_pure.lua`，以及根目录 `Maps/` 里的示例地图，一般不需要改。放进 `Game/` 的内容会被优先读取，更深的改动通过 `Game/Hacks/` 或 `Game/Overrides.lua` 处理，不用动引擎文件。

`Game/` 装着整个游戏：`Animations/`、`Attacks/`、`Encounter/`、`Hacks/`、`Localization/`、`Logics/`、`Maps/`、`Resources/`、`Scenes/`、`Souls/`、`Waves/`，以及 `Overrides.lua` 与 `conf_pure.lua`。

升级就三步：

1. 下载新版本引擎。
2. 把你的 `Game/` 文件夹复制到新副本里，覆盖同名文件夹。
3. 运行。

灵魂、动画、波次、遭遇、地图、贴图、音乐、文本和 hack 全都在这个文件夹里，没有要 diff 的文件，也不用重新挂一遍覆盖。

> 前提是改动都留在 Game 侧。直接改过上面列出的文件属于引擎改动，不会被带走。

### 文档

文档在单独的仓库里编写，以站点形式发布；本仓库自带一份静态离线副本。

- **源仓库：** https://github.com/AnskiyyRenew/SoulEngine-Documentation
- **在线：** https://anskiyyrenew.github.io/SoulEngine-Documentation/
- **离线：** 用浏览器打开 `Documentation/index.html`（英文）或 `Documentation/zh_CN/index.html`（简体中文），不需要起服务或联网。

> `Documentation/` 是离线构建的产物副本，不要手改。源在文档仓库里，文档更新后重新导出、整目录替换即可。

### 快速开始

**前置条件**

- 建议先熟悉 [UNDERTALE](https://undertale.com/)。
- [LOVE2D](https://love2d.org/) 12.0 或兼容版本。12.0 目前没有带 tag 的正式发布，安装脚本下载的是官方 CI 构建；更新的构建应可继续使用。

**运行项目**

- 一键装运行环境：Windows 双击 `Packager\setup\install.bat`，Linux / macOS 运行 `Packager/setup/install.sh`。脚本会把 LOVE 12.0 下载到 `Packager/tools/love`（仓库内，删目录即卸载），之后用 `Packager\play.bat` / `Packager/play.sh` 启动。如果机器上还没有这份仓库，先从 `Packager\setup\bootstrap.bat` / `Packager/setup/bootstrap.sh` 开始：它会克隆本仓库再装 LOVE。或
- 用编辑器的 LOVE2D 运行功能，常见选择是 [Visual Studio Code](https://code.visualstudio.com/) 配合 LOVE/Lua 扩展。或
- 把项目文件夹拖到 `love.exe` 上（Windows 上是 `lovec.exe`）。

**适合人群：** 在 LOVE2D 里做 UNDERTALE 风格同人游戏、需要战斗和大地图、更希望读结构化文档而不是翻源码的人。

**移动端：** 在 Android 上，可以用 [MT Manager](https://mt2.cn) 这类带编辑器的文件管理器浏览和修改脚本。

### 致谢

本模板使用了以下库：

- [MD5](https://github.com/kikito/md5.lua) by kikito —— 纯 Lua 5.1 的 MD5 实现（`Scripts/Libraries/Utils/MD5.lua`），GameJolt 请求签名用。
- [dkjson](http://dkolf.de/dkjson-lua/) —— 支持 UTF-8 的 Lua JSON 模块（`Scripts/Libraries/Utils/dkjson.lua`）。
- [STI](https://github.com/karai17/Simple-Tiled-Implementation) by karai17 —— LÖVE 的 Tiled 地图加载器与渲染器（`Scripts/Libraries/STI/`）。
- [sock](https://github.com/camchenry/sock.lua) by camchenry —— LÖVE 的网络库，用于多人联机实验（`Scripts/Libraries/Network/sock.lua`）。
- [bitser](https://github.com/gvx/bitser) by Robin Wellner —— 快速的 Lua 二进制序列化库，sock 的后端之一。
- [binser](https://github.com/CalvinRose/binser) by Calvin Rose —— 随 sock 一起附带的另一个序列化后端。
- [lua-https](https://github.com/love2d/lua-https) —— GameJolt API 需要的原生 `https` 模块（`Resources/Libs/https.dll`，仅 Windows）。
- [discord-rpc](https://github.com/discord/discord-rpc) by Discord —— Discord Rich Presence 背后的 C 库（`Resources/Libs/DiscordRPC/`），由 `Scripts/Libraries/DiscordRPC.lua` 经 LuaJIT FFI 绑定。`DiscordGameSDK/` 的二进制随附但未被加载。

### 社区

- **Discord：** https://discord.gg/QeCmVMX7Mk
- **QQ 群：** 626073642
