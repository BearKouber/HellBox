# HellBox

[English](README.md) | [中文](README_zh.md)

HellBox 作者：**07**。**当前版本：V1.20.10。**

**HELLDIVERS™ 1**（Steam / Windows）的免费开源（MIT）MOD 工具箱：200+ 项玩法修正参数、网页工坊与分享码、13 人联机与分屏、原版引擎对局回放、自由选图、QoL 修复，都在一个窗口里一键开关。**绝不覆盖游戏原文件**，关掉顶部「核心」开关即恢复原版。

> **官网 & 在线工具：**
> - 官网主页：https://hellbox.auroraascent.cyou
> - 使用说明（安装 / 何时生效 / 导入教程 / FAQ）：https://hellbox.auroraascent.cyou/guide
> - 在线自定义参数工坊：https://hellbox.auroraascent.cyou/workshop
> - 社区玩法排行榜：https://hellbox.auroraascent.cyou/leaderboard
>
> **成品下载：** [官网发布页](https://hellbox.auroraascent.cyou) ｜ [GitHub Releases](https://github.com/BearKouber/HellBox/releases/latest) ｜ [Nexus Mods](https://www.nexusmods.com/helldivers/mods/63)（本仓库为源码）

## 核心功能

- **玩法 & 自定义修正参数工坊（200+ 元素）：**
  - 内置 `K01～K29` 控件卡与特性卡、「更好的战备平衡」（含全新 6 项专属天赋与阵地核心重做）、「更自由的战备选择」、鬼城 / 周期停电 / 电磁干扰等官方玩法卡。
  - 搭配 [在线参数工坊](https://hellbox.auroraascent.cyou/workshop) 自由定制四大扩展模块：
    - **★ 自定义天赋**（最多 8 槽 × 35 条词条积木，含按人独立生效的武器改造词条与阵地 / 架枪 / 残血 / 编队等 6 种触发条件，不污染队友同款武器）；
    - **⚔ 武器改造**（39 把公开安全武器 × 12 项词条）；
    - **🛰 战备改造**（全部 55 项红 / 绿 / 蓝 / 载具 / 黄战备全局倍率与单战备精调）；
    - **☠ 自定义难度**（三族巡逻队 / 警报增援 / 报复关不分难度一键直接替换、同屏上限与破限、全局怪物倍率 + 37 种单怪属性精调）。
  - 支持 `H1` 短码 / 超长分段码 / `81` 纯数字码导入到客户端「玩法」页，多张卡片自由叠加。
- **13 人联机 & 分头行动（分屏）：** 突破原版 4 人上限，最高支持 13 人房与独立镜头分屏；支持多人置中地图透明度与 Steam 屏蔽。
- **自动战绩 & 原版引擎回放：** 每局自动记录战绩并录制轻量 `.nrec` 录像，可在游戏原版引擎内回放、拖进度条、切换任意队友视角，并还原全部修正参数与 HUD。
- **指针替换 & 光圈配色：** 自定义瞄准准星颜色、不透明度与黑边（带雪地 / 沙地 / 暗处实时预览），自定义敌人光环与冠军怪地面光圈配色。
- **选图、其他战线与难度：** 自由指定任务 / 种族 / 环境 / 难度并预览小地图，支持本地解锁普通星区、进攻母星与保卫超级地球战线（不报给银河战争），以及分阵营难度增强。
- **Bug 修复 & QoL 便利：** 输入法防闪退、下车防穿地、出舱防卡死、换弹 Bug 修复、带箱子上车、一键丢装备、独立补给、过场加速（兼容 QoL Mod）、名字不乱码、队友 HUD 标记（来自 Dive Harder）等。

## 安装 / 卸载

1. 从 [官网发布页](https://hellbox.auroraascent.cyou) 或 [GitHub Releases](https://github.com/BearKouber/HellBox/releases/latest) 下载最新 ZIP，解压到可写入的普通文件夹（**不要放进 `Program Files`**）。
2. **先关闭游戏**，运行 `HellBox.exe`，打开窗口顶栏右上角的 **「核心」** 总开关。
3. 进入游戏游玩时请**保持 `HellBox.exe` 在后台开着**（关掉窗口后所有玩法与修正参数会在约 1 秒内自动退回原版）。
4. **卸载 / 恢复原版：** 关闭游戏 → 关闭顶栏「核心」开关 → 删除 HellBox 文件夹即可。

> 详细图文教程、各类参数生效时机与常见问答请见官网说明书：https://hellbox.auroraascent.cyou/guide

HellBox 不替换游戏原文件，而是在游戏 `contents` 目录中叠加独立补丁文件（`<包名>.patch_N`），关闭「核心」即撤下补丁，游戏原始文件始终保持原版。原版备份自动存放在游戏目录下的 `hellbox_backup`。

**和别的 MOD 一起用：** 可与 **Obsidian**、**QoL Mod**、**Dive Harder** 兼容共存：补丁按编号并排加载，关闭核心不会误删其他 MOD 文件，重叠功能自动让出。

**联机与房间门禁规则（保护野房）：**
- **房主开了修正参数 / 玩法 / 13 人上限时：** 游戏会自动拦下未开 HellBox 的普通玩家（显示版本不符），防止误入魔改房；房内开着 HellBox 的客机队友会**自动同步房主的修正参数镜像**，无需手动导码，且绝不会覆盖客机自己的本地存档。
- **进普通玩家的房间时：** 所有修正参数、自定义天赋（选装槽自动隐藏）、武器 / 战备改造、13 人与分屏等全部自动暂停，按纯原版运行，绝不污染野房。
- **开局前房里已有普通玩家（混房）：** 本局自动锁定为原版，回飞船后才重新检测。
- **中途房主掉线换房主：** 原先未锁原版的 HellBox 房中途换你接手时，本局自动沿用原房主配置打完，回飞船再切回自己的设置。

**分头行动 / 简化 HUD：** 「分头行动」跟随房主，且仅在 HellBox 开着时有效，关掉 HellBox 立即关闭。「简化 HUD」配置另存于 `%APPDATA%\Arrowhead\Helldivers\hellbox\simple-hud.json`。

**共享桥接的启动层：** 合并 BridgeCore 模块时，以游戏可读取的最高层启动脚本为准。不含启动脚本的补丁会跳过；编号断档之后的补丁不参与扫描。若最高层启动脚本不受支持，或资源层无法读取，会报告具体路径并停止合并。可离线运行回归测试：`python -m unittest discover -s mod -p 'test_bridge_layers.py' -v`。

<sub>隐藏的开发者模式：「关于」页版本号连点 10 次开启，开放单怪 / 单出怪源精细数据编辑与选图 / 日志等页面，风险自负。</sub>

希望大家玩得开心，也请不要影响别的玩家。

## 从源码构建

HellBox 使用 **Python 3.14.5+**（避开 3.14.0–3.14.4 的增量 GC 闪退问题，或使用 Python 3.13）与 **PySide6** 在 Windows 上开发。

```bat
pip install -r requirements.txt
python hellbox/app.py
```

安装核心需要 LuaJIT 2.0 编译 Lua 脚本。将 LuaJIT 放到 `tools/luajit-2.0/`，包含 `src/luajit.exe`、`src/lua51.dll`、`src/jit/` 和 `COPYRIGHT`（可从 [LuaJIT/LuaJIT](https://github.com/LuaJIT/LuaJIT) 的 `v2.0` 分支构建）。

**本地打包（普通构建）：**

```bat
python hellbox/make_exe.py
```

生成 `bin\HellBox\HellBox.exe`（PyInstaller 文件夹版）并在仓库根目录生成快捷方式 `HellBox.lnk`。

**发行版打包：**

```bat
python hellbox/make_exe.py --public
```

结果在 `.work\hellbox-public\HellBox`：`HellBox.exe` + `_internal`，旁边以明文方式放置 `mod`、`ai` 和 `tools`，并自动运行 `tools/private_leak_check.py` 与 `tools/import_order_check.py` 校验。

### 存档 / 设置写不进去：`fix-save.bat`

Windows 有时会把复制、解压或刚构建出来的目录标为 **低完整性（Low）**，导致保存设置时报 `Permission denied`。**右键 → 以管理员身份运行** `fix-save.bat` 即可恢复为 **Medium** 完整性并启动 HellBox（运行前先关掉 HellBox）。

### 可选组件

- 分屏：`mod/camera/runtime.luac` 为 HalfSugar 的 CameraCTRL 模块，从 `camera-src/` 构建（`python camera-src/CameraCTRL/bridge/compile.py <LuaJIT 路径>`）。
- `mod/src/hellbox_hop.lua` 由 `python tools/make_hop.py` 从 `mod/hop/` 生成。
- 仓库不含游戏原文件：安装核心时从玩家本地游戏文件读取原脚本（`character_state_machine`、`character_state_carry`），原样运行后追加 HellBox 模块。

## 目录

- `hellbox/`：PySide6 界面、分享码编解码器与打包脚本。
- `mod/`：核心安装器、自定义图标补丁与游戏内 Lua 模块（`mod/src`、`mod/hop`、`mod/camera`）。
- `ai/`：公开安全数据表（武器、战备、敌军、刷怪表等）。
- `camera-src/`：分屏 CameraCTRL 源码。
- `tools/`：构建、回归测试与安全检查工具。

## 鸣谢与授权

HellBox 由 **07** 制作；自有代码按 [MIT](LICENSE) 授权。收录的第三方组件保留各自授权，详见 [LICENSE](LICENSE)。

- **分屏 & 输入法防闪退 & HelldiversOptimization 修复（`mod/hop/`）：** **HalfSugar**（经授权收录）。
- **Dive Harder（队友 HUD 标记、隐藏目标、好友列表刷新与 QoL 修复）& 文本润色：** **Oct0pu5**（MIT，经授权收录）。
- **QoL Mod：** **SomeDoggo**。
- **自己补给、丢战备、隐藏样本轮廓：** **Lhgrzr**。
- **部分排版：** **91** · **增强数据来源：** **吃大份** · **总体规划与代码：** **Claude / Gemini**。
- **全体内测名单：** 91、HalfSugar、吃大份、K-ON!、Kent、QiQi、Lhgrzr、Six、深海のひとつ星、鬼鬼、Oct0pu5、Chis303、三九 - 塔达林高阶领主、金蒲公英、跑起来！、feng-ye、zz_pleia、Hardmod高难插件生化人、Asyralle、BJ。

字体：Silkscreen（SIL Open Font License，`hellbox/fonts/OFL.txt`）。LuaJIT © Mike Pall（MIT）。发行版包含 Python（PSF 授权）、PySide6 / Qt（LGPL-3.0）。

非官方粉丝 MOD，与 Arrowhead Game Studios 或 Sony Interactive Entertainment 无关。HELLDIVERS 是 Sony Interactive Entertainment 的商标。
