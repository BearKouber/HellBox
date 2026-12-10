Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.7）/ What's Changed (vs V1.20.7)

- **「更好的怪物平衡」全面重做 / Better Enemy Balance Rework**
  - **取消全局 1.25× 敌军移速**：回归原版机动节奏，靠阵型与兵种协同提供高难压迫感。
  - **N12～N15 巡逻全池随机 + 同刷协同掩护**：保留原巡逻侦察兵，并行附加 `1 头目 + 全非重型等概率随机池`（排除原巡逻重复兵种，N12=1+1 / N13=1+2 / N14=1+4 / N15=1+1重甲+4随机，N15 重甲为虫族巨兽 / 生化首领 / 光能决策者）。全队同点内环紧刷、同步起步弹性队列同行、遇敌/警报全队联动相互掩护（同步修复原版生化巨型者巡逻原地不动的问题），协同抬高上限至 30/33/38/42 且警报期主动让路防卡重甲。
  - **N12～N15 警报与报复波次重做**：N1～N11 保持 100% 原版、正式拉开 N12 与 N11 差距；重甲核按 `1~2 → 2 → 2~3 → 3` 梯次递增并带回全族中轻甲火力/突击/控场兵种，告别 4 首领 / 10 指挥官 / 5 决策者纯堆怪。
- **工坊新增「N12～N15 快捷配怪」自定义模块 / New D12–D15 Squad Composer in Workshop**
  - 官网参数工坊「自定义难度」新增「N12～N15 快捷配怪」，支持按 `固定 + 随机抽`（N+N）快捷编排 N12～N15 巡逻与自定义抽奖池，并按轻/中/重档位自由配置警报与报复波次（支持一键套用官方模板微调，生成 `H1`/`81` 分享码直接导入客户端生效）。
- **三族混编报复关升级 / Multi-Race Retaliatory Strike Upgrade**
  - 报复关开启三族混编时升级为各参战阵营按当前难度独立并行出完整波次（按波交错齐出），击杀目标数自动按参战阵营数量翻倍（2 族 ×2 / 3 族 ×3）。
- **巨人模式卡顿/闪退修复 & 零 GC 深度帧率优化 / Giant Mode Fix & Zero-GC FPS Boost**
  - 修复巨人模式（大体型）潜兵死亡与复活瞬间卡成 1 帧、联机掉帧及闪退的问题。
  - 将多层嵌套的 `HealthComponent.command_master` 合并为单层总线分发，并清理控件/天赋/13 人房与 `.nrec` 录屏热路径每帧临时表与闭包分配（录屏内容与回放格式完全不变，帧率更稳）。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
