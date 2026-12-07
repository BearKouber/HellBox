Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.2）/ What's Changed (vs V1.20.2)

- **体型缩放与灵魂互换 Bug 修复 / Scale & Soul-Swap Bug Fixes**
  - **修复主循环重复挂接**：`WorldManager.update` 改为幂等表标记防重入，避免自定义修正主循环每帧执行两次导致定时玩法（如灵魂互换 20s 变 10s）翻倍触发。
  - **修复缩小体型枪械俯射打地**：不再缩放 `FirearmComponent.range`（原版仅用于计算子弹向下俯角），消除缩小体型霰弹/步枪子弹严重俯冲打地导致的输出下降。
  - **修复缩小体型翻滚后敌军失明**：在缩小角色翻滚/倒地重建 `c_damage_zone` 时临时以 `1.0×` 创建碰撞体并立即恢复视觉缩放，避免碰撞体矮于敌军 `1.0m` 视线射线导致除狗外敌军看不到玩家。
  - **修复敌军抛射物误继承房主缩放**：拦截军团士兵手雷、Boss 手雷/毒痰、光能法球等 7 类敌军抛射物，不再误按房主玩家体型缩放模型、投掷速度与爆炸范围。
  - **修复放大体型死亡卡死/掉帧**：主/从端与回放在 `ragdoll_die` 前统一将缩放角色复位为 `1.0×`，彻底消除 `2.5×` 巨人死亡进动态布娃娃引发的 PhysX 严重卡顿与卡死。
  - **修复位置互换联机掉线/闪退与披风撕裂**：灵魂互换严格过滤空投舱入场演出、跳包飞行、撤离登机、搬运/终端交互与倒地等禁换状态，新增 `game_id` 会话校验与开局清大厅旧消息防跨局残留误触，落点补齐 `mover_fits_at` 胶囊体防卡墙校验，披风复位改为仅本地触发 `Unit.animation_event("teleport_cape")`（不发跨端 RPC/Flow），并在 `CustomizationComponent.update_unit` 刷新后当帧隐藏缩放角色披风。
  - **完善缩小体型登撤离飞船**：按真实穿梭机外壳 `c_shuttle` 碰撞阻挡距离将登机判定半径校准至 `2.65m`（含两侧 `climb_in` 骨骼 `1.75m` 兜底），优先复用原版 `overlap_callback_extract_players` 并补齐单机离线主端计数兜底，彻底解决 Mini 潜兵贴门仍偶发上不了飞船的问题。
  - **调整太刀/军刀护甲与伤害平衡**：在「更好的战备平衡」中移除太刀无视护甲/穿甲属性，基础伤害由 `250` 提升至 `300`（不带「有力的臂膀」无法砍动 `300` 甲首领，携带后威力 `400` 可破首领护甲，同时修复客机强臂近战加成在房主预测端未同步的问题；无论是否携带强臂均无法打动 `1000+` 重甲坦克）。
- **对局回放原地多选一键直传 / In-Place Multi-Select Replay Upload**
  - **免翻墙直传回放**：「战绩」页点击「上传回放」可直接在原战绩列表中多选、全选或筛选未上传对局，确认后弹窗填写可选备注即可自动压缩为 `.hbmatch` 并在后台直传（无需登录 Google 表单）。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
