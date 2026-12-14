Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.12）/ What's Changed (vs V1.20.12)

- **体型缩放全武器/特效/拾取物全面完善与修复 / Full Body-Scale Weapon, VFX & Dropped Gear Polish**
  - 修复大体型下榴弹发射器炮台落地卡死、载具未同步缩放，以及迷你体型下榴弹炮台不攻击目标的问题。
  - 全部武器、喷火/毒喷、激光、电弧、近战、维修枪（REP-80）、无人机与爆炸范围支持双向等比例缩放（迷你缩小 / 巨人放大），喷火与毒喷特效喷柱按体型等比例缩放并修复与「更好的天赋」联动时的双重缩放问题；爆炸特效按范围自动分档匹配，迷你地雷自动防埋地抬升清晰可见。
  - 丢弃的三号位支援武器与背包按**最后丢弃者体型**显示（小丢小、大捡再丢大、1.0× 队友丢恢复原版大小）。
- **单发换弹自动装填 & 经典 Bug 修复 / Single-Round Auto Reload & QoL Fixes**
  - 「建构自动装填」升级为 **「单发换弹自动装填」**，同时适配 **M2016 建构** 与 **M25 重击者**（仅对自己生效，打一发自动装一发，被打断后立即可续装）。
  - 修复开启「防换弹前滑」时按住冲刺/移动依然前滑的问题。
  - 修复分屏 + 大体型携带跳包无法起跳的问题。
  - 修复多人联机中增援复活球丢出进冷却但队友长时间不降落的卡复活问题。
- **回放与观战稳定性修复 / Replay & Spectating Fixes**
  - 修复观战或拖动回放进度条（Seek）时因命数切换或任务发现提示触发的 `compare number with nil` 闪退。
  - 修复拖进度条后已闭合空投仓残留红色 T 形占位箭头模型的问题。
- **桌面端同步与防回归保障 / Desktop Sync & Regression Gate**
  - 官方玩法卡说明自动随新版本刷新（保留用户开关状态与排序）；新增发版前自动防回归门禁校验。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
