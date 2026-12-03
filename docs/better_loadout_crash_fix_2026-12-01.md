# 2026-12-01「更好的战略配备」跨局进图秒退排查与修复记录

## 1. 现象与日志证据

来源日志：`bug/game (3).log`、`bug/hellbox (4).log`、`bug/game-probe.last-crash (1).txt`。

- **无 Lua 报错堆栈**：`game (3).log` 中的 `ERROR` 条目均为 `hb_log.lua` 默认日志级别输出的状态记录，`better_gear` / `better_perks` / `better_loadout` 的 `tick err` 均为 0 条，说明属于 **Bitsquid 引擎 C++ 层直接崩溃**（`pcall` 无法捕获）。
- **开启「更好的战略配备」期间（`2026-12-01 08:48 ~ 12:27`）**：
  - 17 次重启后的**第 1 局全部正常进入并游玩**（17/17）；
  - 共出现 **16 次房主进图秒退**，全部满足同一前置链路：`上一局结束 → transition → main_menu | 没房间 → main_menu | 房主 → menu → mission_start → 加载地图完成 → 现在：game → netrec 开始录制` 后 **0~1 秒内立刻闪退**（未走到 `better_loadout spawn`）；
  - 即使前后两局星球、种子、配装完全一致（如 `12:05` → `12:12`、`12:13` → `12:16`），退回主菜单后再进第 2 局仍立即秒退。
- **联机开启期间（`11-30 13:05`、`12-01 13:09`、`12-01 13:38`）**：
  - `13:02` 套上 `better_gear` → `13:09:39` 房主迁移接手后 20 秒闪退；
  - `13:12 ~ 13:33` 未开 `better_gear` 稳打 20 分钟；`13:33:16` 套上 `better_gear` 后下一局打 3 分半闪退。
- **关闭「更好的战略配备」之后（`12-01 13:40 ~ 16:31`）**：
  - 保持 `hellbox_8p`（13 人模式）、`name_font`、`netrec`、`seat_exit_fix` 等所有其余功能开启，**连续游玩 9 局（累计近 3 小时，含 50 分钟长局），0 次闪退**。

---

## 2. 根因定位

1. **`exit_to_menu` 跳过 2 秒单位卸载缓冲**：
   - 原版正常结算或「中止任务」（`StateGame.do_abort_mission`）会先对所有 owned unit 调用 `entity_spawner:despawn_entity`，再继续在存活的 `game_world` 中空跑 `exit_timer = 2` 秒，让模块在旧世界销毁前把失效单位清理干净。
   - 直接退回主菜单（`StateGame.exit_to_menu`）或断线会立刻切 `transition → main_menu` 并销毁整个 `game_world`，跳过 `despawn_entity` 缓冲期，导致上一局存活的 `Unit` 指针全部残留在模块级缓存表中。
2. **Bitsquid `Unit` 为 `lightuserdata`，LuaJIT 弱键表不会回收**：
   - 在 Helldivers（Bitsquid + LuaJIT 2.0）中，`Unit` 是 C++ 原始指针 `lightuserdata`，`setmetatable({}, { __mode = "k" })` **无法自动回收 `lightuserdata` 键**；同时 `better_perks.lua` 中还存在强引用普通表 `{}`。
   - 下一局进入新 `StateGame` 时，脚本立刻遍历这些未清空的残留表，对已销毁旧世界的悬空 `Unit*` 调用 `Unit.alive(...)`（或在指针地址被新世界复用时错用旧缓存/执行错误引擎操作），直接触发 C++ 访问违例崩溃。
3. **涉及残留表清单**：
   - `mod/src/better_gear.lua`：`smoke_areas`、`grenade_smoke_ttl`、`recent_smoke_grenades`、`dz_saved`、`tesla_ring_cd`、`quick_saber_return`、`ninja_sneak_rec`（以及 `89a0618` 旧版的 `dual_linked`，且旧版双持还对远端队友副武器调用了 `World.unlink_unit`/`World.link_unit`）。
   - `mod/src/better_perks.lua`：`patched_weapons`、`laser_marked`（强引用）、`driver_saved`、`BP.veh_reloads`（强引用）、`BP.mysterious`。
4. **附带隐患**：
   - `better_gear.lua` 中 `EnemyComponent.update_target`、`EnemyComponent.command_master`、`WeaponUtility.shoot_ray_callback` 在捕获异常后直接 `error(err, 0)` 重抛，易在边界异常时直接炸引擎；
   - `better_loadout_menu.lua` 中 `last_pub_perk` / `last_pub_bl` 未按房间句柄变化重置，退回 `main_menu` 重建房间后可能跳过向新房间重新同步 `hb_bl` / `hb_perk`。

---

## 3. 修复内容（2026-12-01）

- **`mod/src/better_gear.lua`**：
  - 新增 `BG.clear_match_state()` 与 `BG._clear_smg_quick_saber()`，原地清空 `smoke_areas`、`grenade_smoke_ttl`、`recent_smoke_grenades`、`dz_saved`、`tesla_ring_cd`、`ninja_sneak_rec`、`quick_saber_return`（清理时不调用 `Unit.alive`）。
  - 挂钩 `StateGame.on_exit`，退出关卡前后同步清理 `BetterGear` 与 `BetterPerks` 局内表，并调用 `restore_bug_patrol_groups()` 还原 N12+ 虫族巡逻组表。
  - 在 `tick(dt)` 最前面追踪 `BG._last_game_state`，一旦检测到离开关卡或切换新 `StateGame` 实例即立即清空（仅在 `st == nil` 时还原 `bug_patrol_groups`，避免覆盖新局 `StateGame.on_enter` 刚写入的巡逻配置）。
  - 将 `EnemyComponent.update_target`、`EnemyComponent.command_master`、`WeaponUtility.shoot_ray_callback` 的异常重抛改为写入 `HellBoxLog`。
- **`mod/src/better_perks.lua`**：
  - 新增 `BP.clear_match_state()`，原地清空 `patched_weapons`、`laser_marked`、`driver_saved`、`BP.veh_reloads`、`BP.mysterious`，并重置 `laser_scan_cd = 0`。
  - 挂钩 `StateGame.on_exit` 并在 `tick(dt)` 最前面追踪 `BP._last_game_state`，离开或切换关卡时第一时间清空。
- **`mod/src/better_loadout_menu.lua`**：
  - 增加 `last_pub_lobby` 跟踪，房间断开或切换新房间句柄时自动重置 `last_pub_perk` / `last_pub_bl`，确保重建房间后正常重新同步 Steam 成员数据。

---

## 4. 开发规范备忘

> 以后在 HellBox 任何 Lua 模块中，只要以 `Unit`（`lightuserdata`）作为表键或表值做局内缓存，**切勿依赖 `__mode = "k"`**，必须挂 `StateGame.on_exit` 并在 `tick` 中追踪 `game_state()` 实例变化，在访问 `Unit.alive(...)` 之前无条件清空旧局缓存。
