# Helldivers 1 原引擎 3D 回放 — 方案 A 实施计划（新对话交接文档）

> 生成时间：2026-11-27  
> 适用分支：`P:\Claude\HellBox` 的 **`replay`** 分支（保持 `main` 干净）  
> 目标：把现有「状态快照 → 游戏内 3D 木偶回放」补齐到 **90%~95% 原版观感**（真实怪物动作/开火、M-25 迫击炮等 3D 抛物线实体弹道、战备/空投/载具、真实玩家名/外观/战备栏 HUD、明确死亡原因与击杀播报、原生 3D 音效），同时保留 **单份 `.hdrec` 三合一（AI 训练 + 15× 加速打分 + 2ms 任意拖动 3D 回放）**。

---

## 一、环境与现状速查

- **代码仓库**：`P:\Claude\HellBox`（分支 `replay`）
- **Python 环境**：`P:\Claude\Helldivers\.venv\Scripts\python.exe`（Python 3.14.4，自带 `compression.zstd`、PySide6 6.12.0）
- **LuaJIT 2.0 编译器**：`P:\Claude\Helldivers\tools\luajit-2.0\src\luajit.exe`（执行 `luajit -b` 时 `cwd` 必须在它自己所在目录以找到 `jit/bcsave.lua`）
- **游戏拆包原版 Lua（725 文件）**：`P:\Claude\Helldivers\mod\lua_src`（核对任何引擎 API、单位路径、动画事件、特效名一律以这里为准）
- **游戏安装目录**：`g:\steam\steamapps\common\Helldivers`
- **注意**：`P:\Claude\HellBox\mod\public_release` 存在，本地打包会过滤 `PRIVATE_SCRIPTS`；`replay_probe.lua` 留在 `PRIVATE_SCRIPTS`，`replay_puppet.lua` 保留打包。

### 已完成文件（v3 基础设施已通）
1. `P:\Claude\HellBox\ai\hdrec.py`：`.hdrec` v3 紧凑编解码器 + `HdrecReader`（2ms 关键帧跳转）+ `read_for_score` 对拍适配器
2. `P:\Claude\HellBox\mod\src\replay_puppet.lua`：v3 纯数值 `double[]` 共享内存信箱（Seqlock 防撕裂 + 64 槽独立事件环 + 3s 看门狗 + 联机保护 + 原版 `Unit.destroy_actor` + `customization.visible`/`inventory_hidden` + `encounter/patrol:set_disabled` + `fonts/fonts` 局内 HUD）
3. `P:\Claude\HellBox\tools\replay_player.py`：v3 PySide6 60Hz `PreciseTimer` 悬浮回放器 & 打分校准条（后台线程预解码 + 跨块插值 + 热力条 + 红点跳转 + `.review.json` 导出）
4. `P:\Claude\HellBox\mod\build.py`：已配置 `replay_puppet.lua` 打包与兄弟目录 `luajit.exe` 回退

### 历史关键教训（新对话务必牢记，别再踩坑）
- `Application.can_get` 不存在；调用 `World.spawn_unit` 传入不存在路径或未加载阵营包的单位会触发**无法 `pcall` 捕获的 C++ 断言闪退**！所有单位路径必须对照 `lua__generated__unit_paths.lua` 校验，怪物必须检查 `Boot.package_manager:is_package_online("resource_packages/race_" .. race)`。
- 归一化角度 `normalized_angle` 周期为 **`[0, 1)`（`1 = 2π`）**，不是 `[-1, 1]`！回绕阈值 `0.5`，用 `math.normalized_angle_to_quaternion(r)`。
- `CameraManager:world_to_screen(pos)` 返回 `Vector3(screen_x, depth, screen_y)` —— **`sp.z` 才是屏幕纵坐标 Y，`sp.y` 是深度**。
- `Actor.set_collision_enabled` 不存在，销毁木偶碰撞体用 `Unit.destroy_actor(u, i - 1)`。
- 隐藏真潜兵不要改本体 visibility（退出会露双模型），用 `EntityAux.state(u,"customization").visible = false` 和 `EntityAux.state(u,"inventory").inventory_hidden = true`；无敌用 `EntityAux.state(u,"health").invincible = true`。
- 停刷怪用原版 `st.encounter_manager:set_disabled(true)` 和 `st.patrol_manager:set_disabled(true)`，清真怪必须先收集到表里再 `despawn_entity`（绝不边遍历边删）。
- `replay_puppet.lua` 缺失某帧敌人时一律静默 `safe_destroy`，绝不能当成死亡播死亡动画。

---

## 二、方案 A 分步实施清单

### Step 0：先修掉已知 C++ 路径闪退（5 分钟）
- **根因**：`replay_puppet.lua` 第 77 行把 `cyborg_hulk_assassinate` 错写成了 `characters/cyborg_hulk/cyborg_hulk_assassinate`（正确路径是 `characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate`）。
- **根治做法**：写一个校验脚本，把 `replay_puppet.lua` 中 `ENEMY_BY_ID`、`WEAPON_BY_ID`、`VEHICLE_BY_ID` 以及后续新增的 `PROJECTILE_BY_ID`、`PROP_BY_ID` **全部与 `P:\Claude\Helldivers\mod\lua_src\lua__generated__unit_paths.lua` 自动比对**，100% 匹配才允许编进补丁，从根源杜绝路径拼错闪退。

---

### Step 1：`.hdrec` v4 分段可扩展格式（`HDREC04\0`）
在接入新录制数据前，先把 `ai/hdrec.py` 的单帧编码改为 **TLV 分段格式（`tag: u8, len: u16`）**，确保未来加字段永不破坏旧读取器：
- 保留 30s Keyframe 块 + zstd level 9 + 2ms `seek` + 与 `rec_score.read` 100% 逐项对拍。
- 规划分段 Tag：
  - `0x01 PLAYERS`：位置/速度/朝向/状态/武器弹药/护盾/体力/载具座位/`idle`
  - `0x02 ENEMIES`：增删改（带真实 `z`、真实精英变体 `variant_i`、`u32` 血量、`u16` 归一化角 `[0,1)`）
  - `0x03 VEHICLES`：机甲/装甲车/摩托/炮台（含独立炮塔朝向 `trot`、血量、状态）
  - `0x04 PROJECTILES`：飞行中 3D 抛射物轨（M-25 迫击炮弹、手雷、RPG/EAT/突击兵火箭、坦克炮、毒雾/火墙区域）
  - `0x05 PROPS`：战备信标（红/蓝光柱、倒计时）、空投仓（含下落高度 `z`，还原砸人死因）、撤离信标与撤离机
  - `0x06 CAMERA`：精确 6DoF（`CameraManager.position` + `follow_spin` + `follow_angle` + `follow_distance`）
  - `0x07 SLOW`：5Hz 地形射线 `rk`、任务目标与撤离状态、玩家 4 格战备冷却/剩余次数
  - `0x08 EVENTS`：零降频精确事件流：
    - `anim`：潜兵 & 怪物真实动画事件 `(gt, uid_or_eid, is_enemy, anim_event_name)`
    - `tracer`：原生 `EffectManager.spawn_tracer`（含敌我全部实弹、跳弹、法线、`tracer_type`）
    - `explosion`：原生 `ExplosionManager.do_explosion`（含精确 `info.effect` 特效名、`info.audio`、半径、归属者）
    - `particle`：白名单关键粒子（毒池、火墙、护盾碎裂、血花、枪口焰）
    - `sound`：节流 3D 音效（`TimpaniWorld.trigger_event` 名称 + 坐标）
    - `killfeed`：结构化击杀/死亡/倒地/拉起原因（受害者、凶手 ID/类型/名字、武器/伤害来源、是否友伤/空投砸死）
- 文件头 `header` 新增：
  - `player_names`：`uid -> UTF-8 真实游戏昵称`
  - `appearances`：`uid -> 盔甲/头盔/披风/重甲/靴子 单位路径`
  - `stratagems`：`uid -> 4 格战备图标与名称`
  - `enemy_z: true`

---

### Step 2：升级游戏内录制探针（核心！赋予画面血肉）
改造 `P:\Claude\HellBox\mod\src\ai_bridge.lua`、`mod\src\ai_mech.lua` 与 `P:\Claude\HellBox\ai\recorder.py`（仅在录制开启时采集，平时零开销，**玩家电脑端不跑打分**）：

1. **真实动画事件捕获（让怪物和潜兵真正“活过来”）**
   - 查阅 `lua__components__enemy_component.lua`（L1217-1226, L1794-1804）与 `lua__components__character_component.lua`：
   - Hook `EnemyComponent` 的动画分发（含 `rpc_animation_event` / `queue_command_slave(..., "animation_event", ...)`）与 `CharacterComponent` 关键动作（`melee`、换弹、卧倒/翻滚、拉人、打字输战备、受击、死亡布娃娃），把实际触发的动画事件名送进事件流。
2. **全量原生弹道 & M-25 等 3D 抛射物（彻底还原 M-25 三连抛物线与敌人开火）**
   - Hook `EffectManager.spawn_tracer`（`lua__managers__effect_manager.lua` L11-69）：一次性拿到潜兵 + 敌兵（生化激光、浩克机枪、光能狙击等）所有实弹的精确 `(tracer_type, start_pos, hit_pos, bounce, hit_normal, can_bounce)`。
   - 查阅 `lua__components__projectile_component.lua` / `lua__components__launcher_component.lua`：
     - 采集当前飞行中的抛射物实体 `(proj_id, unit_path, x, y, z, rot)`（如 M-25 炮弹、手雷、RPG、坦克炮），或捕获发射瞬间 `(pos, vel, gravity, unit_path)` + 落地销毁事件，让回放引擎以真实 3D 抛物线渲染每一发炮弹及尾烟！
3. **真实爆炸特效 & 持续危害区 & 3D 音效**
   - Hook `ExplosionManager.do_explosion`（`lua__managers__explosion_manager.lua` L224-232）：把真实的 `info.effect`（区分 M-25 毒爆、手雷、核弹、空袭、坦克炮）和 `info.audio` 录下来，不再统一写死 `wep_impactgrenade_explosion`。
   - 查 `lua__managers__hazard_manager.lua` / 毒池/火墙创建点，记录生成与消散时间。
   - 轻量白名单 Hook `TimpaniWorld.trigger_event`（节流去重，只录枪声/爆炸/警报/呼叫/载具，控制事件率）。
4. **战备光柱、空投仓、载具/炮台、撤离机**
   - 在 `ai_bridge.lua` 中采集：
     - 战备信标（红/蓝颜色、位置、落地倒计时）
     - 降落中的空投仓（位置 `x, y, z` —— 直接还原“被空投仓砸死”的画面！）
     - 活跃载具/机甲/炮台（`VehicleComponent` / `TurretComponent` 坐标、车身角、炮塔角、血量）与玩家乘载状态 `(veh_uid, seat_idx)`
     - 敌怪真实 `z`（`ENEMY_KEEP` 加 `"z"`）与真实变体名 `name`
5. **真实 HUD & 击杀死因播报**
   - 采集 `player_go:get("name")`（UTF-8 真实玩家名）、外观 6 件套（`CustomizationComponent`）、4 格战备槽位与冷却、精确相机 6DoF。
   - 在 `hurt` / `kill_by` / `dead` / `downed` 处补充清晰死因归因（如 `owner_name`、`weapon_or_damage_type`、空投仓/载具碾压/友军 M-25/具体敌人名）。
6. **直接落盘 `.hdrec` v4**
   - 更新 `ai/recorder.py` 支持直接流式写出 `.hdrec` v4（或提供转换兼容旧 `.jsonl.gz`），`ai/rec_score.py` 支持直接读 `.hdrec` 提速 15×。

---

### Step 3：升级回放端支持 v4 全部真实轨
更新 `mod/src/replay_puppet.lua` 与 `tools/replay_player.py`：
1. **动画直通**：收到 `anim` 事件直接对对应木偶调用 `try_anim(u, ev_name)`，不再靠状态猜挥刀/扑咬/开火/换弹/Q 肘击。
2. **真实抛射物渲染**：在 `replay_puppet.lua` 新增 `G.projectiles`（如 M-25 迫击炮弹模型/尾烟粒子沿真实 3D 抛物线飞行）与 `G.props`（战备红蓝光柱、空投仓砸落、撤离机）。
3. **真实爆炸/毒池/3D 音效**：按事件里记录的真实 `effect` 路径播粒子、按真实 `audio` 播 3D 音效（加白名单与 `pcall` 保护）。
4. **载具炮塔独立旋转 + 玩家外观 6 件套**：为 APC/HAV/坦克生成炮塔子单位同步 `trot`；潜兵按录像里的 `appearances` 穿真实盔甲/头盔/披风。
5. **完整原版风格 HUD + 死因播报**：
   - 底部 4 人卡片显示**真实玩家昵称 + 血条/护盾 + 武器弹药 + 4 格战备图标/CD**
   - 屏幕右上角增加 **实时击杀/死亡播报条（Killfeed）**，例如：`[02:14] 小明 被 队友老王 (M-25 迫击炮) 炸死` / `[03:05] 小明 被 空投仓 砸死` / `[04:20] 小明 被 生化浩克 击杀`，一眼看清每次倒地与死亡的精确原因！
6. **精确 6DoF 镜头**：优先使用新录像录下的 `CameraManager.position` + `follow_spin/angle/distance`，消除 17m 固定距离与地面 `z=0` 误差。

---

### Step 4：端到端实机验收标准
1. **路径与稳定校验**：自动化脚本校验全部单位路径 ∈ `lua__generated__unit_paths.lua`，跑完整 15 分钟高压生化/虫族局 0 闪退。
2. **新探针实录一局**：开一局双人（带 M-25 迫击炮、机甲/战备、有意测试倒地/复活/空投砸死），直接生成 `.hdrec` v4。
3. **五项肉眼验收**：
   - 怪物有真实挥刀/扑咬/开枪弹幕/受击/死亡，高台不陷地，跨 0/1 不转圈；
   - M-25 迫击炮能清晰看到 3 发抛物线飞行轨迹、落地真实毒爆与毒雾；
   - 每次玩家倒地/死亡在画面和右上角播报条里一眼看清死因；
   - 底部 HUD 完整显示真实玩家名、血/盾、武器弹药、战备状态与头顶名牌；
   - 16 分钟录像体积控制在 ~4~6 MB，2ms 任意拖动，且 `rec_score` 打分与原版逐项一致。
