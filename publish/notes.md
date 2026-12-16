Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.13）/ What's Changed (vs V1.20.13)

- **「更好的战略配备」武器与天赋平衡调整 / Better Gear & Perk Balance**
  - **SG-225 破裂者（Breaker）**：移除满级飞镖弹的「不可阻挡（unstoppable）」穿透属性，保持枪械生态平衡。
  - **M-25 雷鸣迫击炮（Rumbler）**：升级后单弹匣由 4 轮（12 枚）调整为 3 轮（9 枚），未升级（2 轮 / 6 枚）保持不变。
  - **拾荒者（Scavenger）**：新增**换弹速度**与**回血速度**（被动自回 + REP-80/天使治疗，绝不放大倒地失血），与血量等全属性同步按 **85% 起手 + 每样本 +3%（无上限）** 缩放，无样本地图固定 **110%**。
  - **装填大师（Reload Master）**：新增类似 Apex 金弹匣的脱手自动换弹被动——未拿在手中的个人武器（主/副/支援，不含载具）满 **5 秒** 自动消耗备弹换满弹（多弹武器需当前剩余弹量 `< 50%`，切回手中立即重置计时；载具仍需手动补弹）。
- **Tab 任务列表新增 Boss 入侵实时计数 / Boss Invasion Counter in Objective List**
  - 开启 Boss 入侵时，按 Tab 在右上角任务列表正下方新增对齐原版样式的 **「Boss入侵」** 计数行（同杀怪任务 `当前/阈值` 显示，达到阈值刷出 Boss 后计数立即刷新归零进入下一轮；兼容击杀触发、定时触发与 Boss 连战，并实时同步给联机客机）。
- **核心机制与稳定性修复 / Gameplay & Stability Fixes**
  - 修复装备「机动车驾驶证」或「阵地核心」时，在战备冷却期间死亡复活把剩余翻倍战备次数吞掉的问题。
  - 修复大体型下 NUX-223 地狱火炸弹 `[E]` 交互键无法按到的问题。
  - 修复跳包无视地形边界可跳出报复关围墙/越界落点的问题，恢复原版平地与防穿墙限制，同时保留大体型与分屏正常起跳兼容。
  - 修复拖动回放进度条（Seek）时因 PhysX 粒子/单位重复销毁导致的 C++ 闪退。
  - 修复动作爆炸回调潜在 PhysX 重入崩溃，并完善「真无敌」在载具爆毁与远端友伤时的安全弹射保命逻辑。
- **桌面端工坊、战绩与提示优化 / Desktop Workshop, Results & Notice Updates**
  - 发行版开放独立 **「工坊」** 参数草稿工作台（10 大分类自由浏览/微调并导出分享码加入玩法页，支持从玩法页卡片一键载入工坊继续编辑）。
  - 战绩页支持自定义历史战绩与 `.nrec` 录像保留局数上限（50～500 局、手输或无上限）。
  - 所有「不再提醒」随每次版本更新自动刷新一次（升级新版后需重新勾选）；战绩/回放页的 AI 潜兵回放征集提示取消「不再提醒」，每次打开客户端进战绩页时提醒一次。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
