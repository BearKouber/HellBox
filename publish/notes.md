Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.1）/ What's Changed (vs V1.20.1)

- **玩法与平衡重构 / Gameplay & Balance Restructure**
  - 移除独立「难度」页签，难度能力统一并入「玩法」修正参数体系；升级后自动将旧「难度」页残留滑条与阵营增强清回原版，杜绝不可见的幽灵难度。
  - 将平衡重做拆分为 **「更好的战备平衡」** 与 **「更好的怪物平衡」** 两张官方修正参数卡（首次初始化与升级补发默认开启，可独立开关）。
  - **「更好的怪物平衡」** 扩展为全三族 N12～N15 精锐巡逻队（保留原巡逻内容并行附加，N12～N15 按 `1+0`～`1+3` 递进：虫族 `1 指挥官 + 0～3 精英`、生化人 `1 巨型者 + 0～3 屠夫`、光能 `1 幻光大师 + 0～3 光弃者`），同时保留多人（≥2人）全敌军移速 +25%、带盾军团士兵精准远投、光能全员血量 +25%。
  - **防卡重甲优化**：复用同屏上限层协同抬高 N12～N15 普通关卡全局与警报上限（27/30/33/36），恒定为警报重甲留足 15～18 个净空位，且在警报波次活跃并逼近上限时巡逻主动让路，不再挤占重甲刷新。
- **超级地球支援自选战备 / Custom Stratagem Pool for Super Earth Support**
  - 在「玩法」页开启「超级地球支援」后支持自选空投战备池（严格按房主已解锁与升级等级生效，支持分享码编解码与恢复默认）。
- **体型缩放与登机/伤害修复 / Scale, Extraction Boarding & Damage Fixes**
  - **修复小体型无法上撤离飞船**：缩小体型（< 1.0×）下受击碰撞体变小导致贴门无法触发撤离登机，现已在飞船着陆开门后为小体型存活非乘车潜兵补做等价登机判定（主客机均生效）。
  - 战备球落地信标模型与光柱（正常/危险光柱）按投掷者体型同步缩放，优化队友与回放视角下的归属与缩放一致性。
  - 修复变大/变小体型下自身爆炸与毒气伤害被误屏蔽导致的偶发免疫毒与雷鸣无法炸伤自己问题；收窄出膛防穿模保护为仅放大体型生效，确保缩小体型贴脸发射正常引爆。
- **多人回放体验优化 / Co-op Replay Hot-Enable**
  - 未开「13 人房间」时点击多人回放改为弹窗确认后直接热切换开启并播放，无需关闭游戏重开。
- **核心运行性能优化 / Core Runtime Performance**
  - 全面精简 Lua 核心每帧热路径（心跳、伤害/移速总线、敌人扫描、13 个控件子模块、镜头桥接、中文字体缓存与状态轮询），显著降低未启用功能及大怪潮场景下的 pcall、闭包、临时表与磁盘 I/O 开销。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
