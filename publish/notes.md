Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.10）/ What's Changed (vs V1.20.10)

- **巨人 / 迷你潜兵全套同步缩放升级（空投舱、装备、战备与载具） / Full Body-Scale Sync for Pods, Gear, Stratagems & Vehicles**
  - 空投舱（降落、出舱与砸地范围）、随身武器与补给箱装备、红战备（核弹/空袭/炮击弹头与爆炸范围）、绿战备（炮台/地雷/磁暴塔/干扰器/地狱火等）及全部载具/机甲/摩托/AT-47 均自动跟随呼叫者体型同步缩放（系统空投保持 `1.0×`，混编局严格隔离不串味），并在载具生成第 0 帧抢先缩放。
  - 修复巨人潜兵扫雷器浮空扫不出地雷、核弹缩放闪退、坐 AT-47/摩托披风复现及上下车缩放闪烁，全面适配全部载具多座位交互提示与受阻下车脱困半径。
- **彻底根治巨人/迷你死亡 1 帧卡死 + 变形体型夸张飞尸演出 / Zero-Lag Scaled Corpse Physics & Dramatic Knockback**
  - 缩放潜兵死亡彻底绕开原生 PhysX 18 关节布娃娃死锁（稳 144 FPS 零卡顿），改为保持变形后巨人/迷你体型的纯脚本 3D 抛物线飞尸与翻滚弹跳；核弹/空袭/手雷爆炸、冲锋虫冲撞、生化坦克/友军载具碾压及空投仓砸击均会按真实方向夸张飞出屏幕平面（`1.0×` 普通潜兵保持原版布娃娃）。
- **地狱火炸弹 Boss 伤害适配、多人地图置中开关与回放升级 / Hellbomb Boss Damage, Co-op Centered Map Toggle & Replay Polish**
  - 地狱火炸弹（Hellbomb）对三族 Boss 造成无视护甲/护盾的 `max(25000, Boss 最大血量 × 25%)` 伤害（普通单位保持原版）。
  - 联机页「状态栏」新增「多人地图置中」开关（默认开启，可关闭恢复原版面板内地图）。
  - 回放跟随镜头恢复原版 1× 顺滑阻尼（防镜头甩动头晕），补齐回放载具体型同步记录与敌怪濒死血量线还原。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
