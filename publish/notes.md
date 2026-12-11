Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.8）/ What's Changed (vs V1.20.8)

- **紧急修复按地图闪退 / Hotfix: Map Open Crash**
  - 修复 V1.20.8 中 `Hud.draw_map` 钩子漏传第 6 参数导致的「进游戏按一下地图立刻闪退（`lua/hud/hud.lua:0: attempt to index a nil value`）」问题。
- **同步修复两处同源丢参隐患 / Fixed Two Related Truncated-Argument Hooks**
  - 补齐 `EnemyUtility.walk_towards_target_and_melee`（6 参）与 `CharacterStateDodge.on_enter`（5 参）的完整参数透传，消除近战敌军出招与潜兵飞扑/鱼跃时的隐藏丢参风险。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
