# HellBox Lua 性能优化与防掉帧开发红线

> **每次修改 `mod/src/*.lua` 前必读**。本文由 V1.20.2 核心性能优化、V1.20.6 帧率腰斩（125 FPS → 57 FPS）事故复盘和 2026-12-10 第二轮热路径治理整理而来，是后续开发的强制编码规范，用来避免反复出现「优化一次 → 几个版本后又变卡」的回归。

---

## 〇、先搞清成本模型：`LuaJIT 2.0.3 + jit.off()` = 纯解释器

- HD1 在 win32 上启动时就调用了 **`jit.off()`**（原版启动脚本 `lua_src/unknown_37048a618abddc81.lua:803-805`，`netrec.lua` 注释同样写着「LuaJIT 2.0.3 + jit.off()」）。**游戏里全部 Lua 都跑在 LuaJIT 解释器上，不会生成 trace**，所以根本不存在「vararg NYI 导致 trace abort、退回解释执行」这回事。以前文档里这种说法是**错的**。
- 正确的成本模型：

  > **每帧成本 ≈ Σ（每帧调用次数 × 单次开销）+ 建表 / 闭包 / 字符串拼接引起的 GC**
  >
  > 单次开销 = Lua 调用帧（每多包一层约 0.05～0.2 µs）+ C API 往返 + 元表 `__index` / `__newindex` 分派 + `pcall` / `select` / `unpack` / `{...}`

- 推论：
  - 看「**调用次数**」而不是「写法」。`WorldManager.update` 每帧只调 1 次，变参 `...` 在这里的成本可以忽略；而 `Unit.get_data` / `Unit.is_a` 在原版 AI 里每帧被调用**几万次**，多一层 Lua 包装就是几万次额外调用，这才是 V1.20.6 腰斩的主因。
  - 按 120 FPS（每帧 8.3 ms）算，**每帧多出几千次 Lua 调用**就会掉出可见的帧数。随敌人数、投射物数、画字次数线性增长的路径是重点。
  - 变参 `...` 本身不会导致 JIT 失效，但 `{...}` / `select("#", ...)` / `unpack` 每次都有解释器成本和建表 GC，所以高频路径依然要用定参。
- 基准工具：`tools/hook_overhead_bench.lua`（会自动 `jit.off()`，对比各包装前后的单次耗时），改热路径前后都应跑一次。

---

## 一、历史事故复盘（真实 `.nrec` 录像数据）

| 版本 | 场景 | 平均 FPS | 根因 |
| :--- | :--- | :---: | :--- |
| V1.20.2 ～ V1.20.5 | 4 人房主 / N15 大怪潮 | **103 ～ 126.5 FPS** | V1.20.2 精简了总线、轮询和闭包 |
| V1.20.5（开体型缩放） | 同图 `planet_09` 4P 客机 | 98.9 → **68.5 FPS** | `Equipment/InventoryComponent.update_slaves` 每帧给每件装备建匿名闭包 `pcall(function() ... end)`，并查询 `world_pose` / PhysX 刚体 |
| V1.20.6（关体型缩放） | 3 人房主 N15 | 120 → **75.6 ～ 82.2 FPS** | `hellbox_bus.lua` 全局覆写了 `Unit.get_data` / `Unit.has_data`：原版每帧几万次调用，每次都多了一层 Lua 调用帧加 `...` 转发（解释器成本 × 调用次数） |
| V1.20.6（开体型缩放） | 4 人房主 N15 | 122 → **57.0 FPS**（腰斩） | 上述两项，加上投射物识别未缓存（循环 41 次 `Unit.is_a`），再叠加 `hellbox_music.lua` 每 0.25 s 建闭包、每 2 s 同步写盘 |
| 2026-12-10 第二轮 | 基线开销治理 | — | `is_off()` 每次约 15 次 Lua 调用加 3～4 次 C 调用、`HellBoxHop.config` 空代理 `__index`、name_font 每画一次字都查开关、敌军移速每帧逐敌逐贡献者求值、netplay 平时常驻拦截 `EntityAux.owned` / `GameObjectFieldsReplicator` / `Unit.flow_event` 等 |

---

## 二、不可逾越的性能开发红线

### 红线 1：严禁全局覆写引擎高频 C API
- **禁止覆写**：`Unit.get_data`、`Unit.has_data`、`Unit.is_a`、`Unit.alive`、`Unit.world_position`、`Unit.local_scale`、`EntityAux.state`、`EntityAux.has_component`、`Vector3` 等原版每帧调用数千到上万次的 C API。
- **原理**：在纯解释器下，包装函数的成本 = 原版调用次数 × 每层额外开销。一层再简单的 `function(u, a2) return orig(u, a2) end` 也会把原版 AI、寻路、组件循环里每一次调用都变成「Lua 帧 + C 调用」。用变参 `...` 包装还会多出转发成本。
- **正确做法**：防已销毁 Unit 引发 C++ 崩溃，要在**自己脚本的调用点**前置 `if u and Unit.alive(u)`，不要动全局引擎表。

### 红线 2：高频钩子用定参，不要 `{...}` / `select` / `unpack`
- 挂在每实体、每命中、每次画字路径上的钩子（`*Component.update_masters/update_slaves` 内逐实体调用的函数、`HealthComponent.command_master` / `calculate_damage`、`CharacterComponent.handle_animation_updates`、`HdGui.*` 画字等）**一律使用定参签名**，例如 `function(self, entities, dt, a1)`，且禁止在其中 `{...}` / `select("#", ...)` / `unpack`。参数个数以 `lua_src` 原版签名为准，不确定时多留一个占位参数。
- `WorldManager.update` 等每帧只调 1 次的钩子也统一写定参（`function(self, dt, a1, a2)`），以保持风格一致，但这不是性能重点。
- 低频一次性回调（`on_enter`、`on_exit`、`setup_master`）可以用 `...`。

### 红线 3：热循环内严禁创建匿名闭包和临时表
- 每帧逐玩家、逐装备、逐敌人、逐投射物的循环里，**严禁 `pcall(function() ... end)`、`{pcall(...)}`、临时 override 表**。每次都会在堆上分配对象，制造 GC 抖动。
- **正确做法**：抽成外层**具名函数**，用 `pcall(fn, a1, a2)` 并用多返回值接收（`local ok, r1, r2 = pcall(...)`）。需要临时替换函数时，用模块级常驻状态表加「保存 → 替换 → pcall → 无条件恢复」。

### 红线 4：高频开关查询必须按帧缓存，严禁高频路径挂空代理表 `__index`
- `is_off()`（custom_modifiers）、`HellBoxAlive.on()`、`name_font` 的 `on()` 这类开关查询，**同一帧内结果不会变**，必须按帧缓存。统一用 `HellBoxFrame.n`（由 `hellbox_alive.lua` 在 `WorldManager.update` 中自增）：
  ```lua
  local F = rawget(_G, "HellBoxFrame")
  local fn = type(F) == "table" and F.n or 0
  if fn > 0 and G.cache_frame == fn then return G.cache_val end
  ```
  `fn == 0`（离线测试 / 尚未进帧）时不缓存，保持原语义。
- 回放判断（`is_replaying()`）等「同一帧内会翻转」的状态必须在缓存外实时判断。
- **严禁在高频路径读一张空代理表**（`setmetatable({}, {__index = function ...})`）：每读一次都要走元方法。`HellBoxHop.config` 现在是**普通表快照**，由 hop 读盘或 alive 翻转时原地重建（`refresh_config`），**不要替换表对象**，因为别的模块可能缓存了引用。

### 红线 5：随实体数线性增长的每帧遍历，先筛生效项，再按单位缓存加节流
- 典型：敌军移速总线（`hellbox_controls_enemy.lua`）。每帧先筛出**这一帧生效的贡献者**（`spd_collect_active`），没有生效项就零开销早退。每只敌人的倍率按 `ctx.state` 弱表缓存，每 **0.25 s** 重算一次。生效集合一变（`spd_ver`）就立即失效。确需每帧实时的贡献者用 `{ live = true }` 显式声明（如 k20 逃跑）。
- `tostring(u)`、`Unit.get_data(u, "settings_path")`、`Unit.is_a` 批量循环、`Unit.find_actor` 必须按单位或类型缓存结果（如 `HomingComponent` 的轨道炮识别 `BG._orb_kind`）。注意：Unit lightuserdata 作键时弱表回收不掉，要改用 `ctx.state` 表作键（`__mode = "k"`），或在换局和回放 Seek 时清空。
- 目标值没变的单位不要每帧反复查矩阵和 PhysX（如 `sync_attached_scale` 记录 `{ s, t }`，至少节流 0.25 s）。
- **未启用的功能必须在入口第一行早退**，不要进入 `pairs()` 遍历或建表（如 `next(tbl) == nil` 早退）。

### 红线 6：按需子系统严禁平时常驻拦截高频基础 API
- 回放（`netplay.lua`）这类**只在特定模式生效**的子系统，严禁在加载时就永久包装 `Unit.*`、`EntityAux.*`、`GameObjectFieldsReplicator.read_fields/write_fields`、`GameSession.*`、`NetworkRouter.transmit_*`，否则平时每一次调用都要白付一层包装加判断的成本。
- 正确做法见 `netplay.lua` 的 `R.install_replay_hooks()` / `R.uninstall_replay_hooks()`：
  - 回放开始（`R.active = true`）时安装，`cleanup_replay_state()`（所有退出路径都会经过：正常退出、异常中止、`shutdown`）时成对恢复。
  - 恢复时只在「当前值仍是我们的包装」时才还原，被别的模块二次包装的记为 `stuck` 并写 WARN 日志，不会误删别人的包装。
  - `WorldManager.update` 每帧对账 `R.active` 和安装状态，作为兜底。
- 能这样按需装卸的前提是：原版 `lua_src` 按全局名**动态**取这些函数（每次调用都查 `EntityAux.owned`）。foundation 脚本在文件头缓存的是**原函数**，本来就不受包装影响。新增按需钩子前必须先 grep 原版确认这一点。
- 离线单测：`tools/replay_hooks_check.lua`。

### 红线 7：主线程读写盘：去时间戳签名、变更触发、`tmp + rename` 原子落盘、轮询错峰
- 主线程同步 `io.open` 受 Windows Defender 和磁盘调度影响，容易出现单帧尖刺。
- **写盘**：
  - 内容里有 `os.time()` / 已用时间之类每次都变的字段时，比较「去掉这些字段的签名」，**签名变化才写**，另加低频心跳（≥ 15 s，如 `hellbox_results.lua` 的 live-stats）。
  - 一律写 `path .. ".tmp"` 再 `os.remove(path)` + `os.rename(tmp, path)`，避免桌面端读到写了一半的文件。
  - **回放模式（`HellBoxNetPlayState.active == true`）和 HellBox 离线时，非回放模块一律停写盘**。桌面端关掉的功能也要停写（如 hop.txt 的 `music=0` → `hellbox_music.lua` 停止采集和写盘；旧 hop.txt 没有该键时按启用处理）。
- **读盘 / 轮询**：
  - 间隔 ≥ 1 s（play.txt 由 0.5 s 改为 1 s），多个读者共享同一份文件时共用全局缓存（如 `_hb_names_shared`）。
  - **错峰**：每帧最多一次轮询读盘，统一向 `HellBoxFrame.io_claim()` 申请名额，没拿到就顺延到下一帧，**不推进计时器**：
    ```lua
    local F = rawget(_G, "HellBoxFrame")
    if now >= next_t and (not (type(F) == "table" and type(F.io_claim) == "function") or F.io_claim()) then
        next_t = now + 1
        pcall(read_cfg)
    end
    ```
    已接入：hop.txt、hellbox-alive.txt、options.txt（qol）、perf.txt、play.txt、data-live.txt。

### 红线 8：回放视觉同步与布娃娃 PhysX 安全（防闪退、防句柄泄漏）
- 任何会对非 `1.0x` 缩放单位触发 `ragdoll_die` / `death` 动画的路径（包括 `netplay.lua` 的 `DeadSync.sync_dead_units`），**必须在播放动画前调用 `CustomModifiersMod._reset_scale_for_ragdoll(unit, world_proxy)` 复位为 `1.0x`，并执行 `World.update_unit`**。
- 回放每次 Seek 销毁或重建大量实体前，必须调用 `CustomModifiersMod.clear_replay_unit_caches()` 清空所有以 Unit 为键的缓存表。
- **严禁跨帧保存 Stingray 临时 `Vector3` / `Quaternion` 对象**：每帧末尾引擎会回收临时池，跨帧只能存纯数字 `x, y, z` 或 `Vector3Aux.box`。

---

## 三、发版前性能自检清单

每次修改 `mod/src/` 后、打包发版前，按以下步骤核查：

1. **静态红线扫描**：
   - 没有新增全局 `Unit.* = function(...)` / `EntityAux.* = ...` 覆写；
   - 高频钩子没有新增 `...` / `{...}` / `select` / `unpack`，循环内没有匿名 `pcall(function() ... end)`；
   - 新增的开关查询走了帧缓存；
   - 新增的文件轮询接入了 `HellBoxFrame.io_claim()`。
2. **LuaJIT 2.0 编译与上限检查**：运行 `tools/core_compile_check.py`，确认能编出 `.ljbc`，且主 chunk 没有超过 200 个 `local`、单个函数没有超过 60 个 upvalue。大文件新增辅助函数时优先挂在 `G._xxx` 或模块表上。
3. **离线单测全过**：`custom_modifiers_check.lua`、`replay_modifiers_check.lua`、`better_gear_split_check.lua`、`custom_perks_check.lua`、`netplay_check.lua`、`replay_hooks_check.lua` 及其他 `tools/*_check.lua`。
4. **开销基准**：`luajit tools/hook_overhead_bench.lua`，热路径包装改前改后的单次耗时不应退化。
5. **实机 `.nrec` 帧率对照**：在 N15 多人大怪潮（开 / 关体型缩放、开敌军移速修正）下实测，用 `.nrec` Footer 核对平均 FPS 和 `netrec` 的 `perf_avg_ms` 没有明显退化；再跑一次回放，确认 Seek 和 DeadSync 正常。
