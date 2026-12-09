Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.6）/ What's Changed (vs V1.20.6)

- **全新「三族怪物混编」& 三王同屏 Boss 入侵 / New Multi-Race Monster Mix & 3-Boss Same-Screen**
  - **三族怪物混编（跨阵营联合入侵）**：桌面端与官网工坊同步上线可细化定制的三族混编卡，支持虫族 / 生化人 / 光能者在巡逻队、警报增援与报复关中同图混战，可自选阵营组合、外族比例与按波/波内大乱斗；开启巡逻混编时自动抬升共享巡逻上限与同屏怪上限（单人可直接玩，联机需开启多人拓展防野人缺包）。
  - **三族 Boss 轮换 & 三王同屏**：Boss 入侵「Boss 类型」新增三族 Boss 洗牌轮换支持（默认开启三族混编时自动联动轮换，也可单独选「三族 Boss 混出」或「仅当前地图阵营」），配合同场上限 2～3 即可实现三王同屏，且 Boss 血条名按客户端游戏语言自动本地化。
- **深度帧率优化（根治大怪潮掉帧） / Major FPS & Stutter Optimization**
  - 针对游戏 LuaJIT 2.0 纯解释器完成 12 项底层热路径优化（移除高频引擎 C API 全局包装、消除每帧闭包/临时表分配、帧级缓存、按需装卸回放钩子与主线程 I/O 降频），显著提升高难大怪潮与多人房流畅度。
- **更好的战备平衡、烟雾雷与选图优化 / Better Gear Balance, Smoke VFX & Mission Select**
  - **天赋重做与强化**：**拾荒者**改为全属性 85% 起步并随样本数量全维度成长（含伤害/血量/承伤/移速/战备冷却，移除移速上限）；**机动车驾驶证**所有载具/机甲次数翻倍并增加防连丢冷却（机甲/装甲车 180s、摩托 90s）；**阵地核心**炮台次数翻倍。
  - **轨道激光炮索敌范围 ×2（15m → 30m）**：敌军与任务建筑锁定范围同步翻倍。
  - **手持烟雾雷浓烟淡出修复 & 选图大图样本恢复**：修复烟雾雷未能走定制 3 秒烟云的问题并调优为 2.1s～3.0s 自然淡出；自由选图的大图现在自动按难度恢复正常样本数。
- **灵魂互换与回放防崩修复 / Soul Swap & Replay Stability Fixes**
  - **灵魂互换升级**：改为同帧同时互换位置（告别先后卡顿感），并补齐倒地潜兵参与互换。
  - **修复回放快进 / Boss 局闪退**：回放自动检测并预加载跨阵营与多 Boss 资源包，彻底解决查看他人 Boss 局或混编回放时闪退的问题。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
